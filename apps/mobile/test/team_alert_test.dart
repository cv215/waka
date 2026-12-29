import 'dart:async';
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
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_models.dart';
import 'package:waka_mobile/features/incidents/application/team_alert.dart';
import 'package:waka_mobile/features/incidents/presentation/urgency_sheet.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/driver_ride_page.dart';
import 'package:waka_mobile/features/voyages/presentation/voyages_page.dart';

import 'city_ride_test.dart' show RideFixture;
import 'driver_document_test.dart' as fixture;
import 'driver_ride_test.dart' show DriverFixture;
import 'voyage_live_test.dart' show RoadFixture, plainMap, reservation, start, stops;
import 'voyages_page_test.dart' show iso, settle;

const _alertId = '61111111-2222-4333-8444-555555555555', _rideId = '11111111-2222-4333-8444-555555555555';
const _bastos = RidePoint(3.893412, 11.512345);

/// The team's server: what it was told, and what it answers.
mixin _Team implements EmergencyAlertGateway {
  final touches = <({String key, String kind, String id, String? called, RidePoint? at})>[];
  final positions = <RidePoint>[];
  /// One answer per touch, then « told »; null: told.
  final refusals = <PhotoProblem?>[];
  Completer<void>? slow;
  @override
  Future<EmergencyReceipt> alertEmergency(LoginSession session, String client, String key, String reservationKind, String reservationId,
      {String? called, RidePoint? at}) async {
    touches.add((key: key, kind: reservationKind, id: reservationId, called: called, at: at));
    if (slow case final waiting?) await waiting.future;
    if (refusals.isNotEmpty) {
      final problem = refusals.removeAt(0);
      if (problem != null) throw problem;
    }
    return EmergencyReceipt(_alertId, DateTime.utc(2026, 12, 21, 21, 10), at != null);
  }
  @override
  Future<EmergencyReceipt> locateEmergency(LoginSession session, String client, String alertId, RidePoint at) async {
    expect(alertId, _alertId);
    positions.add(at);
    return EmergencyReceipt(alertId, DateTime.utc(2026, 12, 21, 21, 10), true);
  }
}

class _Client extends RideFixture with _Team { _Client(super.session); }
class _Driver extends DriverFixture with _Team { _Driver(super.session); }
class _Road extends RoadFixture with _Team { _Road(super.session); }

Future<(LoginFlow, T)> _signedIn<T extends LoginGateway>(WidgetTester tester, T Function(LoginSession) make, {Size size = const Size(390, 844)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  return (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final server = make(session);
    final login = LoginFlow(server, store);
    await login.initialize();
    return (login, server);
  }))!;
}

/// The sheet alone, on a trip of [login]; the calls it made, in order.
Future<List<String>> _sheet(WidgetTester tester, LoginFlow login, {Future<RidePoint?> Function()? quiet, Future<RidePoint?> Function()? asked,
    RidePoint? known, Future<bool> Function(String)? dial}) async {
  final calls = <String>[];
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(child: UrgencyButton(
    dial: (number) { calls.add(number); return dial == null ? Future.value(true) : dial(number); },
    trip: EmergencyTrip(login: login, kind: 'ride', reservationId: _rideId, known: () => known,
        quietPosition: quiet ?? () async => null, askedPosition: asked ?? () async => null),
  )))));
  await tester.tap(find.byKey(const Key('urgence')));
  await tester.pumpAndSettle();
  return calls;
}

String? _state(WidgetTester tester) {
  final found = find.byKey(const Key('equipe-etat'));
  return found.evaluate().isEmpty ? null : tester.widget<Text>(found).data;
}

Future<void> _close(WidgetTester tester, LoginFlow login) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(minutes: 2)); // no timer may outlive its minute
  login.dispose();
}

class _RealHttp extends HttpOverrides {}

