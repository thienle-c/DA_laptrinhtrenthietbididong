import '../models/preview_models.dart';
import 'mock_data.dart';

/// Read boundary for the preview. A future REST adapter can expose its loaded
/// snapshot here and notify PreviewStore when requests complete; widgets keep
/// receiving the same typed view models. This is not an API implementation.
abstract class PreviewRepository {
  List<PreviewUser> get users;
  List<Tour> get tours;
  List<TravelGroup> get groups;
  List<Activity> get activities;
  List<String> get departures;
  List<PreviewMessage> messages(String groupId);
  List<PreviewNotice> notices();
}

class MockPreviewRepository implements PreviewRepository {
  const MockPreviewRepository();
  @override
  List<PreviewUser> get users => MockData.users;
  @override
  List<Tour> get tours => MockData.tours;
  @override
  List<TravelGroup> get groups => MockData.groups;
  @override
  List<Activity> get activities => MockData.activities;
  @override
  List<String> get departures => MockData.departures;
  @override
  List<PreviewMessage> messages(String groupId) => MockData.messages(groupId);
  @override
  List<PreviewNotice> notices() => MockData.notices();
}
