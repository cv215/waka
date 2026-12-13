import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/agent_session.dart' show randomKey;
import 'package:waka_admin/src/driver_withdrawals.dart';
import 'package:waka_admin/src/models.dart';

import 'governance_test.dart' as g;

const _route = '/api/v1/admin/driver-withdrawals';
const _driver = '3f2a8c1e-5b7d-4e9a-8c21-0d6f4b9e7a13', _file = '7c1d2e3f-4a5b-4c6d-8e7f-9a0b1c2d3e4f';
const _withdrawal = '0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d';
const _why = 'Trois clients signalent des excès de vitesse sur l’axe Douala–Yaoundé cette semaine.';

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

Map<String, Object?> withdrawal({String state = 'pending', bool mayDecide = false, bool mine = false, int voyages = 0,
    int passengers = 0, String? refusal, String id = _withdrawal}) => {
  'withdrawalId': id, 'applicationId': _file, 'driverAccountId': _driver, 'category': 'taxi',
  'reasonCode': 'CONDUITE_DANGEREUSE', 'details': _why, 'requestedAt': '2026-12-13T08:00:00Z', 'mine': mine, 'state': state,
  'decidedAt': state == 'pending' ? null : '2026-12-13T09:00:00Z', 'decisionReason': refusal, 'mayDecide': mayDecide,
  'upcomingVoyages': voyages, 'upcomingPassengers': passengers, 'replay': false,
};

Map<String, Object?> approved(int i, {bool pending = false}) => {
  'applicationId': '00000000-0000-4000-8000-${i.toString().padLeft(12, '0')}',
  'accountId': '11111111-0000-4000-8000-${i.toString().padLeft(12, '0')}', 'category': i.isEven ? 'taxi' : 'private',
  'submittedAt': '2026-11-01T08:00:00Z', 'withdrawalPending': pending,
};

