// The detail of one trip, opened from [VoyagesPage]. Part of voyages_page.dart: it shares that file's imports and helpers.
part of 'voyages_page.dart';

/// One trip: its stops and driver, where to get on and off, how many seats, then one button.
class _VoyageDetailPage extends StatefulWidget {
  const _VoyageDetailPage({required this.login, required this.mapBuilder, required this.voyage, required this.from, required this.to});
  final LoginFlow login;
  final RideMapBuilder mapBuilder;
  final VoyageView voyage;
  final int from, to;
  @override
  State<_VoyageDetailPage> createState() => _VoyageDetailPageState();
}

class _VoyageDetailPageState extends State<_VoyageDetailPage> {
  late int _from = widget.from, _to = widget.to;
  int _seats = 1;
  VoyagePlan? _plan;

  @override
  void initState() {
    super.initState();
    _readRoad();
  }

  Future<void> _readRoad() async {
    final gateway = widget.login.gateway, session = widget.login.session, client = widget.login.clientInstance;
    if (gateway is! VoyageLiveGateway || session == null || client == null) return;
    try {
      final road = await (gateway as VoyageLiveGateway).voyageRoad(session, client, widget.voyage.voyageId);
      if (mounted) setState(() => _plan = VoyagePlan(widget.voyage.stops, road));
    } on PhotoProblem {
      // The driver's own times stay; nothing is made up.
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.voyage, pair = '$_from-$_to', theme = Theme.of(context);
    final free = v.availableSeats[pair] ?? 0, price = v.prices[pair];
    if (_seats > free && free > 0) _seats = free;
    final book = FilledButton(onPressed: free == 0 ? null : () => Navigator.pop(context, (_from, _to, _seats)),
        child: Text(free == 0 ? tr('Complet') : tr('Réserver · {v1} F', {'v1': price! * _seats})));
    // In sight while he reads how the trip will go; on a phone lying down it would hide half of the page.
    final fixed = MediaQuery.sizeOf(context).height >= 480;
    final freeUntil = v.stops[_from].plannedAt.subtract(const Duration(hours: 12));
    return Scaffold(
      appBar: AppBar(title: Text('${v.stops[_from].place} – ${v.stops[_to].place}')),
      bottomNavigationBar: !fixed ? null : Material(color: theme.scaffoldBackgroundColor, child: DecoratedBox(
          decoration: BoxDecoration(border: Border(top: BorderSide(color: theme.colorScheme.outlineVariant))),
          child: SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
              child: SizedBox(width: double.infinity, child: book))))),
      body: SafeArea(child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 24), children: [
        Text(tr('{v1} · départ {v2} · arrivée vers {v3} · trajet {v4}', {'v1': _dayLabel(v.stops[_from].plannedAt.toLocal()), 'v2': _hour(v.stops[_from].plannedAt), 'v3': _hour(v.arrivesAt(_to)), 'v4': tripTime(v.stops[_from].plannedAt, v.arrivesAt(_to))}),
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 12),
        Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (v.driverFirstName != null || v.vehicle != null)
            Text([?v.driverFirstName, ?v.vehicle].join(' · '), style: theme.textTheme.titleMedium),
          Text(tr('Arrêts : {v1}', {'v1': _route(v)}), style: theme.textTheme.bodyMedium),
        ]))),
        if (_plan case final plan?)
          RoadCard(plan: plan, from: _from, to: _to, mapBuilder: widget.mapBuilder, arrival: v.times == null ? null : v.arrivesAt(_to)),
        const SizedBox(height: 12),
        DropdownButtonFormField<int>(
          initialValue: _from, isExpanded: true, decoration: InputDecoration(labelText: tr('Je monte à')),
          items: [for (var i = 0; i < v.stops.length - 1; i++) DropdownMenuItem(value: i, child: Text(v.stops[i].place))],
          onChanged: (value) => setState(() { _from = value!; if (_to <= _from) _to = _from + 1; }),
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<int>(
          key: ValueKey(_from),
          initialValue: _to, isExpanded: true, decoration: InputDecoration(labelText: tr('Je descends à')),
          items: [for (var i = _from + 1; i < v.stops.length; i++) DropdownMenuItem(value: i, child: Text(v.stops[i].place))],
          onChanged: (value) => setState(() => _to = value!),
        ),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: Text(tr('Places'), style: theme.textTheme.bodyLarge)),
          IconButton(tooltip: tr('Moins'), onPressed: _seats <= 1 ? null : () => setState(() => _seats--), icon: const Icon(Icons.remove_circle_outline)),
          Text('$_seats', style: theme.textTheme.titleMedium),
          IconButton(tooltip: tr('Plus'), onPressed: _seats >= free || _seats >= maxRequestSeats ? null : () => setState(() => _seats++), icon: const Icon(Icons.add_circle_outline)),
        ]),
        Text(free == 0 ? tr('Plus de place sur ce trajet.') : tr('Total : {v1} F ({price} F la place).', {'v1': price! * _seats, 'price': price})),
        // Never « free » for a departure less than 12 h away.
        if (!DateTime.now().isAfter(freeUntil)) ...[
          const SizedBox(height: 4),
          Text(tr('Annulation gratuite jusqu’au {when}.', {'when': momentText(freeUntil)}), style: theme.textTheme.bodySmall),
        ],
        const SizedBox(height: 28),
        VoyageJourney(voyage: v, from: _from, to: _to, plan: _plan),
        if (!fixed) ...[const SizedBox(height: 20), book],
      ])),
    );
  }
}
