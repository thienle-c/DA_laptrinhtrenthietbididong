import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../thien/contracts/thien_integrations.dart';
import '../models/group_member_location.dart';
import '../models/location_sharing_models.dart';
import '../services/location_api_service.dart';

/// Trạng thái tải và đồng bộ danh sách vị trí đoàn (PROMPT 05 — REST API Polling).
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

/// Điều phối tải, kiểm tra TTL, quyền riêng tư và REST API polling vị trí thành viên đoàn.
///
/// Thiết kế tách biệt rõ các hook (`fetchSnapshot`, `validateLocations`, `applySnapshot`,
/// `removeMarker`, `clearSession`, `expireLocations`) để sẵn sàng tích hợp WebSocket ở PROMPT 06.
/// Không lưu lịch sử vị trí thành viên vào SQLite.
class GroupLocationsController extends ChangeNotifier {
  GroupLocationsController({
    required AuthSessionProvider authProvider,
    required LocationApiService apiService,
    int? initialGroupId,
    this.pollingInterval = const Duration(seconds: 10),
    this.expirationCheckInterval = const Duration(seconds: 2),
    this.defaultTtlSeconds = 180,
    this.maxFutureSkewSeconds = 60,
    this.retryBackoffDelays = const [
      Duration(seconds: 5),
      Duration(seconds: 10),
      Duration(seconds: 20),
      Duration(seconds: 40),
    ],
    DateTime Function()? clockUtc,
    this.onSessionExpired,
  }) : _auth = authProvider,
       _api = apiService,
       _groupId = initialGroupId,
       _locationTtlSeconds = defaultTtlSeconds,
       _clockUtc = clockUtc ?? (() => DateTime.now().toUtc());

  final AuthSessionProvider _auth;
  final LocationApiService _api;
  final Duration pollingInterval;
  final Duration expirationCheckInterval;
  final int defaultTtlSeconds;
  final int maxFutureSkewSeconds;
  final List<Duration> retryBackoffDelays;
  final DateTime Function() _clockUtc;
  final VoidCallback? onSessionExpired;

  int? _groupId;
  int? _boundUserId;
  GroupLocationsPhase _phase = GroupLocationsPhase.idle;
  List<GroupMemberLocation> _locations = const <GroupMemberLocation>[];
  DateTime? _lastSyncedAtUtc;
  Duration _serverClockOffset = Duration.zero;
  int _locationTtlSeconds;
  String? _errorMessage;
  String? _errorCode;
  bool _isRefreshing = false;
  bool _isActive = false;
  bool _disposed = false;
  int _generation = 0;
  int _backoffAttempt = 0;
  Duration? _lastScheduledDelay;

  Timer? _pollTimer;
  Timer? _expirationTimer;
  Future<void>? _inFlightFetch;

  int? get groupId => _groupId;
  int? get currentUserId => _auth.currentSession?.userId;
  GroupLocationsPhase get phase => _phase;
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
  Duration? get lastScheduledDelay => _lastScheduledDelay;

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

  /// Thời điểm máy chủ ước lượng tại hiện tại dựa trên `server_time_utc` gần nhất.
  DateTime get estimatedServerNowUtc =>
      _clockUtc().toUtc().add(_serverClockOffset);

  String get statusLabel => switch (_phase) {
    GroupLocationsPhase.idle => 'Chưa đồng bộ vị trí đoàn',
    GroupLocationsPhase.loading => 'Đang tải vị trí đoàn...',
    GroupLocationsPhase.ready => 'Đang đồng bộ vị trí đoàn (định kỳ)',
    GroupLocationsPhase.empty => 'Chưa có thành viên nào chia sẻ vị trí',
    GroupLocationsPhase.noActiveGroup => 'Bạn chưa thuộc đoàn đang hoạt động',
    GroupLocationsPhase.offline =>
      'Mất kết nối – không thể cập nhật vị trí thành viên',
    GroupLocationsPhase.sessionExpired => 'Phiên đăng nhập đã hết hạn',
    GroupLocationsPhase.error =>
      _errorMessage ?? 'Không thể tải danh sách vị trí đoàn',
  };

  /// Kích hoạt polling khi màn hình bản đồ đang hiển thị ở foreground.
  Future<void> startPolling() {
    if (_disposed) return Future<void>.value();
    if (_isActive && (_inFlightFetch != null || _pollTimer != null)) {
      return _inFlightFetch ?? Future<void>.value();
    }
    _isActive = true;
    _startExpirationTimer();
    return fetchSnapshot();
  }

  /// Dừng polling khi rời màn hình bản đồ, chuyển tab hoặc xuống nền.
  void stopPolling() {
    if (_disposed) return;
    _isActive = false;
    _generation++;
    _cancelPollTimer();
    _cancelExpirationTimer();
    _inFlightFetch = null;
    _isRefreshing = false;
  }

  void onAppPaused() {
    stopPolling();
  }

