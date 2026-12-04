import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/pages.dart';
import 'package:waka_admin/src/shell.dart' show phoneOrder, sectionsFor;
import 'package:waka_admin/src/tasks.dart';

import 'governance_test.dart' as g;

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
    expect(all.first, AdminSection.today, reason: 'le fondateur commence par « Aujourd’hui »');
    expect(phoneOrder(all).take(3), [AdminSection.today, AdminSection.tasks, AdminSection.team]);

    final (_, examiner, _) = await g.ready(['ADMISSION']);
    expect(sectionsFor(examiner), [AdminSection.applications], reason: 'un seul travail : pas de « À traiter » en double');

    final (_, service, _) = await g.ready(['ASSISTANCE', 'TEAM']);
    expect(sectionsFor(service), [AdminSection.assistance, AdminSection.team]);

    final (_, both, _) = await g.ready(['ADMISSION', 'ASSISTANCE']);
    expect(sectionsFor(both).first, AdminSection.tasks, reason: 'deux travaux : la file commune d’abord');
    expect(sectionsFor(both), isNot(contains(AdminSection.grants)), reason: 'jamais les accès sans HABILITATIONS');
  });

  testWidgets('« À traiter » : la sécurité et l’ancien d’abord, avec des mots, pas seulement des couleurs', (tester) async {
    final s = await session(tester, ['ADMISSION', 'ASSISTANCE'], (server) {
      server.on('GET /api/v1/admin/work-items', (_) => g.json(200,
          [application('private', const Duration(hours: 3)), application('taxi', const Duration(days: 3))]));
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

  testWidgets('une source en panne n’efface pas les autres et le dit', (tester) async {
    final s = await session(tester, ['ADMISSION', 'FINANCE'], (server) {
      server.on('GET /api/v1/admin/work-items', (_) => g.json(200, [application('taxi', const Duration(hours: 30))]));
      server.on('GET /api/v1/admin/finance/cases', (_) => g.problem(503, 'UNAVAILABLE'));
    });
    final board = TaskBoard(s);
    await tester.runAsync(board.load);
    expect(board.tasks!.single.urgency, Urgency.soon, reason: 'plus d’un jour : orange');
    expect(board.problems.single, startsWith('Argent : '));
    board.dispose();
  });

  testWidgets('téléphone : le fondateur arrive sur « Aujourd’hui », quatre onglets, le reste sous « Plus »', (tester) async {
    final s = await session(tester, ['ADMISSION', 'ASSISTANCE', 'FINANCE', 'AUDIT', 'HABILITATIONS', 'PRIVACY', 'TEAM'], (server) {
      server.on('GET /api/v1/admin/work-items', (_) => g.json(200, [application('taxi', const Duration(days: 2))]));
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/finance/cases', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/privacy-requests', (_) => g.json(200, []));
    });
    await show(tester, s, const Size(360, 740));
    expect(find.text('Bonjour'), findsOneWidget);
    expect(find.textContaining('1 chose attend, dont 1 urgente'), findsOneWidget);
    expect(find.byType(NavigationDestination), findsNWidgets(4));
    expect(find.text('Plus'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'rien ne déborde sur un Android de 360 px');
    await tester.tap(find.text('Plus'));
    await tester.pumpAndSettle();
    expect(find.text('Journal'), findsOneWidget);
    expect(find.text('Se déconnecter'), findsOneWidget);
  });

  testWidgets('ordinateur : la barre latérale groupée, la file et la ligne ouverte à côté', (tester) async {
    final s = await session(tester, ['ASSISTANCE', 'PRIVACY'], (server) {
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [incident('behaviour', 'contested', const Duration(hours: 2))]));
      server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/privacy-requests', (_) => g.json(200, []));
    });
    await show(tester, s, const Size(1440, 900));
    expect(find.text('Opérations'), findsOneWidget);
    expect(find.text('Choisis une ligne pour la traiter ici.'), findsOneWidget);
    await tester.tap(find.text('Comportement signalé'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(find.text('Incidents'), findsOneWidget, reason: 'l’assistance s’ouvre à droite de la file');
    expect(find.text('Comportement signalé'), findsOneWidget, reason: 'la file reste visible');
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
