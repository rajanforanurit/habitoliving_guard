import 'package:material_ui/material_ui.dart';
import 'package:habitoliving_shared/services/api/guard_api.dart';
import 'package:habitoliving_shared/services/format.dart';
import 'package:habitoliving_shared/services/phone.dart';
import 'package:habitoliving_shared/ui/widgets/authed_image.dart';

import 'tower_flat_selector.dart';

/// Looks up a phone number typed at the gate and remembers the answer.
///
/// The registration forms call [check] on every change of the phone field; a
/// lookup runs only once the number is a complete, valid 10-digit mobile and
/// differs from the last one checked. A late answer for an older number is
/// dropped, so a quick correction never fills the form with someone else's
/// details.
enum LookupState { idle, checking, returning, isNew, failed }

class PhoneLookup extends ChangeNotifier {
  PhoneLookup(this._lookup);

  final Future<ReturningPerson> Function(String mobile)? _lookup;

  LookupState state = LookupState.idle;
  ReturningPerson? person;
  String? _checked;
  int _token = 0;

  bool get enabled => _lookup != null;

  /// Starts a lookup for [raw] when it is a new, valid number.
  Future<void> check(String raw) async {
    final lookup = _lookup;
    final number = raw.trim();
    if (lookup == null) return;
    if (!IndianMobile.isValid(number)) {
      if (_checked != null || state != LookupState.idle) {
        _checked = null;
        person = null;
        state = LookupState.idle;
        _token++;
        notifyListeners();
      }
      return;
    }
    if (number == _checked) return;
    _checked = number;
    final token = ++_token;
    state = LookupState.checking;
    person = null;
    notifyListeners();
    try {
      final result = await lookup(number);
      if (token != _token) return;
      person = result.found ? result : null;
      state = result.found ? LookupState.returning : LookupState.isNew;
      notifyListeners();
    } catch (_) {
      if (token != _token) return;
      state = LookupState.failed;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _token++;
    super.dispose();
  }
}

/// Matches a saved destination against the current society layout.
/// A stable ID also works when a Super Admin renamed the unit.
(String, String)? findGateProperty({
  required String? flatId,
  required String? flatLabel,
  required Map<String, String> flatIds,
  required Map<String, List<String>> flatsByTower,
}) {
  final useId = flatId != null && flatIds.isNotEmpty;
  (String, String)? match;
  for (final tower in flatsByTower.entries) {
    for (final label in tower.value) {
      if (useId ? flatIds[label] != flatId : label != flatLabel) continue;
      if (match != null) return null;
      match = (tower.key, label);
    }
  }
  return match;
}

/// One line under the phone field: checking, returning (with the last visit)
/// or new.
class LookupStatusLine extends StatelessWidget {
  const LookupStatusLine({
    super.key,
    required this.lookup,
    required this.hindi,
    required this.returningText,
    required this.newText,
  });

  final PhoneLookup lookup;
  final bool hindi;

  /// e.g. "Returning visitor" / "लौटकर आए आगंतुक".
  final String returningText;
  final String newText;

  @override
  Widget build(BuildContext context) {
    final (IconData? icon, String? text, Color color) = switch (lookup.state) {
      LookupState.idle => (null, null, GateStyle.muted),
      LookupState.checking => (
        null,
        gateText(hindi, 'Checking this number…', 'नंबर जाँच रहे हैं…'),
        GateStyle.muted,
      ),
      LookupState.returning => (
        Icons.history_rounded,
        [
          returningText,
          if (lookup.person?.lastVisitAt != null)
            gateText(
              hindi,
              'last seen ${Fmt.date(lookup.person!.lastVisitAt)}',
              'पिछली बार ${Fmt.date(lookup.person!.lastVisitAt)}',
            ),
          gateText(
            hindi,
            'details filled in — please check',
            'जानकारी भर दी गई — कृपया जाँचें',
          ),
        ].join(' · '),
        GateStyle.green,
      ),
      LookupState.isNew => (
        Icons.person_add_alt_1_outlined,
        newText,
        GateStyle.muted,
      ),
      LookupState.failed => (
        Icons.cloud_off_rounded,
        gateText(
          hindi,
          'Could not check this number. Fill in the details.',
          'नंबर जाँचा नहीं जा सका। जानकारी भरें।',
        ),
        GateStyle.muted,
      ),
    };
    if (text == null) return const SizedBox.shrink();
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (lookup.state == LookupState.checking)
              Padding(
                padding: const EdgeInsets.only(top: 2, right: 6),
                child: SizedBox.square(
                  dimension: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    color: GateStyle.green,
                  ),
                ),
              )
            else if (icon != null)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Icon(icon, size: 16, color: color),
              ),
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  color: color,
                  fontSize: 12.6,
                  height: 1.3,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A saved photo from an earlier visit, fetched with the guard's session.
class SavedPhoto extends StatelessWidget {
  const SavedPhoto({
    super.key,
    required this.fileId,
    required this.height,
    this.width = double.infinity,
    this.borderRadius,
  });

  final String fileId;
  final double height;
  final double width;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) => AuthedImage(
    fileId: fileId,
    width: width,
    height: height,
    fit: BoxFit.cover,
    borderRadius: borderRadius,
    fallback: SizedBox(
      width: width,
      height: height,
      child: Center(
        child: Icon(Icons.account_box_rounded, color: GateStyle.green),
      ),
    ),
  );
}

/// Keeps track of the values a lookup put into the form, so a later lookup
/// (the guard corrected the number) replaces them but never overwrites
/// something the guard typed.
class AutoFill {
  final Map<TextEditingController, String> _filled = {};

  /// Sets [controller] to [value] unless the guard has typed something of
  /// their own there. A null [value] clears an earlier auto-filled value.
  void put(TextEditingController controller, String? value) {
    final current = controller.text.trim();
    final previous = _filled[controller];
    final untouched = current.isEmpty || current == previous;
    if (!untouched) return;
    final next = value?.trim() ?? '';
    controller.text = next;
    controller.selection = TextSelection.collapsed(offset: next.length);
    if (next.isEmpty) {
      _filled.remove(controller);
    } else {
      _filled[controller] = next;
    }
  }

  /// Whether [controller] still holds what a lookup put there.
  bool isAutoFilled(TextEditingController controller) {
    final filled = _filled[controller];
    return filled != null && controller.text.trim() == filled;
  }
}
