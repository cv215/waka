// A client's trip request, opened from [VoyagesPage]. Part of voyages_page.dart: it shares that file's imports and helpers.
part of 'voyages_page.dart';

/// A client's request: two towns, a day within 60 days, 1 to 5 seats. Returns them, or nothing if the client goes back.
class VoyageRequestPage extends StatefulWidget {
  const VoyageRequestPage({super.key, this.fromPlace = '', this.toPlace = '', this.today, this.onSend});
  /// Sends the request; its refusal (a PhotoProblem) is shown here and the form stays filled.
  final Future<VoyageRequestView> Function(String from, String to, DateTime day, int seats)? onSend;
  final String fromPlace, toPlace;
  /// Tests fix the day; otherwise the phone's.
  final DateTime? today;
  @override
  State<VoyageRequestPage> createState() => _VoyageRequestPageState();
}

class _VoyageRequestPageState extends State<VoyageRequestPage> {
  late final _from = TextEditingController(text: widget.fromPlace), _to = TextEditingController(text: widget.toPlace);
  late final DateTime _today = () { final t = widget.today ?? DateTime.now(); return DateTime(t.year, t.month, t.day); }();
  late DateTime _day = _today.add(const Duration(days: 1));
  int _seats = 1;

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  bool get _sameTown => _from.text.trim().toLowerCase() == _to.text.trim().toLowerCase();
  bool get _ready => validTown(_from.text) && validTown(_to.text) && !_sameTown;

  bool _sending = false;
  String? _refusal;

  Future<void> _send() async {
    final send = widget.onSend;
    if (send == null || _sending) return;
    setState(() { _sending = true; _refusal = null; });
    try {
      final made = await send(_from.text.trim(), _to.text.trim(), _day, _seats);
      if (mounted) Navigator.pop(context, made);
    } on PhotoProblem catch (problem) {
      if (mounted) {
        setState(() => _refusal = problem.failure == PhotoFailure.tooManyAttempts
            ? tr('Tu as déjà trop de demandes en cours (5 au plus) ou publiées aujourd’hui (10 au plus). Annule une demande, ou réessaie demain.')
            : voyageMessage(problem.failure));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _otherDay() async {
    final picked = await showDatePicker(context: context, firstDate: _today, lastDate: _today.add(const Duration(days: 60)),
        initialDate: _day);
    if (picked != null && mounted) setState(() => _day = DateTime(picked.year, picked.month, picked.day));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quick = [for (var i = 0; i < 3; i++) _today.add(Duration(days: i))];
    InputDecoration field(String label, IconData icon) => InputDecoration(labelText: label, prefixIcon: Icon(icon), filled: true,
        fillColor: theme.colorScheme.surfaceContainerHigh, counterText: '',
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(OuimoonRadius.small), borderSide: BorderSide.none));
    return Scaffold(
      appBar: AppBar(title: Text(tr('Publier une demande'))),
      body: SafeArea(child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 24), children: [
        Text(tr('Les chauffeurs qui font ce trajet reçoivent ta demande. Ils fixent eux-mêmes le prix quand ils publient leur voyage.'),
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 14),
        TextField(controller: _from, maxLength: 60, onChanged: (_) => setState(() {}), textCapitalization: TextCapitalization.words,
            decoration: field(tr('Ville de départ'), Icons.trip_origin)),
        const SizedBox(height: 8),
        TextField(controller: _to, maxLength: 60, onChanged: (_) => setState(() {}), textCapitalization: TextCapitalization.words,
            decoration: field(tr('Ville d’arrivée'), Icons.place_outlined)),
        if (_sameTown && _from.text.trim().isNotEmpty)
          Padding(padding: const EdgeInsets.only(top: 6), child: Text(tr('Choisis deux villes différentes.'),
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error))),
        const SizedBox(height: 14),
        Text(tr('Jour'), style: theme.textTheme.titleMedium),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final d in quick) ChoiceChip(label: Text(_dayLabel(d)), selected: _day == d, onSelected: (_) => setState(() => _day = d)),
          ChoiceChip(label: Text(quick.contains(_day) ? tr('Autre jour') : _dayLabel(_day)), selected: !quick.contains(_day),
              avatar: const Icon(Icons.calendar_today_outlined, size: 18), onSelected: (_) => _otherDay()),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: Text(tr('Places'), style: theme.textTheme.bodyLarge)),
          IconButton(tooltip: tr('Moins'), onPressed: _seats <= 1 ? null : () => setState(() => _seats--), icon: const Icon(Icons.remove_circle_outline)),
          Text('$_seats', style: theme.textTheme.titleMedium),
          IconButton(tooltip: tr('Plus'), onPressed: _seats >= maxRequestSeats ? null : () => setState(() => _seats++),
              icon: const Icon(Icons.add_circle_outline)),
        ]),
        const SizedBox(height: 20),
        if (!_ready && !_sameTown) Padding(padding: const EdgeInsets.only(bottom: 8),
            child: Text(tr('Écris la ville de départ et la ville d’arrivée.'), style: theme.textTheme.bodySmall)),
        if (_refusal != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Semantics(liveRegion: true,
            child: Text(_refusal!, style: TextStyle(color: theme.colorScheme.error, fontWeight: FontWeight.w600)))),
        FilledButton(onPressed: _ready && !_sending ? _send : null,
            child: Text(_sending ? tr('Publication en cours…') : tr('Publier ma demande'))),
        const SizedBox(height: 8),
        Text(tr('Ta demande reste visible jusqu’au jour du voyage. Tu peux l’annuler à tout moment.'), style: theme.textTheme.bodySmall),
      ])),
    );
  }
}
