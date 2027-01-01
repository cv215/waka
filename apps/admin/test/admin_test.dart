import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/pages.dart';

import 'team_fixtures.dart' as f;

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
    // « À traiter » reads the pieces sent after an approval: none unless the test says otherwise.
    if (answers == null && request.method == 'GET' && request.url.path == '/api/v1/admin/driver-pieces') return json(200, {'items': [], 'next': null});
    // Nor any expired paper of a car (K99).
    if (answers == null && request.method == 'GET' && request.url.path == '/api/v1/admin/expired-car-papers') return json(200, []);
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
      server.on('GET /api/v1/admin/work-items', (_) => json(200, {'items': [], 'next': null}));
      expect(await server.api().workItems(session, 'c' * 32, admin), isEmpty);
      final request = server.requests.single;
      expect(request.url.query, 'category=admission');
      expect(request.headers['Authorization'], 'Bearer $token');
      expect(request.headers['X-Waka-Admin-Session'], adminToken);
      expect(request.headers['X-Waka-Client-Instance'], 'c' * 32);
      server.routes['GET /api/v1/admin/work-items'] = [(_) => http.Response('{"items":[],"next":null}', 200, headers: {'content-type': 'application/json'})];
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
      expect(session.error, startsWith('Adresse ou mot de passe incorrect.'));
      expect(session.error, contains('ouimoon.com'), reason: 'someone invited without an account yet knows what to do');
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

    // Founder, 12 December 2026: « je viens de donner un role à quelqu'un mais il a des difficulté à se connecter ».
    test('invité avec une adresse pas encore confirmée : « Confirmer mon adresse », puis le QR code', () async {
      final server = Server();
      server.on('POST /api/v1/auth/email-sessions', (_) => sessionAnswer());
      server.on('POST /api/v1/admin/sessions', (_) => problem(403, 'EMAIL_NOT_VERIFIED'));
      server.on('POST /api/v1/admin/sessions', (_) => problem(409, 'ENROLLMENT_REQUIRED'));
      server.on('POST /api/v1/admin/second-factor/enrollments', (_) => json(201,
          {'secret': 'JBSWY3DPEHPK3PXPJBSWY3DP', 'otpauthUri': 'otpauth://totp/Ouimoon%3Aadministration?secret=JBSWY3DPEHPK3PXPJBSWY3DP'}));
      server.on('POST /api/v1/auth/password-resets', (_) => json(202, {'resetId': resetId}));
      server.on('POST /api/v1/auth/password-resets/$resetId/verifications', (_) => sessionAnswer());
      final session = AgentSession(server.api());
      await session.signIn(email, password);
      expect(session.canConfirmAddress, isFalse, reason: 'nothing is offered before the server says so');
      await session.openWithAuthenticator('123456');
      expect(session.error, contains('pas encore confirmée'));
      expect(session.canConfirmAddress, isTrue);
      final signedIn = session.client!.sessionId;
      server.on('POST /api/v1/auth/sessions/$signedIn/revocations', (_) => http.Response('', 204, headers: {'cache-control': 'no-store'}));
      await session.confirmAddress();
      expect(session.step, AgentStep.reset);
      expect(session.confirmingAddress, isTrue);
      expect(session.resetEmail, email);
      expect(jsonDecode(server.requests.firstWhere((r) => r.url.path == '/api/v1/auth/password-resets').body),
          {'email': email, 'clientInstanceRef': session.clientRef}, reason: 'the code goes to the address typed at the sign-in');
      expect(server.requests.where((r) => r.url.path == '/api/v1/auth/sessions/$signedIn/revocations'), hasLength(1),
          reason: 'the previous sign-in is closed');
      await session.confirmReset('246801', password);
      expect(session.step, AgentStep.secondFactor);
      expect(session.confirmingAddress, isFalse);
      expect(session.error, contains('Adresse confirmée'));
      expect(session.canConfirmAddress, isFalse);
      await session.openWithAuthenticator('123456');
      expect(session.step, AgentStep.enrollment, reason: 'with the address confirmed, the post is given and the QR code comes');
    });

    test('compte sans accès : message qui dit quoi faire, sans bouton ; la page QR aussi', () async {
      final server = Server();
      server.on('POST /api/v1/auth/email-sessions', (_) => sessionAnswer());
      server.on('POST /api/v1/admin/sessions', (_) => problem(403, 'ACTION_NOT_ALLOWED'));
      server.on('POST /api/v1/admin/second-factor/enrollments', (_) => problem(403, 'EMAIL_NOT_VERIFIED'));
      final session = AgentSession(server.api());
      await session.signIn(email, password);
      await session.openWithAuthenticator('123456');
      expect(session.error, contains('adresse exacte qui l’a reçue'));
      expect(session.canConfirmAddress, isFalse);
      await session.startEnrollment();
      expect(session.step, AgentStep.secondFactor);
      expect(session.canConfirmAddress, isTrue, reason: 'the QR code button leads to the same confirmation');
    });

    testWidgets('le bouton « Confirmer mon adresse » apparaît puis ouvre la saisie du code', (tester) async {
      final server = Server();
      server.on('POST /api/v1/auth/email-sessions', (_) => sessionAnswer());
      server.on('POST /api/v1/admin/sessions', (_) => problem(403, 'EMAIL_NOT_VERIFIED'));
      server.on('POST /api/v1/auth/password-resets', (_) => json(202, {'resetId': resetId}));
      final session = AgentSession(server.api());
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        await session.signIn(email, password);
        await session.openWithAuthenticator('123456');
        final signedIn = session.client!.sessionId;
        server.on('POST /api/v1/auth/sessions/$signedIn/revocations', (_) => http.Response('', 204, headers: {'cache-control': 'no-store'}));
      });
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: ListenableBuilder(listenable: session,
          builder: (_, _) => LoginPanel(session: session)))));
      expect(find.text('Confirmer mon adresse'), findsOneWidget);
      await tester.tap(find.text('Confirmer mon adresse'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      expect(find.text('Confirmer ton adresse'), findsOneWidget);
      expect(find.textContaining('le même'), findsOneWidget);
      expect(find.byKey(const ValueKey('code')), findsOneWidget);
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

    Finder reasonList(String label, [int index = 0]) => find.descendant(
        of: find.byWidgetPredicate((w) => w is InputDecorator && w.decoration.labelText == label).at(index),
        matching: find.byType(DropdownButton<String>));
    String? reasonOf(WidgetTester tester, String label, [int index = 0]) =>
        tester.widget<DropdownButton<String>>(reasonList(label, index)).value;
    String action(WidgetTester tester) => tester.widget<SegmentedButton<String>>(find.byType(SegmentedButton<String>)).selected.single;
    TextEditingController explanation(WidgetTester tester) =>
        tester.widget<TextField>(find.widgetWithText(TextField, 'Explication pour le candidat (facultative)')).controller!;
    Future<void> pick(WidgetTester tester, Finder list, String item) async {
      await tester.tap(list);
      await tester.pumpAndSettle();
      await tester.tap(find.text(item).last);
      await tester.pumpAndSettle();
    }
    Map<String, Object?> complete(String app) {
      final detail = detailJson(app, toConfirm: false);
      detail['identityVideo'] = {'videoId': id(), 'state': 'accepted', 'reasonCode': null, 'contentAvailable': true};
      return detail;
    }
    Future<Map<String, dynamic>> send(WidgetTester tester, Server server, String app) async {
      server.on('POST /api/v1/admin/driver-applications/$app/decisions', (_) => json(201, {'applicationId': app}));
      final button = find.widgetWithText(FilledButton, 'Enregistrer la décision');
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
      await tester.tap(button);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      return jsonDecode(server.requests.lastWhere((r) => r.url.path.endsWith('/decisions')).body) as Map<String, dynamic>;
    }
    void tall(WidgetTester tester) {
      tester.view.physicalSize = const Size(1200, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
    }

    testWidgets('exigence à confirmer : avertissement et approbation impossible', (tester) async {
      tall(tester);
      final app = id();
      await ready(tester, detailJson(app), app);
      expect(find.textContaining('encore à confirmer par Ouimoon'), findsWidgets);
      expect(reasonOf(tester, 'Motif'), isNull, reason: 'rien de jugé : rien de prérempli');
      expect(explanation(tester).text, isEmpty);
      await tester.tap(find.text('Approuver'));
      await tester.pumpAndSettle();
      expect(reasonOf(tester, 'Motif'), 'APPLICATION_COMPLETE');
      final button = find.widgetWithText(FilledButton, 'Enregistrer la décision');
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      expect(find.text('Approbation impossible : une exigence de ce dossier est encore à confirmer par Ouimoon.'), findsOneWidget);
    });

    testWidgets('correction ciblée : une seule pièce, motifs saisis à la main, même clé si la réponse se perd', (tester) async {
      tall(tester);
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
      await tester.pumpAndSettle();
      expect(reasonOf(tester, 'Motif de correction'), 'DOCUMENT_UNREADABLE', reason: 'motif de la pièce proposé d’office');
      expect(reasonOf(tester, 'Motif'), 'DOCUMENT_UNREADABLE');
      expect(explanation(tester).text, contains('• Attestation d’assurance : photo illisible ou floue.'));
      // « Autre code… » : l'examinateur garde la main sur les deux motifs.
      await pick(tester, reasonList('Motif de correction'), 'Autre code…');
      await tester.enterText(find.widgetWithText(TextFormField, 'Motif de correction (code)'), 'COVER_NOT_SHOWN');
      await pick(tester, reasonList('Motif'), 'Autre code…');
      await tester.enterText(find.widgetWithText(TextField, 'Motif (code)'), 'DOCUMENT_TO_REPLACE');
      await tester.pump();
      expect(explanation(tester).text, contains('• Attestation d’assurance : à reprendre.'));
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
      expect(body['reasonCode'], 'DOCUMENT_TO_REPLACE');
      expect(body['expectedVersion'], 3);
      expect(body['photoDecisions'], isEmpty, reason: 'aucune photo jugée : rien d’envoyé pour elles');
      expect(body['documentDecisions'], [
        {'documentId': ((detail['requirements'] as List).first as Map)['documentId'], 'result': 'to_correct', 'reasonCode': 'COVER_NOT_SHOWN'},
      ]);
      expect(body.containsKey('documentType'), isFalse);
    });

    testWidgets('v2 : approbation avec dérogation motivée, jamais pour l’identité', (tester) async {
      tall(tester);
      final app = id(), identity = id();
      final detail = complete(app);
      final requirements = detail['requirements'] as List;
      (requirements.first as Map)['requiredForSubmission'] = false;
      requirements.insert(0, {'code': 'IDENTITY', 'document': 'Pièce d’identité', 'explanation': 'Une phrase.',
        'status': 'established', 'requiredForSubmission': true, 'documentId': identity, 'reviewState': 'accepted',
        'validUntil': null, 'expired': false, 'satisfied': true});
      requirements.add({'code': 'PUBLIC_TRANSPORT_CARD', 'document': 'Carte bleue du taxi', 'explanation': 'Une phrase.',
        'status': 'established', 'requiredForSubmission': false, 'documentId': null, 'reviewState': null,
        'validUntil': null, 'expired': false, 'satisfied': false});
      final (server, _) = await ready(tester, detail, app);
      expect(reasonOf(tester, 'Motif'), 'MISSING_ITEMS', reason: 'la carte bleue manque : correction proposée dès l’ouverture');
      expect(explanation(tester).text, contains('• Carte bleue (transport public) : manquant, à envoyer.'));
      await tester.tap(find.text('Approuver'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 6; i++) {
        await tester.tap(find.widgetWithText(ChoiceChip, 'Acceptable').at(i));
      }
      await tester.pumpAndSettle();
      expect(reasonOf(tester, 'Motif'), 'APPLICATION_COMPLETE');
      expect(find.textContaining('juge chaque pièce fournie « acceptable », ou déroge'), findsOneWidget);
      expect(find.textContaining('Approuver sans : Pièce d’identité'), findsNothing, reason: 'identité jamais dérogeable');
      await tester.tap(find.textContaining('Approuver sans : Carte bleue du taxi'));
      await tester.tap(find.textContaining('Approuver sans : Attestation d’assurance'));
      await tester.pump();
      await tester.enterText(find.widgetWithText(TextField, 'Motif de dérogation · PUBLIC_TRANSPORT_CARD'), 'TO_PROVIDE_LATER');
      await tester.enterText(find.widgetWithText(TextField, 'Motif de dérogation · INSURANCE'), 'TO_PROVIDE_LATER');
      await tester.pumpAndSettle();
      expect(reasonOf(tester, 'Motif'), 'APPROVED_WITH_WAIVER');
      final body = await send(tester, server, app);
      expect(body['action'], 'approve');
      expect(body['reasonCode'], 'APPROVED_WITH_WAIVER');
      expect(body['details'], allOf(contains('ton dossier est approuvé'), contains('• Carte bleue (transport public).'),
          contains('• Attestation d’assurance.')));
      expect((body['waivers'] as List).map((w) => (w as Map)['code']).toSet(), {'PUBLIC_TRANSPORT_CARD', 'INSURANCE'});
      expect(body['documentDecisions'], isEmpty, reason: 'la pièce dérogée n’est pas jugée en plus');
      expect(body['photoDecisions'], hasLength(6));
    });

    // Fondateur, 16 décembre 2026 : « valider un compte même sans toutes les pièces […] même sans motif de dérogation ».
    Map<String, Object?> person(String code, {String? document, String? review}) => {'code': code, 'document': code,
      'explanation': 'Une phrase.', 'status': 'established', 'requiredForSubmission': true, 'documentId': document,
      'reviewState': review, 'validUntil': null, 'expired': false, 'satisfied': review == 'accepted'};
    Map<String, Object?> incomplete(String app, String level, {bool own = false, bool identity = false}) {
      final detail = detailJson(app, category: 'private', toConfirm: false);
      detail['photos'] = [];
      detail['approvalLevel'] = level;
      detail['own'] = own;
      detail['identityVideo'] = null;
      final insurance = {...person('INSURANCE'), 'requiredForSubmission': false};
      detail['requirements'] = [
        person('IDENTITY', document: identity ? id() : null, review: identity ? 'accepted' : null),
        person('DRIVING_LICENCE', document: identity ? id() : null, review: identity ? 'received' : null),
        insurance,
      ];
      final application = detail['application'] as Map;
      final fields = [for (final k in (application['vehicleFields'] as Map).keys) k as String];
      detail['application'] = <String, Object?>{...application.cast<String, Object?>(),
        'vehicleFields': {for (final k in fields) k: null}, 'missingVehicleFields': fields};
      return detail;
    }

    testWidgets('dossier pas encore envoyé : tout se lit, aucune décision proposée', (tester) async {
      tall(tester);
      final app = id();
      final detail = incomplete(app, 'founder', identity: true);
      detail['application'] = {...(detail['application'] as Map).cast<String, Object?>(), 'state': 'draft'};
      detail['submittedAt'] = null;
      await ready(tester, detail, app);
      expect(find.textContaining('commencé, pas encore envoyé'), findsOneWidget);
      expect(find.textContaining('la décision s’ouvre seulement quand il envoie son dossier'), findsOneWidget);
      expect(find.text('Afficher (lecture tracée)'), findsWidgets);
      expect(find.byType(ChoiceChip), findsNothing, reason: 'rien à juger avant l’envoi');
      expect(find.text('Approuver'), findsNothing);
      expect(find.text('Enregistrer la décision'), findsNothing);
    });

    testWidgets('le fondateur valide son propre dossier vide, sans motif, en sachant ce qui manque', (tester) async {
      tall(tester);
      final app = id();
      final (server, _) = await ready(tester, incomplete(app, 'founder', own: true), app);
      expect(find.byKey(const Key('own-file')), findsOneWidget);
      await tester.tap(find.text('Approuver'));
      await tester.pumpAndSettle();
      expect(find.byType(DropdownButton<String>), findsNothing, reason: 'aucun motif demandé');
      expect(find.byType(SwitchListTile), findsNothing, reason: 'aucune dérogation à cocher');
      expect(find.text('• Les 6 photos de la voiture : non fournies'), findsOneWidget);
      expect(find.text('• Vidéo d’identité : pas encore acceptée'), findsOneWidget);
      expect(find.textContaining('sans pièce d’identité ni permis vérifiés'), findsOneWidget);
      expect(find.textContaining('Aucune demande ne lui arrivera'), findsOneWidget);
      final body = await send(tester, server, app);
      expect(body['action'], 'approve');
      expect(body['reasonCode'], 'APPROVED_WITH_WAIVER');
      expect(body.containsKey('waivers'), isFalse, reason: 'le serveur note lui-même ce qui manquait');
    });

    testWidgets('le chef examinateur : sans motif, mais jamais sans identité ni permis', (tester) async {
      tall(tester);
      final empty = id();
      await ready(tester, incomplete(empty, 'chief'), empty);
      await tester.tap(find.text('Approuver'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Il faut au moins la pièce d’identité et le permis'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Enregistrer la décision')).onPressed, isNull);
      await tester.pumpWidget(const SizedBox());

      final app = id();
      final (server, _) = await ready(tester, incomplete(app, 'chief', identity: true), app);
      await tester.tap(find.text('Approuver'));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Enregistrer la décision')).onPressed, isNull,
          reason: 'le permis envoyé n’est pas encore jugé');
      await tester.tap(find.widgetWithText(ChoiceChip, 'Acceptable').last);
      await tester.pumpAndSettle();
      // Founder, 16 December 2026: the end date read on the licence, or the box saying there is none.
      final button = find.widgetWithText(FilledButton, 'Enregistrer la décision'), field = find.widgetWithText(TextField, 'Date de fin lue sur la pièce');
      expect(field, findsOneWidget);
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      expect(find.textContaining('Écris la date de fin lue sur chaque pièce'), findsOneWidget);
      await tester.enterText(field, '01012020');
      await tester.pumpAndSettle();
      expect(find.text('01/01/2020'), findsOneWidget, reason: 'les barres s’écrivent seules');
      expect(find.textContaining('Cette date est passée'), findsOneWidget);
      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      final year = DateTime.now().year + 3;
      await tester.enterText(field, '1205$year');
      await tester.pumpAndSettle();
      expect(find.textContaining('prendra des clients sans'), findsNothing);
      final body = await send(tester, server, app);
      expect(body['reasonCode'], 'APPROVED_WITH_WAIVER');
      expect((body['documentDecisions'] as List).single, allOf(containsPair('result', 'acceptable'), containsPair('endDate', '$year-05-12')));
    });

    testWidgets('un examinateur ordinaire garde l’ancienne règle ; un niveau inconnu est refusé', (tester) async {
      tall(tester);
      final app = id();
      await ready(tester, incomplete(app, 'examiner'), app);
      await tester.tap(find.text('Approuver'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('free-approval')), findsNothing);
      expect(find.text('Dérogations'), findsOneWidget);
      expect(find.textContaining('la vidéo d’identité du candidat doit d’abord être acceptée'), findsOneWidget);
      expect(() => Detail.parse(incomplete(app, 'patron')), throwsA(isA<ResponseShapeError>()));
    });

    testWidgets('préremplissage : plusieurs éléments, puis décochés, sans écraser le texte de l’examinateur', (tester) async {
      tall(tester);
      final app = id();
      final detail = complete(app);
      final (server, _) = await ready(tester, detail, app);
      await tester.tap(find.widgetWithText(ChoiceChip, 'À corriger').at(1)); // PH02
      await tester.pumpAndSettle();
      expect(action(tester), 'request_correction');
      expect(reasonOf(tester, 'Motif de correction'), 'PLATE_UNREADABLE');
      expect(reasonOf(tester, 'Motif'), 'PLATE_UNREADABLE');
      expect(explanation(tester).text, contains('Photo « Arrière avec plaque lisible » : plaque d’immatriculation illisible.'));
      await tester.tap(find.widgetWithText(ChoiceChip, 'À corriger').last); // assurance
      await tester.pumpAndSettle();
      expect(reasonOf(tester, 'Motif'), 'SEVERAL_ITEMS_TO_CORRECT');
      expect(explanation(tester).text, allOf(contains('2 éléments sont à reprendre'), contains('Attestation d’assurance')));
      // L'examinateur réécrit l'explication : elle n'est plus jamais remplacée sans lui.
      await tester.enterText(find.widgetWithText(TextField, 'Explication pour le candidat (facultative)'), 'Mon texte à moi.');
      await tester.pump();
      await tester.tap(find.text('Ne pas juger').first); // PH02 n'est plus à corriger
      await tester.pumpAndSettle();
      expect(reasonOf(tester, 'Motif'), 'DOCUMENT_UNREADABLE', reason: 'le motif prérempli suit l’examen');
      expect(explanation(tester).text, 'Mon texte à moi.');
      await tester.tap(find.text('Reprendre l’explication proposée'));
      await tester.pumpAndSettle();
      expect(explanation(tester).text, allOf(contains('Un élément est à reprendre'), isNot(contains('plaque'))));
      // Un motif choisi par l'examinateur reste le sien ; « Reprendre le motif proposé » le ramène.
      await pick(tester, reasonList('Motif'), 'Pièces du véhicule à refaire · VEHICLE_DOCUMENTS_TO_CORRECT');
      await tester.tap(find.widgetWithText(ChoiceChip, 'À corriger').at(4)); // PH05
      await tester.pumpAndSettle();
      expect(reasonOf(tester, 'Motif'), 'VEHICLE_DOCUMENTS_TO_CORRECT');
      expect(find.textContaining('Reprendre le motif proposé : Plusieurs éléments à reprendre'), findsOneWidget);
      await tester.tap(find.text('Ne pas juger').first);
      await tester.pumpAndSettle();
      final body = await send(tester, server, app);
      expect(body['action'], 'request_correction');
      expect(body['reasonCode'], 'VEHICLE_DOCUMENTS_TO_CORRECT');
      expect(body['details'], contains('• Attestation d’assurance : photo illisible ou floue.'));
      expect(body['photoDecisions'], isEmpty);
      expect(body['documentDecisions'], [
        {'documentId': ((detail['requirements'] as List).first as Map)['documentId'], 'result': 'to_correct', 'reasonCode': 'DOCUMENT_UNREADABLE'},
      ]);
    });

    testWidgets('K94 : l’essentiel est là, le fondateur se voit proposer d’approuver ; pas si la vidéo a été refusée', (tester) async {
      tall(tester);
      for (final video in ['received', 'refused']) {
        final app = id();
        final detail = {...incomplete(app, 'founder', identity: true),
          'identityVideo': {'videoId': id(), 'state': video, 'reasonCode': video == 'refused' ? 'PERSON_MISMATCH' : null, 'contentAvailable': true}};
        await ready(tester, detail, app);
        await tester.tap(find.widgetWithText(ChoiceChip, 'Acceptable').first);
        await tester.tap(find.widgetWithText(ChoiceChip, 'Acceptable').last);
        await tester.pumpAndSettle();
        expect(action(tester), video == 'refused' ? 'request_correction' : 'approve', reason: video);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('K94 : le chauffeur complète son dossier pendant l’examen ; relu, avis gardés, puis enregistré', (tester) async {
      tall(tester);
      final app = id();
      final detail = complete(app);
      final (server, _) = await ready(tester, detail, app);
      await tester.tap(find.widgetWithText(ChoiceChip, 'À corriger').at(1)); // PH02
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Explication pour le candidat (facultative)'), 'Mon texte à moi.');
      await tester.pump();
      server.on('POST /api/v1/admin/driver-applications/$app/decisions', (_) => problem(409, 'VERSION_CONFLICT'));
      server.routes['GET /api/v1/admin/driver-applications/$app'] = [(_) => json(200,
          {...detail, 'application': {...(detail['application'] as Map).cast<String, Object?>(), 'version': 4}})];
      await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer la décision'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pumpAndSettle();
      expect(find.textContaining('tes avis sont gardés'), findsOneWidget);
      expect(find.textContaining('version 4'), findsOneWidget);
      expect(reasonOf(tester, 'Motif'), 'PLATE_UNREADABLE');
      expect(explanation(tester).text, 'Mon texte à moi.');
      server.routes.remove('POST /api/v1/admin/driver-applications/$app/decisions');
      final body = await send(tester, server, app);
      expect(body['expectedVersion'], 4);
      expect((body['photoDecisions'] as List).single, containsPair('view', 'PH02'));
    });

    testWidgets('véhicule non éligible : refus proposé d’office, motif et explication suivent le choix de l’examinateur', (tester) async {
      tall(tester);
      final app = id();
      final (server, _) = await ready(tester, complete(app), app);
      await tester.tap(find.widgetWithText(ChoiceChip, 'À corriger').at(0)); // PH01
      await tester.pumpAndSettle();
      expect(action(tester), 'request_correction');
      await pick(tester, reasonList('Motif de correction'), 'Véhicule non éligible (refus) · VEHICLE_NOT_ELIGIBLE');
      expect(action(tester), 'refuse');
      expect(reasonOf(tester, 'Motif'), 'VEHICLE_NOT_ELIGIBLE');
      expect(explanation(tester).text, contains('nouvelle demande avec un autre véhicule'));
      await pick(tester, reasonList('Motif'), 'Dossier en double · DUPLICATE_APPLICATION');
      expect(explanation(tester).text, contains('un autre dossier existe déjà'));
      final body = await send(tester, server, app);
      expect(body['action'], 'refuse');
      expect(body['reasonCode'], 'DUPLICATE_APPLICATION');
      expect((body['photoDecisions'] as List).single, allOf(containsPair('view', 'PH01'), containsPair('result', 'to_correct'),
          containsPair('reasonCode', 'VEHICLE_NOT_ELIGIBLE')));
    });

    testWidgets('tout acceptable : approbation proposée et prête à enregistrer', (tester) async {
      tall(tester);
      final app = id();
      final (server, _) = await ready(tester, complete(app), app);
      for (var i = 0; i < 7; i++) {
        await tester.tap(find.widgetWithText(ChoiceChip, 'Acceptable').at(i));
        await tester.pump();
        if (i < 6) expect(action(tester), 'request_correction', reason: 'tant qu’il reste à juger, rien n’est approuvé');
      }
      await tester.pumpAndSettle();
      expect(action(tester), 'approve');
      expect(reasonOf(tester, 'Motif'), 'APPLICATION_COMPLETE');
      final body = await send(tester, server, app);
      expect(body['action'], 'approve');
      expect(body['reasonCode'], 'APPLICATION_COMPLETE');
      expect(body['details'], contains('Bienvenue chez Ouimoon'));
    });

    testWidgets('relecture : décision jamais figée, refus signalé, motif choisi gardé, code saisi toujours visible', (tester) async {
      tall(tester);
      final app = id();
      await ready(tester, complete(app), app);
      for (var i = 0; i < 7; i++) {
        await tester.tap(find.widgetWithText(ChoiceChip, 'Acceptable').at(i));
      }
      await tester.pumpAndSettle();
      expect(action(tester), 'approve');
      // Une photo redevient « à juger » : plus d'approbation ni de mot de bienvenue affichés.
      await tester.tap(find.text('Ne pas juger').first);
      await tester.pumpAndSettle();
      expect(action(tester), 'request_correction');
      expect(reasonOf(tester, 'Motif'), isNull);
      expect(explanation(tester).text, isEmpty);
      // Un motif définitif sur un élément : le refus est annoncé, et la décision écrite au-dessus du bouton.
      await tester.tap(find.widgetWithText(ChoiceChip, 'À corriger').first);
      await tester.pumpAndSettle();
      await pick(tester, reasonList('Motif de correction'), 'Véhicule non éligible (refus) · VEHICLE_NOT_ELIGIBLE');
      expect(find.textContaining('Refus proposé : un élément porte un motif définitif'), findsOneWidget);
      expect(find.text('Décision qui sera enregistrée : « Refuser ».'), findsOneWidget);
      // Remis « à juger » : on revient à la correction, pas à un refus périmé.
      await tester.tap(find.text('Ne pas juger').first);
      await tester.pumpAndSettle();
      expect(action(tester), 'request_correction');
      expect(find.textContaining('Refus proposé'), findsNothing);
      // Choisir dans la liste le motif déjà proposé compte comme un choix : il n'est plus remplacé.
      await tester.tap(find.widgetWithText(ChoiceChip, 'À corriger').last); // assurance
      await tester.pumpAndSettle();
      expect(reasonOf(tester, 'Motif'), 'DOCUMENT_UNREADABLE');
      await pick(tester, reasonList('Motif'), 'Illisible ou floue · DOCUMENT_UNREADABLE');
      await tester.tap(find.widgetWithText(ChoiceChip, 'À corriger').at(2)); // PH03
      await tester.pumpAndSettle();
      expect(reasonOf(tester, 'Motif'), 'DOCUMENT_UNREADABLE');
      // Un code saisi à la main reste visible quand l'élément est rejugé.
      await pick(tester, reasonList('Motif de correction', 1), 'Autre code…');
      await tester.enterText(find.widgetWithText(TextFormField, 'Motif de correction (code)'), 'COVER_NOT_SHOWN');
      await tester.tap(find.widgetWithText(ChoiceChip, 'Acceptable').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'À corriger').last);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, 'COVER_NOT_SHOWN'), findsOneWidget);
    });

    testWidgets('décision choisie à la main : gardée, la proposition s’affiche avec « Appliquer »', (tester) async {
      tall(tester);
      final app = id();
      await ready(tester, complete(app), app);
      await tester.tap(find.text('Refuser'));
      await tester.pumpAndSettle();
      expect(reasonOf(tester, 'Motif'), isNull, reason: 'rien de marqué : l’examinateur choisit le motif du refus');
      await tester.tap(find.widgetWithText(ChoiceChip, 'À corriger').at(2)); // PH03
      await tester.pumpAndSettle();
      expect(action(tester), 'refuse');
      expect(reasonOf(tester, 'Motif'), 'VEHICLE_NOT_ELIGIBLE');
      expect(find.text('D’après ton examen : « Demander une correction ».'), findsOneWidget);
      await tester.tap(find.text('Appliquer'));
      await tester.pumpAndSettle();
      expect(action(tester), 'request_correction');
      expect(reasonOf(tester, 'Motif'), 'PHOTO_UNUSABLE');
      expect(explanation(tester).text, contains('Photo « Côté gauche » : photo floue, trop sombre ou inutilisable.'));
    });

    for (final size in const [Size(280, 653), Size(320, 568), Size(800, 360)]) {
      testWidgets('${size.width.toInt()}×${size.height.toInt()} : listes de motifs et explication sans débordement', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final app = id();
        await ready(tester, complete(app), app);
        // The page is built lazily: scroll until each part is there.
        final page = find.byType(Scrollable).first;
        Finder labelled(String label) => find.byWidgetPredicate((w) => w is InputDecorator && w.decoration.labelText == label);
        final chips = find.widgetWithText(ChoiceChip, 'À corriger');
        await tester.scrollUntilVisible(chips, 150, scrollable: page);
        await tester.pumpAndSettle();
        await tester.tap(chips.first); // PH01
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.scrollUntilVisible(labelled('Motif de correction'), 150, scrollable: page);
        await tester.pumpAndSettle();
        await pick(tester, reasonList('Motif de correction'), 'Véhicule non éligible (refus) · VEHICLE_NOT_ELIGIBLE');
        expect(tester.takeException(), isNull);
        await tester.scrollUntilVisible(labelled('Motif'), 150, scrollable: page);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(reasonOf(tester, 'Motif'), 'VEHICLE_NOT_ELIGIBLE');
        await tester.scrollUntilVisible(find.text('Enregistrer la décision'), 150, scrollable: page);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('pièce expirée : « expirée » proposé ; élément manquant : correction proposée dès l’ouverture', (tester) async {
      tall(tester);
      final app = id();
      final detail = complete(app);
      ((detail['requirements'] as List).first as Map)['expired'] = true;
      (detail['photos'] as List).removeWhere((p) => (p as Map)['view'] == 'PH03');
      await ready(tester, detail, app);
      expect(action(tester), 'request_correction');
      expect(reasonOf(tester, 'Motif'), 'MISSING_ITEMS');
      expect(explanation(tester).text, contains('• Photo « Côté gauche » : manquant, à envoyer.'));
      await tester.tap(find.widgetWithText(ChoiceChip, 'À corriger').last);
      await tester.pumpAndSettle();
      expect(reasonOf(tester, 'Motif de correction'), 'DOCUMENT_EXPIRED');
      expect(reasonOf(tester, 'Motif'), 'SEVERAL_ITEMS_TO_CORRECT');
      expect(explanation(tester).text, contains('• Attestation d’assurance : date de validité dépassée.'));
    });
  });

  group('Équipe (K42)', () {
    Map<String, Object?> member(String post, String? level, {String? email, bool you = false, bool manageable = false}) =>
        f.member(post, level, email: email, you: you, manageable: manageable);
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
      server.on('GET /api/v1/admin/work-items', (_) => json(200, {'items': [], 'next': null}));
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
      final view = f.team([member('SUPER_ADMIN', null, you: true)]);
      expect(TeamView.parse(view).members.single.superAdmin, isTrue);
      for (final bad in [
        {...view, 'members': [member('DIRECTEUR', 'CHEF')]},
        {...view, 'members': [{...member('SUPER_ADMIN', null), 'manageable': true}]},
        {...view, 'members': [member('SERVICE_CLIENT', 'GRAND_CHEF')]},
        {...view, 'assignable': [{'post': 'SUPPLEANT', 'level': 'CHEF', 'label': 'x', 'extra': 1}]},
        {...view, 'members': [member('RH', 'MEMBRE', email: 'pas une adresse')]},
        {...view, 'giveable': ['ROOT']},
        {...view, 'posts': [f.post('RH', 'MEMBRE', ['ADMISSION'], people: -1)]},
        {...view, 'members': [f.member('SUPER_ADMIN', null, accesses: [f.access('FINANCE')])]},
        {...view, 'members': [f.member('RH', 'MEMBRE', resumable: true)]},
      ]) {
        expect(() => TeamView.parse(bad), throwsA(isA<ResponseShapeError>()));
      }
    });

    testWidgets('un responsable invite un membre de son service', (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final (server, _) = await ready(tester, ['ASSISTANCE', 'TEAM'], f.team([member('SERVICE_CLIENT', 'CHEF', email: 'paul.etoa@gmail.com', you: true),
        member('SERVICE_CLIENT', 'MEMBRE', email: 'amina.nkoulou@yahoo.fr', manageable: true)], assignable: [f.assignable('SERVICE_CLIENT')]));
      expect(find.text('Assistance'), findsWidgets, reason: 'l’agent arrive sur son travail : l’assistance');
      await tester.tap(find.text('Équipe'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      expect(find.text('Équipe'), findsWidgets);
      expect(find.textContaining('amina.nkoulou@yahoo.fr'), findsOneWidget);
      expect(find.text('Changer de poste'), findsNothing, reason: 'les actions sont dans la fiche de la personne');
      await tester.tap(find.text('amina.nkoulou@yahoo.fr'));
      await tester.pumpAndSettle();
      expect(find.text('Retirer de l’équipe'), findsOneWidget, reason: 'seulement pour la personne qu’il peut gérer');
      expect(find.text('Changer de poste'), findsNothing, reason: 'aucun autre poste à donner depuis le sien : pas de bouton inutile');
      await tester.scrollUntilVisible(find.text('Identifiant'), 120, scrollable: find.byType(Scrollable).last);
      expect(find.text('Identifiant'), findsOneWidget, reason: 'l’identifiant entier, avec « Copier », dans la fiche');
      expect(find.byType(SwitchListTile), findsNothing, reason: 'un responsable ne donne pas d’accès');
      expect(find.text('Postes'), findsNothing, reason: 'et ne règle aucun poste');
      await tester.pageBack();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ajouter quelqu’un'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Son adresse e-mail'), 'Carine.Fouda@gmail.com');
      await tester.tap(find.text('Envoyer l’invitation'));
      await tester.pumpAndSettle();
      expect(find.text('Choisis le poste à proposer.'), findsOneWidget);
      expect(server.requests.where((r) => r.method == 'POST' && r.url.path.endsWith('/invitations')), isEmpty);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Service client').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('Membre. '), findsOneWidget, reason: 'un seul niveau possible : dit, pas à choisir');
      server.on('POST /api/v1/admin/team/invitations', (request) => json(201, invitation('carine.fouda@gmail.com', 'SERVICE_CLIENT', 'MEMBRE')));
      await tester.tap(find.text('Envoyer l’invitation'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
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
      final (server, _) = await ready(tester, ['TEAM'], f.team([], assignable: [f.assignable('MARKETING')]));
      await tester.tap(find.text('Ajouter quelqu’un'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Son adresse e-mail'), 'bruno.mbarga@gmail.com');
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Marketing').last);
      await tester.pumpAndSettle();
      server.on('POST /api/v1/admin/team/invitations', (_) => problem(409, 'ALREADY_INVITED'));
      await tester.tap(find.text('Envoyer l’invitation'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      expect(find.textContaining('Une invitation attend déjà cette adresse'), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'bruno.mbarga@gmail.com', reason: 'la fenêtre reste ouverte : rien à retaper');
    });

    testWidgets('sans aucune fonction de travail : « Aucun accès pour le moment », et rien d’autre', (tester) async {
      await tester.pumpWidget(MaterialApp(home: Workspace(session: AgentSession(Server().api()))));
      await tester.pumpAndSettle();
      expect(find.text('Aucun accès pour le moment'), findsOneWidget);
      expect(find.text('Candidatures'), findsNothing);
      expect(find.byType(NavigationBar), findsNothing, reason: 'une seule page : pas d’onglets');
    });

    testWidgets('un membre du design arrive sur sa médiathèque, plus sur « Aucun accès pour le moment »', (tester) async {
      await ready(tester, ['MEDIA'], f.team([]));
      expect(find.text('Médiathèque'), findsNWidgets(2), reason: 'le titre de la page et son onglet, à côté de « Messages »');
      expect(find.text('Aucun accès pour le moment'), findsNothing);
      expect(find.text('Candidatures'), findsNothing);
    });
  });
}
