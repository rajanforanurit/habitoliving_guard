import 'dart:async';
import 'dart:io';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../preferences.dart';
import '../push_service.dart';
import 'native_call_ui.dart';

/// One thing the phone must allow so that calls ring while the app is closed.
enum CallSetupStep {
  /// Android 13+ runtime permission (iOS: alert permission). Without it
  /// Android shows nothing at all for a call: no ring, no call screen.
  notifications,

  /// Needed to talk once the call is answered.
  microphone,

  /// Android 12+ "Nearby devices", to route the call to a Bluetooth headset.
  nearbyDevices,

  /// Android 14+ "Full screen notifications": the call screen over the lock
  /// screen. Without it the call still rings, as a heads-up notification.
  fullScreen,

  /// Exemption from battery optimisation, and not "Restricted": otherwise
  /// many phones hold back the call push while the app is closed.
  battery,

  /// Vendor "Auto-start" / "Background start" switch (Xiaomi, OPPO, realme,
  /// OnePlus, vivo, Huawei, Honor, ...). Cannot be read: the person confirms.
  autostart,
}

enum CallSetupStatus {
  /// Allowed / done.
  ready,

  /// Can be asked for from the app.
  needed,

  /// Refused for good: only the phone's Settings can change it now.
  blocked,

  /// Cannot be detected (auto-start): the person confirms it.
  unconfirmed,
}

@immutable
class CallSetupCheck {
  const CallSetupCheck(this.step, this.status, {required this.essential});

  final CallSetupStep step;
  final CallSetupStatus status;

  /// Calls cannot ring (or be heard) without it.
  final bool essential;

  bool get ok => status == CallSetupStatus.ready;
}

/// Reads and requests everything an incoming call needs on this phone, for
/// the first-run call setup screen (CallSetupScreen) and its Settings entry.
///
/// Android permissions come from permission_handler, the full-screen switch
/// from flutter_callkit_incoming, battery / auto-start / lock-screen from this
/// package's own Android plugin (channel "habito/call_setup").
class CallReadiness {
  CallReadiness._();
  static final CallReadiness instance = CallReadiness._();

  static const MethodChannel _native = MethodChannel('habito/call_setup');
  static const String _doneKey = 'habito_call_setup_done_v1';
  static const String _autostartKey = 'habito_call_autostart_confirmed_v1';

  /// Written by the background push handler each time a call push wakes the
  /// app while it is closed (call_background.dart). Shown on the setup screen.
  static const String lastBackgroundCallKey = 'habito_last_bg_call_push_v1';

  final SharedPreferencesAsync _prefs = SharedPreferencesAsync();
  Map<String, Object?>? _device;

  static bool get supported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  // ------------------------------------------------------------- device

  Future<Map<String, Object?>> _deviceInfo() async {
    final cached = _device;
    if (cached != null) return cached;
    if (kIsWeb || !Platform.isAndroid) return _device = const {};
    try {
      final raw = await _native.invokeMapMethod<String, Object?>('deviceInfo');
      return _device = raw ?? const {};
    } catch (e) {
      debugPrint('[call-setup] device info failed: $e');
      return const {};
    }
  }

  /// Android API level (0 elsewhere or when unknown).
  Future<int> androidSdk() async {
    final sdk = (await _deviceInfo())['sdkInt'];
    return sdk is int ? sdk : 0;
  }

  /// Lower-case maker, for example "xiaomi" (empty when unknown).
  Future<String> manufacturer() async {
    final info = await _deviceInfo();
    return '${info['manufacturer'] ?? ''}';
  }