  Future<void> onAppResumed() {
    if (_disposed) return Future<void>.value();
    expireLocations();
    return startPolling();
  }

  /// Làm mới thủ công: phối hợp an toàn với request đang chạy (không gửi chồng chéo).
  Future<void> refresh() {
    if (_disposed) return Future<void>.value();
    if (_inFlightFetch != null) {
      return _inFlightFetch!;
    }
    _cancelPollTimer();
    _backoffAttempt = 0;
    return fetchSnapshot(manual: true);
  }

  /// Chuyển đoàn: xóa ngay dữ liệu cũ, dừng polling phiên cũ, vô hiệu hóa request đang chờ.
  Future<void> switchGroup(int? newGroupId) {
    if (_disposed) return Future<void>.value();
    if (_groupId == newGroupId &&
        _boundUserId == _auth.currentSession?.userId) {
      return Future<void>.value();
    }
    _groupId = newGroupId;
    _boundUserId = _auth.currentSession?.userId;
    _generation++;
    _cancelPollTimer();
    _inFlightFetch = null;
    _locations = const <GroupMemberLocation>[];
    _lastSyncedAtUtc = null;
    _serverClockOffset = Duration.zero;
    _locationTtlSeconds = defaultTtlSeconds;
    _errorMessage = null;
    _errorCode = null;
    _backoffAttempt = 0;
    _isRefreshing = false;

    if (newGroupId == null || newGroupId <= 0) {
      _setPhase(GroupLocationsPhase.noActiveGroup);
      return Future<void>.value();
    }

    if (_isActive) {
      return fetchSnapshot();
    }
    _setPhase(GroupLocationsPhase.idle);
    return Future<void>.value();
  }

  /// Gọi khi đăng xuất hoặc đổi tài khoản: xóa sạch marker từ xa và dừng mọi timer/request cũ.
  void clearSession({
    GroupLocationsPhase nextPhase = GroupLocationsPhase.idle,
  }) {
    _generation++;
    _isActive = false;
    _cancelPollTimer();
    _cancelExpirationTimer();
    _inFlightFetch = null;
    _isRefreshing = false;
    _locations = const <GroupMemberLocation>[];
    _lastSyncedAtUtc = null;
    _serverClockOffset = Duration.zero;
    _locationTtlSeconds = defaultTtlSeconds;
    _errorMessage = null;
    _errorCode = null;
    _backoffAttempt = 0;
    _boundUserId = _auth.currentSession?.userId;
    _setPhase(nextPhase);
  }

  /// Tải snapshot vị trí đoàn từ PHP REST API (hook chính cho polling và refresh).
  Future<void> fetchSnapshot({bool manual = false}) {
    if (_disposed) return Future<void>.value();
    if (_inFlightFetch != null) {
      return _inFlightFetch!;
    }

    final session = _auth.currentSession;
    if (session == null || session.accessToken.trim().isEmpty) {
      clearSession(nextPhase: GroupLocationsPhase.sessionExpired);
      return Future<void>.value();
    }

    // Nếu tài khoản đã đổi kể từ lần đồng bộ trước -> xóa sạch dữ liệu cũ ngay lập tức.
    if (_boundUserId != null && _boundUserId != session.userId) {
      _locations = const <GroupMemberLocation>[];
      _lastSyncedAtUtc = null;
      _serverClockOffset = Duration.zero;
      _backoffAttempt = 0;
    }
    _boundUserId = session.userId;

    final gid = _groupId;
    if (gid == null || gid <= 0) {
      _locations = const <GroupMemberLocation>[];
      _lastSyncedAtUtc = null;
      _cancelPollTimer();
      _setPhase(GroupLocationsPhase.noActiveGroup);
      return Future<void>.value();
    }

    final gen = _generation;
    _cancelPollTimer();

    if (_lastSyncedAtUtc == null && _locations.isEmpty && !manual) {
      _phase = GroupLocationsPhase.loading;
    }
    _isRefreshing = true;
    _notifySafe();

    final future = _executeFetch(
      gen: gen,
      userId: session.userId,
      groupId: gid,
    );
    _inFlightFetch = future;
    return future;
  }

  Future<void> _executeFetch({
    required int gen,
    required int userId,
    required int groupId,
  }) async {
    Duration? nextDelay;
    try {
      final snapshot = await _api.getGroupLocations(groupId: groupId);
      if (!_isValidContext(generation: gen, userId: userId, groupId: groupId)) {
        return;
      }

      if (snapshot.groupId != groupId) {
        _errorCode = 'GROUP_MISMATCH';
        _errorMessage = 'Phản hồi vị trí không khớp đoàn đang xem.';
        _locations = const <GroupMemberLocation>[];
        _setPhase(GroupLocationsPhase.error);
        nextDelay = _nextBackoffDelay();
        return;
      }

      _backoffAttempt = 0;
      applySnapshot(snapshot);
      nextDelay = pollingInterval;
    } on LocationApiException catch (e) {
      if (!_isValidContext(generation: gen, userId: userId, groupId: groupId)) {
        return;
      }
      nextDelay = _handleApiError(e);
    } catch (_) {
      if (!_isValidContext(generation: gen, userId: userId, groupId: groupId)) {
        return;
      }
      _errorCode = 'UNEXPECTED_ERROR';
      _errorMessage = 'Không thể tải danh sách vị trí đoàn.';
      expireLocations();
      _setPhase(GroupLocationsPhase.error);
      nextDelay = _nextBackoffDelay();
    } finally {
      if (!_disposed && gen == _generation) {
        _isRefreshing = false;
        _inFlightFetch = null;
        _notifySafe();
        if (_isActive && nextDelay != null) {
          _scheduleNextPoll(delay: nextDelay, generation: gen);
        }
      }
    }
  }

