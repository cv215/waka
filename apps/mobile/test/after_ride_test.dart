import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/app_variant.dart';
import 'package:waka_mobile/core/platform/stay_online.dart';
import 'package:waka_mobile/features/home/presentation/activity_detail_page.dart';
import 'package:waka_mobile/features/home/presentation/activity_tab.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/rides/application/after_rides.dart';
import 'package:waka_mobile/features/rides/presentation/after_ride_bar.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/driver_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/ride_chat_page.dart';

import 'driver_document_test.dart' as fixture;
import 'driver_ride_test.dart' show DriverFixture;
import 'ride_chat_test.dart' show ChatFixture;
import 'voyages_page_test.dart' show settle;

const _ride = '11111111-2222-4333-8444-555555555555';

/// The rides still open after their end, as the server gives them (K110).
mixin AfterServer implements AfterRideGateway {
  final afterCalls = <String>[];
  bool closed = false, phoneReady = true, lost = false;
  /// The readings that fail before the server answers again; an answer that waits for this.
  int failing = 0;
  Completer<void>? holding;
  String role = 'client';
  int waiting = 0, left = 3;
  DateTime? next, rang;
  DateTime ended = DateTime.now().toUtc().subtract(const Duration(minutes: 5));
  PhotoProblem? refusal;

  static String? _at(DateTime? at) => at?.toUtc().toIso8601String();
  Map<String, Object?> afterJson() => {'reservationId': _ride, 'viewerRole': role, 'otherFirstName': role == 'client' ? 'Samuel' : 'Awa',
    'endedAt': _at(ended), 'openUntil': _at(ended.add(const Duration(minutes: 30))), 'waitingMessages': waiting,
    'ringsLeft': role == 'client' ? left : 0, 'nextRingAt': role == 'client' && left > 0 ? _at(next ?? DateTime.now()) : null, 'lastRingAt': _at(rang)};

  @override
  Future<List<AfterRideView>> afterRides(LoginSession s, String c) async {
    afterCalls.add('read');
    if (failing > 0) { failing--; throw const PhotoProblem(PhotoFailure.uncertain); }
    final seen = closed ? <Object?>[] : [afterJson()];
    await holding?.future;
    return AfterRideView.parseList(seen);
  }

  @override
  Future<RingView> ringDriver(LoginSession s, String c, String rideId, String key) async {
    afterCalls.add('ring:$rideId:$key');
    if (refusal case final problem?) throw problem;
    if (lost) { lost = false; throw const PhotoProblem(PhotoFailure.uncertain); }
    final now = DateTime.now();
    rang = now;
    left--;
    next = now.add(const Duration(minutes: 2));
    return RingView.parse({'at': _at(now), 'left': left, 'next': left == 0 ? null : _at(next), 'phoneReady': phoneReady, 'idempotentReplay': false});
  }
}

class AfterClient extends ChatFixture with AfterServer {
  AfterClient(super.session);
  /// The ride is over; what a message sent then answers.
  bool over = false, cut = false;
  int rideReads = 0;
  PhotoProblem? sendRefusal;
  @override
  Future<CityRideView> cityRide(LoginSession s, String c, String rideId) { rideReads++; return super.cityRide(s, c, rideId); }
  @override
  Future<List<RideMessageView>> rideMessages(LoginSession s, String c, String rideId) =>
      cut ? Future.error(const PhotoProblem(PhotoFailure.uncertain)) : super.rideMessages(s, c, rideId);
  @override
  Map<String, Object?> rideJson() => {...super.rideJson(), if (over) 'state': 'finished'};
  @override
  Future<RideMessageView> sendRideMessage(LoginSession s, String c, String rideId, String key, String text) =>
      sendRefusal == null ? super.sendRideMessage(s, c, rideId, key, text) : Future.error(sendRefusal!);
}

class _Driver extends DriverFixture with AfterServer { _Driver(super.session) { role = 'driver'; } }

class _Stay implements StayOnline {
  final rings = <String>[];
  @override
  bool get reachableHidden => true;
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  void newRide(String title, String text, Duration left, {bool call = false}) => rings.add(title);
  @override
  void rideGone() {}
  @override
  void callGone() {}
}

