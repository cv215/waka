import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/statistics_page.dart';

import 'governance_test.dart' as g;

/// A narrow no-break space, as French groups thousands.
final nb = String.fromCharCode(0x202f);

String _date(DateTime d) => d.toIso8601String().substring(0, 10);

/// The server's answer for [days] days ending on Saturday 5 December 2026: counts only.
Map<String, Object?> statistics(int days) {
  final to = DateTime.utc(2026, 12, 5), from = to.subtract(Duration(days: days - 1));
  final series = [
    for (var i = 0; i < days; i++) <String, Object?>{
      'day': _date(from.add(Duration(days: i))),
      'newAccounts': (i * 3 + 1) % 7,
      'ridesFinished': (i * 5 + 2) % 11,
      'voyageSeatsBoarded': i % 4,
      'activeClients': (i * 2 + 1) % 9,
    },
  ];
  int sum(String field) => series.fold(0, (total, d) => total + (d[field] as int));
  return {
    'days': days, 'from': _date(from), 'to': _date(to),
    'totals': <String, Object?>{'newAccounts': sum('newAccounts'), 'newDriverApplications': 12, 'approvedDrivers': 5,
      'ridesFinished': sum('ridesFinished'), 'voyageSeatsBoarded': sum('voyageSeatsBoarded'), 'activeClients': 1250,
      'referralLinks': 9, 'offersUsed': 31, 'ridesCancelled': 4, 'ridesClientAbsent': 1},
    'series': series,
    'baselines': <Object?>[],
  };
}

