import 'dart:math' as math;

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';

import '../../../core/presentation/language_choice.dart';
import '../../identity/data/ride_models.dart';
import 'road_signs.dart';

/// Founder, 10 December 2026: drivers report the road like on Waze (traffic jam, accident, road check, speed camera)
/// with one button that never hides the way; a sign with « ? » says « attention » (one driver reported it), without it
/// the report is confirmed by at least two drivers and alerts the drivers around. Drivers only; nobody sees who reported.
/// 28 December 2026: each kind has its own sign and colour (see [RoadSign]).
String roadKindLabel(String kind) => switch (kind) {
  'traffic' => tr('Embouteillage'),
  'accident' => tr('Accident'),
  // « Contrôle routier »: police or gendarmerie, said neutrally (founder: no trouble with the police).
  'check' => tr('Contrôle routier'),
  'camera' => tr('Radar'),
  _ => tr('Signalement'),
};

/// The reports the map draws, passed down to it without changing every map's signature; [onTap] opens one.
class RoadMarks extends InheritedWidget {
  const RoadMarks({super.key, required this.reports, required this.onTap, required super.child});
  final List<RoadReportView> reports;
  final ValueChanged<RoadReportView> onTap;

  static RoadMarks? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<RoadMarks>();

  @override
  bool updateShouldNotify(RoadMarks old) => old.reports != reports;
}

/// The clients near the driver who leave his way (he may take them): drawn apart from those who wait for his answer.
class OffWayClients extends InheritedWidget {
  const OffWayClients({super.key, required this.places, required super.child});
  final Set<RidePoint> places;

  static Set<RidePoint> of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<OffWayClients>()?.places ?? const {};

  @override
  bool updateShouldNotify(OffWayClients old) => !setEquals(old.places, places);
}

/// Distance in metres between two points (flat approximation, enough under a few kilometres).
double metresBetween(RidePoint a, RidePoint b) {
  final dLat = (a.latitude - b.latitude) * 111320;
  final dLon = (a.longitude - b.longitude) * 111320 * math.cos(a.latitude * math.pi / 180);
  return math.sqrt(dLat * dLat + dLon * dLon);
}

/// « 800 mètres », « 1,2 kilomètre »: as a voice says it.
String spokenDistance(double metres) {
  if (metres < 1000) return tr('{n} mètres', {'n': (metres / 50).round() * 50 < 50 ? 50 : (metres / 50).round() * 50});
  final km = (metres / 100).round() / 10;
  return tr('{n} kilomètres', {'n': decimalText(km, 1)});
}

/// The one button: a round button on the side of the map, a thumb away, that opens the four kinds. In the ink of the theme:
/// amber is a traffic jam on this map, never a button.
class RoadReportButton extends StatelessWidget {
  const RoadReportButton({super.key, required this.onReport, this.enabled = true});
  final ValueChanged<String> onReport;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: tr('Signaler sur la route'),
    child: Material(
      color: Theme.of(context).colorScheme.onSurface,
      shape: const CircleBorder(),
      elevation: 4,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: !enabled ? null : () async {
          final kind = await chooseRoadKind(context);
          if (kind != null) onReport(kind);
        },
        child: SizedBox(width: 56, height: 56,
            child: Icon(Icons.campaign_rounded, color: Theme.of(context).colorScheme.surface, size: 28)),
      ),
    ),
  );
}

/// Four large buttons, two by two, one touch each: the report is sent at once from where the car is.
Future<String?> chooseRoadKind(BuildContext context) => showModalBottomSheet<String>(
  context: context,
  showDragHandle: true,
  // A low screen (small phone, phone on its side) scrolls it instead of cutting it.
  isScrollControlled: true,
  builder: (context) {
    final theme = Theme.of(context);
    Widget choice(String kind) => Expanded(child: Padding(padding: const EdgeInsets.all(6), child: Material(
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => Navigator.of(context).pop(kind),
        child: SizedBox(height: 92, child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          RoadSign(kind: kind),
          const SizedBox(height: 4),
          Text(roadKindLabel(kind), textAlign: TextAlign.center, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        ])),
      ),
    )));
    return SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(14, 0, 14, 14), child: Column(mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
          child: Text(tr('Signaler ici'), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700))),
      Row(children: [choice('traffic'), choice('accident')]),
      Row(children: [choice('check'), choice('camera')]),
      Padding(padding: const EdgeInsets.fromLTRB(6, 8, 6, 0), child: Text(
          tr('Les autres chauffeurs sont prévenus dès que deux chauffeurs ont signalé la même chose. Un « ? » sur la carte : un seul l’a signalé, à confirmer. Personne ne sait qui a signalé.'),
          style: theme.textTheme.bodySmall)),
    ])));
  },
);

/// A report touched on the map: what it is, whether it is confirmed, and « Toujours là » or « Plus là ».
/// Returns 'seen', 'gone' or null.
Future<String?> showRoadReport(BuildContext context, RoadReportView report, RidePoint? here) => showModalBottomSheet<String>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (context) {
    final theme = Theme.of(context);
    final away = here == null ? null : metresBetween(here, report.point);
    return SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), child: Column(mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        RoadSign(kind: report.kind, confirmed: report.confirmed, size: 52),
        const SizedBox(width: 14),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(roadKindLabel(report.kind), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          Text([
            report.confirmed ? tr('Confirmé par {n} chauffeurs', {'n': report.confirmations}) : tr('Attention : à confirmer'),
            if (away != null) tr('à {d}', {'d': spokenDistance(away)}),
          ].join(' · '), style: theme.textTheme.bodyMedium),
        ])),
      ]),
      const SizedBox(height: 16),
      Row(children: [
        if (!report.mine) ...[
          Expanded(child: FilledButton.icon(onPressed: () => Navigator.of(context).pop('seen'),
              icon: const Icon(Icons.check_rounded), label: Text(tr('Toujours là')))),
          const SizedBox(width: 10),
        ],
        Expanded(child: OutlinedButton.icon(onPressed: () => Navigator.of(context).pop('gone'),
            icon: const Icon(Icons.close_rounded), label: Text(tr('Plus là')))),
      ]),
    ])));
  },
);

/// What the voice says when a confirmed report comes within reach.
String roadAlertSentence(RoadReportView report, double metres) =>
    tr('Attention, {kind} signalé à {d}.', {'kind': roadKindLabel(report.kind).toLowerCase(), 'd': spokenDistance(metres)});
