import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/waka_page.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_application_page.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';

import 'driver_document_test.dart' as fixture;

Future<LoginFlow> _show(WidgetTester tester, String category, String? usageRight, {int step = 2}) async =>
    (await _open(tester, category, usageRight, step: step)).$1;

Future<(LoginFlow, fixture.Gateway)> _open(WidgetTester tester, String category, String? usageRight, {int step = 2}) async {
  final (login, gateway, documents) =
      await tester.runAsync(() => fixture.ready(category, usageRight)) as (LoginFlow, fixture.Gateway, dynamic);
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
  testWidgets('L’écran taxi n’affiche que les pièces du taxi ; un dossier incomplet part avec une réponse pour chaque manque',
      (tester) async {
    final (login, gateway) = await _open(tester, 'taxi', 'holder');
    expect(find.text('Document TRANSPORT_LICENCE'), findsOneWidget);
    expect(find.text('Document PUBLIC_TRANSPORT_CARD'), findsOneWidget);
    expect(find.text('Document PAID_TRANSPORT_AUTHORIZATION'), findsNothing);
    expect(find.text('Document USE_AUTHORIZATION'), findsNothing);
    expect(find.text('Explication simple pour INSURANCE.'), findsOneWidget);
    expect(find.text('En cours de confirmation par Ouimoon : facultatif pour l’instant'), findsNWidgets(3));
    expect(find.text('À fournir'), findsNWidgets(4));
    final next = find.widgetWithText(FilledButton, 'Continuer');
    await tester.scrollUntilVisible(next, 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(find.text('Étape 4 sur 4'), findsOneWidget);
    expect(find.textContaining('recontactera'), findsNothing, reason: 'said only once the file is sent');
    // Six vehicle fields are empty and the four established documents are absent; the three to confirm are not asked.
    expect(find.textContaining('Il manque 10 éléments'), findsOneWidget);
    expect(find.text('Document TRANSPORT_LICENCE'), findsNothing);
    expect(find.text('Je ne l’ai pas'), findsNWidgets(10));
    final send = find.widgetWithText(FilledButton, 'Envoyer mon dossier');
    await tester.scrollUntilVisible(send, 300, scrollable: find.byType(Scrollable).first);
    expect(tester.widget<FilledButton>(send).onPressed, isNotNull, reason: 'never a disabled button');
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(gateway.submissions, isEmpty, reason: 'one answer is needed for each missing piece');
    expect(find.text('Choisis une réponse pour les 10 éléments en rouge.'), findsOneWidget);
    for (var i = 0; i < 10; i++) {
      final chip = find.text(i.isEven ? 'Je ne l’ai pas' : 'Je ne peux pas maintenant').at(i);
      await tester.scrollUntilVisible(chip, 200, scrollable: find.byType(Scrollable).first);
      await tester.tap(chip);
      await tester.pumpAndSettle();
    }
    await tester.scrollUntilVisible(send, 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(send);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    final declarations = gateway.submissions.single.declarations;
    expect(declarations, hasLength(10));
    expect(declarations['brand'], 'absent');
    expect(declarations['model'], 'unable');
    expect(declarations.keys, containsAll(['IDENTITY', 'DRIVING_LICENCE', 'REGISTRATION_CERTIFICATE', 'INSURANCE']));
    expect(declarations.keys, isNot(contains('TRANSPORT_LICENCE')));
    expect(find.text('Dossier envoyé'), findsOneWidget);
    expect(find.text('Merci, ton dossier est bien envoyé. L’équipe Ouimoon va l’étudier et te recontactera.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('« Ajouter » ramène à l’étape où l’élément manquant se complète', (tester) async {
    final login = await _show(tester, 'taxi', 'holder', step: 3);
    await tester.tap(find.widgetWithText(TextButton, 'Ajouter').first);
    await tester.pumpAndSettle();
    expect(find.text('Étape 1 sur 4'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('véhicule : des champs vides ne bloquent pas l’étape', (tester) async {
    final login = await _show(tester, 'taxi', 'holder', step: 0);
    expect(find.text('Étape 1 sur 4'), findsOneWidget);
    final next = find.widgetWithText(FilledButton, 'Continuer');
    await tester.scrollUntilVisible(next, 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(next);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.text('À remplir.'), findsNothing);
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
    await type('Capacité totale autorisée (chauffeur compris)', '85');
    await type('Places passagers proposées (5 au maximum)', '8');
    final next = find.widgetWithText(FilledButton, 'Continuer');
    await tester.ensureVisible(next);
    await tester.pumpAndSettle();
    final press = tester.widget<FilledButton>(next).onPressed;
    expect(press, isNotNull);
    press!();
    await tester.pumpAndSettle();
    expect(find.textContaining('L’année s’écrit en 4 chiffres'), findsOneWidget);
    expect(find.textContaining('au moins 2 caractères'), findsOneWidget);
    expect(find.text('Entre 1 et 5 places. En ville, une course prend 4 passagers au plus.'), findsOneWidget);
    expect(find.text('3 champs sont à corriger : regarde les messages en rouge.'), findsOneWidget,
        reason: '85 is a possible capacity (a bus): only year, plate and seats are wrong');
    expect(find.text('Étape 1 sur 4'), findsOneWidget, reason: 'not sent, still on the vehicle step');
    await type('Places passagers proposées (5 au maximum)', '4');
    await tester.pumpAndSettle();
    expect(find.textContaining('Entre 1 et 5 places'), findsNothing, reason: 'the message goes as soon as the value is right');
    expect(find.text('De 1 à 5, et pas plus que la capacité moins le chauffeur. En ville, une course prend 4 passagers au plus.'), findsOneWidget,
        reason: 'the rule is back under the field, in grey');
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
    expect(find.text('Document TRANSPORT_LICENCE'), findsNothing);
    expect(find.text('Document PUBLIC_TRANSPORT_CARD'), findsNothing);
    expect(find.text('Document USE_AUTHORIZATION'), findsOneWidget);
    expect(find.text('Document PAID_TRANSPORT_AUTHORIZATION'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });
}
