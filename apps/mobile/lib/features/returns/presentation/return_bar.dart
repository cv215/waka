import 'package:flutter/material.dart';

import '../../../core/app_variant.dart';
import '../../../core/presentation/ouimoon_glass.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/return_models.dart';
import '../../rides/presentation/after_ride_bar.dart' show lostItemIcon;
import '../application/object_returns.dart';
import 'return_page.dart';
import 'return_words.dart';

/// Each app speaks to its own side only.
bool returnHere(ReturnView r) => r.isClient ? appVariant.rides : appVariant.drives;

/// The one the bar speaks of, if any: what waits for this person first, then the one under way.
ReturnView? returnToSay(Iterable<ReturnView> here, {bool listed = false}) =>
    here.where(returnWaitsForMe).firstOrNull ?? (listed ? null : here.where((r) => r.goingOn).firstOrNull);

/// A return under way, said above the tabs whatever the tab: the notification that woke the phone leads here. No room at all
/// the rest of the time. [driving]: the driver's own screen is shown, which already carries his card. [listed]: « Activité » is
/// shown, and its first card says the same thing: the bar stays only for what waits for the person. [drives]: a driver's phone,
/// where a client may ask for what he forgot at any time.
class ReturnBar extends StatefulWidget {
  const ReturnBar({super.key, required this.login, this.driving = false, this.listed = false, this.drives = false, this.padding = EdgeInsets.zero});
  final LoginFlow login;
  final bool driving, listed, drives;
  final EdgeInsets padding;
  @override
  State<ReturnBar> createState() => _ReturnBarState();
}

class _ReturnBarState extends State<ReturnBar> with WidgetsBindingObserver {
  late final _returns = ObjectReturns.of(widget.login);

  @override
  void initState() {
    super.initState();
    _returns.addListener(_changed);
    _returns.read();
    if (widget.drives) _returns.drives();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(ReturnBar old) {
    super.didUpdateWidget(old);
    if (widget.drives && !old.drives) _returns.drives();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _returns.heard();
  }

  void _changed() { if (mounted) setState(() {}); }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _returns.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final here = _returns.all.where((r) => returnHere(r) && !(widget.driving && !r.isClient));
    final r = returnToSay(here, listed: widget.listed);
    if (r == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme, mine = returnWaitsForMe(r);
    final ground = mine ? scheme.inverseSurface : scheme.surfaceContainerHigh, ink = mine ? scheme.onInverseSurface : scheme.onSurface;
    return Padding(padding: widget.padding, child: Center(heightFactor: 1, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 608), child: OuimoonGlass(
      radius: 22,
      child: ColoredBox(color: ground, child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.4, child: Material(type: MaterialType.transparency,
          child: InkWell(key: const Key('retour-objet'), onTap: () => openReturn(context, widget.login, r), child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 12, 10), child: Row(children: [
            Icon(lostItemIcon, color: ink, size: 22),
            const SizedBox(width: 12),
            Expanded(child: Semantics(liveRegion: true, child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(returnTitle(r), style: TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w700, color: ink)),
              Text(returnNext(r), style: TextStyle(fontSize: 13, height: 1.3, color: ink)),
            ]))),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right, color: ink, size: 22),
          ])))))),
    ))));
  }
}

/// The same return in a list: Activité, and the page of its trip.
class ReturnCard extends StatelessWidget {
  const ReturnCard({super.key, required this.login, required this.view});
  final LoginFlow login;
  final ReturnView view;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme, mine = returnWaitsForMe(view);
    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OuimoonRadius.medium),
          side: BorderSide(color: mine ? scheme.primary : scheme.outlineVariant, width: mine ? 2 : 1)),
      child: ListTile(
        key: ValueKey('retour-${view.returnId}'),
        leading: const Icon(lostItemIcon),
        title: Text(returnTitle(view)),
        subtitle: Text(returnNext(view)),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => openReturn(context, login, view),
      ),
    );
  }
}
