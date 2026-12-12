import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'incoming_call_info.dart';

/// What the person did on the native call screen.
enum NativeCallActionType { accept, decline, ended, timeout }

class NativeCallAction {
  const NativeCallAction(this.type, this.uuid, this.info);

  final NativeCallActionType type;

  /// The native call's UUID (see [callUuidFor]), lower case.
  final String uuid;

  /// The call, read back from the native call's `extra`. Null only for a
  /// timeout we never saw being shown (timeout events carry just the UUID).
  final IncomingCallInfo? info;

  @override
  String toString() => 'NativeCallAction(${type.name}, $uuid)';
}

/// A call the native layer is showing or has answered.
class NativePendingCall {
  const NativePendingCall(this.info, {required this.accepted});
  final IncomingCallInfo info;
  final bool accepted;
}

/// The phone's own incoming-call UI, through flutter_callkit_incoming:
///
/// - Android: a full-screen call screen over the lock screen, or a heads-up
///   notification with Answer / Decline (caller name and photo) when the phone
///   is unlocked and another app is open. Rings with the phone's ringtone and
///   vibrates, following the ringer mode.
/// - iOS: CallKit (full screen when locked, a banner when unlocked), with the
///   system ringtone. A closed iOS app can only be woken for this by a VoIP
///   push (see ios/Runner/HabitoCallKit.swift and the backend VoIP module).
///
/// Used from the main isolate by CallService, and from the background push
/// handler (call_background.dart) when the app is closed.
class NativeCallUi {
  NativeCallUi._();
  static final NativeCallUi instance = NativeCallUi._();

  static bool get supported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  StreamSubscription<CallEvent?>? _events;
  void Function(NativeCallAction action)? _handler;
  final List<({DateTime at, NativeCallAction action})> _queue = [];
  final Map<String, IncomingCallInfo> _known = {};

  /// Called when iOS reports a new VoIP push token (PushService registers it).
  void Function()? onVoipTokenChanged;

  /// Starts listening to the native call screen. Call early in `main()` so an
  /// Answer / Decline tapped while the app was starting is not lost; actions
  /// wait in a queue until [setActionHandler] is called.
  Future<void> init() async {
    if (!supported || _events != null) return;
    _events = FlutterCallkitIncoming.onEvent.listen(
      (event) {
        if (event != null) unawaited(_onEvent(event));
      },
      onError: (Object e) => debugPrint('[call] native event error: $e'),
    );
  }

  /// CallService takes the actions from here (null to stop).
  void setActionHandler(void Function(NativeCallAction action)? handler) {
    _handler = handler;
    if (handler == null) return;
    final now = DateTime.now();
    final queued = List.of(_queue);
    _queue.clear();
    for (final item in queued) {
      // A minute-old Answer is not something to act on any more.
      if (now.difference(item.at) < const Duration(seconds: 60)) {
        handler(item.action);
      }
    }
  }

  Future<void> _onEvent(CallEvent event) async {
    if (event is CallEventActionDidUpdateDevicePushTokenVoip) {
      onVoipTokenChanged?.call();
      return;
    }
    final NativeCallAction? action = switch (event) {
      CallEventActionCallAccept(:final callKitParams) => _action(
        NativeCallActionType.accept,
        callKitParams,
      ),
      CallEventActionCallDecline(:final callKitParams) => _action(
        NativeCallActionType.decline,
        callKitParams,
      ),
      CallEventActionCallEnded(:final callKitParams) => _action(
        NativeCallActionType.ended,
        callKitParams,
      ),
      CallEventActionCallTimeout(:final id) => NativeCallAction(
        NativeCallActionType.timeout,
        id.toLowerCase(),
        _known[id.toLowerCase()],
      ),
      _ => null,
    };
    if (action == null) return;
    debugPrint('[call] native $action');
    // Closing the native screen ourselves (call cancelled, answered in the
    // app, ...) also produces Decline / Ended events: ignore those.
    if (action.type != NativeCallActionType.accept &&
        await NativeCallClosing.isClosing(action.uuid)) {
      return;
    }
    final handler = _handler;
    if (handler == null) {
      _queue.add((at: DateTime.now(), action: action));
    } else {
      handler(action);
    }
  }

