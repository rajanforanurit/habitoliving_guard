import 'dart:convert';

import '../../config.dart';
import '../../models/json.dart';

/// Everything needed to show an incoming call, whichever way it arrived:
/// the socket (`call:incoming`), a push (`kind: incoming_call`),
/// `GET /calls/active`, or the native call screen's saved `extra` map.
///
/// It is plain data so it can cross isolates (the background push handler and
/// the native call screen keep it in their `extra` map).
class IncomingCallInfo {
  const IncomingCallInfo({
    required this.callId,
    required this.callerId,
    required this.callerRole,
    this.callerName,
    this.callerLabel,
    this.avatarFileId,
    this.avatarUrl,
    this.callToken,
    this.ringSeconds = 45,
  });

  /// Reads a socket event, a push payload or a native `extra` map. Returns
  /// null when there is no call id.
  static IncomingCallInfo? fromMap(Map<dynamic, dynamic> raw) {
    final data = <String, dynamic>{
      for (final e in raw.entries) e.key.toString(): e.value,
    };
    final callId = _s(data['callId']);
    if (callId == null || callId.trim().isEmpty) return null;

    // The backend may send a file id or a ready URL under a few names.
    String? avatarFileId = _s(
      data['callerAvatarFileId'] ??
          data['callerPhotoFileId'] ??
          data['avatarFileId'] ??
          data['photoFileId'],
    );
    String? avatarUrl = _s(
      data['callerAvatarUrl'] ?? data['callerPhotoUrl'] ?? data['avatarUrl'],
    );
    final loose = _s(data['callerAvatar'] ?? data['callerPhoto']);
    if (loose != null) {
      if (loose.startsWith('http://') || loose.startsWith('https://')) {
        avatarUrl ??= loose;
      } else {
        avatarFileId ??= loose;
      }
    }

    return IncomingCallInfo(
      callId: callId.trim(),
      callerId: _s(data['callerId']) ?? '',
      callerRole: _s(data['callerRole']) ?? '',
      callerName: _blankToNull(_s(data['callerName'])),
      callerLabel: _blankToNull(_s(data['callerLabel'])),
      avatarFileId: _blankToNull(avatarFileId),
      avatarUrl: _blankToNull(avatarUrl),
      callToken: _blankToNull(_s(data['callToken'])),
      ringSeconds: _clampRing(asIntOrNull(data['ringSeconds']) ?? 45),
    );
  }

  final String callId;
  final String callerId;

  /// `RESIDENT`, `GUARD` or `SOCIETY_ADMIN`.
  final String callerRole;
  final String? callerName;

  /// Flat for residents, gate for guards, designation for admins.
  final String? callerLabel;

  /// Profile photo as an uploaded file id (`GET /files/:id`, needs auth).
  final String? avatarFileId;

  /// Profile photo as a URL that loads without the app's token.
  final String? avatarUrl;

  /// Optional call-scoped secret from the push, sent as `X-Call-Token` by the
  /// background handler so it can decline without a fresh session token.
  final String? callToken;

  /// How long the call rings before the server marks it missed.
  final int ringSeconds;

  /// Stable UUID for this call. CallKit only accepts UUIDs; the native
  /// iOS code (AppDelegate) derives the same value from the same call id.
  String get uuid => callUuidFor(callId);

  String get displayName => callerName ?? 'Incoming call';

  /// "Flat A-101", "Security · Main gate", ...
  String? get subtitle => switch (callerRole) {
    'RESIDENT' => callerLabel == null ? 'Resident' : 'Flat $callerLabel',
    'GUARD' =>
      callerLabel == null ? 'Security guard' : 'Security · $callerLabel',
    'SOCIETY_ADMIN' => callerLabel ?? 'Society admin',
    _ => callerLabel,
  };

  /// Absolute photo URL for the native call screen, or null.
  String? get photoUrl {
    if (avatarUrl != null) return avatarUrl;
    if (avatarFileId != null) return '$kApiBaseUrl/files/$avatarFileId';
    return null;
  }

  /// True when [photoUrl] is our authenticated files endpoint.
  bool get photoNeedsAuth => avatarUrl == null && avatarFileId != null;

  /// Saved on the native call (`extra`) and read back from its events.
  /// Values are strings only: they go through platform channels and Bundles.
  Map<String, dynamic> toExtra() => <String, dynamic>{
    'callId': callId,
    'callerId': callerId,
    'callerRole': callerRole,
    'callerName': ?callerName,
    'callerLabel': ?callerLabel,
    'callerAvatarFileId': ?avatarFileId,
    'callerAvatarUrl': ?avatarUrl,
    'callToken': ?callToken,
    'ringSeconds': '$ringSeconds',
  };

  IncomingCallInfo copyWith({int? ringSeconds}) => IncomingCallInfo(
    callId: callId,
    callerId: callerId,
    callerRole: callerRole,
    callerName: callerName,
    callerLabel: callerLabel,
    avatarFileId: avatarFileId,
    avatarUrl: avatarUrl,
    callToken: callToken,
    ringSeconds: ringSeconds ?? this.ringSeconds,
  );

  static String? _blankToNull(String? s) =>
      (s == null || s.trim().isEmpty) ? null : s.trim();

  static int _clampRing(int s) => s < 5 ? 5 : (s > 120 ? 120 : s);

  /// Lenient string read: push data is all strings, socket data may hold
  /// numbers, and an unexpected object must not break an incoming call.
  static String? _s(Object? v) => switch (v) {
    final String s => s,
    final num n => '$n',
    _ => null,
  };
}

/// Turns a backend call id into the UUID used by CallKit / ConnectionService.
///
/// - Already a UUID: used as is (lower case).
/// - Hex id of up to 32 characters (a MongoDB ObjectId): left-padded with
///   zeros to 32 hex digits.
/// - Anything else: four 32-bit FNV-1a hashes with different seeds.
///
/// `HabitoCallUUID.from(_:)` in ios/Runner/HabitoCallKit.swift implements the
/// same rules, so a VoIP push and the Dart code agree on the call's UUID.
String callUuidFor(String callId) {
  final s = callId.trim().toLowerCase();
  final uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  if (uuid.hasMatch(s)) return s;

  String hex;
  if (s.isNotEmpty && s.length <= 32 && RegExp(r'^[0-9a-f]+$').hasMatch(s)) {
    hex = s.padLeft(32, '0');
  } else {
    final bytes = utf8.encode(s);
    final buf = StringBuffer();
    for (var i = 0; i < 4; i++) {
      var h = (0x811c9dc5 ^ ((i * 0x9e3779b9) & 0xffffffff)) & 0xffffffff;
      for (final b in bytes) {
        h = ((h ^ b) * 0x01000193) & 0xffffffff;
      }
      buf.write(h.toRadixString(16).padLeft(8, '0'));
    }
    hex = buf.toString();
  }
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
