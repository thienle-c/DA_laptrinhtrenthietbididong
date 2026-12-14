import 'dart:convert';
import 'dart:io';

import 'package:android_project1/features/thien/contracts/thien_integrations.dart';
import 'package:android_project1/features/thien/models/auth_session.dart';
import 'package:android_project1/features/thien/services/thien_api_config.dart';
import 'package:android_project1/features/thien/services/thien_api_exception.dart';
import 'package:android_project1/features/thien/services/thien_http_client.dart';
import 'package:android_project1/features/viet/models/itinerary.dart';
import 'package:android_project1/features/viet/repositories/itinerary_repository.dart';
import 'package:android_project1/features/viet/services/itinerary_local_db.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  const account = (server: 'https://one.invalid', userId: 42);
  final expires = DateTime.now().toUtc().add(const Duration(hours: 1));

  test(
    'Tải, đồng bộ, giữ bản tốt và mở lại SQLite theo máy chủ/tài khoản/đoàn',
    () async {
      final folder = await Directory.systemTemp.createTemp('cmp177-viet-test-');
      final file = path.join(folder.path, 'test.db');
      ItineraryLocalDb open() =>
          ItineraryLocalDb(factory: databaseFactoryFfi, databasePath: file);
      var db = open();
      addTearDown(() async {
        await db.close();
        await databaseFactoryFfi.deleteDatabase(file);
        await folder.delete();
      });
      var mode = 200;
      var status = 'scheduled';
      var hour = 8;
      ItineraryRepository repo() => ItineraryRepository(
        account: account,
        localDb: db,
        offlineUntil: expires,
        http: _client((req) {
          if (mode == 0) throw http.ClientException('Offline', req.url);
          final group = int.parse(req.url.queryParameters['group_id']!);
          return mode == 200 ? _reply(group, status, hour) : _failure(mode);
        }),
      );
      var online = repo();
      expect((await online.load(1)).savedAt, isNull);
      await online.load(1, download: true);
      await online.load(2, download: true);
      status = 'updated';
      hour = 9;
      expect(
        (await online.load(1)).snapshot!.items.single.status,
        ItineraryStatus.updated,
      );
      status = 'cancelled';
      hour = 10;
      expect(
        (await online.load(1)).snapshot!.items.single.status,
        ItineraryStatus.cancelled,
      );
      mode = 0;
      await expectLater(
        online.load(1, download: true),
        throwsA(isA<ThienApiException>()),
      );
      await db.close();
      db = open();
      online = repo();
      final offline = await online.load(1);
      expect(offline.offline, isTrue);
      expect(offline.snapshot!.items.single.status, ItineraryStatus.cancelled);
      expect(offline.snapshot!.items.single.startsAtUtc.hour, 10);
      expect(offline.savedAt!.hour, 10);
      expect(
        (await online.load(2)).snapshot!.items.single.status,
        ItineraryStatus.scheduled,
      );
      expect(await db.read((server: account.server, userId: 43), 1), isNull);
      expect(
        await db.read((server: 'https://two.invalid', userId: 42), 1),
        isNull,
      );
      expect((await online.load(3)).snapshot, isNull);
    },
  );

  test('403 thu hồi bản tải đoàn, 401 thu hồi bản tải tài khoản', () async {
    final db = ItineraryLocalDb(
      factory: databaseFactoryFfi,
      databasePath: inMemoryDatabasePath,
    );
    addTearDown(db.close);
    var mode = 200;
    var invalidations = 0;
    final repo = ItineraryRepository(
      account: account,
      localDb: db,
      offlineUntil: expires,
      onSessionInvalid: () async {
        invalidations++;
      },
      http: _client((req) {
        final group = int.parse(req.url.queryParameters['group_id']!);
        if (mode == 0) throw http.ClientException('Offline', req.url);
        return mode == 200 ? _reply(group, 'scheduled', 8) : _failure(mode);
      }),
    );
    await repo.load(1, download: true);
    await repo.load(2, download: true);
    mode = 403;
    await expectLater(repo.load(1), throwsA(isA<ThienApiException>()));
    expect(await db.read(account, 1), isNull);
    expect(await db.read(account, 2), isNotNull);
    mode = 401;
    await expectLater(repo.load(2), throwsA(isA<ThienApiException>()));
    expect(await db.groups(account), isEmpty);
    expect(invalidations, 1);
    expect(repo.canReadOffline, isFalse);
  });
}

ThienHttpClient _client(http.Response Function(http.Request) response) =>
    ThienHttpClient(
      config: const ThienApiConfig(
        apiBaseUrl: 'https://one.invalid',
        wsUrl: 'wss://one.invalid',
      ),
      authProvider: DevMockAuthSessionProvider(
        initialSession: const AuthSession(
          userId: 42,
          fullName: 'Fixture',
          role: 'member',
          accessToken: 'fixture',
        ),
      ),
      httpClient: MockClient((request) async => response(request)),
    );

http.Response _reply(int group, String status, int hour) {
  final time = DateTime.utc(2026, 12, 20, hour).toIso8601String();
  return http.Response.bytes(
    utf8.encode(
      jsonEncode({
        'ok': true,
        'data': {
          'group_id': group,
          'group_name': 'Đoàn $group',
          'server_time_utc': time,
          'items': [
            {
              'itinerary_item_id': group * 10,
              'group_id': group,
              'title': 'Hoạt động',
              'starts_at_utc': time,
              'updated_at_utc': time,
              'status': status,
              'sort_order': 1,
            },
          ],
        },
      }),
    ),
    200,
  );
}

http.Response _failure(int status) => http.Response(
  '{"ok":false,"error":{"code":"ACCESS_DENIED","message":"Access denied"}}',
  status,
);
