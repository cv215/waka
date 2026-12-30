import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/agent_session.dart' show randomKey;
import 'package:waka_admin/src/models.dart';

import 'governance_test.dart' as g;

/// Review 7, H1: the largest assistance view of an incident the server can write (bilan-H1-tailles.md, 6 December 2026).
/// [fill] makes up the parties' text: a quote doubles when escaped, a four-byte code point does not.
Map<String, Object?> worstIncident({String fill = '"'}) {
  var minute = 0;
  String at() => '2026-12-06T${(8 + minute ~/ 60).toString().padLeft(2, '0')}:${(minute++ % 60).toString().padLeft(2, '0')}'
      ':59.123456Z';
  const most = 9223372036854775807; // 19 digits, as the server's bound assumes.
  // A refund is at most 999 999 999 F (the server's MAX_REFUND_XAF), written with plain spaces in its two sentences.
  const francs = '999 999 999';
  Map<String, Object?> message(String kind, String role, String? text, {String? decision, String? reason}) =>
      {'kind': kind, 'authorRole': role, 'decision': decision, 'reasonCode': reason, 'text': text, 'at': at()};
  // 32 000 bytes of text in all for the parties (20 messages each, report included), each within 1 000 code points and
  // 2 000 bytes: 800 quotes, or 200 four-byte code points (800 bytes).
  final party = fill == '"' ? '"' * 800 : fill * 200;
  // A contest is outside the total: 667 quotes and 333 four-byte code points, 1 000 code points and 1 999 bytes.
  final contest = '${'"' * 667}${'\u{1F600}' * 333}';
  return {
    'incidentId': g.id(), 'reservationId': g.id(), 'category': 'payment', 'state': 'contested', 'version': most,
    'viewerRole': 'assistance', 'createdAt': '2026-12-06T07:59:59.123456Z', 'idempotentReplay': false,
    'reservationKind': 'voyage', 'paidXaf': most, 'alreadyRefundedXaf': most,
    'decisionDueAt': '2026-12-07T07:59:59.123456Z',
    'messages': [
      for (var i = 0; i < 20; i++) message(i == 0 ? 'report' : 'reply', 'client', party),
      for (var i = 0; i < 20; i++) message('reply', 'driver', party),
      for (var i = 0; i < 20; i++) ...[
        message('decision', 'assistance', null, decision: 'account_review', reason: 'A' * 48),
        // The server's two fixed sentences (PersistentIncidentService), with its grouping by plain spaces.
        message('refund_granted', 'finance', 'Remboursement accordé : $francs F ajoutés à ton crédit Ouimoon.'),
        message('refund_charged', 'finance', '$francs F repris sur tes gains pour ce litige.'),
        message('contest', 'client', contest),
      ],
    ],
  };
}

int size(Object? value) => utf8.encode(jsonEncode(value)).length;

/// The same JSON, padded with spaces to exactly [length] bytes (spaces are valid JSON between values).
http.Response padded(Object? value, int length, {int status = 200}) {
  final bytes = utf8.encode(jsonEncode(value));
  expect(bytes.length, lessThanOrEqualTo(length));
  return http.Response.bytes([...bytes, ...List.filled(length - bytes.length, 0x20)], status,
      headers: {'content-type': 'application/json', 'cache-control': 'no-store'});
}

/// Headers at once, then the body only after [bodyDelay] for the paths in [slow]: as a slow mobile connection delivers a
/// large answer. The other requests go through [inner] unchanged.
class SlowBody extends http.BaseClient {
  SlowBody(this.inner, this.slow, this.bodyDelay);
  final http.Client inner;
  final Set<String> slow;
  final Duration bodyDelay;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final answer = await inner.send(request);
    if (!slow.contains(request.url.path)) return answer;
    final bytes = await answer.stream.toBytes();
    return http.StreamedResponse(Stream.fromFuture(Future.delayed(bodyDelay, () => bytes)), answer.statusCode,
        headers: answer.headers, request: request);
  }
}

