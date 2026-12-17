import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../../thien/contracts/thien_integrations.dart';
import '../models/location_sharing_models.dart';
import '../models/personal_location.dart';
import '../services/location_api_service.dart';
import '../services/pending_revoke_store.dart';
import '../services/personal_gps_service.dart';

/// Các trạng thái đầy đủ của luồng chia sẻ vị trí GPS theo đoàn (Prompt 04 / 04.1).
enum LocationSharingPhase {
  loading,
  disabled,
  enabling,
  activeWaitingGps,
  activeSharing,
  activeGpsInterrupted,
  disabling,
  pendingServerDisable,
  noGpsPermission,
  noActiveGroup,
  sessionExpired,
  error,
}

/// Điều phối toàn bộ trạng thái chia sẻ vị trí, `consent_version`, tuần tự hóa thao tác,
/// vòng đời foreground cấp ứng dụng, pending revoke bền vững và chống race condition.
class LocationSharingController extends ChangeNotifier {
  LocationSharingController({
    required AuthSessionProvider authProvider,
    required LocationApiService apiService,
    required PersonalGpsService gpsService,
    PendingRevokeStore? pendingRevokeStore,
    int? initialGroupId,
    this.updateInterval = const Duration(seconds: 15),
    this.minDistanceMeters = 10.0,
    this.ttlSeconds = 180,
    this.maxFutureSkewSeconds = 60,
    this.pendingRevokeRetryDelays = const [
      Duration(seconds: 5),
      Duration(seconds: 10),
      Duration(seconds: 20),
      Duration(seconds: 40),
    ],
    DateTime Function()? clockUtc,
    VoidCallback? onSessionExpired,
  }) : _auth = authProvider,
       _api = apiService,
       _gps = gpsService,
       _pendingRevokeStore = pendingRevokeStore ?? InMemoryPendingRevokeStore(),
       _groupId = initialGroupId,
       _clockUtc = clockUtc ?? (() => DateTime.now().toUtc()),
       _sessionExpiredCallback = onSessionExpired;

  final AuthSessionProvider _auth;
  final LocationApiService _api;
  final PersonalGpsService _gps;
  final PendingRevokeStore _pendingRevokeStore;
  final Duration updateInterval;
  final double minDistanceMeters;
  final int ttlSeconds;
  final int maxFutureSkewSeconds;
  final List<Duration> pendingRevokeRetryDelays;
  final DateTime Function() _clockUtc;
  final VoidCallback? _sessionExpiredCallback;

  static const Distance _distance = Distance();

  int? _groupId;
  LocationSharingPhase _phase = LocationSharingPhase.loading;
  LocationSharingState? _serverState;
  DateTime? _lastConfirmedServerAtUtc;
  PersonalLocation? _lastSentLocation;
  DateTime? _lastSendAttemptAtUtc;
  DateTime? _rateLimitUntilUtc;
  String? _statusDetail;
  LocationErrorType? _gpsErrorType;

  int _generation = 0;
  int _sendToken = 0;
  bool _disposed = false;
  bool _isLoggingOut = false;
  bool _isSendingLocation = false;
  bool _isPollingSample = false;
  bool _isPausedInBackground = false;
  int _pendingRevokeRetryAttempt = 0;
  final Set<String> _possiblyEnabledTargets = <String>{};
  Future<void> _stateQueue = Future<void>.value();
  StreamSubscription<PersonalLocation>? _gpsSubscription;
  Timer? _heartbeatTimer;
  Timer? _pendingRevokeRetryTimer;

  static String _targetKey(int userId, int groupId) => '$userId:$groupId';

  int? get groupId => _groupId;
  int? get currentUserId => _auth.currentSession?.userId;
  int get contextGeneration => _generation;
  bool get isPausedInBackground => _isPausedInBackground;
  LocationSharingPhase get phase => _phase;
  LocationSharingState? get serverState => _serverState;
  int get consentVersion => _serverState?.consentVersion ?? 0;
  bool get isServerSharingEnabled => _serverState?.isEnabled ?? false;
  DateTime? get lastConfirmedServerAtUtc => _lastConfirmedServerAtUtc;
  PersonalLocation? get lastConfirmedLocation => _lastSentLocation;
  String? get statusDetail => _statusDetail;
  LocationErrorType? get gpsErrorType => _gpsErrorType;
  bool get isBusy =>
      _phase == LocationSharingPhase.loading ||
      _phase == LocationSharingPhase.enabling ||
      _phase == LocationSharingPhase.disabling;

  bool get switchValue =>
      _phase == LocationSharingPhase.enabling ||
      _phase == LocationSharingPhase.activeWaitingGps ||
      _phase == LocationSharingPhase.activeSharing ||
      _phase == LocationSharingPhase.activeGpsInterrupted;

  bool get hasActiveTimer => _heartbeatTimer != null;
  bool get hasActiveSubscription => _gpsSubscription != null;
  bool get hasPendingRevokeRetryTimer => _pendingRevokeRetryTimer != null;

