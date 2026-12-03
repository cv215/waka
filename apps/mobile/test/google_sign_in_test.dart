import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/config/local_api_configuration.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/application/sign_in_methods_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';

import 'login_flow_test.dart' show Gateway, MemoryStore;

class GoogleGateway extends Gateway implements GoogleSignInGateway {
  final linkedCodes = <String>[];
  final googleTokens = <String>[];
  SignInMethods methods = const SignInMethods(false, true, true);
  LoginFailure? linkFailure;
  @override
  Future<LoginSession> googleSession(String idToken, String client) async {
    googleTokens.add(idToken);
    return session;
  }
  @override
  Future<SignInMethods> signInMethods(LoginSession session, String client) async => methods;
  @override
  Future<void> linkGoogle(LoginSession session, String client, String idToken) async {
    if (linkFailure != null) throw LoginProblem(linkFailure!);
    methods = SignInMethods(methods.phone, true, true);
  }
  @override
  Future<void> linkPhone(LoginSession session, String client, LoginAttempt attempt, String code) async {
    attempt.verificationKey(code);
    if (linkFailure != null) throw LoginProblem(linkFailure!);
    linkedCodes.add(code);
    methods = SignInMethods(true, methods.google, true);
  }
}

/// Google sign-in (founder, 3 December 2026): the client talks to a local HTTP server, never to Google or Ouimoon.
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

  test('une connexion Google donne la même session qu’un code SMS, sans clé de reprise', () async {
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
  });

  test('ajouter son numéro envoie le code avec sa clé, et les refus de liaison se distinguent', () async {
    final context = randomLoginId(), challengeId = randomLoginId();
    final signedIn = session();
    var status = 204;
    final (server, client) = await serve((request) async {
      expect(request.headers.value('Authorization'), 'Bearer $token');
      expect(request.headers.value('X-Waka-Client-Instance'), context);
      if (request.uri.path == '/api/v1/me/sign-in-methods') {
        request.response.write(jsonEncode({'phone': false, 'google': true, 'googleAvailable': true}));
        return;
      }
      expect(request.uri.path, '/api/v1/me/phone-links');
      expect(request.headers.value('Idempotency-Key'), isNotNull);
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      expect(body, {'challengeId': challengeId, 'phoneNumber': '+237600000000', 'code': '135790'});
      request.response.statusCode = status;
    });
    try {
      final methods = await client.signInMethods(signedIn, context);
      expect([methods.phone, methods.google, methods.googleAvailable], [false, true, true]);
      final attempt = LoginAttempt.start('6${'0' * 8}').withChallenge(LoginChallenge.parse({
        'challengeId': challengeId, 'submission': 'ACCEPTED',
        'expiresAt': DateTime.now().toUtc().add(const Duration(minutes: 5)).toIso8601String(), 'destinationHint': '•••••••00',
      }));
      await client.linkPhone(signedIn, context, attempt, '135790');
      status = 409;
      await expectLater(client.linkPhone(signedIn, context, attempt, '135790'),
          throwsA(isA<LoginProblem>().having((p) => p.failure, 'failure', LoginFailure.conflict)));
      status = 422;
      await expectLater(client.linkPhone(signedIn, context, attempt, '135790'),
          throwsA(isA<LoginProblem>().having((p) => p.failure, 'failure', LoginFailure.alreadyLinked)));
    } finally {
      client.dispose();
      await server.close(force: true);
    }
  });

  test('une réponse incohérente sur les moyens de connexion est refusée', () {
    expect(() => SignInMethods.parse({'phone': false, 'google': false, 'googleAvailable': true}), throwsA(isA<LoginProblem>()));
    expect(() => SignInMethods.parse({'phone': true, 'google': false}), throwsA(isA<LoginProblem>()));
    expect(isGoogleIdToken(idToken), isTrue);
    expect(isGoogleIdToken('a.b'), isFalse);
    expect(isGoogleIdToken('${'a' * 4100}.b.c'), isFalse);
  });

  test('Google ouvre la session, puis le numéro s’ajoute par code SMS ; un refus relit le compte', () async {
    final gateway = GoogleGateway(), store = MemoryStore();
    final login = LoginFlow(gateway, store);
    await login.initialize();
    await login.signInWithGoogle(idToken);
    expect(login.session?.id, gateway.session.id);
    expect(gateway.googleTokens, [idToken]);
    expect(store.raw, contains(gateway.session.id));
    await login.checkAccount();
    expect(login.confirmedNow, isTrue);

    final methods = SignInMethodsFlow(login);
    await methods.read();
    expect(methods.methods?.phone, isFalse);
    await methods.requestCode('6${'0' * 8}');
    expect(methods.phoneAttempt?.challenge, isNotNull);
    gateway.linkFailure = LoginFailure.denied;
    final reads = gateway.accountReads;
    await methods.confirmCode('111111');
    expect(methods.failure, LoginFailure.denied);
    expect(gateway.accountReads, reads + 1, reason: 'a refusal reads the account again');
    expect(login.session, isNotNull);
    gateway.linkFailure = null;
    await methods.confirmCode('135790');
    expect(gateway.linkedCodes, ['135790']);
    expect(methods.methods?.phone, isTrue);
    expect(methods.phoneAttempt, isNull);
    expect(methods.notice, contains('Mobile Money'));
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
}