void main() {
  tearDown(() => appLanguage.value = AppLanguage.fr);

  testWidgets('l’appel part d’abord et n’attend rien ; « prévenue » seulement quand le serveur l’a confirmé', (tester) async {
    final (login, server) = await _signedIn(tester, _Client.new);
    server.slow = Completer();
    final calls = await _sheet(tester, login);
    expect(_state(tester), isNull, reason: 'nothing said before a touch');
    await tester.tap(find.text('Appeler la police (117)'));
    expect(calls, ['117'], reason: 'the dialer opens in the touch itself');
    await tester.pump();
    expect(server.touches.single, (key: server.touches.single.key, kind: 'ride', id: _rideId, called: '117', at: null));
    expect(_state(tester), 'On prévient l’équipe Ouimoon…');
    expect(find.textContaining('est prévenue ('), findsNothing);
    server.slow!.complete();
    await tester.pumpAndSettle();
    expect(_state(tester), startsWith('L’équipe Ouimoon est prévenue ('));
    expect(_state(tester), endsWith('Elle n’a pas ta position\u00a0: ton téléphone ne l’a pas donnée.'));
    expect(find.textContaining('Ouimoon n’envoie pas de secours'), findsOneWidget);
    expect(find.textContaining('secours arrive'), findsNothing);
    // Closed and opened again: the same words, and no new touch.
    await tester.tap(find.text('Fermer'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('urgence')));
    await tester.pumpAndSettle();
    expect(_state(tester), startsWith('L’équipe Ouimoon est prévenue ('));
    expect(server.touches, hasLength(1));
    await _close(tester, login);
  });

  testWidgets('sans réseau : l’appel part quand même, l’alerte repart toute seule avec la même clé, sans doublon', (tester) async {
    final (login, server) = await _signedIn(tester, _Client.new);
    server.refusals.addAll(const [PhotoProblem(PhotoFailure.uncertain), PhotoProblem(PhotoFailure.unavailable)]);
    final calls = await _sheet(tester, login);
    await tester.tap(find.text('Appeler la gendarmerie (113)'));
    await tester.pump();
    await tester.pump();
    expect(calls, ['113']);
    expect(_state(tester), 'L’équipe Ouimoon n’est pas encore prévenue\u00a0: pas de réponse. On réessaie tout seul. N’attends pas\u00a0: appelle un des numéros ci-dessus.');
    // Even with the sheet closed.
    await tester.tap(find.text('Fermer'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(server.touches, hasLength(3));
    expect(server.touches.map((t) => t.key).toSet(), hasLength(1), reason: 'one touch, however often it is sent');
    await tester.tap(find.byKey(const Key('urgence')));
    await tester.pumpAndSettle();
    expect(_state(tester), startsWith('L’équipe Ouimoon est prévenue ('));
    await _close(tester, login);
  });

  testWidgets('toujours rien après une minute : dit tel quel, et « Réessayer » repart', (tester) async {
    final (login, server) = await _signedIn(tester, _Client.new);
    server.refusals.addAll(List.filled(6, const PhotoProblem(PhotoFailure.uncertain)));
    await _sheet(tester, login);
    await tester.tap(find.byKey(const Key('prevenir-equipe')));
    for (final seconds in [0, 2, 5, 10, 20, 30]) { await tester.pump(Duration(seconds: seconds)); await tester.pump(); }
    expect(server.touches, hasLength(6));
    expect(_state(tester), 'L’équipe Ouimoon n’est pas prévenue\u00a0: pas de réponse. Appelle un des numéros ci-dessus, puis réessaie.');
    await tester.tap(find.text('Réessayer de prévenir l’équipe'));
    await tester.pumpAndSettle();
    expect(server.touches, hasLength(7));
    expect(server.touches.last.called, isNull);
    expect(_state(tester), startsWith('L’équipe Ouimoon est prévenue ('));
    await _close(tester, login);
  });

  testWidgets('un refus du serveur ne se répète pas et ne dit jamais « prévenue »', (tester) async {
    for (final (problem, words) in const [
      (PhotoProblem(PhotoFailure.invalidResponse, 'REPORT_WINDOW_CLOSED'), null),
      (PhotoProblem(PhotoFailure.notFound, 'RESOURCE_NOT_FOUND'), 'n’a pas été prévenue\u00a0: ce trajet n’est plus en cours'),
      (PhotoProblem(PhotoFailure.denied), 'n’est pas prévenue\u00a0: tu n’es plus connecté'),
      (PhotoProblem(PhotoFailure.tooManyAttempts, 'TOO_MANY_REPORTS', Duration(minutes: 9)), 'Beaucoup d’appuis en peu de temps'),
    ]) {
      final (login, server) = await _signedIn(tester, _Client.new);
      server.refusals.add(problem);
      await _sheet(tester, login);
      await tester.tap(find.byKey(const Key('prevenir-equipe')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(minutes: 2));
      expect(server.touches, hasLength(1), reason: '${problem.code} ${problem.failure}');
      expect(_state(tester), contains(words ?? 'n’a pas été prévenue\u00a0: ce trajet n’est plus en cours'));
      expect(_state(tester), contains('appelle un des numéros ci-dessus'.substring(1)));
      await _close(tester, login);
    }
  });

  testWidgets('la position : lue sans question pendant un appel, demandée pour l’équipe seule, envoyée quand elle arrive', (tester) async {
    final (login, server) = await _signedIn(tester, _Client.new);
    final found = Completer<RidePoint?>();
    var asked = 0;
    await _sheet(tester, login, quiet: () => found.future, asked: () async { asked++; return const RidePoint(3.81, 11.52); });
    await tester.tap(find.text('Appeler les pompiers (118)'));
    await tester.pumpAndSettle();
    expect(asked, 0, reason: 'no question of the phone over the call');
    expect(_state(tester), isNot(contains('position')), reason: 'still looking: nothing said about it');
    found.complete(_bastos);
    await tester.pumpAndSettle();
    expect(server.positions, [_bastos]);
    expect(_state(tester), endsWith('Elle a reçu ta position.'));
    await tester.tap(find.byKey(const Key('prevenir-equipe')));
    await tester.pumpAndSettle();
    expect(asked, 1);
    expect(server.positions.last, const RidePoint(3.81, 11.52));
    expect(server.touches.map((t) => t.called), ['118', null]);
    await _close(tester, login);
  });

  testWidgets('la lecture de la position échoue : l’alerte tient sans elle', (tester) async {
    final (login, server) = await _signedIn(tester, _Client.new);
    await _sheet(tester, login, quiet: () async => throw StateError('gps'));
    await tester.tap(find.text('Appeler la police (117)'));
    await tester.pumpAndSettle();
    expect(server.touches, hasLength(1));
    expect(_state(tester), contains('ton téléphone ne l’a pas donnée'));
    await _close(tester, login);
  });

  testWidgets('petits téléphones : les trois appels restent entiers et la réponse se lit, droit ou couché', (tester) async {
    for (final size in const [Size(320, 568), Size(568, 320)]) {
      final (login, _) = await _signedIn(tester, _Client.new, size: size);
      await _sheet(tester, login);
      for (final label in ['Appeler la police (117)', 'Appeler la gendarmerie (113)', 'Appeler les pompiers (118)']) {
        final rect = tester.getRect(find.text(label));
        expect((Offset.zero & size).intersect(rect), rect, reason: '$label at $size');
      }
      await tester.tap(find.text('Appeler la police (117)'));
      await tester.pumpAndSettle();
      final words = tester.getRect(find.byKey(const Key('equipe-etat')));
      expect((Offset.zero & size).intersect(words), words, reason: 'read without scrolling at $size');
      expect(tester.takeException(), isNull);
      await _close(tester, login);
    }
  });

  testWidgets('sans trajet, ou avec un serveur qui ne sait pas prévenir : les numéros seulement', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: UrgencyButton())));
    await tester.tap(find.byKey(const Key('urgence')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('prevenir-equipe')), findsNothing);
    expect(find.text('Appeler la police (117)'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    final (login, _) = await _signedIn(tester, RideFixture.new);
    await _sheet(tester, login);
    expect(find.byKey(const Key('prevenir-equipe')), findsNothing);
    await _close(tester, login);
  });

  testWidgets('en anglais', (tester) async {
    appLanguage.value = AppLanguage.en;
    final (login, _) = await _signedIn(tester, _Client.new);
    await _sheet(tester, login);
    await tester.tap(find.text('Tell the Ouimoon team'));
    await tester.pumpAndSettle();
    expect(_state(tester), startsWith('The Ouimoon team has been told ('));
    expect(find.textContaining('Ouimoon does not send help'), findsOneWidget);
    await _close(tester, login);
  });

  testWidgets('course en ville : le client puis le chauffeur préviennent pour la bonne course', (tester) async {
    final (login, server) = await _signedIn(tester, (s) => _Client(s)..inProgress = true..rideState = 'boarded');
    await tester.pumpWidget(MaterialApp(home: CityRidePage(login: login, mapBuilder: plainMap, pollEvery: null, readPosition: () async => null,
        typingDelay: Duration.zero)));
    await settle(tester);
    await tester.tap(find.byKey(const Key('urgence')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('prevenir-equipe')));
    await settle(tester);
    expect((server.touches.single.kind, server.touches.single.id), ('ride', _rideId));
    await _close(tester, login);

    // Two clients: the one on board, whatever the order of the list.
    const coming = '21111111-2222-4333-8444-555555555555';
    final (driver, his) = await _signedIn(tester, (s) => _Driver(s)..offers = 0..accepted.addAll([coming, _rideId])
      ..states.addAll({coming: 'confirmed', _rideId: 'boarded'}), size: const Size(900, 2000));
    await tester.pumpWidget(MaterialApp(home: DriverRidePage(login: driver, mapBuilder: plainMap, readPosition: () async => _bastos,
        openLink: (_) async => true, pollEvery: null, presenceEvery: null, followEvery: null)));
    await settle(tester);
    await tester.tap(find.byKey(const Key('urgence')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('prevenir-equipe')));
    await settle(tester);
    expect((his.touches.single.kind, his.touches.single.id, his.touches.single.at), ('ride', _rideId, _bastos),
        reason: 'the car’s last position leaves with the alert');
    await _close(tester, driver);
  });

  testWidgets('voyage : « Urgence » pour le passager payé, même quand la page n’a pas pu se charger', (tester) async {
    for (final (state, broken, shown, now) in [('confirmed', false, true, start), ('boarded', true, true, start),
        ('awaiting_payment', false, false, start), ('confirmed', false, false, start.subtract(const Duration(days: 5))),
        ('confirmed', false, true, start.subtract(const Duration(minutes: 119)))]) {
      final (login, server) = await _signedIn(tester, _Road.new, size: const Size(320, 568));
      if (broken) server.problem = const PhotoProblem(PhotoFailure.uncertain);
      final seat = reservation(server.voyageId, state: state);
      await tester.pumpWidget(MaterialApp(home: VoyageLivePage(login: login, reservation: seat, mapBuilder: plainMap,
          readPosition: () async => null, now: () => now)));
      await settle(tester);
      expect(find.byKey(const Key('urgence')), shown ? findsOneWidget : findsNothing, reason: '$state $now');
      if (shown) {
        await tester.tap(find.byKey(const Key('urgence')));
        await settle(tester);
        await tester.tap(find.byKey(const Key('prevenir-equipe')));
        await settle(tester);
        expect((server.touches.single.kind, server.touches.single.id), ('voyage', seat.reservationId));
      }
      expect(tester.takeException(), isNull);
      await _close(tester, login);
    }
  });

  testWidgets('voyage : le chauffeur aussi, de deux heures avant le départ à un jour après l’arrivée', (tester) async {
    for (final (now, seated, button, team) in [
      (start, const [(0, 1, 'confirmed'), (0, 2, 'boarded')], true, true),
      (start, const [(0, 1, 'awaiting_payment')], true, false),
      (start.subtract(const Duration(hours: 3)), const [(0, 1, 'confirmed')], false, false),
      (stops.last.plannedAt.add(const Duration(hours: 25)), const [(0, 1, 'boarded')], false, false),
    ]) {
      final (login, server) = await _signedIn(tester, (s) => _Road(s)..seated = seated, size: const Size(390, 1200));
      final voyage = VoyageView.parse({
        'voyageId': server.voyageId, 'category': 'private', 'seats': 4, 'state': 'published',
        'stops': [for (final s in stops) {'place': s.place, 'plannedAt': iso(s.plannedAt)}],
        'prices': {'0-1': 4000, '0-2': 6000, '1-2': 2000}, 'availableSeats': {'0-1': 4, '0-2': 4, '1-2': 4},
        'createdAt': iso(start.subtract(const Duration(days: 2))), 'idempotentReplay': false, 'driverFirstName': 'Paul', 'vehicle': 'Toyota Hiace',
      });
      await tester.pumpWidget(MaterialApp(home: PassengersPage(login: login, voyage: voyage, readPosition: () async => null, now: () => now)));
      await settle(tester);
      expect(find.byKey(const Key('urgence')), button ? findsOneWidget : findsNothing, reason: '$now');
      if (button) {
        await tester.tap(find.byKey(const Key('urgence')));
        await settle(tester);
        expect(find.text('Appeler la police (117)'), findsOneWidget);
        expect(find.byKey(const Key('prevenir-equipe')), team ? findsOneWidget : findsNothing);
        if (team) {
          await tester.tap(find.byKey(const Key('prevenir-equipe')));
          await settle(tester);
          expect(server.touches.single.kind, 'voyage');
        }
      }
      await _close(tester, login);
    }
  });

  test('ce qui part au serveur, et une réponse à laquelle un champ s’ajoute', () => HttpOverrides.runWithHttpOverrides(() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final seen = <(String, String, String?, Object?)>[];
    server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join());
      seen.add((request.method, request.uri.path, request.headers.value('Idempotency-Key'), body));
      request.response.statusCode = seen.length == 1 ? 201 : 200;
      request.response.headers..set('Cache-Control', 'no-store')..set('Content-Type', 'application/json');
      request.response.add(utf8.encode(jsonEncode({'alertId': _alertId, 'firstAt': '2026-12-21T21:10:00Z', 'lastAt': '2026-12-21T21:10:00Z',
        'presses': 1, 'positionKept': seen.length == 3, 'idempotentReplay': false, 'added': 'later'})));
      await request.response.close();
    });
    final client = LoginClient(LocalApiConfiguration.parse(environment: 'dev', baseUrl: 'http://127.0.0.1:${server.port}', releaseMode: false));
    final session = fixture.grant(), key = randomLoginId(), instance = randomLoginId();
    expect((await client.alertEmergency(session, instance, key, 'ride', _rideId, called: '117', at: const RidePoint(3.8934124, 11.5))).positionKept, isFalse);
    await client.alertEmergency(session, instance, key, 'voyage', _rideId);
    expect((await client.locateEmergency(session, instance, _alertId, _bastos)).positionKept, isTrue);
    expect(seen[0].$4, {'reservationKind': 'ride', 'reservationId': _rideId, 'called': '117', 'latitude': 3.893412, 'longitude': 11.5});
    expect((seen[0].$1, seen[0].$2, seen[0].$3), ('POST', '/api/v1/emergency-alerts', key));
    expect(seen[1].$4, {'reservationKind': 'voyage', 'reservationId': _rideId});
    expect((seen[2].$1, seen[2].$2), ('PUT', '/api/v1/emergency-alerts/$_alertId/position'));
    expect(() => client.alertEmergency(session, instance, key, 'taxi', _rideId), throwsA(isA<PhotoProblem>()));
    client.dispose();
    await server.close(force: true);
  }, _RealHttp()));
}
