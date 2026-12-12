import 'package:flutter/material.dart';
import '../../../core/app_variant.dart';
import '../../../core/presentation/ouimoon_photo.dart';
import '../../../core/presentation/waka_theme.dart';

import '../../../core/presentation/waka_page.dart';

import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/payment_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../identity/data/voyage_models.dart';
import '../../identity/data/voyage_request_models.dart';
import '../../incidents/presentation/incident_forms.dart';
import '../../payments/presentation/pay_dialog.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/boarding_qr.dart';

typedef PickDateTime = Future<DateTime?> Function(BuildContext context);

Future<DateTime?> pickWithDialogs(BuildContext context) async {
  final now = DateTime.now();
  final day = await showDatePicker(context: context, firstDate: now, lastDate: now.add(const Duration(days: 60)), initialDate: now);
  if (day == null || !context.mounted) return null;
  final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(now));
  if (time == null) return null;
  return DateTime(day.year, day.month, day.day, time.hour, time.minute);
}

String _when(DateTime value) => value.toLocal().toString().substring(0, 16);
String _hour(DateTime value) => value.toLocal().toString().substring(11, 16);
/// The trip time between two stops, from the times the driver planned (founder, 11 December 2026: « le temps de
/// trajet »): « 45 min », « 4 h », « 4 h 30 ».
String tripTime(DateTime from, DateTime to) {
  final minutes = to.difference(from).inMinutes;
  if (minutes < 60) return '${minutes < 1 ? 1 : minutes} min';
  final h = minutes ~/ 60, m = minutes % 60;
  return m == 0 ? '$h h' : '$h h ${m.toString().padLeft(2, '0')}';
}
List<String> get _weekdays => [tr('lun.'), tr('mar.'), tr('mer.'), tr('jeu.'), tr('ven.'), tr('sam.'), tr('dim.')];
/// « Aujourd'hui », « Demain », or the day and its date (« sam. 15 »).
String _dayLabel(DateTime day) {
  final today = DateTime.now();
  final start = DateTime(today.year, today.month, today.day);
  final d = DateTime(day.year, day.month, day.day);
  final gap = d.difference(start).inDays;
  return gap == 0 ? tr('Aujourd’hui') : gap == 1 ? tr('Demain') : '${_weekdays[d.weekday - 1]} ${d.day}';
}
String _route(VoyageView v) => v.stops.map((s) => s.place).join(' – ');

String voyageMessage(PhotoFailure failure) => switch (failure) {
  PhotoFailure.denied => tr('La session est refusée. Reconnecte-toi.'),
  PhotoFailure.driverNotAllowed => tr('Seul un chauffeur approuvé, avec ses pièces valables, peut publier un voyage.'),
  PhotoFailure.notEnoughSeats => tr('Il ne reste plus assez de places sur ce trajet.'),
  PhotoFailure.ownVoyage => tr('Tu ne peux pas réserver ton propre voyage.'),
  PhotoFailure.departed => tr('Ce départ est déjà passé.'),
  PhotoFailure.tooManySeats => tr('Ton véhicule approuvé ne propose pas autant de places.'),
  PhotoFailure.wrongCode => tr('Ce code ne correspond à aucun passager de ce voyage.'),
  PhotoFailure.notPaid => tr('Cette réservation n’est pas encore payée : le passager ne peut pas embarquer.'),
  PhotoFailure.tooEarly => tr('Un passager ne peut être déclaré absent qu’après l’heure de départ prévue.'),
  PhotoFailure.boardingLocked => tr('Trop de codes erronés : l’embarquement de ce voyage est bloqué. Contacte l’assistance Ouimoon.'),
  PhotoFailure.notFound => tr('Ce voyage n’est plus disponible.'),
  PhotoFailure.keyReused => tr('Cette demande ne correspond plus au serveur. Recommence.'),
  PhotoFailure.unavailable => tr('Les voyages sont momentanément indisponibles. Réessaie plus tard.'),
  PhotoFailure.uncertain => tr('La réponse n’est pas arrivée. Réessaie : la même demande sera renvoyée, sans doublon.'),
  _ => tr('Demande refusée : vérifie les informations saisies.'),
};

