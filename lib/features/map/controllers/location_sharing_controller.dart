import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../../thien/contracts/thien_integrations.dart';
import '../models/location_sharing_models.dart';
import '../models/personal_location.dart';
import '../services/location_api_service.dart';
import '../services/pending_revoke_store.dart';
import '../services/personal_gps_service.dart';

/// Các trạng thái đầy đủ của luồng chia sẻ vị trí GPS theo đoàn (Prompt 04).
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

/// Điều phối toàn bộ trạng thái chia sẻ vị trí, `consent_version`, vòng đời foreground,
/// gửi GPS định kỳ và chống race condition cho phân hệ của Thiện.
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
  bool _disposed = false;
  bool _isSendingLocation = false;
  bool _isPausedInBackground = false;
  StreamSubscription<PersonalLocation>? _gpsSubscription;
  Timer? _heartbeatTimer;

  int? get groupId => _groupId;
  LocationSharingPhase get phase => _phase;
  LocationSharingState? get serverState => _serverState;
  int get consentVersion => _serverState?.consentVersion ?? 0;
  bool get isServerSharingEnabled => _serverState?.isEnabled ?? false;
  DateTime? get lastConfirmedServerAtUtc => _lastConfirmedServerAtUtc;
  String? get statusDetail => _statusDetail;
  LocationErrorType? get gpsErrorType => _gpsErrorType;
  bool get isBusy =>
      _phase == LocationSharingPhase.loading ||
      _phase == LocationSharingPhase.enabling ||
      _phase == LocationSharingPhase.disabling;

  /// Công tắc chỉ bật khi trạng thái chia sẻ thực sự đang bật hoặc đang bật/tắt chuyển tiếp.
  bool get switchValue =>
      _phase == LocationSharingPhase.enabling ||
      _phase == LocationSharingPhase.activeWaitingGps ||
      _phase == LocationSharingPhase.activeSharing ||
      _phase == LocationSharingPhase.activeGpsInterrupted;

  bool get hasActiveTimer => _heartbeatTimer != null;
  bool get hasActiveSubscription => _gpsSubscription != null;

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

  /// Khởi tạo và đồng bộ trạng thái từ máy chủ (ưu tiên xử lý yêu cầu tắt đang chờ nếu có).
  Future<void> initialize() async {
    if (_disposed) return;
    final gen = ++_generation;
    _stopGpsTracking();

    final session = _auth.currentSession;
    if (session == null || session.accessToken.trim().isEmpty) {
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

    // Ưu tiên đẩy yêu cầu tắt chia sẻ đang chờ (từ lúc mất mạng) trước khi đồng bộ.
    final hasPending = await _pendingRevokeStore.hasPendingRevoke(
      userId: session.userId,
      groupId: gid,
    );
    if (!_isGenerationValid(gen)) return;
    if (hasPending) {
      await _flushPendingRevoke(
        userId: session.userId,
        groupId: gid,
        generation: gen,
      );
      return;
    }

    await _syncFromServer(groupId: gid, generation: gen);
  }

  /// Đổi đoàn hiện tại: dừng ngay GPS, hủy phiên cũ, xóa consent_version cũ và đồng bộ đoàn mới.
  Future<void> switchGroup(int? newGroupId) async {
    if (_disposed || _groupId == newGroupId) return;
    _groupId = newGroupId;
    _serverState = null;
    _lastConfirmedServerAtUtc = null;
    _lastSentLocation = null;
    _rateLimitUntilUtc = null;
    _statusDetail = null;
    _gpsErrorType = null;
    await initialize();
  }

  /// Bật chia sẻ vị trí theo đúng luồng 12 bước (Prompt 04 mục VII).
  Future<void> enableSharing() async {
    if (_disposed || _phase == LocationSharingPhase.enabling) return;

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

    // Không cho bật lại trước khi xử lý xong yêu cầu thu hồi đang chờ.
    final hasPending = await _pendingRevokeStore.hasPendingRevoke(
      userId: session.userId,
      groupId: gid,
    );
    if (_disposed) return;
    if (hasPending) {
      final gen = ++_generation;
      await _flushPendingRevoke(
        userId: session.userId,
        groupId: gid,
        generation: gen,
      );
      if (!_isGenerationValid(gen) ||
          _phase == LocationSharingPhase.pendingServerDisable) {
        return;
      }
    }

    final gen = ++_generation;
    _stopGpsTracking();
    _gpsErrorType = null;
    _statusDetail = null;
    _setState(LocationSharingPhase.enabling);

    // Kiểm tra GPS service & quyền truy cập vị trí trước khi bật trên máy chủ.
    final initialFix = await _gps.getCurrentLocation();
    if (!_isGenerationValid(gen)) return;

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

    try {
      final state = await _api.setSharingEnabled(groupId: gid, isEnabled: true);
      if (!_isGenerationValid(gen)) return;

      _serverState = state;
      _lastConfirmedServerAtUtc = null;
      _lastSentLocation = null;
      _rateLimitUntilUtc = null;

      if (!state.isEnabled || state.consentVersion < 1) {
        _setState(LocationSharingPhase.disabled);
        return;
      }

      _setState(LocationSharingPhase.activeWaitingGps);
      _startForegroundGpsLoop(groupId: gid, generation: gen);

      // Gửi tọa độ hợp lệ đầu tiên (nếu timestamp lấy sau consent_updated_at_utc,
      // ngược lại lấy mẫu mới ngay sau khi máy chủ xác nhận bật để khớp quy tắc backend).
      final firstLoc = initialFix.location!;
      final consentTime = state.consentUpdatedAtUtc;
      if (consentTime != null &&
          firstLoc.capturedAt.toUtc().isBefore(consentTime)) {
        final freshFix = await _gps.getCurrentLocation();
        if (!_isGenerationValid(gen)) return;
        if (freshFix.isSuccess && freshFix.location != null) {
          await _maybeSendLocation(
            location: freshFix.location!,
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
          groupId: gid,
          generation: gen,
          force: true,
        );
      }
    } on LocationApiException catch (e) {
      if (!_isGenerationValid(gen)) return;
      if (e.kind == LocationApiErrorKind.timeout) {
        // Nếu bật bị timeout, đồng bộ lại trạng thái máy chủ trước khi kết luận.
        await _syncFromServer(groupId: gid, generation: gen);
        return;
      }
      _handleApiError(e, whileSharing: false);
    }
  }

  /// Tắt chia sẻ vị trí: dừng GPS cục bộ ngay lập tức, hủy phiên và xác nhận với máy chủ.
  Future<void> disableSharing() async {
    if (_disposed) return;

    final gen = ++_generation;
    _stopGpsTracking();
    _lastConfirmedServerAtUtc = null;
    _lastSentLocation = null;
    _rateLimitUntilUtc = null;
    _statusDetail = null;
    _gpsErrorType = null;

    final session = _auth.currentSession;
    final gid = _groupId;
    if (session == null || session.accessToken.trim().isEmpty) {
      _serverState = null;
      _setState(LocationSharingPhase.sessionExpired);
      return;
    }
    if (gid == null || gid <= 0) {
      _serverState = null;
      _setState(LocationSharingPhase.noActiveGroup);
      return;
    }

    _setState(LocationSharingPhase.disabling);

    try {
      final state = await _api.setSharingEnabled(
        groupId: gid,
        isEnabled: false,
      );
      if (!_isGenerationValid(gen)) return;

      await _pendingRevokeStore.clearPendingRevoke(
        userId: session.userId,
        groupId: gid,
      );
      if (!_isGenerationValid(gen)) return;

      _serverState = state;
      _setState(LocationSharingPhase.disabled);
    } on LocationApiException catch (e) {
      if (!_isGenerationValid(gen)) return;
      if (e.isNetworkOrTimeout) {
        await _pendingRevokeStore.markPendingRevoke(
          userId: session.userId,
          groupId: gid,
        );
        if (!_isGenerationValid(gen)) return;
        _statusDetail = 'Đã dừng gửi vị trí trên thiết bị. Sẽ xác nhận tắt với máy chủ khi có mạng.';
        _setState(LocationSharingPhase.pendingServerDisable);
        return;
      }
      _handleApiError(e, whileSharing: false);
    }
  }

  /// Khi ứng dụng chuyển background: dừng ngay GPS và timer, không tuyên bố đang phát trực tiếp.
  void onAppPaused() {
    if (_disposed) return;
    _isPausedInBackground = true;
    _generation++;
    _stopGpsTracking();
    if (switchValue) {
      _statusDetail = 'Tạm dừng cập nhật khi ứng dụng ở nền.';
      _setState(LocationSharingPhase.activeGpsInterrupted);
    }
  }

  /// Khi ứng dụng quay lại foreground: xử lý pending revoke và đồng bộ lại máy chủ.
  Future<void> onAppResumed() async {
    if (_disposed || !_isPausedInBackground) return;
    _isPausedInBackground = false;
    await initialize();
  }

  /// Cố gắng thu hồi chia sẻ trước khi đăng xuất với timeout ngắn (không chặn đăng xuất khi offline).
  Future<bool> revokeBeforeLogout() async {
    _generation++;
    _stopGpsTracking();

    final session = _auth.currentSession;
    final gid = _groupId;
    if (session == null ||
        session.accessToken.trim().isEmpty ||
        gid == null ||
        gid <= 0) {
      return true;
    }

    final needsRevoke =
        isServerSharingEnabled ||
        _phase == LocationSharingPhase.pendingServerDisable ||
        await _pendingRevokeStore.hasPendingRevoke(
          userId: session.userId,
          groupId: gid,
        );
    if (!needsRevoke) {
      return true;
    }

    try {
      await _api.setSharingEnabled(
        groupId: gid,
        isEnabled: false,
        overrideAccessToken: session.accessToken,
        timeout: const Duration(seconds: 4),
      );
      await _pendingRevokeStore.clearPendingRevoke(
        userId: session.userId,
        groupId: gid,
      );
      _serverState = null;
      _setState(LocationSharingPhase.disabled);
      return true;
    } on LocationApiException catch (e) {
      if (e.isNetworkOrTimeout) {
        await _pendingRevokeStore.markPendingRevoke(
          userId: session.userId,
          groupId: gid,
        );
      }
      return false;
    } catch (_) {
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
    try {
      final state = await _api.setSharingEnabled(
        groupId: groupId,
        isEnabled: false,
      );
      if (!_isGenerationValid(generation)) return;
      await _pendingRevokeStore.clearPendingRevoke(
        userId: userId,
        groupId: groupId,
      );
      if (!_isGenerationValid(generation)) return;
      _serverState = state;
      _statusDetail = null;
      _setState(LocationSharingPhase.disabled);
    } on LocationApiException catch (e) {
      if (!_isGenerationValid(generation)) return;
      if (e.isNetworkOrTimeout) {
        _statusDetail = 'Đã dừng gửi vị trí trên thiết bị, chưa liên lạc được máy chủ để xác nhận tắt.';
        _setState(LocationSharingPhase.pendingServerDisable);
        return;
      }
      if (e.kind == LocationApiErrorKind.forbidden) {
        // Không còn thuộc đoàn thì không cần giữ cờ chờ nữa.
        await _pendingRevokeStore.clearPendingRevoke(
          userId: userId,
          groupId: groupId,
        );
      }
      _handleApiError(e, whileSharing: false);
    }
  }

  Future<void> _syncFromServer({
    required int groupId,
    required int generation,
  }) async {
    try {
      final state = await _api.getSharingState(groupId: groupId);
      if (!_isGenerationValid(generation)) return;
      _serverState = state;
      _statusDetail = null;
      _gpsErrorType = null;

      if (!state.isEnabled || state.consentVersion < 1) {
        _stopGpsTracking();
        _lastConfirmedServerAtUtc = null;
        _setState(LocationSharingPhase.disabled);
        return;
      }

      // Máy chủ xác nhận đang bật: kiểm tra lại quyền GPS trước khi phát tiếp ở foreground.
      final fix = await _gps.getCurrentLocation();
      if (!_isGenerationValid(generation)) return;
      if (!fix.isSuccess || fix.location == null) {
        _gpsErrorType = fix.errorType;
        _statusDetail = fix.errorMessage;
        _setState(LocationSharingPhase.activeGpsInterrupted);
        return;
      }

      _setState(LocationSharingPhase.activeWaitingGps);
      _startForegroundGpsLoop(groupId: groupId, generation: generation);
      await _maybeSendLocation(
        location: fix.location!,
        groupId: groupId,
        generation: generation,
        force: true,
      );
    } on LocationApiException catch (e) {
      if (!_isGenerationValid(generation)) return;
      _handleApiError(e, whileSharing: false);
    }
  }

  void _startForegroundGpsLoop({
    required int groupId,
    required int generation,
  }) {
    // Luôn hủy timer & subscription cũ để đảm bảo không bao giờ rò rỉ hoặc nhân đôi.
    _stopGpsTracking();

    _gpsSubscription = _gps
        .watchPosition(distanceFilterMeters: minDistanceMeters.round())
        .listen(
          (location) {
            if (!_isGenerationValid(generation)) return;
            unawaited(
              _maybeSendLocation(
                location: location,
                groupId: groupId,
                generation: generation,
              ),
            );
          },
          onError: (_) {
            if (!_isGenerationValid(generation)) return;
            _statusDetail = 'Tín hiệu GPS tạm gián đoạn.';
            _setState(LocationSharingPhase.activeGpsInterrupted);
          },
        );

    // Timer định kỳ giúp người dùng đứng yên vẫn lấy mẫu GPS mới và không bị hết hạn TTL sai.
    _heartbeatTimer = Timer.periodic(updateInterval, (_) {
      if (!_isGenerationValid(generation)) return;
      unawaited(_pollFreshSample(groupId: groupId, generation: generation));
    });
  }

  Future<void> _pollFreshSample({
    required int groupId,
    required int generation,
  }) async {
    if (_isSendingLocation || !_isGenerationValid(generation)) return;
    final res = await _gps.getCurrentLocation();
    if (!_isGenerationValid(generation)) return;
    if (!res.isSuccess || res.location == null) {
      _gpsErrorType = res.errorType;
      _statusDetail = res.errorMessage ?? 'Không lấy được tín hiệu GPS mới.';
      _setState(LocationSharingPhase.activeGpsInterrupted);
      return;
    }
    await _maybeSendLocation(
      location: res.location!,
      groupId: groupId,
      generation: generation,
    );
  }

  Future<void> _maybeSendLocation({
    required PersonalLocation location,
    required int groupId,
    required int generation,
    bool force = false,
  }) async {
    if (!_isGenerationValid(generation) || _isSendingLocation) return;

    final state = _serverState;
    if (state == null || !state.isEnabled || state.consentVersion < 1) {
      return;
    }

    final now = _clockUtc();
    if (_rateLimitUntilUtc != null && now.isBefore(_rateLimitUntilUtc!)) {
      return;
    }

    // Kiểm tra tọa độ, độ chính xác và độ tươi cục bộ trước khi gửi.
    if (!_isValidCoordinate(location)) {
      return;
    }

    final capturedUtc = location.capturedAt.toUtc();
    final ageSeconds = now.difference(capturedUtc).inSeconds;
    if (ageSeconds > ttlSeconds || ageSeconds < -maxFutureSkewSeconds) {
      // Không gửi lại tọa độ offline đã quá hạn hoặc đồng hồ tương lai bất hợp lý.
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
      if (!_isGenerationValid(generation)) return;

      _lastSentLocation = location;
      _lastConfirmedServerAtUtc = result.receivedAtUtc;
      _gpsErrorType = null;
      _statusDetail = null;
      _setState(LocationSharingPhase.activeSharing);
    } on LocationApiException catch (e) {
      if (!_isGenerationValid(generation)) return;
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
        // Dừng gửi GPS ngay và đồng bộ lại trạng thái từ máy chủ.
        _stopGpsTracking();
        await _syncFromServer(groupId: groupId, generation: generation);
        return;
      }
      _handleApiError(e, whileSharing: true);
    } finally {
      _isSendingLocation = false;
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

  bool _isGenerationValid(int generation) =>
      !_disposed && generation == _generation;

  void _stopGpsTracking() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    final sub = _gpsSubscription;
    _gpsSubscription = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }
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
    super.dispose();
  }
}