  /// Kiểm tra hợp lệ danh sách vị trí theo đoàn, TTL và chống trùng `userId` (sẵn sàng cho WS).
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
      if (existing == null ||
          loc.capturedAtUtc.isAfter(existing.capturedAtUtc) ||
          (loc.capturedAtUtc.isAtSameMomentAs(existing.capturedAtUtc) &&
              loc.receivedAtUtc.isAfter(existing.receivedAtUtc))) {
        byUser[loc.userId] = loc;
      }
    }

    final sorted = byUser.values.toList()
      ..sort((a, b) {
        final roleCmp = a.role.sortPriority.compareTo(b.role.sortPriority);
        if (roleCmp != 0) return roleCmp;
        return b.receivedAtUtc.compareTo(a.receivedAtUtc);
      });
    return List<GroupMemberLocation>.unmodifiable(sorted);
  }

  /// Thay thế toàn bộ snapshot hiện tại (xóa marker không còn trong snapshot mới).
  void applySnapshot(GroupLocationsSnapshot snapshot) {
    if (_disposed || _groupId != snapshot.groupId) return;

    final localNowUtc = _clockUtc().toUtc();
    _serverClockOffset = snapshot.serverTimeUtc.toUtc().difference(localNowUtc);
    _locationTtlSeconds = snapshot.locationTtlSeconds;
    _lastSyncedAtUtc = snapshot.serverTimeUtc.toUtc();
    _errorMessage = null;
    _errorCode = null;

    _locations = validateLocations(
      snapshot.locations,
      groupId: snapshot.groupId,
      referenceServerUtc: snapshot.serverTimeUtc.toUtc(),
      ttlSeconds: snapshot.locationTtlSeconds,
    );

    _phase = _locations.isEmpty
        ? GroupLocationsPhase.empty
        : GroupLocationsPhase.ready;
    _notifySafe();
  }

  /// Xóa một marker cụ thể khỏi bản đồ (hook cho sự kiện thu hồi / rời đoàn ở PROMPT 06).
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

  /// Loại bỏ các marker đã vượt quá TTL ngay cả khi chưa nhận được snapshot mới.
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

  Duration? _handleApiError(LocationApiException e) {
    _errorCode = e.code;
    switch (e.kind) {
      case LocationApiErrorKind.unauthorized:
        _locations = const <GroupMemberLocation>[];
        _lastSyncedAtUtc = null;
        _errorMessage = e.message;
        _isActive = false;
        _cancelExpirationTimer();
        _setPhase(GroupLocationsPhase.sessionExpired);
        onSessionExpired?.call();
        return null;
      case LocationApiErrorKind.forbidden:
        _locations = const <GroupMemberLocation>[];
        _lastSyncedAtUtc = null;
        _errorMessage = e.message;
        _isActive = false;
        _cancelExpirationTimer();
        _setPhase(GroupLocationsPhase.noActiveGroup);
        return null;
      case LocationApiErrorKind.network:
      case LocationApiErrorKind.timeout:
        // Ưu tiên quyền riêng tư: ẩn marker từ xa ngay khi mất kết nối.
        _locations = const <GroupMemberLocation>[];
        _errorMessage =
            'Mất kết nối mạng – không thể cập nhật vị trí thành viên.';
        _setPhase(GroupLocationsPhase.offline);
        return _nextBackoffDelay();
      case LocationApiErrorKind.rateLimited:
        final waitSec = (e.retryAfterSeconds ?? 15).clamp(1, 300);
        _errorMessage =
            'Tải vị trí hơi nhanh, tự động thử lại sau ${waitSec}s.';
        expireLocations();
        _setPhase(GroupLocationsPhase.error);
        return Duration(seconds: waitSec);
      case LocationApiErrorKind.validation:
      case LocationApiErrorKind.sharingDisabled:
      case LocationApiErrorKind.consentVersionMismatch:
      case LocationApiErrorKind.server:
        _errorMessage = e.message;
        expireLocations();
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
    _generation++;
    _cancelPollTimer();
    _cancelExpirationTimer();
    _inFlightFetch = null;
    super.dispose();
  }
}
