import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/statistics_page.dart';
import 'package:waka_admin/src/statistics_reset.dart';
import 'package:waka_admin/src/team_page.dart';
import 'package:waka_admin/src/zones_page.dart';

import 'connection_zones_test.dart' as cz;
import 'email_budget_test.dart' as eb;
import 'team_fixtures.dart' as f;
import 'governance_test.dart' as g;
import 'statistics_test.dart' as st;

const _reset = '/api/v1/admin/statistics/baselines';

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

/// Founder, 13 December 2026: « mettre à 0 certaines statistiques », buttons for the founder and the members he chose.
void main() {
  test('remise à zéro : lecture stricte des catégories remises à zéro', () {
    final m = st.statistics(30);
    m['baselines'] = [{'category': 'RIDES', 'countFrom': '2026-12-13T09:05:00Z'}];
    expect(StatisticsView.parse(m, days: 30).baselines, {'RIDES': DateTime.utc(2026, 12, 13, 9, 5)});
    for (final (reason, bad) in <(String, Object?)>[
      ('catégorie inconnue', [{'category': 'PAYMENTS', 'countFrom': '2026-12-13T09:05:00Z'}]),
      ('la carte a sa propre page', [{'category': 'CONNECTIONS', 'countFrom': '2026-12-13T09:05:00Z'}]),
      ('sans date', [{'category': 'RIDES', 'countFrom': null}]),
      ('deux fois la même', [{'category': 'RIDES', 'countFrom': '2026-12-13T09:05:00Z'}, {'category': 'RIDES', 'countFrom': '2026-12-13T09:06:00Z'}]),
      ('un nom à côté', [{'category': 'RIDES', 'countFrom': '2026-12-13T09:05:00Z', 'by': 'Paul Etoa'}]),
      ('pas une liste', {'RIDES': '2026-12-13T09:05:00Z'}),
    ]) {
      expect(() => StatisticsView.parse({...m, 'baselines': bad}, days: 30), throwsA(isA<ResponseShapeError>()), reason: reason);
    }
    final noBaselines = st.statistics(30)..remove('baselines');
    expect(() => StatisticsView.parse(noBaselines, days: 30), throwsA(isA<ResponseShapeError>()));
    expect(doualaMoment(DateTime.utc(2026, 12, 13, 9, 5)), '13 décembre 2026 à 10 h 05', reason: 'heure de Douala');
    expect(cancellationShare({'ridesFinished': 6, 'ridesCancelled': 3, 'ridesClientAbsent': 1}), '40 %');
    expect(cancellationShare({'ridesFinished': 2, 'ridesCancelled': 1, 'ridesClientAbsent': 0}), '33,3 %');
    expect(cancellationShare({'ridesFinished': 0, 'ridesCancelled': 0, 'ridesClientAbsent': 0}), '–');
  });

  testWidgets('remise à zéro : aucun bouton sans l’accès, même pour un responsable statistiques', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['STATISTICS', 'PROMOTIONS', 'TEAM'])))!;
    final answer = st.statistics(30)..['baselines'] = [{'category': 'RIDES', 'countFrom': '2026-12-13T09:05:00Z'}];
    server.on('GET /api/v1/admin/statistics', (_) => g.json(200, answer));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: StatisticsPage(session: s))));
    await _settle(tester);
    expect(find.byKey(const Key('reset-statistics')), findsNothing);
    // Everybody is told the figures count from a reset, so a zero is never taken for a fall; only holders may undo it.
    expect(find.text('Courses en ville : compté depuis le 13 décembre 2026 à 10 h 05'), findsOneWidget);
    expect(find.byKey(const Key('restore-RIDES')), findsNothing);
    expect(find.text('Courses annulées'), findsOneWidget);
    expect(find.text('Client absent'), findsOneWidget);
  });

  testWidgets('remise à zéro : choisir, lire ce qui repart de zéro, confirmer, puis revenir aux chiffres complets', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['STATISTICS', 'STATISTICS_RESET'])))!;
    final reset = st.statistics(30)..['baselines'] = [{'category': 'RIDES', 'countFrom': '2026-12-13T09:05:00Z'}];
    server.on('GET /api/v1/admin/statistics', (_) => g.json(200, st.statistics(30)));
    server.on('GET /api/v1/admin/statistics', (_) => g.json(200, reset));
    server.on('GET /api/v1/admin/statistics', (_) => g.json(200, st.statistics(30)));
    server.on('POST $_reset', (_) => g.json(200, {'category': 'RIDES', 'countFrom': '2026-12-13T09:05:00Z'}));
    server.on('POST $_reset', (_) => g.json(200, {'category': 'RIDES', 'countFrom': null}));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: StatisticsPage(session: s))));
    await _settle(tester);

    await tester.tap(find.byKey(const Key('reset-statistics')));
    await tester.pumpAndSettle();
    expect(find.text('Que remettre à zéro ?'), findsOneWidget);
    expect(find.byKey(const Key('reset-CONNECTIONS')), findsNothing, reason: 'la carte se remet à zéro depuis sa page');
    await tester.tap(find.byKey(const Key('reset-RIDES')));
    await tester.pumpAndSettle();
    expect(find.text('Remettre « Courses en ville » à zéro ?'), findsOneWidget);
    expect(find.textContaining('Aucune course ni aucun paiement n’est effacé.'), findsOneWidget);
    expect(find.text('Ton nom, l’heure et la catégorie sont inscrits au journal.'), findsOneWidget);
    // Cancelled: nothing is sent.
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(server.requests.where((r) => r.url.path == _reset), isEmpty);

    await tester.tap(find.byKey(const Key('reset-statistics')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reset-RIDES')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reset-confirm')));
    await _settle(tester);
    final sent = server.requests.lastWhere((r) => r.url.path == _reset);
    expect(jsonDecode(sent.body), {'category': 'RIDES', 'action': 'reset'});
    expect(sent.headers['X-Waka-Admin-Session'], g.adminToken);
    expect(find.text('« Courses en ville » est compté depuis le 13 décembre 2026 à 10 h 05.'), findsOneWidget);
    expect(find.text('Courses en ville : compté depuis le 13 décembre 2026 à 10 h 05'), findsOneWidget, reason: 'relu tout de suite');

    await tester.tap(find.byKey(const Key('restore-RIDES')));
    await tester.pumpAndSettle();
    expect(find.text('Revenir aux chiffres complets ?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('reset-confirm')));
    await _settle(tester);
    expect(jsonDecode(server.requests.lastWhere((r) => r.url.path == _reset).body), {'category': 'RIDES', 'action': 'restore'});
    expect(find.text('« Courses en ville » est revenu aux chiffres complets.'), findsOneWidget);
    expect(find.byKey(const Key('restore-RIDES')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('remise à zéro : un refus du serveur est dit en français, sur un téléphone de 360 px', (tester) async {
    tester.view.physicalSize = const Size(360, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['STATISTICS', 'STATISTICS_RESET'])))!;
    server.on('GET /api/v1/admin/statistics', (_) => g.json(200, st.statistics(30)));
    server.on('POST $_reset', (_) => g.problem(403, 'ACTION_NOT_ALLOWED'));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: StatisticsPage(session: s))));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('reset-statistics')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reset-MAPS')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('reset-confirm')));
    await _settle(tester);
    expect(find.text('Tu n’as pas, ou plus, l’accès « Remise à zéro des statistiques ». Demande-le au fondateur.'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'rien ne déborde');
  });

  testWidgets('carte : remise à zéro par son propre bouton, l’avertissement, puis retour aux chiffres complets', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['CONNECTION_ZONES', 'STATISTICS_RESET'])))!;
    server.on('GET ${'/api/v1/admin/statistics/zones'}', (_) => g.json(200, cz.zones()));
    server.on('GET ${'/api/v1/admin/statistics/zones'}', (_) => g.json(200, {...cz.zones(), 'countFrom': '2026-12-13T09:05:00Z'}));
    server.on('POST $_reset', (_) => g.json(200, {'category': 'CONNECTIONS', 'countFrom': '2026-12-13T09:05:00Z'}));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: ZonesPage(session: s))));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('reset-map')));
    await tester.pumpAndSettle();
    expect(find.text('Remettre « Carte des connexions » à zéro ?'), findsOneWidget);
    expect(find.textContaining('Aucune ville et aucun compte ne sont effacés.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('reset-confirm')));
    // The map is read again once the server's 5 seconds between readings have passed.
    await _settle(tester);
    await tester.pump(const Duration(seconds: 6));
    await _settle(tester);
    expect(jsonDecode(server.requests.lastWhere((r) => r.url.path == _reset).body), {'category': 'CONNECTIONS', 'action': 'reset'});
    expect(find.text('Carte des connexions : compté depuis le 13 décembre 2026 à 10 h 05'), findsOneWidget);
    expect(find.byKey(const Key('restore-CONNECTIONS')), findsOneWidget);
    expect(find.byKey(const Key('reset-map')), findsNothing, reason: 'déjà remise à zéro : on revient aux chiffres complets');
    expect(tester.takeException(), isNull);
  });

  testWidgets('carte : sans l’accès, aucun bouton', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['CONNECTION_ZONES'])))!;
    server.on('GET ${'/api/v1/admin/statistics/zones'}', (_) => g.json(200, {...cz.zones(), 'countFrom': '2026-12-13T09:05:00Z'}));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: ZonesPage(session: s))));
    await _settle(tester);
    expect(find.byKey(const Key('reset-map')), findsNothing);
    expect(find.byKey(const Key('restore-CONNECTIONS')), findsNothing);
    expect(find.text('Carte des connexions : compté depuis le 13 décembre 2026 à 10 h 05'), findsOneWidget);
  });

  testWidgets('équipe : le fondateur confie la remise à zéro depuis la fiche, après confirmation', (tester) async {
    final (server, s, own) = (await tester.runAsync(() => g.ready(['HABILITATIONS', 'TEAM'])))!;
    final bruno = g.id();
    server.on('GET /api/v1/admin/team', (_) => g.json(200, f.team([
      f.member('SUPER_ADMIN', null, accountId: own, you: true),
      f.member('MARKETING', 'MEMBRE', accountId: bruno, email: 'bruno.mbarga@gmail.com', manageable: true, accesses: [f.access('STATISTICS')]),
    ], giveable: f.everyGiveable)));
    server.on('GET /api/v1/admin/grants', (_) => g.json(200, <Object?>[]));
    server.on('POST /api/v1/admin/grants', (_) => g.json(201, g.grantJson(bruno, 'STATISTICS_RESET')));
    await eb.phone(tester, TeamPage(session: s));
    await eb.openCard(tester, bruno);
    final tile = find.byKey(const ValueKey('access-STATISTICS_RESET'));
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(tile).value, isFalse);
    expect(find.text('Remise à zéro des statistiques'), findsOneWidget);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer'));
    await eb.settle(tester);
    expect(find.text('Gagne : Remise à zéro des statistiques.'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer').last);
    await eb.settle(tester);
    final given = server.requests.lastWhere((r) => r.method == 'POST' && r.url.path == '/api/v1/admin/grants');
    expect(jsonDecode(given.body), {'accountId': bruno, 'function': 'STATISTICS_RESET', 'reasonCode': 'NOUVELLE_MISSION'});
    expect(tester.takeException(), isNull, reason: 'rien ne déborde sur un Android de 360 px');
  });

  testWidgets('équipe : un responsable d’équipe ne voit pas l’interrupteur', (tester) async {
    final (server, s, own) = (await tester.runAsync(() => g.ready(['TEAM', 'STATISTICS', 'STATISTICS_RESET'])))!;
    final bruno = g.id();
    server.on('GET /api/v1/admin/team', (_) => g.json(200, f.team([
      f.member('MARKETING', 'CHEF', accountId: own, email: 'paul.etoa@gmail.com', you: true),
      f.member('MARKETING', 'MEMBRE', accountId: bruno, email: 'bruno.mbarga@gmail.com', manageable: true),
    ])));
    await eb.phone(tester, TeamPage(session: s));
    await eb.openCard(tester, bruno);
    expect(find.byKey(const ValueKey('access-STATISTICS_RESET')), findsNothing, reason: 'même s’il détient l’accès, il ne le donne pas');
    expect(server.requests.where((r) => r.url.path == '/api/v1/admin/grants'), isEmpty);
  });

  test('remise à zéro : les appels Google comptent à partir du lendemain, à l’heure de Douala', () {
    // 23 h 30 à Douala le 31 décembre (22 h 30 UTC) : le jour suivant est le 1er janvier.
    expect(countedSince('MAPS', DateTime.utc(2026, 12, 31, 22, 30)), 'à partir du 1er janvier 2027');
    expect(countedSince('RIDES', DateTime.utc(2026, 12, 13, 9, 5)), 'depuis le 13 décembre 2026 à 10 h 05');
  });

  test('remise à zéro : le client refuse une catégorie inconnue sans rien envoyer', () async {
    final (server, s, _) = await g.ready(['STATISTICS', 'STATISTICS_RESET']);
    await expectLater(s.api.changeStatisticsBaseline(s.client!, s.clientRef, s.admin!, 'PAYMENTS', reset: true),
        throwsA(isA<ApiProblem>().having((p) => p.status, 'status', 400)));
    expect(server.requests.where((r) => r.url.path == _reset), isEmpty);
    server.on('POST $_reset', (_) => g.json(200, {'category': 'OFFERS', 'countFrom': '2026-12-13T09:05:00Z'}));
    await expectLater(s.api.changeStatisticsBaseline(s.client!, s.clientRef, s.admin!, 'RIDES', reset: true),
        throwsA(isA<ResponseShapeError>()), reason: 'la réponse doit porter sur la catégorie demandée');
  });
}
