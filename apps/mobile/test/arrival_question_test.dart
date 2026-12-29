import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
import 'package:waka_mobile/features/incidents/presentation/incident_forms.dart' show disputeUntilText;
import 'package:waka_mobile/features/payments/presentation/wallet_page.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/driver_ride_page.dart';

import 'city_ride_test.dart' show fakeRideMap;
import 'driver_document_test.dart' as fixture;
import 'driver_ride_test.dart' show DriverFixture, openDrivingPanel;
import 'voyages_page_test.dart' show settle;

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
  /// What the list becomes once the driver ended the ride.
  List<Map<String, Object?>>? afterFinish;

  @override
  Future<CityRideView?> activeRide(LoginSession s, String c) async => inProgress ? CityRideView.parse(rideJson()) : null;
  /// The followed ride as its client reads it, with what he paid; its driver reads his share only.
  bool asClient = false;
  @override
  Future<CityRideView> cityRide(LoginSession s, String c, String id) async =>
      asClient ? CityRideView.parse(rideJson()) : await super.cityRide(s, c, id);
  @override
  Future<List<ArrivalQuestionView>> arrivals(LoginSession s, String c) async {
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
    expect(find.textContaining('Si ton client ne répond pas, tes 333\u00a0F attendront jusqu’à 4 heures, au lieu de 10 minutes.'), findsOneWidget);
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
    expect(_sign(tester, 'Course terminée. L’assistance regarde ton signalement.'), Outcome.waiting);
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
    expect(find.textContaining('ta part est versée dans un instant.'), findsOneWidget);
    expect(find.textContaining('Tu as gagné'), findsNothing);
    final (login, _) = await _login(tester, const Size(390, 844), (s) => s.rows = [over]);
    await tester.pumpWidget(MaterialApp(home: WalletPage(login: login)));
    await settle(tester);
    expect(find.text('Versement en attente'), findsOneWidget);
    expect(find.text('Versé dans un instant.'), findsOneWidget);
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
      expect(find.text('2 courses signalées'), findsOneWidget);
      expect(find.text('Attendent la décision de l’assistance.'), findsOneWidget);
      expect(find.text('528\u00a0F'), findsOneWidget);
      expect(find.text('1\u202f002\u00a0F'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
