import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../thien/contracts/thien_integrations.dart';
import '../thien/models/auth_session.dart';
import 'models.dart';

class TamException implements Exception {
  const TamException(this.message);
  final String message;
  @override
  String toString() => message;
}

class TamApi extends ChangeNotifier implements AuthSessionProvider {
  TamApi({
    http.Client? client,
    String baseUrl = const String.fromEnvironment(
      'CMP177_API_BASE_URL',
      defaultValue: 'http://10.0.2.2:8080',
    ),
  }) : _client = client ?? http.Client(),
       _base = baseUrl.replaceFirst(RegExp(r'/+$'), '');

  final http.Client _client;
  final String _base;
  final _changes = StreamController<AuthSession?>.broadcast();
  bool _closed = false;
  Profile? _profile;
  AuthSession? _session;
  String? _notice;

  Profile? get profile => _profile;
  String? get notice => _notice;
  @override
  AuthSession? get currentSession => _session;
  @override
  Stream<AuthSession?> get sessionChanges => _changes.stream;

  void _setProfile(Profile? user, {String? token, String? notice}) {
    if (_closed) return;
    _session = user == null
        ? null
        : AuthSession(
            userId: user.id,
            fullName: user.name,
            role: user.role,
            accessToken: token ?? _session!.accessToken,
          );
    _profile = user;
    _notice = notice;
    _changes.add(_session);
    notifyListeners();
  }

  Future<T> _request<T>(
    String method,
    String route,
    T Function(Json) parse, {
    Json? body,
    Map<String, String>? query,
    bool auth = true,
  }) async {
    final token = auth ? _session?.accessToken : null;
    if (auth && token == null) {
      throw const TamException('Vui lòng đăng nhập lại.');
    }
    try {
      final uri = Uri.parse('$_base/tam/$route.php')
          .replace(queryParameters: query);
      final req = http.Request(method, uri)..followRedirects = false;
      req.headers['Accept'] = 'application/json';
      if (token != null) req.headers['Authorization'] = 'Bearer $token';
      if (body != null) {
        req.headers['Content-Type'] = 'application/json; charset=utf-8';
        req.body = jsonEncode(body);
      }
      final res = await _client
          .send(req)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 15));
      if (auth && token != _session?.accessToken) {
        throw const TamException('Phiên đăng nhập đã thay đổi.');
      }
      if (auth && res.statusCode == 401) {
        const message = 'Phiên đã hết hạn. Vui lòng đăng nhập lại.';
        _setProfile(null, notice: message);
        throw const TamException(message);
      }
      final json = jsonDecode(utf8.decode(res.bodyBytes)) as Json;
      if (res.statusCode >= 400 || json['ok'] != true) {
        throw TamException(
          json['error']?['message'] as String? ?? 'Yêu cầu thất bại.',
        );
      }
      // Response::ok() của PHP mã hóa mảng rỗng thành [].
      final data = json['data'];
      return parse(
        data is List && data.isEmpty ? <String, dynamic>{} : data as Json,
      );
    } on TimeoutException {
      throw const TamException(
        'Máy chủ phản hồi chậm. Hãy kiểm tra lại trước khi thử tiếp.',
      );
    } on http.ClientException {
      throw const TamException(
        'Không kết nối được máy chủ. Hãy kiểm tra mạng và thử lại.',
      );
    } on IOException {
      throw const TamException('Mất kết nối. Hãy kiểm tra mạng và thử lại.');
    } on FormatException {
      throw const TamException('Phản hồi của máy chủ không hợp lệ.');
    } on TypeError {
      throw const TamException('Dữ liệu trả về không đầy đủ.');
    }
  }

  Future<void> authenticate({
    required String email,
    required String password,
    String? name,
    String? phone,
  }) async {
    final result = await _request(
      'POST',
      name == null ? 'login' : 'register',
      (j) => (Profile.fromJson(j['user'] as Json), j['access_token'] as String),
      auth: false,
      body: {
        'email': email.trim(),
        'password': password,
        if (name != null) 'full_name': name.trim(),
        if (phone != null) 'phone': phone.trim(),
      },
    );
    _setProfile(result.$1, token: result.$2);
  }

  Future<void> editProfile(
    String name,
    String email,
    String phone,
    String password,
  ) async {
    final user = await _request(
      'PUT',
      'profile',
      (j) => Profile.fromJson(j['user'] as Json),
      body: {
        'full_name': name.trim(),
        'email': email.trim(),
        'phone': phone.trim(),
        'current_password': password,
      },
    );
    _setProfile(user);
  }

  Future<void> changePassword(String current, String password) async {
    await _request<void>(
      'PUT',
      'password',
      (_) {},
      body: {'current_password': current, 'new_password': password},
    );
    _setProfile(
      null,
      notice: 'Đã đổi mật khẩu. Hãy đăng nhập với mật khẩu mới.',
    );
  }

  Future<void> logout() async {
    final token = _session?.accessToken;
    String? notice;
    try {
      await _request<void>('POST', 'logout', (_) {}, body: {});
    } on TamException {
      notice =
          'Đã đăng xuất trên máy này. Máy chủ chưa xác nhận thu hồi phiên.';
    } finally {
      if (_session?.accessToken == token) _setProfile(null, notice: notice);
    }
  }

  Future<List<Tour>> search(String keyword, int? budget) => _request(
    'GET',
    'tours',
    (j) => (j['tours'] as List).cast<Json>().map(Tour.fromJson).toList(),
    query: {
      if (keyword.trim().isNotEmpty) 'q': keyword.trim(),
      if (budget != null) 'max_price': budget.toString(),
    },
  );

  Future<String> book(Tour tour, Departure departure, int guests) => _request(
    'POST',
    'bookings',
    (j) => j['booking_code'] as String,
    body: {
      'departure_id': departure.id,
      'guest_count': guests,
      'price_vnd': tour.price,
      'starts_at_utc': departure.utc,
    },
  );

  Future<List<Booking>> bookings() => _request(
    'GET',
    'bookings',
    (j) => (j['bookings'] as List).cast<Json>().map(Booking.fromJson).toList(),
  );

  Future<void> cancel(int id) =>
      _request<void>('POST', 'cancel', (_) {}, body: {'booking_id': id});

  @override
  void dispose() {
    _closed = true;
    _client.close();
    _changes.close();
    super.dispose();
  }
}
