import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/pages.dart';

String now() => DateTime.now().toUtc().toIso8601String();
String id() => randomKey();
final token = 'T' * 43, adminToken = 'A' * 43;

http.Response json(int status, Object? body, {String type = 'application/json'}) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': type, 'cache-control': 'no-store'});
http.Response problem(int status, String code) => json(status, {'status': status, 'code': code}, type: 'application/problem+json');

Map<String, Object?> detailJson(String applicationId, {String category = 'taxi', bool toConfirm = true}) => {
  'application': {
    'applicationId': applicationId, 'accountId': id(), 'requestedCategory': category, 'state': 'submitted', 'version': 3,
    'vehicleFields': {'brand': 'Marque', 'model': 'Modele', 'year': 2020, 'color': 'Bleu', 'registration': 'AB 12',
      'authorizedTotalCapacity': 5, 'offeredPassengerSeats': 4, 'usageRight': 'holder'},
    'missingVehicleFields': [], 'createdAt': now(), 'updatedAt': now(), 'serverTime': now(), 'idempotentReplay': false,
  },
  'submittedAt': now(),
  'photos': [for (final view in photoViews) {'view': view, 'fileId': id()}],
  'requirements': [
    {'code': 'INSURANCE', 'document': 'Attestation d’assurance', 'explanation': 'Une phrase.', 'status': 'established',
      'requiredForSubmission': true, 'documentId': id(), 'reviewState': 'received', 'validUntil': '2027-06-30',
      'expired': false, 'satisfied': false},
    if (toConfirm)
      {'code': 'TRANSPORT_LICENCE', 'document': 'Licence de transport', 'explanation': 'Une phrase.', 'status': 'to_confirm',
        'requiredForSubmission': false, 'documentId': null, 'reviewState': null, 'validUntil': null, 'expired': false,
        'satisfied': false},
  ],
  'decisions': [],
};

/// A scripted server; records every request so that headers and bodies can be checked.
class Server {
  final requests = <http.Request>[];
  final Map<String, List<http.Response Function(http.Request)>> routes = {};
  void on(String route, http.Response Function(http.Request) answer) => routes.putIfAbsent(route, () => []).add(answer);
  late final client = MockClient((request) async {
    requests.add(request);
    final route = '${request.method} ${request.url.path}';
    final answers = routes[route];
    if (answers == null || answers.isEmpty) return problem(404, 'RESOURCE_NOT_FOUND');
    return (answers.length > 1 ? answers.removeAt(0) : answers.first)(request);
  });
  AdminApi api() => AdminApi(Uri.parse('http://localhost:8080'), client: client);
}

