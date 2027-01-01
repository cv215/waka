import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/promotions_page.dart';
import 'package:waka_admin/src/shell.dart';
import 'package:waka_admin/src/tasks.dart' show AdminSection;

import 'governance_test.dart' as g;

Map<String, Object?> promotion({String? id, String kind = 'first_rides', String? code, String state = 'active', int spent = 0,
    int budget = 200000, bool mayDecide = false}) => {
  'id': id ?? g.id(), 'kind': kind, 'code': code, 'label': kind == 'code' ? 'Code de lancement' : 'Bienvenue sur Ouimoon',
  'discountKind': 'percent', 'discountValue': 50, 'maxDiscountXaf': 1000, 'ridesPerClient': 1, 'maxUses': null, 'budgetXaf': budget,
  'spentXaf': spent, 'uses': spent == 0 ? 0 : 3, 'startsAt': '2026-12-01T08:00:00Z', 'endsAt': '2099-01-04T22:59:00Z', 'state': state,
  'createdAt': '2026-12-05T08:00:00Z', 'createdBy': 'Marketing (responsable)',
  'decidedBy': state == 'pending' ? null : 'Finances (responsable)', 'decidedAt': state == 'pending' ? null : '2026-12-05T09:00:00Z',
  'mayDecide': mayDecide,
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
      promotion(mayDecide: true),
      {...promotion(state: 'pending'), 'decidedAt': '2026-12-05T09:00:00Z'},
      {...promotion(state: 'refused'), 'decidedAt': null},
      {...promotion(), 'createdBy': 12},
      {...promotion()}..remove('mayDecide'),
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
    await tester.tap(find.text('Demander l’accord'));
    await tester.pump();
    expect(find.text('Le pourcentage va de 1 à 100.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Réduction'), '50');
    await tester.enterText(find.widgetWithText(TextField, 'Budget total payé par Ouimoon'), '500001');
    await tester.tap(find.text('Demander l’accord'));
    await tester.pump();
    expect(find.text('Le budget va de 1 000 à 500 000\u00a0F.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Budget total payé par Ouimoon'), '200000');
    await tester.tap(find.text('Demander l’accord'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    final post = server.requests.lastWhere((r) => r.method == 'POST' && r.url.path == '/api/v1/admin/promotions');
    final sent = jsonDecode(post.body) as Map<String, dynamic>;
    expect(sent..remove('promotionId')..remove('endsAt'), {'kind': 'first_rides', 'code': '', 'label': 'Bienvenue sur Ouimoon',
      'discountKind': 'percent', 'discountValue': '50', 'maxDiscountXaf': '1000', 'ridesPerClient': '1', 'maxUses': '',
      'budgetXaf': '200000', 'startsAt': ''});
    expect(find.textContaining('est en ligne et inscrite au journal'), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
    expect(find.textContaining('1\u202f000\u00a0F engagés sur 200\u202f000\u00a0F'), findsOneWidget);

    await tester.tap(find.text('Suspendre'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Suspendue'), findsOneWidget);
    expect(find.text('Reprendre'), findsOneWidget);

    await tester.tap(find.text('Arrêter'));
    await tester.pumpAndSettle();
    expect(find.text('Arrêter cette offre\u00a0?'), findsOneWidget);
    await tester.tap(find.text('Arrêter l’offre'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Arrêtée'), findsOneWidget);
    expect(find.text('Suspendre'), findsNothing);
    final changes = server.requests.where((r) => r.url.path.endsWith('/changes')).map((r) => jsonDecode(r.body)['action']).toList();
    expect(changes, ['pause', 'end']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('une offre en attente s’accorde ou se refuse, seulement par qui en a le droit', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    Future<void> settle() async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
    }
    final (server, s, _) = (await tester.runAsync(() => g.ready(['FINANCE', 'PROMOTION_APPROVAL', 'TEAM'])))!;
    expect(s.canManagePromotions, isFalse);
    expect(sectionsFor(s), contains(AdminSection.promotions));
    final first = promotion(state: 'pending', mayDecide: true), second = promotion(state: 'pending', mayDecide: true);
    final firstId = first['id'] as String, secondId = second['id'] as String;
    server.on('GET /api/v1/admin/promotions', (_) => g.json(200, [first, second]));
    server.on('POST /api/v1/admin/promotions/$firstId/decisions', (_) => g.json(200, promotion(id: firstId)));
    server.on('GET /api/v1/admin/promotions', (_) => g.json(200, [second, promotion(id: firstId)]));
    server.on('POST /api/v1/admin/promotions/$secondId/decisions', (_) => g.json(200, promotion(id: secondId, state: 'refused')));
    server.on('GET /api/v1/admin/promotions', (_) => g.json(200, [promotion(id: firstId), promotion(id: secondId, state: 'refused')]));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PromotionsPage(session: s))));
    await settle();
    expect(find.text('Nouvelle offre'), findsNothing);
    expect(find.text('En attente d’accord'), findsNWidgets(2));
    expect(find.text('Budget demandé : 200\u202f000\u00a0F au plus'), findsNWidgets(2));
    await tester.tap(find.text('Accorder').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('commencera tout de suite'), findsOneWidget);
    await tester.tap(find.text('Accorder l’offre'));
    await settle();
    expect(find.text('Offre accordée.'), findsOneWidget);
    expect(find.text('Créée par : Marketing (responsable) · accordée par : Finances (responsable)'), findsOneWidget);
    expect(find.text('Suspendre'), findsNothing, reason: 'accorder n’est pas gérer');
    await tester.tap(find.text('Refuser'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Refuser l’offre'));
    await settle();
    expect(find.text('Refusée'), findsOneWidget);
    expect(find.text('Accorder'), findsNothing);
    expect(server.requests.where((r) => r.url.path.endsWith('/decisions')).map((r) => jsonDecode(r.body)['decision']).toList(), ['accept', 'refuse']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('petit téléphone : le code d’une offre reste entier, sur une seule ligne', (tester) async {
    tester.view.physicalSize = const Size(320, 1400); // « Remise du mois » comes first on this page
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['PROMOTION_APPROVAL'])))!;
    server.on('GET /api/v1/admin/promotions', (_) => g.json(200, [{...promotion(state: 'pending', kind: 'code', code: 'NOEL2026', mayDecide: true),
          'startsAt': '2100-01-01T11:00:00Z', 'endsAt': '2100-02-01T11:00:00Z'}]));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PromotionsPage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.text('Code NOEL2026')).height, lessThan(30));
    // Une offre prévue pour plus tard ne commence pas « tout de suite » : la date est dite avant d’accorder.
    await tester.ensureVisible(find.text('Accorder'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Accorder'));
    await tester.pumpAndSettle();
    expect(find.textContaining('commencera le 01/01/2100.'), findsOneWidget);
    expect(find.textContaining('tout de suite'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('activée à l’instant sur un téléphone en retard : « Active », jamais « Programmée », et deux boutons de même hauteur', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['PROMOTIONS'])))!;
    // The server's clock is ahead of this device's: « at once » is the same instant as the creation.
    final now = {...promotion(), 'startsAt': '2098-01-01T08:00:00.123456Z', 'createdAt': '2098-01-01T08:00:00.123456Z'};
    final later = {...promotion(), 'startsAt': '2098-01-02T08:00:00Z'};
    server.on('GET /api/v1/admin/promotions', (_) => g.json(200, [now]));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: PromotionsPage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect((find.text('Active').evaluate().length, find.text('Programmée').evaluate().length), (1, 0));
    final pause = tester.getRect(find.ancestor(of: find.text('Suspendre'), matching: find.bySubtype<ButtonStyleButton>()));
    final end = tester.getRect(find.ancestor(of: find.text('Arrêter'), matching: find.bySubtype<ButtonStyleButton>()));
    expect((pause.top, pause.height), (end.top, end.height));
    expect(PromotionView.parse(now).scheduled(DateTime.utc(2027)), isFalse);
    expect(PromotionView.parse(later).scheduled(DateTime.utc(2027)), isTrue);
    expect(PromotionView.parse(later).scheduled(DateTime.utc(2098, 1, 3)), isFalse);
  });

  testWidgets('celui qui crée une offre en attente peut seulement la retirer', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['PROMOTIONS'])))!;
    server.on('GET /api/v1/admin/promotions', (_) => g.json(200, [promotion(state: 'pending')]));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PromotionsPage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Retirer'), findsOneWidget);
    for (final absent in ['Accorder', 'Refuser', 'Suspendre', 'Reprendre']) {
      expect(find.text(absent), findsNothing, reason: absent);
    }
  });

  Map<String, Object?> referred({String state = 'active', int spent = 0, bool mayDecide = false, String? id}) => {
    ...promotion(id: id, kind: 'referred', state: state, spent: spent, budget: 50000, mayDecide: mayDecide), 'label': 'Offre des filleuls',
    'discountKind': 'amount', 'discountValue': 50, 'maxDiscountXaf': 50, 'ridesPerClient': 5};

  test('offre des filleuls : un montant fixe, jamais un pourcentage ni un nombre d’utilisations', () {
    expect(PromotionView.parse(referred(spent: 150)).kind, 'referred');
    for (final bad in <Map<String, Object?>>[
      {...referred(), 'discountKind': 'percent'},
      {...referred(), 'maxUses': 0},
      {...referred(), 'maxUses': 100},
      {...referred(), 'code': 'FILLEUL'},
    ]) {
      expect(() => PromotionView.parse(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
  });

  testWidgets('offre des filleuls : éteinte tant que personne ne l’active, puis suspendue et reprise au même endroit', (tester) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    Future<void> settle() async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
    }
    final (server, s, _) = (await tester.runAsync(() => g.ready(['PROMOTIONS'])))!;
    final running = referred(), id = running['id'] as String;
    server.on('GET /api/v1/admin/promotions', (_) => g.json(200, []));
    server.on('POST /api/v1/admin/promotions', (_) => g.json(200, running));
    server.on('GET /api/v1/admin/promotions', (_) => g.json(200, [running]));
    server.on('POST /api/v1/admin/promotions/$id/changes', (_) => g.json(200, {...running, 'state': 'paused'}));
    server.on('GET /api/v1/admin/promotions', (_) => g.json(200, [{...running, 'state': 'paused'}]));
    server.on('POST /api/v1/admin/promotions/$id/changes', (_) => g.json(200, {...running, 'state': 'ended'}));
    server.on('GET /api/v1/admin/promotions', (_) => g.json(200, [{...running, 'state': 'ended'}]));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PromotionsPage(session: s))));
    await settle();
    expect(find.text('Éteinte'), findsOneWidget);
    expect(server.requests.where((r) => r.method == 'POST' && r.url.path.contains('promotions')), isEmpty, reason: 'rien ne s’allume tout seul');

    await tester.tap(find.text('Activer'));
    await tester.pumpAndSettle();
    expect(find.text('Activer l’offre des filleuls'), findsOneWidget);
    expect(find.textContaining('Reste à 50\u00a0F'), findsOneWidget);
    expect(find.text('Pourcentage'), findsNothing);
    final budget = find.widgetWithText(TextField, 'Budget total payé par Ouimoon'), rides = find.widgetWithText(TextField, 'Courses par client');
    await tester.enterText(find.widgetWithText(TextField, 'Réduction par course'), '300');
    await tester.enterText(budget, '1000');
    await tester.tap(find.text('Demander l’accord'));
    await tester.pump();
    expect(find.text('Le budget doit couvrir au moins un filleul\u00a0: 1\u202f500\u00a0F.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Réduction par course'), '50');
    await tester.enterText(budget, '50000');
    expect(tester.widget<TextField>(rides).controller!.text, '5');
    await tester.tap(find.text('Demander l’accord'));
    await settle();
    final post = server.requests.lastWhere((r) => r.method == 'POST' && r.url.path == '/api/v1/admin/promotions');
    final sent = jsonDecode(post.body) as Map<String, dynamic>, end = DateTime.parse(sent['endsAt'] as String);
    expect(end.difference(DateTime.now()).inDays, inInclusiveRange(88, 91));
    expect(sent..remove('promotionId')..remove('endsAt'), {'kind': 'referred', 'code': '', 'label': 'Offre des filleuls',
      'discountKind': 'amount', 'discountValue': '50', 'maxDiscountXaf': '50', 'ridesPerClient': '5', 'maxUses': '',
      'budgetXaf': '50000', 'startsAt': ''});
    expect(find.text('Éteinte'), findsNothing);
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('Filleuls · premières courses en ville'), findsOneWidget);
    expect(find.text('Aucune autre offre'), findsOneWidget, reason: 'elle n’est pas répétée dans « Toutes les offres »');

    await tester.tap(find.text('Suspendre'));
    await settle();
    expect(find.text('Suspendue'), findsOneWidget);
    expect(find.text('Activer'), findsNothing, reason: 'on reprend celle qui est suspendue, on n’en crée pas une deuxième');
    await tester.tap(find.text('Arrêter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Arrêter l’offre'));
    await settle();
    expect(find.text('Éteinte'), findsOneWidget);
    expect(find.text('Arrêtée'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('offre des filleuls : petit téléphone, et aucun bouton pour qui n’a pas le droit', (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    Future<void> open(List<String> rights) async {
      final (server, s, _) = (await tester.runAsync(() => g.ready(rights)))!;
      server.on('GET /api/v1/admin/promotions', (_) => g.json(200, []));
      await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: Scaffold(body: PromotionsPage(session: s))));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Éteinte'), 200, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
    }
    await open(['PROMOTION_APPROVAL']);
    expect(find.text('Activer'), findsNothing);
    await open(['PROMOTIONS']);
    await tester.ensureVisible(find.text('Activer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Activer'));
    await tester.pumpAndSettle();
    expect(find.text('Activer l’offre des filleuls'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
