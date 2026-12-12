import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../services/app_services.dart';
import '../../services/call_service.dart';
import '../../services/calls/call_readiness.dart';
import '../../services/push_service.dart';

/// When to show the call setup screen.
class CallSetupFlow {
  CallSetupFlow._();

  static bool _ranThisLaunch = false;

  /// Run once per app start from the signed-in shell (IncomingCallOverlay).
  ///
  /// First time on this phone: the full setup screen, which explains each
  /// permission before asking for it. Afterwards: nothing, unless something
  /// calls cannot work without (notifications, microphone) was switched off
  /// since, in which case a short reminder offers to fix it.
  static Future<void> runAfterSignIn(BuildContext context) async {
    if (!CallReadiness.supported || _ranThisLaunch) return;
    _ranThisLaunch = true;
    // The shell (and this context) is rebuilt on a theme change: if that
    // happens before anything was shown, let the new shell run it.
    bool gone() {
      if (context.mounted) return false;
      _ranThisLaunch = false;
      return true;
    }

    // Push starts in the app's bootstrap, possibly just after this screen;
    // granting notifications registers the push token, which needs it.
    for (var i = 0; i < 20 && !PushService.instance.isAvailable; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (gone()) return;
    }
    // Never cover a call that is ringing or live (the app may have been
    // opened by Answer): wait until it is over.
    while (_callLive()) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (gone()) return;
    }

    final readiness = CallReadiness.instance;
    // The backend can only wake this app for a call with a current token.
    await readiness.syncPushToken();
    if (gone()) return;

    if (!await readiness.isDone()) {
      if (gone() || !context.mounted) return;
      await open(context, firstRun: true);
      await readiness.markDone();
      return;
    }

    final checks = await readiness.checkAll();
    final missing = checks.where((c) => c.essential && !c.ok).toList();
    if (missing.isEmpty || gone()) return;
    // At most one reminder a day.
    if (!await readiness.shouldRemind()) return;
    if (!context.mounted) return;
    await readiness.markReminded();
    if (!context.mounted) return;

    final names = missing.map((c) => _copy(c.step).title).join(' and ');
    final silent = missing.any((c) => c.step == CallSetupStep.notifications);
    final fix = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.phone_disabled_rounded),
        title: const Text('Calls can\'t reach you'),
        content: Text(
          '$names ${missing.length > 1 ? 'are' : 'is'} turned off for this '
          'app, so calls from residents, guards and the society office '
          '${silent ? 'will not ring on this phone' : 'cannot be heard'}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Later'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Fix now'),
          ),
        ],
      ),
    );
    if (fix == true && context.mounted) await open(context);
  }

  /// Opens the setup screen (also from Settings → Calls & permissions).
  static Future<void> open(BuildContext context, {bool firstRun = false}) {
    return Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => CallSetupScreen(firstRun: firstRun),
        fullscreenDialog: firstRun,
      ),
    );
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

/// Explains, asks for and shows the state of everything an incoming call
/// needs on this phone. Each card says why the permission is needed before
/// the button asks for it; refused permissions get a button to the phone's
/// Settings instead, since Android no longer shows the dialog for them.
class CallSetupScreen extends StatefulWidget {
  const CallSetupScreen({super.key, this.firstRun = false});

  /// Shown on first launch after sign-in: "Skip" instead of a back arrow.
  final bool firstRun;

  @override
  State<CallSetupScreen> createState() => _CallSetupScreenState();
}

