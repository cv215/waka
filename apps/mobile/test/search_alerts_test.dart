import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/notifications/data/notification_models.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';

import 'city_ride_test.dart' show RideFixture, fakeRideMap;
import 'driver_document_test.dart' as fixture;
import 'notifications_page_test.dart' show PhoneFixture, phoneToken;

/// Audit of 21 December 2026: with the phone locked, the search stopped and nothing said that a driver was found. The server
/// now goes on alone and tells the client; the screen says so only when it is true for this very phone.
class _Told extends RideFixture implements NotificationGateway {
  _Told(super.session);
  final devices = <String>[];
  bool refusesDevice = false;
  @override
  Future<void> registerPushDevice(LoginSession session, String client, String token) async {
    if (refusesDevice) throw const PhotoProblem(PhotoFailure.unavailable);
    devices.add(token);
  }
  @override
  Future<void> forgetPushDevice(LoginSession session, String client, String token) async {}
  @override
  Future<NotificationPreferences> notificationPreferences(LoginSession session, String client) => throw const PhotoProblem(PhotoFailure.unavailable);
  @override
  Future<NotificationPreferences> changeNotifications(LoginSession session, String client, {bool? push, bool? email}) =>
      throw const PhotoProblem(PhotoFailure.unavailable);
  @override
  Future<void> sendTrialNotification(LoginSession session, String client, String token) async {}
}

const _locked = 'Tu peux verrouiller ton téléphone\u00a0: on te prévient dès qu’un chauffeur accepte.';
const _offer = 'On peut te prévenir dès qu’un chauffeur accepte, même téléphone verrouillé.';
const _stay = 'Garde Ouimoon ouvert\u00a0: dès qu’un chauffeur accepte, tu as 3 minutes pour payer.';

Future<_Told> _searching(WidgetTester tester, PhoneFixture phone, {void Function(_Told)? before}) async {
  tester.view.physicalSize = const Size(360, 640);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (login, server) = (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final server = _Told(session)..searchRunning = true;
    before?.call(server);
    final login = LoginFlow(server, store);
    await login.initialize();
    return (login, server);
  }))!;
  await tester.pumpWidget(MaterialApp(home: CityRidePage(login: login, mapBuilder: fakeRideMap, pollEvery: null,
      readPosition: () async => const RidePoint(3.8667, 11.5167), typingDelay: Duration.zero, phone: phone)));
  await _pass(tester);
  expect(find.text('Recherche d’un chauffeur…'), findsOneWidget);
  return server;
}

/// A bar runs during the search: nothing ever settles.
Future<void> _pass(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 400));
  }
}

void main() {
  testWidgets('un téléphone autorisé peut être verrouillé : la page le dit, et ce téléphone est bien inscrit', (tester) async {
    final server = await _searching(tester, PhoneFixture(allowed: true));
    expect(find.text(_locked), findsOneWidget);
    expect(find.text('Me prévenir'), findsNothing);
    expect(server.devices, [phoneToken]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pas encore autorisé : « Me prévenir » demande au téléphone, puis la page le confirme', (tester) async {
    final server = await _searching(tester, PhoneFixture(answer: phoneToken));
    expect(find.text(_offer), findsOneWidget);
    expect(find.text(_locked), findsNothing, reason: 'nothing promised that would not happen');
    await tester.ensureVisible(find.text('Me prévenir'));
    await tester.tap(find.text('Me prévenir'));
    await _pass(tester);
    expect(find.text(_locked), findsOneWidget);
    expect(server.devices, contains(phoneToken));
  });

  testWidgets('refusé : le chemin pour autoriser s’ouvre, et rien n’est promis', (tester) async {
    await _searching(tester, PhoneFixture());
    await tester.ensureVisible(find.text('Me prévenir'));
    await tester.tap(find.text('Me prévenir'));
    await _pass(tester);
    expect(find.text('Autoriser les notifications'), findsOneWidget);
    await tester.pageBack();
    await _pass(tester);
    expect(find.text(_offer), findsOneWidget);
    expect(find.text(_locked), findsNothing);
  });

  testWidgets('un appareil qui ne reçoit pas de notifications : la page dit de rester ouverte', (tester) async {
    await _searching(tester, PhoneFixture(available: false));
    expect(find.text(_stay), findsOneWidget);
    expect(find.text('Me prévenir'), findsNothing);
  });

  testWidgets('Ouimoon n’a pas pu inscrire le téléphone : rien n’est promis, le bouton reste', (tester) async {
    await _searching(tester, PhoneFixture(allowed: true), before: (s) => s.refusesDevice = true);
    expect(find.text(_locked), findsNothing);
    expect(find.text('Me prévenir'), findsOneWidget);
  });
}
