import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/app_build.dart';
import 'package:waka_mobile/core/app_variant.dart';
import 'package:waka_mobile/core/config/local_api_configuration.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/features/home/application/app_controls.dart';
import 'package:waka_mobile/features/home/application/new_version.dart';
import 'package:waka_mobile/features/home/presentation/control_bar.dart';
import 'package:waka_mobile/features/home/presentation/update_required_page.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';

/// What the server answers to GET /api/v1/public/app, or no answer at all.
class _Gateway implements ControlsGateway {
  Object? answer;
  int calls = 0;
  @override
  Future<Object?> publicControls() async {
    calls++;
    if (answer == null) throw const SocketException('pas de réseau');
    return answer;
  }
}

Map<String, Object?> controls({int minimum = 0, int latest = 0, int driverMinimum = 0, int driverLatest = 0, List<Object> paused = const [],
        List<Map<String, Object?>> announcements = const [], Map<String, Object?>? subscription}) => {
      'android': {
        'client': {'minimum': minimum, 'latest': latest},
        'driver': {'minimum': driverMinimum, 'latest': driverLatest},
      },
      'paused': paused,
      'announcements': announcements,
      'subscription': subscription ?? {'active': false, 'startsAt': null, 'trialUntil': null, 'priceXaf': 3000, 'trialDays': 7},
    };

