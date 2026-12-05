import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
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
class RideFixture extends PayFixture implements RideGateway {
  RideFixture(super.session);
  final rideCalls = <String>[];
  String rideState = 'awaiting_payment';
  String searchState = 'searching';
  bool outside = false, inProgress = false, offline = false;

  Map<String, Object?> rideJson() => {
    'reservationId': _ride, 'mode': 'shared', 'seats': 1, 'priceXaf': 370, 'driverXaf': 333, 'state': rideState,
    'holdExpiresAt': iso(departure), 'arrivedAt': null, 'viewerRole': 'client',
    'boardingCode': rideState == 'awaiting_payment' ? null : '048213', 'refundXaf': rideState == 'cancelled_by_client' ? 370 : null,
    'pickup': {'latitude': 3.8667, 'longitude': 11.5167}, 'dropoff': {'latitude': 3.8935, 'longitude': 11.509},
    'driverPosition': rideState == 'confirmed' ? {'latitude': 3.87, 'longitude': 11.52} : null,
    'driverPositionAt': rideState == 'confirmed' ? iso(departure) : null, 'route': _shape,
    'driver': {'confirmed', 'driver_arrived', 'boarded'}.contains(rideState)
        ? {'firstName': 'Paul', 'vehicle': 'Toyota Yaris', 'color': 'Grise', 'plate': 'LT 123 AB'} : null,
    'clientFirstName': null, 'discountXaf': 0,
  };

  @override
  Future<CityRideView?> activeRide(LoginSession s, String c) async => inProgress ? CityRideView.parse(rideJson()) : null;

  List<Map<String, Object?>> past = [];
  @override
  Future<List<PastRideView>> pastRides(LoginSession s, String c) async => PastRideView.parseList(past);

  Map<String, Object?> searchJson() => {
    'searchId': _search, 'state': searchState, 'expiresAt': iso(departure), 'proposalPending': searchState == 'searching',
    'ride': searchState == 'matched' ? rideJson() : null, 'idempotentReplay': false,
  };

  @override
  Future<List<PlaceSuggestion>> placeSuggestions(LoginSession s, String c, String query, String token) async {
    rideCalls.add('suggest:$query');
    return PlaceSuggestion.parseList([
      {'placeId': 'ChIJposte0001', 'mainText': 'Poste centrale', 'secondaryText': 'Yaoundé, Cameroun'},
      {'placeId': 'ChIJbastos0001', 'mainText': 'Bastos', 'secondaryText': 'Yaoundé, Cameroun'},
    ]);
  }

  @override
  Future<RidePoint> placeLocation(LoginSession s, String c, String placeId, String token) async {
    rideCalls.add('locate:$placeId');
    return parsePlaceLocation(placeId == 'ChIJposte0001'
        ? {'placeId': placeId, 'latitude': 3.8667, 'longitude': 11.5167}
        : {'placeId': placeId, 'latitude': 3.8935, 'longitude': 11.509}, placeId);
  }

