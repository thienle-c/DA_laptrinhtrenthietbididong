import 'package:android_project1/ui_preview/data/mock_data.dart';
import 'package:android_project1/ui_preview/data/preview_store.dart';
import 'package:android_project1/ui_preview/models/preview_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Booking does not grant membership or location sharing', () {
    final store = PreviewStore();
    addTearDown(store.dispose);
    final groupIds = MockData.groups.map((g) => g.id).toList();
    store.update(
      () => store.bookings.add(
        Booking('test', MockData.tours.last, MockData.departures.last, 2),
      ),
    );
    expect(MockData.groups.map((g) => g.id), groupIds);
    expect(store.sharing, isFalse);
    expect(store.locationPermission, isFalse);
  });

  test('Conversation state is isolated by group and reset on logout', () {
    final store = PreviewStore();
    addTearDown(store.dispose);
    final otherLength = store.messages('g2').length;
    store
        .messages('g1')
        .add(PreviewMessage('Bạn', 'Mẫu', true, '10:00', Delivery.sent));
    expect(store.messages('g2').length, otherLength);
    store.update(() {
      store.sharing = true;
      store.locationPermission = true;
      store.user = MockData.users.last;
    });
    store.resetSession();
    expect(store.messages('g1').length, MockData.messages('g1').length);
    expect(store.sharing, isFalse);
    expect(store.locationPermission, isFalse);
    expect(store.isLeader, isFalse);
  });
}
