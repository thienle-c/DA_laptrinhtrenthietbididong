import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/personal_location.dart';
import '../services/personal_gps_service.dart';

/// Quản lý trạng thái GPS cá nhân và lỗi tải bản đồ cho màn hình bản đồ giai đoạn 1.
class PersonalMapController extends ChangeNotifier {
  PersonalMapController({PersonalGpsService? gpsService})
    : _gpsService = gpsService ?? const GeolocatorPersonalGpsService();

  final PersonalGpsService _gpsService;

  PersonalLocation? _currentLocation;
  bool _isLoading = false;
  LocationErrorType? _errorType;
  String? _errorMessage;
  bool _hasTileError = false;
  bool _disposed = false;
  int _requestToken = 0;
  StreamSubscription<PersonalLocation>? _positionSubscription;

  PersonalLocation? get currentLocation => _currentLocation;
  bool get isLoading => _isLoading;
  LocationErrorType? get errorType => _errorType;
  String? get errorMessage => _errorMessage;
  bool get hasTileError => _hasTileError;
  bool get hasLocationError => _errorType != null && _errorMessage != null;

  /// Kiểm tra GPS, xin quyền khi cần và lấy vị trí cá nhân hiện tại.
  Future<PersonalLocation?> fetchCurrentLocation() async {
    if (_disposed) return null;

    final token = ++_requestToken;
    _isLoading = true;
    _errorType = null;
    _errorMessage = null;
    _notifySafe();

    final result = await _gpsService.getCurrentLocation();
    if (_disposed || token != _requestToken) {
      return null;
    }

    _isLoading = false;
    if (result.isSuccess && result.location != null) {
      _currentLocation = result.location;
      _errorType = null;
      _errorMessage = null;
      _startPositionUpdates();
      _notifySafe();
      return _currentLocation;
    }

    await _cancelPositionUpdates();
    _errorType = result.errorType ?? LocationErrorType.unavailable;
    _errorMessage =
        result.errorMessage ?? 'Không thể xác định vị trí hiện tại.';
    _notifySafe();
    return null;
  }

  void _startPositionUpdates() {
    if (_disposed || _positionSubscription != null) return;
    _positionSubscription = _gpsService.watchPosition().listen(
      (location) {
        if (_disposed) return;
        _currentLocation = location;
        _errorType = null;
        _errorMessage = null;
        _notifySafe();
      },
      onError: (_) {
        if (_disposed) return;
        // Giữ nguyên vị trí gần nhất đã lấy được nếu stream tạm gián đoạn.
      },
    );
  }

  Future<void> _cancelPositionUpdates() async {
    final subscription = _positionSubscription;
    _positionSubscription = null;
    if (subscription != null) {
      await subscription.cancel();
    }
  }

  void reportTileLoadError() {
    if (_disposed || _hasTileError) return;
    _hasTileError = true;
    _notifySafe();
  }

  void clearTileLoadError() {
    if (_disposed || !_hasTileError) return;
    _hasTileError = false;
    _notifySafe();
  }

  Future<bool> openLocationSettings() => _gpsService.openLocationSettings();

  Future<bool> openAppSettings() => _gpsService.openAppSettings();

  void _notifySafe() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _requestToken++;
    final subscription = _positionSubscription;
    _positionSubscription = null;
    if (subscription != null) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }
}
