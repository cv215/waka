import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:waka_admin/src/account_id.dart' show displayAccountId;
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/governance_pages.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/shell.dart' show sectionsFor;
import 'package:waka_admin/src/tasks.dart' show AdminSection;

import 'overview_test.dart' as home;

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

    testWidgets('habilitations : pas de retrait de soi-même, refus expliqué, attribution envoyée', (tester) async {
      large(tester);
      final (server, s, own) = (await tester.runAsync(() => ready(['HABILITATIONS', 'AUDIT'])))!;
      final other = id();
      server.on('GET /api/v1/admin/grants', (_) => json(200, [grantJson(own, 'HABILITATIONS'), grantJson(other, 'ADMISSION')]));
      server.on('POST /api/v1/admin/grants', (_) => problem(403, 'SELF_GRANT_FORBIDDEN'));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: GrantsPage(session: s))));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      expect(find.text('Ton identifiant'), findsOneWidget);
      expect(find.text(displayAccountId(own)), findsWidgets, reason: 'son identifiant en entier, jamais coupé');
      expect(find.text('Retirer'), findsOneWidget, reason: 'seule l’habilitation d’un autre compte peut être retirée');
      expect(find.text('Toi · super administrateur'), findsOneWidget);
      expect(find.text('Super administrateur'), findsOneWidget, reason: 'son propre accès, sans bouton Retirer');
      expect(find.widgetWithText(CheckboxListTile, 'Super administrateur'), findsNothing,
          reason: 'le rôle de super administrateur ne se coche pas');
      // Copied by hand from a phone: the invisible break marks and spaces are removed before sending.
      await tester.enterText(find.widgetWithText(TextField, 'Identifiant du compte de l’agent'), ' ${displayAccountId(own)} ');
      await tester.tap(find.text('Donner ces accès'));
      await tester.pumpAndSettle();
      expect(find.text('Coche au moins un accès à donner.'), findsOneWidget);
      expect(server.requests.where((r) => r.method == 'POST' && r.url.path == '/api/v1/admin/grants'), isEmpty, reason: 'rien n’est envoyé sans accès coché');
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Admissions des chauffeurs'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Donner ces accès'));
      await tester.pumpAndSettle();
      expect(find.text('Donner ces accès ?'), findsOneWidget, reason: 'une confirmation nomme chaque accès');
      await tester.tap(find.widgetWithText(FilledButton, 'Donner ces accès').last);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      expect(find.textContaining('Tu ne peux ni te donner ni te retirer'), findsOneWidget);
      final post = server.requests.lastWhere((r) => r.method == 'POST' && r.url.path == '/api/v1/admin/grants');
      expect(jsonDecode(post.body), {'accountId': own, 'function': 'ADMISSION', 'reasonCode': 'NOUVEL_AGENT'});
    });

    testWidgets('fondateur, 12 décembre : la personne se choisit par son adresse, chaque identifiant est entier et se copie',
        (tester) async {
      large(tester);
      final (server, s, own) = (await tester.runAsync(() => ready(['HABILITATIONS', 'TEAM'])))!;
      final carine = id(), amina = id();
      server.on('GET /api/v1/admin/grants', (_) => json(200, [grantJson(own, 'HABILITATIONS'), grantJson(amina, 'ASSISTANCE')]));
      Map<String, Object?> person(String account, String? email, String post, {bool you = false}) => {
        'accountId': account, 'email': email, 'post': post, 'level': post == 'SUPER_ADMIN' ? null : 'MEMBRE',
        'since': null, 'secondFactorActive': true, 'lastAdminSessionAt': null, 'you': you, 'manageable': !you,
        'emailBudgetGrantId': null,
      };
      server.on('GET /api/v1/admin/team', (_) => json(200, {'members': [
        person(own, null, 'SUPER_ADMIN', you: true),
        person(carine, 'carine.fouda@gmail.com', 'EXAMINATEUR'),
        person(amina, 'amina.nkoulou@yahoo.fr', 'SERVICE_CLIENT'),
      ], 'invitations': [], 'assignable': []}));
      server.on('POST /api/v1/admin/grants', (_) => json(201, grantJson(carine, 'FINANCE')));
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: GrantsPage(session: s))));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();

      expect(find.text('amina.nkoulou@yahoo.fr'), findsOneWidget, reason: 'le bloc d’accès porte l’adresse, plus « Agent 1a2b… »');
      expect(find.text(displayAccountId(amina)), findsOneWidget, reason: 'et l’identifiant entier');
      await tester.tap(find.widgetWithText(TextButton, 'Copier').last);
      await tester.pumpAndSettle();
      expect(copied, [amina], reason: 'l’identifiant exact, sans les marques de coupure de l’affichage');
      expect(find.text('Copié'), findsOneWidget);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async =>
          call.method == 'Clipboard.setData' ? throw PlatformException(code: 'NotAllowedError') : null);
      await tester.tap(find.widgetWithText(TextButton, 'Copier').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('Ce navigateur ne permet pas de copier ici'), findsOneWidget,
          reason: 'un navigateur qui refuse la copie : une consigne, pas une erreur muette');
      expect(tester.takeException(), isNull);

      final picker = find.widgetWithText(DropdownButtonFormField<String>, 'Personne de l’équipe');
      await tester.tap(picker);
      await tester.pumpAndSettle();
      expect(find.textContaining('Toi'), findsOneWidget, reason: 'ni soi-même ni le fondateur dans la liste à choisir');
      await tester.tap(find.text('carine.fouda@gmail.com · Examinateur').last);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Identifiant du compte de l’agent')).controller!.text, carine,
          reason: 'choisir la personne remplit son identifiant : plus rien à coller');
      await tester.enterText(find.widgetWithText(TextField, 'Identifiant du compte de l’agent'), amina);
      await tester.pump();
      expect(find.text('carine.fouda@gmail.com · Examinateur'), findsNothing,
          reason: 'relecture : la liste suit le champ, elle ne montre jamais une autre personne que la cible');
      expect(find.text('amina.nkoulou@yahoo.fr · Service client'), findsOneWidget);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text('carine.fouda@gmail.com · Examinateur').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Finances'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Donner ces accès'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(AlertDialog), matching: find.text('À : carine.fouda@gmail.com')), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Donner ces accès').last);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      final post = server.requests.lastWhere((r) => r.method == 'POST' && r.url.path == '/api/v1/admin/grants');
      expect(jsonDecode(post.body), {'accountId': carine, 'function': 'FINANCE', 'reasonCode': 'NOUVEL_AGENT'},
          reason: 'le serveur reçoit le même identifiant qu’avant : rien ne change pour les droits');
    });

    group('fondateur, 30 décembre : l’adjoint donne et retire les accès, sans toucher au fondateur', () {
      Map<String, Object?> person(String account, String? email, String post, {bool you = false}) => {
        'accountId': account, 'email': email, 'post': post, 'level': post == 'SUPER_ADMIN' ? null : post == 'SUPPLEANT' ? 'CHEF' : 'MEMBRE',
        'since': null, 'secondFactorActive': true, 'lastAdminSessionAt': null, 'you': you, 'manageable': false, 'emailBudgetGrantId': null,
      };
      const held = ['ADMISSION', 'ASSISTANCE', 'TEAM', 'STATISTICS', 'FINANCE'];

      testWidgets('la page : ses accès seulement, qui a donné quoi, aucun bouton pour lui ni pour un autre adjoint', (tester) async {
        large(tester);
        final (server, s, own) = (await tester.runAsync(() => ready(held)))!;
        expect(sectionsFor(s), isNot(contains(AdminSection.grants)), reason: 'le serveur n’a pas encore répondu');
        final founder = id(), other = id(), amina = id(), given = id();
        server.on('GET /api/v1/admin/grants/giveable', (_) => json(200, {'functions': ['ADMISSION', 'ASSISTANCE', 'STATISTICS', 'FINANCE']}));
        server.on('GET /api/v1/admin/grants', (_) => json(200, [
          {...grantJson(own, 'ASSISTANCE'), 'grantedBy': founder, 'reasonCode': 'POST_SUPPLEANT'},
          {...grantJson(other, 'ASSISTANCE'), 'grantedBy': founder, 'reasonCode': 'POST_SUPPLEANT'},
          {...grantJson(amina, 'ADMISSION'), 'grantedBy': founder, 'reasonCode': 'NOUVEL_AGENT'},
          {...grantJson(amina, 'STATISTICS', grantId: given), 'grantedBy': own, 'reasonCode': 'NOUVELLE_MISSION'},
        ]));
        server.on('GET /api/v1/admin/team', (_) => json(200, {'members': [
          person(founder, null, 'SUPER_ADMIN'), person(own, 'carine.fouda@gmail.com', 'SUPPLEANT', you: true),
          person(other, 'blaise.mvondo@gmail.com', 'SUPPLEANT'), person(amina, 'amina.nkoulou@yahoo.fr', 'SERVICE_CLIENT'),
        ], 'invitations': [], 'assignable': []}));
        server.on('POST /api/v1/admin/grants/$given/revocations', (_) => json(200, {...grantJson(amina, 'STATISTICS', grantId: given),
          'revokedAt': now(), 'revokedBy': own, 'revokeReason': 'FIN_DE_MISSION'}));
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: GrantsPage(session: s))));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pumpAndSettle();
        expect(sectionsFor(s), contains(AdminSection.grants), reason: 'la page est dans son menu');
        expect(sectionsFor(s), isNot(contains(AdminSection.controls)), reason: 'et rien d’autre du fondateur');
        expect(sectionsFor(s), isNot(contains(AdminSection.settings)));

        final offered = tester.widgetList<CheckboxListTile>(find.byType(CheckboxListTile)).map((t) => (t.title! as Text).data).toList();
        expect(offered, ['Admissions des chauffeurs', 'Assistance', 'Finances', 'Statistiques'], reason: 'ni « Équipe », ni un accès qu’il n’a pas');
        expect(find.text('Toi · administrateur suppléant'), findsOneWidget);
        expect(find.textContaining('à toi seul'), findsNothing);
        expect(find.textContaining('Les accès du fondateur n’apparaissent pas ici'), findsOneWidget);
        expect(find.textContaining('· Nouvel agent · par le fondateur'), findsOneWidget);
        expect(find.textContaining('· Nouvelle mission · par toi'), findsOneWidget);
        expect(find.text('Retirer'), findsNWidgets(2), reason: 'les deux accès d’Amina : ni les siens, ni ceux de l’autre adjoint');
        final picker = find.widgetWithText(DropdownButtonFormField<String>, 'Personne de l’équipe');
        expect(tester.widget<DropdownButton<String>>(find.descendant(of: picker, matching: find.byType(DropdownButton<String>)))
            .items!.map((i) => i.value), [amina], reason: 'ni lui, ni le fondateur, ni l’autre adjoint');

        await tester.ensureVisible(find.text('Retirer').last);
        await tester.tap(find.text('Retirer').last);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Retirer'));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pumpAndSettle();
        expect(server.requests.where((r) => r.url.path == '/api/v1/admin/grants/$given/revocations'), hasLength(1));
        expect(tester.takeException(), isNull);
      });

      testWidgets('le fondateur voit ce que son adjoint a donné, et le retire', (tester) async {
        large(tester);
        final (server, s, own) = (await tester.runAsync(() => ready(['HABILITATIONS', 'TEAM'])))!;
        final deputy = id(), amina = id();
        server.on('GET /api/v1/admin/grants', (_) => json(200, [
          grantJson(own, 'HABILITATIONS'), {...grantJson(amina, 'FINANCE'), 'grantedBy': deputy, 'reasonCode': 'NOUVELLE_MISSION'},
          {...grantJson(deputy, 'TEAM'), 'grantedBy': own, 'reasonCode': 'POST_SUPPLEANT'},
        ]));
        server.on('GET /api/v1/admin/team', (_) => json(200, {'members': [person(own, null, 'SUPER_ADMIN', you: true),
          person(deputy, 'carine.fouda@gmail.com', 'SUPPLEANT')], 'invitations': [], 'assignable': []}));
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: GrantsPage(session: s))));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pumpAndSettle();
        expect(find.textContaining('· par carine.fouda@gmail.com'), findsOneWidget);
        expect(find.text('Retirer'), findsNWidgets(2), reason: 'celui d’Amina et celui de son adjoint');
        expect(tester.widgetList(find.byType(CheckboxListTile)), hasLength(grantableFunctions.length));
        expect(find.textContaining('ton adjoint ne peut ni te donner ni te retirer un accès'), findsOneWidget);
        expect(server.requests.where((r) => r.url.path.endsWith('/giveable')), isEmpty, reason: 'le fondateur n’a rien à demander');
      });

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
        final everything = [for (final f in adminFunctions) if (f != 'HABILITATIONS') f];
        final (server, deputy, _) = await ready(everything);
        server.on('GET /api/v1/admin/grants/giveable', (_) => json(200, {'functions': [for (final f in everything) if (f != 'TEAM') f]}));
        await deputy.readGiveable();
        final (_, complete, _) = await ready([...adminFunctions]);
        expect(sectionsFor(deputy), sectionsFor(complete));
        expect(grantableFunctions.toSet(), adminFunctions.difference({'HABILITATIONS', 'TEAM'}));
      });

      testWidgets('« Tout cocher » coche ce qui manque ; ce qui est déjà donné se voit et ne part pas deux fois', (tester) async {
        large(tester);
        final (server, s, own) = (await tester.runAsync(() => ready(['HABILITATIONS', 'TEAM'])))!;
        final deputy = id(), amina = id();
        server.on('GET /api/v1/admin/grants', (_) => json(200, [
          grantJson(own, 'HABILITATIONS'), {...grantJson(amina, 'ASSISTANCE'), 'reasonCode': 'NOUVEL_AGENT'},
          for (final f in grantableFunctions) {...grantJson(deputy, f), 'grantedBy': own, 'reasonCode': 'POST_SUPPLEANT'},
        ]));
        server.on('GET /api/v1/admin/team', (_) => json(200, {'members': [person(own, null, 'SUPER_ADMIN', you: true),
          person(deputy, 'carine.fouda@gmail.com', 'SUPPLEANT'), person(amina, 'amina.nkoulou@yahoo.fr', 'SERVICE_CLIENT')],
          'invitations': [], 'assignable': []}));
        server.on('POST /api/v1/admin/grants', (r) => json(201, grantJson(amina, (jsonDecode(r.body) as Map)['function'] as String)));
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: GrantsPage(session: s))));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pumpAndSettle();
        final field = find.widgetWithText(TextField, 'Identifiant du compte de l’agent');
        CheckboxListTile box(String label) => tester.widget(find.widgetWithText(CheckboxListTile, label));

        await tester.enterText(field, amina);
        await tester.pumpAndSettle();
        expect((box('Assistance').value, box('Assistance').onChanged), (true, null), reason: 'déjà donné : coché et figé');
        expect(find.textContaining('Déjà donné.'), findsOneWidget);
        await tester.tap(find.text('Tout cocher'));
        await tester.pumpAndSettle();
        expect(tester.widgetList<CheckboxListTile>(find.byType(CheckboxListTile)).every((t) => t.value!), isTrue);
        await tester.tap(find.text('Tout décocher'));
        await tester.pumpAndSettle();
        expect(tester.widgetList<CheckboxListTile>(find.byType(CheckboxListTile)).where((t) => t.value!), hasLength(1));
        await tester.tap(find.text('Tout cocher'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Donner ces accès'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Donner ces accès').last);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
        await tester.pumpAndSettle();
        final sent = [for (final r in server.requests) if (r.method == 'POST' && r.url.path == '/api/v1/admin/grants') (jsonDecode(r.body) as Map)['function']];
        expect(sent, [for (final f in grantableFunctions) if (f != 'ASSISTANCE') f], reason: 'tout ce qui manquait, une fois, jamais ce qui était déjà là');

        await tester.enterText(field, deputy);
        await tester.pumpAndSettle();
        expect(find.text('Cette personne a déjà tous ces accès.'), findsOneWidget);
        expect(find.text('Tout cocher'), findsNothing);
        expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Donner ces accès')).onPressed, isNull);
        expect(tester.takeException(), isNull);
      });

      testWidgets('ce qui est coché pour une personne ne part jamais à une autre', (tester) async {
        large(tester);
        final (server, s, own) = (await tester.runAsync(() => ready(['HABILITATIONS', 'TEAM'])))!;
        final amina = id(), paul = id();
        server.on('GET /api/v1/admin/grants', (_) => json(200, [grantJson(own, 'HABILITATIONS')]));
        server.on('GET /api/v1/admin/team', (_) => json(200, {'members': [person(own, null, 'SUPER_ADMIN', you: true),
          person(amina, 'amina.nkoulou@yahoo.fr', 'SERVICE_CLIENT'), person(paul, 'paul.etoa@yahoo.fr', 'DESIGNER')], 'invitations': [], 'assignable': []}));
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: GrantsPage(session: s))));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pumpAndSettle();
        final field = find.widgetWithText(TextField, 'Identifiant du compte de l’agent');
        int ticked() => tester.widgetList<CheckboxListTile>(find.byType(CheckboxListTile)).where((t) => t.value!).length;
        await tester.tap(find.widgetWithText(CheckboxListTile, 'Finances'));
        await tester.pumpAndSettle();
        await tester.enterText(field, amina);
        await tester.pumpAndSettle();
        expect(ticked(), 1, reason: 'coché avant de choisir la personne : gardé');
        await tester.enterText(field, paul);
        await tester.pumpAndSettle();
        expect(ticked(), 0, reason: 'une autre personne : on recommence');
        expect(tester.takeException(), isNull);
      });

      testWidgets('le journal dit en mots ce qui a changé, et par qui', (tester) async {
        large(tester);
        final (server, s, own) = (await tester.runAsync(() => ready(['HABILITATIONS', 'TEAM', 'AUDIT'])))!;
        final deputy = id();
        server.on('GET /api/v1/admin/team', (_) => json(200, {'members': [person(own, null, 'SUPER_ADMIN', you: true),
          person(deputy, 'carine.fouda@gmail.com', 'SUPPLEANT')], 'invitations': [], 'assignable': []}));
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

      testWidgets('sur un petit téléphone, la page de l’adjoint tient sans rien couper', (tester) async {
        tester.view
          ..physicalSize = const Size(360, 640)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final (server, s, own) = (await tester.runAsync(() => ready(held)))!;
        final amina = id();
        server.on('GET /api/v1/admin/grants/giveable', (_) => json(200, {'functions': ['ADMISSION', 'ASSISTANCE', 'STATISTICS', 'FINANCE']}));
        server.on('GET /api/v1/admin/grants', (_) => json(200, [{...grantJson(amina, 'STATISTICS'), 'grantedBy': own, 'reasonCode': 'NOUVELLE_MISSION'}]));
        server.on('GET /api/v1/admin/team', (_) => json(200, {'members': [person(own, 'carine.fouda@gmail.com', 'SUPPLEANT', you: true),
          person(amina, 'amina.nkoulou.ebodo.service.client@yahoo.fr', 'SERVICE_CLIENT')], 'invitations': [], 'assignable': []}));
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: GrantsPage(session: s))));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pumpAndSettle();
        expect(find.textContaining('Le fondateur est prévenu'), findsOneWidget);
        await tester.scrollUntilVisible(find.text('Retirer'), 200, scrollable: find.byType(Scrollable).first);
        expect(tester.takeException(), isNull, reason: 'rien ne déborde à 360 px');
      });

      test('un responsable n’a pas la page ; un serveur muet se redemande', () async {
        final (server, s, _) = await ready(['ASSISTANCE', 'TEAM']);
        await Future<void>.delayed(const Duration(milliseconds: 20)); // la demande de l’ouverture, sans réponse ici
        server.on('GET /api/v1/admin/grants/giveable', (_) => problem(503, 'SERVICE_UNAVAILABLE'));
        server.on('GET /api/v1/admin/grants/giveable', (_) => json(200, {'functions': []}));
        server.on('GET /api/v1/admin/grants/giveable', (_) => json(200, {'functions': ['HABILITATIONS']}));
        server.on('GET /api/v1/admin/grants/giveable', (_) => json(200, {'functions': ['ASSISTANCE']}));
        for (final reason in ['en panne', 'rien à donner', 'une réponse impossible']) {
          await s.readGiveable();
          expect(s.canGiveAccesses, isFalse, reason: reason);
          expect(sectionsFor(s), isNot(contains(AdminSection.grants)), reason: reason);
        }
        await s.readGiveable();
        expect(sectionsFor(s), contains(AdminSection.grants));
        final (alone, agent, _) = await ready(['ASSISTANCE']);
        await agent.readGiveable();
        expect(alone.requests.where((r) => r.url.path.endsWith('/giveable')), isEmpty, reason: 'sans « Équipe », rien n’est demandé');
      });
    });

    testWidgets('attribution partielle : ce qui a été donné est dit et la liste est rechargée', (tester) async {
      large(tester);
      final (server, s, own) = (await tester.runAsync(() => ready(['HABILITATIONS'])))!;
      final agent = id();
      server.on('GET /api/v1/admin/grants', (_) => json(200, [grantJson(own, 'HABILITATIONS')]));
      server.on('POST /api/v1/admin/grants', (_) => json(201, grantJson(agent, 'ADMISSION')));
      server.on('POST /api/v1/admin/grants', (_) => problem(503, 'SERVICE_UNAVAILABLE'));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: GrantsPage(session: s))));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Identifiant du compte de l’agent'), agent);
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Admissions des chauffeurs'));
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Finances'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Donner ces accès'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(AlertDialog), matching: find.text(agent)), findsOneWidget, reason: 'la confirmation montre l’identifiant en entier');
      await tester.tap(find.widgetWithText(FilledButton, 'Donner ces accès').last);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pumpAndSettle();
      expect(find.textContaining('1 accès sur 2 donnés : Admissions des chauffeurs. Pas encore donné : Finances'), findsOneWidget);
      expect(server.requests.where((r) => r.method == 'GET' && r.url.path == '/api/v1/admin/grants').length, 2,
          reason: 'la liste est rechargée après un envoi partiel');
    });

    testWidgets('retrait : motif demandé puis envoyé', (tester) async {
      large(tester);
      final (server, s, own) = (await tester.runAsync(() => ready(['HABILITATIONS'])))!;
      final other = id(), grantId = id();
      server.on('GET /api/v1/admin/grants', (_) => json(200, [grantJson(own, 'HABILITATIONS'), grantJson(other, 'FINANCE', grantId: grantId)]));
      server.on('POST /api/v1/admin/grants/$grantId/revocations',
          (_) => json(200, grantJson(other, 'FINANCE', grantId: grantId, revoked: true)));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: GrantsPage(session: s))));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retirer'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Retirer'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      final revoke = server.requests.lastWhere((r) => r.url.path.endsWith('/revocations'));
      expect(jsonDecode(revoke.body), {'reasonCode': 'FIN_DE_MISSION'});
      expect(find.text('Accès « Finances » retiré.'), findsOneWidget);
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
