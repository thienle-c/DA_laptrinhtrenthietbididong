/// Thông tin phiên đăng nhập nhận từ phân hệ của Tâm.
class AuthSession {
  const AuthSession({
    required this.userId,
    required this.fullName,
    required this.role,
    required this.accessToken,
  });

  final int userId;
  final String fullName;
  final String role;
  final String accessToken;
}

/// Thông tin đoàn khách nhận từ phân hệ của Thuận (dùng `groupId`, không dùng `tourId`).
class TourGroupSummary {
  const TourGroupSummary({
    required this.groupId,
    required this.groupName,
    required this.memberRole,
    required this.isActiveMember,
  });

  final int groupId;
  final String groupName;
  final String memberRole; // member | guide | leader | admin
  final bool isActiveMember;
}

/// Dữ liệu lịch trình nhận từ phân hệ của Việt (chỉ đọc, không tạo nguồn lịch trình cạnh tranh).
class ItineraryDepartureItem {
  const ItineraryDepartureItem({
    required this.itineraryItemId,
    required this.groupId,
    required this.groupName,
    required this.title,
    required this.departureAtUtc,
    this.meetingPoint,
    this.isCancelled = false,
  });

  final String itineraryItemId;
  final int groupId;
  final String groupName;
  final String title;
  final DateTime departureAtUtc;
  final String? meetingPoint;
  final bool isCancelled;
}
