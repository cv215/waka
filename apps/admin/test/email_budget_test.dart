import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/email_budget_page.dart';
import 'package:waka_admin/src/governance_pages.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/shell.dart' show sectionsFor;
import 'package:waka_admin/src/tasks.dart';
import 'package:waka_admin/src/team_page.dart';

import 'governance_test.dart' as g;
import 'statistics_test.dart' show nb;

/// A no-break space, kept between a figure and its « $ ».
final nbsp = String.fromCharCode(0xa0);

const _path = '/api/v1/admin/email-budget';

Map<String, Object?> raise(int perDay, String duration, {String by = 'Fondateur', String until = '2026-12-13T08:00:00Z',
    String at = '2026-12-06T08:00:00Z'}) =>
    {'perHour': perDay ~/ 5, 'perDay': perDay, 'duration': duration, 'until': until, 'by': by, 'at': at};

/// The server's answer, as the contract of 6 December 2026 writes it.
Map<String, Object?> budget({int usedHour = 12, int usedDay = 340, String? alert, Map<String, Object?>? raised}) => {
  'defaultPerHour': 200, 'defaultPerDay': 1000,
  'perHour': raised == null ? 200 : raised['perHour'], 'perDay': raised == null ? 1000 : raised['perDay'], 'maxPerDay': 10000,
  'usedHour': usedHour, 'usedDay': usedDay, 'alert': alert, 'raise': raised,
};

Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

Future<void> phone(WidgetTester tester, Widget page, {double height = 2400}) async {
  tester.view.physicalSize = Size(360, height);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: page)));
  await settle(tester);
}

/// Founder, 12 December 2026: the accesses in addition to the post are on the person's card, opened from the team list.
Future<void> openCard(WidgetTester tester, String account) async {
  await tester.tap(find.byKey(ValueKey('member-$account')));
  await tester.pumpAndSettle();
}

Future<void> tapBudget(WidgetTester tester, String account) async {
  await openCard(tester, account);
  await tester.tap(find.byKey(const ValueKey('extra-EMAIL_BUDGET')));
  await tester.pumpAndSettle();
}

Iterable<http.Request> _raises(g.Server server) => server.requests.where((r) => r.method == 'POST' && r.url.path == '$_path/raises');

Map<String, Object?> member(String post, String? level, {String? accountId, String? email, bool you = false, bool manageable = false,
    String? budgetGrant}) => {
  'accountId': accountId ?? g.id(), 'email': email, 'post': post, 'level': level, 'since': post == 'SUPER_ADMIN' ? null : g.now(),
  'secondFactorActive': true, 'lastAdminSessionAt': g.now(), 'you': you, 'manageable': manageable, 'emailBudgetGrantId': budgetGrant,
};

/// A problem+json refusal with its Retry-After, when given.
http.Response limited({String? retryAfter}) => http.Response(jsonEncode({'status': 429, 'code': 'RATE_LIMITED'}), 429,
    headers: {'content-type': 'application/problem+json', 'retry-after': ?retryAfter});

const _ratePrefix = 'Hausse refusée pour l’instant : 5 hausses par jour au plus par membre, et le fondateur doit pouvoir être prévenu. ';

