import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/features/drivers/presentation/authorization_withdrawn.dart';
import 'package:waka_mobile/features/identity/data/driver_access_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';

Map<String, Object?> answer({String access = 'none', List<String> reasons = const ['AUTHORIZATION_WITHDRAWN'],
    Object? withdrawal = const {'reasonCode': 'CONDUITE_DANGEREUSE', 'category': 'taxi', 'withdrawnAt': '2026-12-13T09:30:00Z'}}) => {
  'access': access, 'basis': access == 'active' ? 'taxi_no_subscription' : null, 'applicationId': null, 'category': null,
  'admissionState': null, 'reasons': reasons, 'documentsToRenew': <String>[], 'trial': null,
  'serverTime': '2026-12-13T10:00:00Z', 'withdrawal': withdrawal,
};

Future<List<Uri>> show(WidgetTester tester, DriverWithdrawal w, {VoidCallback? onNewFile, Size size = const Size(320, 900)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final opened = <Uri>[];
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(16),
      child: AuthorizationWithdrawn(w, onNewFile: onNewFile, openLink: (link) async { opened.add(link); return true; })))));
  return opened;
}

void main() {
  tearDown(() => appLanguage.value = AppLanguage.fr);

  test('lecture stricte du retrait : motif, type et date, rien d’autre', () {
    final view = DriverAccessView.parse(answer());
    expect(view.withdrawal!.reasonCode, 'CONDUITE_DANGEREUSE');
    expect(view.withdrawal!.category, 'taxi');
    expect(view.withdrawal!.withdrawnAt, DateTime.utc(2026, 12, 13, 9, 30));
    expect(DriverAccessView.parse(answer(withdrawal: null)).withdrawal, isNull);
    // A server of before the withdrawal notice (or rolled back) does not send the field: still read, no withdrawal.
    expect(DriverAccessView.parse({...answer(reasons: const ['NO_APPLICATION'])}..remove('withdrawal')).withdrawal, isNull);
    // A field too many (the examiner's text, who decided), an unknown type, a lowercase code, or a withdrawal told while
    // the access is active: refused.
    for (final bad in [
      answer(withdrawal: {'reasonCode': 'AUTRE', 'category': 'taxi', 'withdrawnAt': '2026-12-13T09:30:00Z', 'details': 'x'}),
      answer(withdrawal: {'reasonCode': 'AUTRE', 'category': 'moto', 'withdrawnAt': '2026-12-13T09:30:00Z'}),
      answer(withdrawal: {'reasonCode': 'autre', 'category': 'taxi', 'withdrawnAt': '2026-12-13T09:30:00Z'}),
      answer(withdrawal: {'reasonCode': 'AUTRE', 'category': 'taxi', 'withdrawnAt': 'hier'}),
      answer(access: 'active', reasons: const []),
    ]) {
      expect(() => DriverAccessView.parse(bad), throwsA(isA<PhotoProblem>()), reason: '$bad');
    }
  });

  test('chaque motif de retrait de l’administration a son texte pour le chauffeur, dans les deux langues', () {
    final source = File('../admin/lib/src/driver_withdrawals.dart').readAsStringSync();
    final block = RegExp(r'const withdrawalReasons = \{([^}]*)\}').firstMatch(source)!.group(1)!;
    final codes = {for (final m in RegExp(r"'([A-Z][A-Z0-9_]{2,47})':").allMatches(block)) m.group(1)!};
    expect(codes, hasLength(8));
    for (final code in codes) {
      appLanguage.value = AppLanguage.fr;
      final french = withdrawalReasonLabel(code);
      expect(french, isNot(contains('_')), reason: code);
      if (code != 'AUTRE') expect(french, isNot(withdrawalReasonLabel('AUTRE')), reason: '$code sans texte propre');
      appLanguage.value = AppLanguage.en;
      expect(withdrawalReasonLabel(code), isNot(french), reason: '$code sans texte anglais');
    }
  });

  testWidgets('le chauffeur lit le motif en mots, ce qui change, et peut redéposer ou écrire à l’assistance', (tester) async {
    var asked = 0;
    final opened = await show(tester, DriverAccessView.parse(answer()).withdrawal!, onNewFile: () => asked++);
    expect(find.text('Autorisation retirée'), findsOneWidget);
    expect(find.text('Motif\u00a0: Conduite dangereuse'), findsOneWidget);
    expect(find.textContaining('CONDUITE_DANGEREUSE'), findsNothing);
    expect(find.text('Tu ne reçois plus de courses ni de réservations de voyages.'), findsOneWidget);
    expect(find.textContaining('rien n’est effacé'), findsOneWidget);
    expect(find.text(supportAddress), findsOneWidget);
    await tester.tap(find.text('Déposer un nouveau dossier'));
    expect(asked, 1);
    await tester.tap(find.text('Écrire'));
    expect(opened.single.scheme, 'mailto');
    expect(opened.single.path, supportAddress);
    expect(tester.takeException(), isNull, reason: 'fits a 320 px phone');
  });

  testWidgets('un nouveau dossier déjà en cours : pas de second bouton, le texte le dit', (tester) async {
    await show(tester, DriverAccessView.parse(answer(reasons: const ['NOT_APPROVED'])).withdrawal!);
    expect(find.text('Déposer un nouveau dossier'), findsNothing);
    expect(find.textContaining('Ton nouveau dossier est enregistré'), findsOneWidget);
  });

  testWidgets('en anglais', (tester) async {
    appLanguage.value = AppLanguage.en;
    await show(tester, DriverAccessView.parse(answer()).withdrawal!, onNewFile: () {});
    expect(find.text('Authorization withdrawn'), findsOneWidget);
    expect(find.text('Reason: Dangerous driving'), findsOneWidget);
    expect(find.text('Send a new application'), findsOneWidget);
  });

  test("une seule adresse d'assistance, au nom de Ouimoon, dans l'application et sur les pages publiques", () {
    expect(supportAddress, 'assistance@ouimoon.com');
    for (final page in ['web/confidentialite.html', 'web/supprimer-mon-compte.html']) {
      final html = File(page).readAsStringSync();
      expect(html, contains('mailto:$supportAddress'), reason: page);
      expect(html.contains('@gmail.com'), isFalse, reason: '$page ne montre plus aucune adresse personnelle');
    }
  });
}
