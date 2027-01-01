import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:waka_mobile/core/platform/browser_location.dart' show BrowserFix;
import 'package:waka_mobile/core/platform/map_engine.dart' show mapLibreAvailableForTest;
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/home/presentation/home_shell.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/referral_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/rides/presentation/road_reports.dart' show metresBetween;
import 'package:waka_mobile/features/rides/application/maps_setting.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';

import 'driver_document_test.dart' as fixture;
import 'payments_test.dart' show PayFixture;
import 'voyages_page_test.dart' show iso, departure, settle;

const _ride = '11111111-2222-4333-8444-555555555555';
const _quote = '21111111-2222-4333-8444-555555555555';
const _search = '31111111-2222-4333-8444-555555555555';
/// Google's documented sample polyline: three points.
const _shape = '_p~iF~ps|U_ulLnnqC_mqNvxq`@';

/// A stand-in server answering like K31 and K35; the payments come from [PayFixture].
class RideFixture extends PayFixture implements RideGateway, DriverWayGateway {
  RideFixture(super.session);
  final rideCalls = <String>[];
  RidePoint? lastNear;
  String rideState = 'awaiting_payment';
  /// What the assistance gave back since.
  int? givenBack;
  String searchState = 'searching';
  bool outside = false, inProgress = false, offline = false;
  /// Founder, 11 December 2026: the server sends the validated condition of the car (null without one).
  bool sendsCondition = false;
  int? vehicleCondition;
  /// Founder, 15 December 2026: the seconds left as the server estimates them (null: unknown).
  int? etaSeconds;
  bool freshPosition = true;
  Duration fixOffset = Duration.zero;
  /// The trip is longer than a city ride allows (the server's DISTANCE_OUT_OF_RANGE).
  bool farAway = false;
  /// A search of this client still runs on the server (found again after a reload).
  bool searchRunning = false;
  /// What the question about the running search, the ride in progress or a place answers instead.
  PhotoProblem? currentSearchProblem, activeRideProblem, locateProblem;

  Map<String, Object?> rideJson() => {
    'reservationId': _ride, 'mode': 'shared', 'seats': 1, 'priceXaf': 370, 'driverXaf': 0, 'state': rideState,
    'holdExpiresAt': iso(departure), 'arrivedAt': null, 'viewerRole': 'client',
    'boardingCode': rideState == 'awaiting_payment' ? null : '048213', 'refundXaf': rideState == 'cancelled_by_client' ? 370 : givenBack,
    'pickup': {'latitude': 3.8667, 'longitude': 11.5167}, 'dropoff': {'latitude': 3.8935, 'longitude': 11.509},
    'driverPosition': freshPosition && {'confirmed', 'boarded'}.contains(rideState) ? {'latitude': 3.87, 'longitude': 11.52} : null,
    'driverPositionAt': freshPosition && {'confirmed', 'boarded'}.contains(rideState) ? iso(departure.add(fixOffset)) : null, 'route': _shape,
    'driver': {'confirmed', 'driver_arrived', 'boarded'}.contains(rideState)
        ? {'firstName': 'Paul', 'vehicle': 'Toyota Yaris', 'color': 'Grise', 'plate': 'LT 123 AB',
            if (sendsCondition) 'vehicleCondition': vehicleCondition} : null,
    'clientFirstName': null, 'discountXaf': 0, 'etaSeconds': etaSeconds,
  };

  @override
  Future<CityRideView?> activeRide(LoginSession s, String c) async {
    if (activeRideProblem case final problem?) throw problem;
    return inProgress ? CityRideView.parse(rideJson()) : null;
  }

  @override
  Future<RideSearchView?> currentSearch(LoginSession s, String c) async {
    rideCalls.add('current-search');
    if (currentSearchProblem case final problem?) throw problem;
    return searchRunning ? RideSearchView.parse(searchJson()) : null;
  }

  List<Map<String, Object?>> past = [];
  @override
  Future<List<PastRideView>> pastRides(LoginSession s, String c) async => PastRideView.parseList(past);

  Map<String, Object?> searchJson() => {
    'searchId': _search, 'state': searchState, 'expiresAt': iso(departure), 'proposalPending': searchState == 'searching',
    'ride': searchState == 'matched' ? rideJson() : null, 'idempotentReplay': false,
  };

  @override
  Future<List<PlaceSuggestion>> placeSuggestions(LoginSession s, String c, String query, String token, {RidePoint? near}) async {
    rideCalls.add('suggest:$query');
    lastNear = near;
    return PlaceSuggestion.parseList([
      {'placeId': 'ChIJposte0001', 'mainText': 'Poste centrale', 'secondaryText': 'Yaoundé, Cameroun'},
      {'placeId': 'ChIJbastos0001', 'mainText': 'Bastos', 'secondaryText': 'Yaoundé, Cameroun'},
    ]);
  }

  @override
  Future<RidePoint> placeLocation(LoginSession s, String c, String placeId, String token) async {
    rideCalls.add('locate:$placeId');
    if (locateProblem case final problem?) throw problem;
    return parsePlaceLocation(placeId == 'ChIJposte0001'
        ? {'placeId': placeId, 'latitude': 3.8667, 'longitude': 11.5167}
        : {'placeId': placeId, 'latitude': 3.8935, 'longitude': 11.509}, placeId);
  }

  @override
  Future<RideQuoteView> quoteRide(LoginSession s, String c, String key, String mode, int people, RidePoint o, RidePoint d) async {
    rideCalls.add('quote:$mode:$people:${o.toJson()}:${d.toJson()}');
    if (outside) throw const PhotoProblem(PhotoFailure.outsideServiceArea);
    if (farAway) throw const PhotoProblem(PhotoFailure.distanceOutOfRange);
    if (offline) throw const PhotoProblem(PhotoFailure.uncertain);
    if (paused.contains(mode)) throw const PhotoProblem(PhotoFailure.servicePaused);
    // A new price, a new quote, like the server.
    quotes++;
    return RideQuoteView.parse({'quoteId': '${_quote.substring(0, 24)}${(555555555555 + quotes)}', 'mode': mode, 'passengerCount': people, 'distanceMetres': 3677,
      'fareVersion': belowYango ? 'launch-v3' : 'launch-v1', 'bandCode': 'B05', 'placePriceXaf': belowYango ? 280 : 370,
      'totalXaf': belowYango ? (mode == 'vip' ? 650 : 280 * people) : (mode == 'vip' ? 4625 : 370 * people), 'currency': 'XAF',
      'createdAt': iso(departure), 'expiresAt': iso(DateTime.now().add(const Duration(minutes: 5))), 'idempotentReplay': false, 'route': _shape});
  }

  @override
  Future<RideSearchView> startRideSearch(LoginSession s, String c, String key, String quoteId) async {
    rideCalls.add('search:$quoteId');
    // Like the server: a second search on the same quote gives back the first one, over or not.
    if (!searchedQuotes.add(quoteId)) return RideSearchView.parse({...searchJson(), 'state': 'expired', 'proposalPending': false});
    return RideSearchView.parse(searchJson());
  }
  int quotes = 0;
  /// Founder, 21 December 2026: the modes he put on hold from the administration.
  final paused = <String>{};
  /// The grid of 15 December 2026 (launch-v3, 3.7 km): 280 F a place, 650 F the whole car.
  bool belowYango = false;
  final searchedQuotes = <String>{};

