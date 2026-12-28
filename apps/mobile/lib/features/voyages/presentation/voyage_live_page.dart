// A trip on the road: the passenger follows it, the driver leaves and arrives. Part of voyages_page.dart.
part of 'voyages_page.dart';

/// Past this age, the car's position is said to be old.
const _oldPosition = Duration(minutes: 3);

/// The passenger's trip in real time (founder, 15 December 2026: « Les deux téléphones »). Waiting at his stop, he sees
/// the car by its driver's phone; aboard, his own phone works out the arrival, even when the driver's is off.
class VoyageLivePage extends StatefulWidget {
  const VoyageLivePage({super.key, required this.login, required this.reservation, required this.mapBuilder, required this.readPosition,
      this.every = const Duration(seconds: 20), this.now = DateTime.now, this.car, this.reported = false});
  final LoginFlow login;
  final ReservationView reservation;
  /// The car to look for at the stop (K80); null when it is not known.
  final VoyageCar? car;
  /// He reported a problem on this seat: the money waits for the assistance.
  final bool reported;
  final RideMapBuilder mapBuilder;
  final ReadPosition readPosition;
  final Duration every;
  final DateTime Function() now;
  @override
  State<VoyageLivePage> createState() => _VoyageLivePageState();
}

class _VoyageLivePageState extends State<VoyageLivePage> {
  final _flight = SingleFlight();
  Timer? _timer;
  late ReservationView _reservation = widget.reservation;
  VoyageLive? _live;
  VoyageRoad? _road;
  RidePoint? _here;
  /// The server's clock minus this phone's: an arrival time never depends on a phone set to the wrong hour.
  Duration _clock = Duration.zero;
  bool _lost = false, _gone = false;
  int _reads = 0;

  bool get _aboard => _reservation.state == 'boarded';

  @override
  void initState() {
    super.initState();
    _flight.run(_read);
    _timer = Timer.periodic(widget.every, (_) => _flight.run(_read));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _flight.cancel();
    super.dispose();
  }

  Future<void> _read() async {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (!mounted || _gone || session == null || client == null) return;
    final gateway = widget.login.gateway, own = gateway as VoyageLiveGateway;
    // The phone's own position first asked only once he is aboard: before that, it is nobody's business.
    final hereRead = _aboard ? widget.readPosition() : Future<RidePoint?>.value();
    // The road does not change on the way: read once.
    final roadRead = _road == null ? _readRoad(own, session, client) : Future.value(_road);
    try {
      final live = await own.followVoyage(session, client, _reservation.reservationId);
      // Boarded since the page was opened, or arrived? Read with every third position.
      if (_reads++ % 3 == 2 || _aboard && live.endedAt != null && _reservation.arrival?.state == 'riding') {
        final all = await (gateway as VoyageGateway).myVoyageReservations(session, client);
        _reservation = all.where((r) => r.reservationId == _reservation.reservationId).firstOrNull ?? _reservation;
      }
      if (!mounted) return;
      setState(() {
        _live = live;
        _clock = live.serverTime.difference(widget.now());
        _lost = false;
      });
    } on PhotoProblem catch (problem) {
      if (!mounted) return;
      setState(() {
        if (problem.failure == PhotoFailure.notFound) {
          _gone = true;
          _timer?.cancel();
        } else {
          _lost = true;
        }
      });
    }
    final here = await hereRead, road = await roadRead;
    if (mounted) setState(() { _here = here; _road = road; });
  }

  bool _answering = false;
  String? _answer;
  Future<void> _confirm() async {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (session == null || client == null || !await confirmsArrival(context) || !mounted) return;
    setState(() { _answering = true; _answer = null; });
    try {
      _reservation = await _arrivals(widget.login)!.confirmVoyageArrival(session, client, _reservation.reservationId);
      _answer = tr('Merci ! Ton chauffeur est payé.');
    } on PhotoProblem catch (problem) {
      _answer = voyageProblemText(problem);
    } finally {
      if (mounted) setState(() => _answering = false);
    }
  }

