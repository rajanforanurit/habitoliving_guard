import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:habitoliving_shared/services/app_services.dart';
import 'package:habitoliving_shared/services/call_service.dart';
import 'package:habitoliving_shared/services/calls/call_readiness.dart';
import 'package:habitoliving_shared/services/push_service.dart';

/// Everything the guard app may need the phone to allow.
enum GuardPermission {
  notifications,
  microphone,
  camera,
  nearbyDevices,
  fullScreen,
  battery,
  autostart,
}

extension GuardPermissionInfo on GuardPermission {
  /// The matching call step in the shared package (null for the camera).
  CallSetupStep? get callStep => switch (this) {
    GuardPermission.notifications => CallSetupStep.notifications,
    GuardPermission.microphone => CallSetupStep.microphone,
    GuardPermission.nearbyDevices => CallSetupStep.nearbyDevices,
    GuardPermission.fullScreen => CallSetupStep.fullScreen,
    GuardPermission.battery => CallSetupStep.battery,
    GuardPermission.autostart => CallSetupStep.autostart,
    GuardPermission.camera => null,
  };

  String get title => switch (this) {
    GuardPermission.notifications => 'Notifications',
    GuardPermission.microphone => 'Microphone',
    GuardPermission.camera => 'Camera',
    GuardPermission.nearbyDevices => 'Nearby devices',
    GuardPermission.fullScreen => 'Full-screen calls',
    GuardPermission.battery => 'Run in background',
    GuardPermission.autostart => 'Auto-start',
  };

  String get description => switch (this) {
    GuardPermission.notifications => 'Calls, visitor approvals and alerts',
    GuardPermission.microphone => 'Talk on in-app calls',
    GuardPermission.camera => 'Visitor photos and pass QR scanning',
    GuardPermission.nearbyDevices => 'Bluetooth headsets on calls',
    GuardPermission.fullScreen => 'Show calls over the lock screen',
    GuardPermission.battery => 'Ring for calls when the app is closed',
    GuardPermission.autostart => 'Let the phone wake the app for calls',
  };
}

/// Asks for the guard app's permissions with Android's own dialogs (no
/// in-app explanation screen) and switches them on or off from the Profile
/// page.
class GuardPermissions {
  GuardPermissions._();
  static final GuardPermissions instance = GuardPermissions._();

  final CallReadiness _readiness = CallReadiness.instance;
  bool _ranThisLaunch = false;

  /// Asked one after another on a fresh install. Each is a system dialog;
  /// full-screen calls and auto-start open settings pages, so they are left
  /// to the switches on the Profile page.
  static const List<GuardPermission> _firstRun = [
    GuardPermission.notifications,
    GuardPermission.microphone,
    GuardPermission.camera,
    GuardPermission.nearbyDevices,
    // Last: Android's "Let app always run in background?" dialog returns at
    // once, so nothing may be asked after it.
    GuardPermission.battery,
  ];

  /// Asked again on later launches while Android still shows the dialog
  /// (it stops by itself after the guard refuses twice).
  static const List<GuardPermission> _essential = [
    GuardPermission.notifications,
    GuardPermission.microphone,
  ];

  // ------------------------------------------------------------- reading

  /// The permissions that apply to this phone, in the order shown.
  Future<List<GuardPermission>> available() async {
    if (!CallReadiness.supported) return const [];
    final steps = await _readiness.steps();
    return [
      for (final p in GuardPermission.values)
        if (p == GuardPermission.camera
            ? Platform.isAndroid
            : steps.contains(p.callStep))
          p,
    ];
  }

  Future<CallSetupStatus> status(GuardPermission p) async {
    final step = p.callStep;
    if (step == null) return _readiness.cameraStatus();
    return (await _readiness.check(step)).status;
  }

  Future<Map<GuardPermission, CallSetupStatus>> statusAll() async {
    final out = <GuardPermission, CallSetupStatus>{};
    for (final p in await available()) {
      out[p] = await status(p);
    }
    return out;
  }

  // ------------------------------------------------------------ changing

  /// Switch on: the system dialog when Android can still show it, otherwise
  /// the settings page where it is turned on.
  Future<void> enable(GuardPermission p) async {
    final step = p.callStep;
    if (step == null) {
      await _readiness.requestCamera();
      return;
    }
    if (p == GuardPermission.autostart) {
      // Cannot be read: open the maker's page and take the guard's word.
      await _readiness.request(CallSetupStep.autostart);
      await _readiness.confirmAutostart(true);
      return;
    }
    await _readiness.request(step);
  }

  /// Switch off. Android does not let an app take back its own permissions,
  /// so this opens the settings page where the guard turns it off.
  Future<void> disable(GuardPermission p) async {
    switch (p) {
      case GuardPermission.autostart:
        await _readiness.openSettingsFor(CallSetupStep.autostart);
        await _readiness.confirmAutostart(false);
      case GuardPermission.notifications:
      case GuardPermission.fullScreen:
      case GuardPermission.battery:
        await _readiness.openSettingsFor(p.callStep!);
      case GuardPermission.microphone:
      case GuardPermission.camera:
      case GuardPermission.nearbyDevices:
        await _readiness.openAppSettingsPage();
    }
  }

  /// Opens the app's page in the phone's Settings.
  Future<void> openAppSettings() => _readiness.openAppSettingsPage();

  // ---------------------------------------------------------- after login

  /// Run once per app start from the signed-in guard shell.
  ///
  /// Fresh install: Android's own permission dialogs, one after another.
  /// Later launches: only notifications and microphone again, and only while
  /// Android still shows their dialog. Never opens a settings page by itself.
  Future<void> runAfterSignIn() async {
    if (!CallReadiness.supported || _ranThisLaunch) return;
    _ranThisLaunch = true;
    try {
      // Granting notifications registers the push token, which needs push.
      for (var i = 0; i < 20 && !PushService.instance.isAvailable; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      // Never put a dialog over a call that is ringing or live.
      while (_callLive()) {
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      // The backend can only wake this app for a call with a current token.
      await _readiness.syncPushToken();

      final firstRun = !await _readiness.isDone();
      final ask = firstRun ? _firstRun : _essential;
      final here = await available();
      for (final p in ask) {
        if (!here.contains(p)) continue;
        if (!await _canShowDialog(p)) continue;
        await enable(p);
      }
      if (firstRun) await _readiness.markDone();
    } catch (e) {
      debugPrint('[guard-permissions] first-run prompts failed: $e');
    }
  }

  /// Whether asking would show a system dialog rather than a settings page.
  Future<bool> _canShowDialog(GuardPermission p) async {
    if (await status(p) != CallSetupStatus.needed) return false;
    // Below Android 13 notifications have no dialog, only a settings page.
    if (p == GuardPermission.notifications &&
        Platform.isAndroid &&
        await _readiness.androidSdk() < 33) {
      return false;
    }
    return true;
  }

  static bool _callLive() {
    try {
      final phase = AppServices.instance.calls.phase;
      return phase != CallPhase.idle && phase != CallPhase.ended;
    } catch (_) {
      return false;
    }
  }
}