void main() {
  late AppVariant before;
  late _Gateway server;
  late DateTime at;
  final kept = <String, String>{};
  AppControls make() => AppControls(server, now: () => at, read: (key) async => kept[key], write: (key, value) async => kept[key] = value);
  setUp(() {
    before = appVariant;
    kept.clear();
    appVariant = AppVariant.client;
    server = _Gateway();
    at = DateTime.utc(2026, 12, 21, 18);
    newVersion = NewVersion(read: () async => null, reload: () {});
  });
  tearDown(() {
    appVariant = before;
    appControls = AppControls(server);
    newVersion = NewVersion();
    appLanguage.value = AppLanguage.fr;
  });

  test('le numéro de version de l’application est celui de pubspec.yaml', () {
    final version = RegExp(r'^version: .*\+(\d+)$', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())!;
    expect(appBuild, int.parse(version.group(1)!));
  });

  test('sans réponse, rien n’est en pause et aucune mise à jour n’est exigée', () async {
    final setting = make();
    await setting.refresh();
    expect(setting.view.paused, isEmpty);
    expect((setting.view.minimumBuild, setting.view.latestBuild, setting.notice, setting.view.subscription), (0, 0, null, null));
  });

  test('chaque application lit sa propre version ; une question par minute au plus', () async {
    server.answer = controls(minimum: 3, latest: 5, driverMinimum: 7, driverLatest: 9);
    final setting = make();
    await setting.refresh();
    await setting.refresh();
    expect((server.calls, setting.view.minimumBuild, setting.view.latestBuild), (1, 3, 5));
    appVariant = AppVariant.driver;
    at = at.add(const Duration(minutes: 1));
    await setting.refresh();
    expect((server.calls, setting.view.minimumBuild, setting.view.latestBuild), (2, 7, 9));
  });

  test('une réponse illisible ne change rien ; un service inconnu est ignoré', () async {
    final setting = make();
    server.answer = controls(paused: ['vip', 'un_service_futur']);
    await setting.refresh();
    expect(setting.view.paused, {AppService.vip});
    for (final broken in <Object>[[], 'x', {'android': 3}, controls()..['paused'] = 'vip', controls()..['subscription'] = {'active': 1},
        controls()..['announcements'] = 'x', controls()..['announcements'] = [{'id': 3}],
        controls(subscription: {'active': true, 'startsAt': null, 'trialUntil': null, 'priceXaf': 3000, 'trialDays': 7})]) {
      server.answer = broken;
      await setting.refresh(force: true);
      expect(setting.view.paused, {AppService.vip}, reason: '$broken');
    }
  });

  test('l’annonce est lue dans la langue choisie et seulement par son public', () async {
    final setting = make();
    Map<String, Object?> notice(String audience) => {'id': '7a1c2f4e-58b3-4d0a-9e61-2b7c9d3f0a15', 'fr': 'Bonne fête à tous.', 'en': 'Happy holidays.',
      'audience': audience, 'tone': 'info'};
    server.answer = controls(announcements: [notice('drivers')]);
    await setting.refresh();
    expect(setting.notice, isNull, reason: 'the passengers’ app says nothing of a message for the drivers');
    server.answer = controls(announcements: [notice('drivers'), notice('everyone')]);
    await setting.refresh(force: true);
    expect(setting.notice!.text, 'Bonne fête à tous.');
    appLanguage.value = AppLanguage.en;
    expect(setting.notice!.text, 'Happy holidays.');
  });

  test('un message à la fois, le plus récent d’abord ; fermé, il ne revient pas, même après avoir rouvert l’application', () async {
    Map<String, Object?> notice(int n) => {'id': '7a1c2f4e-58b3-4d0a-9e61-2b7c9d3f0a1$n', 'fr': 'Message $n.', 'en': 'Message $n.',
      'audience': 'everyone', 'tone': 'info'};
    server.answer = controls(announcements: [notice(2), notice(1)]);
    final setting = make();
    await setting.refresh();
    expect(setting.notice!.text, 'Message 2.');
    setting.close(setting.notice!);
    expect(setting.notice!.text, 'Message 1.');
    setting.close(setting.notice!);
    expect(setting.notice, isNull);
    // The app opened again tomorrow: a new message only.
    server.answer = controls(announcements: [notice(3), notice(2), notice(1)]);
    final tomorrow = make();
    await tomorrow.refresh();
    expect(tomorrow.notice!.text, 'Message 3.');
    tomorrow.close(tomorrow.notice!);
    expect(tomorrow.notice, isNull);
  });

  test('l’abonnement garde le prix, l’essai et la date écrits par le serveur', () async {
    final setting = make();
    server.answer = controls(subscription: {'active': true, 'startsAt': '2027-02-01T00:00:00Z', 'trialUntil': '2027-02-15T00:00:00Z',
      'priceXaf': 2500, 'trialDays': 14});
    await setting.refresh();
    final s = setting.view.subscription!;
    expect((s.active, s.priceXaf, s.trialDays, s.startsAt, s.trialUntil), (true, 2500, 14, DateTime.utc(2027, 2, 1), DateTime.utc(2027, 2, 15)));
  });

  test('la question part sans compte ni clé, sur l’adresse du serveur', () async {
    // The widget tests' binding answers 400 to everything: a real local server here.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    final seen = <HttpRequest>[];
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    http.listen((request) {
      seen.add(request);
      request.response
        ..headers.contentType = ContentType.json
        ..headers.set(HttpHeaders.cacheControlHeader, 'max-age=30')
        ..write(jsonEncode(controls(paused: ['rides'])));
      request.response.close();
    });
    final client = LoginClient(LocalApiConfiguration.parse(environment: 'dev', baseUrl: 'http://127.0.0.1:${http.port}', releaseMode: false));
    addTearDown(client.dispose);
    final setting = AppControls(client);
    await setting.refresh();
    expect(setting.view.paused, {AppService.rides});
    expect((seen.single.method, seen.single.uri.toString()), ('GET', '/api/v1/public/app'));
    expect(seen.single.headers.value(HttpHeaders.authorizationHeader), isNull);
  });

  group('« Mets à jour Ouimoon »', () {
    late List<Uri> opened;
    late bool opens;
    Future<void> show(WidgetTester tester, {Size size = const Size(360, 640)}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      opened = [];
      opens = true;
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => UpdateGate(android: true, open: (link) async { opened.add(link); return opens; }, child: child!),
        home: const Scaffold(body: Text('accueil')),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('une version trop ancienne : l’écran couvre tout et ouvre le Play Store de la bonne application', (tester) async {
      server.answer = controls(minimum: appBuild + 1, latest: appBuild + 1);
      appControls = make();
      await appControls.refresh();
      await show(tester);
      expect(find.text('Mets à jour Ouimoon'), findsOneWidget);
      expect(find.text('accueil').hitTestable(), findsNothing);
      await tester.tap(find.text('Mettre à jour'));
      await tester.pumpAndSettle();
      expect(opened.single.toString(), 'https://play.google.com/store/apps/details?id=com.ouimoon.app');
      appVariant = AppVariant.driver;
      server.answer = controls(driverMinimum: appBuild + 1);
      await appControls.refresh(force: true);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mettre à jour'));
      await tester.pumpAndSettle();
      expect(opened.last.toString(), 'https://play.google.com/store/apps/details?id=com.ouimoon.driver');
      expect(tester.takeException(), isNull);
    });

    testWidgets('la version demandée, ou une plus récente : rien', (tester) async {
      server.answer = controls(minimum: appBuild, latest: appBuild);
      appControls = make();
      await appControls.refresh();
      await show(tester);
      expect(find.text('Mets à jour Ouimoon'), findsNothing);
      expect(find.text('accueil').hitTestable(), findsOneWidget);
    });

    testWidgets('jamais pendant une course : l’écran attend la fin', (tester) async {
      appControls = make();
      await show(tester);
      final ride = Object();
      newVersion.busy(ride, true);
      server.answer = controls(minimum: appBuild + 1);
      await appControls.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Mets à jour Ouimoon'), findsNothing);
      newVersion.busy(ride, false);
      await tester.pumpAndSettle();
      expect(find.text('Mets à jour Ouimoon'), findsOneWidget);
    });

    testWidgets('une course déjà en cours à l’ouverture : on peut entrer quand même', (tester) async {
      server.answer = controls(minimum: appBuild + 1);
      appControls = make();
      await appControls.refresh();
      await show(tester);
      await tester.tap(find.text('J’ai une course en cours'));
      await tester.pumpAndSettle();
      expect(find.text('Mets à jour Ouimoon'), findsNothing);
      expect(find.text('accueil').hitTestable(), findsOneWidget);
    });

    testWidgets('le Play Store ne s’ouvre pas : l’écran le dit', (tester) async {
      server.answer = controls(minimum: appBuild + 1);
      appControls = make();
      await appControls.refresh();
      await show(tester, size: const Size(320, 480));
      opens = false;
      await tester.tap(find.text('Mettre à jour'));
      await tester.pumpAndSettle();
      expect(find.text('Le Play Store ne s’ouvre pas. Ouvre-le toi-même et cherche «\u00a0Ouimoon\u00a0».'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  test('Android : une version plus récente, pas obligatoire, est proposée dans la barre', () async {
    appControls = make();
    var opened = 0;
    final version = androidVersion(open: () => opened++, now: () => at);
    await version.start(opened: '$appBuild');
    await version.check();
    expect(version.offered, isFalse, reason: 'no answer: this build is the right one');
    server.answer = controls(latest: appBuild + 1);
    at = at.add(const Duration(minutes: 5));
    await version.check();
    expect(version.offered, isTrue);
    expect(await version.open(), isTrue);
    expect(opened, 1);
    server.answer = controls(latest: appBuild - 1);
    at = at.add(const Duration(minutes: 5));
    await version.check();
    expect(version.offered, isFalse, reason: 'an older number never asks for anything');
  });

  group('la barre des commandes', () {
    Future<void> show(WidgetTester tester, {double width = 360, double scale = 1}) async {
      tester.view.physicalSize = Size(width, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: MediaQuery(data: MediaQueryData(size: Size(width, 640), textScaler: TextScaler.linear(scale)),
          child: const Scaffold(body: ControlBar()))));
      await tester.pumpAndSettle();
    }

    testWidgets('un service en pause est dit en clair, une annonce se ferme et ne revient pas', (tester) async {
      server.answer = controls(paused: ['rides'], announcements: [{'id': '7a1c2f4e-58b3-4d0a-9e61-2b7c9d3f0a15',
        'fr': 'Demain, retard possible sur l’axe lourd.', 'en': 'Delays tomorrow.', 'audience': 'everyone', 'tone': 'info'}]);
      appControls = make();
      await appControls.refresh();
      await show(tester);
      expect(find.text('Les courses en ville sont en pause pour le moment.'), findsOneWidget);
      expect(find.text('Demain, retard possible sur l’axe lourd.'), findsOneWidget);
      await tester.tap(find.byTooltip('Fermer'));
      await tester.pumpAndSettle();
      expect(find.text('Demain, retard possible sur l’axe lourd.'), findsNothing);
      expect(find.text('Les courses en ville sont en pause pour le moment.'), findsOneWidget, reason: 'a pause stays said');
      await appControls.refresh(force: true);
      await tester.pumpAndSettle();
      expect(find.text('Demain, retard possible sur l’axe lourd.'), findsNothing);
    });

    testWidgets('rien à dire : aucune place prise ; un long texte tient sur un petit écran agrandi', (tester) async {
      server.answer = controls();
      appControls = make();
      await appControls.refresh();
      await show(tester);
      expect(tester.getSize(find.byType(ControlBar)).height, 0);
      server.answer = controls(paused: ['rides', 'vip', 'voyages', 'top_ups', 'withdrawals'], announcements: [{
        'id': '8a1c2f4e-58b3-4d0a-9e61-2b7c9d3f0a15', 'fr': 'mot ' * 60, 'en': 'word ' * 60, 'audience': 'everyone', 'tone': 'important'}]);
      await appControls.refresh(force: true);
      await show(tester, width: 280, scale: 2);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(ControlBar)).height, lessThan(640 * 0.45));
    });
  });
}
