import 'dart:convert';
import 'dart:io';
import 'dart:math' show min;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/config/local_api_configuration.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_models.dart';
import 'package:waka_mobile/features/incidents/presentation/incident_forms.dart';

import 'driver_document_test.dart' as fixture;

/// Review 7, H1: the largest view of an incident the server can write for one party (bilan-H1-tailles.md, 6 December
/// 2026), built as the server's IncidentJsonSizeTest builds it. [fill] makes up the parties' text: a quote doubles when
/// escaped, a four-byte code point does not.
Map<String, Object?> worstPartyIncident({String fill = '"'}) {
  var minute = 0;
  String at() => '2026-12-06T${(8 + minute ~/ 60).toString().padLeft(2, '0')}:${(minute++ % 60).toString().padLeft(2, '0')}'
      ':59.123456Z';
  const most = 9223372036854775807; // 19 digits, as the server's bound assumes.
  // A refund is at most 999 999 999 F (the server's MAX_REFUND_XAF), written with plain spaces in the server's sentence.
  const francs = '999 999 999';
  Map<String, Object?> message(String kind, String role, String? text, {String? decision, String? reason}) =>
      {'kind': kind, 'authorRole': role, 'decision': decision, 'reasonCode': reason, 'text': text, 'at': at()};
  // 32 000 bytes of text in all for the parties (20 messages each, report included), each within 1 000 code points and
  // 2 000 bytes: 800 quotes, or 200 four-byte code points (800 bytes).
  final party = fill == '"' ? '"' * 800 : fill * 200;
  // A contest is outside the total: 667 quotes and 333 four-byte code points, 1 000 code points and 1 999 bytes.
  final contest = '${'"' * 667}${'\u{1F600}' * 333}';
  return {
    'incidentId': randomLoginId(), 'reservationId': randomLoginId(), 'category': 'payment', 'state': 'contested',
    'version': most, 'viewerRole': 'client', 'createdAt': '2026-12-06T07:59:59.123456Z', 'idempotentReplay': false,
    'reservationKind': 'voyage', 'existing': false, 'decisionDueAt': '2026-12-07T07:59:59.123456Z',
    'messages': [
      for (var i = 0; i < 20; i++) message(i == 0 ? 'report' : 'reply', 'client', party),
      for (var i = 0; i < 20; i++) message('reply', 'driver', party),
      for (var i = 0; i < 20; i++) ...[
        message('decision', 'assistance', null, decision: 'account_review', reason: 'A' * 48),
        // A party sees only the finance sentence meant for it: the client the refund, the longer one.
        message('refund_granted', 'finance', 'Remboursement accordé : $francs F ajoutés à ton crédit Ouimoon.'),
        message('contest', 'client', contest),
      ],
    ],
  };
}

int _size(Object? value) => utf8.encode(jsonEncode(value)).length;

/// The same JSON, padded with spaces to exactly [length] bytes (spaces are valid JSON after a value). Bytes, not a list
/// of numbers: the local server then writes 8 MB in milliseconds instead of seconds, inside the client's time.
Uint8List _padded(Object? value, int length) {
  final bytes = utf8.encode(jsonEncode(value));
  expect(bytes.length, lessThanOrEqualTo(length));
  return Uint8List(length)
    ..setRange(0, bytes.length, bytes)
    ..fillRange(bytes.length, length, 0x20);
}

/// The platform's own HttpClient: these tests talk to a real local server.
class _RealHttp extends HttpOverrides {}
Future<void> _realHttp(Future<void> Function() body) => HttpOverrides.runWithHttpOverrides(body, _RealHttp());

/// A local server answering every request with [status] and exactly [body], in [pieces] parts [gap] apart; the paths
/// asked, in order.
Future<(LoginClient, List<String>)> _serve(int status, List<int> body, {String type = 'application/json', int pieces = 1,
    Duration gap = Duration.zero}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final paths = <String>[];
  server.listen((request) async {
    await request.drain<void>();
    paths.add('${request.method} ${request.uri.path}');
    request.response.statusCode = status;
    request.response.headers.set('Cache-Control', 'no-store');
    request.response.headers.set('Content-Type', type);
    final size = (body.length + pieces - 1) ~/ pieces;
    try {
      for (var at = 0; at < body.length; at += size) {
        if (at > 0) {
          await request.response.flush();
          await Future<void>.delayed(gap);
        }
        request.response.add(body.sublist(at, min(at + size, body.length)));
      }
      await request.response.close();
    } on Object {
      // The client gave up and closed the connection: nothing more to write.
    }
  });
  addTearDown(() => server.close(force: true));
  final client = LoginClient(LocalApiConfiguration.parse(environment: 'dev', baseUrl: 'http://127.0.0.1:${server.port}',
      releaseMode: false));
  addTearDown(client.dispose);
  return (client, paths);
}

const _context = '41111111-2222-4333-8444-555555555555';
final _refused = throwsA(isA<PhotoProblem>().having((p) => p.failure, 'failure', PhotoFailure.invalidResponse));

