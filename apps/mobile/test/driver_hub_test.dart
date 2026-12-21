import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_application_page.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_hub_page.dart';
import 'package:waka_mobile/features/home/presentation/home_shell.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/driver_access_models.dart';
import 'package:waka_mobile/features/identity/data/driver_application_models.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';

import 'driver_document_test.dart' as fixture;
import 'driver_ride_test.dart' show DriverFixture;
import 'voyages_page_test.dart' show settle;

/// One driver file at a time (R16): none, or one with its category and state; the access follows the serving profile.
class HubFixture extends fixture.Gateway implements DriverAccessGateway {
  HubFixture(LoginSession session) : super(session, 'taxi', 'holder');
  String? fileCategory, fileState;
  String access = 'none';
  String? accessCategory;
  /// The withdrawal the server tells this account (founder, 13 December 2026).
  Map<String, Object?>? withdrawal;
  final created = <String>[];
  final switched = <String>[];
  /// The car as the server holds it, and each version a driver sent of it.
  VehicleData car = const VehicleData(usageRight: 'holder', registration: 'AB 12');
  final saved = <VehicleData>[];

  @override
  Future<DriverApplicationSnapshot?> currentApplication(LoginSession s, String client) async => fileCategory == null
      ? null
      : DriverApplicationSnapshot.parse({
          'applicationId': applicationId, 'accountId': s.accountId, 'requestedCategory': fileCategory, 'state': fileState,
          'version': 2 + saved.length, 'vehicleFields': car.toJson(),
          'missingVehicleFields': car.missing,
          'createdAt': fixture.now(), 'updatedAt': fixture.now(), 'serverTime': fixture.now(), 'idempotentReplay': false,
        }, s);

  @override
  Future<DriverApplicationSnapshot> sendApplication(LoginSession s, String client, ApplicationCommand c) async {
    if (c is CategoryApplicationCommand) {
      switched.add(c.requestedCategory);
      fileCategory = c.requestedCategory;
      return DriverApplicationSnapshot.parse({
        'applicationId': applicationId, 'accountId': s.accountId, 'requestedCategory': fileCategory, 'state': 'draft',
        'version': c.expectedVersion + 1, 'vehicleFields': VehicleData(usageRight: 'holder', registration: 'AB 12').toJson(),
        'missingVehicleFields': VehicleData(usageRight: 'holder', registration: 'AB 12').missing,
        'createdAt': fixture.now(), 'updatedAt': fixture.now(), 'serverTime': fixture.now(), 'idempotentReplay': false,
      }, s, command: c);
    }
    if (c is VehicleApplicationCommand) {
      saved.add(c.vehicle);
      car = c.vehicle;
      return (await currentApplication(s, client))!;
    }
    final category = (c as CreateApplicationCommand).requestedCategory;
    created.add(category);
    // The new file opens; an approved profile keeps serving (the access does not change).
    fileCategory = category;
    fileState = 'draft';
    return (await currentApplication(s, client))!;
  }

  @override
  Future<DriverAccessView> driverAccess(LoginSession s, String client) async => DriverAccessView.parse({
    'access': access, 'basis': access == 'active' ? 'taxi_no_subscription' : null,
    'applicationId': accessCategory == null ? null : randomLoginId(), 'category': accessCategory,
    'admissionState': accessCategory == null ? null : 'approved', 'reasons': <String>[], 'documentsToRenew': <String>[],
    'trial': null, 'serverTime': fixture.now(), 'withdrawal': withdrawal,
  });
}

