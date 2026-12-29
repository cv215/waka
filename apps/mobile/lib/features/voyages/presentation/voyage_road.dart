// The road of a trip: its time, the driver's breaks and its map. Part of voyages_page.dart: it shares that file's helpers.
part of 'voyages_page.dart';

/// « 25 min », « 1 h 10 », « 3 h »: an estimate, so to five minutes from half an hour on. The spaces do not break: a figure
/// keeps its unit at the end of a line.
String roadTimeText(Duration time) {
  var minutes = (time.inSeconds / 60).round();
  if (minutes >= 30) minutes = (minutes / 5).round() * 5;
  if (minutes < 60) return '${minutes < 1 ? 1 : minutes}\u00A0min';
  return minutes % 60 == 0 ? '${minutes ~/ 60}\u00A0h' : '${minutes ~/ 60}\u00A0h\u00A0${(minutes % 60).toString().padLeft(2, '0')}';
}

String _km(num metres) => metres < 10000 ? '${((metres / 100).round() / 10).toString().replaceAll('.', appLanguage.value == AppLanguage.en ? '.' : ',')}\u00A0km'
    : '${(metres / 1000).round()}\u00A0km';

/// « 2 courtes pauses, 1 repas », or null when the driver announced none.
String? breaksText(VoyageRoad road) {
  final parts = [
    if (road.shortBreaks > 0) road.shortBreaks == 1 ? tr('1 courte pause') : tr('{n} courtes pauses', {'n': road.shortBreaks}),
    if (road.mealBreaks > 0) road.mealBreaks == 1 ? tr('1 pause repas') : tr('{n} pauses repas', {'n': road.mealBreaks}),
  ];
  return parts.isEmpty ? null : parts.join(', ');
}

/// The road time of a section (founder, 15 December 2026), under the driver's own times: the drawn road, the distance,
/// the driving, the breaks he announced, and when one would get there. A touch opens the map.
class RoadCard extends StatelessWidget {
  const RoadCard({super.key, required this.plan, required this.from, required this.to, required this.mapBuilder, this.arrival});
  final VoyagePlan plan;
  final int from, to;
  /// When the server calculated the times (founder, 22 December 2026): the arrival they give, stopovers and margin
  /// included, so the page never shows two.
  final DateTime? arrival;
  final RideMapBuilder mapBuilder;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), time = plan.time(from, to);
    if (time == null) return const SizedBox.shrink();
    final soft = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final breaks = breaksText(plan.road);
    return _RoadTile(
      points: plan.path(from, to),
      title: tr('Environ {time} de route · {km}', {'time': roadTimeText(time.driving), 'km': _km(time.metres)}),
      lines: [
        if (time.breaks > Duration.zero && breaks != null)
          Text(from == 0 && to == plan.stops.length - 1
              ? tr('+ {time} de pauses prévues par le chauffeur ({breaks})', {'time': roadTimeText(time.breaks), 'breaks': breaks})
              : tr('+ environ {time} de pauses prévues par le chauffeur', {'time': roadTimeText(time.breaks)}), style: soft)
        else
          // Said under « Edéa : arrivée 10 h 25, reprise 10 h 40 », « pas de pause » read as a mistake.
          Text(arrival != null && to - from > 1 ? tr('Les arrêts en route sont compris dans l’heure d’arrivée.')
              : tr('Le chauffeur n’a pas annoncé de pause.'), style: soft),
        Text(tr('Arrivée estimée vers {hour}', {'hour': _hour(arrival ?? plan.stops[from].plannedAt.add(time.total))}), style: theme.textTheme.bodyLarge),
      ],
      open: () => RoadMapPage(title: '${plan.stops[from].place} – ${plan.stops[to].place}', points: plan.path(from, to), mapBuilder: mapBuilder),
    );
  }
}

