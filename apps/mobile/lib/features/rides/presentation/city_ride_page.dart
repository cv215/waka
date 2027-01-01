import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../../calls/presentation/call_button.dart';
import '../../calls/application/voice_calls.dart';
import '../../../core/config/local_api_configuration.dart';
import '../../../core/presentation/ask_before.dart';
import '../../../core/platform/browser_location.dart';
import '../../../core/platform/map_engine.dart';
import '../../../core/platform/map_sources.dart';
import '../../../core/platform/maps_script.dart';
import '../../../core/platform/ringtone.dart' as ringtone;
import '../../../core/presentation/ouimoon_glass.dart';
import '../../../core/presentation/ouimoon_photo.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../../core/presentation/waka_logo.dart';
import '../../../core/presentation/waka_page.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:maplibre_gl/maplibre_gl.dart' as ml;

import '../../../core/presentation/preference_store.dart';
import '../../home/application/app_controls.dart';
import '../../home/application/new_version.dart';
import '../../home/presentation/permission_help.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/payment_models.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/vehicle_condition_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../incidents/application/team_alert.dart';
import '../../incidents/presentation/incident_forms.dart';
import '../../incidents/presentation/urgency_sheet.dart';
import '../../notifications/data/phone_notifications.dart' show DevicePhoneNotifications, PhoneNotifications, markUsefulAction;
import '../../notifications/presentation/notifications_page.dart' show LockedPhone, lockedPhone, ringForRides;
import '../../payments/presentation/held_money.dart';
import '../../payments/presentation/pay_dialog.dart';
import '../../payments/presentation/wallet_page.dart';
import '../../voyages/data/voyage_route.dart';
import '../../voyages/presentation/voyages_page.dart' show VoyageLink;
import '../application/after_rides.dart';
import '../application/screen_changes.dart';
import '../data/driving_road.dart';
import '../data/recent_places.dart';
import '../data/search_preview.dart';
import 'arrival_question.dart';
import 'driving_bar.dart' show SizeReporter, shortDistance;
import 'driving_view.dart';
import 'meeting_point.dart';
import 'nearby_cars.dart';
import 'place_sources.dart';
import 'after_ride_bar.dart';
import 'ride_chat_page.dart';
import 'road_reports.dart';
import 'road_signs.dart';
import 'way_left.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/outcome_line.dart';
import '../../referrals/presentation/sponsor_code.dart';
import 'car_pictures.dart';
import '../../../core/presentation/boarding_qr.dart';
import '../application/maps_setting.dart';
import '../../identity/data/examiner_client.dart' show refusedSession;

// The map and what is drawn on it live in their own file.
part 'ride_map.dart';
part 'maplibre_ride_map.dart';
part 'map_places.dart';

/// Where the map opens without a position: Yaoundé. Rides are served in all of Cameroon (founder, 11 December 2026);
/// the server alone decides whether a point is inside the country.
const yaoundeCentre = RidePoint(3.848, 11.502);

String rideMessage(PhotoFailure failure) => switch (failure) {
  PhotoFailure.denied => refusedSession(),
  PhotoFailure.outsideServiceArea => tr('Ouimoon roule partout au Cameroun et dans le Nord de la France. Choisis un départ et une arrivée dans la même région.'),
  PhotoFailure.noRoute => tr('Aucune route praticable entre ces deux points. Choisis-en d’autres.'),
  // The server's cap for a city ride: 60 km of road, inside a city or from one town to another (founder, 21 December
  // 2026: « la navigation d'une ville à l'autre doit rester possible tant qu'elle est sous la barre des 60km »); beyond,
  // the Voyages tab.
  PhotoFailure.distanceOutOfRange =>
    tr('Trop loin pour une course en ville : 60\u00a0km de route au plus, d’une ville à l’autre aussi. Au-delà, regarde les Voyages.'),
  PhotoFailure.expired => tr('Ce prix a expiré. Redemande le prix.'),
  PhotoFailure.notEditable => tr('Cette course ne peut plus être modifiée.'),
  PhotoFailure.notFound => tr('Cette course n’existe plus.'),
  PhotoFailure.keyReused => tr('Cette demande ne correspond plus au serveur. Recommence.'),
  PhotoFailure.unavailable => tr('Le service est momentanément indisponible. Réessaie plus tard.'),
  PhotoFailure.tooManyAttempts => tr('Beaucoup de demandes en peu de temps. Attends un peu, puis réessaie.'),
  // Founder, 21 December 2026: he put the rides, or the VIP alone, on hold.
  PhotoFailure.servicePaused => appControls.view.paused.contains(AppService.vip) && !appControls.view.paused.contains(AppService.rides)
      ? tr('Le VIP est en pause pour le moment. Le partagé reste ouvert, pour 3 personnes au plus.')
      : tr('Les courses en ville sont en pause pour le moment. Réessaie plus tard.'),
  PhotoFailure.uncertain => tr('La réponse n’est pas arrivée. Réessaie : la même demande sera renvoyée, sans doublon.'),
  // Usually an app older than the server (a page left open across an update): reloading fixes it.
  PhotoFailure.invalidResponse => tr('L’application n’est plus à jour : recharge la page (ou mets l’application à jour), puis réessaie.'),
  _ => tr('Demande refusée : vérifie le départ, l’arrivée et le nombre de personnes.'),
};

/// On board or after: the passenger's trip turns from blue to black.
bool _aboard(String state) => state == 'boarded' || state == 'finished';

String rideStateLabel(String state) => switch (state) {
  'awaiting_payment' => tr('Chauffeur trouvé : paie pour confirmer'),
  'confirmed' => tr('Ton chauffeur arrive'),
  'driver_arrived' => tr('Ton chauffeur est là'),
  'boarded' => tr('Tu es à bord. Bonne route !'),
  'finished' => tr('Course terminée. Merci d’avoir voyagé avec Ouimoon.'),
  'cancelled_by_client' => tr('Course annulée.'),
  'cancelled_by_driver' => tr('Le chauffeur a annulé : la course est remboursée.'),
  'client_absent' => tr('Le chauffeur ne t’a pas trouvé au départ.'),
  'expired' => tr('Le délai de paiement est passé : la course est annulée.'),
  _ => state,
};

/// The seconds left, for the first line and for the ringtone alike; an old position of the car (null) promises nothing.
int? rideEta(CityRideView ride, {double? metresLeft}) =>
    ride.etaSeconds == null || metresLeft == null ? ride.etaSeconds : townTime(metresLeft).inSeconds;

/// The first line of the passenger's panel. Founder, 15 December 2026 (« Comme Google Maps »): with the time the server
/// estimates, refreshed at each reading; unknown (null), the usual sentence. [metresLeft]: the road still drawn in front
/// of the car; the time is then counted on it, as on the driver's phone, so that two people side by side read the same.
String rideHeadline(CityRideView ride, {double? metresLeft}) {
  final eta = rideEta(ride, metresLeft: metresLeft);
  if (eta == null || ride.viewerRole != 'client') return rideStateLabel(ride.state);
  final minutes = {'n': (eta / 60).ceil()};
  return switch (ride.state) {
    'confirmed' => eta < 60 ? tr('Ton chauffeur arrive dans moins d’une minute') : tr('Ton chauffeur arrive dans {n}\u00a0min', minutes),
    'boarded' => eta < 60 ? tr('Arrivée dans moins d’une minute') : tr('Arrivée dans {n} min', minutes),
    _ => rideStateLabel(ride.state),
  };
}

/// The two names are local to the quote, never sent to the map provider.
class _TripLabels extends InheritedWidget {
  const _TripLabels({required this.origin, required this.destination, required super.child});
  final String origin, destination;
  static _TripLabels? maybeOf(BuildContext context) {
    final names = context.dependOnInheritedWidgetOfExactType<_TripLabels>();
    return names == null || names.origin.isEmpty || names.destination.isEmpty ? null : names;
  }
  @override
  bool updateShouldNotify(_TripLabels old) => origin != old.origin || destination != old.destination;
}

/// Only a real section of road can start guidance. A missing fix or a car off
/// the route leaves the usual overview in place until the next fresh reading.
class _PassengerLeg {
  _PassengerLeg(this.remaining, this.full, this.goal);
  final List<RidePoint> remaining, full;
  final RidePoint goal;
  late final double? heading = (DrivingRoad(remaining)..moved(remaining.first)).ahead();
  static double _length(List<RidePoint> path) {
    var length = 0.0;
    for (var i = 1; i < path.length; i++) {
      length += metresBetween(path[i - 1], path[i]);
    }
    return length;
  }
  late final metres = _length(remaining);
  late final total = _length(full);
  // Avoid adding a zero-length segment at the start of the pickup leg.
  List<RidePoint> get approach => remaining.length > 2 && remaining[0] == remaining[1] ? remaining.sublist(1) : remaining;
}

/// Where this phone is. Null when the position cannot be read (refused, no GPS, or a page without HTTPS).
typedef ReadPosition = Future<RidePoint?> Function();

/// One reading of the browser, as [readBrowserPosition] does it.
typedef ReadBrowser = Future<(BrowserFix, double, double)> Function({Duration timeout, bool precise});

/// Founder, 18 December 2026, on his iPhone (Ouimoon opened from the home screen): « je n'arrive même pas à activer ma
/// loc ». The precise reading (GPS, nothing older) may find nothing in time indoors while the phone knows roughly where it
/// is: the approximate position (Wi-Fi, of the last minute) is taken then. A refusal is not asked twice.
Future<RidePoint?> browserPosition({ReadBrowser read = readBrowserPosition}) async {
  final (fix, latitude, longitude) = await read(timeout: const Duration(seconds: 8), precise: true);
  if (fix == BrowserFix.found) return RidePoint(latitude, longitude);
  if (fix == BrowserFix.refused) return null;
  final (again, lat, lng) = await read(timeout: const Duration(seconds: 10), precise: false);
  return again == BrowserFix.found ? RidePoint(lat, lng) : null;
}

/// Android: Google's location service first. When the person declines Google's « Location Accuracy », it fails and each
/// later call would ask again (every 2 seconds while driving), so the phone's own location is used for a day, also
/// after the app is closed (kept on this device only); Google's location is tried again the next day.
DateTime? _phoneLocationUntil;

Future<RidePoint?> devicePosition() async {
  if (kIsWeb) return browserPosition();
  final android = defaultTargetPlatform == TargetPlatform.android;
  try {
    if (!await Geolocator.isLocationServiceEnabled()) return null;
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) return null;
    if (android) _phoneLocationUntil ??= DateTime.tryParse(await readPreference('waka_phone_location') ?? '') ?? DateTime(2000);
    if (android && DateTime.now().isAfter(_phoneLocationUntil!)) {
      try {
        final p = await Geolocator.getCurrentPosition(
            locationSettings: AndroidSettings(accuracy: LocationAccuracy.high, timeLimit: const Duration(seconds: 10)));
        return RidePoint(p.latitude, p.longitude);
      } on Exception {
        _phoneLocationUntil = DateTime.now().add(const Duration(days: 1));
        unawaited(writePreference('waka_phone_location', _phoneLocationUntil!.toIso8601String()));
      }
    }
    final p = await Geolocator.getCurrentPosition(locationSettings: android
        ? AndroidSettings(accuracy: LocationAccuracy.high, timeLimit: const Duration(seconds: 10), forceLocationManager: true)
        : const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 10)));
    return RidePoint(p.latitude, p.longitude);
  } on Exception {
    // No fresh fix (indoors, slow GPS): the last one the phone knows is better than none.
    if (!android) return null;
    try {
      final last = await Geolocator.getLastKnownPosition(forceAndroidLocationManager: true);
      return last == null ? null : RidePoint(last.latitude, last.longitude);
    } on Exception {
      return null;
    }
  }
}

/// « Course en ville » (R13), step 2 of the redesign: a full-screen map and one panel at the bottom that follows the
/// moment · where to (the pickup is this phone's position), the two prices side by side and one order button, then
/// the search, the payment and the driver coming, in the same panel. Nothing about the price is computed on the phone.
class CityRidePage extends StatefulWidget {
  const CityRidePage({super.key, required this.login, this.mapBuilder = chosenRideMap, this.readPosition = devicePosition,
      this.pollEvery = const Duration(seconds: 4), this.typingDelay = const Duration(milliseconds: 400), this.actions,
      this.onImmersive, this.onRest, this.onOpenVoyages, this.onOpenOffers, this.topGap = 0,
      this.playRingtone = ringtone.playRingtone, this.prepareRingtone = ringtone.prepareRingtone,
      this.phone = const DevicePhoneNotifications()});
  final LoginFlow login;
  /// This phone's notifications: whether the client may lock it while a driver is looked for.
  final PhoneNotifications phone;
  /// True while the search or the pin on the map fills the screen: the home hides its tabs, as Uber does.
  final ValueChanged<bool>? onImmersive;
  /// True on « Où vas-tu ? » with nothing under way nor just ended: the only page where the home may add an invitation.
  final ValueChanged<bool>? onRest;
  /// The « Pour vous » tiles that lead elsewhere (the Voyages tab, the offers page); hidden when null.
  final VoidCallback? onOpenOffers;
  /// With a route: the trip was too long for a ride, the tab opens on its two towns.
  final void Function([VoyageRoute? route])? onOpenVoyages;
  /// Room left at the top of the home for what the shell draws there (the Client / Chauffeur switch).
  final double topGap;
  /// Top-right buttons (the account, when this page is the home).
  final List<Widget>? actions;
  final RideMapBuilder mapBuilder;
  final ReadPosition readPosition;
  /// Null in tests: the client refreshes by hand.
  final Duration? pollEvery;
  final Duration typingDelay;
  /// Founder, 15 December 2026 (« Sonnerie + notification »): the arrival ringtone chosen in Compte, given its index.
  final void Function(int index) playRingtone;
  /// Opens the sound on the client's own touch, so that Safari on iPhone lets the ringtone sound later.
  final VoidCallback prepareRingtone;
  @override
  State<CityRidePage> createState() => _CityRidePageState();
}

