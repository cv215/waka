import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/assistance_pages.dart';
import 'package:waka_admin/src/email_budget_page.dart' show doualaMoment;
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/refund_queue.dart';
import 'package:waka_admin/src/settings_page.dart';
import 'package:waka_admin/src/shell.dart' show sectionsFor;
import 'package:waka_admin/src/tasks.dart';

import 'assistance_test.dart' show incidentJson;
import 'governance_test.dart' as g;
import 'refunds_test.dart' show refund;
import 'statistics_test.dart' show nb;

const _path = '/api/v1/admin/settings/payment-dispute-window';

/// The server's answer, as the contract of 6 December 2026 writes it.
Map<String, Object?> window({int hours = 4, String? at, String? by}) =>
    {'hours': hours, 'minHours': 1, 'maxHours': 4, 'updatedAt': at, 'updatedBy': by};

Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

Future<void> phone(WidgetTester tester, Widget page) async {
  tester.view.physicalSize = const Size(360, 2000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: page)));
  await settle(tester);
}

Iterable<http.Request> _puts(g.Server server) => server.requests.where((r) => r.method == 'PUT' && r.url.path == _path);

/// An ISO instant [d] away from [from] (negative: earlier).
String iso(DateTime from, Duration d) => from.add(d).toUtc().toIso8601String();