  Future<bool> _hasAutostartSettings() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      return await _native.invokeMethod<bool>('hasAutostartSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  // --------------------------------------------------------------- steps

  /// The steps that apply to this phone, in the order the screen asks them.
  Future<List<CallSetupStep>> steps() async {
    if (!supported) return const [];
    if (Platform.isIOS) {
      // The microphone is asked for by the first call itself; CallKit needs
      // no other permission.
      return const [CallSetupStep.notifications];
    }
    final sdk = await androidSdk();
    return [
      CallSetupStep.notifications,
      CallSetupStep.microphone,
      if (sdk >= 31) CallSetupStep.nearbyDevices,
      if (sdk >= 34) CallSetupStep.fullScreen,
      if (sdk >= 23) CallSetupStep.battery,
      if (await _hasAutostartSettings()) CallSetupStep.autostart,
    ];
  }

  static bool isEssential(CallSetupStep step) =>
      step == CallSetupStep.notifications || step == CallSetupStep.microphone;

  Future<List<CallSetupCheck>> checkAll() async {
    final out = <CallSetupCheck>[];
    for (final step in await steps()) {
      out.add(await check(step));
    }
    return out;
  }

  Future<CallSetupCheck> check(CallSetupStep step) async {
    final status = await _status(step);
    return CallSetupCheck(step, status, essential: isEssential(step));
  }

  Future<CallSetupStatus> _status(CallSetupStep step) async {
    try {
      switch (step) {
        case CallSetupStep.notifications:
          if (Platform.isIOS) return await _iosNotificationStatus();
          return _fromPermission(await Permission.notification.status);
        case CallSetupStep.microphone:
          return _fromPermission(await Permission.microphone.status);
        case CallSetupStep.nearbyDevices:
          return _fromPermission(await Permission.bluetoothConnect.status);
        case CallSetupStep.fullScreen:
          return await NativeCallUi.instance.canUseFullScreen()
              ? CallSetupStatus.ready
              : CallSetupStatus.needed;
        case CallSetupStep.battery:
          final exempt =
              await _native.invokeMethod<bool>(
                'isIgnoringBatteryOptimizations',
              ) ??
              true;
          final restricted =
              await _native.invokeMethod<bool>('isBackgroundRestricted') ??
              false;
          return exempt && !restricted
              ? CallSetupStatus.ready
              : CallSetupStatus.needed;
        case CallSetupStep.autostart:
          return await _prefs.getBool(_autostartKey) == true
              ? CallSetupStatus.ready
              : CallSetupStatus.unconfirmed;
      }
      // ignore: dead_code
      return CallSetupStatus.needed;
    } catch (e) {
      debugPrint('[call-setup] ${step.name} check failed: $e');
      return step == CallSetupStep.autostart
          ? CallSetupStatus.unconfirmed
          : CallSetupStatus.needed;
    }
  }

  static CallSetupStatus _fromPermission(PermissionStatus s) {
    if (s.isGranted || s.isLimited || s.isProvisional) {
      return CallSetupStatus.ready;
    }
    if (s.isPermanentlyDenied || s.isRestricted) return CallSetupStatus.blocked;
    return CallSetupStatus.needed;
  }

  Future<CallSetupStatus> _iosNotificationStatus() async {
    if (!PushService.instance.isAvailable) return CallSetupStatus.needed;
    final settings = await FirebaseMessaging.instance.getNotificationSettings();
    return switch (settings.authorizationStatus) {
      AuthorizationStatus.authorized ||
      AuthorizationStatus.provisional => CallSetupStatus.ready,
      AuthorizationStatus.denied => CallSetupStatus.blocked,
      AuthorizationStatus.notDetermined => CallSetupStatus.needed,
    };
  }

  // ------------------------------------------------------------- request

  /// Asks for [step] (system dialog, or the matching settings page). Returns
  /// the status right after; for settings pages the screen checks again when
  /// the person comes back.
  Future<CallSetupStatus> request(CallSetupStep step) async {
    if (!supported) return CallSetupStatus.ready;
    final current = await _status(step);
    if (current == CallSetupStatus.ready) {
      if (step == CallSetupStep.notifications) await syncPushToken();
      return current;
    }
    if (current == CallSetupStatus.blocked) {
      await openSettingsFor(step);
      return current;
    }
    try {
      switch (step) {
        case CallSetupStep.notifications:
          if (Platform.isIOS) {
            await PushService.instance.enable();
            return await _iosNotificationStatus();
          }
          var result = _fromPermission(await Permission.notification.request());
          // Below Android 13 there is no dialog: notifications were switched
          // off in Settings, which is the only place to switch them back on.
          if (result != CallSetupStatus.ready && await androidSdk() < 33) {
            await openSettingsFor(step);
            result = CallSetupStatus.blocked;
          }
          if (result == CallSetupStatus.ready) await syncPushToken();
          return result;
        case CallSetupStep.microphone:
          return _fromPermission(await Permission.microphone.request());
        case CallSetupStep.nearbyDevices:
          return _fromPermission(await Permission.bluetoothConnect.request());
        case CallSetupStep.fullScreen:
          await NativeCallUi.instance.openFullScreenSettings();
          return _status(step);
        case CallSetupStep.battery:
          await _native.invokeMethod<bool>('requestIgnoreBatteryOptimizations');
          return _status(step);
        case CallSetupStep.autostart:
          await _native.invokeMethod<String>('openAutostartSettings');
          return CallSetupStatus.unconfirmed;
      }
      // ignore: dead_code
      return _status(step);
    } catch (e) {
      debugPrint('[call-setup] ${step.name} request failed: $e');
      await openSettingsFor(step);
      return _status(step);
    }
  }

  /// The settings page where the person can change [step] themselves.
  Future<void> openSettingsFor(CallSetupStep step) async {
    try {
      if (Platform.isAndroid) {
        switch (step) {
          case CallSetupStep.notifications:
            await _native.invokeMethod<bool>('openNotificationSettings');
            return;
          case CallSetupStep.fullScreen:
            await NativeCallUi.instance.openFullScreenSettings();
            return;
          case CallSetupStep.battery:
            await _native.invokeMethod<bool>('openBatterySettings');
            return;
          case CallSetupStep.autostart:
            await _native.invokeMethod<String>('openAutostartSettings');
            return;
          case CallSetupStep.microphone:
          case CallSetupStep.nearbyDevices:
            break;
        }
      }
      await openAppSettings();
    } catch (e) {
      debugPrint('[call-setup] could not open settings for ${step.name}: $e');
      try {
        await openAppSettings();
      } catch (_) {}
    }
  }

  /// The app's own page in the phone's Settings (App info), where every
  /// permission can be switched off or back on.
  Future<void> openAppSettingsPage() async {
    try {
      if (Platform.isAndroid) {
        final opened = await _native.invokeMethod<bool>('openAppSettings');
        if (opened == true) return;
      }
      await openAppSettings();
    } catch (e) {
      debugPrint('[call-setup] could not open app settings: $e');
      try {
        await openAppSettings();
      } catch (_) {}
    }
  }

  // ------------------------------------------------------------- camera

  /// Camera (visitor photos, pass QR codes). Not needed for calls; here so the
  /// apps can read and ask for it without depending on permission_handler.
  Future<CallSetupStatus> cameraStatus() async {
    if (!supported) return CallSetupStatus.ready;
    try {
      return _fromPermission(await Permission.camera.status);
    } catch (e) {
      debugPrint('[call-setup] camera check failed: $e');
      return CallSetupStatus.needed;
    }
  }

  /// Shows the system camera dialog, or the app's Settings page once Android
  /// no longer shows it.
  Future<CallSetupStatus> requestCamera() async {
    if (!supported) return CallSetupStatus.ready;
    final current = await cameraStatus();
    if (current == CallSetupStatus.ready) return current;
    if (current == CallSetupStatus.blocked) {
      await openAppSettingsPage();
      return current;
    }
    try {
      return _fromPermission(await Permission.camera.request());
    } catch (e) {
      debugPrint('[call-setup] camera request failed: $e');
      return cameraStatus();
    }
  }

  /// The person says they switched on auto-start (it cannot be read).
  Future<void> confirmAutostart(bool on) async {
    try {
      await _prefs.setBool(_autostartKey, on);
    } catch (_) {}
  }

  /// Registers this phone's push token with the backend (no permission
  /// dialog). The token is what lets the backend wake the app for a call, so
  /// it is sent after every sign-in, whether or not notifications are allowed
  /// yet; the call can only be shown once they are.
  Future<void> syncPushToken() async {
    if (!Preferences.instance.pushEnabled || !PushService.instance.isAvailable) {
      return;
    }
    try {
      await PushService.instance.enable(requestPermission: false);
    } catch (e) {
      debugPrint('[call-setup] push token sync failed: $e');
    }
  }

  // ------------------------------------------------------------ progress

  /// Whether the first-run setup screen was completed or skipped.
  Future<bool> isDone() async {
    try {
      return await _prefs.getBool(_doneKey) == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> markDone() async {
    try {
      await _prefs.setBool(_doneKey, true);
    } catch (_) {}
  }

  static const String _remindedKey = 'habito_call_setup_reminded_at_v1';

  /// Whether to remind about a missing essential permission (once a day).
  Future<bool> shouldRemind() async {
    try {
      final at = await _prefs.getInt(_remindedKey);
      if (at == null) return true;
      final since = DateTime.now().millisecondsSinceEpoch - at;
      return since > const Duration(hours: 20).inMilliseconds;
    } catch (_) {
      return true;
    }
  }

  Future<void> markReminded() async {
    try {
      await _prefs.setInt(_remindedKey, DateTime.now().millisecondsSinceEpoch);
    } catch (_) {}
  }

  /// When a call push last woke this app while it was closed, if ever.
  Future<DateTime?> lastBackgroundCallPush() async {
    try {
      final ms = await _prefs.getInt(lastBackgroundCallKey);
      return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------- lock screen

  /// Android: shows the app (its call screen) over the lock screen while a
  /// call is live, so an answered call does not wait behind the PIN.
  Future<void> keepCallOverLockScreen(bool on) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _native.invokeMethod<bool>('setShowWhenLocked', {'on': on});
    } catch (e) {
      debugPrint('[call-setup] lock-screen flag failed: $e');
    }
  }
}
