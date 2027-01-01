import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../../core/app_variant.dart';
import '../../../core/presentation/ask_before.dart';
import '../../../core/presentation/ouimoon_photo.dart';
import '../../../core/presentation/waka_theme.dart';

import '../../../core/presentation/waka_page.dart';

import '../../drivers/presentation/car_seats_page.dart' show openCarSeats;
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/payment_models.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../identity/data/voyage_arrival_models.dart';
import '../../identity/data/voyage_live_models.dart';
import '../../identity/data/voyage_models.dart';
import '../../identity/data/voyage_request_models.dart';
import '../../identity/data/voyage_search_models.dart';
import '../../incidents/application/team_alert.dart';
import '../../incidents/presentation/incident_forms.dart';
import '../../incidents/presentation/urgency_sheet.dart';
import '../../payments/presentation/held_money.dart';
import '../../payments/presentation/pay_dialog.dart';
import '../../payments/presentation/wallet_page.dart';
import '../../home/data/connection_zone.dart' show connectionCity, townCode, townLabel;
import '../../home/presentation/activity_detail_page.dart' show activityMoment, ActivityDetailPage, ActivityItem;
import '../../notifications/data/phone_notifications.dart' show markUsefulAction;
import '../../notifications/presentation/notifications_page.dart' show rememberVoyageRoute;
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/boarding_qr.dart';
import '../../../core/net/single_flight.dart';
import '../../rides/presentation/car_pictures.dart' show CarPicture, carColourName;
import '../../rides/presentation/city_ride_page.dart' show CarSilhouette, ReadPosition, RideMapBuilder, RidePath, carPaint, chosenRideMap, devicePosition;
import '../data/voyage_beacon.dart';
import '../data/voyage_eta.dart';
import '../data/voyage_route.dart';
import '../../identity/data/examiner_client.dart' show refusedSession;
import '../../../core/presentation/outcome_line.dart';
import '../../referrals/presentation/sponsor_code.dart';

// The pages opened from the trips screen, one file each.
part 'voyage_detail_page.dart';
part 'voyage_journey.dart';
part 'voyage_request_page.dart';
part 'publish_voyage_page.dart';
part 'passengers_page.dart';
part 'voyage_link.dart';
part 'voyage_live_page.dart';
part 'voyage_road.dart';
part 'voyage_car.dart';
part 'voyage_arrival.dart';

/// Asks for a day, then an hour: from [earliest], opened on [initial].
typedef PickDateTime = Future<DateTime?> Function(BuildContext context, {DateTime? initial, DateTime? earliest});

Future<DateTime?> pickWithDialogs(BuildContext context, {DateTime? initial, DateTime? earliest}) async {
  final first = earliest ?? DateTime.now(), last = first.add(const Duration(days: 60));
  final start = initial == null || initial.isBefore(first) ? first : initial.isAfter(last) ? last : initial;
  final day = await showDatePicker(context: context, firstDate: first, lastDate: last, initialDate: start);
  if (day == null || !context.mounted) return null;
  // Always on 24 hours, as every hour the app writes: on a phone set to 12 hours, « 14 » was refused.
  final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(start),
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!));
  if (time == null) return null;
  return DateTime(day.year, day.month, day.day, time.hour, time.minute);
}

/// « Urgence » (K82), at the bottom of the two pages of a trip on the road, under the thumb and always in sight. Without
/// [trip] (nobody has paid, or the list could not be read), the numbers alone.
Widget _urgencyBar(EmergencyTrip? trip) => SafeArea(top: false, child: Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
    child: Align(alignment: Alignment.centerLeft, heightFactor: 1, child: UrgencyButton(trip: trip))));

String _when(DateTime value) => activityMoment(value);
String _hour(DateTime value) => value.toLocal().toString().substring(11, 16);
/// Founder, 22 December 2026: a calculated time as said aloud, « 9 h 25 » (« 9:25 » in English), at the phone's time.
String voyageHour(DateTime at) {
  final local = at.toLocal();
  return tr('{hour} h {minutes}', {'hour': local.hour, 'minutes': local.minute.toString().padLeft(2, '0')});
}
/// How long a stopover lasts: « 15 min », « 1 h », « 1 h 30 ».
String stopoverLength(int minutes) {
  final hours = minutes ~/ 60, rest = minutes % 60;
  if (hours == 0) return tr('{minutes} min', {'minutes': rest});
  return rest == 0 ? tr('{hours} h', {'hours': hours}) : tr('{hours} h {minutes}', {'hours': hours, 'minutes': rest});
}
/// A calculated time of a voyage, with its day when it is not the departure's (« sam. 15, 2 h 10 »).
String _onTheDay(DateTime at, DateTime departure) {
  final day = at.toLocal(), start = departure.toLocal();
  if (day.year == start.year && day.month == start.month && day.day == start.day) return voyageHour(at);
  return '${_weekdays[day.weekday - 1]} ${day.day}, ${voyageHour(at)}';
}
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
  PhotoFailure.denied => refusedSession(),
  PhotoFailure.driverNotAllowed => tr('Seul un chauffeur approuvé, avec ses pièces valables, peut publier un voyage.'),
  PhotoFailure.notEnoughSeats => tr('Il ne reste plus assez de places sur ce trajet.'),
  PhotoFailure.ownVoyage => tr('Tu ne peux pas réserver ton propre voyage.'),
  PhotoFailure.departed => tr('Ce départ est déjà passé.'),
  PhotoFailure.tooManySeats => tr('Ton véhicule approuvé ne propose pas autant de places.'),
  PhotoFailure.wrongCode => tr('Ce code ne correspond à aucun passager de ce voyage.'),
  PhotoFailure.notPaid => tr('Cette réservation n’est pas encore payée : le passager ne peut pas embarquer.'),
  PhotoFailure.tooEarly => tr('Un passager ne peut être déclaré absent que 10 min après l’heure prévue à son arrêt.'),
  PhotoFailure.boardingLocked => tr('Trop de codes erronés : l’embarquement de ce voyage est bloqué. Contacte l’assistance Ouimoon.'),
  PhotoFailure.notFound => tr('Ce voyage n’est plus disponible.'),
  PhotoFailure.keyReused => tr('Cette demande ne correspond plus au serveur. Recommence.'),
  PhotoFailure.unavailable => tr('Les voyages sont momentanément indisponibles. Réessaie plus tard.'),
  PhotoFailure.servicePaused =>
    tr('Les voyages sont en pause pour le moment. Les places déjà réservées restent valables. Réessaie plus tard.'),
  PhotoFailure.uncertain => tr('La réponse n’est pas arrivée. Réessaie : la même demande sera renvoyée, sans doublon.'),
  PhotoFailure.tooManyAttempts => tr('Trop de demandes pour l’instant. Réessaie plus tard.'),
  // Founder, 22 December 2026: the times are calculated from the places of the list.
  PhotoFailure.routeUnavailable => tr('Le temps de route ne peut pas être calculé pour l’instant. Réessaie dans un moment.'),
  PhotoFailure.unknownPlace => tr('Un lieu n’est plus dans la liste. Choisis-le à nouveau.'),
  PhotoFailure.noRoute => tr('Aucune route ne relie deux de ces lieux. Choisis un autre lieu.'),
  _ => tr('Demande refusée : vérifie les informations saisies.'),
};

