import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/config/local_api_configuration.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/application/sign_in_methods_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/presentation/sign_in_methods_page.dart';

import 'login_flow_test.dart' show Gateway, MemoryStore;

/// The widget tests of this file replace HttpClient with one that answers 400; the HTTP contract tests use the real one
/// against their loopback server.
class _RealHttp extends HttpOverrides {}

Future<void> withRealHttp(Future<void> Function() body) => HttpOverrides.runWithHttpOverrides(body, _RealHttp());

class GoogleGateway extends Gateway implements GoogleSignInGateway, PayoutNumberGateway {
  final googleTokens = <String>[], payoutPhones = <String>[], payoutCodes = <String>[];
  SignInMethods methods = const SignInMethods(phone: false, google: true, googleAvailable: true, email: true, password: false);
  LoginFailure? linkFailure, payoutFailure, confirmFailure;
  String? linkCode;
  final linkPasswords = <String?>[];
  String? codeId;
  @override
  Future<LoginSession> googleSession(String idToken, String client) async {
    googleTokens.add(idToken);
    return session;
  }
  @override
  Future<SignInMethods> signInMethods(LoginSession session, String client) async => methods;
  @override
  Future<void> linkGoogle(LoginSession session, String client, String idToken, {String? password}) async {
    linkPasswords.add(password);
    if (linkFailure != null) throw LoginProblem(linkFailure!, code: linkCode);
    methods = SignInMethods(phone: methods.phone, google: true, googleAvailable: true, email: methods.email,
        password: methods.password);
  }
  @override
  Future<String> requestPayoutNumberCode(LoginSession session, String client, String phoneNumber) async {
    payoutPhones.add(phoneNumber);
    if (payoutFailure != null) throw LoginProblem(payoutFailure!);
    return codeId = randomLoginId();
  }
  @override
  Future<void> confirmPayoutNumber(LoginSession session, String client, String codeId, String code) async {
    expect(codeId, this.codeId);
    payoutCodes.add(code);
    if (confirmFailure != null) throw LoginProblem(confirmFailure!);
    methods = SignInMethods(phone: true, google: methods.google, googleAvailable: true, email: methods.email,
        password: methods.password);
  }
}

