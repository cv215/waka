import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/access_switches.dart';
import 'package:waka_admin/src/account_id.dart' show displayAccountId;
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/team_page.dart';

import 'commercials_test.dart' as c;
import 'governance_test.dart' as g;
import 'team_fixtures.dart';

/// K119 (founder, 1 January 2027: « permet moi de facilement géré chaque personnes de l'admin et chaque poste à mon bon vouloir
/// de la plus facile et intuitive des manière »): a person's page, its switches, the break, and what each post opens.
const _team = '/api/v1/admin/team';

Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
  await tester.pumpAndSettle();
}

Future<(g.Server, AgentSession, String)> open(WidgetTester tester, List<String> functions, Map<String, Object?> Function(String own) answer, {Size size = const Size(1000, 2600), double scale = 1}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (server, s, own) = (await tester.runAsync(() => g.ready(functions)))!;
  server.on('GET $_team', (_) => g.json(200, answer(own)));
  await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(),
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
      home: Scaffold(body: TeamPage(session: s))));
  await settle(tester);
  return (server, s, own);
}

Future<void> touch(WidgetTester tester, Finder what) async {
  await tester.ensureVisible(what);
  await tester.pumpAndSettle();
  await tester.tap(what);
  await settle(tester);
}

Finder person(String account) => find.byKey(ValueKey('member-$account'));
Finder access_(String function) => find.byKey(ValueKey('access-$function'));
bool on(WidgetTester tester, String function) => tester.widget<SwitchListTile>(access_(function)).value;
Finder inDialog(Finder what) => find.descendant(of: find.byType(AlertDialog), matching: what);
const founder = ['HABILITATIONS', 'TEAM', 'EMAIL_BUDGET'];

