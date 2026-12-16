import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../../thien/contracts/thien_integrations.dart';
import '../../thien/services/chat_websocket_client.dart';
import '../models/group_member_location.dart';
import '../models/location_realtime_event.dart';
import '../models/location_sharing_models.dart';
import '../services/location_api_service.dart';

/// Trạng thái dữ liệu vị trí đoàn (giữ tương thích ngược với PROMPT 05).
enum GroupLocationsPhase {
  idle,
  loading,
  ready,
  empty,
  noActiveGroup,
  offline,
  sessionExpired,
  error,
}

/// Trạng thái kết nối realtime WebSocket và cơ chế dự phòng REST polling (PROMPT 06 & 07).
enum GroupRealtimeMode {
  idle,
  connecting,
  synchronizing,
  realtime,
  reconnecting,
  pollingFallback,
  offline,
  sessionExpired,
  noActiveGroup,
  error,
}

/// Điều phối tải snapshot REST, đồng bộ WebSocket realtime sau join (FIX 07.1),
/// xử lý tràn buffer an toàn (FIX 07.2), TTL theo đồng hồ đơn điệu không chạy lùi (FIX 07.3),
/// ẩn marker khi mất kết nối & tôn trọng Retry-After (FIX 07.4).
///
/// Không lưu lịch sử vị trí hay buffer GPS vào SQLite.
class GroupLocationsController extends ChangeNotifier {
  GroupLocationsController({
    required AuthSessionProvider authProvider,
    required LocationApiService apiService,
    ChatRealtimeTransport? realtimeTransport,
    int? initialGroupId,
    this.pollingInterval = const Duration(seconds: 10),
    this.reconciliationInterval = const Duration(seconds: 60),
    this.expirationCheckInterval = const Duration(seconds: 2),
    this.defaultTtlSeconds = 180,
    this.maxFutureSkewSeconds = 60,
    this.maxSyncBufferSize = 100,
    this.maxSeenEventIds = 500,
    this.maxSyncRetries = 3,
    this.retryBackoffDelays = const [
      Duration(seconds: 5),
      Duration(seconds: 10),
      Duration(seconds: 20),
      Duration(seconds: 40),
    ],
    DateTime Function()? clockUtc,
    int Function()? monotonicMs,
    this.onSessionExpired,
  }) : _auth = authProvider,
       _api = apiService,
       _realtime = realtimeTransport,
       _groupId = initialGroupId,
       _locationTtlSeconds = defaultTtlSeconds,
       _clockUtc = clockUtc ?? (() => DateTime.now().toUtc()),
       _monotonicMs = _buildMonotonicSource(
         clockUtc: clockUtc,
         monotonicMs: monotonicMs,
       );

  static int Function() _buildMonotonicSource({
    required DateTime Function()? clockUtc,
    required int Function()? monotonicMs,
  }) {
    if (monotonicMs != null) return monotonicMs;
    if (clockUtc != null) {
      return () => clockUtc().toUtc().millisecondsSinceEpoch;
    }
    final sw = Stopwatch()..start();
    return () => sw.elapsedMilliseconds;
  }

  final AuthSessionProvider _auth;
  final LocationApiService _api;
  final ChatRealtimeTransport? _realtime;
  final Duration pollingInterval;
  final Duration reconciliationInterval;
  final Duration expirationCheckInterval;
  final int defaultTtlSeconds;
  final int maxFutureSkewSeconds;
  final int maxSyncBufferSize;
  final int maxSeenEventIds;
  final int maxSyncRetries;
  final List<Duration> retryBackoffDelays;
  final DateTime Function() _clockUtc;
  final int Function() _monotonicMs;
  final VoidCallback? onSessionExpired;

  int? _groupId;
  int? _boundUserId;
  GroupLocationsPhase _phase = GroupLocationsPhase.idle;
  GroupRealtimeMode _realtimeMode = GroupRealtimeMode.idle;
  List<GroupMemberLocation> _locations = const <GroupMemberLocation>[];
  DateTime? _lastSyncedAtUtc;
  DateTime? _anchorServerUtc;
  int? _anchorMonotonicMs;
  int _locationTtlSeconds;
  String? _errorMessage;
  String? _errorCode;
  bool _isRefreshing = false;
  bool _isActive = false;
  bool _disposed = false;
  int _generation = 0;
  int _wsConnectionGeneration = 0;
  int _syncCycleId = 0;
  int? _activeJoinSyncCycleId;
  int _syncRetryCount = 0;
  int _snapshotRequiredRetryCount = 0;
  int _fetchRequestSeq = 0;
  int _backoffAttempt = 0;
  Duration? _lastScheduledDelay;
  int? _rateLimitedUntilMonotonicMs;

  // Đồng bộ snapshot + WebSocket (buffer giới hạn & chống event cũ/trùng).
  bool _isSynchronizingSnapshot = false;
  bool _syncBufferOverflow = false;
  bool _pendingSnapshotRequired = false;
  final List<LocationRealtimeEvent> _syncBuffer = <LocationRealtimeEvent>[];
  final LinkedHashSet<String> _seenEventIds = LinkedHashSet<String>();
  final Map<int, int> _revokedConsentVersions = <int, int>{};

  Timer? _pollTimer;
  Timer? _expirationTimer;
  Future<void>? _inFlightFetch;
  int? _inFlightSyncCycleId;
  StreamSubscription<WsConnectionState>? _wsStateSub;
  StreamSubscription<WsIncomingEvent>? _wsEventSub;
  bool _wsJoinedCurrentGroup = false;

  int? get groupId => _groupId;
  int? get currentUserId => _auth.currentSession?.userId;
  GroupLocationsPhase get phase => _phase;
  GroupRealtimeMode get realtimeMode => _realtimeMode;
  bool get isRealtimeActive => _realtimeMode == GroupRealtimeMode.realtime;
  bool get hasRealtimeTransport => _realtime != null;
  List<GroupMemberLocation> get locations => _locations;
  DateTime? get lastSyncedAtUtc => _lastSyncedAtUtc;
  int get locationTtlSeconds => _locationTtlSeconds;
  String? get errorMessage => _errorMessage;
  String? get errorCode => _errorCode;
  bool get isLoading => _phase == GroupLocationsPhase.loading;
  bool get isRefreshing => _isRefreshing;
  bool get isActive => _isActive;
  bool get hasActivePollingTimer => _pollTimer != null;
  bool get hasActiveExpirationTimer => _expirationTimer != null;
  bool get hasInFlightRequest => _inFlightFetch != null;
  bool get hasRealtimeSubscriptions =>
      _wsStateSub != null || _wsEventSub != null;
  Duration? get lastScheduledDelay => _lastScheduledDelay;
  int get syncBufferLength => _syncBuffer.length;
  int get wsConnectionGeneration => _wsConnectionGeneration;
  int? get activeJoinSyncCycleId => _activeJoinSyncCycleId;