/// « Voyage » : intercity trips. A reservation is paid within three minutes (R14), by Mobile Money or from the WAKA credit.
class VoyagesPage extends StatefulWidget {
  const VoyagesPage({super.key, required this.login, this.pickDateTime = pickWithDialogs, this.pollEvery = const Duration(seconds: 4)});
  final LoginFlow login;
  final PickDateTime pickDateTime;
  final Duration? pollEvery;
  @override
  State<VoyagesPage> createState() => _VoyagesPageState();
}

class _VoyagesPageState extends State<VoyagesPage> {
  VoyageGateway get _gateway => widget.login.gateway as VoyageGateway;
  List<VoyageView>? _upcoming, _mine;
  List<ReservationView>? _reservations;
  List<IncidentView>? _incidents;
  /// The client's own intercity requests (founder, 4 and 5 December 2026); null without the feature or unread.
  List<VoyageRequestView>? _requests;
  String? _message;
  bool _busy = false;
  /// Same request after a lost answer: same key, so the server never records it twice.
  final Map<String, String> _keys = {};
  /// Publishing a trip needs an approved driver account (the server refuses anyone else): only then the « Mes voyages »
  /// tab appears. A private driver whose subscription is due still publishes trips (R12: no subscription for them).
  bool _driver = false;
  /// The search of the « Trouver » tab: departure, arrival (parts of a stop name) and the day (null: every day).
  final _fromText = TextEditingController(), _toText = TextEditingController();
  DateTime? _day;

