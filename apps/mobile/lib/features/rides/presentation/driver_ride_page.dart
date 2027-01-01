import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import '../../calls/presentation/call_button.dart';
import '../../calls/presentation/call_card.dart' show CallCardBelow;
import '../../calls/application/voice_calls.dart';
import '../../../core/net/single_flight.dart';
import '../../../core/presentation/ask_before.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../../core/presentation/waka_logo.dart';
import '../../../core/presentation/waka_page.dart';
import '../../../core/presentation/ouimoon_glass.dart';

import '../../drivers/presentation/car_seats_page.dart';
import '../../drivers/presentation/driver_access_page.dart';
import '../../home/application/new_version.dart';
import '../../home/presentation/permission_help.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/return_models.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../incidents/application/team_alert.dart';
import '../../incidents/presentation/incident_forms.dart';
import '../../incidents/presentation/urgency_sheet.dart';
import '../../notifications/presentation/notifications_page.dart' show websiteRideAlerts;
import 'arrival_question.dart';
import 'boarding_code_sheet.dart';
import 'city_ride_page.dart';
import 'driving_bar.dart';
import 'driving_view.dart';
import 'place_sources.dart';
import 'meeting_point.dart';
import 'after_ride_bar.dart';
import 'ride_chat_page.dart';
import 'road_reports.dart';
import '../../returns/application/object_returns.dart';
import '../../returns/presentation/return_bar.dart' show ReturnCard;
import '../../returns/presentation/return_driver.dart';
import '../../returns/presentation/return_words.dart';
import '../application/after_rides.dart';
import '../application/screen_changes.dart';
import '../data/driving_road.dart';
import '../data/street_index.dart';
import '../../../core/platform/speech.dart';
import '../../../core/platform/alert.dart' as platform_alert;
import '../../../core/platform/stay_online.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/outcome_line.dart';
import '../../referrals/presentation/sponsor_code.dart';
import '../../../core/presentation/boarding_qr.dart';

// The maps-app links live in their own file; exported so the screens that import this page still see them.
export 'navigation_links.dart';
import 'navigation_links.dart';
import 'way_left.dart';
import '../application/maps_setting.dart';

String driverRideMessage(PhotoFailure failure) => switch (failure) {
  PhotoFailure.denied => tr('La session est refusée. Reconnecte-toi.'),
  PhotoFailure.driverNotAllowed => tr('Seul un chauffeur approuvé, avec un accès actif, peut recevoir des courses.'),
  PhotoFailure.expired => tr('Cette proposition a expiré.'),
  PhotoFailure.notEditable => tr('Ta voiture n’a plus de place pour ce client, ou cette étape n’est pas possible maintenant.'),
  PhotoFailure.notPaid => tr('Le client n’a pas encore payé : attends la confirmation du paiement.'),
  PhotoFailure.wrongCode => tr('Ce code ne correspond pas : demande au client le code affiché sur son téléphone.'),
  PhotoFailure.boardingLocked => lockedRideText,
  PhotoFailure.tooEarly => tr('Le client peut être déclaré absent seulement après 5 minutes d’attente.'),
  PhotoFailure.notFound => tr('Cette course n’existe plus.'),
  PhotoFailure.tooFarFromReport => tr('Tu dois être en ligne et à moins d’un kilomètre de l’endroit pour le signaler ou le confirmer.'),
  PhotoFailure.unavailable => tr('Le service est momentanément indisponible. Réessaie plus tard.'),
  PhotoFailure.uncertain => tr('La réponse n’est pas arrivée. Réessaie.'),
  _ => tr('Cette action n’est pas possible maintenant.'),
};

/// After ten wrong codes the server takes none any more, and nobody can give one back: the ride can only be ended.
String get lockedRideText =>
    tr('Trop de codes faux : cette course ne peut plus commencer. Annule-la : le client est remboursé en entier et peut en commander une autre.');

String driverStateLabel(String state) => switch (state) {
  'awaiting_payment' => tr('Course acceptée : le client a 3 minutes pour payer.'),
  'confirmed' => tr('Course payée : rends-toi au point de départ.'),
  'driver_arrived' => tr('Tu es au départ : demande le code au client pour le faire monter.'),
  'boarded' => tr('Client à bord : conduis-le à l’arrivée.'),
  'finished' => tr('Course terminée : ta part est dans tes gains.'),
  'cancelled_by_client' => tr('Le client a annulé la course.'),
  'cancelled_by_driver' => tr('Course annulée : le client est remboursé.'),
  'client_absent' => tr('Client absent : la course est close et le client remboursé.'),
  'expired' => tr('Le client n’a pas payé à temps : la course est annulée.'),
  _ => state,
};

/// The phone's own voice, in the app's language (free, nothing sent anywhere).
bool phoneVoice(String sentence) => speak(sentence, english: appLanguage.value == AppLanguage.en);

/// What the phone says when a new ride arrives: what he earns. Never how far the client is: that time comes from Google,
/// whose terms (3.2.3) forbid a voice to read it; the card shows it.
/// What is drawn of a road for a car at [here]: from the car on, the part already driven gone; the whole road while the
/// car is off it (the server then draws a new one from where it is) or its position is unknown.
List<RidePoint> roadAhead(WayLeft way, RidePoint? here) => here == null ? way.road : way.from(here) ?? way.road;

/// Founder, 19 December 2026: « pas d'assistant vocal sur les distances pour la navigation, que pour le temps restant
/// avant l'arrivée chez le prochain client ou à la destination du client ». Said when the trip to a stop begins, then at
/// 10, 5, 2 and 1 minute(s) left; never a turn, never a distance.
const timeLeftMarks = [10, 5, 2, 1];

/// The minutes to say now, or null: the first time on this trip, then each mark newly reached.
int? minutesToSay({required int? lastSaid, required int minutes}) {
  if (lastSaid == null) return minutes;
  final reached = timeLeftMarks.where((mark) => minutes <= mark && lastSaid > mark);
  if (reached.isEmpty) return null;
  // « 11 minutes » just said, then « 10 minutes » ten seconds later (demo, 19 December 2026): nothing new, kept silent.
  final mark = reached.last;
  if (mark >= 5 && lastSaid <= mark + 1) return null;
  return minutes;
}

String timeLeftSentence({required bool pickup, required String? who, required int minutes}) {
  final time = minutes <= 1 ? tr('moins d’une minute') : tr('{n} minutes', {'n': minutes});
  if (pickup) return tr('{who} dans {time}.', {'who': who ?? tr('Ton client'), 'time': time});
  return tr('Arrivée dans {time}.', {'time': time});
}

/// Founder, 19 December 2026: « préviens le chauffeur si pour prendre un nouveau client il doit faire un léger détour, un
/// moyen détour ou un grand détour pour déposer le client ». Up to 3 minutes is slight, up to 8 medium, beyond that long.
enum Detour { none, slight, medium, long }

Detour detourOf(int seconds) => seconds <= 30 ? Detour.none : seconds <= 180 ? Detour.slight
    : seconds <= 480 ? Detour.medium : Detour.long;

String newRideSentence(DriverProposalView p, {required bool onTheWay}) {
  final earns = {'driverXaf': p.driverXaf};
  if (!onTheWay) return tr('Nouvelle course : tu gagnes {driverXaf} francs.', earns);
  return switch (detourOf(p.detourSeconds)) {
    Detour.none => tr('Nouvelle course sur ton chemin, sans détour : tu gagnes {driverXaf} francs.', earns),
    Detour.slight => tr('Nouvelle course sur ton chemin, léger détour pour déposer le client : tu gagnes {driverXaf} francs.', earns),
    Detour.medium => tr('Nouvelle course sur ton chemin, détour moyen pour déposer le client : tu gagnes {driverXaf} francs.', earns),
    Detour.long => tr('Nouvelle course, grand détour pour déposer le client : tu gagnes {driverXaf} francs.', earns),
  };
}

enum _Spot { here, there }

DateTime _wallClock() => DateTime.now();

/// « Mode chauffeur » (R13, R15): be online with a fresh position; with a direction, take several shared clients on the
/// way; answer proposals within 30 seconds, then take each ride through its steps. The server alone decides who
/// receives a proposal, the price, the driver's share and the order of the stops. « Démarrer » keeps the map on the
/// car and sends the position more often; the Ouimoon map alone guides him (no other app since 20 December 2026). While he follows, the
/// screen is for the road (founder, 15 December 2026: « en mode navigation comme sur google map »): the map from behind
/// the car and one low bar that opens the whole panel.
class DriverRidePage extends StatefulWidget {
  DriverRidePage({super.key, required this.login, this.mapBuilder = chosenRideMap, this.readPosition = devicePosition,
      this.openLink = openExternally, this.pollEvery = const Duration(seconds: 4), this.presenceEvery = const Duration(seconds: 20),
      this.followEvery = const Duration(seconds: 5), this.newRideAlert = platform_alert.newRideAlert, this.voice = phoneVoice,
      this.stay = const PhoneStayOnline(), this.rideAlerts = websiteRideAlerts, this.now = _wallClock, String? title})
      : title = title ?? tr('Mode chauffeur');
  /// Empty when the page sits under the Client | Chauffeur switch.
  final String title;
  final LoginFlow login;
  final RideMapBuilder mapBuilder;
  final ReadPosition readPosition;
  final OpenLink openLink;
  /// Null in tests: the driver refreshes by hand.
  final Duration? pollEvery, presenceEvery, followEvery;
  /// Founder, 15 December 2026 (« Son, vibration et carte fixe »): played once for each new proposal.
  final bool Function() newRideAlert;
  /// Founder, 15 December 2026 (« Son puis voix »): what the phone says aloud after the chime of a new ride.
  final bool Function(String sentence) voice;
  /// Founder, 15 December 2026 (« que ça fonctionne téléphone éteint »): online and rung with the phone locked.
  final StayOnline stay;
  /// The clock that measures how long the page stayed hidden (tests set it).
  final DateTime Function() now;
  /// On the website, asks the browser for the notifications that ring for a ride, when he touches « En ligne ».
  /// False when this phone could ring for a ride and its notifications were refused.
  final Future<bool> Function(LoginFlow login) rideAlerts;
  @override
  State<DriverRidePage> createState() => _DriverRidePageState();
}

class _DriverRidePageState extends State<DriverRidePage> {
  DriverRideGateway get _gateway => widget.login.gateway as DriverRideGateway;
  final _where = TextEditingController(), _whereTo = TextEditingController();
  bool _online = false, _busy = false, _gpsMissing = false;
  /// Where the driver is and, optionally, where he goes (R15), by name (K35), GPS or the map.
  _Spot _spot = _Spot.here;
  List<PlaceSuggestion> _places = const [];
  /// What was written when the search answered no place at all.
  String? _nothingFor;
  String _placeSession = randomLoginId();
  Timer? _typing;
  RidePoint? _position, _destination;
  /// The phone's own last reading, never a place he typed: it leaves with an « Urgence » (K82) without waiting.
  (RidePoint, DateTime)? _phoneRead;
  /// The driver's own route to his direction, as the server drew it (green).
  List<RidePoint>? _myRoute;
  /// The map the server drew [_myRoute] and the lines of [_proposals] for (review of 20 December 2026): a line drawn
  /// for another map than the one shown now is dropped, never Google's on ours; the next answer brings it for this one.
  MapChoice? _myRouteFor, _proposalsFor;
  final MapsSetting _maps = mapsSetting;
  void _mapChanged() {
    if (!mounted) return;
    final dropped = _myRoute != null && _myRouteFor != mapsSetting.shown;
    setState(() { if (dropped) _myRoute = null; });
    // His road drawn again for the new map at once, not at the next tick.
    if (dropped && _online) _run(() => _sendPresence(true), quiet: true);
  }
  /// His tour through the clients he carries, then his direction (yellow), and its stops in order.
  List<RidePoint>? _plan;
  List<RideStop> _stops = const [];
  /// « Démarrer »: navigation view on the car, which turns with [_heading] (degrees from north, from its last moves).
  bool _following = false;
  double? _heading;
  /// In navigation, the whole panel is open instead of the low bar.
  bool _panelOpen = false;
  /// He moved the map himself: « Recentrer » shows until it comes back on the car.
  final _lookingAround = ValueNotifier(false);
  /// The line being told ([_tell]): at the top of the map while he drives.
  String? _notice;
  Timer? _noticeGone;
  /// The size of the low bar, which the map leaves free.
  Size _barSize = Size.zero;
  /// The road he follows ([_plan], else [_myRoute]) and how far along it he is.
  DrivingRoad? _road;
  // The measured distance on this route when this particular leg began.
  (String?, String?, RidePoint)? _leg;
  double? _legMetres;
  bool _tripMuted = false;
  final _streets = StreetIndex();
  String? _onStreet, _lastStreet, _turnInstruction, _lastTurn;
  bool? _turnRight;
  double? _turnMetres;
  DateTime? _lastSpeech;

  void _prepareStreets(RidePoint point) {
    if (mapsSetting.shown != MapChoice.ouimoon) return;
    unawaited(_streets.load(point).then((changed) {
      if (!mounted || !changed || !_online || mapsSetting.shown != MapChoice.ouimoon) return;
      setState(() {
        final here = _position;
        if (here != null) _guide(here);
      });
    }));
  }

  String? _placeBy(RidePoint point) =>
      mapsSetting.shown == MapChoice.ouimoon ? _streets.near(point) : null;

  String _proposalSpeech(DriverProposalView offer) {
    final earnings = newRideSentence(offer, onTheWay: _destination != null);
    final start = _placeBy(offer.pickup), end = _placeBy(offer.dropoff);
    if (start == null && end == null) return earnings;
    return [
      tr('Départ près de {lieu}.', {'lieu': start ?? tr('Point sur la carte')}),
      tr('Destination près de {lieu}.', {'lieu': end ?? tr('Point sur la carte')}),
      earnings,
    ].join(' ');
  }