  bool get isRateLimitedCooldownActive {
    final until = _rateLimitedUntilMonotonicMs;
    return until != null && _monotonicMs() < until;
  }

  int get validMemberCount => _locations.length;

  /// Danh sách marker từ xa đã loại trừ bản thân để tránh hiển thị trùng với marker GPS cá nhân.
  List<GroupMemberLocation> remoteLocationsExcluding(int? selfUserId) {
    if (selfUserId == null) return _locations;
    return _locations.where((loc) => loc.userId != selfUserId).toList();
  }

  /// Vị trí trưởng đoàn hợp lệ gần nhất (nếu trưởng đoàn đang bật chia sẻ và chưa hết TTL).
  GroupMemberLocation? get leaderLocation {
    for (final loc in _locations) {
      if (loc.role == GroupMemberRole.leader) {
        return loc;
      }
    }
    return null;
  }

  /// Tìm vị trí thành viên theo `userId` trong snapshot hiện tại.
  GroupMemberLocation? findByUserId(int userId) {
    for (final loc in _locations) {
      if (loc.userId == userId) return loc;
    }
    return null;
  }

  /// Thời điểm máy chủ ước lượng dựa trên `server_time_utc` gần nhất + đồng hồ đơn điệu.
  /// Không chạy lùi do sự kiện đến muộn và không bị kéo dài TTL khi đồng hồ thiết bị đổi.
  DateTime get estimatedServerNowUtc {
    final anchorUtc = _anchorServerUtc;
    final anchorMono = _anchorMonotonicMs;
    if (anchorUtc == null || anchorMono == null) {
      return _clockUtc().toUtc();
    }
    final elapsedMs = _monotonicMs() - anchorMono;
    final safeElapsed = elapsedMs < 0 ? 0 : elapsedMs;
    return anchorUtc.add(Duration(milliseconds: safeElapsed));
  }

  /// Nhãn trạng thái kết nối rõ ràng theo PROMPT 06 & 07.
  String get connectionStatusLabel => switch (_realtimeMode) {
    GroupRealtimeMode.idle => 'Chưa kết nối',
    GroupRealtimeMode.connecting => 'Đang kết nối',
    GroupRealtimeMode.synchronizing => 'Đang đồng bộ',
    GroupRealtimeMode.realtime => 'Trực tiếp',
    GroupRealtimeMode.reconnecting => 'Đang kết nối lại',
    GroupRealtimeMode.pollingFallback => 'Cập nhật định kỳ',
    GroupRealtimeMode.offline => 'Mất kết nối',
    GroupRealtimeMode.sessionExpired => 'Phiên đăng nhập hết hạn',
    GroupRealtimeMode.noActiveGroup => 'Chưa thuộc đoàn',
    GroupRealtimeMode.error => 'Lỗi kết nối',
  };

  String get statusLabel {
    if (_phase == GroupLocationsPhase.empty) {
      return 'Chưa có thành viên nào chia sẻ vị trí';
    }
    if (_phase == GroupLocationsPhase.noActiveGroup) {
      return 'Bạn chưa thuộc đoàn đang hoạt động';
    }
    if (_phase == GroupLocationsPhase.sessionExpired) {
      return 'Phiên đăng nhập đã hết hạn';
    }
    if (_phase == GroupLocationsPhase.offline) {
      return 'Mất kết nối – không thể cập nhật vị trí thành viên';
    }
    if (_phase == GroupLocationsPhase.error) {
      return _errorMessage ?? 'Không thể tải danh sách vị trí đoàn';
    }
    if (_phase == GroupLocationsPhase.loading) {
      return 'Đang tải vị trí đoàn...';
    }
    if (_realtimeMode == GroupRealtimeMode.realtime) {
      return 'Trực tiếp qua WebSocket';
    }
    if (_realtimeMode == GroupRealtimeMode.synchronizing) {
      return 'Đang đồng bộ vị trí đoàn...';
    }
    if (_realtimeMode == GroupRealtimeMode.reconnecting) {
      return 'Đang kết nối lại – cập nhật định kỳ qua REST';
    }
    if (_phase == GroupLocationsPhase.ready) {
      return 'Cập nhật định kỳ qua REST';
    }
    return 'Chưa đồng bộ vị trí đoàn';
  }

  /// Kích hoạt đồng bộ vị trí đoàn (WebSocket realtime nếu có transport, ngược lại REST polling).
  Future<void> startPolling() {
    if (_disposed) return Future<void>.value();
    if (_isActive &&
        (_inFlightFetch != null ||
            _pollTimer != null ||
            _realtimeMode == GroupRealtimeMode.realtime)) {
      return _inFlightFetch ?? Future<void>.value();
    }
    _isActive = true;
    _startExpirationTimer();

    final session = _auth.currentSession;
    final gid = _groupId;
    if (session == null || session.accessToken.trim().isEmpty) {
      clearSession(nextPhase: GroupLocationsPhase.sessionExpired);
      return Future<void>.value();
    }
    if (gid == null || gid <= 0) {
      _locations = const <GroupMemberLocation>[];
      _lastSyncedAtUtc = null;
      _cancelPollTimer();
      _realtimeMode = GroupRealtimeMode.noActiveGroup;
      _setPhase(GroupLocationsPhase.noActiveGroup);
      return Future<void>.value();
    }

    if (_realtime != null) {
      _attachRealtimeListeners();
      _wsJoinedCurrentGroup = false;
      _activeJoinSyncCycleId = null;
      _isSynchronizingSnapshot = false;
      _realtimeMode = GroupRealtimeMode.connecting;
      _notifySafe();
      unawaited(
        _realtime.connect(accessToken: session.accessToken, groupId: gid),
      );
    } else {
      _realtimeMode = GroupRealtimeMode.pollingFallback;
    }

    // Snapshot tiền-join (syncCycleId = null) chỉ dùng hiển thị tạm thời, KHÔNG xác nhận Live.
    return fetchSnapshot();
  }

