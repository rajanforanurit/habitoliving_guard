import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:habitoliving_shared/ui/tokens.dart';

class GateStyle {
  GateStyle._();

  static Color get background => Tokens.background;
  static Color get sand => Tokens.surfaceAlt;
  static Color get green => Tokens.palette == Palette.dark
      ? Tokens.positive
      : const Color(0xFF10664F);
  static Color get ink => Tokens.ink;
  static Color get muted => Tokens.inkMuted;
  static Color get line => Tokens.line;
  static Color get mint => Tokens.accentTint;
  static Color get pink => Tokens.dangerTint;
  static Color get red => Tokens.danger;

  /// The gate screens use type about 25% lighter than the default theme:
  /// 900→700, 800→600, 700/600→500, 500→400. Regular (400) and lighter stay,
  /// so body text keeps its readability.
  static FontWeight lighter(FontWeight? weight) {
    final value = weight?.value ?? 400;
    if (value >= 900) return FontWeight.w700;
    if (value >= 800) return FontWeight.w600;
    if (value >= 600) return FontWeight.w500;
    if (value >= 500) return FontWeight.w400;
    return weight ?? FontWeight.w400;
  }

  static TextTheme lighterText(TextTheme t) {
    TextStyle? l(TextStyle? s) =>
        s?.copyWith(fontWeight: lighter(s.fontWeight));
    return t.copyWith(
      displayLarge: l(t.displayLarge),
      displayMedium: l(t.displayMedium),
      displaySmall: l(t.displaySmall),
      headlineLarge: l(t.headlineLarge),
      headlineMedium: l(t.headlineMedium),
      headlineSmall: l(t.headlineSmall),
      titleLarge: l(t.titleLarge),
      titleMedium: l(t.titleMedium),
      titleSmall: l(t.titleSmall),
      bodyLarge: l(t.bodyLarge),
      bodyMedium: l(t.bodyMedium),
      bodySmall: l(t.bodySmall),
      labelLarge: l(t.labelLarge),
      labelMedium: l(t.labelMedium),
      labelSmall: l(t.labelSmall),
    );
  }
}

final gateIsHindi = ValueNotifier<bool>(false);

String gateText(bool hindi, String english, String hindiText) =>
    hindi ? hindiText : english;

class GateLanguageButton extends StatelessWidget {
  const GateLanguageButton({super.key, required this.notifier});
  final ValueNotifier<bool> notifier;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: () => notifier.value = !notifier.value,
    style: OutlinedButton.styleFrom(
      minimumSize: const Size(0, 44),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      backgroundColor: GateStyle.sand,
      foregroundColor: GateStyle.green,
      side: BorderSide(color: GateStyle.line),
      textStyle: const TextStyle(fontSize: 13.8, fontWeight: FontWeight.w600),
    ),
    child: const Text('हिंदी / EN'),
  );
}

class GatePage extends StatelessWidget {
  const GatePage({
    super.key,
    required this.body,
    this.footer,
    this.maxWidth = 540,
  });

  final Widget body;
  final Widget? footer;
  final double maxWidth;

  Widget centered(Widget child) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: child,
    ),
  );

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: Theme.of(context).brightness == Brightness.dark
        ? SystemUiOverlayStyle.light
        : SystemUiOverlayStyle.dark,
    child: Theme(
      data: () {
        final base = ThemeData(
          colorScheme: Theme.of(context).colorScheme,
          scaffoldBackgroundColor: Tokens.background,
          fontFamily: Tokens.fontFamily,
          useMaterial3: true,
          iconTheme: const IconThemeData(size: 22),
        );
        return base.copyWith(textTheme: GateStyle.lighterText(base.textTheme));
      }(),
      child: Scaffold(
        body: SafeArea(
          bottom: footer == null,
          child: Column(
            children: [
              Expanded(child: centered(body)),
              if (footer != null)
                SafeArea(top: false, child: centered(footer!)),
            ],
          ),
        ),
      ),
    ),
  );
}