  void _guide(RidePoint here) {
    _onStreet = null;
    _turnInstruction = null;
    _turnMetres = null;
    _turnRight = null;
    final road = _road;
    if (!_following || !_online || mapsSetting.shown != MapChoice.ouimoon ||
        road == null || road.offRoad || _gpsMissing) {
      return;
    }
    final left = _roadLeft;
    if (left == null || left < _stopMetres) return;
    final path = _ahead(road.path);
    if (path.length < 2 || metresBetween(path.first, here) > 40) return;
    final name = _streets.near(here, driving: true);
    _onStreet = name;
    final turn = _streets.upcoming(path, left);
    if (turn != null) {
      _turnMetres = turn.metres;
      _turnRight = turn.right;
      _turnInstruction = turn.right
          ? tr('Tourne à droite sur {rue}.', {'rue': turn.street})
          : tr('Tourne à gauche sur {rue}.', {'rue': turn.street});
    } else {
      _lastTurn = null;
    }
    if (_tripMuted || _proposals.isNotEmpty || name == null) return;
    final now = widget.now();
    if (_lastSpeech != null && now.difference(_lastSpeech!) < const Duration(seconds: 5)) return;
    final turnLine = _turnInstruction;
    if (turnLine != null && _lastTurn != turnLine) {
      _lastTurn = turnLine;
      _lastStreet = name;
      _lastSpeech = now;
      widget.voice(turnLine);
    } else if (turnLine == null && name != _lastStreet) {
      _lastStreet = name;
      _lastSpeech = now;
      widget.voice(tr('Tu roules sur {rue}.', {'rue': name}));
    }
  }
  /// R15: clients near him whose trip leaves his way (faint red); those he swiped away stay hidden.
  List<NearbyClientView> _nearby = const [];
  final Set<String> _hiddenNearby = {};
  DateTime? _positionAt;
  List<DriverProposalView> _proposals = const [];
  double _offerHeight = 0;
  bool? _offerExpanded;
  /// The proposals the driver was already alerted of (sound and vibration once each).
  final Set<String> _alerted = {};
  Timer? _voiceLater;
  /// A ride waited for his answer at the last read: the phone may still be ringing.
  bool _ringing = false;
  /// Rides carried now, plus the ones that just ended until the driver closes them.
  /// The rides as the server last answered them, whatever asked for it: the window of a code no longer waited for closes.
  List<CityRideView> _lastRides = const [];
  List<CityRideView> get _rides => _lastRides;
  /// The rides whose client has a verified identity (K84): an action's own answer does not repeat it.
  final _verified = <String>{};
  set _rides(List<CityRideView> rides) {
    _verified.addAll([for (final r in rides) if (r.clientVerified) r.reservationId]);
    _lastRides = rides;
    // Each ride under way keeps its map until it ends (founder, 20 December 2026).
    mapsSetting.underWay({for (final ride in rides) if (ride.active) ride.reservationId});
    final asked = _codeOf;
    if (asked != null) _codeWaiting.value = _waitsForCode(asked);
  }
  String? _message, _quietFailure;
  /// This phone could ring for a ride and its notifications are refused.
  bool _alertsBlocked = false;
  /// Audit of 21 December 2026 (F1), website only: when the page was hidden while online, and whether it stayed hidden
  /// longer than the server waits for a position, so that no ride could reach him meanwhile.
  DateTime? _hiddenSince;
  bool _hiddenTooLong = false;
  Timer? _nearbyTimer, _presence, _gps, _roadTimer;
  /// His rides and the rides offered to him, read when the server tells that they changed.
  LiveRefresh? _live;
  late final _incidents = IncidentSender(widget.login);
  late final AppLifecycleListener _lifecycle;
  /// Founder, 10 December 2026: road reports near the car (drivers only) and what the voice already said.
  RoadReportGateway? get _roads => widget.login.gateway is RoadReportGateway ? widget.login.gateway as RoadReportGateway : null;
  List<RoadReportView> _roadReports = const [];
  final Set<String> _announced = {}, _arrivalsSaid = {};

  @override
  void initState() {
    super.initState();
    _maps.addListener(_mapChanged);
    _after.addListener(_afterChanged);
    _returns.addListener(_returnsChanged);
    // Opened again on his way back to a client: the road is there at once.
    WidgetsBinding.instance.addPostFrameCallback((_) => _returnsChanged());
    unawaited(_returns.read());
    if (widget.pollEvery != null) _returns.drives();
    // Back in front (phone unlocked, notification touched, Waze left): the position and the rides at once, not at the
    // next tick, so that a ride still waiting can be accepted.
    _lifecycle = AppLifecycleListener(onHide: () {
      if (_online && !widget.stay.reachableHidden) _hiddenSince ??= widget.now();
    }, onResume: () {
      final since = _hiddenSince;
      _hiddenSince = null;
      _returns.heard();
      if (!_online) return;
      if (since != null && widget.now().difference(since) > const Duration(seconds: 60)) setState(() => _hiddenTooLong = true);
      _run(() => _sendPresence(true), quiet: true);
      // [_live] reads the rides by itself then.
      if (_live == null) _run(_refreshNow, quiet: true);
    });
    // The position is looked for once: « Où es-tu ? » only shows when the phone cannot tell.
    widget.readPosition().then((gps) {
      if (!mounted || _online) return;
      setState(() { if (gps == null) { _gpsMissing = true; } else { _position ??= gps; } });
    });
    // Rides still in progress (the screen or the phone was closed) are found again. A driver carrying a client comes
    // back online at once, in navigation: the client keeps seeing the car come.
    _run(() async {
      final (session, client) = _context();
      final rides = await _gateway.driverRides(session, client);
      // His file says whether the car still has no number of seats; unread, the page simply does not say it.
      if (mounted && widget.login.application == null && !widget.login.noApplication) {
        unawaited(widget.login.refreshApplication().then((_) { if (mounted) setState(() {}); }));
      }
      if (!mounted || rides.isEmpty) return;
      setState(() => _rides = rides);
      if (_carrying) await _sendPresence(true);
      _startTimers();
      if (_online) _navigateNow();
    });
  }

  @override
  void dispose() {
    _calls.rides(this, const {});
    _maps.removeListener(_mapChanged);
    _after.removeListener(_afterChanged);
    _returns.removeListener(_returnsChanged);
    newVersion.busy(this, false);
    _lifecycle.dispose();
    stopDriverVoice();
    unawaited(widget.stay.stop());
    _voiceLater?.cancel();
    _noticeGone?.cancel();
    _sharesAgain?.cancel();
    _justPaidGone?.cancel();
    _stopTimers();
    _reportNotice?.cancel();
    _typing?.cancel();
    _where.dispose();
    _whereTo.dispose();
    _codeWaiting.dispose();
    _lookingAround.dispose();
    if (_online && !_carrying && !_backNow) {
      // Leaving the screen ends the availability: nobody is proposed a driver who is not looking.
      final session = widget.login.session, client = widget.login.clientInstance;
      if (session != null && client != null) {
        unawaited(_gateway.setPresence(session, client, false, null).catchError((_) => const DriverPresenceView(false, null)));
      }
    }
    super.dispose();
  }

  bool get _carrying => _rides.any((r) => r.active);
  /// R15: a driver with a direction keeps receiving shared clients while he carries others; without one, one ride at a time.
  bool get _canReceive => _online && _returns.driven == null && (_destination != null || !_carrying);

  /// K116 (founder, 31 December 2026): what a client left in this car, paid to be brought back. Its road is his direction
  /// until he is there; the client follows him meanwhile, and no ride is offered.
  late final _returns = ObjectReturns.of(widget.login);
  String? _returnDriven;
  /// What he had before: his own direction, and whether he was online.
  (RidePoint?, String)? _directionBefore;
  bool _onlineForReturn = false;
  /// The client looks for his car on the map.
  bool get _backNow => const {'on_way', 'arrived'}.contains(_returns.driven?.state);
  List<ReturnView> get _returnsToDo => [for (final r in _returns.all) if (!r.isClient && returnWaitsForMe(r)) r];
  /// What just happened to one of them, half an hour: his answer was received (he changes it from there), his client gave up, he is
  /// paid. The last one only; then « Activité » keeps it.
  ReturnView? get _returnTold {
    final told = [for (final r in _returns.all) if (!r.isClient && !returnWaitsForMe(r)
        && widget.now().difference(r.changedAt) < const Duration(minutes: 30)) r]..sort((a, b) => b.changedAt.compareTo(a.changedAt));
    return told.firstOrNull;
  }

  void _returnsChanged() {
    if (!mounted) return;
    setState(() {});
    final back = _returns.driven, place = back?.state == 'on_way' ? back!.place : null;
    if (back != null && place != null) {
      if (_returnDriven != back.returnId) unawaited(_driveBack(back.returnId, place));
    } else if (_returnDriven != null) {
      _stopDrivingBack();
    } else {
      _asBefore();
    }
  }

  Future<void> _driveBack(String id, RidePoint place) async {
    final before = _online;
    setState(() {
      _returnDriven = id;
      _directionBefore = _directionFromClient || _destination == null ? null : (_destination, _whereTo.text);
      _directionFromClient = false;
      _destination = place;
      _whereTo.text = tr('Retour de l’objet');
      _places = const [];
      _proposals = const [];
    });
    await _run(() => _sendPresence(true), quiet: true);
    if (!mounted || !_online) return;
    if (!before) _onlineForReturn = true;
    _startTimers();
    _navigateNow();
  }

  void _stopDrivingBack() {
    setState(() {
      _returnDriven = null;
      _destination = _directionBefore?.$1;
      _whereTo.text = _directionBefore?.$2 ?? '';
      _directionBefore = null;
    });
    if (_following && !_carrying) _toggleFollow();
    if (!_asBefore() && _online) _run(() => _sendPresence(true), quiet: true);
  }

  /// Handed over, or settled by the assistance: offline again if only the return had put him online.
  bool _asBefore() {
    if (_returns.driven != null || !_onlineForReturn) return false;
    _onlineForReturn = false;
    if (!_online || _carrying) return false;
    unawaited(_goOffline());
    return true;
  }

  Future<void> _arrivedBack(ReturnView back) => _run(() async {
    try {
      await _returns.drive(back.returnId, 'arrive');
    } on PhotoProblem catch (problem) {
      await _returns.read();
      if (mounted) setState(() => _message = returnMessage(problem));
    }
  });

  (LoginSession, String) _context() {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (!widget.login.confirmedNow || session == null || client == null) throw const PhotoProblem(PhotoFailure.invalid);
    return (session, client);
  }

  Timer? _reportNotice;

  Future<Reading> _run(Future<void> Function() action, {bool quiet = false, bool reporting = false}) async {
    if (_busy && !quiet) return Reading.answered;
    if (!quiet) setState(() { _busy = true; _message = null; });
    try {
      await action();
      // A background refresh that works again clears the message its earlier failure left (a server restarting).
      if (quiet && mounted && _message != null && _message == _quietFailure) setState(() => _message = null);
      return Reading.answered;
    } on PhotoProblem catch (problem) {
      if (mounted && reporting && problem.failure == PhotoFailure.unavailable) {
        // A report failure must not look like the navigation service has stopped.
        final notice = tr('Signalement indisponible. Réessaie plus tard.');
        setState(() => _message = notice);
        _reportNotice?.cancel();
        _reportNotice = Timer(const Duration(seconds: 7), () {
          if (mounted && _message == notice) setState(() => _message = null);
        });
      } else if (mounted) {
        setState(() => _message = driverRideMessage(problem.failure));
      }
      if (quiet) _quietFailure = _message;
      if (problem.failure == PhotoFailure.denied) await widget.login.checkAccount();
      return Reading.of(problem.failure);
    } finally {
      if (mounted && !quiet) setState(() => _busy = false);
    }
  }

  /// How many times he went offline: a position still being read or sent then is dropped, and never puts him back online.
  int _offlineAsked = 0;
  Future<void>? _presenceSent;

  /// Sends the presence with the freshest position (GPS, else the place typed or touched) and the direction, if any.
  Future<void> _sendPresence(bool online) async {
    // The roads of the answer are drawn for his map: the choice of the last minute first (once a minute at most, 3 s).
    if (online) await mapsSetting.refresh();
    final (session, client) = _context();
    final choice = online ? _offlineAsked : ++_offlineAsked;
    RidePoint? where;
    if (online) {
      final gps = await widget.readPosition();
      if (!mounted || choice != _offlineAsked) return;
      _gpsMissing = gps == null;
      if (gps != null) _phoneRead = (gps, DateTime.now());
      where = gps ?? _position;
      if (where == null) {
        if (mounted) setState(() => _message = tr('Ta position est introuvable : écris où tu es, ou touche la carte.'));
        return;
      }
    }
    if (online && where != null) _moveTo(where);
    // One at a time: on a slow network, the server reads « hors ligne » after the position already on its way.
    await _presenceSent;
    if (!mounted || choice != _offlineAsked) return;
    final drawnFor = mapsSetting.shown;
    final sent = _gateway.setPresence(session, client, online, where, destination: online ? _destination : null);
    _presenceSent = sent.then((_) {}, onError: (_) {});
    final presence = await sent;
    if (!mounted || choice != _offlineAsked) return;
    setState(() {
      _online = presence.online;
      _position = online ? where : _position;
      _positionAt = presence.positionAt;
      // Keep the last route drawn if this refresh brought none (the server redraws it at most every five minutes), as
      // long as it was drawn for the map shown; one drawn while the map changed is never shown.
      final fresh = mapsSetting.shown == drawnFor ? presence.route : null;
      _myRoute = !online || _destination == null ? null : (fresh ?? (_myRouteFor == mapsSetting.shown ? _myRoute : null));
      _myRouteFor = mapsSetting.shown;
      // Only reuse a drawing for this exact tour. A newly accepted stop can change it
      // before the car moves, while a late response from another map must stay off it.
      final sameTour = _stops.length == presence.stops.length && _stops.indexed.every((entry) {
        final old = entry.$2, next = presence.stops[entry.$1];
        return old.kind == next.kind && old.reservationId == next.reservationId && old.point == next.point;
      });
      _stops = presence.stops;
      final plan = _stops.isEmpty || drawnFor != mapsSetting.shown ? null : presence.plan ?? (sameTour ? _plan : null) ?? _rideRoad;
      if (!listEquals(plan, _plan)) _plan = plan;
      _followRoad();
      if (!online) {
        _proposals = const [];
        _setFollowing(false);
      }
    });
    // The last client set down, and no direction of his own: nothing left to follow, the usual screen comes back.
    if (_following && _tour.isEmpty && !_carrying) _toggleFollow();
    if (_directionFromClient && !_carrying) {
      _directionFromClient = false;
      _destination = null;
      _whereTo.clear();
      if (_online) _run(() => _sendPresence(true), quiet: true);
    }
    unawaited(_online ? widget.stay.start() : widget.stay.stop());
  }

  /// A new position of the car: its heading follows each move of more than about 5 m.
  void _moveTo(RidePoint next) {
    final last = _position;
    if (last != null) {
      final dLat = next.latitude - last.latitude, dLon = (next.longitude - last.longitude) * math.cos(last.latitude * math.pi / 180);
      if (dLat * dLat + dLon * dLon > 2e-9) _heading = (math.atan2(dLon, dLat) * 180 / math.pi + 360) % 360;
    }
    _position = next;
    _prepareStreets(next);
    _road?.moved(next);
    _checkArrivals(next);
    _sayTimeLeft(next);
    // The map looks where the road goes, not where a wandering GPS says.
    _heading = drivingHeading(road: _road?.ahead(), driven: _heading);
    _guide(next);
  }