  /// Dừng polling và hủy đăng ký sự kiện WebSocket khi rời màn hình / chuyển tab / xuống nền.
  void stopPolling() {
    if (_disposed) return;
    _isActive = false;
    _generation++;
    _wsConnectionGeneration++;
    _wsJoinedCurrentGroup = false;
    _isSynchronizingSnapshot = false;
    _activeJoinSyncCycleId = null;
    _syncRetryCount = 0;
    _syncBuffer.clear();
    _syncBufferOverflow = false;
    _pendingSnapshotRequired = false;
    _cancelPollTimer();
    _cancelExpirationTimer();
    _detachRealtimeListeners(disconnectTransport: true);
    _inFlightFetch = null;
    _inFlightSyncCycleId = null;
    _isRefreshing = false;
    if (_realtimeMode == GroupRealtimeMode.realtime ||
        _realtimeMode == GroupRealtimeMode.connecting ||
        _realtimeMode == GroupRealtimeMode.synchronizing ||
        _realtimeMode == GroupRealtimeMode.reconnecting) {
      _realtimeMode = GroupRealtimeMode.idle;
    }
  }

  void onAppPaused() {
    stopPolling();
  }

  Future<void> onAppResumed() {
    if (_disposed) return Future<void>.value();
    expireLocations();
    return startPolling();
  }

  /// Làm mới thủ công: phối hợp an toàn với request đang chạy và tôn trọng Retry-After (FIX 07.4).
  Future<void> refresh() {
    if (_disposed) return Future<void>.value();
    if (isRateLimitedCooldownActive) {
      return Future<void>.value();
    }
    if (_inFlightFetch != null) {
      return _inFlightFetch!;
    }
    _cancelPollTimer();
    _backoffAttempt = 0;
    return fetchSnapshot(manual: true);
  }

  /// Chuyển đoàn: xóa ngay dữ liệu cũ, time anchor cũ, tombstone cũ, buffer cũ và đăng ký đoàn mới.
  Future<void> switchGroup(int? newGroupId) {
    if (_disposed) return Future<void>.value();
    if (_groupId == newGroupId &&
        _boundUserId == _auth.currentSession?.userId) {
      return Future<void>.value();
    }
    _groupId = newGroupId;
    _boundUserId = _auth.currentSession?.userId;
    _generation++;
    _wsConnectionGeneration++;
    _wsJoinedCurrentGroup = false;
    _isSynchronizingSnapshot = false;
    _activeJoinSyncCycleId = null;
    _syncRetryCount = 0;
    _syncBuffer.clear();
    _syncBufferOverflow = false;
    _seenEventIds.clear();
    _revokedConsentVersions.clear();
    _rateLimitedUntilMonotonicMs = null;
    _cancelPollTimer();
    _inFlightFetch = null;
    _inFlightSyncCycleId = null;
    _locations = const <GroupMemberLocation>[];
    _lastSyncedAtUtc = null;
    _anchorServerUtc = null;
    _anchorMonotonicMs = null;
    _locationTtlSeconds = defaultTtlSeconds;
    _errorMessage = null;
    _errorCode = null;
    _backoffAttempt = 0;
    _isRefreshing = false;

    if (newGroupId == null || newGroupId <= 0) {
      _detachRealtimeListeners(disconnectTransport: true);
      _realtimeMode = GroupRealtimeMode.noActiveGroup;
      _setPhase(GroupLocationsPhase.noActiveGroup);
      return Future<void>.value();
    }

    if (_isActive) {
      final session = _auth.currentSession;
      if (_realtime != null &&
          session != null &&
          session.accessToken.trim().isNotEmpty) {
        _attachRealtimeListeners();
        _realtimeMode = GroupRealtimeMode.connecting;
        unawaited(
          _realtime.connect(
            accessToken: session.accessToken,
            groupId: newGroupId,
          ),
        );
      } else {
        _realtimeMode = GroupRealtimeMode.pollingFallback;
      }
      return fetchSnapshot();
    }
    _realtimeMode = GroupRealtimeMode.idle;
    _setPhase(GroupLocationsPhase.idle);
    return Future<void>.value();
  }

  /// Gọi khi đăng xuất hoặc đổi tài khoản: xóa sạch marker từ xa, dừng mọi timer và ngắt WS.
  void clearSession({
    GroupLocationsPhase nextPhase = GroupLocationsPhase.idle,
  }) {
    _generation++;
    _wsConnectionGeneration++;
    _isActive = false;
    _wsJoinedCurrentGroup = false;
    _isSynchronizingSnapshot = false;
    _activeJoinSyncCycleId = null;
    _syncRetryCount = 0;
    _syncBuffer.clear();
    _syncBufferOverflow = false;
    _seenEventIds.clear();
    _revokedConsentVersions.clear();
    _rateLimitedUntilMonotonicMs = null;
    _cancelPollTimer();
    _cancelExpirationTimer();
    _detachRealtimeListeners(disconnectTransport: true);
    _inFlightFetch = null;
    _inFlightSyncCycleId = null;
    _isRefreshing = false;
    _locations = const <GroupMemberLocation>[];
    _lastSyncedAtUtc = null;
    _anchorServerUtc = null;
    _anchorMonotonicMs = null;
    _locationTtlSeconds = defaultTtlSeconds;
    _errorMessage = null;
    _errorCode = null;
    _backoffAttempt = 0;
    _boundUserId = _auth.currentSession?.userId;
    _realtimeMode = switch (nextPhase) {
      GroupLocationsPhase.sessionExpired => GroupRealtimeMode.sessionExpired,
      GroupLocationsPhase.noActiveGroup => GroupRealtimeMode.noActiveGroup,
      GroupLocationsPhase.offline => GroupRealtimeMode.offline,
      GroupLocationsPhase.error => GroupRealtimeMode.error,
      _ => GroupRealtimeMode.idle,
    };
    _setPhase(nextPhase);
  }

