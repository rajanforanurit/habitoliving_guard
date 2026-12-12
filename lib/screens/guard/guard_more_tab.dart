import 'package:material_ui/material_ui.dart';

import 'package:habitoliving_shared/services/app_services.dart';
import 'package:habitoliving_shared/ui/icons.dart';
import 'package:habitoliving_shared/ui/spacing.dart';
import 'package:habitoliving_shared/ui/tokens.dart';
import 'package:habitoliving_shared/ui/widgets/app_scaffold.dart';
import 'package:habitoliving_shared/ui/widgets/primitives.dart';
import '../emergency_screen.dart';
import '../lost_found_screen.dart';
import '../notifications_inbox_screen.dart';
import '../settings_screen.dart';
import 'alerts_tab.dart';
import '../calls/call_contacts_screen.dart';
import 'deliveries_tab.dart';
import 'domestic_help_screen.dart';
import 'emergency_entry_screen.dart';
import 'guard_helpdesk_screen.dart';
import 'log_tab.dart';

/// Guard's More tab: the things a guard reaches for between rounds.
///
/// Ordered by shift reality: emergency numbers first (a guard calls before they
/// read), then the two reference lists they need at the gate, then the account.
///
/// The rows live in [GuardMoreList] so the profile page can show the same set
/// without a second copy to maintain.
class GuardMoreTab extends StatefulWidget {
  const GuardMoreTab({super.key});

  @override
  State<GuardMoreTab> createState() => _GuardMoreTabState();
}

class _GuardMoreTabState extends State<GuardMoreTab> {
  late final _gate = AppServices.instance.guard.myGate();

  @override
  Widget build(BuildContext context) {
    final session = AppServices.instance.session;
    return AppScaffold(
      title: 'More',
      subtitle: session.societyName,
      body: ListView(
        padding: const EdgeInsets.only(
          left: Tokens.gutter,
          right: Tokens.gutter,
          bottom: kScreenBottomPadding,
        ),
        children: [
          FutureBuilder(
            future: _gate,
            builder: (context, snapshot) => _ProfileCard(
              name: session.displayName,
              mobile: session.identity?.user.mobile,
              gate: snapshot.data ?? 'On duty',
              onSettings: () => _go(context, const SettingsScreen()),
            ),
          ),
          const GuardMoreList(),
          const SizedBox(height: Tokens.space6),
        ],
      ),
    );
  }

  void _go(BuildContext context, Widget screen) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
  }
}

/// The gate's secondary screens, as a plain column.
///
/// Callers own the scroll view and its padding, so this can sit under a profile
/// card or on its own.
class GuardMoreList extends StatelessWidget {
  const GuardMoreList({super.key, this.showSettings = true});

  final bool showSettings;

  @override
  Widget build(BuildContext context) {
    ListRow link(
      String title,
      IconData icon,
      Widget page, {
      String? subtitle,
    }) => ListRow(
      title: title,
      subtitle: subtitle,
      icon: icon,
      showChevron: true,
      onTap: () => Navigator.of(
        context,
      ).push<void>(MaterialPageRoute(builder: (_) => page)),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _section('Safety', [
          link('Emergency numbers', Icons2.emergency, const EmergencyScreen()),
          link('Emergency entry', Icons2.gate, const EmergencyEntryScreen()),
          link('Active alerts', Icons2.incidents, const AlertsTab()),
        ]),
        _section('Gate operations', [
          link('Deliveries', Icons2.deliveries, const DeliveriesTab()),
          link('Domestic help', Icons2.community, const DomesticHelpScreen()),
          link('Shift log', Icons2.audit, const LogTab()),
          link('Lost & found', Icons2.lostFound, const LostFoundScreen()),
        ]),
        _section('Contacts and updates', [
          link('In-app calls', Icons2.phone, const CallContactsScreen()),
          link(
            'Helpdesk directory',
            Icons2.directory,
            const GuardHelpdeskScreen(),
          ),
          link(
            'Notifications',
            Icons2.notifications,
            const NotificationsInboxScreen(),
          ),
        ]),
        if (showSettings)
          _section('Account', [
            link('Settings', Icons2.settings, const SettingsScreen()),
          ]),
      ],
    );
  }

  Widget _section(String title, List<Widget> rows) => Padding(
    padding: const EdgeInsets.only(top: Tokens.space4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(title),
        const SizedBox(height: Tokens.space2),
        Panel(
          color: Tokens.surface,
          child: Column(
            children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0) const Hairline(),
                rows[i],
              ],
            ],
          ),
        ),
      ],
    ),
  );
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({
    required this.name,
    required this.mobile,
    required this.gate,
    required this.onSettings,
  });

  final String name;
  final String? mobile;
  final String gate;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: Tokens.space6),
      child: Container(
        padding: EdgeInsets.all(Tokens.space4),
        decoration: BoxDecoration(
          color: Tokens.surface,
          borderRadius: BorderRadius.circular(Tokens.radiusSm),
          border: Border.all(color: Tokens.line),
        ),
        child: Row(
          children: [
            InitialsAvatar(name: name, size: 40.5),
            SizedBox(width: Tokens.space3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: TextStyle(
                      fontFamily: Tokens.fontFamily,
                      fontSize: Tokens.typeBase,
                      fontWeight: FontWeight.w600,
                      color: Tokens.ink,
                    ),
                  ),
                  Text(
                    [
                      gate,
                      if (mobile != null && mobile!.isNotEmpty) mobile!,
                    ].join(' · '),
                    style: TextStyle(
                      fontFamily: Tokens.fontFamily,
                      fontSize: Tokens.typeSm,
                      color: Tokens.inkMuted,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: onSettings,
              icon: const AppIcon(Icons2.settings),
              tooltip: 'Settings',
            ),
          ],
        ),
      ),
    );
  }
}