  /// The road to follow changed: the place of the car along it is read again.
  void _followRoad() {
    final road = _stops.isEmpty ? _myRoute : _plan;
    final changed = !listEquals(_road?.path, road);
    if (road == null) {
      _road = null;
    } else if (changed) {
      _road = DrivingRoad(road);
      final here = _position;
      if (here != null) {
        _road!.moved(here);
        _heading = drivingHeading(road: _road!.ahead(), driven: _heading);
      }
    }
    final next = _stops.firstOrNull, to = next?.point ?? _destination;
    final leg = to == null ? null : (next?.reservationId, next?.kind, to);
    if (changed || leg != _leg) {
      _leg = leg;
      _legMetres = null;
    }
    if (to != null && !_gpsMissing) _legMetres ??= _road?.leftTo(to);
  }

  /// Never derive progress or a driving instruction from the fallback
  /// straight-line estimate, a stale route or a missing GPS reading.
  /// The server drew no road and the next stop is a drop-off: the one his client's price was counted on, which the client
  /// reads too (5,4 km for the client was 3,1 km for the driver, seen on 29 December 2026).
  List<RidePoint>? get _rideRoad {
    final next = _stops.firstOrNull;
    if (next == null || next.pickup) return null;
    final way = _rides.where((r) => r.reservationId == next.reservationId && r.state == 'boarded').firstOrNull?.route;
    return way == null || way.length < 2 ? null : way;
  }

  double? get _roadLeft {
    final leg = _leg, road = _road, next = _stops.firstOrNull;
    final to = next?.point ?? _destination;
    if (leg == null || road == null || _gpsMissing || _position == null || to == null ||
        leg != (next?.reservationId, next?.kind, to) || (next == null && _myRoute == null)) {
      return null;
    }
    return road.leftTo(to);
  }

  /// Founder, 10 December 2026: a voice tells the driver he has reached his client, who he knows only by first name or
  /// nickname, at the pickup and at the drop-off; once each, within about 70 m.
  void _checkArrivals(RidePoint here) {
    final back = _returns.driven;
    if (back case ReturnView(state: 'on_way', place: final place?) when !_arrivalsSaid.contains(back.returnId) && metresBetween(here, place) <= _stopMetres) {
      _arrivalsSaid.add(back.returnId);
      _say(tr('Tu es arrivé au lieu de remise. Touche « Je suis arrivé ».'));
    }
    for (final ride in _rides) {
      if (ride.state == 'boarded') _checkEnding(ride, metresBetween(here, ride.dropoff));
      final (key, target) = _nextStop(ride);
      if (key == null || target == null || _arrivalsSaid.contains(key) || metresBetween(here, target) > _stopMetres) continue;
      final who = ride.clientFirstName ?? tr('ton client');
      _arrivalsSaid.add(key);
      _say(withElision(ride.state == 'boarded'
          ? tr('Tu es arrivé à la destination de {who}. Termine la course dès que ton client descend.', {'who': who})
          : tr('Tu es arrivé au point de rendez-vous de {who}.', {'who': who}), who));
    }
  }

  /// Founder, 1 January 2027 (« toujours avertir au chauffeur de terminer la course au moment T où il dépose le client »): this
  /// near the drop-off, its card says so; gone again with the ride still open, he is asked once, with the sound, whether he forgot.
  /// Never more than half of the ride, as the server counts it: a very short one would say it before it starts.
  static const _endingMetres = 150.0;
  final Set<String> _ending = {}, _leftOpen = {};
  void _checkEnding(CityRideView ride, double away) {
    final id = ride.reservationId;
    if (away <= math.min(_endingMetres, metresBetween(ride.pickup, ride.dropoff) / 2)) {
      if (_ending.add(id) && mounted) setState(() {});
    } else if (_ending.contains(id) && away > arrivalMetres && _leftOpen.add(id)) {
      if (mounted) setState(() {});
      try { widget.newRideAlert(); } on Object { /* written on the screen too */ }
      _say(tr('As-tu oublié de terminer la course ? Si ton client est descendu, touche « Terminer la course ».'));
    }
  }

  static const _stopMetres = 70.0;

  /// The minutes last said for each stop (pickup or drop-off of a ride).
  final Map<String, int> _timeSaid = {};

  void _sayTimeLeft(RidePoint here) {
    final next = _stops.firstOrNull;
    if (!_following || next == null) return;
    final key = '${next.pickup ? 'p' : 'd'}${next.reservationId}';
    if (_arrivalsSaid.contains(key) || metresBetween(here, next.point) <= _stopMetres) return;
    final metres = _road?.leftTo(next.point) ?? townMetres(here, next.point);
    final minutes = (townTime(metres).inSeconds / 60).ceil().clamp(1, 600);
    final say = minutesToSay(lastSaid: _timeSaid[key], minutes: minutes);
    if (say == null) return;
    _timeSaid[key] = say;
    String? who;
    for (final ride in _rides) {
      if (ride.reservationId == next.reservationId) who = ride.clientFirstName;
    }
    _say(timeLeftSentence(pickup: next.pickup, who: who, minutes: say));
  }

  /// Where this client gets in, then gets out, and the key its arrival is said under.
  (String?, RidePoint?) _nextStop(CityRideView ride) => switch (ride.state) {
    'confirmed' => ('p${ride.reservationId}', ride.pickup),
    'driver_arrived' => ('p${ride.reservationId}', ride.pickup),
    'boarded' => ('d${ride.reservationId}', ride.dropoff),
    _ => (null, null),
  };

  /// Said aloud with the phone's own voice (free), and written, for a phone on silent or without a voice.
  /// A simulation of a real morning tour (15 December 2026) showed a proposal arriving while the driver's list was
  /// scrolled down to his clients on board: nothing told him, and it expired unseen. Now each new one rings and vibrates
  /// once, and its card stays fixed at the bottom of the panel until he answers.
  void _alertNew(List<DriverProposalView> list) {
    final fresh = list.where((p) => !_alerted.contains(p.proposalId)).toList();
    if (fresh.isEmpty || !mounted) return;
    _alerted.addAll(fresh.map((p) => p.proposalId));
    if (_alerted.length > 200) _alerted.removeAll(_alerted.take(_alerted.length - 100).toList());
    try { widget.newRideAlert(); } on Object { /* the fixed card still shows it */ }
    // Then a voice (founder, 15 December 2026: « Son puis voix »), once the chime is over, if the ride still waits.
    final first = fresh.first, left = first.expiresAt.difference(DateTime.now());
    for (final proposal in fresh) {
      _prepareStreets(proposal.pickup);
      _prepareStreets(proposal.dropoff);
    }
    widget.stay.newRide(tr('Nouvelle course à {n} min', {'n': math.max(1, (first.pickupSeconds / 60).ceil())}),
        tr('Tu gagnes {driverXaf} F. Réponds vite.', {'driverXaf': first.driverXaf}), left);
    _voiceLater?.cancel();
    _voiceLater = Timer(const Duration(milliseconds: 1400), () {
      if (!mounted || !_proposals.any((p) => p.proposalId == first.proposalId)) return;
      if (_following && _tripMuted) return;
      _lastSpeech = widget.now();
      try { widget.voice(_proposalSpeech(first)); } on Object { /* the card stays */ }
    });
  }

  void _say(String sentence, {bool roadAlert = false}) {
    // Trip audio is optional. Safety alerts and new ride sounds are independent.
    if (roadAlert || !_following || !_tripMuted) {
      _lastSpeech = widget.now();
      speak(sentence, english: appLanguage.value == AppLanguage.en);
    }
    if (!mounted) return;
    _tell(sentence, seconds: 5);
  }