class GateHeader extends StatelessWidget {
  const GateHeader({
    super.key,
    required this.title,
    required this.language,
    this.onBack,
    this.actions = const [],
  });

  final String title;
  final ValueNotifier<bool> language;
  final VoidCallback? onBack;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      IconButton(
        tooltip: gateText(language.value, 'Back', 'वापस'),
        onPressed: onBack ?? () => Navigator.maybePop(context),
        icon: Icon(Icons.arrow_back_rounded, color: GateStyle.green),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          title,
          style: TextStyle(
            color: GateStyle.green,
            fontSize: 24.8,
            height: 1.1,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      // The language toggle lives only on the gate home screen; inner screens
      // follow whatever the guard chose there.
      if (actions.isNotEmpty) ...[const SizedBox(width: 6), ...actions],
    ],
  );
}

class GateSection extends StatelessWidget {
  const GateSection(this.icon, this.title, {super.key, this.suffix});
  final IconData icon;
  final String title;
  final String? suffix;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      children: [
        Icon(icon, color: GateStyle.green, size: 23),
        const SizedBox(width: 10),
        Flexible(
          child: Text.rich(
            TextSpan(
              text: title,
              children: [
                if (suffix != null)
                  TextSpan(
                    text: '  ${suffix!}',
                    style: TextStyle(
                      color: GateStyle.muted,
                      fontSize: 12.9,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
              ],
            ),
            style: TextStyle(
              color: GateStyle.ink,
              fontSize: 16.6,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );
}

class GateButton extends StatelessWidget {
  const GateButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool busy;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: FilledButton(
      onPressed: busy ? null : onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: Tokens.accent,
        foregroundColor: Tokens.accentOn,
        disabledBackgroundColor: Tokens.accent,
        disabledForegroundColor: Tokens.accentOn.withValues(alpha: 0.75),
        minimumSize: const Size(0, 50),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (busy)
            SizedBox.square(
              dimension: 19,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Tokens.accentOn,
              ),
            )
          else if (icon != null)
            Icon(icon, size: 20.2),
          if (busy || icon != null) const SizedBox(width: 9),
          Flexible(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 16.6,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class GateTile extends StatelessWidget {
  const GateTile({
    super.key,
    required this.child,
    required this.onTap,
    this.color,
    this.radius = 16,
    this.selected,
    this.outlined = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final Color? color;
  final double radius;
  final bool? selected;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
      side: outlined
          ? BorderSide(color: GateStyle.green, width: 2)
          : BorderSide.none,
    );
    return Semantics(
      selected: selected,
      child: Material(
        color: color ?? GateStyle.sand,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(customBorder: shape, onTap: onTap, child: child),
      ),
    );
  }
}

class TowerFlatSelector extends StatefulWidget {
  const TowerFlatSelector({
    super.key,
    required this.flatsByTower,
    required this.onSelectionChanged,
    this.language,
  });

  final Map<String, List<String>> flatsByTower;
  final void Function(String? tower, String? flat) onSelectionChanged;
  final ValueNotifier<bool>? language;

  @override
  State<TowerFlatSelector> createState() => _TowerFlatSelectorState();
}

class _TowerFlatSelectorState extends State<TowerFlatSelector> {
  String? _tower;
  String? _flat;
  var _notification = 0;

  void _reconcile() {
    final towers = widget.flatsByTower;
    final tower = towers.length == 1
        ? towers.keys.single
        : towers.containsKey(_tower)
        ? _tower
        : null;
    if (tower != _tower || !(towers[tower]?.contains(_flat) ?? false)) {
      _flat = null;
    }
    _tower = tower;
  }

  void _notifyAfterBuild() {
    final notification = ++_notification;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && notification == _notification) {
        widget.onSelectionChanged(_tower, _flat);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _reconcile();
    if (_tower != null) _notifyAfterBuild();
  }

  @override
  void didUpdateWidget(covariant TowerFlatSelector oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = (_tower, _flat);
    _reconcile();
    if (previous != (_tower, _flat)) _notifyAfterBuild();
  }

  void _select(String? tower, String? flat) {
    _notification++;
    setState(() {
      _tower = tower;
      _flat = flat;
    });
    widget.onSelectionChanged(tower, flat);
  }

  Widget _grid(
    List<String> items,
    int columns,
    String Function(String) label,
    ValueChanged<String> onTap,
    Key key,
  ) {
    const height = 46.0;
    const gap = 7.0;
    final rows = math.min(4, (items.length / columns).ceil());
    return SizedBox(
      height: rows * height + (rows - 1) * gap,
      child: GridView.builder(
        key: key,
        primary: false,
        padding: EdgeInsets.zero,
        itemCount: items.length,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisExtent: height,
          mainAxisSpacing: gap,
          crossAxisSpacing: gap,
        ),
        itemBuilder: (context, index) => GateTile(
          radius: 11,
          onTap: () => onTap(items[index]),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                label(items[index]),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: GateStyle.ink,
                  fontSize: 13.8,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: widget.language ?? gateIsHindi,
    builder: (context, hindi, _) {
      final tower = _tower;
      final flats = widget.flatsByTower[tower] ?? const <String>[];
      String towerLabel(String value) => hindi && value.startsWith('Tower ')
          ? 'टावर ${value.substring(6)}'
          : value;

      if (widget.flatsByTower.isEmpty) {
        return Text(
          gateText(hindi, 'No towers available', 'कोई टावर उपलब्ध नहीं है'),
        );
      }
      if (tower == null) {
        return _grid(
          widget.flatsByTower.keys.toList(),
          3,
          towerLabel,
          (value) => _select(value, null),
          const ValueKey('towers'),
        );
      }
      if (_flat != null) {
        final flatLabel = gateText(hindi, 'Flat', 'फ़्लैट');
        return Container(
          padding: const EdgeInsets.only(left: 12, right: 4),
          decoration: BoxDecoration(
            color: GateStyle.mint,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${towerLabel(tower)}  •  $flatLabel $_flat',
                  style: TextStyle(
                    color: GateStyle.green,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(foregroundColor: GateStyle.green),
                onPressed: () => _select(tower, null),
                child: Text(gateText(hindi, 'Change', 'बदलें')),
              ),
            ],
          ),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InputChip(
            label: Text(towerLabel(tower)),
            backgroundColor: GateStyle.mint,
            labelStyle: TextStyle(
              color: GateStyle.green,
              fontWeight: FontWeight.w500,
            ),
            deleteIconColor: GateStyle.green,
            deleteButtonTooltipMessage: gateText(
              hindi,
              'Change tower',
              'टावर बदलें',
            ),
            side: BorderSide.none,
            shape: const StadiumBorder(),
            onDeleted: widget.flatsByTower.length > 1
                ? () => _select(null, null)
                : null,
          ),
          const SizedBox(height: 6),
          if (flats.isEmpty)
            Text(
              gateText(
                hindi,
                'No flats available',
                'कोई फ़्लैट उपलब्ध नहीं है',
              ),
            )
          else
            _grid(
              flats,
              4,
              (value) => value,
              (value) => _select(tower, value),
              ValueKey(tower),
            ),
        ],
      );
    },
  );
}

/// Picks one property (flat, villa or house) from a dropdown.
///
/// Societies can have hundreds of units, so instead of laying every unit out
/// as a tile this shows a single field. Tapping it opens a scrollable menu;
/// typing filters it, so "101" finds the flat without scrolling.
class PropertyDropdown extends StatefulWidget {
  const PropertyDropdown({
    super.key,
    required this.flatsByTower,
    required this.onSelectionChanged,
    this.language,
  });

  final Map<String, List<String>> flatsByTower;
  final void Function(String? tower, String? flat) onSelectionChanged;
  final ValueNotifier<bool>? language;

  @override
  State<PropertyDropdown> createState() => _PropertyDropdownState();
}

class _PropertyDropdownState extends State<PropertyDropdown> {
  final _text = TextEditingController();
  (String, String)? _selected;
  String? _selectedLabel;

  @override
  void initState() {
    super.initState();
    _text.addListener(_onTextChanged);
  }

  @override
  void didUpdateWidget(covariant PropertyDropdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    final selected = _selected;
    if (selected != null &&
        !(widget.flatsByTower[selected.$1]?.contains(selected.$2) ?? false)) {
      // The picked unit is gone from the layout. This runs during the parent's
      // build, so tell the parent after the frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _selected != selected) return;
        _clear();
        _text.clear();
      });
    }
  }

  @override
  void dispose() {
    _text.removeListener(_onTextChanged);
    _text.dispose();
    super.dispose();
  }

  /// Editing the text after a pick un-picks it, so the form never sends a
  /// property the field no longer shows.
  void _onTextChanged() {
    if (_selected != null && _text.text != _selectedLabel) _clear();
  }

  void _clear() {
    _selected = null;
    _selectedLabel = null;
    widget.onSelectionChanged(null, null);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: widget.language ?? gateIsHindi,
    builder: (context, hindi, _) {
      final towers = widget.flatsByTower;
      if (towers.values.every((flats) => flats.isEmpty)) {
        return Text(
          gateText(
            hindi,
            'No properties available',
            'कोई प्रॉपर्टी उपलब्ध नहीं है',
          ),
        );
      }
      String towerLabel(String value) => hindi && value.startsWith('Tower ')
          ? 'टावर ${value.substring(6)}'
          : value;
      // With one tower (or a villa/house society) the unit name says it all;
      // with several, the tower goes in front so the menu groups by tower.
      String entryLabel(String tower, String flat) =>
          towers.length == 1 ? flat : '${towerLabel(tower)} · $flat';

      final entryStyle = ButtonStyle(
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        ),
        minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
        textStyle: WidgetStatePropertyAll(
          TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w500,
            color: GateStyle.ink,
          ),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      );
      final entries = [
        for (final MapEntry(key: tower, value: flats) in towers.entries)
          for (final flat in flats)
            DropdownMenuEntry<(String, String)>(
              value: (tower, flat),
              label: entryLabel(tower, flat),
              style: entryStyle,
            ),
      ];

      return LayoutBuilder(
        builder: (context, constraints) {
          // A compact field about 40% of the screen wide; the open menu takes
          // the same width, so it no longer spans the screen edge to edge.
          final screen = MediaQuery.sizeOf(context).width;
          // Never narrower than 168 so labels like "Tower A · 101" fit.
          final width = math.min(
            constraints.maxWidth,
            math.max(168.0, screen * 0.4),
          );
          return Align(
            alignment: Alignment.centerLeft,
            child: DropdownMenu<(String, String)>(
              controller: _text,
              width: width,
              menuHeight: 280,
              enableFilter: true,
              enableSearch: true,
              requestFocusOnTap: true,
              hintText: gateText(hindi, 'Select', 'चुनें'),
              textStyle: TextStyle(
                color: GateStyle.ink,
                fontSize: 14.5,
                fontWeight: FontWeight.w500,
              ),
              inputDecorationTheme: InputDecorationTheme(
                isDense: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
              ),
              menuStyle: MenuStyle(
                elevation: const WidgetStatePropertyAll(4),
                padding: const WidgetStatePropertyAll(
                  EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                ),
                shape: WidgetStatePropertyAll(
                  RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
              dropdownMenuEntries: entries,
              onSelected: (value) {
                if (value == null) return;
                _selected = value;
                _selectedLabel = entryLabel(value.$1, value.$2);
                FocusScope.of(context).unfocus();
                widget.onSelectionChanged(value.$1, value.$2);
              },
            ),
          );
        },
      );
    },
  );
}

/// A centered gate status that can scroll if the available height is small.
class GateStatusMessage extends StatelessWidget {
  const GateStatusMessage({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: GateStyle.green, size: 49.7),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: GateStyle.ink,
              fontSize: 20.2,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: GateStyle.muted,
              fontSize: 13.8,
              height: 1.45,
            ),
          ),
          if (action != null) ...[const SizedBox(height: 22), action!],
        ],
      ),
    ),
  );
}
