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

/// The next stop or, on a named road of the Ouimoon map, the approaching turn.
class DrivingGuidance extends StatelessWidget {
  const DrivingGuidance({super.key, required this.pickup, required this.metres, required this.instruction,
      required this.muted, required this.onToggleSound, this.compact = false, this.turnRight});

  final bool pickup, muted, compact;
  final bool? turnRight;
  final double metres;
  final String instruction;
  final VoidCallback onToggleSound;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    return MediaQuery.withClampedTextScaling(maxScaleFactor: 1.4, child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: OuimoonGlass(radius: 22, padding: EdgeInsets.all(compact ? 10 : 15),
        child: Material(type: MaterialType.transparency, child: Column(
          mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: compact ? 48 : 56, height: compact ? 48 : 56,
              decoration: BoxDecoration(color: scheme.onSurface, borderRadius: BorderRadius.circular(16)),
              child: Icon(turnRight == null ? (pickup ? Icons.person_pin_circle_outlined : Icons.flag_outlined)
                  : (turnRight! ? Icons.turn_right_rounded : Icons.turn_left_rounded), size: 32, color: scheme.surface),
            ),
            const SizedBox(width: 11),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text((turnRight != null ? tr('Prochain virage') : pickup ? tr('Point de rendez-vous') : tr('Destination')).toUpperCase(),
                  maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(fontSize: 13, letterSpacing: 0.4,
                      color: scheme.onSurface, fontWeight: FontWeight.w800, height: 1.2)),
              const SizedBox(height: 3),
              FittedBox(fit: BoxFit.scaleDown, child: Text(shortDistance(metres).replaceAll(' ', '\u00a0'),
                  style: theme.textTheme.headlineSmall?.copyWith(fontSize: 27, fontWeight: FontWeight.w800, height: 1.1))),
            ])),
            IconButton(
              tooltip: muted ? tr('Activer les annonces de trajet') : tr('Couper les annonces de trajet'),
              onPressed: onToggleSound,
              style: IconButton.styleFrom(backgroundColor: scheme.surfaceContainerHigh, foregroundColor: scheme.onSurface),
              icon: Icon(muted ? Icons.volume_off_outlined : Icons.volume_up_outlined, size: 22),
            ),
          ]),
          const SizedBox(height: 9),
          Text(instruction, maxLines: compact && MediaQuery.orientationOf(context) == Orientation.landscape ? 1 : 2, overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(fontSize: compact ? 16 : 18, fontWeight: FontWeight.w700, height: 1.25)),
        ])),
      ),
    ));
  }
}