  @override
  void dispose() {
    _fromText.dispose();
    _toText.dispose();
    super.dispose();
  }
  static const _publishing = {'active', 'provisional', 'subscription_required'};

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  (LoginSession, String) _context() {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (!widget.login.confirmedNow || session == null || client == null) throw const PhotoProblem(PhotoFailure.invalid);
    return (session, client);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      await action();
    } on PhotoProblem catch (problem) {
      if (mounted) setState(() => _message = voyageMessage(problem.failure));
      if (problem.failure == PhotoFailure.denied) await widget.login.checkAccount();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() => _run(_load);

  Future<void> _load() async {
    final (session, client) = _context();
    final gateway = widget.login.gateway;
    Future<bool> publisher() async {
      if (gateway is! DriverAccessGateway) return false;
      try {
        return _publishing.contains((await (gateway as DriverAccessGateway).driverAccess(session, client)).access);
      } on PhotoProblem {
        return false; // unknown access: nothing to publish rather than a refused form
      }
    }
    Future<List<VoyageRequestView>?> asked() async {
      if (gateway is! VoyageRequestGateway) return null;
      try {
        return await (gateway as VoyageRequestGateway).myVoyageRequests(session, client);
      } on PhotoProblem {
        return null; // the voyages still show; the requests are read again at the next refresh
      }
    }
    // All the reads at once: on a slow network one wait instead of five in a row. Only the driver's own trips wait
    // for the answer that says whether this account publishes.
    final upcomingRead = _gateway.upcomingVoyages(session, client), reservationsRead = _gateway.myVoyageReservations(session, client),
        driverRead = publisher(), incidentsRead = _gateway.myIncidents(session, client), requestsRead = asked();
    await Future.wait<Object?>([upcomingRead, reservationsRead, driverRead, incidentsRead, requestsRead]);
    final upcoming = await upcomingRead, reservations = await reservationsRead, driver = await driverRead,
        incidents = await incidentsRead, requests = await requestsRead;
    final mine = driver ? await _gateway.myVoyages(session, client) : const <VoyageView>[];
    if (mounted) {
      setState(() {
        _upcoming = upcoming; _reservations = reservations; _mine = mine; _incidents = incidents; _driver = driver;
        _requests = requests;
      });
    }
  }

  Future<void> _openRequest() async {
    final asked = await Navigator.of(context).push<(String, String, DateTime, int)>(MaterialPageRoute(
        builder: (_) => VoyageRequestPage(fromPlace: _fromText.text.trim(), toPlace: _toText.text.trim())));
    if (asked == null) return;
    final (from, to, day, seats) = asked;
    await _run(() async {
      final (session, client) = _context();
      final request = 'request:$from:$to:${requestDay(day)}:$seats';
      final made = await (widget.login.gateway as VoyageRequestGateway)
          .requestVoyage(session, client, _key(request), from, to, day, seats);
      _keys.remove(request);
      _message = made.driversAlerted == 0
          ? tr('Demande publiée. Aucun chauffeur ne fait encore ce trajet : on te prévient dès qu’un voyage y répond.')
          : tr('Demande publiée : {driversAlerted} chauffeur(s) qui font ce trajet sont prévenus. On te prévient dès qu’un voyage y répond.', {'driversAlerted': made.driversAlerted});
      await _load();
    });
  }

  Future<void> _cancelRequest(VoyageRequestView request) => _run(() async {
    final (session, client) = _context();
    await (widget.login.gateway as VoyageRequestGateway).cancelVoyageRequest(session, client, request.requestId);
    _message = tr('Demande annulée.');
    await _load();
  });

  String _key(String request) => _keys.putIfAbsent(request, randomLoginId);

  Future<void> _reserve(VoyageView voyage, int from, int to, int seats) => _run(() async {
    final (session, client) = _context();
    final request = 'reserve:${voyage.voyageId}:$from:$to:$seats';
    final reservation = await _gateway.reserveVoyage(session, client, _key(request), voyage.voyageId, from, to, seats);
    _keys.remove(request);
    _message = tr('Réservation enregistrée : {totalXaf} F. Tes places sont gardées 3 minutes : paie maintenant.', {'totalXaf': reservation.totalXaf});
    await _load();
    if (mounted && widget.login.gateway is PaymentGateway) await _pay(reservation.reservationId, reservation.totalXaf, reload: false);
  });

  Future<void> _pay(String reservationId, int amount, {bool reload = true}) async {
    final payment = await showDialog<PaymentView>(context: context, barrierDismissible: false, builder: (_) => PayDialog(
        login: widget.login, purpose: 'voyage', targetId: reservationId, amountXaf: amount, title: tr('Payer mes places'),
        pollEvery: widget.pollEvery));
    if (payment != null && payment.state == 'succeeded' && payment.applied) {
      _message = tr('Places payées : ton code d’embarquement est actif.');
    }
    if (reload) {
      await _run(_load);
    } else {
      await _load();
    }
  }

  Future<void> _cancelReservation(ReservationView reservation) => _run(() async {
    final (session, client) = _context();
    final result = await _gateway.cancelVoyageReservation(session, client, reservation.reservationId);
    _message = result.refundXaf == null
        ? tr('Réservation annulée.')
        : tr('Réservation annulée : {refundXaf} F remboursés (frais {feePercent} %).', {'refundXaf': result.refundXaf, 'feePercent': result.feePercent});
    await _load();
  });

  Future<void> _cancelVoyage(VoyageView voyage) => _run(() async {
    final (session, client) = _context();
    await _gateway.cancelVoyage(session, client, voyage.voyageId, 'DRIVER_CANCELLED');
    _message = tr('Voyage annulé : chaque passager est remboursé en entier.');
    await _load();
  });

  Future<bool> _publish(List<VoyageStop> stops, int seats, Map<String, int> prices) async {
    var published = false;
    await _run(() async {
    final (session, client) = _context();
    final request = 'publish:${stops.map((s) => '${s.place}@${s.plannedAt.toIso8601String()}').join('|')}:$seats:$prices';
    await _gateway.publishVoyage(session, client, _key(request), stops, seats, prices);
    _keys.remove(request);
      _message = tr('Voyage publié.');
      published = true;
      await _load();
    });
    return published;
  }

  /// A list that could not be read says so and offers to try again, instead of an endless loading wheel.
  Widget _notLoaded() => Center(child: Padding(
    padding: const EdgeInsets.all(24),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Text(tr('Cette liste n’a pas pu être lue. Vérifie ta connexion puis réessaie.'), textAlign: TextAlign.center),
      const SizedBox(height: 12),
      OutlinedButton(onPressed: _refresh, child: Text(tr('Réessayer'))),
    ]),
  ));

  @override
  Widget build(BuildContext context) {
    // Each phone app keeps its own side (founder, 6 December 2026): booking in Ouimoon, publishing in Ouimoon Chauffeur.
    final variant = appVariant;
    final booking = variant.rides, publishing = variant.drives && (_driver || variant == AppVariant.driver);
    final tabs = <(String, Widget Function())>[
      if (booking) ('Trouver', _find),
      if (booking) (tr('Mes réservations'), _myReservations),
      if (publishing) (tr('Mes voyages'), _driver ? _myVoyages : _notYetDriver),
      ('Incidents', _myIncidents),
    ];
    return DefaultTabController(
      key: ValueKey((_driver, variant)),
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr('Voyages')),
          actions: [IconButton(tooltip: tr('Actualiser'), onPressed: _busy ? null : _refresh, icon: const Icon(Icons.refresh))],
          bottom: TabBar(isScrollable: true, tabs: [for (final (label, _) in tabs) Tab(text: label)]),
        ),
        body: Column(children: [
          BusyNotice(busy: _busy),
          if (_message != null)
            Padding(padding: const EdgeInsets.all(12), child: Semantics(liveRegion: true, child: Text(_message!))),
          Expanded(child: TabBarView(children: [for (final (_, page) in tabs) page()])),
        ]),
      ),
    );
  }

  /// The driver app before the file is accepted: publishing a trip waits for it.
  Widget _notYetDriver() => ListView(padding: const EdgeInsets.fromLTRB(16, 24, 16, 24), children: [
    Text(tr('Publier un voyage'), style: Theme.of(context).textTheme.titleMedium),
    const SizedBox(height: 8),
    Text(tr('Tu pourras publier tes voyages dès que ton dossier chauffeur sera accepté. Complète-le depuis l’onglet Conduire.')),
  ]);

  /// Step 6 of the redesign: where from, where to, which day, then simple cards; one opens the trip.
  Widget _find() {
    final voyages = _upcoming;
    if (voyages == null) return _busy ? const WakaLoading() : _notLoaded();
    final from = _fromText.text.trim().toLowerCase(), to = _toText.text.trim().toLowerCase();
    // The stops a trip serves for this search: the first one matching the departure, a later one matching the arrival.
    (int, int)? section(VoyageView v) {
      final a = from.isEmpty ? 0 : v.stops.indexWhere((st) => st.place.toLowerCase().contains(from));
      if (a < 0 || a == v.stops.length - 1) return null;
      var b = v.stops.length - 1;
      if (to.isNotEmpty) {
        b = -1;
        for (var i = a + 1; i < v.stops.length; i++) {
          if (v.stops[i].place.toLowerCase().contains(to)) { b = i; break; }
        }
      }
      return b < 0 ? null : (a, b);
    }
    DateTime dayOf(DateTime t) { final l = t.toLocal(); return DateTime(l.year, l.month, l.day); }
    final days = {for (final v in voyages) dayOf(v.stops.first.plannedAt)}.toList()..sort();
    final shown = [
      for (final v in voyages)
        if (section(v) != null && (_day == null || dayOf(v.stops.first.plannedAt) == _day)) (v, section(v)!),
    ];
    final theme = Theme.of(context);
    InputDecoration field(String hint, IconData icon) => InputDecoration(hintText: hint, prefixIcon: Icon(icon), filled: true,
        fillColor: theme.colorScheme.surfaceContainerHigh,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(OuimoonRadius.small), borderSide: BorderSide.none));
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
      OuimoonPhoto('route-yaounde.webp', height: 132, alignment: Alignment(0, 0.2),
          caption: tr('Voyage d’une ville à l’autre, place par place')),
      const SizedBox(height: 14),
      TextField(controller: _fromText, onChanged: (_) => setState(() {}), decoration: field(tr('Départ'), Icons.trip_origin)),
      const SizedBox(height: 8),
      TextField(controller: _toText, onChanged: (_) => setState(() {}), decoration: field(tr('Arrivée'), Icons.place_outlined)),
      const SizedBox(height: 10),
      if (days.length > 1)
        Wrap(spacing: 8, children: [
          ChoiceChip(label: Text(tr('Tous')), selected: _day == null, onSelected: (_) => setState(() => _day = null)),
          for (final d in days)
            ChoiceChip(label: Text(_dayLabel(d)), selected: _day == d, onSelected: (_) => setState(() => _day = d)),
        ]),
      const SizedBox(height: 8),
      if (shown.isEmpty)
        Padding(padding: const EdgeInsets.only(top: 32), child: Center(child: Text(voyages.isEmpty
            ? tr('Aucun voyage à venir pour l’instant.') : tr('Aucun voyage pour cette recherche.')))),
      if (widget.login.gateway is VoyageRequestGateway) ...[
        if (shown.isEmpty) const SizedBox(height: 20),
        _askCard(theme, shown.isEmpty),
      ],
      for (final (v, (a, b)) in shown)
        Card(child: InkWell(
          borderRadius: BorderRadius.circular(OuimoonRadius.medium),
          onTap: _busy ? null : () => _openReservation(v, from: a, to: b),
          child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(_route(v), style: theme.textTheme.bodySmall),
            const SizedBox(height: 4),
            Row(children: [
              Expanded(child: Text('${_dayLabel(v.stops[a].plannedAt.toLocal())} · ${_hour(v.stops[a].plannedAt)} – ${_hour(v.stops[b].plannedAt)} · ${tripTime(v.stops[a].plannedAt, v.stops[b].plannedAt)}',
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
              Text('${v.prices['$a-$b']} F', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            ]),
            Text([
              ?v.driverFirstName,
              ?v.vehicle,
              '${v.availableSeats['$a-$b'] ?? 0} place(s)',
            ].join(' · '), style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ])),
        )),
    ]);
  }

  /// Nothing that suits: the client says where, when and how many; the drivers of that trip are told (prices stay theirs).
  Widget _askCard(ThemeData theme, bool nothingFound) {
    final open = [for (final r in _requests ?? const <VoyageRequestView>[]) if (r.open) r];
    return Padding(padding: const EdgeInsets.only(top: 8), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(nothingFound ? tr('Personne ne fait encore ce voyage ?') : tr('Pas de voyage qui te convient ?'), style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(tr('Publie ta demande : les chauffeurs qui font ce trajet sont prévenus, et toi aussi dès qu’un voyage y répond.'),
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 12),
        OutlinedButton.icon(onPressed: _busy ? null : _openRequest, icon: const Icon(Icons.campaign_outlined),
            label: Text(tr('Publier une demande'))),
      ]))),
      if (open.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text(tr('Mes demandes'), style: theme.textTheme.titleMedium),
        for (final r in open)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.campaign_outlined),
            title: Text('${r.fromPlace} → ${r.toPlace}'),
            subtitle: Text('${_dayLabel(r.travelDay)} · ${tr('{seats} place(s)', {'seats': r.seats})} · '
                '${r.driversAlerted == 0 ? tr('en attente d’un chauffeur') : tr('{count} chauffeur(s) prévenu(s)', {'count': r.driversAlerted})}'),
            trailing: TextButton(onPressed: _busy ? null : () => _cancelRequest(r), child: Text(tr('Annuler'))),
          ),
      ],
    ]));
  }

  Future<void> _openReservation(VoyageView voyage, {int from = 0, int? to}) async {
    final choice = await Navigator.of(context).push<(int, int, int)>(MaterialPageRoute(
        builder: (_) => _VoyageDetailPage(voyage: voyage, from: from, to: to ?? voyage.stops.length - 1)));
    if (choice != null) await _reserve(voyage, choice.$1, choice.$2, choice.$3);
  }

  Widget _myReservations() {
    final reservations = _reservations;
    if (reservations == null) return _busy ? const WakaLoading() : _notLoaded();
    if (reservations.isEmpty) return Center(child: Text(tr('Aucune réservation.')));
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
      for (final r in reservations)
        Card(child: ListTile(
          title: Text(tr('{seats} place(s) · {totalXaf} F · {v1}', {'seats': r.seats, 'totalXaf': r.totalXaf, 'v1': _stateLabel(r.state)})),
          subtitle: Text(tr('Embarquement prévu {when}', {'when': _when(r.boardingAt)}) +
              (r.refundXaf == null || r.state == 'boarded' ? ''
                  : tr(' · remboursé {refundXaf} F (frais {feePercent} %)', {'refundXaf': r.refundXaf, 'feePercent': r.feePercent})) +
              (r.boardingCode == null ? ''
                  : '\n${tr('Code d’embarquement : {code} – à donner au chauffeur au départ, à personne d’autre.', {'code': r.boardingCode})}')),
          trailing: Wrap(spacing: 4, children: [
            // Founder, 12 December 2026: the driver scans it at the departure.
            if (r.boardingCode != null && r.state == 'confirmed')
              IconButton(tooltip: tr('Montrer mon QR code'), icon: const Icon(Icons.qr_code_2),
                  onPressed: () => showBoardingQr(context, reservationId: r.reservationId, code: r.boardingCode!)),
            if (r.state == 'awaiting_payment' && widget.login.gateway is PaymentGateway)
              FilledButton(onPressed: _busy ? null : () => _pay(r.reservationId, r.totalXaf), child: Text(tr('Payer'))),
            TextButton(onPressed: _busy ? null : () => _report(r.reservationId), child: Text(tr('Signaler'))),
            if ({'awaiting_payment', 'confirmed'}.contains(r.state))
              TextButton(onPressed: _busy ? null : () => _confirmCancel(r), child: Text(tr('Annuler'))),
          ]),
        )),
    ]);
  }

  /// The quick form shared with city rides (contract E1); the payment is contested from Activité only.
  Future<void> _report(String reservationId) async {
    final sent = await showQuickReport(context, categories: voyageReportCategories, send: (category, text) async {
      final (session, client) = _context();
      final request = 'incident:$reservationId:$category:$text';
      final view = await _gateway.reportIncident(session, client, _key(request), reservationId, category, text);
      _keys.remove(request);
      return view;
    });
    if (sent == null || !mounted) return;
    await _run(() async {
      _message = reportSentText(sent.$1, sent.$2);
      await _load();
    });
  }

  Future<void> _answer(IncidentView incident, String kind) async {
    final text = await showDialog<String>(context: context, builder: (_) => IncidentTextDialog(
        title: kind == 'contest' ? tr('Contester la décision') : tr('Répondre')));
    if (text == null) return;
    await _run(() async {
      final (session, client) = _context();
      final request = 'message:${incident.incidentId}:$kind:$text';
      try {
        await _gateway.incidentMessage(session, client, _key(request), incident.incidentId, kind, text);
      } on PhotoProblem catch (problem) {
        // Review 8, M-1: closed since the page was read. Read again, the card shows it; the words say which closing.
        if (problem.code == 'DECISION_FINAL') {
          await _load();
          final fresh = _incidents?.where((i) => i.incidentId == incident.incidentId).firstOrNull;
          _message = fresh != null && fresh.decisionFinal ? incidentFinalText(fresh) : incidentFinalAnyText;
          return;
        }
        // Second review of 6 December 2026 (L-5): 20 messages per person on an incident; the words of the follow-up.
        // Review 7, H1: a message too long (TEXT_TOO_LONG) has its own words too.
        if (problem.code != 'MESSAGE_LIMIT_REACHED' && problem.code != 'TEXT_TOO_LONG') rethrow;
        _message = incidentRefusalText(problem);
        return;
      }
      _keys.remove(request);
      _message = kind == 'contest' ? tr('Contestation envoyée : l’examen est rouvert.') : tr('Réponse envoyée.');
      await _load();
    });
  }

  /// Every incident of the account, voyages and city rides together (GET /api/v1/me/incidents).
  Widget _myIncidents() {
    final incidents = _incidents;
    if (incidents == null) return _busy ? const WakaLoading() : _notLoaded();
    if (incidents.isEmpty) return Center(child: Text(tr('Aucun incident.')));
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
      for (final i in incidents) IncidentCard(incident: i, busy: _busy, onAnswer: _answer),
    ]);
  }

  Future<void> _confirmCancel(ReservationView r) async {
    final ok = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: Text(tr('Annuler cette réservation ?')),
      content: Text(tr('Gratuit jusqu’à 12 h avant le départ. Ensuite, 15 % du prix sont retenus, et 30 % à moins de 3 h.')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Garder'))),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Annuler la réservation'))),
      ],
    ));
    if (ok == true) await _cancelReservation(r);
  }

  Widget _myVoyages() {
    final mine = _mine;
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
      FilledButton.icon(
        onPressed: _busy ? null : () => Navigator.of(context).push<void>(MaterialPageRoute<void>(
            builder: (_) => PublishVoyagePage(pickDateTime: widget.pickDateTime, onPublish: _publish, loadMaxSeats: () {
              final (session, client) = _context();
              return _gateway.driverVoyageSeats(session, client);
            }))),
        icon: const Icon(Icons.add),
        label: Text(tr('Publier un voyage')),
      ),
      const SizedBox(height: 8),
      Text(tr('Aucun abonnement n’est demandé pour les voyages. Ouimoon garde 10 % du prix ; tu es payé à l’embarquement.'),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      const SizedBox(height: 12),
      if (mine != null && mine.isEmpty) Text(tr('Tu n’as publié aucun voyage.')),
      for (final v in mine ?? const <VoyageView>[])
        Card(child: ListTile(
          title: Text(_route(v)),
          subtitle: Text(tr('Départ {when} · trajet {trip} · {state} · {free} place(s) libre(s) sur {seats}', {
            'when': _when(v.stops.first.plannedAt),
            'trip': tripTime(v.stops.first.plannedAt, v.stops.last.plannedAt),
            'state': v.state == 'published' ? tr('publié') : tr('annulé'),
            'free': v.availableSeats['0-${v.stops.length - 1}'],
            'seats': v.seats,
          })),
          trailing: v.state == 'published'
              ? Wrap(spacing: 4, children: [
                  TextButton(onPressed: _busy ? null : () => Navigator.of(context).push<void>(MaterialPageRoute<void>(
                      builder: (_) => PassengersPage(login: widget.login, voyage: v))), child: Text(tr('Passagers'))),
                  TextButton(onPressed: _busy ? null : () => _cancelVoyage(v), child: Text(tr('Annuler'))),
                ])
              : null,
        )),
    ]);
  }

  static String _stateLabel(String state) => switch (state) {
    'awaiting_payment' => tr('en attente de paiement'),
    'expired' => tr('expirée (non payée)'),
    'confirmed' => tr('confirmée'),
    'boarded' => tr('embarqué'),
    'cancelled_by_client' => tr('annulée par toi'),
    'cancelled_by_driver' => tr('annulée par le chauffeur'),
    'no_show' => tr('absent au départ'),
    _ => state,
  };
}

