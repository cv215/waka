import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/finance_page.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/money_controls.dart';
import 'package:waka_admin/src/tasks.dart';

import 'governance_test.dart' as g;

/// Founder, 16 December 2026 (« Alerte, blocage si fraude »): the controls of the money in the Finance page.
Map<String, Object?> controls({bool paused = false, List<Object?> alarms = const [], List<Object?> gaps = const [], int? open, bool mayDecide = true,
    bool running = false, bool late = false, bool comparable = true, bool compared = true, int? forged, String last = '1'}) => {
  'withdrawalsPaused': paused, 'historyCheckedAt': g.now(), 'historyLines': 1240, 'alarms': alarms,
  'forgedXaf': forged ?? alarms.length * 900000, 'forgedPockets': (forged ?? alarms.length) == 0 ? 0 : 1, 'lastAlarm': last, 'comparable': comparable,
  'comparedAt': compared ? g.now() : null, 'comparedOperations': compared ? 37 : null, 'comparisonLate': late, 'gaps': gaps, 'openGaps': open ?? gaps.length,
  'running': running, 'mayDecide': mayDecide,
};
Map<String, Object?> gap(String kind, {String? id, int? ours, int? theirs, String? item}) => {
  'id': id ?? g.id(), 'kind': kind, 'itemKind': item, 'itemId': item == null ? null : g.id(), 'reference': g.id(), 'oursXaf': ours, 'theirsXaf': theirs,
  'occurredAt': g.now(), 'foundAt': g.now(),
};
Map<String, Object?> alarm() => {
  'id': 1, 'reason': 'LINE_FORGED', 'raisedAt': g.now(), 'entryId': 4711, 'amountXaf': 900000, 'pocket': 'credit', 'entryAt': g.now(),
};

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

Future<g.Server> _open(WidgetTester tester, List<Map<String, Object?>> answers, {double width = 1000, double height = 2000, VoidCallback? changed}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (server, s, _) = (await tester.runAsync(() => g.ready(['FINANCE', 'HABILITATIONS'])))!;
  for (final answer in answers) {
    server.on('GET /api/v1/admin/finance/controls', (_) => g.json(200, answer));
  }
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: ListView(children: [MoneyControlsCard(session: s, onMoneyChanged: changed)]))));
  await _settle(tester);
  return server;
}

