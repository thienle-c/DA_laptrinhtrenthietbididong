import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

/// Device-local, read-only grant. This never creates a REST or WebSocket session.
class OfflineItineraryAccess {
  const OfflineItineraryAccess({
    this.channel = const MethodChannel('cmp177/offline_itinerary_grant'),
  });

  final MethodChannel channel;
  static const maxAge = Duration(hours: 8);

  Future<List<int>> clock() async =>
      (await channel.invokeListMethod<int>('clock'))!;

  static DateTime deadline(DateTime server, DateTime tokenExpiry) {
    final cap = server.add(maxAge);
    return tokenExpiry.isBefore(cap) ? tokenExpiry : cap;
  }

  static String fingerprint(String token) =>
      sha256.convert(utf8.encode('CMP177-itinerary-v1:$token')).toString();

  Future<OfflineItineraryGrant?> read() async {
    final raw = await channel.invokeMethod<String>('read');
    if (raw == null) return null;
    final json = jsonDecode(raw) as Map<String, dynamic>;
    if (json['boot'] == null) {
      await clear();
      return null;
    }
    return OfflineItineraryGrant(
      server: json['server'] as String,
      userId: json['user_id'] as int,
      fingerprint: json['fingerprint'] as String,
      issued: DateTime.parse(json['issued'] as String),
      elapsed: json['elapsed'] as int,
      boot: json['boot'] as int,
      expiresAtUtc: DateTime.parse(json['expires_at_utc'] as String),
    );
  }

  Future<void> write(OfflineItineraryGrant grant) => channel.invokeMethod<void>(
    'write',
    jsonEncode({
      'server': grant.server,
      'user_id': grant.userId,
      'fingerprint': grant.fingerprint,
      'issued': grant.issued.toIso8601String(),
      'elapsed': grant.elapsed,
      'boot': grant.boot,
      'expires_at_utc': grant.expiresAtUtc.toIso8601String(),
    }),
  );

  Future<void> clear() => channel.invokeMethod<void>('clear');
}

class OfflineItineraryGrant {
  const OfflineItineraryGrant({
    required this.server,
    required this.userId,
    required this.fingerprint,
    required this.expiresAtUtc,
    required this.issued,
    required this.elapsed,
    required this.boot,
  });

  final String server;
  final int userId;
  final String fingerprint;
  final DateTime expiresAtUtc;
  final DateTime issued;
  final int elapsed;
  final int boot;

  bool accepts(DateTime wall, List<int> clock) {
    if (clock.last != boot || clock.first < elapsed) return false;
    final expected = issued.add(Duration(milliseconds: clock.first - elapsed));
    return wall.difference(expected).abs() <= const Duration(seconds: 60) &&
        validAt(expected) &&
        validAt(wall);
  }

  bool matches(String server, String token) =>
      this.server == server &&
      fingerprint == OfflineItineraryAccess.fingerprint(token);

  bool validAt(DateTime time) => time.isBefore(expiresAtUtc);
}