/// The road between the two searched towns, before any trip is chosen.
class TownRoadCard extends StatelessWidget {
  const TownRoadCard({super.key, required this.from, required this.to, required this.leg, required this.mapBuilder});
  final String from, to;
  final RoadLeg leg;
  final RideMapBuilder mapBuilder;

  @override
  Widget build(BuildContext context) => _RoadTile(
    points: leg.points,
    title: tr('Environ {time} de route · {km}', {'time': roadTimeText(Duration(seconds: leg.seconds)), 'km': _km(leg.metres)}),
    lines: [Text(tr('De {from} à {to}, sans les pauses.', {'from': from, 'to': to}),
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant))],
    open: () => RoadMapPage(title: '$from – $to', points: leg.points, mapBuilder: mapBuilder),
  );
}

class _RoadTile extends StatelessWidget {
  const _RoadTile({required this.points, required this.title, required this.lines, required this.open});
  final List<RidePoint> points;
  final String title;
  final List<Widget> lines;
  final Widget Function() open;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    return Card(child: InkWell(
      borderRadius: BorderRadius.circular(OuimoonRadius.medium),
      onTap: () => Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => open())),
      child: Padding(padding: const EdgeInsets.all(14), child: Row(children: [
        // Drawn here, not a Google map: nothing is billed until the map is asked for.
        ExcludeSemantics(child: ClipRRect(borderRadius: BorderRadius.circular(OuimoonRadius.small), child: Container(
          width: 84, height: 84, color: scheme.surfaceContainerHigh,
          child: CustomPaint(painter: RoadSketch(points, scheme.primary, scheme.surface))))),
        const SizedBox(width: 14),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          ...lines,
          const SizedBox(height: 4),
          Text(tr('Voir la route sur la carte'), style: theme.textTheme.labelLarge?.copyWith(color: scheme.primary, decoration: TextDecoration.underline)),
        ])),
      ])),
    ));
  }
}

/// The shape of a road, north at the top, from its ring to its dot.
class RoadSketch extends CustomPainter {
  const RoadSketch(this.points, this.line, this.ground);
  final List<RidePoint> points;
  final Color line, ground;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    final lats = [for (final p in points) p.latitude], lons = [for (final p in points) p.longitude];
    final south = lats.reduce(math.min), north = lats.reduce(math.max), west = lons.reduce(math.min), east = lons.reduce(math.max);
    final width = (east - west) * math.cos((south + north) / 2 * math.pi / 180), height = north - south;
    const room = 14.0;
    final scale = math.min((size.width - 2 * room) / math.max(width, 1e-6), (size.height - 2 * room) / math.max(height, 1e-6));
    Offset at(RidePoint p) => Offset(size.width / 2 + ((p.longitude - west) / math.max(east - west, 1e-9) - 0.5) * width * scale,
        size.height / 2 - ((p.latitude - south) - height / 2) * scale);
    final path = Path()..moveTo(at(points.first).dx, at(points.first).dy);
    for (final p in points.skip(1)) {
      path.lineTo(at(p).dx, at(p).dy);
    }
    canvas.drawPath(path, Paint()..style = PaintingStyle.stroke..strokeWidth = 3.5..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round..color = line);
    canvas.drawCircle(at(points.first), 6, Paint()..color = line);
    canvas.drawCircle(at(points.first), 3, Paint()..color = ground);
    canvas.drawCircle(at(points.last), 6, Paint()..color = line);
  }

  @override
  bool shouldRepaint(RoadSketch old) => old.points != points || old.line != line || old.ground != ground;
}

/// The whole road on the map.
class RoadMapPage extends StatelessWidget {
  const RoadMapPage({super.key, required this.title, required this.points, required this.mapBuilder});
  final String title;
  final List<RidePoint> points;
  final RideMapBuilder mapBuilder;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: mapBuilder(context, points.first, points.last, (_) {},
        paths: [RidePath.trip(points, aboard: true, black: Theme.of(context).colorScheme.primary)]),
  );
}
