import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/data/payment_models.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_guide_page.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';

import 'driver_document_test.dart' as fixture;
import 'driver_hub_test.dart' show HubFixture;
import 'voyages_page_test.dart' show settle;

String _all(String category) => [
  for (final c in driverGuideFor(category)) ...[c.title, for (final s in c.steps) ...[s.title, ...s.lines]],
].join('\n');

int _steps(String category) => driverGuideFor(category).fold(0, (n, c) => n + c.steps.length);

Future<(LoginFlow, HubFixture)> _signedIn(WidgetTester tester, void Function(HubFixture) setUp) async =>
    (await tester.runAsync(() async {
      final session = fixture.grant();
      final store = fixture.MemoryStore();
      await store.write(LoginSnapshot(randomLoginId(), session: session));
      final gateway = HubFixture(session);
      setUp(gateway);
      final login = LoginFlow(gateway, store);
      await login.initialize();
      return (login, gateway);
    }))!;

void main() {
  test('deux guides, taxi et particulier, chacun avec ses étapes, de l’inscription à la course', () {
    for (final category in ['taxi', 'private']) {
      final guide = driverGuideFor(category);
      expect(guide.map((c) => c.title).take(4), ['Ton inscription', 'Prise en main', 'Ta course, étape par étape', 'Voyages entre villes']);
      expect(guide.first.steps.map((s) => s.id), [GuideStepId.account, GuideStepId.file, GuideStepId.vehicle, GuideStepId.photos,
        GuideStepId.documents, GuideStepId.video, GuideStepId.send]);
      final text = _all(category);
      // No step asks to choose between taxi and private: each guide opens its own file (founder, 9 December 2026).
      expect(text, isNot(contains('Choisis Taxi ou Particulier')));
      for (final c in guide) {
        for (final s in c.steps) {
          expect(s.lines, isNotEmpty, reason: s.title);
          expect(s.lines.length, lessThanOrEqualTo(4), reason: 'short steps: ${s.title}');
        }
      }
      // Figures of the rules in force (R01, R03, R04, R06, R11, R13 to R15) and of the screens.
      for (final fact in [
        '5 au maximum', 'En ville, le partagé prend 3 passagers au plus. Un VIP prend un groupe de 4 au plus\u00a0: 3 derrière, 1 devant', 'Tu as 30 secondes', '3 minutes pour payer', '5 minutes d’attente', 'de 1 à 10 000\u00a0F',
        'Ouimoon garde 10 % du prix', '15 % sont retenus (30 % à moins de 3 h)', 'jusqu’à 200 000\u00a0F par retrait, frais compris',
        '3,7 % + 100\u00a0F, par MTN comme par Orange', 'retirer 10 000\u00a0F coûte ${10000 - withdrawalReceived('earnings', 'cm.mtn', 10000)}\u00a0F',
        'une place à 580\u00a0F, ta part est de 493\u00a0F', 'un VIP à 900\u00a0F, elle est de 765\u00a0F',
        'ton compte s’ouvre tout de suite, sans code', 'Quatre onglets\u00a0: Conduire', 'Autorise ta position', '«\u00a0Passer en ligne\u00a0»',
        'Activer la localisation', 'Signaler un problème', 'Client absent',
      ]) {
        expect(text, contains(fact), reason: '$category: $fact');
      }
      expect(text, isNot(contains('—')), reason: 'no em dash in Ouimoon texts');
      expect(RegExp(r'\btest\b', caseSensitive: false).hasMatch(text), isFalse);
    }
    final taxi = _all('taxi'), private = _all('private');
    expect(taxi, contains('Ouvre ton dossier taxi'));
    expect(taxi, contains('aucun abonnement'));
    for (final taxiOnly in ['visite technique', 'licence de transport', 'carte bleue']) {
      expect(taxi, contains(taxiOnly));
      expect(private, isNot(contains(taxiOnly)));
    }
    expect(taxi, isNot(contains('Ton accès de particulier')));
    expect(private, contains('Ouvre ton dossier particulier'));
    // Before the server has answered, no price is written (the subscription's own words: subscription_words_test).
    expect(private, contains('Particulier\u00a0: essai gratuit, puis abonnement de 30 jours.'));
    expect(private, contains('lance ton essai gratuit'));
    expect(private, isNot(contains('3 000')));
    expect(private, contains('Ton accès de particulier'));
  });

  testWidgets('lisible sur le plus petit téléphone, texte agrandi : chaque étape des deux guides s’ouvre sans débordement',
      (tester) async {
    tester.view.physicalSize = const Size(280, 653);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    for (final category in ['taxi', 'private']) {
      await tester.pumpWidget(MaterialApp(home: MediaQuery(
        data: const MediaQueryData(size: Size(280, 653), textScaler: TextScaler.linear(1.3)),
        child: DriverGuidePage(key: ValueKey(category), category: category),
      )));
      await tester.pumpAndSettle();
      expect(find.text('Guide du chauffeur'), findsOneWidget);
      var count = 0;
      for (final chapter in driverGuideFor(category)) {
        for (final step in chapter.steps) {
          count++;
          final title = find.text(step.title);
          await tester.scrollUntilVisible(title, 200, scrollable: find.byType(Scrollable).first);
          await tester.ensureVisible(title);
          await tester.pumpAndSettle();
          await tester.tap(title);
          await tester.pumpAndSettle();
          await tester.scrollUntilVisible(find.text(step.lines.last), 200, scrollable: find.byType(Scrollable).first);
          expect(find.text(step.lines.last), findsOneWidget, reason: step.title);
          expect(find.text('$count'), findsOneWidget, reason: 'steps are numbered in order');
        }
      }
      expect(count, _steps(category));
    }
    expect(_steps('taxi'), 18);
    expect(_steps('private'), 19);
    expect(tester.takeException(), isNull);
  });

  group('connecté : étapes validées, barre de progression et actions directes', () {
    Future<void> pump(WidgetTester tester, LoginFlow login, {bool? position, List<int>? opened, List<bool>? asked}) async {
      tester.view.physicalSize = const Size(390, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      var allowed = position;
      await tester.pumpWidget(MaterialApp(home: DriverGuidePage(
        key: UniqueKey(),
        login: login,
        position: ({bool ask = false}) async {
          if (ask) {
            asked?.add(true);
            allowed = true;
          }
          return allowed;
        },
        openApplication: (_, step) => opened?.add(step),
      )));
      await settle(tester);
    }

    testWidgets('sans dossier : le compte est validé, la prochaine étape ouvre le dossier du guide choisi', (tester) async {
      final (login, server) = await _signedIn(tester, (_) {});
      await pump(tester, login, position: false);
      expect(find.text('Ta progression'), findsOneWidget);
      expect(find.text('1 étape faite sur 8'), findsOneWidget);
      expect(find.text('Prochaine étape\u00a0: Ouvre ton dossier taxi'), findsOneWidget);
      expect(find.byIcon(Icons.check), findsOneWidget, reason: 'the account is ticked');
      // The button of the next step does it here: the taxi file opens, the guided file follows.
      await tester.tap(find.text('Ouvrir mon dossier taxi').first);
      await settle(tester);
      expect(server.created, ['taxi']);
      // The private guide opens a private file.
      final (login2, server2) = await _signedIn(tester, (_) {});
      await pump(tester, login2, position: false);
      await tester.tap(find.text('Particulier'));
      await settle(tester);
      expect(find.text('Prochaine étape\u00a0: Ouvre ton dossier particulier'), findsOneWidget);
      await tester.tap(find.text('Ouvrir mon dossier particulier').first);
      await settle(tester);
      expect(server2.created, ['private']);
    });

    testWidgets('dossier commencé : compte et dossier validés, le véhicule est à faire et son bouton ouvre la bonne étape',
        (tester) async {
      final (login, _) = await _signedIn(tester, (s) { s.fileCategory = 'taxi'; s.fileState = 'draft'; });
      final opened = <int>[];
      await pump(tester, login, position: false, opened: opened);
      expect(find.text('2 étapes faites sur 8'), findsOneWidget);
      expect(find.text('Prochaine étape\u00a0: Décris ton véhicule'), findsOneWidget);
      expect(find.text('À faire maintenant'), findsOneWidget);
      await tester.tap(find.text('Décrire mon véhicule').first);
      await settle(tester);
      expect(opened, [0]);
      // Before the approval, driving says when it opens instead of a button.
      await tester.tap(find.text('Passe en ligne'));
      await settle(tester);
      expect(find.text('Disponible une fois ton dossier approuvé.'), findsWidgets);
      expect(find.text('Conduire'), findsNothing);
    });

    testWidgets('dossier envoyé : en cours d’examen, aucune action sur le dossier', (tester) async {
      final (login, _) = await _signedIn(tester, (s) { s.fileCategory = 'taxi'; s.fileState = 'submitted'; });
      await pump(tester, login, position: false);
      expect(find.text('Ton dossier est en cours d’examen. Tu seras prévenu de la décision.'), findsOneWidget);
      expect(find.text('En cours d’examen'), findsOneWidget);
      for (final label in ['Décrire mon véhicule', 'Prendre les photos', 'Ajouter mes pièces', 'Envoyer mon dossier']) {
        expect(find.text(label), findsNothing, reason: label);
      }
    });

    testWidgets('approuvé : le dossier est validé ; la position se donne ici, puis tout est prêt', (tester) async {
      final (login, _) = await _signedIn(tester, (s) {
        s.fileCategory = 'taxi';
        s.fileState = 'approved';
        s.access = 'active';
        s.accessCategory = 'taxi';
      });
      final asked = <bool>[];
      await pump(tester, login, position: false, asked: asked);
      expect(find.text('7 étapes faites sur 8'), findsOneWidget);
      expect(find.text('Prochaine étape\u00a0: Autorise ta position'), findsOneWidget);
      expect(find.text('Dossier approuvé'), findsOneWidget);
      await tester.tap(find.text('Autoriser la position').first);
      await settle(tester);
      expect(asked, [true]);
      expect(find.text('8 étapes faites sur 8'), findsOneWidget);
      expect(find.text('Tout est prêt\u00a0: tu peux passer en ligne.'), findsOneWidget);
      expect(find.text('Disponible une fois ton dossier approuvé.'), findsNothing);
    });

    testWidgets('l’autre guide se lit sans cases cochées', (tester) async {
      final (login, _) = await _signedIn(tester, (s) { s.fileCategory = 'taxi'; s.fileState = 'draft'; });
      await pump(tester, login, position: false);
      await tester.tap(find.text('Particulier'));
      await settle(tester);
      expect(find.text('Ta progression'), findsNothing);
      expect(find.text('Ouvre ton dossier particulier'), findsOneWidget);
      expect(find.text('Validé'), findsNothing);
    });
  });
}