void main() {
  test('statistiques : lecture stricte, des comptes seulement, un jour par barre sans trou', () {
    final view = StatisticsView.parse(statistics(30), days: 30);
    expect(view.series, hasLength(30));
    expect(view.from, DateTime.utc(2026, 11, 6));
    expect(view.totals['activeClients'], 1250);
    expect(view.series.last.counts['newAccounts'], (29 * 3 + 1) % 7);
    Map<String, Object?> changed(void Function(Map<String, Object?> m) change) {
      final m = statistics(30);
      change(m);
      return m;
    }
    for (final (reason, bad) in <(String, Map<String, Object?>)>[
      ('autre période que celle demandée', statistics(7)),
      ('une donnée personnelle en plus', changed((m) => (m['totals'] as Map)['phone'] = '+237690000001')),
      ('un nom dans une journée', changed((m) => ((m['series'] as List)[3] as Map)['driverName'] = 'Christian Ndzana')),
      ('un champ inconnu en tête', changed((m) => m['accounts'] = [])),
      ('un jour manquant', changed((m) => (m['series'] as List).removeLast())),
      ('un trou dans les jours', changed((m) => ((m['series'] as List)[3] as Map)['day'] = '2026-11-20')),
      ('un compte négatif', changed((m) => ((m['series'] as List)[0] as Map)['ridesFinished'] = -1)),
      ('un compte non entier', changed((m) => (m['totals'] as Map)['offersUsed'] = 2.5)),
      ('une fin incohérente', changed((m) => m['to'] = '2026-12-06')),
    ]) {
      expect(() => StatisticsView.parse(bad, days: 30), throwsA(isA<ResponseShapeError>()), reason: reason);
    }
    final fortnight = statistics(14);
    expect(() => StatisticsView.parse(fortnight, days: 14), throwsA(isA<ResponseShapeError>()), reason: '7, 30 ou 90 jours seulement');
    expect(grouped(1250), '1${nb}250');
    expect(periodLabel(DateTime.utc(2026, 12, 1), DateTime.utc(2026, 12, 5)), 'Du 1er décembre au 5 décembre 2026');
  });

  test('statistiques : les appels Google sont lus strictement, et un serveur plus ancien sans eux reste lisible', () {
    final m = statistics(30);
    m['maps'] = <String, Object?>{'placeSuggest': 40, 'placeDetails': 12, 'placeRefused': 0, 'routeQuote': 15, 'routeTime': 30,
      'routePath': 9, 'routeRefused': 2};
    final view = StatisticsView.parse(m, days: 30);
    expect(view.maps['routeTime'], 30);
    expect(StatisticsView.parse(statistics(30), days: 30).maps, isEmpty, reason: 'avant la mise à jour du serveur');
    (m['maps'] as Map)['query'] = 'Mokolo';
    expect(() => StatisticsView.parse(m, days: 30), throwsA(isA<ResponseShapeError>()), reason: 'jamais une recherche, des comptes seulement');
    (m['maps'] as Map).remove('query');
    (m['maps'] as Map)['routeTime'] = -1;
    expect(() => StatisticsView.parse(m, days: 30), throwsA(isA<ResponseShapeError>()));
  });

  testWidgets('statistiques : le coût Google par course terminée, sur un Android de 360 px', (tester) async {
    tester.view.physicalSize = const Size(360, 3200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['STATISTICS'])))!;
    final answer = statistics(30);
    final rides = (answer['totals'] as Map)['ridesFinished'] as int;
    answer['maps'] = <String, Object?>{'placeSuggest': 40, 'placeDetails': 12, 'placeRefused': 1, 'routeQuote': 15,
      'routeTime': rides * 2, 'routePath': rides, 'routeRefused': 2};
    server.on('GET /api/v1/admin/statistics', (_) => g.json(200, answer));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: StatisticsPage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Appels Google (cartes)'), findsOneWidget);
    expect(find.text(grouped(15 + rides * 3)), findsOneWidget, reason: 'tous les itinéraires');
    expect(find.text((((15 + rides * 3) / rides)).toStringAsFixed(1).replaceAll('.', ',')), findsOneWidget, reason: 'par course terminée');
    expect(find.text('52'), findsOneWidget, reason: 'adresses : recherches et choix');
    expect(find.text('3'), findsOneWidget, reason: 'refusés : plafond du jour');
    expect(tester.takeException(), isNull, reason: 'rien ne déborde');
  });

  testWidgets('statistiques : une autre période n’est jamais demandée au serveur', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['STATISTICS'])))!;
    await tester.runAsync(() => expectLater(s.api.statistics(s.client!, s.clientRef, s.admin!, 14),
        throwsA(isA<ApiProblem>().having((p) => p.status, 'status', 400))));
    expect(server.requests.where((r) => r.url.path == '/api/v1/admin/statistics'), isEmpty);
  });

  testWidgets('statistiques : tuiles, trois graphiques par jour, une barre lue au toucher, puis 7 jours', (tester) async {
    tester.view.physicalSize = const Size(360, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['STATISTICS'])))!;
    server.on('GET /api/v1/admin/statistics', (_) => g.json(200, statistics(30)));
    server.on('GET /api/v1/admin/statistics', (_) => g.json(200, statistics(7)));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: StatisticsPage(session: s))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();

    expect(server.requests.lastWhere((r) => r.url.path == '/api/v1/admin/statistics').url.queryParameters, {'days': '30'}, reason: '30 jours au départ');
    expect(find.text('Du 6 novembre au 5 décembre 2026'), findsOneWidget);
    expect(find.text('Clients actifs'), findsOneWidget);
    expect(find.text('1${nb}250'), findsOneWidget, reason: 'les milliers séparés comme en français');
    expect(find.text('Parrainages'), findsOneWidget);
    for (final title in ['Nouveaux comptes par jour', 'Courses terminées par jour', 'Clients actifs par jour']) {
      expect(find.text(title), findsOneWidget);
    }
    expect(find.text('Plus haut : 6 nouveaux comptes le 10 novembre'), findsOneWidget, reason: 'sans pointer, le jour le plus haut');

    final chart = find.byKey(const ValueKey('daily-bars')).first;
    await tester.tapAt(tester.getBottomRight(chart) - const Offset(2, 2));
    await tester.pump();
    expect(find.text('Samedi 5 décembre : 4 nouveaux comptes'), findsOneWidget, reason: 'la dernière barre est aujourd’hui');

    await tester.tap(find.text('Voir les chiffres jour par jour'));
    await tester.pumpAndSettle();
    expect(find.text('Comptes'), findsOneWidget);
    expect(find.text('6 nov.'), findsWidgets, reason: 'chaque jour a sa ligne, en plus de l’axe');

    await tester.tap(find.text('7 jours'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(server.requests.lastWhere((r) => r.url.path == '/api/v1/admin/statistics').url.queryParameters, {'days': '7'});
    expect(find.text('Du 29 novembre au 5 décembre 2026'), findsOneWidget);
    expect(find.text('6 nov.'), findsNothing, reason: 'tout ce qui est en dessous suit la période choisie');
    expect(tester.takeException(), isNull, reason: 'rien ne déborde sur un Android de 360 px');
  });
}