  String get statusLabel => switch (_phase) {
    LocationSharingPhase.loading => 'Đang tải trạng thái chia sẻ...',
    LocationSharingPhase.disabled => 'Chưa chia sẻ vị trí',
    LocationSharingPhase.enabling => 'Đang bật chia sẻ...',
    LocationSharingPhase.activeWaitingGps => 'Đang chờ vị trí GPS',
    LocationSharingPhase.activeSharing => 'Đang chia sẻ vị trí với đoàn',
    LocationSharingPhase.activeGpsInterrupted =>
      _statusDetail ?? 'Mất kết nối – tạm dừng cập nhật',
    LocationSharingPhase.disabling => 'Đang tắt chia sẻ...',
    LocationSharingPhase.pendingServerDisable =>
      'Đã dừng gửi vị trí, đang chờ xác nhận tắt',
    LocationSharingPhase.noGpsPermission =>
      _gpsErrorType == LocationErrorType.serviceDisabled
          ? 'Vui lòng bật GPS'
          : 'Chưa cấp quyền GPS',
    LocationSharingPhase.noActiveGroup => 'Bạn chưa thuộc đoàn đang hoạt động',
    LocationSharingPhase.sessionExpired => 'Phiên đăng nhập đã hết hạn',
    LocationSharingPhase.error =>
      _statusDetail ?? 'Không thể kết nối máy chủ chia sẻ vị trí',
  };

  /// Tuần tự hóa mọi thao tác thay đổi trạng thái chia sẻ để tránh race condition.
  Future<void> _enqueueStateOp(Future<void> Function() action) {
    final next = _stateQueue.then((_) => action());
    _stateQueue = next.catchError((_) {});
    return next;
  }

  /// Khởi tạo và đồng bộ trạng thái từ máy chủ (ưu tiên xử lý pending revoke trước).
  Future<void> initialize() {
    if (_disposed) return Future<void>.value();
    final gen = ++_generation;
    _stopGpsTracking();
    _cancelPendingRevokeRetry();

    return _enqueueStateOp(() => _initializeInternal(gen));
  }

  Future<void> _initializeInternal(int gen) async {
    if (_disposed || gen != _generation) return;

    final session = _auth.currentSession;
    if (session == null || session.accessToken.trim().isEmpty) {
      _serverState = null;
      _setState(LocationSharingPhase.sessionExpired);
      return;
    }

    final gid = _groupId;
    if (gid == null || gid <= 0) {
      _serverState = null;
      _setState(LocationSharingPhase.noActiveGroup);
      return;
    }

    _setState(LocationSharingPhase.loading);

    final hasPending = await _safeHasPendingRevoke(
      userId: session.userId,
      groupId: gid,
    );
    if (!_isValidContext(
      generation: gen,
      userId: session.userId,
      groupId: gid,
    )) {
      return;
    }

    if (hasPending) {
      await _flushPendingRevoke(
        userId: session.userId,
        groupId: gid,
        generation: gen,
      );
      return;
    }

    await _syncFromServer(
      userId: session.userId,
      groupId: gid,
      generation: gen,
    );
  }

  /// Đổi đoàn hiện tại: dừng ngay GPS, xóa toàn bộ trạng thái/consent_version/rate limit cũ.
  Future<void> switchGroup(int? newGroupId) {
    if (_disposed || _groupId == newGroupId) return Future<void>.value();
    _groupId = newGroupId;
    final gen = ++_generation;
    _stopGpsTracking();
    _cancelPendingRevokeRetry();
    _serverState = null;
    _lastConfirmedServerAtUtc = null;
    _lastSentLocation = null;
    _lastSendAttemptAtUtc = null;
    _rateLimitUntilUtc = null;
    _statusDetail = null;
    _gpsErrorType = null;
    _pendingRevokeRetryAttempt = 0;

    return _enqueueStateOp(() => _initializeInternal(gen));
  }

  /// Bật chia sẻ vị trí theo luồng tuần tự an toàn.
  Future<void> enableSharing() {
    if (_disposed || _isLoggingOut) return Future<void>.value();
    final gen = ++_generation;
    return _enqueueStateOp(() => _enableSharingInternal(gen));
  }

