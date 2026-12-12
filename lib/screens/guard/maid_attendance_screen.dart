import 'package:material_ui/material_ui.dart';
import 'package:habitoliving_shared/models/maid.dart';
import 'package:habitoliving_shared/services/api/maids_api.dart';
import 'package:habitoliving_shared/services/app_services.dart';
import 'package:habitoliving_shared/services/format.dart';
import 'package:habitoliving_shared/services/maid_roster_controller.dart';
import 'package:habitoliving_shared/ui/tokens.dart';
import 'package:habitoliving_shared/ui/widgets/maid_editor.dart';

import 'tower_flat_selector.dart';

class MaidAttendanceScreen extends StatefulWidget {
  const MaidAttendanceScreen({super.key, this.onRecorded, this.api});

  final VoidCallback? onRecorded;
  final MaidsApi? api;

  @override
  State<MaidAttendanceScreen> createState() => _MaidAttendanceScreenState();
}

class _MaidAttendanceScreenState extends State<MaidAttendanceScreen> {
  late final _roster = MaidRosterController(
    widget.api ?? MaidsApi.guard(AppServices.instance.api),
    AppServices.instance.socket,
  );
  String _search = '';

  @override
  void initState() {
    super.initState();
    _roster.addListener(_updated);
  }

  void _updated() => setState(() {});

  @override
  void dispose() {
    _roster.dispose();
    super.dispose();
  }

