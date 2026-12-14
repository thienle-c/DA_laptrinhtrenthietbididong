import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Device-local, read-only grant. This never creates a REST or WebSocket session.
class OfflineItineraryAccess {
  const OfflineItineraryAccess(this.storage);

  final FlutterSecureStorage storage;
  static const _key = 'cmp177_offline_itinerary_grant_v1';
  static const maxAge = Duration(hours: 8);

  static String fingerprint(String token) =>
      sha256.convert(utf8.encode('CMP177-itinerary-v1:$token')).toString();

  Future<OfflineItineraryGrant?> read() async {
    final raw = await storage.read(key: _key);
    if (raw == null) return null;
    final json = jsonDecode(raw) as Map<String, dynamic>;
    return OfflineItineraryGrant(
      server: json['server'] as String,
      userId: json['user_id'] as int,
      fingerprint: json['fingerprint'] as String,
      expiresAtUtc: DateTime.parse(json['expires_at_utc'] as String),
    );
  }

  Future<void> write(OfflineItineraryGrant grant) => storage.write(
    key: _key,
    value: jsonEncode({
      'server': grant.server,
      'user_id': grant.userId,
      'fingerprint': grant.fingerprint,
      'expires_at_utc': grant.expiresAtUtc.toIso8601String(),
    }),
  );

  Future<void> clear() => storage.delete(key: _key);
}

class OfflineItineraryGrant {
  const OfflineItineraryGrant({
    required this.server,
    required this.userId,
    required this.fingerprint,
    required this.expiresAtUtc,
  });

  final String server;
  final int userId;
  final String fingerprint;
  final DateTime expiresAtUtc;

  bool matches(String server, String token) =>
      this.server == server && fingerprint == OfflineItineraryAccess.fingerprint(token);

  bool validAt(DateTime time) => time.isBefore(expiresAtUtc);
}