  Future<VoyageRoad?> _readRoad(VoyageLiveGateway own, LoginSession session, String client) async {
    try {
      return await own.voyageRoad(session, client, _reservation.voyageId);
    } on PhotoProblem {
      return null; // without the road, the car still shows; asked again next time
    }
  }

  /// A paid seat, from two hours before the departure as for the driver, whatever the network: the numbers must be there on a
  /// page that could not load. Days ahead, a touch would call the team for a trip that has not begun.
  Widget? _urgency() => !{'confirmed', 'boarded'}.contains(_reservation.state)
          || widget.now().isBefore(_reservation.boardingAt.subtract(const Duration(hours: 2))) ? null
      : _urgencyBar(EmergencyTrip(login: widget.login, kind: 'voyage', reservationId: _reservation.reservationId, known: () => _here));

  @override
  Widget build(BuildContext context) {
    final live = _live, theme = Theme.of(context);
    if (_gone || live == null) {
      return Scaffold(appBar: AppBar(title: Text(tr('Mon voyage'))), bottomNavigationBar: _urgency(),
          body: !_gone && !_lost ? const WakaLoading() : Center(child: Padding(padding: const EdgeInsets.all(24),
              child: Text(_gone ? tr('Ce voyage ne peut plus être suivi.') : tr('Connexion perdue. On réessaie tout seul.'),
                  textAlign: TextAlign.center))));
    }
    final from = live.fromIndex, to = live.toIndex, road = _road;
    final plan = road == null ? null : VoyagePlan(live.stops, road);
    final path = plan?.path(from, to) ?? const <RidePoint>[];
    final reached = live.reachedIndex ?? -1, seen = live.position;
    // « Arrivé à … » said at his stop: the car is there, wherever in the town it waits.
    final told = from > 0 && from < live.timings.length && live.timings[from].arrivedAt != null;
    final waiting = !_aboard && live.onRoad && !told &&
        (reached < from || reached == from && from > 0 && seen != null && plan != null && plan.before(seen, from));
    final approach = waiting && from > 0 ? plan?.path(0, from) ?? const <RidePoint>[] : const <RidePoint>[];
    final car = live.position ?? (_aboard ? _here : null);
    return Scaffold(
      appBar: AppBar(title: Text('${live.stops[from].place} – ${live.stops[to].place}')),
      bottomNavigationBar: _urgency(),
      body: Column(children: [
        if (path.isNotEmpty || car != null)
          Expanded(child: widget.mapBuilder(context, path.isEmpty ? null : path.first, path.isEmpty ? null : path.last, (_) {},
              driver: car, paths: [
                if (approach.isNotEmpty) RidePath.approach(approach),
                if (path.isNotEmpty) RidePath.trip(path, aboard: !waiting, black: theme.colorScheme.primary),
              ])),
        // With large letters or a small phone, the words scroll and the map stays.
        ConstrainedBox(constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.5),
            child: SingleChildScrollView(child: SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  ..._words(theme, live, plan, waiting),
                  if (_reservation.arrival case final arrival? when arrival.state == 'asked' && arrival.confirmable && _arrivals(widget.login) != null)
                    Padding(padding: const EdgeInsets.only(top: 12), child: ArrivalQuestion(arrival: arrival, busy: _answering, onConfirm: _confirm, reported: widget.reported,
                        // The form is with his bookings, where he comes from.
                        onReport: () => Navigator.of(context).pop()))
                  else if (_answer != null)
                    Padding(padding: const EdgeInsets.only(top: 12), child: Semantics(liveRegion: true, child: Text(_answer!))),
                  if (!_aboard && widget.car != null) Padding(padding: const EdgeInsets.only(top: 12), child: VoyageCarCard(car: widget.car!)),
                ]))))),
      ]),
    );
  }

  List<Widget> _words(ThemeData theme, VoyageLive live, VoyagePlan? plan, bool waiting) {
    final soft = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final now = widget.now().add(_clock), to = live.toIndex, from = live.fromIndex;
    Widget title(String text) => Text(text, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700));
    Widget line(String text, {bool strong = false}) =>
        Padding(padding: const EdgeInsets.only(top: 4), child: Text(text, style: strong ? theme.textTheme.titleMedium : soft));
    final lost = [if (_lost) line(tr('Connexion perdue. On réessaie tout seul.'))];

    final town = townCode(live.stops[to].place), here = _here;
    final inTown = here != null && town != null && connectionCity(here.latitude, here.longitude) == town;
    final reached = live.reachedIndex ?? -1;
    final there = _aboard && here != null ? here : live.position;
    final near = there != null && (plan?.at(there, to) ?? false);
    // His own phone knows best; else the car's end of the road, or its last town once it is no longer seen.
    if (!waiting && (_aboard && here != null ? near || inTown && (plan == null || live.endedAt != null)
        : near && reached >= to || live.endedAt != null || live.position == null && reached >= to)) {
      return [title(tr('Arrivé à {place}', {'place': live.stops[to].place})), ...lost];
    }

    // Aboard, this phone is in the car: its own position is the freshest.
    final own = _aboard && here != null, at = own ? here : live.position;
    if (!live.onRoad && !own) {
      final time = plan?.time(from, to);
      return [
        title(tr('Départ prévu {when}', {'when': '${_dayLabel(live.stops[from].plannedAt.toLocal())}, ${_hour(live.stops[from].plannedAt)}'})),
        line(tr('La voiture apparaîtra ici dès que le chauffeur aura démarré le voyage.')),
        if (time != null) line(time.breaks == Duration.zero
            ? tr('Environ {time} de route · {km}', {'time': roadTimeText(time.driving), 'km': _km(time.metres)})
            : tr('Environ {time} de route · {km}, + {breaks} de pauses',
                {'time': roadTimeText(time.driving), 'km': _km(time.metres), 'breaks': roadTimeText(time.breaks)})),
        ...lost,
      ];
    }

    final goal = waiting ? from : to, standing = standingAt(live, plan, to);
    final arrival = at == null ? null
        : plan?.arrival(at, goal, reached: live.reachedIndex, stopped: stoppedSoFar(live), waits: waitsAhead(live, now),
            opens: opensAhead(live, now), standing: standing);
    // Counted from the moment the position was taken: an old one does not push the arrival back.
    final when = arrival?.from(own || live.stillSince != null ? now : live.positionAt ?? now);
    final left = when == null || when.isBefore(now) ? Duration.zero : when.difference(now);
    final place = live.stops[goal].place, age = live.positionAt == null ? null : now.difference(live.positionAt!);
    return [
      if (when != null) ...[
        title(left.inMinutes < 1
            ? (waiting ? tr('La voiture arrive à ton arrêt') : tr('Tu arrives'))
            : waiting ? tr('La voiture arrive dans environ {time}', {'time': roadTimeText(left)})
            : tr('Arrivée dans environ {time}', {'time': roadTimeText(left)})),
        line(tr('Vers {hour} à {place} · encore {km}', {'hour': _hour(left == Duration.zero ? now : when), 'place': place,
          'km': _km(arrival!.metres)}), strong: true),
        if (plan!.road.shortBreaks + plan.road.mealBreaks > 0) line(tr('Les pauses prévues par le chauffeur sont comptées.')),
      ] else ...[
        title(waiting ? tr('La voiture est en route') : tr('En route')),
        line(_expected(live, goal, place), strong: true),
      ],
      if (standing != null)
        line(tr('Escale à {place} : reprise de la route vers {hour}.',
            {'place': live.stops[standing].place, 'hour': voyageHour(live.timings[standing].expectedLeave)})),
      if (live.stillSince != null)
        line(tr('La voiture est à l’arrêt depuis {time}.', {'time': roadTimeText(now.difference(live.stillSince!))})),
      if (own)
        line(tr('Calculé avec la position de ton téléphone.'))
      else if (live.position == null)
        line(tr('La position de la voiture n’arrive plus pour l’instant (réseau). On réessaie tout seul.'))
      else if (age != null && age > _oldPosition)
        line(tr('Dernière position de la voiture : il y a {time}.', {'time': roadTimeText(age)})),
      ...lost,
    ];
  }
}

