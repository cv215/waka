// Founder, 15 December 2026 (« Sonnerie + notification »): the ringtone chosen in Compte, two minutes before the taxi
// and when it is there, once each; chosen among five, kept on the phone.
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/app_variant.dart';
import 'package:waka_mobile/core/platform/ringtone.dart';
import 'package:waka_mobile/core/presentation/preference_store.dart';
import 'package:waka_mobile/features/home/presentation/account_tab.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';

import 'city_ride_test.dart' show RideFixture, fakeRideMap;
import 'driver_document_test.dart' as fixture;
import 'voyages_page_test.dart' show settle;

Future<(LoginFlow, RideFixture)> _signedIn(WidgetTester tester, {void Function(RideFixture)? before}) async {
  tester.view.physicalSize = const Size(900, 2600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  return (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = RideFixture(session);
    before?.call(gateway);
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
}

/// The page of the ride, read again every second; what it rings goes to [rung], its openings of the sound to [opened].
Future<void> _openRide(WidgetTester tester, LoginFlow login, List<int> rung, {List<String>? opened}) async {
  await tester.pumpWidget(MaterialApp(home: CityRidePage(key: UniqueKey(), login: login, mapBuilder: fakeRideMap,
      pollEvery: const Duration(seconds: 1), readPosition: () async => null, typingDelay: Duration.zero,
      playRingtone: rung.add, prepareRingtone: () => opened?.add('touch'))));
  await settle(tester);
}

/// The next reading of the ride by the page, then everything it starts.
Future<void> _nextReading(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 1));
  await settle(tester);
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({}); // the phone's own store, played here
    forgetRingtoneForTests();
  });

  testWidgets('sonne une fois à deux minutes du départ, une fois quand le taxi est là, jamais deux fois', (tester) async {
    final rung = <int>[];
    final (login, server) = await _signedIn(tester,
        before: (server) { server.inProgress = true; server.rideState = 'confirmed'; server.etaSeconds = 240; server.way = null; });
    await _openRide(tester, login, rung);
    expect(find.text('Ton chauffeur arrive dans 4\u00a0min'), findsOneWidget);
    expect(rung, isEmpty, reason: 'still four minutes away');

    server.etaSeconds = 121;
    await _nextReading(tester);
    expect(rung, isEmpty);
    server.etaSeconds = 120;
    await _nextReading(tester);
    expect(rung, [0], reason: 'two minutes away: the first ringtone, the one used without a choice');
    for (final seconds in [100, 130, 60]) {
      server.etaSeconds = seconds; // a traffic light, then closer again
      await _nextReading(tester);
    }
    expect(rung, [0], reason: 'once only for this ride');

    server.rideState = 'driver_arrived';
    server.etaSeconds = 0;
    await _nextReading(tester);
    expect(rung, [0, 0], reason: 'the taxi is there');
    await _nextReading(tester);
    await _nextReading(tester);
    expect(rung, [0, 0]);

    server.rideState = 'boarded';
    server.etaSeconds = 90;
    await _nextReading(tester);
    expect(find.text('Arrivée dans 2 min'), findsOneWidget);
    expect(rung, [0, 0], reason: 'nothing on board: the passenger is in the car');
  });

  testWidgets('la sonnerie suit les minutes de l’écran : la route dessinée, pas l’estimation du serveur', (tester) async {
    final rung = <int>[];
    final (login, server) = await _signedIn(tester, before: (server) {
      server.inProgress = true; server.rideState = 'confirmed'; server.etaSeconds = 400; server.way = RideFixture.roadOf(700);
    });
    await _openRide(tester, login, rung);
    await _nextReading(tester);
    expect(find.text('Ton chauffeur arrive dans 2\u00a0min'), findsOneWidget, reason: '700 m of road at 25 km/h');
    expect(rung, [0], reason: 'he reads two minutes: the phone rings now');
  });

  testWidgets('avant le paiement, le temps restant ne fait pas sonner', (tester) async {
    final rung = <int>[];
    final (login, server) = await _signedIn(tester,
        before: (server) { server.inProgress = true; server.rideState = 'awaiting_payment'; server.etaSeconds = 60; });
    await _openRide(tester, login, rung);
    await _nextReading(tester);
    expect(rung, isEmpty);
    server.rideState = 'confirmed';
    await _nextReading(tester);
    expect(rung, [0], reason: 'paid, and already near');
  });

  testWidgets('la page rouverte pendant la course ne sonne pas une deuxième fois ; la sonnerie choisie est celle qui sonne',
      (tester) async {
    final first = <int>[], second = <int>[];
    await tester.runAsync(() => chooseRingtone(3));
    final (login, server) = await _signedIn(tester,
        before: (server) { server.inProgress = true; server.rideState = 'confirmed'; server.etaSeconds = 80; });
    await _openRide(tester, login, first);
    expect(first, [3], reason: 'Marimba, chosen in Compte');
    await tester.pumpWidget(const SizedBox()); // the phone closed the page
    await _openRide(tester, login, second);
    await _nextReading(tester);
    expect(second, isEmpty, reason: 'the same ride, the same moment');
    server.rideState = 'driver_arrived';
    server.etaSeconds = 0;
    await _nextReading(tester);
    expect(second, [3], reason: 'the arrival has not rung yet');
  });

  testWidgets('« Commander » ouvre le son sur le toucher du client, puis chaque toucher pendant la course', (tester) async {
    final opened = <String>[];
    final (login, server) = await _signedIn(tester);
    await _openRide(tester, login, [], opened: opened);
    await tester.tap(find.text('Où vas-tu\u00a0?'));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('champ-depart')), 'Poste');
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Poste centrale'));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('champ-arrivee')), 'Bast');
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    expect(opened, isEmpty, reason: 'nothing to open before an order');
    server.searchState = 'matched';
    server.rideState = 'confirmed';
    await tester.tap(find.text('Commander · 370\u00a0F'));
    await settle(tester);
    expect(opened, ['touch']);
    await tester.tap(find.text('LT 123 AB'));
    expect(opened, ['touch', 'touch'], reason: 'a page read again was never touched: any touch opens the sound');
  });

  testWidgets('Compte > Sonnerie d’arrivée du taxi : un toucher fait entendre la sonnerie et la garde', (tester) async {
    final heard = <int>[];
    final (login, _) = await _signedIn(tester);
    await tester.pumpWidget(MaterialApp(home: AccountTab(login: login, playRingtone: heard.add, ringtones: true)));
    await settle(tester);
    expect(find.text('Sonnerie d’arrivée du taxi'), findsOneWidget);
    expect(find.text('Clochette'), findsOneWidget, reason: 'the ringtone in use, on the row');
    await tester.tap(find.text('Sonnerie d’arrivée du taxi'));
    await settle(tester);
    for (final name in ringtoneNames) {
      expect(find.text(name), findsWidgets, reason: name);
    }
    expect(find.textContaining('Elle sonne deux minutes avant'), findsOneWidget);
    expect(find.byIcon(Icons.radio_button_checked), findsOneWidget);

    await tester.tap(find.text('Klaxon doux'));
    await settle(tester);
    expect(heard, [4], reason: 'heard at once');
    expect(ringtoneChoice.value, 4);
    await tester.tap(find.text('Marimba'));
    await settle(tester);
    expect(heard, [4, 3]);
    expect(find.byIcon(Icons.radio_button_checked), findsOneWidget, reason: 'one choice');
    expect(await tester.runAsync(() => readPreference('ouimoon_arrival_ringtone')), 'Marimba');

    await tester.tapAt(const Offset(450, 60)); // the sheet closes
    await settle(tester);
    expect(find.textContaining('Elle sonne deux minutes avant'), findsNothing);
    expect(find.text('Marimba'), findsOneWidget, reason: 'the row shows the new one');

    forgetRingtoneForTests(); // the app closed and opened again
    expect(ringtoneChoice.value, 0);
    await tester.runAsync(loadRingtoneChoice);
    expect(ringtoneChoice.value, 3, reason: 'read again from this phone');
  });

  testWidgets('l’application des chauffeurs n’a pas cette ligne', (tester) async {
    final before = appVariant;
    addTearDown(() => appVariant = before);
    appVariant = AppVariant.driver;
    final (login, _) = await _signedIn(tester);
    await tester.pumpWidget(MaterialApp(home: AccountTab(login: login, ringtones: true)));
    await settle(tester);
    expect(find.text('Apparence'), findsOneWidget);
    expect(find.text('Sonnerie d’arrivée du taxi'), findsNothing);
  });

  testWidgets('hors d’un navigateur, où ces sonneries ne jouent pas, la ligne n’est pas proposée', (tester) async {
    final (login, _) = await _signedIn(tester);
    await tester.pumpWidget(MaterialApp(home: AccountTab(login: login)));
    await settle(tester);
    expect(find.text('Apparence'), findsOneWidget);
    expect(find.text('Sonnerie d’arrivée du taxi'), findsNothing);
  });

  test('un nom inconnu gardé par une autre version revient à la première sonnerie ; un mauvais numéro ne change rien', () async {
    FlutterSecureStorage.setMockInitialValues({'ouimoon_arrival_ringtone': 'Tambour'});
    await loadRingtoneChoice();
    expect(ringtoneChoice.value, 0);
    await chooseRingtone(9);
    expect(ringtoneChoice.value, 0);
    expect([for (var i = 0; i < ringtoneNames.length; i++) ringtoneLabel(i)], ringtoneNames, reason: 'the names in French');
  });
}
