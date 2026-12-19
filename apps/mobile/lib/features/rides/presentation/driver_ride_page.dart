import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals, visibleForTesting;
import 'package:flutter/material.dart';
import '../../../core/net/single_flight.dart';
import '../../../core/presentation/ask_before.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../../core/presentation/waka_page.dart';
import '../../../core/presentation/ouimoon_glass.dart';

import '../../drivers/presentation/car_seats_page.dart';
import '../../drivers/presentation/driver_access_page.dart';
import '../../home/application/new_version.dart';
import '../../home/presentation/permission_help.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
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
import 'ride_chat_page.dart';
import 'road_reports.dart';
import '../application/screen_changes.dart';
import '../application/voice_guide.dart';
import '../../../core/presentation/preference_store.dart';
import '../data/driving_road.dart';
import '../data/guide_models.dart';
import '../../../core/platform/speech.dart';
import '../../../core/platform/alert.dart' as platform_alert;
import '../../../core/platform/stay_online.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/boarding_qr.dart';

// The maps-app links live in their own file; exported so the screens that import this page still see them.
export 'navigation_links.dart';
import 'navigation_links.dart';

String driverRideMessage(PhotoFailure failure) => switch (failure) {
  PhotoFailure.denied => tr('La session est refusée. Reconnecte-toi.'),
  PhotoFailure.driverNotAllowed => tr('Seul un chauffeur approuvé, avec un accès actif, peut recevoir des courses.'),
  PhotoFailure.expired => tr('Cette proposition a expiré.'),
  PhotoFailure.notEditable => tr('Ta voiture n’a plus de place pour ce client, ou cette étape n’est pas possible maintenant.'),
  PhotoFailure.notPaid => tr('Le client n’a pas encore payé : attends la confirmation du paiement.'),
  PhotoFailure.wrongCode => tr('Ce code ne correspond pas : demande au client le code affiché sur son téléphone.'),
  PhotoFailure.boardingLocked => tr('Trop de codes erronés : l’embarquement de cette course est bloqué. Contacte l’assistance Ouimoon.'),
  PhotoFailure.tooEarly => tr('Le client peut être déclaré absent seulement après 5 minutes d’attente.'),
  PhotoFailure.notFound => tr('Cette course n’existe plus.'),
  PhotoFailure.tooFarFromReport => tr('Tu dois être en ligne et à moins d’un kilomètre de l’endroit pour le signaler ou le confirmer.'),
  PhotoFailure.unavailable => tr('Le service est momentanément indisponible. Réessaie plus tard.'),
  PhotoFailure.uncertain => tr('La réponse n’est pas arrivée. Réessaie.'),
  _ => tr('Cette action n’est pas possible maintenant.'),
};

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

/// Beyond this from the arrival, the client is asked before the driver is paid (the server's own limit).
const arrivalMetres = 500.0;

/// « d’Aline », not « de Aline »: French shortens « de » before a vowel.
String withElision(String sentence, String name) =>
    appLanguage.value == AppLanguage.en || !RegExp('^[aeiouàâäéèêëîïôöùûü]', caseSensitive: false).hasMatch(name)
        ? sentence : sentence.replaceFirst(' de $name', ' d’$name');

/// The phone's own voice, in the app's language (free, nothing sent anywhere).
bool phoneVoice(String sentence) => speak(sentence, english: appLanguage.value == AppLanguage.en);

/// What the phone says when a new ride arrives: what he earns. Never how far the client is: that time comes from Google,
/// whose terms (3.2.3) forbid a voice to read it; the card shows it.
String newRideSentence(DriverProposalView p, {required bool onTheWay}) => onTheWay
    ? tr('Nouvelle course sur ton chemin : tu gagnes {driverXaf} francs.', {'driverXaf': p.driverXaf})
    : tr('Nouvelle course : tu gagnes {driverXaf} francs.', {'driverXaf': p.driverXaf});

enum _Spot { here, there }

/// Founder, 19 December 2026 (« passe tout sur MapLibre… et commence le suivi vocal »): with the voice guide on, the
/// line of the leg he drives is the road the voice says ([ahead], what is left of it in front of the car, up to
/// [target]), no longer the server's: blue up to the client ([toClient]), black with the client on board. The tour after
/// [target] and the other lines stay as they were, in the same order (orange underneath, possible clients on top).
@visibleForTesting
List<RidePath> guidedPaths(List<RidePath> drawn, List<RidePoint> ahead, RidePoint target, {required bool toClient, required Color black}) {
  if (ahead.length < 2) return drawn;
  const tourNames = {RidePath.toClient, 'combine', 'normal'};
  final tour = <RidePoint>[];
  for (final p in drawn.where((p) => tourNames.contains(p.name))) {
    tour.addAll(tour.isNotEmpty && p.points.isNotEmpty && p.points.first == tour.last ? p.points.skip(1) : p.points);
  }
  // The rest of the tour after the stop the guide leads to; nothing when the tour does not pass near it (200 m).
  var after = const <RidePoint>[];
  if (tour.length >= 2) {
    var nearest = 0;
    var best = double.infinity;
    for (final (i, point) in tour.indexed) {
      final d = metresBetween(point, target);
      if (d < best) { best = d; nearest = i; }
    }
    if (best <= 200 && nearest < tour.length - 1) after = [target, ...tour.sublist(nearest + 1)];
  }
  final guided = toClient
      ? [RidePath.approach(ahead), if (after.length >= 2) RidePath.combined(after, black)]
      : [RidePath.combined([...ahead, ...after.skip(1)], black)];
  // In the place of the server's tour: above the orange lines of nearby clients, under the possible clients.
  final firstTour = drawn.indexWhere((p) => tourNames.contains(p.name));
  final others = [for (final p in drawn) if (!tourNames.contains(p.name)) p];
  final at = firstTour >= 0 ? drawn.take(firstTour).where((p) => !tourNames.contains(p.name)).length
      : others.lastIndexWhere((p) => p.name == 'nearby') + 1;
  return [...others.take(at), ...guided, ...others.skip(at)];
}

/// The arrow of a manoeuvre on the screen, as navigation apps draw it.
@visibleForTesting
IconData guideIcon(GuideStep s) {
  final right = s.side == 'right', left = s.side == 'left';
  return switch (s.kind) {
    'turn' => right ? Icons.turn_right : Icons.turn_left,
    'slight' => right ? Icons.turn_slight_right : Icons.turn_slight_left,
    'sharp' => right ? Icons.turn_sharp_right : Icons.turn_sharp_left,
    'uturn' => right ? Icons.u_turn_right : Icons.u_turn_left,
    'keep' => right ? Icons.fork_right : left ? Icons.fork_left : Icons.straight,
    'ramp' || 'exit' => right ? Icons.ramp_right : left ? Icons.ramp_left : Icons.straight,
    'merge' => Icons.merge,
    'roundabout' => left ? Icons.roundabout_left : Icons.roundabout_right,
    'ferry' => Icons.directions_boat_outlined,
    'stop' => Icons.person_pin_circle,
    'arrive' => Icons.flag,
    _ => Icons.straight,
  };
}

