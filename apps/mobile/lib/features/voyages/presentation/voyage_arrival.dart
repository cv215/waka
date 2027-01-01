// The arrival both confirm, and where the passengers join the car. Part of voyages_page.dart.
part of 'voyages_page.dart';

VoyageArrivalGateway? _arrivals(LoginFlow login) {
  final gateway = login.gateway;
  return gateway is VoyageArrivalGateway ? gateway as VoyageArrivalGateway : null;
}

String _meetingProblem(PhotoProblem problem) => switch (problem.code) {
  'CONTACT_BLOCKED' => tr('N’écris ni numéro, ni lien, ni adresse e-mail : décris seulement le lieu.'),
  'DEPARTED' => tr('C’est trop tard pour changer cela : le départ est trop proche ou déjà passé.'),
  'RATE_LIMITED' => tr('Tu as déjà changé ce lieu plusieurs fois : il ne peut plus changer.'),
  'NOT_FOUND' => tr('Cette demande n’existe plus. Actualise la page.'),
  _ => voyageMessage(problem.failure),
};

/// What the other one asks, answers or changes shows by itself on a page already open: [read] is told each minute, only while the
/// person looks at this page.
Timer _eachMinute(State state, void Function(int minute) read) {
  var minute = 0;
  return Timer.periodic(const Duration(minutes: 1), (_) {
    minute++;
    final app = WidgetsBinding.instance.lifecycleState;
    if (!state.mounted || app != null && app != AppLifecycleState.resumed) return;
    if (Visibility.of(state.context) && (ModalRoute.of(state.context)?.isCurrent ?? true)) read(minute);
  });
}

/// Words that describe a place; null when the person gave up.
Future<String?> askPlace(BuildContext context, {required String title, required String help, String initial = ''}) =>
    showDialog<String>(context: context, builder: (_) => _PlaceDialog(title: title, help: help, initial: initial));

class _PlaceDialog extends StatefulWidget {
  const _PlaceDialog({required this.title, required this.help, required this.initial});
  final String title, help, initial;
  @override
  State<_PlaceDialog> createState() => _PlaceDialogState();
}

class _PlaceDialogState extends State<_PlaceDialog> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.title),
    content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(widget.help),
      const SizedBox(height: 12),
      TextField(controller: _text, autofocus: true, maxLength: 160, minLines: 1, maxLines: 3, textCapitalization: TextCapitalization.sentences,
          onChanged: (_) => setState(() {}), decoration: InputDecoration(labelText: tr('Lieu exact'))),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Retour'))),
      FilledButton(onPressed: _text.text.trim().runes.length < 3 ? null : () => Navigator.pop(context, _text.text.trim()), child: Text(tr('Envoyer'))),
    ],
  );
}

/// Founder, 22 December 2026 (« Le passager doit aussi confirmer l'arrivée »): his answer pays the driver; a problem said
/// first keeps the money for the assistance.
class ArrivalQuestion extends StatelessWidget {
  const ArrivalQuestion({super.key, required this.arrival, required this.busy, required this.onConfirm, required this.onReport, this.reported = false});
  final VoyageArrival arrival;
  final bool busy;
  /// He reported a problem: the money waits for the assistance, not for the four hours.
  final bool reported;
  final VoidCallback onConfirm, onReport;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme, due = arrival.dueAt;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('Es-tu bien arrivé ?'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(reported ? tr('Problème signalé : l’argent de ton chauffeur est bloqué, l’assistance décide. Si tout est réglé, dis que tu es arrivé.')
            : due == null ? tr('Ton oui paie ton chauffeur. Un problème ? Signale-le avant.')
            : tr('Ton oui paie ton chauffeur. Sans réponse ni signalement, il est payé {when}.',
                {'when': tr('{day} à {time}', {'day': _dayLabel(due.toLocal()).toLowerCase(), 'time': voyageHour(due)})}),
            style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
        const SizedBox(height: 10),
        FilledButton.icon(onPressed: busy ? null : onConfirm, icon: const Icon(Icons.check), label: Text(tr('Je suis bien arrivé'))),
        if (!reported) TextButton(onPressed: busy ? null : onReport, child: Text(tr('Signaler un problème'))),
      ]),
    );
  }
}

Future<bool> confirmsArrival(BuildContext context) => askBefore(context, title: tr('Tu es bien arrivé ?'),
    text: tr('Ton chauffeur reçoit le reste de son argent tout de suite. Ensuite, tu as encore 48 h pour contester le paiement, dans Activité.'),
    keep: tr('Pas encore'), act: tr('Oui, je suis arrivé'));

