import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../../core/presentation/language_choice.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import 'city_ride_page.dart';

/// Founder, 9 December 2026: the one who ordered set the base meeting point; then the client or the driver may propose
/// another, which the other accepts or refuses (refused, the point stays). Before the driver arrives only, at most
/// 500 m from the ordered departure: the server decides, this screen only asks.
const meetingPointStates = {'awaiting_payment', 'confirmed'};

/// Rough ground distance in metres, to tell how far the proposed point is (display only).
int meetingDistance(RidePoint a, RidePoint b) {
  final dLat = (a.latitude - b.latitude) * 111000;
  final dLon = (a.longitude - b.longitude) * 111000 * math.cos(a.latitude * math.pi / 180);
  return math.sqrt(dLat * dLat + dLon * dLon).round();
}

/// The server's refusal of a meeting point, in words; null when it is not one of these (the page's usual message).
String? meetingMessage(PhotoProblem problem) => switch (problem.code) {
  'MEETING_TOO_FAR' => tr('Ce point est à plus de 500 m du départ commandé : choisis-en un plus près.'),
  'TOO_MANY_CHANGES' => tr('Trop de changements de point pour cette course : retrouvez-vous au point actuel.'),
  'MEETING_CLOSED' => tr('Le chauffeur est au départ : le point de rendez-vous ne change plus.'),
  'NO_PROPOSAL' || 'PROPOSAL_CHANGED' => tr('La proposition a changé : regarde la nouvelle.'),
  _ => null,
};

/// The meeting point part of a ride's panel, for the client ([viewerRole] 'client') or the driver.
List<Widget> meetingPointSection(BuildContext context, CityRideView ride, {required bool busy,
    required VoidCallback onPropose, required void Function(bool accept) onAnswer, required VoidCallback onView}) {
  if (!meetingPointStates.contains(ride.state)) return const [];
  final theme = Theme.of(context);
  final proposal = ride.meetingProposal;
  final client = ride.viewerRole == 'client';
  if (proposal == null) {
    return [
      TextButton.icon(onPressed: busy ? null : onPropose, icon: const Icon(Icons.edit_location_alt_outlined),
          label: Text(tr('Changer le point de rendez-vous'))),
    ];
  }
  final metres = meetingDistance(ride.pickup, proposal.point);
  if (proposal.by == ride.viewerRole) {
    return [
      Padding(padding: const EdgeInsets.only(top: 4), child: Text(
          client ? tr('Tu as proposé un autre point de rendez-vous ({metres} m) : ton chauffeur doit répondre.', {'metres': metres})
              : tr('Tu as proposé un autre point de rendez-vous ({metres} m) : ton client doit répondre.', {'metres': metres}),
          style: theme.textTheme.bodyMedium)),
      Wrap(spacing: 4, children: [
        TextButton(onPressed: onView, child: Text(tr('Voir le point proposé'))),
        TextButton(onPressed: busy ? null : onPropose, child: Text(tr('Proposer un autre point'))),
      ]),
    ];
  }
  return [
    Container(
      margin: const EdgeInsets.only(top: 6, bottom: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(client ? tr('Ton chauffeur propose un autre point de rendez-vous, à {metres} m.', {'metres': metres})
            : tr('Ton client propose un autre point de rendez-vous, à {metres} m.', {'metres': metres}),
            style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        // On a narrow phone the answers go under « Voir sur la carte », whole.
        Wrap(alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 4, children: [
          TextButton(onPressed: onView, child: Text(tr('Voir sur la carte'))),
          OutlinedButton(onPressed: busy ? null : () => onAnswer(false), child: Text(tr('Refuser'))),
          FilledButton(onPressed: busy ? null : () => onAnswer(true), child: Text(tr('Accepter'))),
        ]),
      ]),
    ),
  ];
}

/// Full screen: choose a point by moving the map under the pin ([choose] true), or look at a proposed point. The
/// « Départ » mark is the agreed point when choosing, the proposed point when looking. Returns the chosen point.
class MeetingPointPage extends StatefulWidget {
  const MeetingPointPage({super.key, required this.mapBuilder, required this.point, required this.choose, this.title, this.help, this.act});
  final RideMapBuilder mapBuilder;
  final RidePoint point;
  final bool choose;
  /// Other words, for another point than a meeting one.
  final String? title, help, act;
  @override
  State<MeetingPointPage> createState() => _MeetingPointPageState();
}

class _MeetingPointPageState extends State<MeetingPointPage> {
  late RidePoint _centre = widget.point;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title ?? (widget.choose ? tr('Point de rendez-vous') : tr('Point proposé')))),
      body: Stack(children: [
        Positioned.fill(child: widget.mapBuilder(context, widget.point, null, (_) {},
            onCentre: widget.choose ? (centre) => _centre = centre : null)),
        if (widget.choose) IgnorePointer(child: Center(child: FractionalTranslation(translation: const Offset(0, -0.5),
            child: Semantics(label: tr('Repère au centre de la carte'), child: Icon(Icons.location_on, size: 48, color: scheme.onSurface))))),
        Align(alignment: Alignment.bottomCenter, child: Material(
          color: scheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(OuimoonRadius.sheet)),
          child: SafeArea(top: false, child: Padding(
            padding: const EdgeInsets.fromLTRB(ouimoonEdge, 16, ouimoonEdge, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(widget.help ?? (widget.choose ? tr('Fais glisser la carte : le repère montre le nouveau point, à 500 m au plus du départ commandé.')
                  : tr('Le repère « Départ » montre le point proposé.')),
                  style: TextStyle(fontSize: 15, color: scheme.onSurfaceVariant)),
              const SizedBox(height: 12),
              if (widget.choose)
                FilledButton(onPressed: () => Navigator.of(context).pop(_centre), child: Text(widget.act ?? tr('Proposer ce point')))
              else
                FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Retour'))),
            ]),
          )),
        )),
      ]),
    );
  }
}
