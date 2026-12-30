import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:waka_admin/src/admin_api.dart' show ApiProblem;
import 'package:waka_admin/src/finance_page.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/refund_queue.dart';

import 'finance_test.dart' as f;
import 'governance_test.dart' as g;
import 'statistics_test.dart' show nb;

Map<String, Object?> refund({String? id, String kind = 'ride', int amount = 1500, String fault = 'driver', String state = 'pending',
    int paid = 2500, int refunded = 0, int share = 2250, int version = 4}) => {
  'refundId': id ?? g.id(), 'incidentId': g.id(), 'reservationKind': kind, 'reservationId': g.id(), 'amountXaf': amount, 'fault': fault,
  'state': state, 'decidedAt': g.now(), 'decidedReasonCode': 'OBJET_NON_RENDU', 'paidXaf': paid, 'alreadyRefundedXaf': refunded,
  'driverShareXaf': share, 'version': version,
};

/// The server's answer to a credit (or a refusal, with nothing taken), as PersistentIncidentService.RefundOutcome writes it.
Map<String, Object?> outcome(Map<String, Object?> item, {String state = 'approved', int? driver, int? revenue, bool replay = false}) {
  final amount = item['amountXaf']! as int;
  final fromDriver = state == 'rejected' ? 0 : driver ?? (item['fault'] == 'driver' ? amount : 0);
  return {'refundId': item['refundId'], 'state': state, 'amountXaf': amount, 'driverTakenXaf': fromDriver,
    'revenueTakenXaf': state == 'rejected' ? 0 : revenue ?? amount - fromDriver, 'version': (item['version']! as int) + 1,
    'idempotentReplay': replay};
}

/// The finance page with its usual routes, and the refunds lists given in order.
Future<g.Server> _finance(WidgetTester tester, List<List<Map<String, Object?>>> lists, {void Function(g.Server)? routes,
    Size size = const Size(1200, 2400), bool queueOnly = false}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (server, s, _) = (await tester.runAsync(() => g.ready(['FINANCE'])))!;
  server.on('GET /api/v1/admin/finance/overview', (_) => g.json(200, f.overview()));
  server.on('GET /api/v1/admin/finance/cases', (_) => g.json(200, []));
  server.on('GET /api/v1/admin/finance/provider-balance', (_) => g.json(200, f.balance()));
  for (final list in lists) {
    server.on('GET /api/v1/admin/refunds', (_) => g.json(200, list));
  }
  routes?.call(server);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: queueOnly
      ? SingleChildScrollView(padding: const EdgeInsets.all(24), child: RefundQueue(session: s))
      : FinancePage(session: s))));
  await _settle(tester);
  return server;
}

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

/// « Créditer » on the card, then the same button in the confirmation.
Future<void> _credit(WidgetTester tester, String amount) async {
  await tester.ensureVisible(find.widgetWithText(FilledButton, 'Créditer $amount').first);
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, 'Créditer $amount').first);
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(FilledButton, 'Créditer $amount').last);
  await _settle(tester);
}

Iterable<http.Request> _posts(g.Server server, String end) => server.requests.where((r) => r.method == 'POST' && r.url.path.endsWith(end));

