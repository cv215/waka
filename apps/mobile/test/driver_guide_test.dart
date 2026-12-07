import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_guide_page.dart';

String _all() => [
  for (final c in driverGuide) ...[c.title, for (final s in c.steps) ...[s.title, ...s.lines]],
].join('\n');

void main() {
  test('le guide suit les règles adoptées, dans l’ordre de l’inscription à la course', () {
    final text = _all();
    expect(driverGuide.map((c) => c.title), ['Avant de conduire', 'Conduire en ville', 'Voyages entre villes', 'Ton argent et ton accès']);
    expect(driverGuide.first.steps.first.title, 'Crée ton compte');
    for (final c in driverGuide) {
      for (final s in c.steps) {
        expect(s.lines, isNotEmpty, reason: s.title);
      }
    }
    // Figures of the rules in force (R04, R06, R11, R13 to R15) and of the screens.
    for (final fact in [
      '3 000 F pour 30 jours', // R06
      'essai gratuit : 7 jours', // R06, seven periods of 24 h
      'Tu as 30 secondes', // R13
      '3 minutes pour payer', // R13
      '5 minutes d’attente', // R13
      '5 au maximum', // R01
      'de 1 à 10 000 F', // R11
      'Ouimoon garde 10 % du prix', // R11
      '15 % sont retenus (30 % à moins de 3 h)', // R11
      'de 2 000 à 200 000 F', // R14
      'MTN 2,5 % + 100 F, Orange 4,2 % + 50 F', // R14
      'retirer 10 000 F par MTN coûte 350 F', // 250 + 100
      'une place à 600 F, ta part est de 540 F', // R03 table
      'un VIP à 7 500 F, elle est de 6 750 F', // R03 table
    ]) {
      expect(text, contains(fact));
    }
    // Founder, 4 December 2026: « Créer mon compte » opens the account at once (LoginFlow.register), no code to type.
    expect(text, contains('ton compte s’ouvre tout de suite, sans code'));
    expect(text, isNot(contains('code à 6 chiffres t’est envoyé')));
    for (final taxiOnly in ['visite technique', 'licence de transport', 'carte bleue']) {
      expect(text, contains(taxiOnly));
    }
    expect(text, isNot(contains('—')), reason: 'no em dash in Ouimoon texts');
    expect(RegExp(r'\btest\b', caseSensitive: false).hasMatch(text), isFalse);
  });

  testWidgets('lisible sur le plus petit téléphone, texte agrandi : chaque étape s’ouvre sans débordement', (tester) async {
    tester.view.physicalSize = const Size(280, 653);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: MediaQuery(
      data: MediaQueryData(size: Size(280, 653), textScaler: TextScaler.linear(1.3)),
      child: DriverGuidePage(),
    )));
    await tester.pumpAndSettle();
    expect(find.text('Guide du chauffeur'), findsOneWidget);
    var count = 0;
    for (final chapter in driverGuide) {
      for (final step in chapter.steps) {
        count++;
        final title = find.text(step.title);
        await tester.scrollUntilVisible(title, 200, scrollable: find.byType(Scrollable).first);
        await tester.tap(title);
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(find.text(step.lines.last), 200, scrollable: find.byType(Scrollable).first);
        expect(find.text(step.lines.last), findsOneWidget, reason: step.title);
        expect(find.text('$count'), findsOneWidget, reason: 'steps are numbered in order');
      }
    }
    expect(count, 18);
    expect(tester.takeException(), isNull);
  });
}