  /// A short line at the bottom, or at the top of the map while he drives: there, the bottom holds « Terminer la course »
  /// and the thumb buttons. The newest replaces the one shown, so nothing waits behind an old one.
  void _tell(String text, {int seconds = 4}) {
    _noticeGone?.cancel();
    setState(() => _notice = text);
    _noticeGone = Timer(Duration(seconds: seconds), () { if (mounted) setState(() => _notice = null); });
    if (_following) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), duration: Duration(seconds: seconds)));
  }

  /// [_notice] over the map; it never takes a touch.
  Widget _noticeCard(ColorScheme scheme) => IgnorePointer(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520),
      child: Semantics(container: true, liveRegion: true, child: Material(key: const Key('message-conduite'), elevation: 6,
          color: scheme.inverseSurface, borderRadius: BorderRadius.circular(12),
          child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Text(_notice!, style: TextStyle(color: scheme.onInverseSurface, fontSize: 16, fontWeight: FontWeight.w600, height: 1.3)))))));

  /// The reports within reach; a newly confirmed one within 3 km is announced, once.
  Future<void> _refreshRoads() async {
    final roads = _roads, here = _position;
    if (roads == null || here == null || !_online) return;
    final (session, client) = _context();
    final found = await roads.roadReports(session, client, here);
    if (!mounted) return;
    setState(() => _roadReports = found);
    final fresh = found.where((r) => r.confirmed && !_announced.contains(r.reportId) && metresBetween(here, r.point) <= 3000).toList();
    _announced.addAll(fresh.map((r) => r.reportId));
    if (fresh.isNotEmpty) _say(roadAlertSentence(fresh.first, metresBetween(here, fresh.first.point)), roadAlert: true);
  }

  /// One touch: sent from where the car is now (or, from a point touched on the map, its place).
  Future<void> _reportRoad(String kind, {RidePoint? at}) => _run(() async {
    final roads = _roads, where = at ?? _position;
    if (roads == null) return;
    if (where == null) {
      setState(() => _message = tr('Ta position est introuvable : écris où tu es, ou touche la carte.'));
      return;
    }
    final (session, client) = _context();
    final report = await roads.reportRoad(session, client, kind, where);
    if (!mounted) return;
    // Its own report is not announced back to him.
    _announced.add(report.reportId);
    setState(() => _roadReports = [report, for (final r in _roadReports) if (r.reportId != report.reportId) r]);
    _tell(report.confirmed
        ? tr('{kind} confirmé : les chauffeurs autour sont prévenus.', {'kind': roadKindLabel(kind)})
        : tr('{kind} signalé. Merci !', {'kind': roadKindLabel(kind)}));
  }, reporting: true);

  Future<void> _openRoad(RoadReportView report) async {
    final answer = await showRoadReport(context, report, _position);
    if (!mounted || answer == null) return;
    if (answer == 'seen') return _reportRoad(report.kind, at: report.point);
    await _run(() async {
      final (session, client) = _context();
      await _roads!.roadReportGone(session, client, report.reportId);
      if (!mounted) return;
      setState(() => _roadReports = [for (final r in _roadReports) if (r.reportId != report.reportId) r]);
      _tell(tr('Merci : c’est noté.'));
    }, reporting: true);
  }

  void _typedPlace(_Spot spot, String text) {
    _spot = spot;
    _typing?.cancel();
    // What is written no longer is the place chosen before: the point goes, the list gives the new one.
    setState(() { if (spot == _Spot.here) { _position = null; } else { _destination = null; } });
    if (text.trim().length < 3) {
      setState(() => _places = const []);
      return;
    }
    _typing = Timer(const Duration(milliseconds: 400), () => _run(() async {
      final (session, client) = _context();
      final list = await (widget.login.gateway as RideGateway)
          .placeSuggestions(session, client, text.trim(), _placeSession, near: _position ?? _destination);
      if (mounted && spot == _spot) setState(() { _places = list; _nothingFor = list.isEmpty ? text.trim() : null; });
    }, quiet: true));
  }

  Future<void> _choosePlace(PlaceSuggestion place) => _run(() async {
    final (session, client) = _context();
    final point = await (widget.login.gateway as RideGateway).placeLocation(session, client, place.placeId, _placeSession);
    _placeSession = randomLoginId();
    if (!mounted) return;
    setState(() {
      if (_spot == _Spot.here) {
        _position = point;
        _where.text = place.mainText;
      } else {
        _destination = point;
        _whereTo.text = place.mainText;
      }
      _places = const [];
    });
  });

  /// What stops him, each with the button that repairs it (founder, 16 December 2026).
  Widget _blocked(ThemeData theme, String text, String action, VoidCallback repair, {Key? key}) => Card(
    key: key,
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 8), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(liveRegion: true, child: Text(text, style: theme.textTheme.bodyMedium)),
      Align(alignment: AlignmentDirectional.centerEnd, child: TextButton(onPressed: _busy ? null : repair, child: Text(action))),
    ])),
  );

  List<Widget> _repairs(ThemeData theme) => [
    if (carSeatsMissing(widget.login))
      _blocked(theme, tr('Il manque le nombre de places de ta voiture : aucune demande ne peut t’arriver.'), tr('Ajouter mes places'),
          () async { await openCarSeats(context, widget.login); if (mounted) setState(() {}); }, key: const Key('places-manquantes')),
    if (_online && _hiddenTooLong && !widget.stay.reachableHidden)
      _blocked(theme, tr('Ouimoon est resté caché plus d’une minute : aucune course ne pouvait t’arriver pendant ce temps. Te revoilà visible.'),
          tr('Compris'), () => setState(() => _hiddenTooLong = false), key: const Key('cache-trop-longtemps')),
    if (_alertsBlocked)
      _blocked(theme, widget.stay.reachableHidden
          ? tr('Notifications bloquées : téléphone verrouillé, une course peut passer sans sonner.')
          : tr('Notifications bloquées : si Ouimoon passe derrière une autre application, une course peut arriver sans sonner.'),
          tr('Les autoriser'), () async {
        final on = await openNotificationHelp(context, () => widget.rideAlerts(widget.login));
        if (on && mounted) setState(() => _alertsBlocked = false);
      }, key: const Key('notifications-bloquees')),
  ];

  Future<void> _goOnline() => _run(() async {
    // At the touch itself: a browser may refuse to ask later.
    unawaited(widget.rideAlerts(widget.login).then((on) {
      if (mounted && _alertsBlocked == on) setState(() => _alertsBlocked = !on);
    }));
    if (_whereTo.text.trim().isNotEmpty && _destination == null) {
      setState(() => _message = tr('Choisis ta direction dans la liste qui s’affiche, ou efface-la.'));
      return;
    }
    // The sponsor's code, before the driver's first ride only (founder, 30 December 2026).
    if (!await sponsorCodeFirst(context, widget.login, next: tr('Tu passes en ligne juste après.'))) return;
    await _sendPresence(true);
    if (_online) _startTimers();
    // Rides found again on opening: back online, the map goes straight to navigation.
    if (_online) _navigateNow();
  });

  Future<void> _goOffline() => _run(() async {
    if (!_carrying) _stopTimers();
    try {
      await _sendPresence(false);
    } finally {
      // The server was not told: he is still online, and the rides go on being read until he tries again.
      if (mounted && _online && !_carrying) _startTimers();
    }
  });

  void _startTimers() {
    _stopTimers(listening: true);
    final every = widget.pollEvery, presence = _following ? widget.followEvery : widget.presenceEvery;
    // In navigation the car moves on the map every 2 seconds (the server still gets the position every 5).
    if (_following && widget.followEvery != null) {
      _gps = Timer.periodic(const Duration(seconds: 2), (_) => _gpsFlight.run(() async {
        if (!mounted) return;
        final gps = await widget.readPosition();
        if (mounted && gps != null) setState(() => _moveTo(gps));
      }));
    }
    if (every != null) {
      (_live ??= LiveRefresh(login: widget.login, parts: const {'rides', 'proposals'}, every: every,
          // Told of his rides alone: his client may just have said that they arrived, or that something stayed in his car.
          read: (parts) async {
            if (!mounted) return Reading.answered;
            if (!parts.contains('proposals')) _returns.heard();
            return _run(() => _refreshTold(parts, shares: !parts.contains('proposals')), quiet: true);
          })).start();
      // The clients off his way come and go all around: no word of the server for them, the usual reading.
      var turns = 0;
      _nearbyTimer = Timer.periodic(every, (_) {
        if (every * ++turns < LiveRefresh.afterRefusals(_nearbyRefused, every, const Duration(seconds: 20))) return;
        turns = 0;
        _nearbyFlight.run(() async { if (mounted) await _refreshNearby(); });
      });
    }
    // The server forgets a position older than 60 seconds.
    if (presence != null) {
      _presence = Timer.periodic(presence, (_) => _presenceFlight.run(() async {
        if (mounted && _online) await _run(() => _sendPresence(true), quiet: true);
      }));
      // The road reports around: every 30 seconds while online, and once now.
      if (_roads != null) {
        _roadTimer = Timer.periodic(const Duration(seconds: 30), (_) => _roadFlight.run(() async {
          if (mounted && _online) await _run(_refreshRoads, quiet: true);
        }));
        Future<void>.delayed(const Duration(seconds: 1), () { if (mounted && _online) _run(_refreshRoads, quiet: true); });
      }
    }
  }

  /// Each background refresh waits for its previous answer on a slow network (one request at a time per kind).
  final _gpsFlight = SingleFlight(), _nearbyFlight = SingleFlight(), _presenceFlight = SingleFlight(), _roadFlight = SingleFlight();

  /// [listening]: the timers start again at once, so the question open to the server stays open.
  void _stopTimers({bool listening = false}) {
    for (final flight in [_gpsFlight, _nearbyFlight, _presenceFlight, _roadFlight]) {
      flight.cancel();
    }
    if (!listening) _live?.stop();
    _nearbyTimer?.cancel();
    _roadTimer?.cancel();
    _presence?.cancel();
    _gps?.cancel();
  }

  /// [shares]: what he waits for is read again at once, instead of every thirty seconds.
  Future<void> _refreshNow({bool shares = false}) async {
    await _refreshTold(const {'rides', 'proposals'}, shares: shares);
    await _refreshNearby();
  }

  /// When his rides were last read and none was found (audit of 21 December 2026, F3).
  DateTime _noRideReadAt = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> _refreshTold(Set<String> parts, {bool shares = false}) async {
    final (session, client) = _context();
    // F3: an acceptance whose answer was lost left the list empty while the server had the ride. With none on the
    // screen, the rides are still read when asked (« Actualiser », the server's word) and every 30 seconds otherwise.
    final readRides = parts.contains('rides') && (_rides.isNotEmpty || shares
        || DateTime.now().difference(_noRideReadAt) >= const Duration(seconds: 30));
    if (readRides) {
      final known = {for (final r in _rides) r.reservationId};
      final carried = await _gateway.driverRides(session, client);
      if (carried.isEmpty) _noRideReadAt = DateTime.now();
      // Keep the ones that just ended (with their outcome) until the driver closes them.
      final ended = <CityRideView>[], unsure = <String>[];
      final again = shares || DateTime.now().difference(_sharesRead) > const Duration(seconds: 30);
      for (final r in _rides) {
        if (carried.any((c) => c.reservationId == r.reservationId)) continue;
        final last = r.active ? await _gateway.cityRide(session, client, r.reservationId) : r;
        ended.add(last);
        // However it ended (his button with its answer lost, the server's own clock): a client may call from now on.
        if (r.active && last.state == 'finished') unawaited(_after.expect());
        // Its share waits for the client (founder, 29 December 2026): nothing said before it is read.
        if (last.state == 'finished' && widget.login.gateway is ArrivalGateway) {
          if (r.active) _waitingShares[r.reservationId] = null;
          if (r.active || (again && _waitingShares.containsKey(r.reservationId))) unsure.add(r.reservationId);
        }
      }
      final paid = [for (final c in carried)
        if (c.state == 'confirmed' && _rides.any((r) => r.reservationId == c.reservationId && r.state == 'awaiting_payment')) c.reservationId];
      if (mounted) setState(() { _rides = [...carried, ...ended]; _justPaid.addAll(paid); });
      if (paid.isNotEmpty && mounted) {
        _justPaidGone?.cancel();
        _justPaidGone = Timer(const Duration(seconds: 12), () { if (mounted) setState(_justPaid.clear); });
      }
      // A ride the screen did not know (its acceptance answer was lost): what the acceptance would have done.
      final found = carried.where((r) => r.active && !known.contains(r.reservationId)).toList();
      if (found.isNotEmpty && mounted) {
        _followClient(found.first);
        await _refreshTour();
        if (_online) _navigateNow();
      }
      if (unsure.isNotEmpty) await _readShares(unsure);
      // A ride ended (a client cancelled, did not pay…): its stops leave the yellow tour at once.
      if (ended.any((r) => !r.active) && _stops.any((s) => ended.any((r) => r.reservationId == s.reservationId))) await _refreshTour();
    }
    if (_canReceive && parts.contains('proposals')) {
      final drawnFor = mapsSetting.shown;
      final list = await _gateway.driverProposals(session, client);
      if (mounted) {
        setState(() {
          if (_proposals.firstOrNull?.proposalId != list.firstOrNull?.proposalId) _offerExpanded = null;
          _proposals = list;
          _proposalsFor = drawnFor;
        });
      }
      _alertNew(list);
      if (list.isEmpty && _ringing) widget.stay.rideGone();
      _ringing = list.isNotEmpty;
      _hearRing();
      _leaveInTime(list);
    }
  }

  /// A ride nobody answers leaves his screen when its thirty seconds are over: the server says nothing then.
  void _leaveInTime(List<DriverProposalView> list) {
    final every = widget.pollEvery;
    if (list.isEmpty || every == null) return;
    final left = list.map((p) => p.expiresAt).reduce((a, b) => a.isBefore(b) ? a : b).difference(DateTime.now());
    // The clock of a phone may be wrong: never sooner than the usual reading, never later than a ride may wait.
    _live?.readIn(left < every ? every : left > const Duration(seconds: 30) ? const Duration(seconds: 30) : left + const Duration(milliseconds: 300));
  }

  /// Refused one after the other by a full server: asked less and less often, like the rest ([LiveRefresh]).
  int _nearbyRefused = 0;
  Future<void> _refreshNearby() async {
    if (!_canReceive || _destination == null) return;
    try {
      final (session, client) = _context();
      final nearby = await _gateway.nearbyClients(session, client);
      _nearbyRefused = 0;
      if (mounted) setState(() => _nearby = nearby);
    } on PhotoProblem catch (problem) {
      _nearbyRefused = Reading.of(problem.failure) == Reading.refused ? _nearbyRefused + 1 : 0;
      // The red lines are only an aid: the proposals stay, and so does what their own reading has to say.
    }
  }

  List<NearbyClientView> get _visibleNearby =>
      _canReceive && _destination != null ? _nearby.where((n) => !_hiddenNearby.contains(n.searchId)).toList() : const [];

  /// Founder, 4 December 2026: his route in black; once a client is added, blue up to that client and black for the
  /// rest; possible clients in orange (those waiting for his answer, and those off his way, almost transparent).
  /// Widest underneath so all stay readable.
  List<RidePath> _drawn(Color black) => [
    // Orange first, underneath everything: almost transparent, it never hides the road.
    for (final n in _visibleNearby) RidePath.nearby([n.pickup, n.dropoff]),
    if (_plan != null) ...RidePath.tour(_ahead(_plan!), _stops.where((s) => s.pickup).firstOrNull?.point, black)
    else if (_stops.isEmpty && _myRoute != null) RidePath.normal(_ahead(_myRoute!), black),
    if (_canReceive && _proposalsFor == mapsSetting.shown)
      for (final p in _proposals)
        if (p.route != null) RidePath.client(p.route!),
  ];

  WayLeft? _aheadOf;

  /// Founder, 19 December 2026 (« la route prise par le chauffeur […] se mette à jour en fonction de celle du chauffeur »):
  /// only the road ahead of the car is drawn, starting at the car; the part already driven goes away. Off it, the whole
  /// road stays until the server draws a new one from where the car is.
  List<RidePoint> _ahead(List<RidePoint> road) =>
      roadAhead(identical(_aheadOf?.road, road) ? _aheadOf! : (_aheadOf = WayLeft(road)), _position);

  /// The rest of the tour, in order: the stops, then his direction.
  List<RidePoint> get _tour => [for (final s in _stops) s.point, ?_destination];

  /// With a client on board or coming, or an object to bring back, the map switches to navigation by itself.
  void _navigateNow() {
    if (!_following && (_returnDriven != null || _rides.any((r) => r.active))) _toggleFollow();
  }

  void _toggleFollow() {
    platform_alert.prepareNewRideAlert();
    setState(() => _setFollowing(!_following));
    _startTimers();
    if (_following) _run(() => _sendPresence(true), quiet: true);
  }

  /// The shell around the page takes its tabs away meanwhile, or brings them back.
  void _setFollowing(bool following) {
    if (following == _following) return;
    _following = following;
    if (!following) {
      _tripMuted = false;
      _lastStreet = _lastTurn = _onStreet = _turnInstruction = null;
      stopDriverVoice();
    }
    _panelOpen = false;
    // A line shown just before he starts goes up with him.
    if (following) ScaffoldMessenger.maybeOf(context)?.removeCurrentSnackBar();
    DrivingNotification(following).dispatch(context);
  }

  void _openPanel(bool open) { if (open != _panelOpen) setState(() => _panelOpen = open); }

  /// After an answer or a step, the tour changes: ask the server for the new one at once.
  Future<void> _refreshTour() async {
    if (_online) await _sendPresence(true);
  }

  Widget _legend(List<RidePath> drawn) => Wrap(spacing: 12, runSpacing: 4, children: [
    for (final path in {for (final p in drawn) p.name: p}.values)
      _swatch(path.color, switch (path.name) {
        'normal' => tr('Ton trajet'),
        'approche' => tr('Jusqu’à ton client'),
        'client' => tr('Client qui attend ta réponse'),
        'nearby' => tr('Client hors de ton chemin'),
        _ => tr('Ton trajet avec tes clients'),
      }),
  ]);

  Widget _swatch(Color color, String label) => Row(mainAxisSize: MainAxisSize.min, children: [
    Container(width: 18, height: 6, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
    const SizedBox(width: 6),
    Flexible(child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
  ]);

  Future<void> _answer(DriverProposalView proposal, bool accept) => _run(() async {
      _voiceLater?.cancel();
      stopDriverVoice();
    final (session, client) = _context();
    final ride = await _gateway.answerProposal(session, client, proposal.proposalId, accept);
    if (!mounted) return;
    setState(() {
      _proposals = _proposals.where((p) => p.proposalId != proposal.proposalId).toList();
      if (ride != null) _rides = [..._rides, ride];
    });
    if (ride != null) {
      _followClient(ride);
      await _refreshTour();
      _navigateNow();
    }
  });

  /// True when his direction is the one of a client he took with none of his own.
  bool _directionFromClient = false;

  /// Founder, 19 December 2026: with no direction of his own, accepting a client makes the client's destination his
  /// direction, so that the next clients offered go that way; once the car is empty again, the whole town comes back.
  void _followClient(CityRideView ride) {
    if (_destination != null) return;
    setState(() {
      _destination = ride.dropoff;
      _whereTo.text = withElision(tr('Vers la destination de {who}', {'who': ride.clientFirstName ?? tr('ton client')}),
          ride.clientFirstName ?? '');
      _directionFromClient = true;
    });
    _tell(tr('Ta direction suit celle de ton client : les nouvelles courses vont dans ce sens.'), seconds: 5);
    if (_online) _run(() => _sendPresence(true), quiet: true);
  }

  /// R15: he takes a client off his way (swipe to the right on a red one).
  Future<void> _take(NearbyClientView n) => _run(() async {
    final (session, client) = _context();
    final ride = await _gateway.takeNearby(session, client, n.searchId);
    if (!mounted) return;
    setState(() {
      _nearby = _nearby.where((x) => x.searchId != n.searchId).toList();
      _rides = [..._rides, ride];
    });
    _followClient(ride);
    await _refreshTour();
    _navigateNow();
  });

  Future<void> _scan(CityRideView ride) async {
    final scan = await scanBoardingQr(context);
    if (scan == null || !mounted) return;
    if (scan.reservationId != ride.reservationId.toLowerCase()) {
      setState(() => _message = tr('Ce QR code est celui d’une autre course.'));
      return;
    }
    await _act(ride, 'board', code: scan.code);
  }

  /// The client still at the door, his code not entered yet.
  bool _waitsForCode(String reservationId) => _rides.any((r) => r.reservationId == reservationId && r.state == 'driver_arrived');
  /// The rides whose code the server refuses for good ([lockedRideText]).
  final Set<String> _lockedRides = {};
  bool _locked(CityRideView ride) => ride.state == 'driver_arrived' && _lockedRides.contains(ride.reservationId);
  /// The ride whose six digits are asked, and whether they still are.
  String? _codeOf;
  final _codeWaiting = ValueNotifier(false);

  /// The six digits, in one window over the map: a wrong code is read there, where it was typed.
  Future<void> _askCode(CityRideView ride) async {
    _codeOf = ride.reservationId;
    _codeWaiting.value = _waitsForCode(ride.reservationId);
    var giveUp = false;
    await askBoardingCode(context, who: ride.clientFirstName, waiting: _codeWaiting,
        onHelp: _incidents.available ? () => _report(ride) : null,
        locked: () => _lockedRides.contains(ride.reservationId), onCancel: () => giveUp = true, send: (code) async {
      await _act(ride, 'board', code: code);
      return _waitsForCode(ride.reservationId) ? _message ?? tr('La réponse n’est pas arrivée. Réessaie.') : null;
    });
    if (giveUp && mounted) await _confirmCancel(ride);
  }

  String _mode(CityRideView ride) => ride.mode == 'vip' ? 'VIP' : seatsText(ride.seats);

  /// Which client, when he carries several.
  String _whose(CityRideView ride) => [?ride.clientFirstName, _mode(ride)].join(' · ');

  /// The ride may have ended while the question was open (the client cancelled): then nothing is sent, its card says why.
  bool _still(CityRideView ride, Set<String> states) =>
      mounted && _rides.any((r) => r.reservationId == ride.reservationId && states.contains(r.state));

  /// Founder, 15 December 2026 (« Oui, ajoute »): both end the ride for good, so never at the first touch.
  Future<void> _confirmCancel(CityRideView ride) async {
    final ok = await askBefore(context, title: tr('Annuler cette course ?'),
        text: '${_whose(ride)}\n\n${tr('Le client est prévenu. S’il a déjà payé, il est remboursé en entier. Tu ne pourras pas revenir en arrière.')}',
        keep: tr('Garder'), act: tr('Annuler la course'));
    if (ok && _still(ride, _cancellable)) await _act(ride, 'cancel');
  }

  Future<void> _confirmAbsent(CityRideView ride) async {
    final ok = await askBefore(context, title: tr('Déclarer ce client absent ?'),
        text: '${_whose(ride)}\n\n${tr('Il est prévenu et remboursé en entier. Tu ne gagnes rien sur cette course et tu ne pourras pas revenir en arrière.')}',
        keep: tr('Retour'), act: tr('Déclarer absent'));
    if (ok && _still(ride, const {'driver_arrived'})) await _act(ride, 'client_absent');
  }

  /// Before boarding only, as on the server.
  static const _cancellable = {'awaiting_payment', 'confirmed', 'driver_arrived'};

  Future<void> _act(CityRideView ride, String action, {String? code}) => _run(() async {
    final (session, client) = _context();
    final CityRideView fresh;
    try {
      fresh = await _gateway.driverRideAction(session, client, ride.reservationId, action, code);
    } on PhotoProblem catch (problem) {
      if (problem.failure == PhotoFailure.boardingLocked) _lockedRides.add(ride.reservationId);
      rethrow;
    }
    if (!mounted) return;
    setState(() {
      _rides = [for (final r in _rides) r.reservationId == fresh.reservationId ? fresh : r];
      if (action == 'board') _panelOpen = false;
    });
    if (action != 'arrive') await _refreshTour();
  });

  /// Rides whose client has just paid: said on the driving bar for twelve seconds.
  final Set<String> _justPaid = {};
  Timer? _justPaidGone;

  /// The shares not in his earnings yet; null while it is not known.
  final Map<String, ArrivalQuestionView?> _waitingShares = {};
  DateTime _sharesRead = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _sharesAgain;

  Future<void> _readShares(List<String> rides) async {
    _sharesRead = DateTime.now();
    final read = await readArrivals(widget.login);
    if (!mounted) return;
    if (read != null) {
      ArrivalQuestionView? waiting(String id) => read.where((a) => a.viewerRole == 'driver' && a.reservationId == id).firstOrNull;
      // It no longer waits: paid, or given back to the client by the assistance. Only the ride itself says what is left.
      final settled = <String, CityRideView>{};
      for (final id in rides) {
        if (waiting(id) != null) continue;
        try {
          final (session, client) = _context();
          settled[id] = await _gateway.cityRide(session, client, id);
        } on PhotoProblem {
          // Not known yet: it is read again, and nothing is said before.
        }
      }
      if (!mounted) return;
      setState(() {
        for (final id in rides) {
          final row = waiting(id);
          if (row != null) _waitingShares[id] = row;
          if (settled.containsKey(id)) _waitingShares.remove(id);
        }
        _rides = [for (final r in _rides) r.state == 'finished' ? settled[r.reservationId] ?? r : r];
      });
    }
    _followShares();
  }

  /// Offline, nothing else reads the server: a share still on the screen is read again until it is his.
  void _followShares() {
    _sharesAgain?.cancel();
    if (widget.pollEvery == null) return;
    _sharesAgain = Timer(const Duration(seconds: 30), () {
      final waiting = [for (final r in _rides) if (r.state == 'finished' && _waitingShares.containsKey(r.reservationId)) r.reservationId];
      if (!mounted || waiting.isEmpty) return;
      _online || _carrying ? _followShares() : unawaited(_readShares(waiting));
    });
  }

  /// Founder, 16, 29, 31 December 2026 then 1 January 2027: a ride is paid once its client says they arrived, or an hour later
  /// at most when they stay silent, unless their phone is far from the arrival: then the assistance decides, and the driver
  /// who ends it more than 500 m away knows it before.
  Future<void> _finish(CityRideView ride) async {
    if (widget.login.gateway is! ArrivalGateway) return _act(ride, 'finish');
    if (_online) await _run(() => _sendPresence(true), quiet: true);
    if (!mounted || !_still(ride, const {'boarded'})) return;
    final here = _online ? _position : null, away = here == null ? null : metresBetween(here, ride.dropoff);
    if (away == null || away > arrivalMetres) {
      final ok = await askBefore(context, title: tr('Terminer loin de l’arrivée ?'),
          text: '${away == null ? tr('Ta position n’est pas connue.') : tr('Tu es à {distance} de l’arrivée.', {'distance': shortDistance(away)})} '
              '${tr('Si ton client ne répond pas, tes {driverXaf} F arrivent 1 h après. Si son téléphone est loin de l’arrivée, l’assistance décide.', {'driverXaf': ride.driverXaf})}',
          keep: tr('Continuer la course'), act: tr('Terminer quand même'));
      if (!ok || !_still(ride, const {'boarded'})) return;
    }
    _waitingShares[ride.reservationId] = null;
    await _act(ride, 'finish');
    unawaited(_after.expect());
    if (_still(ride, const {'finished'})) await _readShares([ride.reservationId]);
  }

  /// Founder, 30 December 2026: a client left something in the car, up to 30 minutes after the ride.
  late final _after = AfterRides.of(widget.login);
  AfterRideView? _calling;

  void _afterChanged() {
    if (!mounted) return;
    _calling = _after.takeRing() ?? _calling;
    _hearRing();
    setState(() {});
  }

  /// Heard here while the app is in front; behind, the phone's own notification has rung. A ride offered comes first: it
  /// lasts thirty seconds, and the call is heard right after. No name aloud nor outside the app: its owner typed it.
  void _hearRing() {
    final rang = _calling;
    if (rang == null || _ringing) return;
    _calling = null;
    final now = _after.ride(rang.reservationId), life = WidgetsBinding.instance.lifecycleState;
    if (now == null || !_after.newRing(now) || life != null && life != AppLifecycleState.resumed) return;
    try { widget.newRideAlert(); } on Object { /* written on the screen too */ }
    final text = tr('Ton client a oublié quelque chose dans ta voiture');
    widget.stay.newRide(text, tr('Ouvre Ouimoon pour répondre.'), const Duration(seconds: 30));
    _voiceLater?.cancel();
    _voiceLater = Timer(const Duration(milliseconds: 1400), () {
      if (!mounted || _following && _tripMuted) return;
      _lastSpeech = widget.now();
      try { widget.voice('$text.'); } on Object { /* the bar says it */ }
    });
  }

  /// Paid by the client and not in his earnings: under way, or ended and waiting for the client or the assistance.
  bool _shareWaits(CityRideView ride) => _shareGone(ride) ? false : ride.state == 'finished' ? _waitingShares.containsKey(ride.reservationId)
      : const {'confirmed', 'driver_arrived', 'boarded'}.contains(ride.state);

  /// Ended, paid, then given back to the client by the assistance: nothing is left to him.
  bool _shareGone(CityRideView ride) => ride.state == 'finished' && ride.driverXaf == 0;

  /// What a ride that ended says: the share is in his earnings, waits for the client, or is not known yet.
  String _endText(CityRideView ride) {
    if (_shareGone(ride)) return tr('Course terminée : ta part a été reprise après la décision de l’assistance.');
    if (ride.state != 'finished' || !_waitingShares.containsKey(ride.reservationId)) return driverStateLabel(ride.state);
    final waiting = _waitingShares[ride.reservationId];
    return waiting == null ? tr('Course terminée. Regarde ta part dans « Mon argent ».') : waitingRideText(waiting);
  }

  /// Founder, 9 December 2026: messages with the other party inside Ouimoon (no phone number circulates).
  RideChatGateway? get _chat => widget.login.gateway is RideChatGateway ? widget.login.gateway as RideChatGateway : null;
  final Map<String, int> _seenChat = {};

  Future<void> _openChat(CityRideView ride) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => RideChatPage(login: widget.login, ride: ride,
        onSeen: (count) => _seenChat[ride.reservationId] = count)));
    if (mounted) setState(() {});
  }

  Widget _chatButton(CityRideView ride) => ContactRow(login: widget.login, ride: ride, seen: _seenChat[ride.reservationId] ?? 0, onChat: () => _openChat(ride));

  /// Founder, 31 December 2026: paid and under way, the two may also call each other.
  late final _calls = VoiceCalls.of(widget.login);
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _calls.rides(this, callableRides(_rides));
  }

  /// Founder, 9 December 2026: the driver proposes another meeting point, or answers the client's.
  MeetingPointGateway? get _meeting => widget.login.gateway is MeetingPointGateway ? widget.login.gateway as MeetingPointGateway : null;

  Future<void> _proposeMeeting(CityRideView ride) async {
    final point = await Navigator.of(context).push<RidePoint>(MaterialPageRoute(builder: (_) =>
        MeetingPointPage(mapBuilder: widget.mapBuilder, point: ride.pickup, choose: true)));
    if (point == null || !mounted) return;
    await _meetingCall(ride, (session, client) => _meeting!.proposeMeetingPoint(session, client, ride.reservationId, point));
  }

  Future<void> _answerMeeting(CityRideView ride, bool accept) => _meetingCall(ride, (session, client) =>
      _meeting!.answerMeetingPoint(session, client, ride.reservationId, accept, ride.meetingProposal!.point));

  Future<void> _meetingCall(CityRideView ride, Future<CityRideView> Function(LoginSession, String) call) => _run(() async {
    final (session, client) = _context();
    CityRideView fresh;
    String? text;
    try {
      fresh = await call(session, client);
    } on PhotoProblem catch (problem) {
      text = meetingMessage(problem);
      if (text == null) rethrow;
      fresh = await _gateway.cityRide(session, client, ride.reservationId);
    }
    if (!mounted) return;
    setState(() {
      _rides = [for (final r in _rides) r.reservationId == fresh.reservationId ? fresh : r];
      _message = text;
    });
    await _refreshTour();
  });

  void _viewMeeting(CityRideView ride) => Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) =>
      MeetingPointPage(mapBuilder: widget.mapBuilder, point: ride.meetingProposal!.point, choose: false)));

  void _close(CityRideView ride) => setState(() {
    _rides = _rides.where((r) => r.reservationId != ride.reservationId).toList();
    _message = null;
  });

  /// « 1 min » at least, as the driving bar says it.
  String _minutes(int seconds) => '${math.max(1, (seconds / 60).round())} min';

  Widget _placeField(_Spot spot, TextEditingController controller, String label, IconData icon, RidePoint? chosen) =>
      TextField(
        controller: controller,
        enabled: !_busy && !_online,
        onTap: () => setState(() { _spot = spot; _places = const []; }),
        onChanged: (text) => _typedPlace(spot, text),
        decoration: InputDecoration(
          hintText: label,
          prefixIcon: Icon(icon),
          filled: true,
          fillColor: Theme.of(context).colorScheme.surfaceContainerHigh,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(OuimoonRadius.small), borderSide: BorderSide.none),
          suffixIcon: chosen == null
              ? null
              : spot == _Spot.there
                  ? IconButton(tooltip: tr('Sans direction'), icon: const Icon(Icons.clear),
                      onPressed: _busy ? null : () => setState(() { _destination = null; _whereTo.clear(); }))
                  : const Icon(Icons.check_circle_outline),
        ),
      );

  List<Widget> _suggestions(_Spot spot) => [
    if (_spot == spot && _places.isEmpty && _nothingFor != null && _nothingFor == (spot == _Spot.here ? _where : _whereTo).text.trim())
      Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Semantics(liveRegion: true,
          child: Text(tr('Aucun lieu trouvé. Vérifie l’écriture, ou touche l’endroit sur la carte.')))),
    if (_spot == spot)
      for (final place in _places)
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.location_on_outlined),
          title: Text(place.mainText),
          subtitle: place.secondaryText.isEmpty ? null : Text(place.secondaryText),
          onTap: _busy ? null : () => _choosePlace(place),
        ),
    if (_spot == spot && PlaceSources.due(_places)) const PlaceSources(),
  ];

  /// One ride: what to do next, one main button, the way there.
  Widget _rideCard(ThemeData theme, CityRideView ride, int index, int count) {
    final who = ride.clientFirstName ?? tr('le client');
    final mode = _mode(ride);
    final title = switch (ride.state) {
      'awaiting_payment' => tr('Course acceptée : le client a 3 minutes pour payer.'),
      'confirmed' => tr('Aller chercher {who}', {'who': who}),
      'driver_arrived' => tr('Tu es au départ : demande le code à {who}', {'who': who}),
      'boarded' => tr('Déposer {who}', {'who': who}),
      _ => _endText(ride),
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(OuimoonRadius.medium),
          border: Border.all(color: ride.active ? theme.colorScheme.primary : theme.colorScheme.outlineVariant, width: ride.active ? 2 : 1)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (count > 1) Text(tr('Course {v1} sur {count}', {'v1': index + 1, 'count': count}), style: theme.textTheme.bodySmall),
        if (ride.active) Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))
        // Over: whether it went well is seen before it is read.
        else OutcomeLine(title, ride.state != 'finished' || _shareGone(ride) ? Outcome.bad : _shareWaits(ride) ? Outcome.waiting : Outcome.good,
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        // Founder, 22 December 2026 (K84): what the client's identity video is for. Nothing is ever said without it.
        if (ride.clientFirstName != null && _verified.contains(ride.reservationId))
          Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Row(children: [
            Icon(Icons.verified_outlined, size: 18, color: theme.colorScheme.primary),
            const SizedBox(width: 6),
            Flexible(child: Text(tr('Identité vérifiée'), style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
          ])),
        // Founder, 9 December 2026: the driver sees only what he earns, never the client's price.
        // Founder, 15 December 2026 (« Oui, corrige »): nothing promised on a ride cancelled, unpaid or without its client.
        // Founder, 29 December 2026: paid by the client, his share is seen from then on, and is his once both confirmed.
        if (_shareWaits(ride)) Padding(padding: const EdgeInsets.only(top: 6), child: ShareWaiting(driverXaf: ride.driverXaf, sign: ride.active,
            detail: ride.active ? tr('{mode} · versés dès que ton client confirme l’arrivée.', {'mode': mode}) : mode))
        else if (ride.state == 'finished' && !_shareGone(ride))
          Padding(padding: const EdgeInsets.only(top: 6), child: Text(
              tr('Tu as gagné {driverXaf} F · {mode}', {'mode': mode, 'driverXaf': ride.driverXaf}),
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)))
        else Text(ride.active ? tr('{mode} · tu gagnes {driverXaf} F', {'mode': mode, 'driverXaf': ride.driverXaf})
                : tr('{mode} · aucun gain', {'mode': mode}),
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 10),
        if (_meeting != null)
          ...meetingPointSection(context, ride, busy: _busy, onPropose: () => _proposeMeeting(ride),
              onAnswer: (accept) => _answerMeeting(ride, accept), onView: () => _viewMeeting(ride)),
        if (_chat != null && activeRideStates.contains(ride.state)) _chatButton(ride),
        if (!ride.active) if (_after.ride(ride.reservationId) case final open?) Padding(padding: const EdgeInsets.only(top: 6), child: OutlinedButton.icon(
            onPressed: () => openAfterRide(context, widget.login, open), icon: const Icon(lostItemIcon), label: Text(tr('Objet trouvé ?')))),
        if (ride.state == 'confirmed')
          Padding(padding: const EdgeInsets.only(top: 8), child: FilledButton.icon(onPressed: _busy ? null : () => _act(ride, 'arrive'),
              icon: const Icon(Icons.person_pin_circle_outlined), label: Text(tr('Je suis arrivé au départ')))),
        if (_locked(ride)) ...[
          Text(lockedRideText, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 8),
          FilledButton.icon(onPressed: _busy ? null : () => _confirmCancel(ride), icon: const Icon(Icons.close),
              label: Text(tr('Annuler la course'))),
        ] else if (ride.state == 'driver_arrived') ...[
          // Founder, 12 December 2026: scanning the client's QR code boards him at once; the code stays for the others.
          if (canScanQr) ...[
            FilledButton.icon(onPressed: _busy ? null : () => _scan(ride), icon: const Icon(Icons.qr_code_scanner),
                label: Text(tr('Scanner le QR code du client'))),
            const SizedBox(height: 8),
          ],
          if (canScanQr) OutlinedButton.icon(onPressed: _busy ? null : () => _askCode(ride), icon: const Icon(Icons.dialpad),
              label: Text(tr('Écrire le code du client')))
          else FilledButton.icon(onPressed: _busy ? null : () => _askCode(ride), icon: const Icon(Icons.dialpad),
              label: Text(tr('Écrire le code du client'))),
          TextButton(onPressed: _busy ? null : () => _confirmAbsent(ride), child: Text(tr('Client absent (après 5 min)'))),
        ],
        if (ride.state == 'boarded' && _ending.contains(ride.reservationId))
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(
              _leftOpen.contains(ride.reservationId) ? tr('As-tu oublié de terminer la course ? Tant qu’elle reste ouverte, ton argent attend.')
                  : tr('Termine la course dès que ton client descend, et rappelle-lui de valider son arrivée : tu es payé aussitôt.'),
              style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
        if (ride.state == 'boarded')
          Padding(padding: const EdgeInsets.only(top: 8), child: FilledButton.icon(onPressed: _busy ? null : () => _finish(ride),
              icon: const Icon(Icons.check_circle_outline), label: Text(tr('Terminer la course')))),
        if (_cancellable.contains(ride.state) && !_locked(ride))
          TextButton(onPressed: _busy ? null : () => _confirmCancel(ride), child: Text(tr('Annuler cette course (client remboursé)'))),
        // During the ride and once it ended, as for the client; not before it is paid.
        if (_incidents.available && reportableRide(ride))
          TextButton.icon(onPressed: () => _report(ride), icon: const Icon(Icons.report_outlined),
              label: Text(tr('Signaler un problème'))),
        if (!ride.active) Padding(padding: const EdgeInsets.only(top: 10),
            child: FilledButton(onPressed: () => _close(ride), child: Text(tr('Fermer')))),
      ]),
    );
  }

  /// Measure only a trip shape supplied for the current map and matching both stops.
  String? _proposalDistance(DriverProposalView p) {
    final path = p.route;
    if (_proposalsFor != mapsSetting.shown || path == null || path.length < 2 ||
        metresBetween(path.first, p.pickup) > 250 || metresBetween(path.last, p.dropoff) > 250) {
      return null;
    }
    var metres = 0.0;
    for (var i = 1; i < path.length; i++) {
      metres += metresBetween(path[i - 1], path[i]);
    }
    return metres > 0 ? shortDistance(metres) : null;
  }

  /// The server supplies stop positions and a pickup time, but no passenger address labels.
  Widget _proposalCard(ThemeData theme, DriverProposalView p, int others, {required bool preview}) {
    final scheme = theme.colorScheme, distance = _proposalDistance(p);
    final mode = p.mode == 'vip' ? 'VIP' : tr('Partagé');
    final from = _placeBy(p.pickup);
    final destination = p.dropoff == _destination && _whereTo.text.trim().isNotEmpty && !_directionFromClient
        ? _whereTo.text : _placeBy(p.dropoff) ?? tr('Point sur la carte');
    final title = theme.textTheme.headlineSmall?.copyWith(fontSize: 23, letterSpacing: -0.8, fontWeight: FontWeight.w700, height: 1.28);
    final small = theme.textTheme.bodySmall?.copyWith(fontSize: 12, color: scheme.onSurfaceVariant, height: 1.3);
    final amount = tr('Tu gagnes {driverXaf} F', {'driverXaf': p.driverXaf});
    final sum = francs(p.driverXaf), number = amount.indexOf(sum);
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(9));
    final answerStyle = theme.textTheme.titleMedium?.copyWith(fontSize: 16, fontWeight: FontWeight.w700, letterSpacing: -0.2);
    // The time to the client on its own, never cut by a long street name.
    Widget stop(String label, String name, {String? away}) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 6, children: [
        Text(label, style: small),
        if (away != null) Text(away, style: small?.copyWith(color: scheme.onSurface, fontWeight: FontWeight.w700)),
      ]),
      Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium?.copyWith(
          fontSize: 16, height: 1.25, letterSpacing: -0.35, fontWeight: FontWeight.w700)),
    ]);

    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Flexible(child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
              child: Text(tr('Nouvelle course'), style: title))),
          if (preview) IconButton(tooltip: tr('Actualiser'), icon: const Icon(Icons.refresh_rounded, size: 21),
              onPressed: _busy ? null : () => _run(() => _refreshNow(shares: true))),
          const SizedBox(width: 6),
          _Countdown(key: ValueKey(p.proposalId), until: p.expiresAt),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(flex: 3, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            // Each sign beside its own stop, whatever the length of the street names.
            IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(width: 20, child: Column(children: [
                const SizedBox(height: 3),
                Container(width: 13, height: 13, decoration: BoxDecoration(shape: BoxShape.circle,
                    border: Border.all(width: 4, color: scheme.brightness == Brightness.dark ? const Color(0xFF5392FF) : const Color(0xFF1D5FD6)))),
                Expanded(child: Container(width: 1.5, color: scheme.outlineVariant)),
              ])),
              const SizedBox(width: 7),
              Expanded(child: Padding(padding: const EdgeInsets.only(bottom: 10), child: from == null
                  ? stop(tr('Départ'), tr('Client à {v1} de route', {'v1': _minutes(p.pickupSeconds)}))
                  : stop(tr('Départ'), from, away: tr('à {v1} de toi', {'v1': _minutes(p.pickupSeconds)})))),
            ])),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 20, child: Padding(padding: const EdgeInsets.only(top: 3), child: Center(child: Container(width: 12, height: 12,
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(2), border: Border.all(width: 4, color: scheme.onSurface)))))),
              const SizedBox(width: 7),
              Expanded(child: stop(tr('Destination'), destination)),
            ]),
          ])),
          const SizedBox(width: 8),
          Expanded(flex: 2, child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            // The words above, the sum whole on its own line: it is what he decides on, in a few seconds.
            FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: Text.rich(TextSpan(style: small, children: [
              if (number > 0) TextSpan(text: '${amount.substring(0, number).trimRight()}\n'),
              TextSpan(text: number < 0 ? amount : amount.substring(number), style: title?.copyWith(
                  color: scheme.onSurface, fontFeatures: const [FontFeature.tabularFigures()])),
            ]), textAlign: TextAlign.end)),
            Text(distance == null ? mode : '$mode · $distance', style: small, textAlign: TextAlign.end),
          ])),
        ]),
        if (_destination != null) _proposalDetail(theme, Icons.alt_route_rounded,
            tr('Détour sur ton chemin : {v1}', {'v1': _minutes(p.detourSeconds)})),
        if (others > 0) Text(others == 1 ? tr('+ 1 autre en attente') : tr('+ {others} autres en attente', {'others': others}), style: small),
        Divider(height: 25, color: scheme.outlineVariant),
        Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8, runSpacing: 4, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.people_outline_rounded, size: 19),
            const SizedBox(width: 7),
            Flexible(child: Text(p.seats == 1 ? tr('1 personne') : tr('{n} personnes', {'n': p.seats}),
                style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
          ]),
          DecoratedBox(decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(15)),
              child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Text(tr('Paiement dans l’appli'), style: small?.copyWith(color: scheme.onSurface, fontWeight: FontWeight.w700)))),
        ]),
      ]))),
      const SizedBox(height: 15),
      Row(children: [
        Expanded(child: OutlinedButton(style: OutlinedButton.styleFrom(padding: _answerPadding, minimumSize: const Size(48, 51), textStyle: answerStyle,
            backgroundColor: scheme.surfaceContainerHigh, foregroundColor: scheme.onSurface, side: BorderSide.none, shape: shape),
            onPressed: _busy ? null : () => _answer(p, false), child: _answerLabel(tr('Refuser')))),
        const SizedBox(width: 10),
        Expanded(child: FilledButton(style: FilledButton.styleFrom(padding: _answerPadding, minimumSize: const Size(48, 51), textStyle: answerStyle,
            backgroundColor: scheme.primary, foregroundColor: scheme.onPrimary, shape: shape),
            onPressed: _busy ? null : () => _answer(p, true), child: _answerLabel(tr('Accepter')))),
      ]),
    ]);
  }

  Widget _proposalDetail(ThemeData theme, IconData icon, String label) => Row(children: [
    Icon(icon, size: 17, color: theme.colorScheme.onSurfaceVariant),
    const SizedBox(width: 6),
    Expanded(child: Text(label, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
  ]);

  /// One line on every screen: on a 320 px phone « Refuser » was cut in two.
  static const _answerPadding = EdgeInsets.symmetric(horizontal: 8);
  Widget _answerLabel(String label) => FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1));

  /// A card that a swipe answers: to the right [right] (green), to the left [left] (red). The buttons stay for those who
  /// prefer to tap.
  Widget _swipe({required String key, required Future<bool> Function() onRight, required Future<bool> Function() onLeft,
      required String right, required String left, required Widget child}) {
    final scheme = Theme.of(context).colorScheme;
    Widget side(Alignment at, Color color, IconData icon, String label) {
      // The night's green and red are pale: white would not read on them, in full sun even less.
      final ink = ThemeData.estimateBrightnessForColor(color) == Brightness.dark ? Colors.white : Colors.black;
      return Container(
        alignment: at,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: ink),
          const SizedBox(width: 6),
          Text(label, style: TextStyle(color: ink, fontWeight: FontWeight.w700)),
        ]),
      );
    }
    return Padding(padding: const EdgeInsets.only(bottom: 8), child: Dismissible(
      key: ValueKey(key),
      background: side(Alignment.centerLeft, successColor(scheme), Icons.check, right),
      secondaryBackground: side(Alignment.centerRight, scheme.error, Icons.close, left),
      confirmDismiss: (direction) => direction == DismissDirection.startToEnd ? onRight() : onLeft(),
      child: child,
    ));
  }

  Widget _nearbyCard(ThemeData theme, NearbyClientView n) {
    final here = _position;
    final km = here == null ? null : _kilometres(here, n.pickup);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: theme.colorScheme.surface, borderRadius: BorderRadius.circular(OuimoonRadius.medium),
          border: Border.all(color: RidePath.orange.withValues(alpha: .4))),
      child: Row(children: [
        const Icon(Icons.alt_route, color: RidePath.orange),
        const SizedBox(width: 10),
        Expanded(child: Text(km == null ? tr('Client hors de ton chemin · {places}', {'places': seatsText(n.seats)})
            : tr('Client hors de ton chemin · {places} · à environ {km} km', {'places': seatsText(n.seats), 'km': km}))),
        // The same answers as the swipe, for a mouse or anyone who prefers to tap.
        IconButton(tooltip: tr('Ignorer'), onPressed: _busy ? null : () => setState(() => _hiddenNearby.add(n.searchId)),
            icon: const Icon(Icons.close)),
        IconButton(tooltip: tr('Prendre'), onPressed: _busy ? null : () => _take(n), icon: const Icon(Icons.check)),
      ]),
    );
  }

  static String _kilometres(RidePoint a, RidePoint b) {
    final dLat = (a.latitude - b.latitude) * 111, dLon = (a.longitude - b.longitude) * 111 * math.cos(a.latitude * math.pi / 180);
    return decimalText(math.sqrt(dLat * dLat + dLon * dLon), 1);
  }

  @override
  Widget build(BuildContext context) {
    // Online, a page opened again would keep its ringtone quiet until the first touch.
    newVersion.busy(this, _online || _carrying);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final drawn = _drawn(scheme.primary);
    final tour = _tour;
    // His clients in blue; the possible ones in orange.
    final mine = [for (final s in _stops) if (s.pickup) s.point];
    final possible = [
      if (_canReceive) for (final p in _proposals) p.pickup,
      for (final n in _visibleNearby) n.pickup,
    ];
    final offer = _canReceive ? _proposals.firstOrNull : null;
    final media = MediaQuery.of(context);
    // Keep an ongoing trip on its own route when another client sends a request.
    final preview = !_following && offer != null;
    final expanded = _offerExpanded ?? (media.size.width >= 720 && media.size.height >= 1000);
    final toggleOffer = preview && !_carrying && _message == null;
    final compactOffer = toggleOffer && !expanded;
    // A phone lying down: the dashboard on the left, the map beside it.
    final lying = _following && media.size.width > media.size.height && media.size.height < 500;
    final guidance = !_following || _panelOpen || (lying && _notice != null) || (offer != null && media.size.height < 720)
        ? null : _guidance(compact: media.size.height < 640);
    return PopScope(
      canPop: !(_following && _panelOpen) && !(toggleOffer && _offerExpanded == true),
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (toggleOffer) {
          setState(() => _offerExpanded = false);
        } else {
          _openPanel(false);
        }
      },
      child: Scaffold(
      body: Stack(children: [
        Positioned.fill(child: RidePreview3D(active: preview, bottom: preview ? _offerHeight : 0, child: DrivingView(
            held: _lookingAround,
            inset: !_following ? EdgeInsets.zero : lying ? EdgeInsets.only(left: _dashboardWidth(media)) : EdgeInsets.only(bottom: _barSize.height),
            child: RoadMarks(reports: _online ? _roadReports : const [], onTap: _openRoad,
            child: OffWayClients(places: {for (final n in _visibleNearby) n.pickup}, child: Builder(builder: (context) => widget.mapBuilder(context, _position,
                preview ? offer.dropoff : _destination ?? (_stops.isEmpty ? null : _stops.last.point),
            (point) {
              if (_online) return;
              setState(() {
                if (_spot == _Spot.there) {
                  _destination = point;
                  _whereTo.text = tr('Point choisi sur la carte');
                } else {
                  _position = point;
                  _where.text = tr('Point choisi sur la carte');
                }
                _places = const [];
              });
            }, paths: drawn, clients: mine, prospects: possible, driver: _following ? _position : null, follow: _following, heading: _heading))))))),
        if (lying) ...[
          _dashboard(theme, media, drawn, tour, offer),
          if (guidance != null)
            Align(alignment: Alignment.topCenter, child: SafeArea(left: false, bottom: false, child: Padding(
                padding: EdgeInsets.fromLTRB(_dashboardWidth(media) + 10, 10, 10, 0), child: CallCardBelow(login: widget.login, top: 10, child: guidance)))),
          if (_notice != null)
            Align(alignment: Alignment.topCenter, child: SafeArea(left: false, bottom: false, child: Padding(
                padding: EdgeInsets.fromLTRB(_dashboardWidth(media) + 10, 10, 10, 0), child: _noticeCard(scheme)))),
        ] else ...[
          if (preview)
            _offerHeader(scheme, compactOffer, toggleOffer)
          else if (widget.title.isNotEmpty)
            SafeArea(child: Padding(padding: const EdgeInsets.all(12), child: _backButton(scheme))),
          // A temporary alert takes priority over the next stop, clear of the back arrow.
          if (guidance != null)
            Align(alignment: Alignment.topCenter, child: SafeArea(bottom: false, child: Padding(
                padding: EdgeInsets.fromLTRB(widget.title.isEmpty ? 14 : 70, 14, 14, 0), child: CallCardBelow(login: widget.login, top: 14, child: Column(mainAxisSize: MainAxisSize.min, children: [
                  guidance,
                  // Under the next turn, never over it.
                  if (_notice != null) Padding(padding: const EdgeInsets.only(top: 8), child: _noticeCard(scheme)),
                ])))))
          else if (_following && _notice != null)
            Align(alignment: Alignment.topCenter, child: SafeArea(bottom: false, child: Padding(
                padding: EdgeInsets.fromLTRB(widget.title.isEmpty ? 10 : 70, 10, 10, 0), child: CallCardBelow(login: widget.login, top: 10, child: _noticeCard(scheme))))),
          // In a browser the map is a page element that would take the touches meant for the panel over it.
          // Contract E1: with a paid client not yet dropped off, « Urgence » floats just above the panel, over the map.
          Align(alignment: Alignment.bottomCenter, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (_following) _thumbRow() else ...[
              // One round button on the right edge, a thumb away, above the panel: it never covers the way ahead.
              if (_online && _roads != null)
                SizedBox(width: math.min(media.size.width, 640), child: Align(alignment: preview ? Alignment.centerLeft : Alignment.centerRight,
                    child: Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 10), child: _reportButton()))),
              if (_urgent) Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 10), child: UrgencyButton(trip: _emergencyTrip)),
            ],
            if (_following && !_panelOpen)
              MapShield(child: SizeReporter(
                onSize: (size) { if (mounted && size != _barSize) setState(() => _barSize = size); },
                child: Material(color: offer == null ? Colors.transparent : scheme.surface,
                    elevation: offer == null ? 0 : 8, borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
                    child: SafeArea(top: false, child: Center(heightFactor: 1,
                    child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640),
                        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          _bar(short: offer != null, floating: offer == null),
                          if (offer != null) _fixedOffer(theme, offer),
                        ]))))),
              ))
            else
              // Flexible: on a phone lying down, the panel takes what the buttons above it leave, and never runs under the tabs.
              Flexible(child: MapShield(child: SizeReporter(
                onSize: (size) {
                  if (mounted && preview && size.height != _offerHeight) setState(() => _offerHeight = size.height);
                },
                child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: media.size.height * 0.66, maxWidth: 640),
                // A shadow over the map only: it also fell on the bar under the panel, as if the panel were cut there.
                child: DecoratedBox(decoration: BoxDecoration(borderRadius: BorderRadius.vertical(top: Radius.circular(preview ? 26 : 22)),
                    boxShadow: const [BoxShadow(color: Color(0x2E000000), blurRadius: 10, offset: Offset(0, -9))]), child: Material(
                  color: scheme.surface,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(preview ? 26 : 22)),
                  clipBehavior: Clip.antiAlias, // What scrolls never leaves the rounded corners.
                  child: SafeArea(top: false, child: compactOffer
                      ? _fixedOffer(theme, offer, preview: true) : _panel(theme, drawn, tour, offer)),
                )),
              )))),
          ])),
        ],
      ]),
      ),
    );
  }



  Widget _offerHeader(ColorScheme scheme, bool compact, bool toggle) => SafeArea(bottom: false, child: Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
    child: SizedBox(height: 48, child: Stack(alignment: Alignment.center, children: [
      if (toggle) Align(alignment: Alignment.centerLeft, child: OuimoonGlass(radius: 24,
        child: Material(type: MaterialType.transparency, child: IconButton(
          key: const Key('menu-proposition'), tooltip: compact ? tr('Mode chauffeur') : tr('Fermer'),
          onPressed: () => setState(() => _offerExpanded = compact),
          icon: Icon(compact ? Icons.menu_rounded : Icons.close_rounded),
        )))),
      const OuimoonGlass(radius: 24, child: SizedBox(width: 128, height: 40,
          child: Center(child: WakaLogo(height: 23)))),
      if (widget.title.isNotEmpty && !compact)
        Align(alignment: Alignment.centerLeft,
          child: Padding(padding: EdgeInsets.only(left: toggle ? 52 : 0), child: _backButton(scheme))),
    ])),
  ));

  /// Contract E1: a paid client not yet dropped off.
  bool get _urgent => _rides.any((r) => urgencyRideStates.contains(r.state));

  /// With several clients, the alert names the ride furthest along (on board first); the team sees the others beside it.
  EmergencyTrip? get _emergencyTrip {
    for (final state in ['boarded', 'driver_arrived', 'confirmed']) {
      final ride = _rides.where((r) => r.state == state).firstOrNull;
      if (ride == null) continue;
      return EmergencyTrip(login: widget.login, kind: 'ride', reservationId: ride.reservationId, known: () {
        final read = _phoneRead;
        return read != null && DateTime.now().difference(read.$2) < const Duration(minutes: 2) ? read.$1 : null;
      });
    }
    return null;
  }

  Widget _backButton(ColorScheme scheme) => MapShield(child: Material(
    color: scheme.surface, shape: const CircleBorder(), elevation: 3,
    child: IconButton(tooltip: tr('Retour'), onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.arrow_back)),
  ));

  Widget _reportButton() => MapShield(child: RoadReportButton(onReport: _reportRoad, enabled: !_busy));

  /// In navigation, just above the bar, under the thumbs and away from the road: « Urgence » on the left, « Recentrer »
  /// while he looks around, the road report on the right.
  Widget _thumbRow() => Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 10), child: MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3, child: Row(children: [
    if (_urgent) UrgencyButton(trip: _emergencyTrip),
    Expanded(child: Center(heightFactor: 1, child: ValueListenableBuilder(valueListenable: _lookingAround, builder: (context, away, _) => away
        ? Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: RecentreButton(onPressed: () => _lookingAround.value = false))
        : const SizedBox.shrink()))),
    if (_online && _roads != null) _reportButton(),
  ])));

  double _dashboardWidth(MediaQueryData media) => media.padding.left + math.min(360, media.size.width * 0.46);

  /// The phone lying down: the figures and the actions on the left; the map and the thumb buttons on the right.
  Widget _dashboard(ThemeData theme, MediaQueryData media, List<RidePath> drawn, List<RidePoint> tour, DriverProposalView? offer) =>
      Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(width: _dashboardWidth(media), child: MapShield(child: Material(color: theme.colorScheme.surface, elevation: 8,
            child: SafeArea(right: false, child: _panelOpen ? _panel(theme, drawn, tour, offer) : Column(children: [
              Expanded(child: SingleChildScrollView(child: Column(children: [
                if (widget.title.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(8, 8, 8, 0), child: Row(children: [
                  _backButton(theme.colorScheme),
                ])),
              ]))),
              // While a ride waits for his answer, its card has the column.
              if (offer == null) _bar() else _fixedOffer(theme, offer),
            ]))))),
        Expanded(child: Align(alignment: Alignment.bottomCenter, child: SafeArea(left: false, child: _thumbRow()))),
      ]);

  /// The ride whose stop comes next on his tour.
  CityRideView? get _nextRide {
    final next = _stops.firstOrNull;
    for (final ride in _rides) {
      if (ride.active && (next == null || ride.reservationId == next.reservationId)) return ride;
    }
    return null;
  }

  Widget? _guidance({required bool compact}) {
    final ride = _nextRide, next = _stops.firstOrNull, metres = _roadLeft;
    if (metres == null || metres < 1 || ride?.state == 'driver_arrived' || ride?.state == 'awaiting_payment') return null;
    final who = ride?.clientFirstName ?? tr('le client');
    final instruction = next == null ? (_whereTo.text.isEmpty ? tr('Ta direction') : _whereTo.text)
        : next.pickup ? tr('Aller chercher {who}', {'who': who}) : tr('Déposer {who}', {'who': who});
    return DrivingGuidance(
      key: const Key('guidage-conduite'), pickup: next?.pickup ?? false,
      metres: mapsSetting.shown == MapChoice.ouimoon && _turnInstruction != null ? _turnMetres ?? metres : metres,
      turnRight: mapsSetting.shown == MapChoice.ouimoon && _turnInstruction != null ? _turnRight : null,
      instruction: mapsSetting.shown == MapChoice.ouimoon
          ? _turnInstruction ?? (_onStreet == null ? instruction
              // The street under the wheels, not the client's address: said so.
              : tr('{instruction}. Tu es ici : {street}', {'instruction': instruction, 'street': _onStreet}))
          : instruction,
      muted: _tripMuted, compact: compact,
      onToggleSound: () => setState(() {
        _tripMuted = !_tripMuted;
        if (_tripMuted) {
          stopDriverVoice();
        } else {
          _lastStreet = _lastTurn = null;
          _lastSpeech = null;
          final here = _position;
          if (here != null) _guide(here);
        }
      }),
    );
  }

  Widget _bar({bool short = false, bool floating = false}) {
    final ride = _nextRide, next = _stops.firstOrNull, here = _position;
    final pickup = next?.pickup ?? (ride != null && ride.state != 'boarded');
    final to = next?.point ?? _destination;
    final left = _roadLeft, length = _legMetres;
    final metres = here == null || to == null ? null : left ?? townMetres(here, to);
    final who = ride?.clientFirstName;
    final stop = to == null ? null
        : next == null ? (_whereTo.text.isEmpty ? tr('Ta direction') : _whereTo.text)
        : pickup ? who ?? tr('Ton client')
        : _rides.where((r) => r.active).length > 1 && who != null ? withElision(tr('Arrivée de {who}', {'who': who}), who) : tr('Arrivée');
    final ended = _rides.where((r) => !r.active).firstOrNull;
    return MediaQuery.withClampedTextScaling(maxScaleFactor: drivingTextScale, child: DrivingBar(
      key: const Key('barre-conduite'),
      floating: floating,
      progress: short || left == null || length == null || length <= 0 || left > length || ride?.state == 'awaiting_payment'
          ? null : 1 - left / length,
      stop: stop, pickup: pickup, metres: metres, time: metres == null ? null : townTime(metres), estimated: left == null,
      waiting: ride?.state == 'driver_arrived' ? tr('Au point de départ') : null,
      busy: _busy,
      onOpen: () => _openPanel(true), onStop: _toggleFollow,
      notices: [
        if (_message != null) DrivingNotice(Icons.error_outline, _message!, () => _openPanel(true), alert: true),
        // The one thing here that somebody waits for: before the ride that ended, and one line whatever their number.
        if (_after.waiting case final open?) if (afterRideCall(_after, open) case final call?)
          DrivingNotice(_after.newRing(open) ? lostItemIcon : Icons.chat_bubble_outline, call, () => openAfterRide(context, widget.login, open)),
        for (final r in _returnsToDo)
          if (r.state != 'on_way') DrivingNotice(lostItemIcon, returnTitle(r), () => _openPanel(true)),
        if (ended != null) DrivingNotice(Icons.info_outline, _endText(ended), () => _openPanel(true)),
        // Founder, 1 January 2027 (« toujours avertir au chauffeur de terminer la course »): said once aloud, written until he does.
        for (final r in _rides)
          if (r.state == 'boarded' && _leftOpen.contains(r.reservationId))
            DrivingNotice(Icons.flag_outlined, tr('As-tu oublié de terminer la course ?'), () => _openPanel(true), alert: true),
        for (final r in _rides) ...[
          if (r.state == 'awaiting_payment')
            // With somebody else to take or to set down, he drives on meanwhile.
            DrivingNotice(Icons.hourglass_top_rounded, _rides.any((other) => other.active && other.state != 'awaiting_payment')
                ? tr('En attente du paiement du client') : tr('Attends que ton client ait payé'), () => _openPanel(true), until: r.holdExpiresAt),
          if (_meeting != null && r.active && r.meetingProposal?.by == 'client')
            DrivingNotice(Icons.edit_location_alt_outlined, tr('Ton client propose un autre point de rendez-vous'), () => _openPanel(true)),
          if (_chat != null && r.active && r.messagesFromOther > (_seenChat[r.reservationId] ?? 0))
            DrivingNotice(Icons.chat_bubble_outline, rideChatLabel(r.messagesFromOther - (_seenChat[r.reservationId] ?? 0)), () => _openChat(r)),
        ],
        // Founder, 29 December 2026 (« le chauffeur vois la meme chose »): paid, and not his yet. After what asks for an answer, and
        // for a moment only: the bar stays low while he drives.
        for (final r in _rides)
          if (r.state == 'confirmed' && _justPaid.contains(r.reservationId))
            DrivingNotice(Icons.hourglass_top_rounded, tr('Payé : {driverXaf} F en attente de versement', {'driverXaf': r.driverXaf}),
                () => _openPanel(true)),
      // A ride to answer comes first: two lines at most beside it.
      ].take(short ? 1 : 3).toList(),
      actions: short ? const [] : ride == null ? [
        if (_returns.driven case final back? when back.state == 'on_way') _barAction(Icons.place, tr('Je suis arrivé'), () => _arrivedBack(back)),
      ] : switch (ride.state) {
        // Until the client is on board, reaching them is one touch away (founder, 30 December 2026: « pour lui donner sa position exacte »).
        'confirmed' => [Row(children: [Expanded(child: _barAction(Icons.person_pin_circle_outlined, tr('Je suis arrivé au départ'), () => _act(ride, 'arrive'))), _callClient(ride)])],
        'driver_arrived' when _locked(ride) => [_barAction(Icons.close, tr('Annuler la course'), () => _confirmCancel(ride))],
        'driver_arrived' => [
          Row(children: [
            Expanded(child: canScanQr ? _barAction(Icons.qr_code_scanner, tr('Scanner le QR code'), () => _scan(ride))
                : _barAction(Icons.dialpad, tr('Écrire le code du client'), () => _askCode(ride))),
            _callClient(ride),
          ]),
          if (canScanQr) OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(64, 52)), onPressed: _busy ? null : () => _askCode(ride),
              child: Text(tr('Code'))),
        ],
        'boarded' => [_barAction(Icons.check_circle_outline, tr('Terminer la course'), () => _finish(ride))],
        _ => const [],
      },
    ));
  }

  Widget _callClient(CityRideView ride) => CallButton(login: widget.login, rideId: ride.reservationId, drives: true, short: true);

  Widget _barAction(IconData icon, String label, VoidCallback action) => FilledButton.icon(
      style: FilledButton.styleFrom(minimumSize: const Size(64, 52), padding: const EdgeInsets.symmetric(horizontal: 12)),
      onPressed: _busy ? null : action, icon: Icon(icon), label: Text(label, textAlign: TextAlign.center));

  /// The whole panel: his state, the clients around, his rides and all their actions; in navigation, opened from the bar.
  Widget _panel(ThemeData theme, List<RidePath> drawn, List<RidePoint> tour, DriverProposalView? offer) {
    final scheme = theme.colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      if (_following)
        GestureDetector(
          onVerticalDragEnd: (drag) { if ((drag.primaryVelocity ?? 0) > 100) _openPanel(false); },
          child: IconButton(tooltip: tr('Réduire le panneau de conduite'), onPressed: () => _openPanel(false),
              constraints: const BoxConstraints(minHeight: 48), icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30)),
        ),
      // Above the list, always in view: a wrong code or a refusal is read where the driver is, however long the list.
      if (_message != null) Padding(padding: EdgeInsets.fromLTRB(20, _following ? 0 : 14, 20, 8),
          child: Semantics(liveRegion: true, child: Text(_message!, style: TextStyle(color: scheme.error, fontWeight: FontWeight.w600)))),
      if (_message != null && _message == driverRideMessage(PhotoFailure.driverNotAllowed))
        Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Align(alignment: AlignmentDirectional.centerStart,
            child: TextButton(onPressed: () => Navigator.of(context).push<void>(MaterialPageRoute<void>(
                builder: (_) => DriverAccessPage(login: widget.login))), child: Text(tr('Voir ce qui bloque'))))),
      Flexible(child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, _following ? 0 : 10, 20, offer == null ? 16 : 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (!_following) Center(child: Container(width: 36, height: 4, margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(color: scheme.outlineVariant, borderRadius: BorderRadius.circular(2)))),
        Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_online ? tr('En ligne') : tr('Hors ligne'), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            if (_online && _returns.driven != null)
              Text(tr('Aucune course ne t’arrive pendant le retour de l’objet.'), style: theme.textTheme.bodySmall)
            else if (_online && _destination != null)
              Text(tr(_directionFromClient ? '{text} : clients dans ton sens' : 'En route vers {text} : clients dans ton sens',
                  {'text': _whereTo.text}), style: theme.textTheme.bodySmall)
            else if (_online && _positionAt != null)
              Text(tr('Position envoyée à {v1}', {'v1': clockTime(_positionAt!.toLocal())}),
                  style: theme.textTheme.bodySmall),
            // Audit of 21 December 2026 (F1): the website cannot send his position from behind another app.
            // During a return no ride comes anyway: the page in front is then what lets his client follow him.
            if (_online && !widget.stay.reachableHidden && (_returns.driven == null || _returns.driven!.state == 'on_way'))
              Padding(key: const Key('site-devant'), padding: const EdgeInsets.only(top: 4), child: Text(
                  _returns.driven == null ? tr('Garde cette page devant toi, écran allumé : sinon, aucune course ne t’arrive.')
                      : tr('Garde cette page devant toi, écran allumé : ton client te suit sur la carte.'),
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
          ])),
          if (_online || _carrying)
            IconButton(tooltip: tr('Actualiser'), onPressed: _busy ? null : () => _run(() => _refreshNow(shares: true)), icon: const Icon(Icons.refresh)),
        ]),
        if (drawn.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: _legend(drawn)),
        const SizedBox(height: 12),
        ..._repairs(theme),
        for (final r in _returnsToDo) _returnCard(theme, r),
        if (_returnTold case final r?) Padding(padding: const EdgeInsets.only(bottom: 12), child: ReturnCard(login: widget.login, view: r)),
        // A paid return leaves one thing to do: leave. Going online would bring him no ride.
        if (!_online && _returns.driven == null) ...[
          Center(child: Semantics(button: true, label: tr('Passer en ligne'), child: Material(
            color: scheme.primary,
            shape: const CircleBorder(),
            elevation: 4,
            child: InkWell(
              key: const Key('en-ligne'),
              customBorder: const CircleBorder(),
              // His touch opens the sound of the next rides (Safari on iPhone needs it).
              onTap: _busy ? null : () { platform_alert.prepareNewRideAlert(); _goOnline(); },
              child: SizedBox(width: 96, height: 96, child: FittedBox(fit: BoxFit.scaleDown, child: Padding(padding: const EdgeInsets.all(6), child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.power_settings_new, color: scheme.onPrimary, size: 26),
                Text(tr('Passer en ligne').replaceFirst(' ', '\n'), textAlign: TextAlign.center,
                    style: TextStyle(color: scheme.onPrimary, fontWeight: FontWeight.w600, height: 1.15)),
              ])))),
            ),
          ))),
          const SizedBox(height: 16),
          if (widget.login.gateway is RideGateway) ...[
            if (_gpsMissing || _where.text.isNotEmpty) ...[
              _placeField(_Spot.here, _where, tr('Où es-tu ?'), Icons.my_location, _position),
              ..._suggestions(_Spot.here),
              const SizedBox(height: 8),
            ],
            _placeField(_Spot.there, _whereTo, tr('Où vas-tu ? (facultatif)'), Icons.flag_outlined, _destination),
            ..._suggestions(_Spot.there),
            const SizedBox(height: 4),
            Text(tr('Avec une direction, tu reçois les clients proches qui vont dans ton sens.'),
                style: theme.textTheme.bodySmall),
          ],
          if (_gpsMissing && _position == null) ...[
            Padding(padding: EdgeInsets.only(top: 8),
                child: Text(tr('Ta position est introuvable : écris où tu es, ou touche la carte.'))),
            Align(alignment: AlignmentDirectional.centerStart, child: TextButton(
                onPressed: _busy ? null : () async { if (await openLocationHelp(context, driving: true) && mounted) await _goOnline(); },
                child: Text(tr('Autoriser ma position')))),
          ],
        ],
        if (_visibleNearby.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(tr('Hors de ton chemin · glisse à droite pour prendre, à gauche pour ignorer'), style: theme.textTheme.bodySmall),
          const SizedBox(height: 6),
          for (final n in _visibleNearby) _swipe(
            key: 'proche-${n.searchId}',
            onRight: () async { await _take(n); return !_nearby.any((x) => x.searchId == n.searchId); },
            onLeft: () async { setState(() => _hiddenNearby.add(n.searchId)); return true; },
            right: tr('Prendre'), left: tr('Ignorer'),
            child: _nearbyCard(theme, n),
          ),
        ],
        if (_online && tour.isNotEmpty) ...[
          // The Ouimoon map guides him (founder, 20 December 2026): no Google Maps or Waze button any more.
          SizedBox(width: double.infinity, child: FilledButton.icon(
            onPressed: _toggleFollow,
            icon: Icon(_following ? Icons.stop_circle_outlined : Icons.navigation),
            label: Text(_following ? tr('Arrêter le guidage') : tr('Démarrer le trajet')),
          )),
          const SizedBox(height: 8),
        ],
        for (final (i, ride) in _rides.indexed) _rideCard(theme, ride, i, _rides.length),
        if (_canReceive && offer == null)
          Text(_carrying ? tr('En attente d’un autre client sur ton chemin…') : tr('En attente d’une course…')),
        if (_online && !_carrying && !_backNow)
          TextButton(onPressed: _busy ? null : _goOffline, child: Text(tr('Passer hors ligne'))),
        if (_busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
        BusyNotice(busy: _busy),
      ]),
      )),
      if (offer != null) _fixedOffer(theme, offer),
    ]);
  }

  /// Something left in his car: what to do about it, before the rides.
  Widget _returnCard(ThemeData theme, ReturnView r) => Container(
    key: ValueKey('retour-${r.returnId}'),
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
    decoration: BoxDecoration(borderRadius: BorderRadius.circular(OuimoonRadius.medium), border: Border.all(color: theme.colorScheme.primary, width: 2)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Icon(lostItemIcon),
        const SizedBox(width: 10),
        Expanded(child: Semantics(header: true, child: Text(returnTitle(r), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)))),
      ]),
      const SizedBox(height: 8),
      DriverReturn(login: widget.login, view: r, readPosition: widget.readPosition),
    ]),
  );

  /// Founder, 15 December 2026: the new ride stays fixed at the bottom of the panel, above the list, whatever the list
  /// shows, until the driver answers (or the 30 seconds end). In navigation it stays under the bar.
  Widget _fixedOffer(ThemeData theme, DriverProposalView offer, {bool preview = false}) {
    final scheme = theme.colorScheme, media = MediaQuery.of(context);
    // Its two buttons stay on the screen, even with the largest text: what does not fit above them scrolls.
    final low = media.size.width > media.size.height && media.size.height < 500;
    final lying = _following && low && !_panelOpen;
    // Lying down without navigation: the ride to answer takes nearly the whole panel, the list above it gives way.
    final room = lying ? media.size.height - media.padding.vertical : media.size.height * (low || preview ? 0.6 : 0.42);
    return MediaQuery.withClampedTextScaling(maxScaleFactor: drivingTextScale, child: DecoratedBox(
      key: const Key('proposition-fixe'),
      decoration: preview ? const BoxDecoration() : BoxDecoration(color: scheme.surface,
          border: Border(top: BorderSide(color: scheme.outlineVariant)),
          boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 12, offset: Offset(0, -4))]),
      child: Padding(padding: EdgeInsets.fromLTRB(18, preview ? 0 : 12, 18, 6),
          child: ConstrainedBox(constraints: BoxConstraints(maxHeight: math.max(120, room - (preview ? 6 : 18))),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (preview) GestureDetector(
          onTap: () => setState(() => _offerExpanded = true),
          onVerticalDragEnd: (drag) { if ((drag.primaryVelocity ?? 0) < -100) setState(() => _offerExpanded = true); },
          behavior: HitTestBehavior.opaque,
          child: SizedBox(height: low ? 12 : 22, child: Center(child: Container(width: 40, height: 5,
              decoration: BoxDecoration(color: scheme.outlineVariant, borderRadius: BorderRadius.circular(3))))),
        ),
        Flexible(child: _swipe(
        key: 'offre-${offer.proposalId}',
        // By id: the list is read again every 4 seconds, with new objects for the same proposal.
        onRight: () async { await _answer(offer, true); return !_proposals.any((p) => p.proposalId == offer.proposalId); },
        onLeft: () async { await _answer(offer, false); return !_proposals.any((p) => p.proposalId == offer.proposalId); },
        right: tr('Accepter'), left: tr('Refuser'),
        child: _proposalCard(theme, offer, _proposals.length - 1, preview: preview),
      )),
      ]))),
    ));
  }

  /// « Signaler un problème » (contract E1) for one ride, as its driver: the quick form, sent at once.
  Future<void> _report(CityRideView ride) async {
    final sent = await showQuickReport(context, categories: rideReportCategories, driver: true,
        send: (category, text, object) => _incidents.report('ride', ride.reservationId, category, text, object: object));
    if (sent == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(reportSentText(sent.$1, sent.$2))));
  }
}

/// The seconds left to answer a proposal, refreshed every second.
class _Countdown extends StatefulWidget {
  const _Countdown({super.key, required this.until});
  final DateTime until;
  @override
  State<_Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<_Countdown> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
      if (!DateTime.now().isBefore(widget.until)) _tick?.cancel();
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = widget.until.difference(DateTime.now()).inSeconds.clamp(0, 99);
    final scheme = Theme.of(context).colorScheme;
    return Semantics(label: tr('{left} secondes pour répondre', {'left': left}), child: Container(
      width: 40, height: 40,
      alignment: Alignment.center,
      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: left <= 10 ? scheme.error : scheme.primary, width: 3)),
      child: Text('$left', style: const TextStyle(fontWeight: FontWeight.w700)),
    ));
  }
}