  Future<void> _enableSharingInternal(int gen) async {
    if (_disposed || _isLoggingOut || gen != _generation) return;

    final session = _auth.currentSession;
    if (session == null || session.accessToken.trim().isEmpty) {
      _setState(LocationSharingPhase.sessionExpired);
      _sessionExpiredCallback?.call();
      return;
    }

    final gid = _groupId;
    if (gid == null || gid <= 0) {
      _setState(LocationSharingPhase.noActiveGroup);
      return;
    }

    // Không tự bật lại chia sẻ nếu vẫn còn yêu cầu thu hồi chưa được máy chủ xác nhận.
    final hasPending = await _safeHasPendingRevoke(
      userId: session.userId,
      groupId: gid,
    );
    if (!_isValidContext(
      generation: gen,
      userId: session.userId,
      groupId: gid,
    )) {
      return;
    }
    if (hasPending) {
      await _flushPendingRevoke(
        userId: session.userId,
        groupId: gid,
        generation: gen,
      );
      if (!_isValidContext(
            generation: gen,
            userId: session.userId,
            groupId: gid,
          ) ||
          _phase == LocationSharingPhase.pendingServerDisable) {
        return;
      }
    }

    _stopGpsTracking();
    _cancelPendingRevokeRetry();
    _gpsErrorType = null;
    _statusDetail = null;
    _setState(LocationSharingPhase.enabling);

    final initialFix = await _gps.getCurrentLocation();
    if (!_isValidContext(
      generation: gen,
      userId: session.userId,
      groupId: gid,
    )) {
      return;
    }

    if (!initialFix.isSuccess || initialFix.location == null) {
      _gpsErrorType = initialFix.errorType;
      _statusDetail = initialFix.errorMessage;
      if (initialFix.errorType == LocationErrorType.serviceDisabled ||
          initialFix.errorType == LocationErrorType.permissionDenied ||
          initialFix.errorType == LocationErrorType.permissionDeniedForever) {
        _setState(LocationSharingPhase.noGpsPermission);
      } else {
        _setState(LocationSharingPhase.error);
      }
      return;
    }

    if (_isLoggingOut) return;

    // FIX 08.1.2: Không gửi request bật nếu chưa có state_revision hợp lệ từ máy chủ.
    if (_serverState == null || _serverState!.groupId != gid) {
      try {
        final preSync = await _api.getSharingState(groupId: gid);
        if (!_isValidContext(
          generation: gen,
          userId: session.userId,
          groupId: gid,
        )) {
          return;
        }
        if (preSync.groupId != gid) {
          _statusDetail = 'Phản hồi máy chủ không khớp đoàn hiện tại.';
          _setState(LocationSharingPhase.error);
          return;
        }
        _serverState = preSync;
      } on LocationApiException catch (e) {
        if (!_isValidContext(
          generation: gen,
          userId: session.userId,
          groupId: gid,
        )) {
          return;
        }
        _handleApiError(e, whileSharing: false);
        return;
      }
    }

    final expectedRev = _serverState?.stateRevision;
    if (expectedRev == null || expectedRev < 0) {
      _statusDetail = 'Chưa đồng bộ được phiên bản trạng thái chia sẻ.';
      _setState(LocationSharingPhase.error);
      return;
    }

    final targetKey = _targetKey(session.userId, gid);
    _possiblyEnabledTargets.add(targetKey);
    try {
      final state = await _api.setSharingEnabled(
        groupId: gid,
        isEnabled: true,
        expectedStateRevision: expectedRev,
      );
      if (!state.isEnabled) {
        _possiblyEnabledTargets.remove(targetKey);
      }
      if (!_isValidContext(
        generation: gen,
        userId: session.userId,
        groupId: gid,
      )) {
        return;
      }
      if (state.groupId != gid) {
        _statusDetail = 'Phản hồi máy chủ không khớp đoàn hiện tại.';
        _setState(LocationSharingPhase.error);
        return;
      }

      _serverState = state;
      _lastConfirmedServerAtUtc = null;
      _lastSentLocation = null;
      _lastSendAttemptAtUtc = null;
      _rateLimitUntilUtc = null;

      if (!state.isEnabled || state.consentVersion < 1) {
        _possiblyEnabledTargets.remove(targetKey);
        _setState(LocationSharingPhase.disabled);
        return;
      }

      _setState(LocationSharingPhase.activeWaitingGps);
      _startForegroundGpsLoop(
        userId: session.userId,
        groupId: gid,
        generation: gen,
      );

      final firstLoc = initialFix.location!;
      final consentTime = state.consentUpdatedAtUtc;
      if (consentTime != null &&
          firstLoc.capturedAt.toUtc().isBefore(consentTime)) {
        final freshFix = await _gps.getCurrentLocation();
        if (!_isValidContext(
          generation: gen,
          userId: session.userId,
          groupId: gid,
        )) {
          return;
        }
        if (freshFix.isSuccess && freshFix.location != null) {
          await _maybeSendLocation(
            location: freshFix.location!,
            userId: session.userId,
            groupId: gid,
            generation: gen,
            force: true,
          );
        } else {
          _gpsErrorType = freshFix.errorType;
          _statusDetail =
              freshFix.errorMessage ?? 'Đang chờ vị trí GPS hợp lệ.';
          _setState(LocationSharingPhase.activeGpsInterrupted);
        }
      } else {
        await _maybeSendLocation(
          location: firstLoc,
          userId: session.userId,
          groupId: gid,
          generation: gen,
          force: true,
        );
      }
    } on LocationApiException catch (e) {
      if (e.kind == LocationApiErrorKind.unauthorized ||
          e.kind == LocationApiErrorKind.forbidden ||
          e.kind == LocationApiErrorKind.validation) {
        _possiblyEnabledTargets.remove(targetKey);
      }
      if (!_isValidContext(
        generation: gen,
        userId: session.userId,
        groupId: gid,
      )) {
        return;
      }
      if (e.kind == LocationApiErrorKind.sharingStateConflict) {
        // FIX 08.1.2: Khi gặp 409 SHARING_STATE_CONFLICT, không tự lấy revision mới để bật lại;
        // đồng bộ trạng thái thật và yêu cầu người dùng xác nhận lại nếu muốn bật.
        await _syncFromServer(
          userId: session.userId,
          groupId: gid,
          generation: gen,
        );
        if (_isValidContext(
              generation: gen,
              userId: session.userId,
              groupId: gid,
            ) &&
            !isServerSharingEnabled) {
          _statusDetail = 'Trạng thái chia sẻ đã thay đổi trên máy chủ. Vui lòng xác nhận lại nếu muốn bật.';
          if (!_disposed) {
            notifyListeners();
          }
        }
        return;
      }
      if (e.kind == LocationApiErrorKind.timeout) {
        await _syncFromServer(
          userId: session.userId,
          groupId: gid,
          generation: gen,
        );
        return;
      }
      _handleApiError(e, whileSharing: false);
    }
  }

