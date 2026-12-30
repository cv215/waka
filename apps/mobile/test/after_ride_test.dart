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

/// The rides still open after their end, as the server gives them (K109).
mixin AfterServer implements AfterRideGateway {
  final afterCalls = <String>[];
  bool closed = false, phoneReady = true, lost = false;
  String role = 'client';
  int waiting = 0, left = 3;
  DateTime? next, rang;
  final DateTime ended = DateTime.now().toUtc().subtract(const Duration(minutes: 5));
  PhotoProblem? refusal;

  static String? _at(DateTime? at) => at?.toUtc().toIso8601String();
  Map<String, Object?> afterJson() => {'reservationId': _ride, 'viewerRole': role, 'otherFirstName': role == 'client' ? 'Samuel' : 'Awa',
    'endedAt': _at(ended), 'openUntil': _at(ended.add(const Duration(minutes: 30))), 'waitingMessages': waiting,
    'ringsLeft': role == 'client' ? left : 0, 'nextRingAt': role == 'client' && left > 0 ? _at(next ?? DateTime.now()) : null, 'lastRingAt': _at(rang)};

  @override
  Future<List<AfterRideView>> afterRides(LoginSession s, String c) async {
    afterCalls.add('read');
    return AfterRideView.parseList(closed ? [] : [afterJson()]);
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

class AfterClient extends ChatFixture with AfterServer { AfterClient(super.session); }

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
  void newRide(String title, String text, Duration left) => rings.add(title);
  @override
  void rideGone() {}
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
    expect(find.textContaining('Ça sonne. Sans réponse, tu pourras refaire sonner à'), findsOneWidget);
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
    expect(find.textContaining('Ce téléphone n’accepte pas les sonneries'), findsOneWidget);
    expect(find.text('Faire sonner son téléphone'), findsNothing);
    expect(find.text('Demander à l’assistance'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('après 30 minutes, plus de message : l’assistance reçoit la demande', (tester) async {
    final (login, server) = await _login(tester, AfterClient.new);
    server.closed = true;
    await _after(tester, login, server);
    expect(find.text('Les 30 minutes après la course sont passées\u00a0: vous ne pouvez plus vous écrire.'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Faire sonner son téléphone'), findsNothing);
    await tester.tap(find.text('Demander à l’assistance'));
    await settle(tester);
    expect(find.text('Objet oublié'), findsOneWidget);
    expect(find.textContaining('La recherche est gratuite, sans garantie'), findsOneWidget);
    await tester.tap(find.text('Envoyer'));
    await settle(tester);
    expect(find.text('Décris l’objet pour pouvoir envoyer.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Un sac noir, à l’arrière');
    await tester.tap(find.text('Envoyer'));
    await settle(tester);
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
    expect(find.text('1 message de Awa'), findsOneWidget, reason: 'only what is new');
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
    expect(stay.rings, ['Awa a oublié quelque chose dans ta voiture']);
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
}
