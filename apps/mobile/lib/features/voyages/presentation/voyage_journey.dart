// How a trip will go, told step by step before a seat is booked. Part of voyages_page.dart: it shares that file's helpers.
part of 'voyages_page.dart';

/// What a step of the trip is, one sign each: paying, getting on, a break on the road, a stopover, the arrival.
enum JourneySign {
  pay(Icons.lock_outline), board(Icons.directions_car_filled_outlined), breaks(Icons.local_cafe_outlined),
  stopover(Icons.place_outlined), arrive(Icons.flag_outlined);

  const JourneySign(this.icon);
  final IconData icon;
}

class JourneyStep {
  const JourneyStep(this.sign, this.title, this.lines, {this.time});
  final JourneySign sign;
  final String title;
  /// « 11:25 », with its day when it is another one than the step before (« jeu. 11, 01:25 »).
  final String? time;
  final List<String> lines;
}

/// Founder, 31 December 2026 (« quand le client vient pour réserver sa place, il peut voir complètement comment le voyage va
/// se passer »): the steps of the section from stop [from] to stop [to], and nothing the driver did not announce.
List<JourneyStep> voyageJourney(VoyageView v, int from, int to, VoyagePlan? plan) {
  var day = v.stops[from].plannedAt.toLocal();
  String hour(DateTime at) {
    final local = at.toLocal(), same = local.year == day.year && local.month == day.month && local.day == day.day;
    day = local;
    return same ? clockTime(local) : '${_dayLabel(local)}, ${clockTime(local)}';
  }
  final road = plan?.time(from, to), announced = plan == null ? null : breaksText(plan.road);
  final meals = (plan?.road.mealBreaks ?? 0) > 0;
  // Getting on at a stopover: the car is there before it leaves again.
  final there = from > 0 && (v.times?[from].waitMinutes ?? 0) > 0 ? clockTime(v.arrivesAt(from).toLocal()) : null;
  return [
    JourneyStep(JourneySign.pay, tr('Tu réserves et tu paies'), [
      tr('Tes places sont gardées 3 minutes, le temps de payer. Ton argent est mis en sécurité chez Ouimoon.'),
      tr('Tu vois ensuite ton code, la plaque et le rendez-vous, et tu suis la voiture en direct.'),
      tr('Tu peux demander au chauffeur de passer te chercher : il accepte ou non.'),
    ]),
    JourneyStep(JourneySign.board, v.stops[from].place, [
      if (there != null) tr('La voiture arrive vers {hour}.', {'hour': there}),
      tr('Donne ton code au chauffeur quand tu montes : il reçoit alors une première part.'),
      tr('Sois à l’heure : 10 min après, il peut te déclarer absent, et 30 % du prix sont retenus.'),
    ], time: hour(v.stops[from].plannedAt)),
    if (road != null && road.breaks > Duration.zero && announced != null)
      JourneyStep(JourneySign.breaks, tr('Pauses en route'), [
        // Where he will stop is not known: on a part of the road, the time only.
        from == 0 && to == v.stops.length - 1
            ? tr('{breaks} : environ {time} en tout.', {'breaks': announced, 'time': roadTimeText(road.breaks)})
            : tr('Environ {time} sur ton trajet.', {'time': roadTimeText(road.breaks)}),
        meals ? tr('Tu peux descendre te détendre ou manger. Le chauffeur choisit où et quand.')
            : tr('Tu peux descendre te détendre. Le chauffeur choisit où et quand.'),
      ]),
    for (var i = from + 1; i < to; i++)
      if (v.times?[i].waitMinutes case final wait? when wait > 0)
        JourneyStep(JourneySign.stopover, v.stops[i].place, time: hour(v.arrivesAt(i)), [
          tr('Arrêt de {time} : tu peux descendre un moment.', {'time': stopoverLength(wait)}),
          tr('La voiture repart à {hour}, sois là avant.', {'hour': clockTime(v.stops[i].plannedAt.toLocal())}),
        ])
      else
        JourneyStep(JourneySign.stopover, v.stops[i].place, time: hour(v.arrivesAt(i)), [tr('Des passagers peuvent monter ou descendre.')]),
    JourneyStep(JourneySign.arrive, v.stops[to].place, time: hour(v.arrivesAt(to)), [
      tr('Dis dans l’application que tu es bien arrivé : ton chauffeur reçoit alors le reste.'),
      tr('Un problème ? Signale-le tout de suite : l’assistance décide. Sans nouvelle de toi, il est payé 4 h après.'),
    ]),
  ];
}

