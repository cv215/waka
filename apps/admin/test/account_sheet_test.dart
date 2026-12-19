import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:waka_admin/src/account_sheet.dart';
import 'package:waka_admin/src/admin_api.dart' show ApiProblem;
import 'package:waka_admin/src/agent_session.dart' show messageFor;
import 'package:waka_admin/src/assistance_pages.dart';
import 'package:waka_admin/src/models.dart';

import 'governance_test.dart' as g;

/// Founder, 19 December 2026 (« Les 4 corrections »): the sheet of an account, « Suspendre le compte » and « Lever la
/// suspension » for the assistance.
const reason = 'Plaintes répétées de passagers à Kribi, à vérifier avec lui';
const liftReason = 'Vérifié avec Paul Etoa au téléphone';

Map<String, Object?> decision(String action, String text, {String by = 'Service client'}) =>
    {'action': action, 'at': '2026-12-19T20:15:00.123456Z', 'by': by, 'reason': text};

Map<String, Object?> sheetJson(String account, {String state = 'active', String? blockedBy, bool team = false,
    List<Map<String, Object?>> history = const [], int rides = 1}) => {
  'accountId': account, 'state': state, 'driver': true, 'team': team,
  'suspension': state == 'suspended' && history.isNotEmpty && history.first['action'] == 'suspend' ? history.first : null,
  'engagements': {'rides': rides, 'voyages': 0, 'payments': 0}, 'blockedBy': blockedBy, 'history': history,
};

