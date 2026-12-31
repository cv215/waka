import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/config/local_api_configuration.dart';
import 'package:waka_mobile/core/platform/device_lock.dart';
import 'package:waka_mobile/core/platform/stay_online_base.dart';
import 'package:waka_mobile/core/presentation/app_lock.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/examiner_client.dart';
import 'package:waka_mobile/features/identity/data/login_gateways.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_models.dart';
import 'package:waka_mobile/features/identity/presentation/examiner_strip.dart';
import 'package:waka_mobile/features/payments/presentation/wallet_page.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart' show rideMessage;
import 'package:waka_mobile/features/rides/presentation/driver_ride_page.dart';

import 'device_lock_test.dart' show FakeDeviceLock;
import 'driver_ride_test.dart' show openDrivingPanel, typeBoardingCode;
import 'login_flow_test.dart' as fixture;
import 'voyages_page_test.dart' show settle;

/// The real server, for an examiner's account: it says so in GET /me, and a check fails if anything else is asked of it.
class ExaminerServer extends fixture.Gateway {
  bool examiner = true;
  @override
  Future<LoginAccount> me(LoginSession session, String client) async => LoginAccount.parse(
      {...fixture.accountResponse(session), if (examiner) 'examiner': true}, session);
}

void main() {
  final paris = RidePoint(48.8566, 2.3522);
  late DateTime now;
  ExaminerClient demo() => ExaminerClient(LocalApiConfiguration.parse(environment: '', baseUrl: '', releaseMode: false), now: () => now);
  final session = fixture.grant();
  setUp(() { now = DateTime.utc(2026, 12, 26, 10); examinerNotice.value = null; });

  test('GET /me : « examiner » est lu quand il est vrai, et rien d’autre n’est accepté', () {
    final plain = fixture.accountResponse(session);
    expect(LoginAccount.parse(plain, session).examiner, isFalse);
    expect(LoginAccount.parse({...plain, 'examiner': true}, session).examiner, isTrue);
    for (final odd in [false, null, 'oui', 1]) {
      expect(() => LoginAccount.parse({...plain, 'examiner': odd}, session), throwsA(isA<LoginProblem>()), reason: '$odd');
    }
  });

  test('seul un compte d’examen passe à la démonstration ; éteint par le fondateur, le vrai serveur revient', () async {
    final server = ExaminerServer()..examiner = false;
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: server.session));
    final login = LoginFlow(server, store, examinerGateway: demo);
    await login.initialize();
    expect(login.gateway, same(server));
    expect(examinerNotice.value, isNull);
    server.examiner = true;
    await login.checkAccount();
    expect(login.gateway, isA<ExaminerClient>());
    expect(login.applicationGateway, same(login.gateway));
    expect(examinerNotice.value, isNotNull);
    // A driver approved in the demonstration: no file to fill in, and nothing that would sign the examiner out.
    await login.refreshApplication();
    expect(login.application?.state, 'approved');
    server.examiner = false;
    await login.checkAccount();
    expect(login.gateway, same(server));
    expect(examinerNotice.value, isNull);
    login.dispose();
  });

  // Second review, 26 December 2026.
  test('déconnecté, il ne reste rien de la démonstration ni du verrou pour la personne suivante', () async {
    final server = ExaminerServer()..examiner = true;
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: server.session));
    final login = LoginFlow(server, store, examinerGateway: demo);
    await login.initialize();
    await login.checkAccount();
    final first = login.gateway;
    expect(first, isA<ExaminerClient>());
    appLock.value = true;
    await login.accountClosed('fermé');
    expect(login.session, isNull);
    expect(login.gateway, same(server));
    expect(appLock.value, isFalse, reason: 'the lock belonged to the person who left');
    expect(examinerNotice.value, isNull);
    login.dispose();
  });

  test('ce que la démonstration ne couvre pas est dit tel quel, sans demander de se reconnecter', () {
    expect(rideMessage(PhotoFailure.denied), 'La session est refusée. Reconnecte-toi.');
    examinerNotice.value = const ExaminerNotice();
    addTearDown(() => examinerNotice.value = null);
    expect(rideMessage(PhotoFailure.denied), 'Compte d’examen\u00a0: ici, seule la course simulée du chauffeur fonctionne.');
  });

  test('une course entière : demande, paiement, code du client, arrivée, et la part à 85 %', () async {
    final gateway = demo();
    expect((await gateway.driverAccess(session, 'c')).access, 'active');
    expect(await gateway.driverProposals(session, 'c'), isEmpty, reason: 'offline, nobody calls');
    expect((await gateway.setPresence(session, 'c', true, paris)).online, isTrue);
    expect(await gateway.driverProposals(session, 'c'), isEmpty);
    now = now.add(const Duration(seconds: 8));
    final offer = (await gateway.driverProposals(session, 'c')).single;
    expect(offer.driverXaf, 255, reason: '85 % of the 300\u00a0F of a short ride');
    expect(offer.expiresAt.difference(now), const Duration(seconds: 30));
    expect(metres(paris, offer.pickup), lessThan(300), reason: 'where the examiner is, in any country');
    final ride = (await gateway.answerProposal(session, 'c', offer.proposalId, true))!;
    expect((ride.state, ride.viewerRole, ride.boardingCode, ride.priceXaf), ('awaiting_payment', 'driver', null, 0));
    now = now.add(const Duration(seconds: 6));
    expect((await gateway.driverRides(session, 'c')).single.state, 'confirmed');
    final code = examinerNotice.value!.code!;
    expect(code, matches(r'^[0-9]{6}$'));
    expect((await gateway.setPresence(session, 'c', true, paris)).stops.map((s) => s.kind), ['pickup', 'dropoff']);
    Future<CityRideView> act(String action, [String? typed]) => gateway.driverRideAction(session, 'c', ride.reservationId, action, typed);
    expect((await act('arrive')).state, 'driver_arrived');
    await expectLater(act('client_absent'), throwsA(isA<PhotoProblem>().having((p) => p.failure, 'too early', PhotoFailure.tooEarly)));
    await expectLater(act('board', code == '000000' ? '000001' : '000000'),
        throwsA(isA<PhotoProblem>().having((p) => p.failure, 'wrong code', PhotoFailure.wrongCode)));
    expect((await act('board', code)).state, 'boarded');
    expect(examinerNotice.value!.code, isNull, reason: 'used');
    final before = (await gateway.wallet(session, 'c')).earningsXaf;
    expect((await act('finish')).state, 'finished');
    expect((await gateway.cityRide(session, 'c', ride.reservationId)).state, 'finished');
    expect(await gateway.driverRides(session, 'c'), isEmpty);
    expect((await gateway.wallet(session, 'c')).earningsXaf, before + 255);
    expect((await gateway.drivenRides(session, 'c')).first.driverXaf, 255);
    await expectLater(act('finish'), throwsA(isA<PhotoProblem>()), reason: 'a ride is paid once');
    now = now.add(const Duration(seconds: 40));
    expect(await gateway.driverProposals(session, 'c'), hasLength(1), reason: 'another request comes');
  });

  test('refusée ou sans réponse, une demande laisse la place à une autre ; hors ligne, plus rien', () async {
    final gateway = demo();
    await gateway.setPresence(session, 'c', true, paris);
    now = now.add(const Duration(seconds: 8));
    final first = (await gateway.driverProposals(session, 'c')).single;
    expect(await gateway.answerProposal(session, 'c', first.proposalId, false), isNull);
    expect(await gateway.driverProposals(session, 'c'), isEmpty);
    now = now.add(const Duration(seconds: 25));
    final second = (await gateway.driverProposals(session, 'c')).single;
    expect(second.proposalId, isNot(first.proposalId));
    now = now.add(const Duration(seconds: 31));
    expect(await gateway.driverProposals(session, 'c'), isEmpty);
    await expectLater(gateway.answerProposal(session, 'c', second.proposalId, true), throwsA(isA<PhotoProblem>()), reason: 'too late');
    await gateway.setPresence(session, 'c', false, null);
    now = now.add(const Duration(minutes: 5));
    expect(await gateway.driverProposals(session, 'c'), isEmpty);
  });

  test('aucun appel vocal : personne n’est au bout, donc aucun bouton', () async {
    final examiner = ExaminerClient(LocalApiConfiguration.parse(environment: '', baseUrl: '', releaseMode: false));
    final now = await examiner.callNow(session, 'telephone');
    expect(now.ready, isFalse);
    expect(now.call, isNull);
  });

  test('l’argent, les messages, l’urgence et les voyages restent dans le téléphone', () async {
    // No address is configured: anything sent to a server would fail here.
    final gateway = demo();
    final start = await gateway.wallet(session, 'c');
    expect(start.lines.fold<int>(0, (sum, line) => sum + line.amountXaf), start.earningsXaf + start.creditXaf);
    await expectLater(gateway.withdraw(session, 'c', randomLoginId(), 'earnings', start.earningsXaf + 1, 'cm.mtn', '+237670000000'),
        throwsA(isA<PhotoProblem>().having((p) => p.failure, 'not enough', PhotoFailure.insufficientCredit)));
    final left = await gateway.withdraw(session, 'c', randomLoginId(), 'earnings', 2000, 'cm.mtn', '+237670000000');
    expect((left.state, left.amountXaf + left.feeXaf), ('pending', 2000));
    now = now.add(const Duration(seconds: 5));
    expect((await gateway.withdrawal(session, 'c', left.withdrawalId)).state, 'succeeded');
    expect((await gateway.wallet(session, 'c')).earningsXaf, start.earningsXaf - 2000);
    expect((await gateway.pay(session, 'c', randomLoginId(), 'topup', null, 'cm.mtn', '+237670000000', 1000)).applied, isTrue);
    expect((await gateway.wallet(session, 'c')).creditXaf, start.creditXaf + 1000);
    expect((await gateway.alertEmergency(session, 'c', randomLoginId(), 'ride', randomLoginId())).positionKept, isFalse);
    expect(await gateway.arrivals(session, 'c'), isEmpty);
    expect(await gateway.nearbyClients(session, 'c'), isEmpty);
    expect(await gateway.roadReports(session, 'c', paris), isEmpty);
    expect((await gateway.reportRoad(session, 'c', 'traffic', paris)).mine, isTrue);
    expect(await gateway.roadReports(session, 'c', paris), hasLength(1));
    expect(await gateway.myVoyages(session, 'c'), isEmpty);
    final trip = await gateway.publishDemonstration([VoyageStop('Douala', now.add(const Duration(hours: 1))),
      VoyageStop('Yaoundé', now.add(const Duration(hours: 6)))], 4, {'0-1': 5000});
    expect((await gateway.myVoyages(session, 'c')).single.voyageId, trip.voyageId);
    expect((await gateway.departVoyage(session, 'c', trip.voyageId)).onRoad, isTrue);
    expect((await gateway.arriveVoyage(session, 'c', trip.voyageId)).endedAt, isNotNull);
    expect((await gateway.cancelVoyage(session, 'c', trip.voyageId, 'DRIVER_CANCELLED')).state, 'cancelled');
  });

  Future<LoginFlow> examiner(WidgetTester tester, {bool real = false}) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return (await tester.runAsync(() async {
      final server = ExaminerServer(), store = fixture.MemoryStore();
      await store.write(LoginSnapshot(randomLoginId(), session: server.session));
      final login = LoginFlow(server, store, examinerGateway: () => ExaminerClient(
          LocalApiConfiguration.parse(environment: '', baseUrl: '', releaseMode: false), now: () => now));
      await login.initialize();
      return login;
    }))!;
  }

  testWidgets('à l’écran : en ligne, la demande, le code affiché en haut, puis la course terminée', (tester) async {
    final login = await examiner(tester);
    tester.view.physicalSize = const Size(900, 2600);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => ExaminerStrip(child: child!),
      home: DriverRidePage(login: login, title: '', readPosition: () async => paris, pollEvery: null, stay: const _NoStay(),
          newRideAlert: () => true, voice: (sentence) => true, now: () => now,
          mapBuilder: (context, origin, destination, onTap, {driver, paths, clients, follow = false, heading, carColour, prospects, onCentre}) =>
              const SizedBox.expand()),
    ));
    await settle(tester);
    expect(find.text('Démonstration\u00a0: course simulée, sans argent réel'), findsOneWidget);
    Future<void> later(int seconds) async {
      now = now.add(Duration(seconds: seconds));
      await tester.tap(find.byTooltip('Actualiser'));
      await settle(tester);
    }
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    await later(8);
    expect(find.text('Tu gagnes\n255\u00a0F'), findsOneWidget);
    await tester.tap(find.text('Accepter'));
    await settle(tester);
    await openDrivingPanel(tester);
    await later(6);
    final code = examinerNotice.value!.code!;
    expect(find.text('Démonstration\u00a0: le code du client est ${code.substring(0, 3)} ${code.substring(3)}'), findsOneWidget);
    await tester.tap(find.text('Je suis arrivé au départ'));
    await settle(tester);
    await tester.tap(find.text('Écrire le code du client'));
    await settle(tester);
    expect(find.textContaining(code.substring(3)).hitTestable(), findsOneWidget, reason: 'the code can be read while it is typed');
    await typeBoardingCode(tester, code);
    await tester.tap(find.text('Terminer la course'));
    await settle(tester);
    // Short on purpose: ended where the examiner stands, without the question about a far arrival.
    expect(find.text('Terminer loin de l’arrivée\u00a0?'), findsNothing);
    expect(find.textContaining('Course terminée\u00a0: ta part est dans tes gains.'), findsOneWidget);
    expect(find.text('Démonstration\u00a0: course simulée, sans argent réel'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
    await tester.pump(const Duration(seconds: 1));
    expect(examinerNotice.value, isNull, reason: 'nobody signed in: no strip');
  });

  testWidgets('le retrait de la démonstration demande aussi l’empreinte', (tester) async {
    final phone = FakeDeviceLock()..answer = DeviceLockAnswer.refused;
    deviceLock = phone;
    addTearDown(() => deviceLock = const PhoneDeviceLock());
    final login = await examiner(tester);
    await tester.pumpWidget(MaterialApp(home: WalletPage(login: login, pollEvery: null)));
    await settle(tester);
    await tester.ensureVisible(find.text('Retirer').first);
    await tester.tap(find.text('Retirer').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Mon numéro de retrait'), '670000000');
    await tester.enterText(find.widgetWithText(TextField, 'De 2 000 à 200 000\u00a0F, frais compris.'), '2000');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Retirer'));
    await settle(tester);
    expect(phone.asked, hasLength(1));
    expect((await tester.runAsync(() => (login.gateway as PaymentGateway).wallet(login.session!, 'c')))!.earningsXaf, 4080);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });
}

class _NoStay implements StayOnline {
  const _NoStay();
  @override
  bool get reachableHidden => true;
  @override
  void newRide(String title, String text, Duration left, {bool call = false}) {}
  @override
  void rideGone() {}
  @override
  void callGone() {}
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
}

double metres(RidePoint a, RidePoint b) {
  final north = (a.latitude - b.latitude) * 111320, east = (a.longitude - b.longitude) * 73250;
  return (north.abs() + east.abs());
}