  Future<void> _edit(bool hindi, [MaidProfile? maid]) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => MaidEditor(
          api: _roster.api,
          maid: maid,
          propertiesOnly: maid != null,
          hindi: hindi,
        ),
      ),
    );
    if (mounted && saved == true) await _roster.reload();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: gateIsHindi,
    builder: (context, hindi, _) {
      String t(String en, String hi) => gateText(hindi, en, hi);
      final roster = _roster.roster;
      final error = _roster.error;
      final maids = roster?.maids
          .where((maid) => maid.matches(_search))
          .toList();
      return GatePage(
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: GateHeader(
                title: t('Maid attendance', 'मेड उपस्थिति'),
                language: gateIsHindi,
                actions: [
                  IconButton.filledTonal(
                    tooltip: t('Add maid', 'मेड जोड़ें'),
                    onPressed: () => _edit(hindi),
                    icon: const Icon(Icons.add_rounded),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: TextField(
                onChanged: (query) =>
                    setState(() => _search = query.trim().toLowerCase()),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded),
                  labelText: t('Search maids', 'मेड खोजें'),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _roster.reload,
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    if (error != null)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: GateStatusMessage(
                            icon: Icons.error_outline,
                            title: t(
                              'Could not load maids',
                              'मेड की सूची लोड नहीं हुई',
                            ),
                            message: '$error',
                            action: TextButton(
                              onPressed: _roster.reload,
                              child: Text(t('Retry', 'फिर कोशिश करें')),
                            ),
                          ),
                        ),
                      ),
                    if (maids == null && error == null)
                      const SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    if (maids != null && maids.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(
                          child: Text(
                            _search.isEmpty
                                ? t(
                                    'No maids on the roster',
                                    'सूची में कोई मेड नहीं है',
                                  )
                                : t(
                                    'No matching maids',
                                    'खोज में कोई मेड नहीं मिली',
                                  ),
                          ),
                        ),
                      ),
                    if (maids != null)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
                        sliver: SliverList.separated(
                          itemCount: maids.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 12),
                          findItemIndexCallback: (key) {
                            final index = maids.indexWhere(
                              (maid) =>
                                  maid.id == (key as ValueKey<String>).value,
                            );
                            return index < 0 ? null : index;
                          },
                          itemBuilder: (context, index) {
                            final maid = maids[index];
                            return _MaidCard(
                              key: ValueKey(maid.id),
                              maid: maid,
                              today: roster!.today,
                              hindi: hindi,
                              onEdit: () => _edit(hindi, maid),
                              onMark: (date) async {
                                final alreadyMarked = await _roster.api
                                    .markAttendance(maid.id, Fmt.isoDay(date));
                                if (mounted) widget.onRecorded?.call();
                                return alreadyMarked;
                              },
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _MaidCard extends StatefulWidget {
  const _MaidCard({
    super.key,
    required this.maid,
    required this.today,
    required this.hindi,
    required this.onEdit,
    required this.onMark,
  });

  final MaidProfile maid;
  final DateTime today;
  final bool hindi;
  final VoidCallback onEdit;
  final Future<bool> Function(DateTime) onMark;

  @override
  State<_MaidCard> createState() => _MaidCardState();
}

class _MaidCardState extends State<_MaidCard> {
  DateTime? _date;
  final Map<DateTime, bool> _recorded = {};
  bool _saving = false;
  String? _error;
  String _t(String en, String hi) => gateText(widget.hindi, en, hi);

  Future<void> _selectDate() async {
    final date = await showDatePicker(
      context: context,
      currentDate: widget.today,
      initialDate: _date ?? widget.today,
      firstDate: DateTime(1900),
      lastDate: widget.today,
    );
    if (!mounted || date == null) return;
    setState(() {
      _date = date;
      _error = null;
    });
  }

  Future<void> _mark() async {
    final date = _date;
    if (date == null || _saving || _recorded.containsKey(date)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final alreadyMarked = await widget.onMark(date);
      if (mounted) setState(() => _recorded[date] = alreadyMarked);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final maid = widget.maid;
    final date = _date;
    final recorded = _recorded[date];
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final details = [
      if (maid.startTime != null && maid.endTime != null)
        '${maid.startTime}–${maid.endTime}',
      if (maid.properties.isNotEmpty)
        maid.properties.map((property) => property.label).join(', '),
    ];
    return Card.outlined(
      margin: EdgeInsets.zero,
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MaidAvatar(photoFileId: maid.photoFileId),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          maid.name,
                          style: text.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          maid.workType,
                          style: text.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: _t('Edit properties', 'प्रॉपर्टी बदलें'),
                  onPressed: _saving ? null : widget.onEdit,
                  icon: const Icon(Icons.edit_outlined, size: 20),
                ),
              ],
            ),
            if (details.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 10, 8, 0),
                child: Text(
                  details.join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(height: Tokens.space4),
            OutlinedButton(
              onPressed: _saving ? null : _selectDate,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(Tokens.controlHeight),
                padding: const EdgeInsets.symmetric(
                  horizontal: Tokens.space4,
                  vertical: Tokens.space2,
                ),
              ),
              child: Row(
                children: [
                  const Icon(Icons.calendar_today_outlined, size: 18),
                  const SizedBox(width: Tokens.space2),
                  Expanded(
                    child: Text(
                      date == null
                          ? _t('Choose a date', 'तारीख चुनें')
                          : Fmt.dateFull(date),
                    ),
                  ),
                  const SizedBox(width: Tokens.space2),
                  const Icon(Icons.expand_more_rounded, size: 20),
                ],
              ),
            ),
            if (recorded != null) ...[
              const SizedBox(height: Tokens.space3),
              Semantics(
                liveRegion: true,
                child: Text(
                  recorded
                      ? _t('Already marked', 'पहले से दर्ज')
                      : _t('Present', 'उपस्थित'),
                  style: text.labelLarge?.copyWith(color: Tokens.positive),
                ),
              ),
            ] else if (date != null) ...[
              const SizedBox(height: Tokens.space2),
              FilledButton.icon(
                onPressed: _saving ? null : _mark,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(Tokens.controlHeight),
                ),
                icon: _saving
                    ? SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colors.onSurfaceVariant,
                        ),
                      )
                    : const Icon(Icons.check_rounded, size: 20),
                label: Text(
                  _saving
                      ? _t('Saving attendance…', 'उपस्थिति सहेज रहे हैं…')
                      : _t('Mark present', 'उपस्थिति दर्ज करें'),
                ),
              ),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(_error!, style: TextStyle(color: colors.error)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
