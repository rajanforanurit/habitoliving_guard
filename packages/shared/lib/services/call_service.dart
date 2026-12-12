import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../models/json.dart';
import '../models/calls.dart';
import 'api/calls_api.dart';
import 'api_client.dart';
import 'calls/call_background.dart' show kCallEndPushKinds;
import 'calls/call_ringer.dart';
import 'calls/incoming_call_info.dart';
import 'calls/native_call_ui.dart';
import 'push_service.dart';
import 'socket_service.dart';

/// Where a call is in its life.
enum CallPhase {
  idle,

  /// I started a call and the other side is ringing.
  outgoing,

  /// Someone is calling me.
  incoming,

  /// Accepted; exchanging WebRTC offers and candidates.
  connecting,

  /// Audio is flowing.
  connected,

  /// Finished, rejected, missed or failed. Shown briefly, then idle.
  ended,
}

/// A call could not go ahead; [message] is safe to show to the user.
class CallFailure implements Exception {
  const CallFailure(this.message);
  final String message;

  @override
  String toString() => message;
}

/// In-app audio calling between residents, guards and society admins.
///
/// Architecture: the REST API (`/calls`) owns call state and authorisation
/// (same society, allowed roles), Socket.IO relays WebRTC signaling
/// (`call:signal`), and the audio travels peer-to-peer over WebRTC through the
/// STUN/TURN servers the backend hands out (`/calls/ice-servers`). No SIM card
/// and no phone number is involved.
///
/// Ringing an incoming call, like WhatsApp:
/// - App in front (Android): the in-app call screen plus the phone's ringtone
///   ([CallRinger]).
/// - App in the background or closed, phone locked: the native full-screen
///   call screen ([NativeCallUi]), with the ringtone.
/// - Phone in use in another app: the native heads-up call notification with
///   the caller's name and photo, Answer and Decline.
/// - iOS: always CallKit (banner or full screen), which rings by itself.
/// Answer / Decline from any of them goes through [accept] / [reject], so the
/// server, the caller and every screen on this phone see it at once, and the
/// ringing stops the moment the call is answered, declined, cancelled or ends.
///
/// Reliability:
/// - An incoming call shows from the socket event, from the push (app in the
///   background or closed), from `GET /calls/active` whenever the socket
///   (re)connects or the app resumes, and from the native call screen's own
///   list, so a missed event does not lose the call. All of them are keyed by
///   the call id, so the same call never shows twice.
/// - Signals (offer, answer, ICE candidates) are sent with a REST request and
///   stored on the call. They arrive over the socket (`call:signal` with a
///   `seq`) and are also polled from `GET /calls/:id/signals` every second
///   while the call rings or connects, so a dead socket never stalls a call.
///   The same poll notices "accepted", "declined" and "ended".
/// - A call that cannot connect, or drops, is ended on the server too, so
///   neither side stays "busy".
///
/// One call at a time per device. The UI listens to this object; the call
/// screen is driven from [phase].
class CallService extends ChangeNotifier with WidgetsBindingObserver {
  CallService(this._api, this._socket);

  final CallsApi _api;
  final SocketService _socket;

  static const Duration _connectTimeout = Duration(seconds: 30);
  static const Duration _dropGrace = Duration(seconds: 12);

  CallPhase _phase = CallPhase.idle;
  CallRecord? _call;
  bool _isCaller = false;
  String? _peerName;
  String? _peerLabel;
  String? _peerAvatarFileId;
  String? _peerAvatarUrl;
  String? _endReason;
  bool _muted = false;
  bool _speaker = false;
  DateTime? _connectedAt;
  Timer? _ringTimer;
  Timer? _resetTimer;
  Timer? _connectTimer;
  Timer? _graceTimer;

  // Incoming-call presentation.
  IncomingCallInfo? _incoming;

  /// Call id the native call screen is showing (or has answered), if any.
  String? _nativeCallId;

  bool _appInForeground = true;

  /// Calls that already finished on this phone, so a late push, socket event
  /// or native event for them never rings again.
  final Map<String, DateTime> _finishedIds = {};

  RTCPeerConnection? _pc;
  Future<void>? _peerReady;
  MediaStream? _local;
  final List<RTCIceCandidate> _pendingCandidates = [];
  bool _remoteDescriptionSet = false;
  MediaStream? _remote;

  // Outgoing signals, batched and sent with POST /calls/:id/signals.
  final List<Map<String, dynamic>> _outQueue = [];
  Timer? _flushTimer;
  bool _flushing = false;
  int _flushFailures = 0;