/// What a paid seat gives back when its passenger cancels, from [now] on: the server's rule (VoyageRules), free until 12 h
/// before he gets on, then 15 %, then 30 % in the last 3 h. A deadline already past is not shown.
List<(String, String)> cancellationTiers(DateTime boarding, DateTime now) {
  final tiers = [
    for (final (hours, kept) in [(12, tr('Tout t’est rendu')), (3, tr('15 % retenus'))])
      if (boarding.subtract(Duration(hours: hours)) case final until when !now.isAfter(until))
        (tr('Jusqu’au {when}', {'when': momentText(until)}), kept),
  ];
  return [...tiers, (tiers.isEmpty ? tr('Dès maintenant') : tr('Ensuite'), tr('30 % retenus'))];
}

/// When a paid seat can no longer be cancelled (VoyageLiveService.gone): once the car has left, from its first stop; as soon
/// as it is in the town, from a stopover.
String cancelEnds(int from) => from == 0 ? tr('Une fois la voiture partie, tu ne peux plus annuler.')
    : tr('Une fois la voiture arrivée dans ta ville, ou l’heure passée, tu ne peux plus annuler.');

class VoyageJourney extends StatelessWidget {
  const VoyageJourney({super.key, required this.voyage, required this.from, required this.to, required this.plan});
  final VoyageView voyage;
  final int from, to;
  final VoyagePlan? plan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final heading = theme.textTheme.titleLarge?.copyWith(fontSize: 19, fontWeight: FontWeight.w700);
    final soft = theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);
    final steps = voyageJourney(voyage, from, to, plan);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Semantics(header: true, child: Text(tr('Comment ton voyage va se passer'), style: heading)),
      const SizedBox(height: 4),
      Text(tr('Les heures sur la route sont estimées.'), style: soft),
      const SizedBox(height: 14),
      for (final (i, step) in steps.indexed) _JourneyRow(step: step, last: i == steps.length - 1),
      const SizedBox(height: 18),
      Semantics(header: true, child: Text(tr('Si tu changes d’avis'), style: heading)),
      const SizedBox(height: 6),
      for (final (until, kept) in cancellationTiers(voyage.stops[from].plannedAt, DateTime.now())) ...[
        MergeSemantics(child: Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Row(children: [
          Expanded(flex: 3, child: Text(until, style: theme.textTheme.bodyMedium)),
          const SizedBox(width: 12),
          Expanded(flex: 2, child: Text(kept, textAlign: TextAlign.end, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700))),
        ]))),
        Divider(height: 1, color: scheme.outlineVariant),
      ],
      const SizedBox(height: 10),
      for (final line in [
        tr('L’argent rendu va dans ton crédit Ouimoon.'),
        cancelEnds(from),
        tr('Si ton chauffeur annule avant le départ, tout t’est rendu.'),
        tr('S’il n’est pas parti 1 h après l’heure prévue, annule : tout t’est rendu.'),
      ]) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(line, style: soft)),
    ]);
  }
}

/// One step: its sign on the line that leads to the next one, then its time, its place and what happens there.
class _JourneyRow extends StatelessWidget {
  const _JourneyRow({required this.step, required this.last});
  final JourneyStep step;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    // Getting on and off are the two ends of the trip: full signs. What happens between them is outlined.
    final end = step.sign == JourneySign.board || step.sign == JourneySign.arrive;
    final title = theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700);
    return MergeSemantics(child: Stack(children: [
      if (!last) Positioned(left: 17, top: 36, bottom: 0, child: ColoredBox(color: scheme.outlineVariant, child: const SizedBox(width: 2))),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ExcludeSemantics(child: Container(width: 36, height: 36,
            decoration: BoxDecoration(shape: BoxShape.circle, color: end ? scheme.primary : scheme.surface,
                border: end ? null : Border.all(color: scheme.outline, width: 1.5)),
            child: Icon(step.sign.icon, size: 19, color: end ? scheme.onPrimary : scheme.onSurface))),
        const SizedBox(width: 14),
        Expanded(child: Padding(padding: EdgeInsets.only(top: 6, bottom: last ? 0 : 20), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text.rich(TextSpan(children: [
              if (step.time case final time?) TextSpan(text: '$time  ', style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
              TextSpan(text: step.title),
            ]), style: title),
            for (final line in step.lines) Padding(padding: const EdgeInsets.only(top: 3),
                child: Text(line, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant))),
          ],
        ))),
      ]),
    ]));
  }
}
