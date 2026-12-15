import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/ouimoon_glass.dart';
import '../../../core/presentation/waka_theme.dart';

/// Beyond this the sizes meant for the road (already large) would cover the road itself.
const drivingTextScale = 1.6;

/// « 180 m », « 1,2 km »: for the eye, rounded as it is read while driving.
String shortDistance(double metres) {
  if (metres < 1000) {
    final step = metres < 100 ? 10 : 50;
    final rounded = (metres / step).round() * step;
    if (rounded < 1000) return '${rounded < 10 ? 10 : rounded} m';
  }
  final km = (metres / 1000).toStringAsFixed(1);
  return '${appLanguage.value == AppLanguage.en ? km : km.replaceAll('.', ',')} km';
}

/// One line above the figures that the driver must not miss with the panel put away: a payment he waits for, a ride the
/// client has cancelled, a message. A touch opens what it speaks of.
class DrivingNotice {
  const DrivingNotice(this.icon, this.text, this.onTap, {this.until, this.alert = false});
  final IconData icon;
  final String text;
  final VoidCallback onTap;
  /// The time left is added, second by second.
  final DateTime? until;
  final bool alert;
}

/// The low bar of the driver's navigation view (founder, 15 December 2026): the next stop, the minutes, the road left and
/// the time of arrival, then the action of the moment. Touched or dragged up, it opens the whole panel.
class DrivingBar extends StatelessWidget {
  const DrivingBar({super.key, required this.stop, required this.pickup, this.metres, this.time, this.waiting, required this.notices,
      required this.actions, required this.onOpen, required this.onStop, required this.busy});
  /// « Awa », « Arrivée »; null when there is nowhere to go.
  final String? stop;
  final bool pickup;
  /// The road and the time left, as worked out on the phone; null when unknown.
  final double? metres;
  final Duration? time;
  /// At the stop: said instead of the figures.
  final String? waiting;
  final List<DrivingNotice> notices;
  final List<Widget> actions;
  final VoidCallback onOpen, onStop;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final time = this.time, metres = this.metres;
    final figures = theme.textTheme.headlineSmall?.copyWith(fontSize: 27, fontWeight: FontWeight.w800, height: 1.15,
        fontFeatures: const [FontFeature.tabularFigures()]);
    final quiet = theme.textTheme.titleMedium?.copyWith(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600, height: 1.2,
        fontFeatures: const [FontFeature.tabularFigures()]);
    return GestureDetector(
      onVerticalDragEnd: (drag) { if ((drag.primaryVelocity ?? 0) < -100) onOpen(); },
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // The line under the thumb that says it opens; it runs while the server answers, without moving anything.
        SizedBox(height: 10, child: Center(child: busy ? const LinearProgressIndicator(minHeight: 3)
            : Container(width: 36, height: 4, decoration: BoxDecoration(color: scheme.outlineVariant, borderRadius: BorderRadius.circular(2))))),
        for (final notice in notices) _NoticeLine(notice),
        Padding(padding: const EdgeInsets.fromLTRB(8, 0, 8, 6), child: Row(children: [
          IconButton(tooltip: tr('Arrêter le suivi'), onPressed: onStop, constraints: const BoxConstraints(minWidth: 52, minHeight: 52),
              style: IconButton.styleFrom(backgroundColor: scheme.surfaceContainerHigh, foregroundColor: scheme.onSurface),
              icon: const Icon(Icons.close_rounded, size: 26)),
          const SizedBox(width: 4),
          Expanded(child: InkWell(
            borderRadius: BorderRadius.circular(OuimoonRadius.small),
            excludeFromSemantics: true, // the button beside it says the same, with its name
            onTap: onOpen,
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), child: MergeSemantics(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              if (stop != null) Row(children: [
                Icon(pickup ? Icons.person_pin_circle_rounded : Icons.flag_rounded, size: 18, color: scheme.onSurfaceVariant),
                const SizedBox(width: 4),
                Flexible(child: Text(stop!, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, height: 1.2))),
              ]),
              if (waiting != null)
                Text(waiting!, style: theme.textTheme.titleLarge?.copyWith(height: 1.2))
              else if (time != null && metres != null)
                Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text(drivingMinutes(time), style: figures),
                  Text('${shortDistance(metres)} · ${clockTime(DateTime.now().add(time))}', style: quiet),
                ])
              else
                Text(tr('Suivi en cours'), style: theme.textTheme.titleLarge),
            ]))),
          )),
          const SizedBox(width: 4),
          IconButton(tooltip: tr('Ouvrir le panneau de conduite'), onPressed: onOpen,
              constraints: const BoxConstraints(minWidth: 52, minHeight: 52), icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 30)),
        ])),
        if (actions.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 10), child: Row(children: [
          Expanded(child: actions.first),
          for (final action in actions.skip(1)) ...[const SizedBox(width: 8), action],
        ])),
      ]),
    );
  }
}