Widget _map(BuildContext context, RidePoint? origin, RidePoint? destination, void Function(RidePoint) onTap,
        {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow = false, double? heading,
        String? carColour, List<RidePoint>? prospects, void Function(RidePoint)? onCentre}) => const ColoredBox(color: Colors.grey);

Future<(LoginFlow, T)> _login<T extends LoginGateway>(WidgetTester tester, T Function(LoginSession) server, {Size size = const Size(420, 900)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  return (await tester.runAsync(() async {
    final session = fixture.grant(), store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = server(session), login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
}

Future<void> _after(WidgetTester tester, LoginFlow login, AfterServer server) async {
  await tester.pumpWidget(MaterialApp(home: RideChatPage.after(login: login, ride: AfterRideView.parse(server.afterJson()), pollEvery: null)));
  await settle(tester);
}

void main() {
  test('les courses encore ouvertes se lisent strictement', () {
    final server = AfterClient(fixture.grant()), good = server.afterJson();
    expect(AfterRideView.parseList([good]).single.otherFirstName, 'Samuel');
    expect(AfterRideView.parseList([{...good, 'otherFirstName': null}]).single.otherFirstName, isNull);
    for (final bad in [{...good, 'viewerRole': 'admin'}, {...good, 'phone': '690123456'}, {...good, 'waitingMessages': -1}, {...good, 'openUntil': null}]) {
      expect(() => AfterRideView.parseList([bad]), throwsA(isA<PhotoProblem>()));
    }
  });

  testWidgets('le client fait sonner le téléphone du chauffeur, et sait quand recommencer', (tester) async {
    final (login, server) = await _login(tester, AfterClient.new);
    await _after(tester, login, server);
    expect(find.text('Samuel'), findsOneWidget);
    expect(find.textContaining('Vous pouvez encore vous joindre jusqu’à'), findsOneWidget);
    expect(find.text('J’ai oublié quelque chose'), findsOneWidget);
    await tester.tap(find.text('Faire sonner son téléphone'));
    await settle(tester);
    expect(server.afterCalls.where((c) => c.startsWith('ring:$_ride:')), hasLength(1));
    expect(find.textContaining('Sonnerie envoyée. Sans réponse, tu pourras refaire sonner à'), findsOneWidget);
    server.refusal = const PhotoProblem(PhotoFailure.tooManyAttempts, 'TOO_MANY_ATTEMPTS');
    await tester.tap(find.text('Faire sonner son téléphone'));
    await settle(tester);
    expect(find.textContaining('Tu pourras refaire sonner à'), findsOneWidget, reason: 'never a grey button: it says when');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('une sonnerie dont la réponse s’est perdue repart avec la même clé', (tester) async {
    final (login, server) = await _login(tester, AfterClient.new);
    server.lost = true;
    await _after(tester, login, server);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('Faire sonner son téléphone'));
      await settle(tester);
      if (i == 0) expect(find.textContaining('ça ne sonnera qu’une fois'), findsOneWidget);
    }
    final keys = {for (final c in server.afterCalls) if (c.startsWith('ring:')) c.split(':').last};
    expect(keys, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('un téléphone qui ne peut pas sonner est annoncé, et la troisième sonnerie mène à l’assistance', (tester) async {
    final (login, server) = await _login(tester, AfterClient.new);
    server..phoneReady = false..left = 1;
    await _after(tester, login, server);
    await tester.tap(find.text('Faire sonner son téléphone'));
    await settle(tester);
    expect(find.textContaining('Le téléphone de ton chauffeur n’accepte pas les sonneries'), findsOneWidget);
    expect(find.text('Faire sonner son téléphone'), findsNothing);
    expect(find.text('Demander à l’assistance'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('après 30 minutes, plus de message : l’assistance reçoit la demande', (tester) async {
    final (login, server) = await _login(tester, AfterClient.new);
    server.closed = true;
    await _after(tester, login, server);
    expect(find.textContaining('Vous ne pouvez plus vous joindre'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Faire sonner son téléphone'), findsNothing);
    await tester.tap(find.text('Demander à l’assistance'));
    await settle(tester);
    expect(find.text('Objet oublié'), findsOneWidget);
    expect(find.textContaining('Ce que tu écris va à l’assistance seule'), findsOneWidget);
    expect(find.textContaining('La recherche est gratuite, sans garantie'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('objet-bag')));
    await tester.tap(find.text('Envoyer'));
    await settle(tester);
    expect(find.text('Décris l’objet pour pouvoir envoyer.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Un sac noir, à l’arrière');
    await tester.tap(find.text('Envoyer'));
    await settle(tester);
    expect(server.objects.single, 'bag');
    expect(server.reports.single, (_ride, 'lost_item', 'Un sac noir, à l’arrière', 'ride', false));
    expect(find.text('Signalement envoyé à l’assistance Ouimoon.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('la page se ferme d’elle-même quand le serveur ferme le contact', (tester) async {
    final (login, server) = await _login(tester, AfterClient.new);
    await _after(tester, login, server);
    expect(find.byType(TextField), findsOneWidget);
    server.closed = true;
    await tester.pump(const Duration(minutes: 1, seconds: 1));
    await settle(tester);
    expect(find.byType(TextField), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  /// The review of 31 December 2026: opened during the ride, put away, opened again an hour later, the page kept the name and the
  /// field, and offered no way to the assistance.
  for (final (how, before, send) in [('avec des messages', true, false), ('sans aucun message', false, false), ('au premier envoi refusé', true, true)]) {
    testWidgets('page ouverte pendant la course et reprise bien après : elle se ferme ($how)', (tester) async {
      final (login, server) = await _login(tester, AfterClient.new);
      server.closed = true;
      if (!before) server.messages.clear();
      await tester.pumpWidget(MaterialApp(home: RideChatPage(login: login, ride: CityRideView.parse({...server.rideJson(), 'reservationId': _ride,
        'driver': {'firstName': 'Paul', 'vehicle': 'Toyota Yaris', 'color': 'Grise', 'plate': 'LT 123 AB', 'vehicleCondition': null, 'taxi': false}}),
          pollEvery: send ? null : const Duration(seconds: 4))));
      await settle(tester);
      expect(find.text('Paul'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      if (send) {
        server.sendRefusal = const PhotoProblem(PhotoFailure.invalid, 'NOT_EDITABLE');
        await tester.tap(find.text('J’arrive'));
      } else {
        server..messages.clear()..over = true;
        await tester.pump(const Duration(minutes: 1, seconds: 5));
      }
      await settle(tester);
      expect(find.text('Paul'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Je suis devant la pharmacie'), findsNothing);
      expect(find.text('La course est terminée : les messages sont fermés.'), findsNothing, reason: 'the page says it once');
      expect(find.text('Demander à l’assistance'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  Future<(LoginFlow, AfterClient)> during(WidgetTester tester, {bool silent = false}) async {
    final (login, server) = await _login(tester, AfterClient.new);
    server.closed = true;
    if (silent) server.messages.clear();
    await tester.pumpWidget(MaterialApp(home: RideChatPage(login: login, ride: CityRideView.parse({...server.rideJson(), 'reservationId': _ride,
      'driver': {'firstName': 'Paul', 'vehicle': 'Toyota Yaris', 'color': 'Grise', 'plate': 'LT 123 AB', 'vehicleCondition': null, 'taxi': false}}),
        pollEvery: const Duration(seconds: 4))));
    await settle(tester);
    return (login, server);
  }

  /// The second review of 31 December 2026: the ride ended while the phone had no network, and nothing told this page.
  testWidgets('page ouverte sans réseau : ni le nom ni les messages ne restent plus de 30 minutes', (tester) async {
    final (_, server) = await during(tester);
    server.cut = true;
    await tester.pump(const Duration(minutes: 29));
    await settle(tester);
    expect(find.text('Paul'), findsOneWidget, reason: 'a network lost for a while takes nothing away');
    expect(find.text('Je suis devant la pharmacie'), findsOneWidget);
    await tester.pump(const Duration(minutes: 1, seconds: 5));
    await settle(tester);
    expect(find.text('Paul'), findsNothing);
    expect(find.text('Je suis devant la pharmacie'), findsNothing);
    // The ride goes on after all: the first answer brings everything back.
    server.cut = false;
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    expect(find.text('Paul'), findsOneWidget);
    expect(find.text('Je suis devant la pharmacie'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('conversation vide pendant la course : la course n’est relue qu’une fois par minute', (tester) async {
    final (_, server) = await during(tester, silent: true);
    final before = server.rideReads;
    for (var i = 0; i < 12; i++) { await tester.pump(const Duration(seconds: 4)); }
    await settle(tester);
    expect(server.rideReads - before, lessThanOrEqualTo(1));
    await tester.pumpWidget(const SizedBox());
  });

  test('hors réseau, le nom ne reste pas passé l’heure de fermeture', () async {
    final session = fixture.grant(), store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final server = AfterClient(session), login = LoginFlow(server, store);
    await login.initialize();
    final after = AfterRides.of(login);
    void heard() {}
    after.addListener(heard);
    server.ended = DateTime.now().toUtc().subtract(const Duration(minutes: 30) - const Duration(seconds: 2));
    await after.read();
    expect(after.ride(_ride)?.otherFirstName, 'Samuel');
    server.failing = 2;
    await after.read();
    expect(after.ride(_ride), isNotNull, reason: 'a lost answer before the hour closes nothing');
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    await after.read();
    expect(after.ride(_ride), isNull);
    after.removeListener(heard);
  });

  testWidgets('contact fermé sur un petit téléphone couché, en grandes lettres : tout se lit et se touche', (tester) async {
    for (final size in [const Size(640, 320), const Size(320, 568)]) {
      final (login, server) = await _login(tester, AfterClient.new, size: size);
      server.closed = true;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _after(tester, login, server);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Demander à l’assistance'));
      await settle(tester);
      await tester.tap(find.text('Demander à l’assistance'));
      await settle(tester);
      expect(find.textContaining('La recherche est gratuite'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('petit téléphone, grand texte et clavier ouvert : rien ne déborde', (tester) async {
    final (login, server) = await _login(tester, AfterClient.new, size: const Size(320, 568));
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _after(tester, login, server);
    expect(tester.takeException(), isNull);
    tester.view.viewInsets = const FakeViewPadding(bottom: 250);
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Faire sonner son téléphone'), findsNothing, reason: 'the messages keep the room');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('le bandeau dit au chauffeur qui appelle, puis se tait une fois la conversation ouverte', (tester) async {
    final (login, server) = await _login(tester, (s) => AfterClient(s)..role = 'driver');
    server..waiting = 1..rang = DateTime.now();
    await tester.pumpWidget(MaterialApp(home: Scaffold(bottomNavigationBar: AfterRideBar(login: login))));
    await settle(tester);
    expect(find.text('Awa a oublié quelque chose dans ta voiture'), findsOneWidget);
    await tester.tap(find.byKey(const Key('appel-apres-course')));
    await settle(tester);
    expect(find.text('Je regarde tout de suite'), findsOneWidget);
    expect(find.text('Faire sonner son téléphone'), findsNothing);
    await tester.pageBack();
    await settle(tester);
    expect(find.byKey(const Key('appel-apres-course')), findsNothing);
    server.waiting = 2;
    await AfterRides.of(login).read();
    await settle(tester);
    expect(find.text('1 message d’Awa'), findsOneWidget, reason: 'only what is new');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('la course finie sur l’écran du client propose « Objet oublié ? »', (tester) async {
    final (login, server) = await _login(tester, (s) => AfterClient(s)..inProgress = true..rideState = 'boarded', size: const Size(900, 2600));
    await tester.pumpWidget(MaterialApp(home: CityRidePage(login: login, mapBuilder: _map, pollEvery: const Duration(seconds: 4),
        readPosition: () async => null, typingDelay: Duration.zero)));
    await settle(tester);
    expect(find.text('Objet oublié\u00a0?'), findsNothing);
    server.rideState = 'finished';
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    await tester.tap(find.text('Objet oublié\u00a0?'));
    await settle(tester);
    expect(find.text('Faire sonner son téléphone'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('le téléphone du chauffeur sonne dans l’application ouverte, une fois par appel', (tester) async {
    final (login, server) = await _login(tester, _Driver.new, size: const Size(900, 2600));
    final stay = _Stay();
    var heard = 0;
    await tester.pumpWidget(MaterialApp(home: DriverRidePage(login: login, mapBuilder: _map, pollEvery: null, presenceEvery: null, followEvery: null,
        readPosition: () async => null, stay: stay, voice: (_) => true, newRideAlert: () { heard++; return true; })));
    await settle(tester);
    await AfterRides.of(login).read();
    expect(heard, 0);
    server.rang = DateTime.now();
    await AfterRides.of(login).read();
    await AfterRides.of(login).read();
    await settle(tester);
    expect(heard, 1);
    expect(stay.rings, ['Ton client a oublié quelque chose dans ta voiture'], reason: 'no name on a locked screen: its owner typed it');
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Activité ouvre la conversation tant qu’elle est possible ; le détail passe ensuite à l’assistance', (tester) async {
    final before = appVariant;
    appVariant = AppVariant.client;
    addTearDown(() => appVariant = before);
    final (login, server) = await _login(tester, AfterClient.new, size: const Size(420, 1400));
    await tester.pumpWidget(MaterialApp(home: ActivityTab(login: login, openRide: () {})));
    await settle(tester);
    expect(find.textContaining('Écris à Samuel jusqu’à'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('apres-$_ride')));
    await settle(tester);
    expect(find.text('Faire sonner son téléphone'), findsOneWidget);
    server.closed = true;
    await tester.pumpWidget(const SizedBox());
    final item = ActivityItem(kind: 'ride', reservationId: _ride, title: 'Mvan', at: server.ended, priceXaf: 420, outcome: 'Terminée', reportFrom: server.ended);
    await tester.pumpWidget(MaterialApp(home: ActivityDetailPage(login: login, item: item)));
    await settle(tester);
    await tester.tap(find.text('Objet oublié\u00a0?'));
    await settle(tester);
    expect(find.textContaining('La recherche est gratuite'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  Future<(LoginFlow, _Driver, _Stay, List<String>)> driving(WidgetTester tester, {int offers = 0, bool closed = false}) async {
    final (login, server) = await _login(tester, _Driver.new, size: const Size(900, 2600));
    server..offers = offers..closed = closed;
    final stay = _Stay(), said = <String>[];
    await tester.pumpWidget(MaterialApp(home: DriverRidePage(login: login, mapBuilder: _map, pollEvery: null, presenceEvery: null, followEvery: null,
        readPosition: () async => const RidePoint(3.8601, 11.5202), stay: stay, voice: (s) { said.add(s); return true; }, newRideAlert: () => true)));
    await settle(tester);
    return (login, server, stay, said);
  }

  /// The review of 30 December 2026: the answer that tells of the ride's end was lost, the client rang, and nothing was heard.
  testWidgets('la première lecture échoue après la course : elle repart seule, et la sonnerie arrivée entre-temps s’entend', (tester) async {
    final (login, server, stay, said) = await driving(tester, closed: true);
    final after = AfterRides.of(login);
    await after.read();
    server..closed = false..rang = DateTime.now()..failing = 2;
    await after.expect();
    expect(stay.rings, isEmpty);
    await tester.pump(const Duration(seconds: 16));
    await settle(tester);
    await tester.pump(const Duration(seconds: 31));
    await settle(tester);
    expect(stay.rings, ['Ton client a oublié quelque chose dans ta voiture']);
    await tester.pump(const Duration(seconds: 2));
    expect(said, ['Ton client a oublié quelque chose dans ta voiture.'], reason: 'no name aloud either');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('rouvrir l’application après la notification ne fait pas sonner une seconde fois', (tester) async {
    final (login, server, stay, _) = await driving(tester);
    await AfterRides.of(login).read();
    server.rang = DateTime.now();
    await AfterRides.of(login).back();
    await settle(tester);
    expect(stay.rings, isEmpty);
    expect(AfterRides.of(login).waiting, isNotNull, reason: 'it is written all the same');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('application derrière : la notification du téléphone sonne, pas une seconde par-dessus', (tester) async {
    final (login, server, stay, _) = await driving(tester);
    await AfterRides.of(login).read();
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    server.rang = DateTime.now();
    await AfterRides.of(login).read();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    expect(stay.rings, isEmpty);
    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await settle(tester);
    expect(stay.rings, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('une course proposée passe d’abord : l’appel sonne juste après', (tester) async {
    final (login, server, stay, _) = await driving(tester, offers: 1);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    await tester.tap(find.byTooltip('Actualiser').first);
    await settle(tester);
    expect(find.text('Accepter'), findsWidgets);
    await AfterRides.of(login).read();
    stay.rings.clear();
    server.rang = DateTime.now();
    await AfterRides.of(login).read();
    await settle(tester);
    expect(stay.rings, isEmpty, reason: 'its thirty seconds are his to answer');
    server.offers = 0;
    await tester.tap(find.byTooltip('Actualiser').first);
    await settle(tester);
    expect(stay.rings, ['Ton client a oublié quelque chose dans ta voiture']);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('la réponse d’un compte n’arrive jamais chez le suivant', (tester) async {
    final (login, server) = await _login(tester, AfterClient.new);
    final after = AfterRides.of(login);
    void heard() {}
    after.addListener(heard);
    server.holding = Completer<void>();
    final reading = after.read();
    await tester.runAsync(login.revoke);
    expect(login.session, isNull);
    server.holding!.complete();
    await reading;
    expect(after.open, isEmpty);
    after.removeListener(heard);
  });

  testWidgets('messages ouverts pendant la course : ils deviennent ceux d’après, puis se ferment avec l’assistance', (tester) async {
    final (login, server) = await _login(tester, AfterClient.new);
    server.closed = true;
    await tester.pumpWidget(MaterialApp(home: RideChatPage(login: login, ride: CityRideView.parse({...server.rideJson(), 'reservationId': _ride,
      'driver': {'firstName': 'Paul', 'vehicle': 'Toyota Yaris', 'color': 'Grise', 'plate': 'LT 123 AB', 'vehicleCondition': null, 'taxi': false}}), pollEvery: null)));
    await settle(tester);
    expect(find.text('J’arrive'), findsOneWidget);
    server.closed = false;
    await AfterRides.of(login).expect();
    await settle(tester);
    expect(find.text('Faire sonner son téléphone'), findsOneWidget);
    expect(find.text('J’ai oublié quelque chose'), findsOneWidget);
    await tester.tap(find.text('J’ai oublié quelque chose'));
    await settle(tester);
    expect(find.text('J’ai oublié quelque chose'), findsNWidgets(2), reason: 'the ready-made one, and the message sent');
    expect(find.text('Paul'), findsOneWidget);
    server.closed = true;
    await AfterRides.of(login).read();
    await settle(tester);
    // Founder, 31 December 2026: neither the name nor the messages stay once the contact is over.
    expect(find.text('Paul'), findsNothing);
    expect(find.text('Ton chauffeur'), findsOneWidget);
    expect(find.text('J’ai oublié quelque chose'), findsNothing);
    expect(find.text('Les messages ne sont plus affichés. En cas de litige, l’assistance peut les relire.'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.textContaining('Vous ne pouvez plus vous joindre'), findsOneWidget);
    expect(find.text('Demander à l’assistance'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('« Sonnerie envoyée » s’efface quand le chauffeur répond', (tester) async {
    final (login, server) = await _login(tester, AfterClient.new);
    await _after(tester, login, server);
    await tester.tap(find.text('Faire sonner son téléphone'));
    await settle(tester);
    expect(find.textContaining('Sonnerie envoyée'), findsOneWidget);
    server.messages.add({...server.messages.first, 'messageId': '41111111-2222-4333-8444-555555555559', 'text': 'Je l’ai trouvé'});
    await tester.tap(find.text('J’ai oublié quelque chose'));
    await settle(tester);
    expect(find.textContaining('Sonnerie envoyée'), findsNothing);
    await tester.pump(const Duration(minutes: 3));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('personne n’est monté : le détail ne parle pas d’objet oublié', (tester) async {
    final (login, server) = await _login(tester, AfterClient.new, size: const Size(420, 1400));
    server.closed = true;
    for (final travelled in [false, true]) {
      final item = ActivityItem(kind: 'ride', reservationId: _ride, title: 'Mvan', at: server.ended, priceXaf: 420, outcome: 'Client absent',
          reportFrom: server.ended, travelled: travelled);
      await tester.pumpWidget(MaterialApp(home: ActivityDetailPage(key: UniqueKey(), login: login, item: item)));
      await settle(tester);
      expect(find.text('Objet oublié\u00a0?'), travelled ? findsOneWidget : findsNothing);
      expect(find.text('Signaler un problème'), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
  });
}
