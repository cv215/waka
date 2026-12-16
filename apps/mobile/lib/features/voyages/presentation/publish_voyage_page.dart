// The driver's trip listing, opened from [VoyagesPage]. Part of voyages_page.dart: it shares that file's imports and helpers.
part of 'voyages_page.dart';

/// The server's own limits for a listing (PersistentVoyageService), told before sending.
const _minNotice = Duration(hours: 1), _maxAdvance = Duration(days: 60), _maxLength = Duration(hours: 48);

/// Why the server refused a listing, with what to do.
String _publishRefusal(PhotoFailure failure) => switch (failure) {
  PhotoFailure.tooManySeats => tr('Ta voiture ne peut pas proposer autant de places. Choisis-en moins.'),
  PhotoFailure.invalid => tr('Voyage refusé : vérifie les lieux, les heures (départ dans 1 h au moins) et les prix.'),
  _ => voyageMessage(failure),
};

/// One stop of the form. The prices are kept by pair of stops, so adding or removing one leaves the others as written.
class _StopDraft {
  final place = TextEditingController();
  DateTime? time;
}

/// The driver's listing: stops (departure, stopovers, arrival), seats and a price for every pair of stops.
class PublishVoyagePage extends StatefulWidget {
  const PublishVoyagePage({super.key, required this.pickDateTime, required this.onPublish, this.loadMaxSeats, this.breaks = false,
      this.onCompleteCar});
  final PickDateTime pickDateTime;
  /// The driver may announce his breaks (founder, 15 December 2026); not with a server that does not know them.
  final bool breaks;
  /// The most seats this driver may offer (founder, 11 December 2026: up to 30 for a minibus or a coach set by the
  /// examiners). Refused ([PhotoFailure.driverNotAllowed]): his car has no number of seats yet, nothing can be published.
  /// Any other failure: five, the server deciding in the end.
  final Future<int> Function()? loadMaxSeats;
  /// Opens the page where he completes his car.
  final Future<void> Function()? onCompleteCar;
  /// Null once the server accepted the listing, otherwise what to tell the driver; the form stays filled in. Founder,
  /// 16 December 2026: the words used to appear on the page hidden behind this one.
  final Future<String?> Function(List<VoyageStop> stops, int seats, Map<String, int> prices, int shortBreaks, int mealBreaks) onPublish;
  @override
  State<PublishVoyagePage> createState() => _PublishVoyagePageState();
}

class _PublishVoyagePageState extends State<PublishVoyagePage> {
  final List<_StopDraft> _stops = [_StopDraft(), _StopDraft()];
  final Map<(_StopDraft, _StopDraft), TextEditingController> _prices = {};
  /// Every stop ever made: one taken off may come back, so all are released with the page.
  late final List<_StopDraft> _made = [..._stops];
  int _seats = 1, _maxSeats = 5, _shortBreaks = 0, _mealBreaks = 0;
  bool _carMissing = false, _sending = false;
  String? _refusal;

  @override
  void initState() {
    super.initState();
    _readSeats();
  }

  Future<void> _readSeats() async {
    try {
      final max = await widget.loadMaxSeats?.call();
      if (mounted && max != null && max >= 1 && max <= maxVoyageSeats) {
        setState(() {
          _carMissing = false;
          _maxSeats = max;
          if (_seats > max) _seats = max;
        });
      }
    } on PhotoProblem catch (problem) {
      if (mounted && problem.failure == PhotoFailure.driverNotAllowed) setState(() => _carMissing = true);
    }
  }

  @override
  void dispose() {
    for (final stop in _made) {
      stop.place.dispose();
    }
    for (final price in _prices.values) {
      price.dispose();
    }
    super.dispose();
  }

  List<(int, int)> get _pairs => [
    for (var from = 0; from < _stops.length; from++)
      for (var to = from + 1; to < _stops.length; to++) (from, to),
  ];

  TextEditingController _price((int, int) pair) => _prices.putIfAbsent((_stops[pair.$1], _stops[pair.$2]), TextEditingController.new);

  bool get _started => _stops.length > 2 || _stops.any((s) => s.place.text.trim().isNotEmpty || s.time != null) ||
      _prices.values.any((p) => p.text.trim().isNotEmpty);