void main() {
  test('le pire cas généré vaut celui du serveur ; les plafonds valent ce pire cas × 1,25 arrondi au-dessus', () {
    expect(LoginClient.incidentViewMaxBytes, 165615, reason: '132 492 × 1,25');
    expect(LoginClient.incidentListMaxBytes, 8280814, reason: '6 624 651 × 1,25, arrondi au-dessus');
    final quotes = _size(worstPartyIncident()), emoji = _size(worstPartyIncident(fill: '\u{1F600}'));
    expect(quotes, greaterThan(emoji), reason: 'escaped quotes weigh the most');
    expect(quotes, LoginClient.incidentViewWorstBytes, reason: 'exactly the worst case the server measured (IncidentJsonSizeTest)');
    expect(_size([for (var i = 0; i < 50; i++) worstPartyIncident()]), LoginClient.incidentListWorstBytes,
        reason: 'exactly the server’s worst case for 50 items');
    final view = IncidentView.parse(worstPartyIncident());
    expect(view.messages, hasLength(100));
    expect(view.messages.where((m) => m.kind == 'contest'), hasLength(20));
    expect(view.version, 9223372036854775807);
  });

  test('une vue d’incident (signalement, message) : le pire cas est lu jusqu’au plafond, un octet de plus ne l’est pas',
      () => _realHttp(() async {
    final session = fixture.grant();
    final worst = worstPartyIncident();
    final incidentId = worst['incidentId']! as String, reservationId = worst['reservationId']! as String;
    final calls = <String, Future<IncidentView> Function(LoginClient)>{
      'POST /api/v1/incidents': (c) => c.reportIncident(session, _context, randomLoginId(), reservationId, 'payment',
          'Motif : Payé deux fois\nLe chauffeur a demandé 500\u00a0F de plus à l’arrivée.', acknowledged: true),
      'POST /api/v1/incidents/$incidentId/messages': (c) => c.incidentMessage(session, _context, randomLoginId(), incidentId,
          'contest', 'Je conteste : le trajet n’a pas été fait jusqu’au bout.'),
    };
    for (final MapEntry(key: route, value: call) in calls.entries) {
      final (atCap, seen) = await _serve(201, _padded(worst, LoginClient.incidentViewMaxBytes));
      expect((await call(atCap)).messages, hasLength(100), reason: '$route: the whole view is read');
      expect(seen.single, route);
      final (over, _) = await _serve(201, _padded(worst, LoginClient.incidentViewMaxBytes + 1));
      await expectLater(call(over), _refused, reason: '$route: one byte over the cap');
    }
  }));

  test('la liste des incidents : 50 pires cas sont lus jusqu’au plafond, un octet de plus ne l’est pas', () => _realHttp(() async {
    final session = fixture.grant();
    final list = [for (var i = 0; i < 50; i++) worstPartyIncident()];
    final (atCap, seen) = await _serve(200, _padded(list, LoginClient.incidentListMaxBytes));
    expect(await atCap.myIncidents(session, _context), hasLength(50));
    expect(seen.single, 'GET /api/v1/me/incidents');
    final (over, _) = await _serve(200, _padded(list, LoginClient.incidentListMaxBytes + 1));
    await expectLater(over.myIncidents(session, _context), _refused);
  }));

  test('la liste a son propre délai de 40 s : 50 pires cas lus en 9 s passent ; une autre lecture reste coupée à 8 s',
      () => _realHttp(() async {
    expect(LoginClient.incidentListTimeout, const Duration(seconds: 40), reason: '8 s + 8 280 814 bytes at 256 KiB/s');
    final session = fixture.grant();
    final list = [for (var i = 0; i < 50; i++) worstPartyIncident()];
    final (slow, seen) = await _serve(200, _padded(list, LoginClient.incidentListMaxBytes), pieces: 10,
        gap: const Duration(seconds: 1));
    // Another GET, as slow, keeps its 8 s: its answer would come after 9 s.
    final (other, _) = await _serve(200, utf8.encode('{}  '), pieces: 2, gap: const Duration(seconds: 9));
    final clock = Stopwatch()..start();
    final refused = expectLater(other.referral(session, _context),
        throwsA(isA<PhotoProblem>().having((p) => p.failure, 'failure', PhotoFailure.uncertain)));
    expect(await slow.myIncidents(session, _context), hasLength(50));
    expect(clock.elapsed, greaterThan(const Duration(seconds: 8)), reason: 'longer than the 8 s every other GET keeps');
    expect(seen.single, 'GET /api/v1/me/incidents');
    await refused;
    expect(clock.elapsed, lessThan(const Duration(seconds: 20)));
  }));

  test('422 TEXT_TOO_LONG (plus de 1 000 points de code ou de 2 000 octets) garde son code et a ses mots', () => _realHttp(() async {
    final session = fixture.grant();
    final body = utf8.encode(jsonEncode({'type': 'about:blank', 'title': 'Unprocessable', 'status': 422, 'code': 'TEXT_TOO_LONG'}));
    for (final send in <Future<IncidentView> Function(LoginClient)>[
      (c) => c.reportIncident(session, _context, randomLoginId(), randomLoginId(), 'lost_item', '\u{1F600}' * 600,
          reservationKind: 'ride'),
      (c) => c.incidentMessage(session, _context, randomLoginId(), randomLoginId(), 'reply', '\u{1F600}' * 600),
    ]) {
      final (client, _) = await _serve(422, body, type: 'application/problem+json');
      PhotoProblem? problem;
      try {
        await send(client);
      } on PhotoProblem catch (refused) {
        problem = refused;
      }
      expect(problem?.code, 'TEXT_TOO_LONG');
      for (final payment in [false, true]) {
        expect(incidentRefusalText(problem!, payment: payment),
            'Message trop long\u00a0: 1\u202f000 caractères au plus (moins avec des émojis).', reason: 'payment $payment');
      }
    }
  }));
}