/// One trip: its stops and driver, where to get on and off, how many seats, then one button.
class _VoyageDetailPage extends StatefulWidget {
  const _VoyageDetailPage({required this.voyage, required this.from, required this.to});
  final VoyageView voyage;
  final int from, to;
  @override
  State<_VoyageDetailPage> createState() => _VoyageDetailPageState();
}

class _VoyageDetailPageState extends State<_VoyageDetailPage> {
  late int _from = widget.from, _to = widget.to;
  int _seats = 1;

  @override
  Widget build(BuildContext context) {
    final v = widget.voyage, pair = '$_from-$_to', theme = Theme.of(context);
    final free = v.availableSeats[pair] ?? 0, price = v.prices[pair];
    if (_seats > free && free > 0) _seats = free;
    return Scaffold(
      appBar: AppBar(title: Text('${v.stops[_from].place} – ${v.stops[_to].place}')),
      body: SafeArea(child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 24), children: [
        Text(tr('{v1} · départ {v2} · arrivée vers {v3} · trajet {v4}', {'v1': _dayLabel(v.stops[_from].plannedAt.toLocal()), 'v2': _hour(v.stops[_from].plannedAt), 'v3': _hour(v.stops[_to].plannedAt), 'v4': tripTime(v.stops[_from].plannedAt, v.stops[_to].plannedAt)}),
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 12),
        Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (v.driverFirstName != null || v.vehicle != null)
            Text([?v.driverFirstName, ?v.vehicle].join(' · '), style: theme.textTheme.titleMedium),
          Text(tr('Arrêts : {v1}', {'v1': _route(v)}), style: theme.textTheme.bodyMedium),
        ]))),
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
        const SizedBox(height: 4),
        Text(tr('Annulation gratuite jusqu’à 12 h avant le départ.'), style: theme.textTheme.bodySmall),
        const SizedBox(height: 20),
        FilledButton(onPressed: free == 0 ? null : () => Navigator.pop(context, (_from, _to, _seats)),
            child: Text(free == 0 ? 'Complet' : tr('Réserver · {v1} F', {'v1': price! * _seats}))),
      ])),
    );
  }
}