/// The low bar of the driver's navigation view (founder, 15 December 2026): the next stop, the minutes, the road left and
/// the time of arrival, then the action of the moment. Touched or dragged up, it opens the whole panel.
class DrivingBar extends StatelessWidget {
  const DrivingBar({super.key, required this.stop, required this.pickup, this.metres, this.time, this.waiting, required this.notices,
      required this.actions, required this.onOpen, required this.onStop, required this.busy, this.progress, this.floating = false, this.estimated = false});
  /// « Awa », « Arrivée »; null when there is nowhere to go.
  final String? stop;
  final bool pickup;
  /// The road and the time left, as worked out on the phone; null when unknown.
  final double? metres;
  final Duration? time;
  /// No road known: figures worked out from the straight line, said « environ ».
  final bool estimated;
  /// At the stop: said instead of the figures.
  final String? waiting;
  final List<DrivingNotice> notices;
  final List<Widget> actions;
  final VoidCallback onOpen, onStop;
  final bool busy;
  final bool floating;
  /// Only when the car has been located on the route to this stop.
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final time = this.time, metres = this.metres;
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 18;
    final figures = theme.textTheme.headlineSmall?.copyWith(fontSize: 25, fontWeight: FontWeight.w800, height: 1.15,
        fontFeatures: const [FontFeature.tabularFigures()]);
    final quiet = theme.textTheme.titleMedium?.copyWith(fontSize: 14, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w600, height: 1.2,
        fontFeatures: const [FontFeature.tabularFigures()]);
    final bar = GestureDetector(
      onVerticalDragEnd: (drag) { if ((drag.primaryVelocity ?? 0) < -100) onOpen(); },
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // The line under the thumb that says it opens; it runs while the server answers, without moving anything.
        SizedBox(height: 8, child: Center(child: busy ? const LinearProgressIndicator(minHeight: 3)
            : Container(width: 36, height: 4, decoration: BoxDecoration(color: scheme.outlineVariant, borderRadius: BorderRadius.circular(2))))),
        for (final notice in notices) _NoticeLine(notice),
        Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 6), child: Row(children: [
          Expanded(child: Tooltip(message: tr('Ouvrir le panneau de conduite'), child: InkWell(
            borderRadius: BorderRadius.circular(OuimoonRadius.small), onTap: onOpen,
            child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              if (waiting != null)
                Text(waiting!, style: theme.textTheme.titleLarge?.copyWith(height: 1.2))
              else if (time != null && metres != null)
                Wrap(spacing: 7, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text('${estimated ? '≈\u00a0' : ''}${drivingMinutes(time)}', style: figures,
                      semanticsLabel: estimated ? tr('Environ {temps}', {'temps': drivingMinutes(time)}) : null),
                  Text(shortDistance(metres), style: quiet?.copyWith(color: scheme.onSurface, fontWeight: FontWeight.w800)),
                  // Its own sign: alone on the second line of a narrow phone, it still says what it is.
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.schedule_rounded, size: 15, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 4),
                    Text(clockTime(DateTime.now().add(time)), style: quiet),
                  ]),
                ])
              else
                Text(tr('Guidage en cours'), style: theme.textTheme.titleLarge),
              Row(children: [
                if (stop != null) ...[
                  Icon(pickup ? Icons.person_pin_circle_outlined : Icons.flag_outlined, size: 17, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 5),
                  Flexible(child: Text(stop!, maxLines: 1, overflow: TextOverflow.ellipsis, style: quiet)),
                ],
                Icon(Icons.keyboard_arrow_up_rounded, size: 21, color: scheme.onSurfaceVariant),
              ]),
            ])),
          ))),
          const SizedBox(width: 6),
          Tooltip(message: tr('Arrêter le guidage'), child: FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48), padding: const EdgeInsets.symmetric(horizontal: 10),
                // Never as strong as the action of the moment just below.
                backgroundColor: scheme.surfaceContainerHigh, foregroundColor: scheme.onSurface,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
            onPressed: onStop, child: largeText ? const Icon(Icons.close_rounded) :
                // It stops the guidance, never the ride: said in full.
                SizedBox(width: 72, child: FittedBox(fit: BoxFit.scaleDown, child: Text(tr('Arrêter le guidage').replaceFirst(' ', '\n'),
                    textAlign: TextAlign.center, style: const TextStyle(fontSize: 13, height: 1.2, fontWeight: FontWeight.w700)))))),
        ])),
        if (progress != null && waiting == null)
          Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 8), child: LinearProgressIndicator(
            key: const Key('progression-conduite'), value: progress, minHeight: 5,
            borderRadius: BorderRadius.circular(3), color: scheme.onSurface, backgroundColor: scheme.outlineVariant,
          )),
        if (actions.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 8), child: Row(children: [
          Expanded(child: actions.first),
          for (final action in actions.skip(1)) ...[const SizedBox(width: 8), action],
        ])),
      ]),
    );
    if (!floating) return bar;
    return Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 12), child: Material(
      color: scheme.surface, surfaceTintColor: Colors.transparent, elevation: 5,
      borderRadius: BorderRadius.circular(22), clipBehavior: Clip.antiAlias, child: bar,
    ));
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
    final style = Theme.of(context).textTheme.bodyLarge?.copyWith(color: ink, fontWeight: FontWeight.w600, height: 1.25,
        fontFeatures: const [FontFeature.tabularFigures()]);
    return Semantics(button: true, child: InkWell(onTap: notice.onTap, child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6), child: Row(children: [
        Icon(notice.icon, size: 20, color: ink),
        const SizedBox(width: 10),
        Expanded(child: Text(notice.text, maxLines: 2, overflow: TextOverflow.ellipsis, style: style)),
        if (left != null) Padding(padding: const EdgeInsetsDirectional.only(start: 10),
            child: Text('${left ~/ 60}:${(left % 60).toString().padLeft(2, '0')}', style: style)),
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
