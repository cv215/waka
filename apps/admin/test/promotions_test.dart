import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/promotions_page.dart';

import 'governance_test.dart' as g;

Map<String, Object?> promotion({String? id, String kind = 'first_rides', String? code, String state = 'active', int spent = 0,
    int budget = 200000}) => {
  'id': id ?? g.id(), 'kind': kind, 'code': code, 'label': kind == 'code' ? 'Code de lancement' : 'Bienvenue sur Ouimoon',
  'discountKind': 'percent', 'discountValue': 50, 'maxDiscountXaf': 1000, 'ridesPerClient': 1, 'maxUses': null, 'budgetXaf': budget,
  'spentXaf': spent, 'uses': spent == 0 ? 0 : 3, 'startsAt': '2026-12-01T08:00:00Z', 'endsAt': '2099-01-04T22:59:00Z', 'state': state,
  'createdAt': '2026-12-05T08:00:00Z',
};

void main() {
  test('offres : lecture stricte, un budget dépassé ou un code sur premières courses est refusé', () {
    expect(PromotionView.parse(promotion(spent: 1000)).spentXaf, 1000);
    expect(PromotionView.parse(promotion(kind: 'code', code: 'LANCEMENT')).code, 'LANCEMENT');
    for (final bad in <Map<String, Object?>>[
      promotion(spent: 300000),
      promotion(code: 'LANCEMENT'),
      promotion(kind: 'code'),
      promotion(state: 'deleted'),
      {...promotion(), 'extra': 1},
      {...promotion(), 'ridesPerClient': 11},
      {...promotion(), 'endsAt': '2026-12-01T00:00:00Z'},
    ]) {
      expect(() => PromotionView.parse(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
  });

  testWidgets('une offre se crée avec ses bornes vérifiées, se suspend et s’arrête après confirmation', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['PROMOTIONS'])))!;
    expect(s.canManagePromotions, isTrue);
    final welcome = promotion(spent: 1000);
    final welcomeId = welcome['id'] as String;
    server.on('GET /api/v1/admin/promotions', (_) => g.json(200, []));
    server.on('POST /api/v1/admin/promotions', (_) => g.json(200, welcome));
    server.on('GET /api/v1/admin/promotions', (_) => g.json(200, [welcome]));
    server.on('POST /api/v1/admin/promotions/$welcomeId/changes', (_) => g.json(200, {...welcome, 'state': 'paused'}));
    server.on('GET /api/v1/admin/promotions', (_) => g.json(200, [{...welcome, 'state': 'paused'}]));
    server.on('POST /api/v1/admin/promotions/$welcomeId/changes', (_) => g.json(200, {...welcome, 'state': 'ended'}));
    server.on('GET /api/v1/admin/promotions', (_) => g.json(200, [{...welcome, 'state': 'ended'}]));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PromotionsPage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Aucune offre pour l’instant'), findsOneWidget);

    await tester.tap(find.text('Nouvelle offre'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Réduction'), '150');
    await tester.tap(find.text('Mettre en ligne'));
    await tester.pump();
    expect(find.text('Le pourcentage va de 1 à 100.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Réduction'), '50');
    await tester.tap(find.text('Mettre en ligne'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    final post = server.requests.lastWhere((r) => r.method == 'POST' && r.url.path == '/api/v1/admin/promotions');
    final sent = jsonDecode(post.body) as Map<String, dynamic>;
    expect(sent..remove('promotionId')..remove('endsAt'), {'kind': 'first_rides', 'code': '', 'label': 'Bienvenue sur Ouimoon',
      'discountKind': 'percent', 'discountValue': '50', 'maxDiscountXaf': '1000', 'ridesPerClient': '1', 'maxUses': '',
      'budgetXaf': '200000', 'startsAt': ''});
    expect(find.textContaining('est en ligne et inscrite au journal'), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
    expect(find.textContaining('1\u202f000 F engagés sur 200\u202f000 F'), findsOneWidget);

    await tester.tap(find.text('Suspendre'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Suspendue'), findsOneWidget);
    expect(find.text('Reprendre'), findsOneWidget);

    await tester.tap(find.text('Arrêter'));
    await tester.pumpAndSettle();
    expect(find.text('Arrêter cette offre ?'), findsOneWidget);
    await tester.tap(find.text('Arrêter l’offre'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Arrêtée'), findsOneWidget);
    expect(find.text('Suspendre'), findsNothing);
    final changes = server.requests.where((r) => r.url.path.endsWith('/changes')).map((r) => jsonDecode(r.body)['action']).toList();
    expect(changes, ['pause', 'end']);
    expect(tester.takeException(), isNull);
  });
}
