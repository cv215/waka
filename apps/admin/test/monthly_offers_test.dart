import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/promotions_page.dart';
import 'package:waka_admin/src/tasks.dart';

import 'governance_test.dart' as g;

const offerId = '33333333-3333-4333-8333-333333333333';
Map<String, Object?> campaign({String state = 'pending', bool? mayDecide, int spent = 0, int uses = 0, String endsAt = '2099-01-31T23:00:00Z'}) {
  final none = state == 'none';
  return {
    'month': '2027-01', 'basedOn': '2026-12', 'id': none ? null : offerId, 'state': state, 'people': 4, 'offers': none ? 0 : 3, 'rides': none ? 0 : 5,
    'earnedXaf': 2500, 'sharePercent': 20, 'offeredXaf': none ? 0 : 450, 'largestXaf': none ? 0 : 200, 'spentXaf': spent, 'uses': uses,
    'endsAt': endsAt, 'computedAt': '2027-01-01T05:00:00Z', 'decidedAt': none || state == 'pending' ? null : '2027-01-01T08:00:00Z',
    'mayDecide': mayDecide ?? state == 'pending'};
}
Map<String, Object?> months(List<Object?> list) => {'agreed': 7, 'nextAt': '2027-02-01T05:00:00Z', 'months': list};

void main() {
  const path = 'GET /api/v1/admin/monthly-offers', decide = 'POST /api/v1/admin/monthly-offers/$offerId/decisions';

  test('lecture stricte : plus du cinquième de ce qui est rapporté, plus de 500 000\u00a0F ou un compte en trop sont refusés', () {
    final good = MonthlyCampaign.parse(campaign());
    expect((good.offeredXaf, good.mayDecide, good.offers), (450, true, 3));
    expect(MonthlyCampaign.parse(campaign(state: 'none')).id, isNull);
    // The server ends a month nobody answered: no decision, no date, and the page must still open.
    expect(MonthlyCampaign.parse({...campaign(state: 'ended'), 'decidedAt': null}).decidedAt, isNull);
    for (final bad in <Map<String, Object?>>[
      {...campaign(), 'offeredXaf': 501}, {...campaign(), 'earnedXaf': 9000000, 'offeredXaf': 500050}, {...campaign(), 'sharePercent': 21},
      {...campaign(), 'offers': 5}, {...campaign(), 'rides': 31}, {...campaign(), 'rides': 2}, {...campaign(), 'largestXaf': 451}, {...campaign(), 'spentXaf': 50},
      campaign(state: 'active', spent: 451, uses: 5), campaign(state: 'active', spent: 450, uses: 6), campaign(state: 'active', mayDecide: true),
      campaign(state: 'paused'), {...campaign(), 'accountId': offerId}, {...campaign(), 'id': null}, {...campaign(state: 'none'), 'id': offerId},
      {...campaign(state: 'refused'), 'decidedAt': null}, {...campaign(state: 'ended', spent: 50, uses: 1), 'decidedAt': null}, {...campaign(state: 'active'), 'decidedAt': null}, {...campaign(), 'month': '2027-13'}, {...campaign(), 'earnedXaf': -1}, {...campaign()}..remove('uses'),
    ]) {
      expect(() => MonthlyCampaign.parse(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
  });

  testWidgets('personne, puis une seule personne d’accord : la phrase reste juste', (tester) async {
    for (final (agreed, words) in [(0, 'Aucun passager n’a encore activé'), (1, '1 passager a activé')]) {
      await open(tester, ['HABILITATIONS', 'PROMOTIONS', 'PROMOTION_APPROVAL'], (server) => server.on(path, (_) => g.json(200, {...months([]), 'agreed': agreed})));
      expect(find.text('$words « Mes offres sur mesure ». Prochain calcul : le 1er février à 6 h, heure du Cameroun.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('le fondateur accorde le budget du mois après confirmation, puis peut l’arrêter', (tester) async {
    final server = await open(tester, ['HABILITATIONS', 'PROMOTIONS', 'PROMOTION_APPROVAL'], (server) {
      server.on(path, (_) => g.json(200, months([campaign()])));
      server.on(decide, (_) => g.json(200, campaign(state: 'active')));
      server.on(path, (_) => g.json(200, months([campaign(state: 'active', spent: 100, uses: 1)])));
      server.on(decide, (_) => g.json(200, campaign(state: 'ended', spent: 100, uses: 1)));
      server.on(path, (_) => g.json(200, months([campaign(state: 'ended', spent: 100, uses: 1)])));
    });
    expect(find.text('7 passagers ont activé « Mes offres sur mesure ». Prochain calcul : le 1er février à 6 h, heure du Cameroun.'), findsOneWidget);
    expect(find.text('Janvier 2027'), findsOneWidget);
    expect(find.text('En attente d’accord'), findsOneWidget);
    expect(find.text('450\u00a0F au plus'), findsOneWidget);
    expect(find.text('3 passagers · 5 courses · 200\u00a0F au plus pour une même personne'), findsOneWidget);
    expect(find.text('4 passagers ont rapporté 2\u202f500\u00a0F à Ouimoon en décembre, frais de paiement déduits'), findsOneWidget);

    await tester.tap(find.text('Accorder la remise'));
    await tester.pumpAndSettle();
    expect(find.text('Accorder la remise de janvier\u00a0?'), findsOneWidget);
    expect(find.textContaining('Ouimoon paiera 450\u00a0F au plus'), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await settle(tester);
    expect(sent(server), isEmpty);
    await tester.tap(find.text('Accorder la remise'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Accorder'));
    await settle(tester);
    expect(find.text('Remise accordée.'), findsOneWidget);
    expect(find.text('En cours'), findsOneWidget);
    expect(find.text('100\u00a0F utilisés sur 450\u00a0F au plus'), findsOneWidget);
    expect(find.text('1 course avec la remise'), findsOneWidget);
    expect(find.text('Accorder la remise'), findsNothing);

    await tester.tap(find.text('Arrêter la remise'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Les courses déjà acceptées la gardent'), findsOneWidget);
    await tester.tap(find.text('Arrêter'));
    await settle(tester);
    expect(find.text('Arrêtée'), findsOneWidget);
    expect(find.text('Arrêter la remise'), findsNothing);
    expect(sent(server), ['accept', 'stop']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('l’équipe voit les totaux sans aucun bouton ; un mois sans remise le dit', (tester) async {
    await open(tester, ['PROMOTIONS', 'PROMOTION_APPROVAL', 'FINANCE'], (server) => server.on(path, (_) => g.json(200, months([
      campaign(mayDecide: false), {...campaign(state: 'ended'), 'month': '2026-12', 'basedOn': '2026-11', 'decidedAt': null},
      {...campaign(state: 'none'), 'month': '2026-11', 'basedOn': '2026-10'},
      {...campaign(state: 'none'), 'month': '2026-10', 'basedOn': '2026-09', 'people': 0, 'earnedXaf': 0}]))));
    expect(find.text('Sans réponse'), findsOneWidget);
    expect(find.text('Personne n’a eu de remise ce mois-là.'), findsOneWidget);
    expect(find.text('Aucune course de septembre ne donnait droit à une remise.'), findsOneWidget);
    expect(find.text('En attente d’accord'), findsOneWidget);
    expect(find.text('Aucune remise'), findsNWidgets(2));
    expect(find.text('Les courses d’octobre ne permettaient aucune remise sans perte.'), findsOneWidget);
    for (final absent in ['Accorder la remise', 'Refuser la remise', 'Arrêter la remise']) {
      expect(find.text(absent), findsNothing, reason: absent);
    }
  });

  testWidgets('des chiffres changés depuis le calcul : le refus du serveur se lit, avec ce qu’il reste à faire', (tester) async {
    await open(tester, ['HABILITATIONS'], (server) {
      server.on(path, (_) => g.json(200, months([campaign()])));
      server.on(decide, (_) => g.problem(400, 'INVALID_REQUEST'));
    });
    await tester.tap(find.text('Accorder la remise'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Accorder'));
    await settle(tester);
    expect(find.textContaining('Tu peux seulement la refuser'), findsOneWidget);
    expect(find.text('En attente d’accord'), findsOneWidget);
  });

  testWidgets('petit téléphone : rien ne déborde', (tester) async {
    await open(tester, ['HABILITATIONS', 'PROMOTIONS'], (server) => server.on(path, (_) => g.json(200, months([campaign(), campaign(state: 'active', spent: 450, uses: 5)]))),
        size: const Size(320, 2400));
    expect(find.text('Accorder la remise'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('« À traiter » : la remise du mois attend le fondateur, et lui seul', (tester) async {
    Future<List<AdminTask>> found(List<String> functions) async => (await tester.runAsync(() async {
      final (server, s, _) = await g.ready(functions);
      server.on(path, (_) => g.json(200, months([campaign(mayDecide: functions.contains('HABILITATIONS')), campaign(state: 'active')])));
      final board = TaskBoard(s, now: () => DateTime.utc(2027, 1, 1, 9));
      await board.load();
      return board.tasks!.where((t) => t.key.startsWith('monthly-offer')).toList();
    }))!;
    final own = await found(['HABILITATIONS', 'PROMOTION_APPROVAL']);
    expect(own.map((t) => (t.title, t.section)), [('Remise du mois à accorder', AdminSection.promotions)]);
    expect(own.single.detail, startsWith('450\u00a0F au plus · calculée'));
    expect(await found(['PROMOTION_APPROVAL', 'FINANCE']), isEmpty);
  });
}

List<Object?> sent(g.Server server) =>
    server.requests.where((r) => r.method == 'POST' && r.url.path.contains('/monthly-offers/')).map((r) => jsonDecode(r.body)['decision']).toList();

Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

Future<g.Server> open(WidgetTester tester, List<String> functions, void Function(g.Server) answers,
    {Size size = const Size(1200, 2400)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (server, s, _) = (await tester.runAsync(() => g.ready(functions)))!;
  answers(server);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: PromotionsPage(session: s))));
  await settle(tester);
  return server;
}