enum _Field { origin, destination }

class _CityRidePageState extends State<CityRidePage> {
  RideGateway get _gateway => widget.login.gateway as RideGateway;
  final _originText = TextEditingController(), _destinationText = TextEditingController();
  RidePoint? _origin, _destination;
  /// Which point the field and a touch on the map set: the destination, unless the client changes the pickup.
  _Field _active = _Field.destination;
  /// The search (« Ton trajet ») is open over the map; at rest the home page shows instead of the map.
  bool _editing = false;
  /// Choosing the point by moving the map under a fixed pin; [_centre] is the point under it.
  bool _pinning = false;
  RidePoint? _centre;
  bool? _immersive, _rest;
  /// The ride or the search in progress was asked at the opening: before the answer, an empty page proves nothing.
  bool _looked = false;
  final _originFocus = FocusNode(), _destinationFocus = FocusNode();
  List<PlaceSuggestion> _suggestions = const [];
  /// What was written when the search answered no place at all.
  String? _nothingFor;
  List<RecentPlace> _recents = const [];
  /// « Maison » and « Travail » (K44), on this phone only. [_saving]: the slot whose address is being chosen.
  SavedPlaces _saved = const SavedPlaces();
  String? _saving;
  String _placeSession = randomLoginId();
  Timer? _typing;
  String _choice = 'shared';

  /// What is ordered: the choice, or the whole car for a group too large for the shared seats (founder, 30 December 2026). The
  /// choice comes back with a smaller group.
  String get _mode => _people > citySharedMax ? 'vip' : _choice;
  int _people = 1;
  /// The VIP alone put on hold by the founder: said on its row, the shared seats stay for sale.
  bool _vipPaused = false;
  /// Both prices of the same trip ('shared', 'vip'); the server measures the road once for the two.
  Map<String, RideQuoteView> _quotes = const {};
  /// The map the server drew the lines of [_quotes] and of [_ride] for (review of 20 December 2026): a line drawn for
  /// another map than the one shown now is not drawn, never Google's on ours; the next answer brings it for this one.
  MapChoice? _quotesFor, _rideFor;
  final MapsSetting _maps = mapsSetting;
  void _mapChanged() { if (mounted) setState(() {}); }
  RideSearchView? _search;
  SearchPreview? _preview;
  bool _searchTabs = false;

  // A local preview is display-only. The server alone can start, match or
  // end a search. In particular a restored preview is never a bookable quote.
  void _showSearch(RideSearchView search, {SearchPreview? preview, bool resumed = false}) {
    final active = search.state == 'searching' && search.ride == null;
    if (_search?.searchId != search.searchId || !active) {
      _searchTabs = false;
      _preview = null;
    }
    if (!active) {
      SearchPreview.clear();
    } else if (preview != null) {
      _preview = preview;
      preview.save(search);
    } else if (resumed) {
      _preview = SearchPreview.restore(search, mapsSetting.shown);
    }
    _search = search;
    _ride = search.ride;
  }
  /// Whether the client may lock the phone during the search; null until it is known.
  LockedPhone? _locked;
  /// The ride as the server last answered it, whatever asked for it: each answer may ring (see [_ringFor]).
  CityRideView? _lastRide;
  CityRideView? get _ride => _lastRide;
  set _ride(CityRideView? ride) {
    if (ride?.reservationId != _lastRide?.reservationId || ride?.state != _lastRide?.state) {
      _overview = false;
      _tripLeft = null;
    }
    _lastRide = ride;
    _qrWaiting.value = _waitsAtTheDoor(ride);
    // A ride accepted or found again keeps its map until it ends or is cancelled (founder, 20 December 2026).
    mapsSetting.underWay(ride != null && ride.active ? {ride.reservationId} : const {});
    _rideFor = mapsSetting.shown;
    if (ride != null) unawaited(_ringFor(ride));
    unawaited(_drawWay(ride));
  }

  /// The road to the meeting point, then the passenger's private part of the driver's tour.
  WayLeft? _way;
  String? _wayFor;
  (DateTime?, RidePoint)? _wayFix;
  int _wayRequest = 0;
  WayLeft? _tripLeft;
  final _mapHeld = ValueNotifier(false);
  bool _overview = false;
  double _panelHeight = 0;

  /// Founder, 19 December 2026: on board, only the road still ahead of the car is drawn, from where the car is: the car's
  /// real road once the server has it, else what is left of the trip shown at the order.
  _PassengerLeg? _leg(CityRideView? ride, List<RidePoint>? trip) {
    final car = ride?.driverPosition;
    if (ride == null || ride.viewerRole != 'client' || car == null ||
        (ride.state != 'confirmed' && ride.state != 'boarded')) {
      return null;
    }
    final boarding = ride.state == 'boarded';
    final goal = boarding ? ride.dropoff : ride.pickup;
    final live = _way?.from(car);
    if (live != null) return _PassengerLeg(live, _way!.road, goal);
    if (_way != null) return null;
    if (!boarding || trip == null) return null;
    final left = identical(_tripLeft?.road, trip) ? _tripLeft! : (_tripLeft = WayLeft(trip));
    final remaining = left.from(car);
    return remaining == null ? null : _PassengerLeg(remaining, trip, goal);
  }
  DateTime? _wayAskedAt;
  static const _wayEvery = Duration(seconds: 30);

  Future<void> _drawWay(CityRideView? ride) async {
    final gateway = widget.login.gateway, car = ride?.driverPosition;
    // Founder, 19 December 2026: also once he is in the car, the road from the car to his destination.
    if (ride == null || !{'confirmed', 'boarded'}.contains(ride.state) || ride.viewerRole != 'client' ||
        gateway is! DriverWayGateway || car == null) {
      _wayRequest++;
      _way = null;
      _wayFor = null;
      _wayFix = null;
      return;
    }
    final boarding = ride.state == 'boarded', shown = mapsSetting.shown;
    final target = boarding ? ride.dropoff : ride.pickup;
    final goal = '${ride.reservationId} $boarding ${target.toJson()} $shown', now = DateTime.now();
    if (goal != _wayFor) {
      _wayFor = goal;
      _way = null;
      _wayAskedAt = null;
      _wayFix = null;
    }
    // A changed tour can still start on the old road, even at the exact same GPS point.
    // On board, re-read its cached geometry on a new server fix. Polls of the same fix are free.
    final fix = (ride.driverPositionAt, car);
    if ((!boarding || _wayFix == fix) &&
        (_way?.from(car) != null || (_wayAskedAt != null && now.difference(_wayAskedAt!) < _wayEvery))) {
      return;
    }
    _wayFix = fix;
    _wayAskedAt = now;
    final request = ++_wayRequest;
    try {
      final (session, client) = _context();
      final road = await (gateway as DriverWayGateway).driverWay(session, client, ride.reservationId);
      if (!mounted || request != _wayRequest || goal != _wayFor || mapsSetting.shown != shown) return;
      // The server ends it on the street: the last steps go to the meeting point itself.
      if (road == null || road.length < 2) return;
      final path = road.last == target ? road : [...road, target];
      if (!listEquals(path, _way?.road)) setState(() => _way = WayLeft(path));
    } on Object { /* the car and the time left are shown all the same */ }
  }
  /// Whether the driver still has to read the client's code: his QR code closes by itself once he is in.
  final _qrWaiting = ValueNotifier(false);
  static bool _waitsAtTheDoor(CityRideView? ride) =>
      ride != null && ride.boardingCode != null && {'confirmed', 'driver_arrived'}.contains(ride.state);
  String? _message;
  /// The last failure: no network (or a server restarting) gets its own banner with « Réessayer ».
  PhotoFailure? _failure;
  bool _busy = false;
  /// Same request after a lost answer: same key, so the server never records it twice.
  final Map<String, String> _keys = {};
  late final _incidents = IncidentSender(widget.login);

  static const _rungKey = 'ouimoon_arrival_rung';
  /// « ride:near » and « ride:arrived » already rung, kept on this device: a page read again during the ride (a phone
  /// that closed it) never rings twice for the same moment.
  final _rung = <String>{};
  late final Future<void> _rungRead = readPreference(_rungKey).then((kept) {
    if (kept != null) _rung.addAll(kept.split(' ').where((moment) => moment.isNotEmpty));
  });

  /// Founder, 15 December 2026 (« Sonnerie + notification »): the ringtone chosen in Compte, once when the taxi is two
  /// minutes away and once when it is there. Never for the driver, never twice for the same ride and moment; when the
  /// app is closed, the notification of the server tells it.
  Future<void> _ringFor(CityRideView ride) async {
    // The minutes of the screen: « 2 min » is read when the phone rings.
    final eta = rideEta(ride, metresLeft: _leg(ride, null)?.metres);
    final moment = ride.viewerRole != 'client' ? null : switch (ride.state) {
      'confirmed' when eta != null && eta <= 120 => 'near',
      'driver_arrived' => 'arrived',
      _ => null,
    };
    if (moment == null) return;
    await Future.wait([_rungRead, ringtone.loadRingtoneChoice()]);
    if (!mounted || !_rung.add('${ride.reservationId}:$moment')) return;
    try { widget.playRingtone(ringtone.ringtoneChoice.value); } on Object { /* the panel still says it */ }
    final kept = _rung.toList();
    await writePreference(_rungKey, kept.sublist(math.max(0, kept.length - 20)).join(' '));
  }

  /// Any touch during a ride found again (a page read again has not been touched yet): the sound is opened.
  void _openSound(PointerUpEvent _) {
    if (_ride?.active ?? false) widget.prepareRingtone();
  }

  @override
  void initState() {
    super.initState();
    _maps.addListener(_mapChanged);
    arrivalAnswers.addListener(_arrivalAnswered);
    _after.addListener(_mapChanged);
    unawaited(_rungRead);
    unawaited(ringtone.loadRingtoneChoice());
    loadRecentPlaces().then((list) { if (mounted) setState(() => _recents = list); });
    loadSavedPlaces().then((saved) { if (mounted) setState(() => _saved = saved); });
    _run(() async {
      final (session, client) = _context();
      // Both questions at once (one wait on a slow network): a search still running is only used when no ride is.
      final searchRead = _searchInProgress(session, client);
      // A ride still in progress (the screen or the phone was closed) is found again.
      final ride = await _gateway.activeRide(session, client);
      if (mounted && ride != null && ride.viewerRole == 'client') {
        SearchPreview.clear();
        setState(() { _ride = ride; _looked = true; });
        _follow();
        return;
      }
      // A driver search still running (simulation of 5 December 2026: the page reloaded or the phone closed) comes back
      // with « Annuler la recherche », and is followed as before.
      final search = await searchRead;
      if (mounted && search != null) {
        setState(() { _showSearch(search, resumed: true); _looked = true; });
        _follow();
        unawaited(_lookAtLock());
        return;
      }
      if (mounted && _search == null) SearchPreview.clear();
      if (mounted) setState(() => _looked = true);
      // Otherwise the pickup is where the phone is, when it can tell: the page is used meanwhile, a position may take long.
      unawaited(_startHere());
    });
  }

  Future<void> _startHere() async {
    final here = await widget.readPosition();
    if (!mounted || here == null || _origin != null || _ride != null || _search != null) return;
    // He is writing the pickup himself.
    if (_editing && _active == _Field.origin && _originText.text.trim().isNotEmpty) return;
    setState(() {
      _origin = here;
      _originText.text = _hereLabel;
      // The destination was chosen meanwhile: nothing left to ask, the prices come.
      if (_destination != null && !_pinning) { _editing = false; _active = _Field.destination; }
    });
    if (_destination != null && !_editing) await _prices();
  }

