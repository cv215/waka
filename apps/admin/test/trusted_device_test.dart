import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/models.dart';

String now() => DateTime.now().toUtc().toIso8601String();
final token = 'T' * 43, adminToken = 'A' * 43;

http.Response json(int status, Object? body) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json', 'cache-control': 'no-store'});
http.Response empty(int status) => http.Response('', status, headers: {'cache-control': 'no-store'});
http.Response problem(int status, String code) => json(status, {'status': status, 'code': code});

final founder = randomKey();
Map<String, Object?> client() => {'sessionId': randomKey(), 'accountId': founder, 'tokenType': 'Bearer', 'token': token,
  'absoluteExpiresAt': now(), 'idleExpiresAt': now()};
Map<String, Object?> admin() => {'adminSessionToken': adminToken, 'adminSessionId': randomKey(), 'functions': ['HABILITATIONS'],
  'idleExpiresAt': now(), 'absoluteExpiresAt': now(), 'serverTime': now()};

/// Two scripted servers: the usual calls, and the browser client that carries the device cookie.
class Server {
  final plain = <http.Request>[], device = <http.Request>[];
  final Map<String, http.Response Function(http.Request)> routes = {};
  MockClient _mock(List<http.Request> log) => MockClient((request) async {
    log.add(request);
    final answer = routes['${request.method} ${request.url.path}'];
    return answer == null ? problem(404, 'RESOURCE_NOT_FOUND') : answer(request);
  });
  late final plainClient = _mock(plain), deviceClient = _mock(device);
  AdminApi api({bool browser = true}) =>
      AdminApi(Uri.parse('http://localhost:8080'), client: plainClient, deviceClient: browser ? deviceClient : null);
}

/// What this page remembers in the browser, for one test.
class Memory {
  String? account;
  AgentSession session(AdminApi api) =>
      AgentSession(api, readTrustedAccount: () => account, writeTrustedAccount: (value) => account = value);
}

Future<AgentSession> signedUpTo(Server server, {required bool remember, Memory? memory}) async {
  server.routes['POST /api/v1/auth/email-sessions'] = (_) => json(200, client());
  server.routes['POST /api/v1/admin/sessions'] = (_) => json(201, admin());
  final session = (memory ?? Memory()).session(server.api());
  await session.signIn('paul.etoa@gmail.com', 'Mot-de-passe-long');
  session.setRememberDevice(remember);
  await session.openWithAuthenticator('123456');
  return session;
}

