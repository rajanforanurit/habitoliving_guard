import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../config.dart';
import '../api_client.dart';
import 'incoming_call_info.dart';
import 'native_call_ui.dart';

/// Push kinds that end a call that may still be ringing on this phone.
const Set<String> kCallEndPushKinds = {
  'call_cancelled',
  'call_ended',
  'call_missed',
  'call_rejected',
  'call_answered',
  'call_answered_elsewhere',
};

/// True for `incoming_call` and the call-ending kinds above.
bool isCallPush(Map<String, dynamic> data) {
  final kind = data['kind']?.toString();
  return kind == 'incoming_call' || kCallEndPushKinds.contains(kind);
}

/// Old notification channel the backend's call push used. If the push still
/// carries a `notification` block, Android shows it as a plain notification;
/// the native call screen replaces it.
const String _legacyCallChannelId = 'habito_calls_v1';

/// Same key as CallReadiness.lastBackgroundCallKey (not imported, to keep the
/// background isolate's imports small): when a call push last woke the app
/// while it was closed. The call setup screen shows it, which tells a support
/// person at a glance whether pushes reach this phone at all.
const String _lastBackgroundCallKey = 'habito_last_bg_call_push_v1';

/// Runs in the FCM background isolate (app in the background or closed).
/// Returns true when [message] was a call push.
///
/// Android: shows the native incoming call (full screen when locked, heads-up
/// with Answer / Decline otherwise) and stops it when the caller hangs up.
/// iOS: nothing; a closed iOS app is woken for calls by VoIP pushes, which the
/// native code (HabitoCallKit.swift) turns into CallKit.
Future<bool> handleCallPushInBackground(RemoteMessage message) async {
  final data = message.data;
  final kind = data['kind']?.toString();
  if (kind == 'incoming_call') {
    await _showIncomingInBackground(data, message.sentTime);
    return true;
  }
  if (kCallEndPushKinds.contains(kind)) {
    final callId = data['callId']?.toString();
    if (callId != null && callId.isNotEmpty) await _endInBackground(callId);
    return true;
  }
  return false;
}

Future<void> _showIncomingInBackground(
  Map<String, dynamic> data,
  DateTime? sentTime,
) async {
  if (!Platform.isAndroid) return;
  final info = IncomingCallInfo.fromMap(data);
  if (info == null) return;
  unawaited(_recordBackgroundCallPush());

  final token = await _BackgroundCalls.accessToken();

  // How long the call has left to ring. The age compares the sender's clock
  // with this phone's, so a phone whose clock runs fast made every call look
  // "late" and never rang. A push that looks late is now checked with the
  // server instead of being dropped.
  final age = _pushAge(data, sentTime);
  var left = info.ringSeconds - age.inSeconds;
  if (left <= 2) {
    final result = await _BackgroundCalls.status(info, token);
    final status = result.status;
    if (status != null && status != 'RINGING') {
      debugPrint('[call] late call push ignored (${age.inSeconds}s, $status)');
      return;
    }
    // Still ringing on the server (or it could not be reached): ring. The
    // watch below stops it as soon as the server says the call is over.
    left = info.ringSeconds;
  }
  if (await NativeCallClosing.isClosing(info.uuid)) return;

  await _removePlainCallNotification();

  // Decline / time-out tapped while the app stays closed are delivered to
  // [habitoCallkitBackgroundHandler] in its own isolate.
  try {
    await FlutterCallkitIncoming.onBackgroundMessage(
      habitoCallkitBackgroundHandler,
    );
  } catch (e) {
    debugPrint('[call] background call handler not registered: $e');
  }

  final shown = info.copyWith(ringSeconds: left);
  await NativeCallUi.instance.showIncoming(shown, accessToken: token);
  _watchWhileRinging(shown, token);
}

/// Stops the native ringing as soon as the call is no longer ringing on the
/// server (caller hung up, answered on another phone, ...). Returns at once:
/// the FCM plugin handles background messages one at a time, so waiting here
/// would hold back the next push (for example the "call cancelled" one).
void _watchWhileRinging(IncomingCallInfo info, String? token) {
  final started = DateTime.now();
  var authFailures = 0;
  var busy = false;
  Timer.periodic(const Duration(seconds: 2), (timer) async {
    if (busy) return;
    busy = true;
    try {
      if (DateTime.now().difference(started).inSeconds > info.ringSeconds + 5) {
        timer.cancel();
        return;
      }
      final pending = await NativeCallUi.instance.activeCalls();
      final mine = pending
          .where((p) => p.info.callId == info.callId)
          .firstOrNull;
      if (mine == null || mine.accepted) {
        // Answered (the app takes over), declined or timed out.
        timer.cancel();
        return;
      }
      final result = await _BackgroundCalls.status(info, token);
      if (result.unauthorized) {
        // The stored session token expired; the "call cancelled" push or the
        // ring timeout will stop the ringing instead.
        if (++authFailures >= 3) timer.cancel();
        return;
      }
      final status = result.status;
      if (status == null || status == 'RINGING') return;
      timer.cancel();
      // The backend sends the "Missed call" notification itself.
      await NativeCallUi.instance.dismiss(info.callId);
    } catch (e) {
      debugPrint('[call] ringing watch failed: $e');
    } finally {
      busy = false;
    }
  });
}

/// Age of a call push by the phone's clock: FCM's sent time, else the
/// backend's `sentAt` (ms). Zero when neither is there.
Duration _pushAge(Map<String, dynamic> data, DateTime? sentTime) {
  var sent = sentTime;
  if (sent == null) {
    final ms = int.tryParse('${data['sentAt'] ?? ''}');
    if (ms != null && ms > 0) sent = DateTime.fromMillisecondsSinceEpoch(ms);
  }
  if (sent == null) return Duration.zero;
  final age = DateTime.now().difference(sent);
  return age.isNegative ? Duration.zero : age;
}