  /// Tắt chia sẻ an toàn (FIX 01 PROMPT 04.1 & FIX 01 PROMPT 05):
  /// 1) Dừng GPS & hủy generation cũ ngay lập tức.
  /// 2) Chụp (userId, groupId, accessToken) đồng bộ và lưu pending revoke NGAY LẬP TỨC,
  ///    không bị mất dù người dùng lập tức đổi đoàn, đổi tài khoản hoặc đóng màn hình.
  /// 3) Chỉ xóa pending revoke khi máy chủ xác nhận `is_enabled == false`.
  Future<void> disableSharing() {
    if (_disposed) return Future<void>.value();
    final gen = ++_generation;
    final targetSession = _auth.currentSession;
    final targetGroupId = _groupId;

    _stopGpsTracking();
    _cancelPendingRevokeRetry();
    _lastConfirmedServerAtUtc = null;
    _lastSentLocation = null;
    _lastSendAttemptAtUtc = null;
    _rateLimitUntilUtc = null;
    _gpsErrorType = null;
    _pendingRevokeRetryAttempt = 0;

    final hasValidTarget =
        targetSession != null &&
        targetSession.accessToken.trim().isNotEmpty &&
        targetGroupId != null &&
        targetGroupId > 0;
    final Future<bool> persistFuture = hasValidTarget
        ? _safeMarkPendingRevoke(
            userId: targetSession.userId,
            groupId: targetGroupId,
          )
        : Future<bool>.value(false);

    return _enqueueStateOp(
      () => _disableSharingInternal(
        gen: gen,
        targetUserId: targetSession?.userId,
        targetAccessToken: targetSession?.accessToken,
        targetGroupId: targetGroupId,
        persistFuture: persistFuture,
      ),
    );
  }

  Future<void> _disableSharingInternal({
    required int gen,
    required int? targetUserId,
    required String? targetAccessToken,
    required int? targetGroupId,
    required Future<bool> persistFuture,
  }) async {
    final persisted = await persistFuture;

    if (targetUserId == null ||
        targetAccessToken == null ||
        targetAccessToken.trim().isEmpty) {
      if (!_disposed && gen == _generation) {
        _serverState = null;
        _setState(LocationSharingPhase.sessionExpired);
      }
      return;
    }
    if (targetGroupId == null || targetGroupId <= 0) {
      if (!_disposed && gen == _generation) {
        _serverState = null;
        _setState(LocationSharingPhase.noActiveGroup);
      }
      return;
    }

    final sameContext = _isValidContext(
      generation: gen,
      userId: targetUserId,
      groupId: targetGroupId,
    );

    // Nếu người dùng đã đổi tài khoản, tuyệt đối không dùng token của tài khoản mới.
    // Pending revoke đã được lưu bền vững cho đúng (targetUserId, targetGroupId).
    final currentSession = _auth.currentSession;
    if (currentSession == null || currentSession.userId != targetUserId) {
      return;
    }

    // Nếu người dùng đã chuyển đoàn hoặc đóng màn hình trước khi hàng đợi chạy tới:
    // thử thu hồi âm thầm bằng token đúng phiên ban đầu (timeout ngắn), KHÔNG ghi đè UI phiên mới.
    if (!sameContext) {
      try {
        final state = await _api.setSharingEnabled(
          groupId: targetGroupId,
          isEnabled: false,
          overrideAccessToken: targetAccessToken,
          timeout: const Duration(seconds: 4),
        );
        if (state.groupId == targetGroupId && !state.isEnabled) {
          _possiblyEnabledTargets.remove(
            _targetKey(targetUserId, targetGroupId),
          );
          await _safeClearPendingRevoke(
            userId: targetUserId,
            groupId: targetGroupId,
          );
        }
      } catch (_) {
        // Giữ nguyên pending revoke cho (targetUserId, targetGroupId).
      }
      return;
    }

    _statusDetail = persisted
        ? null
        : 'Không thể lưu trạng thái tắt cục bộ; đã dừng gửi GPS trên thiết bị.';
    _setState(LocationSharingPhase.disabling);

    await _sendDisableAndConfirm(
      userId: targetUserId,
      groupId: targetGroupId,
      generation: gen,
      storagePersisted: persisted,
      overrideAccessToken: targetAccessToken,
    );
  }

  /// Khi ứng dụng xuống nền: dừng GPS & timer retry ngay, không tuyên bố đang phát trực tiếp.
  void onAppPaused() {
    if (_disposed) return;
    _isPausedInBackground = true;
    _generation++;
    _stopGpsTracking();
    _cancelPendingRevokeRetry();
    if (switchValue) {
      _statusDetail = 'Tạm dừng cập nhật khi ứng dụng ở nền.';
      _setState(LocationSharingPhase.activeGpsInterrupted);
    }
  }

  /// Khi ứng dụng quay lại foreground: xử lý pending revoke trước rồi đồng bộ lại máy chủ.
  Future<void> onAppResumed() async {
    if (_disposed || !_isPausedInBackground) return;
    _isPausedInBackground = false;
    _pendingRevokeRetryAttempt = 0;
    await initialize();
  }

