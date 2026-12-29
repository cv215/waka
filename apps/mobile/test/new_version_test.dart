import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/core/presentation/ouimoon_glass.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/home/application/new_version.dart';
import 'package:waka_mobile/features/home/presentation/home_shell.dart';
import 'package:waka_mobile/features/home/presentation/new_version_bar.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart' show RidePoint;
import 'package:waka_mobile/features/payments/presentation/wallet_page.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/driver_ride_page.dart';

import 'city_ride_test.dart' show RideFixture, fakeRideMap;
import 'driver_document_test.dart' as fixture;
import 'driver_ride_test.dart' show DriverFixture;
import 'voyages_page_test.dart' show settle;

/// The site as a page sees it: the version held now (null: no answer), the questions asked, the pages opened again.
class _Site {
  String? mark = 'a';
  int asked = 0, reloads = 0;
  DateTime at = DateTime.utc(2026, 12, 17, 6);
  Completer<void>? slow;
  late final NewVersion version = NewVersion(now: () => at, reload: () => reloads++, read: () async {
    asked++;
    await slow?.future;
    return mark;
  });
}

void main() {
  late _Site site;
  setUp(() { site = _Site(); newVersion = site.version; });
  tearDown(() { newVersion = NewVersion(); appLanguage.value = AppLanguage.fr; });

  testWidgets('une version installée entre-temps est proposée au retour, une question au plus toutes les cinq minutes', (tester) async {
    await site.version.start();
    await site.version.start();
    expect(site.asked, 1, reason: 'one opening, one question');
    site.version.didChangeAppLifecycleState(AppLifecycleState.paused);
    expect(site.asked, 1);
    site.version.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump();
    expect((site.asked, site.version.offered), (2, false), reason: 'the same version: nothing to say');
    site.mark = 'b';
    site.at = site.at.add(const Duration(minutes: 4));
    await site.version.check();
    expect((site.asked, site.version.offered), (2, false));
    site.at = site.at.add(const Duration(minutes: 1));
    await site.version.check();
    expect((site.asked, site.version.offered, site.reloads), (3, true, 0), reason: 'never opened again by itself');
    // The former version put back on the site: this page is the right one again.
    site.mark = 'a';
    site.at = site.at.add(NewVersion.spacing);
    await site.version.check();
    expect(site.version.offered, isFalse);
  });

  testWidgets('sans réponse du site : rien de proposé, la question est reposée au retour suivant', (tester) async {
    site.mark = null;
    await site.version.start();
    await site.version.check();
    expect(site.version.offered, isFalse);
    site.mark = 'b';
    await site.version.check();
    expect((site.asked, site.version.offered), (3, false), reason: 'the first answer counts as the opening');
    site.mark = null;
    site.at = site.at.add(NewVersion.spacing);
    await site.version.check();
    expect(site.version.offered, isFalse, reason: 'a server restarting is not a new version');
  });

  Future<void> offer() async {
    await site.version.start();
    site.mark = 'b';
    await site.version.check();
  }

  testWidgets('la page se rouvre seulement d’un toucher, jamais sans réseau', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(WakaThemeChoice.dark), home: const Scaffold(body: NewVersionBar())));
    expect(tester.getSize(find.byType(NewVersionBar)).height, 0, reason: 'no room taken the rest of the time');
    await offer();
    await tester.pump();
    expect(find.text('Nouvelle version d’Ouimoon'), findsOneWidget);
    expect(site.reloads, 0);
    site.mark = null;
    await tester.tap(find.text('Mettre à jour'));
    await tester.pumpAndSettle();
    expect(site.reloads, 0, reason: 'the browser would show its own « no connection » page');
    expect(find.text('Pas de connexion. Réessaie dans un instant.'), findsOneWidget);
    site.mark = 'b';
    site.slow = Completer<void>();
    await tester.tap(find.text('Mettre à jour'));
    await tester.pump();
    await tester.tap(find.text('Un instant…'), warnIfMissed: false);
    site.slow!.complete();
    await tester.pumpAndSettle();
    expect(site.reloads, 1, reason: 'two touches, one opening');
  });

  testWidgets('cachée tant qu’une course, une recherche ou un chauffeur en ligne l’occupe, même annoncée pendant le dessin', (tester) async {
    final ride = Object(), online = Object();
    await offer();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Column(children: [
      Builder(builder: (context) { site.version.busy(ride, true); return const SizedBox(); }),
      const NewVersionBar(),
    ]))));
    await tester.pump();
    expect(find.text('Mettre à jour'), findsNothing);
    site.version..busy(online, true)..busy(online, true)..busy(ride, false);
    await tester.pump();
    await tester.pump();
    expect(find.text('Mettre à jour'), findsNothing, reason: 'the driver is still online');
    site.version.busy(online, false);
    await tester.pump();
    await tester.pump();
    expect(find.text('Mettre à jour'), findsOneWidget);
  });

  Future<LoginFlow> signedIn(WidgetTester tester, {void Function(RideFixture)? before, bool driver = false}) async => (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = driver ? DriverFixture(session) : RideFixture(session);
    before?.call(gateway);
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return login;
  }))!;

  testWidgets('client : proposée à l’accueil, cachée pendant la recherche et la course, de retour après', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await offer();
    for (final (state, searching, shown) in [(null, false, true), (null, true, false), ('awaiting_payment', false, false),
        ('confirmed', false, false), ('driver_arrived', false, false), ('boarded', false, false), (null, false, true)]) {
      final login = await signedIn(tester, before: (server) {
        server.access = 'none';
        server.inProgress = state != null;
        server.rideState = state ?? 'awaiting_payment';
        server.searchRunning = searching;
      });
      await tester.pumpWidget(MaterialApp(key: UniqueKey(), theme: buildWakaTheme(WakaThemeChoice.dark), home: HomeShell(login: login,
          voyages: const SizedBox(), course: CityRidePage(login: login, mapBuilder: fakeRideMap, readPosition: () async => null,
              pollEvery: null, playRingtone: (_) {}, prepareRingtone: () {}))));
      // A search draws a bar that never stops: a fixed time, not a still screen.
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(find.text('Où vas-tu\u00a0?'), shown ? findsOneWidget : findsNothing, reason: 'the ride itself is on the screen');
      expect(find.text('Mettre à jour').hitTestable(), shown ? findsOneWidget : findsNothing, reason: '$state, recherche : $searching');
      expect(tester.takeException(), isNull);
    }
    expect(site.reloads, 0);
  });

  testWidgets('téléphone couché : tout l’accueil peut passer au-dessus de la barre', (tester) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await offer();
    final login = await signedIn(tester, before: (server) => server.access = 'none');
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(WakaThemeChoice.dark), home: HomeShell(login: login,
        voyages: const SizedBox(), course: CityRidePage(login: login, mapBuilder: fakeRideMap, readPosition: () async => null,
            pollEvery: null, playRingtone: (_) {}, prepareRingtone: () {}))));
    await settle(tester);
    await tester.drag(find.text('Pour toi'), const Offset(0, -600));
    await settle(tester);
    expect(tester.getRect(find.text('VIP')).bottom, lessThanOrEqualTo(tester.getRect(find.byType(NewVersionBar)).top));
    expect(tester.takeException(), isNull);
  });

  testWidgets('chauffeur : cachée dès qu’il est en ligne, de retour quand il se met hors ligne', (tester) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await offer();
    final login = await signedIn(tester, driver: true);
    await tester.pumpWidget(MaterialApp(home: Scaffold(bottomNavigationBar: const NewVersionBar(), body: DriverRidePage(login: login,
        mapBuilder: fakeRideMap, readPosition: () async => const RidePoint(3.8601, 11.5202), openLink: (_) async => true,
        newRideAlert: () => true, voice: (_) => true, rideAlerts: (_) async => true, pollEvery: null, presenceEvery: null))));
    await settle(tester);
    expect(find.text('Mettre à jour'), findsOneWidget);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    expect(find.text('Mettre à jour'), findsNothing);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: NewVersionBar())));
    await settle(tester);
    expect(find.text('Mettre à jour'), findsOneWidget, reason: 'he left the driving page');
  });

  testWidgets('« Mon argent » la montre aussi : la page de la vidéo du 17 décembre', (tester) async {
    tester.view.physicalSize = const Size(280, 653);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await offer();
    final login = await signedIn(tester);
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(WakaThemeChoice.dark), home: WalletPage(login: login, pollEvery: null)));
    await settle(tester);
    expect(find.text('Mettre à jour').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(280, 653), Size(320, 568), Size(360, 740), Size(390, 844), Size(844, 390), Size(1366, 768)]) {
    for (final language in AppLanguage.values) {
      testWidgets('accueil ${size.width.round()} x ${size.height.round()} (${language.name}) : au-dessus des onglets, sur chacun, rien ne déborde', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        appLanguage.value = language;
        final login = await signedIn(tester, before: (server) => server.access = 'none');
        await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(WakaThemeChoice.dark),
            home: HomeShell(login: login, course: const Text('carte des courses'), voyages: const Text('voyages'))));
        await settle(tester);
        await offer();
        await settle(tester);
        final bar = find.text(tr('Mettre à jour'));
        for (final tab in ['Voyages', 'Activité', 'Compte', 'Course']) {
          await tester.tap(find.descendant(of: find.byType(FloatingTabs), matching: find.text(tr(tab))));
          await settle(tester);
          expect(bar.hitTestable(), findsOneWidget, reason: tab);
          final button = tester.getRect(find.widgetWithText(FilledButton, tr('Mettre à jour')));
          expect(button.bottom, lessThanOrEqualTo(tester.getRect(find.byType(FloatingTabs)).top), reason: tab);
          expect(button.height, greaterThanOrEqualTo(48));
          expect(button.right, lessThanOrEqualTo(size.width));
          expect(tester.getSize(find.byType(OuimoonGlass).first).width, lessThanOrEqualTo(math.min(608, size.width)));
          expect(tester.takeException(), isNull);
        }
        await tester.tap(bar);
        await settle(tester);
        expect(site.reloads, 1);
      });
    }
  }
}
