import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:waka_admin/src/access_switches.dart' show accessGroups;
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/governance_pages.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/shell.dart' show sectionsFor;
import 'package:waka_admin/src/tasks.dart' show AdminSection;

import 'overview_test.dart' as home;
import 'team_fixtures.dart' as f;

String now() => DateTime.now().toUtc().toIso8601String();
String id() => randomKey();
final token = 'T' * 43, adminToken = 'A' * 43;

http.Response json(int status, Object? body, {String type = 'application/json'}) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': type, 'cache-control': 'no-store'});
http.Response problem(int status, String code) => json(status, {'status': status, 'code': code}, type: 'application/problem+json');

Map<String, Object?> grantJson(String account, String function, {String? grantId, bool revoked = false, bool replay = false}) => {
  'grantId': grantId ?? id(), 'accountId': account, 'function': function, 'grantedAt': now(), 'grantedBy': 'FOUNDER_BOOTSTRAP',
  'reasonCode': 'FOUNDER_BOOTSTRAP', 'revokedAt': revoked ? now() : null, 'revokedBy': revoked ? id() : null,
  'revokeReason': revoked ? 'LEFT_TEAM' : null, 'idempotentReplay': replay,
};

Map<String, Object?> auditJson(int number) => {
  'id': number, 'occurredAt': now(), 'eventType': 'ADMIN_GRANT', 'actorRef': id(), 'actorScope': 'HABILITATIONS',
  'objectType': 'admin_grant', 'objectRef': id(), 'reasonCode': 'STAFFING', 'outcome': 'APPLIED',
};

class Server {
  final requests = <http.Request>[];
  final Map<String, List<FutureOr<http.Response> Function(http.Request)>> routes = {};
  void on(String route, FutureOr<http.Response> Function(http.Request) answer) => routes.putIfAbsent(route, () => []).add(answer);
  late final client = MockClient((request) async {
    requests.add(request);
    final answers = routes['${request.method} ${request.url.path}'];
    // Every assistance screen reads this list: empty unless the test says otherwise.
    if (answers == null && request.method == 'GET' && {'/api/v1/admin/unsettled-voyage-seats', '/api/v1/admin/silent-arrivals'}.contains(request.url.path)) return json(200, []);
    // « À traiter » reads the pieces sent after an approval: none unless the test says otherwise.
    if (answers == null && request.method == 'GET' && request.url.path == '/api/v1/admin/monthly-offers') {
      return json(200, {'agreed': 0, 'nextAt': '2027-01-01T05:00:00Z', 'months': []});
    }
    if (answers == null && request.method == 'GET' && request.url.path == '/api/v1/admin/driver-pieces') return json(200, {'items': [], 'next': null});
    // K103: the figures at the top of the home page.
    if (answers == null && request.method == 'GET' && request.url.path == '/api/v1/admin/overview') {
      return json(200, home.overview(request.url.queryParameters['period']!));
    }
    // Nor any expired paper of a car (K99).
    if (answers == null && request.method == 'GET' && request.url.path == '/api/v1/admin/expired-car-papers') return json(200, []);
    // 22 December 2026: the home also reads what only the bell knew: nothing waits unless a test says otherwise.
    if (answers == null && request.method == 'GET' && {'/api/v1/admin/identity-videos', '/api/v1/admin/vehicle-conditions',
        '/api/v1/admin/driver-withdrawals', '/api/v1/admin/promotions'}.contains(request.url.path)) {
      return json(200, []);
    }
    if (answers == null && request.method == 'GET' && request.url.path == '/api/v1/admin/support-mail/threads') {
      return json(200, {'threads': [], 'next': null, 'canManageAccess': false});
    }
    // 16 December 2026: the controls of the money, quiet unless a test says otherwise.
    if (answers == null && request.method == 'GET' && request.url.path == '/api/v1/admin/finance/controls') {
      return json(200, {'withdrawalsPaused': false, 'historyCheckedAt': now(), 'historyLines': 12, 'alarms': [], 'forgedXaf': 0, 'forgedPockets': 0, 'lastAlarm': '0', 'comparable': true,
        'comparedAt': now(), 'comparedOperations': 3, 'comparisonLate': false, 'gaps': [], 'openGaps': 0, 'running': false, 'mayDecide': false});
    }
    // K114: nobody to write to unless a test says otherwise.
    if (answers == null && request.method == 'GET' && request.url.path == '/api/v1/admin/team-chat/unread') return json(200, {'count': 0});
    if (answers == null && request.method == 'GET' && request.url.path == '/api/v1/admin/team-chat') return json(200, {'conversations': [], 'removesAny': false});
    // K108: the fees of the payment provider, as Ouimoon counts them.
    if (answers == null && request.method == 'GET' && request.url.path == '/api/v1/admin/controls/provider-rates') return json(200, sameFees);
    if (answers == null || answers.isEmpty) return problem(404, 'RESOURCE_NOT_FOUND');
    return (answers.length > 1 ? answers.removeAt(0) : answers.first)(request);
  });
  AdminApi api() => AdminApi(Uri.parse('http://localhost:8080'), client: client);
}

