import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/finance_page.dart';
import 'package:waka_admin/src/models.dart';

import 'governance_test.dart' as g;

Map<String, Object?> overview({int credit = 5000, int revenue = 125, int promotions = 0}) => {
  'creditXaf': credit, 'earningsXaf': 900, 'heldXaf': 0, 'payoutsInFlightXaf': 0, 'revenueXaf': revenue, 'promotionsXaf': promotions,
  'expectedAtProviderXaf': credit + 900 + revenue + promotions, 'openCases': 1, 'at': g.now(),
};

Map<String, Object?> balance({int available = 10000, int reference = 100000, bool frozen = false, bool fresh = true,
    String provider = 'saspay'}) {
  final percent = reference == 0 ? null : (available * 100 ~/ reference).clamp(0, 999);
  return {
    'provider': provider, 'supported': true, 'fresh': fresh, 'availableXaf': available, 'pendingXaf': 1500, 'frozenXaf': 0,
    'frozen': frozen, 'referenceXaf': reference, 'referenceAt': reference == 0 ? null : g.now(), 'readAt': g.now(),
    'percent': percent, 'low': frozen || (reference > 0 && available * 100 < reference * 20),
  };
}

Future<Server> _open(WidgetTester tester, List<Map<String, Object?>> balances) async {
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (server, s, _) = (await tester.runAsync(() => g.ready(['FINANCE'])))!;
  server.on('GET /api/v1/admin/finance/overview', (_) => g.json(200, overview()));
  server.on('GET /api/v1/admin/finance/cases', (_) => g.json(200, []));
  server.on('GET /api/v1/admin/refunds', (_) => g.json(200, []));
  for (final b in balances) {
    server.on('GET /api/v1/admin/finance/provider-balance', (_) => g.json(200, b));
  }
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: FinancePage(session: s))));
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
  return server;
}

typedef Server = g.Server;

