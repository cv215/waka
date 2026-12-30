import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/account_sheet.dart';
import 'package:waka_admin/src/models.dart';

import 'account_sheet_test.dart' show sheetJson;
import 'governance_test.dart' as g;

/// Founder, 25 December 2026 (« Compte d'examen isolé »): his switch on the sheet of an account, for Google Play's examiner.
void main() {
  Map<String, Object?> state(String account, {bool on = false, String? blockedBy}) =>
      {'accountId': account, 'examiner': on, 'blockedBy': blockedBy, 'changedAt': on ? '2026-12-26T10:00:00Z' : null};

  test('lecture stricte : une raison inconnue, un compte allumé et bloqué, ou un champ en trop sont refusés', () {
    final account = g.id();
    expect(ExaminerState.parse(state(account, on: true)).examiner, isTrue);
    expect(ExaminerState.parse(state(account, blockedBy: 'MONEY')).blockedBy, 'MONEY');
    for (final wrong in [
      {...state(account), 'blockedBy': 'AUTRE'}, {...state(account, on: true), 'blockedBy': 'MONEY'}, {...state(account), 'examiner': 'oui'},
      {...state(account), 'email': 'paul.etoa@gmail.com'},
    ]) {
      expect(() => ExaminerState.parse(wrong), throwsA(isA<ResponseShapeError>()), reason: '$wrong');
    }
  });

  Future<(g.Server, String, Future<void> Function())> open(WidgetTester tester, List<String> functions, Map<String, Object?> Function(String) read) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(functions)))!;
    final account = g.id();
    server.on('GET /api/v1/admin/accounts/$account', (_) => g.json(200, sheetJson(account, rides: 0)));
    server.on('GET /api/v1/admin/accounts/$account/examiner', (_) => g.json(200, read(account)));
    server.on('PUT /api/v1/admin/accounts/$account/examiner', (r) => g.json(200, state(account, on: (jsonDecode(r.body) as Map)['examiner'] as bool)));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ListView(children: [AccountSheetCard(session: s)]))));
    Future<void> settle() async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
    }
    await tester.enterText(find.widgetWithText(TextField, 'Identifiant du compte'), account);
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Afficher la fiche'));
    await settle();
    await settle();
    return (server, account, settle);
  }

  testWidgets('le fondateur l’allume puis l’éteint, chaque fois après une confirmation', (tester) async {
    final (server, _, settle) = await open(tester, ['ASSISTANCE', 'HABILITATIONS'], state);
    final toggle = find.byKey(const Key('compte-examen'));
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Annuler'));
    await settle();
    expect(server.requests.where((r) => r.method == 'PUT'), isEmpty);
    for (final (button, on) in [('Allumer', true), ('Éteindre', false)]) {
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, button));
      await settle();
      expect(tester.widget<SwitchListTile>(toggle).value, on);
      expect(jsonDecode(server.requests.last.body), {'examiner': on});
    }
  });

  testWidgets('un compte qui a de l’argent ne peut pas devenir compte d’examen, et c’est dit', (tester) async {
    await open(tester, ['ASSISTANCE', 'HABILITATIONS'], (account) => state(account, blockedBy: 'MONEY'));
    expect(find.textContaining('Ce compte a de l’argent dans Ouimoon.'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('compte-examen'))).onChanged, isNull);
  });

  testWidgets('l’assistance ne voit pas ce bouton et ne le demande jamais au serveur', (tester) async {
    final (server, _, _) = await open(tester, ['ASSISTANCE'], state);
    expect(find.byKey(const Key('compte-examen')), findsNothing);
    expect(server.requests.where((r) => r.url.path.endsWith('/examiner')), isEmpty);
  });
}