  /// Thu hồi chia sẻ trước khi đăng xuất (FIX 03 PROMPT 04.1 & FIX 02 PROMPT 05):
  /// - Chặn mọi thao tác bật chia sẻ mới sau khi bắt đầu logout (`_isLoggingOut = true`).
  /// - Dừng GPS ngay trước khi xóa token.
  /// - Kể cả khi `enableSharing()` đang chờ response từ máy chủ, tuần tự hóa lệnh tắt sau nó
  ///   và dùng đúng token phiên sắp đăng xuất (timeout 4s).
  /// - Nếu không xác nhận được thu hồi, lưu pending revoke cho đúng (userId, groupId).
  Future<bool> revokeBeforeLogout() {
    if (_disposed) return Future<bool>.value(true);
    _isLoggingOut = true;
    _generation++;
    _stopGpsTracking();
    _cancelPendingRevokeRetry();

    final logoutSession = _auth.currentSession;
    final logoutGroupId = _groupId;
    final wasEnablingOrActive =
        isServerSharingEnabled ||
        _phase == LocationSharingPhase.enabling ||
        _phase == LocationSharingPhase.pendingServerDisable ||
        (logoutSession != null &&
            logoutGroupId != null &&
            _possiblyEnabledTargets.contains(
              _targetKey(logoutSession.userId, logoutGroupId),
            ));

    Future<bool> prePersist = Future<bool>.value(false);
    if (wasEnablingOrActive &&
        logoutSession != null &&
        logoutSession.accessToken.trim().isNotEmpty &&
        logoutGroupId != null &&
        logoutGroupId > 0) {
      prePersist = _safeMarkPendingRevoke(
        userId: logoutSession.userId,
        groupId: logoutGroupId,
      );
    }

    final completer = Completer<bool>();
    unawaited(
      _enqueueStateOp(() async {
        await prePersist;
        final ok = await _revokeBeforeLogoutInternal(
          logoutUserId: logoutSession?.userId,
          logoutAccessToken: logoutSession?.accessToken,
          logoutGroupId: logoutGroupId,
          wasEnablingOrActive: wasEnablingOrActive,
        );
        if (!completer.isCompleted) {
          completer.complete(ok);
        }
      }),
    );
    return completer.future;
  }

  Future<bool> _revokeBeforeLogoutInternal({
    required int? logoutUserId,
    required String? logoutAccessToken,
    required int? logoutGroupId,
    required bool wasEnablingOrActive,
  }) async {
    final userId = logoutUserId ?? _auth.currentSession?.userId;
    final accessToken = logoutAccessToken ?? _auth.currentSession?.accessToken;
    final gid = logoutGroupId ?? _groupId;
    if (userId == null ||
        accessToken == null ||
        accessToken.trim().isEmpty ||
        gid == null ||
        gid <= 0) {
      return true;
    }

    final targetKey = _targetKey(userId, gid);
    final hasPending = await _safeHasPendingRevoke(
      userId: userId,
      groupId: gid,
    );
    final needsRevoke =
        wasEnablingOrActive ||
        isServerSharingEnabled ||
        _phase == LocationSharingPhase.enabling ||
        _phase == LocationSharingPhase.pendingServerDisable ||
        _possiblyEnabledTargets.contains(targetKey) ||
        hasPending;
    if (!needsRevoke) {
      return true;
    }

    await _safeMarkPendingRevoke(userId: userId, groupId: gid);

    try {
      final state = await _api.setSharingEnabled(
        groupId: gid,
        isEnabled: false,
        overrideAccessToken: accessToken,
        timeout: const Duration(seconds: 4),
      );
      if (state.groupId == gid && !state.isEnabled) {
        _possiblyEnabledTargets.remove(targetKey);
        await _safeClearPendingRevoke(userId: userId, groupId: gid);
        _serverState = null;
        if (!_disposed) {
          _setState(LocationSharingPhase.disabled);
        }
        return true;
      }
      return false;
    } catch (_) {
      // Giữ nguyên pending revoke cho đúng (userId, groupId) để xử lý khi tài khoản này đăng nhập lại.
      return false;
    }
  }

  Future<bool> openLocationSettings() => _gps.openLocationSettings();

  Future<bool> openAppSettings() => _gps.openAppSettings();

  Future<void> _flushPendingRevoke({
    required int userId,
    required int groupId,
    required int generation,
  }) async {
    _setState(LocationSharingPhase.disabling);
    await _sendDisableAndConfirm(
      userId: userId,
      groupId: groupId,
      generation: generation,
      storagePersisted: true,
    );
  }