  /// Tải snapshot vị trí đoàn từ PHP REST API.
  ///
  /// Khi [forJoinSyncCycleId] khác null (được gọi sau `joined_group`), request mới sẽ thay thế
  /// các request tiền-join đang chạy để bảo đảm snapshot xác nhận trạng thái Live luôn là
  /// snapshot được yêu cầu SAU khi join thành công (FIX 07.1).
  Future<void> fetchSnapshot({
    bool manual = false,
    int? forJoinSyncCycleId,
    int? forWsConnGen,
  }) {
    if (_disposed) return Future<void>.value();

    // FIX 08.3: Kiểm soát Retry-After tập trung trên MỌI đường gọi
    // (refresh, startPolling, onAppResumed, joined_group, reconnect, overflow resync).
    if (isRateLimitedCooldownActive) {
      final remainingMs = (_rateLimitedUntilMonotonicMs! - _monotonicMs())
          .clamp(1, 300000);
      final waitDelay = Duration(milliseconds: remainingMs);
      if (forJoinSyncCycleId != null && _wsJoinedCurrentGroup) {
        _scheduleOverflowResync(
          delay: waitDelay,
          generation: _generation,
          wsConnGen: forWsConnGen ?? _wsConnectionGeneration,
        );
      } else if (_isActive) {
        _scheduleNextPoll(delay: waitDelay, generation: _generation);
      }
      return Future<void>.value();
    }

    if (forJoinSyncCycleId == null && _inFlightFetch != null) {
      return _inFlightFetch!;
    }
    if (forJoinSyncCycleId != null &&
        _inFlightFetch != null &&
        _inFlightSyncCycleId == forJoinSyncCycleId) {
      return _inFlightFetch!;
    }

    final session = _auth.currentSession;
    if (session == null || session.accessToken.trim().isEmpty) {
      clearSession(nextPhase: GroupLocationsPhase.sessionExpired);
      return Future<void>.value();
    }

    if (_boundUserId != null && _boundUserId != session.userId) {
      _locations = const <GroupMemberLocation>[];
      _lastSyncedAtUtc = null;
      _anchorServerUtc = null;
      _anchorMonotonicMs = null;
      _seenEventIds.clear();
      _revokedConsentVersions.clear();
      _backoffAttempt = 0;
    }
    _boundUserId = session.userId;

    final gid = _groupId;
    if (gid == null || gid <= 0) {
      _locations = const <GroupMemberLocation>[];
      _lastSyncedAtUtc = null;
      _cancelPollTimer();
      _realtimeMode = GroupRealtimeMode.noActiveGroup;
      _setPhase(GroupLocationsPhase.noActiveGroup);
      return Future<void>.value();
    }

    final gen = _generation;
    final reqSeq = ++_fetchRequestSeq;
    _cancelPollTimer();

    if (_lastSyncedAtUtc == null && _locations.isEmpty && !manual) {
      _phase = GroupLocationsPhase.loading;
    }
    _isRefreshing = true;
    _notifySafe();

    final future = _executeFetch(
      gen: gen,
      reqSeq: reqSeq,
      userId: session.userId,
      groupId: gid,
      forJoinSyncCycleId: forJoinSyncCycleId,
      forWsConnGen: forWsConnGen,
    );
    _inFlightFetch = future;
    _inFlightSyncCycleId = forJoinSyncCycleId;
    return future;
  }