void main() {
  test('le pire cas généré tient sous les plafonds, qui valent le pire cas du serveur × 1,25', () {
    expect(AdminApi.incidentViewMaxBytes, (136110 * 5 + 3) ~/ 4, reason: '136 110 × 1,25 arrondi au-dessus');
    expect(AdminApi.incidentListMaxBytes, (13611101 * 5 + 3) ~/ 4, reason: '13 611 101 × 1,25 arrondi au-dessus');
    final quotes = size(worstIncident()), emoji = size(worstIncident(fill: '\u{1F600}'));
    expect(quotes, greaterThan(emoji), reason: 'les guillemets échappés pèsent le plus');
    expect(quotes, greaterThan(120000), reason: 'un vrai pire cas, pas un petit incident');
    expect(quotes, 136110, reason: 'exactement le pire cas mesuré par le serveur (IncidentJsonSizeTest)');
    final view = AdminIncident.parse(worstIncident());
    expect(view.messages, hasLength(120));
    expect(view.messages.where((m) => m.$1 == 'assistance'), hasLength(20));
  });

  testWidgets('la réponse d’une décision : le pire cas est lu, un octet de plus que le plafond ne l’est pas', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    final worst = worstIncident();
    final incident = AdminIncident.parse(worst);
    final path = '/api/v1/admin/incidents/${incident.incidentId}/decisions';
    server.on('POST $path', (_) => padded(worst, AdminApi.incidentViewMaxBytes, status: 201));
    server.on('POST $path', (_) => padded(worst, AdminApi.incidentViewMaxBytes + 1, status: 201));
    await tester.runAsync(() async {
      Future<AdminIncident> decide() => s.api.decideIncident(s.client!, s.clientRef, s.admin!, randomKey(), incident, 'no_action',
          'SANS_SUITE', null);
      expect((await decide()).messages, hasLength(120), reason: 'plus 32 768 : la vue entière est lue');
      await expectLater(decide(), throwsA(isA<ApiProblem>().having((p) => p.uncertain, 'uncertain', isTrue)));
    });
  });

  testWidgets('la liste des incidents : 100 pires cas sont lus, un octet de plus que le plafond ne l’est pas', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    final list = [for (var i = 0; i < 100; i++) worstIncident()];
    expect(size(list), 13611101, reason: 'exactement le pire cas du serveur pour 100 éléments');
    server.on('GET /api/v1/admin/incidents', (_) => padded(list, AdminApi.incidentListMaxBytes));
    server.on('GET /api/v1/admin/incidents', (_) => padded(list, AdminApi.incidentListMaxBytes + 1));
    await tester.runAsync(() async {
      Future<List<AdminIncident>> read() => s.api.incidents(s.client!, s.clientRef, s.admin!);
      expect(await read(), hasLength(100));
      await expectLater(read(), throwsA(isA<ApiProblem>().having((p) => p.uncertain, 'uncertain', isTrue)));
    });
  });

  // Review 8, M-2: the other answers keep their 10 s; the list, up to 17 MB, has 73 s (8 s + its cap at 256 KiB/s).
  testWidgets('la liste des incidents a son propre délai de 73 s : un corps reçu en 11 s est lu, une autre lecture est coupée à 10 s',
      (tester) async {
    expect(AdminApi.incidentListTimeout, const Duration(seconds: 73), reason: '8 s + 17 013 877 octets à 256 Kio/s');
    await tester.runAsync(() async {
      final server = g.Server();
      final api = AdminApi(Uri.parse('http://localhost:8080'),
          client: SlowBody(server.client, {'/api/v1/admin/incidents', '/api/v1/admin/grants'}, const Duration(seconds: 11)));
      server.on('GET /api/v1/admin/incidents', (_) => padded([worstIncident()], 200000));
      server.on('GET /api/v1/admin/grants', (_) => padded(<Object?>[], 100));
      final client = ClientSession(g.id(), g.id(), g.token);
      final admin = AdminSession(g.adminToken, const ['ASSISTANCE']);
      final clientRef = g.id();
      final list = api.incidents(client, clientRef, admin);
      final other = api.grants(client, clientRef, admin);
      await expectLater(other, throwsA(isA<ApiProblem>().having((p) => p.uncertain, 'uncertain', isTrue)),
          reason: 'les autres réponses gardent 10 s');
      expect(await list, hasLength(1), reason: 'la liste attend jusqu’à 73 s');
    });
  });
}