  @override
  Future<RideSearchView> rideSearch(LoginSession s, String c, String id) async => RideSearchView.parse(searchJson());
  @override
  Future<RideSearchView> cancelRideSearch(LoginSession s, String c, String id) async {
    rideCalls.add('cancel-search:$id');
    searchState = 'cancelled';
    return RideSearchView.parse(searchJson());
  }
  @override
  Future<CityRideView> cityRide(LoginSession s, String c, String id) async => CityRideView.parse(rideJson());
  /// The road of the driver on his way (null: none), and whether the server refuses to answer.
  List<RidePoint>? way = const [RidePoint(3.87, 11.52), RidePoint(3.868, 11.518)];
  /// A road of [metres] from the car to where it goes, one bend on the way: the minutes are counted on it.
  static List<RidePoint> roadOf(double metres, {bool aboard = false}) {
    const car = RidePoint(3.87, 11.52), pickup = RidePoint(3.8667, 11.5167), dropoff = RidePoint(3.8935, 11.509);
    final goal = aboard ? dropoff : pickup, straight = metresBetween(car, goal);
    final aside = math.sqrt(metres * metres - straight * straight) / 2 / straight;
    final up = goal.latitude - car.latitude, right = goal.longitude - car.longitude;
    return [car, RidePoint(car.latitude + up / 2 + right * aside, car.longitude + right / 2 - up * aside), goal];
  }
  bool wayFails = false;
  @override
  Future<List<RidePoint>?> driverWay(LoginSession s, String c, String id) async {
    rideCalls.add('way:$id');
    if (wayFails) throw const PhotoProblem(PhotoFailure.unavailable);
    return way;
  }
  @override
  Future<CityRideView> cancelCityRide(LoginSession s, String c, String id) async {
    rideState = 'cancelled_by_client';
    return CityRideView.parse(rideJson());
  }
}

/// The car colour the page last gave the map.
String? _carColour;
(bool, RidePoint?, double?)? _guidance;
/// What the map tells the page about its centre while the pin is shown (the client moving the map).
void Function(RidePoint)? _centre;

Widget _fakeMap(BuildContext context, RidePoint? origin, RidePoint? destination, void Function(RidePoint) onTap,
        {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow = false, double? heading,
        String? carColour, List<RidePoint>? prospects, void Function(RidePoint)? onCentre}) {
  _carColour = carColour;
  _guidance = (follow, destination, heading);
  _centre = onCentre;
  return GestureDetector(
      key: const Key('carte'),
      onTap: () => onTap(const RidePoint(3.86, 11.52)),
      child: ColoredBox(color: Colors.green,
          child: Text('carte ${origin != null ? 'D' : '-'}${destination != null ? 'A' : '-'}${driver != null ? 'C' : ''}'
              '${paths == null ? '' : ' ${paths.map((p) => '${p.name}:${p.points.length}').join(',')}'}')),
    );
}

/// The administration's choice, changed during a test (founder, 20 December 2026: « Bouton dans l'admin »).
class _Maps implements MapsGateway {
  _Maps(this.choice);
  MapChoice choice;
  @override
  Future<({MapChoice passengers, MapChoice drivers})> maps() async => (passengers: choice, drivers: choice);
}

class _NothingKept extends KeptMapChoice {
  @override
  Future<MapChoice?> read() async => null;
  @override
  Future<void> write(MapChoice choice) async {}
}

/// Google's map until [switchTo] is called; the global setting is given back after the test.
Future<void> Function(WidgetTester) _googleThen(MapChoice next) {
  final before = mapsSetting;
  addTearDown(() => mapsSetting = before);
  final maps = _Maps(MapChoice.google);
  mapsSetting = MapsSetting(maps, kept: _NothingKept());
  return (tester) async {
    maps.choice = next;
    await tester.runAsync(() => mapsSetting.refresh(force: true));
    await tester.pump();
  };
}

/// The map of these tests, for the other files that open the page.
RideMapBuilder get fakeRideMap => _fakeMap;

/// K109: the sponsor's code is asked for, as for somebody whose first ride it is.
mixin _SponsorAsked implements SponsorInvitationGateway {
  final sponsorAnswers = <String>[];
  @override
  Future<SponsorInvitation> sponsorInvitation(LoginSession s, String client) async => const SponsorInvitation(open: true, ask: true);
  @override
  Future<void> answerSponsorInvitation(LoginSession s, String client, String answer) async => sponsorAnswers.add(answer);
}

class _NewClient extends RideFixture with _SponsorAsked {
  _NewClient(super.session);
}