Future<(LoginFlow, HubFixture, List<String>)> _open(WidgetTester tester, void Function(HubFixture) setUp) async {
  tester.view.physicalSize = const Size(900, 2000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final opened = <String>[];
  final (login, gateway) = (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = HubFixture(session);
    setUp(gateway);
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
  await tester.pumpWidget(MaterialApp(home: DriverHubPage(login: login,
      openApplication: (_) => opened.add(login.application?.requestedCategory ?? '-'))));
  await settle(tester);
  return (login, gateway, opened);
}

void main() {
  testWidgets('sans dossier : deux cartes, Taxi ou Particulier ; un choix ouvre la candidature guidée', (tester) async {
    final (_, server, opened) = await _open(tester, (_) {});
    expect(find.text('Taxi'), findsOneWidget);
    expect(find.text('Particulier'), findsOneWidget);
    expect(find.text('Sans abonnement'), findsOneWidget);
    expect(find.text('Essai gratuit, puis abonnement de 30 jours'), findsOneWidget);
    await tester.tap(find.text('Taxi'));
    await settle(tester);
    expect(server.created, ['taxi']);
    expect(opened, ['taxi']);
  });

  testWidgets('autorisation retirée : le motif en mots au lieu de « aucun dossier », et un nouveau dossier du même type', (tester) async {
    final (_, server, opened) = await _open(tester, (s) => s.withdrawal = {'reasonCode': 'PLAINTES_REPETEES', 'category': 'private',
        'withdrawnAt': '2026-12-13T09:30:00Z'});
    expect(find.text('Autorisation retirée'), findsOneWidget);
    expect(find.text('Motif : Plaintes répétées de clients'), findsOneWidget);
    expect(find.text('Ou choisis un autre type de chauffeur pour ton nouveau dossier.'), findsOneWidget);
    expect(find.text('Taxi'), findsOneWidget, reason: 'the other type stays possible');
    await tester.tap(find.text('Déposer un nouveau dossier'));
    await settle(tester);
    expect(server.created, ['private']);
    expect(opened, ['private']);
    expect(find.text('Autorisation retirée'), findsNothing, reason: 'the new file now leads the page');
  });

  testWidgets('dossier taxi à compléter : la carte Particulier reste visible et change le type du même dossier', (tester) async {
    final (login, server, _) = await _open(tester, (s) {
      s.fileCategory = 'taxi';
      s.fileState = 'draft';
    });
    expect(find.text('Tu t’es trompé de type ?'), findsOneWidget);
    expect(find.text('Particulier'), findsOneWidget);
    await tester.tap(find.text('Particulier'));
    await settle(tester);
    expect(find.text('Plutôt chauffeur particulier ?'), findsOneWidget);
    await tester.tap(find.text('Devenir particulier'));
    await settle(tester);
    expect(server.switched, ['private']);
    expect(server.created, isEmpty, reason: 'le même dossier, pas un nouveau');
    expect(login.application!.requestedCategory, 'private');
    expect(find.text('Taxi'), findsOneWidget, reason: 'on peut encore revenir à taxi');
  });

  testWidgets('dossier en cours d’examen : plus de changement de type', (tester) async {
    await _open(tester, (s) {
      s.fileCategory = 'taxi';
      s.fileState = 'submitted';
    });
    expect(find.text('Tu t’es trompé de type ?'), findsNothing);
    expect(find.text('Particulier'), findsNothing);
  });

  testWidgets('chauffeur approuvé : changer de situation garde le profil actif pendant l’examen', (tester) async {
    final (_, server, opened) = await _open(tester, (s) {
      s.fileCategory = 'taxi';
      s.fileState = 'approved';
      s.access = 'active';
      s.accessCategory = 'taxi';
    });
    expect(find.text('Chauffeur taxi'), findsOneWidget);
    expect(find.text('Approuvé'), findsOneWidget);
    expect(find.text('Taxi'), findsNothing, reason: 'one profile at a time: no second card');
    await tester.tap(find.text('Changer de situation : devenir particulier'));
    await settle(tester);
    expect(find.textContaining('Ton profil actuel reste actif'), findsOneWidget);
    expect(find.textContaining('remboursés'), findsNothing, reason: 'only taxi drivers coming from private lose paid days');
    await tester.tap(find.text('Changer'));
    await settle(tester);
    expect(server.created, ['private']);
    expect(opened, ['private']);
    expect(find.text('Actif pendant le changement'), findsOneWidget);
    expect(find.text('Changement de situation'), findsOneWidget);
    expect(find.text('Chauffeur particulier'), findsOneWidget);
    expect(find.text('À compléter'), findsOneWidget);
  });

  testWidgets('approuvé sans les informations de la voiture : il complète ce qui manque, sans toucher au reste', (tester) async {
    final (login, server, opened) = await _open(tester, (s) {
      s.fileCategory = 'private';
      s.fileState = 'approved';
      s.access = 'active';
      s.accessCategory = 'private';
    });
    expect(find.textContaining('Sans ton nombre de places, aucune demande'), findsOneWidget);
    await tester.tap(find.byKey(const Key('complete-car')));
    await settle(tester);
    expect(opened, ['private']);
    tester.view.physicalSize = const Size(360, 3000);
    await tester.pumpWidget(MaterialApp(home: DriverApplicationPage(flow: login)));
    await settle(tester);
    TextField field(String label) => tester.widget<TextField>(find.widgetWithText(TextField, label));
    expect(field('Immatriculation').readOnly, isTrue, reason: 'déclarée avant la validation : elle ne change plus');
    expect(field('Marque').readOnly, isFalse);
    await tester.enterText(find.widgetWithText(TextField, 'Capacité totale autorisée (chauffeur compris)'), '5');
    await tester.enterText(find.widgetWithText(TextField, 'Places passagers proposées (5 au maximum)'), '4');
    await tester.tap(find.byKey(const Key('complete-vehicle')));
    await settle(tester);
    expect(server.saved.single.offeredPassengerSeats, 4);
    expect(server.saved.single.registration, 'AB 12');
    expect(field('Places passagers proposées (5 au maximum)').readOnly, isTrue);
    expect(find.textContaining('Sans ton nombre de places'), findsNothing);
    expect(find.text('Complète ta voiture'), findsOneWidget, reason: 'la marque manque encore');
    expect(tester.takeException(), isNull);
  });

  testWidgets('approuvé avec une voiture complète : rien à compléter', (tester) async {
    await _open(tester, (s) {
      s.fileCategory = 'taxi';
      s.fileState = 'approved';
      s.access = 'active';
      s.accessCategory = 'taxi';
      s.car = const VehicleData(brand: 'Toyota', model: 'Corolla', year: 2015, color: 'Blanc', registration: 'CE 123 AB',
          authorizedTotalCapacity: 5, offeredPassengerSeats: 4, usageRight: 'holder');
    });
    expect(find.byKey(const Key('complete-car')), findsNothing);
  });

  testWidgets('de particulier à taxi : le message dit que les jours payés ne sont pas remboursés', (tester) async {
    await _open(tester, (s) {
      s.fileCategory = 'private';
      s.fileState = 'approved';
      s.access = 'active';
      s.accessCategory = 'private';
    });
    await tester.tap(find.text('Changer de situation : devenir taxi'));
    await settle(tester);
    expect(find.textContaining('les jours déjà payés ne sont pas remboursés'), findsOneWidget);
  });

  testWidgets('l’onglet Course bascule entre Client et Chauffeur pour un chauffeur actif', (tester) async {
    tester.view.physicalSize = const Size(900, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final login = (await tester.runAsync(() async {
      final session = fixture.grant();
      final store = fixture.MemoryStore();
      await store.write(LoginSnapshot(randomLoginId(), session: session));
      final login = LoginFlow(DriverFixture(session), store);
      await login.initialize();
      return login;
    }))!;
    await tester.pumpWidget(MaterialApp(home: HomeShell(login: login, course: const Text('carte client'),
        voyages: const Text('voyages'), driver: const Text('écran chauffeur'))));
    await settle(tester);
    expect(find.text('carte client'), findsOneWidget);
    await tester.tap(find.text('Chauffeur'));
    await settle(tester);
    expect(find.text('écran chauffeur'), findsOneWidget);
    await tester.tap(find.text('Client'));
    await settle(tester);
    expect(find.text('carte client'), findsOneWidget);
  });
}
