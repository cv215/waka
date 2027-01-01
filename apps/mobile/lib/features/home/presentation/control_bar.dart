import 'package:flutter/material.dart';

import '../../../core/app_variant.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/ouimoon_glass.dart';
import '../application/app_controls.dart';

/// What the founder told everybody from the administration: a service on hold, and his message. No room at all the rest of
/// the time. A message is closed once; a pause stays said while it lasts.
class ControlBar extends StatelessWidget {
  const ControlBar({super.key, this.padding = EdgeInsets.zero});
  final EdgeInsets padding;

  /// The services this app uses, on hold now. No VIP line when every city ride is on hold already.
  static String? _pause(Set<AppService> paused) {
    final names = [
      if (paused.contains(AppService.rides)) tr('courses en ville'),
      if (paused.contains(AppService.vip) && !paused.contains(AppService.rides) && appVariant.rides) 'VIP',
      if (paused.contains(AppService.voyages)) tr('voyages'),
      if (paused.contains(AppService.topUps)) tr('recharges'),
      if (paused.contains(AppService.withdrawals)) tr('retraits'),
    ];
    if (names.isEmpty) return null;
    if (names.length == 1 && paused.contains(AppService.rides)) return tr('Les courses en ville sont en pause pour le moment.');
    return tr('En pause pour le moment : {services}.', {'services': names.join(', ')});
  }

  /// Something is said now: an invitation waits, so that the two never pile up over the page.
  static bool get speaking => _pause(appControls.view.paused) != null || appControls.notice != null;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: appControls, builder: (context, _) {
    final pause = _pause(appControls.view.paused), notice = appControls.notice;
    if (pause == null && notice == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final style = TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w600, color: scheme.onSurface);
    Widget line(IconData icon, String text, {VoidCallback? onClose}) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.only(top: 13), child: Icon(icon, size: 20, color: scheme.onSurface)),
      const SizedBox(width: 12),
      Expanded(child: Padding(padding: const EdgeInsets.symmetric(vertical: 14), child: Semantics(liveRegion: true, child: Text(text, style: style)))),
      if (onClose != null) IconButton(tooltip: tr('Fermer'), onPressed: onClose, icon: const Icon(Icons.close, size: 20)) else const SizedBox(width: 12),
    ]);
    return Padding(padding: padding, child: Center(heightFactor: 1, child: ConstrainedBox(
      // A long message scrolls in its own place: the map and « Où vas-tu ? » stay within reach.
      constraints: BoxConstraints(maxWidth: 608, maxHeight: MediaQuery.sizeOf(context).height * 0.3),
      child: OuimoonGlass(radius: 22, child: ColoredBox(color: scheme.surfaceContainerHigh, child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.4,
        child: Material(type: MaterialType.transparency, child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 2, 4, 2),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (pause != null) line(Icons.pause_circle_outline, pause),
            if (notice != null) line(notice.important ? Icons.priority_high : Icons.campaign_outlined, notice.text,
                onClose: () => appControls.close(notice)),
          ]))),
      ))),
    )));
  });
}