/// Under the car of a paid seat: the driver's own words for the meeting place, and « viens me chercher ».
class SeatMeetingCard extends StatefulWidget {
  const SeatMeetingCard({super.key, required this.login, required this.reservationId, this.reads = 0});
  /// A new value reads the meeting again, without closing what the person is writing.
  final int reads;
  final LoginFlow login;
  final String reservationId;
  @override
  State<SeatMeetingCard> createState() => _SeatMeetingCardState();
}

class _SeatMeetingCardState extends State<SeatMeetingCard> {
  SeatMeeting? _meeting;
  String? _message;
  bool _busy = false, _unread = false;
  late final AppLifecycleListener _back;
  late final Timer _again;
  Future<void>? _reading;

  @override
  void initState() {
    super.initState();
    _back = AppLifecycleListener(onResume: _read);
    // He waits for an answer: each minute. Else the meeting place alone may still change.
    _again = _eachMinute(this, (minute) { if (_meeting?.pickup?.state == 'asked' || minute % 5 == 0) _read(); });
    _read();
  }

  @override
  void didUpdateWidget(SeatMeetingCard old) {
    super.didUpdateWidget(old);
    if (old.reads != widget.reads) _read();
  }

  @override
  void dispose() {
    _back.dispose();
    _again.cancel();
    super.dispose();
  }

  Future<void> _read() => _busy ? Future.value() : _reading = _call((gateway, session, client) => gateway.seatMeeting(session, client, widget.reservationId), quiet: true);

  Future<void> _call(Future<SeatMeeting> Function(VoyageArrivalGateway gateway, LoginSession session, String client) ask, {bool quiet = false}) async {
    final gateway = _arrivals(widget.login), session = widget.login.session, client = widget.login.clientInstance;
    // A reading under way never swallows what the person touches.
    if (!quiet) await _reading;
    if (!mounted || _busy || gateway == null || session == null || client == null) return;
    _busy = true;
    if (!quiet) setState(() => _message = null);
    try {
      _meeting = await ask(gateway, session, client);
      _unread = false;
    } on PhotoProblem catch (problem) {
      if (!quiet) _message = _meetingProblem(problem);
      _unread = _meeting == null;
    } finally {
      _busy = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _ask() async {
    final place = await askPlace(context, title: tr('Où venir te chercher ?'),
        help: tr('Quartier, repère, couleur du portail… Seul ton chauffeur le lit, et c’est effacé après ta montée. Il peut accepter ou refuser ; le prix ne change pas.'));
    if (place == null || !mounted) return;
    await _call((gateway, session, client) => gateway.askPickup(session, client, widget.reservationId, place));
  }

  Future<void> _withdraw() async {
    final ok = await askBefore(context, title: tr('Aller au rendez-vous ?'),
        text: tr('Ton chauffeur ne passera plus te chercher : rejoins-le au point de rendez-vous, à l’heure.'), keep: tr('Retour'), act: tr('J’y vais'));
    if (ok && mounted) await _call((gateway, session, client) => gateway.withdrawPickup(session, client, widget.reservationId));
  }

  @override
  Widget build(BuildContext context) {
    final meeting = _meeting;
    if (meeting == null) {
      // Said rather than silent: this is where he must go, or whom he must fetch.
      return !_unread ? const SizedBox.shrink() : Row(children: [
        Expanded(child: Text(tr('Le rendez-vous n’a pas pu être lu.'))),
        TextButton(onPressed: _busy ? null : _read, child: Text(tr('Réessayer'))),
      ]);
    }
    final theme = Theme.of(context), soft = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final pickup = meeting.pickup, state = pickup?.state, strong = theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600);
    return Padding(padding: const EdgeInsets.only(top: 10), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (state == 'accepted') ...[
        Text(tr('Ton chauffeur passe te chercher à {time}', {'time': voyageHour(pickup!.pickupAt!)}), style: strong),
        if (pickup.place != null) Text(pickup.place!, style: soft),
        Text(tr('Donne-lui ton code quand tu montes.'), style: soft),
      ] else if (meeting.place != null) ...[
        Text(tr('Ton chauffeur t’attend ici :'), style: soft),
        Text(meeting.place!, style: strong),
      ],
      if (state == 'asked') ...[
        const SizedBox(height: 6),
        Text(tr('Tu as demandé qu’il passe te chercher : {place}. En attente de sa réponse.', {'place': pickup?.place ?? ''}), style: soft),
      ],
      if (state == 'refused')
        Padding(padding: const EdgeInsets.only(top: 6), child: Text(tr('Il ne peut pas passer te chercher : rejoins-le au rendez-vous.'), style: soft)),
      if (state == 'asked' || state == 'accepted')
        Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: _busy ? null : _withdraw, child: Text(tr('Je vais au rendez-vous'))))
      else if (meeting.askable)
        Padding(padding: const EdgeInsets.only(top: 8), child: OutlinedButton.icon(onPressed: _busy ? null : _ask, icon: const Icon(Icons.home_outlined),
            label: Text(tr('Demander qu’il passe me chercher')))),
      if (_message != null) Padding(padding: const EdgeInsets.only(top: 6), child: Semantics(liveRegion: true, child: Text(_message!))),
    ]));
  }
}