  @override
  void dispose() {
    _calls.rides(this, const {});
    _maps.removeListener(_mapChanged);
    _mapHeld.dispose();
    newVersion.busy(this, false);
    _typing?.cancel();
    _live?.stop();
    _placeAgain?.cancel();
    _arrivalAgain?.cancel();
    arrivalAnswers.removeListener(_arrivalAnswered);
    _after.removeListener(_mapChanged);
    _qrWaiting.dispose();
    _originText.dispose();
    _destinationText.dispose();
    _originFocus.dispose();
    _destinationFocus.dispose();
    super.dispose();
  }

  /// The search of this client still running, or null. Nothing to show when there is none, when the server is older
  /// than this question, or when the network fails: the home stays as it was, without a message.
  Future<RideSearchView?> _searchInProgress(LoginSession session, String client) async {
    try {
      final search = await _gateway.currentSearch(session, client);
      return search != null && search.state == 'searching' ? search : null;
    } on PhotoProblem {
      return null;
    }
  }

  (LoginSession, String) _context() {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (!widget.login.confirmedNow || session == null || client == null) throw const PhotoProblem(PhotoFailure.invalid);
    return (session, client);
  }

  String _key(String request) => _keys.putIfAbsent(request, randomLoginId);

  Future<Reading> _run(Future<void> Function() action, {bool quiet = false}) async {
    if (_busy && !quiet) return Reading.answered;
    if (!quiet) setState(() { _busy = true; _message = null; _failure = null; });
    try {
      await action();
      return Reading.answered;
    } on PhotoProblem catch (problem) {
      if (mounted) setState(() { _message = rideMessage(problem.failure); _failure = problem.failure; });
      if (problem.failure == PhotoFailure.denied) await widget.login.checkAccount();
      return Reading.of(problem.failure);
    } finally {
      if (mounted && !quiet) setState(() => _busy = false);
    }
  }

  void _typed(_Field field, String text) {
    _active = field;
    // The places near what the phone already knows come first: any city of Cameroon (founder, 11 December 2026).
    final near = _origin ?? _destination ?? _centre;
    _typing?.cancel();
    setState(() {
      if (field == _Field.origin) { _origin = null; } else { _destination = null; }
      _quotes = const {};
      if (text.trim().length < 3) _suggestions = const [];
    });
    if (text.trim().length < 3) return;
    _typing = Timer(widget.typingDelay, () => _run(() async {
      final (session, client) = _context();
      final list = await _gateway.placeSuggestions(session, client, text.trim(), _placeSession, near: near);
      // An answer also clears what an earlier search without network had said.
      if (mounted && field == _active) {
        setState(() { _suggestions = list; _nothingFor = list.isEmpty ? text.trim() : null; _message = null; _failure = null; });
      }
    }, quiet: true));
  }

  Future<void> _choose(PlaceSuggestion place) => _run(() async {
    final (session, client) = _context();
    final point = await _gateway.placeLocation(session, client, place.placeId, _placeSession);
    _placeSession = randomLoginId(); // one billed session per chosen place
    if (!mounted) return;
    // Inside the same busy step: the prices follow at once when both points are known.
    if (_set(_active, point, place.mainText, detail: place.secondaryText)) await _askPrices();
  });

  void _tapped(RidePoint point) {
    // Only while the search is open and lowered over the map; the pin is the usual way (Uber).
    if (_search != null || _ride != null || !_editing || _pinning) return;
    if (_set(_active, point, _onMap)) _prices();
  }

  /// A point is set; true once both are known (the caller then asks the two prices).
  bool _set(_Field field, RidePoint point, String label, {String detail = ''}) {
    FocusScope.of(context).unfocus();
    final slot = _saving;
    if (slot != null && field == _Field.destination) {
      setState(() { _suggestions = const []; _saving = null; _pinning = false; _destinationText.clear(); });
      _keep(slot, RecentPlace(label, point, detail: detail));
      return false;
    }
    setState(() {
      _suggestions = const [];
      _quotes = const {};
      if (field == _Field.origin) {
        _origin = point;
        _originText.text = label;
      } else {
        _destination = point;
        _destinationText.text = label;
      }
      // Without a pickup yet (no GPS), the search opens and asks for it next.
      _active = _origin == null ? _Field.origin : _Field.destination;
      _editing = _origin == null || _destination == null;
      _pinning = false;
    });
    if (field == _Field.destination && label != _onMap) _remember(RecentPlace(label, point, detail: detail));
    return _origin != null && _destination != null;
  }

  /// [place] for « Maison » or « Travail »; null removes it.
  Future<void> _keep(String slot, RecentPlace? place) async {
    final kept = await savePlace(_saved, slot, place);
    if (!mounted) return;
    setState(() => _saved = kept); // the row now shows the address: no banner over the « Où vas-tu ? » bar
  }

  /// Choose the address of a slot: the search field now looks for it.
  void _startSaving(String slot) => setState(() {
    _saving = slot;
    _editing = true;
    _active = _Field.destination;
    _suggestions = const [];
    _message = null;
    _destinationText.clear();
  });