  Future<void> _executeFetch({
    required int gen,
    required int reqSeq,
    required int userId,
    required int groupId,
    required int? forJoinSyncCycleId,
    required int? forWsConnGen,
  }) async {
    Duration? nextDelay;
    var triggerPostJoinRetry = false;
    Duration? postJoinRetryDelay;
    try {
      final snapshot = await _api.getGroupLocations(groupId: groupId);
      if (!_isValidContext(generation: gen, userId: userId, groupId: groupId)) {
        return;
      }

      // FIX 07.1: Nếu đã có request mới hơn (ví dụ post-join snapshot thay thế pre-join)
      // hoặc request này thuộc chu kỳ đồng bộ / kết nối WS cũ -> bỏ qua hoàn toàn!
      if (reqSeq != _fetchRequestSeq) {
        return;
      }
      if (forJoinSyncCycleId != null) {
        if (forJoinSyncCycleId != _activeJoinSyncCycleId ||
            forWsConnGen != _wsConnectionGeneration) {
          return;
        }
      } else if (_isSynchronizingSnapshot) {
        // Snapshot tiền-join về sau khi WS đã join -> tuyệt đối không ghi đè hay chuyển sang Live!
        return;
      }

      if (snapshot.groupId != groupId) {
        _errorCode = 'GROUP_MISMATCH';
        _errorMessage = 'Phản hồi vị trí không khớp đoàn đang xem.';
        _locations = const <GroupMemberLocation>[];
        if (forJoinSyncCycleId != null &&
            _canRetryPostJoinSync() &&
            _syncRetryCount < maxSyncRetries) {
          _syncRetryCount++;
          _realtimeMode = GroupRealtimeMode.synchronizing;
          _setPhase(GroupLocationsPhase.error);
          triggerPostJoinRetry = true;
          postJoinRetryDelay = _nextBackoffDelay();
        } else {
          _isSynchronizingSnapshot = false;
          _activeJoinSyncCycleId = null;
          _realtimeMode = forJoinSyncCycleId != null
              ? GroupRealtimeMode.pollingFallback
              : GroupRealtimeMode.error;
          _setPhase(GroupLocationsPhase.error);
          nextDelay = _nextBackoffDelay();
        }
        return;
      }

      // FIX 07.2: Nếu buffer bị tràn trong lúc đang đồng bộ -> chu kỳ hiện tại không còn đáng tin cậy.
      if (forJoinSyncCycleId != null && _syncBufferOverflow) {
        _syncBuffer.clear();
        _syncBufferOverflow = false;
        _locations = const <GroupMemberLocation>[];
        _errorCode = 'SYNC_BUFFER_OVERFLOW';
        _errorMessage = 'Đang đồng bộ lại vị trí đoàn...';
        _syncRetryCount++;
        if (_syncRetryCount <= maxSyncRetries && _canRetryPostJoinSync()) {
          _realtimeMode = GroupRealtimeMode.synchronizing;
          _notifySafe();
          triggerPostJoinRetry = true;
          postJoinRetryDelay = _nextBackoffDelay();
        } else {
          _isSynchronizingSnapshot = false;
          _activeJoinSyncCycleId = null;
          _realtimeMode = GroupRealtimeMode.pollingFallback;
          _setPhase(GroupLocationsPhase.error);
          nextDelay = _nextBackoffDelay();
        }
        return;
      }

      _backoffAttempt = 0;
      _rateLimitedUntilMonotonicMs = null;
      applySnapshot(snapshot);

      if (forJoinSyncCycleId != null &&
          forJoinSyncCycleId == _activeJoinSyncCycleId &&
          forWsConnGen == _wsConnectionGeneration) {
        final buffered = List<LocationRealtimeEvent>.of(_syncBuffer);
        _syncBuffer.clear();
        var snapshotRequiredInBuffer = _pendingSnapshotRequired;
        _pendingSnapshotRequired = false;
        for (final evt in buffered) {
          if (evt is LocationSnapshotRequiredEvent) {
            snapshotRequiredInBuffer = true;
          } else {
            _applyRealtimeEventDirect(evt);
          }
        }
        // FIX 08.1.3: Không reset _syncRetryCount và không dùng Duration.zero khi vẫn còn
        // yêu cầu snapshot_required. Áp dụng backoff có giới hạn và chuyển pollingFallback khi vượt ngưỡng.
        if (snapshotRequiredInBuffer) {
          _syncRetryCount++;
          _snapshotRequiredRetryCount++;
          if (_syncRetryCount <= maxSyncRetries &&
              _snapshotRequiredRetryCount <= maxSyncRetries &&
              _canRetryPostJoinSync()) {
            _realtimeMode = GroupRealtimeMode.synchronizing;
            _notifySafe();
            triggerPostJoinRetry = true;
            postJoinRetryDelay = _nextBackoffDelay();
          } else {
            _isSynchronizingSnapshot = false;
            _activeJoinSyncCycleId = null;
            _realtimeMode = GroupRealtimeMode.pollingFallback;
            _notifySafe();
            nextDelay = pollingInterval;
          }
        } else {
          _isSynchronizingSnapshot = false;
          _syncRetryCount = 0;
          _backoffAttempt = 0;
          if (_wsJoinedCurrentGroup &&
              _realtime?.currentState == WsConnectionState.connected) {
            _realtimeMode = GroupRealtimeMode.realtime;
            _notifySafe();
          }
        }
      } else if (_realtime == null) {
        _realtimeMode = GroupRealtimeMode.pollingFallback;
      }

      nextDelay = _realtimeMode == GroupRealtimeMode.realtime
          ? reconciliationInterval
          : pollingInterval;
    } on LocationApiException catch (e) {
      if (!_isValidContext(generation: gen, userId: userId, groupId: groupId) ||
          reqSeq != _fetchRequestSeq) {
        return;
      }
      _syncBuffer.clear();
      _syncBufferOverflow = false;
      final retryDelay = _handleApiError(e);
      // FIX 08.4: Nếu snapshot sau join thất bại (500, timeout, 429...) nhưng WS vẫn đang join,
      // thử lại bằng chu kỳ post-join mới có giới hạn retry để khôi phục Live thay vì kẹt ở polling!
      final isAuthOrForbidden =
          e.kind == LocationApiErrorKind.unauthorized ||
          e.kind == LocationApiErrorKind.forbidden;
      if (!isAuthOrForbidden &&
          forJoinSyncCycleId != null &&
          _canRetryPostJoinSync() &&
          _syncRetryCount < maxSyncRetries) {
        _syncRetryCount++;
        _locations = const <GroupMemberLocation>[];
        _realtimeMode = GroupRealtimeMode.synchronizing;
        _notifySafe();
        triggerPostJoinRetry = true;
        postJoinRetryDelay = retryDelay ?? _nextBackoffDelay();
      } else {
        _isSynchronizingSnapshot = false;
        _activeJoinSyncCycleId = null;
        if (!isAuthOrForbidden &&
            forJoinSyncCycleId != null &&
            _realtimeMode == GroupRealtimeMode.synchronizing) {
          _realtimeMode = GroupRealtimeMode.pollingFallback;
          _notifySafe();
        }
        nextDelay = retryDelay;
      }
    } catch (_) {
      if (!_isValidContext(generation: gen, userId: userId, groupId: groupId) ||
          reqSeq != _fetchRequestSeq) {
        return;
      }
      _syncBuffer.clear();
      _syncBufferOverflow = false;
      _errorCode = 'UNEXPECTED_ERROR';
      _errorMessage = 'Không thể tải danh sách vị trí đoàn.';
      if (forJoinSyncCycleId != null &&
          _canRetryPostJoinSync() &&
          _syncRetryCount < maxSyncRetries) {
        _syncRetryCount++;
        _locations = const <GroupMemberLocation>[];
        _realtimeMode = GroupRealtimeMode.synchronizing;
        _setPhase(GroupLocationsPhase.error);
        triggerPostJoinRetry = true;
        postJoinRetryDelay = _nextBackoffDelay();
      } else {
        _isSynchronizingSnapshot = false;
        _activeJoinSyncCycleId = null;
        expireLocations();
        _realtimeMode = forJoinSyncCycleId != null
            ? GroupRealtimeMode.pollingFallback
            : GroupRealtimeMode.error;
        _setPhase(GroupLocationsPhase.error);
        nextDelay = _nextBackoffDelay();
      }
    } finally {
      if (!_disposed && gen == _generation && reqSeq == _fetchRequestSeq) {
        _isRefreshing = false;
        _inFlightFetch = null;
        _inFlightSyncCycleId = null;
        _notifySafe();
        if (triggerPostJoinRetry && _isActive && _wsJoinedCurrentGroup) {
          final delay = postJoinRetryDelay ?? _nextBackoffDelay();
          _scheduleOverflowResync(
            delay: delay,
            generation: gen,
            wsConnGen: _wsConnectionGeneration,
          );
        } else if (_isActive && nextDelay != null) {
          _scheduleNextPoll(delay: nextDelay, generation: gen);
        }
      }
    }
  }

  bool _canRetryPostJoinSync() =>
      _isActive &&
      _wsJoinedCurrentGroup &&
      _realtime?.currentState == WsConnectionState.connected;

  void _scheduleOverflowResync({
    required Duration delay,
    required int generation,
    required int wsConnGen,
  }) {
    _cancelPollTimer();
    if (_disposed ||
        !_isActive ||
        generation != _generation ||
        wsConnGen != _wsConnectionGeneration) {
      return;
    }
    _lastScheduledDelay = delay;
    _pollTimer = Timer(delay, () {
      _pollTimer = null;
      if (_disposed ||
          !_isActive ||
          generation != _generation ||
          wsConnGen != _wsConnectionGeneration ||
          !_wsJoinedCurrentGroup) {
        return;
      }
      _startPostJoinSyncCycle();
    });
  }

  /// Kiểm tra hợp lệ danh sách vị trí theo đoàn, TTL và chống trùng `userId`.
  List<GroupMemberLocation> validateLocations(
    Iterable<GroupMemberLocation> raw, {
    required int groupId,
    required DateTime referenceServerUtc,
    required int ttlSeconds,
  }) {
    final byUser = <int, GroupMemberLocation>{};
    for (final loc in raw) {
      if (loc.groupId != groupId) continue;
      if (!loc.isFreshAt(
        referenceServerUtc,
        ttlSeconds: ttlSeconds,
        maxFutureSkewSeconds: maxFutureSkewSeconds,
      )) {
        continue;
      }
      final existing = byUser[loc.userId];
      if (existing == null || _isNewerLocation(loc, existing)) {
        byUser[loc.userId] = loc;
      }
    }
    return _sortUnmodifiable(byUser.values);
  }