  Future<void> _sendDisableAndConfirm({
    required int userId,
    required int groupId,
    required int generation,
    required bool storagePersisted,
    String? overrideAccessToken,
  }) async {
    try {
      final state = await _api.setSharingEnabled(
        groupId: groupId,
        isEnabled: false,
        overrideAccessToken: overrideAccessToken,
      );
      if (!_isValidContext(
        generation: generation,
        userId: userId,
        groupId: groupId,
      )) {
        if (state.groupId == groupId && !state.isEnabled) {
          _possiblyEnabledTargets.remove(_targetKey(userId, groupId));
          await _safeClearPendingRevoke(userId: userId, groupId: groupId);
        }
        return;
      }
      if (state.groupId != groupId || state.isEnabled) {
        // Máy chủ chưa xác nhận is_enabled=false -> giữ pending revoke.
        _statusDetail =
            'Máy chủ chưa xác nhận tắt chia sẻ. Đã dừng gửi GPS trên thiết bị.';
        _setState(LocationSharingPhase.pendingServerDisable);
        _schedulePendingRevokeRetry(generation);
        return;
      }

      _possiblyEnabledTargets.remove(_targetKey(userId, groupId));
      await _safeClearPendingRevoke(userId: userId, groupId: groupId);
      if (!_isValidContext(
        generation: generation,
        userId: userId,
        groupId: groupId,
      )) {
        return;
      }
      _pendingRevokeRetryAttempt = 0;
      _serverState = state;
      _statusDetail = null;
      _setState(LocationSharingPhase.disabled);
    } on LocationApiException catch (e) {
      if (!_isValidContext(
        generation: generation,
        userId: userId,
        groupId: groupId,
      )) {
        return;
      }
      if (e.kind == LocationApiErrorKind.unauthorized) {
        // Giữ pending revoke theo (userId, groupId) cho lần đăng nhập lại của đúng tài khoản.
        _statusDetail = e.message;
        _setState(LocationSharingPhase.sessionExpired);
        _sessionExpiredCallback?.call();
        return;
      }
      // Giữ pending revoke khi mất mạng, timeout, 500, 503, 403 chưa rõ nguyên nhân hoặc JSON lỗi.
      final storageNote = storagePersisted
          ? ''
          : ' (Lưu ý: bộ nhớ cục bộ lỗi nên trạng thái chờ không lưu qua lần mở lại.)';
      _statusDetail =
          'Đã dừng gửi vị trí trên thiết bị, chưa xác nhận tắt với máy chủ (${e.code}).$storageNote';
      _setState(LocationSharingPhase.pendingServerDisable);
      if (e.isNetworkOrTimeout || e.kind == LocationApiErrorKind.server) {
        _schedulePendingRevokeRetry(generation);
      }
    }
  }

  void _schedulePendingRevokeRetry(int generation) {
    _cancelPendingRevokeRetry();
    if (_disposed || _isPausedInBackground) return;
    if (_pendingRevokeRetryAttempt >= pendingRevokeRetryDelays.length) {
      return;
    }
    final delay = pendingRevokeRetryDelays[_pendingRevokeRetryAttempt];
    _pendingRevokeRetryAttempt++;
    _pendingRevokeRetryTimer = Timer(delay, () {
      _pendingRevokeRetryTimer = null;
      if (_disposed || _isPausedInBackground || generation != _generation) {
        return;
      }
      if (_phase != LocationSharingPhase.pendingServerDisable) return;
      final session = _auth.currentSession;
      final gid = _groupId;
      if (session == null || gid == null || gid <= 0) return;
      unawaited(
        _enqueueStateOp(() async {
          if (!_isValidContext(
            generation: generation,
            userId: session.userId,
            groupId: gid,
          )) {
            return;
          }
          await _flushPendingRevoke(
            userId: session.userId,
            groupId: gid,
            generation: generation,
          );
        }),
      );
    });
  }

  Future<void> _syncFromServer({
    required int userId,
    required int groupId,
    required int generation,
  }) async {
    try {
      final state = await _api.getSharingState(groupId: groupId);
      if (!_isValidContext(
        generation: generation,
        userId: userId,
        groupId: groupId,
      )) {
        return;
      }
      if (state.groupId != groupId) {
        _statusDetail = 'Phản hồi máy chủ không khớp đoàn hiện tại.';
        _setState(LocationSharingPhase.error);
        return;
      }
      _serverState = state;
      _statusDetail = null;
      _gpsErrorType = null;

      if (!state.isEnabled || state.consentVersion < 1) {
        _stopGpsTracking();
        _lastConfirmedServerAtUtc = null;
        _setState(LocationSharingPhase.disabled);
        return;
      }

      final fix = await _gps.getCurrentLocation();
      if (!_isValidContext(
        generation: generation,
        userId: userId,
        groupId: groupId,
      )) {
        return;
      }
      if (!fix.isSuccess || fix.location == null) {
        _gpsErrorType = fix.errorType;
        _statusDetail = fix.errorMessage;
        _setState(LocationSharingPhase.activeGpsInterrupted);
        return;
      }

      _setState(LocationSharingPhase.activeWaitingGps);
      _startForegroundGpsLoop(
        userId: userId,
        groupId: groupId,
        generation: generation,
      );
      await _maybeSendLocation(
        location: fix.location!,
        userId: userId,
        groupId: groupId,
        generation: generation,
        force: true,
      );
    } on LocationApiException catch (e) {
      if (!_isValidContext(
        generation: generation,
        userId: userId,
        groupId: groupId,
      )) {
        return;
      }
      _handleApiError(e, whileSharing: false);
    }
  }