/// [size]: the screen in logical pixels. [inShell]: inside the home with its floating tabs, which stay shown (the
/// worst case for what the page draws at the bottom). [settleAfter]: false while a bar keeps running (a search).
Future<(LoginFlow, RideFixture)> _open(WidgetTester tester, {void Function(RideFixture)? before,
    RidePoint? gps = const RidePoint(3.8667, 11.5167), Duration? pollEvery, Size size = const Size(900, 2600),
    bool inShell = false, bool settleAfter = true, ThemeData? theme, bool newClient = false}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (login, gateway) = (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final RideFixture gateway = newClient ? _NewClient(session) : RideFixture(session);
    before?.call(gateway);
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
  final page = CityRidePage(login: login, mapBuilder: _fakeMap, pollEvery: pollEvery,
      readPosition: () async => gps, typingDelay: Duration.zero);
  await tester.pumpWidget(MaterialApp(theme: theme, home: inShell ? HomeShell(login: login, course: page, voyages: const Text('voyages')) : page));
  if (settleAfter) {
    await settle(tester);
  } else {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    await tester.pump();
  }
  return (login, gateway);
}

/// [text] is shown whole: on one screen, above the floating tabs when they are there, inside the panel or list that
/// holds it (nothing scrolled away), with no line cut.
void _fullyVisible(WidgetTester tester, String text) {
  final found = find.text(text);
  expect(found, findsOneWidget, reason: text);
  final box = tester.getRect(found);
  final screen = Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;
  expect(screen.intersect(box), box, reason: 'on the screen: $text');
  final tabs = find.byType(FloatingTabs);
  if (tabs.evaluate().isNotEmpty) {
    expect(box.bottom, lessThanOrEqualTo(tester.getRect(tabs).top), reason: 'above the floating tabs: $text');
  }
  for (final scroll in tester.widgetList(find.ancestor(of: found, matching: find.byType(Scrollable)))) {
    final viewport = tester.getRect(find.byWidget(scroll));
    expect(viewport.intersect(box), box, reason: 'not scrolled out of its panel: $text');
  }
  expect(tester.renderObject<RenderParagraph>(found).didExceedMaxLines, isFalse, reason: 'no line cut: $text');
  expect(tester.takeException(), isNull, reason: 'no overflow');
}

Future<void> _type(WidgetTester tester, String key, String text) async {
  await tester.enterText(find.byKey(ValueKey(key)), text);
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await settle(tester);
}

String _field(WidgetTester tester, String key) => tester.widget<TextField>(find.byKey(ValueKey(key))).controller!.text;

/// The destination by the pin, as on Uber: « Choisir sur la carte », the map under the pin, « Confirmer ».
Future<void> _pinDestination(WidgetTester tester, [RidePoint point = const RidePoint(3.86, 11.52)]) async {
  await tester.tap(find.text('Où vas-tu\u00a0?'));
  await settle(tester);
  await tester.tap(find.text('Choisir sur la carte'));
  await settle(tester);
  _centre!(point);
  await tester.tap(find.text('Confirmer la destination'));
  await settle(tester);
}

void main() {
  test('lecture stricte : une course mal formée ou un lieu inconnu est refusé', () {
    expect(() => PlaceSuggestion.parseList([{'placeId': '../x', 'mainText': 'A', 'secondaryText': ''}]), throwsA(isA<PhotoProblem>()));
    expect(() => parsePlaceLocation({'placeId': 'ChIJother0001', 'latitude': 3.8, 'longitude': 11.5}, 'ChIJposte0001'),
        throwsA(isA<PhotoProblem>()));
    expect(RideQuoteView.parse({'quoteId': _quote, 'mode': 'shared', 'passengerCount': 1, 'distanceMetres': 10, 'fareVersion': 'v',
      'bandCode': 'B01', 'placePriceXaf': 1, 'totalXaf': 1, 'currency': 'XAF', 'createdAt': '2026-10-30T10:00:00Z',
      'expiresAt': '2026-10-30T10:05:00Z', 'idempotentReplay': false, 'route': 'not a shape'}).route, isNull,
        reason: 'an unreadable shape is dropped, the price stays');
    expect(() => RideSearchView.parse({'searchId': _search, 'state': 'matched', 'expiresAt': '2026-10-30T10:00:00Z',
      'proposalPending': false, 'ride': null, 'idempotentReplay': false}), throwsA(isA<PhotoProblem>()));
    expect(const RidePoint(3.86666666, 11.5).toJson(), {'latitude': 3.866667, 'longitude': 11.5});
  });

  test('temps restant : des secondes entières, de 0 à une journée, au client seulement ; inconnu sans la clé ou null', () {
    final ride = RideFixture(fixture.grant()).rideJson();
    expect(CityRideView.parse(ride).etaSeconds, isNull);
    expect(CityRideView.parse({...ride}..remove('etaSeconds')).etaSeconds, isNull, reason: 'a server from before this field');
    for (final seconds in [0, 45, 240, 86400]) {
      expect(CityRideView.parse({...ride, 'etaSeconds': seconds}).etaSeconds, seconds);
    }
    for (final wrong in <Object>[-1, 86401, 240.5, '240', true, const [240]]) {
      expect(() => CityRideView.parse({...ride, 'etaSeconds': wrong}), throwsA(isA<PhotoProblem>()), reason: '$wrong');
    }
    final driver = {...ride, 'viewerRole': 'driver', 'priceXaf': 0, 'driverXaf': 333, 'boardingCode': null, 'driver': null,
      'driverPosition': null, 'driverPositionAt': null};
    expect(CityRideView.parse(driver).etaSeconds, isNull);
    expect(() => CityRideView.parse({...driver, 'etaSeconds': 240}), throwsA(isA<PhotoProblem>()),
        reason: 'the driver never receives it');
  });

  test('première ligne du passager : les minutes arrondies au-dessus, moins d’une minute en toutes lettres, sinon rien de changé', () {
    String line(String state, int? seconds) =>
        rideHeadline(CityRideView.parse({...(RideFixture(fixture.grant())..rideState = state).rideJson(), 'etaSeconds': seconds}));
    expect(line('confirmed', 240), 'Ton chauffeur arrive dans 4\u00a0min');
    expect(line('confirmed', 241), 'Ton chauffeur arrive dans 5\u00a0min');
    expect(line('confirmed', 60), 'Ton chauffeur arrive dans 1\u00a0min');
    expect(line('confirmed', 45), 'Ton chauffeur arrive dans moins d’une minute');
    expect(line('confirmed', 0), 'Ton chauffeur arrive dans moins d’une minute');
    expect(line('boarded', 600), 'Arrivée dans 10 min');
    expect(line('boarded', 59), 'Arrivée dans moins d’une minute');
    expect(line('driver_arrived', 0), 'Ton chauffeur est là');
    expect(line('awaiting_payment', 300), 'Chauffeur trouvé\u00a0: paie pour confirmer', reason: 'first he pays');
    for (final state in ['awaiting_payment', 'confirmed', 'driver_arrived', 'boarded', 'finished']) {
      expect(line(state, null), rideStateLabel(state), reason: 'unknown: the usual sentence');
    }
  });

  test('couleurs des tracés : bleu jusqu’au client, noir ensuite ; le passager vire au noir une fois à bord', () {
    const black = Color(0xFF000000);
    const plan = [RidePoint(3.86, 11.52), RidePoint(3.866, 11.516), RidePoint(3.88, 11.512), RidePoint(3.89, 11.509)];
    final split = RidePath.tour(plan, const RidePoint(3.8661, 11.5161), black);
    expect([for (final p in split) p.name], ['approche', 'combine']);
    expect(split.first.color, RidePath.blue);
    expect(split.first.points, plan.sublist(0, 2), reason: 'blue ends at the pickup');
    expect(split.last.points, plan.sublist(1), reason: 'black starts there, with no gap');
    expect(split.last.color, black);
    expect([for (final p in RidePath.tour(plan, null, black)) p.color], [black], reason: 'clients on board: all black');
    expect(RidePath.normal(plan, black).color, black);
    expect(RidePath.client(plan).color, RidePath.orange, reason: 'a client waiting for an answer is a possible client');
    expect(RidePath.trip(plan, aboard: false, black: black).color, RidePath.blue);
    expect(RidePath.trip(plan, aboard: true, black: black).color, black);
  });

  test('carte à plat, comme Uber : sur un lieu la rue de près, sinon la ville, jamais inclinée', () {
    final close = placeCamera(const RidePoint(3.8667, 11.5167));
    expect(close.target.latitude, 3.8667);
    expect(close.target.longitude, 11.5167);
    expect(close.zoom, 17, reason: 'the streets around the place');
    expect(close.tilt, 0, reason: 'seen from above, as on Uber');
    expect(close.bearing, 0, reason: 'north up');
    expect(cityCamera.zoom, 15);
    expect(cityCamera.tilt, 0);
  });

  test('carte en noir et blanc, sans vert (demande du fondateur du 5 décembre)', () {
    for (final style in [lightMapStyle, darkMapStyle]) {
      final colours = RegExp(r'#([0-9a-fA-F]{6})').allMatches(style).map((m) => int.parse(m.group(1)!, radix: 16)).toList();
      expect(colours, isNotEmpty);
      for (final c in colours) {
        final r = c >> 16 & 0xFF, g = c >> 8 & 0xFF, b = c & 0xFF;
        expect(g - (r > b ? r : b), lessThanOrEqualTo(8), reason: '#${c.toRadixString(16)} must be a grey, never a green');
      }
      expect(style, contains('"saturation":-100'), reason: 'the icons of places in grey too');
    }
  });

  test('la voiture du chauffeur : sa couleur écrite, et la direction où elle roule', () {
    expect(carPaint('Grise'), carPaint('gris'));
    expect(carPaint('Blanche'), const Color(0xFFF4F4F2));
    expect(carPaint('bleu nuit'), carPaint('bleue'));
    expect(carPaint('Toyota rouge'), const Color(0xFFC62828), reason: 'the first colour word counts');
    expect(carPaint('turquoise'), const Color(0xFF9AA0A6), reason: 'an unknown word gives a neutral grey');
    expect(carPaint(null), const Color(0xFF9AA0A6));
    expect(bearingBetween(const RidePoint(3.86, 11.50), const RidePoint(3.87, 11.50)), closeTo(0, 0.01), reason: 'north');
    expect(bearingBetween(const RidePoint(3.86, 11.50), const RidePoint(3.86, 11.51)), closeTo(90, 0.1), reason: 'east');
    expect(bearingBetween(const RidePoint(3.87, 11.50), const RidePoint(3.86, 11.50)), closeTo(180, 0.01), reason: 'south');
    expect(bearingBetween(const RidePoint(3.86, 11.51), const RidePoint(3.86, 11.50)), closeTo(270, 0.1), reason: 'west');
  });

  testWidgets('Ouimoon suit la voiture jusqu’au départ puis à destination et revient au plan sans GPS', (tester) async {
    final old = mapLibreAvailableForTest;
    addTearDown(() => mapLibreAvailableForTest = old);
    mapLibreAvailableForTest = true;
    await _googleThen(MapChoice.ouimoon)(tester);
    final (_, server) = await _open(tester, pollEvery: const Duration(seconds: 2), size: const Size(360, 640),
        before: (g) { g.inProgress = true; g.rideState = 'confirmed'; });
    await tester.pumpAndSettle();
    expect(_guidance?.$1, isTrue);
    expect(_guidance?.$2, const RidePoint(3.8667, 11.5167));
    expect(_guidance?.$3, isNotNull);
    expect(find.byKey(const Key('urgence')), findsOneWidget);
    expect(find.text('Montrer mon QR code'), findsOneWidget);
    await tester.tap(find.byTooltip('Voir le trajet sur la carte'));
    await tester.pump();
    expect(_guidance?.$1, isFalse);
    await tester.tap(find.byTooltip('Suivre la voiture'));
    await tester.pump();
    expect(_guidance?.$1, isTrue);
    server.rideState = 'boarded';
    server.etaSeconds = 600;
    server.way = RideFixture.roadOf(4100, aboard: true);
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(_guidance?.$2, const RidePoint(3.8935, 11.509));
    expect(_guidance?.$1, isTrue);
    expect(find.byKey(const Key('ride-progress')), findsOneWidget);
    expect(find.text('Arrivée dans 10 min'), findsOneWidget);
    server.freshPosition = false;
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(_guidance?.$1, isFalse);
    expect(find.byTooltip('Suivre la voiture'), findsNothing);
    expect(find.byKey(const Key('ride-progress')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the driver who comes: a yellow line to the client, asked once, gone when he is there', (tester) async {
    final (_, gateway) = await _open(tester, before: (g) { g.inProgress = true; g.rideState = 'awaiting_payment'; }, pollEvery: const Duration(seconds: 3));
    expect(gateway.rideCalls.where((c) => c.startsWith('way')), isEmpty, reason: 'not paid yet');
    gateway.rideState = 'confirmed';
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    // The road of the server, then the meeting point itself.
    expect(find.textContaining('client:3,vient:3'), findsOneWidget);
    for (var i = 0; i < 5; i++) { await tester.pump(const Duration(seconds: 3)); }
    expect(gateway.rideCalls.where((c) => c.startsWith('way')), hasLength(1), reason: 'the car follows it');
    gateway.rideState = 'driver_arrived';
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.textContaining('vient'), findsNothing);
    expect(find.textContaining('client:3'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('à bord, la ligne part de la voiture et suit sa vraie route jusqu’à la destination (fondateur, 19 décembre 2026)', (tester) async {
    final (_, gateway) = await _open(tester, before: (g) { g.inProgress = true; g.rideState = 'boarded'; }, pollEvery: const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(gateway.rideCalls.where((c) => c.startsWith('way')), hasLength(1), reason: 'the car\'s road to the destination');
    // The car, where it stands on the road, the rest of the road, then the destination: what is behind is gone.
    expect(find.textContaining('client:4'), findsOneWidget);
    expect(find.textContaining('vient'), findsNothing, reason: 'no yellow line once on board');
    for (var i = 0; i < 5; i++) { await tester.pump(const Duration(seconds: 3)); }
    expect(gateway.rideCalls.where((c) => c.startsWith('way')), hasLength(1), reason: 'the car follows it');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('à bord, un changement de tournée au même emplacement est visible dès le relevé suivant', (tester) async {
    final (_, server) = await _open(tester, before: (g) { g.inProgress = true; g.rideState = 'boarded'; },
        pollEvery: const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.textContaining('client:4'), findsOneWidget);
    server.way = const [RidePoint(3.87, 11.52), RidePoint(3.871, 11.521), RidePoint(3.883, 11.524), RidePoint(3.8935, 11.509)];
    server.fixOffset = const Duration(seconds: 3);
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(server.rideCalls.where((c) => c.startsWith('way')), hasLength(2));
    expect(find.textContaining('client:5'), findsOneWidget, reason: 'la ligne inclut le détour et s’arrête à la dépose');
    expect(find.textContaining('vient'), findsNothing, reason: 'aucune prise en charge annoncée à bord');
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(server.rideCalls.where((c) => c.startsWith('way')), hasLength(2), reason: 'même relevé');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('à bord sans la route du serveur : ce qui reste du trajet, depuis la voiture', (tester) async {
    final (_, gateway) = await _open(tester, before: (g) { g.inProgress = true; g.rideState = 'boarded'; g.wayFails = true; });
    await tester.pumpAndSettle();
    expect(gateway.rideCalls.where((c) => c.startsWith('way')), hasLength(1));
    expect(find.textContaining('client:'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('without the yellow line the ride is shown all the same', (tester) async {
    final (_, gateway) = await _open(tester, before: (g) { g.inProgress = true; g.rideState = 'confirmed'; g.wayFails = true; g.etaSeconds = 180; });
    expect(gateway.rideCalls.where((c) => c.startsWith('way')), hasLength(1));
    expect(find.textContaining('vient'), findsNothing);
    expect(find.textContaining('3\u00a0min'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('première course : « Commander » demande d’abord le code du parrain, puis cherche un chauffeur', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final (_, server) = await _open(tester, newClient: true, pollEvery: const Duration(seconds: 1));
    await tester.tap(find.text('Où vas-tu\u00a0?'));
    await settle(tester);
    await _type(tester, 'champ-arrivee', 'Bast');
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    expect(find.text('Tu as un code de parrainage\u00a0?'), findsNothing, reason: 'looking at the prices asks nothing');
    server.searchState = 'searching';
    await tester.tap(find.text('Commander · 370\u00a0F'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Tu as un code de parrainage\u00a0?'), findsOneWidget);
    expect(server.rideCalls.where((c) => c.startsWith('search')), isEmpty);
    await tester.tap(find.text('Plus tard'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('Recherche d’un chauffeur…'), findsOneWidget);
    expect((server as _NewClient).sponsorAnswers, ['LATER']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('accueil sans carte, comme Uber ; la recherche s’ouvre ; une destination donne Partagé et VIP ; commander et payer', (tester) async {
    final (_, server) = await _open(tester, pollEvery: const Duration(seconds: 1));
    expect(find.byKey(const Key('carte')), findsNothing, reason: 'at rest the home has no map');
    expect(find.text('Position actuelle'), findsOneWidget);
    expect(find.text('Où vas-tu\u00a0?'), findsOneWidget);
    expect(find.text('Pour toi'), findsOneWidget);
    await tester.tap(find.text('Où vas-tu\u00a0?'));
    await settle(tester);
    expect(find.text('Ton trajet'), findsOneWidget);
    expect(_field(tester, 'champ-depart'), 'Ma position', reason: 'the pickup is the phone position');
    expect(find.text('carte D-'), findsOneWidget, reason: 'the map under the search, which can be lowered');
    expect(find.byType(DraggableScrollableSheet), findsOneWidget);
    await _type(tester, 'champ-arrivee', 'Bast');
    // Founder, 11 December 2026: every city of Cameroon; the places near the pickup come first.
    expect([server.lastNear?.latitude, server.lastNear?.longitude], [3.8667, 11.5167], reason: 'the search is told where the phone is');
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    expect(find.text('370\u00a0F'), findsOneWidget);
    expect(find.text('4 625\u00a0F'), findsOneWidget, reason: 'both prices at once');
    expect(find.text('Commander · 370\u00a0F'), findsOneWidget);
    expect(find.textContaining('3,7 km'), findsOneWidget);
    expect(find.text('carte DA client:3'), findsOneWidget, reason: 'the trip by road');
    expect(server.rideCalls.where((c) => c.startsWith('quote:')),
        ['quote:shared:1:{latitude: 3.8667, longitude: 11.5167}:{latitude: 3.8935, longitude: 11.509}',
          'quote:vip:1:{latitude: 3.8667, longitude: 11.5167}:{latitude: 3.8935, longitude: 11.509}']);

    await tester.tap(find.text('VIP'));
    await settle(tester);
    expect(find.text('Commander · 4 625\u00a0F'), findsOneWidget);
    await tester.tap(find.text('Partagé'));
    await tester.tap(find.byKey(const ValueKey('personnes-2')));
    await settle(tester);
    expect(find.text('Commander · 740\u00a0F'), findsOneWidget, reason: 'two places, priced again by the server');

    server.searchState = 'searching';
    await tester.tap(find.text('Commander · 740\u00a0F'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Recherche d’un chauffeur…'), findsOneWidget);
    expect(find.text('Départ'), findsOneWidget);
    expect(find.text('Ma position'), findsOneWidget);
    expect(find.text('Destination'), findsOneWidget);
    expect(find.text('Bastos'), findsOneWidget);
    expect(find.text('Partagé · 740\u00a0F'), findsOneWidget);
    expect(find.text('Annuler'), findsOneWidget);
    expect(find.text('carte DA client:3'), findsOneWidget);
    server.searchState = 'matched';
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('Chauffeur trouvé\u00a0: paie pour confirmer'), findsOneWidget);
    expect(find.text('048213'), findsNothing, reason: 'no code before payment');
    expect(find.text('LT 123 AB'), findsNothing, reason: 'no driver card before payment');
    // Founder, 16 December 2026 (his tester: « est-ce que le chauffeur peut ne plus venir ? »): said just above the button.
    final promise = find.text('Ton argent est mis en sécurité chez Ouimoon. Ton chauffeur est payé seulement à la fin. Si la course ne se fait pas, tout revient dans ton crédit.');
    expect(promise, findsOneWidget);
    expect(tester.getBottomLeft(promise).dy, lessThanOrEqualTo(tester.getTopLeft(find.widgetWithText(FilledButton, 'Payer 370\u00a0F')).dy));
    await tester.tap(find.text('Payer 370\u00a0F'));
    await settle(tester);
    expect(find.text('Payer la course'), findsOneWidget);
    expect(find.text('Montant\u00a0: 370\u00a0F'), findsOneWidget, reason: 'the amount is the server ride price');
  });

  testWidgets('aCaughtLineNeverChangesMap : le tracé d’un prix demandé pour Google disparaît quand la carte passe sur Ouimoon (relecture du 20 décembre 2026)', (tester) async {
    final switchTo = _googleThen(MapChoice.ouimoon);
    await tester.runAsync(mapsSetting.refresh);
    await _open(tester);
    await tester.tap(find.text('Où vas-tu\u00a0?'));
    await settle(tester);
    await _type(tester, 'champ-arrivee', 'Bast');
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    expect(find.text('carte DA client:3'), findsOneWidget, reason: 'drawn for Google, shown on Google');
    await switchTo(tester);
    expect(find.text('carte DA'), findsOneWidget, reason: 'a line drawn for Google never stays on our map');
  });

  testWidgets('VIP en pause (fondateur, 21 décembre 2026) : la place partagée garde son prix et son bouton, le VIP le dit', (tester) async {
    final (_, server) = await _open(tester, before: (s) => s.paused.add('vip'));
    await _pinDestination(tester);
    expect(find.text('Commander · 370\u00a0F'), findsOneWidget);
    expect(find.textContaining('en pause pour le moment'), findsOneWidget);
    // Touched all the same: the shared seat stays the choice, nothing is ordered at a price that does not exist.
    await tester.tap(find.text('VIP'));
    await settle(tester);
    expect(find.textContaining('Commander · 4625'), findsNothing);
    expect(find.text('Commander · 370\u00a0F'), findsOneWidget, reason: 'the shared seat is still the one ordered');
    expect(find.byKey(const ValueKey('personnes-4')), findsNothing);
    expect(server.rideCalls.where((c) => c.startsWith('search:')), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('« Partagé » touché à l’accueil après un groupe de 4 en VIP : trois personnes, et c’est le partagé', (tester) async {
    await _open(tester);
    Future<void> tap(Finder what) async { await tester.ensureVisible(what); await settle(tester); await tester.tap(what); await settle(tester); }
    await tap(find.text('VIP'));
    await tap(find.text('Pour moi'));
    await tap(find.text('4 personnes'));
    await tap(find.byTooltip('Retour'));
    await tap(find.text('Partagé'));
    expect(find.text('3 personnes'), findsOneWidget);
    await tap(find.text('Choisir sur la carte'));
    _centre!(const RidePoint(3.86, 11.52));
    await tap(find.text('Confirmer la destination'));
    expect(find.text('3 places'), findsOneWidget);
    expect(find.text('Commander · 1\u202f110\u00a0F'), findsOneWidget);
    expect(find.byKey(const ValueKey('personnes-4')), findsNothing);
  });

  testWidgets('courses en pause : l’écran le dit, aucun prix, aucun bouton pour commander', (tester) async {
    final (_, _) = await _open(tester, before: (s) => s.paused.addAll(['shared', 'vip']));
    await _pinDestination(tester);
    expect(find.text('Les courses en ville sont en pause pour le moment. Réessaie plus tard.'), findsOneWidget);
    expect(find.textContaining('Commander · '), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('la destination revient sur l’accueil ; le départ se change dans la recherche', (tester) async {
    final (_, server) = await _open(tester);
    await tester.tap(find.text('Où vas-tu\u00a0?'));
    await settle(tester);
    await _type(tester, 'champ-arrivee', 'Bast');
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    await tester.tap(find.byTooltip('Retour'));
    await settle(tester);
    expect(find.byKey(const Key('carte')), findsNothing, reason: 'back on the home');
    expect(find.text('Bastos'), findsOneWidget, reason: 'the recent place on the home, one touch away');
    expect(find.text('Yaoundé, Cameroun'), findsOneWidget, reason: 'with its second line');
    await tester.tap(find.text('Où vas-tu\u00a0?'));
    await settle(tester);
    expect(find.byTooltip('Enregistrer ce lieu'), findsOneWidget, reason: 'the recent place, with its star');
    await tester.tap(find.byKey(const ValueKey('champ-depart')));
    await settle(tester);
    expect(find.widgetWithText(ListTile, 'Ma position'), findsOneWidget);
    await _type(tester, 'champ-depart', 'Poste');
    await tester.tap(find.widgetWithText(ListTile, 'Poste centrale'));
    await settle(tester);
    expect(_field(tester, 'champ-depart'), 'Poste centrale');
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    expect(find.text('Commander · 370\u00a0F'), findsOneWidget, reason: 'one touch on a recent place gives the prices');
    expect(server.rideCalls.last, startsWith('quote:vip:1:{latitude: 3.8667, longitude: 11.5167}'));
  });

  testWidgets('Maison : son adresse se choisit une fois, un toucher donne ensuite les prix, elle se retire', (tester) async {
    await _open(tester);
    await tester.tap(find.text('Où vas-tu\u00a0?'));
    await settle(tester);
    expect(find.text('Ajouter Maison'), findsOneWidget);
    expect(find.text('Ajouter Travail'), findsOneWidget);
    await tester.tap(find.text('Ajouter Maison'));
    await settle(tester);
    expect(find.text('Adresse de ta maison'), findsOneWidget);
    await _type(tester, 'champ-arrivee', 'Bast');
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    expect(find.text('Ton trajet'), findsOneWidget, reason: 'back to the search; choosing Maison asked no price');
    expect(find.textContaining('Commander'), findsNothing);
    expect(find.text('Ajouter Maison'), findsNothing);
    expect(find.bySemanticsLabel('Maison\u00a0: Bastos'), findsOneWidget, reason: 'read aloud with its address');
    await tester.tap(find.text('Maison'));
    await settle(tester);
    expect(find.textContaining('Commander'), findsOneWidget, reason: 'one touch on Maison gives the prices');
    await tester.tap(find.byTooltip('Retour'));
    await settle(tester);
    expect(find.text('Maison'), findsOneWidget, reason: 'Maison on the home');
    await tester.tap(find.text('Où vas-tu\u00a0?'));
    await settle(tester);
    await tester.tap(find.byTooltip('Modifier Maison'));
    await settle(tester);
    await tester.tap(find.text('Retirer Maison'));
    await settle(tester);
    expect(find.text('Ajouter Maison'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('choisir sur la carte : la carte glisse sous le repère, puis on confirme', (tester) async {
    final (_, server) = await _open(tester);
    await tester.tap(find.text('Où vas-tu\u00a0?'));
    await settle(tester);
    await tester.tap(find.text('Choisir sur la carte'));
    await settle(tester);
    expect(find.text('Indique ta destination'), findsOneWidget);
    expect(find.text('Fais glisser la carte pour déplacer le repère'), findsOneWidget);
    expect(find.bySemanticsLabel('Repère au centre de la carte'), findsOneWidget);
    expect(find.text('carte D-'), findsOneWidget);
    _centre!(const RidePoint(3.8935, 11.509));
    await tester.tap(find.text('Confirmer la destination'));
    await settle(tester);
    expect(find.text('Commander · 370\u00a0F'), findsOneWidget);
    expect(server.rideCalls.last, endsWith('{latitude: 3.8935, longitude: 11.509}'));
    await tester.tap(find.byTooltip('Retour'));
    await settle(tester);
    expect(find.byKey(const Key('carte')), findsNothing, reason: 'back on the home');
  });

  testWidgets('sans GPS, le départ est demandé après la destination ; hors zone, le message du serveur est expliqué', (tester) async {
    final (_, server) = await _open(tester, gps: null);
    expect(find.text('Choisis ton départ'), findsOneWidget);
    await tester.tap(find.text('Où vas-tu\u00a0?'));
    await settle(tester);
    await _type(tester, 'champ-arrivee', 'Bast');
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    expect(find.widgetWithText(ListTile, 'Ma position'), findsOneWidget, reason: 'no pickup yet: asked next');
    server.outside = true;
    await _type(tester, 'champ-depart', 'Poste');
    await tester.tap(find.widgetWithText(ListTile, 'Poste centrale'));
    await settle(tester);
    expect(find.textContaining('partout au Cameroun et dans le Nord de la France'), findsOneWidget);
  });

  // Founder, 18 December 2026, on his iPhone: « je n'arrive même pas à activer ma loc ». Allowed but still no point:
  // another message than before, with the button to try again, and something visible while the phone looks.
  testWidgets('position autorisée mais introuvable : un autre message, pas le même qu’avant', (tester) async {
    await _open(tester, gps: null);
    await tester.tap(find.text('Où vas-tu\u00a0?'));
    await settle(tester);
    await _type(tester, 'champ-arrivee', 'Bast');
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Ma position'));
    await settle(tester);
    expect(find.textContaining('Position introuvable'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Autoriser ma position'));
    await settle(tester);
    expect(find.textContaining('ne donne pas encore ta position'), findsOneWidget);
    expect(find.textContaining('Position introuvable'), findsNothing);
    expect(find.widgetWithText(TextButton, 'Autoriser ma position'), findsOneWidget, reason: 'still the button to try again');
    expect(find.text('Recherche de ta position…'), findsNothing, reason: 'only while the phone looks');
  });

  test('navigateur : la position approximative quand la précise ne vient pas, jamais après un refus', () async {
    final asked = <bool>[];
    ReadBrowser reader(List<(BrowserFix, double, double)> answers) =>
        ({Duration timeout = const Duration(seconds: 10), bool precise = true}) async { asked.add(precise); return answers.removeAt(0); };
    var point = await browserPosition(read: reader([(BrowserFix.notFound, 0, 0), (BrowserFix.found, 50.63, 3.06)]));
    expect((point?.latitude, point?.longitude), (50.63, 3.06));
    expect(asked, [true, false], reason: 'precise first, then approximate');
    asked.clear();
    expect(await browserPosition(read: reader([(BrowserFix.refused, 0, 0)])), isNull);
    expect(asked, [true], reason: 'a refusal is not asked twice');
    asked.clear();
    expect((await browserPosition(read: reader([(BrowserFix.found, 4.05, 9.77)])))?.longitude, 9.77);
    expect(asked, [true]);
    asked.clear();
    expect(await browserPosition(read: reader([(BrowserFix.notFound, 0, 0), (BrowserFix.notFound, 0, 0)])), isNull);
  });

  testWidgets('la recherche et le choix du prix prennent tout l’écran : les onglets se cachent, puis reviennent', (tester) async {
    final told = <bool>[];
    final (login, _) = await _open(tester);
    await tester.pumpWidget(MaterialApp(home: CityRidePage(login: login, mapBuilder: _fakeMap, pollEvery: null,
        readPosition: () async => const RidePoint(3.8667, 11.5167), typingDelay: Duration.zero, onImmersive: told.add)));
    await settle(tester);
    expect(told, isEmpty, reason: 'the home keeps its tabs: nothing to tell');
    await _pinDestination(tester);
    expect(told, [true]);
    await tester.tap(find.byTooltip('Retour'));
    await settle(tester);
    expect(told, [true, false]);
  });

  testWidgets('sans réseau : un bandeau le dit, « Réessayer » redemande les prix', (tester) async {
    final (_, server) = await _open(tester);
    server.offline = true;
    await _pinDestination(tester);
    expect(find.text('Pas de connexion'), findsOneWidget);
    expect(find.text('Commander · 370\u00a0F'), findsNothing, reason: 'no price without the server');
    server.offline = false;
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(find.text('Pas de connexion'), findsNothing);
    expect(find.text('Commander · 370\u00a0F'), findsOneWidget);
  });

  testWidgets('aucun chauffeur à temps : « Chercher encore » relance une nouvelle recherche', (tester) async {
    final (_, server) = await _open(tester);
    await _pinDestination(tester);
    server.searchState = 'expired';
    await tester.tap(find.text('Commander · 370\u00a0F'));
    await settle(tester);
    expect(find.text('Aucun chauffeur disponible pour l’instant.'), findsOneWidget);
    expect(find.text('Partagé · une place'), findsOneWidget, reason: 'what was ordered stays in view');
    server.searchState = 'searching';
    await tester.tap(find.text('Chercher encore'));
    // The bar runs while drivers are asked: the screen never settles, a few frames are enough.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    await tester.pump();
    expect(find.text('Recherche d’un chauffeur…'), findsOneWidget);
    final searches = server.rideCalls.where((c) => c.startsWith('search:')).toList();
    expect(searches, hasLength(2));
    expect(searches.toSet(), hasLength(2), reason: 'a fresh price first: the server gives back the old search for the old one');
  });

  test('une réponse illisible demande de recharger, pas de vérifier le trajet', () {
    expect(rideMessage(PhotoFailure.invalidResponse), contains('recharge la page'));
  });

  testWidgets('une course en cours est retrouvée : chauffeur sur la carte, prénom, voiture, plaque et code', (tester) async {
    await _open(tester, before: (server) { server.inProgress = true; server.rideState = 'confirmed'; });
    expect(find.text('Ton chauffeur arrive'), findsOneWidget);
    expect(find.text('carte DAC client:3,vient:3'), findsOneWidget, reason: 'pickup, drop-off, the driver, the trip in blue and his way in yellow');
    expect(find.text('Paul'), findsOneWidget);
    expect(find.text('Toyota Yaris, grise'), findsOneWidget);
    expect(find.text('LT 123 AB'), findsOneWidget);
    expect(_carColour, 'Grise', reason: 'the car on the map is drawn in the colour the driver gave');
    expect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CarSilhouette), findsOneWidget,
        reason: 'the driver card shows the car');
    expect(find.text('048213'), findsOneWidget);
    expect(find.text('Où vas-tu\u00a0?'), findsNothing);
    expect(find.textContaining('État\u00a0:'), findsNothing, reason: 'no validated condition: nothing about it');
  });

  testWidgets('à bord, le QR code du client se ferme tout seul : il voit sa course', (tester) async {
    final (_, server) = await _open(tester, pollEvery: const Duration(seconds: 1), size: const Size(390, 844),
        before: (server) { server.inProgress = true; server.rideState = 'driver_arrived'; });
    await tester.ensureVisible(find.text('Montrer mon QR code'));
    await tester.tap(find.text('Montrer mon QR code'));
    await settle(tester);
    expect(find.text('Montre ce QR code au chauffeur'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.text('Montre ce QR code au chauffeur'), findsOneWidget, reason: 'the driver has not read it yet');
    server.rideState = 'boarded';
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.text('Montre ce QR code au chauffeur'), findsNothing);
    expect(find.byType(CityRidePage), findsOneWidget, reason: 'the ride itself stays open');
    expect(find.text('Tu es à bord. Bonne route\u00a0!'), findsOneWidget);
  });

  testWidgets('« arrive dans 4 min » se met à jour tout seul, puis à bord « Arrivée dans 10 min »', (tester) async {
    final (_, server) = await _open(tester, pollEvery: const Duration(seconds: 1),
        before: (server) { server.inProgress = true; server.rideState = 'confirmed'; server.etaSeconds = 240; server.way = null; });
    expect(find.text('Ton chauffeur arrive dans 4\u00a0min'), findsOneWidget);
    server.etaSeconds = 150;
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.text('Ton chauffeur arrive dans 3\u00a0min'), findsOneWidget, reason: 'without a touch, at the next reading');
    server.rideState = 'boarded';
    server.etaSeconds = 600;
    server.way = RideFixture.roadOf(4100, aboard: true);
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(find.text('Arrivée dans 10 min'), findsOneWidget);
    expect(find.text('Tu es à bord. Bonne route\u00a0!'), findsOneWidget, reason: 'still said, under the time left');
  });

  testWidgets('l’état de la voiture validé par Ouimoon s’affiche discrètement sur la carte du chauffeur', (tester) async {
    await _open(tester, before: (server) {
      server.inProgress = true; server.rideState = 'confirmed'; server.sendsCondition = true; server.vehicleCondition = 3;
    });
    expect(find.text('État\u00a0: Excellent'), findsOneWidget);
    expect(find.text('LT 123 AB'), findsOneWidget);
  });

  testWidgets('sans état validé (null), la carte du chauffeur n’en parle pas', (tester) async {
    await _open(tester, before: (server) {
      server.inProgress = true; server.rideState = 'confirmed'; server.sendsCondition = true; server.vehicleCondition = null;
    });
    expect(find.text('Toyota Yaris, grise'), findsOneWidget);
    expect(find.textContaining('État\u00a0:'), findsNothing);
  });

  test('carte du chauffeur : l’état est facultatif, 1 à 3 seulement', () {
    final card = {'firstName': 'Paul', 'vehicle': 'Toyota Yaris', 'color': 'Grise', 'plate': 'LT 123 AB'};
    expect(DriverCardView.parse(card).vehicleCondition, isNull, reason: 'an older server sends four fields');
    expect(DriverCardView.parse({...card, 'vehicleCondition': null}).vehicleCondition, isNull);
    for (final level in [1, 2, 3]) {
      expect(DriverCardView.parse({...card, 'vehicleCondition': level}).vehicleCondition, level);
    }
    for (final wrong in <Object>[0, 4, -1, '3', 2.0, true, const [3]]) {
      expect(() => DriverCardView.parse({...card, 'vehicleCondition': wrong}), throwsFormatException, reason: '$wrong');
    }
    expect(() => DriverCardView.parse({...card, 'vehicleCondition': 2, 'pendingLevel': 3}), throwsFormatException,
        reason: 'never a level still waiting, nor any other field');
  });

  testWidgets('une course payée peut être annulée avec remboursement, puis une nouvelle commence', (tester) async {
    final (_, server) = await _open(tester);
    await _pinDestination(tester);
    server.searchState = 'matched';
    server.rideState = 'confirmed';
    await tester.tap(find.text('Commander · 370\u00a0F'));
    await settle(tester);
    expect(find.text('Ton chauffeur arrive'), findsOneWidget);
    await tester.tap(find.text('Annuler la course'));
    await settle(tester);
    expect(find.text('Annuler cette course\u00a0?'), findsOneWidget);
    await tester.tap(find.text('Garder'));
    await settle(tester);
    expect(server.rideState, 'confirmed', reason: 'never at the first touch: the driver is on his way');
    await tester.tap(find.text('Annuler la course'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Annuler la course'));
    await settle(tester);
    expect(find.text('Course annulée.'), findsOneWidget);
    expect(find.text('370\u00a0F'), findsOneWidget);
    expect(find.text('370\u00a0F sont revenus dans ton crédit Ouimoon.'), findsOneWidget, reason: 'founder, 29 December 2026: where the money went');
    await tester.tap(find.text('Nouvelle course'));
    await settle(tester);
    expect(find.text('Où vas-tu\u00a0?'), findsOneWidget);
  });
  test('trop loin pour une course en ville : son propre message, distinct de « aucune route »', () {
    final far = rideMessage(PhotoFailure.distanceOutOfRange);
    expect(far, 'Trop loin pour une course en ville\u00a0: 60\u00a0km de route au plus, d’une ville à l’autre aussi. '
        'Au-delà, regarde les Voyages.');
    expect(far, isNot(rideMessage(PhotoFailure.noRoute)));
    expect(rideMessage(PhotoFailure.tooManyAttempts), contains('Attends un peu'));
    expect(far, isNot(rideMessage(PhotoFailure.outsideServiceArea)));
  });

  // Seen on two phones, 16 December 2026: the sentence added above « Payer » pushed half of the button under the tabs.
  for (final size in const [Size(320, 568), Size(360, 640), Size(390, 664), Size(430, 932)]) {
    testWidgets('avant de payer, sur $size : la promesse et « Payer » se voient en entier sans faire défiler', (tester) async {
      // The real letters: the stand-in font of the tests is much wider.
      await tester.runAsync(() async {
        final font = FontLoader('Manrope');
        for (final weight in const [400, 500, 600, 700]) {
          font.addFont(rootBundle.load('assets/fonts/Manrope-$weight.ttf'));
        }
        await font.load();
      });
      await _open(tester, size: size, inShell: true, theme: buildWakaTheme(), before: (server) => server.inProgress = true);
      _fullyVisible(tester, 'Chauffeur trouvé\u00a0: paie pour confirmer');
      _fullyVisible(tester, 'Ton argent est mis en sécurité chez Ouimoon. Ton chauffeur est payé seulement à la fin. Si la course ne se fait pas, tout revient dans ton crédit.');
      final pay = tester.getRect(find.widgetWithText(FilledButton, 'Payer 370\u00a0F'));
      expect(pay.bottom, lessThanOrEqualTo(tester.getRect(find.byType(FloatingTabs)).top), reason: 'the whole button above the tabs');
      _fullyVisible(tester, 'Payer 370\u00a0F');
    });
  }

  // Founder, 16 December 2026 (« un espace visible par le client »): right after paying is when it must be seen.
  for (final size in const [Size(320, 568), Size(360, 640), Size(390, 664), Size(430, 932)]) {
    testWidgets('juste après avoir payé, sur $size : l’argent gardé, le code et la plaque se voient sans faire défiler', (tester) async {
      await tester.runAsync(() async {
        final font = FontLoader('Manrope');
        for (final weight in const [400, 500, 600, 700]) {
          font.addFont(rootBundle.load('assets/fonts/Manrope-$weight.ttf'));
        }
        await font.load();
      });
      await _open(tester, size: size, inShell: true, theme: buildWakaTheme(),
          before: (server) { server.inProgress = true; server.rideState = 'confirmed'; server.etaSeconds = 170; server.way = RideFixture.roadOf(1100); });
      _fullyVisible(tester, 'Ton chauffeur arrive dans 3\u00a0min');
      _fullyVisible(tester, '370\u00a0F en sécurité chez Ouimoon');
      _fullyVisible(tester, 'Montrer mon QR code');
      _fullyVisible(tester, 'LT 123 AB');
      expect(tester.getSize(find.ancestor(of: find.text('370\u00a0F en sécurité chez Ouimoon'), matching: find.byType(InkWell)).first).height, greaterThanOrEqualTo(40));
      expect(tester.takeException(), isNull);
    });
  }

  for (final (name, size) in [('petit téléphone', Size(320, 568)), ('grand téléphone', Size(430, 932))]) {
    testWidgets('$name : dès que la voiture entière coûte moins que les places du groupe, c’est dit sur le VIP', (tester) async {
      final (_, server) = await _open(tester, size: size, inShell: true);
      server.belowYango = true;
      await _pinDestination(tester);
      expect(find.text('280\u00a0F'), findsOneWidget);
      expect(find.text('650\u00a0F'), findsOneWidget);
      expect(find.text('Moins cher pour ton groupe'), findsNothing);
      await tester.ensureVisible(find.byKey(const ValueKey('personnes-2')));
      await tester.tap(find.byKey(const ValueKey('personnes-2')));
      await settle(tester);
      expect(find.text('Moins cher pour ton groupe'), findsNothing, reason: '560\u00a0F for two places, 650\u00a0F the car');
      await tester.ensureVisible(find.byKey(const ValueKey('personnes-3')));
      await tester.tap(find.byKey(const ValueKey('personnes-3')));
      await settle(tester);
      expect(find.text('840\u00a0F'), findsOneWidget);
      expect(find.text('Moins cher pour ton groupe'), findsOneWidget);
      expect(find.text('Commander · 840\u00a0F'), findsOneWidget, reason: 'advice only: the client keeps his choice');
      // Founder, 30 December 2026: three shared seats at most; the VIP says in small that it takes a group of four.
      expect(find.text('groupe de 4 au plus'), findsOneWidget);
      expect(find.byKey(const ValueKey('personnes-5')), findsNothing);
      // Founder, 1 January 2027: « mettre le nombre de place à 3 […] en partagé », with a picture of the 4 still there.
      expect(find.byKey(const ValueKey('personnes-4')), findsNothing, reason: 'three at most under « Partagé »');
      final asked = server.quotes;
      await tester.tap(find.text('VIP'));
      await settle(tester);
      expect(server.quotes, asked, reason: 'the two prices are already there');
      await tester.ensureVisible(find.byKey(const ValueKey('personnes-4')));
      await tester.tap(find.byKey(const ValueKey('personnes-4')));
      await settle(tester);
      expect(server.quotes, asked + 1, reason: 'no price is asked for four shared seats');
      expect(find.text('3 places au plus'), findsOneWidget);
      expect(find.text('Commander · 650\u00a0F'), findsOneWidget, reason: 'the whole car is what a group of four orders');
      await tester.tap(find.text('3 places au plus'));
      await settle(tester);
      expect(find.text('Commander · 650\u00a0F'), findsOneWidget, reason: 'four shared seats cannot be chosen');
      await tester.ensureVisible(find.byKey(const ValueKey('personnes-3')));
      await tester.tap(find.byKey(const ValueKey('personnes-3')));
      await settle(tester);
      expect(find.text('Commander · 650\u00a0F'), findsOneWidget, reason: 'back to three: the client finds his choice again, the VIP');
      expect(find.byKey(const ValueKey('personnes-4')), findsOneWidget);
      await tester.ensureVisible(find.text('Partagé'));
      await settle(tester);
      await tester.tap(find.text('Partagé'));
      await settle(tester);
      expect(find.text('Commander · 840\u00a0F'), findsOneWidget);
      expect(find.text('3 places'), findsOneWidget);
      expect(find.byKey(const ValueKey('personnes-4')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('$name : un groupe de 4 choisi avant les prix prend le VIP ; à 3, le partagé revient et le 4 disparaît', (tester) async {
      await _open(tester, size: size, inShell: true);
      await tester.tap(find.text('Où vas-tu\u00a0?'));
      await settle(tester);
      await tester.tap(find.text('Pour moi'));
      await settle(tester);
      expect(find.text('En VIP seulement'), findsOneWidget);
      await tester.tap(find.text('4 personnes'));
      await settle(tester);
      await tester.tap(find.text('Choisir sur la carte'));
      await settle(tester);
      _centre!(const RidePoint(3.86, 11.52));
      await tester.tap(find.text('Confirmer la destination'));
      await settle(tester);
      expect(find.text('3 places au plus'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('personnes-3')));
      await tester.tap(find.byKey(const ValueKey('personnes-3')));
      await settle(tester);
      expect(find.text('3 places'), findsOneWidget);
      expect(find.byKey(const ValueKey('personnes-4')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('$name : « trop loin » se lit en entier sous le trajet, au-dessus des onglets', (tester) async {
      final (_, server) = await _open(tester, size: size, inShell: true);
      server.farAway = true;
      await _pinDestination(tester);
      _fullyVisible(tester, rideMessage(PhotoFailure.distanceOutOfRange));
      expect(find.text('Commander'), findsOneWidget, reason: 'no price: the order stays closed');
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Commander')).onPressed, isNull);
    });

    testWidgets('$name : hors zone se lit en entier aussi', (tester) async {
      final (_, server) = await _open(tester, size: size, inShell: true);
      server.outside = true;
      await _pinDestination(tester);
      _fullyVisible(tester, rideMessage(PhotoFailure.outsideServiceArea));
    });

    testWidgets('$name : sur l’accueil, le message est sous « Où vas-tu ? », jamais en bas de la liste', (tester) async {
      await _open(tester, size: size, inShell: true,
          before: (server) => server.activeRideProblem = const PhotoProblem(PhotoFailure.invalidResponse));
      expect(find.text('Où vas-tu\u00a0?'), findsOneWidget);
      _fullyVisible(tester, rideMessage(PhotoFailure.invalidResponse));
    });

    testWidgets('$name : dans « Ton trajet », le message est au-dessus des champs, visible clavier ouvert', (tester) async {
      final (_, server) = await _open(tester, size: size, inShell: true, gps: null);
      await tester.tap(find.text('Où vas-tu\u00a0?'));
      await settle(tester);
      server.locateProblem = const PhotoProblem(PhotoFailure.distanceOutOfRange);
      await _type(tester, 'champ-arrivee', 'Bast');
      await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
      await settle(tester);
      expect(find.text('Ton trajet'), findsOneWidget);
      _fullyVisible(tester, rideMessage(PhotoFailure.distanceOutOfRange));
      // The keyboard may still be open over the lower part of the screen: the message stays above it.
      tester.view.viewInsets = FakeViewPadding(bottom: size.height * 0.45);
      addTearDown(tester.view.resetViewInsets);
      await settle(tester);
      final message = tester.getRect(find.text(rideMessage(PhotoFailure.distanceOutOfRange)));
      expect(message.bottom, lessThanOrEqualTo(size.height * 0.55), reason: 'above the keyboard');
      _fullyVisible(tester, rideMessage(PhotoFailure.distanceOutOfRange));
    });
  }

  testWidgets('la recherche ouvre la 3D dès la commande, le menu ne relance pas la recherche', (tester) async {
    final old = mapLibreAvailableForTest;
    addTearDown(() => mapLibreAvailableForTest = old);
    mapLibreAvailableForTest = true;
    await _googleThen(MapChoice.ouimoon)(tester);
    final (_, server) = await _open(tester, size: const Size(390, 844), theme: buildWakaTheme(WakaThemeChoice.dark));
    await _pinDestination(tester);
    expect(tester.widget<RidePreview3D>(find.byType(RidePreview3D)).active, isFalse);
    server.searchState = 'searching';
    await tester.tap(find.text('Commander · 370\u00a0F'));
    for (var i = 0; i < 4; i++) { await tester.pump(const Duration(milliseconds: 100)); }
    final view = tester.widget<RidePreview3D>(find.byType(RidePreview3D));
    expect(view.active, isTrue);
    expect(view.bottom, greaterThan(140));
    expect(_guidance?.$1, isFalse, reason: 'no driver fix yet');
    expect(find.text('Partagé · 370\u00a0F'), findsOneWidget);
    expect(find.text('Point sur la carte'), findsOneWidget);
    await tester.tap(find.byTooltip('Afficher les onglets'));
    await tester.pump();
    expect(find.byTooltip('Masquer les onglets'), findsOneWidget);
    expect(server.searchedQuotes, hasLength(1));
    await tester.tap(find.byKey(const ValueKey('cancel-current-search')));
    await settle(tester);
    expect(tester.widget<RidePreview3D>(find.byType(RidePreview3D)).active, isFalse);
    expect(server.rideCalls, contains('cancel-search:$_search'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('rechargement pendant une recherche : « Recherche en cours » revient, « Annuler » annule cette recherche',
      (tester) async {
    final (_, server) = await _open(tester, settleAfter: false, before: (server) => server.searchRunning = true);
    expect(server.rideCalls, contains('current-search'));
    expect(find.text('Recherche d’un chauffeur…'), findsOneWidget);
    expect(find.text('Les détails du trajet ne sont pas disponibles dans cet onglet.'), findsOneWidget);
    expect(find.bySemanticsLabel('Recherche en cours'), findsOneWidget);
    expect(find.text('Où vas-tu\u00a0?'), findsNothing, reason: 'not the home: the search is shown again');
    await tester.tap(find.byKey(const ValueKey('cancel-current-search')));
    await settle(tester);
    expect(server.rideCalls, contains('cancel-search:$_search'), reason: 'the search found again, by its own id');
    expect(find.text('Recherche annulée.'), findsOneWidget);
    await tester.tap(find.text('Nouvelle course'));
    await settle(tester);
    expect(find.text('Où vas-tu\u00a0?'), findsOneWidget);
  });

  testWidgets('rechargement pendant une recherche : elle est suivie comme avant (un chauffeur trouvé s’affiche)',
      (tester) async {
    final (_, server) = await _open(tester, settleAfter: false, pollEvery: const Duration(seconds: 4),
        before: (server) => server.searchRunning = true);
    server.searchState = 'matched';
    server.rideState = 'confirmed';
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    expect(find.text('Ton chauffeur arrive'), findsOneWidget);
  });

  for (final (name, problem) in [
    ('aucune recherche (204)', null),
    ('serveur plus ancien (404)', const PhotoProblem(PhotoFailure.notFound)),
    ('pas de réseau', const PhotoProblem(PhotoFailure.uncertain)),
  ]) {
    testWidgets('au démarrage, $name : l’accueil, sans message', (tester) async {
      final (_, server) = await _open(tester, before: (server) => server.currentSearchProblem = problem);
      expect(server.rideCalls, contains('current-search'));
      expect(find.text('Où vas-tu\u00a0?'), findsOneWidget);
      expect(find.text('Recherche d’un chauffeur…'), findsNothing);
      expect(find.text('Pas de connexion'), findsNothing, reason: 'silent: nothing was asked by the client');
      expect(find.textContaining('Réessaie'), findsNothing);
      expect(find.textContaining('recharge la page'), findsNothing);
    });
  }
}
