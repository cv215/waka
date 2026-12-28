/// The floating bar of the four tabs at the bottom of [HomeShell].
library;

import 'package:flutter/material.dart';

import '../../../core/presentation/ouimoon_glass.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/waka_theme.dart';

/// The four tabs in one floating glass bar (founder, 4 December 2026: « liquid glass », close to Uber); the open tab
/// is marked by a filled background, and each tab is a 48-pixel touch target at least.
///
/// With a keyboard (a browser on a computer): Tab goes from Course to Compte in this order, Enter or Space opens the
/// tab reached, and that tab wears a ring of the text colour. A screen reader reads each one as a button with its
/// name, and says which one is open. The surface under the tabs is never reached (simulation of 5 December 2026).
class FloatingTabs extends StatefulWidget {
  const FloatingTabs({super.key, required this.selected, required this.onSelected, this.drive = false});
  final int selected;
  final ValueChanged<int> onSelected;
  /// The driver app: its first tab is « Conduire ».
  final bool drive;

  static List<(IconData, IconData, String)> get _tabs => [
    (Icons.local_taxi_outlined, Icons.local_taxi, tr('Course')),
    (Icons.route_outlined, Icons.route, tr('Voyages')),
    (Icons.receipt_long_outlined, Icons.receipt_long, tr('Activité')),
    (Icons.person_outline, Icons.person, tr('Compte')),
  ];
  static (IconData, IconData, String) get _driveTab => (Icons.directions_car_outlined, Icons.directions_car, tr('Conduire'));

  @override
  State<FloatingTabs> createState() => _FloatingTabsState();
}

class _FloatingTabsState extends State<FloatingTabs> {
  /// The tab holding the keyboard focus, if any.
  int? _focused;
  /// The ring shows only when the keyboard moves the focus, not after a touch (as Flutter's own buttons do).
  bool _keyboard = FocusManager.instance.highlightMode == FocusHighlightMode.traditional;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addHighlightModeListener(_mode);
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_mode);
    super.dispose();
  }

  void _mode(FocusHighlightMode mode) {
    final keyboard = mode == FocusHighlightMode.traditional;
    if (keyboard != _keyboard && mounted) setState(() => _keyboard = keyboard);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selected = widget.selected;
    return SafeArea(top: false, minimum: const EdgeInsets.only(bottom: 12), child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: ouimoonEdge),
      // In a browser the map would take the touches meant for the bar drawn over it: the glass keeps them, without
      // taking the keyboard focus.
      child: OuimoonGlass(
        radius: 32,
        padding: const EdgeInsets.all(6),
        // Large system text stays readable: the labels grow up to 1.4 times, the bar grows with them.
        child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.4, child: Material(type: MaterialType.transparency,
            // The four tabs in their order of reading, whatever the rest of the screen.
            child: FocusTraversalGroup(policy: WidgetOrderTraversalPolicy(),
            child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 52), child: IntrinsicHeight(child: Row(children: [
          for (final (i, (icon, on, label)) in [if (widget.drive) FloatingTabs._driveTab else FloatingTabs._tabs[0], ...FloatingTabs._tabs.skip(1)].indexed)
            Expanded(child: Semantics(
              container: true,
              selected: i == selected,
              button: true,
              label: label,
              // The InkWell gives the node its focus and its touch (for a screen reader too); the icon and the
              // word under it are not read a second time.
              child: InkWell(
                borderRadius: BorderRadius.circular(26),
                focusColor: Colors.transparent,
                onFocusChange: (focused) => setState(() => _focused = focused ? i : (_focused == i ? null : _focused)),
                onTap: () => widget.onSelected(i),
                child: ExcludeSemantics(child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  decoration: BoxDecoration(
                    color: i == selected ? scheme.onSurface.withValues(alpha: scheme.brightness == Brightness.dark ? 0.16 : 0.08) : Colors.transparent,
                    borderRadius: BorderRadius.circular(26),
                    border: Border.all(color: _keyboard && _focused == i ? scheme.onSurface : Colors.transparent, width: 2),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
                    Icon(i == selected ? on : icon, size: 22, color: i == selected ? scheme.onSurface : scheme.onSurfaceVariant),
                    const SizedBox(height: 2),
                    Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600,
                        color: i == selected ? scheme.onSurface : scheme.onSurfaceVariant)),
                  ]),
                )),
              ),
            )),
        ])))))),
      ),
    ));
  }
}
