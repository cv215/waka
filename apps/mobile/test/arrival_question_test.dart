import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/platform/stay_online.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/core/presentation/outcome_line.dart';
import 'package:waka_mobile/features/home/presentation/activity_detail_page.dart' show activityMoment;
import 'package:waka_mobile/features/home/presentation/home_shell.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/incidents/data/permitted_position.dart';
import 'package:waka_mobile/features/incidents/presentation/incident_forms.dart' show disputeUntilText;
import 'package:waka_mobile/features/payments/presentation/wallet_page.dart';
import 'package:waka_mobile/features/rides/presentation/arrival_question.dart' show askArrival, askedAgainEvery, clientPlace, placeWithinMetres, ringForAnswer;
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/driver_ride_page.dart';

import 'city_ride_test.dart' show fakeRideMap;
import 'driver_document_test.dart' as fixture;
import 'driver_ride_test.dart' show DriverFixture, openDrivingPanel;
import 'voyages_page_test.dart' show departure, iso, settle;

const _ride = '11111111-2222-4333-8444-555555555555';
const _incident = '91111111-2222-4333-8444-555555555555';
/// The arrival of the fixtures' ride, and a place 2.9 km before it.
const _arrival = RidePoint(3.8935, 11.509), _far = RidePoint(3.8667, 11.5167);

Map<String, Object?> _row({String id = _ride, String role = 'client', String state = 'asked', int? metres = 3152, DateTime? until, int driverXaf = 0}) => {
  'reservationId': id, 'viewerRole': role, 'state': state, 'createdAt': '2026-12-16T17:02:00Z',
  'answerBefore': state == 'asked' ? '${(until ?? DateTime.now().toUtc().add(const Duration(hours: 4))).toIso8601String().split('.').first}Z' : null,
  'metres': metres, 'driverXaf': driverXaf, 'incidentId': state == 'disputed' ? _incident : null,
};

/// Founder, 16 December 2026 (« Demander au client »): a stand-in server that asks the client whether they arrived.
class ArrivalFixture extends DriverFixture implements ArrivalGateway {
  ArrivalFixture(super.session);
  List<Map<String, Object?>> rows = [];
  final said = <bool>[];
  PhotoProblem? refusal;
  /// The waiting rides cannot be read.
  bool unread = false;
  /// How many times they were asked for.
  int reads = 0;
  /// A slow network: the answer waits for this.
  Completer<void>? held;
  /// What the list becomes once the driver ended the ride.
  List<Map<String, Object?>>? afterFinish;

  @override
  Future<CityRideView?> activeRide(LoginSession s, String c) async => inProgress ? CityRideView.parse(rideJson()) : null;
  /// Where its car is, for the client; where the ride starts, when it is not the usual place.
  RidePoint? car, from;
  @override
  Map<String, Object?> rideJson() => {...super.rideJson(), if (from case final start?) 'pickup': start.toJson(), if (car case final at?) ...{'driverPosition': at.toJson(), 'driverPositionAt': iso(departure.add(fixOffset))}};
  /// The followed ride as its client reads it, with what he paid; its driver reads his share only.
  bool asClient = false;
  @override
  Future<CityRideView> cityRide(LoginSession s, String c, String id) async =>
      asClient ? CityRideView.parse(rideJson()) : await super.cityRide(s, c, id);
  @override
  Future<List<ArrivalQuestionView>> arrivals(LoginSession s, String c) async {
    reads++;
    if (held case final wait?) await wait.future;
    if (unread) throw const PhotoProblem(PhotoFailure.unavailable);
    return ArrivalQuestionView.parseList(rows);
  }
  @override
  Future<ArrivalQuestionView> answerArrival(LoginSession s, String c, String rideId, bool arrived) async {
    if (refusal case final problem?) throw problem;
    said.add(arrived);
    rows = arrived ? [] : [_row(id: rideId, state: 'disputed')];
    return ArrivalQuestionView.parse(_row(state: arrived ? 'confirmed' : 'disputed'));
  }
  /// Where the client's phone said it was, and what the server then answers.
  final places = <RidePoint>[];
  List<Map<String, Object?>>? afterPlace;
  @override
  Future<void> arrivalPosition(LoginSession s, String c, String rideId, RidePoint here) async {
    places.add(here);
    rows = afterPlace ?? rows;
  }
  @override
  Future<CityRideView> driverRideAction(LoginSession s, String c, String id, String action, String? code) async {
    final done = await super.driverRideAction(s, c, id, action, code);
    if (action == 'finish' && afterFinish != null) rows = afterFinish!;
    return done;
  }
}

Future<(LoginFlow, ArrivalFixture)> _login(WidgetTester tester, Size size, void Function(ArrivalFixture)? before) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  return (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = ArrivalFixture(session);
    before?.call(gateway);
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
}

Future<ArrivalFixture> _client(WidgetTester tester, {void Function(ArrivalFixture)? before, Size size = const Size(390, 844),
    Duration? pollEvery, Future<void> Function(WidgetTester) after = settle}) async {
  final (login, gateway) = await _login(tester, size, before);
  await tester.pumpWidget(MaterialApp(home: HomeShell(login: login, voyages: const Text('voyages'),
      course: CityRidePage(login: login, mapBuilder: fakeRideMap, pollEvery: pollEvery, readPosition: () async => null))));
  await after(tester);
  return gateway;
}