  void _startForegroundGpsLoop({
    required int userId,
    required int groupId,
    required int generation,
  }) {
    _stopGpsTracking();

    _gpsSubscription = _gps
        .watchPosition(distanceFilterMeters: minDistanceMeters.round())
        .listen(
          (location) {
            if (!_isValidContext(
              generation: generation,
              userId: userId,
              groupId: groupId,
            )) {
              return;
            }
            unawaited(
              _maybeSendLocation(
                location: location,
                userId: userId,
                groupId: groupId,
                generation: generation,
              ),
            );
          },
          onError: (_) {
            if (!_isValidContext(
              generation: generation,
              userId: userId,
              groupId: groupId,
            )) {
              return;
            }
            _statusDetail = 'Tín hiệu GPS tạm gián đoạn.';
            _setState(LocationSharingPhase.activeGpsInterrupted);
          },
        );

    _heartbeatTimer = Timer.periodic(updateInterval, (_) {
      if (!_isValidContext(
        generation: generation,
        userId: userId,
        groupId: groupId,
      )) {
        return;
      }
      _checkTtlFreshness();
      unawaited(
        _pollFreshSample(
          userId: userId,
          groupId: groupId,
          generation: generation,
        ),
      );
    });
  }

  void _checkTtlFreshness() {
    final lastServer = _lastConfirmedServerAtUtc;
    if (lastServer == null || _phase != LocationSharingPhase.activeSharing) {
      return;
    }
    final ageSec = _clockUtc().difference(lastServer).inSeconds;
    if (ageSec >= ttlSeconds) {
      _statusDetail = 'Vị trí trên máy chủ đã quá hạn – đang chờ tín hiệu mới.';
      _setState(LocationSharingPhase.activeGpsInterrupted);
    }
  }

  Future<void> _pollFreshSample({
    required int userId,
    required int groupId,
    required int generation,
  }) async {
    if (_isPollingSample ||
        _isSendingLocation ||
        !_isValidContext(
          generation: generation,
          userId: userId,
          groupId: groupId,
        )) {
      return;
    }
    _isPollingSample = true;
    try {
      final res = await _gps.getCurrentLocation();
      if (!_isValidContext(
        generation: generation,
        userId: userId,
        groupId: groupId,
      )) {
        return;
      }
      if (!res.isSuccess || res.location == null) {
        _gpsErrorType = res.errorType;
        _statusDetail = res.errorMessage ?? 'Không lấy được tín hiệu GPS mới.';
        _setState(LocationSharingPhase.activeGpsInterrupted);
        return;
      }
      await _maybeSendLocation(
        location: res.location!,
        userId: userId,
        groupId: groupId,
        generation: generation,
      );
    } finally {
      _isPollingSample = false;
    }
  }

  Future<void> _maybeSendLocation({
    required PersonalLocation location,
    required int userId,
    required int groupId,
    required int generation,
    bool force = false,
  }) async {
    if (!_isValidContext(
          generation: generation,
          userId: userId,
          groupId: groupId,
        ) ||
        _isSendingLocation) {
      return;
    }

    final state = _serverState;
    if (state == null || !state.isEnabled || state.consentVersion < 1) {
      return;
    }

    final now = _clockUtc();
    if (_rateLimitUntilUtc != null && now.isBefore(_rateLimitUntilUtc!)) {
      return;
    }

    if (!_isValidCoordinate(location)) {
      return;
    }

    final capturedUtc = location.capturedAt.toUtc();
    final consentTime = state.consentUpdatedAtUtc;
    if (consentTime != null && capturedUtc.isBefore(consentTime)) {
      // Không gửi tọa độ chụp trước thời điểm cấp consent, không làm giả timestamp.
      return;
    }

    final ageSeconds = now.difference(capturedUtc).inSeconds;
    if (ageSeconds > ttlSeconds || ageSeconds < -maxFutureSkewSeconds) {
      return;
    }

    if (!force && _lastSendAttemptAtUtc != null) {
      final elapsed = now.difference(_lastSendAttemptAtUtc!);
      final movedMeters = _lastSentLocation == null
          ? double.infinity
          : _distance.as(
              LengthUnit.Meter,
              _lastSentLocation!.latLng,
              location.latLng,
            );
      if (elapsed < updateInterval && movedMeters < minDistanceMeters) {
        return;
      }
    }

    final sendToken = ++_sendToken;
    _isSendingLocation = true;
    _lastSendAttemptAtUtc = now;

    try {
      final result = await _api.updateMyLocation(
        LocationUpdateRequest(
          groupId: groupId,
          latitude: location.latitude,
          longitude: location.longitude,
          accuracyM: location.accuracyMeters,
          capturedAtUtc: capturedUtc,
          consentVersion: state.consentVersion,
        ),
      );
      if (!_isValidContext(
        generation: generation,
        userId: userId,
        groupId: groupId,
      )) {
        return;
      }

      // Kiểm tra phản hồi khớp đúng group_id, user_id và consent_version hiện tại (FIX 05).
      if (result.groupId != groupId ||
          result.userId != userId ||
          result.consentVersion != state.consentVersion) {
        _stopGpsTracking();
        await _syncFromServer(
          userId: userId,
          groupId: groupId,
          generation: generation,
        );
        return;
      }

      // Phân biệt rõ updated và ignored_stale_or_duplicate (FIX 05).
      if (result.status == LocationUpdateStatus.updated) {
        _lastSentLocation = PersonalLocation(
          latitude: result.latitude,
          longitude: result.longitude,
          accuracyMeters: result.accuracyM ?? location.accuracyMeters,
          capturedAt: result.capturedAtUtc,
        );
        _lastConfirmedServerAtUtc = result.receivedAtUtc;
        _gpsErrorType = null;
        _statusDetail = null;
        _setState(LocationSharingPhase.activeSharing);
      } else {
        // ignored_stale_or_duplicate: không làm mới thời điểm cập nhật và kiểm tra lại TTL.
        _checkTtlFreshness();
      }
    } on LocationApiException catch (e) {
      if (!_isValidContext(
        generation: generation,
        userId: userId,
        groupId: groupId,
      )) {
        return;
      }
      if (e.kind == LocationApiErrorKind.rateLimited) {
        final waitSec = (e.retryAfterSeconds ?? 15).clamp(1, 120);
        _rateLimitUntilUtc = _clockUtc().add(Duration(seconds: waitSec));
        _statusDetail =
            'Gửi vị trí hơi nhanh, tạm chờ ${waitSec}s theo giới hạn máy chủ.';
        _setState(LocationSharingPhase.activeGpsInterrupted);
        return;
      }
      if (e.kind == LocationApiErrorKind.sharingDisabled ||
          e.kind == LocationApiErrorKind.consentVersionMismatch) {
        _stopGpsTracking();
        await _syncFromServer(
          userId: userId,
          groupId: groupId,
          generation: generation,
        );
        return;
      }
      _handleApiError(e, whileSharing: true);
    } finally {
      if (_sendToken == sendToken) {
        _isSendingLocation = false;
      }
    }
  }

