import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/config/local_api_configuration.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';

const paulEmail = 'paul.etoa@gmail.com', paulPassword = 'Ndole-et-plantain-2026';

LoginClient clientFor(HttpServer server) => LoginClient(
  LocalApiConfiguration.parse(environment: 'dev', baseUrl: 'http://127.0.0.1:${server.port}', releaseMode: false),
);

Matcher failsWith(LoginFailure failure) =>
    throwsA(isA<LoginProblem>().having((p) => p.failure, 'failure', failure));

void main() {
  test('Les adresses K41 traversent réellement HTTP local, corps exacts et sans clé de reprise', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final context = randomLoginId(), signupId = randomLoginId(), resetId = randomLoginId();
    final token = base64Url.encode(List.filled(32, 7)).replaceAll('=', '');
    final now = DateTime.now().toUtc();
    final seen = <String, Map<String, dynamic>?>{};
    final sessionJson = jsonEncode({
      'sessionId': randomLoginId(), 'accountId': randomLoginId(), 'tokenType': 'Bearer', 'token': token,
      'absoluteExpiresAt': now.add(const Duration(hours: 1)).toIso8601String(),
      'idleExpiresAt': now.add(const Duration(minutes: 10)).toIso8601String(),
    });
    final subscription = server.listen((request) async {
      expect(request.method, 'POST');
      final revocation = request.uri.path.endsWith('/revocations');
      expect(request.headers.value('Idempotency-Key') == null, !revocation, reason: 'only a logout carries a key');
      final text = await utf8.decoder.bind(request).join();
      seen[request.uri.path] = text.isEmpty ? null : jsonDecode(text) as Map<String, dynamic>;
      if (text.isNotEmpty) expect(request.headers.contentType?.mimeType, 'application/json');
      request.response.headers.set('Cache-Control', 'no-store');
      request.response.headers.contentType = ContentType.json;
      switch (request.uri.path) {
        case '/api/v1/auth/email-signups':
          request.response.statusCode = 202;
          request.response.write(jsonEncode({'signupId': signupId}));
        case '/api/v1/auth/password-resets':
          request.response.statusCode = 202;
          request.response.write(jsonEncode({'resetId': resetId}));
        case _ when revocation:
          expect(request.headers.value('Authorization'), 'Bearer $token');
          request.response.statusCode = 204;
        default:
          request.response.write(sessionJson);
      }
      await request.response.close();
    });
    final gateway = clientFor(server);
    try {
      final opened = await gateway.emailRegister(' $paulEmail ', paulPassword, context);
      expect(opened.token, token);
      expect(seen['/api/v1/auth/email-accounts'], {'email': paulEmail, 'password': paulPassword, 'clientInstanceRef': context});
      expect(await gateway.emailSignUp(' $paulEmail ', paulPassword, context), signupId);
      expect(seen['/api/v1/auth/email-signups'], {'email': paulEmail, 'password': paulPassword, 'clientInstanceRef': context});
      final created = await gateway.confirmEmailSignUp(signupId, '135790', context);
      expect(created.token, token);
      expect(seen['/api/v1/auth/email-signups/$signupId/verifications'], {'code': '135790', 'clientInstanceRef': context});
      await gateway.emailSession(paulEmail, paulPassword, context);
      expect(seen['/api/v1/auth/email-sessions'], {'email': paulEmail, 'password': paulPassword, 'clientInstanceRef': context});
      expect(await gateway.passwordReset(paulEmail, context), resetId);
      expect(seen['/api/v1/auth/password-resets'], {'email': paulEmail, 'clientInstanceRef': context});
      await gateway.confirmPasswordReset(resetId, '246801', 'Nouveau-mot-2026', context);
      expect(seen['/api/v1/auth/password-resets/$resetId/verifications'],
          {'code': '246801', 'password': 'Nouveau-mot-2026', 'clientInstanceRef': context});
      await gateway.revoke(created, context, randomLoginId());
      for (final path in seen.keys) {
        expect(path.contains('@') || path.contains(paulPassword), isFalse, reason: 'no address or password in a URL');
      }
      // Checked before any request: a malformed code, identifier or address never leaves the phone.
      final before = seen.length;
      await expectLater(gateway.confirmEmailSignUp(signupId, '12345', context), failsWith(LoginFailure.invalid));
      await expectLater(gateway.confirmEmailSignUp('../me', '123456', context), failsWith(LoginFailure.invalid));
      await expectLater(gateway.emailSession('paul.etoa', paulPassword, context), failsWith(LoginFailure.invalid));
      await expectLater(gateway.passwordReset('', context), failsWith(LoginFailure.invalid));
      expect(seen.length, before);
    } finally {
      gateway.dispose();
      await subscription.cancel();
      await server.close(force: true);
    }
  });

  test('Les refus se lisent selon l’adresse : mot de passe refusé, e-mail fermé, trop d’essais', () async {
    var status = 422;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      await request.drain<void>();
      request.response.statusCode = status;
      request.response.headers.set('Cache-Control', 'no-store');
      request.response.headers.contentType = ContentType('application', 'problem+json');
      request.response.write(jsonEncode({'status': status}));
      await request.response.close();
    });
    final gateway = clientFor(server);
    final context = randomLoginId();
    try {
      final cases = <(int, Future<Object?> Function(), LoginFailure)>[
        (422, () => gateway.emailRegister(paulEmail, paulPassword, context), LoginFailure.passwordRefused),
        (409, () => gateway.emailRegister(paulEmail, paulPassword, context), LoginFailure.conflict),
        (429, () => gateway.emailRegister(paulEmail, paulPassword, context), LoginFailure.limited),
        (422, () => gateway.emailSignUp(paulEmail, paulPassword, context), LoginFailure.passwordRefused),
        (503, () => gateway.emailSignUp(paulEmail, paulPassword, context), LoginFailure.emailUnavailable),
        (503, () => gateway.passwordReset(paulEmail, context), LoginFailure.emailUnavailable),
        (503, () => gateway.emailSession(paulEmail, paulPassword, context), LoginFailure.unavailable),
        (401, () => gateway.emailSession(paulEmail, paulPassword, context), LoginFailure.denied),
        (429, () => gateway.emailSession(paulEmail, paulPassword, context), LoginFailure.limited),
        (401, () => gateway.confirmEmailSignUp(randomLoginId(), '135790', context), LoginFailure.denied),
        (409, () => gateway.confirmEmailSignUp(randomLoginId(), '135790', context), LoginFailure.conflict),
        (422, () => gateway.confirmPasswordReset(randomLoginId(), '135790', paulPassword, context), LoginFailure.passwordRefused),
      ];
      for (final (code, call, failure) in cases) {
        status = code;
        await expectLater(call(), failsWith(failure), reason: '$code → ${failure.name}');
      }
    } finally {
      gateway.dispose();
      await subscription.cancel();
      await server.close(force: true);
    }
  });

  test('Redirection, réponse trop grande et cache non protégé sont refusés', () async {
    for (final mode in ['redirect', 'large', 'cache', 'unavailable']) {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var commands = 0;
      final subscription = server.listen((request) async {
        commands++;
        await request.drain<void>();
        if (mode == 'redirect') {
          request.response.statusCode = 302;
          request.response.headers.set('Location', 'http://127.0.0.1:${server.port}/redirected');
        } else if (mode == 'unavailable') {
          request.response.statusCode = 503;
        } else {
          request.response.statusCode = 202;
          request.response.headers.contentType = ContentType.json;
          if (mode == 'large') request.response.headers.set('Cache-Control', 'no-store');
          request.response.write(mode == 'large' ? 'x' * 8193 : '{}');
        }
        await request.response.close();
      });
      final gateway = clientFor(server);
      try {
        await expectLater(
          gateway.emailSignUp(paulEmail, paulPassword, randomLoginId()),
          failsWith(mode == 'unavailable' ? LoginFailure.emailUnavailable : LoginFailure.invalidResponse),
        );
        expect(commands, 1);
      } finally {
        gateway.dispose();
        await subscription.cancel();
        await server.close(force: true);
      }
    }
  });
}
