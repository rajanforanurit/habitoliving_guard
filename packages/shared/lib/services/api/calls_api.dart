import '../../models/calls.dart';
import '../../models/json.dart';
import '../api_client.dart';

class CallsApi {
  CallsApi(this._api);

  final ApiClient _api;

  Future<IceConfig> iceServers() async {
    final data = await _api.get('/calls/ice-servers');
    return IceConfig.fromJson(reqMap(data, field: 'ice'));
  }

  Future<List<CallContact>> callContacts({String? role, String? search}) async {
    final data = await _api.get(
      '/calls/contacts',
      query: {
        'limit': '100',
        if (role != null && role.isNotEmpty) 'role': role,
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
      },
    );
    return asMapList(data).map(CallContact.fromJson).toList(growable: false);
  }

  Future<List<CallContact>> guardStaff({String? search}) async {
    try {
      final data = await _api.get(
        '/calls/staff',
        query: {
          'limit': '100',
          if (search != null && search.trim().isNotEmpty)
            'search': search.trim(),
        },
      );
      return asMapList(data).map(CallContact.fromJson).toList(growable: false);
    } on ApiException catch (error) {
      // Before the staff route existed, /calls/:id treated "staff" as an ID.
      final missingStaffRoute =
          error.statusCode == 404 ||
          (error.statusCode == 422 &&
              error.code == 'VALIDATION_ERROR' &&
              asMapList(error.details).any(
                (issue) =>
                    issue['location'] == 'params' &&
                    issue['path'] == 'id' &&
                    issue['message'] == 'Invalid id',
              ));
      if (!missingStaffRoute) rethrow;
      return callContacts(role: 'SOCIETY_ADMIN', search: search);
    }
  }

  Future<PageResult<CallRecord>> callHistory({
    int page = 1,
    int limit = 30,
  }) async {
    final data = await _api.get(
      '/calls/history',
      query: {'page': '$page', 'limit': '$limit'},
    );
    return PageResult.from(data, _api.lastMeta, CallRecord.fromJson);
  }

  Future<CallRecord> startCall(String calleeId) async {
    final data = await _api.post('/calls', body: {'calleeId': calleeId});
    return CallRecord.fromJson(reqMap(data, field: 'call'));
  }

  Future<CallRecord> callStatus(String id) async {
    final data = await _api.get('/calls/$id');
    return CallRecord.fromJson(reqMap(data, field: 'call'));
  }

  /// My ringing or ongoing call, or null.
  Future<ActiveCall?> activeCall() async {
    final data = await _api.get('/calls/active');
    final map = asMapOrNull(data);
    if (map == null || map.isEmpty) return null;
    return ActiveCall.fromJson(map);
  }

  /// Sends offer / answer / ICE candidates through the API (stored on the call
  /// and pushed to the other phone), so they arrive even without a socket.
  Future<void> sendCallSignals(
    String id,
    List<Map<String, dynamic>> signals,
  ) async {
    await _api.post('/calls/$id/signals', body: {'signals': signals});
  }

  /// Call status plus the other person's signals after [after].
  Future<CallSignalBatch> callSignals(String id, {int after = 0}) async {
    final data = await _api.get(
      '/calls/$id/signals',
      query: {'after': '$after'},
    );
    return CallSignalBatch.fromJson(reqMap(data, field: 'signals'));
  }

  Future<void> acceptCall(String id) async => _api.post('/calls/$id/accept');
  Future<void> rejectCall(String id) async => _api.post('/calls/$id/reject');
  Future<void> cancelCall(String id) async => _api.post('/calls/$id/cancel');
  Future<void> endCall(String id) async => _api.post('/calls/$id/end');
}
