import 'package:intl/intl.dart';

typedef Json = Map<String, dynamic>;

String money(int vnd) =>
    '${NumberFormat.decimalPattern('vi_VN').format(vnd)} ₫';

// Các tour trong ứng dụng dùng giờ Việt Nam, kể cả khi điện thoại đổi múi giờ.
String vietnamTime(String utc) =>
    DateFormat('HH:mm · dd/MM/yyyy')
        .format(DateTime.parse(utc).toUtc().add(const Duration(hours: 7)));

class Profile {
  Profile.fromJson(Json data)
    : id = data['id'] as int,
      name = data['full_name'] as String,
      email = data['email'] as String,
      phone = data['phone'] as String? ?? '',
      role = data['role'] as String;

  final int id;
  final String name, email, phone, role;
}

class Departure {
  Departure.fromJson(Json data)
    : id = data['id'] as int,
      utc = data['starts_at_utc'] as String,
      remaining = data['remaining'] as int?,
      booked = data['already_booked'] as bool {
    DateTime.parse(utc);
  }

  final int id;
  final String utc;
  final int? remaining;
  final bool booked;
  bool get available => !booked && remaining != 0;
  String get availability {
    if (booked) return 'Bạn đã đặt';
    if (remaining == 0) return 'Hết chỗ';
    return remaining == null ? 'Còn chỗ' : 'Còn $remaining chỗ';
  }
}

class Tour {
  Tour.fromJson(Json data)
    : id = data['id'] as int,
      title = data['title'] as String,
      destination = data['destination'] as String,
      description = data['description'] as String? ?? '',
      cover = data['cover_image_url'] as String?,
      days = data['duration_days'] as int,
      price = data['price_vnd'] as int,
      departures = (data['departures'] as List)
          .cast<Json>()
          .map(Departure.fromJson)
          .toList();

  final int id, days, price;
  final String title, destination, description;
  final String? cover;
  final List<Departure> departures;
  Departure? get next => departures.where((d) => d.available).firstOrNull;
}

class Booking {
  Booking.fromJson(Json data)
    : id = data['id'] as int,
      code = data['booking_code'] as String,
      title = data['title'] as String,
      start = vietnamTime(data['starts_at_utc'] as String),
      guests = data['guest_count'] as int,
      total = data['total_price_vnd'] as int,
      status = data['status'] as String,
      departureStatus = data['departure_status'] as String,
      canCancel = data['can_cancel'] as bool;

  final int id, guests, total;
  final String code, title, start, status, departureStatus;
  final bool canCancel;
  String get label => switch (status) {
    'confirmed' => 'Đã xác nhận',
    'pending' => 'Chờ xác nhận',
    'cancelled' => 'Đã hủy',
    'rejected' => 'Đã từ chối',
    _ => 'Chưa rõ trạng thái',
  };
}
