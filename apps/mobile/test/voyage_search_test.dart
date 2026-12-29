import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/config/local_api_configuration.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_search_models.dart';
import 'package:waka_mobile/features/voyages/data/voyage_route.dart';
import 'package:waka_mobile/features/voyages/presentation/voyages_page.dart';

import 'driver_document_test.dart' as fixture;
import 'voyages_page_test.dart' show VoyageFixture, iso, reservationJson, settle;

/// Audit of 21 December 2026 (contract K80): every voyage can be found, one seat to pay at a time, the car of a paid seat, and
/// an absence that needs a proof and can be contested.
final tomorrow = () { final n = DateTime.now(); return DateTime(n.year, n.month, n.day + 1, 6); }();

Map<String, Object?> trip(List<String> places, {DateTime? at, int free = 3, int price = 5000}) => {
  'voyageId': randomLoginId(), 'category': 'private', 'seats': 4, 'state': 'published',
  'stops': [for (final (i, place) in places.indexed) {'place': place, 'plannedAt': iso((at ?? tomorrow).add(Duration(hours: 2 * i)))}],
  'prices': {for (var a = 0; a < places.length; a++) for (var b = a + 1; b < places.length; b++) '$a-$b': price + 100 * a + b},
  'availableSeats': {for (var a = 0; a < places.length; a++) for (var b = a + 1; b < places.length; b++) '$a-$b': free},
  'createdAt': iso(tomorrow.subtract(const Duration(days: 2))), 'idempotentReplay': false, 'driverFirstName': 'Paul', 'vehicle': 'Toyota Hiace',
};
Map<String, Object?> found(Map<String, Object?> voyage, {int from = 0, int? to}) =>
    {'fromIndex': from, 'toIndex': to ?? (voyage['stops'] as List).length - 1, 'voyage': voyage};
Map<String, Object?> car({String place = 'Yaoundé Mvan, gare routière', DateTime? at}) => {
  'driver': {'firstName': 'Paul', 'vehicle': 'Toyota Hiace', 'color': 'Blanc', 'plate': 'CE 482 AK', 'vehicleCondition': null, 'taxi': false},
  'meetingPlace': place, 'meetingAt': iso(at ?? tomorrow),
};

class SearchFixture extends VoyageFixture implements VoyageSearchGateway, VoyageDisputeGateway {
  SearchFixture(super.session);
  final searches = <(String, String, DateTime?, String?)>[];
  Object? Function(String from, String to, DateTime? day, String? cursor) answer = (_, _, _, _) => {'voyages': <Object?>[], 'next': null};
  PhotoProblem? searchProblem, reserveProblem;
  final cars = <String, Object?>{};
  final carReads = <String>[];
  DateTime? contestUntil;

  @override
  Future<VoyageSearchPage> searchVoyages(LoginSession session, String client, {String from = '', String to = '', DateTime? day,
      String? cursor}) async {
    searches.add((from, to, day, cursor));
    if (searchProblem case final problem?) throw problem;
    return VoyageSearchPage.parse(answer(from, to, day, cursor));
  }
  @override
  Future<VoyageCar?> voyageCar(LoginSession session, String client, String reservationId) async {
    carReads.add(reservationId);
    return cars[reservationId] == null ? null : VoyageCar.parse(cars[reservationId]);
  }
  @override
  Future<DateTime?> voyageDisputeDeadline(LoginSession session, String client, String reservationId) async => contestUntil;
  @override
  Future<List<VoyageView>> upcomingVoyages(LoginSession s, String c) => throw StateError('the first fifty are no longer asked');
  @override
  Future<ReservationView> reserveVoyage(LoginSession s, String c, String key, String voyage, int from, int to, int seats) async {
    if (reserveProblem case final problem?) throw problem;
    return super.reserveVoyage(s, c, key, voyage, from, to, seats);
  }
}

Future<(LoginFlow, SearchFixture)> open(WidgetTester tester, {void Function(SearchFixture)? before, Size size = const Size(900, 2400),
    double text = 1}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (login, gateway) = (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = SearchFixture(session)..access = 'none';
    before?.call(gateway);
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
  addTearDown(login.dispose);
  addTearDown(() => tester.pumpWidget(const SizedBox()));
  await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(text)), child: child!),
      home: VoyagesPage(login: login)));
  await settle(tester);
  return (login, gateway);
}