  bool _isValidCoordinate(PersonalLocation loc) {
    if (loc.latitude.isNaN ||
        loc.latitude.isInfinite ||
        loc.latitude < -90 ||
        loc.latitude > 90) {
      return false;
    }
    if (loc.longitude.isNaN ||
        loc.longitude.isInfinite ||
        loc.longitude < -180 ||
        loc.longitude > 180) {
      return false;
    }
    if (loc.accuracyMeters.isNaN ||
        loc.accuracyMeters.isInfinite ||
        loc.accuracyMeters < 0 ||
        loc.accuracyMeters > 999999.99) {
      return false;
    }
    return true;
  }

  void _handleApiError(
    LocationApiException error, {
    required bool whileSharing,
  }) {
    switch (error.kind) {
      case LocationApiErrorKind.unauthorized:
        _stopGpsTracking();
        _serverState = null;
        _statusDetail = error.message;
        _setState(LocationSharingPhase.sessionExpired);
        _sessionExpiredCallback?.call();
      case LocationApiErrorKind.forbidden:
        _stopGpsTracking();
        _serverState = null;
        _statusDetail = error.message;
        _setState(LocationSharingPhase.noActiveGroup);
      case LocationApiErrorKind.network:
      case LocationApiErrorKind.timeout:
        _statusDetail = 'Mất kết nối – tạm dừng cập nhật';
        if (whileSharing && isServerSharingEnabled) {
          _setState(LocationSharingPhase.activeGpsInterrupted);
        } else {
          _setState(LocationSharingPhase.error);
        }
      case LocationApiErrorKind.sharingDisabled:
        _stopGpsTracking();
        _statusDetail = error.message;
        _setState(LocationSharingPhase.disabled);
      case LocationApiErrorKind.consentVersionMismatch:
      case LocationApiErrorKind.sharingStateConflict:
      case LocationApiErrorKind.validation:
      case LocationApiErrorKind.rateLimited:
      case LocationApiErrorKind.server:
        _statusDetail = error.message;
        if (whileSharing && isServerSharingEnabled) {
          _setState(LocationSharingPhase.activeGpsInterrupted);
        } else {
          _setState(LocationSharingPhase.error);
        }
    }
  }

  Future<bool> _safeHasPendingRevoke({
    required int userId,
    required int groupId,
  }) async {
    try {
      return await _pendingRevokeStore.hasPendingRevoke(
        userId: userId,
        groupId: groupId,
      );
    } catch (_) {
      return false;
    }
  }

  Future<bool> _safeMarkPendingRevoke({
    required int userId,
    required int groupId,
  }) async {
    try {
      await _pendingRevokeStore.markPendingRevoke(
        userId: userId,
        groupId: groupId,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _safeClearPendingRevoke({
    required int userId,
    required int groupId,
  }) async {
    try {
      await _pendingRevokeStore.clearPendingRevoke(
        userId: userId,
        groupId: groupId,
      );
    } catch (_) {
      // Bỏ qua lỗi xóa cục bộ sau khi máy chủ đã xác nhận tắt.
    }
  }

  bool _isValidContext({
    required int generation,
    required int userId,
    required int groupId,
  }) {
    if (_disposed ||
        _isLoggingOut ||
        generation != _generation ||
        _groupId != groupId) {
      return false;
    }
    final currentUser = _auth.currentSession;
    return currentUser != null && currentUser.userId == userId;
  }

  void _stopGpsTracking() {
    _sendToken++;
    _isSendingLocation = false;
    _isPollingSample = false;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    final sub = _gpsSubscription;
    _gpsSubscription = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }
  }

  void _cancelPendingRevokeRetry() {
    _pendingRevokeRetryTimer?.cancel();
    _pendingRevokeRetryTimer = null;
  }

  void _setState(LocationSharingPhase next) {
    _phase = next;
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _stopGpsTracking();
    _cancelPendingRevokeRetry();
    super.dispose();
  }
}
