import '../models/auth_session.dart';

/// Hợp đồng tích hợp với phân hệ của Tâm (phiên đăng nhập).
abstract class AuthSessionProvider {
  AuthSession? get currentSession;

  /// Phát sự kiện mỗi khi đăng nhập, đăng xuất hoặc đổi tài khoản.
  Stream<AuthSession?> get sessionChanges;
}

/// Hợp đồng tích hợp với phân hệ của Thuận (đoàn khách & quyền thành viên).
abstract class GroupAccessProvider {
  Future<List<TourGroupSummary>> fetchMyActiveGroups();
}

/// Hợp đồng tích hợp với phân hệ của Việt (lịch trình khởi hành).
abstract class ItinerarySourceProvider {
  Future<List<ItineraryDepartureItem>> fetchDeparturesForUser({
    required int userId,
    required List<int> activeGroupIds,
  });
}

/// Dữ liệu giả lập CHỈ dùng trong chế độ Dev/Demo (`lib/main_thien_dev.dart`) hoặc unit test
/// khi phân hệ của Tâm/Thuận/Việt chưa được ghép vào workspace.
class DevMockAuthSessionProvider implements AuthSessionProvider {
  DevMockAuthSessionProvider({AuthSession? initialSession})
    : _current = initialSession;

  AuthSession? _current;

  @override
  AuthSession? get currentSession => _current;

  @override
  Stream<AuthSession?> get sessionChanges => const Stream.empty();

  void updateMockSession(AuthSession? session) {
    _current = session;
  }
}

class DevMockGroupAccessProvider implements GroupAccessProvider {
  DevMockGroupAccessProvider(this._groups);

  final List<TourGroupSummary> _groups;

  @override
  Future<List<TourGroupSummary>> fetchMyActiveGroups() async {
    return _groups.where((g) => g.isActiveMember).toList();
  }
}

class DevMockItinerarySourceProvider implements ItinerarySourceProvider {
  DevMockItinerarySourceProvider(this._items);

  final List<ItineraryDepartureItem> _items;

  @override
  Future<List<ItineraryDepartureItem>> fetchDeparturesForUser({
    required int userId,
    required List<int> activeGroupIds,
  }) async {
    return _items
        .where((item) => activeGroupIds.contains(item.groupId))
        .toList();
  }
}