Future<void> bookings(WidgetTester tester) async {
  await tester.ensureVisible(find.text('Mes réservations')); // the tabs scroll on a small phone
  await tester.pumpAndSettle();
  await tester.tap(find.text('Mes réservations'));
  await settle(tester);
}

/// A local server that answers [answer]; what it was asked: method, path and text.
Future<(LoginClient, List<(String, String, String)>)> serve(int status, Object? answer, {Map<String, String> headers = const {}}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final asked = <(String, String, String)>[];
  server.listen((request) async {
    asked.add((request.method, request.uri.toString(), await utf8.decoder.bind(request).join()));
    request.response.statusCode = status;
    request.response.headers.set('Cache-Control', 'no-store');
    headers.forEach(request.response.headers.set);
    request.response.headers.set('Content-Type', status < 300 ? 'application/json' : 'application/problem+json');
    request.response.add(utf8.encode(jsonEncode(answer)));
    await request.response.close();
  });
  addTearDown(() => server.close(force: true));
  final client = LoginClient(LocalApiConfiguration.parse(environment: 'dev', baseUrl: 'http://127.0.0.1:${server.port}', releaseMode: false));
  addTearDown(client.dispose);
  return (client, asked);
}
class _RealHttp extends HttpOverrides {}
Future<void> realHttp(Future<void> Function() body) => HttpOverrides.runWithHttpOverrides(body, _RealHttp());