void main() {
  test('lecture stricte du délai : 1 à 4 heures entières, un poste et jamais une adresse pour dire qui', () {
    final first = DisputeWindow.parse(window());
    expect((first.hours, first.updatedAt, first.updatedBy), (4, null, null));
    expect(first.choices, [1, 2, 3, 4]);
    final changed = DisputeWindow.parse(window(hours: 2, at: '2026-12-06T09:00:00Z', by: 'Super administrateur'));
    expect((changed.hours, changed.updatedAt, changed.updatedBy), (2, DateTime.utc(2026, 12, 6, 9), 'Super administrateur'));
    for (final (reason, bad) in <(String, Map<String, Object?>)>[
      ('un champ inconnu', {...window(), 'email': 'christian.ndzana@gmail.com'}),
      ('un champ manquant', {...window()}..remove('updatedBy')),
      ('au-delà de 4 heures', window(hours: 5)),
      ('zéro heure', window(hours: 0)),
      ('une heure non entière', {...window(), 'hours': 2.5}),
      ('un minimum sous 1', {...window(), 'minHours': 0}),
      ('un maximum au-delà de 4', {...window(), 'maxHours': 6}),
      ('une date sans auteur', window(at: '2026-12-06T09:00:00Z')),
      ('un auteur sans date', window(by: 'Super administrateur')),
      ('une adresse pour dire qui', window(at: '2026-12-06T09:00:00Z', by: 'christian.ndzana@gmail.com')),
      ('un auteur vide', window(at: '2026-12-06T09:00:00Z', by: '')),
      ('une date sans fuseau', window(at: '2026-12-06T09:00:00', by: 'Super administrateur')),
    ]) {
      expect(() => DisputeWindow.parse(bad), throwsA(isA<ResponseShapeError>()), reason: reason);
    }
  });

  testWidgets('client : PUT avec sa clé et le corps exact ; rien ne part hors de 1 à 4 ; une autre valeur n’est pas « incertaine »',
      (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    final key = randomKey();
    server.on('GET $_path', (_) => g.json(200, window()));
    server.on('PUT $_path', (_) => g.json(200, window(hours: 2, at: g.now(), by: 'Super administrateur')));
    server.on('PUT $_path', (_) => g.json(200, window(hours: 3, at: g.now(), by: 'Super administrateur')));
    server.on('PUT $_path', (_) => g.json(200, {...window(hours: 2), 'extra': true}));
    await tester.runAsync(() async {
      expect((await s.api.disputeWindow(s.client!, s.clientRef, s.admin!)).hours, 4);
      expect((await s.api.setDisputeWindow(s.client!, s.clientRef, s.admin!, key, 2)).hours, 2);
      final sent = _puts(server).single;
      expect(jsonDecode(sent.body), {'hours': 2});
      expect(sent.headers['Idempotency-Key'], key);
      expect(sent.headers['X-Waka-Admin-Session'], g.adminToken);
      await expectLater(s.api.setDisputeWindow(s.client!, s.clientRef, s.admin!, key, 2),
          throwsA(isA<ApiProblem>().having((p) => (p.code, p.uncertain), 'code', (AdminApi.windowChanged, false))));
      await expectLater(s.api.setDisputeWindow(s.client!, s.clientRef, s.admin!, key, 2),
          throwsA(isA<ApiProblem>().having((p) => p.uncertain, 'uncertain', isTrue)), reason: 'une réponse illisible');
      for (final hours in [0, 5, -1, 48]) {
        await expectLater(s.api.setDisputeWindow(s.client!, s.clientRef, s.admin!, key, hours),
            throwsA(isA<ApiProblem>().having((p) => p.code, 'code', 'WINDOW_OUT_OF_RANGE')));
      }
      await expectLater(s.api.setDisputeWindow(s.client!, s.clientRef, s.admin!, 'pas-une-cle', 2),
          throwsA(isA<ApiProblem>().having((p) => p.status, 'status', 400)));
      expect(_puts(server), hasLength(3), reason: 'hors de 1 à 4 ou sans clé valable, rien ne part');
    });
  });

  testWidgets('page : la valeur, qui l’a changée, une confirmation qui dit que les courses finies gardent leur délai, la même clé '
      'après une réponse perdue', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    server.on('GET $_path', (_) => g.json(200, window()));
    server.on('PUT $_path', (_) => throw http.ClientException('connexion coupée'));
    server.on('PUT $_path', (_) => g.json(200, window(hours: 2, at: '2026-12-06T09:30:00Z', by: 'Super administrateur')));
    await phone(tester, SettingsPage(session: s));

    expect(find.text('Délai pour contester le paiement d’une course'), findsOneWidget);
    expect(find.text('Actuellement : 4${nb}h'), findsOneWidget);
    expect(find.text('Valeur de départ, jamais changée.'), findsOneWidget);
    FilledButton save() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Enregistrer'));
    expect(save().onPressed, isNull, reason: 'rien à enregistrer tant que la valeur ne change pas');

    await tester.tap(find.text('2${nb}h'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('Changer le délai ?'), findsOneWidget);
    expect(find.text('Le client pourra contester le paiement d’une course pendant 2${nb}h après sa fin, au lieu de 4${nb}h. '
        'Cela vaut pour les courses qui se terminent à partir de maintenant.'), findsOneWidget);
    expect(find.text('Les courses déjà terminées gardent leur propre délai.'), findsOneWidget);
    expect(find.textContaining('puis versés le lendemain à 4${nb}h (heure de Douala).'), findsOneWidget,
        reason: 'relecture 7 : versement du lendemain à 4 h, plus à minuit');
    expect(find.textContaining('versé le lendemain à 4${nb}h (heure de Douala).'), findsOneWidget, reason: 'le texte du réglage aussi');
    expect(find.textContaining('minuit'), findsNothing);
    await tester.tap(find.text('Retour'));
    await tester.pumpAndSettle();
    expect(_puts(server), isEmpty, reason: 'rien ne part sans confirmation');

    await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Changer le délai'));
    await settle(tester);
    expect(find.text('Pas de réponse fiable du serveur. Touche « Réessayer » : le changement ne sera pas appliqué deux fois.'),
        findsOneWidget);
    await tester.tap(find.text('Réessayer : 2${nb}h'));
    await settle(tester);
    final keys = _puts(server).map((r) => r.headers['Idempotency-Key']).toList();
    expect(keys, hasLength(2));
    expect(keys.toSet(), hasLength(1), reason: 'jamais deux changements pour un');
    expect(find.text('Délai enregistré : 2${nb}h pour les courses qui se terminent à partir de maintenant.'), findsOneWidget);
    expect(find.text('Actuellement : 2${nb}h'), findsOneWidget);
    expect(find.text('Changé le dimanche 6 décembre à 10:30, heure de Douala, par Super administrateur.'), findsOneWidget);
    expect(find.textContaining('Réessayer :'), findsNothing);
    expect(tester.takeException(), isNull, reason: 'rien ne déborde sur un Android de 360 px');
  });

  testWidgets('refus : chaque code a son message en français ; une autre valeur relit la page ; une clé refusée n’est pas renvoyée',
      (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    server.on('GET $_path', (_) => g.json(200, window()));
    server.on('GET $_path', (_) => g.json(200, window(hours: 1, at: '2026-12-06T09:00:00Z', by: 'Suppléant')));
    await phone(tester, SettingsPage(session: s));
    Future<void> send() async {
      await tester.tap(find.text('3${nb}h'));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Changer le délai'));
      await settle(tester);
    }
    for (final (answer, expected) in [
      (g.problem(422, 'WINDOW_OUT_OF_RANGE'), 'Choisis un délai en heures entières, de 1 à 4 heures.'),
      (g.problem(403, 'ACTION_NOT_ALLOWED'), 'Seul le super administrateur peut voir et changer ce délai.'),
      (g.problem(409, 'IDEMPOTENCY_KEY_REUSED'),
          'Ce changement ne correspond plus à la tentative précédente. Vérifie le délai choisi, puis confirme à nouveau.'),
    ]) {
      server.routes['PUT $_path'] = [(_) => answer];
      await send();
      expect(find.text(expected), findsOneWidget, reason: '${answer.statusCode}');
    }
    server.routes['PUT $_path'] = [(_) => g.json(200, window(hours: 1, at: '2026-12-06T09:00:00Z', by: 'Suppléant'))];
    await send();
    expect(find.text('Le délai a changé entre-temps : vérifie la valeur affichée avant de recommencer.'), findsOneWidget);
    expect(find.text('Actuellement : 1${nb}h'), findsOneWidget, reason: 'la valeur du moment est relue');
    expect(find.textContaining('Réessayer :'), findsNothing);
    final keys = [for (final r in _puts(server)) r.headers['Idempotency-Key']];
    expect(keys, hasLength(4));
    expect(keys.toSet(), hasLength(4), reason: 'après un refus net, une nouvelle tentative a sa propre clé');
  });

  testWidgets('« Réglages » : le super administrateur seul ; une lecture refusée le dit', (tester) async {
    Future<AgentSession> of(List<String> functions) async => (await tester.runAsync(() => g.ready(functions)))!.$2;
    expect(sectionsFor(await of(['HABILITATIONS', 'TEAM', 'AUDIT'])), contains(AdminSection.settings));
    for (final functions in [
      ['ADMISSION', 'ASSISTANCE', 'PRIVACY', 'AUDIT', 'TEAM', 'STATISTICS', 'MEDIA', 'EMAIL_BUDGET'],
      ['FINANCE', 'TEAM'],
      ['ASSISTANCE'],
    ]) {
      expect(sectionsFor(await of(functions)), isNot(contains(AdminSection.settings)), reason: functions.join(', '));
    }
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    server.on('GET $_path', (_) => g.problem(403, 'ACTION_NOT_ALLOWED'));
    await phone(tester, SettingsPage(session: s));
    expect(find.text('Seul le super administrateur peut voir et changer ce délai.'), findsOneWidget);
    expect(find.byKey(const ValueKey('payment-dispute-window')), findsNothing);
  });

  group('décision sous 24 h (fondateur, 6 décembre 2026)', () {
    test('lecture stricte de decisionDueAt : une contestation de paiement a sa limite, les autres incidents jamais', () {
      final created = DateTime.utc(2026, 12, 6, 8);
      Map<String, Object?> at(String category, Object? due) =>
          {...incidentJson(g.id(), category, kind: 'ride'), 'createdAt': iso(created, Duration.zero), 'decisionDueAt': due};
      expect(AdminIncident.parse(at('payment', iso(created, const Duration(hours: 24)))).decisionDueAt, DateTime.utc(2026, 12, 7, 8));
      expect(AdminIncident.parse(at('lost_item', null)).decisionDueAt, isNull);
      expect(AdminIncident.parse(incidentJson(g.id(), 'payment', kind: 'ride')).decisionDueAt, isNull,
          reason: 'un serveur plus ancien, sans le champ, est encore lu');
      for (final (reason, bad) in <(String, Map<String, Object?>)>[
        ('une limite sur un autre incident', at('lost_item', iso(created, const Duration(hours: 24)))),
        ('une contestation de paiement sans limite', at('payment', null)),
        ('une limite avant le signalement', at('payment', iso(created, const Duration(hours: -1)))),
        ('une date sans fuseau', at('payment', '2026-12-07T08:00:00')),
        ('un nombre', at('payment', 86400)),
      ]) {
        expect(() => AdminIncident.parse(bad), throwsA(isA<ResponseShapeError>()), reason: reason);
      }
      expect(RefundItem.parse({...refund(), 'decisionDueAt': '2026-12-07T08:00:00Z'}).decisionDueAt, DateTime.utc(2026, 12, 7, 8));
      expect(RefundItem.parse({...refund(), 'decisionDueAt': null}).decisionDueAt, isNull);
      expect(RefundItem.parse(refund()).decisionDueAt, isNull);
      expect(() => RefundItem.parse({...refund(), 'decisionDueAt': 'demain'}), throwsA(isA<ResponseShapeError>()));
    });

    testWidgets('la file des incidents : « À décider avant le … » à l’heure de Douala, en rouge une fois dépassé', (tester) async {
      tester.view.physicalSize = const Size(360, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
      final now = DateTime.now().toUtc();
      final soon = now.add(const Duration(hours: 10)), past = now.subtract(const Duration(hours: 2));
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [
        {...incidentJson(g.id(), 'payment', kind: 'ride'), 'createdAt': iso(soon, const Duration(hours: -24)),
          'decisionDueAt': soon.toIso8601String()},
        {...incidentJson(g.id(), 'payment', kind: 'ride', state: 'contested'), 'createdAt': iso(past, const Duration(hours: -24)),
          'decisionDueAt': past.toIso8601String()},
        {...incidentJson(g.id(), 'payment', kind: 'voyage', state: 'decided'), 'createdAt': iso(past, const Duration(hours: -30)),
          'decisionDueAt': iso(past, const Duration(hours: -6))},
        {...incidentJson(g.id(), 'lost_item', kind: 'ride'), 'decisionDueAt': null},
      ]));
      server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
      await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: AssistancePage(session: s))));
      await settle(tester);
      final waiting = find.text('À décider avant le ${doualaMoment(soon)}, heure de Douala');
      final late = find.text('À décider avant le ${doualaMoment(past)}, heure de Douala · délai dépassé');
      expect(waiting, findsOneWidget);
      expect(late, findsOneWidget, reason: 'en mots, pas seulement en couleur');
      expect(tester.widget<Text>(late).style?.color, AdminColors.red);
      expect(tester.widget<Text>(waiting).style?.color, isNot(AdminColors.red));
      expect(find.byType(DecisionDue), findsNWidgets(2), reason: 'ni sur un incident décidé, ni sur un autre type');
      expect(tester.takeException(), isNull, reason: 'rien ne déborde sur un Android de 360 px');
    });

    testWidgets('la file des remboursements : la limite de la contestation sur une demande à étudier', (tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final (server, s, _) = (await tester.runAsync(() => g.ready(['FINANCE'])))!;
      final past = DateTime.now().toUtc().subtract(const Duration(hours: 1));
      server.on('GET /api/v1/admin/refunds', (_) => g.json(200, [{...refund(), 'decisionDueAt': past.toIso8601String()}]));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: RefundQueue(session: s)))));
      await settle(tester);
      final late = find.text('À décider avant le ${doualaMoment(past)}, heure de Douala · délai dépassé');
      expect(late, findsOneWidget);
      expect(tester.widget<Text>(late).style?.color, AdminColors.red);
    });

    testWidgets('« À traiter » : une seule ligne quand des contestations de paiement attendent depuis plus de 12 h', (tester) async {
      final t0 = DateTime.utc(2026, 12, 6, 12);
      Map<String, Object?> dispute(Duration age, {String state = 'open', String category = 'payment'}) => {
        ...incidentJson(g.id(), category, kind: 'ride', state: state),
        'createdAt': iso(t0, -age),
        'decisionDueAt': category == 'payment' ? iso(t0, const Duration(hours: 24) - age) : null,
      };
      final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
      server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [
        dispute(const Duration(hours: 13)), dispute(const Duration(hours: 25), state: 'contested'), dispute(const Duration(hours: 2)),
        dispute(const Duration(hours: 40), state: 'decided'), dispute(const Duration(hours: 30), category: 'lost_item'),
      ]));
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [dispute(const Duration(hours: 13)), dispute(const Duration(hours: 2))]));
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [dispute(const Duration(hours: 11, minutes: 59))]));
      final board = TaskBoard(s, now: () => t0);
      AdminTask? line() => board.tasks!.where((t) => t.key == 'payment-disputes-12h').firstOrNull;

      await tester.runAsync(board.load);
      expect((line()!.title, line()!.pill, line()!.urgency, line()!.section, line()!.detail), (
        '2 contestations de paiement attendent depuis plus de 12${nb}h', 'En retard', Urgency.urgent, AdminSection.assistance,
        '1 sur 2 a dépassé le délai de 24${nb}h'));
      final late = board.tasks!.singleWhere((t) => t.pill == 'En retard' && t.key != 'payment-disputes-12h');
      expect(late.urgency, Urgency.urgent, reason: 'la contestation en retard est rouge dans la liste aussi');
      expect(board.tasks!.where((t) => t.key == 'payment-disputes-12h'), hasLength(1), reason: 'une seule ligne, quel que soit N');

      await tester.runAsync(board.load);
      expect((line()!.title, line()!.pill, line()!.urgency, line()!.detail), (
        '1 contestation de paiement attend depuis plus de 12${nb}h', 'Plus de 12${nb}h', Urgency.soon,
        'À traiter avant le ${doualaMoment(DateTime.utc(2026, 12, 6, 23))}, heure de Douala'));

      await tester.runAsync(board.load);
      expect(line(), isNull, reason: 'avant 12 h, rien de plus que l’incident lui-même');
      expect(board.problems, isEmpty);
      board.dispose();
    });

    testWidgets('relecture 7, L3 : une contestation décidée dont le remboursement attend la finance compte aussi, une seule fois',
        (tester) async {
      final t0 = DateTime.utc(2026, 12, 6, 12);
      final refunded = g.id(), credited = g.id();
      Map<String, Object?> decided(String id, Duration age, {bool financeWrote = false}) => {
        ...incidentJson(id, 'payment', kind: 'ride', state: 'decided'),
        'createdAt': iso(t0, -age), 'decisionDueAt': iso(t0, const Duration(hours: 24) - age),
        'messages': [
          {'kind': 'report', 'authorRole': 'client', 'decision': null, 'reasonCode': null, 'text': 'Le prix a doublé.',
            'at': iso(t0, -age)},
          {'kind': 'decision', 'authorRole': 'assistance', 'decision': 'refund_review', 'reasonCode': 'DETOUR_AVERE', 'text': null,
            'at': iso(t0, -age + const Duration(hours: 2))},
          if (financeWrote) {'kind': 'refund', 'authorRole': 'finance', 'decision': null, 'reasonCode': null,
            'text': 'Remboursement crédité.', 'at': iso(t0, -age + const Duration(hours: 3))},
        ],
      };
      Map<String, Object?> waiting(String incident, Duration age) =>
          {...refund(), 'incidentId': incident, 'decisionDueAt': iso(t0, const Duration(hours: 24) - age)};
      AdminTask? line(TaskBoard board) => board.tasks!.where((t) => t.key == 'payment-disputes-12h').firstOrNull;

      // The service client: the decided dispute counts while its refund may still wait, not once the finance wrote.
      final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
      server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [decided(refunded, const Duration(hours: 14)),
        decided(credited, const Duration(hours: 30), financeWrote: true)]));
      final assist = TaskBoard(s, now: () => t0);
      await tester.runAsync(assist.load);
      expect((line(assist)!.title, line(assist)!.section, line(assist)!.urgency, line(assist)!.detail), (
        '1 contestation de paiement attend depuis plus de 12${nb}h', AdminSection.assistance, Urgency.soon,
        'À traiter avant le ${doualaMoment(DateTime.utc(2026, 12, 6, 22))}, heure de Douala · 1 remboursement attend la finance'));
      expect(assist.tasks!.where((t) => t.key.startsWith('incident:')), isEmpty, reason: 'une décidée n’a pas sa propre ligne');
      assist.dispose();

      // The finance alone: a pending request past 12 hours, then late past 24 hours.
      final (fServer, fs, _) = (await tester.runAsync(() => g.ready(['FINANCE'])))!;
      fServer.on('GET /api/v1/admin/finance/cases', (_) => g.json(200, []));
      fServer.on('GET /api/v1/admin/refunds', (_) => g.json(200, [waiting(g.id(), const Duration(hours: 26)),
        waiting(g.id(), const Duration(hours: 3)), {...refund(), 'decisionDueAt': null}]));
      final finance = TaskBoard(fs, now: () => t0);
      await tester.runAsync(finance.load);
      expect((line(finance)!.title, line(finance)!.section, line(finance)!.pill, line(finance)!.urgency, line(finance)!.detail), (
        '1 contestation de paiement attend depuis plus de 12${nb}h', AdminSection.finance, 'En retard', Urgency.urgent,
        'Délai de 24${nb}h dépassé · 1 remboursement attend la finance'));
      finance.dispose();

      // Both functions (the founder): the same dispute seen in both lists counts once.
      final (bServer, bs, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE', 'FINANCE'])))!;
      bServer.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
      bServer.on('GET /api/v1/admin/finance/cases', (_) => g.json(200, []));
      bServer.on('GET /api/v1/admin/incidents', (_) => g.json(200, [decided(refunded, const Duration(hours: 14)),
        {...incidentJson(g.id(), 'payment', kind: 'ride'), 'createdAt': iso(t0, const Duration(hours: -13)),
          'decisionDueAt': iso(t0, const Duration(hours: 11))}]));
      bServer.on('GET /api/v1/admin/refunds', (_) => g.json(200, [waiting(refunded, const Duration(hours: 14))]));
      final both = TaskBoard(bs, now: () => t0);
      await tester.runAsync(both.load);
      expect((line(both)!.title, line(both)!.section), ('2 contestations de paiement attendent depuis plus de 12${nb}h',
          AdminSection.assistance), reason: 'deux contestations, pas trois');
      expect(both.problems, isEmpty);
      both.dispose();
    });
  });
}