  // Incoming signals: dedupe by seq (socket and poll both deliver them) and
  // apply one at a time, in order.
  final Set<int> _seenSeqs = <int>{};
  int _afterSeq = 0;
  Future<void> _signalChain = Future<void>.value();
  Timer? _pollTimer;
  int _pollTick = 0;
  bool _polling = false;

  final List<void Function()> _subs = [];
  VoidCallback? _connectionListener;
  bool _attached = false;
  bool _accepting = false;
  bool _syncing = false;

  CallPhase get phase => _phase;
  CallRecord? get call => _call;
  bool get isCaller => _isCaller;
  String get peerName => _peerName ?? 'Unknown';
  String? get peerLabel => _peerLabel;

  /// The other person's profile photo (file id for `AuthedImage`), if known.
  String? get peerAvatarFileId => _peerAvatarFileId;

  /// The other person's profile photo as a plain URL, if the backend sent one.
  String? get peerAvatarUrl => _peerAvatarUrl;
  String? get endReason => _endReason;
  bool get muted => _muted;
  bool get speaker => _speaker;
  DateTime? get connectedAt => _connectedAt;
  bool get busy => _phase != CallPhase.idle && _phase != CallPhase.ended;

  /// True once the other person's audio track has arrived.
  bool get hasRemoteAudio => _remote != null;

  static bool get _isIOS => !kIsWeb && Platform.isIOS;

  /// Subscribes to call events, push taps, socket reconnects and the native
  /// call screen. Safe to call repeatedly; AppServices calls it once the
  /// session is restored and the signed-in shell calls it again.
  void attach() {
    if (_attached) return;
    _attached = true;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _appInForeground =
        lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _subs
      ..add(_socket.on(Events.callIncoming, _onIncoming))
      ..add(_socket.on(Events.callAccepted, _onAccepted))
      ..add(
        _socket.on(Events.callRejected, (e) => _onFinished(e, 'Call declined')),
      )
      ..add(
        _socket.on(
          Events.callCancelled,
          (e) => _onFinished(e, 'Missed call'),
        ),
      )
      ..add(_socket.on(Events.callEnded, (e) => _onFinished(e, 'Call ended')))
      ..add(_socket.on(Events.callMissed, (e) => _onFinished(e, 'No answer')))
      ..add(_socket.on(Events.callSignal, _onSignal));

    void onConnection() {
      _log('socket ${_socket.connected.value ? 'connected' : 'disconnected'}');
      if (!_socket.connected.value) return;
      unawaited(syncActive());
      unawaited(_poll());
    }

    _socket.connected.addListener(onConnection);
    _connectionListener = onConnection;
    WidgetsBinding.instance.addObserver(this);
    PushService.instance.callPushHandler = handlePush;
    NativeCallUi.instance.setActionHandler(_onNativeAction);
    unawaited(_adoptNativeCalls());
    if (_socket.connected.value) unawaited(syncActive());
  }