  /// Áp dụng snapshot REST mới nhất: thay thế danh sách cũ, nhưng không để snapshot cũ
  /// phục hồi marker đã bị thu hồi (tombstone) hoặc ghi đè sự kiện WebSocket mới hơn.
  void applySnapshot(GroupLocationsSnapshot snapshot) {
    if (_disposed || _groupId != snapshot.groupId) return;

    _updateServerTimeAnchor(snapshot.serverTimeUtc);
    _locationTtlSeconds = snapshot.locationTtlSeconds;
    _lastSyncedAtUtc = snapshot.serverTimeUtc.toUtc();
    _errorMessage = null;
    _errorCode = null;

    final previousByUser = <int, GroupMemberLocation>{
      for (final m in _locations) m.userId: m,
    };

    final validated = validateLocations(
      snapshot.locations,
      groupId: snapshot.groupId,
      referenceServerUtc: estimatedServerNowUtc,
      ttlSeconds: snapshot.locationTtlSeconds,
    );

    final merged = <GroupMemberLocation>[];
    for (final item in validated) {
      final revokedVer = _revokedConsentVersions[item.userId];
      if (revokedVer != null &&
          item.consentVersion != null &&
          item.consentVersion! <= revokedVer) {
        continue;
      }
      final prev = previousByUser[item.userId];
      if (prev != null &&
          _isSynchronizingSnapshot &&
          _isNewerLocation(prev, item) &&
          prev.isFreshAt(
            estimatedServerNowUtc,
            ttlSeconds: snapshot.locationTtlSeconds,
            maxFutureSkewSeconds: maxFutureSkewSeconds,
          )) {
        merged.add(prev);
      } else {
        merged.add(item);
      }
    }

    _locations = _sortUnmodifiable(merged);
    _phase = _locations.isEmpty
        ? GroupLocationsPhase.empty
        : GroupLocationsPhase.ready;
    _notifySafe();
  }

  /// Xử lý sự kiện `location.updated` nhận từ WebSocket.
  void applyLocationUpdate(LocationUpdatedEvent event) {
    if (_disposed || !_isActive) return;
    if (_groupId != event.groupId) return;
    final session = _auth.currentSession;
    if (session == null ||
        (_boundUserId != null && _boundUserId != session.userId)) {
      return;
    }

    if (_isSynchronizingSnapshot) {
      _enqueueSyncBuffer(event);
      return;
    }
    _applyRealtimeEventDirect(event);
  }

  /// Xử lý sự kiện `location.revoked` nhận từ WebSocket.
  void applyLocationRevoke(LocationRevokedEvent event) {
    if (_disposed || !_isActive) return;
    if (_groupId != event.groupId) return;
    final session = _auth.currentSession;
    if (session == null ||
        (_boundUserId != null && _boundUserId != session.userId)) {
      return;
    }

    if (_isSynchronizingSnapshot) {
      _enqueueSyncBuffer(event);
      return;
    }
    _applyRealtimeEventDirect(event);
  }

  void _enqueueSyncBuffer(LocationRealtimeEvent event) {
    if (_syncBuffer.length >= maxSyncBufferSize) {
      _syncBufferOverflow = true;
      return;
    }
    _syncBuffer.add(event);
  }

  void _applyRealtimeEventDirect(LocationRealtimeEvent event) {
    if (_disposed || _groupId != event.groupId) return;

    if (event is LocationSnapshotRequiredEvent) {
      _requestBoundedSnapshotResync();
      return;
    }

    if (event is LocationRevokedEvent) {
      if (!_rememberEventId(event.eventId)) return;
      if (_realtimeMode == GroupRealtimeMode.realtime) {
        _snapshotRequiredRetryCount = 0;
      }
      _updateServerTimeAnchor(event.serverTimeUtc);

      final existing = findByUserId(event.userId);
      if (existing != null &&
          existing.consentVersion != null &&
          event.consentVersion < existing.consentVersion!) {
        return;
      }

      final prevRevoked = _revokedConsentVersions[event.userId] ?? 0;
      if (event.consentVersion > prevRevoked) {
        _revokedConsentVersions[event.userId] = event.consentVersion;
      }
      removeMarker(event.userId);
      return;
    }

    if (event is LocationUpdatedEvent) {
      if (!_rememberEventId(event.eventId)) return;
      if (_realtimeMode == GroupRealtimeMode.realtime) {
        _snapshotRequiredRetryCount = 0;
      }
      _updateServerTimeAnchor(event.serverTimeUtc);

      final revokedVer = _revokedConsentVersions[event.userId];
      if (revokedVer != null && event.consentVersion <= revokedVer) {
        return;
      }

      if (!event.member.isFreshAt(
        estimatedServerNowUtc,
        ttlSeconds: _locationTtlSeconds,
        maxFutureSkewSeconds: maxFutureSkewSeconds,
      )) {
        return;
      }

      final existing = findByUserId(event.userId);
      if (existing != null && !_isNewerLocation(event.member, existing)) {
        return;
      }

      final updatedList = <GroupMemberLocation>[
        for (final loc in _locations)
          if (loc.userId != event.userId) loc,
        event.member,
      ];
      _locations = _sortUnmodifiable(updatedList);
      _lastSyncedAtUtc = event.serverTimeUtc.toUtc();
      _errorMessage = null;
      _errorCode = null;
      _phase = GroupLocationsPhase.ready;
      _notifySafe();
    }
  }

  bool _isNewerLocation(
    GroupMemberLocation candidate,
    GroupMemberLocation current,
  ) {
    final cVer = candidate.consentVersion;
    final curVer = current.consentVersion;
    if (cVer != null && curVer != null) {
      if (cVer > curVer) return true;
      if (cVer < curVer) return false;
    }
    if (candidate.capturedAtUtc.isAfter(current.capturedAtUtc)) {
      return true;
    }
    if (candidate.capturedAtUtc.isBefore(current.capturedAtUtc)) {
      return false;
    }
    return candidate.receivedAtUtc.isAfter(current.receivedAtUtc);
  }

  /// Xóa một marker cụ thể khỏi bản đồ (đồng thời kích hoạt tự đóng MemberLocationSheet).
  void removeMarker(int userId) {
    if (_disposed) return;
    final next = _locations.where((loc) => loc.userId != userId).toList();
    if (next.length == _locations.length) return;
    _locations = List<GroupMemberLocation>.unmodifiable(next);
    if (_phase == GroupLocationsPhase.ready && _locations.isEmpty) {
      _phase = GroupLocationsPhase.empty;
    }
    _notifySafe();
  }

