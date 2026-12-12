import 'dart:convert';

import 'package:android_project1/features/thien/contracts/thien_integrations.dart';
import 'package:android_project1/features/thien/controllers/announcement_controller.dart';
import 'package:android_project1/features/thien/models/auth_session.dart';
import 'package:android_project1/features/thien/models/group_announcement.dart';
import 'package:android_project1/features/thien/repositories/announcement_repository.dart';
import 'package:android_project1/features/thien/services/thien_api_config.dart';
import 'package:android_project1/features/thien/services/thien_http_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('AnnouncementController', () {
    test('Trạng thái đã đọc độc lập giữa từng người và phân quyền đăng thông báo ở backend', () async {
      final server = _FakeAnnouncementServer();

      final leaderAuth = DevMockAuthSessionProvider(
        initialSession: const AuthSession(
          userId: 1,
          fullName: 'Trưởng đoàn',
          role: 'leader',
          accessToken: 'token-leader',
        ),
      );
      final memberAuth = DevMockAuthSessionProvider(
        initialSession: const AuthSession(
          userId: 2,
          fullName: 'Khách B',
          role: 'customer',
          accessToken: 'token-member',
        ),
      );

      final leaderCtrl = AnnouncementController(
        authProvider: leaderAuth,
        repository: AnnouncementRepository(
          httpClient: ThienHttpClient(
            config: const ThienApiConfig(
              apiBaseUrl: 'https://example.test/api',
              wsUrl: 'wss://example.test/ws',
            ),
            authProvider: leaderAuth,
            httpClient: server.createClient(),
          ),
        ),
      );
      final memberCtrl = AnnouncementController(
        authProvider: memberAuth,
        repository: AnnouncementRepository(
          httpClient: ThienHttpClient(
            config: const ThienApiConfig(
              apiBaseUrl: 'https://example.test/api',
              wsUrl: 'wss://example.test/ws',
            ),
            authProvider: memberAuth,
            httpClient: server.createClient(),
          ),
        ),
      );

      await leaderCtrl.initialize();
      await memberCtrl.initialize();

      expect(leaderCtrl.canPost, isTrue);
      expect(memberCtrl.canPost, isFalse);

      // Khách B cố gọi API đăng thông báo -> bị backend từ chối 403
      final memberPostErr = await memberCtrl.createAnnouncement(
        groupId: 10,
        title: 'Thông báo trái phép',
        body: 'Nội dung',
        category: AnnouncementCategory.general,
      );
      expect(memberPostErr, contains('Chỉ trưởng đoàn'));

      // Trưởng đoàn đăng thông báo hợp lệ
      final leaderPostErr = await leaderCtrl.createAnnouncement(
        groupId: 10,
        title: 'Đổi giờ xe đón',
        body: 'Xe đón sớm hơn 15 phút.',
        category: AnnouncementCategory.scheduleChange,
      );
      expect(leaderPostErr, isNull);

      await memberCtrl.refresh();
      expect(memberCtrl.items.length, 1);
      expect(memberCtrl.items.first.isRead, isFalse);

      // Trưởng đoàn đánh dấu đã đọc -> Khách B vẫn phải là chưa đọc
      await leaderCtrl.markAsRead(leaderCtrl.items.first.id);
      await memberCtrl.refresh();
      expect(leaderCtrl.items.first.isRead, isTrue);
      expect(memberCtrl.items.first.isRead, isFalse);

      // Kiểm tra validation đầu vào phía controller
      final shortTitleErr = await leaderCtrl.createAnnouncement(
        groupId: 10,
        title: 'AB',
        body: 'Nội dung hợp lệ',
        category: AnnouncementCategory.general,
      );
      expect(shortTitleErr, contains('3 đến 150'));

      final emptyBodyErr = await leaderCtrl.createAnnouncement(
        groupId: 10,
        title: 'Tiêu đề hợp lệ',
        body: '   ',
        category: AnnouncementCategory.general,
      );
      expect(emptyBodyErr, contains('1 đến 3000'));

      // Chống gửi trùng khi gọi đồng thời 2 lần
      final firstCall = leaderCtrl.createAnnouncement(
        groupId: 10,
        title: 'Thông báo đồng thời',
        body: 'Nội dung thông báo đồng thời',
        category: AnnouncementCategory.general,
      );
      final secondCall = leaderCtrl.createAnnouncement(
        groupId: 10,
        title: 'Thông báo đồng thời',
        body: 'Nội dung thông báo đồng thời',
        category: AnnouncementCategory.general,
      );
      final results = await Future.wait([firstCall, secondCall]);
      expect(results[0], isNull);
      expect(results[1], contains('Đang gửi'));
      expect(leaderCtrl.submitting, isFalse);

      leaderCtrl.dispose();
      memberCtrl.dispose();
    });

    test('Xử lý lỗi máy chủ khi đăng thông báo và reset submitting', () async {
      final auth = DevMockAuthSessionProvider(
        initialSession: const AuthSession(
          userId: 1,
          fullName: 'Trưởng đoàn',
          role: 'leader',
          accessToken: 'token-leader',
        ),
      );
      final errorHttp = MockClient((req) async {
        if (req.method == 'GET') {
          return _jsonRes({
            'ok': true,
            'data': {'items': <dynamic>[], 'can_post': true},
          }, 200);
        }
        return _jsonRes({
          'ok': false,
          'error': {'code': 'SERVER_ERROR', 'message': 'Lỗi lưu MySQL.'},
        }, 500);
      });

      final ctrl = AnnouncementController(
        authProvider: auth,
        repository: AnnouncementRepository(
          httpClient: ThienHttpClient(
            config: const ThienApiConfig(
              apiBaseUrl: 'https://example.test/api',
              wsUrl: 'wss://example.test/ws',
            ),
            authProvider: auth,
            httpClient: errorHttp,
          ),
        ),
      );

      await ctrl.initialize();
      final err = await ctrl.createAnnouncement(
        groupId: 10,
        title: 'Thông báo thử lỗi',
        body: 'Nội dung thử lỗi',
        category: AnnouncementCategory.general,
      );
      expect(err, 'Lỗi lưu MySQL.');
      expect(ctrl.submitting, isFalse);
      expect(ctrl.items, isEmpty);

      ctrl.dispose();
    });
  });
}

