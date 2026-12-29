import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/features/drivers/presentation/application_refused.dart';
import 'package:waka_mobile/features/drivers/presentation/decision_reasons.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_application_page.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_hub_page.dart';
import 'package:waka_mobile/features/home/presentation/home_shell.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/driver_access_models.dart';
import 'package:waka_mobile/features/identity/data/driver_application_models.dart';
import 'package:waka_mobile/features/identity/data/driver_document_models.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';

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

/// The server of K82: it also tells the decision on a refused file.
class RefusalFixture extends HubFixture implements DriverRefusalGateway {
  RefusalFixture(super.session);
  Map<String, Object?>? refusal;
  PhotoFailure? failure;

  @override
  Future<DriverRefusal?> driverRefusal(LoginSession s, String client) async {
    if (failure != null) throw PhotoProblem(failure!);
    // As the server does: another file opened since leads the page.
    return DriverRefusal.parse({'refusal': fileCategory != null && fileState != 'approved' ? null : refusal});
  }
}

Map<String, Object?> _refused(String reason, {String category = 'private', String? details}) => {
  'applicationId': randomLoginId(), 'requestedCategory': category, 'reasonCode': reason, 'details': details,
  'decidedAt': '2026-12-21T09:30:00Z',
};

Future<(LoginFlow, HubFixture, List<String>)> _open(WidgetTester tester, void Function(HubFixture) setUp,
    {HubFixture Function(LoginSession) make = HubFixture.new}) async {
  tester.view.physicalSize = const Size(900, 2000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final opened = <String>[];
  final (login, gateway) = (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = make(session);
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
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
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
    expect(find.text('Motif\u00a0: Plaintes répétées de clients'), findsOneWidget);
    expect(find.text('Ou choisis un autre type de chauffeur pour ton nouveau dossier.'), findsOneWidget);
    expect(find.text('Taxi'), findsOneWidget, reason: 'the other type stays possible');
    await tester.tap(find.text('Déposer un nouveau dossier'));
    await settle(tester);
    expect(server.created, ['private']);
    expect(opened, ['private']);
    expect(find.text('Autorisation retirée'), findsNothing, reason: 'the new file now leads the page');
  });

  void refusedWith(HubFixture s, Map<String, Object?> refusal) => (s as RefusalFixture).refusal = refusal;

  testWidgets('dossier refusé : la décision, le motif en mots et quoi faire, avant tout nouveau choix', (tester) async {
    final (_, server, opened) = await _open(tester, make: RefusalFixture.new, (s) =>
        refusedWith(s, _refused('VEHICLE_NOT_ELIGIBLE', details: 'Le véhicule a plus de quinze ans.')));
    expect(find.text('Dossier refusé'), findsOneWidget);
    expect(find.text('Motif\u00a0: Véhicule non éligible'), findsOneWidget);
    expect(find.text('Le véhicule a plus de quinze ans.'), findsOneWidget);
    expect(find.text('Tu peux déposer un nouveau dossier avec un autre véhicule.'), findsOneWidget);
    expect(find.text('assistance@ouimoon.com'), findsOneWidget);
    expect(find.text('Choisis ton type de chauffeur. Un seul profil à la fois.'), findsNothing, reason: 'the reported fault');
    expect(find.text('Ou choisis un autre type de chauffeur pour ton nouveau dossier.'), findsOneWidget);
    await tester.tap(find.text('Déposer un nouveau dossier'));
    await settle(tester);
    expect(server.created, ['private']);
    expect(opened, ['private']);
    expect(find.text('Dossier refusé'), findsNothing, reason: 'the new file now leads the page');
  });

  testWidgets('motif saisi à la main par l’agent : « Autre motif », jamais le code', (tester) async {
    await _open(tester, make: RefusalFixture.new, (s) => refusedWith(s, _refused('TROP_DE_KILOMETRES')));
    expect(find.text('Motif\u00a0: Autre motif'), findsOneWidget);
    expect(find.textContaining('KILOMETRES'), findsNothing);
    expect(find.text('Corrige ce qui est indiqué, puis dépose un nouveau dossier\u00a0: un agent l’examinera.'), findsOneWidget);
  });

  testWidgets('changement de situation refusé : le chauffeur approuvé le lit et garde son profil', (tester) async {
    await _open(tester, make: RefusalFixture.new, (s) {
      s.fileCategory = 'taxi';
      s.fileState = 'approved';
      s.access = 'active';
      s.accessCategory = 'taxi';
      refusedWith(s, _refused('DRIVER_NOT_ELIGIBLE'));
    });
    expect(find.text('Changement refusé'), findsOneWidget);
    expect(find.text('Ton profil actuel ne change pas.'), findsOneWidget);
    expect(find.text('Dossier refusé'), findsNothing);
    expect(find.text('Déposer un nouveau dossier'), findsNothing, reason: '« Changer de situation » below asks for it');
    expect(find.text('Chauffeur taxi'), findsOneWidget);
  });

  testWidgets('une autorisation retirée après un refus : seule la décision la plus récente se lit', (tester) async {
    await _open(tester, make: RefusalFixture.new, (s) {
      s.withdrawal = {'reasonCode': 'PLAINTES_REPETEES', 'category': 'taxi', 'withdrawnAt': '2026-12-22T09:30:00Z'};
      refusedWith(s, _refused('VEHICLE_NOT_ELIGIBLE'));
    });
    expect(find.text('Autorisation retirée'), findsOneWidget);
    expect(find.text('Dossier refusé'), findsNothing);
  });

  testWidgets('décision illisible faute de réseau : la page le dit et propose de réessayer ; ancien serveur : rien ne change', (tester) async {
    final (_, server, _) = await _open(tester, make: RefusalFixture.new, (s) => (s as RefusalFixture).failure = PhotoFailure.unavailable);
    expect(find.textContaining('sa décision n’a pas pu être lue'), findsOneWidget);
    (server as RefusalFixture)
      ..failure = null
      ..refusal = _refused('DOCUMENT_FALSIFIED');
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(find.textContaining('sa décision n’a pas pu être lue'), findsNothing);
    expect(find.text('Motif\u00a0: Pièce non conforme'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await _open(tester, make: RefusalFixture.new, (s) => (s as RefusalFixture).failure = PhotoFailure.notFound);
    expect(find.textContaining('sa décision n’a pas pu être lue'), findsNothing);
    expect(find.text('Choisis ton type de chauffeur. Un seul profil à la fois.'), findsOneWidget);
  });

  testWidgets('correction demandée : l’état, le bouton, puis le motif en tête du dossier, avec la réponse réelle du serveur', (tester) async {
    final (login, server, opened) = await _open(tester, (s) {
      s.fileCategory = 'taxi';
      s.fileState = 'correction_requested';
    });
    server.decisionsJson.add({
      'decisionId': randomLoginId(), 'applicationId': server.applicationId, 'examinedVersion': 2, 'action': 'request_correction',
      'reasonCode': 'MISSING_ITEMS', 'details': null, 'photoReviews': <Object?>[], 'documentReviews': <Object?>[],
      'waivers': <Object?>[], 'decidedAt': fixture.now(), 'idempotentReplay': false,
    });
    expect(find.text('Correction demandée'), findsOneWidget);
    expect(find.textContaining('Ouvre-le pour voir quoi reprendre, puis renvoie-le.'), findsOneWidget);
    await tester.tap(find.text('Corriger mon dossier'));
    await settle(tester);
    expect(opened, ['taxi']);
    await tester.pumpWidget(MaterialApp(home: DriverApplicationPage(flow: login)));
    await settle(tester);
    expect(find.text('Un agent demande une correction\u00a0: Éléments manquants'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('petits et grands téléphones, en français et en anglais : le refus ne déborde jamais', (tester) async {
    addTearDown(() => appLanguage.value = AppLanguage.fr);
    for (final language in AppLanguage.values) {
      appLanguage.value = language;
      for (final size in const [Size(280, 653), Size(360, 640), Size(844, 390)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(20),
            child: ApplicationRefused(DriverRefusal.parse({'refusal': _refused('DOCUMENT_FALSIFIED', details: 'Nous ne pouvons pas accepter ton dossier.')})!,
                onNewFile: () {})))));
        expect(tester.takeException(), isNull, reason: '$language $size');
      }
      if (language == AppLanguage.en) expect(find.text('Reason: ${decisionReasonLabel('DOCUMENT_FALSIFIED')}'), findsOneWidget);
    }
  });

  test('lecture stricte du refus : rien d’autre que la décision', () {
    expect(DriverRefusal.parse({'refusal': null}), isNull);
    for (final bad in <Object?>[null, [], {}, {'refusal': 'non'}, {'refusal': {..._refused('AUTRE'), 'agentAccountId': randomLoginId()}},
        {'refusal': _refused('autre')}, {'refusal': _refused('AUTRE', category: 'moto')}, {'refusal': {..._refused('AUTRE'), 'decidedAt': 'hier'}}]) {
      expect(() => DriverRefusal.parse(bad), throwsA(isA<PhotoProblem>()), reason: '$bad');
    }
  });

  testWidgets('dossier taxi à compléter : la carte Particulier reste visible et change le type du même dossier', (tester) async {
    final (login, server, _) = await _open(tester, (s) {
      s.fileCategory = 'taxi';
      s.fileState = 'draft';
    });
    expect(find.text('Tu t’es trompé de type\u00a0?'), findsOneWidget);
    expect(find.text('Particulier'), findsOneWidget);
    await tester.tap(find.text('Particulier'));
    await settle(tester);
    expect(find.text('Plutôt chauffeur particulier\u00a0?'), findsOneWidget);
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
    expect(find.text('Tu t’es trompé de type\u00a0?'), findsNothing);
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
    await tester.tap(find.text('Changer de situation\u00a0: devenir particulier'));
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
    expect(find.widgetWithText(TextField, 'Immatriculation'), findsNothing, reason: 'déclarée avant la validation : elle ne change plus');
    expect(find.widgetWithText(TextField, 'Marque'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Capacité totale autorisée'), '5');
    await tester.tap(find.byKey(const Key('places-4')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('complete-vehicle')));
    await settle(tester);
    expect(server.saved.single.offeredPassengerSeats, 4);
    expect(server.saved.single.registration, 'AB 12');
    expect(find.byKey(const Key('places-4')), findsNothing, reason: 'enregistré : plus demandé');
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
    await tester.tap(find.text('Changer de situation\u00a0: devenir taxi'));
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
