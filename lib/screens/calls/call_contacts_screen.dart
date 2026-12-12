import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app.dart';
import 'package:habitoliving_shared/models/calls.dart';
import 'package:habitoliving_shared/services/app_services.dart';
import 'package:habitoliving_shared/services/call_service.dart';
import 'package:habitoliving_shared/services/format.dart';
import 'package:habitoliving_shared/ui/icons.dart';
import 'package:habitoliving_shared/ui/tokens.dart';
import 'package:habitoliving_shared/ui/widgets/app_scaffold.dart';
import 'package:habitoliving_shared/ui/widgets/authed_image.dart';
import 'package:habitoliving_shared/ui/widgets/primitives.dart';
import 'package:habitoliving_shared/ui/widgets/status.dart';
import '../widgets/future_body.dart';

// The call screen and the overlay that opens it live in the shared package,
// so the Resident, Admin and Guard apps behave the same.
export 'package:habitoliving_shared/ui/widgets/call_ui.dart'
    show CallScreen, IncomingCallOverlay;

/// Society call directory and recent calls.
class CallContactsScreen extends StatefulWidget {
  const CallContactsScreen({super.key});

  @override
  State<CallContactsScreen> createState() => _CallContactsScreenState();
}

class _CallContactsScreenState extends State<CallContactsScreen> {
  final _searchController = TextEditingController();
  String _search = '';
  String _tab = 'staff';
  bool _showHistory = false;
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _call(CallContact c) async {
    try {
      if (c.userId.isNotEmpty) {
        await AppServices.instance.calls.start(c);
        return;
      }
      final phone = c.phone?.replaceAll(RegExp(r'[\s-]'), '') ?? '';
      final valid = RegExp(r'^\+?[1-9]\d{8,16}$').hasMatch(phone);
      if (!valid ||
          !await launchUrl(
            Uri(scheme: 'tel', path: phone),
            mode: LaunchMode.externalApplication,
          )) {
        if (mounted) {
          showMessage(context, 'Could not open the phone dialer.', error: true);
        }
      }
    } catch (e) {
      if (mounted) {
        showMessage(
          context,
          e is CallFailure ? e.message : friendlyError(e),
          error: true,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: _showHistory ? 'Recent calls' : 'Call',
      fillBody: true,
      actions: [
        HeaderAction(
          icon: _showHistory ? Icons2.directory : Icons2.audit,
          tooltip: _showHistory ? 'Call directory' : 'Recent calls',
          onPressed: () => setState(() => _showHistory = !_showHistory),
        ),
      ],
      header: _showHistory
          ? null
          : Column(
              children: [
                FilterChips(
                  options: const [
                    ('staff', 'Staff'),
                    ('residents', 'Residents'),
                  ],
                  value: _tab,
                  onChanged: (value) => setState(() => _tab = value),
                ),
                const SizedBox(height: Tokens.space2),
                SearchField(
                  hint: 'Search by name',
                  controller: _searchController,
                  onChanged: (value) {
                    _debounce?.cancel();
                    _debounce = Timer(const Duration(milliseconds: 350), () {
                      if (mounted) setState(() => _search = value.trim());
                    });
                  },
                ),
              ],
            ),
      body: _showHistory ? _history() : _people(),
    );
  }

  Widget _people() => FutureBody<List<CallContact>>(
    key: ValueKey('$_tab|$_search'),
    load: () {
      final api = AppServices.instance.callApi;
      return _tab == 'staff'
          ? api.guardStaff(search: _search)
          : api.callContacts(role: 'RESIDENT', search: _search);
    },
    emptyIcon: Icons2.phone,
    emptyTitle: _tab == 'staff' ? 'No staff found' : 'No residents found',
    emptyMessage: 'Try another name.',
    builder: (context, people, _) => ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: Tokens.space8),
      itemCount: people.length,
      separatorBuilder: (_, _) => const SizedBox(height: Tokens.space2),
      itemBuilder: (context, i) {
        final p = people[i];
        final inApp = p.userId.isNotEmpty;
        final canCall = inApp || p.phone != null;
        final avatar = InitialsAvatar(name: p.name);
        return Panel(
          color: Tokens.surface,
          child: Row(
            children: [
              if (p.avatarFileId case final photo?)
                ClipOval(
                  child: AuthedImage(
                    fileId: photo,
                    width: 40,
                    height: 40,
                    fit: BoxFit.cover,
                    fallback: avatar,
                  ),
                )
              else
                avatar,
              const SizedBox(width: Tokens.space4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.name,
                      style: TextStyle(
                        fontFamily: Tokens.fontFamily,
                        fontWeight: FontWeight.w600,
                        color: Tokens.ink,
                      ),
                    ),
                    Text(
                      [
                        p.roleLabel,
                        if (p.label != null && p.label != p.roleLabel) p.label!,
                        if (!inApp) canCall ? 'Phone call' : 'No phone number',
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
              IconButton.filled(
                tooltip: inApp ? 'Call ${p.name} in Habito' : 'Dial ${p.name}',
                style: IconButton.styleFrom(
                  backgroundColor: Tokens.accent,
                  foregroundColor: Tokens.accentOn,
                ),
                icon: Icon(Icons2.phone, size: IconSize.row),
                onPressed: canCall ? () => _call(p) : null,
              ),
            ],
          ),
        );
      },
    ),
  );

  Widget _history() {
    final me = AppServices.instance.session.user?.id;
    return PagedBody<CallRecord>(
      key: const ValueKey('history'),
      refreshOn: const [
        'call:ended',
        'call:missed',
        'call:rejected',
        'call:cancelled',
      ],
      emptyIcon: Icons2.phone,
      emptyTitle: 'No calls yet',
      fetch: (page) => AppServices.instance.callApi.callHistory(page: page),
      itemBuilder: (context, c, _) {
        final outgoing = c.callerId == me;
        final other = outgoing ? c.calleeName : c.callerName;
        final missed =
            c.status == 'MISSED' ||
            (!outgoing && (c.status == 'CANCELLED' || c.status == 'REJECTED'));
        return Panel(
          child: Row(
            children: [
              AppIcon(
                missed ? Icons2.warning : Icons2.phone,
                size: IconSize.row,
                color: missed ? Tokens.danger : Tokens.inkMuted,
              ),
              const SizedBox(width: Tokens.space3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      other ?? 'Unknown',
                      style: TextStyle(
                        fontFamily: Tokens.fontFamily,
                        fontWeight: FontWeight.w600,
                        color: Tokens.ink,
                      ),
                    ),
                    Text(
                      [
                        outgoing ? 'Outgoing' : 'Incoming',
                        Fmt.dateTime(c.createdAt),
                        if (c.duration != null) _mmss(c.duration!),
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
              StatusBadge(
                label: switch (c.status) {
                  'ENDED' => 'Completed',
                  'MISSED' => 'Missed',
                  'REJECTED' => 'Declined',
                  'CANCELLED' => 'Cancelled',
                  _ => c.status,
                },
                tone: missed ? Tone.danger : Tone.neutral,
              ),
            ],
          ),
        );
      },
    );
  }

  static String _mmss(Duration d) {
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}