/// « Voyage » : intercity trips. A reservation is paid within three minutes (R14), by Mobile Money or from the WAKA credit.
class VoyagesPage extends StatefulWidget {
  const VoyagesPage({super.key, required this.login, this.pickDateTime = pickWithDialogs, this.pollEvery = const Duration(seconds: 4),
      this.readEvery = const Duration(seconds: 30),
      this.route, this.routeVisit = 0, this.visit = 0, this.bookings = false, this.mapBuilder = chosenRideMap, this.readPosition = devicePosition});
  final LoginFlow login;
  /// The towns to search when the tab is opened from a ride that is too long; [routeVisit] changes at each opening.
  final VoyageRoute? route;
  final int routeVisit;
  /// A new value (the tab opened again) reads the bookings again: the page stays alive behind the other tabs.
  final int visit;
  /// This opening shows « Mes réservations » first (a trip to come touched in Activité).
  final bool bookings;
  final PickDateTime pickDateTime;
  final Duration? pollEvery;
  /// How often the bookings are read again while a trip of his is near or under way and the page is on screen.
  final Duration? readEvery;
  /// The map and the position of this phone (tests replace both).
  final RideMapBuilder mapBuilder;
  final ReadPosition readPosition;
  @override
  State<VoyagesPage> createState() => _VoyagesPageState();
}

class _VoyagesPageState extends State<VoyagesPage> {
  VoyageGateway get _gateway => widget.login.gateway as VoyageGateway;
  List<VoyageView>? _upcoming, _mine;
  List<ReservationView>? _booked;
  List<ReservationView>? get _reservations => _booked;
  set _reservations(List<ReservationView>? reservations) {
    _booked = reservations;
    final shown = _qrOf;
    if (shown != null) _qrWaiting.value = _waitsForCode(shown);
  }
  /// The booking whose QR code is shown, and whether its driver still has to read it: the window closes by itself then.
  String? _qrOf;
  final _qrWaiting = ValueNotifier(false);
  bool _waitsForCode(String id) =>
      _booked?.any((r) => r.reservationId == id && r.state == 'confirmed' && r.boardingCode != null) ?? false;

  /// Nothing else reads the bookings again while the passenger holds his phone out to the driver.
  Future<void> _showQr(ReservationView r) async {
    _qrOf = r.reservationId;
    _qrWaiting.value = _waitsForCode(r.reservationId);
    final every = widget.pollEvery;
    final reading = every == null ? null : Timer.periodic(every, (_) => _qrFlight.run(_readBookings));
    await showBoardingQr(context, reservationId: r.reservationId, code: r.boardingCode!, waiting: _qrWaiting);
    reading?.cancel();
    _qrOf = null;
  }
  final _qrFlight = SingleFlight();

  Future<void> _readBookings() async {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (!mounted || session == null || client == null) return;
    try {
      final reservations = await _gateway.myVoyageReservations(session, client);
      if (mounted) setState(() => _reservations = reservations);
    } on PhotoProblem {
      // Not read this time: the code stays shown, the next reading comes soon.
    }
  }
  /// Back on this tab: a driver who arrived meanwhile must find « Je suis bien arrivé » shown. Nothing written is lost.
  Future<void> _readAgain() async {
    if (_booked == null) return _refresh();
    await _qrFlight.run(_readBookings);
    if (mounted) setState(() => _reads++);
  }
  /// Boarded, on the road, arrived: what the driver does shows here by itself, without « Actualiser ». Only while a trip
  /// is near or under way, and only for a page he is looking at: nothing is asked of the server for the others.
  Timer? _reading;
  bool _shown = true;

  bool _moving(ReservationView r) => _awaitsCar(r) && !_arrived(r) &&
      DateTime.now().isAfter(r.boardingAt.subtract(const Duration(hours: 2)));

  Future<void> _keepUpToDate() async {
    final app = WidgetsBinding.instance.lifecycleState;
    if (!mounted || !_shown || _busy || (app != null && app != AppLifecycleState.resumed)) return;
    if (!(_booked?.any(_moving) ?? false) || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
    List<(String, String)> states() => [for (final r in _booked ?? const <ReservationView>[]) (r.reservationId, r.state)];
    final before = states();
    await _readBookings();
    // Another state: the meeting place and the car of each seat are read again with it.
    if (mounted && !listEquals(before, states())) setState(() => _reads++);
  }
  List<IncidentView>? _incidents;
  /// How many times the page was read: what each seat shows of its own is read again with it.
  int _reads = 0;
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
    _back.dispose();
    _reading?.cancel();
    _routeTimer?.cancel();
    _searchTimer?.cancel();
    _qrFlight.cancel();
    _qrWaiting.dispose();
    _fromText.dispose();
    _toText.dispose();
    super.dispose();
  }

