import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/assistance_pages.dart';
import 'package:waka_admin/src/refund_queue.dart';

import 'assistance_test.dart' show incidentJson;
import 'governance_test.dart' as g;
import 'refunds_test.dart' as refunds;

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Finder _choice(String key) => find.byKey(Key('reply-$key'));

Future<void> _mount(WidgetTester tester, Widget content, {bool narrow = false}) async {
  tester.view.physicalSize = narrow ? const Size(320, 640) : const Size(1000, 1700);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildAdminTheme(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(narrow ? 1.2 : 1)),
      child: child!,
    ),
    home: Scaffold(body: content),
  ));
  await _settle(tester);
}

Future<(g.Server, String)> _openIncident(WidgetTester tester, String category, {bool narrow = false}) async {
  final (server, session, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
  final id = g.id();
  final incident = incidentJson(id, category, kind: 'ride', version: 3);
  server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [incident]));
  server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
  server.on('GET /api/v1/admin/emergency-alerts', (_) => g.json(200, []));
  server.on('POST /api/v1/admin/incidents/$id/decisions', (_) => g.json(201, {...incident, 'state': 'decided'}));
  await _mount(tester, AssistancePage(session: session), narrow: narrow);
  await _tap(tester, find.widgetWithText(TextButton, 'Décider'));
  return (server, id);
}

void main() {
  testWidgets('incident partagé : cocher puis décocher préserve le texte libre et la décision', (tester) async {
    final (server, id) = await _openIncident(tester, 'payment');
    final field = find.widgetWithText(TextField, 'Explication lue par les deux parties (facultative)');
    final draft = tester.widget<TextField>(field).controller!;
    await tester.enterText(field, 'Mon explication.');
    await _tap(tester, _choice('incident'));
    expect(_choice('incident-visibility'), findsNothing);
    await _tap(tester, _choice('incident-payment'));
    await _tap(tester, _choice('incident-privacy'));
    await _tap(tester, _choice('incident-apply'));
    expect(draft.text, contains('Ne publiez ni coordonnées'));
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Enregistrer')).onPressed, isNull);
    await _tap(tester, _choice('incident'));
    expect(tester.widget<CheckboxListTile>(_choice('incident-privacy')).value, isTrue);
    await _tap(tester, _choice('incident-privacy'));
    await _tap(tester, _choice('incident-apply'));
    const expected = 'Mon explication.\nPour vérifier le paiement, comparez le montant de la réservation avec celui du reçu.';
    expect(draft.text, expected);
    await _tap(tester, find.byType(DropdownButtonFormField<String>));
    await _tap(tester, find.text('Revue du compte').last);
    expect(draft.text, expected);
    await tester.enterText(find.widgetWithText(TextField, 'Motif (code)'), 'VERIFICATION');
    await tester.pumpAndSettle();
    final requests = server.requests.where((r) => r.url.path == '/api/v1/admin/incidents/$id/decisions');
    expect(requests, isEmpty);
    await _tap(tester, find.widgetWithText(FilledButton, 'Enregistrer'));
    await _settle(tester);
    expect(jsonDecode(requests.single.body), {
      'expectedVersion': 3, 'decision': 'account_review', 'reasonCode': 'VERIFICATION', 'text': expected,
    });
  });

  for (final category in ['safety', 'cash_request']) {
    testWidgets('320 px : phrases confidentielles pour $category, sans décision automatique', (tester) async {
      final (server, _) = await _openIncident(tester, category, narrow: true);
      final field = find.widgetWithText(TextField, 'Explication lue par la personne qui a signalé (facultative)');
      final draft = tester.widget<TextField>(field).controller!;
      await _tap(tester, _choice('incident'));
      expect(_choice('incident-payment'), findsNothing);
      expect(_choice('incident-privacy'), findsNothing);
      await _tap(tester, _choice('incident-visibility'));
      await _tap(tester, _choice('incident-apply'));
      expect(draft.text, 'L’autre personne du trajet ne voit ni ton signalement ni cette réponse.');
      expect(tester.widget<CheckboxListTile>(find.byKey(const Key('decision-definitive'))).value, isFalse);
      expect(server.requests.where((r) => r.url.path.endsWith('/decisions')), isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('refus : les deux parties lisent le texte, limite en octets et motif obligatoire', (tester) async {
    final (server, session, _) = (await tester.runAsync(() => g.ready(['FINANCE'])))!;
    final id = g.id();
    final item = refunds.refund(id: id);
    server.on('GET /api/v1/admin/refunds', (_) => g.json(200, [item]));
    server.on('GET /api/v1/admin/refunds', (_) => g.json(200, []));
    server.on('POST /api/v1/admin/refunds/$id/rejections', (_) => g.json(201, refunds.outcome(item, state: 'rejected')));
    await _mount(tester, SingleChildScrollView(child: RefundQueue(session: session)), narrow: true);
    await _tap(tester, find.widgetWithText(OutlinedButton, 'Refuser'));
    expect(find.textContaining('Le client et le chauffeur lisent'), findsOneWidget);
    final field = find.widgetWithText(TextField, 'Explication jointe (facultative)');
    final draft = tester.widget<TextField>(field).controller!;
    final longText = '€' * 660;
    await tester.enterText(field, longText);
    await _tap(tester, _choice('refund'));
    await _tap(tester, _choice('refund-payment'));
    expect(tester.widget<FilledButton>(_choice('refund-apply')).onPressed, isNull);
    expect(draft.text, longText);
    await _tap(tester, find.byTooltip('Fermer'));
    await tester.enterText(field, 'Montant à vérifier.');
    await _tap(tester, _choice('refund'));
    await _tap(tester, _choice('refund-payment'));
    await _tap(tester, _choice('refund-apply'));
    final confirm = find.widgetWithText(FilledButton, 'Refuser');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.enterText(find.widgetWithText(TextField, 'Motif du refus (code)'), 'PREUVE_INSUFFISANTE');
    await tester.pumpAndSettle();
    await _tap(tester, confirm);
    await _settle(tester);
    final request = server.requests.singleWhere((r) => r.url.path == '/api/v1/admin/refunds/$id/rejections');
    expect(jsonDecode(request.body), {
      'expectedVersion': 4, 'reasonCode': 'PREUVE_INSUFFISANTE',
      'text': 'Montant à vérifier.\nSeul le montant payé via Ouimoon pour cette réservation peut être remboursé.',
    });
    expect(server.requests.where((r) => r.url.path.endsWith('/approvals')), isEmpty);
    expect(tester.takeException(), isNull);
  });
}