/// The clock of the voice guide's spacing between two questions to the server (K69); the tests move it.
@visibleForTesting
DateTime Function() voiceGuideClock = DateTime.now;

/// « Mode chauffeur » (R13, R15): be online with a fresh position; with a direction, take several shared clients on the
/// way; answer proposals within 30 seconds, then take each ride through its steps. The server alone decides who
/// receives a proposal, the price, the driver's share and the order of the stops. « Démarrer » keeps the map on the
/// car and sends the position more often; Google Maps and Waze, one touch away, guide turn by turn. While he follows, the
/// screen is for the road (founder, 15 December 2026: « en mode navigation comme sur google map »): the map from behind
/// the car and one low bar that opens the whole panel.
class DriverRidePage extends StatefulWidget {
  DriverRidePage({super.key, required this.login, this.mapBuilder = googleRideMap, this.readPosition = devicePosition,
      this.openLink = openExternally, this.pollEvery = const Duration(seconds: 4), this.presenceEvery = const Duration(seconds: 20),
      this.followEvery = const Duration(seconds: 5), this.newRideAlert = platform_alert.newRideAlert, this.voice = phoneVoice,
      this.stay = const PhoneStayOnline(), this.rideAlerts = websiteRideAlerts, String? title})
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
  /// The driver's own route to his direction, as the server drew it (green).
  List<RidePoint>? _myRoute;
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
  /// R15: clients near him whose trip leaves his way (faint red); those he swiped away stay hidden.
  List<NearbyClientView> _nearby = const [];
  final Set<String> _hiddenNearby = {};
  DateTime? _positionAt;
  List<DriverProposalView> _proposals = const [];
  /// The proposals the driver was already alerted of (sound and vibration once each).
  final Set<String> _alerted = {};
  Timer? _voiceLater;
  /// A ride waited for his answer at the last read: the phone may still be ringing.
  bool _ringing = false;
  /// Rides carried now, plus the ones that just ended until the driver closes them.
  /// The rides as the server last answered them, whatever asked for it: the window of a code no longer waited for closes.
  List<CityRideView> _lastRides = const [];
  List<CityRideView> get _rides => _lastRides;
  set _rides(List<CityRideView> rides) {
    _lastRides = rides;
    final asked = _codeOf;
    if (asked != null) _codeWaiting.value = _waitsForCode(asked);
  }
  String? _message, _quietFailure;
  /// This phone could ring for a ride and its notifications are refused.
  bool _alertsBlocked = false;
  Timer? _nearbyTimer, _presence, _gps, _roadTimer;
  /// His rides and the rides offered to him, read when the server tells that they changed.
  LiveRefresh? _live;
  late final _incidents = IncidentSender(widget.login);
  late final AppLifecycleListener _lifecycle;
  /// Founder, 10 December 2026: road reports near the car (drivers only) and what the voice already said.
  RoadReportGateway? get _roads => widget.login.gateway is RoadReportGateway ? widget.login.gateway as RoadReportGateway : null;
  List<RoadReportView> _roadReports = const [];
  final Set<String> _announced = {}, _arrivalsSaid = {};
  /// K69 (founder, 18 December 2026: « Oui, développe-le »): the voice guide of our own engine, on or off (kept on this
  /// phone), the road it follows and the ride and leg (`p` to the client, `d` to the arrival) it was asked for.
  bool _voiceGuideOn = false, _voiceGuideRead = false;
  VoiceGuide? _guide;
  /// Where the road of [_guide] leads (the client, or the arrival once he is on board), for the line on the map.
  RidePoint? _guideTarget;
  String? _guideFor, _guideFirstWords;
  bool _guideAsking = false, _guideTold = false;
  DateTime _guideAsked = DateTime.fromMillisecondsSinceEpoch(0), _guideRestsUntil = DateTime.fromMillisecondsSinceEpoch(0);
  static const _voiceGuideKey = 'waka_voice_guide';
  DriverGuideGateway? get _guideGateway => widget.login.gateway is DriverGuideGateway ? widget.login.gateway as DriverGuideGateway : null;