void main() {
  test('lecture stricte de la fiche : états, raisons et suspension en vigueur cohérents', () {
    final account = g.id();
    final suspended = AccountSheet.parse(sheetJson(account, state: 'suspended', history: [decision('suspend', reason)]));
    expect(suspended.suspended, isTrue);
    expect(suspended.suspension!.reason, reason);
    expect(suspended.suspension!.at, DateTime.utc(2026, 12, 19, 20, 15, 0, 123, 456));
    expect(AccountSheet.parse(sheetJson(account, blockedBy: 'SELF')).mayDecide, isFalse);
    expect(AccountSheet.parse(sheetJson(account, state: 'closing')).mayDecide, isFalse);
    final good = sheetJson(account, state: 'suspended', history: [decision('suspend', reason)]);
    for (final wrong in <Map<String, Object?>>[
      {...good, 'email': 'paul.etoa@gmail.com'},
      {...good, 'state': 'banned'},
      {...good, 'blockedBy': 'NOBODY'},
      {...good, 'suspension': null},
      {...sheetJson(account), 'suspension': decision('suspend', reason)},
      {...good, 'engagements': {'rides': -1, 'voyages': 0, 'payments': 0}},
      {...good, 'history': [decision('ban', reason)]},
      {...good, 'history': [decision('suspend', 'é' * 301)]},
      {...good, 'history': [{...decision('suspend', reason), 'at': '2026-12-19T20:15:00'}]},
      {...good, 'accountId': account.toUpperCase()},
    ]) {
      expect(() => AccountSheet.parse(wrong), throwsA(isA<ResponseShapeError>()), reason: '$wrong');
    }
  });

  test('client : la fiche d’un autre compte que celui demandé est refusée, le motif est borné avant tout envoi', () async {
    final (server, s, _) = await g.ready(['ASSISTANCE']);
    final asked = g.id();
    server.on('GET /api/v1/admin/accounts/$asked', (_) => g.json(200, sheetJson(g.id())));
    await expectLater(s.api.accountSheet(s.client!, s.clientRef, s.admin!, asked), throwsA(isA<ResponseShapeError>()));
    final before = server.requests.length;
    for (final bad in ['', '   ', 'é' * 301]) {
      await expectLater(s.api.decideSuspension(s.client!, s.clientRef, s.admin!, asked, g.id(), bad, lift: false),
          throwsA(isA<ApiProblem>().having((p) => p.code, 'code', 'REASON_INVALID')));
    }
    expect(server.requests.length, before, reason: 'nothing is sent with a reason the server would refuse');
  });

  testWidgets('suspendre avec un motif et une confirmation, réessayer après une coupure avec la même clé, puis lever',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    final account = g.id();
    final suspendedHistory = [decision('suspend', reason)];
    server.on('GET /api/v1/admin/accounts/$account', (_) => g.json(200, sheetJson(account)));
    server.on('POST /api/v1/admin/accounts/$account/suspensions', (_) => throw http.ClientException('coupure'));
    server.on('POST /api/v1/admin/accounts/$account/suspensions',
        (_) => g.json(200, sheetJson(account, state: 'suspended', history: suspendedHistory)));
    server.on('POST /api/v1/admin/accounts/$account/suspension-lifts', (_) => g.json(200,
        sheetJson(account, history: [decision('lift', liftReason), ...suspendedHistory])));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ListView(children: [AccountSheetCard(session: s)]))));

    Future<void> settle() async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
    }
    // Pasted from « Mon identifiant »: upper case, spaces and invisible break marks are cleaned before it is sent.
    await tester.enterText(find.widgetWithText(TextField, 'Identifiant du compte'), ' ${account.toUpperCase().replaceAll('-', '-​')} ');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Afficher la fiche'));
    await settle();
    expect(server.requests.last.url.path, '/api/v1/admin/accounts/$account');
    expect(find.text('Actif'), findsOneWidget);
    expect(find.text('Chauffeur'), findsOneWidget);
    expect(find.text('En cours : 1 course, 0 voyage, 0 paiement ou retrait.'), findsOneWidget);
    expect(find.textContaining('Une suspension n’arrête pas une course ou un voyage déjà en route'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Lever la suspension'), findsNothing);

    Future<void> suspend() async {
      await tester.tap(find.widgetWithText(FilledButton, 'Suspendre le compte'));
      await tester.pumpAndSettle();
      final send = find.widgetWithText(FilledButton, 'Suspendre');
      expect(tester.widget<FilledButton>(send).onPressed, isNull, reason: 'no reason, no confirmation yet');
      await tester.enterText(find.widgetWithText(TextField, 'Motif de la suspension'), '  $reason  ');
      await tester.pump();
      expect(tester.widget<FilledButton>(send).onPressed, isNull, reason: 'the confirmation is still missing');
      await tester.tap(find.text('Je confirme la suspension de ce compte.'));
      await tester.pump();
      await tester.tap(send);
      await settle();
    }
    await suspend();
    expect(find.text(messageFor(const ApiProblem(0, null))), findsOneWidget, reason: 'outcome unknown: try the same action again');
    await suspend();
    final posts = server.requests.where((r) => r.url.path.endsWith('/suspensions')).toList();
    expect(posts, hasLength(2));
    expect(posts.map((r) => jsonDecode(r.body)), everyElement({'reason': reason}));
    expect(posts[1].headers['Idempotency-Key'], posts[0].headers['Idempotency-Key'],
        reason: 'the same decision after a lost answer: the server applies it once');
    expect(posts[0].headers['X-Waka-Admin-Session'], g.adminToken);
    expect(find.text('Suspendu'), findsOneWidget);
    expect(find.textContaining('Compte suspendu. Toutes ses connexions sont coupées.'), findsOneWidget);
    expect(find.textContaining('par Service client : $reason'), findsNWidgets(2), reason: 'in force, and in the history');

    await tester.tap(find.widgetWithText(FilledButton, 'Lever la suspension'));
    await tester.pumpAndSettle();
    expect(find.text('Je confirme la suspension de ce compte.'), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, 'Motif de la levée'), liftReason);
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Lever la suspension').last);
    await settle();
    final lift = server.requests.lastWhere((r) => r.url.path.endsWith('/suspension-lifts'));
    expect(jsonDecode(lift.body), {'reason': liftReason});
    expect(lift.headers['Idempotency-Key'], isNot(posts[0].headers['Idempotency-Key']));
    expect(find.text('Actif'), findsOneWidget);
    expect(find.textContaining('Suspension levée. Le compte est actif'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Suspendre le compte'), findsOneWidget);
  });

  testWidgets('ce que l’agent ne peut pas faire est dit, sans bouton ; un identifiant hors de portée reste introuvable',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, own) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    final founderDecision = g.id(), foreign = g.id();
    server.on('GET /api/v1/admin/accounts/$own', (_) => g.json(200, sheetJson(own, blockedBy: 'SELF', team: true, rides: 0)));
    server.on('GET /api/v1/admin/accounts/$founderDecision', (_) => g.json(200, sheetJson(founderDecision, state: 'suspended',
        blockedBy: 'FOUNDER_DECISION', history: [decision('suspend', 'Fraude au paiement', by: 'Fondateur')])));
    server.on('GET /api/v1/admin/accounts/$foreign', (_) => g.problem(404, 'RESOURCE_NOT_FOUND'));
    server.on('GET /api/v1/admin/incidents', (_) => g.json(200, []));
    server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistancePage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();

    Future<void> open(String id) async {
      await tester.enterText(find.widgetWithText(TextField, 'Identifiant du compte'), id);
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Afficher la fiche'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
    }
    final requests = server.requests.length;
    await open('3f2a6b1c-8d4e');
    expect(find.textContaining('Identifiant incomplet'), findsOneWidget);
    expect(server.requests.length, requests, reason: 'nothing is asked for a partial identifier');

    await open(own);
    expect(find.text('C’est ton propre compte : personne ne peut suspendre son propre compte.'), findsOneWidget);
    expect(find.text('Membre de l’équipe'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Suspendre le compte'), findsNothing);
    expect(find.textContaining('Une suspension n’arrête pas'), findsNothing, reason: 'nothing under way');

    await open(founderDecision);
    expect(find.text('Suspendu'), findsOneWidget);
    expect(find.text('Cette suspension a été décidée par le fondateur : lui seul peut la lever.'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Lever la suspension'), findsNothing);

    await open(foreign);
    expect(find.textContaining('Aucun compte à ton niveau avec cet identifiant'), findsOneWidget);
    expect(find.text('Suspendu'), findsNothing, reason: 'the previous sheet is not left under another identifier');
  });
}