  /// Loại bỏ các marker đã vượt quá TTL ngay cả khi không nhận thêm event hay snapshot.
  bool expireLocations() {
    if (_disposed || _locations.isEmpty) return false;
    final refServerNow = estimatedServerNowUtc;
    final fresh = _locations
        .where(
          (loc) => loc.isFreshAt(
            refServerNow,
            ttlSeconds: _locationTtlSeconds,
            maxFutureSkewSeconds: maxFutureSkewSeconds,
          ),
        )
        .toList();
    if (fresh.length == _locations.length) return false;

    _locations = List<GroupMemberLocation>.unmodifiable(fresh);
    if (_phase == GroupLocationsPhase.ready && _locations.isEmpty) {
      _phase = GroupLocationsPhase.empty;
    }
    _notifySafe();
    return true;
  }

  void _attachRealtimeListeners() {
    final transport = _realtime;
    if (transport == null) return;
    _wsStateSub ??= transport.connectionStates.listen(_handleWsConnectionState);
    _wsEventSub ??= transport.events.listen(_handleWsIncomingEvent);
  }

  void _detachRealtimeListeners({required bool disconnectTransport}) {
    final stateSub = _wsStateSub;
    final eventSub = _wsEventSub;
    _wsStateSub = null;
    _wsEventSub = null;
    if (stateSub != null) unawaited(stateSub.cancel());
    if (eventSub != null) unawaited(eventSub.cancel());
    if (disconnectTransport && _realtime != null) {
      unawaited(_realtime.disconnect());
    }
  }

  void _startPostJoinSyncCycle() {
    final cycleId = ++_syncCycleId;
    final connGen = _wsConnectionGeneration;
    _activeJoinSyncCycleId = cycleId;
    _isSynchronizingSnapshot = true;
    _syncBuffer.clear();
    _syncBufferOverflow = false;
    _realtimeMode = GroupRealtimeMode.synchronizing;
    _notifySafe();

    // FIX 07.1: Luôn yêu cầu snapshot MỚI sau khi join thành công.
    unawaited(
      fetchSnapshot(
        manual: true,
        forJoinSyncCycleId: cycleId,
        forWsConnGen: connGen,
      ),
    );
  }

  void _handleWsConnectionState(WsConnectionState state) {
    if (_disposed || !_isActive) return;
    if (state == WsConnectionState.connecting) {
      _wsJoinedCurrentGroup = false;
      _activeJoinSyncCycleId = null;
      if (_realtimeMode != GroupRealtimeMode.synchronizing) {
        _realtimeMode = GroupRealtimeMode.connecting;
        _notifySafe();
      }
      return;
    }

    if (state == WsConnectionState.reconnecting ||
        state == WsConnectionState.disconnected) {
      _wsConnectionGeneration++;
      _wsJoinedCurrentGroup = false;
      _isSynchronizingSnapshot = false;
      _activeJoinSyncCycleId = null;
      _syncRetryCount = 0;
      _snapshotRequiredRetryCount = 0;
      _syncBuffer.clear();
      _syncBufferOverflow = false;

      if (_phase == GroupLocationsPhase.sessionExpired ||
          _phase == GroupLocationsPhase.noActiveGroup) {
        return;
      }

      // FIX 07.4 (ưu tiên quyền riêng tư): xóa marker từ xa khi WS mất kết nối chưa xác minh lại,
      // chỉ hiển thị lại sau khi REST fallback trả về snapshot hợp lệ.
      _locations = const <GroupMemberLocation>[];
      _realtimeMode = state == WsConnectionState.reconnecting
          ? GroupRealtimeMode.reconnecting
          : GroupRealtimeMode.pollingFallback;
      _notifySafe();

      if (!isRateLimitedCooldownActive) {
        if (_inFlightFetch == null) {
          unawaited(fetchSnapshot());
        } else {
          _scheduleNextPoll(delay: pollingInterval, generation: _generation);
        }
      }
    }
  }

  void _handleWsIncomingEvent(WsIncomingEvent raw) {
    if (_disposed || !_isActive) return;
    final gid = _groupId;

    if (raw.type == 'joined_group' && raw.payload['group_id'] == gid) {
      _wsConnectionGeneration++;
      _wsJoinedCurrentGroup = true;
      _syncRetryCount = 0;
      _snapshotRequiredRetryCount = 0;
      _startPostJoinSyncCycle();
      return;
    }

    if (raw.type == 'error') {
      final code = raw.payload['code'];
      if (code == 'SESSION_EXPIRED') {
        clearSession(nextPhase: GroupLocationsPhase.sessionExpired);
        onSessionExpired?.call();
        return;
      }
      if (code == 'FORBIDDEN_GROUP' && raw.payload['group_id'] == gid) {
        clearSession(nextPhase: GroupLocationsPhase.noActiveGroup);
        return;
      }
      return;
    }

    final parsed = LocationRealtimeEvent.tryParse(raw.payload);
    if (parsed == null) return;
    if (parsed is LocationUpdatedEvent) {
      applyLocationUpdate(parsed);
    } else if (parsed is LocationRevokedEvent) {
      applyLocationRevoke(parsed);
    } else if (parsed is LocationSnapshotRequiredEvent) {
      if (parsed.groupId == gid) {
        _requestBoundedSnapshotResync();
      }
    }
  }

  /// FIX 08.1.3: Gộp các sự kiện `location.snapshot_required` trùng nhau, áp dụng backoff
  /// có giới hạn (không dùng `Duration.zero`) và chuyển sang `pollingFallback` nếu vượt ngưỡng.
  void _requestBoundedSnapshotResync() {
    if (_disposed || !_isActive) return;
    if (_isSynchronizingSnapshot || _inFlightFetch != null) {
      _pendingSnapshotRequired = true;
      return;
    }
    if (_pollTimer != null &&
        _realtimeMode == GroupRealtimeMode.synchronizing) {
      // Đã có timer retry chờ backoff -> gộp sự kiện trùng, không tạo timer/HTTP thứ hai.
      return;
    }
    _syncRetryCount++;
    _snapshotRequiredRetryCount++;
    if (_syncRetryCount > maxSyncRetries ||
        _snapshotRequiredRetryCount > maxSyncRetries) {
      _isSynchronizingSnapshot = false;
      _activeJoinSyncCycleId = null;
      _realtimeMode = GroupRealtimeMode.pollingFallback;
      _notifySafe();
      _scheduleNextPoll(delay: pollingInterval, generation: _generation);
      return;
    }
    final delay = isRateLimitedCooldownActive
        ? Duration(
            milliseconds: (_rateLimitedUntilMonotonicMs! - _monotonicMs())
                .clamp(1, 300000),
          )
        : _nextBackoffDelay();
    if (_canRetryPostJoinSync()) {
      _realtimeMode = GroupRealtimeMode.synchronizing;
      _notifySafe();
      _scheduleOverflowResync(
        delay: delay,
        generation: _generation,
        wsConnGen: _wsConnectionGeneration,
      );
    } else {
      _scheduleNextPoll(delay: delay, generation: _generation);
    }
  }