void main() {
  test('lecture stricte : les limites se tiennent, le jour divisé par 5, jamais une adresse pour dire qui', () {
    final normal = EmailBudgetView.parse(budget());
    expect((normal.perHour, normal.perDay, normal.raise), (200, 1000, null));
    final raised = EmailBudgetView.parse(budget(alert: 'near', raised: raise(5000, '7d', by: 'Publicité (responsable)')));
    expect((raised.perHour, raised.raise!.by, raised.raise!.until), (1000, 'Publicité (responsable)', DateTime.utc(2026, 12, 13, 8)));
    Map<String, Object?> changed(void Function(Map<String, Object?> m) change, {Map<String, Object?>? raised}) {
      final m = budget(raised: raised);
      change(m);
      return m;
    }
    for (final (reason, bad) in <(String, Map<String, Object?>)>[
      ('un champ inconnu', changed((m) => m['email'] = 'christian.ndzana@gmail.com')),
      ('une alerte inconnue', changed((m) => m['alert'] = 'soon')),
      ('des limites relevées sans hausse', changed((m) => m['perDay'] = 2000)),
      ('une heure qui n’est pas le cinquième du jour', changed((m) => m['perHour'] = 1200, raised: {...raise(5000, '7d'), 'perHour': 1200})),
      ('une hausse au-delà de 10 000', changed((m) { m['perDay'] = 12000; m['perHour'] = 2400; }, raised: raise(12000, '7d'))),
      ('une hausse qui ne monte pas', changed((m) { m['perDay'] = 1000; m['perHour'] = 200; }, raised: raise(1000, '24h'))),
      ('une durée inconnue', changed((_) {}, raised: raise(5000, '2d'))),
      ('une fin avant le début', changed((_) {}, raised: raise(5000, '7d', until: '2026-12-05T08:00:00Z'))),
      ('une adresse e-mail pour dire qui', changed((_) {}, raised: raise(5000, '7d', by: 'christian.ndzana@gmail.com'))),
      ('un plafond au-delà de 10 000', changed((m) => m['maxPerDay'] = 20000)),
      ('un compte négatif', changed((m) => m['usedDay'] = -1)),
      ('un compte non entier', changed((m) => m['usedHour'] = 1.5)),
      ('un reste sur 24 h au-delà du plafond', changed((m) => m['ordinaryLeft24h'] = 10001)),
      ('un reste sur 24 h négatif', changed((m) => m['ordinaryLeft24h'] = -1)),
      ('un plafond atteint sans alerte', changed((m) => m['ordinaryLeft24h'] = 0)),
    ]) {
      expect(() => EmailBudgetView.parse(bad), throwsA(isA<ResponseShapeError>()), reason: reason);
    }
    // Review 8 (L-3): the field is read when sent, and an older server without it is still read.
    expect(EmailBudgetView.parse({...budget(), 'ordinaryLeft24h': 9660}).ordinaryLeft24h, 9660);
    expect(EmailBudgetView.parse(budget()).ordinaryLeft24h, isNull);
    expect(EmailBudgetView.parse({...budget(alert: 'reached'), 'ordinaryLeft24h': 0}).ceilingReached, isTrue);
    expect(AdminSession.parse({'adminSessionToken': g.adminToken, 'adminSessionId': g.id(), 'functions': ['HABILITATIONS', 'EMAIL_BUDGET'],
      'idleExpiresAt': g.now(), 'absoluteExpiresAt': g.now(), 'serverTime': g.now()}).functions, contains('EMAIL_BUDGET'),
        reason: 'sans cela la connexion du fondateur serait refusée');
    expect(dollars(emailCostCents(5000, 30)), '52,50$nbsp\$');
    expect(dollars(emailCostCents(10000, 30)), '105$nbsp\$');
    expect(dollars(emailCostCents(5000, 7)), '12,25$nbsp\$');
    expect(doualaMoment(DateTime.utc(2026, 12, 13, 8)), 'dimanche 13 décembre à 09:00', reason: 'Douala : UTC+1');
  });

  testWidgets('client : la clé d’idempotence et le corps exact, rien ne part hors de 1 001 à 10 000', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['EMAIL_BUDGET'])))!;
    final key = randomKey();
    server.on('POST $_path/raises', (_) => g.json(201, budget(raised: raise(5000, '7d'))));
    server.on('POST $_path/raises', (_) => g.json(201, budget(raised: raise(3000, '7d'))));
    server.on('DELETE $_path/raises/current', (_) => http.Response('', 204, headers: {'cache-control': 'no-store'}));
    await tester.runAsync(() async {
      final view = await s.api.raiseEmailBudget(s.client!, s.clientRef, s.admin!, key, 5000, '7d');
      expect(view.perHour, 1000);
      final sent = _raises(server).single;
      expect(jsonDecode(sent.body), {'perDay': 5000, 'duration': '7d'});
      expect(sent.headers['Idempotency-Key'], key);
      expect(sent.headers['X-Waka-Admin-Session'], g.adminToken);
      await expectLater(s.api.raiseEmailBudget(s.client!, s.clientRef, s.admin!, key, 5000, '7d'),
          throwsA(isA<ApiProblem>().having((p) => (p.code, p.uncertain), 'code', (AdminApi.budgetChanged, false))),
          reason: 'une réponse lisible qui dit une autre hausse : le budget a changé, la clé ne sert plus');
      for (final perDay in [1000, 10001, 0, -5]) {
        await expectLater(s.api.raiseEmailBudget(s.client!, s.clientRef, s.admin!, key, perDay, '24h'),
            throwsA(isA<ApiProblem>().having((p) => p.code, 'code', 'BUDGET_OUT_OF_RANGE')));
      }
      await expectLater(s.api.raiseEmailBudget(s.client!, s.clientRef, s.admin!, key, 5000, '2d'),
          throwsA(isA<ApiProblem>().having((p) => p.status, 'status', 400)));
      expect(_raises(server), hasLength(2), reason: 'un nombre hors bornes ou une durée inconnue ne partent jamais');
      await s.api.endEmailBudgetRaise(s.client!, s.clientRef, s.admin!);
      expect(server.requests.last.method, 'DELETE');
      expect(server.requests.last.url.path, '$_path/raises/current');
    });
  });

  testWidgets('relecture 8, L-3 : plafond de 24 h atteint, la bannière dit qu’une hausse n’y change rien', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['EMAIL_BUDGET'])))!;
    server.on('GET $_path', (_) => g.json(200, {...budget(usedHour: 0, usedDay: 900, alert: 'reached'), 'ordinaryLeft24h': 0}));
    await phone(tester, EmailBudgetPage(session: s));
    expect(find.text(emailBudgetCeiling), findsOneWidget);
    expect(find.textContaining('Monte le budget'), findsNothing, reason: 'aucune hausse ne servirait');
  });

  testWidgets('page : barres, alerte, hausse en cours à l’heure de Douala, puis une hausse confirmée et la même clé après une '
      'réponse perdue', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['EMAIL_BUDGET'])))!;
    server.on('GET $_path', (_) => g.json(200, budget(usedHour: 380, usedDay: 1700, alert: 'near',
        raised: raise(2000, '24h', by: 'Suppléant', until: '2026-12-07T08:00:00Z', at: '2026-12-06T08:00:00Z'))));
    server.on('POST $_path/raises', (_) => throw http.ClientException('connexion coupée'));
    server.on('POST $_path/raises', (_) => g.json(201, budget(usedHour: 380, usedDay: 1700,
        raised: raise(5000, '7d', by: 'Fondateur', until: '2026-12-13T09:30:00Z', at: '2026-12-06T09:30:00Z'))));
    await phone(tester, EmailBudgetPage(session: s));

    expect(find.text('Le budget d’e-mails approche de sa limite (80$nb%).'), findsOneWidget,
        reason: 'l’alerte se lit en mots, pas seulement en couleur');
    expect(find.textContaining('seront refusés'), findsNothing, reason: 'relecture 5, M3 : au présent');
    expect(find.text('Heure : 380 sur 400 · 24 h : 1${nb}700 sur 2${nb}000'), findsOneWidget);
    expect(find.text('Dernière heure'), findsOneWidget);
    expect(find.text('95$nb%'), findsOneWidget);
    expect(find.text('1${nb}700 envoyés sur 2${nb}000 permis'), findsOneWidget);
    expect(find.text('2${nb}000 par jour · 400 par heure'), findsOneWidget);
    expect(find.text('Jusqu’au lundi 7 décembre à 09:00, heure de Douala.'), findsOneWidget);
    expect(find.text('Décidée par : Suppléant, le dimanche 6 décembre à 09:00, pour 24 heures.'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'E-mails par jour'), '5000');
    await tester.pump();
    expect(find.text('Soit 1${nb}000 par heure au plus. Coût au pire : environ 52,50$nbsp\$ par mois à ce rythme '
        '(environ 0,35$nbsp\$ les 1${nb}000 e-mails).'), findsOneWidget);
    await tester.tap(find.text('7 jours'));
    await tester.pump();
    expect(find.text('Sur 7 jours : environ 12,25$nbsp\$ au plus.'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Monter le budget'));
    await tester.pumpAndSettle();
    expect(find.text('Monter le budget d’e-mails ?'), findsOneWidget);
    expect(find.text('5${nb}000 e-mails par jour, soit 1${nb}000 par heure au plus.'), findsOneWidget);
    expect(find.text('Remplace la hausse en cours (2${nb}000 par jour jusqu’au lundi 7 décembre à 09:00).'), findsOneWidget);
    expect(find.text('Coût au pire : environ 12,25$nbsp\$ sur 7 jours (52,50$nbsp\$ par mois à ce rythme).'), findsOneWidget);
    await tester.tap(find.text('Retour'));
    await tester.pumpAndSettle();
    expect(_raises(server), isEmpty, reason: 'rien ne part sans confirmation');

    await tester.tap(find.widgetWithText(FilledButton, 'Monter le budget'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Monter le budget').last);
    await settle(tester);
    expect(find.text('Pas de réponse fiable du serveur. Touche « Réessayer la hausse » : elle ne sera pas appliquée deux fois.'),
        findsOneWidget);
    await tester.tap(find.text('Réessayer la hausse : 5${nb}000 par jour, 7 jours'));
    await settle(tester);
    final sent = _raises(server).toList();
    expect(sent, hasLength(2));
    expect(uuidPattern.hasMatch(sent.first.headers['Idempotency-Key']!), isTrue);
    expect(sent.last.headers['Idempotency-Key'], sent.first.headers['Idempotency-Key'], reason: 'jamais deux hausses pour une');
    expect(jsonDecode(sent.last.body), {'perDay': 5000, 'duration': '7d'});
    expect(find.text('Budget monté à 5${nb}000 e-mails par jour (1${nb}000 par heure) jusqu’au dimanche 13 décembre à 10:30, '
        'heure de Douala.'), findsOneWidget);
    expect(find.byKey(const ValueKey('email-budget-alert')), findsNothing, reason: 'plus d’alerte dans la réponse');
    expect(find.textContaining('Réessayer la hausse'), findsNothing);
    expect(tester.takeException(), isNull, reason: 'rien ne déborde sur un Android de 360 px');
  });

  testWidgets('relecture 5, L3 : la réponse rejouée dit une autre hausse ; la clé tombe, le budget est relu, aucune boucle',
      (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['EMAIL_BUDGET'])))!;
    server.on('GET $_path', (_) => g.json(200, budget(raised: raise(2000, '24h', by: 'Suppléant'))));
    // Meanwhile the founder ended the raise and made another: the replay gives today's state.
    final today = budget(raised: raise(4000, '30d', by: 'Fondateur', until: '2027-01-05T08:00:00Z'));
    server.on('GET $_path', (_) => g.json(200, today));
    server.on('POST $_path/raises', (_) => throw http.ClientException('connexion coupée'));
    server.on('POST $_path/raises', (_) => g.json(200, today));
    await phone(tester, EmailBudgetPage(session: s));
    Future<void> ask() async {
      await tester.enterText(find.widgetWithText(TextField, 'E-mails par jour'), '6000');
      await tester.tap(find.widgetWithText(FilledButton, 'Monter le budget'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Monter le budget').last);
      await settle(tester);
    }
    await ask();
    await tester.tap(find.text('Réessayer la hausse : 6${nb}000 par jour, 24 heures'));
    await settle(tester);
    expect(find.text('Le budget a changé entre-temps : vérifie la hausse en cours avant de recommencer.'), findsOneWidget);
    expect(find.textContaining('Réessayer la hausse'), findsNothing, reason: 'jamais de boucle sur la même réponse');
    expect(find.text('4${nb}000 par jour · 800 par heure'), findsOneWidget, reason: 'le budget du moment est relu et montré');
    expect(server.requests.where((r) => r.method == 'GET' && r.url.path == _path), hasLength(2));
    final first = _raises(server).map((r) => r.headers['Idempotency-Key']).toList();
    expect(first, hasLength(2));
    expect(first.toSet(), hasLength(1), reason: 'la réponse perdue est rejouée une fois avec sa clé');

    server.routes['POST $_path/raises'] = [(_) => g.json(201, budget(raised: raise(6000, '24h')))];
    await ask();
    final keys = _raises(server).map((r) => r.headers['Idempotency-Key']).toList();
    expect(keys, hasLength(3));
    expect(keys.last, isNot(first.first), reason: 'redemander après vérification est une nouvelle hausse, avec sa clé');
    expect(find.textContaining('Budget monté à 6${nb}000 e-mails par jour'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('refus : chaque code a son message en français, et une clé refusée n’est pas renvoyée', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['EMAIL_BUDGET'])))!;
    server.on('GET $_path', (_) => g.json(200, budget(usedHour: 200, usedDay: 410, alert: 'reached')));
    await phone(tester, EmailBudgetPage(session: s));
    expect(find.text('Limite atteinte : les codes de connexion et d’inscription sont refusés. Monte le budget si besoin.'),
        findsOneWidget, reason: 'relecture 5, M3 : « atteinte » dit ce qui est refusé dès maintenant');
    expect(find.text('Aucune hausse en cours'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'E-mails par jour'), '1000');
    await tester.tap(find.widgetWithText(FilledButton, 'Monter le budget'));
    await tester.pumpAndSettle();
    expect(find.text('Un nombre entier de 1${nb}001 à 10${nb}000.'), findsOneWidget);
    expect(find.text('Monter le budget d’e-mails ?'), findsNothing, reason: 'hors bornes : rien à confirmer, rien envoyé');

    Future<void> send() async {
      await tester.enterText(find.widgetWithText(TextField, 'E-mails par jour'), '3000');
      await tester.tap(find.widgetWithText(FilledButton, 'Monter le budget'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Monter le budget').last);
      await settle(tester);
    }
    for (final (answer, expected) in [
      (g.problem(422, 'BUDGET_OUT_OF_RANGE'), 'Choisis un nombre entier d’e-mails par jour, de 1${nb}001 à 10${nb}000.'),
      (g.problem(403, 'ACTION_NOT_ALLOWED'), 'Ton compte n’a pas l’accès « Budget d’e-mails ». Le fondateur ou son adjoint peut le donner.'),
      (g.problem(409, 'IDEMPOTENCY_KEY_REUSED'),
          'Cette hausse ne correspond plus à la tentative précédente. Vérifie le nombre et la durée, puis confirme à nouveau.'),
      (g.json(201, {...budget(raised: raise(3000, '24h')), 'by': 'christian.ndzana@gmail.com'}),
          'Pas de réponse fiable du serveur. Touche « Réessayer la hausse » : elle ne sera pas appliquée deux fois.'),
      (limited(retryAfter: '900'), '${_ratePrefix}Réessaie dans 15 minutes.'),
      (limited(retryAfter: '5400'), '${_ratePrefix}Réessaie dans environ 2 heures.'),
      (limited(retryAfter: 'Sun, 06 Dec 2026 10:00:00 GMT'), '${_ratePrefix}Réessaie plus tard.'),
      (limited(), '${_ratePrefix}Réessaie plus tard.'),
    ]) {
      server.routes['POST $_path/raises'] = [(_) => answer];
      await send();
      expect(find.text(expected), findsOneWidget, reason: '${answer.statusCode}');
    }
    final keys = [for (final r in _raises(server)) r.headers['Idempotency-Key']];
    expect(keys, hasLength(8));
    expect(keys.toSet(), hasLength(7), reason: 'après un refus net, une nouvelle tentative a sa propre clé ; après une '
        'réponse illisible, la même clé repart (cinquième envoi)');
    expect(keys[4], keys[3]);
    expect(find.textContaining('Réessayer la hausse'), findsNothing, reason: 'une hausse refusée (429) ne se « réessaie » pas');
    expect(tester.takeException(), isNull);
  });

  testWidgets('« Revenir à la normale » : confirmation, puis le budget relu', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['EMAIL_BUDGET'])))!;
    server.on('GET $_path', (_) => g.json(200, budget(usedDay: 1500, raised: raise(5000, '30d'))));
    server.on('GET $_path', (_) => g.json(200, budget(usedDay: 1500)));
    server.on('DELETE $_path/raises/current', (_) => http.Response('', 204, headers: {'cache-control': 'no-store'}));
    await phone(tester, EmailBudgetPage(session: s));
    await tester.tap(find.text('Revenir à la normale'));
    await tester.pumpAndSettle();
    expect(find.text('Le budget redevient 200 e-mails par heure et 1${nb}000 par jour, tout de suite.'), findsOneWidget);
    expect(find.text('Plus d’e-mails que cela sont déjà partis : les suivants attendront que de la place se libère.'), findsOneWidget);
    await tester.tap(find.text('Retour'));
    await tester.pumpAndSettle();
    expect(server.requests.where((r) => r.method == 'DELETE'), isEmpty, reason: 'rien ne part sans confirmation');
    await tester.tap(find.text('Revenir à la normale'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Revenir à la normale'));
    await settle(tester);
    expect(server.requests.where((r) => r.method == 'DELETE').single.url.path, '$_path/raises/current');
    expect(find.text('Le budget est revenu à la normale : 200 e-mails par heure, 1${nb}000 par jour.'), findsOneWidget);
    expect(find.text('Aucune hausse en cours'), findsOneWidget, reason: 'le budget est relu après le retour');
  });

  testWidgets('« À traiter » : l’alerte pour qui détient la fonction, rien sans alerte', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['STATISTICS', 'MEDIA', 'TEAM', 'EMAIL_BUDGET'])))!;
    server.on('GET $_path', (_) => g.json(200, budget(usedHour: 200, usedDay: 640, alert: 'reached')));
    server.on('GET $_path', (_) => g.json(200, budget(usedHour: 165, usedDay: 640, alert: 'near')));
    server.on('GET $_path', (_) => g.json(200, budget()));
    final board = TaskBoard(s);
    await tester.runAsync(board.load);
    final task = board.tasks!.single;
    expect((task.title, task.pill, task.urgency, task.section),
        ('Budget d’e-mails : limite atteinte', '100$nb%', Urgency.urgent, AdminSection.emailBudget));
    await tester.runAsync(board.load);
    expect((board.tasks!.single.title, board.tasks!.single.pill, board.tasks!.single.urgency),
        ('Budget d’e-mails : 80$nb% atteint', '82$nb%', Urgency.soon));
    await tester.runAsync(board.load);
    expect(board.tasks, isEmpty);
    expect(board.problems, isEmpty);
    board.dispose();

    // K103: who reads the figures arrives on « Accueil », where the same list follows them.
    expect(sectionsFor(s).first, AdminSection.today, reason: 'avec d’autres outils, l’alerte se voit en arrivant');
    expect(sectionsFor(s), contains(AdminSection.emailBudget));
    Future<List<AdminSection>> of(List<String> functions) async => sectionsFor((await tester.runAsync(() => g.ready(functions)))!.$2);
    expect(await of(['EMAIL_BUDGET']), [AdminSection.emailBudget], reason: 'seule fonction : la page elle-même montre l’alerte');
    expect((await of(['MEDIA', 'TEAM', 'EMAIL_BUDGET'])).first, AdminSection.tasks, reason: 'sans les chiffres : la liste d’abord');
    expect(await of(['STATISTICS', 'MEDIA', 'TEAM']), isNot(contains(AdminSection.emailBudget)), reason: 'jamais sans la fonction');
  });

  test('relecture 5, L7 : la liste de l’équipe dit l’accès « Budget d’e-mails » actif, lu strictement', () {
    final grantId = g.id();
    Map<String, Object?> team(Map<String, Object?> one) => {'members': [one], 'invitations': [], 'assignable': []};
    expect(TeamView.parse(team(member('DESIGNER', 'MEMBRE', budgetGrant: grantId))).members.single.emailBudgetGrantId, grantId);
    expect(TeamView.parse(team(member('DESIGNER', 'MEMBRE'))).members.single.emailBudgetGrantId, isNull);
    for (final (reason, bad) in <(String, Object?)>[
      ('un nombre', 42), ('pas un identifiant', 'EMAIL_BUDGET'), ('en majuscules', grantId.toUpperCase()), ('une liste', [grantId]),
    ]) {
      expect(() => TeamView.parse(team({...member('DESIGNER', 'MEMBRE'), 'emailBudgetGrantId': bad})),
          throwsA(isA<ResponseShapeError>()), reason: reason);
    }
    expect(() => TeamView.parse(team(member('DESIGNER', 'MEMBRE')..remove('emailBudgetGrantId'))),
        throwsA(isA<ResponseShapeError>()), reason: 'le champ manque');
  });

  group('attribution par le fondateur seul', () {
    testWidgets('« Accès des agents » : « Budget d’e-mails » se coche et part comme les autres accès', (tester) async {
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final (server, s, own) = (await tester.runAsync(() => g.ready(['HABILITATIONS', 'EMAIL_BUDGET'])))!;
      final agent = g.id();
      server.on('GET /api/v1/admin/grants', (_) => g.json(200, [g.grantJson(own, 'HABILITATIONS'), g.grantJson(own, 'EMAIL_BUDGET')]));
      server.on('POST /api/v1/admin/grants', (_) => g.json(201, g.grantJson(agent, 'EMAIL_BUDGET')));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: GrantsPage(session: s))));
      await settle(tester);
      expect(find.text('Budget d’e-mails'), findsWidgets, reason: 'son propre accès a un nom en français');
      await tester.enterText(find.widgetWithText(TextField, 'Identifiant du compte de l’agent'), agent);
      await tester.tap(find.widgetWithText(CheckboxListTile, 'Budget d’e-mails'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Donner ces accès'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(AlertDialog), matching: find.text('• Budget d’e-mails')), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Donner ces accès').last);
      await settle(tester);
      final post = server.requests.lastWhere((r) => r.method == 'POST' && r.url.path == '/api/v1/admin/grants');
      expect(jsonDecode(post.body), {'accountId': agent, 'function': 'EMAIL_BUDGET', 'reasonCode': 'NOUVEL_AGENT'});
    });

    testWidgets('« Équipe » : le fondateur donne et retire l’accès, personne par personne, après confirmation', (tester) async {
      final (server, s, own) = (await tester.runAsync(() => g.ready(['HABILITATIONS', 'TEAM', 'EMAIL_BUDGET'])))!;
      final christian = g.id(), aicha = g.id(), grantId = g.id();
      server.on('GET /api/v1/admin/team', (_) => g.json(200, {'members': [
        member('SUPER_ADMIN', null, accountId: own, you: true),
        member('PUBLICITAIRE', 'CHEF', accountId: christian, email: 'christian.ndzana@gmail.com', manageable: true,
            budgetGrant: grantId),
        member('DESIGNER', 'MEMBRE', accountId: aicha, email: 'aicha.bello@gmail.com', manageable: true),
      ], 'invitations': [], 'assignable': []}));
      server.on('GET $_path', (_) => g.json(200, budget()));
      server.on('POST /api/v1/admin/grants', (_) => g.json(201, g.grantJson(aicha, 'EMAIL_BUDGET')));
      server.on('POST /api/v1/admin/grants/$grantId/revocations',
          (_) => g.json(200, g.grantJson(christian, 'EMAIL_BUDGET', grantId: grantId, revoked: true)));
      await phone(tester, TeamPage(session: s));

      expect(find.byType(SwitchListTile), findsNothing, reason: 'les accès en plus sont dans la fiche de chaque personne');
      await openCard(tester, own);
      expect(find.byType(SwitchListTile), findsNothing, reason: 'aucun interrupteur pour le fondateur lui-même');
      await tester.tap(find.text('Fermer'));
      await tester.pumpAndSettle();
      Future<bool> on(String account) async {
        await openCard(tester, account);
        final value = tester.widget<SwitchListTile>(find.byKey(const ValueKey('extra-EMAIL_BUDGET'))).value;
        await tester.tap(find.text('Fermer'));
        await tester.pumpAndSettle();
        return value;
      }
      expect((await on(christian), await on(aicha)), (true, false),
          reason: 'relecture 5, L7 : l’état vient de la liste de l’équipe, même sans la liste des accès');

      await tapBudget(tester, aicha);
      expect(find.text('Donner « Budget d’e-mails » ?'), findsOneWidget);
      expect(server.requests.where((r) => r.method == 'POST' && r.url.path == '/api/v1/admin/grants'), isEmpty,
          reason: 'rien ne part sans confirmation');
      await tester.tap(find.widgetWithText(FilledButton, 'Donner l’accès'));
      await settle(tester);
      final given = server.requests.lastWhere((r) => r.method == 'POST' && r.url.path == '/api/v1/admin/grants');
      expect(jsonDecode(given.body), {'accountId': aicha, 'function': 'EMAIL_BUDGET', 'reasonCode': 'NOUVELLE_MISSION'});
      expect(find.text('Accès « Budget d’e-mails » donné à aicha.bello@gmail.com.'), findsOneWidget);

      await tapBudget(tester, christian);
      expect(find.text('Retirer l’accès et revenir à la normale'), findsNothing, reason: 'aucune hausse en cours');
      expect(find.textContaining('Une hausse est en cours'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Retirer l’accès'));
      await settle(tester);
      expect(jsonDecode(server.requests.lastWhere((r) => r.url.path.endsWith('/revocations')).body), {'reasonCode': 'FIN_DE_MISSION'});
      expect(find.text('Accès « Budget d’e-mails » retiré à christian.ndzana@gmail.com.'), findsOneWidget);
      expect(server.requests.where((r) => r.method == 'DELETE'), isEmpty);
      expect(tester.takeException(), isNull, reason: 'rien ne déborde sur un Android de 360 px');
    });

    Future<(g.Server, String, String)> withRaise(WidgetTester tester) async {
      final (server, s, own) = (await tester.runAsync(() => g.ready(['HABILITATIONS', 'TEAM', 'EMAIL_BUDGET'])))!;
      final christian = g.id(), grantId = g.id();
      server.on('GET /api/v1/admin/team', (_) => g.json(200, {'members': [
        member('SUPER_ADMIN', null, accountId: own, you: true),
        member('PUBLICITAIRE', 'CHEF', accountId: christian, email: 'christian.ndzana@gmail.com', manageable: true,
            budgetGrant: grantId),
      ], 'invitations': [], 'assignable': []}));
      server.on('GET $_path', (_) => g.json(200, budget(usedDay: 1800,
          raised: raise(5000, '7d', by: 'Publicité (responsable)', until: '2026-12-13T08:00:00Z'))));
      server.on('POST /api/v1/admin/grants/$grantId/revocations',
          (_) => g.json(200, g.grantJson(christian, 'EMAIL_BUDGET', grantId: grantId, revoked: true)));
      await phone(tester, TeamPage(session: s));
      await tapBudget(tester, christian);
      expect(find.text('Une hausse est en cours : 5${nb}000 e-mails par jour. Retirer l’accès ne l’arrête pas : elle reste '
          'jusqu’au dimanche 13 décembre à 09:00, heure de Douala.'), findsOneWidget, reason: 'relecture 5, L2');
      expect(find.widgetWithText(FilledButton, 'Retirer l’accès'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Retirer l’accès et revenir à la normale'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'trois boutons sur un Android de 360 px');
      return (server, christian, grantId);
    }

    testWidgets('relecture 5, L2 : une hausse en cours se dit au retrait ; « Retour » n’envoie rien, « Retirer l’accès » la '
        'laisse jusqu’à son terme', (tester) async {
      final (server, christian, _) = await withRaise(tester);
      await tester.tap(find.text('Retour'));
      await tester.pumpAndSettle();
      expect(server.requests.where((r) => r.method != 'GET'), hasLength(2), reason: 'rien ne part sans confirmation '
          '(seules la connexion et la session d’administration)');
      await tapBudget(tester, christian);
      await tester.tap(find.widgetWithText(FilledButton, 'Retirer l’accès'));
      await settle(tester);
      expect(server.requests.where((r) => r.url.path.endsWith('/revocations')), hasLength(1));
      expect(server.requests.where((r) => r.method == 'DELETE'), isEmpty, reason: 'la hausse reste : le fondateur l’a choisi');
      expect(find.text('Accès « Budget d’e-mails » retiré à christian.ndzana@gmail.com. La hausse en cours reste jusqu’au '
          'dimanche 13 décembre à 09:00, heure de Douala.'), findsOneWidget);
    });

    testWidgets('relecture 5, L2 : « Retirer l’accès et revenir à la normale » retire l’accès, puis met fin à la hausse',
        (tester) async {
      final (server, _, grantId) = await withRaise(tester);
      server.on('DELETE $_path/raises/current', (_) => http.Response('', 204, headers: {'cache-control': 'no-store'}));
      await tester.tap(find.widgetWithText(FilledButton, 'Retirer l’accès et revenir à la normale'));
      await settle(tester);
      final writes = server.requests.where((r) => r.method == 'POST' && r.url.path.startsWith('/api/v1/admin/') ||
          r.method == 'DELETE').toList();
      expect([for (final r in writes.skip(1)) '${r.method} ${r.url.path}'],
          ['POST /api/v1/admin/grants/$grantId/revocations', 'DELETE $_path/raises/current'], reason: 'l’accès d’abord, puis la hausse');
      expect(jsonDecode(writes[1].body), {'reasonCode': 'FIN_DE_MISSION'});
      expect(find.text('Accès « Budget d’e-mails » retiré à christian.ndzana@gmail.com. Le budget est revenu à la normale.'),
          findsOneWidget);
    });

    testWidgets('relecture 5, L2 : si la fin de la hausse échoue, l’accès retiré et la hausse restante sont dits', (tester) async {
      final (server, _, _) = await withRaise(tester);
      server.on('DELETE $_path/raises/current', (_) => g.problem(503, 'SERVICE_UNAVAILABLE'));
      await tester.tap(find.widgetWithText(FilledButton, 'Retirer l’accès et revenir à la normale'));
      await settle(tester);
      expect(server.requests.where((r) => r.url.path.endsWith('/revocations')), hasLength(1));
      expect(find.text('Accès « Budget d’e-mails » retiré à christian.ndzana@gmail.com. Le budget n’est pas revenu à la normale : '
          'Service momentanément indisponible. Termine sur la page « Budget d’e-mails », bouton « Revenir à la normale ».'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    for (final (who, functions) in [
      ('un responsable', ['STATISTICS', 'MEDIA', 'TEAM']),
      ('le suppléant, même s’il détient le budget', ['ADMISSION', 'ASSISTANCE', 'PRIVACY', 'AUDIT', 'TEAM', 'STATISTICS', 'MEDIA',
        'EMAIL_BUDGET']),
    ]) {
      testWidgets('« Équipe » : $who ne voit pas l’interrupteur et ne lit pas les accès', (tester) async {
        final (server, s, own) = (await tester.runAsync(() => g.ready(functions)))!;
        server.on('GET /api/v1/admin/team', (_) => g.json(200, {'members': [
          member('PUBLICITAIRE', 'CHEF', accountId: own, email: 'paul.etoa@gmail.com', you: true),
          member('PUBLICITAIRE', 'MEMBRE', email: 'christian.ndzana@gmail.com', manageable: true),
        ], 'invitations': [], 'assignable': []}));
        await phone(tester, TeamPage(session: s));
        expect(find.textContaining('christian.ndzana@gmail.com'), findsOneWidget);
        expect(find.byType(SwitchListTile), findsNothing);
        expect(find.text('Budget d’e-mails'), findsNothing);
        expect(server.requests.where((r) => r.url.path == '/api/v1/admin/grants'), isEmpty);
        expect(server.requests.where((r) => r.url.path.startsWith(_path)), isEmpty);
      });
    }
  });
}
