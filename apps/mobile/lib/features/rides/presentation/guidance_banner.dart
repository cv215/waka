import 'package:flutter/material.dart';

import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/waka_theme.dart';
import '../data/guidance.dart';
import 'driving_bar.dart' show drivingTextScale;

/// The next turn, at the top of the map while driving: the arrow and the distance read in one glance from the dashboard,
/// the sentence under them, and the voice switched off with one touch. No street name: the server gives none.
class GuidanceBanner extends StatelessWidget {
  const GuidanceBanner({super.key, required this.turn, required this.offRoad, required this.voiceOn, required this.onVoice});
  /// Null when no turn is left, or when the car is off the drawn road ([offRoad]).
  final GuidanceTurn? turn;
  final bool offRoad, voiceOn;
  final VoidCallback onVoice;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final turn = this.turn;
    final ink = scheme.onInverseSurface;
    final title = turn != null ? manoeuvreTitle(turn.step)
        : offRoad ? tr('Tu es hors du trajet tracé') : tr('Continue tout droit');
    return MediaQuery.withClampedTextScaling(maxScaleFactor: drivingTextScale, child: Material(
      color: scheme.inverseSurface,
      elevation: 6,
      borderRadius: BorderRadius.circular(OuimoonRadius.large),
      child: Padding(padding: const EdgeInsets.fromLTRB(12, 10, 4, 12), child: Row(children: [
        ExcludeSemantics(child: Icon(turn != null ? manoeuvreIcon(turn.step.manoeuvre) : offRoad ? Icons.alt_route : Icons.straight,
            color: ink, size: 54)),
        const SizedBox(width: 12),
        Expanded(child: Semantics(container: true, child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          if (turn != null)
            Text(shortDistance(turn.metres), style: theme.textTheme.headlineLarge?.copyWith(color: ink, fontSize: 34, fontWeight: FontWeight.w800, height: 1.05,
                fontFeatures: const [FontFeature.tabularFigures()])),
          Text(title, maxLines: 3, overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleLarge?.copyWith(color: ink, fontSize: 20, fontWeight: FontWeight.w700, height: 1.2)),
          if (turn?.then != null)
            Text(tr('Puis {action}', {'action': manoeuvreText(turn!.then!)}), maxLines: 2, overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyLarge?.copyWith(color: ink, fontWeight: FontWeight.w500, height: 1.25)),
        ]))),
        IconButton(tooltip: voiceOn ? tr('Couper la voix du guidage') : tr('Remettre la voix du guidage'), onPressed: onVoice,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            icon: Icon(voiceOn ? Icons.volume_up_rounded : Icons.volume_off_rounded, color: ink, size: 26)),
      ])),
    ));
  }
}

IconData manoeuvreIcon(String manoeuvre) => switch (manoeuvre) {
  'left' => Icons.turn_left_rounded,
  'right' => Icons.turn_right_rounded,
  'slight_left' => Icons.turn_slight_left_rounded,
  'slight_right' => Icons.turn_slight_right_rounded,
  'sharp_left' => Icons.turn_sharp_left_rounded,
  'sharp_right' => Icons.turn_sharp_right_rounded,
  'uturn' => Icons.u_turn_left_rounded,
  _ => Icons.roundabout_right_rounded,
};

/// « 180 m », « 1,2 km »: for the eye, where the voice says « 200 mètres ».
String shortDistance(double metres) {
  if (metres < 1000) {
    final step = metres < 100 ? 10 : 50;
    final rounded = (metres / step).round() * step;
    if (rounded < 1000) return '${rounded < 10 ? 10 : rounded} m';
  }
  final km = (metres / 1000).toStringAsFixed(1);
  return '${appLanguage.value == AppLanguage.en ? km : km.replaceAll('.', ',')} km';
}