  Timer? _routeTimer;

  // ---- The search by the server (audit of 21 December 2026, K80) ----

  /// Null with a server of before: its fifty first departures, filtered here.
  VoyageSearchGateway? get _finder {
    final gateway = widget.login.gateway;
    return gateway is VoyageSearchGateway ? gateway as VoyageSearchGateway : null;
  }
  /// The voyages found so far, null before the first answer, and what asks for the following ones.
  List<FoundVoyage>? _found;
  String? _next, _searchProblem;
  Timer? _searchTimer;
  bool _searching = false;
  /// The answer to words changed since then is dropped.
  int _searches = 0;

  Future<void> _search({bool more = false}) async {
    final finder = _finder, session = widget.login.session, client = widget.login.clientInstance;
    _searchTimer?.cancel();
    if (finder == null || !mounted || session == null || client == null) return;
    final number = ++_searches;
    bool current() => mounted && number == _searches;
    setState(() { _searching = true; _searchProblem = null; });
    try {
      final found = [if (more) ...?_found];
      var cursor = more ? _next : null;
      // The server reads so many voyages each time: a page may hold none although others follow.
      for (var reads = 0; reads < 5; reads++) {
        final page = await finder.searchVoyages(session, client, from: _fromText.text, to: _toText.text, day: _day, cursor: cursor);
        if (!current()) return;
        found.addAll(page.voyages);
        cursor = page.next;
        if (page.voyages.isNotEmpty || cursor == null) break;
      }
      setState(() { _found = found; _next = cursor; });
    } on PhotoProblem catch (problem) {
      if (current()) setState(() => _searchProblem = voyageProblemText(problem));
      if (problem.failure == PhotoFailure.denied) await widget.login.checkAccount();
    } finally {
      if (current()) setState(() => _searching = false);
    }
  }

  void _chooseDay(DateTime? day) {
    setState(() => _day = day);
    if (_finder != null) unawaited(_search());
  }

  Future<void> _otherDay() async {
    final now = DateTime.now(), today = DateTime(now.year, now.month, now.day), last = DateTime(now.year, now.month, now.day + 62);
    final chosen = _day;
    final day = await showDatePicker(context: context, firstDate: today, lastDate: last,
        initialDate: chosen == null || chosen.isBefore(today) ? today : chosen);
    if (day != null && mounted) _chooseDay(DateTime(day.year, day.month, day.day));
  }

  // ---- The car of a paid seat, and until when an absence is contested ----

  final Map<String, VoyageCar> _cars = {};
  /// The seats whose car could not be read this time: it is said, with what to do.
  Set<String> _carsLost = const {};
  Map<String, DateTime> _contestUntil = const {};

  bool _awaitsCar(ReservationView r) => {'confirmed', 'boarded'}.contains(r.state) &&
      DateTime.now().isBefore(r.boardingAt.add(const Duration(days: 3)));

  /// Completes the bookings; whatever is missing never hides them.
  Future<void> _readSeats(LoginSession session, String client, List<ReservationView> reservations) async {
    final gateway = widget.login.gateway, finder = _finder;
    final lost = <String>{}, until = <String, DateTime>{};
    await Future.wait([
      if (finder != null)
        for (final r in reservations.where(_awaitsCar)) () async {
          try {
            final car = await finder.voyageCar(session, client, r.reservationId);
            car == null ? _cars.remove(r.reservationId) : _cars[r.reservationId] = car;
          } on PhotoProblem {
            if (!_cars.containsKey(r.reservationId)) lost.add(r.reservationId);
          }
        }(),
      if (gateway is VoyageDisputeGateway)
        for (final r in reservations.where((r) => r.state == 'no_show' && DateTime.now().isBefore(r.boardingAt.add(reportWindow)))) () async {
          try {
            final end = await (gateway as VoyageDisputeGateway).voyageDisputeDeadline(session, client, r.reservationId);
            if (end != null) until[r.reservationId] = end;
          } on PhotoProblem {
            // The rule of before shows the button: the page asks the server again.
            until[r.reservationId] = r.boardingAt.add(disputeWindow);
          }
        }(),
    ]);
    if (mounted) setState(() { _carsLost = lost; _contestUntil = until; });
  }

  /// Once contested, the answer is followed under « Mes signalements », or from Activité.
  bool _contestable(ReservationView r) => r.state == 'no_show' && (_contestUntil[r.reservationId]?.isAfter(DateTime.now()) ?? false) &&
      !(_incidents ?? const <IncidentView>[]).any((i) => i.reservationId == r.reservationId && i.category == 'payment');

