import '../../models/json.dart';
import '../../models/maid.dart';
import '../api_client.dart';

class MaidsApi {
  MaidsApi.admin(this._api) : _root = '/admin/domestic-help';
  MaidsApi.guard(this._api) : _root = '/guard/domestic-help';

  final ApiClient _api;
  final String _root;

  Future<MaidRoster> roster() async {
    final maids = <String, MaidProfile>{};
    var page = 1;
    late DateTime today;
    late int totalPages;
    do {
      final data = reqMap(
        await _api.get(
          '$_root/maids',
          query: {'page': '$page', 'limit': '100'},
        ),
        field: 'Daily Help roster',
      );
      today = DateTime.parse(reqString(data['today'], field: 'today'));
      totalPages = asInt(data['totalPages']);
      for (final item in asMapList(data['items'])) {
        final maid = MaidProfile.fromJson(item);
        maids[maid.id] = maid;
      }
      page++;
    } while (page <= totalPages);
    return MaidRoster(maids: maids.values.toList(), today: today);
  }

  Future<List<MaidProperty>> properties() async => asMapList(
    await _api.get('$_root/maid-properties'),
  ).map(MaidProperty.fromJson).toList();

  Future<void> create(
    Map<String, dynamic> profile,
    Iterable<String> flatIds,
  ) async {
    await _api.post(
      '$_root/maids',
      body: {...profile, 'flatIds': flatIds.toList()},
    );
  }

  Future<void> update(String id, Map<String, dynamic> patch) async {
    await _api.patch('$_root/maids/$id', body: patch);
  }

  Future<void> updateProperties(
    String id,
    Map<String, List<String>> changes,
  ) async {
    await _api.patch('$_root/maids/$id/properties', body: changes);
  }

  /// Returns true when an earlier request already marked this date.
  Future<bool> markAttendance(String id, String date) async {
    final result = reqMap(
      await _api.put('$_root/maids/$id/attendance', body: {'date': date}),
      field: 'Daily Help attendance',
    );
    return asBool(result['alreadyMarked']);
  }
}
