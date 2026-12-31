import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/waka_logo.dart';
import 'package:waka_mobile/features/calls/application/voice_calls.dart';
import 'package:waka_mobile/features/calls/presentation/call_card.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/identity/data/login_gateways.dart';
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

  // While he drives and talks, the driver keeps his next stop in view, and his client is one touch away.
  for (final size in const [Size(320, 568), Size(360, 640), Size(390, 844), Size(844, 390)]) {
    testWidgets('sur $size, appeler son client depuis la conduite, sans que la carte d’appel couvre le guidage', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late _Calling server;
      final login = (await tester.runAsync(() async {
        final session = fixture.grant(), store = fixture.MemoryStore();
        await store.write(LoginSnapshot(randomLoginId(), session: session));
        server = _Calling(session)..accepted.add(rideId)..rideState = 'confirmed';
        final login = LoginFlow(server, store);
        await login.initialize();
        return login;
      }))!;
      await tester.pumpWidget(MaterialApp(home: CallHost(login: login, playRingtone: (_) {}, child: DriverRidePage(
        login: login, title: '', readPosition: () async => start, pollEvery: null, presenceEvery: null, followEvery: null,
        mapBuilder: (context, from, to, onTap, {driver, paths, clients, follow = false, heading, carColour, prospects, onCentre}) => const SizedBox.expand(),
      ))));
      await settle(tester);
      await tester.pump(const Duration(seconds: 6));
      await settle(tester);
      final bar = find.byKey(const Key('barre-conduite')), call = find.descendant(of: bar, matching: find.byIcon(Icons.call));
      expect(call.hitTestable(), findsOneWidget, reason: 'without opening the panel');
      expect(tester.getSize(find.ancestor(of: call, matching: find.byType(OutlinedButton))).height, greaterThanOrEqualTo(48));
      expect(find.descendant(of: bar, matching: find.text('Je suis arrivé au départ')), findsOneWidget);
      server.rings = true;
      await tester.runAsync(VoiceCalls.of(login).read);
      await tester.pump();
      await tester.pump();
      final card = tester.getRect(find.byKey(const Key('carte-appel')));
      expect(card.overlaps(tester.getRect(find.byType(DrivingGuidance))), isFalse, reason: '$card');
      expect(card.overlaps(tester.getRect(find.byKey(const Key('urgence')))), isFalse, reason: '$card');
      expect(find.byKey(const Key('repondre-appel')).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }
}

/// His client can be called, and may be calling.
class _Calling extends DrivingFixture implements CallGateway {
  _Calling(super.session);
  bool rings = false;
  @override
  Future<CallNowView> callNow(LoginSession s, String c) async => CallNowView.parse({'ready': true, 'call': !rings ? null : {
    'callId': '21111111-2222-4333-8444-555555555555', 'reservationId': rideId, 'mine': false, 'otherRole': 'client', 'otherFirstName': 'Awa', 'state': 'ringing',
    'reason': null, 'until': DateTime.now().toUtc().add(const Duration(seconds: 45)).toIso8601String(), 'description': null, 'relay': null}});
  @override
  Future<VoiceCallView> endCall(LoginSession s, String c, String callId) async => throw const PhotoProblem(PhotoFailure.notFound);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