/// Without the car's position: on a voyage whose times the server keeps, the time it expects from the driver's stopovers,
/// with the planned one beside it when they differ (founder, 22 December 2026); otherwise the driver's own time.
String _expected(VoyageLive live, int goal, String place) {
  if (live.timings.length != live.stops.length) {
    return tr('Arrivée à {place} prévue par le chauffeur vers {hour}', {'place': place, 'hour': _hour(live.stops[goal].plannedAt)});
  }
  final timing = live.timings[goal];
  return timing.expectedArrival.difference(timing.arrivesAt).inMinutes.abs() < 1
      ? tr('Arrivée à {place} vers {at}', {'place': place, 'at': voyageHour(timing.arrivesAt)})
      : tr('Arrivée à {place} vers {at} (prévu {planned})',
          {'place': place, 'at': voyageHour(timing.expectedArrival), 'planned': voyageHour(timing.arrivesAt)});
}

/// « Je repars d’Edéa », « Je repars de Douala ».
String _leaving(String place) => RegExp(r'^[AEIOUÂÉÈÊÎÔÛaeiouâéèêîôû]').hasMatch(place)
    ? tr('Je repars d’{place}', {'place': place}) : tr('Je repars de {place}', {'place': place});

/// The driver's side, on top of his passengers' page: he leaves, his phone sends the car's position, he arrives.
class DriveVoyageCard extends StatefulWidget {
  const DriveVoyageCard({super.key, required this.login, required this.voyage, required this.readPosition, this.beacon, this.now = DateTime.now, this.onPassengers});
  final LoginFlow login;
  final VoyageView voyage;
  /// The list just read at the departure: the page shows the same one.
  final void Function(List<PassengerView> passengers)? onPassengers;
  final ReadPosition readPosition;
  final VoyageBeacon? beacon;
  final DateTime Function() now;
  @override
  State<DriveVoyageCard> createState() => _DriveVoyageCardState();
}

