import 'package:material_ui/material_ui.dart';

import 'package:habitoliving_shared/models/json.dart';
import 'package:habitoliving_shared/services/app_services.dart';
import 'package:habitoliving_shared/services/format.dart';
import 'package:habitoliving_shared/ui/icons.dart';
import 'package:habitoliving_shared/ui/tokens.dart';
import 'package:habitoliving_shared/ui/widgets/app_scaffold.dart';
import 'package:habitoliving_shared/ui/widgets/authed_image.dart';
import 'package:habitoliving_shared/ui/widgets/primitives.dart';
import 'guard_more_tab.dart';
import 'guard_permissions_section.dart';
import '../profile_edit_screen.dart';
import '../root_shell.dart';
import '../settings_screen.dart';

/// The guard's own profile.
///
/// Reached from the photo in the gate header, and it doubles as the way back to
/// everything the removed bottom bar used to hold: the account, the shift log
/// and the rest of the gate's reference screens.
class GuardProfileScreen extends StatefulWidget {
  const GuardProfileScreen({super.key});

  @override
  State<GuardProfileScreen> createState() => _GuardProfileScreenState();
}

class _GuardProfileScreenState extends State<GuardProfileScreen> {
  late Future<String> _gate;
  String? _avatarFileId;

  @override
  void initState() {
    super.initState();
    _gate = AppServices.instance.guard.myGate();
    _loadPhoto();
  }

  Future<void> _loadPhoto() async {
    try {
      final profile = await AppServices.instance.guard.profile();
      if (!mounted) return;
      setState(
        () => _avatarFileId =
            asStringOrNull(profile['avatarFileId']) ??
            asStringOrNull(profile['photoFileId']),
      );
    } catch (_) {
      // A missing photo says nothing about the account; keep the initials.
    }
  }

  Future<void> _editProfile() async {
    final changed = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => const ProfileEditScreen()));
    if (changed != true) return;
    await _loadPhoto();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final session = AppServices.instance.session;
    final user = session.identity?.user;
    return AppScaffold(
      title: 'Profile',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _IdentityCard(
            name: session.displayName,
            society: session.societyName,
            mobile: user?.mobile,
            avatarFileId: _avatarFileId,
            onEdit: _editProfile,
            gate: _gate,
          ),
          const SizedBox(height: Tokens.space6),
          const GuardMoreList(showSettings: false),
          const SizedBox(height: Tokens.space6),
          const GuardPermissionsSection(),
          const SizedBox(height: Tokens.space6),
          const SectionLabel('Account'),
          const SizedBox(height: Tokens.space2),
          Panel(
            color: Tokens.surface,
            child: Column(
              children: [
                ListRow(
                  title: 'Settings',
                  subtitle: 'Theme, notifications and security',
                  icon: Icons2.settings,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const SettingsScreen()),
                  ),
                ),
                const Hairline(),
                ListRow(
                  title: 'Sign out',
                  icon: Icons2.logout,
                  onTap: () => confirmAndLogout(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _IdentityCard extends StatelessWidget {
  const _IdentityCard({
    required this.name,
    required this.society,
    required this.mobile,
    required this.avatarFileId,
    required this.onEdit,
    required this.gate,
  });

  final String name;
  final String society;
  final String? mobile;
  final String? avatarFileId;
  final VoidCallback onEdit;
  final Future<String> gate;

  @override
  Widget build(BuildContext context) {
    const avatarSize = 56.0;
    final fallback = InitialsAvatar(name: name, size: avatarSize);
    return Panel(
      color: Tokens.surface,
      padding: const EdgeInsets.all(Tokens.space5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (avatarFileId case final photo?)
                ClipOval(
                  child: AuthedImage(
                    fileId: photo,
                    width: avatarSize,
                    height: avatarSize,
                    fit: BoxFit.cover,
                    fallback: fallback,
                  ),
                )
              else
                fallback,
              const SizedBox(width: Tokens.space4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: TextStyle(
                        fontSize: Tokens.typeLg,
                        fontWeight: FontWeight.w500,
                        color: Tokens.ink,
                      ),
                    ),
                    if (mobile != null && mobile!.isNotEmpty)
                      Text(
                        Fmt.phone(mobile),
                        style: TextStyle(color: Tokens.inkMuted),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Edit profile',
                onPressed: onEdit,
                icon: AppIcon(Icons2.edit, color: Tokens.ink),
              ),
            ],
          ),
          const SizedBox(height: Tokens.space4),
          const Hairline(),
          const SizedBox(height: Tokens.space4),
          Row(
            children: [
              AppIcon(Icons2.gate, color: Tokens.positive),
              const SizedBox(width: Tokens.space3),
              Expanded(
                child: FutureBuilder<String>(
                  future: gate,
                  builder: (context, snapshot) {
                    final label = snapshot.data?.trim();
                    return Text(
                      [
                        if (society.trim().isNotEmpty) society,
                        if (label != null && label.isNotEmpty) label,
                      ].join(' · '),
                      style: TextStyle(color: Tokens.inkMuted),
                    );
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