/// A client's request: two towns, a day within 60 days, 1 to 5 seats. Returns them, or nothing if the client goes back.
class VoyageRequestPage extends StatefulWidget {
  const VoyageRequestPage({super.key, this.fromPlace = '', this.toPlace = '', this.today});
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
        FilledButton(onPressed: _ready ? () => Navigator.pop(context, (_from.text.trim(), _to.text.trim(), _day, _seats)) : null,
            child: Text(tr('Publier ma demande'))),
        const SizedBox(height: 8),
        Text(tr('Ta demande reste visible jusqu’au jour du voyage. Tu peux l’annuler à tout moment.'), style: theme.textTheme.bodySmall),
      ])),
    );
  }
}

/// The driver's listing: stops (departure, stopovers, arrival), seats and a price for every pair of stops.
class PublishVoyagePage extends StatefulWidget {
  const PublishVoyagePage({super.key, required this.pickDateTime, required this.onPublish, this.loadMaxSeats});
  final PickDateTime pickDateTime;
  /// The most seats this driver may offer (founder, 11 December 2026: up to 30 for a minibus or a coach set by the
  /// examiners). Unknown or failed: five, the server deciding in the end.
  final Future<int> Function()? loadMaxSeats;
  /// True once the server accepted the listing; on failure the form stays filled in.
  final Future<bool> Function(List<VoyageStop> stops, int seats, Map<String, int> prices) onPublish;
  @override
  State<PublishVoyagePage> createState() => _PublishVoyagePageState();
}