  @override
  void initState() {
    super.initState();
    // Back in front (phone unlocked, notification touched, Waze left): the position and the rides at once, not at the
    // next tick, so that a ride still waiting can be accepted.
    _lifecycle = AppLifecycleListener(onResume: () {
      if (!_online) return;
      _run(() => _sendPresence(true), quiet: true);
      // [_live] reads the rides by itself then.
      if (_live == null) _run(_refreshNow, quiet: true);
    });
    // On unless he turned it off last time; silent until the phone has said which.
    readPreference(_voiceGuideKey).then((saved) => saved, onError: (Object _) => null).then((saved) {
      if (!mounted || _voiceGuideRead) return;
      setState(() {
        _voiceGuideRead = true;
        _voiceGuideOn = saved != 'off';
      });
      final here = _position;
      if (_voiceGuideOn && here != null) _followGuide(here);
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
    newVersion.busy(this, false);
    _lifecycle.dispose();
    unawaited(widget.stay.stop());
    _voiceLater?.cancel();
    _noticeGone?.cancel();
    _stopTimers();
    _typing?.cancel();
    _where.dispose();
    _whereTo.dispose();
    _codeWaiting.dispose();
    _lookingAround.dispose();
    if (_online && !_carrying) {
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
  bool get _canReceive => _online && (_destination != null || !_carrying);

  (LoginSession, String) _context() {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (!widget.login.confirmedNow || session == null || client == null) throw const PhotoProblem(PhotoFailure.invalid);
    return (session, client);
  }

  Future<Reading> _run(Future<void> Function() action, {bool quiet = false}) async {
    if (_busy && !quiet) return Reading.answered;
    if (!quiet) setState(() { _busy = true; _message = null; });
    try {
      await action();
      // A background refresh that works again clears the message its earlier failure left (a server restarting).
      if (quiet && mounted && _message != null && _message == _quietFailure) setState(() => _message = null);
      return Reading.answered;
    } on PhotoProblem catch (problem) {
      if (mounted) setState(() => _message = driverRideMessage(problem.failure));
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
    final (session, client) = _context();
    final choice = online ? _offlineAsked : ++_offlineAsked;
    RidePoint? where;
    if (online) {
      final gps = await widget.readPosition();
      if (!mounted || choice != _offlineAsked) return;
      _gpsMissing = gps == null;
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
    final sent = _gateway.setPresence(session, client, online, where, destination: online ? _destination : null);
    _presenceSent = sent.then((_) {}, onError: (_) {});
    final presence = await sent;
    if (!mounted || choice != _offlineAsked) return;
    setState(() {
      _online = presence.online;
      _position = online ? where : _position;
      _positionAt = presence.positionAt;
      // Keep the last route drawn if this refresh brought none (the server redraws it at most every five minutes).
      _myRoute = !online || _destination == null ? null : (presence.route ?? _myRoute);
      // Same for the tour: kept while it still has stops, dropped with the last one.
      _stops = presence.stops;
      _plan = _stops.isEmpty ? null : (presence.plan ?? _plan);
      _followRoad();
      if (!online) {
        _proposals = const [];
        _setFollowing(false);
      }
    });
    // The last client set down, and no direction of his own: nothing left to follow, the usual screen comes back.
    if (_following && _tour.isEmpty && !_carrying) _toggleFollow();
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
    _checkArrivals(next);
    // The map looks where the road goes, not where a wandering GPS says.
    _road?.moved(next);
    // With the voice guide, the road drawn and said is its own (MapLibre, 19 December 2026): the map looks along it. The
    // same fix read again by the guide just after counts once.
    final guide = _guide;
    if (guide != null && !guide.arrived) guide.moved(next);
    _heading = drivingHeading(road: guide?.road.ahead() ?? _road?.ahead(), driven: _heading);
    // Once the screen is drawn: the guide may speak, show its line and ask the server.
    Future.microtask(() => _followGuide(next));
  }

  /// K69: the voice guide at each new position of the car, while he drives to his client or to the arrival. Our own road
  /// (OpenStreetMap), never Google's: its terms forbid a voice to read its directions. Asked again when the car leaves it
  /// by more than 50 m, or when the next leg starts; quiet at the door of the client and once arrived.
  void _followGuide(RidePoint here) {
    final gateway = _guideGateway, ride = _nextRide;
    if (!mounted || gateway == null || !_voiceGuideOn || !_following) return;
    final leg = ride == null ? null : switch (ride.state) { 'confirmed' => 'p', 'boarded' => 'd', _ => null };
    if (ride == null || leg == null) {
      // The map goes back to the server's lines.
      if (_guide != null) setState(() => _guide = null);
      _guideFor = null;
      return;
    }
    // Lille, 18 December 2026 trial: the road went on 20 m past the client's door after « Tu es arrivé… ». Once the page
    // said it, the guide is quiet for this leg.
    if (_arrivalsSaid.contains(_nextStop(ride).$1)) return;
    final key = '${ride.reservationId}/$leg', guide = _guide;
    if (key != _guideFor || guide == null) {
      if (key != _guideFor && _guide != null) setState(() => _guide = null);
      unawaited(_askGuide(gateway, ride, key, here, again: false));
      return;
    }
    if (guide.arrived) return;
    if (guide.moved(here)) {
      unawaited(_askGuide(gateway, ride, key, here, again: true));
      return;
    }
    final sentence = guide.next();
    if (sentence != null) _speakGuide(sentence);
  }

  /// One road at a time, and the same leg asked again 15 seconds apart at the most (the server keeps its own limit).
  Future<void> _askGuide(DriverGuideGateway gateway, CityRideView ride, String key, RidePoint here, {required bool again}) async {
    final now = voiceGuideClock();
    if (_guideAsking || now.isBefore(_guideRestsUntil) || (key == _guideFor && now.difference(_guideAsked) < const Duration(seconds: 15))) return;
    _guideAsking = true;
    _guideAsked = now;
    _guideFor = key;
    try {
      final (session, client) = _context();
      final view = await gateway.driverGuide(session, client, ride.reservationId, here);
      if (!mounted || _guideFor != key || !_voiceGuideOn || !_following) return;
      if (view.empty) {
        setState(() => _guide = null);
        return;
      }
      final guide = VoiceGuide(view);
      guide.moved(_position ?? here);
      setState(() {
        _guide = guide;
        _guideTarget = _nextStop(ride).$2;
      });
      final words = [?_guideFirstWords, if (again) tr('Nouvel itinéraire.'), ?guide.first()];
      _guideFirstWords = null;
      if (words.isNotEmpty) _speakGuide(words.join(' '));
    } on PhotoProblem catch (problem) {
      // Refused for a while (too many questions, the engine down): the guide rests, Waze and Google Maps stay there.
      _guideRestsUntil = voiceGuideClock().add(problem.failure == PhotoFailure.tooManyAttempts ? const Duration(minutes: 1) : const Duration(seconds: 30));
      if (mounted && !_guideTold && problem.failure != PhotoFailure.denied) {
        _guideTold = true;
        _tell(tr('Le guide vocal est indisponible pour le moment : Waze et Google Maps restent là.'), seconds: 6);
      }
    } finally {
      _guideAsking = false;
    }
  }

  void _speakGuide(String sentence) {
    try { widget.voice(sentence); } on Object { /* the line on the screen still says it */ }
    if (mounted) _tell(sentence, seconds: 6);
  }

  void _toggleVoiceGuide() {
    final on = !_voiceGuideOn;
    setState(() {
      _voiceGuideRead = true;
      _voiceGuideOn = on;
      _guide = null;
      _guideFor = null;
      _guideTold = false;
      _guideRestsUntil = DateTime.fromMillisecondsSinceEpoch(0);
      _guideFirstWords = on ? tr('Guide vocal activé.') : null;
    });
    unawaited(writePreference(_voiceGuideKey, on ? 'on' : 'off'));
    final here = _position;
    if (on && here != null) _followGuide(here);
  }

  /// The road to follow changed: the place of the car along it is read again.
  void _followRoad() {
    final road = _stops.isEmpty ? _myRoute : _plan;
    if (road == null) {
      _road = null;
    } else if (!listEquals(_road?.path, road)) {
      _road = DrivingRoad(road);
      final here = _position;
      if (here != null) _road!.moved(here);
    }
  }

  /// Founder, 10 December 2026: a voice tells the driver he has reached his client, who he knows only by first name or
  /// nickname, at the pickup and at the drop-off; once each, within about 70 m.
  void _checkArrivals(RidePoint here) {
    for (final ride in _rides) {
      final (key, target) = _nextStop(ride);
      if (key == null || target == null || _arrivalsSaid.contains(key) || metresBetween(here, target) > _stopMetres) continue;
      final who = ride.clientFirstName ?? tr('ton client');
      _arrivalsSaid.add(key);
      _say(withElision(ride.state == 'boarded'
          ? tr('Tu es arrivé à la destination de {who}. Tu peux terminer la course.', {'who': who})
          : tr('Tu es arrivé au point de rendez-vous de {who}.', {'who': who}), who));
    }
  }

  static const _stopMetres = 70.0;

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
    widget.stay.newRide(tr('Nouvelle course à {n} min', {'n': math.max(1, (first.pickupSeconds / 60).ceil())}),
        tr('Tu gagnes {driverXaf} FCFA. Réponds vite.', {'driverXaf': first.driverXaf}), left);
    _voiceLater?.cancel();
    _voiceLater = Timer(const Duration(milliseconds: 1400), () {
      if (!mounted || !_proposals.any((p) => p.proposalId == first.proposalId)) return;
      try { widget.voice(newRideSentence(first, onTheWay: _destination != null)); } on Object { /* the card stays */ }
    });
  }

  void _say(String sentence) {
    speak(sentence, english: appLanguage.value == AppLanguage.en);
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

  /// The next manoeuvre of the voice guide over the map, as navigation apps show it (founder, 19 December 2026: « commence
  /// le suivi vocal »): its arrow, the distance left, the street. Nothing without the guide, or off its road.
  Widget? _manoeuvreCard(ColorScheme scheme) {
    final next = _guide?.upcoming;
    if (next == null) return null;
    final (step, left) = next;
    final street = const {'stop', 'arrive'}.contains(step.kind) ? null : step.street;
    final action = guideAction(step), distance = guideDistance(left);
    return IgnorePointer(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520),
        child: Semantics(container: true, label: tr('Dans {distance}, {action}.', {'distance': distance, 'action': action}), excludeSemantics: true,
            child: Material(key: const Key('manoeuvre-guide'), elevation: 6, color: scheme.inverseSurface, borderRadius: BorderRadius.circular(12),
                child: Padding(padding: const EdgeInsets.fromLTRB(12, 10, 16, 10), child: Row(spacing: 12, children: [
                  Icon(guideIcon(step), size: 40, color: scheme.onInverseSurface),
                  Expanded(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(distance, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: scheme.onInverseSurface, fontSize: 22, fontWeight: FontWeight.w800, height: 1.15)),
                    Text(street ?? action[0].toUpperCase() + action.substring(1), maxLines: 2, overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: scheme.onInverseSurface, fontSize: 15, fontWeight: FontWeight.w600, height: 1.25)),
                  ])),
                ]))))));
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
    if (fresh.isNotEmpty) _say(roadAlertSentence(fresh.first, metresBetween(here, fresh.first.point)));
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
  });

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
    });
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
    if (_alertsBlocked)
      _blocked(theme, tr('Notifications bloquées : téléphone verrouillé, une course peut passer sans sonner.'), tr('Les autoriser'), () async {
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
          // Told of his rides alone: his client may just have said that they arrived.
          read: (parts) async => mounted
              ? await _run(() => _refreshTold(parts, shares: !parts.contains('proposals')), quiet: true) : Reading.answered)).start();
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

  Future<void> _refreshTold(Set<String> parts, {bool shares = false}) async {
    final (session, client) = _context();
    if (_rides.isNotEmpty && parts.contains('rides')) {
      final carried = await _gateway.driverRides(session, client);
      // Keep the ones that just ended (with their outcome) until the driver closes them.
      final ended = <CityRideView>[], unsure = <String>[];
      final again = shares || DateTime.now().difference(_sharesRead) > const Duration(seconds: 30);
      for (final r in _rides) {
        if (carried.any((c) => c.reservationId == r.reservationId)) continue;
        final last = r.active ? await _gateway.cityRide(session, client, r.reservationId) : r;
        ended.add(last);
        // Ended far from the arrival, its share waits for the client (founder, 16 December 2026): nothing said before it is read.
        if (last.state == 'finished' && widget.login.gateway is ArrivalGateway) {
          if (r.active) _waitingShares[r.reservationId] = null;
          if (r.active || (again && _waitingShares.containsKey(r.reservationId))) unsure.add(r.reservationId);
        }
      }
      if (mounted) setState(() => _rides = [...carried, ...ended]);
      if (unsure.isNotEmpty) await _readShares(unsure);
      // A ride ended (a client cancelled, did not pay…): its stops leave the yellow tour at once.
      if (ended.any((r) => !r.active) && _stops.any((s) => ended.any((r) => r.reservationId == s.reservationId))) await _refreshTour();
    }
    if (_canReceive && parts.contains('proposals')) {
      final list = await _gateway.driverProposals(session, client);
      if (mounted) setState(() => _proposals = list);
      _alertNew(list);
      if (list.isEmpty && _ringing) widget.stay.rideGone();
      _ringing = list.isNotEmpty;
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
  List<RidePath> _drawn(Color black) {
    final served = _served(black), guide = _guide, target = _guideTarget, ahead = guide?.road.rest();
    if (guide == null || target == null || ahead == null || guide.arrived) return served;
    return guidedPaths(served, ahead, target, toClient: _guideFor?.endsWith('/p') ?? false, black: black);
  }

  /// The lines as the server draws them, without the voice guide.
  List<RidePath> _served(Color black) => [
    // Orange first, underneath everything: almost transparent, it never hides the road.
    for (final n in _visibleNearby) RidePath.nearby([n.pickup, n.dropoff]),
    if (_plan != null) ...RidePath.tour(_plan!, _stops.where((s) => s.pickup).firstOrNull?.point, black)
    else if (_myRoute != null) RidePath.normal(_myRoute!, black),
    if (_canReceive)
      for (final p in _proposals)
        if (p.route != null) RidePath.client(p.route!),
  ];

  /// The rest of the tour, in order: the stops, then his direction.
  List<RidePoint> get _tour => [for (final s in _stops) s.point, ?_destination];

  /// With a client on board or coming, the map switches to navigation by itself.
  void _navigateNow() {
    if (!_following && _rides.any((r) => r.active)) _toggleFollow();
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
    _panelOpen = false;
    if (!following) {
      _guide = null;
      _guideFor = null;
    }
    // A line shown just before he starts goes up with him.
    if (following) ScaffoldMessenger.maybeOf(context)?.removeCurrentSnackBar();
    DrivingNotification(following).dispatch(context);
  }

  void _openPanel(bool open) { if (open != _panelOpen) setState(() => _panelOpen = open); }

  /// After an answer or a step, the tour changes: ask the server for the new one at once.
  Future<void> _refreshTour() async {
    if (_online) await _sendPresence(true);
  }

  Future<void> _navigate(Uri link) async {
    final opened = await widget.openLink(link);
    if (!opened && mounted) setState(() => _message = tr('Impossible d’ouvrir l’application de navigation sur ce téléphone.'));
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

  Widget _navigation(String label, RidePoint to) => Row(children: [
    Expanded(child: OutlinedButton.icon(onPressed: () => _navigate(googleMapsNavigation(to)), icon: const Icon(Icons.navigation_outlined),
        label: Text(tr('{label} · Google Maps', {'label': label})))),
    const SizedBox(width: 8),
    OutlinedButton(onPressed: () => _navigate(wazeNavigation(to)), child: const Text('Waze')),
  ]);

  Future<void> _answer(DriverProposalView proposal, bool accept) => _run(() async {
    final (session, client) = _context();
    final ride = await _gateway.answerProposal(session, client, proposal.proposalId, accept);
    if (!mounted) return;
    setState(() {
      _proposals = _proposals.where((p) => p.proposalId != proposal.proposalId).toList();
      if (ride != null) _rides = [..._rides, ride];
    });
    if (ride != null) {
      await _refreshTour();
      _navigateNow();
    }
  });

  /// R15: he takes a client off his way (swipe to the right on a red one).
  Future<void> _take(NearbyClientView n) => _run(() async {
    final (session, client) = _context();
    final ride = await _gateway.takeNearby(session, client, n.searchId);
    if (!mounted) return;
    setState(() {
      _nearby = _nearby.where((x) => x.searchId != n.searchId).toList();
      _rides = [..._rides, ride];
    });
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
  /// The ride whose six digits are asked, and whether they still are.
  String? _codeOf;
  final _codeWaiting = ValueNotifier(false);

  /// The six digits, in one window over the map: a wrong code is read there, where it was typed.
  Future<void> _askCode(CityRideView ride) async {
    _codeOf = ride.reservationId;
    _codeWaiting.value = _waitsForCode(ride.reservationId);
    await askBoardingCode(context, who: ride.clientFirstName, waiting: _codeWaiting,
        onHelp: _incidents.available ? () => _report(ride) : null, send: (code) async {
      await _act(ride, 'board', code: code);
      return _waitsForCode(ride.reservationId) ? _message ?? tr('La réponse n’est pas arrivée. Réessaie.') : null;
    });
  }

  String _mode(CityRideView ride) => ride.mode == 'vip' ? 'VIP' : tr('{seats} place(s)', {'seats': ride.seats});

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
    final fresh = await _gateway.driverRideAction(session, client, ride.reservationId, action, code);
    if (!mounted) return;
    setState(() {
      _rides = [for (final r in _rides) r.reservationId == fresh.reservationId ? fresh : r];
      if (action == 'board') _panelOpen = false;
    });
    if (action != 'arrive') await _refreshTour();
  });

  /// Founder, 16 December 2026 (« Demander au client »): ended more than 500 m from the arrival, a ride is paid once the
  /// client says they arrived. The driver knows it before he ends it; the server decides from the position just sent.
  /// The shares not in his earnings yet; null while it is not known.
  final Map<String, ArrivalQuestionView?> _waitingShares = {};
  DateTime _sharesRead = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> _readShares(List<String> rides) async {
    _sharesRead = DateTime.now();
    final read = await readArrivals(widget.login);
    if (!mounted || read == null) return;
    setState(() {
      for (final id in rides) {
        final waiting = read.where((a) => a.viewerRole == 'driver' && a.reservationId == id).firstOrNull;
        waiting == null ? _waitingShares.remove(id) : _waitingShares[id] = waiting;
      }
    });
  }

  Future<void> _finish(CityRideView ride) async {
    if (widget.login.gateway is! ArrivalGateway) return _act(ride, 'finish');
    if (_online) await _run(() => _sendPresence(true), quiet: true);
    if (!mounted || !_still(ride, const {'boarded'})) return;
    final here = _online ? _position : null, away = here == null ? null : metresBetween(here, ride.dropoff);
    if (away == null || away > arrivalMetres) {
      final ok = await askBefore(context, title: tr('Terminer loin de l’arrivée ?'),
          text: '${away == null ? tr('Ta position n’est pas connue.') : tr('Tu es à {distance} de l’arrivée.', {'distance': shortDistance(away)})} '
              '${tr('Ton client devra dire qu’il est bien arrivé avant que tes {driverXaf} F soient dans tes gains.', {'driverXaf': ride.driverXaf})}',
          keep: tr('Continuer la course'), act: tr('Terminer quand même'));
      if (!ok || !_still(ride, const {'boarded'})) return;
    }
    _waitingShares[ride.reservationId] = null;
    await _act(ride, 'finish');
    if (_still(ride, const {'finished'})) await _readShares([ride.reservationId]);
  }

  /// What a ride that ended says: the share is in his earnings, waits for the client, or is not known yet.
  String _endText(CityRideView ride) {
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

  Widget _chatButton(CityRideView ride) => Padding(padding: const EdgeInsets.only(top: 6), child: OutlinedButton.icon(
      onPressed: () => _openChat(ride), icon: const Icon(Icons.chat_bubble_outline),
      label: Text(rideChatLabel(ride.messagesFromOther - (_seenChat[ride.reservationId] ?? 0)))));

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

  String _minutes(int seconds) => seconds < 60 ? tr('moins d’une minute') : '${(seconds / 60).round()} min';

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
        Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        // Founder, 9 December 2026: the driver sees only what he earns, never the client's price.
        // Founder, 15 December 2026 (« Oui, corrige »): nothing promised on a ride cancelled, unpaid or without its client.
        Text(ride.active || ride.state == 'finished' ? tr('{mode} · tu gagnes {driverXaf} F', {'mode': mode, 'driverXaf': ride.driverXaf})
                : tr('{mode} · aucun gain', {'mode': mode}),
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 10),
        if ({'awaiting_payment', 'confirmed'}.contains(ride.state)) _navigation(tr('Aller au client'), ride.pickup),
        if (_meeting != null)
          ...meetingPointSection(context, ride, busy: _busy, onPropose: () => _proposeMeeting(ride),
              onAnswer: (accept) => _answerMeeting(ride, accept), onView: () => _viewMeeting(ride)),
        if (_chat != null && activeRideStates.contains(ride.state)) _chatButton(ride),
        if (ride.state == 'boarded') _navigation(tr('Aller à l’arrivée'), ride.dropoff),
        if (ride.state == 'confirmed')
          Padding(padding: const EdgeInsets.only(top: 8), child: FilledButton.icon(onPressed: _busy ? null : () => _act(ride, 'arrive'),
              icon: const Icon(Icons.flag_outlined), label: Text(tr('Je suis arrivé au départ')))),
        if (ride.state == 'driver_arrived') ...[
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
        if (ride.state == 'boarded')
          Padding(padding: const EdgeInsets.only(top: 8), child: FilledButton.icon(onPressed: _busy ? null : () => _finish(ride),
              icon: const Icon(Icons.check_circle_outline), label: Text(tr('Terminer la course')))),
        if (_cancellable.contains(ride.state))
          TextButton(onPressed: _busy ? null : () => _confirmCancel(ride), child: Text(tr('Annuler cette course (client remboursé)'))),
        // During the ride and once it ended, as for the client; not before it is paid.
        if (_incidents.available && reportableRideStates.contains(ride.state))
          TextButton.icon(onPressed: () => _report(ride), icon: const Icon(Icons.flag_outlined),
              label: Text(tr('Signaler un problème'))),
        if (!ride.active) FilledButton(onPressed: () => _close(ride), child: Text(tr('Fermer'))),
      ]),
    );
  }

  /// A proposal: 30 seconds to answer, what he earns (only that), how far and how long a detour.
  Widget _proposalCard(ThemeData theme, DriverProposalView p, int others) => Column(
      mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Flexible(child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Row(children: [
      Expanded(child: Text(p.mode == 'vip' ? tr('Nouvelle course · VIP')
          : tr('Nouvelle course · {seats} place(s) partagée(s)', {'seats': p.seats}),
          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
      _Countdown(until: p.expiresAt),
    ]),
    const SizedBox(height: 4),
    Text(tr('Tu gagnes {driverXaf} F', {'driverXaf': p.driverXaf}),
        style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
    const SizedBox(height: 4),
    Text(tr('Client à {v1} de route', {'v1': _minutes(p.pickupSeconds)})),
    if (_destination != null) Text(tr('Détour sur ton chemin : {v1}', {'v1': _minutes(p.detourSeconds)})),
    if (others > 0) Text(tr('+ {others} autre(s) en attente', {'others': others}), style: theme.textTheme.bodySmall),
    ]))),
    const SizedBox(height: 12),
    Row(children: [
      Expanded(child: OutlinedButton(style: OutlinedButton.styleFrom(padding: _answerPadding),
          onPressed: _busy ? null : () => _answer(p, false), child: _answerLabel(tr('Refuser')))),
      const SizedBox(width: 10),
      Expanded(flex: 2, child: FilledButton(style: FilledButton.styleFrom(padding: _answerPadding),
          onPressed: _busy ? null : () => _answer(p, true), child: _answerLabel(tr('Accepter')))),
    ]),
  ]);

  /// One line on every screen: on a 320 px phone « Refuser » was cut in two.
  static const _answerPadding = EdgeInsets.symmetric(horizontal: 8);
  Widget _answerLabel(String label) => FittedBox(fit: BoxFit.scaleDown, child: Text(label, maxLines: 1));

  /// A card that a swipe answers: to the right [right] (green), to the left [left] (red). The buttons stay for those who
  /// prefer to tap.
  Widget _swipe({required String key, required Future<bool> Function() onRight, required Future<bool> Function() onLeft,
      required String right, required String left, required Widget child}) {
    final scheme = Theme.of(context).colorScheme;
    Widget side(Alignment at, Color color, IconData icon, String label) => Container(
      alignment: at,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, color: Colors.white),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
      ]),
    );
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
          border: Border.all(color: const Color(0x66E53935))),
      child: Row(children: [
        const Icon(Icons.alt_route, color: Color(0xAAE53935)),
        const SizedBox(width: 10),
        Expanded(child: Text(km == null ? tr('Client hors de ton chemin · {seats} place(s)', {'seats': n.seats})
            : tr('Client hors de ton chemin · {seats} place(s) · à environ {km} km', {'seats': n.seats, 'km': km}))),
        // The same answers as the swipe, for a mouse or anyone who prefers to tap.
        IconButton(tooltip: tr('Ignorer'), onPressed: _busy ? null : () => setState(() => _hiddenNearby.add(n.searchId)),
            icon: const Icon(Icons.close)),
        IconButton(tooltip: tr('Prendre'), onPressed: _busy ? null : () => _take(n), icon: const Icon(Icons.check)),
      ]),
    );
  }

  static String _kilometres(RidePoint a, RidePoint b) {
    final dLat = (a.latitude - b.latitude) * 111, dLon = (a.longitude - b.longitude) * 111 * math.cos(a.latitude * math.pi / 180);
    return math.sqrt(dLat * dLat + dLon * dLon).toStringAsFixed(1).replaceAll('.', ',');
  }

  @override
  Widget build(BuildContext context) {
    // Online, a page opened again would keep its ringtone quiet until the first touch.
    newVersion.busy(this, _online || _carrying);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final drawn = _drawn(scheme.primary);
    final manoeuvre = _following ? _manoeuvreCard(scheme) : null;
    final tour = _tour;
    // His clients in blue; the possible ones in orange.
    final mine = [for (final s in _stops) if (s.pickup) s.point];
    final possible = [
      if (_canReceive) for (final p in _proposals) p.pickup,
      for (final n in _visibleNearby) n.pickup,
    ];
    final offer = _canReceive ? _proposals.firstOrNull : null;
    final media = MediaQuery.of(context);
    // A phone lying down: the dashboard on the left, the map beside it.
    final lying = _following && media.size.width > media.size.height && media.size.height < 500;
    return PopScope(
      canPop: !(_following && _panelOpen),
      onPopInvokedWithResult: (popped, _) { if (!popped) _openPanel(false); },
      child: Scaffold(
      body: Stack(children: [
        Positioned.fill(child: DrivingView(
            held: _lookingAround,
            inset: !_following ? EdgeInsets.zero : lying ? EdgeInsets.only(left: _dashboardWidth(media)) : EdgeInsets.only(bottom: _barSize.height),
            child: RoadMarks(reports: _online ? _roadReports : const [], onTap: _openRoad,
            child: Builder(builder: (context) => widget.mapBuilder(context, _position, _destination ?? (_stops.isEmpty ? null : _stops.last.point),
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
            }, paths: drawn, clients: mine, prospects: possible, driver: _following ? _position : null, follow: _following, heading: _heading))))),
        if (lying) ...[
          _dashboard(theme, media, drawn, tour, offer),
          if (_notice != null || manoeuvre != null)
            Align(alignment: Alignment.topCenter, child: SafeArea(left: false, bottom: false, child: Padding(
                padding: EdgeInsets.fromLTRB(_dashboardWidth(media) + 10, 10, 10, 0),
                child: Column(mainAxisSize: MainAxisSize.min, spacing: 10, children: [?manoeuvre, if (_notice != null) _noticeCard(scheme)])))),
        ] else ...[
          if (widget.title.isNotEmpty) SafeArea(child: Padding(padding: const EdgeInsets.all(12), child: _backButton(scheme))),
          // The apps that guide turn by turn, clear of the back arrow.
          if (_following && (tour.isNotEmpty || _notice != null || manoeuvre != null))
            Align(alignment: Alignment.topCenter, child: SafeArea(bottom: false, child: Padding(
                padding: EdgeInsets.fromLTRB(widget.title.isEmpty ? 10 : 70, 10, 10, 0),
                child: Column(mainAxisSize: MainAxisSize.min, spacing: 10, children: [
                  // In the open panel too, where « Urgence » and the road report no longer cover them.
                  if (manoeuvre != null && !_panelOpen) manoeuvre,
                  if (tour.isNotEmpty && !_panelOpen)
                    ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: MapShield(child: _guides(tour))),
                  if (_notice != null) _noticeCard(scheme),
                ])))),
          // In a browser the map is a page element that would take the touches meant for the panel over it.
          // Contract E1: with a paid client not yet dropped off, « Urgence » floats just above the panel, over the map.
          Align(alignment: Alignment.bottomCenter, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (_following) _thumbRow() else ...[
              // One round button on the right edge, a thumb away, above the panel: it never covers the way ahead.
              if (_online && _roads != null)
                SizedBox(width: math.min(media.size.width, 640), child: Align(alignment: Alignment.centerRight,
                    child: Padding(padding: const EdgeInsets.fromLTRB(0, 0, 16, 10), child: _reportButton()))),
              if (_urgent) const Padding(padding: EdgeInsets.fromLTRB(20, 0, 20, 10), child: UrgencyButton()),
            ],
            if (_following && !_panelOpen)
              MapShield(child: SizeReporter(
                onSize: (size) { if (mounted && size != _barSize) setState(() => _barSize = size); },
                child: Material(color: scheme.surface, elevation: 8, child: SafeArea(top: false, child: Center(heightFactor: 1,
                    child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640),
                        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          _bar(short: offer != null),
                          if (offer != null) _fixedOffer(theme, offer),
                        ]))))),
              ))
            else
              // Flexible: on a phone lying down, the panel takes what the buttons above it leave, and never runs under the tabs.
              Flexible(child: MapShield(child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: media.size.height * 0.66, maxWidth: 640),
                child: Material(
                  color: scheme.surface,
                  elevation: 8,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
                  child: SafeArea(top: false, child: _panel(theme, drawn, tour, offer)),
                ),
              ))),
          ])),
        ],
      ]),
      ),
    );
  }


  /// Turn by turn, on screen and aloud, by the app he prefers, one touch away while he drives; and since 18 December 2026
  /// (K69) Ouimoon's own voice guide, whose roads come from OpenStreetMap: never a turn of Google's (its terms, 3.2.3).
  Widget _guides(List<RidePoint> tour) => MediaQuery.withClampedTextScaling(maxScaleFactor: 1.3, child: Column(
      mainAxisSize: MainAxisSize.min, spacing: 8, children: [
    Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      Flexible(child: _guideButton(Icons.map_outlined, 'Google Maps', () => _navigate(googleMapsTour(tour)))),
      const SizedBox(width: 8),
      Flexible(child: _guideButton(Icons.navigation_outlined, 'Waze', () => _navigate(wazeNavigation(tour.first)))),
    ]),
    // K69: our own voice guide, with a client to reach or on board; Waze and Google Maps stay there as a fallback.
    if (_guideGateway != null && _rides.any((r) => r.active)) _voiceGuideButton(),
  ]));

  Widget _voiceGuideButton() {
    final scheme = Theme.of(context).colorScheme, on = _voiceGuideOn;
    // One node for a screen reader: « Guide vocal », a switch, on or off.
    return MergeSemantics(child: Semantics(toggled: on, child: Tooltip(
        message: on ? tr('Couper le guide vocal') : tr('Allumer le guide vocal'), child: FilledButton.icon(key: const Key('guide-vocal'),
            style: FilledButton.styleFrom(minimumSize: const Size(48, 44), padding: const EdgeInsets.symmetric(horizontal: 14), elevation: 3,
                backgroundColor: on ? scheme.primary : scheme.surface, foregroundColor: on ? scheme.onPrimary : scheme.onSurface),
            onPressed: _toggleVoiceGuide, icon: Icon(on ? Icons.record_voice_over : Icons.voice_over_off, size: 20),
            label: Text(tr('Guide vocal'), maxLines: 1, overflow: TextOverflow.ellipsis)))));
  }

  Widget _guideButton(IconData icon, String app, VoidCallback open) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(message: tr('Guidage avec {app}', {'app': app}), child: FilledButton.icon(
        style: FilledButton.styleFrom(minimumSize: const Size(48, 48), padding: const EdgeInsets.symmetric(horizontal: 14), elevation: 3,
            backgroundColor: scheme.surface, foregroundColor: scheme.onSurface),
        onPressed: open, icon: Icon(icon, size: 20), label: Text(app, maxLines: 1, overflow: TextOverflow.ellipsis)));
  }

  /// Contract E1: a paid client not yet dropped off.
  bool get _urgent => _rides.any((r) => urgencyRideStates.contains(r.state));

  Widget _backButton(ColorScheme scheme) => MapShield(child: Material(
    color: scheme.surface, shape: const CircleBorder(), elevation: 3,
    child: IconButton(tooltip: tr('Retour'), onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.arrow_back)),
  ));

  Widget _reportButton() => MapShield(child: RoadReportButton(onReport: _reportRoad, enabled: !_busy));

  /// In navigation, just above the bar, under the thumbs and away from the road: « Urgence » on the left, « Recentrer »
  /// while he looks around, the road report on the right.
  Widget _thumbRow() => Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 10), child: MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3, child: Row(children: [
    if (_urgent) const UrgencyButton(),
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
                if (widget.title.isNotEmpty || (tour.isNotEmpty && offer == null)) Padding(padding: const EdgeInsets.fromLTRB(8, 8, 8, 0), child: Row(children: [
                  if (widget.title.isNotEmpty) _backButton(theme.colorScheme),
                  if (tour.isNotEmpty && offer == null) Expanded(child: _guides(tour)),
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

  Widget _bar({bool short = false}) {
    final ride = _nextRide, next = _stops.firstOrNull, here = _position;
    final pickup = next?.pickup ?? (ride != null && ride.state != 'boarded');
    final to = next?.point ?? _destination;
    final metres = here == null || to == null ? null : _road?.leftTo(to) ?? townMetres(here, to);
    final who = ride?.clientFirstName;
    final stop = to == null ? null
        : next == null ? (_whereTo.text.isEmpty ? tr('Ta direction') : _whereTo.text)
        : pickup ? who ?? tr('Ton client')
        : _rides.where((r) => r.active).length > 1 && who != null ? withElision(tr('Arrivée de {who}', {'who': who}), who) : tr('Arrivée');
    final ended = _rides.where((r) => !r.active).firstOrNull;
    return MediaQuery.withClampedTextScaling(maxScaleFactor: drivingTextScale, child: DrivingBar(
      key: const Key('barre-conduite'),
      stop: stop, pickup: pickup, metres: metres, time: metres == null ? null : townTime(metres),
      waiting: ride?.state == 'driver_arrived' ? tr('Au point de départ') : null,
      busy: _busy,
      onOpen: () => _openPanel(true), onStop: _toggleFollow,
      notices: [
        if (_message != null) DrivingNotice(Icons.error_outline, _message!, () => _openPanel(true), alert: true),
        if (ended != null) DrivingNotice(Icons.info_outline, _endText(ended), () => _openPanel(true)),
        for (final r in _rides) ...[
          if (r.state == 'awaiting_payment')
            DrivingNotice(Icons.hourglass_top_rounded, tr('En attente du paiement du client'), () => _openPanel(true), until: r.holdExpiresAt),
          if (_meeting != null && r.active && r.meetingProposal?.by == 'client')
            DrivingNotice(Icons.edit_location_alt_outlined, tr('Ton client propose un autre point de rendez-vous'), () => _openPanel(true)),
          if (_chat != null && r.active && r.messagesFromOther > (_seenChat[r.reservationId] ?? 0))
            DrivingNotice(Icons.chat_bubble_outline, rideChatLabel(r.messagesFromOther - (_seenChat[r.reservationId] ?? 0)), () => _openChat(r)),
        ],
      // A ride to answer comes first: two lines at most beside it.
      ].take(short ? 1 : 3).toList(),
      actions: short || ride == null ? const [] : switch (ride.state) {
        'confirmed' => [_barAction(Icons.flag_outlined, tr('Je suis arrivé au départ'), () => _act(ride, 'arrive'))],
        'driver_arrived' => [
          if (canScanQr) _barAction(Icons.qr_code_scanner, tr('Scanner le QR code'), () => _scan(ride))
          else _barAction(Icons.dialpad, tr('Écrire le code du client'), () => _askCode(ride)),
          if (canScanQr) OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(64, 52)), onPressed: _busy ? null : () => _askCode(ride),
              child: Text(tr('Code'))),
        ],
        'boarded' => [_barAction(Icons.check_circle_outline, tr('Terminer la course'), () => _finish(ride))],
        _ => const [],
      },
    ));
  }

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
            if (_online && _destination != null)
              Text(tr('En route vers {text} : clients dans ton sens', {'text': _whereTo.text}), style: theme.textTheme.bodySmall)
            else if (_online && _positionAt != null)
              Text(tr('Position envoyée à {v1}', {'v1': TimeOfDay.fromDateTime(_positionAt!.toLocal()).format(context)}),
                  style: theme.textTheme.bodySmall),
          ])),
          if (_online || _carrying)
            IconButton(tooltip: tr('Actualiser'), onPressed: _busy ? null : () => _run(() => _refreshNow(shares: true)), icon: const Icon(Icons.refresh)),
        ]),
        if (drawn.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: _legend(drawn)),
        const SizedBox(height: 12),
        ..._repairs(theme),
        if (!_online) ...[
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
                Icon(Icons.power_settings_new, color: scheme.onPrimary, size: 30),
                Text(tr('En ligne'), style: TextStyle(color: scheme.onPrimary, fontWeight: FontWeight.w600)),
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
                onPressed: _busy ? null : () async { if (await openLocationHelp(context) && mounted) await _goOnline(); },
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
          Row(children: [
            Expanded(flex: 2, child: FilledButton.icon(
              onPressed: _toggleFollow,
              icon: Icon(_following ? Icons.stop_circle_outlined : Icons.navigation),
              label: Text(_following ? tr('Arrêter le suivi') : tr('Démarrer le trajet')),
            )),
            const SizedBox(width: 8),
            OutlinedButton(onPressed: () => _navigate(wazeNavigation(tour.first)), child: const Text('Waze')),
          ]),
          TextButton.icon(onPressed: () => _navigate(googleMapsTour(tour)), icon: const Icon(Icons.map_outlined),
              label: Text(tour.length > 1 ? tr('Tout le trajet · Google Maps') : tr('Google Maps'))),
          const SizedBox(height: 4),
        ],
        for (final (i, ride) in _rides.indexed) _rideCard(theme, ride, i, _rides.length),
        if (_canReceive && offer == null)
          Text(_carrying ? tr('En attente d’un autre client sur ton chemin…') : tr('En attente d’une course…')),
        if (_online && !_carrying)
          TextButton(onPressed: _busy ? null : _goOffline, child: Text(tr('Passer hors ligne'))),
        if (_busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
        BusyNotice(busy: _busy),
      ]),
      )),
      if (offer != null) _fixedOffer(theme, offer),
    ]);
  }

  /// Founder, 15 December 2026: the new ride stays fixed at the bottom of the panel, above the list, whatever the list
  /// shows, until the driver answers (or the 30 seconds end). In navigation it stays under the bar.
  Widget _fixedOffer(ThemeData theme, DriverProposalView offer) {
    final scheme = theme.colorScheme, media = MediaQuery.of(context);
    // Its two buttons stay on the screen, even with the largest text: what does not fit above them scrolls.
    final low = media.size.width > media.size.height && media.size.height < 500;
    final lying = _following && low && !_panelOpen;
    // Lying down without navigation: the ride to answer takes nearly the whole panel, the list above it gives way.
    final room = lying ? media.size.height - media.padding.vertical : media.size.height * (low ? 0.6 : 0.42);
    return MediaQuery.withClampedTextScaling(maxScaleFactor: drivingTextScale, child: DecoratedBox(
      key: const Key('proposition-fixe'),
      decoration: BoxDecoration(color: scheme.surface,
          border: Border(top: BorderSide(color: scheme.outlineVariant)),
          boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 12, offset: Offset(0, -4))]),
      child: Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 6), child: ConstrainedBox(constraints: BoxConstraints(maxHeight: math.max(120, room - 18)), child: _swipe(
        key: 'offre-${offer.proposalId}',
        // By id: the list is read again every 4 seconds, with new objects for the same proposal.
        onRight: () async { await _answer(offer, true); return !_proposals.any((p) => p.proposalId == offer.proposalId); },
        onLeft: () async { await _answer(offer, false); return !_proposals.any((p) => p.proposalId == offer.proposalId); },
        right: tr('Accepter'), left: tr('Refuser'),
        child: _proposalCard(theme, offer, _proposals.length - 1),
      ))),
    ));
  }

  /// « Signaler un problème » (contract E1) for one ride, as its driver: the quick form, sent at once.
  Future<void> _report(CityRideView ride) async {
    final sent = await showQuickReport(context, categories: rideReportCategories,
        send: (category, text) => _incidents.report('ride', ride.reservationId, category, text));
    if (sent == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(reportSentText(sent.$1, sent.$2))));
  }
}

/// The seconds left to answer a proposal, refreshed every second.
class _Countdown extends StatefulWidget {
  const _Countdown({required this.until});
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
