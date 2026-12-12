import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Rings inside the app while an incoming call is on screen and the app is in
/// front (Android), through this package's own small Android plugin
/// (android/src/main/java/com/habitoliving/shared/HabitoRingerPlugin.java):
/// the phone's default ringtone on the ring stream, looping, with vibration.
/// It follows the ringer mode like the phone's dialer: vibrate mode only
/// vibrates, silent mode stays silent.
///
/// When the app is in the background or closed, or on iOS, the native call
/// screen (NativeCallUi) rings instead.
class CallRinger {
  CallRinger._();
  static final CallRinger instance = CallRinger._();

  static const MethodChannel _channel = MethodChannel('habito/call_ringer');

  bool _ringing = false;

  bool get isRinging => _ringing;

  static bool get _supported => !kIsWeb && Platform.isAndroid;

  Future<void> start() async {
    if (_ringing || !_supported) return;
    _ringing = true;
    try {
      await _channel.invokeMethod<void>('start');
    } catch (e) {
      debugPrint('[call] ringtone failed: $e');
    }
  }

  Future<void> stop() async {
    if (!_ringing || !_supported) return;
    _ringing = false;
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (_) {}
  }
}