class _DriveVoyageCardState extends State<DriveVoyageCard> {
  late final VoyageBeacon _beacon = widget.beacon ?? VoyageBeacon.instance;
  VoyageLiveGateway get _gateway => widget.login.gateway as VoyageLiveGateway;
  String get _id => widget.voyage.voyageId;
  VoyageLive? _live;
  VoyageRoad? _road;
  String? _message;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _beacon.addListener(_moved);
    _load();
  }

  @override
  void dispose() {
    _beacon.removeListener(_moved);
    super.dispose();
  }

  void _moved() { if (mounted) setState(() {}); }

  Future<void> _call(Future<VoyageLive> Function(LoginSession session, String client) ask) async {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (_busy || session == null || client == null) return;
    _busy = true;
    _message = null;
    _moved();
    try {
      final live = await ask(session, client);
      _live = live;
      if (live.onRoad) {
        _beacon.start(widget.login, live, widget.readPosition);
        _beacon.refresh(live);
      } else if (_beacon.drives(_id)) {
        _beacon.stop();
      }
    } on PhotoProblem catch (problem) {
      _message = problem.failure == PhotoFailure.tooEarly
          ? tr('Tu peux démarrer au plus tôt 30 minutes avant l’heure annoncée.') : voyageMessage(problem.failure);
    } finally {
      _busy = false;
      _moved();
    }
  }

  Future<void> _load() async {
    final session = widget.login.session, client = widget.login.clientInstance;
    await _call((session, client) => _gateway.drivenVoyage(session, client, _id));
    if (!mounted || session == null || client == null) return;
    try {
      final road = await _gateway.voyageRoad(session, client, _id);
      if (mounted) setState(() => _road = road);
    } on PhotoProblem {
      // Without the road there is no arrival time; the rest works.
    }
  }

  /// The paid seats of [stop] whose passengers have not given their code. Without the list (no network), none: nothing
  /// holds him back.
  Future<int> _notBoarded(int stop) async {
    final session = widget.login.session, client = widget.login.clientInstance, gateway = widget.login.gateway;
    var missing = 0;
    if (gateway is VoyageGateway && session != null && client != null) {
      setState(() => _busy = true);
      try {
        final list = await (gateway as VoyageGateway).voyagePassengers(session, client, _id);
        if (mounted) widget.onPassengers?.call(list);
        for (final p in list) {
          if (p.fromIndex == stop && p.state == 'confirmed') missing += p.seats;
        }
      } on PhotoProblem {
        // The departure itself says what is wrong.
      } finally {
        _busy = false;
        _moved();
      }
    }
    return missing;
  }

  /// Founder, 15 December 2026: he is told of the paid passengers of the first stop who have not given their code; he
  /// may still leave. Without the list (no network), nothing holds him back.
  Future<void> _depart() async {
    if (_busy || widget.login.session == null || widget.login.clientInstance == null) return;
    final missing = await _notBoarded(0);
    if (!mounted) return;
    if (missing > 0) {
      final ok = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: Text(tr('Des passagers n’ont pas donné leur code')),
        content: Text(tr('Places payées sans code : {seats}. Demande-le avant de partir : sans lui, tu ne reçois rien. Un passager n’est pas venu ? Démarre le voyage ici, attends 10 min après l’heure prévue, puis déclare-le absent.', {'seats': missing})),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Partir quand même'))),
          FilledButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Demander les codes'))),
        ],
      ));
      if (ok != true || !mounted) return;
    }
    await _call((session, client) => _gateway.departVoyage(session, client, _id));
  }

  /// Founder, 22 December 2026 (« un système qui fait dire au chauffeur quand il quitte et quand il arrive effectivement à
  /// une escale »): the next stopover he has not left, on a voyage whose stopovers have a length; none on one of before.
  /// A stopover the car has gone past (it reached a stop further on, or he spoke at a later one) is over: nothing more is
  /// asked about it (final review, 22 December 2026).
  int? _nextStopover(VoyageLive live) {
    final timings = live.timings, last = widget.voyage.stops.length - 1;
    if (widget.login.gateway is! VoyageTimesGateway || timings.length != last + 1) return null;
    var past = live.reachedIndex ?? 0;
    for (var i = last - 1; i > past; i--) {
      if (timings[i].arrivedAt != null) past = i;
    }
    for (var i = 1; i < last; i++) {
      if (timings[i].waitMinutes > 0 && timings[i].leftAt == null && i >= past) return i;
    }
    return null;
  }

  VoyageTimesGateway get _times => widget.login.gateway as VoyageTimesGateway;

  Future<void> _stopArrived(int stop) => _call((session, client) => _times.voyageStopArrived(session, client, _id, stop));

  /// As at the departure: the paid passengers of this stopover who have not got on are told of; he may still leave.
  Future<void> _stopLeft(int stop) async {
    if (_busy) return;
    final missing = await _notBoarded(stop);
    if (!mounted) return;
    if (missing > 0) {
      final ok = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        content: Text(missing == 1 ? tr('1 passager n’est pas encore monté. Partir quand même ?')
            : tr('{n} passagers ne sont pas encore montés. Partir quand même ?', {'n': missing})),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Partir quand même'))),
          FilledButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Attendre'))),
        ],
      ));
      if (ok != true || !mounted) return;
    }
    await _call((session, client) => _times.voyageStopLeft(session, client, _id, stop));
  }

  Future<void> _arrive() async {
    final ok = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: Text(tr('Terminer le voyage ?')),
      content: Text(tr('Tes passagers ne verront plus ta voiture et ta position sera effacée. Ils confirment leur arrivée et tu reçois le reste de ton argent ; sans réponse ni problème signalé, il arrive 4 h après.')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Continuer la route'))),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Je suis arrivé'))),
      ],
    ));
    if (ok == true && mounted) await _call((session, client) => _gateway.arriveVoyage(session, client, _id));
  }

  @override
  Widget build(BuildContext context) {
    final driving = _beacon.drives(_id), live = driving ? _beacon.live : _live;
    final theme = Theme.of(context), stops = widget.voyage.stops, now = widget.now(), start = stops.first.plannedAt;
    final soft = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final over = now.isAfter(stops.last.plannedAt.add(const Duration(hours: 12)));
    if (over || live == null && _message == null) return const SizedBox.shrink();
    final early = now.isBefore(start.subtract(const Duration(minutes: 30)));
    return Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (driving)
        ..._onRoad(theme, live!, soft)
      else if (live?.endedAt != null) ...[
        Text(tr('Voyage terminé'), style: theme.textTheme.titleMedium),
        Text(tr('Ta position n’est plus partagée.'), style: soft),
        TextButton(onPressed: _busy ? null : _depart, child: Text(tr('Reprendre la route'))),
      ] else ...[
        Text(tr('Arrivée en temps réel'), style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(tr('Au départ, touche « Démarrer le voyage » : tes passagers qui ont payé voient ta voiture et l’heure d’arrivée. Garde Ouimoon ouvert pendant la route.'), style: soft),
        const SizedBox(height: 10),
        FilledButton.icon(onPressed: _busy || early ? null : _depart, icon: const Icon(Icons.directions_car_filled_outlined),
            label: Text(tr('Démarrer le voyage'))),
        if (early)
          Padding(padding: const EdgeInsets.only(top: 6),
              child: Text(tr('Possible 30 minutes avant le départ ({hour}).', {'hour': _hour(start)}), style: theme.textTheme.bodySmall)),
      ],
      if (_message != null)
        Padding(padding: const EdgeInsets.only(top: 8), child: Semantics(liveRegion: true, child: Text(_message!))),
    ])));
  }

  List<Widget> _onRoad(ThemeData theme, VoyageLive live, TextStyle? soft) {
    final stops = widget.voyage.stops, road = _road;
    // The next town to reach: the first one is where he leaves from.
    final goal = math.min(math.max((live.reachedIndex ?? 0) + 1, 1), stops.length - 1);
    final arrival = live.position == null || road == null ? null
        : VoyagePlan(stops, road).arrival(live.position!, goal, reached: live.reachedIndex, stopped: stoppedSoFar(live),
            waits: waitsAhead(live, live.serverTime), opens: opensAhead(live, live.serverTime),
            standing: standingAt(live, VoyagePlan(stops, road), goal));
    final next = _nextStopover(live), at = next == null ? null : live.timings[next];
    return [
      Text(tr('Tu es en route'), style: theme.textTheme.titleMedium),
      if (at?.arrivedAt != null)
        Text(tr('Escale à {place} : reprise de la route vers {hour}.', {'place': stops[next!].place, 'hour': voyageHour(at!.expectedLeave)}),
            style: theme.textTheme.bodyLarge)
      else if (arrival != null)
        Text(tr('{place} dans environ {time} (vers {hour})', {'place': stops[goal].place, 'time': roadTimeText(arrival.left),
          'hour': _hour(arrival.from(live.serverTime))}), style: theme.textTheme.bodyLarge),
      Text(switch (_beacon.problem) {
        BeaconProblem.noPosition => tr('La position de ton téléphone est introuvable : active la localisation, sinon tes passagers ne te voient pas.'),
        BeaconProblem.noNetwork => tr('Pas de réseau : ta position repartira dès qu’il revient.'),
        null => tr('Tes passagers qui ont payé voient ta voiture. Garde Ouimoon ouvert pendant la route.'),
      }, style: soft),
      const SizedBox(height: 10),
      if (next == null)
        OutlinedButton.icon(onPressed: _busy ? null : _arrive, icon: const Icon(Icons.flag_outlined), label: Text(tr('Je suis arrivé')))
      else if (at!.arrivedAt == null)
        FilledButton.icon(onPressed: _busy ? null : () => _stopArrived(next), icon: const Icon(Icons.place_outlined),
            label: Text(tr('Arrivé à {place}', {'place': stops[next].place})))
      else
        FilledButton.icon(onPressed: _busy ? null : () => _stopLeft(next), icon: const Icon(Icons.directions_car_filled_outlined),
            label: Text(_leaving(stops[next].place))),
    ];
  }
}
