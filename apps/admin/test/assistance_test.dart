import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/admin_api.dart' show ApiProblem;
import 'package:waka_admin/src/admin_theme.dart' show buildAdminTheme;
import 'package:waka_admin/src/assistance_pages.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/people_page.dart' show PersonSheetView;

import 'governance_test.dart' as g;
import 'statistics_test.dart' show nb;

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
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: PrivacyPage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Merci de fermer mon compte'), findsOneWidget);
    // The actions of a row are equally high, whatever their kind.
    expect(tester.getSize(find.widgetWithText(TextButton, 'Clôturer')).height, tester.getSize(find.byKey(Key('contact-$request'))).height);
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

  testWidgets('données : l’adresse se demande, puis la réponse part de la boîte assistance', (tester) async {
    tester.view.physicalSize = const Size(360, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['PRIVACY', 'SUPPORT_MAIL'])))!;
    final request = g.id(), silent = g.id();
    Map<String, Object?> item(String id) => {'requestId': id, 'kind': 'access', 'state': 'received', 'receivedAt': g.now(),
      'details': null, 'outcome': null, 'outcomeReason': null};
    server.on('GET /api/v1/admin/privacy-requests', (_) => g.json(200, [item(request), item(silent)]));
    server.on('GET /api/v1/admin/privacy-requests/$request/contact', (_) => g.json(200, {'requestId': request, 'email': 'marie.ngo@gmail.com'}));
    server.on('GET /api/v1/admin/privacy-requests/$silent/contact', (_) => g.json(200, {'requestId': silent, 'email': null}));
    server.on('POST /api/v1/admin/support-mail/messages', (_) => g.json(201, {'threadId': g.id(), 'messageId': g.id(), 'state': 'sent'}));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PrivacyPage(session: s))));
    Future<void> settle() async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();
    }
    await settle();
    expect(find.text('marie.ngo@gmail.com'), findsNothing, reason: 'une adresse ne s’affiche que si on la demande');
    expect(server.requests.where((r) => r.url.path.endsWith('/contact')), isEmpty);
    await tester.tap(find.byKey(Key('contact-$request')));
    await settle();
    expect(find.text('marie.ngo@gmail.com'), findsOneWidget);
    await tester.tap(find.byKey(Key('contact-$silent')));
    await settle();
    expect(find.text('Aucune adresse n’est lisible pour ce compte.'), findsOneWidget);
    await tester.tap(find.text('Écrire'));
    await settle();
    expect(tester.widget<TextField>(find.byKey(const Key('mail-to'))).controller!.text, 'marie.ngo@gmail.com');
    expect(tester.widget<TextField>(find.byKey(const Key('mail-subject'))).controller!.text, 'Ta demande d’accès à tes données');
    expect(tester.takeException(), isNull, reason: 'rien ne déborde sur un Android de 360 px');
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
    expect(find.textContaining('Le solde de ce compte a changé depuis l’envoi du code : il reste 800\u00a0F'), findsOneWidget);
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

  // « Écran de lecture » (founder, 9 December 2026): only on a city-ride report, nothing is read before the agent confirms,
  // roles only, and a photo is fetched only when asked.
  testWidgets('incidents : les messages d’une course se lisent après confirmation, par rôle, la photo à la demande', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    final ride = g.id(), voyage = g.id(), photo = g.id();
    Map<String, Object?> json(String id, String kind) => {'incidentId': id, 'reservationId': g.id(), 'category': 'cash_request',
      'state': 'open', 'version': 1, 'viewerRole': 'assistance', 'createdAt': g.now(), 'idempotentReplay': false,
      'reservationKind': kind,
      'messages': [{'kind': 'report', 'authorRole': 'client', 'decision': null, 'reasonCode': null, 'text': 'Espèces demandées', 'at': g.now()}]};
    server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [json(ride, 'ride'), json(voyage, 'voyage')]));
    server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
    server.on('GET /api/v1/admin/incidents/$ride/ride-messages', (_) => g.json(200, [
      {'messageId': g.id(), 'by': 'driver', 'kind': 'text', 'text': 'Il faut payer en liquide', 'at': g.now()},
      {'messageId': photo, 'by': 'client', 'kind': 'photo', 'text': null, 'at': g.now()},
    ]));
    server.on('GET /api/v1/admin/incidents/$ride/ride-calls', (_) => g.json(200, [
      {'at': '2026-12-05T08:00:00Z', 'by': 'client', 'outcome': 'missed', 'seconds': 0},
      {'at': '2026-12-05T08:02:00Z', 'by': 'driver', 'outcome': 'hung_up', 'seconds': 75},
      {'at': '2026-12-05T08:09:00Z', 'by': 'driver', 'outcome': 'unheard', 'seconds': 0},
    ]));
    server.on('GET /api/v1/admin/incidents/$ride/ride-messages/$photo/photo', (_) => g.problem(403, 'ACTION_NOT_ALLOWED'));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistancePage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Lire les messages de la course'), findsOneWidget, reason: 'the ride report only, not the voyage');
    await tester.tap(find.text('Lire les messages de la course'));
    await tester.pumpAndSettle();
    expect(find.textContaining('avec ton compte et l’heure'), findsOneWidget);
    expect(server.requests.where((r) => r.url.path.endsWith('/ride-messages')), isEmpty, reason: 'nothing read before confirming');
    await tester.tap(find.widgetWithText(FilledButton, 'Lire les messages'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Il faut payer en liquide'), findsOneWidget);
    expect(find.textContaining('Chauffeur · '), findsNWidgets(3), reason: 'a message and two calls');
    expect(find.textContaining('Client · '), findsNWidgets(2));
    expect(find.text('Appel sans réponse'), findsOneWidget);
    expect(find.text('Appel vocal, 1 min 15 s'), findsOneWidget);
    expect(find.textContaining('un danger était signalé'), findsOneWidget);
    expect(find.textContaining('jamais enregistrés'), findsOneWidget);
    expect(server.requests.where((r) => r.url.path.endsWith('/photo')), isEmpty, reason: 'a photo only when asked');
    await tester.tap(find.text('Voir la photo'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(server.requests.where((r) => r.url.path.endsWith('/$photo/photo')).length, 1);
    expect(find.textContaining('réservée au service client'), findsOneWidget);
  });

  testWidgets('incidents : sans la liste des appels, les messages se lisent quand même et l’écran le dit', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    final ride = g.id();
    server.on('GET /api/v1/admin/incidents/$ride/ride-messages', (_) => g.json(200, [
      {'messageId': g.id(), 'by': 'driver', 'kind': 'text', 'text': 'Je suis devant', 'at': g.now()},
    ]));
    server.on('GET /api/v1/admin/incidents/$ride/ride-calls', (_) => g.problem(404, 'NOT_FOUND'));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: RideMessagesDialog(session: s, incidentId: ride))));
    await tester.tap(find.widgetWithText(FilledButton, 'Lire les messages'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Je suis devant'), findsOneWidget);
    expect(find.textContaining('Les appels ne se lisent pas'), findsOneWidget);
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

  testWidgets('voyage bloqué (fondateur, 22 décembre) : la fiche du chauffeur s’ouvre d’ici, un voyage débloqué entre-temps le dit', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    final voyage = g.id(), driver = g.id();
    server.on('GET /api/v1/admin/incidents', (_) => g.json(200, []));
    server.routes['GET /api/v1/admin/locked-voyages'] = [(_) => g.json(200, [{'voyageId': voyage, 'departureAt': g.now(), 'failures': 10}])];
    server.routes['GET /api/v1/admin/locked-voyages/$voyage/driver'] = [
      (_) => g.json(404, {'code': 'NOT_FOUND'}), (_) => g.json(200, {'voyageId': voyage, 'accountId': driver})];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistancePage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    Future<void> tap() async {
      await tester.tap(find.widgetWithText(TextButton, 'Fiche du chauffeur'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }
    await tap();
    expect(find.text('Ce voyage n’est plus bloqué. Actualise la liste.'), findsOneWidget);
    expect(find.byType(PersonSheetView), findsNothing);
    await tap();
    expect(tester.widget<PersonSheetView>(find.byType(PersonSheetView)).accountId, driver);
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

  // Review 8, M-1 (founder, 6 December 2026): « Décision définitive » closes the incident at any decision; the twentieth
  // always does, ticked and locked; a closing done meanwhile is said and the list read again.
  testWidgets('incidents : « Décision définitive » envoie final, la 20e est cochée d’office, un incident clos entre-temps est relu',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    final incident = g.id(), reservation = g.id();
    Map<String, Object?> line(String kind, String role, {String? decision}) => {'kind': kind, 'authorRole': role,
      'decision': decision, 'reasonCode': decision == null ? null : 'SPEEDING_REPORTED', 'text': kind == 'report' ? 'Trop vite' : null,
      'at': g.now()};
    Map<String, Object?> json(String state, int version, {int decisions = 0, bool closed = false}) => {'incidentId': incident,
      'reservationId': reservation, 'category': 'behaviour', 'state': state, 'version': version, 'viewerRole': 'assistance',
      'createdAt': g.now(), 'idempotentReplay': false, 'messages': [line('report', 'client'),
        for (var n = 0; n < decisions; n++) ...[line('decision', 'assistance', decision: 'no_action'), line('contest', 'client')]],
      if (closed) 'decisionFinal': true};
    final route = 'POST /api/v1/admin/incidents/$incident/decisions';
    server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [json('open', 2)]));
    server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [json('decided', 3, decisions: 1, closed: true)]));
    server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
    server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
    server.on(route, (_) => g.json(201, json('decided', 3, decisions: 1, closed: true)));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistancePage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();

    // At the first decision, the agent ticks it.
    await tester.tap(find.widgetWithText(TextButton, 'Décider'));
    await tester.pumpAndSettle();
    final box = find.byKey(const Key('decision-definitive'));
    expect(tester.widget<CheckboxListTile>(box).value, isFalse, reason: 'never ticked in advance');
    await tester.enterText(find.widgetWithText(TextField, 'Motif (code)'), 'SPEEDING_REPORTED');
    await tester.tap(box);
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(jsonDecode(server.requests.lastWhere((r) => r.url.path.endsWith('/decisions')).body),
        {'expectedVersion': 2, 'decision': 'no_action', 'reasonCode': 'SPEEDING_REPORTED', 'text': null, 'final': true});
    expect(find.text('Décision définitive enregistrée : l’incident est clos.'), findsOneWidget);
    expect(find.textContaining('Décidé (définitif)'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Décider'), findsNothing, reason: 'nothing follows a final decision');

    // The twentieth decision: ticked and locked, sent without the mark (the server closes it itself). Closed meanwhile by
    // another agent: the refusal is said, and the list read again.
    server.routes['GET /api/v1/admin/incidents'] = [
      (_) => g.json(200, [json('contested', 40, decisions: 19)]),
      (_) => g.json(200, [json('decided', 41, decisions: 20, closed: true)]),
    ];
    server.routes['GET /api/v1/admin/locked-voyages'] = [(_) => g.json(200, []), (_) => g.json(200, [])];
    server.routes[route] = [(_) => g.problem(409, 'DECISION_FINAL')];
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistancePage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Décider'));
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(box).value, isTrue);
    expect(tester.widget<CheckboxListTile>(box).onChanged, isNull, reason: 'the twentieth is always final');
    expect(find.text('C’est la 20e décision de cet incident : elle est définitive.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Motif (code)'), 'SPEEDING_REPORTED');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(jsonDecode(server.requests.lastWhere((r) => r.url.path.endsWith('/decisions')).body),
        {'expectedVersion': 40, 'decision': 'no_action', 'reasonCode': 'SPEEDING_REPORTED', 'text': null});
    expect(find.text('Cet incident est déjà clos par une décision définitive : rien n’est enregistré. La liste vient d’être relue.'),
        findsOneWidget);
    expect(find.textContaining('DECISION_FINAL'), findsNothing, reason: 'jamais le code brut du serveur');
    expect(find.textContaining('Décidé (définitif)'), findsOneWidget, reason: 'the list read again');
    expect(find.widgetWithText(TextButton, 'Décider'), findsNothing);
  });

  testWidgets('« Plus d’argent, le reste oui » : le serveur clôt la contestation d’un paiement déjà tranché, et l’agent le lit',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    final incident = g.id(), reservation = g.id();
    Map<String, Object?> json(String state, int version, {bool closed = false}) => {'incidentId': incident,
      'reservationId': reservation, 'reservationKind': 'ride', 'category': 'payment', 'state': state, 'version': version,
      'viewerRole': 'assistance', 'createdAt': g.now(), 'idempotentReplay': false, 'messages': [
        {'kind': 'report', 'authorRole': 'driver', 'decision': null, 'reasonCode': null, 'text': 'Course payée deux fois.', 'at': g.now()},
        if (state == 'decided')
          {'kind': 'decision', 'authorRole': 'assistance', 'decision': 'no_action', 'reasonCode': 'PRICE_CONFIRMED', 'text': null, 'at': g.now()},
      ], if (closed) 'decisionFinal': true};
    server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [json('open', 1)]));
    server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [json('decided', 2, closed: true)]));
    server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
    server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
    // The client's dispute of the same ride was closed by a final decision: the server closes this one too.
    server.on('POST /api/v1/admin/incidents/$incident/decisions', (_) => g.json(201, json('decided', 2, closed: true)));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistancePage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Décider'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Motif (code)'), 'PRICE_CONFIRMED');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(jsonDecode(server.requests.lastWhere((r) => r.url.path.endsWith('/decisions')).body),
        {'expectedVersion': 1, 'decision': 'no_action', 'reasonCode': 'PRICE_CONFIRMED', 'text': null}, reason: 'never ticked');
    expect(find.text('Décision définitive enregistrée : le paiement de cette réservation avait déjà reçu une décision définitive, '
        'l’incident est clos.'), findsOneWidget);
    expect(find.textContaining('Décidé (définitif)'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Décider'), findsNothing);
  });

  /// The second review of 31 December 2026: the other person reported a danger, so they neither read this one nor hear of it.
  testWidgets('objet trouvé après un danger : l’équipe sait que l’autre personne ne voit rien, et où lui écrire', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [{...incidentJson(g.id(), 'lost_item'), 'unseenByOther': true}, incidentJson(g.id(), 'lost_item')]));
    server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistancePage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.textContaining('L’autre personne a signalé un danger sur ce trajet'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Décider').first);
    await tester.pumpAndSettle();
    expect(find.text('L’autre personne du trajet ne voit ni ce signalement, ni cette explication.'), findsOneWidget);
    expect(find.textContaining('Le client et le chauffeur la lisent'), findsNothing);
    // A ready-made « L’autre personne ne voit ni ton signalement… » would tell its author that a danger was reported.
    await tester.tap(find.byKey(const Key('reply-incident')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reply-incident-contact')), findsOneWidget);
    expect(find.byType(CheckboxListTile, skipOffstage: false).evaluate().where((e) => '${e.widget.key}'.contains('reply-')), hasLength(1));
    for (final bad in <Object?>[false, null, 'true']) {
      expect(() => AdminIncident.parse({...incidentJson(g.id(), 'lost_item'), 'unseenByOther': bad}), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
  });

  test('relecture 8, M-1 : « decisionFinal » lu seulement vrai sur un incident décidé ; aucune décision sur un incident clos',
      () async {
    final decided = {...incidentJson(g.id(), 'delay'), 'state': 'decided'};
    expect(AdminIncident.parse(decided).decisionFinal, isFalse, reason: 'absent : pas clos, ou serveur plus ancien');
    final closed = AdminIncident.parse({...decided, 'decisionFinal': true});
    expect(closed.decisionFinal, isTrue);
    for (final bad in <Map<String, Object?>>[
      {...decided, 'decisionFinal': false},
      {...decided, 'decisionFinal': null},
      {...decided, 'decisionFinal': 'true'},
      {...decided, 'decisionFinal': 1},
      {...decided, 'state': 'open', 'decisionFinal': true},
      {...decided, 'state': 'contested', 'decisionFinal': true},
    ]) {
      expect(() => AdminIncident.parse(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
    final (server, s, _) = await g.ready(['ASSISTANCE']);
    await expectLater(s.api.decideIncident(s.client!, s.clientRef, s.admin!, g.id(), closed, 'no_action', 'SPEEDING_REPORTED', null,
        definitive: true), throwsA(isA<ApiProblem>().having((p) => p.code, 'code', 'DECISION_FINAL')));
    expect(server.requests.where((r) => r.url.path.endsWith('/decisions')), isEmpty, reason: 'nothing sent');
  });

  test('E1 : lecture stricte d’un incident de course en ville, des nouvelles catégories et des montants', () {
    final ride = incidentJson(g.id(), 'lost_item', kind: 'ride', paid: 2500, refunded: 500);
    final parsed = AdminIncident.parse(ride);
    expect((parsed.reservationKind, parsed.category, parsed.refundableXaf), ('ride', 'lost_item', 2000));
    final old = incidentJson(g.id(), 'delay');
    expect((AdminIncident.parse(old).reservationKind, AdminIncident.parse(old).refundableXaf), ('voyage', null),
        reason: 'sans le champ : un voyage, comme avant E1');
    expect(AdminIncident.parse({...ride, 'messages': [
      {'kind': 'refund_approved', 'authorRole': 'finance', 'decision': null, 'reasonCode': null, 'text': 'Remboursement accordé', 'at': g.now()},
    ]}).messages.single.$1, 'finance');
    for (final bad in <Map<String, Object?>>[
      {...ride, 'reservationKind': 'taxi'},
      {...ride, 'reservationKind': null},
      {...ride, 'category': 'lost_luggage'},
      {...ride, 'alreadyRefundedXaf': 2600},
      {...ride, 'alreadyRefundedXaf': -1},
      {...ride, 'paidXaf': '2500'},
      {...ride}..remove('alreadyRefundedXaf'),
      {...ride, 'clientPhone': '+237670000000'},
    ]) {
      expect(() => AdminIncident.parse(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
  });

  testWidgets('E5 : « Remboursement à étudier » exige le montant et qui est en tort, puis les envoie', (tester) async {
    final (server, incident) = await _assistance(tester);
    expect(find.text('Course en ville · Paiement · À décider · version 2'), findsOneWidget);
    expect(find.text('Voyage · Paiement · À décider · version 1'), findsOneWidget);
    expect(find.text('Payé par le client : 2\u202f500\u00a0F · déjà rendu : 500\u00a0F'), findsOneWidget);
    await _openRefundDecision(tester);
    expect(find.text('Au plus 2\u202f000\u00a0F : 2\u202f500\u00a0F payés par le client, 500\u00a0F déjà rendus.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Motif (code)'), 'OBJET_NON_RENDU');
    await tester.pump();
    FilledButton save() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Enregistrer'));
    expect(save().onPressed, isNull);
    expect(find.text('Pour enregistrer, indique le montant et qui est en tort.'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Montant à rembourser (F)'), '2500');
    await tester.pump();
    expect(find.text('Un montant en francs, sans virgule, entre 1\u00a0F et 2\u202f000\u00a0F.'), findsOneWidget);
    expect(save().onPressed, isNull);
    await tester.enterText(find.widgetWithText(TextField, 'Montant à rembourser (F)'), '1 500');
    await tester.pump();
    expect(find.text('Pour enregistrer, indique qui est en tort.'), findsOneWidget);
    expect(save().onPressed, isNull, reason: 'qui est en tort n’est jamais choisi d’avance');
    await tester.tap(find.text('Le chauffeur'));
    await tester.pump();
    expect(save().onPressed, isNotNull);
    await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    final post = server.requests.lastWhere((r) => r.url.path.endsWith('/decisions'));
    expect(post.url.path, '/api/v1/admin/incidents/$incident/decisions');
    expect(jsonDecode(post.body), {'expectedVersion': 2, 'decision': 'refund_review', 'reasonCode': 'OBJET_NON_RENDU', 'text': null,
      'refundXaf': 1500, 'fault': 'driver'});
    expect(post.headers['Idempotency-Key'], isNotNull);
    expect(find.text('Décision enregistrée : 1\u202f500\u00a0F à rembourser, en attente de la finance.'), findsOneWidget);
  });

  testWidgets('E5 : « Personne » est en tort, envoyé tel quel ; tout déjà rendu : remboursement impossible', (tester) async {
    final (server, _) = await _assistance(tester, refunded: 2500);
    await _openRefundDecision(tester);
    expect(find.text('Tout ce que le client a payé lui a déjà été rendu : un remboursement est impossible. Choisis une autre '
        'décision.'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Montant à rembourser (F)'), findsNothing);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Décider').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remboursement à étudier (finance)').last);
    await tester.pumpAndSettle();
    expect(find.text('Au plus ce que le client a payé, moins ce qui lui a déjà été rendu.'), findsOneWidget,
        reason: 'un serveur qui ne donne pas les montants : la règle est dite, le serveur tranche');
    await tester.enterText(find.widgetWithText(TextField, 'Montant à rembourser (F)'), '700');
    await tester.enterText(find.widgetWithText(TextField, 'Motif (code)'), 'PANNE_VEHICULE');
    await tester.tap(find.text('Personne (panne, erreur de Ouimoon)'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    final body = jsonDecode(server.requests.lastWhere((r) => r.url.path.endsWith('/decisions')).body) as Map;
    expect((body['refundXaf'], body['fault'], body['expectedVersion']), (700, 'none', 1));
  });

  testWidgets('E5 : REFUND_TOO_HIGH dit la règle en français et relit le maximum', (tester) async {
    final (server, incident) = await _assistance(tester, refusal: 'REFUND_TOO_HIGH');
    final readsBefore = server.requests.where((r) => r.url.path == '/api/v1/admin/incidents').length;
    await _openRefundDecision(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Montant à rembourser (F)'), '2000');
    await tester.enterText(find.widgetWithText(TextField, 'Motif (code)'), 'OBJET_NON_RENDU');
    await tester.tap(find.text('Le chauffeur'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(server.requests.where((r) => r.url.path == '/api/v1/admin/incidents/$incident/decisions'), hasLength(1));
    expect(find.textContaining('Montant trop élevé : on rend au plus ce que le client a payé'), findsOneWidget);
    expect(server.requests.where((r) => r.url.path == '/api/v1/admin/incidents').length, readsBefore + 1);
  });

  testWidgets('E5 : trajet pas encore terminé (409 RESERVATION_NOT_ENDED) : rien n’est enregistré, dit en français', (tester) async {
    final (server, incident) = await _assistance(tester, refusal: 'RESERVATION_NOT_ENDED', refusalStatus: 409);
    await _openRefundDecision(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Montant à rembourser (F)'), '1000');
    await tester.enterText(find.widgetWithText(TextField, 'Motif (code)'), 'OBJET_NON_RENDU');
    await tester.tap(find.text('Le chauffeur'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(server.requests.where((r) => r.url.path == '/api/v1/admin/incidents/$incident/decisions'), hasLength(1));
    expect(find.text('Le trajet n’est pas encore terminé : rien n’est enregistré. Décide le remboursement après sa fin.'), findsOneWidget);
    expect(find.textContaining('Décision enregistrée'), findsNothing);
    expect(find.widgetWithText(TextButton, 'Décider'), findsNWidgets(2), reason: 'l’incident reste à décider');
  });

  test('E5 : les messages de la finance, tels que le serveur les écrit', () {
    final parsed = AdminIncident.parse({...incidentJson(g.id(), 'payment', kind: 'ride', paid: 3000, refunded: 3000, state: 'decided'),
      'messages': [
        {'kind': 'report', 'authorRole': 'client', 'decision': null, 'reasonCode': null, 'text': 'Le chauffeur a fait un long détour.', 'at': g.now()},
        {'kind': 'decision', 'authorRole': 'assistance', 'decision': 'refund_review', 'reasonCode': 'DETOUR_AVERE', 'text': null, 'at': g.now()},
        {'kind': 'refund_granted', 'authorRole': 'finance', 'decision': null, 'reasonCode': null,
          'text': 'Remboursement accordé : 3 000\u00a0F ajoutés à ton crédit Ouimoon.', 'at': g.now()},
        {'kind': 'refund_charged', 'authorRole': 'finance', 'decision': null, 'reasonCode': null,
          'text': '2 500\u00a0F repris sur tes gains pour ce litige.', 'at': g.now()},
      ]});
    expect(parsed.messages.map((m) => m.$1), ['client', 'assistance', 'finance', 'finance']);
    expect(parsed.refundMayWait, isFalse, reason: 'la finance a déjà crédité');
    final refused = AdminIncident.parse({...incidentJson(g.id(), 'payment', kind: 'ride', paid: 3000, refunded: 0), 'messages': [
      {'kind': 'refund_refused', 'authorRole': 'finance', 'decision': null, 'reasonCode': 'PREUVE_INSUFFISANTE',
        'text': 'Remboursement refusé par la finance.', 'at': g.now()},
    ]});
    expect(refused.messages.single.$4, 'Remboursement refusé par la finance.');
  });

  testWidgets('E5 : un remboursement attend la finance : la nouvelle décision dit qu’elle le remplace', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    Map<String, Object?> contested(List<Map<String, Object?>> after) => {
      ...incidentJson(g.id(), 'payment', kind: 'ride', paid: 3000, refunded: 0, state: 'contested', version: 4),
      'messages': [
        {'kind': 'report', 'authorRole': 'client', 'decision': null, 'reasonCode': null, 'text': 'Prix trop élevé pour ce trajet.', 'at': g.now()},
        {'kind': 'decision', 'authorRole': 'assistance', 'decision': 'refund_review', 'reasonCode': 'DETOUR_AVERE', 'text': null, 'at': g.now()},
        ...after,
        {'kind': 'contest', 'authorRole': 'driver', 'decision': null, 'reasonCode': null, 'text': 'La route était barrée.', 'at': g.now()},
      ]};
    server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [
      contested([]),
      contested([{'kind': 'refund_refused', 'authorRole': 'finance', 'decision': null, 'reasonCode': 'PREUVE_INSUFFISANTE',
        'text': 'Remboursement refusé par la finance.', 'at': g.now()}]),
    ]));
    server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistancePage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Finance : Remboursement refusé par la finance.'), findsOneWidget);
    const hint = 'Un remboursement attend encore la finance : cette nouvelle décision le remplace, il ne sera pas versé.';
    await tester.tap(find.widgetWithText(TextButton, 'Décider').first);
    await tester.pumpAndSettle();
    expect(find.text(hint), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Décider').last);
    await tester.pumpAndSettle();
    expect(find.text(hint), findsNothing, reason: 'la finance a déjà refusé : plus rien n’attend');
    expect(server.requests.where((r) => r.method == 'POST'), hasLength(2), reason: 'seulement la connexion');
  });

  test('revue du 6 décembre : hors litige de paiement, au-dessus d’un maximum de 0 ou avec SUPERSEDED, rien ne part', () async {
    final (server, s, _) = await g.ready(['ASSISTANCE']);
    final lost = AdminIncident.parse(incidentJson(g.id(), 'lost_item', kind: 'ride', paid: 2500, refunded: 0));
    final dispute = AdminIncident.parse(incidentJson(g.id(), 'payment', kind: 'ride', paid: 2500, refunded: 0));
    final unpaid = AdminIncident.parse(incidentJson(g.id(), 'payment', kind: 'voyage', paid: 0, refunded: 0));
    expect((lost.refundAllowed, dispute.refundAllowed, unpaid.refundableXaf), (false, true, 0));
    final before = server.requests.length;
    await expectLater(s.api.decideIncident(s.client!, s.clientRef, s.admin!, g.id(), lost, 'refund_review', 'OBJET_NON_RENDU', null,
        refundXaf: 500, fault: 'none'), throwsA(isA<ApiProblem>().having((p) => (p.status, p.code), 'refus', (422, 'REFUND_NOT_ALLOWED'))));
    await expectLater(s.api.decideIncident(s.client!, s.clientRef, s.admin!, g.id(), unpaid, 'refund_review', 'DETOUR_AVERE', null,
        refundXaf: 1, fault: 'none'), throwsA(isA<ApiProblem>().having((p) => (p.status, p.code), 'refus', (422, 'REFUND_TOO_HIGH'))));
    await expectLater(s.api.decideIncident(s.client!, s.clientRef, s.admin!, g.id(), dispute, 'no_action', 'SUPERSEDED', null),
        throwsA(isA<ApiProblem>().having((p) => p.status, 'status', 400)));
    expect(server.requests.length, before, reason: 'rien ne part au serveur');
  });

  testWidgets('course simulée du 11 décembre : un objet oublié se règle avec un motif prêt, compteur en français', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    final incident = g.id();
    server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [incidentJson(incident, 'lost_item', kind: 'ride', paid: 2500, refunded: 0)]));
    server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
    server.on('POST /api/v1/admin/incidents/$incident/decisions', (_) => g.json(200, incidentJson(incident, 'lost_item', kind: 'ride', paid: 2500, refunded: 0)));
    await tester.pumpWidget(MaterialApp(locale: const Locale('fr'), supportedLocales: const [Locale('fr')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates, home: Scaffold(body: AssistancePage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Décider'));
    await tester.pumpAndSettle();
    expect(find.text('Le client et le chauffeur la lisent dans le suivi de cette course. Ils ne lisent pas ce que l’autre t’a écrit : '
        'transmets ce qui est utile, sans numéro ni adresse.'), findsOneWidget);
    expect(find.textContaining('characters'), findsNothing, reason: 'le compteur de Flutter est en français');
    expect(find.widgetWithText(FilledButton, 'Enregistrer').evaluate().single.widget, isA<FilledButton>()
        .having((b) => b.onPressed, 'sans motif', isNull));
    await tester.tap(find.widgetWithText(ChoiceChip, 'Chauffeur prévenu'));
    await tester.pump();
    expect(find.widgetWithText(TextField, 'CHAUFFEUR_PREVENU'), findsOneWidget, reason: 'le motif est rempli d’un geste');
    await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    final body = jsonDecode(server.requests.lastWhere((r) => r.url.path.endsWith('/decisions')).body) as Map;
    expect((body['decision'], body['reasonCode']), ('no_action', 'CHAUFFEUR_PREVENU'));
  });

  test('chaque motif prêt respecte la forme exigée par le serveur', () {
    for (final codes in incidentReasonSuggestions.values) {
      for (final code in codes.keys) {
        expect(reasonPattern.hasMatch(code) && !reservedReason(code), isTrue, reason: code);
      }
    }
    expect(incidentReasonSuggestions.keys.toSet().difference(incidentCategoryLabels.keys.toSet()), isEmpty);
  });

  testWidgets('revue du 6 décembre : pas de « Remboursement à étudier » hors litige de paiement', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [incidentJson(g.id(), 'lost_item', kind: 'ride', paid: 2500, refunded: 0)]));
    server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistancePage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Décider'));
    await tester.pumpAndSettle();
    expect(find.text('Pas de remboursement sur ce signalement : seul un litige de paiement peut en ouvrir un.'), findsOneWidget);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    expect(find.text('Avertissement au chauffeur'), findsWidgets);
    expect(find.text('Remboursement à étudier (finance)'), findsNothing);
    await tester.tap(find.text('Sans suite').last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Montant à rembourser (F)'), findsNothing);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(server.requests.where((r) => r.url.path.endsWith('/decisions')), isEmpty);
  });

  testWidgets('revue du 6 décembre : rien payé via Ouimoon, le maximum est 0 : aucun montant ne peut partir', (tester) async {
    final (server, incident) = await _assistance(tester, paid: 0, refunded: 0);
    expect(find.text('Payé par le client : 0\u00a0F · déjà rendu : 0\u00a0F'), findsOneWidget);
    await _openRefundDecision(tester);
    expect(find.text('Le client n’a rien payé via Ouimoon pour cette réservation : un remboursement est impossible. Choisis une '
        'autre décision.'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Montant à rembourser (F)'), findsNothing);
    expect(find.text('Qui est en tort ?'), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, 'Motif (code)'), 'DETOUR_AVERE');
    await tester.pump();
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Enregistrer')).onPressed, isNull);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(server.requests.where((r) => r.url.path == '/api/v1/admin/incidents/$incident/decisions'), isEmpty);
  });

  testWidgets('revue du 6 décembre : compte inactif, chauffeur inactif, remboursement non permis, paiement déjà tranché, code réservé : dit en français',
      (tester) async {
    final (server, incident) = await _assistance(tester);
    final route = 'POST /api/v1/admin/incidents/$incident/decisions';
    for (final (status, code, fault, expected) in [
      (422, 'REFUND_NOT_ALLOWED', 'Personne (panne, erreur de Ouimoon)',
          'Un remboursement ne se décide que sur un litige de paiement : rien n’est enregistré. Choisis une autre décision.'),
      (409, 'ACCOUNT_NOT_ACTIVE', 'Personne (panne, erreur de Ouimoon)',
          'Le compte du client n’est pas actif (fermé, suspendu ou en cours de suppression) : aucun remboursement ne peut lui être '
          'décidé, rien n’est enregistré. Choisis une autre décision, ou réessaie quand son compte sera de nouveau actif.'),
      (409, 'DRIVER_NOT_ACTIVE', 'Le chauffeur',
          'Le compte du chauffeur n’est pas actif : rien ne peut être repris sur ses gains, rien n’est enregistré. Réponds « Personne » '
          'à « Qui est en tort ? » (Ouimoon paie alors le remboursement), ou choisis une décision sans remboursement.'),
      // Founder, 6 December 2026 (« Plus d’argent, le reste oui »).
      (409, 'PAYMENT_DECISION_FINAL', 'Personne (panne, erreur de Ouimoon)',
          'Le paiement de cette réservation a déjà reçu une décision définitive : aucun nouveau remboursement n’est possible, '
          'rien n’est enregistré. Choisis une décision sans remboursement : elle sera définitive.'),
      (422, 'INVALID_REQUEST', 'Le chauffeur', 'Ce code est réservé à Ouimoon. Choisis-en un autre.'),
    ]) {
      server.routes[route] = [(_) => g.problem(status, code)];
      await _openRefundDecision(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Montant à rembourser (F)'), '1000');
      await tester.enterText(find.widgetWithText(TextField, 'Motif (code)'), 'DETOUR_AVERE');
      await tester.tap(find.text(fault));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      expect(find.text(expected), findsOneWidget, reason: code);
      expect(find.textContaining('Décision enregistrée'), findsNothing, reason: code);
      expect(find.textContaining(code), findsNothing, reason: 'jamais le code brut du serveur');
    }
    expect(server.requests.where((r) => r.url.path == '/api/v1/admin/incidents/$incident/decisions'), hasLength(5));
    expect(find.widgetWithText(TextButton, 'Décider'), findsNWidgets(2), reason: 'l’incident reste à décider');
  });

  testWidgets('relecture 7, H1 : explication trop longue, limite de l’incident atteinte : dit en français, rien d’enregistré',
      (tester) async {
    final (server, incident) = await _assistance(tester);
    final route = 'POST /api/v1/admin/incidents/$incident/decisions';
    for (final (code, expected) in [
      ('TEXT_TOO_LONG', 'Explication trop longue : 1${nb}000 caractères au plus (moins avec des émojis). Rien n’est enregistré : '
          'raccourcis-la, ou décide sans explication.'),
      ('MESSAGE_LIMIT_REACHED', 'Cet incident a atteint sa limite de texte : rien n’est enregistré. Décide sans explication.'),
    ]) {
      server.routes[route] = [(_) => g.problem(422, code)];
      await tester.tap(find.widgetWithText(TextButton, 'Décider').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Motif (code)'), 'DETOUR_AVERE');
      await tester.enterText(find.widgetWithText(TextField, 'Explication lue par les deux parties (facultative)'),
          'Le trajet suivi était le plus court ce soir-là.');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      expect(find.text(expected), findsOneWidget, reason: code);
      expect(find.textContaining('Décision enregistrée'), findsNothing, reason: code);
      expect(find.textContaining(code), findsNothing, reason: 'jamais le code brut du serveur');
    }
    expect(find.widgetWithText(TextButton, 'Décider'), findsNWidgets(2), reason: 'l’incident reste à décider');
  });

  testWidgets('revue du 6 décembre : SUPERSEDED est réservé au serveur, le motif d’une décision ne le prend pas', (tester) async {
    final (server, _) = await _assistance(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Décider').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Motif (code)'), 'SUPERSEDED');
    await tester.pump();
    expect(find.text('Ce code est réservé à Ouimoon. Choisis-en un autre.'), findsOneWidget);
    FilledButton save() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Enregistrer'));
    expect(save().onPressed, isNull);
    await tester.enterText(find.widgetWithText(TextField, 'Motif (code)'), 'AUCUN_MANQUEMENT');
    await tester.pump();
    expect(find.text('Ce code est réservé à Ouimoon. Choisis-en un autre.'), findsNothing);
    expect(save().onPressed, isNotNull);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(server.requests.where((r) => r.url.path.endsWith('/decisions')), isEmpty);
  });

  testWidgets('E5 : la décision de remboursement reste lisible sur un téléphone de 360 px', (tester) async {
    await _assistance(tester, size: const Size(360, 740));
    await _openRefundDecision(tester);
    expect(find.text('Qui est en tort ?'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'rien ne déborde sur un Android de 360 px');
  });
}

Map<String, Object?> incidentJson(String id, String category, {String? kind, int? paid, int? refunded, int version = 1,
    String state = 'open'}) => {
  'incidentId': id, 'reservationId': g.id(), 'category': category, 'state': state, 'version': version, 'viewerRole': 'assistance',
  'createdAt': g.now(), 'idempotentReplay': false,
  'reservationKind': ?kind, 'paidXaf': ?paid, 'alreadyRefundedXaf': ?refunded,
  'messages': [{'kind': 'report', 'authorRole': 'client', 'decision': null, 'reasonCode': null,
    'text': category == 'payment' ? 'Le chauffeur a fait un long détour et le prix a doublé.' : 'Mon sac est resté dans le coffre',
    'at': g.now()}],
};

/// Two payment disputes, the only incidents that may lead to a refund since 6 December 2026: a ride ([paid] through
/// Ouimoon, [refunded] already given back) and a voyage from an older answer, without amounts.
Future<(g.Server, String)> _assistance(WidgetTester tester, {int paid = 2500, int refunded = 500, String? refusal,
    int refusalStatus = 422, Size size = const Size(1200, 2400)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
  final ride = g.id(), voyage = g.id();
  final list = [incidentJson(ride, 'payment', kind: 'ride', paid: paid, refunded: refunded, version: 2), incidentJson(voyage, 'payment')];
  server.on('GET /api/v1/admin/incidents', (_) => g.json(200, list));
  server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
  for (final id in [ride, voyage]) {
    server.on('POST /api/v1/admin/incidents/$id/decisions', (_) => refusal != null ? g.problem(refusalStatus, refusal)
        : g.json(201, {...list.firstWhere((i) => i['incidentId'] == id), 'state': 'decided'}));
  }
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistancePage(session: s))));
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
  return (server, ride);
}

/// « Décider » on the ride incident, then « Remboursement à étudier ».
Future<void> _openRefundDecision(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(TextButton, 'Décider').first);
  await tester.pumpAndSettle();
  await tester.tap(find.byType(DropdownButtonFormField<String>));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Remboursement à étudier (finance)').last);
  await tester.pumpAndSettle();
}