class _NoticeLine extends StatefulWidget {
  const _NoticeLine(this.notice);
  final DrivingNotice notice;
  @override
  State<_NoticeLine> createState() => _NoticeLineState();
}

class _NoticeLineState extends State<_NoticeLine> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) { if (mounted && widget.notice.until != null) setState(() {}); });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme, notice = widget.notice, until = notice.until;
    final left = until?.difference(DateTime.now()).inSeconds.clamp(0, 3600);
    final ink = notice.alert ? scheme.error : scheme.onSurface;
    return Semantics(button: true, child: InkWell(onTap: notice.onTap, child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6), child: Row(children: [
        Icon(notice.icon, size: 20, color: ink),
        const SizedBox(width: 10),
        Expanded(child: Text(left == null ? notice.text : '${notice.text} · ${left ~/ 60}:${(left % 60).toString().padLeft(2, '0')}',
            maxLines: 2, overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: ink, fontWeight: FontWeight.w600, height: 1.25,
                fontFeatures: const [FontFeature.tabularFigures()]))),
      ])),
    )));
  }
}

/// « Recentrer », while the driver looks around on his map.
class RecentreButton extends StatelessWidget {
  const RecentreButton({super.key, required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => OuimoonGlass(radius: 26, child: Material(type: MaterialType.transparency, child: TextButton.icon(
      onPressed: onPressed,
      style: TextButton.styleFrom(minimumSize: const Size(52, 52), padding: const EdgeInsets.symmetric(horizontal: 16),
          shape: const StadiumBorder(), foregroundColor: Theme.of(context).colorScheme.onSurface),
      icon: const Icon(Icons.navigation_rounded, size: 20),
      label: Text(tr('Recentrer'), maxLines: 1, overflow: TextOverflow.ellipsis))));
}

/// « 3 min », « 1 h 05 »: never 0.
String drivingMinutes(Duration time) {
  final minutes = (time.inSeconds / 60).ceil().clamp(1, 24 * 60);
  return minutes < 60 ? '$minutes min' : '${minutes ~/ 60} h ${(minutes % 60).toString().padLeft(2, '0')}';
}

/// « 14:32 », the same in both languages.
String clockTime(DateTime at) => '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';

/// Tells the size its child really takes, after each layout that changes it.
class SizeReporter extends SingleChildRenderObjectWidget {
  const SizeReporter({super.key, required this.onSize, required super.child});
  final ValueChanged<Size> onSize;

  @override
  RenderObject createRenderObject(BuildContext context) => _SizeReporterBox(onSize);

  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) =>
      (renderObject as _SizeReporterBox).onSize = onSize;
}

class _SizeReporterBox extends RenderProxyBox {
  _SizeReporterBox(this.onSize);
  ValueChanged<Size> onSize;
  Size? _told;

  @override
  void performLayout() {
    super.performLayout();
    if (size == _told) return;
    final now = _told = size;
    WidgetsBinding.instance.addPostFrameCallback((_) { if (attached) onSize(now); });
  }
}
