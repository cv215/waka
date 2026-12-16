import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/pages.dart';

import 'governance_test.dart' as g;

/// The candidate's own view of a file, as GET /api/v1/me/driver-application answers.
Map<String, Object?> own(String state, {String category = 'private'}) => {
  'applicationId': g.id(), 'accountId': g.id(), 'requestedCategory': category, 'state': state, 'version': 3,
  'vehicleFields': {'make': 'Toyota'}, 'missingVehicleFields': <String>[], 'createdAt': '2026-12-15T22:40:00Z',
  'updatedAt': '2026-12-15T23:03:17Z', 'serverTime': '2026-12-15T23:10:00Z', 'idempotentReplay': false,
};

const notice = Key('own-application-waiting');

/// Founder, 16 December 2026: « ça n'affiche pas la candidature dans mon espace admin ». Nobody examines his own file:
/// the queue keeps hiding it, but says that it waits and who may decide it.
void main() {
  Future<g.Server> open(WidgetTester tester, {List<String> functions = const ['ADMISSION'], void Function(g.Server)? routes,
      List<Object?> queue = const []}) async {
    final (server, session, _) = (await tester.runAsync(() => g.ready(functions)))!;
    server.on('GET /api/v1/admin/work-items', (_) => g.json(200, {'items': queue, 'next': null}));
    routes?.call(server);
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: QueuePage(session: session))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    return server;
  }

  Future<void> reach(WidgetTester tester, Finder finder) =>
      tester.scrollUntilVisible(finder, 120, scrollable: find.byType(Scrollable).first);

  testWidgets('son propre dossier envoyé : dit en attente, confié à un autre examinateur, sans pouvoir l’ouvrir', (tester) async {
    final server = await open(tester, routes: (s) => s.on('GET /api/v1/me/driver-application', (_) => g.json(200, own('submitted'))));
    expect(find.byKey(notice), findsOneWidget);
    expect(find.text('Ton dossier est en attente'), findsOneWidget);
    expect(find.textContaining('un autre membre de l’équipe'), findsOneWidget);
    expect(tester.widget<ListTile>(find.descendant(of: find.byKey(notice), matching: find.byType(ListTile))).onTap, isNull,
        reason: 'personne n’examine son propre dossier');
    await reach(tester, find.text('Aucun autre dossier en attente.'));
    expect(find.text('Aucun dossier en attente.'), findsNothing, reason: 'ce serait faux : le sien attend');
    final request = server.requests.singleWhere((r) => r.url.path == '/api/v1/me/driver-application');
    expect(request.headers.containsKey('X-Waka-Admin-Session'), isFalse, reason: 'sa propre vue de candidat, sans droit d’administration');
    expect(tester.takeException(), isNull);
  });

  testWidgets('le fondateur voit le sien, l’ouvre et le retrouve marqué dans la file', (tester) async {
    final file = own('submitted');
    final app = file['applicationId'] as String;
    final server = await open(tester, functions: ['ADMISSION', 'HABILITATIONS'],
        routes: (s) => s
          ..on('GET /api/v1/me/driver-application', (_) => g.json(200, file))
          ..on('GET /api/v1/admin/driver-applications/$app', (_) => g.problem(503, 'UNAVAILABLE')),
        queue: [{'applicationId': app, 'requestedCategory': 'private', 'version': 1, 'submittedAt': '2026-12-15T23:27:00Z'}]);
    expect(find.text('Ton propre dossier'), findsOneWidget);
    expect(find.textContaining('n’apparaît jamais ici'), findsNothing);
    await reach(tester, find.text('Ton dossier voiture personnelle'));
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(notice));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(server.requests.where((r) => r.url.path == '/api/v1/admin/driver-applications/$app'), hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('un brouillon, un dossier à corriger ou approuvé n’attend personne : aucun message', (tester) async {
    for (final state in ['draft', 'correction_requested', 'approved']) {
      await open(tester, routes: (s) => s.on('GET /api/v1/me/driver-application', (_) => g.json(200, own(state))));
      expect(find.byKey(notice), findsNothing, reason: state);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('aucun dossier, panne ou réponse illisible : la file s’affiche comme avant, sans erreur', (tester) async {
    for (final answer in [
      () => g.problem(404, 'RESOURCE_NOT_FOUND'),
      () => g.problem(503, 'UNAVAILABLE'),
      () => g.json(200, {'state': 'submitted'}),
      () => g.json(200, own('submitted', category: 'camion')),
    ]) {
      await open(tester, routes: (s) => s.on('GET /api/v1/me/driver-application', (_) => answer()), queue: [
        {'applicationId': g.id(), 'requestedCategory': 'taxi', 'version': 1, 'submittedAt': '2026-12-14T10:00:00Z'},
      ]);
      expect(find.byKey(notice), findsNothing);
      await reach(tester, find.text('Dossier taxi'));
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('sans la fonction ADMISSION, rien n’est demandé', (tester) async {
    final server = await open(tester, functions: ['ASSISTANCE'],
        routes: (s) => s.on('GET /api/v1/me/driver-application', (_) => g.json(200, own('submitted'))));
    expect(server.requests.where((r) => r.url.path == '/api/v1/me/driver-application'), isEmpty);
    expect(find.byKey(notice), findsNothing);
  });
}
