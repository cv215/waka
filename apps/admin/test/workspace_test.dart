import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/account_id.dart' show displayAccountId;
import 'package:waka_admin/main.dart' show WakaAdminApp;
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/driver_withdrawals.dart' show withdrawalReasons;
import 'package:waka_admin/src/pages.dart';
import 'package:waka_admin/src/shell.dart' show phoneOrder, sectionsFor;
import 'package:waka_admin/src/tasks.dart';

import 'connection_zones_test.dart' as cz;
import 'governance_test.dart' as g;
import 'statistics_test.dart' as st;

/// One minute more than asked: the board reads its clock before the answers are built.
String ago(Duration d) => DateTime.now().toUtc().subtract(d + const Duration(minutes: 1)).toIso8601String();

Map<String, Object?> incident(String category, String state, Duration age) => {
  'incidentId': g.id(), 'reservationId': g.id(), 'category': category, 'state': state, 'version': 1, 'viewerRole': 'assistance',
  'createdAt': ago(age), 'idempotentReplay': false,
  'messages': [{'kind': 'report', 'authorRole': 'client', 'decision': null, 'reasonCode': null, 'text': 'Chauffeur introuvable', 'at': ago(age)}],
};

Map<String, Object?> application(String category, Duration age) =>
    {'applicationId': g.id(), 'requestedCategory': category, 'version': 1, 'submittedAt': ago(age)};

Future<AgentSession> session(WidgetTester tester, List<String> functions, void Function(g.Server) routes) async {
  final (server, s, _) = (await tester.runAsync(() => g.ready(functions)))!;
  routes(server);
  return s;
}

Future<void> show(WidgetTester tester, AgentSession s, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Workspace(session: s)));
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
  await tester.pumpAndSettle();
}

