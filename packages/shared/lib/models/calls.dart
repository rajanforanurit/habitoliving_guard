import 'json.dart';

class CallContact {
  const CallContact({
    required this.userId,
    required this.name,
    required this.role,
    this.label,
    this.avatarFileId,
    this.phone,
    this.serverRoleLabel,
  });

  factory CallContact.fromJson(Map<String, dynamic> json) => CallContact(
    userId: asString(json['userId']),
    name: asString(json['name'], fallback: 'User'),
    role: asString(json['role'], fallback: 'RESIDENT'),
    label: asStringOrNull(json['label']),
    phone: asStringOrNull(json['phone']),
    serverRoleLabel: asStringOrNull(json['roleLabel']),
    avatarFileId: _photoId(json, const ['avatarFileId', 'photoFileId']),
  );

  final String userId;
  final String name;

  /// App role or phone-only staff category.
  final String role;

  /// Flat for residents, gate for guards, designation for admins.
  final String? label;

  /// Profile photo (uploaded file id), when the backend sends one.
  final String? avatarFileId;
  final String? phone;

  /// Display name of [role] sent by the server ("Daily Help" for MAID).
  final String? serverRoleLabel;

  String get roleLabel =>
      serverRoleLabel ??
      switch (role) {
        'RESIDENT' => 'Resident',
        'GUARD' => 'Security guard',
        'SOCIETY_ADMIN' => 'Society admin',
        _ => helpTypeLabel(role),
      };
}

class CallRecord {
  const CallRecord({
    required this.id,
    required this.callerId,
    required this.calleeId,
    required this.status,
    this.callerName,
    this.calleeName,
    this.callerLabel,
    this.calleeLabel,
    this.callerAvatarFileId,
    this.calleeAvatarFileId,
    this.createdAt,
    this.answeredAt,
    this.endedAt,
  });

  factory CallRecord.fromJson(Map<String, dynamic> json) => CallRecord(
    id: asString(json['id']),
    callerId: asString(json['callerId']),
    calleeId: asString(json['calleeId']),
    status: asString(json['status'], fallback: 'RINGING').toUpperCase(),
    callerName: asStringOrNull(json['callerName']),
    calleeName: asStringOrNull(json['calleeName']),
    callerLabel: asStringOrNull(json['callerLabel']),
    calleeLabel: asStringOrNull(json['calleeLabel']),
    callerAvatarFileId: _photoId(json, const [
      'callerAvatarFileId',
      'callerPhotoFileId',
    ]),
    calleeAvatarFileId: _photoId(json, const [
      'calleeAvatarFileId',
      'calleePhotoFileId',
    ]),
    createdAt: asDateOrNull(json['createdAt']),
    answeredAt: asDateOrNull(json['answeredAt']),
    endedAt: asDateOrNull(json['endedAt']),
  );

  final String id;
  final String callerId;
  final String calleeId;
  final String status;
  final String? callerName;
  final String? calleeName;
  final String? callerLabel;
  final String? calleeLabel;

  /// Profile photos (uploaded file ids), when the backend sends them.
  final String? callerAvatarFileId;
  final String? calleeAvatarFileId;
  final DateTime? createdAt;
  final DateTime? answeredAt;
  final DateTime? endedAt;

  Duration? get duration => (answeredAt != null && endedAt != null)
      ? endedAt!.difference(answeredAt!)
      : null;
}

class IceConfig {
  const IceConfig({required this.iceServers, required this.ringSeconds});

  factory IceConfig.fromJson(Map<String, dynamic> json) => IceConfig(
    iceServers: asMapList(json['iceServers']),
    ringSeconds: asInt(json['ringSeconds'], fallback: 45),
  );

  final List<Map<String, dynamic>> iceServers;
  final int ringSeconds;
}

/// GET /calls/active: my ringing or ongoing call.
class ActiveCall {
  const ActiveCall({
    required this.call,
    required this.isCaller,
    required this.ringSecondsLeft,
    required this.callerRole,
  });

  factory ActiveCall.fromJson(Map<String, dynamic> json) => ActiveCall(
    call: CallRecord.fromJson(json),
    isCaller: asBool(json['isCaller']),
    ringSecondsLeft: asInt(json['ringSecondsLeft']),
    callerRole: asString(json['callerRole']),
  );

  final CallRecord call;
  final bool isCaller;
  final int ringSecondsLeft;

  /// `RESIDENT`, `GUARD` or `SOCIETY_ADMIN`.
  final String callerRole;

  String get status => call.status;
}

/// One WebRTC signal stored on the server (GET /calls/:id/signals).
class CallSignal {
  const CallSignal({required this.seq, required this.type, required this.data});

  factory CallSignal.fromJson(Map<String, dynamic> json) => CallSignal(
    seq: asInt(json['seq']),
    type: asString(json['type']),
    data: asMap(json['data']),
  );

  final int seq;

  /// `offer`, `answer` or `candidate`.
  final String type;
  final Map<String, dynamic> data;
}

/// Call status plus the other person's signals since a sequence number.
class CallSignalBatch {
  const CallSignalBatch({
    required this.status,
    required this.signals,
    this.endReason,
  });

  factory CallSignalBatch.fromJson(Map<String, dynamic> json) =>
      CallSignalBatch(
        status: asString(json['status'], fallback: 'RINGING').toUpperCase(),
        endReason: asStringOrNull(json['endReason']),
        signals: asMapList(
          json['signals'],
        ).map(CallSignal.fromJson).toList(growable: false),
      );

  final String status;
  final String? endReason;
  final List<CallSignal> signals;
}

/// First non-empty string under [keys] (photo ids are optional everywhere).
String? _photoId(Map<String, dynamic> json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
  }
  return null;
}