  @override
  Future<RideQuoteView> quoteRide(LoginSession s, String c, String key, String mode, int people, RidePoint o, RidePoint d) async {
    rideCalls.add('quote:$mode:$people:${o.toJson()}:${d.toJson()}');
    if (outside) throw const PhotoProblem(PhotoFailure.outsideServiceArea);
    if (offline) throw const PhotoProblem(PhotoFailure.uncertain);
    // A new price, a new quote, like the server.
    quotes++;
    return RideQuoteView.parse({'quoteId': '${_quote.substring(0, 24)}${(555555555555 + quotes)}', 'mode': mode, 'passengerCount': people, 'distanceMetres': 3677,
      'fareVersion': 'launch-v1', 'bandCode': 'B05', 'placePriceXaf': 370, 'totalXaf': mode == 'vip' ? 4625 : 370 * people, 'currency': 'XAF',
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
  final searchedQuotes = <String>{};

  @override
  Future<RideSearchView> rideSearch(LoginSession s, String c, String id) async => RideSearchView.parse(searchJson());
  @override
  Future<RideSearchView> cancelRideSearch(LoginSession s, String c, String id) async {
    searchState = 'cancelled';
    return RideSearchView.parse(searchJson());
  }
  @override
  Future<CityRideView> cityRide(LoginSession s, String c, String id) async => CityRideView.parse(rideJson());
  @override
  Future<CityRideView> cancelCityRide(LoginSession s, String c, String id) async {
    rideState = 'cancelled_by_client';
    return CityRideView.parse(rideJson());
  }
}

/// The car colour the page last gave the map.
String? _carColour;

Widget _fakeMap(BuildContext context, RidePoint? origin, RidePoint? destination, void Function(RidePoint) onTap,
        {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow = false, double? heading,
        String? carColour, List<RidePoint>? prospects}) {
  _carColour = carColour;
  return GestureDetector(
      key: const Key('carte'),
      onTap: () => onTap(const RidePoint(3.86, 11.52)),
      child: ColoredBox(color: Colors.green,
          child: Text('carte ${origin != null ? 'D' : '-'}${destination != null ? 'A' : '-'}${driver != null ? 'C' : ''}'
              '${paths == null ? '' : ' ${paths.map((p) => '${p.name}:${p.points.length}').join(',')}'}')),
    );
}

Future<(LoginFlow, RideFixture)> _open(WidgetTester tester, {void Function(RideFixture)? before,
    RidePoint? gps = const RidePoint(3.8667, 11.5167), Duration? pollEvery}) async {
  tester.view.physicalSize = const Size(900, 2600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (login, gateway) = (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = RideFixture(session);
    before?.call(gateway);
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
  await tester.pumpWidget(MaterialApp(home: CityRidePage(login: login, mapBuilder: _fakeMap, pollEvery: pollEvery,
      readPosition: () async => gps, typingDelay: Duration.zero)));
  await settle(tester);
  return (login, gateway);
}

Future<void> _type(WidgetTester tester, String label, String text) async {
  await tester.enterText(find.widgetWithText(TextField, label), text);
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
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

  test('carte 3D : sur la position ou le départ, la caméra descend parmi les bâtiments, inclinée', () {
    final close = placeCamera(const RidePoint(3.8667, 11.5167));
    expect(close.target.latitude, 3.8667);
    expect(close.target.longitude, 11.5167);
    expect(close.zoom, 18, reason: 'Google raises the buildings from zoom 17: 18 shows them large');
    expect(close.tilt, 67.5, reason: 'the most Google allows');
    expect(close.bearing, 20, reason: 'turned a little, the sides of the buildings show');
    expect(cityCamera.zoom, greaterThanOrEqualTo(17), reason: 'the city itself already in relief');
    expect(cityCamera.tilt, 67.5);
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

  testWidgets('départ = ma position ; une destination donne Partagé et VIP côte à côte ; commander et payer', (tester) async {
    final (_, server) = await _open(tester, pollEvery: const Duration(seconds: 1));
    expect(find.text('Où vas-tu ?'), findsOneWidget);
    expect(find.text('Départ : Ma position'), findsNothing, reason: 'at rest only the glass search floats over the map');
    await tester.tap(find.text('Où vas-tu ?'));
    await settle(tester);
    expect(find.text('Départ : Ma position'), findsOneWidget, reason: 'the pickup is the phone position, no field to fill');
    expect(find.text('carte D-'), findsOneWidget);
    await _type(tester, 'Chercher un lieu', 'Bast');
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    expect(find.text('370 F'), findsOneWidget);
    expect(find.text('4625 F'), findsOneWidget, reason: 'both prices at once');
    expect(find.text('Commander · 370 F'), findsOneWidget);
    expect(find.textContaining('3,7 km'), findsOneWidget);
    expect(find.text('carte DA client:3'), findsOneWidget, reason: 'the trip by road in blue');
    expect(server.rideCalls.where((c) => c.startsWith('quote:')),
        ['quote:shared:1:{latitude: 3.8667, longitude: 11.5167}:{latitude: 3.8935, longitude: 11.509}',
          'quote:vip:1:{latitude: 3.8667, longitude: 11.5167}:{latitude: 3.8935, longitude: 11.509}']);

    await tester.tap(find.text('VIP'));
    await settle(tester);
    expect(find.text('Commander · 4625 F'), findsOneWidget);
    await tester.tap(find.text('Partagé'));
    await tester.tap(find.byKey(const ValueKey('personnes-2')));
    await settle(tester);
    expect(find.text('Commander · 740 F'), findsOneWidget, reason: 'two places, priced again by the server');

    server.searchState = 'searching';
    await tester.tap(find.text('Commander · 740 F'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Recherche d’un chauffeur proche…'), findsOneWidget);
    server.searchState = 'matched';
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('Chauffeur trouvé : paie pour confirmer'), findsOneWidget);
    expect(find.text('048213'), findsNothing, reason: 'no code before payment');
    expect(find.text('LT 123 AB'), findsNothing, reason: 'no driver card before payment');
    await tester.tap(find.text('Payer 370 F'));
    await settle(tester);
    expect(find.text('Payer la course'), findsOneWidget);
    expect(find.text('Montant : 370 F'), findsOneWidget, reason: 'the amount is the server ride price');
  });

  testWidgets('la destination choisie revient en raccourci ; le départ se change', (tester) async {
    await _open(tester);
    await tester.tap(find.text('Où vas-tu ?'));
    await settle(tester);
    await _type(tester, 'Chercher un lieu', 'Bast');
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    await tester.tap(find.byTooltip('Retour'));
    await settle(tester);
    expect(find.text('Bastos'), findsOneWidget, reason: 'the recent place as a shortcut over the map');
    await tester.tap(find.text('Où vas-tu ?'));
    await settle(tester);
    expect(find.widgetWithIcon(ListTile, Icons.history), findsOneWidget);
    await tester.tap(find.text('Changer'));
    await settle(tester);
    expect(find.text('D’où pars-tu ?'), findsOneWidget);
    await tester.tap(find.byTooltip('Annuler'));
    await settle(tester);
    expect(find.text('Départ : Ma position'), findsOneWidget, reason: 'giving up the change keeps the pickup');
    await tester.tap(find.text('Changer'));
    await settle(tester);
    await _type(tester, 'Chercher un lieu', 'Poste');
    await tester.tap(find.widgetWithText(ListTile, 'Poste centrale'));
    await settle(tester);
    expect(find.text('Départ : Poste centrale'), findsOneWidget);
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    expect(find.text('Commander · 370 F'), findsOneWidget, reason: 'one touch on a recent place gives the prices');
  });

  testWidgets('Maison : son adresse se choisit une fois, un toucher donne ensuite les prix, elle se retire', (tester) async {
    await _open(tester);
    await tester.tap(find.text('Où vas-tu ?'));
    await settle(tester);
    expect(find.text('Ajouter l’adresse'), findsNWidgets(2), reason: 'Maison and Travail, nothing saved yet');
    await tester.tap(find.widgetWithText(ListTile, 'Maison'));
    await settle(tester);
    expect(find.text('Adresse de ta maison'), findsOneWidget);
    await _type(tester, 'Chercher un lieu', 'Bast');
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    expect(find.widgetWithText(ListTile, 'Bastos'), findsWidgets, reason: 'the Maison row shows its address');
    expect(find.text('Où vas-tu ?'), findsWidgets, reason: 'back to the search; choosing Maison asked no price');
    expect(find.textContaining('Commander'), findsNothing);
    expect(find.text('Ajouter l’adresse'), findsOneWidget, reason: 'only Travail is still to add');
    await tester.tap(find.widgetWithText(ListTile, 'Maison'));
    await settle(tester);
    expect(find.textContaining('Commander'), findsOneWidget, reason: 'one touch on Maison gives the prices');
    await tester.tap(find.byTooltip('Retour'));
    await settle(tester);
    expect(find.text('Maison'), findsOneWidget, reason: 'Maison is a shortcut over the map');
    expect(find.bySemanticsLabel(RegExp('^Maison : Bastos')), findsOneWidget, reason: 'read aloud with its address');
    await tester.tap(find.text('Où vas-tu ?'));
    await settle(tester);
    await tester.tap(find.byTooltip('Modifier Maison'));
    await settle(tester);
    await tester.tap(find.text('Retirer Maison'));
    await settle(tester);
    expect(find.text('Ajouter l’adresse'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('sans GPS, le départ est demandé après la destination ; hors zone, le message du serveur est expliqué', (tester) async {
    final (_, server) = await _open(tester, gps: null);
    expect(find.text('Où vas-tu ?'), findsOneWidget, reason: 'without GPS too, only the glass search floats over the map');
    expect(find.text('Départ : à choisir'), findsNothing, reason: 'no white panel over half the map at rest');
    await tester.tap(find.text('Où vas-tu ?'));
    await settle(tester);
    expect(find.text('Départ : à choisir'), findsOneWidget, reason: 'the search says the pickup is still to choose');
    server.outside = true;
    await tester.tap(find.byKey(const Key('carte')));
    await settle(tester);
    expect(find.text('D’où pars-tu ?'), findsOneWidget, reason: 'no pickup yet: asked next');
    await tester.tap(find.byKey(const Key('carte')));
    await settle(tester);
    expect(find.textContaining('Yaoundé seulement'), findsOneWidget);
  });

  testWidgets('sans réseau : un bandeau le dit, « Réessayer » redemande les prix', (tester) async {
    final (_, server) = await _open(tester);
    server.offline = true;
    await tester.tap(find.byKey(const Key('carte')));
    await settle(tester);
    expect(find.text('Pas de connexion'), findsOneWidget);
    expect(find.text('Commander · 370 F'), findsNothing, reason: 'no price without the server');
    server.offline = false;
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(find.text('Pas de connexion'), findsNothing);
    expect(find.text('Commander · 370 F'), findsOneWidget);
  });

  testWidgets('aucun chauffeur à temps : « Chercher encore » relance une nouvelle recherche', (tester) async {
    final (_, server) = await _open(tester);
    await tester.tap(find.byKey(const Key('carte')));
    await settle(tester);
    server.searchState = 'expired';
    await tester.tap(find.text('Commander · 370 F'));
    await settle(tester);
    expect(find.text('Aucun chauffeur disponible pour l’instant.'), findsOneWidget);
    expect(find.text('Partagé · une place'), findsOneWidget, reason: 'what was ordered stays in view');
    server.searchState = 'searching';
    await tester.tap(find.text('Chercher encore'));
    // The bar runs while drivers are asked: the screen never settles, a few frames are enough.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    await tester.pump();
    expect(find.text('Recherche d’un chauffeur proche…'), findsOneWidget);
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
    expect(find.text('carte DAC client:3'), findsOneWidget, reason: 'pickup, drop-off, the driver and the trip in blue');
    expect(find.text('Paul'), findsOneWidget);
    expect(find.text('Toyota Yaris · Grise'), findsOneWidget);
    expect(find.text('LT 123 AB'), findsOneWidget);
    expect(_carColour, 'Grise', reason: 'the car on the map is drawn in the colour the driver gave');
    expect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CarSilhouette), findsOneWidget,
        reason: 'the driver card shows the car');
    expect(find.text('048213'), findsOneWidget);
    expect(find.text('Où vas-tu ?'), findsNothing);
  });

  testWidgets('une course payée peut être annulée avec remboursement, puis une nouvelle commence', (tester) async {
    final (_, server) = await _open(tester);
    await tester.tap(find.byKey(const Key('carte')));
    await settle(tester);
    server.searchState = 'matched';
    server.rideState = 'confirmed';
    await tester.tap(find.text('Commander · 370 F'));
    await settle(tester);
    expect(find.text('Ton chauffeur arrive'), findsOneWidget);
    await tester.tap(find.text('Annuler la course'));
    await settle(tester);
    expect(find.text('Course annulée.'), findsOneWidget);
    expect(find.text('370 F · remboursé : 370 F'), findsOneWidget);
    await tester.tap(find.text('Nouvelle course'));
    await settle(tester);
    expect(find.text('Où vas-tu ?'), findsOneWidget);
  });
}
