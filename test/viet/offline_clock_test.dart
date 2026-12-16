import 'package:android_project1/features/viet/services/offline_itinerary_access.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final start = DateTime.utc(2026, 12, 16);
  for (final hours in [1, 12]) {
    test('Token ${hours}h, expiry and device clock rollback', () {
      final deadline = OfflineItineraryAccess.deadline(
        start,
        start.add(Duration(hours: hours)),
      );
      final limit = Duration(hours: hours == 1 ? 1 : 8);
      expect(deadline, start.add(limit));
      final grant = OfflineItineraryGrant(
        server: 'fixture',
        userId: 1,
        fingerprint: 'test',
        expiresAtUtc: deadline,
        issued: start,
        elapsed: 100,
        boot: 2,
      );
      expect(grant.accepts(start.toLocal(), [100, 2]), isTrue);
      expect(grant.accepts(start, [100, 3]), isFalse);
      expect(
        grant.accepts(start.subtract(const Duration(hours: 1)), [100, 2]),
        isFalse,
      );
      expect(grant.accepts(deadline, [100, 2]), isFalse);
      expect(grant.accepts(start, [100 + limit.inMilliseconds, 2]), isFalse);
    });
  }
}