  String? get _problem {
    if (_carMissing) return tr('Complète d’abord ta voiture : il manque son nombre de places.');
    for (var i = 0; i < _stops.length; i++) {
      final place = _stops[i].place.text.trim(), time = _stops[i].time;
      if (place.length < 2 || place.length > 60) return tr('Donne un nom à chaque arrêt (2 à 60 caractères).');
      if (time == null) return tr('Choisis la date et l’heure de chaque arrêt.');
      if (i > 0 && !time.isAfter(_stops[i - 1].time!)) return tr('Chaque arrêt doit venir après le précédent.');
    }
    final now = DateTime.now(), departure = _stops.first.time!;
    if (departure.isBefore(now.add(_minNotice))) {
      return tr('Le départ doit être au moins 1 h après maintenant. Choisis une heure plus tard.');
    }
    if (departure.isAfter(now.add(_maxAdvance))) return tr('Le départ doit être dans les 60 jours qui viennent.');
    if (_stops.last.time!.difference(departure) > _maxLength) {
      return tr('Un voyage dure 48 h au plus entre le départ et l’arrivée.');
    }
    for (final pair in _pairs) {
      final price = int.tryParse(_price(pair).text.trim());
      if (price == null || price < 1 || price > maxSeatPriceXaf) return tr('Chaque prix va de 1 à 10 000 F la place.');
    }
    return null;
  }

  /// Any change: the last refusal no longer speaks of what is written.
  void _change([VoidCallback? change]) => setState(() { _refusal = null; change?.call(); });

  Future<void> _pick(int i) async {
    final before = i == 0 ? null : _stops[i - 1].time, stop = _stops[i];
    final earliest = before ?? DateTime.now().add(_minNotice);
    final picked = await widget.pickDateTime(context,
        earliest: earliest, initial: stop.time ?? earliest.add(const Duration(hours: 1)));
    if (picked != null && mounted) _change(() => stop.time = picked);
  }

  void _addStop() {
    final stop = _StopDraft();
    _made.add(stop);
    _change(() => _stops.insert(_stops.length - 1, stop));
  }