/// The driver's side: where he waits at each stop, and the passengers who ask him to come.
class DriverMeetingsCard extends StatefulWidget {
  const DriverMeetingsCard({super.key, required this.login, required this.voyage, this.pickTime = _pickHour, this.reads = 0});
  /// A new value reads the requests again, without closing what the driver is writing.
  final int reads;
  final LoginFlow login;
  final VoyageView voyage;
  final Future<TimeOfDay?> Function(BuildContext context, TimeOfDay initial) pickTime;
  @override
  State<DriverMeetingsCard> createState() => _DriverMeetingsCardState();
}

Future<TimeOfDay?> _pickHour(BuildContext context, TimeOfDay initial) => showTimePicker(context: context, initialTime: initial,
    helpText: tr('À quelle heure passes-tu ?'),
    builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!));

/// The hour chosen for a pick-up before [boarding]: the same day, or the day before when the car leaves after midnight.
DateTime pickupMoment(TimeOfDay hour, DateTime boarding) {
  final leaves = boarding.toLocal();
  final same = DateTime(leaves.year, leaves.month, leaves.day, hour.hour, hour.minute);
  return same.isAfter(leaves) && leaves.hour < 3 && hour.hour > 12
      ? DateTime(leaves.year, leaves.month, leaves.day - 1, hour.hour, hour.minute) : same;
}

class _DriverMeetingsCardState extends State<DriverMeetingsCard> {
  DriverMeetings? _meetings;
  List<PassengerView> _passengers = const [];
  String? _message;
  bool _busy = false, _unread = false;
  String get _id => widget.voyage.voyageId;
  late final AppLifecycleListener _back;
  late final Timer _again;
  Future<void>? _reading;

  @override
  void initState() {
    super.initState();
    _back = AppLifecycleListener(onResume: _read);
    _again = _eachMinute(this, (_) => _read());
    _read();
  }

  @override
  void didUpdateWidget(DriverMeetingsCard old) {
    super.didUpdateWidget(old);
    if (old.reads != widget.reads) _read();
  }

  @override
  void dispose() {
    _back.dispose();
    _again.cancel();
    super.dispose();
  }

  Future<void> _read() => _busy ? Future.value() : _reading = _call((gateway, session, client) => gateway.driverMeetings(session, client, _id), quiet: true);