class _CallSetupScreenState extends State<CallSetupScreen>
    with WidgetsBindingObserver {
  final CallReadiness _readiness = CallReadiness.instance;
  List<CallSetupCheck>? _checks;
  CallSetupStep? _busy;
  DateTime? _lastPush;
  String _maker = '';
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Back from a settings page: read everything again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final checks = await _readiness.checkAll();
      final last = await _readiness.lastBackgroundCallPush();
      final maker = await _readiness.manufacturer();
      if (!mounted) return;
      setState(() {
        _checks = checks;
        _lastPush = last;
        _maker = maker;
      });
    } finally {
      _refreshing = false;
    }
  }

  CallSetupCheck? get _next =>
      _checks?.where((c) => !c.ok).firstOrNull;

  Future<void> _act(CallSetupCheck check) async {
    if (_busy != null) return;
    setState(() => _busy = check.step);
    try {
      if (check.status == CallSetupStatus.blocked) {
        await _readiness.openSettingsFor(check.step);
      } else if (check.step == CallSetupStep.autostart) {
        await _readiness.request(CallSetupStep.autostart);
        if (!mounted) return;
        // Nothing reports this switch: ask once they are back.
        await Future<void>.delayed(const Duration(milliseconds: 600));
        if (!mounted) return;
        final on = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Is auto-start on?'),
            content: Text(
              'Did you turn on Auto-start (or "Allow background activity") '
              'for this app on the ${_makerName()} settings page?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Not yet'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Yes, it\'s on'),
              ),
            ],
          ),
        );
        if (on != null) await _readiness.confirmAutostart(on);
      } else {
        await _readiness.request(check.step);
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
    await _refresh();
  }

  Future<void> _finish() async {
    await _readiness.markDone();
    if (mounted) Navigator.of(context).maybePop();
  }

  String _makerName() {
    if (_maker.isEmpty) return 'phone';
    if (_maker == 'oneplus') return 'OnePlus';
    if (_maker == 'oppo') return 'OPPO';
    if (_maker == 'iqoo') return 'iQOO';
    return _maker[0].toUpperCase() + _maker.substring(1);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final checks = _checks;
    final next = _next;
    final essentialMissing = checks?.any((c) => c.essential && !c.ok) ?? true;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.firstRun ? 'Set up calls' : 'Calls & permissions'),
        automaticallyImplyLeading: !widget.firstRun,
        actions: [
          if (widget.firstRun)
            TextButton(onPressed: _finish, child: const Text('Skip')),
        ],
      ),
      body: checks == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  _Intro(allSet: next == null),
                  const SizedBox(height: 16),
                  for (final c in checks) ...[
                    _StepCard(
                      check: c,
                      copy: _copy(c.step, maker: _makerName()),
                      highlighted: identical(c, next),
                      busy: _busy == c.step,
                      onAction: _busy == null ? () => _act(c) : null,
                    ),
                    const SizedBox(height: 12),
                  ],
                  const SizedBox(height: 4),
                  _Footnote(lastPush: _lastPush),
                ],
              ),
            ),
      bottomNavigationBar: checks == null
          ? null
          : SafeArea(
              minimum: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: next == null
                  ? FilledButton.icon(
                      onPressed: _finish,
                      icon: const Icon(Icons.check_rounded),
                      label: const Text('Done'),
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FilledButton(
                          onPressed: _busy == null ? () => _act(next) : null,
                          child: Text(_primaryLabel(next)),
                        ),
                        if (!essentialMissing) ...[
                          const SizedBox(height: 8),
                          TextButton(
                            onPressed: _finish,
                            child: Text(
                              widget.firstRun ? 'Finish for now' : 'Close',
                              style: TextStyle(color: scheme.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ],
                    ),
            ),
    );
  }

  String _primaryLabel(CallSetupCheck c) {
    final copy = _copy(c.step, maker: _makerName());
    return switch (c.status) {
      CallSetupStatus.blocked => 'Open Settings for ${copy.title.toLowerCase()}',
      CallSetupStatus.unconfirmed => copy.action,
      _ => copy.action,
    };
  }
}

// --------------------------------------------------------------------- copy

class _StepCopy {
  const _StepCopy({
    required this.icon,
    required this.title,
    required this.why,
    required this.action,
    this.blockedHint,
  });

  final IconData icon;
  final String title;

  /// Why calls need it, shown before anything is asked.
  final String why;

  /// Button label while it is still needed.
  final String action;

  /// What to switch on once the system dialog can no longer be shown.
  final String? blockedHint;
}

