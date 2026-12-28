import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/waka_logo.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart' show RidePreview3D;
import 'package:waka_mobile/features/rides/presentation/driver_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/driving_bar.dart';

import 'driver_document_test.dart' as fixture;
import 'driver_voice_test.dart' show start;
import 'driving_view_test.dart' show DrivingFixture, rideId;
import 'voyages_page_test.dart' show settle;

void main() {
  testWidgets('la première proposition affiche les deux points, le gain et la carte 3D avant le guidage', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (login, server) = (await tester.runAsync(() async {
      final session = fixture.grant(), store = fixture.MemoryStore();
      await store.write(LoginSnapshot(randomLoginId(), session: session));
      final server = DrivingFixture(session)..offers = 1;
      final login = LoginFlow(server, store);
      await login.initialize();
      return (login, server);
    }))!;
    RidePoint? origin, pickup, destination;
    RidePreview3D? preview;
    await tester.pumpWidget(MaterialApp(home: DriverRidePage(
      login: login, title: '', readPosition: () async => start, newRideAlert: () => true,
      pollEvery: null, presenceEvery: null, followEvery: null,
      mapBuilder: (context, from, to, onTap, {driver, paths, clients, follow = false, heading, carColour, prospects, onCentre}) {
        preview = RidePreview3D.maybeOf(context);
        origin = from;
        pickup = prospects?.firstOrNull;
        destination = to;
        return const SizedBox.expand();
      },
    )));
    await settle(tester);
    expect(preview?.active, isFalse);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(preview?.active, isTrue);
    expect(preview?.bottom, greaterThan(0));
    expect(origin, start);
    expect(pickup, const RidePoint(3.8667, 11.5167));
    expect(destination, const RidePoint(3.8935, 11.509));
    expect(find.byType(WakaLogo), findsOneWidget);
    for (final label in ['Nouvelle course', 'Départ', 'Destination', 'Tu gagnes\n333\u00a0F', '1 personne', 'Paiement dans l’appli']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('Accepter').hitTestable(), findsOneWidget);
    await tester.tap(find.byKey(const Key('menu-proposition')));
    await settle(tester);
    expect(find.text('Passer hors ligne'), findsOneWidget);
    await tester.tap(find.byKey(const Key('menu-proposition')));
    await settle(tester);
    await tester.tap(find.text('Refuser'));
    await settle(tester);
    expect(server.driverCalls, contains('answer:false'));
    expect(preview?.active, isFalse);
    expect(find.byKey(const Key('proposition-fixe')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('le guidage suit le prochain arrêt et masque la progression hors du tracé', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final login = (await tester.runAsync(() async {
      final session = fixture.grant(), store = fixture.MemoryStore();
      await store.write(LoginSnapshot(randomLoginId(), session: session));
      final server = DrivingFixture(session)..accepted.add(rideId)..rideState = 'confirmed';
      final login = LoginFlow(server, store);
      await login.initialize();
      return login;
    }))!;
    var here = start;
    await tester.pumpWidget(MaterialApp(home: DriverRidePage(
      login: login, title: '', readPosition: () async => here,
      pollEvery: null, presenceEvery: null, followEvery: const Duration(minutes: 1),
      mapBuilder: (context, from, to, onTap, {driver, paths, clients, follow = false, heading, carColour, prospects, onCentre})
          => const SizedBox.expand(),
    )));
    await settle(tester);
    // Let the first GPS update speak, then dismiss the temporary arrival estimate.
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
    final progress = find.byKey(const Key('progression-conduite'));
    final guidance = find.byType(DrivingGuidance);
    expect(tester.widget<DrivingGuidance>(guidance).metres, closeTo(1113, 5));
    expect(find.text('Aller chercher Awa'), findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(progress).value, closeTo(0, 0.01));
    await tester.tap(find.byTooltip('Couper les annonces de trajet'));
    await tester.pump();
    expect(find.byTooltip('Activer les annonces de trajet'), findsOneWidget);
    here = const RidePoint(3.865, 11.52);
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(tester.widget<LinearProgressIndicator>(progress).value, closeTo(0.5, 0.01));
    here = const RidePoint(3.865, 11.60);
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(progress, findsNothing);
    expect(guidance, findsNothing);
    expect(find.byTooltip('Arrêter le guidage'), findsOneWidget);
    expect(find.byKey(const Key('urgence')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