  Future<void> _call(Future<DriverMeetings> Function(VoyageArrivalGateway gateway, LoginSession session, String client) ask, {bool quiet = false}) async {
    final gateway = _arrivals(widget.login), session = widget.login.session, client = widget.login.clientInstance;
    // A reading under way never swallows what the person touches.
    if (!quiet) await _reading;
    if (!mounted || _busy || gateway == null || session == null || client == null) return;
    _busy = true;
    if (!quiet) setState(() => _message = null);
    try {
      final meetings = await ask(gateway, session, client);
      // A request of a passenger not read yet: his own stop gives the time before which the driver comes.
      if (meetings.pickups.any((p) => _passengers.every((one) => one.reservationId != p.reservationId))) {
        if (widget.login.gateway case final VoyageGateway voyages) _passengers = await voyages.voyagePassengers(session, client, _id);
      }
      _meetings = meetings;
      _unread = false;
    } on PhotoProblem catch (problem) {
      if (!quiet) _message = _meetingProblem(problem);
      _unread = _meetings == null;
    } finally {
      _busy = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _place(int index, String? before) async {
    final place = await askPlace(context, title: tr('Rendez-vous à {place}', {'place': widget.voyage.stops[index].place}), initial: before ?? '',
        help: tr('Le lieu exact où tu attends tous tes passagers : agence, station, carrefour… Ceux qui ont payé sont prévenus.'));
    if (place == null || !mounted) return;
    await _call((gateway, session, client) => gateway.setMeeting(session, client, _id, index, place));
  }

  DateTime _boards(VoyagePickup pickup) {
    final from = _passengers.where((p) => p.reservationId == pickup.reservationId).firstOrNull?.fromIndex ?? 0;
    return widget.voyage.stops[from].plannedAt;
  }

  Future<void> _accept(VoyagePickup pickup) async {
    final boards = _boards(pickup);
    final hour = await widget.pickTime(context, TimeOfDay.fromDateTime(boards.toLocal().subtract(const Duration(minutes: 30))));
    if (hour == null || !mounted) return;
    final at = pickupMoment(hour, boards);
    if (at.isAfter(boards.toLocal()) || at.isBefore(boards.toLocal().subtract(const Duration(hours: 3))) || at.isBefore(DateTime.now())) {
      setState(() => _message = tr('Choisis une heure à venir, dans les 3 h avant le départ de {time}.', {'time': voyageHour(boards)}));
      return;
    }
    await _call((gateway, session, client) => gateway.answerPickup(session, client, _id, pickup.reservationId, at.toUtc()));
  }

  Future<void> _refuse(VoyagePickup pickup) =>
      _call((gateway, session, client) => gateway.answerPickup(session, client, _id, pickup.reservationId, null));

  @override
  Widget build(BuildContext context) {
    final meetings = _meetings;
    if (meetings == null) {
      // Said rather than silent: this is where he must go, or whom he must fetch.
      return !_unread ? const SizedBox.shrink() : Row(children: [
        Expanded(child: Text(tr('Le rendez-vous n’a pas pu être lu.'))),
        TextButton(onPressed: _busy ? null : _read, child: Text(tr('Réessayer'))),
      ]);
    }
    final theme = Theme.of(context), soft = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final stops = widget.voyage.stops, now = DateTime.now();
    return Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(tr('Où retrouver tes passagers'), style: theme.textTheme.titleMedium),
      for (var i = 0; i < stops.length - 1; i++)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.place_outlined),
          title: Text(meetings.places[i] ?? stops[i].place),
          subtitle: Text(meetings.places[i] == null ? tr('Précise le lieu exact du rendez-vous') : '${stops[i].place} · ${voyageHour(stops[i].plannedAt)}'),
          trailing: now.isAfter(stops[i].plannedAt.add(const Duration(hours: 12))) ? null
              : TextButton(onPressed: _busy ? null : () => _place(i, meetings.places[i]), child: Text(tr(meetings.places[i] == null ? 'Préciser' : 'Changer'))),
        ),
      for (final pickup in meetings.pickups) ...[
        const Divider(),
        if (pickup.state == 'accepted') ...[
          Text(tr('Tu passes chercher un passager à {time}', {'time': voyageHour(pickup.pickupAt!)}), style: theme.textTheme.bodyLarge),
          if (pickup.place != null) Text(pickup.place!, style: soft),
          Text(tr('Demande-lui son code quand il monte.'), style: soft),
        ] else ...[
          Text(tr('Un passager demande que tu passes le chercher'), style: theme.textTheme.bodyLarge),
          if (pickup.place != null) Text(pickup.place!, style: soft),
          const SizedBox(height: 6),
          Wrap(spacing: 8, children: [
            FilledButton(onPressed: _busy ? null : () => _accept(pickup), child: Text(tr('J’accepte'))),
            TextButton(onPressed: _busy ? null : () => _refuse(pickup), child: Text(tr('Je ne peux pas'))),
          ]),
        ],
      ],
      if (_message != null) Padding(padding: const EdgeInsets.only(top: 8), child: Semantics(liveRegion: true, child: Text(_message!))),
    ])));
  }
}

/// The driver sees the money that waits for him, never mixed with what he can spend.
class WaitingMoney extends StatelessWidget {
  const WaitingMoney({super.key, required this.money});
  final VoyageMoney money;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(Icons.lock_outline, size: 20, color: theme.colorScheme.onSurface),
      const SizedBox(width: 10),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('{xaf} F bloqués pour toi', {'xaf': money.totalXaf}), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        Text(tr('Pour {places} à bord : versés quand le passager confirme son arrivée, ou 4 h après s’il ne dit rien.', {'places': seatsText(money.seats)}),
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ])),
    ]);
  }
}
