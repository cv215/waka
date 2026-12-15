// The driver's trip listing, opened from [VoyagesPage]. Part of voyages_page.dart: it shares that file's imports and helpers.
part of 'voyages_page.dart';

/// The driver's listing: stops (departure, stopovers, arrival), seats and a price for every pair of stops.
class PublishVoyagePage extends StatefulWidget {
  const PublishVoyagePage({super.key, required this.pickDateTime, required this.onPublish, this.loadMaxSeats, this.breaks = false});
  final PickDateTime pickDateTime;
  /// The driver may announce his breaks (founder, 15 December 2026); not with a server that does not know them.
  final bool breaks;
  /// The most seats this driver may offer (founder, 11 December 2026: up to 30 for a minibus or a coach set by the
  /// examiners). Unknown or failed: five, the server deciding in the end.
  final Future<int> Function()? loadMaxSeats;
  /// True once the server accepted the listing; on failure the form stays filled in.
  final Future<bool> Function(List<VoyageStop> stops, int seats, Map<String, int> prices, int shortBreaks, int mealBreaks) onPublish;
  @override
  State<PublishVoyagePage> createState() => _PublishVoyagePageState();
}

class _PublishVoyagePageState extends State<PublishVoyagePage> {
  final List<TextEditingController> _places = [TextEditingController(), TextEditingController()];
  final List<DateTime?> _times = [null, null];
  final Map<String, TextEditingController> _prices = {};
  int _seats = 1, _maxSeats = 5, _shortBreaks = 0, _mealBreaks = 0;

  @override
  void initState() {
    super.initState();
    widget.loadMaxSeats?.call().then((max) {
      if (mounted && max >= 1 && max <= maxVoyageSeats) setState(() => _maxSeats = max);
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    for (final c in [..._places, ..._prices.values]) {
      c.dispose();
    }
    super.dispose();
  }

  List<String> get _pairs => [
    for (var from = 0; from < _places.length; from++)
      for (var to = from + 1; to < _places.length; to++) '$from-$to',
  ];

  String? get _problem {
    for (var i = 0; i < _places.length; i++) {
      final place = _places[i].text.trim();
      if (place.length < 2 || place.length > 60) return tr('Donne un nom à chaque arrêt (2 à 60 caractères).');
      if (_times[i] == null) return tr('Choisis la date et l’heure de chaque arrêt.');
      if (i > 0 && !_times[i]!.isAfter(_times[i - 1]!)) return tr('Chaque arrêt doit venir après le précédent.');
    }
    for (final pair in _pairs) {
      final price = int.tryParse(_prices[pair]?.text.trim() ?? '');
      if (price == null || price < 1 || price > maxSeatPriceXaf) return tr('Chaque prix va de 1 à 10 000 F la place.');
    }
    return null;
  }

  Widget _count(String label, int value, int max, ValueChanged<int> change) => Row(children: [
    Expanded(child: Text(label)),
    IconButton(tooltip: '$label : ${tr('Moins')}', onPressed: value <= 0 ? null : () => change(value - 1), icon: const Icon(Icons.remove_circle_outline)),
    Text('$value', style: Theme.of(context).textTheme.titleMedium),
    IconButton(tooltip: '$label : ${tr('Plus')}', onPressed: value >= max ? null : () => change(value + 1), icon: const Icon(Icons.add_circle_outline)),
  ]);

  @override
  Widget build(BuildContext context) {
    for (final pair in _pairs) {
      _prices.putIfAbsent(pair, TextEditingController.new);
    }
    String name(int i) => _places[i].text.trim().isEmpty ? tr('arrêt {v1}', {'v1': i + 1}) : _places[i].text.trim();
    return Scaffold(
      appBar: AppBar(title: Text(tr('Publier un voyage'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        for (var i = 0; i < _places.length; i++)
          Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(controller: _places[i], onChanged: (_) => setState(() {}), decoration: InputDecoration(
                labelText: i == 0 ? tr('Lieu de départ') : i == _places.length - 1 ? tr('Lieu d’arrivée') : tr('Escale {i}', {'i': i}))),
            Row(children: [
              Expanded(child: Text(_times[i] == null ? tr('Date et heure à choisir') : _when(_times[i]!))),
              TextButton(onPressed: () async {
                final picked = await widget.pickDateTime(context);
                if (picked != null) setState(() => _times[i] = picked);
              }, child: Text(i == 0 ? tr('Choisir – départ') : tr('Choisir – arrêt {n}', {'n': i + 1}))),
            ]),
          ]))),
        if (_places.length < 6)
          TextButton.icon(onPressed: () => setState(() {
            _places.insert(_places.length - 1, TextEditingController());
            _times.insert(_times.length - 1, null);
            _prices.clear();
          }), icon: const Icon(Icons.add_location_alt_outlined), label: Text(tr('Ajouter une escale'))),
        if (_times.first != null && _times.last != null && _times.last!.isAfter(_times.first!))
          Padding(padding: const EdgeInsets.only(bottom: 8),
              child: Text(tr('Temps de trajet : {v1}', {'v1': tripTime(_times.first!, _times.last!)}))),
        if (widget.breaks) ...[
          Text(tr('Pauses prévues sur la route'), style: Theme.of(context).textTheme.titleMedium),
          Text(tr('Tes clients les voient avec le temps de route.'), style: Theme.of(context).textTheme.bodySmall),
          _count(tr('Courtes pauses (10 min)'), _shortBreaks, maxShortBreaks, (n) => setState(() => _shortBreaks = n)),
          _count(tr('Pauses repas (30 min)'), _mealBreaks, maxMealBreaks, (n) => setState(() => _mealBreaks = n)),
          const SizedBox(height: 12),
        ],
        DropdownButtonFormField<int>(
          initialValue: _seats, decoration: InputDecoration(labelText: tr('Places proposées')),
          items: [for (var n = 1; n <= (_maxSeats > _seats ? _maxSeats : _seats); n++) DropdownMenuItem(value: n, child: Text('$n'))],
          onChanged: (value) => setState(() => _seats = value!),
        ),
        const SizedBox(height: 12),
        Text(tr('Prix par place (10 000 F au plus)'), style: Theme.of(context).textTheme.titleMedium),
        for (final pair in _pairs)
          TextField(controller: _prices[pair], keyboardType: TextInputType.number, onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: tr('{v1} – {v2} (F)', {'v1': name(int.parse(pair[0])), 'v2': name(int.parse(pair[2]))}))),
        const SizedBox(height: 12),
        if (_problem != null) Text(_problem!),
        FilledButton(
          onPressed: _problem != null ? null : () async {
            final navigator = Navigator.of(context);
            final published = await widget.onPublish(
              [for (var i = 0; i < _places.length; i++) VoyageStop(_places[i].text.trim(), _times[i]!)],
              _seats,
              {for (final pair in _pairs) pair: int.parse(_prices[pair]!.text.trim())},
              _shortBreaks, _mealBreaks,
            );
            if (published) navigator.pop();
          },
          child: Text(tr('Publier')),
        ),
      ]),
    );
  }
}
