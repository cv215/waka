import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/assistance_pages.dart';
import 'package:waka_admin/src/models.dart';

import 'governance_test.dart' as g;

void main() {
  test('lecture stricte : état et issue cohérents, champ inattendu refusé', () {
    final base = {'requestId': g.id(), 'kind': 'deletion', 'state': 'received', 'receivedAt': g.now(), 'details': null,
      'outcome': null, 'outcomeReason': null};
    expect(PrivacyItem.parse(base).open, isTrue);
    expect(() => PrivacyItem.parse({...base, 'state': 'closed'}), throwsA(isA<ResponseShapeError>()));
    expect(() => PrivacyItem.parse({...base, 'accountId': g.id()}), throwsA(isA<ResponseShapeError>()));
  });

  testWidgets('données : la demande est lue puis clôturée avec un motif', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['PRIVACY'])))!;
    final request = g.id();
    Map<String, Object?> item(String state) => {'requestId': request, 'kind': 'deletion', 'state': state, 'receivedAt': g.now(),
      'details': state == 'received' ? 'Merci de fermer mon compte' : null,
      'outcome': state == 'closed' ? 'completed' : null, 'outcomeReason': state == 'closed' ? 'DONE_BY_PROCEDURE' : null};
    server.on('GET /api/v1/admin/privacy-requests', (_) => g.json(200, [item('received')]));
    server.on('GET /api/v1/admin/privacy-requests', (_) => g.json(200, [item('closed')]));
    server.on('POST /api/v1/admin/privacy-requests/$request/closures', (_) => g.json(200, item('closed')));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PrivacyPage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Merci de fermer mon compte'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Clôturer'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Motif (code en majuscules)'), 'DONE_BY_PROCEDURE');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Clôturer'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    final post = server.requests.lastWhere((r) => r.url.path.endsWith('/closures'));
    expect(jsonDecode(post.body), {'outcome': 'completed', 'reasonCode': 'DONE_BY_PROCEDURE'});
    expect(find.text('Demande clôturée.'), findsOneWidget);
    expect(find.textContaining('Clôturée : traitée (DONE_BY_PROCEDURE)'), findsOneWidget);
  });

  test('demande par e-mail : lecture stricte de la réponse', () {
    final due = '2027-01-04T09:00:00.000000Z';
    expect(EmailDeletionOutcome.parse({'state': 'CLOSED', 'blocker': null, 'leftXaf': null, 'dueAt': due}).dueAt,
        DateTime.utc(2027, 1, 4, 9));
    final waiting = EmailDeletionOutcome.parse({'state': 'WAITING', 'blocker': 'RENOUNCE_REQUIRED', 'leftXaf': 700, 'dueAt': null});
    expect(waiting.leftXaf, 700);
    for (final wrong in [
      {'state': 'WAITING', 'blocker': null, 'leftXaf': null, 'dueAt': null},
      {'state': 'WAITING', 'blocker': 'STAFF', 'leftXaf': 700, 'dueAt': null},
      {'state': 'WAITING', 'blocker': 'RENOUNCE_REQUIRED', 'leftXaf': null, 'dueAt': null},
      {'state': 'CLOSED', 'blocker': null, 'leftXaf': null, 'dueAt': null},
      {'state': 'CLOSED', 'blocker': 'STAFF', 'leftXaf': null, 'dueAt': due},
      {'state': 'DELETED', 'blocker': null, 'leftXaf': null, 'dueAt': due},
      {'state': 'CLOSED', 'blocker': null, 'leftXaf': null, 'dueAt': due, 'accountId': g.id()},
    ]) {
      expect(() => EmailDeletionOutcome.parse(wrong), throwsA(isA<ResponseShapeError>()), reason: '$wrong');
    }
    expect(() => EmailDeletionStarted.parse({'requestId': g.id(), 'expiresAt': g.now(), 'email': 'paul.etoa@gmail.com'}),
        throwsA(isA<ResponseShapeError>()));
  });

  testWidgets('demande par e-mail : code envoyé à l’adresse, nouveau code si le solde a changé, puis compte fermé', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['PRIVACY'])))!;
    final request = g.id(), again = g.id();
    server.on('GET /api/v1/admin/privacy-requests', (_) => g.json(200, []));
    server.on('POST /api/v1/admin/email-deletions', (_) => g.json(202, {'requestId': request, 'expiresAt': '2026-12-08T09:00:00.000000Z'}));
    server.on('POST /api/v1/admin/email-deletions', (_) => g.json(202, {'requestId': again, 'expiresAt': '2026-12-08T10:00:00.000000Z'}));
    server.on('POST /api/v1/admin/email-deletions/$request/verifications', (_) => g.problem(422, 'WRONG_CODE'));
    server.on('POST /api/v1/admin/email-deletions/$request/verifications',
        (_) => g.json(200, {'state': 'WAITING', 'blocker': 'RENOUNCE_REQUIRED', 'leftXaf': 800, 'dueAt': null}));
    server.on('POST /api/v1/admin/email-deletions/$again/verifications',
        (_) => g.json(200, {'state': 'CLOSED', 'blocker': null, 'leftXaf': null, 'dueAt': '2027-01-04T09:00:00.000000Z'}));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PrivacyPage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'Adresse e-mail de la demande'), ' paul.etoa@gmail.com ');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Envoyer le code'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(jsonDecode(server.requests.lastWhere((r) => r.url.path == '/api/v1/admin/email-deletions').body), {'email': 'paul.etoa@gmail.com'});
    expect(find.textContaining('Si un compte utilise paul.etoa@gmail.com, Ouimoon vient de lui envoyer un code'), findsOneWidget);

    Future<void> tap(String label) async {
      await tester.tap(find.widgetWithText(FilledButton, label));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
    }
    List<Object?> bodies() => [
      for (final r in server.requests.where((r) => r.url.path.endsWith('/verifications'))) jsonDecode(r.body),
    ];
    await tester.enterText(find.widgetWithText(TextField, 'Code renvoyé par la personne'), '123 455');
    await tester.pump();
    await tap('Fermer le compte');
    expect(find.textContaining('Code incorrect ou plus valable'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Code renvoyé par la personne'), '123 456');
    await tester.pump();
    await tap('Fermer le compte');
    expect(find.textContaining('Le solde de ce compte a changé depuis l’envoi du code : il reste 800 F'), findsOneWidget);
    expect(find.textContaining('Compte fermé'), findsNothing);
    expect(find.widgetWithText(TextField, 'Montant auquel la personne renonce par écrit (F)'), findsNothing,
        reason: 'the agent never types an amount: the code e-mail states it');
    await tap('Envoyer un nouveau code');
    expect(jsonDecode(server.requests.lastWhere((r) => r.url.path == '/api/v1/admin/email-deletions').body), {'email': 'paul.etoa@gmail.com'});
    await tester.enterText(find.widgetWithText(TextField, 'Code renvoyé par la personne'), '654321');
    await tester.pump();
    await tap('Fermer le compte');
    expect(bodies(), [{'code': '123455'}, {'code': '123456'}, {'code': '654321'}]);
    expect(server.requests.where((r) => r.url.path == '/api/v1/admin/email-deletions/$again/verifications').length, 1);
    expect(find.textContaining('Compte fermé. Il sera supprimé le 4 janvier 2027.'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Fermer le compte'), findsNothing, reason: 'nothing more to confirm');
  });

  testWidgets('demande par e-mail : la demande d’un autre agent ou de son propre compte reste introuvable', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['PRIVACY'])))!;
    final request = g.id();
    server.on('GET /api/v1/admin/privacy-requests', (_) => g.json(200, []));
    server.on('POST /api/v1/admin/email-deletions', (_) => g.problem(429, 'TOO_MANY_REQUESTS'));
    server.on('POST /api/v1/admin/email-deletions', (_) => g.json(202, {'requestId': request, 'expiresAt': g.now()}));
    server.on('POST /api/v1/admin/email-deletions/$request/verifications', (_) => g.problem(404, 'RESOURCE_NOT_FOUND'));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PrivacyPage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Adresse e-mail de la demande'), 'amina.nkoulou@yahoo.fr');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Envoyer le code'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Trop de codes envoyés aujourd’hui'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Envoyer le code'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Code renvoyé par la personne'), '654321');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Fermer le compte'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.textContaining('seul l’agent qui a envoyé le code peut la terminer'), findsOneWidget);
  });

  testWidgets('assistance : un voyage bloqué est débloqué avec un motif', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    final voyage = g.id();
    server.on('GET /api/v1/admin/incidents', (_) => g.json(200, []));
    server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, [{'voyageId': voyage, 'departureAt': g.now(), 'failures': 10}]));
    server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
    server.on('POST /api/v1/admin/voyages/$voyage/boarding-unlocks',
        (_) => g.json(200, {'voyageId': voyage, 'departureAt': g.now(), 'failures': 0}));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistancePage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('10 codes erronés'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Débloquer'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    final post = server.requests.lastWhere((r) => r.url.path.endsWith('/boarding-unlocks'));
    expect(jsonDecode(post.body), {'reasonCode': 'PASSENGER_IDENTIFIED'});
    expect(find.text('Voyage débloqué.'), findsOneWidget);
    expect(find.text('Aucun voyage bloqué.'), findsOneWidget);
  });

  testWidgets('incidents : décision motivée envoyée avec la version lue, sans identité affichée', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    final incident = g.id();
    Map<String, Object?> json(String state, int version) => {'incidentId': incident, 'reservationId': g.id(), 'category': 'behaviour',
      'state': state, 'version': version, 'viewerRole': 'assistance', 'createdAt': g.now(), 'idempotentReplay': false,
      'messages': [{'kind': 'report', 'authorRole': 'client', 'decision': null, 'reasonCode': null, 'text': 'Trop vite', 'at': g.now()}]};
    server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [json('open', 2)]));
    server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [json('decided', 3)]));
    server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
    server.on('POST /api/v1/admin/incidents/$incident/decisions', (_) => g.json(201, json('decided', 3)));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistancePage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Client : Trop vite'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Décider'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Motif (code)'), 'SPEEDING_REPORTED');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    final post = server.requests.lastWhere((r) => r.url.path.endsWith('/decisions'));
    expect(jsonDecode(post.body), {'expectedVersion': 2, 'decision': 'no_action', 'reasonCode': 'SPEEDING_REPORTED', 'text': null});
    expect(post.headers['Idempotency-Key'], isNotNull);
    expect(find.text('Décision enregistrée.'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Décider'), findsNothing);
  });
}