Future<void> _recordBackgroundCallPush() async {
  try {
    await SharedPreferencesAsync().setInt(
      _lastBackgroundCallKey,
      DateTime.now().millisecondsSinceEpoch,
    );
  } catch (_) {}
}

Future<void> _endInBackground(String callId) async {
  final pending = await NativeCallUi.instance.activeCalls();
  final mine = pending.where((p) => p.info.callId == callId).firstOrNull;
  if (mine == null || mine.accepted) return;
  await NativeCallUi.instance.dismiss(callId);
}

Future<void> _removePlainCallNotification() async {
  try {
    final plugin = FlutterLocalNotificationsPlugin();
    final android = plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    final active = await android?.getActiveNotifications();
    for (final n in active ?? const []) {
      if (n.channelId == _legacyCallChannelId) {
        final notificationId = n.id is int ? n.id as int : 0;
        final notificationTag = n.tag is String ? n.tag as String : null;
        await plugin.cancel(notificationId, tag: notificationTag);
      }
    }
  } catch (e) {
    debugPrint('[call] could not clear the plain call notification: $e');
  }
}

/// Native call screen events while the app's UI is not running (Android):
/// Decline on the full-screen call or the heads-up notification, or Hang up
/// on the ongoing-call notification. Answer opens the app, which picks the
/// call up itself (CallService looks at the native active calls on start).
@pragma('vm:entry-point')
Future<void> habitoCallkitBackgroundHandler(CallEvent event) async {
  switch (event) {
    case CallEventActionCallDecline(:final callKitParams):
      if (await NativeCallClosing.isClosing(callKitParams.id.toLowerCase())) {
        return;
      }
      final info = IncomingCallInfo.fromMap(callKitParams.extra ?? const {});
      if (info != null) await _BackgroundCalls.post(info, 'reject');
    case CallEventActionCallEnded(:final callKitParams):
      if (await NativeCallClosing.isClosing(callKitParams.id.toLowerCase())) {
        return;
      }
      final info = IncomingCallInfo.fromMap(callKitParams.extra ?? const {});
      if (info != null) await _BackgroundCalls.post(info, 'end');
    default:
      break;
  }
}

/// Minimal REST access for the background isolates.
class _BackgroundCalls {
  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  static Future<String?> accessToken() async {
    try {
      return await _storage.read(key: 'accessToken');
    } catch (_) {
      return null;
    }
  }

  /// Call status. With the push's call token: `GET /call-actions/:id`, which
  /// needs no session. Otherwise `GET /calls/:id` with the stored access
  /// token, never refreshing it: the app's main isolate may be alive and holds
  /// the refresh token in memory, so rotating it here could sign the person
  /// out.
  static Future<({String? status, bool unauthorized})> status(
    IncomingCallInfo info,
    String? token,
  ) async {
    final res = info.callToken != null
        ? await _send('GET', '/call-actions/${info.callId}', info, null)
        : await _send('GET', '/calls/${info.callId}', info, token);
    if (res == null) return (status: null, unauthorized: false);
    if (res.statusCode == 401) return (status: null, unauthorized: true);
    if (res.statusCode == 404) return (status: 'ENDED', unauthorized: false);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      return (status: null, unauthorized: false);
    }
    try {
      final decoded = jsonDecode(res.body);
      final body = (decoded is Map && decoded.containsKey('data'))
          ? decoded['data']
          : decoded;
      final status = body is Map ? body['status']?.toString() : null;
      return (status: status?.toUpperCase(), unauthorized: false);
    } catch (_) {
      return (status: null, unauthorized: false);
    }
  }

  /// `POST /calls/:id/{reject|end}` for a tap on the native screen while the
  /// app's UI is not running. Only reached when no UI isolate is listening,
  /// so refreshing an expired token (through ApiClient) is safe here.
  static Future<void> post(IncomingCallInfo info, String action) async {
    if (info.callToken != null) {
      final viaToken = await _send(
        'POST',
        '/call-actions/${info.callId}/$action',
        info,
        null,
      );
      if (viaToken != null && viaToken.statusCode < 400) return;
    }
    final path = '/calls/${info.callId}/$action';
    final token = await accessToken();
    final first = await _send('POST', path, info, token);
    if (first != null && first.statusCode < 400) return;
    if (first != null && first.statusCode != 401) {
      // 409 / 404: the call already ended; nothing left to do.
      debugPrint('[call] background $action: HTTP ${first.statusCode}');
      return;
    }
    try {
      final api = ApiClient.instance;
      await api.restoreTokens();
      await api.post(path);
    } catch (e) {
      debugPrint('[call] background $action failed: $e');
    }
  }

  static Future<http.Response?> _send(
    String method,
    String path,
    IncomingCallInfo info,
    String? token,
  ) async {
    try {
      final request = http.Request(method, Uri.parse('$kApiBaseUrl$path'));
      request.headers['Accept'] = 'application/json';
      if (token != null) request.headers['Authorization'] = 'Bearer $token';
      final callToken = info.callToken;
      if (callToken != null) request.headers['X-Call-Token'] = callToken;
      final streamed = await request.send().timeout(
        const Duration(seconds: 10),
      );
      return await http.Response.fromStream(streamed);
    } catch (e) {
      debugPrint('[call] background request failed: $e');
      return null;
    }
  }
}
