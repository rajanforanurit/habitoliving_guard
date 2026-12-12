import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import 'package:habitoliving_shared/models/calls.dart';
import 'package:habitoliving_shared/services/app_services.dart';
import 'package:habitoliving_shared/services/call_service.dart';
import 'package:habitoliving_shared/services/format.dart';
import 'package:habitoliving_shared/ui/icons.dart';
import 'package:habitoliving_shared/ui/tokens.dart';
import 'package:habitoliving_shared/ui/widgets/app_scaffold.dart';
import 'package:habitoliving_shared/ui/widgets/primitives.dart';
import 'package:habitoliving_shared/ui/widgets/status.dart';
import '../widgets/future_body.dart';

// The call screen and the overlay that opens it live in the shared package,
// so the Resident, Admin and Guard apps behave the same.
export 'package:habitoliving_shared/ui/widgets/call_ui.dart'
    show CallScreen, IncomingCallOverlay;

/// Who the signed-in user may call, and their recent calls.
///
/// The list comes from the backend, which only returns people in the same
/// society whom this role is allowed to call. Phone numbers are never shown:
/// the call goes through the app.
class CallContactsScreen extends StatefulWidget {
  const CallContactsScreen({super.key});

  @override
  State<CallContactsScreen> createState() => _CallContactsScreenState();
}

class _CallContactsScreenState extends State<CallContactsScreen> {
  String _role = '';
  String _search = '';
  String _tab = 'people';
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _call(CallContact c) async {
    try {
      // The call screen opens by itself once the call is ringing
      // (IncomingCallOverlay listens to the call state).
      await AppServices.instance.calls.start(c);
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
      title: 'Calls',
      subtitle: 'In-app calls with your society',
      fillBody: true,
      header: Column(
        children: [
          FilterChips(
            options: const [('people', 'People'), ('history', 'Recent')],
            value: _tab,
            onChanged: (v) => setState(() => _tab = v),
          ),
          if (_tab == 'people') ...[
            const SizedBox(height: Tokens.space2),
            SearchField(
              hint: 'Search by name',
              onChanged: (v) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 350), () {
                  if (mounted) setState(() => _search = v.trim());
                });
              },
            ),
            const SizedBox(height: Tokens.space2),
            FilterChips(
              options: const [
                ('', 'Everyone'),
                ('RESIDENT', 'Residents'),
                ('GUARD', 'Guards'),
                ('SOCIETY_ADMIN', 'Admins'),
              ],
              value: _role,
              onChanged: (v) => setState(() => _role = v),
            ),
          ],
        ],
      ),
      body: _tab == 'people' ? _people() : _history(),
    );
  }

  Widget _people() => FutureBody<List<CallContact>>(
    key: ValueKey('$_role|$_search'),
    load: () => AppServices.instance.callApi.callContacts(
      role: _role.isEmpty ? null : _role,
      search: _search,
    ),
    emptyIcon: Icons2.phone,
    emptyTitle: 'No one to call',
    emptyMessage: 'People in your society who you can call appear here.',
    builder: (context, people, _) => ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: Tokens.space8),
      itemCount: people.length,
      separatorBuilder: (_, _) => const SizedBox(height: Tokens.space2),
      itemBuilder: (context, i) {
        final p = people[i];
        return Panel(
          child: Row(
            children: [
              InitialsAvatar(name: p.name),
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
                      [p.roleLabel, if (p.label != null) p.label!].join(' · '),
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
                tooltip: 'Call ${p.name}',
                style: IconButton.styleFrom(
                  backgroundColor: Tokens.positive,
                  foregroundColor: Colors.white,
                ),
                icon: const AppIcon(
                  Icons2.phone,
                  size: IconSize.row,
                  color: Colors.white,
                ),
                onPressed: () => _call(p),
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