  NativeCallAction _action(NativeCallActionType type, CallKitParams params) {
    final uuid = params.id.toLowerCase();
    final info = IncomingCallInfo.fromMap(params.extra ?? const {});
    if (info != null) _known[uuid] = info;
    return NativeCallAction(type, uuid, info ?? _known[uuid]);
  }

  // ------------------------------------------------------------- showing

  /// Shows the native incoming call (rings). Skipped when this call is already
  /// showing, unless [force] (re-showing after [hide]).
  Future<void> showIncoming(
    IncomingCallInfo info, {
    String? accessToken,
    bool force = false,
  }) async {
    if (!supported) return;
    _known[info.uuid] = info;
    if (!force && await isActive(info.callId)) return;
    try {
      await FlutterCallkitIncoming.showCallkitIncoming(
        paramsFor(info, accessToken: accessToken),
      );
    } catch (e) {
      debugPrint('[call] native incoming failed: $e');
    }
  }

  /// Android: takes the native screen / notification away without declining
  /// (the app came to the front and shows its own call screen).
  Future<void> hide(IncomingCallInfo info) async {
    if (!supported || !Platform.isAndroid) return;
    try {
      await FlutterCallkitIncoming.hideCallkitIncoming(
        CallKitParams(id: info.uuid),
      );
    } catch (e) {
      debugPrint('[call] native hide failed: $e');
    }
  }

  /// Ends the native call (ringing or answered) without it counting as the
  /// person's Decline / End.
  Future<void> dismiss(String callId) async {
    if (!supported) return;
    final uuid = callUuidFor(callId);
    await NativeCallClosing.mark(uuid);
    try {
      await FlutterCallkitIncoming.endCall(uuid);
    } catch (e) {
      debugPrint('[call] native end failed: $e');
    }
  }

  /// iOS: the call was answered in the app; let CallKit answer it too so it
  /// owns the audio session (the resulting Accept event is ignored).
  Future<void> answer(String callId) async {
    if (!supported || !Platform.isIOS) return;
    try {
      await FlutterCallkitIncoming.setCallConnected(callUuidFor(callId));
    } catch (e) {
      debugPrint('[call] native answer failed: $e');
    }
  }

  /// Calls the native layer is showing or has answered.
  Future<List<NativePendingCall>> activeCalls() async {
    if (!supported) return const [];
    try {
      final calls = await FlutterCallkitIncoming.activeCalls();
      return [
        for (final c in calls)
          if (IncomingCallInfo.fromMap(c.extra ?? const {}) case final info?)
            NativePendingCall(info, accepted: c.isAccepted),
      ];
    } catch (e) {
      debugPrint('[call] native active calls failed: $e');
      return const [];
    }
  }

  Future<bool> isActive(String callId) async {
    if (!supported) return false;
    final uuid = callUuidFor(callId);
    try {
      final calls = await FlutterCallkitIncoming.activeCalls();
      return calls.any((c) => c.id.toLowerCase() == uuid);
    } catch (_) {
      return false;
    }
  }

  /// iOS VoIP push token (hex), or null.
  Future<String?> voipToken() async {
    if (!supported || !Platform.isIOS) return null;
    try {
      final token = await FlutterCallkitIncoming.getDevicePushTokenVoIP();
      return (token == null || token.isEmpty) ? null : token;
    } catch (_) {
      return null;
    }
  }

  /// Android 14+: whether the app may show the full-screen call screen over
  /// the lock screen. Other platforms: always true.
  Future<bool> canUseFullScreen() async {
    if (!supported || !Platform.isAndroid) return true;
    try {
      return await FlutterCallkitIncoming.canUseFullScreenIntent();
    } catch (_) {
      return true;
    }
  }