  bool _rememberEventId(String eventId) {
    if (_seenEventIds.contains(eventId)) return false;
    _seenEventIds.add(eventId);
    while (_seenEventIds.length > maxSeenEventIds) {
      _seenEventIds.remove(_seenEventIds.first);
    }
    return true;
  }

  /// FIX 07.3: Thời gian máy chủ ước tính trong cùng phiên không bao giờ chạy lùi
  /// khi nhận sự kiện đến muộn (so sánh với `estimatedServerNowUtc`, không chỉ `_anchorServerUtc`).
  void _updateServerTimeAnchor(DateTime serverTimeUtc) {
    final utc = serverTimeUtc.toUtc();
    if (utc.year < 2020 || utc.year > 2100) {
      return;
    }
    if (_anchorServerUtc != null && _anchorMonotonicMs != null) {
      final currentEstimated = estimatedServerNowUtc;
      if (utc.isBefore(currentEstimated)) {
        return;
      }
    }
    _anchorServerUtc = utc;
    _anchorMonotonicMs = _monotonicMs();
  }

  List<GroupMemberLocation> _sortUnmodifiable(
    Iterable<GroupMemberLocation> items,
  ) {
    final sorted = items.toList()
      ..sort((a, b) {
        final roleCmp = a.role.sortPriority.compareTo(b.role.sortPriority);
        if (roleCmp != 0) return roleCmp;
        return b.receivedAtUtc.compareTo(a.receivedAtUtc);
      });
    return List<GroupMemberLocation>.unmodifiable(sorted);
  }

  Duration? _handleApiError(LocationApiException e) {
    _errorCode = e.code;
    switch (e.kind) {
      case LocationApiErrorKind.unauthorized:
        _locations = const <GroupMemberLocation>[];
        _lastSyncedAtUtc = null;
        _errorMessage = e.message;
        _isActive = false;
        _wsJoinedCurrentGroup = false;
        _activeJoinSyncCycleId = null;
        _cancelExpirationTimer();
        _detachRealtimeListeners(disconnectTransport: true);
        _realtimeMode = GroupRealtimeMode.sessionExpired;
        _setPhase(GroupLocationsPhase.sessionExpired);
        onSessionExpired?.call();
        return null;
      case LocationApiErrorKind.forbidden:
        _locations = const <GroupMemberLocation>[];
        _lastSyncedAtUtc = null;
        _errorMessage = e.message;
        _isActive = false;
        _wsJoinedCurrentGroup = false;
        _activeJoinSyncCycleId = null;
        _cancelExpirationTimer();
        _detachRealtimeListeners(disconnectTransport: true);
        _realtimeMode = GroupRealtimeMode.noActiveGroup;
        _setPhase(GroupLocationsPhase.noActiveGroup);
        return null;
      case LocationApiErrorKind.network:
      case LocationApiErrorKind.timeout:
        _locations = const <GroupMemberLocation>[];
        _errorMessage =
            'Mất kết nối mạng – không thể cập nhật vị trí thành viên.';
        _realtimeMode = GroupRealtimeMode.offline;
        _setPhase(GroupLocationsPhase.offline);
        return _nextBackoffDelay();
      case LocationApiErrorKind.rateLimited:
        final waitSec = (e.retryAfterSeconds ?? 15).clamp(1, 300);
        _rateLimitedUntilMonotonicMs = _monotonicMs() + (waitSec * 1000);
        _errorMessage =
            'Tải vị trí hơi nhanh, tự động thử lại sau ${waitSec}s.';
        expireLocations();
        if (_realtimeMode != GroupRealtimeMode.realtime) {
          _realtimeMode = GroupRealtimeMode.error;
        }
        _setPhase(GroupLocationsPhase.error);
        return Duration(seconds: waitSec);
      case LocationApiErrorKind.validation:
      case LocationApiErrorKind.sharingDisabled:
      case LocationApiErrorKind.consentVersionMismatch:
      case LocationApiErrorKind.sharingStateConflict:
      case LocationApiErrorKind.server:
        _errorMessage = e.message;
        expireLocations();
        if (_realtimeMode != GroupRealtimeMode.realtime) {
          _realtimeMode = GroupRealtimeMode.error;
        }
        _setPhase(GroupLocationsPhase.error);
        return _nextBackoffDelay();
    }
  }

  Duration _nextBackoffDelay() {
    if (retryBackoffDelays.isEmpty) return pollingInterval;
    final idx = _backoffAttempt.clamp(0, retryBackoffDelays.length - 1);
    _backoffAttempt++;
    return retryBackoffDelays[idx];
  }

  void _scheduleNextPoll({required Duration delay, required int generation}) {
    _cancelPollTimer();
    if (_disposed || !_isActive || generation != _generation) return;
    _lastScheduledDelay = delay;
    _pollTimer = Timer(delay, () {
      _pollTimer = null;
      if (_disposed || !_isActive || generation != _generation) return;
      unawaited(fetchSnapshot());
    });
  }

  void _startExpirationTimer() {
    if (_expirationTimer != null || _disposed) return;
    _expirationTimer = Timer.periodic(expirationCheckInterval, (_) {
      if (_disposed) return;
      expireLocations();
    });
  }

  void _cancelPollTimer() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  void _cancelExpirationTimer() {
    _expirationTimer?.cancel();
    _expirationTimer = null;
  }

  bool _isValidContext({
    required int generation,
    required int userId,
    required int groupId,
  }) {
    if (_disposed || generation != _generation || _groupId != groupId) {
      return false;
    }
    final current = _auth.currentSession;
    return current != null && current.userId == userId;
  }

  void _setPhase(GroupLocationsPhase next) {
    _phase = next;
    _notifySafe();
  }

  void _notifySafe() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _isActive = false;
    _wsJoinedCurrentGroup = false;
    _activeJoinSyncCycleId = null;
    _generation++;
    _wsConnectionGeneration++;
    _cancelPollTimer();
    _cancelExpirationTimer();
    _detachRealtimeListeners(disconnectTransport: true);
    _inFlightFetch = null;
    _inFlightSyncCycleId = null;
    super.dispose();
  }
}
