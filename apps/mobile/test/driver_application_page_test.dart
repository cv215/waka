import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_application_page.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/driver_application_models.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';

import 'driver_application_test.dart' as fixture;

const _corolla = VehicleData(
  brand: 'Toyota', model: 'Corolla', year: 2018, color: 'Blanche', registration: 'CE 3187 TX',
  authorizedTotalCapacity: 5, offeredPassengerSeats: 4, usageRight: 'holder',
);

/// The draft already read by the previous page (the driver hub reads it before opening this one).
Future<(LoginFlow, fixture.Gateway)> _preloaded(WidgetTester tester, VehicleData vehicle) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (login, gateway) = (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = fixture.Gateway(session)
      ..id = randomLoginId()
      ..category = 'private'
      ..version = 3
      ..vehicle = vehicle;
    final login = LoginFlow(gateway, store);
    await login.initialize();
    await login.refreshApplication();
    return (login, gateway);
  }))!;
  expect(login.application?.vehicle.toJson(), vehicle.toJson(), reason: 'loaded before the page opens');
  await tester.pumpWidget(MaterialApp(home: DriverApplicationPage(flow: login, initialStep: 0)));
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await tester.pumpAndSettle();
  return (login, gateway);
}

String _field(WidgetTester tester, String label) =>
    tester.widget<TextField>(find.widgetWithText(TextField, label)).controller!.text;

Future<void> _continue(WidgetTester tester) async {
  final next = find.widgetWithText(FilledButton, 'Continuer');
  await tester.ensureVisible(next);
  await tester.tap(next);
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('dossier déjà lu : ce qui est enregistré est rempli, l’ancien mot de couleur aussi ; « Continuer » ne renvoie rien',
      (tester) async {
    final (login, gateway) = await _preloaded(tester, _corolla);
    expect(_field(tester, 'Marque'), 'Toyota');
    expect(_field(tester, 'Modèle'), 'Corolla');
    expect(_field(tester, 'Immatriculation'), 'CE 3187 TX');
    // « Blanche », typed before the colours were proposed, stays as it was written.
    expect(_field(tester, 'Quelle couleur\u00a0?'), 'Blanche');
    await _continue(tester);
    expect(gateway.sent, isEmpty, reason: 'nothing changed: nothing to send');
    expect(gateway.vehicle.toJson(), _corolla.toJson());
    expect(find.text('Tout est prêt'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('un champ changé : le reste du véhicule part inchangé, même ce que l’écran ne montre plus', (tester) async {
    final (login, gateway) = await _preloaded(tester, _corolla);
    await tester.enterText(find.widgetWithText(TextField, 'Modèle'), 'Yaris');
    await _continue(tester);
    final sent = gateway.sent.whereType<VehicleApplicationCommand>().single;
    expect(sent.vehicle.toJson(), {..._corolla.toJson(), 'model': 'Yaris'}, reason: 'year, capacity and right are kept');
    expect(sent.expectedVersion, 3);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('tous les champs vidés sur un véhicule déjà déclaré : rien n’est effacé', (tester) async {
    final (login, gateway) = await _preloaded(tester, _corolla);
    for (final label in ['Marque', 'Modèle', 'Quelle couleur\u00a0?', 'Immatriculation']) {
      await tester.enterText(find.widgetWithText(TextField, label), '');
    }
    await _continue(tester);
    expect(find.text('À remplir.'), findsNWidgets(4));
    expect(find.text('Étape 1 sur 1'), findsOneWidget);
    await tester.tap(find.text('Continuer sans tout remplir'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(gateway.sent, isEmpty, reason: 'an empty vehicle would erase the one declared');
    expect(gateway.vehicle.toJson(), _corolla.toJson(), reason: 'the stored vehicle is kept');
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  test('le flux refuse lui-même un véhicule vide sur un véhicule déclaré, sans l’envoyer', () async {
    final (flow, gateway, _) = await fixture.confirmed();
    gateway..id = randomLoginId()..category = 'taxi'..version = 2..vehicle = _corolla;
    await flow.refreshApplication();
    await flow.saveVehicle(VehicleData.empty);
    expect(flow.applicationFailure, ApplicationFailure.vehicleEmpty);
    expect(gateway.sent, isEmpty);
    await flow.saveVehicle(const VehicleData(brand: 'Toyota', registration: 'CE 3187 TX'));
    expect(gateway.sent.single, isA<VehicleApplicationCommand>(), reason: 'fields left out are a choice, not an erase');
    flow.dispose();
  });

  test('le flux refuse une immatriculation déclarée puis effacée, sans l’envoyer ; corrigée, elle part', () async {
    final (flow, gateway, _) = await fixture.confirmed();
    gateway..id = randomLoginId()..category = 'taxi'..version = 2..vehicle = _corolla;
    await flow.refreshApplication();
    const cleared = VehicleData(brand: 'Toyota', model: 'Corolla', year: 2018, color: 'Blanche',
        authorizedTotalCapacity: 5, offeredPassengerSeats: 4, usageRight: 'holder');
    await flow.saveVehicle(cleared);
    expect(flow.applicationFailure, ApplicationFailure.registrationCleared);
    expect(gateway.sent, isEmpty);
    await flow.saveVehicle(VehicleData.empty);
    expect(flow.applicationFailure, ApplicationFailure.vehicleEmpty, reason: 'an empty form keeps its own message');
    await flow.saveVehicle(const VehicleData(brand: 'Toyota', model: 'Corolla', year: 2018, color: 'Blanche',
        registration: 'CE 3188 TX', authorizedTotalCapacity: 5, offeredPassengerSeats: 4, usageRight: 'holder'));
    expect(flow.applicationFailure, isNull);
    expect((gateway.sent.single as VehicleApplicationCommand).vehicle.registration, 'CE 3188 TX', reason: 'corrected, not erased');
    flow.dispose();
  });

  test('rien de déclaré : une immatriculation laissée vide part sans refus', () async {
    final (flow, gateway, _) = await fixture.confirmed();
    gateway..id = randomLoginId()..category = 'taxi'..version = 2..vehicle = const VehicleData(brand: 'Toyota');
    await flow.refreshApplication();
    await flow.saveVehicle(const VehicleData(brand: 'Toyota', model: 'Corolla'));
    expect(flow.applicationFailure, isNull);
    expect(gateway.sent.single, isA<VehicleApplicationCommand>());
    flow.dispose();
  });

  test('refus du serveur REGISTRATION_CLEARED : la demande est oubliée et le dossier relu', () async {
    final (flow, gateway, store) = await fixture.confirmed();
    gateway..id = randomLoginId()..category = 'taxi'..version = 2..vehicle = _corolla;
    await flow.refreshApplication();
    gateway.answers.add(const ApplicationProblem(ApplicationFailure.registrationCleared));
    await flow.saveVehicle(_corolla);
    expect(flow.applicationFailure, ApplicationFailure.registrationCleared);
    expect(store.command, isNull, reason: 'the server will never apply it');
    expect(flow.application, isNotNull);
    expect(flow.canEditVehicle, isTrue);
    flow.dispose();
  });
}
