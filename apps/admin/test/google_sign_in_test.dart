import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:waka_admin/src/agent_session.dart';

import 'admin_test.dart' show Server, json, now, problem, id, token;

/// Google sign-in for agents (founder, 3 December 2026): it replaces the e-mail address and password only; the authenticator code remains.
void main() {
  final idToken = 'eyJhbGciOiJSUzI1NiJ9.eyJzdWIiOiIxMDgyMzQ1Njc4OTAxMjM0NTY3ODkifQ.c2lnbmF0dXJl';

  test('Google ouvre la session client, puis le code de l’application d’authentification reste demandé', () async {
    final server = Server();
    server.on('POST /api/v1/auth/google-sessions', (request) {
      expect(jsonDecode(request.body), {'idToken': idToken, 'clientInstanceRef': isA<String>()});
      expect(request.headers['Idempotency-Key'], isNull);
      return json(200, {'sessionId': id(), 'accountId': id(), 'tokenType': 'Bearer', 'token': token,
          'absoluteExpiresAt': now(), 'idleExpiresAt': now()});
    });
    final session = AgentSession(server.api());
    await session.signInWithGoogle(idToken);
    expect(session.error, isNull);
    expect(session.step, AgentStep.secondFactor);
    expect(session.admin, isNull, reason: 'no administration without the authenticator code');
    expect(session.client?.token, token);
  });

  test('un refus de Google ou un service indisponible donne un message clair et reste à la première étape', () async {
    final server = Server();
    server.on('POST /api/v1/auth/google-sessions', (_) => problem(401, 'AUTHENTICATION_REQUIRED'));
    server.on('POST /api/v1/auth/google-sessions', (_) => problem(503, 'SERVICE_UNAVAILABLE'));
    final session = AgentSession(server.api());
    await session.signInWithGoogle(idToken);
    expect(session.error, contains('Google n’a pas confirmé'));
    expect(session.step, AgentStep.signIn);
    await session.signInWithGoogle(idToken);
    expect(session.error, contains('indisponible'));
    await session.signInWithGoogle('pas un jeton');
    expect(session.step, AgentStep.signIn);
    expect(server.requests.whereType<http.Request>().length, 2);
  });
}