/// Nothing to answer about the provider's fees.
const sameFees = {'providerName': 'SasPay', 'listed': true, 'compared': true,
  'readAt': '2026-12-30T15:00:00Z', 'listSilentSince': null, 'feesSilentSince': null, 'version': 'first', 'appliedAt': null, 'inForce': {
  'code': '3000+100>2000 3000+100>2000 2700+100 2700+100', 'mtnIn': {'rate': 3000, 'fixedXaf': 100, 'aboveXaf': 2000},
  'orangeIn': {'rate': 3000, 'fixedXaf': 100, 'aboveXaf': 2000}, 'mtnOut': {'rate': 2700, 'fixedXaf': 100}, 'orangeOut': {'rate': 2700, 'fixedXaf': 100},
  'usable': true, 'leastXaf': 500, 'earningsMtn': {'perMille': 37, 'fixedXaf': 100}, 'earningsOrange': {'perMille': 37, 'fixedXaf': 100},
  'creditMtn': {'perMille': 70, 'fixedXaf': 210}, 'creditOrange': {'perMille': 70, 'fixedXaf': 210}}, 'notice': null,
  'rides': [{'km': '3', 'seatPriceXaf': 420, 'seatLeftXaf': 12, 'seatNextXaf': null, 'vipPriceXaf': 700, 'vipLeftXaf': 60, 'vipNextXaf': null}], 'changesLeft': 40};

/// A session in the ready state, as after a successful login, with the given functions.
Future<(Server, AgentSession, String)> ready(List<String> functions) async {
  final server = Server(), account = id();
  final session = AgentSession(server.api());
  server.on('POST /api/v1/auth/email-sessions', (_) => json(200,
      {'sessionId': id(), 'accountId': account, 'tokenType': 'Bearer', 'token': token, 'absoluteExpiresAt': now(), 'idleExpiresAt': now()}));
  server.on('POST /api/v1/admin/sessions', (_) => json(201, {'adminSessionToken': adminToken, 'adminSessionId': id(),
    'functions': functions, 'idleExpiresAt': now(), 'absoluteExpiresAt': now(), 'serverTime': now()}));
  await session.signIn('paul.etoa@gmail.com', 'Ndole-et-plantain-2026');
  await session.openWithAuthenticator('123456');
  return (server, session, account);
}