  /// Change or remove a saved place.
  Future<void> _manage(String slot) async {
    final name = slot == 'home' ? tr('Maison') : tr('Travail');
    final choice = await showModalBottomSheet<String>(context: context, showDragHandle: true, isScrollControlled: true, builder: (sheet) => SafeArea(
      child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.edit_location_alt_outlined), title: Text(tr('Changer l’adresse : {name}', {'name': name})),
            onTap: () => Navigator.of(sheet).pop('change')),
        ListTile(leading: const Icon(Icons.delete_outline), title: Text(tr('Retirer {name}', {'name': name})),
            onTap: () => Navigator.of(sheet).pop('remove')),
      ])),
    ));
    if (!mounted) return;
    if (choice == 'change') _startSaving(slot);
    if (choice == 'remove') await _keep(slot, null);
  }

  Future<void> _remember(RecentPlace place) async {
    final kept = await rememberPlace(_recents, place);
    if (mounted) setState(() => _recents = kept);
  }

  /// Partagé and VIP for the same trip and number of people, one after the other (the second reuses the road).
  Future<void> _prices() => _run(_askPrices);

  Future<void> _askPrices() async {
    // The line of the price is drawn for the map of the screen: the choice of the last minute first.
    await mapsSetting.refresh();
    final drawnFor = mapsSetting.shown;
    final (session, client) = _context();
    final found = <String, RideQuoteView>{};
    final group = _people > citySharedMax;
    for (final mode in [if (!group) 'shared', 'vip']) {
      final request = 'quote:$mode:$_people:${_origin!.toJson()}:${_destination!.toJson()}';
      try {
        found[mode] = await _gateway.quoteRide(session, client, _key(request), mode, _people, _origin!, _destination!);
      } on PhotoProblem catch (problem) {
        // The VIP alone is on hold: the shared seats keep their price and their button.
        if (mode != 'vip' || problem.failure != PhotoFailure.servicePaused) rethrow;
        if (mounted) setState(() { _vipPaused = true; _choice = 'shared'; });
        if (group) rethrow;
        continue;
      }
      if (mode == 'vip') _vipPaused = false;
      _keys.remove(request);
      if (mounted) setState(() { _quotes = Map.unmodifiable({..._quotes, ...found}); _quotesFor = drawnFor; });
    }
    // A price shown: a useful moment for the question about notifications (founder, 13 December 2026).
    markUsefulAction();
  }

  void _changePeople(int people) {
    setState(() { _people = people; _quotes = const {}; });
    _prices();
  }

  /// [fresh]: a new price first, as after a search that found nobody (the server gives back the old search for the old
  /// price, and ends any other search of this client when a new one starts: never two at once).
  Future<void> _order({bool fresh = false}) {
    // On this touch, before anything is awaited: Safari on iPhone then lets the arrival ringtone sound later.
    widget.prepareRingtone();
    return _run(() async {
      // The sponsor's code, before the first ride only (founder, 30 December 2026).
      if (await sponsorCodeFirst(context, widget.login, next: tr('Ta commande continue juste après.'))) await _startSearch(fresh);
    });
  }

  Future<void> _startSearch(bool fresh) async {
    await mapsSetting.refresh();
    final (session, client) = _context();
    var quote = _quotes[_mode]!;
    if (fresh || !DateTime.now().toUtc().isBefore(quote.expiresAt)) {
      // A price is valid five minutes: ask it again before ordering, never order on a stale one.
      final request = 'quote:$_mode:$_people:${_origin!.toJson()}:${_destination!.toJson()}';
      final drawnFor = mapsSetting.shown;
      quote = await _gateway.quoteRide(session, client, _key(request), _mode, _people, _origin!, _destination!);
      _keys.remove(request);
      if (mounted) setState(() { _quotes = Map.unmodifiable({_mode: quote}); _quotesFor = drawnFor; });
    }
    final preview = SearchPreview(origin: _origin!, destination: _destination!,
        originLabel: _originText.text.trim(), destinationLabel: _destinationText.text.trim(), mode: quote.mode,
        totalXaf: quote.totalXaf, people: quote.passengerCount, route: quote.route, map: _quotesFor ?? mapsSetting.shown);
    final search = await _gateway.startRideSearch(session, client, _key('search:${quote.quoteId}'), quote.quoteId);
    if (mounted) setState(() => _showSearch(search, preview: preview));
    _follow();
    unawaited(_lookAtLock());
  }

  Future<void> _lookAtLock() async {
    final now = await lockedPhone(widget.login, phone: widget.phone);
    if (mounted) setState(() => _locked = now);
  }

  /// « Me prévenir »: the phone asks, at the touch itself; refused, the page that repairs it opens.
  Future<void> _tellMe() async {
    if (!await ringForRides(widget.login, phone: widget.phone) && mounted) {
      await openNotificationHelp(context, () => ringForRides(widget.login, phone: widget.phone));
    }
    await _lookAtLock();
  }

  /// The ride is read when the server tells that it changed (a driver found, paid, arrived, the car moving); the search
  /// for a driver every few seconds, for it goes on because it is read.
  LiveRefresh? _live;

  /// On board near the arrival, the phone says so every 45 seconds: closed before the driver ends the ride, the app has then
  /// already told where its client is (founder, 31 December 2026: « GPS du client s'il est au bon endroit »).
  Timer? _placeAgain;
  Future<void> _sayPlace() async {
    final ride = _ride;
    if (ride == null) return; // still searching: its ride may come later
    if (!ride.active) return _placeAgain?.cancel();
    final car = ride.driverPosition;
    // The car still far away: the phone's position is not even read.
    if (ride.state != 'boarded' || car != null && metresBetween(car, ride.dropoff) > 3 * arrivalMetres) return;
    await sayClientPlace(widget.login, ride.reservationId, arrival: ride.dropoff);
  }

  void _follow() {
    final every = widget.pollEvery;
    if (every == null) return;
    _placeAgain?.cancel();
    _placeAgain = Timer.periodic(const Duration(seconds: 45), (_) => unawaited(_sayPlace()));
    (_live ??= LiveRefresh(login: widget.login, parts: const {'rides'}, every: every, always: () => _ride == null,
        read: (_) => _pollOnce())).start();
  }

  Future<Reading> _pollOnce() async {
    if (!mounted) return Reading.answered;
    final ride = _ride;
    if (ride != null && !ride.active || ride == null && _search != null && _search!.state != 'searching') {
      _live?.stop();
      return Reading.answered;
    }
    return _run(_refreshNow, quiet: true);
  }

  Future<void> _refreshNow() async {
    final (session, client) = _context();
    final ride = _ride;
    // A fresh answer clears a message left by an earlier failed refresh (a server restarting, a lost network).
    if (ride != null) {
      final fresh = await _gateway.cityRide(session, client, ride.reservationId);
      if (mounted) setState(() { _ride = fresh; _message = null; _failure = null; });
      // Ended by its driver, its money waits for the client (founder, 16 and 29 December 2026).
      if (mounted && ride.active && fresh.state == 'finished') {
        unawaited(_askArrived(fresh.reservationId, ended: true));
        unawaited(_after.expect());
      }
    } else if (_search != null) {
      final search = await _gateway.rideSearch(session, client, _search!.searchId);
      if (mounted) setState(() { _showSearch(search); _message = null; _failure = null; });
    }
  }

  /// Founder, 30 December 2026: something left in the car, up to 30 minutes after the ride.
  late final _after = AfterRides.of(widget.login);

  /// The money of the ride that ended on the screen: « asked » (it waits for the answer of this client, said here too once
  /// the question is closed without one: near the arrival, there are ten minutes), « disputed », « leaving » (nobody answered
  /// in time: its driver is paid within the minute), « none » once nothing holds it any more; null while it is not read, and nothing is said about it.
  String? _arrival;
  Timer? _arrivalAgain;
  int _arrivalTries = 0;

  /// [ended]: this very moment, under the client's eyes. The website's notification is heard there too; Android shows none
  /// over the app, which rings by itself.
  Future<void> _askArrived(String rideId, {bool touched = false, bool ended = false}) async {
    await _readArrived(rideId);
    if (!mounted || !touched && _arrival != 'asked') return;
    await askArrival(context, widget.login, rideId: rideId, touched: touched, again: ended && !kIsWeb);
    await _readArrived(rideId);
  }

  /// Read again by itself when it was lost (then the question is still asked), at the last second to answer, and as long as
  /// the money has not moved: « payés » is said once it has.
  Future<void> _readArrived(String rideId) async {
    final waiting = await readArrivals(widget.login);
    final row = waiting?.where((a) => a.viewerRole == 'client' && a.reservationId == rideId).firstOrNull;
    final kept = waiting == null || row != null ? null : await rideMoneyKept(widget.login, rideId);
    // Decided by the assistance meanwhile: the ride itself says what came back, before « payés » is said.
    CityRideView? decided;
    var lost = row == null && kept == null;
    if (kept == false && _arrival != 'none') {
      try {
        final (session, client) = _context();
        decided = await _gateway.cityRide(session, client, rideId);
      } on PhotoProblem {
        lost = true;
      }
    }
    if (!mounted || _ride?.reservationId != rideId) return;
    _arrivalAgain?.cancel();
    if (lost) {
      final first = _arrival == null;
      _arrivalAgain = Timer(Duration(seconds: math.min(60, 3 << math.min(_arrivalTries++, 5))), () => first ? _askArrived(rideId) : _readArrived(rideId));
      return;
    }
    _arrivalTries = 0;
    setState(() {
      _arrival = row?.state ?? (kept! ? 'leaving' : 'none');
      _ride = decided ?? _ride;
    });
    final left = row?.answerBefore?.difference(DateTime.now());
    final again = switch (_arrival) {
      // Answered on another phone, or contested in Activité: read before the last second too, five minutes at most.
      'asked' when left != null && left > const Duration(minutes: 5) => const Duration(minutes: 5),
      'asked' when left != null && left > const Duration(seconds: 13) => left + const Duration(seconds: 2),
      'asked' => const Duration(seconds: 15),
      'leaving' => const Duration(seconds: 20),
      'disputed' => const Duration(minutes: 1),
      _ => null,
    };
    if (again != null) _arrivalAgain = Timer(again, () => _readArrived(rideId));
  }

  void _arrivalAnswered() {
    final ride = _ride;
    if (ride != null && ride.state == 'finished') unawaited(_readArrived(ride.reservationId));
  }

  /// A ride already taken is never lost at the first touch (the driver is on his way); a search is.
  Future<void> _confirmCancel(CityRideView ride) async {
    final ok = await askBefore(context, title: tr('Annuler cette course ?'),
        text: tr('Le chauffeur est prévenu. Si tu as déjà payé, tu es remboursé en entier. Tu ne pourras pas revenir en arrière.'),
        keep: tr('Garder'), act: tr('Annuler la course'));
    final now = _ride;
    if (ok && mounted && now != null && now.reservationId == ride.reservationId && now.active && now.state != 'boarded') await _cancel();
  }

  Future<void> _cancel() => _run(() async {
    final (session, client) = _context();
    final ride = _ride;
    if (ride != null) {
      final fresh = await _gateway.cancelCityRide(session, client, ride.reservationId);
      if (mounted) setState(() => _ride = fresh);
    } else if (_search != null) {
      final search = await _gateway.cancelRideSearch(session, client, _search!.searchId);
      if (mounted) setState(() => _showSearch(search));
    }
  });

  /// Founder, 9 December 2026: no cash, ever; a ride paid outside Ouimoon is neither refunded nor helped.
  Widget _noCash(ThemeData theme) => Padding(padding: const EdgeInsets.only(top: 6), child: Text(
      tr('Paie toujours dans Ouimoon, jamais en espèces : sinon, ni remboursement ni assistance. Un chauffeur te demande des espèces ? Signale-le.'),
      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)));

  Future<void> _pay(CityRideView ride) async {
    widget.prepareRingtone();
    if (widget.login.gateway is! PaymentGateway) return;
    final payment = await showDialog<PaymentView>(context: context, barrierDismissible: false, builder: (_) => PayDialog(
        login: widget.login, purpose: 'ride', targetId: ride.reservationId, amountXaf: ride.toPayXaf, title: tr('Payer la course'), until: ride.holdExpiresAt,
        pollEvery: widget.pollEvery));
    if (payment != null && payment.state == 'succeeded' && payment.applied && mounted) setState(() => _message = null);
    await _run(_refreshNow);
  }

  /// Back to « Où vas-tu ? », keeping the pickup.
  void _restart() {
    _live?.stop();
    setState(() {
      _search = null;
      _preview = null;
      _searchTabs = false;
      _ride = null;
      _arrival = null;
      _arrivalAgain?.cancel();
      _quotes = const {};
      _destination = null;
      _destinationText.clear();
      _message = null;
      _keys.clear();
      _editing = false;
      _pinning = false;
      _active = _Field.destination;
    });
  }

  /// Out of the search: from the pickup search back to the destination one, from there back to the map.
  void _closeSearch() {
    setState(() {
      _suggestions = const [];
      _message = null;
      if (_pinning) {
        _pinning = false;
      } else if (_saving != null) {
        _saving = null;
        _destinationText.text = _destination == null ? '' : _destinationText.text;
      } else {
        _editing = false;
        _active = _Field.destination;
      }
    });
    // Back on the prices after changing the people, or after a refusal: asked again, never left as « … ».
    if (_origin != null && _destination != null && !_editing && !_pinning && _quotes.isEmpty) _prices();
  }

  /// The pickup at this phone's position (GPS; only over https in a browser).
  static String get _noPosition => tr('Position introuvable : autorise la localisation, ou écris le lieu de départ.');
  /// Allowed, and still no point: the same words again would look as if nothing had happened (founder, 18 December 2026).
  static String get _stillNoPosition => tr(
      'Ouimoon est autorisé, mais ton téléphone ne donne pas encore ta position. Réessaie dans un instant, près d’une fenêtre, ou écris le lieu de départ.');
  /// While the phone looks for its point (up to about twenty seconds): something visible happens.
  bool _locating = false;

  /// The page that allows the position again, then the search of the point once more.
  Future<void> _allowPosition() async {
    if (!await openLocationHelp(context) || !mounted) return;
    await _here();
    if (mounted && _message == _noPosition) setState(() => _message = _stillNoPosition);
  }

  Future<void> _here() => _run(() async {
    setState(() => _locating = true);
    final RidePoint? point;
    try {
      point = await widget.readPosition();
    } finally {
      if (mounted) setState(() => _locating = false);
    }
    if (!mounted) return;
    if (point == null) {
      setState(() => _message = _noPosition);
      return;
    }
    if (_set(_Field.origin, point, _hereLabel)) await _askPrices();
  });

  @override
  Widget build(BuildContext context) {
    final ride = _ride, search = _search;
    final choosing = ride == null && search == null;
    newVersion.busy(this, ride?.active ?? search?.state == 'searching');
    final priced = choosing && _origin != null && _destination != null && !_editing && !_pinning;
    final waiting = ride == null && search?.state == 'searching';
    // Uber-like (founder, 5 December 2026): at rest a page of its own without the map (pickup, « Où vas-tu ? », the
    // places, « Pour vous »); the map comes with the search, the pin, the prices and the ride.
    final home = choosing && !priced && !_editing && !_pinning;
    final planning = choosing && _editing && !_pinning;
    // Uber: no tabs from the search to the choice of the car.
    _tellImmersive((choosing && (_editing || _pinning || priced)) || (waiting && !_searchTabs));
    _tellRest(home && _looked);
    final shown = mapsSetting.shown;
    final preview = waiting && _preview?.map == shown ? _preview : null;
    final trip = waiting ? preview?.route : (_rideFor == shown ? ride?.route : null)
        ?? (_quotesFor == shown ? (_quotes[_mode] ?? _quotes.values.firstOrNull)?.route : null);
    final scheme = Theme.of(context).colorScheme;
    final offline = _failure == PhotoFailure.uncertain || _failure == PhotoFailure.unavailable;
    final leg = _leg(ride, trip);
    final boarded = ride != null && _aboard(ride.state);
    final vector = shown == MapChoice.ouimoon && mapLibreAvailable;
    final follow = leg != null && !_overview && leg.heading != null && vector;
    final drawn = boarded ? leg?.remaining ?? (_way == null ? trip : null) : trip;
    final approaching = _way != null && !boarded;
    final map = home ? null : widget.mapBuilder(context,
        waiting ? preview?.origin : ride?.pickup ?? (_pinning && _active == _Field.origin ? null : _origin),
        waiting ? preview?.destination : follow ? leg.goal : ride?.dropoff ?? (_pinning && _active == _Field.destination ? null : _destination), _tapped,
        driver: ride?.driverPosition, follow: follow, heading: follow ? leg.heading : null,
        paths: _pinning || (drawn == null && !approaching) ? null : [
          if (drawn != null) RidePath.trip(drawn, aboard: boarded, black: scheme.primary),
          if (approaching) RidePath.coming(follow ? leg.approach : _way!.road),
        ],
        carColour: ride?.driver?.color, onCentre: _pinning ? (centre) => _centre = centre : null);
    // The phone's back button closes the search, the pin or the prices before it leaves the app.
    // Not while another tab is shown (Voyages opened from a ride that is too long): the trip stays as it was.
    final backHere = (priced || planning || _pinning || (waiting && !_searchTabs)) && Visibility.of(context);
    return PopScope(
      canPop: !backHere,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _busy || !backHere) return;
        if (waiting) {
          setState(() => _searchTabs = true);
        } else if (priced) {
          _restart();
        } else {
          _closeSearch();
        }
      },
      child: Listener(onPointerUp: _openSound, child: Scaffold(
      body: home ? Stack(children: [
        _homePage(),
        if (offline) _offlineBanner(),
      ]) : SizedBox.expand(child: Stack(children: [
        Positioned.fill(child: NearbyCarsLayer(
          request: nearbyCarsRequest(widget.login, quote: priced ? _quotes[_mode] : null, search: waiting ? search : null),
          child: RidePreview3D(active: vector && waiting, bottom: waiting ? _panelHeight : 0,
          child: _TripLabels(
            origin: priced ? _originText.text.trim() : preview?.originLabel ?? '',
            destination: priced ? _destinationText.text.trim() : preview?.destinationLabel ?? '',
            child: ride == null || !vector ? map! :
                DrivingView(held: _mapHeld, inset: EdgeInsets.only(bottom: follow ? _panelHeight : 0), child: map!))))),
        if (_pinning) const IgnorePointer(child: Center(child: FractionalTranslation(translation: Offset(0, -0.5), child: _CentrePin()))),
        SafeArea(child: Padding(
          padding: const EdgeInsets.fromLTRB(ouimoonEdge - 8, 10, ouimoonEdge, 0),
          child: Row(children: [
            if (waiting)
              _round(IconButton(tooltip: _searchTabs ? tr('Masquer les onglets') : tr('Afficher les onglets'),
                  onPressed: () => setState(() => _searchTabs = !_searchTabs),
                  icon: Icon(_searchTabs ? Icons.close : Icons.menu))),
            if (priced) _round(IconButton(tooltip: tr('Retour'), onPressed: _busy ? null : _restart, icon: const Icon(Icons.arrow_back))),
            if (_pinning) _round(IconButton(tooltip: tr('Retour'), onPressed: _closeSearch, icon: const Icon(Icons.arrow_back))),
            if (leg?.heading != null && vector)
              _round(IconButton(tooltip: follow ? tr('Voir le trajet sur la carte') : tr('Suivre la voiture'),
                  onPressed: () => setState(() => _overview = follow),
                  icon: Icon(follow ? Icons.map_outlined : Icons.my_location))),
            if (priced || follow || waiting)
              Expanded(child: Center(heightFactor: 1, child: DecoratedBox(
                decoration: BoxDecoration(color: scheme.surface, borderRadius: BorderRadius.circular(28),
                    boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 9, offset: Offset(0, 2))]),
                child: const Padding(padding: EdgeInsets.symmetric(horizontal: 13, vertical: 8), child: WakaLogo(height: 23)),
              )))
            else const Spacer(),
            if ((waiting || (vector && (priced || follow))) && (widget.actions?.isEmpty ?? true)) const SizedBox(width: 48),
            if (!planning && !_pinning) for (final action in widget.actions ?? const <Widget>[]) _round(action),
          ]),
        )),
        // The search covers the banner: it says it itself, above its two fields.
        if (offline && !planning) _offlineBanner(),
        if (planning) _planSheet()
        else
          // In a browser the map is a page element that would take the touches meant for what is drawn over it.
          // Contract E1 (founder, 5 December 2026): once the ride is paid and until it ends, « Urgence » floats just above
          // the panel, over the map: always in sight, never over the ride's information.
          Align(alignment: Alignment.bottomCenter, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (ride != null && urgencyRideStates.contains(ride.state))
            Padding(padding: const EdgeInsets.fromLTRB(ouimoonEdge, 0, 12, 10),
                child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  Flexible(child: UrgencyButton(trip: EmergencyTrip(login: widget.login, kind: 'ride', reservationId: ride.reservationId))),
                  if (follow) ...[
                    ValueListenableBuilder<bool>(valueListenable: _mapHeld, builder: (context, held, _) =>
                        !held ? const SizedBox.shrink() : _round(IconButton(tooltip: tr('Recentrer sur le taxi'),
                            onPressed: () => _mapHeld.value = false, icon: const Icon(Icons.my_location)))),
                  ],
                ])),
          MapShield(child: SizeReporter(
            onSize: (size) {
              if (mounted && size.height != _panelHeight && (ride != null || waiting || priced)) {
                setState(() => _panelHeight = size.height);
              }
            },
            child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.66, maxWidth: 640),
            // A solid panel: prices, the driver and the code must stay readable over any map. The shadow under the
            // panel, then the panel itself on top of it (a shadow painted over it would grey it).
            child: DecoratedBox(
              decoration: const BoxDecoration(
                borderRadius: BorderRadius.vertical(top: Radius.circular(OuimoonRadius.sheet)),
                boxShadow: [BoxShadow(color: Color(0x1A000000), blurRadius: 24, offset: Offset(0, -8))],
              ),
              child: Material(
                color: scheme.surface,
                elevation: 0,
                shadowColor: Colors.transparent,
                surfaceTintColor: Colors.transparent,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(OuimoonRadius.sheet)),
                clipBehavior: Clip.antiAlias, // What scrolls never leaves the rounded corners.
                child: SafeArea(top: false, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Flexible(child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(ouimoonEdge, 10, ouimoonEdge, 16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                    Center(child: Container(width: 38, height: 4, margin: const EdgeInsets.only(bottom: 11),
                        decoration: BoxDecoration(color: scheme.outlineVariant, borderRadius: BorderRadius.circular(3)),
                        child: waiting ? ClipRRect(borderRadius: BorderRadius.circular(3), child: LinearProgressIndicator(
                            semanticsLabel: tr('Recherche en cours'), color: scheme.onSurface.withValues(alpha: 0.6),
                            backgroundColor: scheme.outlineVariant)) : null)),
                    if (ride != null) ..._ridePanel(ride, leg)
                    else if (waiting) ..._waitingPanel(preview)
                    else if (search != null) ..._searchPanel(search)
                    else if (_pinning) ..._pinPanel()
                    else ..._pricePanel(),
                    BusyNotice(busy: _busy),
                  ]),
                )),
                // Under the list, always in view: a refusal is never left below what is on the screen.
                if (_message != null && !offline && (ride != null || search != null || _pinning))
                  Padding(padding: const EdgeInsets.fromLTRB(ouimoonEdge, 4, ouimoonEdge, 14), child: _messageText()),
                ])),
              ),
            ),
          ))),
          ])),
      ])),
    )));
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
    _calls.rides(this, callableRides([_ride]));
  }

  /// Founder, 9 December 2026: the client proposes another meeting point, or answers the driver's.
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
    try {
      final fresh = await call(session, client);
      if (mounted) setState(() => _ride = fresh);
    } on PhotoProblem catch (problem) {
      final text = meetingMessage(problem);
      if (text == null) rethrow;
      final fresh = await _gateway.cityRide(session, client, ride.reservationId);
      if (mounted) setState(() { _ride = fresh; _message = text; });
    }
  });

  void _viewMeeting(CityRideView ride) => Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) =>
      MeetingPointPage(mapBuilder: widget.mapBuilder, point: ride.meetingProposal!.point, choose: false)));

  /// « Signaler un problème » (contract E1): the quick form, sent at once for this ride; a short line says it arrived.
  Future<void> _report(CityRideView ride) async {
    final sent = await showQuickReport(context, categories: rideReportCategories,
        send: (category, text, object) => _incidents.report('ride', ride.reservationId, category, text, object: object));
    if (sent == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(reportSentText(sent.$1, sent.$2))));
  }

  Widget _locatingText() => Semantics(liveRegion: true, child: Text(tr('Recherche de ta position…'),
      style: Theme.of(context).textTheme.bodyMedium));

  /// The refusal or problem of the last action, in full (never cut): read out by a screen reader when it appears.
  Widget _messageText({bool retry = false}) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
    Semantics(liveRegion: true, child: Text(_message!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
    if (_message == _noPosition || _message == _stillNoPosition) TextButton(onPressed: _busy ? null : _allowPosition, child: Text(tr('Autoriser ma position'))),
    if (retry) TextButton(onPressed: _busy ? null : _retryNow, child: Text(tr('Réessayer'))),
  ]);

  /// Shown where the eye already is: under the trip, the search box or « Où vas-tu ? », not at the end of a list that a
  /// small phone or the tabs would hide.
  bool get _showMessage => _message != null && _failure != PhotoFailure.uncertain && _failure != PhotoFailure.unavailable;

  /// The shell hides its tabs while the search or the pin fills the screen; told after the frame, once per change.
  void _tellImmersive(bool on) {
    if (_immersive == on) return;
    _immersive = on;
    final tell = widget.onImmersive;
    if (tell != null) WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) tell(on); });
  }

  void _tellRest(bool on) {
    if (_rest == on) return;
    _rest = on;
    final tell = widget.onRest;
    if (tell != null) WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) tell(on); });
  }

  /// No answer from the server: said plainly at the top, with one action to try again.
  Widget _offlineBanner() {
    final scheme = Theme.of(context).colorScheme;
    final down = _failure == PhotoFailure.unavailable;
    return SafeArea(child: Align(alignment: Alignment.topCenter, child: Padding(
      padding: const EdgeInsets.fromLTRB(ouimoonEdge, 68, ouimoonEdge, 0),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: Semantics(
        liveRegion: true,
        child: OuimoonGlass(radius: OuimoonRadius.large, padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
          child: Material(type: MaterialType.transparency, child: Row(children: [
            Icon(Icons.wifi_off, color: scheme.onSurface),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(down ? tr('Service momentanément indisponible') : tr('Pas de connexion'),
                  style: TextStyle(fontWeight: FontWeight.w700, color: scheme.onSurface)),
              Text(down ? tr('Réessaie dans un instant.') : tr('Vérifie ton réseau.'),
                  style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
            ])),
            TextButton(onPressed: _busy ? null : _retryNow, child: Text(tr('Réessayer'))),
          ])),
        ),
      )),
    )));
  }

  /// The car in profile: grey with two people for a shared place, black with a star for the whole car (VIP).
  Widget _car({required bool vip}) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(clipBehavior: Clip.none, children: [
      CustomPaint(size: const Size(62, 30), painter: CarSilhouette(
          // Both read in full sun (3:1 at least on the tile), and a sign says which is which without the colour.
          body: vip ? (dark ? const Color(0xFFE8E8E8) : const Color(0xFF111111)) : (dark ? const Color(0xFF8C9199) : const Color(0xFF757B83)),
          window: vip && !dark ? const Color(0xB3A0BED2) : const Color(0x73000000))),
      Positioned(right: -11, top: -7, child: Icon(vip ? Icons.star_rounded : Icons.group_rounded, size: 17,
          color: Theme.of(context).colorScheme.onSurface)),
    ]);
  }

  /// No driver accepted in time: the same trip, a new price from the server, a new search.
  void _searchAgain() => _order(fresh: true);

  /// Asks again what was lost: the ride or the search in progress, the prices, or the place being written.
  void _retryNow() {
    if (_ride != null || _search != null) {
      _run(_refreshNow);
    } else if (_origin != null && _destination != null) {
      _prices();
    } else {
      setState(() { _failure = null; _message = null; });
      final text = (_active == _Field.origin ? _originText : _destinationText).text;
      if (_editing && _suggestions.isEmpty && (_active == _Field.origin ? _origin : _destination) == null) _typed(_active, text);
    }
  }

  /// A round glass button over the map (back, account): 48 pixels.
  Widget _round(Widget child) => Padding(
    padding: const EdgeInsets.only(left: 8),
    child: OuimoonGlass(radius: 24, child: Material(type: MaterialType.transparency,
        child: SizedBox(width: 48, height: 48, child: Center(child: child)))),
  );

  static String get _hereLabel => tr('Ma position');
  static String get _onMap => tr('Point sur la carte');

  /// Opens « Ton trajet » on [field] (the pickup from the home's first row, else the destination).
  void _startPlan(_Field field) => setState(() {
    _editing = true;
    _pinning = false;
    _active = field;
    _suggestions = const [];
    _message = null;
  });

  /// The number of people before the prices: kept, the prices are asked with it ([cityPeopleMax] besides the driver).
  Future<void> _choosePeople() async {
    final chosen = await showModalBottomSheet<int>(context: context, showDragHandle: true, isScrollControlled: true, builder: (sheet) => SafeArea(
      child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        for (var n = 1; n <= cityPeopleMax; n++)
          ListTile(
            leading: Icon(n == 1 ? Icons.person_outline : Icons.group_outlined),
            title: Text(n == 1 ? tr('Une personne') : tr('{n} personnes', {'n': n})),
            subtitle: n > citySharedMax ? Text(tr('En VIP seulement')) : null,
            trailing: n == _people ? const Icon(Icons.check) : null,
            onTap: () => Navigator.of(sheet).pop(n),
          ),
      ])),
    ));
    if (chosen != null && mounted) setState(() { _people = chosen; _quotes = const {}; });
  }

  /// Choose the point by moving the map under the pin.
  void _startPin() {
    FocusScope.of(context).unfocus();
    setState(() {
      _pinning = true;
      _suggestions = const [];
      _message = null;
      _centre = (_active == _Field.origin ? _origin : _destination) ?? _origin ?? yaoundeCentre;
    });
  }

  Future<void> _confirmPin() => _run(() async {
    final point = _centre ?? _origin ?? yaoundeCentre;
    if (_set(_active, point, _onMap)) await _askPrices();
  });

  /// A recent place kept as « Maison » or « Travail » from its star.
  Future<void> _starPlace(RecentPlace place) async {
    final slot = await showModalBottomSheet<String>(context: context, showDragHandle: true, isScrollControlled: true, builder: (sheet) => SafeArea(
      child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(padding: const EdgeInsets.fromLTRB(ouimoonEdge, 0, ouimoonEdge, 8),
            child: Text(place.label, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(sheet).textTheme.titleMedium)),
        ListTile(leading: const Icon(Icons.home_outlined), title: Text(tr('Enregistrer comme Maison')),
            onTap: () => Navigator.of(sheet).pop('home')),
        ListTile(leading: const Icon(Icons.work_outline), title: Text(tr('Enregistrer comme Travail')),
            onTap: () => Navigator.of(sheet).pop('work')),
      ])),
    ));
    if (slot != null && mounted) await _keep(slot, place);
  }

  /// « 3,1 km » from the pickup, as the crow flies; null without a pickup.
  String? _distance(RidePoint point) {
    final from = _origin;
    if (from == null) return null;
    const r = 6371.0;
    final dLat = (point.latitude - from.latitude) * math.pi / 180, dLon = (point.longitude - from.longitude) * math.pi / 180;
    final a = math.pow(math.sin(dLat / 2), 2) + math.cos(from.latitude * math.pi / 180) * math.cos(point.latitude * math.pi / 180)
        * math.pow(math.sin(dLon / 2), 2);
    final km = 2 * r * math.asin(math.sqrt(a));
    return km < 0.1 ? null : '${decimalText(km, 1)} km';
  }

  /// One touch on a known place: the prices, or the pickup first when it is not known yet.
  void _go(RecentPlace place) {
    if (_set(_Field.destination, place.point, place.label, detail: place.detail)) _prices();
  }

  /// 1. At rest, the home of the Trajet tab, without the map (Uber's Accueil): the pickup, the big « Où vas-tu ? »,
  /// the places one touch away, then « Pour vous ».
  Widget _homePage() {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final muted = TextStyle(fontSize: 14, color: scheme.onSurfaceVariant);
    final places = <(IconData, String, String, RecentPlace)>[
      for (final slot in savedSlots)
        if (_saved.of(slot) case final place?)
          (slot == 'home' ? Icons.home_outlined : Icons.work_outline, slot == 'home' ? tr('Maison') : tr('Travail'), place.label, place),
      for (final recent in _recents) (Icons.schedule, recent.label, recent.detail, recent),
    ].take(3).toList();
    final pickup = _origin == null ? tr('Choisis ton départ') : _originText.text == _hereLabel ? tr('Position actuelle') : _originText.text;
    return SafeArea(bottom: false, child: Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: ListView(padding: EdgeInsets.fromLTRB(ouimoonEdge, 8 + widget.topGap, ouimoonEdge,
          math.max(120, MediaQuery.paddingOf(context).bottom + 24)), children: [
        Row(children: [
          // All the width the account button leaves (a Spacer would take half of it and cut the name).
          Expanded(child: Align(alignment: Alignment.centerLeft, child: Semantics(button: true,
            label: tr('Départ : {pickup}. Changer le départ', {'pickup': pickup}), excludeSemantics: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(OuimoonRadius.small),
              onTap: _busy ? null : () => _startPlan(_Field.origin),
              child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(child: Text(pickup, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: scheme.onSurface))),
                Icon(Icons.expand_more, color: scheme.onSurface),
              ])),
            ),
          ))),
          for (final action in widget.actions ?? const <Widget>[]) action,
        ]),
        const SizedBox(height: 6),
        // The big search, as on Uber: a grey stadium, the question in bold. Nothing about the hour (founder, 22
        // December 2026): a ride always leaves now.
        Semantics(button: true, label: tr('Où vas-tu ?'), excludeSemantics: true, child: Material(
          color: scheme.surfaceContainerHigh,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: _busy ? null : () => _startPlan(_Field.destination),
            child: SizedBox(height: 60, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: Row(children: [
              Icon(Icons.search, size: 26, color: scheme.onSurface),
              const SizedBox(width: 12),
              Expanded(child: Text(tr('Où vas-tu ?'), maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, letterSpacing: -0.3, color: scheme.onSurface))),
            ]))),
          ),
        )),
        if (_locating) Padding(padding: const EdgeInsets.only(top: 12), child: _locatingText()),
        if (_showMessage) Padding(padding: const EdgeInsets.only(top: 12), child: _messageText()),
        if (places.isNotEmpty) ...[
          const SizedBox(height: 16),
          DecoratedBox(
            decoration: BoxDecoration(border: Border.all(color: scheme.outlineVariant),
                borderRadius: BorderRadius.circular(OuimoonRadius.large)),
            child: Column(children: [
              for (var i = 0; i < places.length; i++) ...[
                if (i > 0) Divider(height: 1, indent: 72, color: scheme.outlineVariant),
                InkWell(
                  borderRadius: BorderRadius.circular(OuimoonRadius.large),
                  onTap: _busy ? null : () => _go(places[i].$4),
                  child: Padding(padding: const EdgeInsets.fromLTRB(14, 12, 10, 12), child: Row(children: [
                    Container(width: 44, height: 44, decoration: BoxDecoration(color: scheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
                        child: Icon(places[i].$1, color: scheme.onSurface)),
                    const SizedBox(width: 14),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(places[i].$2, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: scheme.onSurface)),
                      if (places[i].$3.isNotEmpty) Text(places[i].$3, maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
                    ])),
                    Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
                  ])),
                ),
              ],
            ]),
          ),
        ],
        const SizedBox(height: 28),
        Text(tr('Pour toi'), style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.3, color: scheme.onSurface)),
        const SizedBox(height: 14),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: _tile(tr('Partagé'), _car(vip: false), () {
            // A group of four kept from a VIP would order the VIP again.
            setState(() { _choice = 'shared'; _people = math.min(_people, citySharedMax); });
            _startPlan(_Field.destination);
          })),
          const SizedBox(width: 10),
          Expanded(child: _tile('VIP', _car(vip: true), () { setState(() => _choice = 'vip'); _startPlan(_Field.destination); })),
          if (widget.onOpenOffers case final open?) ...[
            const SizedBox(width: 10),
            Expanded(child: _tile(tr('Offres'), Icon(Icons.local_offer_outlined, size: 28, color: scheme.onSurface), open)),
          ],
        ]),
        if (widget.onOpenVoyages case final open?) ...[
          const SizedBox(height: 28),
          Semantics(button: true, label: tr('Voyages entre les villes'), excludeSemantics: true, child: InkWell(
            borderRadius: BorderRadius.circular(OuimoonRadius.large),
            onTap: open,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const OuimoonPhoto('route-yaounde.webp', height: 150, radius: OuimoonRadius.large, alignment: Alignment(0, 0.2)),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(child: Text(tr('Voyager entre les villes'), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700,
                    color: scheme.onSurface))),
                Icon(Icons.arrow_forward, size: 20, color: scheme.onSurface),
              ]),
              Text(tr('Réserve ta place pour un voyage entre deux villes.'), style: muted),
            ]),
          )),
        ],
        BusyNotice(busy: _busy),
      ]),
    )));
  }

  /// One « Pour vous » tile: a grey rounded square with the picture, the name under it.
  Widget _tile(String label, Widget picture, VoidCallback onTap) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(button: true, label: label, excludeSemantics: true, child: InkWell(
      borderRadius: BorderRadius.circular(OuimoonRadius.medium),
      onTap: _busy ? null : onTap,
      child: Column(children: [
        Container(height: 72, alignment: Alignment.center,
            decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
            child: picture),
        const SizedBox(height: 6),
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: scheme.onSurface)),
      ]),
    ));
  }

  /// 1b. « Ton trajet »: a sheet over the map that the client raises or lowers with a finger (Uber).
  Widget _planSheet() {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final saving = _saving;
    final muted = TextStyle(fontSize: 14, color: scheme.onSurfaceVariant);
    final editingOrigin = _active == _Field.origin;
    // Tight constraints (a sheet in a loose box shrinks to nothing), 640 wide at most on a large screen.
    final side = math.max(0.0, (MediaQuery.sizeOf(context).width - 640) / 2);
    return Positioned(left: side, right: side, top: 0, bottom: 0, child: SafeArea(bottom: false,
      child: DraggableScrollableSheet(
        initialChildSize: 0.96,
        minChildSize: 0.3,
        maxChildSize: 0.96,
        snap: true,
        snapSizes: const [0.5],
        builder: (context, scroll) => MapShield(child: DecoratedBox(
          decoration: const BoxDecoration(
            borderRadius: BorderRadius.vertical(top: Radius.circular(OuimoonRadius.sheet)),
            boxShadow: [BoxShadow(color: Color(0x26000000), blurRadius: 24, offset: Offset(0, -6))],
          ),
          child: Material(
            color: scheme.surface,
            surfaceTintColor: Colors.transparent,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(OuimoonRadius.sheet)),
            clipBehavior: Clip.antiAlias,
            child: ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(ouimoonEdge, 8, ouimoonEdge, 32), children: [
              Center(child: Container(width: 38, height: 5, margin: const EdgeInsets.only(bottom: 4),
                  decoration: BoxDecoration(color: scheme.outlineVariant, borderRadius: BorderRadius.circular(3)))),
              SizedBox(height: 52, child: Stack(alignment: Alignment.center, children: [
                Align(alignment: Alignment.centerLeft, child: IconButton(tooltip: tr('Retour'), onPressed: _closeSearch,
                    icon: const Icon(Icons.arrow_back))),
                Padding(padding: const EdgeInsets.symmetric(horizontal: 52), child: Text(
                    saving != null ? (saving == 'home' ? tr('Adresse de ta maison') : tr('Adresse de ton travail')) : tr('Ton trajet'),
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: scheme.onSurface))),
              ])),
              if (saving != null)
                Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(
                    tr('Gardée sur ce téléphone seulement. Tu pourras la changer ou la retirer.'), textAlign: TextAlign.center, style: muted))
              else ...[
                const SizedBox(height: 6),
                Row(children: [
                  _chip(Icons.person_outline, _people == 1 ? tr('Pour moi') : tr('{n} personnes', {'n': _people}),
                      onTap: _busy ? null : _choosePeople),
                ]),
                const SizedBox(height: 14),
              ],
              // Just above the two fields: still in view when the keyboard of a small phone covers the lower half.
              if (_message != null) Padding(padding: const EdgeInsets.only(bottom: 12),
                  child: _messageText(retry: _failure == PhotoFailure.uncertain || _failure == PhotoFailure.unavailable)),
              // The two points, as on Uber: a dot for the pickup, a square for the destination, a line between them.
              Container(
                decoration: BoxDecoration(border: Border.all(color: scheme.onSurface, width: 1.5),
                    borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
                padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
                child: Row(children: [
                  SizedBox(width: 12, child: Column(children: [
                    Container(width: 9, height: 9, decoration: BoxDecoration(shape: BoxShape.circle, color: scheme.onSurface)),
                    if (saving == null) ...[
                      Container(width: 1.5, height: 34, color: scheme.onSurfaceVariant),
                      Container(width: 9, height: 9, color: scheme.onSurface),
                    ],
                  ])),
                  const SizedBox(width: 12),
                  Expanded(child: Column(children: [
                    if (saving == null) ...[
                      _field(_Field.origin, 'champ-depart', tr('D’où pars-tu ?')),
                      Divider(height: 1, color: scheme.outlineVariant),
                    ],
                    _field(_Field.destination, 'champ-arrivee', saving != null ? tr('Chercher l’adresse') : tr('Où vas-tu ?')),
                  ])),
                ]),
              ),
              if (saving == null) ...[
                const SizedBox(height: 12),
                SizedBox(height: 44, child: ListView(scrollDirection: Axis.horizontal, children: [
                  for (final slot in savedSlots) Padding(padding: const EdgeInsets.only(right: 8), child: _savedChip(slot)),
                ])),
              ],
              const SizedBox(height: 8),
              if (_busy) const LinearProgressIndicator(minHeight: 2) else Divider(height: 2, color: scheme.outlineVariant),
              if (editingOrigin)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: _roundIcon(Icons.my_location),
                  title: Text(tr('Ma position'), style: TextStyle(fontWeight: FontWeight.w600)),
                  onTap: _busy ? null : _here,
                ),
              if (_suggestions.isEmpty && _nothingFor != null
                  && _nothingFor == (_active == _Field.origin ? _originText : _destinationText).text.trim())
                Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Semantics(liveRegion: true,
                    child: Text(tr('Aucun lieu trouvé. Vérifie l’écriture, ou essaie un quartier ou un lieu connu.')))),
              for (final place in _suggestions)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: _roundIcon(Icons.location_on_outlined),
                  title: Text(place.mainText, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: place.secondaryText.isEmpty ? null : Text(place.secondaryText, maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: _busy ? null : () => _choose(place),
                ),
              if (PlaceSources.due(_suggestions)) const PlaceSources(),
              if (_suggestions.isEmpty && !editingOrigin)
                for (final recent in _recents)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: SizedBox(width: 48, child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Icon(Icons.schedule, color: scheme.onSurface),
                      if (_distance(recent.point) case final km?)
                        Text(km, maxLines: 1, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                    ])),
                    title: Text(recent.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: recent.detail.isEmpty ? null : Text(recent.detail, maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: _busy ? null : () { if (_set(_Field.destination, recent.point, recent.label, detail: recent.detail)) _prices(); },
                    trailing: saving != null ? null : IconButton(tooltip: tr('Enregistrer ce lieu'), onPressed: _busy ? null : () => _starPlace(recent),
                        icon: const Icon(Icons.star_outline)),
                  ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: _roundIcon(Icons.location_on),
                title: Text(tr('Choisir sur la carte'), style: TextStyle(fontWeight: FontWeight.w600)),
                onTap: _busy ? null : _startPin,
              ),
            ]),
          ),
        )),
      ),
    ));
  }

  /// A field of the route box: no frame of its own (the box is the frame), the active one in grey.
  Widget _field(_Field field, String key, String hint) {
    final scheme = Theme.of(context).colorScheme;
    final on = _active == field;
    return Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: TextField(
      key: ValueKey(key),
      controller: field == _Field.origin ? _originText : _destinationText,
      focusNode: field == _Field.origin ? _originFocus : _destinationFocus,
      autofocus: on,
      enabled: !_busy,
      onTap: () { if (_active != field) setState(() { _active = field; _suggestions = const []; }); },
      onChanged: (text) => _typed(field, text),
      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: scheme.onSurface),
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        filled: on,
        fillColor: scheme.surfaceContainerHigh,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(OuimoonRadius.small), borderSide: BorderSide.none),
      ),
    ));
  }

  /// A grey pill of the plan (« Départ immédiat », the number of people); with [onTap] it opens a choice.
  Widget _chip(IconData icon, String label, {VoidCallback? onTap}) {
    final scheme = Theme.of(context).colorScheme;
    final pill = Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 18, color: scheme.onSurface),
        const SizedBox(width: 6),
        Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: scheme.onSurface))),
        if (onTap != null) ...[const SizedBox(width: 2), Icon(Icons.expand_more, size: 18, color: scheme.onSurface)],
      ]),
    );
    if (onTap == null) return Flexible(child: pill);
    return Flexible(child: InkWell(borderRadius: BorderRadius.circular(20), onTap: onTap, child: pill));
  }

  /// « Maison » or « Travail » under the route box: one touch gives the prices; « Ajouter » chooses the address.
  Widget _savedChip(String slot) {
    final scheme = Theme.of(context).colorScheme;
    final place = _saved.of(slot);
    final name = slot == 'home' ? tr('Maison') : tr('Travail');
    return Semantics(button: true, label: place == null ? tr('Ajouter {name}', {'name': name}) : tr('{name} : {place}', {'name': name, 'place': place.label}), excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: _busy ? null : () => place == null ? _startSaving(slot) : _go(place),
        onLongPress: place == null ? null : () => _manage(slot),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 0, 6, 0),
          decoration: BoxDecoration(border: Border.all(color: scheme.outlineVariant), borderRadius: BorderRadius.circular(22)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(slot == 'home' ? Icons.home_outlined : Icons.work_outline, size: 18, color: scheme.onSurface),
            const SizedBox(width: 6),
            ConstrainedBox(constraints: const BoxConstraints(maxWidth: 150), child: Text(place == null ? tr('Ajouter {name}', {'name': name}) : name,
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: scheme.onSurface))),
            if (place != null)
              IconButton(tooltip: tr('Modifier {name}', {'name': name}), visualDensity: VisualDensity.compact, iconSize: 18,
                  onPressed: _busy ? null : () => _manage(slot), icon: const Icon(Icons.more_horiz))
            else
              const SizedBox(width: 8),
          ]),
        ),
      ));
  }

  Widget _roundIcon(IconData icon) {
    final scheme = Theme.of(context).colorScheme;
    return Container(width: 40, height: 40, decoration: BoxDecoration(shape: BoxShape.circle, color: scheme.surfaceContainerHigh),
        child: Icon(icon, size: 20, color: scheme.onSurface));
  }

  /// 1c. The pin in the middle of the map: the client moves the map under it, then confirms (Uber).
  List<Widget> _pinPanel() {
    final scheme = Theme.of(context).colorScheme;
    final origin = _active == _Field.origin;
    final text = origin ? _originText.text : _destinationText.text;
    return [
      Text(_saving != null ? tr('Indique l’adresse') : origin ? tr('Indique ton départ') : tr('Indique ta destination'), textAlign: TextAlign.center,
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: scheme.onSurface)),
      const SizedBox(height: 4),
      Text(tr('Fais glisser la carte pour déplacer le repère'), textAlign: TextAlign.center,
          style: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant)),
      const SizedBox(height: 14),
      Divider(height: 1, color: scheme.outlineVariant),
      const SizedBox(height: 14),
      Material(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(OuimoonRadius.small),
        child: InkWell(
          borderRadius: BorderRadius.circular(OuimoonRadius.small),
          onTap: _closeSearch,
          child: SizedBox(height: 52, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: Row(children: [
            Expanded(child: Text(text.isEmpty || text == _onMap ? (origin ? tr('D’où pars-tu ?') : tr('Où vas-tu ?')) : text,
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: scheme.onSurface))),
            Icon(Icons.search, color: scheme.onSurface),
          ]))),
        ),
      ),
      const SizedBox(height: 14),
      FilledButton(
        onPressed: _busy ? null : _confirmPin,
        child: Text(_saving != null ? tr('Confirmer l’adresse') : origin ? tr('Confirmer le départ') : tr('Confirmer la destination')),
      ),
    ];
  }

  /// 2. The two prices side by side, the number of people, one order button.
  List<Widget> _pricePanel() {
    final theme = Theme.of(context);
    final shared = _quotes['shared'], vip = _quotes['vip'], chosen = _quotes[_mode];
    final km = (shared ?? vip)?.distanceMetres;
    return [
      // One touch on the trip opens the search again, to change the pickup or the destination.
      Semantics(button: true, label: tr('Changer le trajet'), child: InkWell(
        borderRadius: BorderRadius.circular(OuimoonRadius.small),
        onTap: _busy ? null : () => _startPlan(_Field.destination),
        child: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Row(children: [
          Expanded(child: Text('${_originText.text} → ${_destinationText.text}${km == null ? '' : ' · ${shortDistance(km.toDouble())}'}',
              maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700))),
          Icon(Icons.chevron_right, size: 22, color: theme.colorScheme.onSurface),
        ])),
      )),
      if (_locating) Padding(padding: const EdgeInsets.only(top: 4, bottom: 8), child: _locatingText()),
      if (_showMessage) Padding(padding: const EdgeInsets.only(top: 4, bottom: 8), child: _messageText()),
      if (_failure == PhotoFailure.distanceOutOfRange && widget.onOpenVoyages != null && widget.login.gateway is VoyageGateway)
        Padding(padding: const EdgeInsets.only(bottom: 8), child: VoyageLink(login: widget.login,
            route: VoyageRoute.between(_origin!, _destination!), onOpen: (route) => widget.onOpenVoyages!(route))),
      const SizedBox(height: 4),
      _option('shared', tr('Partagé'), shared == null ? null : francs(shared.totalXaf),
          _people > citySharedMax ? tr('{n} places au plus', {'n': citySharedMax}) : _people == 1 ? tr('une place') : tr('{n} places', {'n': _people}),
          vip: false, closed: _people > citySharedMax),
      const SizedBox(height: 6),
      // People: what the chosen row sells. Founder, 1 January 2027, a picture of « Partagé » with a 4 under it: three there, a fourth
      // once the VIP is chosen.
      Row(children: [
        Text(tr('Personnes'), style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(width: 10),
        Expanded(child: Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
          child: Row(children: [
            for (var n = 1; n <= (_mode == 'shared' ? citySharedMax : cityPeopleMax); n++)
              Expanded(child: Semantics(
                button: true,
                selected: n == _people,
                label: n == 1 ? tr('une personne') : tr('{n} personnes', {'n': n}),
                enabled: !_busy,
                onTap: _busy || n == _people ? null : () => _changePeople(n),
                excludeSemantics: true,
                child: InkWell(
                  key: ValueKey('personnes-$n'),
                  borderRadius: BorderRadius.circular(OuimoonRadius.small),
                  onTap: _busy || n == _people ? null : () => _changePeople(n),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    constraints: const BoxConstraints(minHeight: 48),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: n == _people ? theme.colorScheme.primary : Colors.transparent,
                      borderRadius: BorderRadius.circular(OuimoonRadius.small),
                    ),
                    child: Text('$n', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15,
                        color: n == _people ? theme.colorScheme.onPrimary : theme.colorScheme.onSurface)),
                  ),
                ),
              )),
          ]),
        )),
      ]),
      const SizedBox(height: 6),
      _option('vip', 'VIP', vip == null ? null : francs(vip.totalXaf), _vipPaused ? tr('en pause pour le moment') : tr('voiture entière'), vip: true, closed: _vipPaused,
          // Founder, 30 December 2026: « il faut mettre en petit qu'il peuvent etre un groupe de 4 ».
          note: _vipPaused ? null : tr('groupe de {n} au plus', {'n': cityPeopleMax}),
          // Founder, 15 December 2026: a group is told when the whole car costs less than its shared places.
          hint: shared != null && vip != null && vip.totalXaf < shared.totalXaf ? tr('Moins cher pour ton groupe') : null),
      const SizedBox(height: 12),
      FilledButton(
        onPressed: _busy || chosen == null ? null : _order,
        child: _busy && chosen == null
            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
            : Text(chosen == null ? tr('Commander') : tr('Commander · {totalXaf} F', {'totalXaf': chosen.totalXaf})),
      ),
    ];
  }

  /// One choice as a row, like Uber: the car in profile, the name and what it means, the price on the right; the
  /// chosen one has a firm frame of the action colour. [closed]: not sold for this group, or on hold, told in grey and never chosen.
  Widget _option(String mode, String title, String? price, String detail, {required bool vip, String? note, String? hint, bool closed = false}) {
    final theme = Theme.of(context);
    final on = _mode == mode;
    return Semantics(
      selected: on,
      button: true,
      enabled: !closed,
      child: InkWell(
        borderRadius: BorderRadius.circular(OuimoonRadius.medium),
        onTap: closed ? null : () => setState(() => _choice = mode),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.fromLTRB(8, 7, 12, 7),
          constraints: const BoxConstraints(minHeight: 66),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(OuimoonRadius.medium),
            border: Border.all(color: on ? theme.colorScheme.primary : Colors.transparent, width: 2),
          ),
          child: Row(children: [
            // The same two category illustrations as the approved quote.
            // The actual vehicle and plate are only shown after payment.
            ExcludeSemantics(child: Opacity(opacity: closed ? 0.4 : 1, child: SizedBox(width: MediaQuery.sizeOf(context).width < 355 ? 56 : 74,
                height: 47, child: CarPicture(
                    vehicle: vip ? 'Toyota Corolla' : 'Toyota Yaris', colour: vip ? 'noir' : 'argent',
                    taxi: false, fallback: Center(child: _car(vip: vip)))))),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: theme.textTheme.titleMedium?.copyWith(fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: -0.35,
                  color: closed ? theme.colorScheme.onSurfaceVariant : null)),
              Text(detail, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              if (note != null) Text(note, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              if (hint != null) Text(hint, style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700)),
            ])),
            if (!closed) Text(price ?? '…', style: theme.textTheme.titleMedium?.copyWith(fontSize: 18, fontWeight: FontWeight.w700,
                fontFeatures: const [ui.FontFeature.tabularFigures()])),
          ]),
        ),
      ),
    );
  }

  /// The search starts immediately on the same road the passenger just priced.
  List<Widget> _waitingPanel(SearchPreview? preview) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant, height: 1.33);
    final alerts = _locked;
    final alert = switch (alerts) {
      LockedPhone.told => tr('Tu peux verrouiller ton téléphone : on te prévient dès qu’un chauffeur accepte.'),
      LockedPhone.couldBeTold => tr('On peut te prévenir dès qu’un chauffeur accepte, même téléphone verrouillé.'),
      LockedPhone.never => tr('Garde Ouimoon ouvert : dès qu’un chauffeur accepte, tu as 3 minutes pour payer.'),
      null => null,
    };
    Widget stop(String label, String name, {required bool pickup}) => Row(children: [
      SizedBox(width: 20, child: Center(child: Container(
        width: pickup ? 13 : 12, height: pickup ? 13 : 12,
        decoration: BoxDecoration(color: scheme.surface,
            borderRadius: BorderRadius.circular(pickup ? 8 : 2),
            border: Border.all(width: 4, color: pickup ? RidePath.blue : scheme.onSurface)),
      ))),
      const SizedBox(width: 7),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: muted),
        Text(name.isEmpty ? _onMap : name, maxLines: 2, overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(fontSize: 16, height: 1.25,
                letterSpacing: -0.35, fontWeight: FontWeight.w700)),
      ])),
    ]);
    return [
      Text(tr('Recherche d’un chauffeur…'), style: theme.textTheme.headlineSmall?.copyWith(
          fontWeight: FontWeight.w700, fontSize: 23, letterSpacing: -0.8, height: 1.28)),
      const SizedBox(height: 17),
      if (preview != null)
        Stack(children: [
          Positioned(left: 9, top: 20, bottom: 20, width: 1.5, child: ColoredBox(color: scheme.outlineVariant)),
          Column(children: [
            stop(tr('Départ'), preview.originLabel, pickup: true),
            const SizedBox(height: 10),
            stop(tr('Destination'), preview.destinationLabel, pickup: false),
          ]),
        ])
      else
        Text(tr('Les détails du trajet ne sont pas disponibles dans cet onglet.'), style: muted),
      Divider(height: 30, thickness: 1, color: scheme.outlineVariant),
      Row(children: [
        Expanded(child: Text(preview == null ? tr('Recherche en cours sur ton compte')
            : '${preview.mode == 'vip' ? 'VIP' : tr('Partagé')} · ${francs(preview.totalXaf)}',
            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700,
                fontFeatures: const [ui.FontFeature.tabularFigures()]))),
        if (preview != null && alert != null && alerts != LockedPhone.never)
          IconButton(
            tooltip: alerts == LockedPhone.couldBeTold ? tr('Me prévenir') : alert,
            icon: Icon(alerts == LockedPhone.told ? Icons.notifications_active_outlined : Icons.notifications_none_outlined,
                size: 21, color: scheme.onSurfaceVariant),
            onPressed: alerts == LockedPhone.couldBeTold ? _tellMe : () {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(alert)));
            },
          ),
        const SizedBox(width: 6),
        TextButton(
          key: const ValueKey('cancel-current-search'),
          style: TextButton.styleFrom(backgroundColor: scheme.surfaceContainerHigh,
              foregroundColor: scheme.onSurface, shape: const StadiumBorder(),
              minimumSize: const Size(72, 36), padding: const EdgeInsets.symmetric(horizontal: 14)),
          onPressed: _busy ? null : _cancel,
          child: Text(tr('Annuler'), semanticsLabel: tr('Annuler la recherche'),
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
        ),
      ]),
      if (alert != null && (preview == null || alerts == LockedPhone.never)) ...[
        const SizedBox(height: 8),
        Row(children: [
          Icon(alerts == LockedPhone.told ? Icons.notifications_active_outlined : Icons.notifications_none_outlined,
              size: 20, color: scheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(child: Text(alert, style: muted)),
          if (alerts == LockedPhone.couldBeTold) TextButton(onPressed: _tellMe, child: Text(tr('Me prévenir'))),
        ]),
      ],
    ];
  }

  /// A search that has ended without a driver.
  List<Widget> _searchPanel(RideSearchView search) {
    final theme = Theme.of(context);
    final quote = _quotes[_mode];
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return [
      Text(switch (search.state) {
        'expired' => tr('Aucun chauffeur disponible pour l’instant.'),
        _ => tr('Recherche annulée.'),
      }, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, fontSize: 22)),
      const SizedBox(height: 14),
      Divider(height: 4, thickness: 1, color: theme.colorScheme.outlineVariant),
      const SizedBox(height: 14),
      if (quote != null)
        Row(children: [
          _car(vip: quote.mode == 'vip'),
          const SizedBox(width: 12),
          Expanded(child: Text(quote.mode == 'vip' ? tr('VIP · voiture entière')
              : quote.passengerCount == 1 ? tr('Partagé · une place')
                  : tr('Partagé · {count} places', {'count': quote.passengerCount}), style: muted)),
          Text(francs(quote.totalXaf), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700,
              fontFeatures: const [ui.FontFeature.tabularFigures()])),
        ]),
      const SizedBox(height: 16),
      if (search.state == 'expired' && quote != null)
        FilledButton(onPressed: _busy ? null : _searchAgain, child: Text(tr('Chercher encore'))),
      if (search.state == 'expired' && quote != null) const SizedBox(height: 10),
      (search.state == 'expired' && quote != null)
          ? OutlinedButton(onPressed: _restart, child: Text(tr('Nouvelle course')))
          : FilledButton(onPressed: _restart, child: Text(tr('Nouvelle course'))),
    ];
  }

  void _openWallet() => Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => WalletPage(login: widget.login)));

  /// 3b. The ride: pay, then who is coming and the code, in the same panel.
  List<Widget> _ridePanel(CityRideView ride, _PassengerLeg? leg) {
    final theme = Theme.of(context);
    final card = ride.driver;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final ended = ride.state == 'finished', asked = ended && _arrival == 'asked';
    final kept = ride.toPayXaf > 0 && (asked || ended && const {'disputed', 'leaving'}.contains(_arrival) || const {'confirmed', 'driver_arrived', 'boarded'}.contains(ride.state));
    final reach = _chat != null && card != null && const {'confirmed', 'driver_arrived', 'boarded'}.contains(ride.state);
    // A low screen: the QR code goes beside the code it stands for, and « Messages » and « Appeler » take its place, above the tabs.
    final view = View.of(context), bars = (view.viewPadding.top + view.viewPadding.bottom) / view.devicePixelRatio, tall = MediaQuery.sizeOf(context).height - bars;
    final low = reach && _waitsAtTheDoor(ride) && tall < 760;
    void showQr() => showBoardingQr(context, reservationId: ride.reservationId, code: ride.boardingCode!, waiting: _qrWaiting);
    return [
      if (ride.state == 'boarded' && leg != null)
        Row(children: [
          Expanded(child: Text(_destination == ride.dropoff && _destinationText.text.isNotEmpty
              ? _destinationText.text : tr('Destination'), maxLines: 1, overflow: TextOverflow.ellipsis, style: muted)),
          Text(shortDistance(leg.metres), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        ]),
      // The minutes left change at each reading: figures of one width, so that the line never jumps.
      if (ride.active) Text(rideHeadline(ride, metresLeft: leg?.metres), style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, fontSize: 24,
          fontFeatures: const [ui.FontFeature.tabularFigures()]))
      // Over: whether it went well is seen before it is read.
      else OutcomeLine(ended && _arrival == 'disputed' ? tr('Course terminée. L’assistance regarde ce qui s’est passé.') : rideHeadline(ride), !ended ? Outcome.bad : _arrival == 'disputed' ? Outcome.waiting : Outcome.good,
          style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, fontSize: 24)),
      // On board, the time left comes first; the sentence that says so stays under it.
      if (ride.state == 'boarded' && ride.etaSeconds != null) Text(rideStateLabel(ride.state), style: muted),
      if (ride.state == 'boarded' && leg != null && leg.total > 0 && leg.metres <= leg.total)
        Padding(padding: const EdgeInsets.only(top: 10, bottom: 4), child: LinearProgressIndicator(
          key: const ValueKey('ride-progress'), value: 1 - leg.metres / leg.total,
          color: RidePath.blue, backgroundColor: theme.colorScheme.surfaceContainerHigh,
          minHeight: 5, borderRadius: BorderRadius.circular(4),
        )),
      // Founder, 1 January 2027 (« avertir [...] au client de valider la fin de la course »): said before getting off.
      if (ride.state == 'boarded' && ride.driverPosition != null && metresBetween(ride.driverPosition!, ride.dropoff) <= arrivalMetres)
        Padding(padding: const EdgeInsets.only(top: 8), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 1, right: 8), child: Icon(Icons.where_to_vote_outlined, size: 20, color: theme.colorScheme.onSurface)),
          Expanded(child: Text(tr('En descendant, valide ton arrivée : la question s’affiche ici dès que ton chauffeur termine.'),
              style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
        ])),
      // Founder, 16 December 2026: paid, the money stays in sight, kept by Ouimoon; at the top, seen right after paying on
      // a small phone too. Its sum is the price: the line further down says it only with an offer.
      if (kept) HeldForRide(xaf: ride.toPayXaf, onOpen: _openWallet),
      // The code first: the passenger reads it out to the driver at the door.
      if (_waitsAtTheDoor(ride)) ...[
        // The line above already has room of its own: on the smallest phones, the plate stays above the tabs.
        if (!kept) const SizedBox(height: 12),
        Container(
          padding: low ? const EdgeInsets.fromLTRB(12, 1, 1, 1) : const EdgeInsets.fromLTRB(14, 6, 14, 6),
          decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
          child: Row(children: [
            Expanded(child: Text(tr('Ton code à donner au chauffeur'), style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
            SelectableText(ride.boardingCode!, style: theme.textTheme.headlineSmall?.copyWith(letterSpacing: low ? 2 : 4, fontWeight: FontWeight.w700,
                fontFeatures: const [ui.FontFeature.tabularFigures()])),
            if (low) ...[
              const SizedBox(width: 8),
              IconButton(tooltip: tr('Montrer mon QR code'), onPressed: showQr, icon: const Icon(Icons.qr_code_2), style: IconButton.styleFrom(
                  minimumSize: const Size(48, 48), foregroundColor: theme.colorScheme.onSurface, backgroundColor: theme.colorScheme.surface,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OuimoonRadius.medium)))),
            ],
          ]),
        ),
        // Founder, 12 December 2026: the driver scans it instead of typing the code.
        if (!low) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: showQr, icon: const Icon(Icons.qr_code_2), label: Text(tr('Montrer mon QR code'))),
        ],
        if (low) _chatButton(ride),
      ],
      if (card != null) ...[
        const SizedBox(height: 10),
        // As in the big ride apps: the car in its colour with the driver's initial, then the plate first (what the
        // passenger checks at the kerb), the model and colour, the first name.
        Row(children: [
          SizedBox(width: 116, height: 70, child: Stack(clipBehavior: Clip.none, children: [
            // Founder, 11 December 2026: the real car in 3D and in its colour (TAXI sign for a taxi) when Ouimoon has
            // its picture; otherwise, and while it loads, the drawing.
            Positioned(left: 0, right: 0, top: 0, bottom: 10, child: CarPicture(
              vehicle: card.vehicle, colour: card.color, taxi: card.taxi,
              fallback: DecoratedBox(
                decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
                child: Padding(padding: const EdgeInsets.fromLTRB(30, 10, 6, 4), child: CustomPaint(painter: CarSilhouette(
                    body: carPaint(card.color), window: const Color(0xFF1B2028)))),
              ),
            )),
            Positioned(left: -4, bottom: 0, child: Container(
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: theme.colorScheme.surface, width: 3)),
              child: CircleAvatar(radius: 18, backgroundColor: theme.colorScheme.onSurface, foregroundColor: theme.colorScheme.surface,
                  child: Text((card.firstName ?? '').trim().isEmpty ? '?' : card.firstName!.trim().characters.first.toUpperCase(),
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
            )),
          ])),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (card.plate != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(border: Border.all(color: theme.colorScheme.onSurface, width: 2),
                    borderRadius: BorderRadius.circular(6)),
                // In one line, whatever the width: a plate is compared at a glance.
                child: FittedBox(fit: BoxFit.scaleDown, child: Text(card.plate!, maxLines: 1, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800,
                    letterSpacing: 0.8, fontFeatures: const [ui.FontFeature.tabularFigures()]))),
              ),
            if (card.vehicle != null || card.color != null) ...[
              const SizedBox(height: 6),
              Text([card.vehicle, carColourName(card.color)?.toLowerCase()].whereType<String>().join(', '), textAlign: TextAlign.end,
                  style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
            ],
            if (card.firstName != null) Text(card.firstName!, textAlign: TextAlign.end, style: muted),
            // Founder, 11 December 2026: the condition of the car, only once Ouimoon validated it; discreet.
            if (card.vehicleCondition != null)
              Text(tr('État : {level}', {'level': vehicleConditionName(card.vehicleCondition!)}), textAlign: TextAlign.end, style: muted),
          ])),
        ]),
      ],
      // Paid: reaching the driver comes right under the car (founder, 31 December 2026: « pour lui donner sa position exacte »).
      if (reach && !low) _chatButton(ride),
      const SizedBox(height: 8),
      if (!kept || ride.discountXaf > 0) Wrap(spacing: 14, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text(ride.discountXaf > 0
            ? tr('{priceXaf} F · offre Ouimoon −{discountXaf} F · tu paies {toPayXaf} F',
                    {'priceXaf': ride.priceXaf, 'discountXaf': ride.discountXaf, 'toPayXaf': ride.toPayXaf})
            : ended && _arrival == 'none' ? tr('{priceXaf} F payés', {'priceXaf': ride.priceXaf}) : francs(ride.priceXaf),
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        // The seat is lost after that: beside the price, so that « Payer » stays in sight on a small phone.
        if (ride.state == 'awaiting_payment' && ride.holdExpiresAt != null)
          PayDeadline(until: ride.holdExpiresAt!, style: theme.textTheme.bodyMedium),
      ]),
      // Given back: where it went, in words (founder, 29 December 2026).
      if ((ride.refundXaf ?? 0) > 0) Padding(padding: const EdgeInsets.only(top: 6), child: OutcomeLine(
          tr('{refundXaf} F sont revenus dans ton crédit Ouimoon.', {'refundXaf': ride.refundXaf}), Outcome.good,
          style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
      // Founder, 16 December 2026: why paying before the car is there is safe. The refunds exist since the first version.
      // Right under the price: both stay in sight on a small phone, the client has three minutes.
      if (ride.state == 'awaiting_payment') ...[
        const SizedBox(height: 8),
        Text(tr('Ton argent est mis en sécurité chez Ouimoon. Ton chauffeur est payé seulement à la fin. Si la course ne se fait pas, tout revient dans ton crédit.'),
            style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 10),
        FilledButton(onPressed: _busy ? null : () => _pay(ride), child: Text(tr('Payer {toPayXaf} F', {'toPayXaf': ride.toPayXaf}))),
        const SizedBox(height: 4),
      ],
      if (ride.state == 'awaiting_payment') _noCash(theme),
      if (_meeting != null)
        ...meetingPointSection(context, ride, busy: _busy, onPropose: () => _proposeMeeting(ride),
            onAnswer: (accept) => _answerMeeting(ride, accept), onView: () => _viewMeeting(ride)),
      if (!reach && _chat != null && activeRideStates.contains(ride.state)) _chatButton(ride),
      if ({'confirmed', 'driver_arrived', 'boarded'}.contains(ride.state)) _noCash(theme),
      const SizedBox(height: 12),
      if (ride.active && ride.state != 'boarded')
        TextButton(onPressed: _busy ? null : () => _confirmCancel(ride), child: Text(tr('Annuler la course'))),
      if (asked) ...[
        FilledButton.icon(onPressed: _busy ? null : () => _askArrived(ride.reservationId, touched: true), icon: const Icon(Icons.where_to_vote_outlined),
            label: Text(tr('Dire si je suis bien arrivé'))),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: _restart, child: Text(tr('Nouvelle course'))),
      ] else if (!ride.active) FilledButton(onPressed: _restart, child: Text(tr('Nouvelle course'))),
      if (_after.ride(ride.reservationId) case final open?) Padding(padding: const EdgeInsets.only(top: 8), child: OutlinedButton.icon(
          onPressed: () => openAfterRide(context, widget.login, open), icon: const Icon(lostItemIcon), label: Text(tr('Objet oublié ?')))),
      // During the ride and on its end screen; not before it is paid, nor when it expired unpaid.
      if (_incidents.available && reportableRide(ride))
        TextButton.icon(onPressed: () => _report(ride), icon: const Icon(Icons.report_outlined),
            label: Text(tr('Signaler un problème'))),
    ];
  }
}
