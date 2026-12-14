import 'dart:async';

import 'package:flutter/foundation.dart';

import '../contracts/thien_integrations.dart';
import '../models/group_announcement.dart';
import '../repositories/announcement_repository.dart';
import '../services/chat_websocket_client.dart';
import '../services/thien_api_exception.dart';

enum AnnouncementScreenState {
  initial,
  loading,
  ready,
  unauthorized,
  forbidden,
  error,
}

class AnnouncementController extends ChangeNotifier {
  AnnouncementController({
    required this.authProvider,
    required this.repository,
    this.filterGroupId,
  });

  final AuthSessionProvider authProvider;
  final AnnouncementRepository repository;
  final int? filterGroupId;

  final List<GroupAnnouncement> _items = [];
  StreamSubscription<WsIncomingEvent>? _eventSub;
  StreamSubscription<WsConnectionState>? _connSub;

  AnnouncementScreenState _state = AnnouncementScreenState.initial;
  WsConnectionState _wsState = WsConnectionState.disconnected;
  bool _canPost = false;
  bool _submitting = false;
  String? _errorMessage;
  bool _disposed = false;
  int? _currentlyViewingAnnouncementId;
  GroupAnnouncement? _latestIncomingBanner;
  final Set<int> _notifiedIncomingIds = {};

  List<GroupAnnouncement> get items => List.unmodifiable(_items);
  AnnouncementScreenState get state => _state;
  WsConnectionState get wsState => _wsState;
  bool get canPost => _canPost;
  bool get submitting => _submitting;
  String? get errorMessage => _errorMessage;
  int get unreadCount => _items.where((a) => !a.isRead).length;
  GroupAnnouncement? get latestIncomingBanner => _latestIncomingBanner;

  void setCurrentlyViewingAnnouncement(int? announcementId) {
    _currentlyViewingAnnouncementId = announcementId;
    if (announcementId != null && _latestIncomingBanner?.id == announcementId) {
      _latestIncomingBanner = null;
      _notify();
    }
  }

  void dismissIncomingBanner() {
    if (_latestIncomingBanner != null) {
      _latestIncomingBanner = null;
      _notify();
    }
  }

  Future<void> initialize() async {
    _bindRealtime();
    await refresh();
  }

  void _bindRealtime() {
    _eventSub?.cancel();
    _connSub?.cancel();

    _eventSub = repository.realtimeEvents.listen((event) {
      if (event.type == 'announcement_new') {
        final raw = event.payload['announcement'];
        final eventGroupId = event.payload['group_id'];
        final incomingId = raw is Map<String, dynamic> ? raw['id'] : null;
        if (eventGroupId is! int ||
            incomingId is! int ||
            incomingId <= 0 ||
            (filterGroupId != null && eventGroupId != filterGroupId)) {
          return;
        }
        // Đồng bộ lại từ REST API để xác thực dữ liệu và quyền từ MySQL
        unawaited(_syncFromIncomingEvent(eventGroupId, incomingId));
      }
    });

    _connSub = repository.connectionStates.listen((nextState) {
      final prev = _wsState;
      _wsState = nextState;
      _notify();
      if (nextState == WsConnectionState.connected &&
          prev == WsConnectionState.reconnecting) {
        refresh();
      }
    });
  }

  Future<void> refresh() async {
    if (authProvider.currentSession == null) {
      _state = AnnouncementScreenState.unauthorized;
      _errorMessage = 'Phiên đăng nhập chưa sẵn sàng. Vui lòng đăng nhập lại.';
      _notify();
      return;
    }

    if (_items.isEmpty) {
      _state = AnnouncementScreenState.loading;
      _notify();
    }

    try {
      final res = await repository.fetchAnnouncements(groupId: filterGroupId);
      final seenIds = <int>{};
      final deduped = <GroupAnnouncement>[];
      for (final item in res.items) {
        if (seenIds.add(item.id)) {
          deduped.add(item);
        }
      }
      _items
        ..clear()
        ..addAll(deduped);
      _canPost = res.canPost;
      _state = AnnouncementScreenState.ready;
      _errorMessage = null;
    } on ThienApiException catch (e) {
      if (e.isAuthFailure) {
        _state = AnnouncementScreenState.unauthorized;
      } else if (e.isForbidden) {
        _state = AnnouncementScreenState.forbidden;
      } else {
        _state = AnnouncementScreenState.error;
      }
      _errorMessage = e.message;
    } catch (e) {
      _state = AnnouncementScreenState.error;
      _errorMessage = 'Không thể tải thông báo đoàn: $e';
    }
    _notify();
  }

  Future<void> markAsRead(int announcementId) async {
    if (_items.any((item) => item.id == announcementId && item.isRead)) return;

    try {
      final readAt = await repository.markAsRead(announcementId);
      final idx = _items.indexWhere((a) => a.id == announcementId);
      if (idx == -1) return;
      _items[idx] = _items[idx].copyWith(
        isRead: true,
        readAtUtc: readAt ?? DateTime.now().toUtc(),
      );
      _notify();
    } on ThienApiException catch (e) {
      if (e.isAuthFailure) {
        _state = AnnouncementScreenState.unauthorized;
        _errorMessage = e.message;
        _notify();
      }
    } catch (_) {
      // Giữ nguyên trạng thái chưa đọc nếu đồng bộ máy chủ thất bại
    }
  }

  Future<GroupAnnouncement?> fetchNotificationTarget(int id) async {
    if (filterGroupId == null) return null;
    final result = await repository.fetchAnnouncements(
      groupId: filterGroupId,
      announcementId: id,
    );
    return result.items.where((item) => item.id == id && item.groupId == filterGroupId).firstOrNull;
  }

  Future<String?> createAnnouncement({
    required int groupId,
    required String title,
    required String body,
    required AnnouncementCategory category,
    String? relatedItineraryId,
  }) async {
    if (_submitting) {
      return 'Đang gửi thông báo, vui lòng chờ.';
    }

    final trimmedTitle = title.trim();
    final trimmedBody = body.trim();
    if (trimmedTitle.length < 3 || trimmedTitle.length > 150) {
      return 'Tiêu đề thông báo phải từ 3 đến 150 ký tự.';
    }
    if (trimmedBody.isEmpty || trimmedBody.length > 3000) {
      return 'Nội dung thông báo phải từ 1 đến 3000 ký tự.';
    }

    _submitting = true;
    _notify();

    try {
      final created = await repository.createAnnouncement(
        groupId: groupId,
        title: trimmedTitle,
        body: trimmedBody,
        category: category,
        relatedItineraryId: relatedItineraryId,
      );
      if (!_items.any((a) => a.id == created.id)) {
        _items.insert(0, created);
      }
      return null;
    } on ThienApiException catch (e) {
      if (e.isAuthFailure) {
        _state = AnnouncementScreenState.unauthorized;
        _errorMessage = e.message;
      }
      return e.message;
    } catch (e) {
      return 'Không thể đăng thông báo: $e';
    } finally {
      _submitting = false;
      _notify();
    }
  }

  Future<void> _syncFromIncomingEvent(int groupId, int announcementId) async {
    await refresh();
    if (_disposed || _state != AnnouncementScreenState.ready) return;
    final target = _items
        .where((a) => a.id == announcementId && a.groupId == groupId)
        .firstOrNull;
    if (target == null) return;
    if (target.id == _currentlyViewingAnnouncementId) return;
    if (_notifiedIncomingIds.add(target.id)) {
      _latestIncomingBanner = target;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _eventSub?.cancel();
    _connSub?.cancel();
    super.dispose();
  }
}