  /// His trip's own page: the deadline, « Contester le paiement », and the answer of the assistance.
  Future<void> _contest(ReservationView r) async {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(
        builder: (_) => ActivityDetailPage(login: widget.login, item: ActivityItem.voyage(r, _stateLabel(r.state)))));
    if (mounted) await _refresh();
  }

  /// The road between the two searched towns (their codes), asked once for each pair; null when it is not known.
  final Map<String, RoadLeg?> _townRoads = {};

  Future<void> _readTownRoad(String from, String to) async {
    final gateway = widget.login.gateway, session = widget.login.session, client = widget.login.clientInstance, pair = '$from-$to';
    if (gateway is! VoyageLiveGateway || session == null || client == null || _townRoads.containsKey(pair)) return;
    try {
      final leg = await (gateway as VoyageLiveGateway).townRoad(session, client, from, to);
      if (mounted) setState(() => _townRoads[pair] = leg);
    } on PhotoProblem {
      // Not read: nothing is shown, the trips stay.
    }
  }

  /// Founder, 13 December 2026: a route between two known towns, once the typing stops, is remembered (only the two
  /// town codes) so that a trip with free seats on it can be told; it is also a useful moment for the notifications.
  void _searchChanged() {
    setState(() => _searching = _finder != null);
    if (_finder != null) {
      _searches++;
      _searchTimer?.cancel();
      _searchTimer = Timer(const Duration(milliseconds: 400), _search);
    }
    _rememberSearch();
  }

  void _rememberSearch() {
    _routeTimer?.cancel();
    _routeTimer = Timer(const Duration(seconds: 2), () {
      final from = townCode(_fromText.text), to = townCode(_toText.text);
      if (!mounted || from == null || to == null || from == to) return;
      _readTownRoad(from, to);
      rememberVoyageRoute(widget.login, from, to);
      markUsefulAction();
    });
  }
  static const _publishing = {'active', 'provisional', 'subscription_required'};

  /// Back from the notification « Es-tu bien arrivé ? »: the bookings are read again.
  late final AppLifecycleListener _back;

  @override
  void initState() {
    super.initState();
    _back = AppLifecycleListener(onResume: () { if (_booked != null) _qrFlight.run(_readBookings); });
    if (widget.readEvery case final every?) _reading = Timer.periodic(every, (_) => _qrFlight.run(_keepUpToDate));
    _searchRoute();
    _refresh();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shown = Visibility.of(context); // behind another tab, the page stays alive but nobody looks at it
  }

  @override
  void didUpdateWidget(VoyagesPage old) {
    super.didUpdateWidget(old);
    if (old.routeVisit == widget.routeVisit) {
      if (old.visit != widget.visit) unawaited(_readAgain());
      return;
    }
    _searchRoute();
    if (_busy) unawaited(_search()); // the reading under way began with the words of before
    _refresh();
  }

  /// Opened from a ride that is too long: its two towns, every day (a town not known is left to write).
  void _searchRoute() {
    final route = widget.route;
    if (route == null) return;
    _fromText.text = route.from;
    _toText.text = route.to;
    _day = null;
    _rememberSearch();
  }

  (LoginSession, String) _context() {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (!widget.login.confirmedNow || session == null || client == null) throw const PhotoProblem(PhotoFailure.invalid);
    return (session, client);
  }

  Outcome _outcome = Outcome.told;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; _outcome = Outcome.told; });
    try {
      await action();
    } on PhotoProblem catch (problem) {
      if (mounted) setState(() { _message = voyageProblemText(problem); _outcome = Outcome.bad; });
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
    final upcomingRead = _finder == null ? _gateway.upcomingVoyages(session, client) : Future.value(const <VoyageView>[]),
        searchRead = _search(), reservationsRead = _gateway.myVoyageReservations(session, client),
        driverRead = publisher(), incidentsRead = _gateway.myIncidents(session, client), requestsRead = asked();
    await Future.wait<Object?>([upcomingRead, searchRead, reservationsRead, driverRead, incidentsRead, requestsRead]);
    final upcoming = await upcomingRead, reservations = await reservationsRead, driver = await driverRead,
        incidents = await incidentsRead, requests = await requestsRead;
    final mine = driver ? await _gateway.myVoyages(session, client) : const <VoyageView>[];
    if (mounted) {
      setState(() {
        _upcoming = upcoming; _reservations = reservations; _mine = mine; _incidents = incidents; _driver = driver;
        _requests = requests;
        _reads++;
      });
      await _readSeats(session, client, reservations);
    }
  }

  Future<void> _openRequest() async {
    final made = await Navigator.of(context).push<VoyageRequestView>(MaterialPageRoute(
        builder: (_) => VoyageRequestPage(fromPlace: _fromText.text.trim(), toPlace: _toText.text.trim(), onSend: _sendRequest)));
    if (made == null || !mounted) return;
    await _run(() async {
      _message = made.driversAlerted == 0
          ? tr('Demande publiée. Aucun chauffeur ne fait encore ce trajet : on te prévient dès qu’un voyage y répond.')
          : made.driversAlerted == 1 ? tr('Demande publiée : 1 chauffeur qui fait ce trajet est prévenu. On te prévient dès qu’un voyage y répond.')
          : tr('Demande publiée : {driversAlerted} chauffeurs qui font ce trajet sont prévenus. On te prévient dès qu’un voyage y répond.', {'driversAlerted': made.driversAlerted});
      await _load();
    });
  }

  /// Sent from the form, which stays filled and says why when it is refused.
  Future<VoyageRequestView> _sendRequest(String from, String to, DateTime day, int seats) async {
    final (session, client) = _context();
    final request = 'request:$from:$to:${requestDay(day)}:$seats';
    final made = await (widget.login.gateway as VoyageRequestGateway)
        .requestVoyage(session, client, _key(request), from, to, day, seats);
    _keys.remove(request);
    return made;
  }

  Future<void> _cancelRequest(VoyageRequestView request) => _run(() async {
    final (session, client) = _context();
    await (widget.login.gateway as VoyageRequestGateway).cancelVoyageRequest(session, client, request.requestId);
    _message = tr('Demande annulée.');
    await _load();
  });

  String _key(String request) => _keys.putIfAbsent(request, randomLoginId);

  Future<void> _reserve(VoyageView voyage, int from, int to, int seats) => _run(() async {
    // The sponsor's code, before the first trip only (founder, 30 December 2026).
    if (!await sponsorCodeFirst(context, widget.login, trip: true, next: tr('Ta réservation continue juste après.'))) return;
    final (session, client) = _context();
    final request = 'reserve:${voyage.voyageId}:$from:$to:$seats';
    final ReservationView reservation;
    try {
      reservation = await _gateway.reserveVoyage(session, client, _key(request), voyage.voyageId, from, to, seats);
    } on PhotoProblem catch (problem) {
      if (problem.code != 'UNPAID_WAITING') rethrow;
      // Read again, so that the booking to pay is there with its « Payer ».
      _message = voyageProblemText(problem);
      await _load();
      return;
    }
    _keys.remove(request);
    _outcome = Outcome.waiting;
    _message = tr('Réservation enregistrée : {totalXaf} F. Tes places sont gardées 3 minutes : paie maintenant.', {'totalXaf': reservation.totalXaf});
    await _load();
    if (mounted && widget.login.gateway is PaymentGateway) await _pay(reservation.reservationId, reservation.totalXaf, until: reservation.holdExpiresAt, reload: false);
  });

  Future<void> _pay(String reservationId, int amount, {DateTime? until, bool reload = true}) async {
    final payment = await showDialog<PaymentView>(context: context, barrierDismissible: false, builder: (_) => PayDialog(
        login: widget.login, purpose: 'voyage', targetId: reservationId, amountXaf: amount, title: tr('Payer mes places'), until: until,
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
    final ReservationView result;
    try {
      result = await _gateway.cancelVoyageReservation(session, client, reservation.reservationId);
    } on PhotoProblem catch (problem) {
      if (problem.failure != PhotoFailure.departed) rethrow;
      // Founder, 15 December 2026: once the car has left, a paid seat is no longer cancelled.
      _message = tr('Le voyage a commencé : cette réservation ne s’annule plus. En cas de problème, touche « Signaler ».');
      return;
    }
    _message = result.refundXaf == null
        ? tr('Réservation annulée.')
        : tr('Réservation annulée : {refundXaf} F sont revenus dans ton crédit Ouimoon (frais {feePercent} %).', {'refundXaf': result.refundXaf, 'feePercent': result.feePercent});
    await _load();
  });

  /// Founder, 15 December 2026 (« Oui, corrige »): it cancels everybody's trip, so never at the first touch.
  Future<void> _confirmCancelVoyage(VoyageView voyage) async {
    final ok = await askBefore(context, title: tr('Annuler ce voyage ?'),
        text: '${_route(voyage)}\n\n${tr('Chaque passager pas encore monté est prévenu et remboursé en entier. Tu ne pourras pas revenir en arrière.')}',
        keep: tr('Garder'), act: tr('Annuler le voyage'));
    if (ok && mounted) await _cancelVoyage(voyage);
  }

  Future<void> _cancelVoyage(VoyageView voyage) => _run(() async {
    final (session, client) = _context();
    await _gateway.cancelVoyage(session, client, voyage.voyageId, 'DRIVER_CANCELLED');
    _message = tr('Voyage annulé : chaque passager est remboursé en entier.');
    await _load();
  });

  /// Founder, 22 December 2026: the times calculated by the server.
  VoyageTimesGateway get _times => widget.login.gateway as VoyageTimesGateway;

  /// A refused session sends the account to be read again; the page says the rest.
  Future<T> _timesCall<T>(Future<T> Function(VoyageTimesGateway times, LoginSession session, String client) call) async {
    try {
      final (session, client) = _context();
      return await call(_times, session, client);
    } on PhotoProblem catch (problem) {
      if (problem.failure == PhotoFailure.denied) unawaited(widget.login.checkAccount());
      rethrow;
    }
  }

  Future<List<VoyagePlace>> _searchPlaces(String query) => _timesCall((times, session, client) => times.voyagePlaces(session, client, query));

  Future<List<PlannedStop>> _computeTimes(DateTime departure, List<StopChoice> stops, int shortBreaks, int mealBreaks) =>
      _timesCall((times, session, client) => times.voyageTimes(session, client, departure, stops, shortBreaks, mealBreaks));

  /// Null once published; otherwise the words the form shows (this page is hidden behind it). The server calculates and
  /// keeps every time.
  Future<String?> _publish(DateTime departure, List<StopChoice> stops, int seats, Map<String, int> prices, int shortBreaks,
      int mealBreaks) async {
    if (!widget.login.confirmedNow) return tr('Ta connexion doit d’abord être confirmée. Reconnecte-toi puis reviens ici.');
    final request = 'publish-planned:${departure.toUtc().toIso8601String()}:'
        '${stops.map((s) => '${s.place.id}~${s.detail.trim()}~${s.waitMinutes}').join('|')}:$seats:$prices:$shortBreaks+$mealBreaks';
    try {
      await _timesCall((times, session, client) =>
          times.publishPlannedVoyage(session, client, _key(request), departure, stops, seats, prices, shortBreaks, mealBreaks));
    } on PhotoProblem catch (problem) {
      return _publishRefusal(problem.failure);
    }
    _keys.remove(request);
    _published();
    return null;
  }

  void _published() => unawaited(_run(() async {
    try {
      await _load();
      _outcome = Outcome.good;
      _message = tr('Voyage publié.');
    } on PhotoProblem {
      _outcome = Outcome.good;
      _message = tr('Voyage publié. La liste n’a pas pu être relue : touche la flèche en haut à droite.');
    }
  }));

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
      if (booking) (tr('Trouver'), _find),
      if (booking) (tr('Mes réservations'), _myReservations),
      if (publishing) (tr('Mes voyages'), _driver ? _myVoyages : _notYetDriver),
      (tr('Mes signalements'), _myIncidents),
    ];
    return DefaultTabController(
      // Opened from a ride: back on « Trouver », the first tab.
      key: ValueKey((_driver, variant, widget.routeVisit)),
      length: tabs.length,
      initialIndex: booking && widget.bookings ? 1 : 0,
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr('Voyages')),
          actions: [IconButton(tooltip: tr('Actualiser'), onPressed: _busy ? null : _refresh, icon: const Icon(Icons.refresh))],
          bottom: TabBar(isScrollable: true, tabAlignment: TabAlignment.start,
              labelPadding: const EdgeInsets.symmetric(horizontal: 12), tabs: [for (final (label, _) in tabs) Tab(text: label)]),
        ),
        body: Column(children: [
          BusyNotice(busy: _busy),
          if (_message != null)
            Padding(padding: const EdgeInsets.all(12), child: Semantics(liveRegion: true, child: OutcomeLine(_message!, _outcome))),
          // Whatever the tab: his driver waits for this answer.
          if (booking && (_reservations?.any(_asked) ?? false))
            Builder(builder: (context) => MaterialBanner(content: Text(tr('Es-tu bien arrivé ? Ton chauffeur attend ta réponse.')), actions: [
              TextButton(onPressed: () => DefaultTabController.of(context).animateTo(1), child: Text(tr('Répondre'))),
            ])),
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
    final finder = _finder != null;
    final voyages = finder ? _found?.map((f) => f.voyage).toList() : _upcoming;
    if (voyages == null) return _busy || _searching ? const WakaLoading() : _notLoaded();
    (int, int)? section(VoyageView v) => voyageSection(v, _fromText.text, _toText.text);
    DateTime dayOf(DateTime t) { final l = t.toLocal(); return DateTime(l.year, l.month, l.day); }
    final days = {for (final v in voyages) dayOf(v.stops.first.plannedAt)}.toList()..sort();
    final now = DateTime.now(), today = DateTime(now.year, now.month, now.day), tomorrow = DateTime(now.year, now.month, now.day + 1);
    final chosen = _day, other = chosen != null && chosen != today && chosen != tomorrow;
    final nothingAsked = _day == null && (!finder || _fromText.text.trim().isEmpty && _toText.text.trim().isEmpty);
    final shown = [
      if (finder) for (final f in _found!) (f.voyage, (f.fromIndex, f.toIndex))
      else for (final v in voyages)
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
      TextField(controller: _fromText, onChanged: (_) => _searchChanged(), decoration: field(tr('Départ'), Icons.trip_origin)),
      const SizedBox(height: 8),
      TextField(controller: _toText, onChanged: (_) => _searchChanged(), decoration: field(tr('Arrivée'), Icons.place_outlined)),
      const SizedBox(height: 10),
      if (finder)
        Wrap(spacing: 8, runSpacing: 4, children: [
          ChoiceChip(label: Text(tr('Tous')), selected: chosen == null, onSelected: (_) => _chooseDay(null)),
          for (final d in [today, tomorrow])
            ChoiceChip(label: Text(_dayLabel(d)), selected: chosen == d, onSelected: (_) => _chooseDay(d)),
          ChoiceChip(avatar: other ? null : const Icon(Icons.calendar_today_outlined, size: 18), label: Text(other ? _dayLabel(chosen) : tr('Autre jour')),
              selected: other, onSelected: (_) => _otherDay()),
        ])
      else if (days.length > 1)
        Wrap(spacing: 8, children: [
          ChoiceChip(label: Text(tr('Tous')), selected: _day == null, onSelected: (_) => setState(() => _day = null)),
          for (final d in days)
            ChoiceChip(label: Text(_dayLabel(d)), selected: _day == d, onSelected: (_) => setState(() => _day = d)),
        ]),
      const SizedBox(height: 8),
      if (finder) SizedBox(height: 3, child: _searching ? const LinearProgressIndicator() : null),
      if (_searchProblem case final problem?)
        Padding(padding: const EdgeInsets.only(top: 12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(liveRegion: true, child: Text(problem)),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: _searching ? null : _search, child: Text(tr('Réessayer'))),
        ])),
      if (_townRoads['${townCode(_fromText.text)}-${townCode(_toText.text)}'] case final leg?)
        TownRoadCard(from: townLabel(townCode(_fromText.text)!), to: townLabel(townCode(_toText.text)!), leg: leg, mapBuilder: widget.mapBuilder),
      if (shown.isEmpty && _searchProblem == null && _next == null)
        Padding(padding: const EdgeInsets.only(top: 32), child: Center(child: Text(voyages.isEmpty && nothingAsked
            ? tr('Aucun voyage à venir pour l’instant.') : tr('Aucun voyage pour cette recherche.')))),
      if (widget.login.gateway is VoyageRequestGateway) ...[
        if (shown.isEmpty) const SizedBox(height: 20),
        _askCard(theme, shown.isEmpty && (_day != null || _fromText.text.trim().isNotEmpty || _toText.text.trim().isNotEmpty)),
      ],
      for (final (v, (a, b)) in shown)
        Card(child: InkWell(
          borderRadius: BorderRadius.circular(OuimoonRadius.medium),
          onTap: _busy ? null : () => _openReservation(v, from: a, to: b),
          child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(_route(v), style: theme.textTheme.bodySmall),
            const SizedBox(height: 4),
            Row(children: [
              Expanded(child: Text('${_dayLabel(v.stops[a].plannedAt.toLocal())} · ${_hour(v.stops[a].plannedAt)} – ${_hour(v.arrivesAt(b))} · ${tripTime(v.stops[a].plannedAt, v.arrivesAt(b))}',
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
              Text(francs(v.prices['$a-$b']!), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            ]),
            Text([
              ?v.driverFirstName,
              ?v.vehicle,
              seatsText(v.availableSeats['$a-$b'] ?? 0),
            ].join(' · '), style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ])),
        )),
      if (finder && _next != null)
        Padding(padding: const EdgeInsets.only(top: 12), child: OutlinedButton.icon(onPressed: _searching ? null : () => _search(more: true),
            icon: const Icon(Icons.expand_more), label: Text(_searching ? tr('Recherche…') : tr('Voir la suite')))),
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
        FilledButton.icon(onPressed: _busy ? null : _openRequest, icon: const Icon(Icons.post_add_rounded),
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
            subtitle: Text('${_dayLabel(r.travelDay)} · ${seatsText(r.seats)} · '
                '${r.driversAlerted == 0 ? tr('en attente d’un chauffeur') : r.driversAlerted == 1 ? tr('1 chauffeur prévenu') : tr('{count} chauffeurs prévenus', {'count': r.driversAlerted})}'),
            trailing: TextButton(onPressed: _busy ? null : () => _cancelRequest(r), child: Text(tr('Annuler'))),
          ),
      ],
    ]));
  }

  Future<void> _openReservation(VoyageView voyage, {int from = 0, int? to}) async {
    final choice = await Navigator.of(context).push<(int, int, int)>(MaterialPageRoute(
        builder: (_) => _VoyageDetailPage(login: widget.login, mapBuilder: widget.mapBuilder, voyage: voyage, from: from,
            to: to ?? voyage.stops.length - 1)));
    if (choice != null) await _reserve(voyage, choice.$1, choice.$2, choice.$3);
  }

  /// Paid and not on board yet: the whole sum waits at Ouimoon, as for a ride in town (founder, 29 December 2026).
  Widget _safe(ReservationView r) => HeldForRide(xaf: r.totalXaf,
      onOpen: () => Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => WalletPage(login: widget.login))));

  /// What came back to him: at a cancellation, with its fee, or later by the assistance, on board or not; the fee is no
  /// longer said once more than it left came back.
  String _cameBack(ReservationView r) {
    final back = r.refundXaf, fee = r.feePercent ?? 0;
    if (back == null || back == 0 && r.state == 'boarded') return '';
    return r.state == 'boarded' || (r.totalXaf - back) * 100 < r.totalXaf * fee - 100
        ? tr(' · remboursé {refund} F', {'refund': back})
        : tr(' · remboursé {refundXaf} F (frais {feePercent} %)', {'refundXaf': back, 'feePercent': fee});
  }

  Widget _myReservations() {
    final reservations = _reservations;
    if (reservations == null) return _busy ? const WakaLoading() : _notLoaded();
    if (reservations.isEmpty) return Center(child: Text(tr('Aucune réservation.')));
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
      // The question about an arrival first: his driver waits for it.
      for (final r in [...reservations.where(_asked), ...reservations.where((r) => !_asked(r))])
        _TripCard(
          title: Text(tr('{places} · {totalXaf} F · {v1}', {'places': seatsText(r.seats), 'totalXaf': r.totalXaf, 'v1': _arrived(r) ? tr('arrivé') : _stateLabel(r.state)})),
          subtitle: Text(tr('Embarquement prévu {when}', {'when': _when(r.boardingAt)}) +
              _cameBack(r) +
              (r.boardingCode == null ? ''
                  : '\n${tr('Code d’embarquement : {code} – à donner au chauffeur au départ, à personne d’autre.', {'code': r.boardingCode})}')),
          details: switch (r.state) {
            'awaiting_payment' => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (r.holdExpiresAt case final until?) PayDeadline(until: until),
              Text(tr('Ton argent est mis en sécurité chez Ouimoon : une part va à ton chauffeur quand tu montes, le reste quand tu es arrivé.')),
              if (_finder != null) Text(tr('Une fois payé, tu vois ici la voiture, sa plaque et le rendez-vous.'), style: _soft),
            ]),
            'boarded' when _asked(r) => ArrivalQuestion(arrival: r.arrival!, busy: _busy, reported: _reported(r), onConfirm: () => _confirmArrival(r),
                onReport: () => _report(r.reservationId)),
            // The meeting place is shown even when the car could not be read: he must know where to go.
            'confirmed' when _arrivals(widget.login) != null => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _safe(r),
              ?_carOf(r),
              SeatMeetingCard(key: ValueKey(r.reservationId), login: widget.login, reservationId: r.reservationId, reads: _reads),
            ]),
            'confirmed' => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [_safe(r), ?_carOf(r)]),
            // Arrived: nothing left to find or to check.
            'boarded' when !_arrived(r) => _carOf(r),
            'no_show' when _contestable(r) => Text(tr('Le chauffeur ou l’assistance t’a déclaré absent. Tu étais au rendez-vous ? Tu peux contester {until}.',
                {'until': disputeUntilText(_contestUntil[r.reservationId]!, DateTime.now())}), style: _soft),
            _ => null,
          },
          // A paid seat opens its trip on the road (founder, 15 December 2026).
          main: !_followed(r) ? null : FilledButton.icon(onPressed: () => _follow(r), icon: const Icon(Icons.route_outlined),
              label: Text(tr('Suivre le voyage'))),
          actions: [
            // Founder, 12 December 2026: the driver scans it at the departure.
            if (r.boardingCode != null && r.state == 'confirmed')
              IconButton(tooltip: tr('Montrer mon QR code'), icon: const Icon(Icons.qr_code_2),
                  onPressed: () => _showQr(r)),
            if (r.state == 'awaiting_payment' && widget.login.gateway is PaymentGateway)
              FilledButton(onPressed: _busy ? null : () => _pay(r.reservationId, r.totalXaf, until: r.holdExpiresAt), child: Text(tr('Payer'))),
            if (_contestable(r))
              FilledButton(onPressed: _busy ? null : () => _contest(r), child: Text(tr('Contester'))),
            if (r.paid) TextButton(onPressed: _busy ? null : () => _report(r.reservationId), child: Text(tr('Signaler'))),
            if ({'awaiting_payment', 'confirmed'}.contains(r.state))
              TextButton(onPressed: _busy ? null : () => _confirmCancel(r), child: Text(tr('Annuler'))),
          ],
        ),
    ]);
  }

  Widget? _carOf(ReservationView r) => _cars[r.reservationId] != null ? VoyageCarCard(car: _cars[r.reservationId]!, aboard: r.state == 'boarded')
      : _carsLost.contains(r.reservationId)
          ? Text(tr('La voiture et le rendez-vous n’ont pas pu être lus : touche la flèche en haut à droite.'), style: _soft) : null;

  bool _arrived(ReservationView r) => r.state == 'boarded' && r.arrival?.state == 'paid';

  /// The server's rule: any report of his keeps the money for the assistance, except an answered emergency. An emergency is
  /// read here as « Sécurité »: once answered, nothing is said rather than something wrong.
  bool _reported(ReservationView r) => _incidents?.any((i) => i.reservationId == r.reservationId && i.viewerRole == 'client' &&
      !(i.category == 'safety' && i.state != 'open')) ?? false;

  bool _asked(ReservationView r) => r.arrival?.state == 'asked' && r.arrival!.confirmable && _arrivals(widget.login) != null;

  /// His yes pays the driver and cannot be taken back: never at the first touch.
  Future<void> _confirmArrival(ReservationView r) async {
    if (!await confirmsArrival(context) || !mounted) return;
    await _run(() async {
      final (session, client) = _context();
      await _arrivals(widget.login)!.confirmVoyageArrival(session, client, r.reservationId);
      _message = tr('Merci ! Ton chauffeur est payé.');
      await _load();
    });
  }

  TextStyle? get _soft {
    final theme = Theme.of(context);
    return theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
  }

  /// A paid seat, until a day after its departure.
  bool _followed(ReservationView r) => widget.login.gateway is VoyageLiveGateway && {'confirmed', 'boarded'}.contains(r.state) && !_arrived(r) &&
      DateTime.now().isBefore(r.boardingAt.add(const Duration(days: 1)));

  void _follow(ReservationView r) => Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => VoyageLivePage(
      login: widget.login, reservation: r, mapBuilder: widget.mapBuilder, readPosition: widget.readPosition, car: _cars[r.reservationId],
      reported: _reported(r))));

  /// The quick form shared with city rides (contract E1); the payment is contested from Activité only.
  Future<void> _report(String reservationId) async {
    final sent = await showQuickReport(context, categories: voyageReportCategories, send: (category, text, object) async {
      final (session, client) = _context();
      final request = 'incident:$reservationId:$category:$text';
      final view = await _gateway.reportIncident(session, client, _key(request), reservationId, category, text, object: object);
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
      content: Text([tr('Gratuit jusqu’à 12 h avant le départ. Ensuite, 15 % du prix sont retenus, et 30 % à moins de 3 h.'), cancelEnds(r.fromIndex),
        tr('Si le chauffeur n’a pas démarré 1 h après l’heure prévue, tout t’est rendu.')].join(' ')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Garder'))),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Annuler la réservation'))),
      ],
    ));
    if (ok == true) await _cancelReservation(r);
  }

  bool _opening = false;

  Future<void> _openPublish() async {
    if (_opening) return;
    _opening = true;
    try {
      // The sponsor's code, before the driver's first trip only (founder, 30 December 2026).
      if (!await sponsorCodeFirst(context, widget.login, trip: true, next: tr('Tu publies ton voyage juste après.')) || !mounted) return;
    } finally {
      _opening = false;
    }
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(
        builder: (_) => PublishVoyagePage(pickDateTime: widget.pickDateTime, onPublish: _publish, breaks: _gateway is VoyageLiveGateway,
            searchPlaces: _searchPlaces, computeTimes: _computeTimes,
            onCompleteCar: () => openCarSeats(context, widget.login),
            loadMaxSeats: () {
              final (session, client) = _context();
              return _gateway.driverVoyageSeats(session, client);
            })));
  }

  Widget _myVoyages() {
    final mine = _mine;
    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
      FilledButton.icon(
        onPressed: _busy ? null : _openPublish,
        icon: const Icon(Icons.add),
        label: Text(tr('Publier un voyage')),
      ),
      const SizedBox(height: 8),
      Text(tr('Aucun abonnement n’est demandé pour les voyages. Ouimoon garde 10 % du prix. Tu reçois 30 % de ta part quand le passager monte, le reste quand il est arrivé.'),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      const SizedBox(height: 12),
      if (mine != null && mine.isEmpty) Text(tr('Tu n’as publié aucun voyage.')),
      for (final v in mine ?? const <VoyageView>[])
        _TripCard(
          title: Text(_route(v)),
          subtitle: Text(tr('Départ {when} · trajet {trip} · {state} · places libres : {free} sur {seats}', {
            'when': _when(v.stops.first.plannedAt),
            'trip': tripTime(v.stops.first.plannedAt, v.stops.last.plannedAt),
            'state': v.state == 'published' ? tr('publié') : tr('annulé'),
            'free': v.availableSeats['0-${v.stops.length - 1}'],
            'seats': v.seats,
          })),
          // At the hour of the voyage, where he starts it comes first.
          main: v.state != 'published' || !_leaving(v) ? null : FilledButton.icon(onPressed: _busy ? null : () => _passengers(v),
              icon: const Icon(Icons.directions_car_filled_outlined), label: Text(tr('Départ et passagers'))),
          actions: [
            if (v.state == 'published') ...[
              if (!_leaving(v)) TextButton(onPressed: _busy ? null : () => _passengers(v), child: Text(tr('Passagers'))),
              TextButton(onPressed: _busy ? null : () => _confirmCancelVoyage(v), child: Text(tr('Annuler'))),
            ],
          ],
        ),
    ]);
  }

  /// From 30 minutes before its departure to 12 hours after its announced end: the server's own limits.
  bool _leaving(VoyageView v) => widget.login.gateway is VoyageLiveGateway &&
      DateTime.now().isAfter(v.stops.first.plannedAt.subtract(const Duration(minutes: 30))) &&
      DateTime.now().isBefore(v.stops.last.plannedAt.add(const Duration(hours: 12)));

  void _passengers(VoyageView v) => Navigator.of(context).push<void>(MaterialPageRoute<void>(
      builder: (_) => PassengersPage(login: widget.login, voyage: v, readPosition: widget.readPosition)));

  static String _stateLabel(String state) => switch (state) {
    'awaiting_payment' => tr('à payer'),
    'expired' => tr('expirée (non payée)'),
    'confirmed' => tr('payée'),
    'boarded' => tr('à bord'),
    'cancelled_by_client' => tr('annulée par toi'),
    'cancelled_by_driver' => tr('annulée par le chauffeur'),
    'no_show' => tr('absent au départ'),
    _ => state,
  };
}

/// A reservation or a published voyage: its words over the whole width, its buttons under them. Beside them, on a phone,
/// the buttons left the words a column of a few letters.
class _TripCard extends StatelessWidget {
  const _TripCard({required this.title, required this.subtitle, required this.actions, this.main, this.details});
  final Widget title, subtitle;
  final Widget? main, details;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Card(child: Padding(padding: const EdgeInsets.only(bottom: 8), child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ListTile(title: title, subtitle: subtitle),
      if (details case final details?) Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: details),
      if (main case final main?) Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 4), child: main),
      if (actions.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Wrap(alignment: WrapAlignment.end, crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, children: actions)),
    ],
  )));
}