_StepCopy _copy(CallSetupStep step, {String maker = 'phone'}) {
  switch (step) {
    case CallSetupStep.notifications:
      return const _StepCopy(
        icon: Icons.notifications_active_outlined,
        title: 'Notifications',
        why:
            'An incoming call arrives as a notification that rings and opens '
            'the call screen. Without it the phone stays silent when someone '
            'calls, even when the app is running.',
        action: 'Allow notifications',
        blockedHint: 'In Settings, open Notifications and turn them on.',
      );
    case CallSetupStep.microphone:
      return const _StepCopy(
        icon: Icons.mic_none_rounded,
        title: 'Microphone',
        why:
            'So the other person can hear you when you answer. It is only '
            'used during a call.',
        action: 'Allow microphone',
        blockedHint: 'In Settings, open Permissions → Microphone → Allow.',
      );
    case CallSetupStep.nearbyDevices:
      return const _StepCopy(
        icon: Icons.bluetooth_rounded,
        title: 'Nearby devices',
        why:
            'Lets you answer and talk through a Bluetooth headset or car kit. '
            'Optional.',
        action: 'Allow Bluetooth headsets',
        blockedHint: 'In Settings, open Permissions → Nearby devices → Allow.',
      );
    case CallSetupStep.fullScreen:
      return const _StepCopy(
        icon: Icons.screen_lock_portrait_outlined,
        title: 'Full-screen calls',
        why:
            'Shows an incoming call over the lock screen, like a normal phone '
            'call. Without it a locked phone only shows a small notification.',
        action: 'Allow full-screen calls',
        blockedHint: 'Turn on "Allow full screen notifications".',
      );
    case CallSetupStep.battery:
      return const _StepCopy(
        icon: Icons.battery_charging_full_rounded,
        title: 'Run in background',
        why:
            'Stops battery saving from holding back calls while the app is '
            'closed. Choose "Allow", or set Battery to "Unrestricted".',
        action: 'Allow background use',
        blockedHint: 'Open Battery and choose "Unrestricted".',
      );
    case CallSetupStep.autostart:
      return _StepCopy(
        icon: Icons.restart_alt_rounded,
        title: 'Auto-start',
        why:
            '$maker phones stop a closed app from waking up for a call until '
            'Auto-start (or "Allow background activity") is on for it. Turn '
            'it on for this app on the next screen, then come back.',
        action: 'Open auto-start settings',
      );
  }
}

// ------------------------------------------------------------------ widgets

class _Intro extends StatelessWidget {
  const _Intro({required this.allSet});
  final bool allSet;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          allSet ? 'Calls are ready' : 'Ring like a phone call',
          style: theme.textTheme.titleLarge,
        ),
        const SizedBox(height: 6),
        Text(
          allSet
              ? 'This phone will ring for calls from residents, guards and the '
                    'society office, even when the app is closed.'
              : 'Residents, guards and the society office can call you in the '
                    'app. Allow the items below so those calls ring on this '
                    'phone even when the app is closed.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            height: 1.4,
          ),
        ),
      ],
    );
  }
}

class _StepCard extends StatelessWidget {
  const _StepCard({
    required this.check,
    required this.copy,
    required this.highlighted,
    required this.busy,
    required this.onAction,
  });

  final CallSetupCheck check;
  final _StepCopy copy;
  final bool highlighted;
  final bool busy;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final status = check.status;
    final ok = check.ok;

    final (String label, Color tone) = switch (status) {
      CallSetupStatus.ready => (
        check.step == CallSetupStep.autostart ? 'Confirmed' : 'Allowed',
        Colors.green.shade700,
      ),
      CallSetupStatus.needed => (
        check.essential ? 'Required' : 'Recommended',
        check.essential ? scheme.error : scheme.tertiary,
      ),
      CallSetupStatus.blocked => ('Turned off', scheme.error),
      CallSetupStatus.unconfirmed => ('Not confirmed', scheme.tertiary),
    };

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: ok ? 0.35 : 0.6),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: highlighted ? scheme.primary : scheme.outlineVariant,
          width: highlighted ? 1.6 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: (ok ? Colors.green.shade700 : scheme.primary)
                    .withValues(alpha: 0.12),
                child: Icon(
                  ok ? Icons.check_rounded : copy.icon,
                  size: 20,
                  color: ok ? Colors.green.shade700 : scheme.primary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(copy.title, style: theme.textTheme.titleMedium),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: tone.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(color: tone),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            copy.why,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          if (status == CallSetupStatus.blocked && copy.blockedHint != null) ...[
            const SizedBox(height: 6),
            Text(
              'You turned this off earlier, so Android won\'t ask again. '
              '${copy.blockedHint}',
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
            ),
          ],
          if (!ok || check.step == CallSetupStep.autostart) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: busy
                  ? const Padding(
                      padding: EdgeInsets.all(8),
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : OutlinedButton(
                      onPressed: onAction,
                      child: Text(
                        status == CallSetupStatus.blocked
                            ? 'Open Settings'
                            : ok
                            ? 'Open again'
                            : copy.action,
                      ),
                    ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Footnote extends StatelessWidget {
  const _Footnote({required this.lastPush});
  final DateTime? lastPush;

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  static String _when(DateTime t) {
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    return '${t.day} ${_months[t.month - 1]}, $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      height: 1.4,
    );
    final last = lastPush;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Calls ring when the app is closed or swiped away. One exception: '
          'after "Force stop" in the phone\'s Settings, Android blocks the '
          'app from waking up until you open it again.',
          style: style,
        ),
        const SizedBox(height: 8),
        Text(
          last == null
              ? 'Last call received while the app was closed: none yet.'
              : 'Last call received while the app was closed: ${_when(last)}.',
          style: style,
        ),
      ],
    );
  }
}