void main() {
  test('lecture stricte : ni nom ni téléphone, des montants qui tiennent ensemble, la liste demandée seulement', () {
    final r = RefundItem.parse(refund(amount: 1500, share: 900));
    expect((r.reservationKind, r.fault, r.version, r.fromDriverXaf, r.fromOuimoonXaf, r.creditable), ('ride', 'driver', 4, 900, 600, true));
    expect(RefundItem.parse(refund(fault: 'none')).fromOuimoonXaf, 1500);
    expect(RefundItem.parse(refund(amount: 1000, paid: 2000, refunded: 1500)).creditable, isFalse,
        reason: 'un autre remboursement crédité depuis : il ne reste que 500\u00a0F');
    for (final bad in <Map<String, Object?>>[
      {...refund(), 'clientName': 'Paul Etoa'},
      {...refund(), 'driverPhone': '+237670000000'},
      {...refund()}..remove('version'),
      {...refund(), 'version': '4'},
      refund(fault: 'client'),
      refund(kind: 'taxi'),
      refund(state: 'paid'),
      refund(amount: 0),
      refund(refunded: 2600, paid: 2500),
      refund(share: -1),
      {...refund(), 'decidedReasonCode': 'objet non rendu'},
      {...refund(), 'decidedReasonCode': null},
      refund(version: 0),
      {...refund(), 'settledReasonCode': 'SUPERSEDED'},
      {...refund(state: 'approved'), 'settledReasonCode': 'PREUVE_INSUFFISANTE'},
      {...refund(state: 'rejected'), 'settledReasonCode': 'remplacé'},
    ]) {
      expect(() => RefundItem.parse(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
    expect(() => RefundItem.parseList([refund(state: 'approved')], state: 'pending'), throwsA(isA<ResponseShapeError>()));
    final replaced = RefundItem.parse({...refund(state: 'rejected'), 'settledReasonCode': 'SUPERSEDED'});
    expect((replaced.superseded, replaced.creditable, refundReasonLabel(replaced.settledReasonCode!)),
        (true, false, 'Remplacée par une autre demande sur la même réservation'));
    expect(RefundItem.parse({...refund(state: 'rejected'), 'settledReasonCode': null}).settledReasonCode, isNull);
    expect(RefundItem.parse(refund(state: 'rejected')).superseded, isFalse, reason: 'sans le champ : lu comme avant');
    // Second review (6 December 2026): « payé » is what entered the reservation's hold, 0 when nothing went through
    // Ouimoon. A request decided before may be above it: read, never creditable, so the list still shows.
    for (final (paid, refunded) in [(0, 0), (2500, 0), (2500, 2000)]) {
      final above = RefundItem.parse(refund(amount: 3000, paid: paid, refunded: refunded));
      expect((above.creditable, above.leftXaf), (false, paid - refunded), reason: 'payé $paid, rendu $refunded');
    }
  });

  test('réponse à un crédit : la forme exacte du serveur, des montants qui tiennent ensemble', () {
    final item = refund(amount: 3000, share: 2500);
    final o = RefundOutcome.parse(outcome(item, driver: 2500, revenue: 500));
    expect((o.state, o.amountXaf, o.driverTakenXaf, o.revenueTakenXaf, o.version, o.idempotentReplay),
        ('approved', 3000, 2500, 500, 5, false));
    expect(RefundOutcome.parse(outcome(item, state: 'rejected')).driverTakenXaf, 0);
    for (final bad in <Map<String, Object?>>[
      {...outcome(item), 'clientPhone': '+237670000000'},
      {...outcome(item)}..remove('idempotentReplay'),
      {...outcome(item)}..remove('revenueTakenXaf'),
      {...outcome(item), 'state': 'pending'},
      {...outcome(item), 'idempotentReplay': 'false'},
      {...outcome(item), 'version': 0},
      {...outcome(item), 'amountXaf': '3000'},
      outcome(item, driver: 2500, revenue: 400),
      outcome(item, driver: -100, revenue: 3100),
      {...outcome(item, state: 'rejected'), 'revenueTakenXaf': 3000},
    ]) {
      expect(() => RefundOutcome.parse(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
  });

  test('la liste se lit avec exactement ?state=… : aucun autre paramètre, aucun corps', () async {
    final (server, s, _) = await g.ready(['FINANCE']);
    server.on('GET /api/v1/admin/refunds', (r) => g.json(200, [refund(state: r.url.queryParameters['state']!)]));
    for (final state in ['pending', 'approved', 'rejected']) {
      expect((await s.api.refunds(s.client!, s.clientRef, s.admin!, state)).single.state, state);
      final get = server.requests.last;
      expect((get.method, get.url.path, get.url.query), ('GET', '/api/v1/admin/refunds', 'state=$state'));
      expect(get.url.queryParametersAll.keys, ['state']);
      expect(get.bodyBytes, isEmpty);
      expect(get.headers.containsKey('Content-Type'), isFalse);
      expect(get.headers.containsKey('Idempotency-Key'), isFalse);
    }
    final reads = server.requests.length;
    await expectLater(s.api.refunds(s.client!, s.clientRef, s.admin!, 'superseded'), throwsA(isA<Exception>()));
    expect(server.requests.length, reads, reason: 'un état inconnu ne part jamais au serveur');
  });

  testWidgets('la file liste chaque remboursement et se filtre par état', (tester) async {
    final server = await _finance(tester, [
      [
        refund(amount: 1500, paid: 2500, share: 2250),
        refund(kind: 'voyage', amount: 3000, fault: 'none', paid: 9000, refunded: 1000, share: 8100),
        refund(amount: 1000, paid: 2000, refunded: 1500, share: 1800),
      ],
      [refund(state: 'approved', amount: 800, kind: 'voyage')],
      [],
    ]);
    expect(server.requests.where((r) => r.url.path == '/api/v1/admin/refunds'), hasLength(1),
        reason: 'the totals appearing above the queue must not rebuild it (and lose its idempotency keys)');
    expect(server.requests.firstWhere((r) => r.url.path == '/api/v1/admin/refunds').url.query, 'state=pending');
    expect(find.text('Remboursements à étudier'), findsOneWidget);
    expect(find.text('1\u202f500\u00a0F · Course en ville'), findsOneWidget);
    expect(find.text('3\u202f000\u00a0F · Voyage'), findsOneWidget);
    expect(find.text('En tort : le chauffeur'), findsNWidgets(2));
    expect(find.text('En tort : personne (panne, erreur de Ouimoon)'), findsOneWidget);
    expect(find.text('Payé par le client : 9\u202f000\u00a0F'), findsOneWidget);
    expect(find.text('Déjà rendu : 1\u202f000\u00a0F'), findsOneWidget);
    expect(find.text('Part du chauffeur : 2\u202f250\u00a0F'), findsOneWidget);
    expect(find.textContaining('Motif du service client : OBJET_NON_RENDU · le '), findsNWidgets(3));
    expect(find.textContaining('Il ne reste que 500\u00a0F à rendre au client'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Créditer 1\u202f000\u00a0F')).onPressed, isNull,
        reason: 'au-dessus de ce qui reste à rendre : seulement « Refuser »');
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Créditer 1\u202f500\u00a0F')).onPressed, isNotNull);

    await tester.tap(find.text('Accordés'));
    await _settle(tester);
    expect(server.requests.lastWhere((r) => r.url.path == '/api/v1/admin/refunds').url.query, 'state=approved');
    expect(find.text('800\u00a0F · Voyage'), findsOneWidget);
    expect(find.text('1\u202f500\u00a0F · Course en ville'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Créditer 800\u00a0F'), findsNothing, reason: 'un remboursement accordé est définitif');
    expect(find.widgetWithText(OutlinedButton, 'Refuser'), findsNothing);

    await tester.tap(find.text('Refusés'));
    await _settle(tester);
    expect(server.requests.lastWhere((r) => r.url.path == '/api/v1/admin/refunds').url.query, 'state=rejected');
    expect(find.text('Aucun remboursement refusé.'), findsOneWidget);
  });

  testWidgets('créditer : clé d’idempotence et version envoyées, la même clé après une réponse perdue', (tester) async {
    final id = g.id();
    final item = refund(id: id, amount: 1500, share: 900, version: 4);
    final server = await _finance(tester, [[item], []], routes: (server) {
      server.on('POST /api/v1/admin/refunds/$id/approvals', (_) => throw http.ClientException('connexion perdue'));
      server.on('POST /api/v1/admin/refunds/$id/approvals', (_) => g.json(200, outcome(item, driver: 900, revenue: 600, replay: true)));
    });
    final overviewReads = server.requests.where((r) => r.url.path.endsWith('/finance/overview')).length;
    await _credit(tester, '1\u202f500\u00a0F');
    expect(find.textContaining('Pas de réponse fiable du serveur'), findsOneWidget);
    expect(find.text('1\u202f500\u00a0F · Course en ville'), findsOneWidget, reason: 'rien n’est relu tant que l’issue est inconnue');
    await _credit(tester, '1\u202f500\u00a0F');
    final posts = _posts(server, '/approvals').toList();
    expect(posts, hasLength(2));
    expect(posts.map((p) => jsonDecode(p.body)), everyElement({'expectedVersion': 4}));
    expect(posts.first.headers['Idempotency-Key'], isNotNull);
    expect(posts.last.headers['Idempotency-Key'], posts.first.headers['Idempotency-Key'],
        reason: 'la même clé : le client n’est jamais crédité deux fois');
    expect(posts.last.headers['X-Waka-Admin-Session'], g.adminToken);
    expect(find.text('1\u202f500\u00a0F crédités : 900\u00a0F repris sur les gains du chauffeur, 600\u00a0F payés par Ouimoon. '
        'C’est inscrit au journal.'), findsOneWidget, reason: 'les montants de la réponse du serveur (200 : la même clé rejouée)');
    expect(find.text('Aucun remboursement à étudier.'), findsOneWidget);
    expect(server.requests.where((r) => r.url.path.endsWith('/finance/overview')).length, overviewReads + 1,
        reason: 'les totaux du registre sont relus après un crédit');
  });

  testWidgets('la confirmation dit qui paie : les gains du chauffeur jusqu’à sa part, sinon Ouimoon', (tester) async {
    final server = await _finance(tester, [[
      refund(amount: 1500, share: 2250),
      refund(amount: 2000, share: 900, paid: 4000),
      refund(kind: 'voyage', amount: 3000, fault: 'none', paid: 9000, share: 8100),
    ]]);
    Future<void> open(String amount) async {
      await tester.tap(find.widgetWithText(FilledButton, 'Créditer $amount').first);
      await tester.pumpAndSettle();
      expect(find.text('Créditer $amount ?'), findsOneWidget);
    }
    Future<void> close() async {
      await tester.tap(find.text('Annuler'));
      await tester.pumpAndSettle();
    }

    await open('1\u202f500\u00a0F');
    expect(find.text('Repris sur les gains du chauffeur : 1\u202f500\u00a0F'), findsOneWidget);
    expect(find.textContaining('Payé par Ouimoon'), findsNothing);
    expect(find.text('S’il a déjà tout retiré, ses prochaines courses comblent la différence.'), findsOneWidget);
    await close();

    await open('2\u202f000\u00a0F');
    expect(find.text('Repris sur les gains du chauffeur : 900\u00a0F'), findsOneWidget);
    expect(find.text('Payé par Ouimoon : 1\u202f100\u00a0F'), findsOneWidget);
    expect(find.text('Au-delà de sa part de 900\u00a0F, Ouimoon paie le reste.'), findsOneWidget);
    await close();

    await open('3\u202f000\u00a0F');
    expect(find.text('Payé par Ouimoon : 3\u202f000\u00a0F'), findsOneWidget);
    expect(find.textContaining('Repris sur les gains du chauffeur'), findsNothing);
    expect(find.textContaining('(voyage)'), findsOneWidget);
    await close();
    expect(_posts(server, '/approvals'), isEmpty, reason: '« Annuler » ne crédite rien');
  });

  testWidgets('refuser exige un motif, puis l’envoie avec la version et l’explication', (tester) async {
    final id = g.id();
    final item = refund(id: id, version: 7);
    final server = await _finance(tester, [[item], []], routes: (server) {
      server.on('POST /api/v1/admin/refunds/$id/rejections', (_) => g.json(201, outcome(item, state: 'rejected')));
    });
    await tester.tap(find.widgetWithText(OutlinedButton, 'Refuser'));
    await tester.pumpAndSettle();
    FilledButton refuse() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Refuser'));
    expect(refuse().onPressed, isNull);
    await tester.enterText(find.widgetWithText(TextField, 'Motif du refus (code)'), 'preuve manquante');
    await tester.pump();
    expect(find.textContaining('Majuscules, chiffres et _ seulement'), findsOneWidget);
    expect(refuse().onPressed, isNull);
    await tester.enterText(find.widgetWithText(TextField, 'Motif du refus (code)'), 'PREUVE_INSUFFISANTE');
    await tester.enterText(find.widgetWithText(TextField, 'Explication jointe (facultative)'), 'Le chauffeur a rendu le sac le soir même.');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Refuser'));
    await _settle(tester);
    final post = _posts(server, '/rejections').single;
    expect(post.url.path, '/api/v1/admin/refunds/$id/rejections');
    expect(jsonDecode(post.body), {'expectedVersion': 7, 'reasonCode': 'PREUVE_INSUFFISANTE',
      'text': 'Le chauffeur a rendu le sac le soir même.'});
    expect(post.headers['Idempotency-Key'], isNotNull);
    expect(find.text('Remboursement refusé. C’est inscrit au journal.'), findsOneWidget);
  });

  testWidgets('relecture 7, H1 : explication trop longue, limite de texte de l’incident : dit en français', (tester) async {
    final id = g.id();
    final server = await _finance(tester, [[refund(id: id)]]);
    for (final (code, expected) in [
      ('TEXT_TOO_LONG', 'Explication trop longue : 1${nb}000 caractères au plus (moins avec des émojis). Rien n’est enregistré : '
          'raccourcis-la, ou refuse sans explication.'),
      ('MESSAGE_LIMIT_REACHED', 'Cet incident a atteint sa limite de texte : rien n’est enregistré. Refuse sans explication ; le '
          'client lira « Remboursement refusé par la finance. »'),
    ]) {
      server.routes['POST /api/v1/admin/refunds/$id/rejections'] = [(_) => g.problem(422, code)];
      await tester.tap(find.widgetWithText(OutlinedButton, 'Refuser'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Motif du refus (code)'), 'PREUVE_INSUFFISANTE');
      await tester.enterText(find.widgetWithText(TextField, 'Explication jointe (facultative)'), 'Le chauffeur a rendu le sac.');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Refuser'));
      await _settle(tester);
      expect(find.text(expected), findsOneWidget, reason: code);
      expect(find.text('Remboursement refusé. C’est inscrit au journal.'), findsNothing, reason: code);
      expect(find.textContaining(code), findsNothing, reason: 'jamais le code brut du serveur');
    }
    expect(_posts(server, '/rejections'), hasLength(2));
  });

  testWidgets('chaque refus du serveur a son message en français ; la liste est relue quand elle a changé', (tester) async {
    final id = g.id();
    final codes = {
      'CONFLICT_OF_INTEREST': (403, 'Tu as pris part à ce dossier : un autre agent doit le traiter.', false),
      'ALREADY_DECIDED': (409, 'Cette demande a déjà été traitée. La liste vient d’être relue.', true),
      'VERSION_CONFLICT': (409, 'Cette demande a changé depuis ta lecture. La liste vient d’être relue : vérifie-la avant de décider.', true),
      'REFUND_TOO_HIGH': (422, 'Ce montant dépasse ce qui reste à rendre au client : une partie lui a déjà été remboursée. '
          'Refuse la demande avec un motif.', true),
      'RESERVATION_NOT_ENDED': (409, 'Le trajet n’est pas encore terminé : rien n’est crédité. La demande reste à étudier jusqu’à sa fin.',
          false),
      'ACCOUNT_NOT_ACTIVE': (409, 'Le compte du client n’est pas actif (fermé, suspendu ou en cours de suppression) : rien n’est '
          'crédité. Laisse la demande à étudier s’il peut redevenir actif, ou refuse-la avec un motif.', false),
      'DRIVER_NOT_ACTIVE': (409, 'Le compte du chauffeur en tort n’est pas actif : rien ne peut être repris sur ses gains, rien n’est '
          'crédité. Refuse la demande avec un motif et préviens le service client : avec « Personne » en tort, c’est Ouimoon qui paie.',
          false),
    };
    final server = await _finance(tester, [[refund(id: id)]], routes: (server) {
      for (final e in codes.entries) {
        server.on('POST /api/v1/admin/refunds/$id/approvals', (_) => g.problem(e.value.$1, e.key));
      }
    });
    int reads() => server.requests.where((r) => r.url.path == '/api/v1/admin/refunds').length;
    for (final e in codes.entries) {
      final before = reads();
      await _credit(tester, '1\u202f500\u00a0F');
      expect(find.text(e.value.$2), findsOneWidget, reason: e.key);
      expect(reads(), before + (e.value.$3 ? 1 : 0), reason: '${e.key} : liste relue ou non');
    }
    expect(_posts(server, '/approvals'), hasLength(codes.length));
    expect(find.widgetWithText(FilledButton, 'Créditer 1\u202f500\u00a0F'), findsOneWidget,
        reason: 'trajet pas encore fini, compte inactif : la demande reste à étudier et pourra être créditée plus tard');
    expect(find.textContaining('NOT_ACTIVE'), findsNothing, reason: 'jamais le code brut du serveur');
  });

  testWidgets('remplacé par une nouvelle décision : libellé en clair, ni « Créditer » ni « Refuser »', (tester) async {
    await _finance(tester, [
      [],
      [
        {...refund(state: 'rejected', amount: 1200), 'settledReasonCode': 'SUPERSEDED'},
        {...refund(state: 'rejected', amount: 700, kind: 'voyage'), 'settledReasonCode': 'PREUVE_INSUFFISANTE'},
      ],
    ]);
    expect(find.text('Aucun remboursement à étudier.'), findsOneWidget);
    await tester.tap(find.text('Refusés'));
    await _settle(tester);
    expect(find.text('1\u202f200\u00a0F · Course en ville'), findsOneWidget);
    expect(find.text('Remplacée par une autre demande sur la même réservation'), findsOneWidget);
    expect(find.text('Motif du refus : PREUVE_INSUFFISANTE'), findsOneWidget);
    expect(find.textContaining('SUPERSEDED'), findsNothing, reason: 'jamais le code brut du serveur');
    expect(find.textContaining('Créditer'), findsNothing);
    expect(find.widgetWithText(OutlinedButton, 'Refuser'), findsNothing);
  });

  testWidgets('après un crédit : qui a payé, d’après la réponse du serveur', (tester) async {
    final driverOnly = g.id(), ouimoonOnly = g.id();
    final first = refund(id: driverOnly, amount: 2000, share: 2250), second = refund(id: ouimoonOnly, amount: 1, fault: 'none');
    await _finance(tester, [[first, second], [second], []], routes: (server) {
      server.on('POST /api/v1/admin/refunds/$driverOnly/approvals', (_) => g.json(201, outcome(first)));
      server.on('POST /api/v1/admin/refunds/$ouimoonOnly/approvals', (_) => g.json(201, outcome(second)));
    });
    await _credit(tester, '2\u202f000\u00a0F');
    expect(find.text('2\u202f000\u00a0F crédités : 2\u202f000\u00a0F repris sur les gains du chauffeur. C’est inscrit au journal.'), findsOneWidget);
    await _credit(tester, '1\u00a0F');
    expect(find.text('1\u00a0F crédité : 1\u00a0F payé par Ouimoon. C’est inscrit au journal.'), findsOneWidget);
  });

  testWidgets('une réponse de crédit qui ne correspond pas : issue inconnue, la même clé au nouvel essai', (tester) async {
    final id = g.id();
    final item = refund(id: id, amount: 1500, fault: 'none');
    final server = await _finance(tester, [[item]], routes: (server) {
      server.on('POST /api/v1/admin/refunds/$id/approvals', (_) => g.json(201, outcome(item, driver: 1500, revenue: 0)));
      server.on('POST /api/v1/admin/refunds/$id/approvals', (_) => g.json(201, {...outcome(item), 'refundId': g.id()}));
      server.on('POST /api/v1/admin/refunds/$id/approvals', (_) => g.json(201, {...item, 'state': 'approved'}));
    });
    for (var attempt = 0; attempt < 3; attempt++) {
      await _credit(tester, '1\u202f500\u00a0F');
      expect(find.textContaining('Pas de réponse fiable du serveur'), findsOneWidget, reason: 'essai $attempt');
    }
    final keys = _posts(server, '/approvals').map((p) => p.headers['Idempotency-Key']).toSet();
    expect(keys, hasLength(1), reason: 'personne en tort : rien ne peut être repris au chauffeur ; la même clé partout');
    expect(server.requests.where((r) => r.url.path == '/api/v1/admin/refunds'), hasLength(1));
  });

  testWidgets('refuser : SUPERSEDED est réservé au serveur', (tester) async {
    final server = await _finance(tester, [[refund()]]);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Refuser'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Motif du refus (code)'), 'SUPERSEDED');
    await tester.pump();
    expect(find.text('Ce code est réservé à Ouimoon. Choisis-en un autre.'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Refuser')).onPressed, isNull);
    expect(_posts(server, '/rejections'), isEmpty);
  });

  testWidgets('rien payé via Ouimoon, ou tout déjà rendu : la demande ne se crédite pas, elle se refuse', (tester) async {
    final server = await _finance(tester, [[
      refund(amount: 800, paid: 0, share: 0),
      refund(kind: 'voyage', amount: 900, paid: 900, refunded: 900, share: 810),
    ]]);
    expect(find.text('Payé par le client : 0\u00a0F'), findsOneWidget);
    expect(find.text('Le client n’a rien payé via Ouimoon pour cette réservation : rien ne peut être crédité. '
        'Refuse la demande avec un motif.'), findsOneWidget);
    expect(find.text('Tout ce que le client a payé lui a déjà été rendu : ce montant ne peut plus être crédité. '
        'Refuse la demande avec un motif.'), findsOneWidget);
    expect(find.textContaining('Il ne reste que 0\u00a0F'), findsNothing);
    for (final amount in ['800\u00a0F', '900\u00a0F']) {
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Créditer $amount')).onPressed, isNull, reason: amount);
    }
    expect(tester.widgetList<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Refuser')).map((b) => b.onPressed != null),
        [true, true]);
    expect(_posts(server, '/approvals'), isEmpty);
  });

  test('SUPERSEDED jamais envoyé ; un 422 INVALID_REQUEST dit que le code est réservé', () async {
    final (server, s, _) = await g.ready(['FINANCE']);
    final item = RefundItem.parse(refund());
    final before = server.requests.length;
    await expectLater(s.api.rejectRefund(s.client!, s.clientRef, s.admin!, g.id(), item, 'SUPERSEDED', null),
        throwsA(isA<ApiProblem>().having((p) => p.status, 'status', 400)));
    expect(server.requests.length, before, reason: 'le code réservé au serveur ne part jamais');
    expect(refundMessageFor(const ApiProblem(422, 'INVALID_REQUEST')), 'Ce code est réservé à Ouimoon. Choisis-en un autre.');
    expect(refundMessageFor(const ApiProblem(400, 'INVALID_REQUEST')), 'Demande refusée : vérifie les informations saisies.');
  });

  testWidgets('la file et sa confirmation restent lisibles sur un téléphone de 360 px', (tester) async {
    await _finance(tester, [[
      refund(amount: 1250000, paid: 1500000, share: 1350000),
      refund(kind: 'voyage', amount: 1000, paid: 2000, refunded: 1500, fault: 'none'),
    ]], size: const Size(360, 740), queueOnly: true);
    expect(find.text('1\u202f250\u202f000\u00a0F · Course en ville'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'rien ne déborde sur un Android de 360 px');
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Créditer 1\u202f250\u202f000\u00a0F'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Créditer 1\u202f250\u202f000\u00a0F'));
    await tester.pumpAndSettle();
    expect(find.text('Repris sur les gains du chauffeur : 1\u202f250\u202f000\u00a0F'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