  /// Android 14+: opens the "Full screen notifications" setting for the app.
  Future<void> openFullScreenSettings() async {
    if (!supported || !Platform.isAndroid) return;
    try {
      await FlutterCallkitIncoming.requestFullIntentPermission();
    } catch (e) {
      debugPrint('[call] full-screen permission failed: $e');
    }
  }

  /// The native call's look and behaviour. Static so the background isolate
  /// builds exactly the same screen.
  static CallKitParams paramsFor(
    IncomingCallInfo info, {
    String? accessToken,
  }) {
    return CallKitParams(
      id: info.uuid,
      nameCaller: info.displayName,
      appName: 'Habito Living',
      avatar: info.photoUrl,
      handle: info.subtitle ?? 'Habito Living call',
      type: 0,
      duration: info.ringSeconds * 1000,
      extra: info.toExtra(),
      headers: (info.photoNeedsAuth && accessToken != null)
          ? <String, dynamic>{'Authorization': 'Bearer $accessToken'}
          : const <String, dynamic>{},
      // The backend sends "Missed call" (with an inbox entry) for a call that
      // timed out or was cancelled, so the phone's own one is off.
      missedCallNotification: const NotificationParams(
        showNotification: false,
        isShowCallback: false,
        subtitle: 'Missed voice call',
      ),
      callingNotification: const NotificationParams(
        showNotification: true,
        isShowCallback: true,
        subtitle: 'Ongoing voice call',
        callbackText: 'Hang up',
      ),
      android: const AndroidParams(
        isCustomNotification: true,
        isShowLogo: false,
        isShowCallID: false,
        ringtonePath: 'system_ringtone_default',
        backgroundColor: '#101418',
        actionColor: '#4CAF50',
        textColor: '#ffffff',
        incomingCallNotificationChannelName: 'Incoming calls',
        missedCallNotificationChannelName: 'Missed calls',
        isShowFullLockedScreen: true,
        isImportant: true,
        textAccept: 'Answer',
        textDecline: 'Decline',
      ),
      ios: const IOSParams(
        handleType: 'generic',
        supportsVideo: false,
        maximumCallGroups: 1,
        maximumCallsPerCallGroup: 1,
        audioSessionMode: 'voiceChat',
        audioSessionActive: true,
        audioSessionPreferredSampleRate: 48000.0,
        audioSessionPreferredIOBufferDuration: 0.005,
        supportsDTMF: false,
        supportsHolding: false,
        supportsGrouping: false,
        supportsUngrouping: false,
        includesCallsInRecents: false,
        ringtonePath: 'system_ringtone_default',
      ),
    );
  }
}

/// Native calls we are closing ourselves, so their Decline / Ended events are
/// not mistaken for the person's. Kept on disk as well as in memory because
/// the background push isolate and the app's main isolate both close calls.
class NativeCallClosing {
  NativeCallClosing._();

  static const String _key = 'habito_native_call_closing_v1';
  static const Duration _window = Duration(seconds: 20);
  static final Map<String, int> _memory = {};
  static final SharedPreferencesAsync _prefs = SharedPreferencesAsync();

  static Future<void> mark(String uuid) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    _memory[uuid] = now;
    try {
      final stored = await _read();
      stored[uuid] = now;
      stored.removeWhere(
        (_, at) => now - at > const Duration(minutes: 10).inMilliseconds,
      );
      await _prefs.setString(_key, jsonEncode(stored));
    } catch (e) {
      debugPrint('[call] closing mark not saved: $e');
    }
  }

  static Future<bool> isClosing(String uuid) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final mem = _memory[uuid];
    if (mem != null && now - mem < _window.inMilliseconds) return true;
    try {
      final at = (await _read())[uuid];
      return at != null && now - at < _window.inMilliseconds;
    } catch (_) {
      return false;
    }
  }

  static Future<Map<String, int>> _read() async {
    final raw = await _prefs.getString(_key);
    if (raw == null || raw.isEmpty) return <String, int>{};
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return <String, int>{};
    return <String, int>{
      for (final e in decoded.entries)
        if (e.value is int) e.key.toString(): e.value as int,
    };
  }
}
