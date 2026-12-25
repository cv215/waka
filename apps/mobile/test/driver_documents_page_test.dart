import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/waka_page.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_application_page.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/driver_application_models.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';

import 'driver_document_test.dart' as fixture;

/// Every paper asked before the sending, as the founder may choose (K94).
class _AllPapers extends fixture.Gateway implements DriverFileStepsGateway {
  _AllPapers(super.session, super.category, super.usageRight);
  @override
  Future<List<String>> beforeSending(LoginSession s, String client) async => const [...vehicleFieldNames, 'IDENTITY', 'DRIVING_LICENCE',
      'REGISTRATION_CERTIFICATE', 'INSURANCE', 'TECHNICAL_INSPECTION', 'USE_AUTHORIZATION', 'TRANSPORT_LICENCE', 'PUBLIC_TRANSPORT_CARD'];
}

Future<LoginFlow> _show(WidgetTester tester, String category, String? usageRight, {int step = 2}) async =>
    (await _open(tester, category, usageRight, step: step)).$1;

Future<(LoginFlow, fixture.Gateway)> _open(WidgetTester tester, String category, String? usageRight, {int step = 2}) async {
  final (login, gateway, documents) =
      await tester.runAsync(() => fixture.ready(category, usageRight, make: _AllPapers.new)) as (LoginFlow, fixture.Gateway, dynamic);
  documents.dispose();
  await tester.pumpWidget(MaterialApp(home: DriverApplicationPage(
    flow: login,
    pickPhoto: ({required bool camera}) async => fixture.jpeg,
    pickDate: (_) async => null,
    initialStep: step,
  )));
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await tester.pumpAndSettle();
  return (login, gateway);
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text).first);
    await tester.tap(find.text(text).first);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
  }

  testWidgets('L’écran taxi n’affiche que les pièces du taxi ; un dossier incomplet part avec une réponse pour chaque manque',
      (tester) async {
    final (login, gateway) = await _open(tester, 'taxi', 'holder');
    // The identity card and the licence each have their own step, then the papers of the car together.
    expect(find.text('Ta carte d’identité'), findsOneWidget);
    await tap(tester, 'Pas maintenant');
    await tap(tester, 'Je n’en ai pas');
    expect(find.text('Ton permis de conduire'), findsOneWidget);
    await tap(tester, 'Pas maintenant');
    await tap(tester, 'Je l’enverrai plus tard');
    expect(find.text('Papiers de la voiture'), findsOneWidget);
    expect(find.text('Document REGISTRATION_CERTIFICATE'), findsOneWidget);
    expect(find.text('Explication simple pour INSURANCE.'), findsOneWidget);
    for (final none in ['TRANSPORT_LICENCE', 'PUBLIC_TRANSPORT_CARD', 'PAID_TRANSPORT_AUTHORIZATION', 'USE_AUTHORIZATION', 'IDENTITY']) {
      expect(find.text('Document $none'), findsNothing, reason: '$none: to confirm, for another situation, or asked before');
    }
    await tap(tester, 'Pas maintenant');
    await tap(tester, 'Je n’en ai pas');
    // The car, still to describe, comes back before the sending.
    expect(find.text('Étape 1 sur 4'), findsOneWidget);
    await tap(tester, 'Continuer');
    expect(gateway.submissions, isEmpty);
    await tap(tester, 'Continuer sans tout remplir');
    expect(find.text('Tout est prêt'), findsOneWidget);
    expect(find.textContaining('recontactera'), findsNothing, reason: 'said only once the file is sent');
    await tap(tester, 'Envoyer mon dossier');
    final declarations = gateway.submissions.single.declarations;
    expect(declarations, hasLength(10));
    expect(declarations['brand'], 'unable');
    expect(declarations['IDENTITY'], 'absent');
    expect(declarations['DRIVING_LICENCE'], 'unable');
    expect(declarations.keys, containsAll(['REGISTRATION_CERTIFICATE', 'INSURANCE']));
    expect(declarations.keys, isNot(contains('TRANSPORT_LICENCE')));
    expect(find.text('Dossier envoyé'), findsOneWidget);
    expect(find.text('Merci, ton dossier est bien envoyé. L’équipe Ouimoon va l’étudier et te recontactera.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('la dernière page ramène à l’étape où l’élément manquant se complète', (tester) async {
    final login = await _show(tester, 'taxi', 'holder', step: 3);
    expect(find.text('Presque fini'), findsOneWidget);
    await tap(tester, 'Ajouter ce qui manque');
    expect(find.text('Étape 1 sur 4'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('véhicule : chaque valeur impossible a son message sous le champ, rien n’est envoyé', (tester) async {
    final login = await _show(tester, 'taxi', 'holder', step: 0);
    Future<void> type(String label, String value) async {
      final field = find.widgetWithText(TextField, label);
      await tester.scrollUntilVisible(field, 200, scrollable: find.byType(Scrollable).first);
      await tester.enterText(field, value);
    }
    await type('Année', '88');
    await type('Immatriculation', 'V');
    await type('Capacité totale autorisée', '4');
    await tester.ensureVisible(find.byKey(const Key('places-5')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('places-5')));
    final next = find.widgetWithText(FilledButton, 'Continuer');
    await tester.ensureVisible(next);
    await tester.pumpAndSettle();
    final press = tester.widget<FilledButton>(next).onPressed;
    expect(press, isNotNull);
    press!();
    await tester.pumpAndSettle();
    expect(find.textContaining('L’année s’écrit en 4 chiffres'), findsOneWidget);
    expect(find.textContaining('au moins 2 caractères'), findsOneWidget);
    expect(find.textContaining('Au plus 3'), findsOneWidget, reason: 'the total already counts the driver');
    expect(find.text('Étape 1 sur 4'), findsOneWidget, reason: 'not sent, still on the vehicle step');
    await type('Capacité totale autorisée', '6');
    await tester.pumpAndSettle();
    expect(find.textContaining('Au plus'), findsNothing, reason: 'the message goes as soon as the value is right');
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('action lente : barre tout de suite, phrase d’attente après 3 secondes', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: BusyNotice(busy: true))));
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.textContaining('Ça prend un peu de temps'), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    expect(find.textContaining('Ça prend un peu de temps'), findsOneWidget);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: BusyNotice(busy: false))));
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('L’écran voiture personnelle ne montre aucun titre de taxi', (tester) async {
    final login = await _show(tester, 'private', 'authorized_use');
    for (var i = 0; i < 2; i++) {
      await tap(tester, 'Pas maintenant');
      await tap(tester, 'Je l’enverrai plus tard');
    }
    expect(find.text('Document TRANSPORT_LICENCE'), findsNothing);
    expect(find.text('Document PUBLIC_TRANSPORT_CARD'), findsNothing);
    expect(find.text('Document USE_AUTHORIZATION'), findsOneWidget);
    expect(find.text('Document PAID_TRANSPORT_AUTHORIZATION'), findsNothing, reason: 'still to confirm: never asked');
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });
}