/// Google sign-in and the withdrawal number (founder, 3 and 4 December 2026): the client talks to a local HTTP server,
/// never to Google or Ouimoon.
void main() {
  final idToken = '${base64Url.encode(utf8.encode('{"alg":"RS256"}')).replaceAll('=', '')}.'
      '${base64Url.encode(utf8.encode('{"sub":"108234567890123456789"}')).replaceAll('=', '')}.c2lnbmF0dXJl';
  final token = base64Url.encode(List.filled(32, 7)).replaceAll('=', '');

  Future<(HttpServer, LoginClient)> serve(Future<void> Function(HttpRequest request) handle) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.headers.set('Cache-Control', 'no-store');
      request.response.headers.contentType = ContentType.json;
      await handle(request);
      await request.response.close();
    });
    final client = LoginClient(LocalApiConfiguration.parse(
        environment: 'dev', baseUrl: 'http://127.0.0.1:${server.port}', releaseMode: false));
    return (server, client);
  }

  LoginSession session() => LoginSession(randomLoginId(), randomLoginId(), token,
      DateTime.now().toUtc().add(const Duration(hours: 1)), DateTime.now().toUtc().add(const Duration(minutes: 10)));

  test('une connexion Google donne la même session qu’une connexion par e-mail, sans clé de reprise', () => withRealHttp(() async {
    final context = randomLoginId();
    final now = DateTime.now().toUtc();
    final (server, client) = await serve((request) async {
      expect(request.method, 'POST');
      expect(request.uri.path, '/api/v1/auth/google-sessions');
      expect(request.headers.value('Idempotency-Key'), isNull);
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      expect(body, {'idToken': idToken, 'clientInstanceRef': context});
      request.response.write(jsonEncode({
        'sessionId': randomLoginId(), 'accountId': randomLoginId(), 'tokenType': 'Bearer', 'token': token,
        'absoluteExpiresAt': now.add(const Duration(hours: 1)).toIso8601String(),
        'idleExpiresAt': now.add(const Duration(minutes: 10)).toIso8601String(),
      }));
    });
    try {
      expect((await client.googleSession(idToken, context)).token, token);
      await expectLater(client.googleSession('pas un jeton', context),
          throwsA(isA<LoginProblem>().having((p) => p.failure, 'failure', LoginFailure.invalid)));
    } finally {
      client.dispose();
      await server.close(force: true);
    }
  }));

  test('numéro de retrait : le code part à l’adresse du compte, puis 204 ; les refus se distinguent', () => withRealHttp(() async {
    final context = randomLoginId(), codeId = randomLoginId();
    final signedIn = session();
    var status = 202;
    final paths = <String>[];
    final (server, client) = await serve((request) async {
      expect(request.headers.value('Authorization'), 'Bearer $token');
      expect(request.headers.value('X-Waka-Client-Instance'), context);
      expect(request.headers.value('Idempotency-Key'), isNull);
      paths.add(request.uri.path);
      if (request.uri.path == '/api/v1/me/sign-in-methods') {
        request.response.write(jsonEncode({'phone': false, 'google': true, 'googleAvailable': true, 'email': true, 'password': false}));
        return;
      }
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      if (request.uri.path == '/api/v1/me/payout-number-codes') {
        expect(body, {'phoneNumber': '+237690000001'});
        request.response.statusCode = status;
        if (status == 202) request.response.write(jsonEncode({'codeId': codeId}));
        return;
      }
      expect(request.uri.path, '/api/v1/me/payout-number-codes/$codeId/verifications');
      expect(body, {'code': '135790'});
      request.response.statusCode = status;
    });
    try {
      final methods = await client.signInMethods(signedIn, context);
      expect([methods.phone, methods.google, methods.googleAvailable, methods.email, methods.password],
          [false, true, true, true, false]);
      expect(await client.requestPayoutNumberCode(signedIn, context, '690 00 00 01'), codeId);
      status = 204;
      await client.confirmPayoutNumber(signedIn, context, codeId, '135790');
      for (final (code, failure) in [
        (409, LoginFailure.conflict),
        (503, LoginFailure.emailUnavailable),
        (429, LoginFailure.limited),
      ]) {
        status = code;
        await expectLater(client.requestPayoutNumberCode(signedIn, context, '690000001'),
            throwsA(isA<LoginProblem>().having((p) => p.failure, 'failure', failure)));
      }
      status = 401;
      await expectLater(client.confirmPayoutNumber(signedIn, context, codeId, '135790'),
          throwsA(isA<LoginProblem>().having((p) => p.failure, 'failure', LoginFailure.denied)));
      final count = paths.length;
      await expectLater(client.requestPayoutNumberCode(signedIn, context, '590000001'),
          throwsA(isA<LoginProblem>().having((p) => p.failure, 'failure', LoginFailure.invalid)));
      await expectLater(client.confirmPayoutNumber(signedIn, context, codeId, '1357'),
          throwsA(isA<LoginProblem>().having((p) => p.failure, 'failure', LoginFailure.invalid)));
      expect(paths.length, count, reason: 'nothing malformed is sent');
      expect(paths.any((p) => p.contains('phone-links') || p.contains('phone-challenges')), isFalse);
    } finally {
      client.dispose();
      await server.close(force: true);
    }
  }));

  test('associer Google : le mot de passe part avec la preuve, et chaque refus reste lisible', () => withRealHttp(() async {
    final context = randomLoginId(), bodies = <Object?>[];
    final signedIn = session();
    var status = 204;
    String? problem;
    final (server, client) = await serve((request) async {
      expect(request.uri.path, '/api/v1/me/google-links');
      bodies.add(jsonDecode(await utf8.decoder.bind(request).join()));
      request.response.statusCode = status;
      if (problem == null) return;
      request.response.headers.contentType = ContentType('application', 'problem+json');
      request.response.write(jsonEncode({'code': problem}));
    });
    try {
      await client.linkGoogle(signedIn, context, idToken);
      await client.linkGoogle(signedIn, context, idToken, password: 'Soleil de Kribi 7');
      expect(bodies, [{'idToken': idToken}, {'idToken': idToken, 'password': 'Soleil de Kribi 7'}]);
      for (final (answer, code, failure, kept) in [
        (422, 'WRONG_PROOF', LoginFailure.alreadyLinked, 'WRONG_PROOF'),
        (409, 'CONFLICT', LoginFailure.conflict, null),
        (429, 'RATE_LIMITED', LoginFailure.limited, null),
        (503, 'PROOF_NEEDED', LoginFailure.unavailable, null),
      ]) {
        status = answer;
        problem = code;
        await expectLater(client.linkGoogle(signedIn, context, idToken, password: 'Soleil'),
            throwsA(isA<LoginProblem>().having((p) => p.failure, 'failure', failure).having((p) => p.code, 'code', kept)));
      }
      final sent = bodies.length;
      for (final bad in ['', 'x' * 129]) {
        await expectLater(client.linkGoogle(signedIn, context, idToken, password: bad),
            throwsA(isA<LoginProblem>().having((p) => p.failure, 'failure', LoginFailure.invalid)));
      }
      expect(bodies.length, sent);
    } finally {
      client.dispose();
      await server.close(force: true);
    }
  }));

  test('une réponse incohérente sur les moyens de connexion est refusée', () {
    expect(() => SignInMethods.parse({'phone': false, 'google': false, 'googleAvailable': true, 'email': false, 'password': true}),
        throwsA(isA<LoginProblem>()));
    expect(() => SignInMethods.parse({'phone': true, 'google': false, 'googleAvailable': true}), throwsA(isA<LoginProblem>()));
    expect(() => SignInMethods.parse({'phone': true, 'google': false, 'googleAvailable': true, 'email': 'oui', 'password': false}),
        throwsA(isA<LoginProblem>()));
    expect(isGoogleIdToken(idToken), isTrue);
    expect(isGoogleIdToken('a.b'), isFalse);
    expect(isGoogleIdToken('${'a' * 4100}.b.c'), isFalse);
  });

  test('Google ouvre la session, puis le numéro de retrait se confirme par code e-mail ; un refus relit le compte', () async {
    final gateway = GoogleGateway(), store = MemoryStore();
    final login = LoginFlow(gateway, store);
    await login.initialize();
    await login.signInWithGoogle(idToken);
    expect(login.session?.id, gateway.session.id);
    expect(gateway.googleTokens, [idToken]);
    await login.checkAccount();
    expect(login.confirmedNow, isTrue);

    final methods = SignInMethodsFlow(login);
    await methods.read();
    expect(methods.methods?.phone, isFalse);
    await methods.requestPayoutCode('690000001');
    expect(gateway.payoutPhones, ['+237690000001']);
    expect(methods.payoutCodeId, gateway.codeId);
    gateway.confirmFailure = LoginFailure.denied;
    final reads = gateway.accountReads;
    await methods.confirmPayoutCode('111111');
    expect(methods.failure, LoginFailure.denied);
    expect(gateway.accountReads, reads + 1, reason: 'a refusal reads the account again');
    expect(login.session, isNotNull);
    expect(methods.payoutCodeId, isNotNull, reason: 'a wrong code keeps the number: the person types it again');
    gateway.confirmFailure = null;
    await methods.resendPayoutCode();
    expect(gateway.payoutPhones, ['+237690000001', '+237690000001']);
    await methods.confirmPayoutCode('135790');
    expect(gateway.payoutCodes, ['111111', '135790']);
    expect(methods.methods?.phone, isTrue);
    expect(methods.payoutCodeId, isNull);
    expect(methods.notice, 'Tes retraits iront à ce numéro.');
    expect(store.raw!.contains('690000001'), isFalse, reason: 'the number waiting for its code is never stored');
    methods.dispose();
    login.dispose();
  });

  test('une connexion Google est refusée quand une session existe déjà ou que le jeton est mal formé', () async {
    final gateway = GoogleGateway();
    final login = LoginFlow(gateway, MemoryStore());
    await login.initialize();
    await login.signInWithGoogle('pas.un jeton');
    expect(login.failure, LoginFailure.invalid);
    await login.signInWithGoogle(idToken);
    await login.signInWithGoogle(idToken);
    expect(login.failure, LoginFailure.invalid);
    expect(gateway.googleTokens, [idToken]);
    login.dispose();
  });

  group('Compte > Moyens de connexion', () {
    const withPassword = SignInMethods(phone: false, google: false, googleAvailable: true, email: true, password: true);
    final password = find.byKey(const ValueKey('Ton mot de passe actuel'));

    Future<GoogleGateway> open(WidgetTester tester, {SignInMethods? methods, bool payoutFirst = false}) async {
      final gateway = GoogleGateway();
      if (methods != null) gateway.methods = methods;
      final login = LoginFlow(gateway, MemoryStore());
      addTearDown(login.dispose);
      await login.initialize();
      await login.signInWithGoogle(idToken);
      await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(),
          home: SignInMethodsPage(key: UniqueKey(), login: login, payoutFirst: payoutFirst,
              googleButton: (onToken, enabled) => FilledButton(onPressed: enabled ? () => onToken(idToken) : null, child: const Text('Google')))));
      await tester.pumpAndSettle();
      return gateway;
    }

    testWidgets('ajouter son numéro de retrait : numéro, code envoyé à l’adresse, confirmé au 6e chiffre', (tester) async {
      final gateway = await open(tester);
      expect(find.text('Adresse e-mail'), findsOneWidget);
      expect(find.text('Sans mot de passe'), findsOneWidget);
      expect(find.text('Numéro de retrait'), findsOneWidget);
      await tester.tap(find.text('Ajouter mon numéro de retrait'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '59000');
      await tester.tap(find.text('Recevoir un code par e-mail'));
      await tester.pumpAndSettle();
      expect(find.text('Un numéro mobile à 9 chiffres, commençant par 6.'), findsOneWidget);
      expect(gateway.payoutPhones, isEmpty);

      await tester.enterText(find.byType(TextField), '690000001');
      await tester.tap(find.text('Recevoir un code par e-mail'));
      await tester.pumpAndSettle();
      expect(find.text('Entre le code envoyé à ton adresse e-mail pour le +237690000001.'), findsOneWidget);
      expect(find.text('Renvoyer le code dans 60 s'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '13579');
      await tester.pumpAndSettle();
      expect(gateway.payoutCodes, isEmpty, reason: 'nothing sent before the sixth digit');
      await tester.enterText(find.byType(TextField), '135790');
      await tester.pumpAndSettle();
      expect(gateway.payoutCodes, ['135790']);
      expect(find.text('Tes retraits iront à ce numéro.'), findsOneWidget);
      expect(find.text('Changer de numéro'), findsOneWidget);
      expect(find.text('Enregistré'), findsOneWidget);
    });

    testWidgets('renvoyer le code après 60 secondes ; un code faux s’efface ; un numéro pris est dit clairement',
        (tester) async {
      final gateway = await open(tester, payoutFirst: true);
      await tester.enterText(find.byType(TextField), '690000001');
      await tester.tap(find.text('Recevoir un code par e-mail'));
      await tester.pumpAndSettle();
      final resend = find.widgetWithText(TextButton, 'Renvoyer le code dans 60 s');
      expect(tester.widget<TextButton>(resend).onPressed, isNull);
      await tester.pump(const Duration(seconds: 61));
      await tester.tap(find.text('Renvoyer le code'));
      await tester.pumpAndSettle();
      expect(gateway.payoutPhones, hasLength(2));
      expect(find.text('Renvoyer le code dans 60 s'), findsOneWidget, reason: 'a new code restarts the wait');

      gateway.confirmFailure = LoginFailure.denied;
      await tester.enterText(find.byType(TextField), '111111');
      await tester.pumpAndSettle();
      expect(find.text('Code incorrect ou expiré.'), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);

      await tester.scrollUntilVisible(find.text('Changer de numéro'), 100, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('Changer de numéro'));
      await tester.pumpAndSettle();
      gateway.payoutFailure = LoginFailure.conflict;
      await tester.enterText(find.byType(TextField), '690000002');
      await tester.tap(find.text('Recevoir un code par e-mail'));
      await tester.pumpAndSettle();
      expect(find.text('Ce numéro est déjà utilisé par un autre compte.'), findsOneWidget);
      gateway.payoutFailure = LoginFailure.emailUnavailable;
      await tester.tap(find.text('Recevoir un code par e-mail'));
      await tester.pumpAndSettle();
      expect(find.text('L’envoi des e-mails n’est pas encore ouvert. Réessaie plus tard.'), findsOneWidget);
    });

    testWidgets('associer Google demande d’abord le mot de passe du compte ; un mot de passe faux se retape', (tester) async {
      final gateway = await open(tester, methods: withPassword);
      expect(find.text('Google'), findsNothing, reason: 'the password comes before Google');
      await tester.tap(find.text('Continuer'));
      await tester.pumpAndSettle();
      expect(find.text('Saisis ton mot de passe.'), findsOneWidget);
      expect(find.text('Google'), findsNothing);

      await tester.enterText(password, 'Soleil de Kribi');
      await tester.tap(find.text('Continuer'));
      await tester.pumpAndSettle();
      expect(password, findsNothing);
      expect(find.text('Choisis maintenant le compte Google à associer.'), findsOneWidget);
      gateway.linkFailure = LoginFailure.alreadyLinked;
      gateway.linkCode = 'WRONG_PROOF';
      await tester.tap(find.text('Google'));
      await tester.pumpAndSettle();
      expect(find.text('Mot de passe incorrect.'), findsOneWidget);
      expect(find.textContaining('a déjà son propre compte Google'), findsNothing);
      expect(tester.widget<TextField>(password).controller!.text, isEmpty);

      await tester.enterText(password, 'Soleil de Kribi 7');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Mot de passe incorrect.'), findsNothing);
      // Another Google account may be chosen without typing the password again.
      gateway.linkFailure = LoginFailure.conflict;
      gateway.linkCode = null;
      await tester.tap(find.text('Google'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Ce compte Google ouvre déjà un autre compte Ouimoon.'), findsOneWidget);
      gateway.linkFailure = null;
      await tester.tap(find.text('Google'));
      await tester.pumpAndSettle();
      expect(gateway.linkPasswords, ['Soleil de Kribi', 'Soleil de Kribi 7', 'Soleil de Kribi 7']);
      expect(find.text('Ton compte Google est associé\u00a0: il ouvre maintenant ce compte Ouimoon.'), findsOneWidget);
      expect(find.text('Associé'), findsOneWidget);
      expect(password, findsNothing);
    });

    testWidgets('associer Google : on peut revenir en arrière, et un compte sans mot de passe n’en donne pas', (tester) async {
      await open(tester, methods: withPassword);
      await tester.enterText(password, 'Soleil de Kribi 7');
      await tester.tap(find.text('Continuer'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Annuler'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(password).controller!.text, isEmpty);

      final phone = await open(tester, methods: const SignInMethods(phone: true, google: false, googleAvailable: true, email: false, password: false));
      expect(password, findsNothing);
      await tester.tap(find.text('Google'));
      await tester.pumpAndSettle();
      expect(phone.linkPasswords, [null]);
      expect(find.text('Associé'), findsOneWidget);
    });

    testWidgets('un compte sans adresse e-mail apprend pourquoi le code ne part pas', (tester) async {
      final gateway = await open(tester, payoutFirst: true,
          methods: const SignInMethods(phone: false, google: true, googleAvailable: true, email: false, password: false));
      gateway.payoutFailure = LoginFailure.conflict;
      await tester.enterText(find.byType(TextField), '690000001');
      await tester.tap(find.text('Recevoir un code par e-mail'));
      await tester.pumpAndSettle();
      expect(find.text('Ton compte n’a pas encore d’adresse e-mail\u00a0: le code ne peut pas t’être envoyé.'), findsOneWidget);
      expect(find.text('Pas encore ajoutée'), findsOneWidget);
    });
  });
}
