// The car of a paid seat and the refusals of a booking. Part of voyages_page.dart: it shares that file's imports and helpers.
part of 'voyages_page.dart';

/// Audit of 21 December 2026: the passenger who paid recognises the car at the bus station: the plate first, the car and
/// its colour, the driver's first name, then where and when he is expected. The same car as on a city ride.
class VoyageCarCard extends StatelessWidget {
  const VoyageCarCard({super.key, required this.car, this.aboard = false});
  /// Already in the car: no advice for the meeting any more.
  final bool aboard;
  final VoyageCar car;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme, driver = car.driver;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);
    final model = [driver.vehicle, carColourName(driver.color)].whereType<String>().join(' · ');
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          SizedBox(width: 96, height: 56, child: CarPicture(vehicle: driver.vehicle, colour: driver.color, taxi: driver.taxi,
              fallback: CustomPaint(painter: CarSilhouette(body: carPaint(driver.color), window: const Color(0xFF1B2028))))),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (driver.plate != null)
              // On one line whatever the phone: a plate cut in two is misread.
              FittedBox(fit: BoxFit.scaleDown, child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(border: Border.all(color: scheme.onSurface, width: 2), borderRadius: BorderRadius.circular(6)),
                child: FittedBox(fit: BoxFit.scaleDown, child: Text(driver.plate!, maxLines: 1, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, letterSpacing: 0.8))),
              )),
            if (model.isNotEmpty)
              Padding(padding: const EdgeInsets.only(top: 6), child: Text(model, textAlign: TextAlign.end,
                  style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600))),
            if (driver.firstName != null) Text(tr('Chauffeur : {name}', {'name': driver.firstName}), textAlign: TextAlign.end, style: muted),
          ])),
        ]),
        const SizedBox(height: 10),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.place_outlined, size: 20, color: scheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(car.meetingPlace, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
            Text(tr('{day} à {time}', {'day': _dayLabel(car.meetingAt.toLocal()), 'time': voyageHour(car.meetingAt)}), style: muted),
          ])),
        ]),
        if (!aboard) const SizedBox(height: 8),
        if (!aboard) Text(tr('Vérifie la plaque avant de monter. Sois là à l’heure : 10 min après, le chauffeur peut te déclarer absent.'), style: muted),
      ]),
    );
  }
}

/// « à 15 h 40 », « demain à 15 h 40 »: when what is refused now may be tried again, never sooner than the server allows.
String _againAt(Duration wait, DateTime now) {
  final at = now.add(wait + const Duration(seconds: 59)).toLocal(), today = now.toLocal();
  final time = voyageHour(at);
  return at.year == today.year && at.month == today.month && at.day == today.day ? tr('à {time}', {'time': time})
      : tr('demain à {time}', {'time': time});
}

/// The words of a refusal: those of its own code when it has some (audit of 21 December 2026), otherwise [voyageMessage].
String voyageProblemText(PhotoProblem problem, {DateTime? now}) {
  final wait = problem.retryAfter, clock = now ?? DateTime.now();
  return switch (problem.code) {
    'UNPAID_WAITING' => [
      tr('Tu as déjà une réservation à payer : paie-la ou annule-la dans « Mes réservations », puis réserve celle-ci.'),
      if (wait != null) tr('Sinon, tu pourras réserver {when}.', {'when': _againAt(wait, clock)}),
    ].join(' '),
    'UNPAID_PAUSE' => wait == null
        ? tr('Tu as réservé plusieurs fois sans payer. Tu pourras réserver de nouveau dans 24 h au plus.')
        : tr('Tu as réservé plusieurs fois sans payer. Tu pourras réserver de nouveau {when}.', {'when': _againAt(wait, clock)}),
    'ABSENCE_NOT_PROVEN' =>
      tr('Ton téléphone n’a pas montré ta voiture au rendez-vous. Démarre le voyage sur place, garde Ouimoon ouvert avec la position allumée et attends 10 min après l’heure prévue, puis réessaie. Si tu es déjà reparti, l’assistance décide pour cette place, 24 h après l’arrivée prévue.'),
    _ => voyageMessage(problem.failure),
  };
}
