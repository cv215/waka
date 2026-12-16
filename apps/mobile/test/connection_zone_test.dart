import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/app_variant.dart';
import 'package:waka_mobile/core/config/local_api_configuration.dart';
import 'package:waka_mobile/core/platform/browser_location.dart';
import 'package:waka_mobile/features/home/data/connection_zone.dart';
import 'package:waka_mobile/features/home/presentation/home_shell.dart';
import 'package:waka_mobile/features/home/presentation/location_gate.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart' show ReadPosition;

import 'app_variant_test.dart' show home, variant, tab;
import 'city_ride_test.dart' show RideFixture;
import 'driver_document_test.dart' as fixture;
import 'driver_ride_test.dart' show DriverFixture;
import 'voyages_page_test.dart' show settle;

/// A client whose server also takes the town; it keeps each town it was sent.
class ZoneFixture extends RideFixture implements ConnectionZoneGateway {
  ZoneFixture(super.session);
  final sent = <String>[];
  @override
  Future<void> reportConnectionCity(LoginSession session, String client, String city) async => sent.add(city);
}

/// The phone's answers about its position, as the test sets them; put back after the test.
void phoneLocation(List<LocationAccess> answers, {List<bool>? asked, List<LocationAccess>? opened}) {
  final (before, beforeOpen) = (locationAccess, openLocationSettings);
  locationAccess = ({bool ask = false}) async {
    asked?.add(ask);
    return answers.length > 1 ? answers.removeAt(0) : answers.first;
  };
  openLocationSettings = (state) async { opened?.add(state); return true; };
  addTearDown(() { locationAccess = before; openLocationSettings = beforeOpen; });
}

