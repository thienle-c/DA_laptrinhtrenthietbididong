import '../models/preview_models.dart';

/// Mock Data only. IDs and coordinates are fictional and have no API meaning.
abstract final class MockData {
  static const users = [
    PreviewUser('Minh An (mẫu)', 'member@example.test', PreviewRole.member),
    PreviewUser('Hà Linh (mẫu)', 'leader@example.test', PreviewRole.leader),
  ];
  static const tours = [
    Tour(
      't1',
      'Đà Lạt · Chạm vào bình yên',
      'Đà Lạt',
      3,
      2890000,
      'Đồi thông, những quán cà phê nhỏ và buổi sớm giữa mây trời. Bao gồm xe, khách sạn và hướng dẫn viên.',
      '🌲',
    ),
    Tour(
      't2',
      'Đà Nẵng · Biển xanh gọi mời',
      'Đà Nẵng',
      4,
      4590000,
      'Khám phá biển Mỹ Khê, phố cổ Hội An và ẩm thực miền Trung.',
      '🌊',
    ),
    Tour(
      't3',
      'Ninh Bình · Miền di sản',
      'Ninh Bình',
      2,
      1990000,
      'Du ngoạn Tràng An, ghé Hang Múa và trải nghiệm làng quê.',
      '⛰️',
    ),
  ];
  static const departures = ['20/12/2026', '27/12/2026', '03/01/2027'];
  static const groups = [
    TravelGroup('g1', 'Đà Lạt · Những người bạn', 'Đà Lạt', [
      GroupMember(
        'm1',
        'Hà Linh (mẫu)',
        true,
        'Quảng trường Lâm Viên',
        'Vừa cập nhật',
        .50,
        .36,
      ),
      GroupMember(
        'm2',
        'Minh An (mẫu)',
        false,
        'Cổng phía Đông',
        '1 phút trước',
        .28,
        .60,
      ),
      GroupMember(
        'm3',
        'Gia Bảo (mẫu)',
        false,
        'Hồ Xuân Hương',
        '35 phút trước · Vị trí cũ',
        .73,
        .55,
      ),
    ]),
    TravelGroup('g2', 'Đà Nẵng · Hành trình biển', 'Đà Nẵng', [
      GroupMember(
        'm4',
        'Ngọc Mai (mẫu)',
        true,
        'Bãi biển Mỹ Khê',
        '2 phút trước',
        .45,
        .40,
      ),
      GroupMember(
        'm5',
        'Minh An (mẫu)',
        false,
        'Điểm tập trung',
        '1 phút trước',
        .66,
        .65,
      ),
    ]),
  ];
  static const activities = [
    Activity(
      'a1',
      1,
      '06:30',
      'Khởi hành đến Đà Lạt',
      'Cổng trường HUTECH',
      'Có mặt trước 15 phút. Chuẩn bị hành lý và giấy tờ cá nhân.',
      'Đã hoàn thành',
    ),
    Activity(
      'a2',
      1,
      '12:00',
      'Bữa trưa cùng đoàn',
      'Nhà hàng Đồi Thông',
      'Thưởng thức các món ăn địa phương. Báo trưởng đoàn nếu có dị ứng thực phẩm.',
      'Sắp diễn ra',
    ),
    Activity(
      'a3',
      1,
      '15:00',
      'Dạo quanh hồ Xuân Hương',
      'Quảng trường Lâm Viên',
      'Tập trung tại cổng phía Đông, chụp ảnh và tham quan cùng đoàn.',
      'Chưa bắt đầu',
    ),
    Activity(
      'a4',
      2,
      '05:30',
      'Đón bình minh trên đồi',
      'Đồi Đa Phú',
      'Mang áo khoác và giày thể thao.',
      'Chưa bắt đầu',
    ),
    Activity(
      'a5',
      2,
      '09:00',
      'Khám phá vườn hoa',
      'Vườn hoa thành phố',
      'Tham quan và chụp ảnh tự do trong khu vực cho phép.',
      'Chưa bắt đầu',
    ),
    Activity(
      'a6',
      3,
      '08:00',
      'Cà phê và mua quà',
      'Chợ Đà Lạt',
      'Tự do mua sắm; tập trung lại lúc 10:00.',
      'Chưa bắt đầu',
    ),
    Activity(
      'a7',
      3,
      '13:00',
      'Trở về TP. Hồ Chí Minh',
      'Khách sạn',
      'Kiểm tra hành lý trước khi lên xe.',
      'Chưa bắt đầu',
    ),
  ];
  static List<PreviewMessage> messages(String group) => [
    PreviewMessage(
      'Trưởng đoàn (mẫu)',
      'Chào cả đoàn! Mọi người nhớ tập trung đúng giờ nhé.',
      false,
      '09:00',
      Delivery.sent,
    ),
    PreviewMessage(
      'Bạn',
      'Mình đã có mặt tại điểm hẹn.',
      true,
      '09:02',
      Delivery.sent,
    ),
    PreviewMessage(
      'Bạn',
      'Mình gửi lại vị trí tập trung nhé.',
      true,
      '09:03',
      Delivery.failed,
    ),
  ];
  static List<PreviewNotice> notices() => [
    PreviewNotice(
      'Thay đổi điểm tập trung',
      'Cả đoàn tập trung tại cổng phía Đông của quảng trường lúc 15:00. Vui lòng có mặt trước 10 phút.',
      '14:00 · 20/12/2026',
    ),
    PreviewNotice(
      'Chào mừng đến với hành trình',
      'Lịch trình và thông tin trưởng đoàn đã sẵn sàng. Chúc bạn có chuyến đi thật vui!',
      '08:00 · 20/12/2026',
      read: true,
    ),
  ];
}