void main() {
  tearDown(() => appLanguage.value = AppLanguage.fr);
  final device = randomLoginId();

  group('ce que dit le serveur', () {
    test('lecture stricte d’une page de recherche et de la voiture', () {
      final voyage = trip(['Yaoundé', 'Edéa', 'Douala']);
      final page = VoyageSearchPage.parse({'voyages': [found(voyage, from: 1)], 'next': '12_x'});
      expect((page.voyages.single.fromIndex, page.voyages.single.toIndex, page.next), (1, 2, '12_x'));
      for (final bad in <Object?>[null, [], {'voyages': null, 'next': null}, {'voyages': [found(voyage, to: 3)], 'next': null},
        {'voyages': [found(voyage, from: 2)], 'next': null}, {'voyages': [voyage], 'next': null}, {'voyages': [], 'next': 4},
        {'voyages': [], 'next': null, 'x': 1}, {'voyages': [for (var i = 0; i < 21; i++) found(voyage)], 'next': null}]) {
        expect(() => VoyageSearchPage.parse(bad), throwsA(isA<PhotoProblem>()), reason: '$bad');
      }
      final seen = VoyageCar.parse(car());
      expect((seen.driver.plate, seen.driver.color, seen.meetingPlace), ('CE 482 AK', 'Blanc', 'Yaoundé Mvan, gare routière'));
      for (final bad in <Object?>[null, {}, {...car(), 'phone': '690000000'}, {...car(), 'meetingPlace': ' '}, {...car(), 'meetingAt': '2026-12-23T05:00:00'},
        {...car(), 'driver': null}]) {
        expect(() => VoyageCar.parse(bad), throwsA(isA<PhotoProblem>()), reason: '$bad');
      }
    });

    test('la recherche part au serveur avec ce qui est écrit seulement ; une lettre ne cherche rien', () => realHttp(() async {
      final session = fixture.grant();
      final (client, asked) = await serve(200, {'voyages': [found(trip(['Yaoundé', 'Douala']))], 'next': null});
      expect((await client.searchVoyages(session, device, from: ' Yaoundé ', to: 'D', day: DateTime(2026, 12, 5))).voyages, hasLength(1));
      await client.searchVoyages(session, device, to: 'é' * 90, cursor: '12_x');
      expect([for (final a in asked) (a.$1, a.$2)], [('POST', '/api/v1/voyages/search'), ('POST', '/api/v1/voyages/search')]);
      expect(jsonDecode(asked[0].$3), {'from': 'Yaoundé', 'day': '2026-12-05'});
      expect(jsonDecode(asked[1].$3), {'to': 'é' * 60, 'cursor': '12_x'});
    }));

    test('la voiture d’une place : lue, ou inconnue quand le serveur ne la dit pas', () => realHttp(() async {
      final session = fixture.grant(), seat = randomLoginId();
      final (client, asked) = await serve(200, car());
      expect((await client.voyageCar(session, device, seat))!.driver.firstName, 'Paul');
      expect((asked.single.$1, asked.single.$2), ('GET', '/api/v1/voyage-reservations/$seat/car'));
      expect(await (await serve(404, {'code': 'RESOURCE_NOT_FOUND'})).$1.voyageCar(session, device, seat), isNull);
      await expectLater((await serve(503, {'code': 'SERVICE_UNAVAILABLE'})).$1.voyageCar(session, device, seat), throwsA(isA<PhotoProblem>()));
    }));

    test('les refus gardent leur code et l’heure où recommencer', () => realHttp(() async {
      final session = fixture.grant();
      final (client, _) = await serve(429, {'code': 'UNPAID_PAUSE'}, headers: const {'Retry-After': '5400'});
      await expectLater(client.reserveVoyage(session, device, randomLoginId(), randomLoginId(), 0, 1, 1), throwsA(isA<PhotoProblem>()
          .having((p) => p.code, 'code', 'UNPAID_PAUSE').having((p) => p.retryAfter, 'attente', const Duration(minutes: 90))));
      final (other, _) = await serve(409, {'code': 'ABSENCE_NOT_PROVEN'});
      await expectLater(other.markNoShow(session, device, randomLoginId(), randomLoginId()), throwsA(isA<PhotoProblem>()
          .having((p) => p.code, 'code', 'ABSENCE_NOT_PROVEN')));
    }));
  });

  test('les mots de chaque refus, avec l’heure', () {
    final now = DateTime(2026, 12, 22, 14, 10, 30);
    String said(String code, [Duration? wait]) => voyageProblemText(PhotoProblem(PhotoFailure.tooManyAttempts, code, wait), now: now);
    expect(said('UNPAID_WAITING', const Duration(seconds: 100)), 'Tu as déjà une réservation à payer\u00a0: paie-la ou annule-la dans '
        '«\u00a0Mes réservations\u00a0», puis réserve celle-ci. Sinon, tu pourras réserver à 14 h 13.');
    expect(said('UNPAID_PAUSE', const Duration(minutes: 90)), 'Tu as réservé plusieurs fois sans payer. Tu pourras réserver de nouveau à 15 h 41.');
    expect(said('UNPAID_PAUSE', const Duration(hours: 11)), endsWith('Tu pourras réserver de nouveau demain à 1 h 11.'));
    expect(said('UNPAID_PAUSE'), endsWith('dans 24 h au plus.'));
    expect(said('ABSENCE_NOT_PROVEN'), contains('attends 10 min après l’heure prévue'));
    expect(voyageProblemText(const PhotoProblem(PhotoFailure.notFound)), voyageMessage(PhotoFailure.notFound));
    appLanguage.value = AppLanguage.en;
    expect(said('UNPAID_PAUSE', const Duration(minutes: 90)), 'You booked several times without paying. You can book again at 15:41.');
  });

  test('les départs d’une recherche du serveur : « aucun » n’est dit que quand tout a été lu', () {
    expect(departuresOf(const [], complete: true).state, RouteDepartures.none);
    expect(departuresOf(const [], complete: false).state, RouteDepartures.unknown);
    final voyage = VoyageView.parse(trip(['Obala', 'Yaoundé', 'Douala']));
    final next = departuresOf([(voyage, 1, 2)], complete: false);
    expect((next.state, next.at!.toLocal(), next.priceXaf), (RouteDepartures.available, tomorrow.add(const Duration(hours: 2)), 5102));
  });

  testWidgets('chercher : le serveur filtre par lieux et par jour, et la suite se demande', (tester) async {
    final (_, server) = await open(tester, before: (s) => s.answer = (from, to, day, cursor) => cursor == null
        ? {'voyages': [found(trip([from.isEmpty ? 'Garoua' : from, 'Edéa', 'Douala']))], 'next': '1_a'}
        : {'voyages': [found(trip(['Kribi', 'Yaoundé', 'Douala'], price: 7000), from: 1)], 'next': null});
    expect(server.searches, [('', '', null, null)]);
    expect(find.text('Garoua – Edéa – Douala'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Départ'), 'Yao');
    await tester.enterText(find.widgetWithText(TextField, 'Départ'), 'Yaoundé');
    await tester.pump(const Duration(milliseconds: 450));
    await settle(tester);
    expect(server.searches.skip(1), [('Yaoundé', '', null, null)], reason: 'once the typing stops');
    expect(find.text('Yaoundé – Edéa – Douala'), findsOneWidget);
    await tester.tap(find.text('Demain'));
    await settle(tester);
    expect(server.searches.last, ('Yaoundé', '', DateTime(tomorrow.year, tomorrow.month, tomorrow.day), null));
    await tester.tap(find.text('Voir la suite'));
    await settle(tester);
    expect(server.searches.last.$4, '1_a');
    expect(find.text('Yaoundé – Edéa – Douala'), findsOneWidget, reason: 'the first page stays');
    expect(find.text('7 102\u00a0F'), findsOneWidget, reason: 'the price of the section searched');
    expect(find.text('Voir la suite'), findsNothing);
    server.searches.clear();
    await tester.tap(find.text('Autre jour'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await settle(tester);
    expect(server.searches.single.$3, isNotNull);
  });

  testWidgets('chercher : rien, une page vide mais une suite, et une recherche refusée se disent', (tester) async {
    final (_, server) = await open(tester, before: (s) => s.answer = (_, _, _, cursor) => cursor == null
        ? {'voyages': <Object?>[], 'next': '1_a'} : {'voyages': [found(trip(['Kribi', 'Douala']))], 'next': null});
    expect(find.text('Kribi – Douala'), findsOneWidget, reason: 'the following page is asked by itself');
    server.answer = (_, _, _, _) => {'voyages': <Object?>[], 'next': null};
    await tester.enterText(find.widgetWithText(TextField, 'Arrivée'), 'Maroua');
    await tester.pump(const Duration(milliseconds: 450));
    await settle(tester);
    expect(find.text('Aucun voyage pour cette recherche.'), findsOneWidget);
    server.searchProblem = const PhotoProblem(PhotoFailure.unavailable);
    await tester.tap(find.text('Demain'));
    await settle(tester);
    expect(find.text('Aucun voyage pour cette recherche.'), findsNothing, reason: 'nobody knows');
    expect(find.text(voyageMessage(PhotoFailure.unavailable)), findsOneWidget);
    server.searchProblem = null;
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(find.text('Aucun voyage pour cette recherche.'), findsOneWidget);
  });

  testWidgets('une réservation à payer à la fois : le refus le dit, et la réservation à payer s’affiche', (tester) async {
    final voyage = trip(['Yaoundé', 'Edéa', 'Douala']);
    final (_, server) = await open(tester, before: (s) => s
      ..answer = ((_, _, _, _) => {'voyages': [found(voyage)], 'next': null})
      ..reserveProblem = const PhotoProblem(PhotoFailure.tooManyAttempts, 'UNPAID_WAITING', Duration(seconds: 90)));
    server.reservations.add(reservationJson(voyage['voyageId'] as String)); // made on another phone
    await tester.tap(find.text('Yaoundé – Edéa – Douala'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Réserver · '));
    await settle(tester);
    expect(find.textContaining('Tu as déjà une réservation à payer'), findsOneWidget);
    await bookings(tester);
    expect(find.text('Une fois payé, tu vois ici la voiture, sa plaque et le rendez-vous.'), findsOneWidget);
    expect(server.carReads, isEmpty, reason: 'never asked before the payment');
  });

  testWidgets('une place payée montre la voiture, la plaque, le chauffeur et le rendez-vous ; jamais une place annulée', (tester) async {
    late Map<String, Object?> paid;
    final (_, server) = await open(tester, before: (s) {
      paid = {...reservationJson(s.voyageId, state: 'confirmed'), 'boardingAt': iso(tomorrow)};
      s.reservations.addAll([paid, reservationJson(s.voyageId, state: 'cancelled_by_client', refund: 10200, fee: 15)]);
      s.cars[paid['reservationId'] as String] = car();
    });
    await bookings(tester);
    expect(server.carReads.toSet(), {paid['reservationId']});
    expect(find.text('CE 482 AK'), findsOneWidget);
    expect(find.text('Toyota Hiace · Blanc'), findsOneWidget);
    expect(find.text('Chauffeur\u00a0: Paul'), findsOneWidget);
    expect(find.text('Yaoundé Mvan, gare routière'), findsOneWidget);
    expect(find.text('Demain à ${voyageHour(tomorrow)}'), findsOneWidget);
  });

  for (final (size, text) in const [(Size(280, 653), 1.3), (Size(320, 568), 1.0), (Size(390, 844), 1.0), (Size(844, 390), 1.0)]) {
    testWidgets('${size.width.toInt()}×${size.height.toInt()} : recherche, voiture et absence sans débordement', (tester) async {
      appLanguage.value = AppLanguage.fr;
      await open(tester, size: size, text: text, before: (s) {
        final paid = {...reservationJson(s.voyageId, state: 'confirmed'), 'boardingAt': iso(tomorrow)};
        s.reservations.addAll([paid, {...reservationJson(s.voyageId, state: 'no_show', refund: 8400, fee: 30), 'boardingAt': iso(DateTime.now())}]);
        s.cars[paid['reservationId'] as String] = car(place: 'Yaoundé Mvan, devant la gare routière de Touristique Express');
        s.contestUntil = DateTime.now().add(const Duration(hours: 40));
        s.answer = (_, _, _, _) => {'voyages': [found(trip(['Yaoundé', 'Edéa', 'Douala']))], 'next': '1_a'};
      });
      expect(tester.takeException(), isNull);
      await bookings(tester);
      expect(find.text('CE 482 AK', skipOffstage: false), findsOneWidget);
      await tester.drag(find.byType(Scrollable).last, const Offset(0, -900));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('déclaré absent : contester depuis la réservation, tant que le serveur le permet, une seule fois', (tester) async {
    late Map<String, Object?> seat;
    final (_, server) = await open(tester, before: (s) {
      seat = {...reservationJson(s.voyageId, state: 'no_show', refund: 8400, fee: 30), 'boardingAt': iso(DateTime.now().subtract(const Duration(hours: 1)))};
      s..reservations.add(seat)..contestUntil = DateTime.now().add(const Duration(hours: 47));
    });
    await bookings(tester);
    expect(find.textContaining('t’a déclaré absent. Tu étais au rendez-vous\u00a0?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Contester'));
    await settle(tester);
    expect(find.text('Contester le paiement'), findsOneWidget);
    await tester.pageBack();
    await settle(tester);
    server.incidents.add({...server.incidentJson('open', [server.msg('report', 'client', 'J’étais au rendez-vous.')]),
      'reservationId': seat['reservationId'], 'category': 'payment'});
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    expect(find.widgetWithText(FilledButton, 'Contester'), findsNothing, reason: 'already contested');
    server..incidents.clear()..contestUntil = DateTime.now().subtract(const Duration(minutes: 1));
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    expect(find.widgetWithText(FilledButton, 'Contester'), findsNothing, reason: 'the 48 hours are over');
  });

  testWidgets('absent refusé sans preuve : le chauffeur lit quoi faire', (tester) async {
    final (_, server) = await open(tester, before: (s) => s..access = 'active'..mineHasVoyage = true
      ..absentProblem = const PhotoProblem(PhotoFailure.notEditable, 'ABSENCE_NOT_PROVEN'));
    await tester.tap(find.text('Mes voyages'));
    await settle(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Passagers'));
    await settle(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Déclarer absent'));
    await tester.pumpAndSettle();
    expect(find.textContaining('10 min après l’heure prévue, voyage démarré et position allumée'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Déclarer absent'));
    await settle(tester);
    expect(find.textContaining('Ton téléphone n’a pas montré ta voiture au rendez-vous.'), findsOneWidget);
    expect(server.absents, isEmpty);
  });
}