void main() {
  test('jauge : lecture stricte, des chiffres qui ne tombent pas juste sont refusés', () {
    final b = ProviderBalance.parse(balance());
    expect((b.percent, b.low, b.availableXaf), (10, true, 10000));
    expect(ProviderBalance.parse(balance(available: 20000)).low, isFalse, reason: 'exactement 20 % : pas encore d’alerte');
    expect(ProviderBalance.parse(balance(available: 19999)).low, isTrue);
    expect(ProviderBalance.parse(balance(available: 0, reference: 0)).percent, isNull);
    expect(ProviderBalance.parse({'provider': 'none', 'supported': false, 'fresh': false, 'availableXaf': null, 'pendingXaf': null,
      'frozenXaf': null, 'frozen': false, 'referenceXaf': 0, 'referenceAt': null, 'readAt': null, 'percent': null, 'low': false}).supported,
        isFalse);
    for (final bad in <Map<String, Object?>>[
      {...balance(), 'percent': 50},
      {...balance(), 'low': false},
      {...balance(), 'availableXaf': -1},
      {...balance(), 'availableXaf': null},
      {...balance(), 'referenceAt': null},
      {...balance(), 'provider': 'Sas Pay'},
      {...balance(), 'supported': false},
      {...balance(), 'apiKey': 'x'},
      {...balance(frozen: true), 'low': false},
    ]) {
      expect(() => ProviderBalance.parse(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
  });

  testWidgets('jauge : sous 20 % du départ, une alerte ; repartir du solde actuel demande un motif', (tester) async {
    final server = await _open(tester, [balance(), balance(available: 10000, reference: 10000)]);
    server.on('POST /api/v1/admin/finance/provider-balance/resets', (_) => g.json(200, balance(available: 10000, reference: 10000)));
    expect(find.text('Solde chez SasPay'), findsOneWidget);
    expect(find.text('10\u202f000\u00a0F disponibles sur 100\u202f000\u00a0F au départ (10 %)'), findsOneWidget);
    expect(find.textContaining('Il reste moins de 20 % du solde de départ'), findsOneWidget);
    expect(find.textContaining('le registre Ouimoon attend 6\u202f025\u00a0F'), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
    expect(bar.value, closeTo(0.1, 1e-9));
    await tester.tap(find.text('Repartir du solde actuel'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Motif (code en majuscules)'), 'recharge');
    await tester.tap(find.text('Repartir de ce solde'));
    await tester.pump();
    expect(find.textContaining('Motif en majuscules'), findsOneWidget);
    expect(server.requests.where((r) => r.url.path.endsWith('/resets')), isEmpty);
    await tester.enterText(find.widgetWithText(TextField, 'Motif (code en majuscules)'), 'PROVIDER_TOPPED_UP');
    await tester.tap(find.text('Repartir de ce solde'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    final post = server.requests.lastWhere((r) => r.url.path.endsWith('/resets'));
    expect(jsonDecode(post.body), {'reasonCode': 'PROVIDER_TOPPED_UP'});
    expect(post.headers['X-Waka-Admin-Session'], g.adminToken);
    expect(find.text('Nouveau départ enregistré et inscrit au journal.'), findsOneWidget);
    expect(find.textContaining('(100 %)'), findsOneWidget);
    expect(find.textContaining('Il reste moins de 20 %'), findsNothing);
  });

  testWidgets('jauge : compte bloqué, prestataire muet ou sans solde, chaque cas dit ce qui se passe', (tester) async {
    await _open(tester, [balance(available: 90000, frozen: true, fresh: false)]);
    expect(find.textContaining('Le prestataire bloque ce compte'), findsOneWidget);
    expect(find.textContaining('chiffres de la dernière lecture'), findsOneWidget);
    expect(find.text('Repartir du solde actuel'), findsNothing, reason: 'jamais un nouveau départ sur une vieille lecture');
  });

  testWidgets('jauge : un prestataire qui ne donne pas son solde', (tester) async {
    await _open(tester, [{'provider': 'campay', 'supported': false, 'fresh': false, 'availableXaf': null, 'pendingXaf': null,
      'frozenXaf': null, 'frozen': false, 'referenceXaf': 0, 'referenceAt': null, 'readAt': null, 'percent': null, 'low': false}]);
    expect(find.text('Solde chez CamPay'), findsOneWidget);
    expect(find.textContaining('ne donne pas son solde'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('jauge : une erreur du solde ne cache ni le registre ni les cas à régler', (tester) async {
    await _open(tester, []);
    expect(find.text('6\u202f025\u00a0F'), findsOneWidget);
    expect(find.text('Rien à régler.'), findsOneWidget);
  });

  test('lecture stricte : un total qui ne tombe pas juste est refusé', () {
    expect(FinanceOverview.parse(overview()).expectedAtProviderXaf, 6025);
    expect(() => FinanceOverview.parse({...overview(), 'expectedAtProviderXaf': 6000}), throwsA(isA<ResponseShapeError>()));
    expect(FinanceOverview.parse(overview(promotions: -300)).expectedAtProviderXaf, 5725, reason: 'K43 : les offres payées par Ouimoon comptent');
    expect(() => FinanceOverview.parse(overview(promotions: 300)), throwsA(isA<ResponseShapeError>()));
    expect(() => FinanceCase.parse({'kind': 'payment', 'id': g.id(), 'state': 'review', 'method': 'cm.mtn', 'amountXaf': 1000,
      'createdAt': g.now(), 'phone': '+237670000000'}), throwsA(isA<ResponseShapeError>()));
  });

  testWidgets('finance : un paiement au montant inexact est réglé avec le montant reçu et un motif', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['FINANCE'])))!;
    final payment = g.id();
    Map<String, Object?> item(String state) =>
        {'kind': 'payment', 'id': payment, 'state': state, 'method': 'cm.mtn', 'amountXaf': 1000, 'createdAt': g.now()};
    server.on('GET /api/v1/admin/finance/overview', (_) => g.json(200, overview()));
    server.on('GET /api/v1/admin/finance/cases', (_) => g.json(200, [item('review')]));
    server.on('POST /api/v1/admin/payments/$payment/resolutions', (_) => g.json(200, item('succeeded')));
    server.on('GET /api/v1/admin/finance/overview', (_) => g.json(200, overview(credit: 5999)));
    server.on('GET /api/v1/admin/finance/cases', (_) => g.json(200, []));
    server.on('GET /api/v1/admin/refunds', (_) => g.json(200, []));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: FinancePage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('6\u202f025\u00a0F'), findsOneWidget);
    expect(find.textContaining('Paiement · 1\u202f000\u00a0F · MTN · à vérifier'), findsOneWidget);
    await tester.tap(find.text('Régler'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Montant réellement reçu (F)'), '1001');
    await tester.tap(find.text('Enregistrer'));
    await tester.pump();
    expect(find.text('Montant entre 1 et 1\u202f000\u00a0F.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Montant réellement reçu (F)'), '999');
    await tester.tap(find.text('Enregistrer'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    final post = server.requests.lastWhere((r) => r.url.path.endsWith('/resolutions'));
    expect(jsonDecode(post.body), {'outcome': 'received', 'receivedXaf': '999', 'reasonCode': 'PROVIDER_DASHBOARD_CHECKED'});
    expect(find.text('Décision enregistrée et inscrite au journal.'), findsOneWidget);
    expect(find.text('Rien à régler.'), findsOneWidget);
    expect(find.text('7\u202f024\u00a0F'), findsOneWidget);
  });
}
