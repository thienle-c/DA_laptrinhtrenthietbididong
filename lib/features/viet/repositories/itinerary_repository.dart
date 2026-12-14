import '../../thien/contracts/thien_integrations.dart';
import '../../thien/models/auth_session.dart';
import '../../thien/services/thien_api_exception.dart';
import '../../thien/services/thien_http_client.dart';
import '../models/itinerary.dart';
import '../services/itinerary_local_db.dart';

typedef ItineraryViewData = ({
  ItinerarySnapshot? snapshot,
  DateTime? savedAt,
  bool offline,
});
typedef ItineraryDetailData = ({ItineraryItem? item, bool offline});

class ItineraryRepository
    implements GroupAccessProvider, ItinerarySourceProvider {
  ItineraryRepository({
    required this.account,
    required this.localDb,
    required this.offlineUntil,
    this.http,
    this.onSessionInvalid,
  });

  final ItineraryAccount account;
  final ItineraryLocalDb localDb;
  final DateTime? offlineUntil;
  final ThienHttpClient? http;
  final Future<void> Function()? onSessionInvalid;
  bool _invalid = false;
  final _forbiddenGroups = <int>{};

  bool get canReadOffline =>
      !_invalid &&
      DateTime.now().toUtc().isBefore(offlineUntil ?? DateTime.utc(1970));
  bool get offlineOnly => http == null;

  @override
  Future<List<TourGroupSummary>> fetchMyActiveGroups() async {
    final result = await _request('/itineraries/index.php');
    final groups = (result['groups'] as List)
        .cast<Map<String, dynamic>>()
        .map(
          (json) => TourGroupSummary(
            groupId: json['group_id'] as int,
            groupName: json['group_name'] as String,
            memberRole: json['member_role'] as String,
            isActiveMember: json['is_active_member'] == true,
          ),
        )
        .where((group) => group.isActiveMember)
        .toList(growable: false);
    await retainGroups(groups.map((group) => group.groupId).toSet());
    return groups;
  }

  Future<void> retainGroups(Set<int> activeGroupIds) async {
    final saved = await localDb.groups(account);
    _forbiddenGroups.removeAll(activeGroupIds);
    for (final groupId in saved.keys.where(
      (id) => !activeGroupIds.contains(id),
    )) {
      _forbiddenGroups.add(groupId);
      await remove(groupId);
    }
  }

  Future<Map<int, String>> savedGroups() async =>
      canReadOffline ? await localDb.groups(account) : {};

  Future<ItinerarySnapshot> online(int groupId) async {
    final result = await _request('/itineraries/index.php', groupId: groupId);
    final items = (result['items'] as List)
        .cast<Map<String, dynamic>>()
        .map(ItineraryItem.fromJson)
        .toList(growable: false);
    if (result['group_id'] != groupId ||
        items.any((item) => item.groupId != groupId)) {
      throw const FormatException('Itinerary response group mismatch');
    }
    return ItinerarySnapshot(
      groupId: groupId,
      groupName: result['group_name'] as String,
      items: items,
      serverTimeUtc: DateTime.parse(result['server_time_utc'] as String)
          .toUtc(),
    );
  }

  Future<ItineraryViewData> load(int groupId, {bool download = false}) async {
    ItinerarySnapshot? data;
    try {
      if (download && !canReadOffline) {
        throw const ThienApiException(
          kind: ThienApiErrorKind.validation,
          code: 'OFFLINE_GRANT_UNAVAILABLE',
          message: 'Cần xác thực lại để tải lịch trình ngoại tuyến.',
        );
      }
      data = await online(groupId);
    } on ThienApiException catch (error) {
      if (error.kind != ThienApiErrorKind.network || download) rethrow;
    }
    if (_invalid || _forbiddenGroups.contains(groupId)) {
      throw const ThienApiException(
        kind: ThienApiErrorKind.forbidden,
        code: 'ITINERARY_ACCESS_REMOVED',
        message: 'Quyền xem lịch trình của đoàn không còn hiệu lực.',
      );
    }
    if (!canReadOffline) {
      return (snapshot: data, savedAt: null, offline: data == null);
    }
    if (data != null) await localDb.write(account, data, download: download);
    final saved = await localDb.read(account, groupId);
    return (
      snapshot: data ?? saved,
      savedAt: saved?.serverTimeUtc,
      offline: data == null,
    );
  }

  Future<ItineraryDetailData> detail(int groupId, int itemId) async {
    try {
      final result = await _request(
        '/itineraries/detail.php',
        groupId: groupId,
        itemId: itemId,
      );
      final item = ItineraryItem.fromJson(
        result['item'] as Map<String, dynamic>,
      );
      if (item.groupId != groupId || item.id != itemId) {
        throw const FormatException('Itinerary detail mismatch');
      }
      return (item: item, offline: false);
    } on ThienApiException catch (error) {
      if (error.kind != ThienApiErrorKind.network) rethrow;
      if (!canReadOffline || _forbiddenGroups.contains(groupId)) {
        return (item: null, offline: true);
      }
      final saved = await localDb.read(account, groupId);
      return (
        item: saved?.items.where((item) => item.id == itemId).firstOrNull,
        offline: true,
      );
    }
  }

  Future<void> remove(int groupId) => localDb.remove(account, groupId: groupId);

  @override
  Future<List<ItineraryDepartureItem>> fetchDeparturesForUser({
    required int userId,
    required List<int> activeGroupIds,
  }) async {
    if (userId != account.userId) throw StateError('Account mismatch');
    final snapshots = await Future.wait(activeGroupIds.map(online));
    return [
      for (final group in snapshots)
        for (final item in group.items)
          ItineraryDepartureItem(
            itineraryItemId: item.id.toString(),
            groupId: item.groupId,
            groupName: group.groupName,
            title: item.title,
            departureAtUtc: item.startsAtUtc,
            meetingPoint: item.locationName,
            isCancelled: item.status == ItineraryStatus.cancelled,
          ),
    ];
  }

  Future<Map<String, dynamic>> _request(
    String path, {
    int? groupId,
    int? itemId,
  }) async {
    if (http == null) {
      throw const ThienApiException(
        kind: ThienApiErrorKind.network,
        code: 'OFFLINE_ONLY',
        message: 'Đang mở lịch đã tải.',
      );
    }
    try {
      return await http!.getJson(
        path,
        queryParameters: {
          if (groupId != null) 'group_id': groupId.toString(),
          if (itemId != null) 'itinerary_item_id': itemId.toString(),
        },
      );
    } on ThienApiException catch (error) {
      if (error.isAuthFailure || error.statusCode == 401) {
        _invalid = true;
        await localDb.remove(account);
        await onSessionInvalid?.call();
      } else if (groupId != null &&
          (error.isForbidden || error.statusCode == 403)) {
        _forbiddenGroups.add(groupId);
        await remove(groupId);
      }
      rethrow;
    }
  }
}