/// A search turns for as long as it runs: never « settled ».
Future<void> _moments(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// The sign beside this sentence: its shape says it before the words.
Outcome _sign(WidgetTester tester, String words) =>
    tester.widget<OutcomeLine>(find.ancestor(of: find.textContaining(words), matching: find.byType(OutcomeLine)).first).outcome;

Future<ArrivalFixture> _driver(WidgetTester tester, RidePoint? gps, {void Function(ArrivalFixture)? before, Duration? pollEvery,
    Future<void> Function(WidgetTester) after = settle}) async {
  final (login, gateway) = await _login(tester, const Size(900, 2600), (server) {
    server.rideState = 'boarded';
    server.accepted.add(_ride);
    server.offers = 0;
    before?.call(server);
  });
  await tester.pumpWidget(MaterialApp(home: DriverRidePage(login: login, mapBuilder: fakeRideMap, readPosition: () async => gps,
      pollEvery: pollEvery, presenceEvery: null)));
  await after(tester);
  return gateway;
}

void main() {
  test('lecture stricte de la question', () {
    final view = ArrivalQuestionView.parse(_row(metres: null));
    expect(ArrivalQuestionView.parseList([for (var i = 0; i < 50; i++) _row()]), hasLength(50), reason: 'as many as the server sends');
    expect(() => ArrivalQuestionView.parseList([for (var i = 0; i < 51; i++) _row()]), throwsA(isA<PhotoProblem>()));
    expect(view.metres, isNull);
    expect(view.answerBefore, isNotNull);
    for (final wrong in <Map<String, Object?>>[
      {..._row(), 'state': 'paid'}, {..._row(), 'viewerRole': 'admin'}, {..._row(), 'metres': -1}, {..._row(), 'metres': '3'},
      {..._row(), 'driverXaf': 279}, {..._row(), 'priceXaf': 320}, {..._row(), 'answerBefore': null},
      {..._row(state: 'disputed'), 'incidentId': 'x'}, {..._row()}..remove('metres'), {..._row(), 'createdAt': null},
    ]) {
      expect(() => ArrivalQuestionView.parse(wrong), throwsA(isA<PhotoProblem>()), reason: '$wrong');
    }
  });

  testWidgets('la question envoie la position du client, et dit alors dix minutes (fondateur, 31 décembre)', (tester) async {
    addTearDown(() => clientPlace = () async => null);
    final long = DateTime.now().toUtc().add(const Duration(hours: 4)), short = DateTime.now().toUtc().add(const Duration(minutes: 10));
    // Refused or unknown: nothing is sent, and the sheet never promises that silence pays.
    clientPlace = () async => null;
    var server = await _client(tester, before: (s) => s.rows = [_row(until: long)]);
    expect(server.places, isEmpty);
    expect(find.textContaining('Si ton téléphone est loin de l’arrivée, l’assistance décide.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    clientPlace = () async => _arrival;
    server = await _client(tester, before: (s) => s..rows = [_row(until: long)]..afterPlace = [_row(until: short)]);
    expect(server.places, [_arrival]);
    expect(find.textContaining('Ensuite, il est payé.'), findsOneWidget);
    expect(find.textContaining(disputeUntilText(DateTime.parse('${short.toIso8601String().split('.').first}Z'), DateTime.now())), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    // Opened long after the end: the person has gone on, and their place stays on their phone.
    server = await _client(tester, before: (s) => s.rows = [_row(until: DateTime.now().toUtc().add(const Duration(minutes: 40)))]);
    expect(server.places, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('position trop vague : inconnue, jamais « loin » ni « à l’arrivée » ; l’urgence la prend quand même', (tester) async {
    const phone = MethodChannel('flutter.baseflow.com/geolocator');
    var metres = 2000.0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(phone, (call) async => switch (call.method) {
      'checkPermission' => 2,
      'getCurrentPosition' => {'latitude': _arrival.latitude, 'longitude': _arrival.longitude, 'timestamp': DateTime.now().millisecondsSinceEpoch,
        'accuracy': metres, 'altitude': 0.0, 'heading': 0.0, 'speed': 0.0, 'speed_accuracy': 0.0, 'altitude_accuracy': 0.0, 'heading_accuracy': 0.0},
      _ => null,
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(phone, null));
    expect(await permittedPosition(within: placeWithinMetres), isNull, reason: '« position approximative »');
    expect((await permittedPosition())?.latitude, _arrival.latitude);
    metres = 35;
    expect((await permittedPosition(within: placeWithinMetres))?.latitude, _arrival.latitude);
  });

  testWidgets('course fermée par Ouimoon, ou distance inconnue : rien ne promet que le silence protège', (tester) async {
    await _client(tester, before: (s) => s.rows = [_row(metres: null)]);
    expect(find.textContaining('Ensuite, il peut être payé sans ta réponse.'), findsOneWidget);
    expect(find.textContaining('l’assistance décide'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  // A search may last three minutes: its ride must still say when its client is at the arrival.
  testWidgets('une longue recherche, puis la course : la proximité de l’arrivée est dite quand même', (tester) async {
    addTearDown(() => clientPlace = () async => null);
    clientPlace = () async => _arrival;
    final server = await _client(tester, before: (s) => s..searchRunning = true..asClient = true..car = _arrival, pollEvery: const Duration(seconds: 4), after: _moments);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 10));
    }
    await _moments(tester);
    expect(server.places, isEmpty);
    server..searchState = 'matched'..rideState = 'boarded';
    await tester.pump(const Duration(seconds: 5));
    await _moments(tester);
    await tester.pump(const Duration(seconds: 46));
    await _moments(tester);
    expect(server.places, [_arrival]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('à bord, seule la proximité de l’arrivée est dite', (tester) async {
    addTearDown(() => clientPlace = () async => null);
    // The car still far from the arrival: the phone's position is not even read.
    for (final (here, near, said, asked) in [(_far, true, 0, 1), (_arrival, true, 1, 1), (_arrival, false, 0, 0)]) {
      var read = 0;
      clientPlace = () async { read++; return here; };
      final server = await _client(tester, before: (s) => s..rideState = 'boarded'..inProgress = true..asClient = true..freshPosition = !near,
          pollEvery: const Duration(seconds: 4), after: _moments);
      await tester.pump(const Duration(seconds: 46));
      await _moments(tester);
      expect(server.places, hasLength(said));
      expect(read, asked);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 60));
      expect(server.places, hasLength(said), reason: 'nothing once the page is gone');
    }
  });

  testWidgets('à l’ouverture, le client est interrogé ; « Oui » répond une fois et referme', (tester) async {
    final until = DateTime.now().toUtc().add(const Duration(hours: 4));
    final server = await _client(tester, before: (s) => s.rows = [_row(until: until)]);
    expect(find.text('Es-tu bien arrivé ?'), findsOneWidget);
    expect(find.textContaining('à 3,2 km de ton arrivée'), findsOneWidget);
    expect(find.text('Course du ${activityMoment(DateTime.utc(2026, 12, 16, 17, 2))}'), findsOneWidget, reason: 'which ride, as in Activité');
    expect(find.textContaining(disputeUntilText(until, DateTime.now())), findsOneWidget);
    expect(find.textContaining('ton argent reste bloqué'), findsOneWidget);
    await tester.tap(find.text('Oui, je suis arrivé'));
    await settle(tester);
    expect(server.said, [true]);
    expect(find.text('Es-tu bien arrivé ?'), findsNothing);
    expect(find.text('Merci. Ton chauffeur est payé.'), findsOneWidget);
  });

  // Founder, 1 January 2027: « une alerte insistante est envoyé au client ».
  testWidgets('sans réponse, la question sonne encore à l’écran, puis revient avec le son, deux fois au plus', (tester) async {
    final before = ringForAnswer;
    var heard = 0;
    ringForAnswer = () => heard++;
    addTearDown(() => ringForAnswer = before);
    final question = find.text('Es-tu bien arrivé\u00a0?');
    final server = await _client(tester, before: (s) => s.rows = [_row(until: DateTime.now().toUtc().add(const Duration(minutes: 60)))]);
    expect(question, findsOneWidget);
    expect(find.textContaining('Ensuite, il est payé. Si ton téléphone est loin de l’arrivée, l’assistance décide.'), findsOneWidget);
    expect(heard, 0, reason: 'the first time, the notification has rung');
    for (var i = 0; i < 4; i++) {
      await tester.pump(askedAgainEvery);
    }
    expect(heard, 2, reason: 'left on the screen: twice, then silence');
    for (final back in [3, 4]) {
      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(question, findsNothing);
      await tester.pump(askedAgainEvery - const Duration(seconds: 5));
      await settle(tester);
      expect(question, findsNothing);
      await tester.pump(const Duration(seconds: 6));
      await settle(tester);
      expect(question, findsOneWidget, reason: 'closed without an answer, it comes back');
      expect(heard, back);
    }
    await tester.tapAt(const Offset(20, 20));
    await settle(tester);
    await tester.pump(askedAgainEvery * 2);
    await settle(tester);
    expect(question, findsNothing, reason: 'twice at most until he comes back to the app');
    expect(server.said, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('laissée à l’écran après le délai, ou réglée ailleurs : elle le dit, et ne sonne plus', (tester) async {
    final before = ringForAnswer;
    var heard = 0;
    ringForAnswer = () => heard++;
    addTearDown(() => ringForAnswer = before);
    for (final minutes in [1, 60]) {
      final server = await _client(tester, before: (s) => s.rows = [_row(until: DateTime.now().toUtc().add(Duration(minutes: minutes)))]);
      expect(find.text('Oui, je suis arrivé'), findsOneWidget);
      server.rows = [];
      await tester.pump(minutes == 1 ? const Duration(minutes: 3) : askedAgainEvery);
      await settle(tester);
      expect(find.textContaining('Cette course n’attend plus ta réponse.'), findsOneWidget);
      expect(find.text('Oui, je suis arrivé'), findsNothing);
      expect(heard, 0);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('rappel tombé pendant une autre course, ou sans réseau : il ne compte pas et revient', (tester) async {
    final question = find.text('Es-tu bien arrivé\u00a0?');
    final server = await _client(tester, before: (s) => s.rows = [_row()], after: _moments);
    expect(question, findsOneWidget);
    await tester.tapAt(const Offset(20, 20));
    await _moments(tester);
    Future<void> wait() async {
      await tester.pump(askedAgainEvery);
      await _moments(tester);
    }
    server.unread = true;
    await wait();
    expect(question, findsNothing);
    server..unread = false..inProgress = true;
    await wait();
    expect(question, findsNothing, reason: 'never over another ride');
    server.inProgress = false;
    await wait();
    expect(question, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('réseau perdu à l’ouverture ou au retour : la question vient seule dès qu’il revient, sans rien relire ensuite', (tester) async {
    final server = await _client(tester, before: (s) => s..rows = [_row()]..unread = true);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsNothing);
    final opened = server.reads;
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(server.reads, opened + 1, reason: 'read again, more and more rarely');
    await tester.pump(const Duration(seconds: 3));
    expect(server.reads, opened + 1);
    server.unread = false;
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsOneWidget);
    await tester.tap(find.text('Oui, je suis arrivé'));
    await settle(tester);
    expect(server.said, [true]);
    // Read and answered: nothing is asked of the server again by itself.
    final answered = server.reads;
    await tester.pump(const Duration(minutes: 1));
    expect(server.reads, answered);

    // Back in the app, in a dead zone.
    void life(AppLifecycleState state) => tester.binding.handleAppLifecycleStateChanged(state);
    void leave() => [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused].forEach(life);
    void back() => [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed].forEach(life);
    leave();
    server..rows = [_row()]..unread = true;
    back();
    await settle(tester);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsNothing);
    // Put away again: the phone's own notification rings, and nothing is read behind.
    leave();
    final away = server.reads;
    await tester.pump(const Duration(minutes: 2));
    expect(server.reads, away);
    server.unread = false;
    back();
    await settle(tester);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('réseau perdu longtemps : une minute au plus après son retour, la question est là ; l’écran fermé, plus rien n’est lu', (tester) async {
    final server = await _client(tester, before: (s) => s..rows = [_row()]..unread = true);
    final opened = server.reads;
    await tester.pump(const Duration(seconds: 3));
    for (var second = 0; second < 6 * 60; second += 10) {
      await tester.pump(const Duration(seconds: 10));
      await tester.pump();
    }
    expect(server.reads - opened, inInclusiveRange(8, 12), reason: 'neither forgotten nor hammering the server');
    server.unread = false;
    await tester.pump(const Duration(seconds: 60));
    await settle(tester);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    // Signed out, or the app closed, while it waits to read again.
    final gone = await _client(tester, before: (s) => s..rows = [_row()]..unread = true);
    await tester.pumpWidget(const SizedBox());
    final left = gone.reads;
    await tester.pump(const Duration(minutes: 3));
    expect(gone.reads, left);
  });

  testWidgets('la question reprise seule ne s’empile pas sur une feuille ouverte : elle attend qu’elle se ferme', (tester) async {
    final server = await _client(tester, before: (s) => s..rows = [_row()]..unread = true);
    final host = tester.element(find.text('voyages', skipOffstage: false));
    showModalBottomSheet<void>(context: host, useRootNavigator: true, builder: (_) => const Text('bons plans'));
    await settle(tester);
    expect(find.text('bons plans'), findsOneWidget);
    server.unread = false;
    await tester.pump(const Duration(seconds: 60));
    await settle(tester);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsNothing);
    expect(find.text('bons plans'), findsOneWidget, reason: 'nothing closes what the person reads');
    await tester.tapAt(const Offset(20, 20));
    await settle(tester);
    await tester.pump(const Duration(seconds: 60));
    await settle(tester);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('une autre course en cours à l’ouverture : la question vient seule une fois qu’elle est finie', (tester) async {
    final server = await _client(tester, before: (s) => s..rows = [_row(id: _incident)]..inProgress = true, after: _moments);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsNothing);
    server.inProgress = false;
    await tester.pump(const Duration(seconds: 60));
    await _moments(tester);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('une feuille ouverte pendant la lecture n’est pas recouverte non plus', (tester) async {
    final server = await _client(tester, before: (s) => s..rows = [_row()]..unread = true);
    server..unread = false..held = Completer<void>();
    await tester.pump(const Duration(seconds: 3));
    showModalBottomSheet<void>(context: tester.element(find.text('voyages', skipOffstage: false)), useRootNavigator: true, builder: (_) => const Text('bons plans'));
    await settle(tester);
    server.held!.complete();
    server.held = null;
    await settle(tester);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsNothing);
    await tester.tapAt(const Offset(20, 20));
    await settle(tester);
    await tester.pump(const Duration(seconds: 60));
    await settle(tester);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('rappel de cinq minutes tombé sans réseau : une minute au plus après son retour, la question est là', (tester) async {
    final question = find.text('Es-tu bien arrivé\u00a0?');
    final server = await _client(tester, before: (s) => s.rows = [_row()]);
    await tester.tapAt(const Offset(20, 20));
    await settle(tester);
    expect(question, findsNothing);
    // Back in the app without network just before the reminder, which finds none either.
    await tester.pump(const Duration(minutes: 4));
    server.unread = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    for (var second = 0; second < 90; second += 10) {
      await tester.pump(const Duration(seconds: 10));
      await tester.pump();
    }
    expect(question, findsNothing);
    server.unread = false;
    await tester.pump(const Duration(seconds: 60));
    await settle(tester);
    expect(question, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('rappel sans réseau, application jamais quittée : repris dans la minute, avec le son', (tester) async {
    final before = ringForAnswer;
    var heard = 0;
    ringForAnswer = () => heard++;
    addTearDown(() => ringForAnswer = before);
    final question = find.text('Es-tu bien arrivé\u00a0?');
    final server = await _client(tester, before: (s) => s.rows = [_row()]);
    await tester.tapAt(const Offset(20, 20));
    await settle(tester);
    server.unread = true;
    await tester.pump(askedAgainEvery);
    await settle(tester);
    expect(question, findsNothing);
    server.unread = false;
    await tester.pump(const Duration(seconds: 60));
    await settle(tester);
    expect(question, findsOneWidget);
    expect(heard, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('onglet caché quand le rappel tombe : rien n’est lu derrière, et le retour ouvre une seule question', (tester) async {
    final question = find.text('Es-tu bien arrivé\u00a0?');
    final server = await _client(tester, before: (s) => s.rows = [_row()]);
    await tester.tapAt(const Offset(20, 20));
    await settle(tester);
    [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused].forEach(tester.binding.handleAppLifecycleStateChanged);
    final away = server.reads;
    await tester.pump(askedAgainEvery * 2);
    expect(server.reads, away);
    [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed].forEach(tester.binding.handleAppLifecycleStateChanged);
    await settle(tester);
    expect(question, findsOneWidget);
    await tester.tapAt(const Offset(20, 20));
    await settle(tester);
    expect(question, findsNothing, reason: 'one sheet only');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('bouton touché pendant une lecture lente : il ne reste pas muet, et une seule question s’ouvre', (tester) async {
    final (login, server) = await _login(tester, const Size(390, 844), (s) => s.rows = [_row()]);
    late BuildContext host;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (context) { host = context; return const Text('page'); }))));
    for (final found in [false, true]) {
      server..held = Completer<void>()..rows = found ? [_row()] : [];
      final first = askArrival(host, login);
      unawaited(askArrival(host, login, rideId: _ride, touched: true));
      await settle(tester);
      server.held!.complete();
      server.held = null;
      await settle(tester);
      expect(find.text('Es-tu bien arrivé\u00a0?'), found ? findsOneWidget : findsNothing);
      expect(find.textContaining('Cette course n’attend plus ta réponse.'), found ? findsNothing : findsOneWidget);
      if (!found) {
        expect(await first, isTrue);
        ScaffoldMessenger.of(host).clearSnackBars();
        await settle(tester);
        continue;
      }
      await tester.tapAt(const Offset(20, 20));
      await settle(tester);
      expect(find.text('Es-tu bien arrivé\u00a0?'), findsNothing, reason: 'one sheet only');
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('retour depuis une autre fenêtre : la question est lue aussitôt, sans attendre que l’écran bouge', (tester) async {
    final server = await _client(tester);
    final before = server.reads;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50))); // no frame
    expect(server.reads, before + 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Android, application ouverte : la fin de la course se fait entendre par le téléphone', (tester) async {
    final sent = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(PhoneStayOnline.channel, (call) async {
      if (call.method == 'newRide') sent.add((call.arguments as Map)['title'] as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(PhoneStayOnline.channel, null));
    final server = await _client(tester, pollEvery: const Duration(seconds: 2), before: (s) => s..inProgress = true..rideState = 'boarded');
    expect(sent, isEmpty);
    server..rideState = 'finished'..rows = [_row()];
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(sent, ['Es-tu bien arrivé\u00a0?']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('une question répondue ne revient pas et ne sonne plus', (tester) async {
    final before = ringForAnswer;
    var heard = 0;
    ringForAnswer = () => heard++;
    addTearDown(() => ringForAnswer = before);
    await _client(tester, before: (s) => s.rows = [_row()]);
    await tester.tap(find.text('Oui, je suis arrivé'));
    await settle(tester);
    await tester.pump(askedAgainEvery * 2);
    await settle(tester);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsNothing);
    expect(heard, 0);
    await tester.pumpWidget(const SizedBox());
  });

  // Founder, 1 January 2027: « toujours avertir au chauffeur de terminer la course [...] et au client de valider la fin ».
  for (final near in [true, false]) {
    testWidgets('à bord, ${near ? 'près de l’arrivée, le client sait qu’il devra le dire' : 'encore loin, rien ne lui est demandé'}', (tester) async {
      await _client(tester, before: (s) => s..rideState = 'boarded'..inProgress = true..asClient = true..car = near ? const RidePoint(3.8905, 11.5098) : _far,
          pollEvery: const Duration(seconds: 3), after: _moments);
      expect(find.text('En descendant, valide ton arrivée\u00a0: la question s’affiche ici dès que ton chauffeur termine.'), near ? findsOneWidget : findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('course très courte : « Termine la course » ne se dit pas avant la moitié du trajet', (tester) async {
    var here = const RidePoint(3.8924, 11.509); // 120 m before the arrival, of a ride of 200 m
    final (login, _) = await _login(tester, const Size(900, 2600), (s) { s..rideState = 'boarded'..offers = 0..from = const RidePoint(3.8917, 11.509); s.accepted.add(_ride); });
    await tester.pumpWidget(MaterialApp(home: DriverRidePage(login: login, mapBuilder: fakeRideMap, readPosition: () async => here,
        newRideAlert: () => true, pollEvery: const Duration(hours: 1), presenceEvery: const Duration(seconds: 10), followEvery: const Duration(seconds: 10))));
    await _moments(tester);
    await openDrivingPanel(tester);
    final end = find.textContaining('Termine la course dès que ton client descend, et rappelle-lui');
    await tester.pump(const Duration(seconds: 11));
    await _moments(tester);
    expect(end, findsNothing);
    here = const RidePoint(3.8930, 11.509);
    await tester.pump(const Duration(seconds: 11));
    await _moments(tester);
    expect(end, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('chauffeur à l’arrivée : sa carte lui dit de terminer ; reparti sans le faire, l’oubli sonne une fois', (tester) async {
    var here = _far, heard = 0;
    final (login, _) = await _login(tester, const Size(900, 2600), (s) { s..rideState = 'boarded'..offers = 0; s.accepted.add(_ride); });
    await tester.pumpWidget(MaterialApp(home: DriverRidePage(login: login, mapBuilder: fakeRideMap, readPosition: () async => here,
        newRideAlert: () { heard++; return true; }, pollEvery: const Duration(hours: 1), presenceEvery: const Duration(seconds: 10), followEvery: const Duration(seconds: 10))));
    Future<void> at(RidePoint point) async {
      here = point;
      await tester.pump(const Duration(seconds: 11));
      await _moments(tester);
    }
    await _moments(tester);
    await at(_far);
    await openDrivingPanel(tester);
    final end = find.text('Termine la course dès que ton client descend, et rappelle-lui de valider son arrivée\u00a0: tu es payé aussitôt.');
    final forgotten = find.textContaining('As-tu oublié de terminer la course\u00a0?');
    expect(end, findsNothing);
    await at(_arrival);
    expect(end, findsOneWidget);
    expect(heard, 0);
    await at(const RidePoint(3.8908, 11.509)); // 300 m away: still looking for a place to stop
    expect(forgotten, findsNothing);
    await at(const RidePoint(3.8880, 11.509));
    expect(forgotten, findsWidgets);
    expect(end, findsNothing);
    expect(heard, 1);
    // While he drives, the panel is closed: the short line stays in the bar, long after the voice and the card of five seconds.
    await tester.tap(find.byTooltip('Réduire le panneau de conduite'));
    await _moments(tester);
    await at(_far);
    await at(_far);
    final bar = find.descendant(of: find.byKey(const Key('barre-conduite')), matching: find.text('As-tu oublié de terminer la course\u00a0?'));
    expect(bar, findsOneWidget);
    await tester.tap(bar);
    await _moments(tester);
    expect(find.textContaining('Tant qu’elle reste ouverte, ton argent attend.'), findsOneWidget);
    await at(_arrival);
    await at(_far);
    expect(heard, 1, reason: 'asked once');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('« Non » : l’argent reste bloqué, et le client peut dire ce qui s’est passé', (tester) async {
    final server = await _client(tester, before: (s) => s.rows = [_row(metres: null)]);
    expect(find.textContaining('km de ton arrivée'), findsNothing, reason: 'nothing claimed when the place is unknown');
    await tester.tap(find.text('Non'));
    await settle(tester);
    expect(server.said, [false]);
    expect(find.text('C’est noté'), findsOneWidget);
    expect(find.textContaining('Ton argent reste bloqué'), findsOneWidget);
    expect(find.text('Dire ce qui s’est passé'), findsOneWidget);
    await tester.tap(find.text('Dire ce qui s’est passé'));
    await settle(tester);
    expect(find.text('Écris ton message ici'), findsOneWidget);
  });

  testWidgets('un refus du serveur se lit dans la question, et rien ne dit que c’est fait', (tester) async {
    final server = await _client(tester, before: (s) {
      s.rows = [_row()];
      s.refusal = const PhotoProblem(PhotoFailure.uncertain);
    });
    await tester.tap(find.text('Oui, je suis arrivé'));
    await settle(tester);
    expect(find.text('La réponse n’est pas arrivée. Réessaie.'), findsOneWidget);
    server.refusal = const PhotoProblem(PhotoFailure.notEditable, 'ANSWER_CLOSED');
    await tester.tap(find.text('Non'));
    await settle(tester);
    expect(find.text('Cette course n’attend plus ta réponse. Un problème\u00a0? Signale-le dans Activité.'), findsOneWidget);
    expect(find.text('C’est noté'), findsNothing);
    expect(find.text('Fermer'), findsOneWidget);
  });

  testWidgets('la question arrive dès que la course suivie à l’écran se termine', (tester) async {
    final server = await _client(tester, pollEvery: const Duration(seconds: 2), before: (s) {
      s.inProgress = true;
      s.rideState = 'boarded';
    });
    expect(find.text('Es-tu bien arrivé ?'), findsNothing);
    server.rideState = 'finished';
    server.rows = [_row()];
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(find.text('Es-tu bien arrivé ?'), findsOneWidget);
  });

  // Seen on two phones, 16 December 2026: a question left without an answer opened over the next ride, with three minutes to pay.
  for (final (name, busy) in <(String, void Function(ArrivalFixture, bool))>[
    ('une course à payer', (s, on) => s.inProgress = on),
    ('une recherche en cours', (s, on) => s.searchRunning = on),
  ]) {
    testWidgets('la question d’une course passée ne couvre jamais $name ; elle revient après', (tester) async {
      final server = await _client(tester, after: _moments, before: (s) {
        s.rows = [_row(id: _incident)];
        busy(s, true);
      });
      expect(find.text('Es-tu bien arrivé\u00a0?'), findsNothing);
      busy(server, false);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _moments(tester);
      expect(find.text('Es-tu bien arrivé\u00a0?'), findsOneWidget);
    });
  }

  testWidgets('chauffeur : sa part reprise par l’assistance ne se dit ni gagnée ni dans ses gains', (tester) async {
    final server = await _driver(tester, _arrival, before: (s) => s.afterFinish = [_row(role: 'driver', state: 'disputed', driverXaf: 333)]);
    await tester.tap(find.text('Terminer la course'));
    await settle(tester);
    expect(find.text('Course terminée\u00a0: ta part attend la décision de l’assistance.'), findsOneWidget);
    server.rows = [];
    server.share = 0;
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.text('Course terminée\u00a0: ta part a été reprise après la décision de l’assistance.'), findsOneWidget);
    expect(_sign(tester, 'ta part a été reprise'), Outcome.bad);
    expect(find.text('1 place · aucun gain'), findsOneWidget);
    expect(find.textContaining('gagné'), findsNothing);
    expect(find.textContaining('dans tes gains'), findsNothing);
  });

  testWidgets('à la fin d’une course, rien n’est demandé sur une autre', (tester) async {
    final server = await _client(tester, pollEvery: const Duration(seconds: 2), before: (s) {
      s.inProgress = true;
      s.rideState = 'boarded';
      s.rows = [_row(id: _incident)];
    });
    server.rideState = 'finished';
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(find.textContaining('Merci d’avoir voyagé'), findsOneWidget);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsNothing);
  });

  testWidgets('rien à demander : ni question, ni pour le chauffeur de la course, ni après une contestation', (tester) async {
    await _client(tester, before: (s) => s.rows = [_row(role: 'driver', driverXaf: 279), _row(state: 'disputed')]);
    expect(find.text('Es-tu bien arrivé ?'), findsNothing);
  });

  for (final size in const [Size(320, 568), Size(390, 664), Size(740, 360)]) {
    testWidgets('la question tient sur ${size.width.round()} × ${size.height.round()}, en français et en anglais', (tester) async {
      addTearDown(() => appLanguage.value = AppLanguage.fr);
      for (final language in AppLanguage.values) {
        appLanguage.value = language;
        await _client(tester, size: size, before: (s) => s.rows = [_row()]);
        final yes = find.text(language == AppLanguage.en ? 'Yes, I have arrived' : 'Oui, je suis arrivé');
        await tester.ensureVisible(yes);
        await tester.pump();
        expect(yes.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    });
  }

  // Founder, 29 December 2026: « le chauffeur vois la meme chose », « il vois un paiement en cours de versement en attente ».
  testWidgets('chauffeur près de l’arrivée : rien à confirmer pour lui, et sa part attend la réponse de son client', (tester) async {
    final until = DateTime.now().toUtc().add(const Duration(minutes: 10));
    final server = await _driver(tester, _arrival, before: (s) => s.afterFinish = [_row(role: 'driver', driverXaf: 333, metres: 40, until: until)]);
    await openDrivingPanel(tester);
    expect(find.text('333\u00a0F en attente de versement'), findsOneWidget, reason: 'paid by the client, seen by the driver');
    expect(find.textContaining('versés dès que ton client confirme l’arrivée'), findsOneWidget);
    await tester.tap(find.text('Terminer la course'));
    await settle(tester);
    expect(find.text('Terminer quand même'), findsNothing);
    expect(find.textContaining('Tu as gagné'), findsNothing, reason: 'not his yet');
    expect(_sign(tester, 'attend la réponse de ton client'), Outcome.waiting, reason: 'never the green check of a paid ride');
    expect(find.byIcon(Icons.hourglass_empty), findsNothing, reason: 'one hourglass says it');
    expect(find.text('333\u00a0F en attente de versement'), findsOneWidget);
    expect(find.textContaining(disputeUntilText(until, DateTime.now())), findsOneWidget);
    server.rows = [];
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.textContaining('en attente de versement'), findsNothing);
    expect(find.textContaining('Tu as gagné 333\u00a0F'), findsOneWidget);
    final end = server.driverCalls.indexOf('action:finish:-');
    expect(end, greaterThan(0));
    expect(server.driverCalls[end - 1], startsWith('presence:true:'), reason: 'the server knows where he is, just before');
    expect(find.text('Course terminée\u00a0: ta part est dans tes gains.'), findsOneWidget);
    expect(_sign(tester, 'ta part est dans tes gains'), Outcome.good);
  });

  // Independent review of 29 December 2026: gone offline, his screen said « en attente » for ever.
  testWidgets('chauffeur passé hors ligne : sa part en attente se relit encore, et se lit gagnée dès que le client confirme', (tester) async {
    final server = await _driver(tester, _arrival, pollEvery: const Duration(seconds: 3), after: _moments,
        before: (s) => s.afterFinish = [_row(role: 'driver', driverXaf: 333, metres: 40)]);
    await openDrivingPanel(tester);
    await tester.tap(find.text('Terminer la course'));
    await _moments(tester);
    expect(find.text('333\u00a0F en attente de versement'), findsOneWidget);
    await tester.tap(find.text('Passer hors ligne'));
    await _moments(tester);
    await tester.pump(const Duration(seconds: 31));
    await _moments(tester);
    expect(find.text('333\u00a0F en attente de versement'), findsOneWidget, reason: 'nobody answered yet');
    server.unread = true;
    await tester.pump(const Duration(seconds: 31));
    await _moments(tester);
    server..unread = false..rows = [];
    await tester.pump(const Duration(seconds: 31));
    await _moments(tester);
    expect(find.textContaining('Tu as gagné 333\u00a0F'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('chauffeur loin de l’arrivée : il sait que son client devra confirmer, et peut continuer', (tester) async {
    final until = DateTime.now().toUtc().add(const Duration(hours: 4));
    final server = await _driver(tester, _far, before: (s) => s.afterFinish = [_row(role: 'driver', driverXaf: 333, until: until)]);
    await tester.tap(find.text('Terminer la course'));
    await settle(tester);
    expect(find.text('Terminer loin de l’arrivée ?'), findsOneWidget);
    expect(find.textContaining('Si ton client ne répond pas, tes 333\u00a0F arrivent 1 h après. Si son téléphone est loin de l’arrivée, l’assistance décide.'), findsOneWidget);
    await tester.tap(find.text('Continuer la course'));
    await settle(tester);
    expect(server.driverCalls, isNot(contains('action:finish:-')));
    await tester.tap(find.text('Terminer la course'));
    await settle(tester);
    await tester.tap(find.text('Terminer quand même'));
    await settle(tester);
    expect(server.driverCalls, contains('action:finish:-'));
    expect(find.text('Course terminée\u00a0: ta part est dans tes gains.'), findsNothing, reason: 'not yet true');
    expect(find.textContaining('attend la réponse de ton client'), findsOneWidget);
    expect(find.textContaining(disputeUntilText(until, DateTime.now())), findsOneWidget);
  });

  testWidgets('chauffeur : jamais « dans tes gains » sans le savoir, et la carte suit la réponse du client', (tester) async {
    final server = await _driver(tester, _far, before: (s) => s..unread = true
      ..afterFinish = [_row(role: 'driver', driverXaf: 333)]);
    await tester.tap(find.text('Terminer la course'));
    await settle(tester);
    await tester.tap(find.text('Terminer quand même'));
    await settle(tester);
    expect(find.text('Course terminée\u00a0: ta part est dans tes gains.'), findsNothing, reason: 'the server could not say it');
    expect(find.text('Course terminée. Regarde ta part dans «\u00a0Mon argent\u00a0».'), findsOneWidget);
    server.unread = false;
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.textContaining('attend la réponse de ton client'), findsOneWidget);
    server.rows = [_row(role: 'driver', state: 'disputed', driverXaf: 333)];
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.text('Course terminée\u00a0: ta part attend la décision de l’assistance.'), findsOneWidget);
    server.rows = [];
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.text('Course terminée\u00a0: ta part est dans tes gains.'), findsOneWidget);
  });

  testWidgets('la question fermée sans répondre se retrouve dans Activité', (tester) async {
    final now = DateTime.now().toUtc();
    String at(DateTime t) => '${t.toIso8601String().split('.').first}Z';
    final server = await _client(tester, before: (s) {
      s.rows = [_row()];
      s.past = [for (final id in [_ride, _incident]) {'reservationId': id, 'mode': 'shared', 'seats': 1, 'priceXaf': id == _ride ? 320 : 450,
        'refundXaf': null, 'state': 'finished', 'createdAt': at(now.subtract(const Duration(minutes: 40))),
        'endedAt': at(now.subtract(const Duration(minutes: 5))), 'disputeUntil': at(now.add(const Duration(hours: 4))), 'dropoff': null}];
    });
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsOneWidget);
    await tester.tapAt(const Offset(20, 20));
    await settle(tester);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsNothing);
    await tester.tap(find.text('Activité'));
    await settle(tester);
    await tester.tap(find.textContaining('450\u00a0F'));
    await settle(tester);
    expect(find.text('Dire si je suis bien arrivé'), findsNothing, reason: 'another ride');
    await tester.pageBack();
    await settle(tester);
    await tester.tap(find.textContaining('320\u00a0F'));
    await settle(tester);
    await tester.tap(find.text('Dire si je suis bien arrivé'));
    await settle(tester);
    await tester.tap(find.text('Oui, je suis arrivé'));
    await settle(tester);
    expect(server.said, [true]);
    expect(find.text('Dire si je suis bien arrivé'), findsNothing, reason: 'answered');
  });

  testWidgets('fin de course près de l’arrivée : la question ne parle pas de distance, et « Oui » libère l’argent', (tester) async {
    final server = await _client(tester, before: (s) => s.rows = [_row(metres: 40, until: DateTime.now().toUtc().add(const Duration(minutes: 10)))]);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsOneWidget);
    expect(find.textContaining('40\u00a0m'), findsNothing);
    expect(find.textContaining('Ton chauffeur a terminé la course.'), findsOneWidget);
    await tester.tap(find.text('Oui, je suis arrivé'));
    await settle(tester);
    expect(server.said, [true]);
    expect(find.text('Merci. Ton chauffeur est payé.'), findsOneWidget);
  });

  testWidgets('question fermée sans répondre : l’écran de la course garde l’argent en vue et le bouton pour répondre', (tester) async {
    final server = await _client(tester, before: (s) => s..rideState = 'boarded'..inProgress = true..asClient = true, pollEvery: const Duration(seconds: 3), after: _moments);
    server..rideState = 'finished'..rows = [_row(metres: 40, until: DateTime.now().toUtc().add(const Duration(minutes: 10)))];
    await tester.pump(const Duration(seconds: 4));
    await _moments(tester);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsOneWidget);
    await tester.tapAt(const Offset(20, 20));
    await _moments(tester);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsNothing);
    expect(find.text('370\u00a0F en sécurité chez Ouimoon'), findsOneWidget);
    expect(find.textContaining('payés'), findsNothing, reason: 'the driver has not been paid');
    await tester.tap(find.text('Dire si je suis bien arrivé'));
    await _moments(tester);
    await tester.tap(find.text('Oui, je suis arrivé'));
    await _moments(tester);
    expect(server.said, [true]);
    expect(find.text('Dire si je suis bien arrivé'), findsNothing);
    expect(find.textContaining('en sécurité chez Ouimoon'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  /// The ride followed on the screen ends, near its arrival, with [rows] to read (none: the reading is lost).
  Future<ArrivalFixture> ending(WidgetTester tester, {List<Map<String, Object?>>? rows, Size size = const Size(390, 844)}) async {
    final server = await _client(tester, size: size, before: (s) => s..rideState = 'boarded'..inProgress = true..asClient = true,
        pollEvery: const Duration(seconds: 3), after: _moments);
    server..rideState = 'finished'..unread = rows == null..rows = rows ?? [_row(metres: 40, until: DateTime.now().toUtc().add(const Duration(minutes: 10)))];
    await tester.pump(const Duration(seconds: 4));
    await _moments(tester);
    return server;
  }

  testWidgets('lecture perdue à la fin de la course : rien n’est dit payé, et la question vient dès le retour du réseau', (tester) async {
    final server = await ending(tester);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsNothing);
    expect(find.textContaining('payés'), findsNothing, reason: 'nobody knows yet');
    server.unread = false;
    for (var i = 0; i < 8 && find.text('Es-tu bien arrivé\u00a0?').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(seconds: 2));
      await _moments(tester);
    }
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('« Non » : l’écran de la course garde l’argent bloqué en vue, jamais « payés »', (tester) async {
    final server = await ending(tester, rows: [_row(metres: 40)]);
    await tester.tap(find.text('Non'));
    await _moments(tester);
    expect(server.said, [false]);
    await tester.tapAt(const Offset(20, 20));
    await _moments(tester);
    expect(find.text('370\u00a0F en sécurité chez Ouimoon'), findsOneWidget);
    expect(find.textContaining('payés'), findsNothing);
    expect(find.text('Dire si je suis bien arrivé'), findsNothing);
    expect(_sign(tester, 'Course terminée. L’assistance regarde ce qui s’est passé.'), Outcome.waiting);
    expect(find.textContaining('Merci d’avoir voyagé'), findsNothing, reason: 'they said they had not arrived');
    // The assistance decided while the screen stayed open: it reads it by itself.
    server.rows = [];
    await tester.pump(const Duration(seconds: 61));
    await _moments(tester);
    expect(find.textContaining('en sécurité chez Ouimoon'), findsNothing);
    expect(find.text('370\u00a0F payés'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('délai passé sans réponse : l’écran de la course se relit seul, le bouton s’en va', (tester) async {
    final server = await ending(tester, rows: [_row(metres: 40, until: DateTime.now().toUtc().add(const Duration(seconds: 20)))]);
    await tester.tapAt(const Offset(20, 20));
    await _moments(tester);
    expect(find.text('Dire si je suis bien arrivé'), findsOneWidget);
    server.rows = [];
    await tester.pump(const Duration(seconds: 25));
    await _moments(tester);
    expect(find.text('Dire si je suis bien arrivé'), findsNothing);
    expect(find.text('370\u00a0F payés'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('petit téléphone : l’argent en vue et le bouton pour répondre se touchent', (tester) async {
    await ending(tester, rows: [_row(metres: 40)], size: const Size(320, 568));
    await tester.tapAt(const Offset(20, 5));
    await _moments(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('370\u00a0F en sécurité chez Ouimoon'), findsOneWidget);
    await tester.ensureVisible(find.text('Dire si je suis bien arrivé'));
    await _moments(tester);
    await tester.tap(find.text('Dire si je suis bien arrivé'));
    await _moments(tester);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('délai passé, pas encore versé : le chauffeur lit que ça arrive, jamais que c’est gagné', (tester) async {
    final over = _row(role: 'driver', driverXaf: 333, metres: 40, until: DateTime.now().toUtc().subtract(const Duration(seconds: 20)));
    await _driver(tester, _arrival, before: (s) => s.afterFinish = [over]);
    await openDrivingPanel(tester);
    await tester.tap(find.text('Terminer la course'));
    await settle(tester);
    expect(find.textContaining('le délai de réponse est passé, la suite arrive dans un instant.'), findsOneWidget);
    expect(find.textContaining('Tu as gagné'), findsNothing);
    final (login, _) = await _login(tester, const Size(390, 844), (s) => s.rows = [over]);
    await tester.pumpWidget(MaterialApp(home: WalletPage(login: login)));
    await settle(tester);
    expect(find.text('Versement en attente'), findsOneWidget);
    expect(find.text('Le délai est passé\u00a0: la suite arrive dans un instant.'), findsOneWidget);
  });

  testWidgets('trop tard pour répondre : le bouton le dit, sans rester muet', (tester) async {
    final server = await _client(tester, before: (s) => s..rideState = 'boarded'..inProgress = true..asClient = true, pollEvery: const Duration(seconds: 3), after: _moments);
    server..rideState = 'finished'..rows = [_row(metres: 40, until: DateTime.now().toUtc().add(const Duration(minutes: 10)))];
    await tester.pump(const Duration(seconds: 4));
    await _moments(tester);
    await tester.tapAt(const Offset(20, 20));
    await _moments(tester);
    server.rows = [];
    await tester.tap(find.text('Dire si je suis bien arrivé'));
    await _moments(tester);
    expect(find.text('Cette course n’attend plus ta réponse. Un problème\u00a0? Signale-le dans Activité.'), findsOneWidget);
    expect(find.text('Dire si je suis bien arrivé'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Mon argent, chauffeur : le versement en attente dit combien, pour quoi et jusqu’à quand', (tester) async {
    final until = DateTime.now().toUtc().add(const Duration(minutes: 10));
    final (login, server) = await _login(tester, const Size(390, 844), (s) {
      s.rideState = 'boarded';
      s.accepted.add(_ride);
      s.rows = [_row(id: _incident, role: 'driver', driverXaf: 279, until: until)];
    });
    await tester.pumpWidget(MaterialApp(home: WalletPage(login: login)));
    await settle(tester);
    expect(find.text('Versement en attente'), findsOneWidget);
    expect(find.text('612\u00a0F'), findsOneWidget, reason: '333 under way and 279 ended');
    expect(find.text('Payé par tes clients, pas encore dans tes gains.'), findsOneWidget);
    expect(find.text('Course en cours'), findsOneWidget);
    expect(find.text('Versé dès que ton client confirme l’arrivée.'), findsOneWidget);
    expect(find.text('Attend la réponse de ton client, ${disputeUntilText(until, DateTime.now())} au plus tard.'), findsOneWidget);
    // Answered while the page is open: the money leaves this space by itself, without a touch.
    server..rows = []..accepted.clear();
    await tester.pump(const Duration(seconds: 16));
    await settle(tester);
    expect(find.text('Versement en attente'), findsNothing);
  });

  testWidgets('Mon argent, chauffeur : une course finie entre deux lectures ne compte qu’une fois', (tester) async {
    final (login, _) = await _login(tester, const Size(390, 844), (s) {
      s.rideState = 'boarded';
      s.accepted.add(_ride);
      s.rows = [_row(role: 'driver', driverXaf: 333)];
    });
    await tester.pumpWidget(MaterialApp(home: WalletPage(login: login)));
    await settle(tester);
    expect(find.text('333\u00a0F'), findsOneWidget);
    expect(find.text('Course en cours'), findsNothing);
  });

  testWidgets('Mon argent, chauffeur : plusieurs courses qui attendent font une ligne, pas une chacune', (tester) async {
    for (final size in const [Size(320, 568), Size(390, 844)]) {
      final (login, _) = await _login(tester, size, (s) => s.rows = [
        _row(role: 'driver', driverXaf: 279), _row(id: _incident, role: 'driver', driverXaf: 195),
        _row(role: 'driver', state: 'disputed', driverXaf: 333), _row(id: _incident, role: 'driver', state: 'disputed', driverXaf: 195), _row()]);
      await tester.pumpWidget(MaterialApp(home: WalletPage(login: login)));
      await settle(tester);
      expect(find.text('2 courses terminées'), findsOneWidget);
      expect(find.text('Attendent la réponse de tes clients.'), findsOneWidget);
      expect(find.text('474\u00a0F'), findsOneWidget);
      expect(find.text('2 courses chez l’assistance'), findsOneWidget);
      expect(find.text('Attendent la décision de l’assistance.'), findsOneWidget);
      expect(find.text('528\u00a0F'), findsOneWidget);
      expect(find.text('1\u202f002\u00a0F'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