void main() {
  group('Règles du client', () {
    test('adresse : http seulement en local, https sinon, sans chemin', () {
      AdminApi(Uri.parse('http://localhost:8080'));
      AdminApi(Uri.parse('https://api.example.org'));
      for (final refused in ['http://api.example.org', 'ftp://localhost', 'https://api.example.org/v1']) {
        expect(() => AdminApi(Uri.parse(refused)), throwsArgumentError, reason: refused);
      }
    });

    test('lecture stricte : fonction inconnue, champ en trop ou jeton malformé refusés', () {
      final valid = {'adminSessionToken': adminToken, 'adminSessionId': id(), 'functions': ['ADMISSION'],
        'idleExpiresAt': now(), 'absoluteExpiresAt': now(), 'serverTime': now()};
      expect(AdminSession.parse(valid).functions, ['ADMISSION']);
      for (final bad in [
        {...valid, 'functions': ['ROOT']},
        {...valid, 'functions': []},
        {...valid, 'adminSessionToken': 'short'},
        {...valid, 'extra': true},
      ]) {
        expect(() => AdminSession.parse(bad), throwsA(isA<ResponseShapeError>()));
      }
      final app = id();
      expect(Detail.parse(detailJson(app)).hasRequirementToConfirm, isTrue);
      expect(Detail.parse(detailJson(app, toConfirm: false)).hasRequirementToConfirm, isFalse);
      expect(() => Detail.parse({...detailJson(app), 'agentNote': 'x'}), throwsA(isA<ResponseShapeError>()));
      // What the candidate said about the missing pieces (4 December 2026); an older answer without it still reads.
      expect(Detail.parse(detailJson(app)).declarations, isEmpty);
      final declared = Detail.parse({...detailJson(app), 'declarations': [
        {'item': 'registration', 'answer': 'absent'}, {'item': 'PH05', 'answer': 'unable'},
      ]});
      expect(declared.declarations, {'registration': 'absent', 'PH05': 'unable'});
      for (final bad in [
        [{'item': 'PH05', 'answer': 'maybe'}],
        [{'item': '<b>', 'answer': 'absent'}],
        [{'item': 'PH05', 'answer': 'absent'}, {'item': 'PH05', 'answer': 'unable'}],
        [{'item': 'PH05', 'answer': 'absent', 'approved': true}],
      ]) {
        expect(() => Detail.parse({...detailJson(app), 'declarations': bad}), throwsA(isA<ResponseShapeError>()));
      }
    });

    test('en-têtes de preuve, no-store exigé, codes de refus lus, image JPEG vérifiée', () async {
      final server = Server();
      final session = ClientSession(id(), id(), token);
      final admin = AdminSession(adminToken, const ['ADMISSION']);
      server.on('GET /api/v1/admin/work-items', (_) => json(200, []));
      expect(await server.api().workItems(session, 'c' * 32, admin), isEmpty);
      final request = server.requests.single;
      expect(request.url.query, 'category=admission');
      expect(request.headers['Authorization'], 'Bearer $token');
      expect(request.headers['X-Waka-Admin-Session'], adminToken);
      expect(request.headers['X-Waka-Client-Instance'], 'c' * 32);
      server.routes['GET /api/v1/admin/work-items'] = [(_) => http.Response('[]', 200, headers: {'content-type': 'application/json'})];
      await expectLater(server.api().workItems(session, 'c' * 32, admin), throwsA(isA<ApiProblem>()), reason: 'sans no-store');
      final photo = id();
      server.on('GET /api/v1/admin/private-files/$photo/content', (_) => http.Response('not an image', 200,
          headers: {'content-type': 'image/jpeg', 'cache-control': 'no-store'}));
      await expectLater(server.api().image(session, 'c' * 32, admin, photo: true, id: photo),
          throwsA(isA<ApiProblem>().having((p) => p.uncertain, 'uncertain', isTrue)));
      server.on('GET /api/v1/admin/driver-documents/$photo/content', (_) => problem(403, 'ACTION_NOT_ALLOWED'));
      await expectLater(server.api().image(session, 'c' * 32, admin, photo: false, id: photo),
          throwsA(isA<ApiProblem>().having((p) => p.code, 'code', 'ACTION_NOT_ALLOWED')));
    });
  });

  group('Connexion agent', () {
    const resetId = '00000000-0000-4000-8000-0000000000aa';
    const email = 'paul.etoa@gmail.com', password = 'Ndole-et-plantain-2026';
    http.Response sessionAnswer() => json(200, {'sessionId': id(), 'accountId': id(), 'tokenType': 'Bearer', 'token': token,
      'absoluteExpiresAt': now(), 'idleExpiresAt': now()});

    test('adresse et mot de passe, puis enrôlement puis code : session d’administration en mémoire seulement', () async {
      final server = Server();
      server.on('POST /api/v1/auth/email-sessions', (_) => sessionAnswer());
      final session = AgentSession(server.api());
      expect(session.step, AgentStep.signIn);
      await session.signIn(' $email ', password);
      final signIn = server.requests.single;
      expect(jsonDecode(signIn.body), {'email': email, 'password': password, 'clientInstanceRef': session.clientRef});
      expect(signIn.headers['Idempotency-Key'], isNull);
      expect(signIn.url.query, isEmpty, reason: 'nothing private in the address');
      expect(session.step, AgentStep.secondFactor);
      expect(session.admin, isNull, reason: 'no administration without the authenticator code');
      server.on('POST /api/v1/admin/sessions', (_) => problem(409, 'ENROLLMENT_REQUIRED'));
      server.on('POST /api/v1/admin/second-factor/enrollments', (_) => json(201,
          {'secret': 'JBSWY3DPEHPK3PXPJBSWY3DP', 'otpauthUri': 'otpauth://totp/Ouimoon%3Aadministration?secret=JBSWY3DPEHPK3PXPJBSWY3DP'}));
      await session.openWithAuthenticator('111111');
      expect(session.step, AgentStep.enrollment);
      expect(session.enrollment!.secret, 'JBSWY3DPEHPK3PXPJBSWY3DP');
      server.on('POST /api/v1/admin/second-factor/confirmations', (_) =>
          http.Response('', 204, headers: {'cache-control': 'no-store'}));
      await session.confirmEnrollment('222222');
      expect(session.enrollment, isNull);
      server.routes['POST /api/v1/admin/sessions'] = [(_) => json(201, {'adminSessionToken': adminToken,
        'adminSessionId': id(), 'functions': ['ADMISSION', 'AUDIT'], 'idleExpiresAt': now(), 'absoluteExpiresAt': now(), 'serverTime': now()})];
      await session.openWithAuthenticator('333333');
      expect(session.step, AgentStep.ready);
      expect(session.canExamine, isTrue);
      server.on('POST /api/v1/admin/sessions/current/revocations', (_) => http.Response('', 204, headers: {'cache-control': 'no-store'}));
      final signedIn = session.client!.sessionId;
      server.on('POST /api/v1/auth/sessions/$signedIn/revocations', (_) => http.Response('', 204, headers: {'cache-control': 'no-store'}));
      await session.logout();
      expect(server.requests.where((r) => r.url.path == '/api/v1/auth/sessions/$signedIn/revocations'), hasLength(1),
          reason: 'la déconnexion ferme aussi la session de connexion');
      expect(session.step, AgentStep.signIn);
      expect(session.client, isNull);
      expect(session.admin, isNull);
    });

    test('première connexion : QR code demandé directement, sans code à inventer ; code mal saisi jamais envoyé', () async {
      final server = Server();
      server.on('POST /api/v1/auth/email-sessions', (_) => sessionAnswer());
      server.on('POST /api/v1/admin/second-factor/enrollments', (_) => problem(409, 'ALREADY_ENROLLED'));
      server.on('POST /api/v1/admin/second-factor/enrollments', (_) => json(201,
          {'secret': 'JBSWY3DPEHPK3PXPJBSWY3DP', 'otpauthUri': 'otpauth://totp/Ouimoon%3Aadministration?secret=JBSWY3DPEHPK3PXPJBSWY3DP'}));
      final session = AgentSession(server.api());
      await session.signIn(email, password);
      await session.openWithAuthenticator('12345');
      expect(session.error, contains('Saisis les 6 chiffres'));
      await session.openWithAuthenticator('12a456');
      expect(server.requests, hasLength(1), reason: 'a malformed code never reaches the server');
      expect(AgentSession.digitsOnly(' 123 456 '), '123456');
      expect(AgentSession.digitsOnly('123-456'), '123456');
      await session.startEnrollment();
      expect(session.step, AgentStep.secondFactor, reason: 'an authenticator already configured is never replaced here');
      expect(session.error, contains('déjà configurée'));
      await session.startEnrollment();
      expect(session.step, AgentStep.enrollment);
      expect(server.requests.last.body, isEmpty);
      expect(server.requests.last.headers['Authorization'], 'Bearer $token');
      session.backToSecondFactor();
      expect(session.step, AgentStep.secondFactor);
      expect(session.enrollment, isNull, reason: 'the secret leaves memory when the QR code is closed');
    });

    testWidgets('le QR code s’affiche avec la clé de secours et se lit sans service extérieur', (tester) async {
      final server = Server();
      server.on('POST /api/v1/auth/email-sessions', (_) => sessionAnswer());
      server.on('POST /api/v1/admin/second-factor/enrollments', (_) => json(201,
          {'secret': 'JBSWY3DPEHPK3PXPJBSWY3DP', 'otpauthUri': 'otpauth://totp/Ouimoon%3Aadministration?secret=JBSWY3DPEHPK3PXPJBSWY3DP&issuer=Ouimoon&algorithm=SHA1&digits=6&period=30'}));
      final session = AgentSession(server.api());
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.runAsync(() => session.signIn(email, password));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: ListenableBuilder(listenable: session,
          builder: (_, _) => LoginPanel(session: session)))));
      expect(find.text('Première connexion : afficher le QR code'), findsOneWidget);
      await tester.tap(find.text('Première connexion : afficher le QR code'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      expect(session.step, AgentStep.enrollment);
      expect(find.bySemanticsLabel(RegExp('QR code de configuration')), findsOneWidget);
      expect(find.text('JBSWY3DPEHPK3PXPJBSWY3DP'), findsOneWidget);
      expect(find.text('Mon application est déjà configurée'), findsOneWidget);
      expect(server.requests.where((r) => r.url.host != 'localhost'), isEmpty);
    });

    test('un refus ne dit pas si l’adresse ou le mot de passe est faux ; trop d’essais ; adresse mal formée jamais envoyée',
        () async {
      final server = Server();
      server.on('POST /api/v1/auth/email-sessions', (_) => problem(401, 'AUTHENTICATION_REQUIRED'));
      server.on('POST /api/v1/auth/email-sessions', (_) => problem(429, 'RATE_LIMITED'));
      final session = AgentSession(server.api());
      await session.signIn(email, 'pas-le-bon-2026');
      expect(session.error, 'Adresse ou mot de passe incorrect.');
      expect(session.step, AgentStep.signIn);
      await session.signIn(email, 'pas-le-bon-2026');
      expect(session.error, 'Trop d’essais. Réessaie dans 15 minutes.');
      await session.signIn('paul.etoa', password);
      expect(session.error, contains('Vérifie ton adresse e-mail'));
      await session.signIn(email, '');
      expect(server.requests, hasLength(2));
    });

    test('mot de passe oublié : code à l’adresse, mot de passe refusé garde le code, puis second facteur', () async {
      final server = Server();
      server.on('POST /api/v1/auth/password-resets', (_) => json(202, {'resetId': resetId}));
      server.on('POST /api/v1/auth/password-resets/$resetId/verifications', (_) => problem(401, 'AUTHENTICATION_REQUIRED'));
      server.on('POST /api/v1/auth/password-resets/$resetId/verifications', (_) => problem(422, 'INVALID_REQUEST'));
      server.on('POST /api/v1/auth/password-resets/$resetId/verifications', (_) => sessionAnswer());
      final session = AgentSession(server.api());
      session.startReset();
      expect(session.step, AgentStep.reset);
      await session.requestReset(email);
      expect(jsonDecode(server.requests.single.body), {'email': email, 'clientInstanceRef': session.clientRef});
      expect(session.resetEmail, email);
      await session.confirmReset('135790', 'court');
      expect(session.error, contains('au moins 10 caractères'));
      expect(server.requests, hasLength(1), reason: 'a password too short is never sent');
      await session.confirmReset('135790', password);
      expect(session.error, 'Code incorrect ou expiré.');
      await session.confirmReset('246801', 'motdepasse123');
      expect(session.error, contains('pas trop courant'));
      expect(session.resetEmail, email, reason: 'the code stays valid');
      await session.confirmReset('246801', password);
      final last = jsonDecode(server.requests.last.body) as Map;
      expect(last, {'code': '246801', 'password': password, 'clientInstanceRef': session.clientRef});
      expect(session.step, AgentStep.secondFactor);
      expect(session.resetEmail, isNull);
      expect(session.admin, isNull);
    });

    test('un service d’e-mail fermé est dit clairement ; le retour abandonne le code', () async {
      final server = Server();
      server.on('POST /api/v1/auth/password-resets', (_) => problem(503, 'SERVICE_UNAVAILABLE'));
      server.on('POST /api/v1/auth/password-resets', (_) => json(202, {'resetId': resetId}));
      final session = AgentSession(server.api());
      session.startReset();
      await session.requestReset(email);
      expect(session.error, 'L’envoi des e-mails n’est pas encore ouvert. Utilise Google pour l’instant.');
      await session.requestReset(email);
      expect(session.resetEmail, email);
      session.backToSignIn();
      expect(session.step, AgentStep.signIn);
      expect(session.resetEmail, isNull);
    });

    testWidgets('l’écran de connexion : adresse, mot de passe masqué avec l’œil, mot de passe oublié', (tester) async {
      final server = Server();
      final session = AgentSession(server.api());
      await tester.pumpWidget(MaterialApp(home: AdminHome(session: session)));
      expect(find.text('Connexion agent'), findsOneWidget);
      expect(find.textContaining('SMS'), findsNothing);
      expect(find.textContaining('numéro'), findsNothing);
      final passwordField = find.byKey(const ValueKey('Mot de passe'));
      expect(tester.widget<TextField>(passwordField).obscureText, isTrue);
      await tester.tap(find.byTooltip('Afficher le mot de passe'));
      await tester.pump();
      expect(tester.widget<TextField>(passwordField).obscureText, isFalse);
      expect(find.text('Se déconnecter'), findsNothing);
      await tester.tap(find.text('Mot de passe oublié ?'));
      await tester.pump();
      expect(find.text('Mot de passe oublié'), findsOneWidget);
      expect(find.text('Recevoir un code'), findsOneWidget);
      await tester.tap(find.text('Retour à la connexion'));
      await tester.pump();
      expect(find.text('Connexion agent'), findsOneWidget);
    });
  });

  group('Écran d’examen', () {
    Future<(Server, AgentSession)> ready(WidgetTester tester, Map<String, Object?> detail, String app) async {
      final server = Server();
      final session = AgentSession(server.api());
      // Directly in the ready state, as after a successful login.
      await tester.runAsync(() async {
        server.on('POST /api/v1/auth/email-sessions', (_) => json(200,
            {'sessionId': id(), 'accountId': id(), 'tokenType': 'Bearer', 'token': token, 'absoluteExpiresAt': now(), 'idleExpiresAt': now()}));
        server.on('POST /api/v1/admin/sessions', (_) => json(201, {'adminSessionToken': adminToken, 'adminSessionId': id(),
          'functions': ['ADMISSION'], 'idleExpiresAt': now(), 'absoluteExpiresAt': now(), 'serverTime': now()}));
        await session.signIn('paul.etoa@gmail.com', 'Ndole-et-plantain-2026');
        await session.openWithAuthenticator('123456');
      });
      server.on('GET /api/v1/admin/driver-applications/$app', (_) => json(200, detail));
      await tester.pumpWidget(MaterialApp(home: ReviewPage(session: session, applicationId: app)));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      return (server, session);
    }

    testWidgets('exigence à confirmer : avertissement et approbation impossible', (tester) async {
      tester.view.physicalSize = const Size(1200, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final app = id();
      await ready(tester, detailJson(app), app);
      expect(find.textContaining('encore à confirmer par Ouimoon'), findsWidgets);
      await tester.tap(find.text('Approuver'));
      await tester.enterText(find.widgetWithText(TextField, 'Motif (code)'), 'ALL_CONDITIONS_MET');
      await tester.pump();
      final button = find.widgetWithText(FilledButton, 'Enregistrer la décision');
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      expect(find.text('Approbation impossible : une exigence de ce dossier est encore à confirmer par Ouimoon.'), findsOneWidget);
    });

    testWidgets('correction ciblée : une seule pièce, même clé si la réponse se perd', (tester) async {
      tester.view.physicalSize = const Size(1200, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final app = id();
      final detail = detailJson(app);
      final (server, _) = await ready(tester, detail, app);
      var attempts = 0;
      server.on('POST /api/v1/admin/driver-applications/$app/decisions', (request) {
        attempts++;
        if (attempts == 1) throw http.ClientException('lost');
        return json(201, {'applicationId': app});
      });
      await tester.tap(find.text('À corriger').last);
      await tester.pump();
      await tester.enterText(find.widgetWithText(TextField, 'Motif de correction (code)'), 'COVER_NOT_SHOWN');
      await tester.enterText(find.widgetWithText(TextField, 'Motif (code)'), 'DOCUMENT_TO_REPLACE');
      await tester.pump();
      final button = find.widgetWithText(FilledButton, 'Enregistrer la décision');
      await tester.tap(button);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      expect(find.textContaining('Pas de réponse fiable'), findsOneWidget);
      await tester.tap(button);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      final posts = server.requests.where((r) => r.method == 'POST' && r.url.path.endsWith('/decisions')).toList();
      expect(posts, hasLength(2));
      expect(posts.map((r) => r.headers['Idempotency-Key']).toSet(), hasLength(1));
      final body = jsonDecode(posts.last.body) as Map<String, dynamic>;
      expect(body['action'], 'request_correction');
      expect(body['expectedVersion'], 3);
      expect(body['photoDecisions'], isEmpty, reason: 'aucune photo jugée : rien d’envoyé pour elles');
      expect(body['documentDecisions'], [
        {'documentId': ((detail['requirements'] as List).first as Map)['documentId'], 'result': 'to_correct', 'reasonCode': 'COVER_NOT_SHOWN'},
      ]);
      expect(body.containsKey('documentType'), isFalse);
    });

    testWidgets('v2 : approbation avec dérogation motivée, jamais pour l’identité', (tester) async {
      tester.view.physicalSize = const Size(1200, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final app = id(), identity = id();
      final detail = detailJson(app, toConfirm: false);
      final requirements = detail['requirements'] as List;
      (requirements.first as Map)['requiredForSubmission'] = false;
      requirements.insert(0, {'code': 'IDENTITY', 'document': 'Pièce d’identité', 'explanation': 'Une phrase.',
        'status': 'established', 'requiredForSubmission': true, 'documentId': identity, 'reviewState': 'accepted',
        'validUntil': null, 'expired': false, 'satisfied': true});
      requirements.add({'code': 'PUBLIC_TRANSPORT_CARD', 'document': 'Carte bleue du taxi', 'explanation': 'Une phrase.',
        'status': 'established', 'requiredForSubmission': false, 'documentId': null, 'reviewState': null,
        'validUntil': null, 'expired': false, 'satisfied': false});
      // Founder, 6 December 2026: the approval waits for an accepted identity video.
      detail['identityVideo'] = {'videoId': id(), 'state': 'accepted', 'reasonCode': null, 'contentAvailable': true};
      final (server, _) = await ready(tester, detail, app);
      server.on('POST /api/v1/admin/driver-applications/$app/decisions', (_) => json(201, {'applicationId': app}));
      await tester.tap(find.text('Approuver'));
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.tap(find.widgetWithText(ChoiceChip, 'Acceptable').at(i));
      }
      await tester.enterText(find.widgetWithText(TextField, 'Motif (code)'), 'ALL_CONDITIONS_MET');
      await tester.pump();
      expect(find.textContaining('juge chaque pièce fournie « acceptable », ou déroge'), findsOneWidget);
      expect(find.textContaining('Approuver sans : Pièce d’identité'), findsNothing, reason: 'identité jamais dérogeable');
      await tester.tap(find.textContaining('Approuver sans : Carte bleue du taxi'));
      await tester.tap(find.textContaining('Approuver sans : Attestation d’assurance'));
      await tester.pump();
      await tester.enterText(find.widgetWithText(TextField, 'Motif de dérogation · PUBLIC_TRANSPORT_CARD'), 'TO_PROVIDE_LATER');
      await tester.enterText(find.widgetWithText(TextField, 'Motif de dérogation · INSURANCE'), 'TO_PROVIDE_LATER');
      await tester.pump();
      final button = find.widgetWithText(FilledButton, 'Enregistrer la décision');
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
      await tester.tap(button);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      final body = jsonDecode(server.requests.lastWhere((r) => r.url.path.endsWith('/decisions')).body) as Map<String, dynamic>;
      expect(body['action'], 'approve');
      expect((body['waivers'] as List).map((w) => (w as Map)['code']).toSet(), {'PUBLIC_TRANSPORT_CARD', 'INSURANCE'});
      expect(body['documentDecisions'], isEmpty, reason: 'la pièce dérogée n’est pas jugée en plus');
      expect(body['photoDecisions'], hasLength(6));
    });  });

  group('Équipe (K42)', () {
    Map<String, Object?> member(String post, String? level, {String? email, bool you = false, bool manageable = false}) => {
      'accountId': id(), 'email': email, 'post': post, 'level': level, 'since': post == 'SUPER_ADMIN' ? null : now(),
      'secondFactorActive': true, 'lastAdminSessionAt': now(), 'you': you, 'manageable': manageable, 'emailBudgetGrantId': null,
    };
    Map<String, Object?> invitation(String email, String post, String level) => {
      'invitationId': id(), 'email': email, 'post': post, 'level': level, 'createdAt': now(), 'expiresAt': now(),
      'state': 'pending', 'cancellable': true,
    };

    Future<(Server, AgentSession)> ready(WidgetTester tester, List<String> functions, Map<String, Object?> team) async {
      final server = Server();
      final session = AgentSession(server.api());
      await tester.runAsync(() async {
        server.on('POST /api/v1/auth/email-sessions', (_) => json(200,
            {'sessionId': id(), 'accountId': id(), 'tokenType': 'Bearer', 'token': token, 'absoluteExpiresAt': now(), 'idleExpiresAt': now()}));
        server.on('POST /api/v1/admin/sessions', (_) => json(201, {'adminSessionToken': adminToken, 'adminSessionId': id(),
          'functions': functions, 'idleExpiresAt': now(), 'absoluteExpiresAt': now(), 'serverTime': now()}));
        await session.signIn('paul.etoa@gmail.com', 'Ndole-et-plantain-2026');
        await session.openWithAuthenticator('123456');
      });
      server.on('GET /api/v1/admin/team', (_) => json(200, team));
      server.on('GET /api/v1/admin/work-items', (_) => json(200, []));
      server.on('GET /api/v1/admin/grants', (_) => json(200, []));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Workspace(session: session))));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      return (server, session);
    }

    test('lecture stricte : le fondateur et ses nouvelles fonctions sont acceptés, un poste inconnu refusé', () {
      final session = AdminSession.parse({'adminSessionToken': adminToken, 'adminSessionId': id(),
        'functions': ['ADMISSION', 'ASSISTANCE', 'FINANCE', 'AUDIT', 'HABILITATIONS', 'PRIVACY', 'TEAM', 'STATISTICS', 'MEDIA'],
        'idleExpiresAt': now(), 'absoluteExpiresAt': now(), 'serverTime': now()});
      expect(session.functions, hasLength(9), reason: 'sans cela la connexion du fondateur serait refusée');
      final view = {'members': [member('SUPER_ADMIN', null, you: true)], 'invitations': [], 'assignable': []};
      expect(TeamView.parse(view).members.single.superAdmin, isTrue);
      for (final bad in [
        {...view, 'members': [member('DIRECTEUR', 'CHEF')]},
        {...view, 'members': [{...member('SUPER_ADMIN', null), 'manageable': true}]},
        {...view, 'members': [member('SERVICE_CLIENT', 'GRAND_CHEF')]},
        {...view, 'assignable': [{'post': 'SUPPLEANT', 'level': 'CHEF', 'label': 'x', 'extra': 1}]},
        {...view, 'members': [member('RH', 'MEMBRE', email: 'pas une adresse')]},
      ]) {
        expect(() => TeamView.parse(bad), throwsA(isA<ResponseShapeError>()));
      }
    });

    testWidgets('un responsable invite un membre de son service, après confirmation', (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final (server, _) = await ready(tester, ['ASSISTANCE', 'TEAM'], {
        'members': [member('SERVICE_CLIENT', 'CHEF', email: 'paul.etoa@gmail.com', you: true),
          member('SERVICE_CLIENT', 'MEMBRE', email: 'amina.nkoulou@yahoo.fr', manageable: true)],
        'invitations': [],
        'assignable': [{'post': 'SERVICE_CLIENT', 'level': 'MEMBRE', 'label': 'Service client'}],
      });
      expect(find.text('Assistance'), findsWidgets, reason: 'l’agent arrive sur son travail : l’assistance');
      await tester.tap(find.text('Équipe'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      expect(find.text('Équipe'), findsWidgets);
      expect(find.textContaining('amina.nkoulou@yahoo.fr'), findsOneWidget);
      expect(find.text('Changer de poste'), findsOneWidget, reason: 'seulement pour la personne qu’il peut gérer');
      await tester.enterText(find.widgetWithText(TextField, 'Son adresse e-mail'), 'Carine.Fouda@gmail.com');
      await tester.tap(find.byType(DropdownButtonFormField<AssignablePost>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Service client · membre').last);
      await tester.pumpAndSettle();
      server.on('POST /api/v1/admin/team/invitations', (request) => json(201, invitation('carine.fouda@gmail.com', 'SERVICE_CLIENT', 'MEMBRE')));
      await tester.tap(find.widgetWithText(FilledButton, 'Envoyer l’invitation'));
      await tester.pumpAndSettle();
      expect(find.text('Envoyer cette invitation ?'), findsOneWidget);
      expect(server.requests.where((r) => r.method == 'POST' && r.url.path.endsWith('/invitations')), isEmpty,
          reason: 'rien ne part sans confirmation');
      await tester.tap(find.widgetWithText(FilledButton, 'Envoyer l’invitation').last);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      final sent = server.requests.singleWhere((r) => r.method == 'POST' && r.url.path == '/api/v1/admin/team/invitations');
      expect(jsonDecode(sent.body), {'email': 'carine.fouda@gmail.com', 'post': 'SERVICE_CLIENT', 'level': 'MEMBRE'});
      expect(sent.headers['X-Waka-Admin-Session'], adminToken);
      expect(find.textContaining('Invitation envoyée à carine.fouda@gmail.com'), findsOneWidget);
    });

    testWidgets('un refus du serveur est expliqué en français', (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final (server, _) = await ready(tester, ['TEAM'], {
        'members': [], 'invitations': [],
        'assignable': [{'post': 'MARKETING', 'level': 'MEMBRE', 'label': 'Marketing'}],
      });
      await tester.enterText(find.widgetWithText(TextField, 'Son adresse e-mail'), 'bruno.mbarga@gmail.com');
      await tester.tap(find.byType(DropdownButtonFormField<AssignablePost>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Marketing · membre').last);
      await tester.pumpAndSettle();
      server.on('POST /api/v1/admin/team/invitations', (_) => problem(409, 'ALREADY_INVITED'));
      await tester.tap(find.widgetWithText(FilledButton, 'Envoyer l’invitation'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Envoyer l’invitation').last);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      expect(find.textContaining('Une invitation attend déjà cette adresse'), findsOneWidget);
    });

    testWidgets('sans aucune fonction de travail : « Tes outils arrivent bientôt », et rien d’autre', (tester) async {
      await tester.pumpWidget(MaterialApp(home: Workspace(session: AgentSession(Server().api()))));
      await tester.pumpAndSettle();
      expect(find.text('Tes outils arrivent bientôt'), findsOneWidget);
      expect(find.text('Candidatures'), findsNothing);
      expect(find.byType(NavigationBar), findsNothing, reason: 'une seule page : pas d’onglets');
    });

    testWidgets('un membre du design arrive sur sa médiathèque, plus sur « Tes outils arrivent bientôt »', (tester) async {
      await ready(tester, ['MEDIA'], {'members': [], 'invitations': [], 'assignable': []});
      expect(find.text('Médiathèque'), findsOneWidget);
      expect(find.text('Tes outils arrivent bientôt'), findsNothing);
      expect(find.text('Candidatures'), findsNothing);
    });
  });
}