void main() {
  test('case non cochée : aucun appareil enregistré', () async {
    final server = Server();
    final session = await signedUpTo(server, remember: false);
    expect(session.step, AgentStep.ready);
    expect(session.trusted, isFalse);
    expect(server.device, isEmpty);
  });

  test('case cochée : l’appareil est enregistré avec les preuves, par le client à cookie seulement', () async {
    final server = Server()..routes['POST /api/v1/admin/trusted-devices'] = ((_) => empty(201));
    final session = await signedUpTo(server, remember: true);
    expect(session.trusted, isTrue);
    final trust = server.device.single;
    expect(trust.url.path, '/api/v1/admin/trusted-devices');
    expect(trust.headers['Authorization'], 'Bearer $token');
    expect(trust.headers['X-Waka-Admin-Session'], adminToken);
    expect(trust.body, isEmpty);
    // The usual calls never go through the cookie client.
    expect(server.plain.map((r) => r.url.path), isNot(contains('/api/v1/admin/trusted-devices')));
  });

  test('un appareil qui ne peut pas être enregistré n’empêche pas d’ouvrir l’administration', () async {
    final server = Server()..routes['POST /api/v1/admin/trusted-devices'] = ((_) => problem(403, 'ORIGIN_REFUSED'));
    final session = await signedUpTo(server, remember: true);
    expect(session.step, AgentStep.ready);
    expect(session.trusted, isFalse);
    expect(session.trustFailed, isTrue);
  });

  test('à l’ouverture : un appareil de confiance rouvre l’administration sans mot de passe ni code', () async {
    final server = Server()..routes['POST /api/v1/admin/trusted-devices/resumptions'] =
        (_) => json(200, {'session': client(), 'admin': admin()});
    final session = (Memory()..account = founder).session(server.api());
    await session.resume();
    expect(session.step, AgentStep.ready);
    expect(session.trusted, isTrue);
    expect(session.canManageGrants, isTrue);
    final request = server.device.single;
    expect(jsonDecode(request.body), {'clientInstanceRef': session.clientRef});
    expect(request.headers.containsKey('Authorization'), isFalse);
    expect(session.error, isNull);
  });

  test('à l’ouverture : sans appareil de confiance, la connexion habituelle sans message', () async {
    final server = Server()..routes['POST /api/v1/admin/trusted-devices/resumptions'] = ((_) => problem(401, 'INVALID_ADMIN_SESSION'));
    final session = (Memory()..account = founder).session(server.api());
    await session.resume();
    expect(session.step, AgentStep.signIn);
    expect(session.client, isNull);
    expect(session.error, isNull);
  });

  test('une réponse de reprise inattendue est refusée', () async {
    final server = Server()..routes['POST /api/v1/admin/trusted-devices/resumptions'] =
        (_) => json(200, {'session': client(), 'admin': admin(), 'extra': 1});
    final session = (Memory()..account = founder).session(server.api());
    await session.resume();
    expect(session.step, AgentStep.signIn);
    expect(session.client, isNull);
  });

  test('hors navigateur : ni case ni reprise', () async {
    final server = Server();
    final session = Memory().session(server.api(browser: false));
    expect(session.api.remembersDevices, isFalse);
    await session.resume();
    session.setRememberDevice(true);
    expect(session.rememberDevice, isFalse);
    expect(session.step, AgentStep.signIn);
    expect(server.device, isEmpty);
  });

  test('session expirée sur un appareil de confiance : l’administration se rouvre seule', () async {
    final server = Server()..routes['POST /api/v1/admin/trusted-devices/resumptions'] =
        (_) => json(200, {'session': client(), 'admin': admin()});
    final session = (Memory()..account = founder).session(server.api());
    await session.resume();
    session.handleSessionLoss(const ApiProblem(401, 'INVALID_ADMIN_SESSION'));
    await Future<void>.delayed(Duration.zero);
    await pumpEventQueue();
    expect(session.step, AgentStep.ready);
    expect(server.device.where((r) => r.url.path.endsWith('/resumptions')), hasLength(2));
  });

  test('se déconnecter oublie l’appareil', () async {
    final server = Server()
      ..routes['POST /api/v1/admin/trusted-devices'] = ((_) => empty(201))
      ..routes['POST /api/v1/admin/trusted-devices/current/revocations'] = ((_) => empty(204));
    final session = await signedUpTo(server, remember: true);
    await session.logout();
    expect(session.step, AgentStep.signIn);
    expect(session.trusted, isFalse);
    expect(server.device.map((r) => r.url.path), contains('/api/v1/admin/trusted-devices/current/revocations'));
  });

  test('liste des appareils : lecture stricte et retrait d’un autre appareil', () async {
    final other = randomKey();
    final server = Server()
      ..routes['POST /api/v1/admin/trusted-devices'] = ((_) => empty(201))
      ..routes['GET /api/v1/admin/trusted-devices'] = ((_) => json(200, [
        {'deviceId': randomKey(), 'label': 'Chrome · Windows', 'createdAt': now(), 'lastUsedAt': now(), 'expiresAt': now(), 'current': true},
        {'deviceId': other, 'label': 'Safari · iPhone', 'createdAt': now(), 'lastUsedAt': now(), 'expiresAt': now(), 'current': false},
      ]))
      ..routes['POST /api/v1/admin/trusted-devices/$other/revocations'] = ((_) => empty(204));
    final session = await signedUpTo(server, remember: true);
    final devices = await session.api.devices(session.client!, session.clientRef, session.admin!);
    expect(devices.map((d) => d.label), ['Chrome · Windows', 'Safari · iPhone']);
    expect(devices.first.current, isTrue);
    await session.api.untrustDevice(session.client!, session.clientRef, session.admin!, other);
    expect(server.device.last.url.path, '/api/v1/admin/trusted-devices/$other/revocations');
    expect(() => TrustedDevice.parse({'deviceId': other, 'label': 'x' * 41, 'createdAt': now(), 'lastUsedAt': now(),
      'expiresAt': now(), 'current': false}), throwsA(isA<ResponseShapeError>()));
  });

  test('case cochée : le compte qui fait confiance est retenu, et oublié à la déconnexion', () async {
    final memory = Memory();
    final server = Server()
      ..routes['POST /api/v1/admin/trusted-devices'] = ((_) => empty(201))
      ..routes['POST /api/v1/admin/trusted-devices/current/revocations'] = ((_) => empty(204));
    final session = await signedUpTo(server, remember: true, memory: memory);
    expect(memory.account, founder);
    await session.logout();
    expect(memory.account, isNull);
  });

  test('un appareil reconnu pour un autre compte, ou jamais confié ici, est refusé et terminé', () async {
    for (final remembered in [null, randomKey()]) {
      final server = Server()
        ..routes['POST /api/v1/admin/trusted-devices/resumptions'] = ((_) => json(200, {'session': client(), 'admin': admin()}))
        ..routes['POST /api/v1/admin/trusted-devices/current/revocations'] = ((_) => empty(204));
      final session = (Memory()..account = remembered).session(server.api());
      await session.resume();
      expect(session.step, AgentStep.signIn);
      expect(session.client, isNull);
      expect(session.trusted, isFalse);
      expect(server.device.map((r) => r.url.path), contains('/api/v1/admin/trusted-devices/current/revocations'));
      expect(server.plain.map((r) => r.url.path), containsAll(['/api/v1/admin/sessions/current/revocations']));
    }
  });
}
