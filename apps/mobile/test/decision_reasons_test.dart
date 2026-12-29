import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/features/drivers/presentation/decision_reasons.dart';
import 'package:waka_mobile/features/identity/data/driver_document_models.dart';

DecisionView decision(String action, String code, [String? details]) =>
    DecisionView(action, code, details, DateTime.utc(2026, 12, 12, 13), const []);

Future<void> show(WidgetTester tester, DecisionView d, {Size size = const Size(360, 640)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
      padding: const EdgeInsets.all(16), child: LastDecision(d)))));
}

void main() {
  tearDown(() => appLanguage.value = AppLanguage.fr);

  test('chaque motif proposé par l’administration a son texte pour le candidat, dans les deux langues', () {
    // The administration's catalogue, read from its source: a new code there without a text here fails.
    final source = File('../admin/lib/src/review_reasons.dart').readAsStringSync();
    final codes = {for (final m in RegExp(r"ReasonOption\('([A-Z][A-Z0-9_]{2,47})'").allMatches(source)) m.group(1)!};
    expect(codes, hasLength(greaterThan(20)));
    for (final code in codes) {
      appLanguage.value = AppLanguage.fr;
      final french = decisionReasonLabel(code);
      expect(french, isNot(code), reason: '$code sans texte français');
      expect(french, isNot(contains('_')), reason: code);
      appLanguage.value = AppLanguage.en;
      final english = decisionReasonLabel(code);
      expect(english, isNot(french), reason: '$code sans texte anglais');
    }
  });

  test('un code saisi à la main par l’examinateur : « Autre motif », jamais le code brut', () {
    expect(decisionReasonLabel('COVER_NOT_SHOWN'), 'Autre motif');
  });

  test('résumé d’une correction : l’explication de l’agent d’abord, sinon le motif en mots', () {
    expect(correctionSummary(decision('request_correction', 'DOCUMENT_EXPIRED')), 'Pièce expirée');
    expect(correctionSummary(decision('request_correction', 'DOCUMENT_EXPIRED', 'Envoie ton assurance de 2027.')),
        'Envoie ton assurance de 2027.');
  });

  testWidgets('correction : le motif en mots, plus le code brut, et chaque élément sur sa ligne', (tester) async {
    const details = 'Merci pour ton dossier. 2 éléments sont à reprendre avant de pouvoir le valider\u00a0:\n'
        '• Photo «\u00a0Arrière avec plaque lisible\u00a0»\u00a0: plaque d’immatriculation illisible.\n'
        '• Attestation d’assurance\u00a0: date de validité dépassée.\n'
        'Corrige-les dans l’application, puis renvoie ton dossier.';
    await show(tester, decision('request_correction', 'SEVERAL_ITEMS_TO_CORRECT', details));
    expect(find.text('Dernière décision'), findsOneWidget);
    expect(find.text('Correction demandée – motif\u00a0: Plusieurs éléments à reprendre'), findsOneWidget);
    expect(find.textContaining('SEVERAL_ITEMS_TO_CORRECT'), findsNothing);
    expect(find.text(details), findsOneWidget);
    expect(tester.takeException(), isNull);
    // The bullets keep their own lines: the text is taller than one line on a 360 px phone.
    expect(tester.getSize(find.text(details)).height, greaterThan(4 * 14));
  });

  testWidgets('refus et approbation, en anglais', (tester) async {
    appLanguage.value = AppLanguage.en;
    await show(tester, decision('refuse', 'VEHICLE_NOT_ELIGIBLE'));
    expect(find.text('Latest decision'), findsOneWidget);
    expect(find.text('Refused – reason: Vehicle not eligible'), findsOneWidget);
    await show(tester, decision('approve', 'APPLICATION_COMPLETE', 'Bonne nouvelle\u00a0: ton dossier est approuvé.'));
    expect(find.text('Approved – reason: Application complete and compliant'), findsOneWidget);
  });

  testWidgets('petit téléphone (280 px) : rien ne déborde avec le motif le plus long', (tester) async {
    await show(tester, decision('request_correction', 'INSURANCE_NOT_COVERING', 'Une explication.'), size: const Size(280, 653));
    expect(tester.takeException(), isNull);
  });
}