class _PublishVoyagePageState extends State<PublishVoyagePage> {
  final List<TextEditingController> _places = [TextEditingController(), TextEditingController()];
  final List<DateTime?> _times = [null, null];
  final Map<String, TextEditingController> _prices = {};
  int _seats = 1, _maxSeats = 5;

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
            );
            if (published) navigator.pop();
          },
          child: Text(tr('Publier')),
        ),
      ]),
    );
  }
}

/// The driver's passengers (K27): sections and seats only; boarding with the code the passenger gives.
class PassengersPage extends StatefulWidget {
  const PassengersPage({super.key, required this.login, required this.voyage});
  final LoginFlow login;
  final VoyageView voyage;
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
    if (mounted) setState(() => _passengers = list);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      await action();
    } on PhotoProblem catch (problem) {
      if (mounted) setState(() => _message = voyageMessage(problem.failure));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _board() => _run(() async {
    final session = widget.login.session, client = widget.login.clientInstance;
    final code = _code.text.trim();
    if (session == null || client == null || !RegExp(r'^[0-9]{6}$').hasMatch(code)) {
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    final passenger = await _gateway.boardPassenger(session, client, widget.voyage.voyageId, code);
    _code.clear();
    _message = tr('Passager embarqué : {seats} place(s). Tu recevras {driverXaf} F.', {'seats': passenger.seats, 'driverXaf': passenger.driverXaf});
    await _load();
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

  Future<void> _noShow(PassengerView p) => _run(() async {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (session == null || client == null) throw const PhotoProblem(PhotoFailure.invalid);
    final result = await _gateway.markNoShow(session, client, widget.voyage.voyageId, p.reservationId);
    _message = tr('Passager déclaré absent : 30 % retenus, {driverXaf} F pour toi, le reste lui est remboursé.', {'driverXaf': result.driverXaf});
    await _load();
  });

  String _section(PassengerView p) => '${widget.voyage.stops[p.fromIndex].place} – ${widget.voyage.stops[p.toIndex].place}';

  @override
  Widget build(BuildContext context) {
    final passengers = _passengers;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Passagers'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(_route(widget.voyage), style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Text(tr('Au départ, demande à chaque passager son code à 6 chiffres. Seul un passager qui a payé peut embarquer.')),
        const SizedBox(height: 8),
        // Founder, 12 December 2026: scanning the passenger's QR code is the quick way; the code stays for the others.
        FilledButton.icon(onPressed: _busy ? null : _scan, icon: const Icon(Icons.qr_code_scanner), label: Text(tr('Scanner le QR code'))),
        const SizedBox(height: 8),
        TextField(controller: _code, keyboardType: TextInputType.number, maxLength: 6,
            decoration: InputDecoration(labelText: tr('Code du passager'))),
        OutlinedButton(onPressed: _busy ? null : _board, child: Text(tr('Embarquer'))),
        BusyNotice(busy: _busy),
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 12),
            child: Semantics(liveRegion: true, child: Text(_message!))),
        const Divider(height: 32),
        if (passengers == null) const WakaLoading(),
        if (passengers != null && passengers.isEmpty) Text(tr('Aucun passager pour l’instant.')),
        for (final p in passengers ?? const <PassengerView>[])
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('{v1} · {seats} place(s)', {'v1': _section(p), 'seats': p.seats})),
            subtitle: Text(switch (p.state) {
              'awaiting_payment' => tr('En attente de paiement'),
              'confirmed' => tr('Payé, à embarquer'),
              'no_show' => tr('Absent · {driverXaf} F pour toi', {'driverXaf': p.driverXaf}),
              _ => tr('Embarqué · {driverXaf} F pour toi', {'driverXaf': p.driverXaf}),
            }),
            trailing: p.state == 'confirmed'
                ? TextButton(onPressed: _busy ? null : () => _noShow(p), child: Text(tr('Absent')))
                : null,
          ),
      ]),
    );
  }
}