  /// Founder, 16 December 2026: « une fois une escale mise je ne vois rien pour l'enlever ». Taken off with its prices; a
  /// touch puts both back.
  void _removeStop(int i) {
    final stop = _stops[i];
    _change(() => _stops.removeAt(i));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(persist: false, duration: const Duration(seconds: 10), content: Text(tr('Escale retirée.')),
          action: SnackBarAction(label: tr('Remettre'), onPressed: () {
            if (!mounted || _stops.contains(stop) || _stops.length >= 6) return;
            _change(() => _stops.insert(i.clamp(1, _stops.length - 1), stop));
          })));
  }

  Future<void> _completeCar() async {
    await widget.onCompleteCar?.call();
    if (mounted) await _readSeats();
  }

  Future<void> _send() async {
    if (_sending) return;
    // The page may have stayed open: the hour is looked at again now.
    if (_problem != null) return setState(() {});
    final navigator = Navigator.of(context);
    setState(() { _sending = true; _refusal = null; });
    String? refusal;
    try {
      refusal = await widget.onPublish(
        [for (final stop in _stops) VoyageStop(stop.place.text.trim(), stop.time!)],
        _seats,
        {for (final pair in _pairs) '${pair.$1}-${pair.$2}': int.parse(_price(pair).text.trim())},
        _shortBreaks, _mealBreaks,
      );
    } finally {
      if (mounted) setState(() { _sending = false; _refusal = refusal; });
    }
    if (!mounted) return;
    if (refusal == null) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      navigator.pop();
    }
  }

  Future<void> _leave() async {
    final navigator = Navigator.of(context);
    final ok = await askBefore(context, title: tr('Quitter sans publier ?'), text: tr('Ce que tu as écrit sera perdu.'),
        keep: tr('Continuer'), act: tr('Quitter'));
    if (ok && mounted) navigator.pop();
  }

  Widget _count(String label, int value, int max, ValueChanged<int> change) => Row(children: [
    Expanded(child: Text(label)),
    IconButton(tooltip: '$label : ${tr('Moins')}', onPressed: value <= 0 ? null : () => change(value - 1), icon: const Icon(Icons.remove_circle_outline)),
    Text('$value', style: Theme.of(context).textTheme.titleMedium),
    IconButton(tooltip: '$label : ${tr('Plus')}', onPressed: value >= max ? null : () => change(value + 1), icon: const Icon(Icons.add_circle_outline)),
  ]);

  Widget _carCard(ThemeData theme) => Card(margin: const EdgeInsets.only(bottom: 12), child: Padding(
    padding: const EdgeInsets.all(16),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(tr('Il manque le nombre de places de ta voiture'), style: theme.textTheme.titleMedium),
      const SizedBox(height: 4),
      Text(tr('Sans lui, aucun voyage ne peut être publié. Ajoute-le, puis reviens ici.'), style: theme.textTheme.bodyMedium),
      const SizedBox(height: 12),
      FilledButton(onPressed: widget.onCompleteCar == null ? null : _completeCar, child: Text(tr('Compléter ma voiture'))),
    ]),
  ));

  Widget _stopCard(int i) {
    final stop = _stops[i], stopover = i > 0 && i < _stops.length - 1;
    return Card(key: ObjectKey(stop), child: Padding(padding: const EdgeInsets.all(12), child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(controller: stop.place, onChanged: (_) => _change(), decoration: InputDecoration(
            labelText: i == 0 ? tr('Lieu de départ') : stopover ? tr('Escale {i}', {'i': i}) : tr('Lieu d’arrivée'))),
        Row(children: [
          Expanded(child: Text(stop.time == null ? tr('Date et heure à choisir') : _when(stop.time!))),
          TextButton(onPressed: () => _pick(i),
              child: Text(i == 0 ? tr('Choisir – départ') : tr('Choisir – arrêt {n}', {'n': i + 1}))),
        ]),
        if (stopover) Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: () => _removeStop(i),
            icon: const Icon(Icons.delete_outline), label: Text(tr('Retirer cette escale')))),
      ],
    )));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), problem = _problem;
    String name(int i) => _stops[i].place.text.trim().isEmpty ? tr('arrêt {v1}', {'v1': i + 1}) : _stops[i].place.text.trim();
    final from = _stops.first.time, to = _stops.last.time;
    return PopScope(
      canPop: !_started && !_sending,
      onPopInvokedWithResult: (popped, _) { if (!popped && !_sending) _leave(); },
      child: Scaffold(
        appBar: AppBar(title: Text(tr('Publier un voyage'))),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          if (_carMissing) _carCard(theme),
          for (var i = 0; i < _stops.length; i++) _stopCard(i),
          if (_stops.length < 6)
            TextButton.icon(onPressed: _addStop, icon: const Icon(Icons.add_location_alt_outlined), label: Text(tr('Ajouter une escale'))),
          if (from != null && to != null && to.isAfter(from))
            Padding(padding: const EdgeInsets.only(bottom: 8),
                child: Text(tr('Temps de trajet : {v1}', {'v1': tripTime(from, to)}))),
          if (widget.breaks) ...[
            Text(tr('Pauses prévues sur la route'), style: theme.textTheme.titleMedium),
            Text(tr('Tes clients les voient avec le temps de route.'), style: theme.textTheme.bodySmall),
            _count(tr('Courtes pauses (10 min)'), _shortBreaks, maxShortBreaks, (n) => _change(() => _shortBreaks = n)),
            _count(tr('Pauses repas (30 min)'), _mealBreaks, maxMealBreaks, (n) => _change(() => _mealBreaks = n)),
            const SizedBox(height: 12),
          ],
          DropdownButtonFormField<int>(
            key: ValueKey(_maxSeats),
            initialValue: _seats, decoration: InputDecoration(labelText: tr('Places proposées')),
            items: [for (var n = 1; n <= _maxSeats; n++) DropdownMenuItem(value: n, child: Text('$n'))],
            onChanged: (value) => _change(() => _seats = value!),
          ),
          const SizedBox(height: 12),
          Text(tr('Prix par place (10 000 F au plus)'), style: theme.textTheme.titleMedium),
          for (final pair in _pairs)
            TextField(key: ObjectKey(_price(pair)), controller: _price(pair), keyboardType: TextInputType.number, onChanged: (_) => _change(),
                decoration: InputDecoration(labelText: tr('{v1} – {v2} (F)', {'v1': name(pair.$1), 'v2': name(pair.$2)}))),
          const SizedBox(height: 16),
          if (_refusal ?? problem case final words?)
            Padding(padding: const EdgeInsets.only(bottom: 12), child: Semantics(liveRegion: true, child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(_refusal != null ? Icons.error_outline : Icons.info_outline, size: 20,
                    color: _refusal != null ? theme.colorScheme.error : theme.colorScheme.onSurfaceVariant),
                const SizedBox(width: 8),
                Expanded(child: Text(words, style: _refusal != null ? TextStyle(color: theme.colorScheme.error) : null)),
              ],
            ))),
          FilledButton(
            onPressed: problem != null || _sending ? null : _send,
            child: Text(_sending ? tr('Publication en cours…') : tr('Publier')),
          ),
        ]),
      ),
    );
  }
}
