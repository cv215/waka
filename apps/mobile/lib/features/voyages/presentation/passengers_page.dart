// The driver's passengers of one trip, opened from [VoyagesPage]. Part of voyages_page.dart: it shares that file's imports and helpers.
part of 'voyages_page.dart';

/// The driver's passengers (K27): sections and seats only; boarding with the code the passenger gives.
class PassengersPage extends StatefulWidget {
  const PassengersPage({super.key, required this.login, required this.voyage, this.readPosition = devicePosition, this.now = DateTime.now});
  final LoginFlow login;
  final VoyageView voyage;
  final ReadPosition readPosition;
  final DateTime Function() now;
  @override
  State<PassengersPage> createState() => _PassengersPageState();
}

class _PassengersPageState extends State<PassengersPage> {
  VoyageGateway get _gateway => widget.login.gateway as VoyageGateway;
  final _code = TextEditingController();
  List<PassengerView>? _passengers;
  String? _message;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _run(_load);
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (session == null || client == null) throw const PhotoProblem(PhotoFailure.invalid);
    final list = await _gateway.voyagePassengers(session, client, widget.voyage.voyageId);
    if (mounted) setState(() { _passengers = list; _reads++; });
    final arrivals = _arrivals(widget.login);
    if (arrivals == null) return;
    try {
      final money = await arrivals.voyageMoney(session, client);
      if (mounted) setState(() => _waiting = money);
    } on PhotoProblem {
      // The passengers are there; the sum comes with the next reading.
    }
  }
  /// How many times the passengers were read: their requests are read again with them.
  int _reads = 0;
  /// What waits for the arrivals, all his voyages together.
  VoyageMoney? _waiting;

  /// Founder, 22 December 2026: part of the money now, the rest at the arrival.
  String _boarded(PassengerView p) {
    final arrival = p.arrival, due = arrival?.dueAt;
    if (arrival == null) return tr('Embarqué · {driverXaf} F pour toi', {'driverXaf': p.driverXaf});
    final advance = arrival.advanceXaf ?? 0, rest = p.driverXaf! - advance;
    return switch (arrival.state) {
      'paid' when _shareGone(p) => tr('Arrivé · ta part a été reprise après la décision de l’assistance'),
      'paid' => tr('Arrivé · {driverXaf} F reçus', {'driverXaf': p.driverXaf}),
      'asked' when due != null => tr('Arrivé · {rest} F bloqués jusqu’à sa réponse, {time} au plus tard sauf problème', {'rest': rest, 'time': voyageHour(due)}),
      _ => tr('À bord · {advance} F reçus, {rest} F à l’arrivée', {'advance': advance, 'rest': rest}),
    };
  }

  /// The assistance gave the passenger his money back, all of this share with it.
  bool _shareGone(PassengerView p) => p.driverXaf == 0 && (p.state == 'no_show' || p.arrival?.state == 'paid');

  /// Who is on board and who is missing, before a word is read.
  Widget _stateIcon(PassengerView p) {
    final scheme = Theme.of(context).colorScheme;
    if (_shareGone(p)) return Icon(Icons.cancel, color: scheme.error);
    return switch (p.state) {
      'awaiting_payment' => Icon(Icons.hourglass_top_rounded, color: scheme.onSurfaceVariant),
      'confirmed' => Icon(Icons.person_pin_circle_outlined, color: scheme.onSurface),
      'no_show' => Icon(Icons.person_off_outlined, color: scheme.error),
      _ => Icon(Icons.check_circle, color: successColor(scheme)),
    };
  }

  Outcome _outcome = Outcome.told;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; _outcome = Outcome.told; });
    try {
      await action();
    } on PhotoProblem catch (problem) {
      // Founder, 15 December 2026: no absence in a voyage not started in time, nor after a report of the passenger. The same
      // words for both: a report read by the assistance alone stays unknown to the driver.
      if (mounted) {
        setState(() {
          _outcome = Outcome.bad;
          _message = problem.code == 'NOT_ON_ROAD'
              ? tr('Cette absence ne peut pas être déclarée ici : l’assistance Ouimoon règle cette place. Si la voiture n’est pas encore partie, touche d’abord « Démarrer le voyage ».')
              : voyageProblemText(problem);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _board() => _run(() async {
    final session = widget.login.session, client = widget.login.clientInstance;
    final code = _code.text.trim();
    if (!RegExp(r'^[0-9]{6}$').hasMatch(code)) {
      setState(() => _message = tr('Le code du passager a 6 chiffres.'));
      return;
    }
    if (session == null || client == null) throw const PhotoProblem(PhotoFailure.invalid);
    final PassengerView passenger;
    try {
      passenger = await _gateway.boardPassenger(session, client, widget.voyage.voyageId, code);
    } on PhotoProblem catch (problem) {
      if (problem.failure != PhotoFailure.tooEarly) rethrow;
      if (mounted) setState(() => _message = tr('C’est trop tôt : un passager monte au plus tôt 3 h avant l’heure prévue à son arrêt.'));
      return;
    }
    _code.clear();
    _outcome = Outcome.good;
    _message = tr('Passager embarqué : {places}.', {'places': seatsText(passenger.seats)});
    await _load();
    final advance = _passengers?.where((p) => p.reservationId == passenger.reservationId).firstOrNull?.arrival?.advanceXaf;
    if (advance != null && mounted) {
      setState(() => _message = tr('Passager embarqué : {places}. {advance} F pour ton carburant tout de suite, {rest} F à l’arrivée.',
          {'places': seatsText(passenger.seats), 'advance': advance, 'rest': passenger.driverXaf! - advance}));
    }
  });

  Future<void> _scan() async {
    final scan = await scanBoardingQr(context);
    if (scan == null || !mounted) return;
    final passengers = _passengers;
    if (passengers != null && !passengers.any((p) => p.reservationId.toLowerCase() == scan.reservationId)) {
      setState(() => _message = tr('Ce QR code n’est pas celui d’un passager de ce voyage.'));
      return;
    }
    _code.text = scan.code;
    await _board();
  }

  /// Founder, 15 December 2026 (« Oui, corrige »): it takes the passenger's money, so never at the first touch.
  Future<void> _confirmNoShow(PassengerView p) async {
    final who = '${_section(p)} · ${seatsText(p.seats)}';
    final ok = await askBefore(context, title: tr('Déclarer ce passager absent ?'),
        text: '$who\n\n${tr('Attends-le au rendez-vous 10 min après l’heure prévue, voyage démarré et position allumée : Ouimoon le vérifie. 30 % du prix sont retenus et le reste lui est remboursé. Il peut contester pendant 48 h. Ensuite, tu ne pourras plus le faire monter.')}',
        keep: tr('Retour'), act: tr('Déclarer absent'));
    if (ok && mounted) await _noShow(p);
  }

  Future<void> _noShow(PassengerView p) => _run(() async {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (session == null || client == null) throw const PhotoProblem(PhotoFailure.invalid);
    final result = await _gateway.markNoShow(session, client, widget.voyage.voyageId, p.reservationId);
    _outcome = Outcome.good;
    _message = tr('Passager déclaré absent : 30 % retenus, {driverXaf} F pour toi, le reste lui est remboursé.', {'driverXaf': result.driverXaf});
    await _load();
  });

  /// « Urgence » from two hours before the departure to a day after the last stop. The alert names a passenger on board
  /// first; the team sees every one of them.
  Widget? _urgency() {
    final stops = widget.voyage.stops, now = widget.now();
    if (now.isBefore(stops.first.plannedAt.subtract(const Duration(hours: 2))) || now.isAfter(stops.last.plannedAt.add(const Duration(days: 1)))) {
      return null;
    }
    final all = _passengers ?? const <PassengerView>[];
    final paid = all.where((p) => p.state == 'boarded').firstOrNull ?? all.where((p) => p.state == 'confirmed').firstOrNull;
    return _urgencyBar(paid == null ? null : EmergencyTrip(login: widget.login, kind: 'voyage', reservationId: paid.reservationId));
  }

  String _section(PassengerView p) => '${widget.voyage.stops[p.fromIndex].place} – ${widget.voyage.stops[p.toIndex].place}';

  @override
  Widget build(BuildContext context) {
    final passengers = _passengers;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Passagers'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(_route(widget.voyage), style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        if (widget.login.gateway is VoyageLiveGateway) ...[
          DriveVoyageCard(login: widget.login, voyage: widget.voyage, readPosition: widget.readPosition,
              onPassengers: (list) { if (mounted) setState(() => _passengers = list); }),
          const SizedBox(height: 8),
        ],
        if (_arrivals(widget.login) != null) ...[
          DriverMeetingsCard(login: widget.login, voyage: widget.voyage, reads: _reads),
          const SizedBox(height: 8),
        ],
        if (_waiting case final money? when money.totalXaf > 0) ...[
          WaitingMoney(money: money),
          const SizedBox(height: 8),
        ],
        Text(tr('Au départ, demande à chaque passager son code à 6 chiffres. Seul un passager qui a payé peut embarquer.')),
        const SizedBox(height: 8),
        // Founder, 12 December 2026: scanning the passenger's QR code is the quick way; the code stays for the others.
        if (canScanQr) ...[
          FilledButton.icon(onPressed: _busy ? null : _scan, icon: const Icon(Icons.qr_code_scanner), label: Text(tr('Scanner le QR code'))),
          const SizedBox(height: 8),
        ],
        TextField(controller: _code, keyboardType: TextInputType.number, maxLength: 6,
            decoration: InputDecoration(labelText: tr('Code du passager'))),
        OutlinedButton(onPressed: _busy ? null : _board, child: Text(tr('Embarquer'))),
        BusyNotice(busy: _busy),
        const Divider(height: 32),
        if (passengers == null && _busy) const WakaLoading(),
        if (passengers == null && !_busy) OutlinedButton(onPressed: () => _run(_load), child: Text(tr('Réessayer'))),
        if (passengers != null && passengers.isEmpty) Text(tr('Aucun passager pour l’instant.')),
        for (final p in passengers ?? const <PassengerView>[])
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: _stateIcon(p),
            title: Text('${_section(p)} · ${seatsText(p.seats)}'),
            subtitle: Text(switch (p.state) {
              'awaiting_payment' => tr('En attente de paiement'),
              'confirmed' => tr('Payé, à embarquer'),
              'no_show' when _shareGone(p) => tr('Absent · ta part a été reprise après la décision de l’assistance'),
              'no_show' => tr('Absent · {driverXaf} F pour toi', {'driverXaf': p.driverXaf}),
              _ => _boarded(p),
            }),
            trailing: p.state == 'confirmed'
                ? TextButton(onPressed: _busy ? null : () => _confirmNoShow(p), child: Text(tr('Déclarer absent')))
                : null,
          ),
      ]),
      // Always in view, however long the list of passengers.
      bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ?_urgency(),
        if (_message != null)
          Material(color: Theme.of(context).colorScheme.surfaceContainerHigh,
              child: SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Semantics(liveRegion: true, child: OutcomeLine(_message!, _outcome))))),
      ]),
    );
  }
}