void main() {
  group('la fiche d’une personne', () {
    testWidgets('le fondateur allume et éteint, tout part en une fois après une seule question', (tester) async {
      final amina = g.id(), finance = g.id();
      final (server, _, own) = await open(tester, founder, (own) => team([
        member('SUPER_ADMIN', null, accountId: own, you: true),
        member('SERVICE_CLIENT', 'MEMBRE', accountId: amina, name: 'Amina Nkoulou', email: 'amina.nkoulou@yahoo.fr', manageable: true,
            accesses: [access('ASSISTANCE'), access('FINANCE', grantId: finance, fromPost: false)]),
      ], giveable: everyGiveable, posts: [post('SERVICE_CLIENT', 'MEMBRE', ['ASSISTANCE', 'PRIVACY'], people: 1)]));
      server.on('POST /api/v1/admin/grants', (r) => g.json(201, g.grantJson(amina, (jsonDecode(r.body) as Map)['function'] as String)));
      server.on('POST /api/v1/admin/grants/$finance/revocations', (_) => g.json(200, g.grantJson(amina, 'FINANCE', grantId: finance, revoked: true)));

      await touch(tester, person(own));
      expect(find.byType(SwitchListTile), findsNothing, reason: 'aucun interrupteur pour le fondateur lui-même');
      expect(find.text('Retirer de l’équipe'), findsNothing);
      await tester.pageBack();
      await settle(tester);

      await touch(tester, person(amina));
      expect((on(tester, 'ASSISTANCE'), on(tester, 'FINANCE'), on(tester, 'AUDIT')), (true, true, false));
      expect(find.descendant(of: access_('FINANCE'), matching: find.textContaining('Donné à part.')), findsOneWidget);
      expect(find.descendant(of: access_('PRIVACY'), matching: find.textContaining('il lui a été retiré')), findsOneWidget);
      expect(access_('HABILITATIONS'), findsNothing, reason: 'le rôle du fondateur ne se donne pas');
      expect(access_('PROSPECTION'), findsNothing, reason: 'vient avec le poste de prospecteur, jamais seul');
      expect(find.text('Enregistrer'), findsNothing, reason: 'rien n’a changé');

      await touch(tester, access_('AUDIT'));
      await touch(tester, access_('FINANCE'));
      expect(find.text('2 changements pas encore enregistrés'), findsOneWidget);
      expect(server.requests.where((r) => r.method == 'POST' && r.url.path.startsWith('/api/v1/admin/grants')), isEmpty, reason: 'rien ne part en touchant');
      await touch(tester, find.text('Enregistrer'));
      expect(inDialog(find.text('Gagne : Journal.')), findsOneWidget);
      expect(inDialog(find.text('Perd tout de suite : Finances.')), findsOneWidget);
      await tester.tap(inDialog(find.text('Retour')));
      await tester.pumpAndSettle();
      expect(server.requests.where((r) => r.method == 'POST' && r.url.path.startsWith('/api/v1/admin/grants')), isEmpty);
      await touch(tester, find.text('Enregistrer'));
      await touch(tester, inDialog(find.text('Enregistrer')));
      final sent = server.requests.where((r) => r.method == 'POST' && r.url.path.startsWith('/api/v1/admin/grants')).toList();
      expect([for (final r in sent) r.url.path], ['/api/v1/admin/grants/$finance/revocations', '/api/v1/admin/grants']);
      expect(jsonDecode(sent.first.body), {'reasonCode': 'FIN_DE_MISSION'});
      expect(jsonDecode(sent.last.body), {'accountId': amina, 'function': 'AUDIT', 'reasonCode': 'NOUVELLE_MISSION'});
      expect(find.text('Accès d’Amina Nkoulou enregistrés.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('une panne au milieu : ce qui est fait et ce qui reste sont dits, et la fiche est relue', (tester) async {
      final amina = g.id();
      final (server, _, _) = await open(tester, founder, (own) => team([
        member('SUPER_ADMIN', null, accountId: own, you: true),
        member('DESIGNER', 'MEMBRE', accountId: amina, email: 'amina.nkoulou@yahoo.fr', manageable: true, accesses: []),
      ], giveable: everyGiveable));
      server.on('POST /api/v1/admin/grants', (_) => g.json(201, g.grantJson(amina, 'ADMISSION')));
      server.on('POST /api/v1/admin/grants', (_) => g.problem(503, 'SERVICE_UNAVAILABLE'));
      await touch(tester, person(amina));
      await touch(tester, access_('ADMISSION'));
      await touch(tester, access_('FINANCE'));
      final before = server.requests.where((r) => r.url.path == _team).length;
      await touch(tester, find.text('Enregistrer'));
      await touch(tester, inDialog(find.text('Enregistrer')));
      expect(find.textContaining('Enregistré : Admissions des chauffeurs. Pas encore : Finances'), findsOneWidget);
      expect(server.requests.where((r) => r.url.path == _team).length, before + 1);
    });

    testWidgets('quitter avec un changement pas enregistré demande d’abord', (tester) async {
      final amina = g.id();
      await open(tester, founder, (own) => team([member('SUPER_ADMIN', null, accountId: own, you: true),
        member('DESIGNER', 'MEMBRE', accountId: amina, email: 'amina.nkoulou@yahoo.fr', manageable: true, accesses: [])], giveable: everyGiveable));
      await touch(tester, person(amina));
      await touch(tester, access_('AUDIT'));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(access_('AUDIT'), findsOneWidget, reason: 'toujours sur la fiche');
      expect(tester.takeException(), isNull);
    });

    testWidgets('l’adjoint : ses accès seulement, rien sur le fondateur ni un autre adjoint ; l’historique dit qui', (tester) async {
      final chief = g.id(), other = g.id(), amina = g.id(), given = g.id();
      final (server, _, own) = await open(tester, ['ADMISSION', 'ASSISTANCE', 'TEAM', 'STATISTICS', 'FINANCE'], (own) => team([
        member('SUPER_ADMIN', null, accountId: chief),
        member('SUPPLEANT', 'CHEF', accountId: own, email: 'carine.fouda@gmail.com', you: true),
        member('SUPPLEANT', 'CHEF', accountId: other, email: 'blaise.mvondo@gmail.com'),
        member('SERVICE_CLIENT', 'MEMBRE', accountId: amina, email: 'amina.nkoulou@yahoo.fr', manageable: true, accesses: [access('STATISTICS', grantId: given, fromPost: false)]),
      ], giveable: ['ADMISSION', 'ASSISTANCE', 'STATISTICS', 'FINANCE']));
      expect(find.text('Postes'), findsNothing, reason: 'les postes ne se règlent que par le fondateur');
      for (final untouchable in [chief, own, other]) {
        await touch(tester, person(untouchable));
        expect(find.byType(SwitchListTile), findsNothing);
        for (final act in ['Retirer de l’équipe', 'Mettre en pause', 'Changer de poste']) { expect(find.text(act), findsNothing, reason: act); }
        await tester.pageBack();
        await settle(tester);
      }
      server.on('GET /api/v1/admin/grants', (_) => g.json(200, [
        {...g.grantJson(amina, 'STATISTICS', grantId: given), 'grantedBy': own, 'reasonCode': 'NOUVELLE_MISSION'},
        {...g.grantJson(amina, 'ADMISSION'), 'grantedBy': chief, 'reasonCode': 'NOUVEL_AGENT'},
        {...g.grantJson(other, 'FINANCE'), 'grantedBy': chief, 'reasonCode': 'NOUVEL_AGENT'},
      ]));
      await touch(tester, person(amina));
      expect(tester.widgetList(find.byType(SwitchListTile)), hasLength(4), reason: 'ni « Équipe », ni un accès qu’il n’a pas');
      expect(access_('TEAM'), findsNothing);
      await touch(tester, find.text('Voir l’historique de ses accès'));
      expect(find.textContaining('· Nouvelle mission · par toi'), findsOneWidget);
      expect(find.textContaining('· Nouvel agent · par le fondateur'), findsOneWidget);
      expect(find.textContaining('Donné le'), findsNWidgets(2), reason: 'les siens seulement, pas ceux d’un autre');
      expect(tester.takeException(), isNull);
    });

    testWidgets('pause, puis retour ; une pause du fondateur ne se lève pas par un autre', (tester) async {
      final serge = g.id(), paul = g.id();
      Map<String, Object?> one({bool paused = false}) => member('PROSPECTEUR', 'MEMBRE', accountId: serge, name: 'Serge Ndongo', email: 'serge.ndongo@gmail.com', manageable: true,
          pausedAt: paused ? g.now() : null, resumable: paused, accesses: [access('PROSPECTION')]);
      var paused = false;
      final (server, _, _) = await open(tester, founder, (own) => team([member('SUPER_ADMIN', null, accountId: own, you: true), one(paused: paused),
        member('RH', 'MEMBRE', accountId: paul, email: 'paul.etoa@gmail.com', manageable: true, pausedAt: g.now(), accesses: [])], giveable: everyGiveable));
      server.on('POST $_team/members/$serge/pauses', (r) { paused = (jsonDecode(r.body) as Map)['action'] == 'pause'; return g.json(200, one(paused: paused)); });
      expect(find.text('Prospecteurs'), findsOneWidget, reason: 'à part du reste de l’équipe');
      expect(find.text('En pause'), findsOneWidget, reason: 'Paul');
      await touch(tester, person(serge));
      expect(tester.widget<SwitchListTile>(access_('PROSPECTION')).onChanged, isNull, reason: 'vient avec son poste');
      await touch(tester, find.text('Mettre en pause'));
      expect(inDialog(find.textContaining('Son code et ses QR ne comptent plus personne')), findsOneWidget);
      expect(tester.getSize(inDialog(find.byType(Material)).first).width, lessThanOrEqualTo(528), reason: 'jamais étalée sur tout un écran d’ordinateur');
      await touch(tester, inDialog(find.text('Mettre en pause')));
      expect(find.textContaining('En pause depuis le'), findsOneWidget);
      expect(tester.widget<SwitchListTile>(access_('PROSPECTION')).trackColor, isNotNull, reason: 'gardé, mais pas aussi noir qu’un accès ouvert');
      expect(find.text('Ses accès au retour'), findsOneWidget);
      expect(find.text('Son code de prospecteur'), findsNothing, reason: 'sans le droit de lire les prospecteurs');
      expect(tester.widgetList<SwitchListTile>(find.byType(SwitchListTile)).every((t) => t.onChanged == null), isTrue);
      await touch(tester, find.text('Reprendre'));
      expect(inDialog(find.textContaining('Fin de la pause pour Serge Ndongo')), findsOneWidget);
      await touch(tester, inDialog(find.text('Reprendre')));
      expect([for (final r in server.requests) if (r.url.path.endsWith('/pauses')) (jsonDecode(r.body) as Map)['action']], ['pause', 'resume']);
      expect(find.text('De retour, avec ses accès.'), findsOneWidget);
      await tester.pageBack();
      await settle(tester);
      await touch(tester, person(paul));
      expect(find.text('Cette pause vient du fondateur : lui seul peut y mettre fin, ou retirer cette personne de l’équipe.'), findsOneWidget);
      expect(find.text('Reprendre'), findsNothing);
      expect(find.text('Retirer de l’équipe'), findsNothing, reason: 'retiré puis invité de nouveau, la pause serait finie');
    });

    testWidgets('la fiche d’un prospecteur montre son code et mène à ses inscrits ; une panne se répare sur place', (tester) async {
      final serge = g.id(), now = DateTime.now().toUtc().add(const Duration(hours: 1)), month = '${now.year}-${'${now.month}'.padLeft(2, '0')}';
      final (server, _, _) = await open(tester, [...founder, 'PROMOTION_APPROVAL', 'ADMISSION'], (own) => team([member('SUPER_ADMIN', null, accountId: own, you: true),
        member('PROSPECTEUR', 'MEMBRE', accountId: serge, name: 'Serge Ndongo', manageable: true, accesses: [access('PROSPECTION')])], giveable: everyGiveable));
      final path = 'GET /api/v1/admin/commercials/months/$month';
      server.on(path, (_) => g.problem(503, 'UNAVAILABLE'));
      server.on(path, (_) => g.json(200, c.month([c.commercial(name: 'Emile Mballa'), c.commercial(id: g.id(), name: 'Serge Ndongo', holder: 'WORKING', accountId: serge, registered: 0, sent: 0, approved: 0, clients: 1, ridden: 0)], month: month)));
      await touch(tester, person(serge));
      expect(find.text('Son code de prospecteur'), findsOneWidget);
      expect(find.text('Voir ses inscrits'), findsNothing);
      await touch(tester, find.text('Réessayer'));
      expect(find.textContaining('code EMBRGA'), findsOneWidget);
      expect(find.text('Inscrits depuis le début\u00a0: 4\u00a0chauffeurs, 21\u00a0clients.'), findsOneWidget, reason: 'les siens, pas ceux d’Emile');
      await touch(tester, find.text('Son QR'));
      expect(find.byType(AlertDialog), findsOneWidget);
      await touch(tester, inDialog(find.text('Fermer')));
      await touch(tester, find.text('Voir ses inscrits'));
      expect(find.text('Inscrits · Serge Ndongo'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('sans l’accès aux dossiers, la fiche d’un prospecteur ne montre pas un code qu’elle ne peut pas lire', (tester) async {
      final serge = g.id();
      final (server, _, _) = await open(tester, ['TEAM', 'PROMOTION_APPROVAL'], (own) => team([member('SUPPLEANT', 'CHEF', accountId: own, you: true),
        member('PROSPECTEUR', 'MEMBRE', accountId: serge, name: 'Serge Ndongo', manageable: true)]));
      await touch(tester, person(serge));
      expect(find.text('Mettre en pause'), findsOneWidget);
      expect(find.text('Son code de prospecteur'), findsNothing);
      expect(find.text('Réessayer'), findsNothing);
      expect(server.requests.where((r) => r.url.path.contains('commercials')), isEmpty);
    });

    testWidgets('changer de poste puis retirer : chaque demande part avec ce qui a été choisi', (tester) async {
      final amina = g.id();
      var gone = false;
      final (server, _, _) = await open(tester, founder, (own) => team([member('SUPER_ADMIN', null, accountId: own, you: true),
        if (!gone) member('DESIGNER', 'MEMBRE', accountId: amina, name: 'Amina Nkoulou', manageable: true, accesses: [])],
          assignable: [assignable('DESIGNER'), assignable('MARKETING'), assignable('MARKETING', 'CHEF'), assignable('PROSPECTEUR')], giveable: everyGiveable));
      server.on('POST $_team/members/$amina/post-changes', (_) => g.json(200, member('MARKETING', 'CHEF', accountId: amina, manageable: true, accesses: [])));
      server.on('POST $_team/members/$amina/removals', (_) { gone = true; return g.json(200, member('DESIGNER', 'MEMBRE', accountId: amina, accesses: [])); });
      Future<void> choose(String label) async {
        await touch(tester, find.text('Changer de poste'));
        await tester.tap(find.byType(DropdownButtonFormField<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
      }
      await touch(tester, person(amina));
      await choose('Marketing');
      await tester.tap(find.text('Responsable'));
      await tester.pumpAndSettle();
      await touch(tester, inDialog(find.widgetWithText(FilledButton, 'Changer de poste')));
      await choose('Prospecteur');
      expect(inDialog(find.textContaining('remplace son code de parrain')), findsOneWidget);
      expect(tester.widget<FilledButton>(inDialog(find.widgetWithText(FilledButton, 'Changer de poste'))).onPressed, isNull, reason: 'sa ville d’abord');
      await tester.tap(find.widgetWithText(ChoiceChip, 'Douala'));
      await tester.pumpAndSettle();
      await touch(tester, inDialog(find.widgetWithText(FilledButton, 'Changer de poste')));
      expect([for (final r in server.requests) if (r.url.path.endsWith('/post-changes')) jsonDecode(r.body)],
          [{'post': 'MARKETING', 'level': 'CHEF'}, {'post': 'PROSPECTEUR', 'level': 'MEMBRE', 'city': 'DOUALA'}]);
      await touch(tester, find.text('Retirer de l’équipe'));
      await touch(tester, inDialog(find.text('Retirer de l’équipe')));
      expect(find.text('Amina Nkoulou n’est plus dans l’équipe.'), findsOneWidget, reason: 'de retour sur la liste, avec la phrase');
      expect(person(amina), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('un accès sans poste : l’identifiant collé avec des espaces est accepté, puis tout se passe sur la fiche', (tester) async {
      final agent = g.id();
      final (server, _, own) = await open(tester, founder, (own) => team([member('SUPER_ADMIN', null, accountId: own, you: true)], giveable: everyGiveable));
      server.on('POST /api/v1/admin/grants', (_) => g.json(201, g.grantJson(agent, 'FINANCE')));
      expect(find.text('Ton identifiant'), findsOneWidget);
      expect(find.text(displayAccountId(own)), findsOneWidget, reason: 'en entier, jamais coupé');
      await touch(tester, find.text('Donner un accès sans poste'));
      await tester.enterText(find.byType(TextField), agent.substring(0, 20));
      await tester.tap(find.text('Continuer'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Copie l’identifiant en entier'), findsOneWidget);
      await tester.enterText(find.byType(TextField), ' ${displayAccountId(agent)} ');
      await touch(tester, find.text('Continuer'));
      expect(find.text('Sans poste, accès donnés un par un'), findsOneWidget);
      expect(find.text('Retirer de l’équipe'), findsNothing, reason: 'il n’y est pas');
      await touch(tester, access_('FINANCE'));
      await touch(tester, find.text('Enregistrer'));
      await touch(tester, inDialog(find.text('Enregistrer')));
      expect(jsonDecode(server.requests.lastWhere((r) => r.method == 'POST' && r.url.path == '/api/v1/admin/grants').body),
          {'accountId': agent, 'function': 'FINANCE', 'reasonCode': 'NOUVELLE_MISSION'});
      expect(tester.takeException(), isNull);
    });

    testWidgets('« Copier » copie l’identifiant exact ; un navigateur qui refuse donne une consigne', (tester) async {
      final (_, _, own) = await open(tester, founder, (own) => team([member('SUPER_ADMIN', null, accountId: own, you: true)], giveable: everyGiveable));
      final copied = <String>[];
      void answer(Future<Object?>? Function(MethodCall) reply) => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, reply);
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      answer((call) async { if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String); return null; });
      await touch(tester, find.widgetWithText(TextButton, 'Copier'));
      expect(copied, [own], reason: 'sans les marques de coupure de l’affichage');
      expect(find.text('Copié'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      answer((call) async => call.method == 'Clipboard.setData' ? throw PlatformException(code: 'NotAllowedError') : null);
      await touch(tester, find.byWidgetPredicate((w) => w is Text && (w.data == 'Copier' || w.data == 'Copié')));
      expect(find.textContaining('Ce navigateur ne permet pas de copier ici'), findsOneWidget);
    });
  });

  group('les postes', () {
    testWidgets('le fondateur choisit ce qu’un poste ouvre : le serveur dit d’abord pour combien de personnes', (tester) async {
      final changed = post('MARKETING', 'MEMBRE', ['AUDIT', 'STATISTICS'], start: ['PROMOTIONS', 'STATISTICS'], people: 2);
      final (server, _, _) = await open(tester, founder, (own) => team([member('SUPER_ADMIN', null, accountId: own, you: true)], giveable: everyGiveable, posts: [
        post('MARKETING', 'MEMBRE', ['PROMOTIONS', 'STATISTICS'], people: 2), post('MARKETING', 'CHEF', ['PROMOTIONS', 'STATISTICS', 'TEAM']),
        post('PROSPECTEUR', 'MEMBRE', ['PROSPECTION'], people: 1)]));
      server.on('POST $_team/posts', (r) => g.json(200, {'post': changed, 'saved': (jsonDecode(r.body) as Map)['save'] == 'true', 'effects': [
        {'function': 'AUDIT', 'opened': true, 'people': 2}, {'function': 'PROMOTIONS', 'opened': false, 'people': 1}]}));
      await touch(tester, find.text('Postes'));
      expect(find.text('Membre · 2 personnes'), findsOneWidget);
      expect(find.text('Responsable · aucune personne'), findsOneWidget);
      await touch(tester, find.byKey(const ValueKey('post-MARKETING-MEMBRE')));
      expect(access_('PROSPECTION'), findsNothing, reason: 'réservé au poste de prospecteur');
      expect(access_('HABILITATIONS'), findsNothing);
      await touch(tester, access_('AUDIT'));
      await touch(tester, access_('PROMOTIONS'));
      await touch(tester, find.text('Enregistrer'));
      expect(inDialog(find.textContaining('« Journal » ouvert')), findsOneWidget);
      expect(inDialog(find.textContaining('« Offres et codes promo » fermé')), findsOneWidget);
      expect([for (final r in server.requests) if (r.url.path == '$_team/posts') jsonDecode(r.body)],
          [{'post': 'MARKETING', 'level': 'MEMBRE', 'functions': 'AUDIT,STATISTICS', 'save': 'false'}], reason: 'seulement demandé');
      await touch(tester, inDialog(find.byType(FilledButton)));
      expect((jsonDecode(server.requests.last.body) as Map)['save'], 'true');
      expect(find.text('Poste enregistré. Les accès ont changé tout de suite.'), findsOneWidget);
      await touch(tester, find.text('Remettre comme au départ'));
      expect((on(tester, 'PROMOTIONS'), on(tester, 'AUDIT')), (true, false));
      expect(tester.takeException(), isNull);
    });

    testWidgets('un poste vide ne s’enregistre pas ; celui du prospecteur garde « Mes inscrits »', (tester) async {
      final (server, _, _) = await open(tester, founder, (own) => team([], giveable: everyGiveable, posts: [
        post('DESIGNER', 'MEMBRE', ['MEDIA']), post('PROSPECTEUR', 'MEMBRE', ['PROSPECTION'])]));
      await touch(tester, find.text('Postes'));
      await touch(tester, find.byKey(const ValueKey('post-DESIGNER-MEMBRE')));
      await touch(tester, access_('MEDIA'));
      expect(find.textContaining('Un poste ouvre au moins un accès'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Enregistrer')).onPressed, isNull);
      await touch(tester, find.text('Annuler'));
      await tester.pageBack();
      await settle(tester);
      await touch(tester, find.byKey(const ValueKey('post-PROSPECTEUR-MEMBRE')));
      expect(tester.widget<SwitchListTile>(access_('PROSPECTION')).onChanged, isNull);
      expect(server.requests.where((r) => r.url.path == '$_team/posts'), isEmpty);
    });
  });

  for (final (size, scale) in const [(Size(320, 568), 1.0), (Size(360, 640), 1.3), (Size(844, 390), 1.0)]) {
    testWidgets('${size.width.toInt()} × ${size.height.toInt()}, texte × $scale : liste, fiche, postes et questions tiennent sans rien couper', (tester) async {
      final serge = g.id();
      final (server, _, _) = await open(tester, founder, (own) => team([member('SUPER_ADMIN', null, accountId: own, you: true),
        member('PROSPECTEUR', 'MEMBRE', accountId: serge, name: 'Marie-Bernadette Ngo Bassong Epse Atangana', email: 'marie-bernadette.ngo.bassong.atangana@example.org',
            manageable: true, accesses: [access('PROSPECTION')], code: false)],
          invitations: [{'invitationId': g.id(), 'email': 'invitation.du.service.marketing@example.org', 'post': 'MARKETING', 'level': 'CHEF', 'createdAt': g.now(), 'expiresAt': g.now(), 'state': 'pending', 'cancellable': true}],
          assignable: [assignable('MARKETING'), assignable('MARKETING', 'CHEF'), assignable('PROSPECTEUR')], giveable: everyGiveable,
          posts: [post('SUPPLEANT', 'CHEF', everyGiveable, start: ['ADMISSION'], people: 1), post('MARKETING', 'MEMBRE', ['PROMOTIONS', 'STATISTICS'], people: 12)]), size: size, scale: scale);
      server.on('POST $_team/posts', (r) => g.json(200, {'post': post('SUPPLEANT', 'CHEF', everyGiveable, people: 1), 'saved': false,
        'effects': [for (final f in everyGiveable) {'function': f, 'opened': false, 'people': 3}]}));
      await touch(tester, find.text('Ajouter quelqu’un'));
      await touch(tester, find.byType(DropdownButtonFormField<String>));
      await touch(tester, find.text('Prospecteur').last);
      expect(tester.takeException(), isNull);
      await touch(tester, inDialog(find.text('Annuler')));
      await tester.scrollUntilVisible(person(serge), 120, scrollable: find.byType(Scrollable).first);
      await touch(tester, person(serge));
      expect(tester.takeException(), isNull);
      // Every access turned on, then the question: each name is still there to read before saying yes.
      for (final f in everyGiveable) {
        await tester.scrollUntilVisible(access_(f), 120, scrollable: find.byType(Scrollable).first);
        await touch(tester, access_(f));
      }
      await touch(tester, find.text('Enregistrer'));
      for (final f in everyGiveable) { expect(inDialog(find.textContaining(functionLabels[f]!)), findsOneWidget, reason: f); }
      expect(tester.takeException(), isNull);
      await touch(tester, inDialog(find.text('Retour')));
      await touch(tester, find.text('Annuler'));
      await tester.pageBack();
      await settle(tester);
      await tester.scrollUntilVisible(find.text('Postes'), -120, scrollable: find.byType(Scrollable).first);
      await touch(tester, find.text('Postes'));
      await touch(tester, find.byKey(const ValueKey('post-SUPPLEANT-CHEF')));
      await touch(tester, access_('ADMISSION'));
      await touch(tester, find.text('Enregistrer'));
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