/// Founder, 13 December 2026: an examiner never removes an approved driver alone; he asks with a reason, the chief
/// examiner or an administrator decides. The queue and the approved drivers come 50 at a time.
void main() {
  test('les réponses sont lues strictement : état, motif, décision cohérente, curseur du serveur', () {
    expect(Withdrawal.parse(withdrawal()).mayDecide, isFalse);
    expect(() => Withdrawal.parse({...withdrawal(), 'reasonCode': 'SUPPRESSION'}), throwsA(isA<ResponseShapeError>()));
    expect(() => Withdrawal.parse({...withdrawal(), 'extra': 1}), throwsA(isA<ResponseShapeError>()));
    expect(() => Withdrawal.parse(withdrawal(state: 'refused')), throwsA(isA<ResponseShapeError>()), reason: 'refus sans raison');
    expect(() => Withdrawal.parse(withdrawal(state: 'accepted', mayDecide: true)), throwsA(isA<ResponseShapeError>()),
        reason: 'jamais de bouton sur une demande décidée');
    expect(() => Withdrawal.parse({...withdrawal(), 'upcomingPassengers': -1}), throwsA(isA<ResponseShapeError>()));
    expect(pageCursor('1765612800000000_$_file'), '1765612800000000_$_file');
    expect(() => pageCursor("1' OR 1=1"), throwsA(isA<ResponseShapeError>()));
    final (items, next) = WorkItem.parsePage({'items': [], 'next': null});
    expect(items, isEmpty);
    expect(next, isNull);
    expect(() => WorkItem.parsePage([]), throwsA(isA<ResponseShapeError>()), reason: 'l’ancienne liste n’est plus acceptée');
  });

  test('la demande envoie exactement le dossier, la clé, le motif et le texte ; un motif inconnu ne part pas', () async {
    final (server, s, _) = await g.ready(['ADMISSION']);
    server.on('POST $_route', (_) => g.json(200, withdrawal(mine: true)));
    final key = randomKey();
    final asked = await s.api.requestWithdrawal(s.client!, s.clientRef, s.admin!, _file, key, 'CONDUITE_DANGEREUSE', '  $_why  ');
    expect(asked.mine, isTrue);
    expect(jsonDecode(server.requests.singleWhere((r) => r.url.path == _route).body),
        {'applicationId': _file, 'key': key, 'reasonCode': 'CONDUITE_DANGEREUSE', 'details': _why});
    await expectLater(s.api.requestWithdrawal(s.client!, s.clientRef, s.admin!, _file, key, 'SUPPRESSION', _why),
        throwsA(isA<ApiProblem>()));
    await expectLater(s.api.requestWithdrawal(s.client!, s.clientRef, s.admin!, _file, key, 'AUTRE', '   '),
        throwsA(isA<ApiProblem>()));
    expect(server.requests.where((r) => r.url.path.startsWith(_route)), hasLength(1));
  });

  testWidgets('un examinateur lit la demande sans bouton ; le chef voit les voyages à gérer et retire après confirmation',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    server.on('GET $_route', (_) => g.json(200, [withdrawal(mine: true)]));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: WithdrawalsList(session: s)));
    await _settle(tester);
    expect(find.text('Conduite dangereuse'), findsOneWidget);
    expect(find.text(_why), findsOneWidget);
    expect(find.textContaining('par toi'), findsOneWidget);
    expect(find.byKey(const Key('accept-$_withdrawal')), findsNothing, reason: 'celui qui demande ne décide jamais');

    final (chief, c, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    chief.on('GET $_route', (_) => g.json(200, [withdrawal(mayDecide: true, voyages: 1, passengers: 3)]));
    chief.on('POST $_route/$_withdrawal/accept', (_) => g.json(200, withdrawal(state: 'accepted')));
    chief.on('GET $_route', (_) => g.json(200, [withdrawal(state: 'accepted')]));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: WithdrawalsList(session: c, key: UniqueKey())));
    await _settle(tester);
    expect(find.text('1 voyage à venir, 3 passagers déjà inscrits.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('accept-$_withdrawal')));
    await tester.pumpAndSettle();
    expect(find.text('Retirer ce chauffeur ?'), findsOneWidget);
    expect(find.textContaining('Rien n’est remboursé automatiquement.'), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(chief.requests.where((r) => r.method == 'POST' && r.url.path.startsWith(_route)), isEmpty, reason: 'annulé : rien n’est envoyé');
    await tester.tap(find.byKey(const Key('accept-$_withdrawal')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('withdrawal-confirm')));
    await _settle(tester);
    final sent = chief.requests.singleWhere((r) => r.method == 'POST' && r.url.path.startsWith(_route));
    expect(sent.url.path, '$_route/$_withdrawal/accept');
    expect(jsonDecode(sent.body), <String, Object?>{});
    expect(find.text('Chauffeur retiré.'), findsOneWidget);
    expect(find.byKey(const Key('accept-$_withdrawal')), findsNothing);
  });

  testWidgets('refuser demande une raison ; un refus du serveur est dit en français, sur un téléphone de 360 px', (tester) async {
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    server.on('GET $_route', (_) => g.json(200, [withdrawal(mayDecide: true)]));
    server.on('POST $_route/$_withdrawal/refuse', (_) => g.json(409, {'code': 'ALREADY_DECIDED'}, type: 'application/problem+json'));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: WithdrawalsList(session: s)));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('refuse-$_withdrawal')));
    await tester.pumpAndSettle();
    final confirm = find.byKey(const Key('withdrawal-confirm'));
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull, reason: 'pas de refus sans raison');
    await tester.tap(find.byKey(const Key('withdrawal-refusal')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Un avertissement suffit').last);
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await _settle(tester);
    expect(jsonDecode(server.requests.singleWhere((r) => r.method == 'POST' && r.url.path.startsWith(_route)).body), {'reason': 'AVERTISSEMENT_SUFFIT'});
    expect(find.text('Cette demande a déjà été décidée par quelqu’un d’autre. Actualise la liste.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('chauffeurs approuvés : 50 par page, la suite au bouton, recherche par identifiant, demande avec motif',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    const cursor = '1762000000000000_00000000-0000-4000-8000-000000000049';
    server.on('GET /api/v1/admin/approved-drivers', (_) => g.json(200, {'items': [for (var i = 0; i < 50; i++) approved(i)], 'next': cursor}));
    server.on('GET /api/v1/admin/approved-drivers', (_) => g.json(200, {'items': [approved(50), approved(51)], 'next': null}));
    server.on('GET /api/v1/admin/approved-drivers', (_) => g.json(200, {'items': [approved(7)], 'next': null}));
    // The server answers about the file asked: a different file in the answer would be refused.
    server.on('POST $_route', (_) => g.json(200, {...withdrawal(mine: true), 'applicationId': approved(7)['applicationId']}));
    server.on('GET /api/v1/admin/approved-drivers', (_) => g.json(200, {'items': [approved(7, pending: true)], 'next': null}));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: ApprovedDriversList(session: s)));
    await _settle(tester);
    expect(find.text('Chauffeur taxi'), findsNWidgets(25));
    await tester.ensureVisible(find.byKey(const Key('approved-next')));
    await tester.tap(find.byKey(const Key('approved-next')));
    await _settle(tester);
    expect(server.requests.last.url.query, 'after=$cursor');
    expect(find.byKey(const Key('approved-next')), findsNothing);

    await tester.enterText(find.byKey(const Key('approved-search')), 'Paul Etoa');
    await tester.tap(find.text('Chercher'));
    await tester.pump();
    expect(find.textContaining('Colle l’identifiant complet du compte'), findsOneWidget);
    expect(server.requests.where((r) => r.url.path.endsWith('approved-drivers')), hasLength(2), reason: 'un nom ne part pas au serveur');
    final account = approved(7)['accountId'] as String;
    await tester.enterText(find.byKey(const Key('approved-search')), account.toUpperCase());
    await tester.tap(find.text('Chercher'));
    await _settle(tester);
    expect(server.requests.last.url.query, 'account=$account');

    await tester.tap(find.text('Chauffeur voiture personnelle'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('approved-ask')));
    await tester.pumpAndSettle();
    final send = find.byKey(const Key('withdrawal-send'));
    expect(tester.widget<FilledButton>(send).onPressed, isNull, reason: 'motif et texte obligatoires');
    await tester.tap(find.byKey(const Key('withdrawal-reason')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Conduite dangereuse').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('withdrawal-details')), _why);
    await tester.pumpAndSettle();
    await tester.tap(send);
    await _settle(tester);
    final body = jsonDecode(server.requests.singleWhere((r) => r.method == 'POST' && r.url.path.startsWith(_route)).body) as Map<String, Object?>;
    expect(body['applicationId'], approved(7)['applicationId']);
    expect(body['reasonCode'], 'CONDUITE_DANGEREUSE');
    expect(find.text('Demande envoyée au chef examinateur et aux administrateurs.'), findsOneWidget);
    expect(find.text('Retrait demandé'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