void main() {
  group('Client des habilitations et du journal', () {
    test('attribution : 201 nouvelle, 200 identique ; lecture stricte', () async {
      final (server, s, _) = await ready(['HABILITATIONS']);
      final other = id(), grantId = id();
      server.on('POST /api/v1/admin/grants', (_) => json(201, grantJson(other, 'ADMISSION', grantId: grantId)));
      server.on('POST /api/v1/admin/grants', (_) => json(200, grantJson(other, 'ADMISSION', grantId: grantId, replay: true)));
      final first = await s.api.grant(s.client!, s.clientRef, s.admin!, other, 'ADMISSION', 'STAFFING');
      final second = await s.api.grant(s.client!, s.clientRef, s.admin!, other, 'ADMISSION', 'STAFFING');
      expect(first.grantId, second.grantId);
      final post = server.requests.lastWhere((r) => r.url.path == '/api/v1/admin/grants');
      expect(jsonDecode(post.body), {'accountId': other, 'function': 'ADMISSION', 'reasonCode': 'STAFFING'});
      expect(post.headers['X-Waka-Admin-Session'], adminToken);
      await expectLater(s.api.grant(s.client!, s.clientRef, s.admin!, other, 'ROOT', 'STAFFING'),
          throwsA(isA<ApiProblem>().having((p) => p.status, 'status', 400)));
      server.on('GET /api/v1/admin/grants', (_) => json(200, [{...grantJson(other, 'AUDIT'), 'phone': '+237600000001'}]));
      await expectLater(s.api.grants(s.client!, s.clientRef, s.admin!), throwsA(isA<ResponseShapeError>()));
      final half = {...grantJson(other, 'AUDIT', revoked: true), 'revokeReason': null};
      expect(() => GrantView.parse(half), throwsA(isA<ResponseShapeError>()));
    });

    test('journal : filtres et curseur dans la requête, rien d’autre', () async {
      final (server, s, _) = await ready(['AUDIT']);
      final object = id();
      server.on('GET /api/v1/admin/audit', (_) => json(200, [auditJson(7)]));
      final entries = await s.api.audit(s.client!, s.clientRef, s.admin!, objectType: 'admin_grant', objectId: object, cursor: 8, limit: 10);
      expect(entries.single.id, 7);
      expect(server.requests.last.url.query, 'objectType=admin_grant&objectId=$object&cursor=8&limit=10');
      await expectLater(s.api.audit(s.client!, s.clientRef, s.admin!, objectId: 'a b'),
          throwsA(isA<ApiProblem>().having((p) => p.status, 'status', 400)));
      expect(() => AuditEntry.parse({...auditJson(1), 'detail': 'contenu'}), throwsA(isA<ResponseShapeError>()));
    });
  });

  group('Écrans', () {
    void large(WidgetTester tester) {
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
    }

    group('fondateur, 30 décembre : l’adjoint donne et retire les accès, sans toucher au fondateur', () {
      test('« vraiment tous les accès » : chacun des six ouvre sa page et elle seule, le fondateur les garde toutes', () async {
        const pages = {'CONTROLS': AdminSection.controls, 'LIVE_RIDES': AdminSection.liveRides, 'SETTINGS': AdminSection.settings,
          'MAPS': AdminSection.maps, 'FOUNDER_NOTES': AdminSection.notes};
        for (final MapEntry(key: function, value: page) in pages.entries) {
          expect(sectionsFor((await ready([function])).$2), [page], reason: function);
        }
        final (_, founder, _) = await ready(['HABILITATIONS']);
        expect(sectionsFor(founder), containsAll(pages.values), reason: 'sa session ouverte avant la mise à jour garde tout');
        expect(founder.canDirect, isTrue);
        final (_, decides, _) = await ready(['DIRECTION', 'STATISTICS']);
        expect(decides.canDirect, isTrue);
        expect(sectionsFor(decides).toSet().intersection(pages.values.toSet()), isEmpty, reason: 'les décisions réservées n’ouvrent aucune de ces pages');
        // Le poste d'adjoint : le même menu que le fondateur.
        final everything = [for (final one in adminFunctions) if (!const {'HABILITATIONS', 'PROSPECTION'}.contains(one)) one];
        final (_, deputy, _) = await ready(everything);
        final (_, complete, _) = await ready([...adminFunctions.difference({'PROSPECTION'})]);
        expect(sectionsFor(deputy), sectionsFor(complete));
        expect(functionLabels.keys.toSet(), adminFunctions, reason: 'chaque accès a un nom en français');
        expect({for (final group in accessGroups.values) ...group}, adminFunctions.difference({'HABILITATIONS'}), reason: 'et une place dans la liste');
      });

      testWidgets('le journal dit en mots ce qui a changé, et par qui', (tester) async {
        large(tester);
        final (server, s, own) = (await tester.runAsync(() => ready(['HABILITATIONS', 'TEAM', 'AUDIT'])))!;
        final deputy = id();
        server.on('GET /api/v1/admin/team', (_) => json(200, f.team([f.member('SUPER_ADMIN', null, accountId: own, you: true),
          f.member('SUPPLEANT', 'CHEF', accountId: deputy, email: 'carine.fouda@gmail.com')])));
        server.on('GET /api/v1/admin/audit', (_) => json(200, [
          {...auditJson(9), 'eventType': 'PRICES_CHANGED', 'actorRef': deputy, 'actorScope': 'CONTROLS', 'objectType': 'fare_schedule', 'objectRef': 'launch-v11'},
          {...auditJson(8), 'eventType': 'PLATFORM_SETTING_CHANGED', 'actorRef': own, 'objectType': 'platform_setting', 'objectRef': 'withdrawal_minimum_xaf'},
        ]));
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: AuditPage(session: s))));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pumpAndSettle();
        expect(find.text('Prix changés'), findsOneWidget);
        expect(find.textContaining('· par carine.fouda@gmail.com'), findsOneWidget);
        expect(find.text('Réglage changé'), findsOneWidget);
        expect(find.textContaining('· par toi'), findsOneWidget);
      });

      test('tous les accès ouverts sont lus, même au-delà de 200 lignes', () {
        final many = [for (var i = 0; i < 260; i++) grantJson(id(), 'ASSISTANCE')];
        expect(GrantView.parseList(many), hasLength(260));
        expect(() => GrantView.parseList([for (var i = 0; i < 2001; i++) many.first]), throwsA(isA<ResponseShapeError>()));
      });

    });

    testWidgets('journal : jamais un nom technique en titre, même pour ce qui n’est pas encore traduit', (tester) async {
      large(tester);
      final (server, s, _) = (await tester.runAsync(() => ready(['AUDIT'])))!;
      server.on('GET /api/v1/admin/audit', (_) => json(200, [
        {...auditJson(9), 'eventType': 'PAYMENT_DISPUTES_OVERDUE_NOT_TOLD', 'objectType': 'payment_dispute'},
        {...auditJson(8), 'eventType': 'CONNECTION_ZONES_READ', 'objectType': 'connection_city'},
        {...auditJson(7), 'eventType': 'SOMETHING_NEW', 'objectType': 'something_new'},
      ]));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: AuditPage(session: s))));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      expect(find.text('Contestation de paiement'), findsOneWidget);
      expect(find.text('Connexions par ville'), findsOneWidget);
      expect(find.text('Autre action'), findsOneWidget);
      for (final technical in ['payment_dispute', 'connection_city', 'something_new']) {
        expect(find.text(technical), findsNothing);
      }
    });
    testWidgets('journal : page suivante avec le curseur de la dernière entrée', (tester) async {
      large(tester);
      final (server, s, _) = (await tester.runAsync(() => ready(['AUDIT'])))!;
      server.on('GET /api/v1/admin/audit', (_) => json(200, [for (var i = 100; i > 50; i--) auditJson(i)]));
      server.on('GET /api/v1/admin/audit', (_) => json(200, [auditJson(50)]));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: AuditPage(session: s))));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Entrées plus anciennes'), 500, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('Entrées plus anciennes'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      final audits = server.requests.where((r) => r.url.path == '/api/v1/admin/audit').toList();
      expect(audits.first.url.query, 'limit=50');
      expect(audits.last.url.query, 'cursor=51&limit=50');
      expect(find.text('Entrées plus anciennes'), findsNothing);
    });
  });
}