void main() {
  test('lecture stricte : une réponse qui se contredit est refusée', () {
    expect(MoneyControls.parse(controls(gaps: [gap('UNKNOWN_IN', theirs: 500)])).openGaps, 1);
    for (final bad in [
      {...controls(), 'openGaps': 3},
      {...controls(), 'alarms': [alarm()]},
      {...controls(), 'forgedXaf': 500, 'forgedPockets': 1},
      {...controls(paused: true, alarms: [alarm()]), 'forgedPockets': 0},
      controls(paused: true, alarms: [{...alarm(), 'pocket': 'acct:${g.id()}'}]),
      {...controls(), 'comparedOperations': null},
      {...controls(), 'historyLines': -1},
      {...controls(), 'lastAlarm': 7},
      {...controls(), 'lastAlarm': '-1'},
      {...controls(), 'withdrawalsPaused': 'false'},
      controls(gaps: [gap('SOMETHING_ELSE')]),
      controls(gaps: [{...gap('UNKNOWN_IN'), 'itemKind': 'payment'}]),
      controls(gaps: [{...gap('UNKNOWN_IN'), 'phone': '+237670000000'}]),
      controls(paused: true, alarms: [{...alarm(), 'reason': 'SOMETHING_ELSE'}]),
      {...controls()}..remove('running'),
    ]) {
      expect(() => MoneyControls.parse(bad), throwsA(isA<ResponseShapeError>()), reason: jsonEncode(bad));
    }
  });

  testWidgets('« À traiter » : l’arrêt des retraits et les écarts y sont, jamais « tout est à jour »', (tester) async {
    Future<TaskBoard> board(Map<String, Object?> answer, {List<String> functions = const ['FINANCE', 'HABILITATIONS']}) async {
      final (server, s, _) = (await tester.runAsync(() => g.ready(functions)))!;
      server.on('GET /api/v1/admin/finance/cases', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/refunds', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/finance/controls', (_) => g.json(200, answer));
      final board = TaskBoard(s);
      await tester.runAsync(board.load);
      addTearDown(board.dispose);
      return board;
    }
    expect((await board(controls())).tasks, isEmpty);
    final stopped = (await board(controls(paused: true, alarms: [alarm()], gaps: [gap('UNKNOWN_OUT', theirs: 70000), gap('UNKNOWN_IN', theirs: 500)]))).tasks!;
    expect(stopped.map((t) => t.title), ['Retraits d’argent arrêtés par sécurité', '2 écarts entre Ouimoon et SasPay']);
    expect(stopped.map((t) => t.urgency), [Urgency.urgent, Urgency.soon]);
    expect(stopped.map((t) => t.section).toSet(), {AdminSection.finance});
    final agent = (await board(controls(paused: true, alarms: [alarm()], mayDecide: false), functions: ['FINANCE'])).tasks!;
    expect(agent.single.detail, 'Historique de l’argent modifié · le fondateur décide');
    expect((await board(controls(late: true))).tasks!.single.title, 'Comparaison avec SasPay en retard');
  });

  testWidgets('retraits arrêtés : la partie « Contrôles » passe avant les totaux, et redescend une fois rouverts', (tester) async {
    tester.view.physicalSize = const Size(1000, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['FINANCE', 'HABILITATIONS'])))!;
    server.on('GET /api/v1/admin/finance/overview', (_) => g.json(200, {'creditXaf': 1000, 'earningsXaf': 0, 'heldXaf': 0, 'payoutsInFlightXaf': 0,
      'revenueXaf': 0, 'promotionsXaf': 0, 'expectedAtProviderXaf': 1000, 'openCases': 0, 'at': g.now()}));
    server.on('GET /api/v1/admin/finance/cases', (_) => g.json(200, []));
    server.on('GET /api/v1/admin/refunds', (_) => g.json(200, []));
    server.on('GET /api/v1/admin/finance/controls', (_) => g.json(200, controls(paused: true, alarms: [alarm()])));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: FinancePage(session: s))));
    await _settle(tester);
    await _settle(tester);
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Contrôles'), lessThan(top('Crédits des clients')));
    expect(find.textContaining('crédit d’une personne'), findsOneWidget, reason: 'le nom de la poche, pas son code');
    server.on('POST /api/v1/admin/finance/controls/reopenings', (_) => g.json(200, controls()));
    await tester.tap(find.text('Rouvrir les retraits'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Garder cet argent'));
    await tester.tap(find.text('Rouvrir'));
    await _settle(tester);
    await _settle(tester);
    expect(jsonDecode(server.requests.firstWhere((r) => r.url.path.endsWith('/reopenings')).body)['lines'], 'keep');
    expect(top('Contrôles'), greaterThan(top('Crédits des clients')));
    expect(find.textContaining('Les retraits sont rouverts'), findsOneWidget, reason: 'la réponse reste affichée');
  });

  testWidgets('tout va bien : c’est dit, et un contrôle peut être demandé', (tester) async {
    final server = await _open(tester, [controls()]);
    expect(find.textContaining('Historique de l’argent intact : 1240 lignes'), findsOneWidget);
    expect(find.textContaining('37 opérations'), findsOneWidget);
    expect(find.text('Aucun écart à regarder.'), findsOneWidget);
    expect(find.text('Rouvrir les retraits'), findsNothing);
    server.on('POST /api/v1/admin/finance/controls/runs', (_) => g.json(200, controls(running: true)));
    await tester.tap(find.text('Contrôler maintenant'));
    await _settle(tester);
    expect(jsonDecode(server.requests.last.body), <String, Object?>{});
    expect(find.textContaining('Contrôle demandé'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Contrôler maintenant')).onPressed, isNull, reason: 'déjà demandé');
  });

  testWidgets('historique modifié : retraits arrêtés, rouverts par le super administrateur avec un motif', (tester) async {
    var changed = 0;
    final server = await _open(tester, [controls(paused: true, alarms: [alarm()])], changed: () => changed++);
    expect(find.text('Retraits arrêtés : l’historique de l’argent a été modifié'), findsOneWidget);
    expect(find.text('En tout : 900\u202f000\u00a0F, sur 1 compte.'), findsOneWidget);
    expect(find.textContaining('Historique de l’argent intact'), findsNothing);
    server.on('POST /api/v1/admin/finance/controls/reopenings', (_) => g.json(200, controls()));
    await tester.tap(find.text('Rouvrir les retraits'));
    await tester.pumpAndSettle();
    expect(find.text('Argent ajouté sans passer par l’application : 900\u202f000\u00a0F, sur 1 compte.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'vérifié');
    await tester.tap(find.text('Rouvrir'));
    await tester.pumpAndSettle();
    expect(find.textContaining('par exemple HISTORIQUE_VERIFIE'), findsOneWidget);
    expect(server.requests.where((r) => r.method == 'POST' && r.url.path.endsWith('/reopenings')), isEmpty);
    await tester.enterText(find.byType(TextField), 'HISTORIQUE_VERIFIE');
    await tester.tap(find.text('Rouvrir'));
    await tester.pumpAndSettle();
    expect(find.text('Choisis d’abord : retirer ou garder cet argent.'), findsOneWidget, reason: 'aucun choix fait d’avance');
    expect(server.requests.where((r) => r.method == 'POST' && r.url.path.endsWith('/reopenings')), isEmpty);
    await tester.tap(find.text('Retirer cet argent'));
    await tester.tap(find.text('Rouvrir'));
    await _settle(tester);
    expect(jsonDecode(server.requests.last.body), {'lines': 'undo', 'forgedXaf': '900000', 'lastAlarm': '1', 'reasonCode': 'HISTORIQUE_VERIFIE'},
        reason: 'ce qui a été lu est envoyé');
    expect(server.requests.last.headers['X-Waka-Admin-Session'], g.adminToken);
    expect(find.textContaining('Les retraits sont rouverts'), findsOneWidget);
    expect(changed, 1, reason: 'les totaux sont relus');
  });

  testWidgets('la somme a changé entre la lecture et la décision : rien n’est décidé, la nouvelle somme est montrée', (tester) async {
    var changed = 0;
    final gaps = [for (final k in ProviderGap.kinds.keys) gap(k, ours: 5000, theirs: 500, item: 'payment')];
    final server = await _open(tester, [controls(paused: true, alarms: [alarm()], gaps: gaps),
      controls(paused: true, alarms: [alarm(), {...alarm(), 'id': 2}], gaps: gaps, last: '2')], width: 320, height: 700, changed: () => changed++);
    await tester.ensureVisible(find.text('Rouvrir les retraits'));
    await tester.pumpAndSettle();
    server.on('POST /api/v1/admin/finance/controls/reopenings', (_) => g.problem(409, 'AMOUNT_CHANGED'));
    server.on('POST /api/v1/admin/finance/controls/reopenings', (_) => g.json(200, controls()));
    await tester.tap(find.text('Rouvrir les retraits'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retirer cet argent'));
    await tester.tap(find.text('Rouvrir'));
    await _settle(tester);
    await _settle(tester);
    final answer = find.textContaining('Rien n’a été décidé');
    expect(answer, findsOneWidget);
    expect(tester.getRect(answer).bottom, lessThan(700), reason: 'visible sans faire défiler');
    expect(tester.getRect(answer).top, greaterThan(0));
    expect(find.text('En tout : 1\u202f800\u202f000\u00a0F, sur 1 compte.'), findsOneWidget);
    expect(changed, 0);
    await tester.tap(find.text('Rouvrir les retraits'));
    await tester.pumpAndSettle();
    expect(find.text('Argent ajouté sans passer par l’application : 1\u202f800\u202f000\u00a0F, sur 1 compte.'), findsOneWidget);
    await tester.tap(find.text('Retirer cet argent'));
    await tester.tap(find.text('Rouvrir'));
    await _settle(tester);
    expect(jsonDecode(server.requests.last.body)['forgedXaf'], '1800000');
    expect(jsonDecode(server.requests.last.body)['lastAlarm'], '2');
    expect(find.textContaining('Les retraits sont rouverts'), findsOneWidget);
    expect(changed, 1);
  });

  testWidgets('cinquante lignes d’un coup : le serveur passe avant la fraude', (tester) async {
    await _open(tester, [controls(paused: true, alarms: [for (var i = 1; i <= 50; i++) {...alarm(), 'id': i}])], width: 320);
    await tester.ensureVisible(find.text('Rouvrir les retraits'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rouvrir les retraits'));
    await tester.pumpAndSettle();
    expect(find.textContaining('application : 45\u202f000\u202f000\u00a0F'), findsOneWidget);
    expect(find.textContaining('Fais vérifier le serveur avant de choisir.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('lignes effacées, aucune somme ajoutée : pas de choix à faire', (tester) async {
    final server = await _open(tester, [controls(paused: true, alarms: [{...alarm(), 'reason': 'HISTORY_CHANGED', 'entryId': null, 'amountXaf': null,
      'pocket': null, 'entryAt': null}], forged: 0), controls()], width: 320);
    await tester.ensureVisible(find.text('Rouvrir les retraits'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rouvrir les retraits'));
    await tester.pumpAndSettle();
    expect(find.text('Aucune somme ajoutée : des lignes ont été changées ou effacées.'), findsOneWidget);
    expect(find.text('Garder cet argent'), findsNothing);
    await tester.tap(find.text('Rouvrir'));
    await _settle(tester);
    expect(jsonDecode(server.requests.firstWhere((r) => r.url.path.endsWith('/reopenings')).body)['lines'], 'undo');
    expect(tester.takeException(), isNull);
  });

  testWidgets('un comptable voit l’alerte et les écarts, sans pouvoir décider', (tester) async {
    await _open(tester, [controls(paused: true, alarms: [alarm()], gaps: [gap('UNKNOWN_OUT', theirs: 70000)], mayDecide: false)]);
    expect(find.textContaining('Seul le super administrateur peut rouvrir'), findsOneWidget);
    expect(find.text('Rouvrir les retraits'), findsNothing);
    expect(find.text('Argent sorti de SasPay, inconnu de Ouimoon'), findsOneWidget);
    expect(find.textContaining('SasPay : 70\u202f000\u00a0F'), findsOneWidget);
    expect(find.text('Vérifié, classer'), findsNothing);
  });

  testWidgets('un écart vérifié est classé avec un motif ; sur un petit téléphone rien ne déborde', (tester) async {
    final id = g.id();
    final server = await _open(tester, [controls(gaps: [for (final k in ProviderGap.kinds.keys)
      gap(k, id: k == 'AMOUNT_DIFFERS' ? id : null, ours: 5000, theirs: 500, item: 'payment')])], width: 320);
    expect(find.text('8 écarts à regarder. Rien n’a été bloqué ni changé.'), findsOneWidget);
    server.on('POST /api/v1/admin/finance/gaps/$id/closings', (_) => g.json(200, controls()));
    final button = find.descendant(of: find.ancestor(of: find.text('Le montant n’est pas le même'), matching: find.byType(Column)).first,
        matching: find.text('Vérifié, classer'));
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Classer'));
    await _settle(tester);
    expect(jsonDecode(server.requests.last.body), {'reasonCode': 'VERIFIE_DANS_SASPAY'});
    expect(find.text('Écart classé et inscrit au journal.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('comparaison muette depuis deux jours, pas encore faite, ou impossible : chaque cas est dit', (tester) async {
    await _open(tester, [controls(late: true, compared: false), controls(comparable: false, compared: false)]);
    expect(find.textContaining('depuis plus de deux jours'), findsOneWidget);
    expect(find.text('Comparaison avec SasPay : pas encore faite.'), findsOneWidget);
    expect(find.text('Aucun écart à regarder.'), findsNothing, reason: 'rien n’a été comparé');
    await tester.tap(find.text('Actualiser'));
    await _settle(tester);
    expect(find.textContaining('pas de comparaison possible'), findsOneWidget);
  });

  testWidgets('un serveur qui ne répond pas laisse la page utilisable', (tester) async {
    await _open(tester, []);
    expect(find.text('Contrôles'), findsOneWidget);
    expect(find.text('Actualiser'), findsOneWidget);
  });
}