void main() {
  test('chaque poste voit ses rubriques, et quatre onglets au plus sur téléphone', () async {
    final (_, founder, _) = await g.ready(['ADMISSION', 'ASSISTANCE', 'FINANCE', 'AUDIT', 'HABILITATIONS', 'PRIVACY', 'TEAM']);
    final all = sectionsFor(founder);
    expect(all.first, AdminSection.today, reason: 'le fondateur commence par « Accueil »');
    expect(phoneOrder(all).take(3), [AdminSection.today, AdminSection.tasks, AdminSection.team]);

    final (_, examiner, _) = await g.ready(['ADMISSION']);
    expect(sectionsFor(examiner), [AdminSection.applications], reason: 'un seul travail : pas de « À traiter » en double');

    final (_, service, _) = await g.ready(['ASSISTANCE', 'TEAM']);
    expect(sectionsFor(service), [AdminSection.assistance, AdminSection.people, AdminSection.team]);

    final (_, both, _) = await g.ready(['ADMISSION', 'ASSISTANCE']);
    expect(sectionsFor(both).first, AdminSection.tasks, reason: 'deux travaux : la file commune d’abord');
    expect(sectionsFor(both), isNot(contains(AdminSection.grants)), reason: 'jamais les accès sans HABILITATIONS');
  });

  test('E6 : chaque poste ouvre ses outils, et « Aucun accès pour le moment » seulement sans aucune fonction', () async {
    Future<List<AdminSection>> of(List<String> functions) async => sectionsFor((await g.ready(functions)).$2);
    // K103: whoever may read figures starts on them.
    expect(await of(['STATISTICS', 'PROMOTIONS', 'TEAM']), [AdminSection.today, AdminSection.promotions, AdminSection.statistics, AdminSection.team],
        reason: 'responsable marketing : Offres, Statistiques, Équipe');
    expect(await of(['STATISTICS', 'PROMOTIONS']), [AdminSection.today, AdminSection.promotions, AdminSection.statistics], reason: 'membre marketing');
    expect(await of(['STATISTICS', 'MEDIA', 'TEAM']), [AdminSection.today, AdminSection.statistics, AdminSection.media, AdminSection.team],
        reason: 'responsable publicité : plus seulement « Équipe »');
    expect(await of(['MEDIA']), [AdminSection.media], reason: 'membre design ou graphisme');
    expect(await of(['FINANCE', 'PROMOTION_APPROVAL']), contains(AdminSection.commercials), reason: 'responsable des Finances');
    for (final other in ['FINANCE', 'PROMOTIONS', 'ADMISSION', 'ASSISTANCE', 'STATISTICS', 'TEAM']) {
      expect(await of([other]), isNot(contains(AdminSection.commercials)), reason: '$other ne voit pas les commerciaux');
    }
    expect(await of(['MEDIA', 'TEAM']), [AdminSection.media, AdminSection.team], reason: 'responsable design ou graphisme');
    final deputy = await of(['ADMISSION', 'ASSISTANCE', 'PRIVACY', 'AUDIT', 'TEAM', 'STATISTICS', 'MEDIA']);
    expect(deputy, containsAll([AdminSection.tasks, AdminSection.statistics, AdminSection.media, AdminSection.team]));
    expect(deputy, isNot(contains(AdminSection.upcoming)));
    expect(sectionsFor(AgentSession(g.Server().api())), [AdminSection.upcoming], reason: 'aucune fonction de travail');
  });

  testWidgets('téléphone : un responsable publicité arrive sur les chiffres de la plateforme, avec quatre onglets', (tester) async {
    final s = await session(tester, ['STATISTICS', 'MEDIA', 'TEAM'], (server) {
      server.on('GET /api/v1/admin/statistics', (_) => g.json(200, st.statistics(30)));
      server.on('GET /api/v1/admin/media', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/team', (_) => g.json(200, {'members': [], 'invitations': [], 'assignable': []}));
    });
    await show(tester, s, const Size(360, 740));
    expect(find.text('Nouveaux inscrits').hitTestable(), findsOneWidget, reason: 'K103 : les chiffres d’abord');
    expect(find.byType(NavigationDestination), findsNWidgets(4));
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Statistiques')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.text('Du 6 novembre au 5 décembre 2026'), findsOneWidget, reason: 'la rubrique complète reste là');
    expect(find.text('Aucun accès pour le moment'), findsNothing);
    await tester.tap(find.text('Médiathèque'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.text('Aucun fichier pour l’instant'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'rien ne déborde sur un Android de 360 px');
  });

  testWidgets('« À traiter » : la sécurité et l’ancien d’abord, avec des mots, pas seulement des couleurs', (tester) async {
    final s = await session(tester, ['ADMISSION', 'ASSISTANCE'], (server) {
      server.on('GET /api/v1/admin/work-items', (_) => g.json(200, {'items':
          [application('private', const Duration(hours: 3)), application('taxi', const Duration(days: 3))], 'next': null}));
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [
        incident('safety', 'open', const Duration(minutes: 20)),
        incident('payment', 'decided', const Duration(days: 9)),
      ]));
      server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
    });
    final board = TaskBoard(s);
    await tester.runAsync(board.load);
    final tasks = board.tasks!;
    expect(tasks.map((t) => t.title), ['Incident de sécurité', 'Candidature taxi', 'Candidature voiture'],
        reason: 'un incident décidé ne revient pas ; la sécurité passe avant tout, puis l’attente la plus longue');
    expect(tasks.map((t) => t.urgency), [Urgency.urgent, Urgency.urgent, Urgency.normal]);
    expect(tasks.map((t) => t.pill), ['Urgent', '3 j', '3 h']);
    expect(board.problems, isEmpty);
    board.dispose();
  });

  testWidgets('fondateur, 22 décembre : ce que seule la cloche connaissait attend aussi sur l’accueil', (tester) async {
    final file = application('taxi', const Duration(hours: 2)), alone = g.id();
    Map<String, Object?> video(String? applicationId, Duration age) => {'videoId': g.id(), 'person': applicationId == null ? 'client' : 'driver',
      'applicationId': applicationId, 'sentAt': ago(age), 'durationMs': 9000, 'byteSize': 900000, 'width': 720, 'height': 1280};
    Map<String, Object?> removal(bool mayDecide) => {'withdrawalId': g.id(), 'applicationId': g.id(), 'driverAccountId': g.id(),
      'category': 'taxi', 'reasonCode': withdrawalReasons.keys.first, 'details': 'Conduite dangereuse', 'requestedAt': ago(const Duration(hours: 5)),
      'mine': !mayDecide, 'state': 'pending', 'decidedAt': null, 'decisionReason': null, 'mayDecide': mayDecide, 'upcomingVoyages': 1,
      'upcomingPassengers': 3, 'replay': false};
    Map<String, Object?> thread(String direction, Duration age) => {'id': g.id(), 'reference': 'ABCDEFGH', 'correspondent': 'paul.etoa@gmail.com',
      'subject': 'Ma course', 'lastMessageAt': ago(age), 'lastDirection': direction, 'messageCount': 1, 'verified': true};
    Map<String, Object?> offer(bool mayDecide) => {'id': g.id(), 'kind': 'first_rides', 'code': null, 'label': 'Bienvenue', 'discountKind': 'percent',
      'discountValue': 20, 'maxDiscountXaf': 500, 'ridesPerClient': 2, 'maxUses': null, 'budgetXaf': 50000, 'spentXaf': 0, 'uses': 0,
      'startsAt': ago(Duration.zero), 'endsAt': DateTime.now().toUtc().add(const Duration(days: 20)).toIso8601String(), 'state': 'pending',
      'createdAt': ago(const Duration(hours: 1)), 'createdBy': 'Marketing', 'decidedBy': null, 'decidedAt': null, 'mayDecide': mayDecide};
    final s = await session(tester, ['ADMISSION', 'SUPPORT_MAIL', 'PROMOTION_APPROVAL'], (server) {
      server.on('GET /api/v1/admin/work-items', (_) => g.json(200, {'items': [file], 'next': null}));
      server.on('GET /api/v1/admin/identity-videos', (_) => g.json(200, [video(file['applicationId'] as String, const Duration(hours: 2)),
        video(alone, const Duration(days: 3)), video(null, const Duration(hours: 1))]));
      server.on('GET /api/v1/admin/vehicle-conditions', (_) => g.json(200, [{'declarationId': g.id(), 'level': 2, 'declaredAt': ago(const Duration(hours: 4)),
        'firstName': 'Paul', 'brand': 'Toyota', 'model': 'Corolla', 'color': 'Jaune', 'year': 2012, 'validatedLevel': null, 'applicationId': g.id(),
        'photos': [{'view': 'PH01', 'fileId': g.id()}]}]));
      server.on('GET /api/v1/admin/driver-withdrawals', (_) => g.json(200, [removal(true), removal(false)]));
      server.on('GET /api/v1/admin/support-mail/threads', (_) => g.json(200, {'threads': [thread('in', const Duration(hours: 30)),
        thread('out', const Duration(hours: 1)), thread('in', const Duration(hours: 2))], 'next': null, 'canManageAccess': false}));
      server.on('GET /api/v1/admin/promotions', (_) => g.json(200, [offer(true), offer(false)]));
    });
    final board = TaskBoard(s);
    await tester.runAsync(board.load);
    expect(board.problems, isEmpty);
    final titles = {for (final t in board.tasks!) t.title: t};
    expect(titles.keys.toSet(), {'Candidature taxi', '2 vidéos d’identité à examiner', 'État d’une voiture à vérifier',
      'Retrait d’un chauffeur à décider', '2 e-mails sans réponse', 'Offre à accorder · Bienvenue'},
        reason: 'la vidéo d’un dossier à l’examen n’est pas comptée deux fois ; sa propre demande ne s’affiche pas comme à décider');
    expect(board.tasks!.length, 6);
    expect(titles['2 vidéos d’identité à examiner']!.urgency, Urgency.urgent, reason: 'trois jours d’attente');
    expect(titles['2 e-mails sans réponse']!.urgency, Urgency.soon);
    expect(titles['2 e-mails sans réponse']!.section, AdminSection.supportMail);
    expect(titles['Retrait d’un chauffeur à décider']!.detail, startsWith('3 passagers en attente · '));
    board.dispose();
  });

  testWidgets('sans ces fonctions, ces listes ne sont jamais demandées', (tester) async {
    late g.Server asked;
    final s = await session(tester, ['FINANCE'], (server) => asked = server);
    final board = TaskBoard(s);
    await tester.runAsync(board.load);
    expect(asked.requests.where((r) => RegExp('identity-videos|vehicle-conditions|driver-withdrawals|support-mail|promotions').hasMatch(r.url.path)), isEmpty);
    board.dispose();
  });

  testWidgets('une source en panne n’efface pas les autres et le dit', (tester) async {
    final s = await session(tester, ['ADMISSION', 'FINANCE'], (server) {
      server.on('GET /api/v1/admin/work-items', (_) => g.json(200, {'items': [application('taxi', const Duration(hours: 30))], 'next': null}));
      server.on('GET /api/v1/admin/finance/cases', (_) => g.problem(503, 'UNAVAILABLE'));
      server.on('GET /api/v1/admin/refunds', (_) => g.json(200, []));
    });
    final board = TaskBoard(s);
    await tester.runAsync(board.load);
    expect(board.tasks!.single.urgency, Urgency.soon, reason: 'plus d’un jour : orange');
    expect(board.problems.single, startsWith('Argent : '));
    board.dispose();
  });

  testWidgets('E1 et E5 : la course en ville ou le voyage, et les remboursements à étudier pour la finance', (tester) async {
    final s = await session(tester, ['ASSISTANCE', 'FINANCE'], (server) {
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [
        {...incident('lost_item', 'open', const Duration(hours: 1)), 'reservationKind': 'ride'},
        incident('delay', 'open', const Duration(hours: 2)),
      ]));
      server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/finance/cases', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/refunds', (_) => g.json(200, [{
        'refundId': g.id(), 'incidentId': g.id(), 'reservationKind': 'ride', 'reservationId': g.id(), 'amountXaf': 1500,
        'fault': 'driver', 'state': 'pending', 'decidedAt': ago(const Duration(days: 2)), 'decidedReasonCode': 'OBJET_NON_RENDU',
        'paidXaf': 2500, 'alreadyRefundedXaf': 0, 'driverShareXaf': 2250, 'version': 1,
      }]));
    });
    final board = TaskBoard(s);
    await tester.runAsync(board.load);
    expect(board.problems, isEmpty);
    final tasks = board.tasks!;
    expect(tasks.map((t) => t.title), ['Remboursement · 1\u202f500\u00a0F', 'Retard signalé', 'Objet oublié']);
    expect(tasks.first.detail, startsWith('Course en ville · chauffeur en tort · décidé il y a 2 j'));
    expect(tasks.first.section, AdminSection.finance);
    expect(tasks.first.urgency, Urgency.urgent, reason: 'deux jours d’attente : rouge, comme le reste');
    expect(tasks[1].detail, startsWith('Voyage · '));
    expect(tasks[2].detail, startsWith('Course en ville · '));
    board.dispose();
  });

  testWidgets('ce qui n’a pas pu être lu n’est jamais annoncé « à jour »', (tester) async {
    for (final broken in [false, true]) {
      final s = await session(tester, ['FINANCE', 'HABILITATIONS'], (server) {
        server.on('GET /api/v1/admin/finance/cases', (_) => g.json(200, []));
        server.on('GET /api/v1/admin/refunds', (_) => g.json(200, []));
        server.on('GET /api/v1/admin/finance/overview', (_) => g.json(200, {'creditXaf': 1000, 'earningsXaf': 0, 'heldXaf': 0,
          'payoutsInFlightXaf': 0, 'revenueXaf': 0, 'promotionsXaf': 0, 'expectedAtProviderXaf': 1000, 'openCases': 0, 'at': g.now()}));
        if (broken) server.on('GET /api/v1/admin/finance/controls', (_) => g.problem(503, 'UNAVAILABLE'));
      });
      await tester.pumpWidget(const SizedBox());
      await show(tester, s, const Size(360, 740));
      await tester.scrollUntilVisible(find.text(broken ? 'Une partie n’a pas pu être lue.' : 'Rien à traiter'), 160,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp('Rien n’attend. Tout est à jour.')), broken ? findsNothing : findsOneWidget);
      expect(find.text('Rien à traiter'), broken ? findsNothing : findsOneWidget);
      expect(find.textContaining('Contrôles de l’argent : '), broken ? findsOneWidget : findsNothing);
      if (broken) expect(find.text('Une partie n’a pas pu être lue.'), findsOneWidget);
    }
  });

  // Founder, 26 December 2026: « il faut que ca arrete de faire ca à la moindre recharge ».
  testWidgets('accueil rechargé aussitôt : le dernier chiffre reste, sans « Trop d’essais »', (tester) async {
    await tester.runAsync(() async {
      final (server, s, _) = await g.ready(['HABILITATIONS', 'CONNECTION_ZONES']);
      server.on('GET /api/v1/admin/statistics/zones', (_) => g.json(200, cz.zones()));
      server.on('GET /api/v1/admin/statistics/zones', (_) => g.problem(429, 'RATE_LIMITED'));
      server.on('GET /api/v1/admin/statistics/zones', (_) => g.problem(503, 'UNAVAILABLE'));
      final board = TaskBoard(s);
      await board.load();
      final first = board.zones;
      expect(first, isNotNull);
      await board.load();
      expect(board.problems, isEmpty, reason: 'relu trop vite : rien à dire à l’écran');
      expect(board.zones, same(first));
      await board.load();
      expect(board.problems.single, startsWith('Connectés : '), reason: 'une vraie panne se dit toujours');
      board.dispose();
    });
  });

  testWidgets('téléphone : le fondateur arrive sur « Accueil », quatre onglets, le reste sous « Plus »', (tester) async {
    final s = await session(tester, ['ADMISSION', 'ASSISTANCE', 'FINANCE', 'AUDIT', 'HABILITATIONS', 'PRIVACY', 'TEAM'], (server) {
      server.on('GET /api/v1/admin/work-items', (_) => g.json(200, {'items': [application('taxi', const Duration(days: 2))], 'next': null}));
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/finance/cases', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/refunds', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/privacy-requests', (_) => g.json(200, []));
    });
    await show(tester, s, const Size(360, 740));
    // K103: the figures come first; the emergency is said at once, and its line waits under them.
    expect(find.text('1 urgence').hitTestable(), findsOneWidget);
    expect(find.text('45\u00a0230\u00a0F').hitTestable(), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Candidature taxi'), 160, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('1 à traiter'), findsOneWidget);
    expect(find.text('Candidature taxi').hitTestable(), findsOneWidget);
    expect(find.byType(NavigationDestination), findsNWidgets(4));
    expect(find.text('Plus'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'rien ne déborde sur un Android de 360 px');
    await tester.tap(find.text('Plus'));
    await tester.pumpAndSettle();
    expect(find.text('Journal'), findsOneWidget);
    // Founder, 20 December 2026: with « Cartes » too, the founder's list scrolls on a 360 × 740 phone.
    await tester.scrollUntilVisible(find.text('Se déconnecter'), 120, scrollable: find.byType(Scrollable).last);
    expect(find.text('Se déconnecter'), findsOneWidget);
    await tester.tap(find.text('Mon identifiant'));
    await tester.pumpAndSettle();
    expect(find.text('Identifiant de ton compte'), findsOneWidget, reason: 'fondateur, 12 décembre : chacun voit son identifiant');
    expect(find.text(displayAccountId(s.client!.accountId)), findsOneWidget, reason: 'entier, pour l’envoyer sans erreur');
    expect(find.widgetWithText(TextButton, 'Copier'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'la fenêtre tient sur 360 px');
  });

  testWidgets('fondateur, 12 décembre : un agent sans équipe trouve aussi « Mon identifiant » dans le menu de son compte',
      (tester) async {
    final s = await session(tester, ['ASSISTANCE'], (server) {
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, []));
    });
    await show(tester, s, const Size(360, 740));
    await tester.tap(find.byTooltip('Mon compte'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mon identifiant'));
    await tester.pumpAndSettle();
    expect(find.text(displayAccountId(s.client!.accountId)), findsOneWidget);
    expect(find.textContaining('Ce n’est pas un mot de passe'), findsOneWidget, reason: 'l’agent sait qu’il peut l’envoyer sans risque');
  });

  testWidgets('tableau de bord du fondateur : l’activité du jour, comparée à hier et à la semaine, et le thème sombre à changer', (tester) async {
    final s = await session(tester, ['HABILITATIONS', 'STATISTICS', 'TEAM'], (server) {
      server.on('GET /api/v1/admin/statistics', (_) => g.json(200, st.statistics(7)));
      server.on('GET /api/v1/admin/team', (_) => g.json(200, {'members': [], 'invitations': []}));
    });
    addTearDown(() { adminDarkMode.value = true; AdminColors.dark = true; });
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(WakaAdminApp(session: s));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.text('Activité'), findsOneWidget);
    // The period labels are shared by all four lines. Verify each value on its own row.
    final rides = find.bySemanticsLabel('Courses terminées, aujourd’hui 10, hier 5, 7 jours 31');
    expect(rides, findsOneWidget);
    for (final value in ['Courses terminées', '↑ 10', '5', '31']) {
      expect(find.descendant(of: rides, matching: find.text(value)), findsOneWidget);
    }
    final active = find.bySemanticsLabel('Clients actifs, aujourd’hui 4, hier 2');
    expect(active, findsOneWidget);
    expect(find.descendant(of: active, matching: find.text('–')), findsOneWidget,
        reason: 'les clients actifs de plusieurs jours ne se cumulent pas');
    expect(find.text('Connectés (30 derniers jours)'), findsNothing, reason: 'sans CONNECTION_ZONES, pas de lecture des connectés');
    expect(tester.takeException(), isNull);
    expect(adminDarkMode.value, isTrue, reason: 'sombre par défaut (fondateur, 10 décembre)');
    await tester.tap(find.byTooltip('Passer en thème clair'));
    await tester.pumpAndSettle();
    expect(adminDarkMode.value, isFalse);
    expect(find.byTooltip('Passer en thème sombre'), findsOneWidget, reason: 'tout l’écran est reconstruit, les couleurs aussi');
    expect(Theme.of(tester.element(find.text('Activité'))).brightness, Brightness.light);
  });

  testWidgets('ordinateur : les rubriques groupées, la file et la ligne ouverte à côté', (tester) async {
    final s = await session(tester, ['ASSISTANCE', 'PRIVACY'], (server) {
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [incident('behaviour', 'contested', const Duration(hours: 2))]));
      server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/privacy-requests', (_) => g.json(200, []));
    });
    await show(tester, s, const Size(1440, 900));
    await tester.tap(find.text('Rubriques'));
    await tester.pumpAndSettle();
    expect(find.text('Opérations'), findsOneWidget);
    expect(find.text('Argent'), findsNothing, reason: 'rubrique réservée aux agents autorisés');
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    final row = find.text('Comportement signalé');
    expect(row.hitTestable(), findsOneWidget);
    final initial = tester.getTopLeft(row).dx;
    expect(initial, greaterThan(200), reason: 'la file est centrée avant l’ouverture d’un dossier');
    await tester.tap(find.text('Comportement signalé'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.text('Incidents'), findsOneWidget, reason: 'l’assistance s’ouvre à droite de la file');
    expect(row.hitTestable(), findsOneWidget, reason: 'la file reste visible');
    expect(tester.getTopLeft(row).dx, lessThan(initial));
    expect(tester.getTopLeft(find.text('Incidents')).dx, greaterThan(tester.getTopRight(row).dx));
  });

  testWidgets('une rubrique déjà ouverte revient aussitôt, sans relire le serveur, et des lignes grises à la première lecture', (tester) async {
    var reads = 0;
    final s = await session(tester, ['ASSISTANCE', 'PRIVACY'], (server) {
      server.on('GET /api/v1/admin/incidents', (_) { reads++; return g.json(200, [incident('behaviour', 'open', const Duration(hours: 2))]); });
      server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/privacy-requests', (_) => g.json(200, []));
    });
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Workspace(session: s)));
    expect(find.byType(LoadingRows), findsOneWidget, reason: 'la forme de la liste, pas une page vide');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.byType(LoadingRows), findsNothing);

    Future<void> go(String label) async {
      await tester.tap(find.text(label).first);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pumpAndSettle();
    }
    final boardOnly = reads;
    await go('Assistance');
    final afterFirstVisit = reads;
    expect(afterFirstVisit, greaterThan(boardOnly), reason: 'la première visite lit l’assistance');
    await go('Données personnelles');
    await go('Assistance');
    expect(reads, afterFirstVisit, reason: 'revenue dans la minute : ce qui était lu reste affiché');
    expect(find.text('Incidents'), findsOneWidget, reason: 'la page d’assistance est de nouveau à l’écran');
  });
}