Future<ZoneFixture> _client(WidgetTester tester, ReadPosition read) async {
  tester.view.physicalSize = const Size(900, 2000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (login, gateway) = (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = ZoneFixture(session);
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
  await tester.pumpWidget(MaterialApp(home: HomeShell(login: login, course: const Text('carte'), voyages: const Text('voyages'),
      readPosition: read)));
  await settle(tester);
  return gateway;
}

void main() {
  test('la ville : le centre le plus proche dans son rayon, « AUTRE » ailleurs au Cameroun, rien hors du Cameroun', () {
    expect(connectionCity(3.8667, 11.5167), 'YAOUNDE', reason: 'Yaoundé centre');
    expect(connectionCity(3.83, 11.62), 'YAOUNDE', reason: 'Nkoabang side, about 14 km out');
    expect(connectionCity(4.0511, 9.7085), 'DOUALA', reason: 'Akwa');
    expect(connectionCity(4.02, 9.21), 'LIMBE');
    expect(connectionCity(4.15, 9.24), 'BUEA', reason: 'Limbé and Buea are 15 km apart: the nearest wins');
    expect(connectionCity(3.52, 11.50), 'MBALMAYO');
    expect(connectionCity(4.5, 12.5), otherCity, reason: 'between towns');
    expect(connectionCity(48.8566, 2.3522), isNull, reason: 'Paris');
    expect(connectionCity(1.4, 11.5), isNull);
    expect(connectionCity(double.nan, 11.5), isNull);
    expect(connectionCities.map((c) => c.$1).toSet(), hasLength(connectionCities.length), reason: 'each code once');
  });

  test('le téléphone envoie seulement la ville, et jamais un code inconnu', () async {
    // The widget tests of this file answer every HTTP call with 400: this one talks to a real local server.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final seen = <String>[];
    server.listen((request) async {
      seen.add('${request.method} ${request.uri} ${request.headers.contentType?.mimeType} ${await utf8.decodeStream(request)}');
      request.response.statusCode = 204;
      request.response.headers.set('Cache-Control', 'no-store');
      await request.response.close();
    });
    final client = LoginClient(LocalApiConfiguration.parse(environment: 'dev', baseUrl: 'http://127.0.0.1:${server.port}',
        releaseMode: false));
    addTearDown(client.dispose);
    final session = fixture.grant();
    const phone = '41111111-2222-4333-8444-555555555555';
    await client.reportConnectionCity(session, phone, 'DOUALA');
    await client.reportConnectionCity(session, phone, otherCity);
    expect(seen, ['PUT /api/v1/me/connection-zone application/json {"city":"DOUALA"}',
        'PUT /api/v1/me/connection-zone application/json {"city":"AUTRE"}']);
    for (final bad in ['PARIS', 'INCONNUE', 'douala', '']) {
      await expectLater(client.reportConnectionCity(session, phone, bad),
          throwsA(isA<PhotoProblem>().having((p) => p.failure, 'failure', PhotoFailure.invalid)));
    }
    expect(seen, hasLength(2), reason: 'nothing leaves the phone for a town not in the list');
  });

  testWidgets('à l’ouverture, la ville part une fois ; au retour dans l’app, pas avant 10 minutes', (tester) async {
    final server = await _client(tester, () async => const RidePoint(3.8667, 11.5167));
    expect(server.sent, ['YAOUNDE']);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(server.sent, hasLength(1), reason: 'the same app run, less than 10 minutes later');
  });

  testWidgets('position refusée ou hors du Cameroun : rien n’est envoyé et l’app marche', (tester) async {
    final refused = await _client(tester, () async => null);
    expect(refused.sent, isEmpty);
    expect(find.text('carte'), findsOneWidget);
    final abroad = await _client(tester, () async => const RidePoint(48.8566, 2.3522));
    expect(abroad.sent, isEmpty);
  });

  testWidgets('au retour dans l’app, la question du système n’est jamais reposée', (tester) async {
    final asked = <bool>[];
    phoneLocation([LocationAccess.denied], asked: asked);
    var reads = 0;
    await _client(tester, () async { reads++; return null; });
    expect(reads, 1, reason: 'the opening reads (and may ask)');
    expect(asked, isEmpty);
  });

  testWidgets('app chauffeur : sans position, l’écran de conduite est remplacé ; « Autoriser la position » le rouvre',
      (tester) async {
    variant(AppVariant.driver);
    final asked = <bool>[];
    phoneLocation([LocationAccess.denied, LocationAccess.granted], asked: asked);
    await home(tester, DriverFixture.new);
    expect(find.text('écran chauffeur'), findsNothing);
    expect(find.text('Autorise ta position pour conduire'), findsOneWidget);
    expect(find.textContaining('ta position est obligatoire'), findsOneWidget);
    expect(asked, [true], reason: 'opening the driver side asks the system’s question');
    await tester.tap(tab('Compte'));
    await settle(tester);
    expect(find.text('Mon profil chauffeur'), findsOneWidget, reason: 'the other tabs stay open');
    await tester.tap(tab('Conduire'));
    await settle(tester);
    await tester.tap(find.text('Autoriser la position'));
    await settle(tester);
    expect(find.text('écran chauffeur'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('localisation éteinte ou refusée pour de bon : le bouton ouvre les réglages, le retour dans l’app relit',
      (tester) async {
    variant(AppVariant.driver);
    final opened = <LocationAccess>[];
    phoneLocation([LocationAccess.serviceOff, LocationAccess.deniedForever, LocationAccess.granted], opened: opened);
    await home(tester, DriverFixture.new);
    expect(find.text('Active la localisation du téléphone'), findsOneWidget);
    await tester.tap(find.text('Activer la localisation'));
    await settle(tester);
    expect(opened, [LocationAccess.serviceOff]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(find.text('Autorise la position dans les réglages'), findsOneWidget);
    await tester.tap(find.text('Ouvrir les réglages'));
    await settle(tester);
    expect(opened, [LocationAccess.serviceOff, LocationAccess.deniedForever]);
    await tester.tap(find.text('J’ai autorisé'));
    await settle(tester);
    expect(find.text('écran chauffeur'), findsOneWidget);
  });

  // Founder, 16 December 2026: « je n'arrive pas à ouvrir les réglages en appuyant sur ouvrir les réglages ».
  void browser(BrowserDevice device, {VoidCallback? onRestart}) {
    final (before, restart) = (locationBrowser, restartPage);
    locationBrowser = device;
    restartPage = onRestart ?? () {};
    addTearDown(() { locationBrowser = before; restartPage = restart; });
  }

  testWidgets('site installé sur iPhone : pas de bouton qui ne peut rien ouvrir, les étapes sont écrites, « J’ai autorisé » relit vraiment',
      (tester) async {
    variant(AppVariant.driver);
    final asked = <bool>[], opened = <LocationAccess>[];
    var restarts = 0;
    browser(BrowserDevice.iphoneApp, onRestart: () => restarts++);
    phoneLocation([LocationAccess.deniedForever, LocationAccess.deniedForever, LocationAccess.granted], asked: asked, opened: opened);
    await home(tester, DriverFixture.new);
    expect(find.text('Ouvrir les réglages'), findsNothing);
    expect(find.textContaining('Sites web Safari'), findsOneWidget);
    expect(find.text('Relancer Ouimoon'), findsNothing);
    await tester.ensureVisible(find.text('J’ai autorisé'));
    await tester.tap(find.text('J’ai autorisé'));
    await settle(tester);
    expect(asked, [true, true], reason: 'the browser is really asked again, not only what it says of the permission');
    expect(find.textContaining('Ta position est encore refusée'), findsOneWidget);
    await tester.ensureVisible(find.text('Relancer Ouimoon'));
    await tester.tap(find.text('Relancer Ouimoon'));
    expect(restarts, 1);
    await tester.tap(find.text('J’ai autorisé'));
    await settle(tester);
    expect(find.text('écran chauffeur'), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('navigateur : de retour des réglages, la position est vraiment relue', (tester) async {
    variant(AppVariant.driver);
    final asked = <bool>[];
    browser(BrowserDevice.androidBrowser);
    phoneLocation([LocationAccess.deniedForever, LocationAccess.granted], asked: asked);
    await home(tester, DriverFixture.new);
    expect(find.textContaining('à gauche de l’adresse'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(asked, [true, true]);
    expect(find.text('écran chauffeur'), findsOneWidget);
  });

  test('navigateur : « refusé » n’est cru qu’après une vraie lecture ; un GPS muet n’est pas un refus', () async {
    Future<LocationAccess> access(String? said, BrowserFix fix, {bool ask = true}) =>
        browserLocationAccess(ask: ask, state: () async => said, read: () async => (fix, 3.8, 11.5));
    expect(await access('denied', BrowserFix.found), LocationAccess.granted, reason: 'an iPhone web app says denied and reads');
    expect(await access('denied', BrowserFix.refused), LocationAccess.deniedForever);
    expect(await access('prompt', BrowserFix.notFound), LocationAccess.granted);
    expect(await access(null, BrowserFix.refused), LocationAccess.deniedForever);
    var reads = 0;
    Future<LocationAccess> quiet(String? said) => browserLocationAccess(state: () async => said,
        read: () async { reads++; return (BrowserFix.found, 0.0, 0.0); });
    expect([await quiet('granted'), await quiet('prompt'), await quiet(null), await quiet('denied')],
        [LocationAccess.granted, LocationAccess.denied, LocationAccess.denied, LocationAccess.deniedForever]);
    expect(reads, 0, reason: 'no question by itself');
  });

  testWidgets('dans l’app réunie (navigateur), le côté Chauffeur demande aussi la position', (tester) async {
    variant(AppVariant.combined);
    phoneLocation([LocationAccess.denied]);
    await home(tester, DriverFixture.new);
    expect(find.text('carte client'), findsOneWidget, reason: 'the client side never needs it');
    await tester.tap(find.text('Chauffeur'));
    await settle(tester);
    expect(find.text('Autorise ta position pour conduire'), findsOneWidget);
    expect(find.text('écran chauffeur'), findsNothing);
  });

  for (final size in const [Size(280, 653), Size(320, 568), Size(320, 640), Size(360, 640), Size(360, 740), Size(360, 800),
      Size(375, 667), Size(375, 812), Size(390, 844), Size(393, 851), Size(412, 915), Size(430, 932), Size(844, 390),
      Size(800, 360)]) {
    testWidgets('${size.width.toInt()}×${size.height.toInt()} : l’écran de position du chauffeur, sans débordement',
        (tester) async {
      variant(AppVariant.driver);
      phoneLocation([LocationAccess.deniedForever]);
      await home(tester, DriverFixture.new, size: size);
      expect(find.byType(LocationGate), findsOneWidget);
      await tester.scrollUntilVisible(find.text('J’ai autorisé'), 80, scrollable: find.descendant(
          of: find.byType(LocationGate), matching: find.byType(Scrollable)).first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final button = tester.getRect(find.text('Ouvrir les réglages'));
      expect(button.right <= size.width && button.left >= 0, isTrue);
    });
  }
}