http.Response _jsonRes(Object data, int statusCode) {
  return http.Response.bytes(
    utf8.encode(jsonEncode(data)),
    statusCode,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

class _FakeAnnouncementServer {
  final Map<String, ({int userId, String role})> _tokens = {
    'token-leader': (userId: 1, role: 'leader'),
    'token-member': (userId: 2, role: 'member'),
  };
  final List<Map<String, dynamic>> _announcements = [];
  final Map<int, Set<int>> _readsByAnnouncement = {};
  int _nextId = 1;

  http.Client createClient() {
    return MockClient((request) async {
      final token = (request.headers['Authorization'] ?? '').replaceFirst(
        'Bearer ',
        '',
      );
      final auth = _tokens[token];
      if (auth == null) {
        return _jsonRes({
          'ok': false,
          'error': {'code': 'UNAUTHORIZED', 'message': 'Hết phiên.'},
        }, 401);
      }

      if (request.url.path.endsWith('/announcements/index.php') &&
          request.method == 'GET') {
        final items = _announcements.map((a) {
          final id = a['id'] as int;
          final isRead = (_readsByAnnouncement[id] ?? {}).contains(auth.userId);
          return {
            ...a,
            'is_read': isRead,
            'read_at': isRead ? DateTime.now().toUtc().toIso8601String() : null,
          };
        }).toList();

        return _jsonRes({
          'ok': true,
          'data': {'items': items, 'can_post': auth.role == 'leader'},
        }, 200);
      }

      if (request.url.path.endsWith('/announcements/index.php') &&
          request.method == 'POST') {
        if (auth.role != 'leader') {
          return _jsonRes({
            'ok': false,
            'error': {
              'code': 'FORBIDDEN_POST_ANNOUNCEMENT',
              'message': 'Chỉ trưởng đoàn hoặc HDV mới được đăng thông báo.',
            },
          }, 403);
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final created = {
          'id': _nextId++,
          'group_id': body['group_id'],
          'group_name': 'Đoàn Hạ Long',
          'author_id': auth.userId,
          'author_name': 'Trưởng đoàn',
          'title': body['title'],
          'body': body['body'],
          'category': body['category'],
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'is_read': false,
          'read_at': null,
        };
        _announcements.insert(0, created);
        return _jsonRes({
          'ok': true,
          'data': {'announcement': created},
        }, 201);
      }

      if (request.url.path.endsWith('/announcements/read.php') &&
          request.method == 'POST') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final annId = (body['announcement_id'] as num).toInt();
        _readsByAnnouncement.putIfAbsent(annId, () => <int>{}).add(auth.userId);
        return _jsonRes({
          'ok': true,
          'data': {
            'announcement_id': annId,
            'user_id': auth.userId,
            'is_read': true,
            'read_at': DateTime.now().toUtc().toIso8601String(),
          },
        }, 200);
      }

      return http.Response('{}', 404);
    });
  }
}