  /// Called on sign-out: drop any call and stop listening.
  void reset() {
    for (final cancel in _subs) {
      cancel();
    }
    _subs.clear();
    final listener = _connectionListener;
    if (listener != null) _socket.connected.removeListener(listener);
    _connectionListener = null;
    WidgetsBinding.instance.removeObserver(this);
    PushService.instance.callPushHandler = null;
    NativeCallUi.instance.setActionHandler(null);
    _attached = false;
    _cancelTimers();
    _resetTimer?.cancel();
    final call = _call;
    if (call != null && busy) {
      unawaited(_api.endCall(call.id).catchError((_) {}));
    }
    unawaited(CallRinger.instance.stop());
    final nativeId = _nativeCallId;
    if (nativeId != null) unawaited(NativeCallUi.instance.dismiss(nativeId));
    _nativeCallId = null;
    _incoming = null;
    unawaited(_teardown());
    _phase = CallPhase.idle;
    _call = null;
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        // Android often drops the socket in the background; reopen it.
        _socket.reconnectIfDown();
        unawaited(syncActive());
        setAppForeground(true);
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        setAppForeground(false);
      case AppLifecycleState.inactive:
        // Notification shade, app switcher, incoming system dialog: no change.
        break;
    }
  }

  /// The app moved to the front (true) or away from it (false). While an
  /// incoming call rings on Android this switches between the in-app ringing
  /// screen and the native call screen / heads-up notification.
  void setAppForeground(bool foreground) {
    if (_appInForeground == foreground) return;
    _appInForeground = foreground;
    _syncAlerting();
    if (foreground) unawaited(_adoptNativeCalls());
  }

  // ----------------------------------------------------------- outgoing

  /// Rings [contact]. Throws a [CallFailure] or the API's error when the call
  /// cannot be placed (no microphone, outside the society, busy, ...).
  Future<void> start(CallContact contact) async {
    if (busy) throw const CallFailure('You are already on a call.');
    _resetTimer?.cancel();
    _endReason = null;
    _socket.reconnectIfDown();
    // Ask for the microphone before ringing anyone.
    await _openMicrophone();
    _isCaller = true;
    _peerName = contact.name;
    _peerLabel = contact.label ?? contact.roleLabel;
    _peerAvatarFileId = contact.avatarFileId;
    _peerAvatarUrl = null;
    _incoming = null;
    _call = null;
    _setPhase(CallPhase.outgoing);
    try {
      final record = await _api.startCall(contact.userId);
      if (_phase != CallPhase.outgoing || _call != null) {
        // Hung up while the request was in flight.
        unawaited(_api.cancelCall(record.id).catchError((_) {}));
        return;
      }
      _call = record;
      _log('calling ${contact.role} ${contact.userId}, call ${record.id}');
      _armRingTimeout();
      _startPolling();
      notifyListeners();
    } catch (e) {
      await _teardown();
      _phase = CallPhase.idle;
      _call = null;
      notifyListeners();
      rethrow;
    }
  }

  // ----------------------------------------------------------- incoming

  void _onIncoming(RealtimeEvent e) {
    final info = IncomingCallInfo.fromMap(e.data);
    if (info == null || _call?.id == info.callId) return;
    if (_wasFinished(info.callId)) return;
    if (busy) {
      // Already on a call: decline quietly so the caller is not left ringing.
      unawaited(_api.rejectCall(info.callId).catchError((_) {}));
      return;
    }
    _presentIncoming(info);
  }

  /// Handles a tapped or foreground push. Returns true when it was a call push.
  bool handlePush(Map<String, dynamic> data) {
    final kind = data['kind']?.toString();
    if (kCallEndPushKinds.contains(kind)) {
      final callId = data['callId']?.toString();
      if (callId != null && _call?.id == callId && busy) {
        // Let the server say how it ended (cancelled, answered elsewhere...).
        unawaited(_poll());
        if (_phase == CallPhase.incoming) unawaited(_confirmStillRinging(callId));
      }
      return true;
    }
    if (kind != 'incoming_call') return false;
    final info = IncomingCallInfo.fromMap(data);
    if (info == null || _call?.id == info.callId || busy) return true;
    if (_wasFinished(info.callId)) return true;
    _presentIncoming(info);
    // The push may be late: make sure it is still ringing.
    unawaited(_confirmStillRinging(info.callId));
    return true;
  }

  /// Picks up a call ringing for me whose socket event was missed (app was
  /// closed, socket reconnecting). Called on reconnect and app resume.
  Future<void> syncActive() async {
    if (_syncing || busy || !_attached) return;
    _syncing = true;
    try {
      final active = await _api.activeCall();
      if (active == null || busy) return;
      if (active.status == 'RINGING' &&
          !active.isCaller &&
          active.ringSecondsLeft > 2 &&
          !_wasFinished(active.call.id)) {
        _presentIncoming(
          IncomingCallInfo(
            callId: active.call.id,
            callerId: active.call.callerId,
            callerRole: active.callerRole,
            callerName: active.call.callerName,
            callerLabel: active.call.callerLabel,
            avatarFileId: active.call.callerAvatarFileId,
            ringSeconds: active.ringSecondsLeft,
          ),
        );
      }
    } catch (e) {
      debugPrint('Call sync failed: $e');
    } finally {
      _syncing = false;
    }
  }

  /// [alert]: false when the native call screen already shows this call
  /// (it was opened by the push while the app was closed). [answering]: the
  /// person already tapped Answer there, so nothing should ring.
  void _presentIncoming(
    IncomingCallInfo info, {
    bool alert = true,
    bool answering = false,
  }) {
    _resetTimer?.cancel();
    _isCaller = false;
    _incoming = info;
    _peerName = info.displayName;
    _peerLabel = info.subtitle;
    _peerAvatarFileId = info.avatarFileId;
    _peerAvatarUrl = info.avatarUrl;
    _endReason = null;
    _call = CallRecord(
      id: info.callId,
      callerId: info.callerId,
      calleeId: '',
      status: 'RINGING',
      callerName: info.callerName,
      callerLabel: info.callerLabel,
      callerAvatarFileId: info.avatarFileId,
    );
    _log('incoming call ${info.callId} from ${info.callerRole}');
    _setPhase(CallPhase.incoming);
    _armRingTimeout(seconds: info.ringSeconds);
    _startPolling();
    if (!alert) _nativeCallId = info.callId;
    if (!answering) _syncAlerting();
  }

  /// Rings the right way for where the app is (see the class comment).
  void _syncAlerting() {
    final info = _incoming;
    final call = _call;
    if (_phase != CallPhase.incoming ||
        info == null ||
        call == null ||
        info.callId != call.id) {
      unawaited(CallRinger.instance.stop());
      return;
    }
    if (!NativeCallUi.supported) {
      unawaited(CallRinger.instance.start());
      return;
    }
    if (_isIOS) {
      // CallKit rings on iOS, in front or not, like every calling app.
      if (_nativeCallId != info.callId) _showNative(info);
      return;
    }
    if (_appInForeground) {
      // The app's own call screen takes over: close the native one fully
      // (not just its notification) so no ringing system call is left behind.
      if (_nativeCallId == info.callId) {
        unawaited(NativeCallUi.instance.dismiss(info.callId));
        _nativeCallId = null;
      }
      unawaited(CallRinger.instance.start());
    } else {
      unawaited(CallRinger.instance.stop());
      if (_nativeCallId != info.callId) _showNative(info);
    }
  }

  void _showNative(IncomingCallInfo info) {
    _nativeCallId = info.callId;
    unawaited(
      NativeCallUi.instance.showIncoming(
        info,
        accessToken: ApiClient.instance.accessToken,
      ),
    );
  }

  Future<void> _confirmStillRinging(String callId) async {
    try {
      final latest = await _api.callStatus(callId);
      if (_call?.id == callId &&
          _phase == CallPhase.incoming &&
          latest.status != 'RINGING') {
        await _finish(
          latest.status == 'ACCEPTED'
              ? 'Answered on another device'
              : (latest.status == 'MISSED' || latest.status == 'CANCELLED')
              ? 'Missed call'
              : 'Call ended',
        );
      }
    } catch (_) {
      // Keep ringing; the socket events or the ring timeout will settle it.
    }
  }

  void _onFinished(RealtimeEvent event, String message) {
    final call = _call;
    if (call != null && event.data['callId'] == call.id) {
      // "Missed call" only makes sense for the person being called.
      final reason = (_isCaller && message == 'Missed call')
          ? 'Call cancelled'
          : message;
      unawaited(_finish(reason));
    }
  }

  /// Answer. [fromNative]: tapped on the native call screen (which then keeps
  /// showing the ongoing call) rather than in the app.
  Future<void> accept({bool fromNative = false}) async {
    final call = _call;
    if (call == null || _phase != CallPhase.incoming || _accepting) return;
    _accepting = true;
    unawaited(CallRinger.instance.stop());
    if (fromNative) {
      _nativeCallId = call.id;
    } else if (_nativeCallId == call.id) {
      if (_isIOS) {
        // Let CallKit answer too: it then owns the audio session.
        unawaited(NativeCallUi.instance.answer(call.id));
      } else {
        unawaited(NativeCallUi.instance.dismiss(call.id));
        _nativeCallId = null;
      }
    }
    _socket.reconnectIfDown();
    try {
      final latest = await _api.callStatus(call.id);
      if (_call?.id != call.id || _phase != CallPhase.incoming) return;
      if (latest.status != 'RINGING') {
        await _finish('This call is no longer available');
        return;
      }
      await _openMicrophone();
      await _api.acceptCall(call.id);
      _log('accepted call ${call.id}; waiting for the offer');
      _ringTimer?.cancel();
      _setPhase(CallPhase.connecting);
      _armConnectTimeout();
      await _ensurePeer();
      unawaited(_poll());
    } catch (e) {
      await _finish(_describe(e, 'Could not answer the call'), notifyServer: true);
    } finally {
      _accepting = false;
    }
  }

  /// Decline. [fromNative]: tapped on the native call screen, which has
  /// already closed itself.
  Future<void> reject({bool fromNative = false}) async {
    final call = _call;
    if (call == null) return;
    if (fromNative && _nativeCallId == call.id) _nativeCallId = null;
    unawaited(CallRinger.instance.stop());
    try {
      await _api.rejectCall(call.id);
    } catch (_) {}
    await _finish('Call declined');
  }

  // ------------------------------------------------------ native call screen

  void _onNativeAction(NativeCallAction action) {
    final call = _call;
    final isCurrent = call != null && callUuidFor(call.id) == action.uuid;
    switch (action.type) {
      case NativeCallActionType.accept:
        if (isCurrent) {
          if (_phase == CallPhase.incoming) unawaited(accept(fromNative: true));
          return;
        }
        final info = action.info;
        if (info == null || _wasFinished(info.callId)) return;
        if (busy) {
          // On another call: this one cannot be answered here.
          unawaited(NativeCallUi.instance.dismiss(info.callId));
          return;
        }
        // Answered on the native screen before the app knew about the call
        // (it was closed, or still starting).
        _presentIncoming(info, alert: false, answering: true);
        unawaited(accept(fromNative: true));
      case NativeCallActionType.decline:
        if (isCurrent) {
          if (_phase == CallPhase.incoming) unawaited(reject(fromNative: true));
          return;
        }
        final info = action.info;
        if (info != null && !_wasFinished(info.callId)) {
          _markFinished(info.callId);
          unawaited(_api.rejectCall(info.callId).catchError((_) {}));
        }
      case NativeCallActionType.ended:
        if (isCurrent && busy) {
          // Hung up on the native screen (lock screen, ongoing-call
          // notification); it has already closed itself.
          _nativeCallId = null;
          unawaited(hangUp());
        }
      case NativeCallActionType.timeout:
        if (isCurrent && _phase == CallPhase.incoming) {
          _nativeCallId = null;
          unawaited(_finish('Missed call'));
        }
    }
  }

  /// Takes over calls the native layer is showing: one answered while the app
  /// was closed (answer it now), or one still ringing (show it in the app).
  Future<void> _adoptNativeCalls() async {
    if (!_attached || !NativeCallUi.supported) return;
    final pending = await NativeCallUi.instance.activeCalls();
    for (final p in pending) {
      final id = p.info.callId;
      if (_call?.id == id) continue;
      if (_wasFinished(id)) {
        unawaited(NativeCallUi.instance.dismiss(id));
        continue;
      }
      if (busy) continue;
      _presentIncoming(p.info, alert: false, answering: p.accepted);
      if (p.accepted) {
        unawaited(accept(fromNative: true));
      } else {
        unawaited(_confirmStillRinging(id));
      }
      return;
    }
  }

  // ------------------------------------------------------------- signaling

  Future<void> _onAccepted(RealtimeEvent e) async {
    final call = _call;
    if (call == null || e.data['callId'] != call.id) return;
    if (!_isCaller) {
      // Only the callee can accept, so this is another device of mine.
      if (_phase == CallPhase.incoming && !_accepting) {
        await _finish('Answered on another device');
      }
      return;
    }
    await _beginAsCaller();
  }

  /// The other person answered: create the connection and send the offer.
  /// Reached from the socket event or from the poll, whichever comes first.
  Future<void> _beginAsCaller() async {
    if (!_isCaller || _phase != CallPhase.outgoing || _call == null) return;
    _log('answered; creating offer');
    _ringTimer?.cancel();
    _setPhase(CallPhase.connecting);
    _armConnectTimeout();
    try {
      await _ensurePeer();
      final pc = _pc;
      if (pc == null) return;
      final offer = await pc.createOffer({'offerToReceiveAudio': 1});
      await pc.setLocalDescription(offer);
      _sendSignal('offer', {'sdp': offer.sdp, 'type': offer.type});
    } catch (err) {
      _log('offer failed: $err');
      await _finish(_describe(err, 'Could not start audio'), notifyServer: true);
    }
  }

  void _onSignal(RealtimeEvent e) {
    final call = _call;
    if (call == null || e.data['callId'] != call.id) return;
    _ingest(
      asIntOrNull(e.data['seq']),
      asString(e.data['type']),
      asMap(e.data['data']),
    );
  }

  /// Applies a signal once (socket and poll can both deliver it), in order.
  void _ingest(int? seq, String type, Map<String, dynamic> data) {
    if (seq != null) {
      if (!_seenSeqs.add(seq)) return;
      if (seq > _afterSeq) _afterSeq = seq;
    }
    final callId = _call?.id;
    _signalChain = _signalChain
        .then((_) async {
          if (_call?.id != callId || !busy) return;
          await _applySignal(type, data);
        })
        .catchError((Object err) => _log('signal failed: $err'));
  }

  Future<void> _applySignal(String type, Map<String, dynamic> data) async {
    _log('received $type');
    try {
      switch (type) {
        case 'offer':
          await _ensurePeer();
          final offerPc = _pc;
          if (offerPc == null) return;
          await offerPc.setRemoteDescription(
            RTCSessionDescription(
              asString(data['sdp']),
              asString(data['type'], fallback: 'offer'),
            ),
          );
          _remoteDescriptionSet = true;
          await _flushCandidates();
          final answer = await offerPc.createAnswer({'offerToReceiveAudio': 1});
          await offerPc.setLocalDescription(answer);
          _sendSignal('answer', {'sdp': answer.sdp, 'type': answer.type});
        case 'answer':
          final answerPc = _pc;
          if (answerPc == null) return;
          await answerPc.setRemoteDescription(
            RTCSessionDescription(
              asString(data['sdp']),
              asString(data['type'], fallback: 'answer'),
            ),
          );
          _remoteDescriptionSet = true;
          await _flushCandidates();
        case 'candidate':
          final c = RTCIceCandidate(
            asStringOrNull(data['candidate']),
            asStringOrNull(data['sdpMid']),
            asIntOrNull(data['sdpMLineIndex']),
          );
          final candidatePc = _pc;
          if (_remoteDescriptionSet && candidatePc != null) {
            await candidatePc.addCandidate(c);
          } else {
            _pendingCandidates.add(c);
          }
      }
    } catch (err) {
      debugPrint('Call signal $type failed: $err');
    }
  }

  void _sendSignal(String type, Map<String, dynamic> data) {
    if (_call == null) return;
    _outQueue.add(<String, dynamic>{'type': type, 'data': data});
    // Offer / answer go at once; candidates are batched for a moment.
    _flushTimer?.cancel();
    _flushTimer = Timer(
      type == 'candidate'
          ? const Duration(milliseconds: 150)
          : Duration.zero,
      () => unawaited(_flushSignals()),
    );
  }

  Future<void> _flushSignals() async {
    final call = _call;
    if (_flushing || call == null || _outQueue.isEmpty) return;
    _flushing = true;
    final batch = List<Map<String, dynamic>>.of(_outQueue.take(50));
    try {
      await _api.sendCallSignals(call.id, batch);
      _outQueue.removeRange(0, batch.length);
      _flushFailures = 0;
      _log('sent ${batch.map((m) => m['type']).join(', ')}');
    } catch (err) {
      _flushFailures++;
      _log('sending signals failed ($_flushFailures): $err');
    } finally {
      _flushing = false;
    }
    if (_call?.id != call.id || !busy) return;
    if (_outQueue.isNotEmpty && _flushFailures < 15) {
      _flushTimer?.cancel();
      _flushTimer = Timer(
        Duration(milliseconds: _flushFailures == 0 ? 0 : 1000),
        () => unawaited(_flushSignals()),
      );
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTick = 0;
    _pollTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _pollTick++;
      // Every second while ringing / connecting; every 4 s once connected,
      // just to notice the other side hanging up if the socket is down.
      if (_phase == CallPhase.connected && _pollTick % 4 != 0) return;
      unawaited(_poll());
    });
  }

  Future<void> _poll() async {
    final call = _call;
    if (_polling || call == null || !busy) return;
    _polling = true;
    try {
      final batch = await _api.callSignals(call.id, after: _afterSeq);
      if (_call?.id != call.id || !busy) return;
      switch (batch.status) {
        case 'ACCEPTED':
          if (_isCaller && _phase == CallPhase.outgoing) {
            unawaited(_beginAsCaller());
          } else if (!_isCaller && _phase == CallPhase.incoming && !_accepting) {
            await _finish('Answered on another device');
            return;
          }
        case 'REJECTED':
          await _finish(_isCaller ? 'Call declined' : 'Call ended');
          return;
        case 'CANCELLED':
          await _finish(_isCaller ? 'Call cancelled' : 'Missed call');
          return;
        case 'MISSED':
          await _finish(_isCaller ? 'No answer' : 'Missed call');
          return;
        case 'ENDED':
          await _finish('Call ended');
          return;
      }
      for (final sig in batch.signals) {
        _ingest(sig.seq, sig.type, sig.data);
      }
    } catch (err) {
      _log('poll failed: $err');
    } finally {
      _polling = false;
    }
  }

  Future<void> _flushCandidates() async {
    final pc = _pc;
    if (pc == null) return;
    final pending = List.of(_pendingCandidates);
    _pendingCandidates.clear();
    for (final c in pending) {
      try {
        await pc.addCandidate(c);
      } catch (err) {
        debugPrint('Adding ICE candidate failed: $err');
      }
    }
  }

  // ------------------------------------------------------------ media/peer

  Future<void> _openMicrophone() async {
    if (_local != null) return;
    try {
      _local = await navigator.mediaDevices.getUserMedia({
        'audio': {
          'echoCancellation': true,
          'noiseSuppression': true,
          'autoGainControl': true,
        },
        'video': false,
      });
    } catch (e) {
      debugPrint('getUserMedia failed: $e');
      throw const CallFailure(
        'Allow microphone access for Habito Living in your phone settings to make and answer calls.',
      );
    }
  }

  /// Creates the peer connection once, even when an offer arrives while the
  /// answer is still being set up.
  Future<void> _ensurePeer() => _peerReady ??= _createPeer();

  Future<void> _createPeer() async {
    final callId = _call?.id;
    await _openMicrophone();
    final ice = await _api.iceServers();
    _log('ICE servers: ${ice.iceServers.map((x) => x['urls']).join(' | ')}');
    if (_call?.id != callId || !busy) return;
    final pc = await createPeerConnection({
      'iceServers': ice.iceServers,
      'sdpSemantics': 'unified-plan',
    });
    final local = _local;
    if (local != null) {
      for (final track in local.getAudioTracks()) {
        await pc.addTrack(track, local);
      }
    }
    pc.onIceCandidate = (c) {
      if (c.candidate == null) return;
      _sendSignal('candidate', {
        'candidate': c.candidate,
        'sdpMid': c.sdpMid,
        'sdpMLineIndex': c.sdpMLineIndex,
      });
    };
    pc.onTrack = (event) {
      _log('remote ${event.track.kind} track received');
      event.track.enabled = true;
      if (event.streams.isNotEmpty) _remote = event.streams.first;
    };
    pc.onIceGatheringState = (state) => _log('ICE gathering: ${state.name}');
    pc.onConnectionState = (state) {
      _log('connection: ${state.name}');
      switch (state) {
        case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
          _markConnected();
        case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
          _startDropGrace();
        case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
          unawaited(
            _finish(
              _connectedAt == null
                  ? 'Could not connect the call. Check your internet connection and try again.'
                  : 'Call dropped: connection lost',
              notifyServer: true,
            ),
          );
        default:
          break;
      }
    };
    // Some Android builds only report ICE state reliably.
    pc.onIceConnectionState = (state) {
      _log('ICE: ${state.name}');
      switch (state) {
        case RTCIceConnectionState.RTCIceConnectionStateConnected:
        case RTCIceConnectionState.RTCIceConnectionStateCompleted:
          _markConnected();
        case RTCIceConnectionState.RTCIceConnectionStateDisconnected:
          _startDropGrace();
        default:
          break;
      }
    };
    _pc = pc;
    _remoteDescriptionSet = false;
    // Earpiece by default, like a phone call.
    try {
      await Helper.setSpeakerphoneOn(false);
    } catch (_) {}
    _speaker = false;
  }

  void _markConnected() {
    _graceTimer?.cancel();
    _connectTimer?.cancel();
    if (_phase == CallPhase.connected) return;
    if (_phase != CallPhase.connecting) return;
    _connectedAt ??= DateTime.now();
    _log('audio connected');
    _setPhase(CallPhase.connected);
  }

  void _startDropGrace() {
    if (_phase != CallPhase.connected) return;
    _graceTimer?.cancel();
    _graceTimer = Timer(_dropGrace, () {
      unawaited(_finish('Call dropped: connection lost', notifyServer: true));
    });
  }

  void _armConnectTimeout() {
    _connectTimer?.cancel();
    _connectTimer = Timer(_connectTimeout, () {
      if (_phase == CallPhase.connecting) {
        unawaited(
          _finish(
            'Could not connect the call. Check your internet connection and try again.',
            notifyServer: true,
          ),
        );
      }
    });
  }

  Future<void> toggleMute() async {
    _muted = !_muted;
    for (final t in _local?.getAudioTracks() ?? const <MediaStreamTrack>[]) {
      t.enabled = !_muted;
    }
    notifyListeners();
  }

  Future<void> toggleSpeaker() async {
    _speaker = !_speaker;
    try {
      await Helper.setSpeakerphoneOn(_speaker);
    } catch (_) {}
    notifyListeners();
  }

  // --------------------------------------------------------------- ending

  /// Hang up, cancel or (for an unanswered incoming call) decline.
  Future<void> hangUp() async {
    final call = _call;
    if (call == null) {
      // Still placing the call: start() cancels it on the server.
      await _finish('Call cancelled');
      return;
    }
    final phase = _phase;
    unawaited(CallRinger.instance.stop());
    unawaited(() async {
      try {
        switch (phase) {
          case CallPhase.outgoing:
            await _api.cancelCall(call.id);
          case CallPhase.incoming:
            await _api.rejectCall(call.id);
          default:
            await _api.endCall(call.id);
        }
      } catch (_) {
        // The other side may have ended it first; either way we are done.
      }
    }());
    await _finish(
      phase == CallPhase.incoming ? 'Call declined' : 'Call ended',
    );
  }

  void _armRingTimeout({int seconds = 45}) {
    _ringTimer?.cancel();
    _ringTimer = Timer(Duration(seconds: seconds + 3), () {
      if (_phase == CallPhase.outgoing || _phase == CallPhase.incoming) {
        // The server marks the call MISSED itself (and tells the callee).
        unawaited(
          _finish(_phase == CallPhase.incoming ? 'Missed call' : 'No answer'),
        );
      }
    });
  }

  Future<void> _finish(String reason, {bool notifyServer = false}) async {
    if (_phase == CallPhase.idle || _phase == CallPhase.ended) return;
    final call = _call;
    _cancelTimers();
    // Stop every ringtone and close the native call screen at once. For an
    // incoming call this also clears the ongoing-call notification of a call
    // answered there (a no-op when the native screen already closed itself).
    unawaited(CallRinger.instance.stop());
    final nativeId = _nativeCallId ?? (_isCaller ? null : call?.id);
    _nativeCallId = null;
    if (nativeId != null) unawaited(NativeCallUi.instance.dismiss(nativeId));
    if (call != null) _markFinished(call.id);
    _incoming = null;
    _endReason = reason;
    _log('finished: $reason');
    _setPhase(CallPhase.ended);
    if (notifyServer && call != null) {
      unawaited(_api.endCall(call.id).catchError((_) {}));
    }
    await _teardown();
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(seconds: 2), () {
      _call = null;
      _setPhase(CallPhase.idle);
    });
  }

  void _markFinished(String callId) {
    final now = DateTime.now();
    _finishedIds[callId] = now;
    _finishedIds.removeWhere(
      (_, at) => now.difference(at) > const Duration(minutes: 10),
    );
  }

  bool _wasFinished(String callId) {
    final at = _finishedIds[callId];
    return at != null &&
        DateTime.now().difference(at) < const Duration(minutes: 10);
  }

  void _cancelTimers() {
    _ringTimer?.cancel();
    _connectTimer?.cancel();
    _graceTimer?.cancel();
    _pollTimer?.cancel();
    _flushTimer?.cancel();
  }

  Future<void> _teardown() async {
    final local = _local;
    final pc = _pc;
    _local = null;
    _pc = null;
    _remote = null;
    _peerReady = null;
    _pendingCandidates.clear();
    _outQueue.clear();
    _flushFailures = 0;
    _seenSeqs.clear();
    _afterSeq = 0;
    _signalChain = Future<void>.value();
    _remoteDescriptionSet = false;
    _muted = false;
    _connectedAt = null;
    try {
      for (final t in local?.getTracks() ?? const <MediaStreamTrack>[]) {
        await t.stop();
      }
      await local?.dispose();
    } catch (_) {}
    try {
      await pc?.close();
    } catch (_) {}
    try {
      await Helper.setSpeakerphoneOn(false);
    } catch (_) {}
    _speaker = false;
  }

  static void _log(String message) => debugPrint('[call] $message');

  static String _describe(Object error, String fallback) {
    if (error is CallFailure) return error.message;
    final text = '$error'.trim();
    if (text.isEmpty || text.length > 160 || text.startsWith('Instance of')) {
      return fallback;
    }
    return text;
  }

  void _setPhase(CallPhase p) {
    _phase = p;
    if (p != CallPhase.incoming) unawaited(CallRinger.instance.stop());
    notifyListeners();
  }
}
