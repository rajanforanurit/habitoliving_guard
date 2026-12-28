import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:habitoliving_shared/services/calls/call_readiness.dart';
import 'package:habitoliving_shared/ui/icons.dart';
import 'package:habitoliving_shared/ui/tokens.dart';
import 'package:habitoliving_shared/ui/widgets/primitives.dart';

import '../../services/guard_permissions.dart';

/// Profile → Permissions: one switch per permission the guard app uses.
///
/// Switching one on shows Android's own dialog (or the settings page once
/// Android no longer shows it). Switching one off opens the phone's settings
/// page for it, since Android only lets the person take a permission back.
/// Everything is read again when the guard comes back to the app.
class GuardPermissionsSection extends StatefulWidget {
  const GuardPermissionsSection({super.key});

  @override
  State<GuardPermissionsSection> createState() =>
      _GuardPermissionsSectionState();
}

class _GuardPermissionsSectionState extends State<GuardPermissionsSection>
    with WidgetsBindingObserver {
  final GuardPermissions _permissions = GuardPermissions.instance;
  Map<GuardPermission, CallSetupStatus>? _statuses;
  GuardPermission? _busy;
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

  // Back from a system dialog or a settings page: read everything again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final statuses = await _permissions.statusAll();
      if (mounted) setState(() => _statuses = statuses);
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _toggle(GuardPermission p, bool on) async {
    if (_busy != null) return;
    setState(() => _busy = p);
    try {
      if (on) {
        await _permissions.enable(p);
      } else {
        await _permissions.disable(p);
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
    await _refresh();
  }

  static IconData _icon(GuardPermission p) => switch (p) {
    GuardPermission.notifications => Icons2.notifications,
    GuardPermission.microphone => Icons.mic_none_rounded,
    GuardPermission.camera => Icons2.camera,
    GuardPermission.nearbyDevices => Icons.bluetooth_rounded,
    GuardPermission.fullScreen => Icons2.phone,
    GuardPermission.battery => Icons.battery_charging_full_rounded,
    GuardPermission.autostart => Icons2.refresh,
  };

  static String _subtitle(GuardPermission p, CallSetupStatus s) =>
      switch (s) {
        CallSetupStatus.blocked =>
          'Turned off in phone settings. Switch on to open them.',
        CallSetupStatus.unconfirmed =>
          '${p.description}. Switch on, then allow it on the page that opens.',
        _ => p.description,
      };

  @override
  Widget build(BuildContext context) {
    final statuses = _statuses;
    if (statuses != null && statuses.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionLabel('Permissions'),
        const SizedBox(height: Tokens.space2),
        Panel(
          color: Tokens.surface,
          child: statuses == null
              ? const Padding(
                  padding: EdgeInsets.all(Tokens.space5),
                  child: Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                )
              : Column(
                  children: [
                    for (final (i, entry) in statuses.entries.indexed) ...[
                      if (i > 0) const Hairline(),
                      ListRow(
                        title: entry.key.title,
                        subtitle: _subtitle(entry.key, entry.value),
                        icon: _icon(entry.key),
                        onTap: _busy == null
                            ? () => _toggle(
                                entry.key,
                                entry.value != CallSetupStatus.ready,
                              )
                            : null,
                        trailing: _busy == entry.key
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : AppSwitch(
                                value: entry.value == CallSetupStatus.ready,
                                onChanged: _busy == null
                                    ? (v) => _toggle(entry.key, v)
                                    : null,
                              ),
                      ),
                    ],
                    const Hairline(),
                    ListRow(
                      title: 'All app permissions',
                      subtitle: 'Open this app in the phone\'s Settings',
                      icon: Icons2.settings,
                      showChevron: true,
                      onTap: () => unawaited(_permissions.openAppSettings()),
                    ),
                  ],
                ),
        ),
        const SizedBox(height: Tokens.space2),
        Text(
          'Turning a permission off opens the phone\'s Settings, where '
          'Android lets you switch it off.',
          style: TextStyle(
            fontFamily: Tokens.fontFamily,
            fontSize: Tokens.typeXs,
            height: 1.4,
            color: Tokens.inkFaint,
          ),
        ),
      ],
    );
  }
}
