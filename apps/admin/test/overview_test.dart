import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/overview_models.dart';
import 'package:waka_admin/src/pages.dart';
import 'package:waka_admin/src/shell.dart' show sectionsFor;
import 'package:waka_admin/src/statistics_page.dart' show DailyBars;
import 'package:waka_admin/src/tasks.dart';

import 'governance_test.dart' as g;
import 'staff_notices_test.dart' show realTypeface;
import 'workspace_test.dart' as w;

const route = 'GET /api/v1/admin/overview';
String _day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
Map<String, Object?> _count(int now, int? before) => {'now': now, 'before': before};

/// The server's answer on 26 December 2026. The bars carry the whole figure on the last day but one, so the sums hold.
Map<String, Object?> overview(String period, {bool people = true, bool money = true, bool compared = true, String? openedOn = '2024-11-19',
    List<Map<String, Object?>> baselines = const [], int newAccounts = 50, int received = 214500, int own = 45230, int kept = 84745}) {
  final (bars, from) = switch (period) {
    '7d' => (7, DateTime.utc(2026, 12, 20)), '30d' => (30, DateTime.utc(2026, 11, 27)), _ => (12, DateTime.utc(2026, 1)),
  };
  DateTime bar(int i) => period == '1y' ? DateTime.utc(2026, 1 + i) : from.add(Duration(days: i));
  int at(int i, int all) => i == bars - 2 ? all : 0;
  int? old(int n) => compared ? n : null;
  final flows = {'count': 63, 'xaf': received, 'countBefore': old(58), 'xafBefore': old(194500)};
  return {
    'period': period, 'from': _day(from), 'to': '2026-12-26',
    'beforeFrom': switch (period) { '7d' => '2026-12-13', '30d' => '2026-10-28', _ => '2025-01-01' },
    'beforeTo': switch (period) { '7d' => '2026-12-19', '30d' => '2026-11-26', _ => '2025-12-26' }, 'openedOn': openedOn,
    'people': !people ? null : {
      'accounts': 1350, 'clients': 1291, 'drivers': 59, 'openedApp': 412, 'away': 140,
      'newAccounts': _count(newAccounts, old(38)), 'closedAccounts': _count(2, old(1)), 'ridesFinished': _count(101, old(120)),
      'ridesFailed': _count(9, old(12)), 'voyageSeatsBoarded': _count(5, old(5)), 'baselines': baselines,
      'series': [for (var i = 0; i < bars; i++) {'day': _day(bar(i)), 'newAccounts': at(i, newAccounts), 'closedAccounts': at(i, 2),
        'ridesFinished': at(i, 101), 'voyageSeatsBoarded': at(i, 5)}],
    },
    'money': !money ? null : {
      'ownXaf': own, 'keptForPeopleXaf': kept, 'expectedAtProviderXaf': own + kept, 'earnedXaf': _count(12300, old(-400)),
      'received': flows, 'sent': {'count': 12, 'xaf': 40000, 'countBefore': old(9), 'xafBefore': old(31000)},
      'series': [for (var i = 0; i < bars; i++) {'day': _day(bar(i)), 'receivedCount': at(i, 63), 'receivedXaf': at(i, received)}],
    },
  };
}

const _founder = ['HABILITATIONS', 'ADMISSION', 'STATISTICS', 'FINANCE'];

void _work(g.Server server) {
  server.on('GET /api/v1/admin/work-items', (_) => g.json(200, {'items': [w.application('taxi', const Duration(days: 3))], 'next': null}));
}

/// Money amounts carry narrow no-break spaces; the tests read them with ordinary ones.
Finder _says(String words) => find.byWidgetPredicate((widget) => widget is Text
    && (widget.data ?? widget.textSpan?.toPlainText() ?? '').replaceAll(RegExp('[\u202f\u00a0]'), ' ') == words, description: '« $words »');

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
  await tester.pumpAndSettle();
}

/// The page with its own typeface and theme: what fits here fits in a browser.
Future<void> open(WidgetTester tester, AgentSession s, Size size, {bool dark = true}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(dark: dark), home: Workspace(session: s)));
  await _settle(tester);
}

void main() {
  PlatformOverview read(Map<String, Object?> json, [OverviewPeriod period = OverviewPeriod.week]) =>
      PlatformOverview.parse(json, period: period);

  test('K103 : des chiffres qui ne s’additionnent pas ne sont jamais montrés', () {
    expect(read(overview('7d')).money!.own, 45230);
    expect(read(overview('1y'), OverviewPeriod.year).days, hasLength(12));
    final refused = throwsA(isA<ResponseShapeError>());
    expect(() => read(overview('30d')), refused, reason: 'la réponse d’une autre période');
    expect(() => read(overview('7d', people: false, money: false)), refused, reason: 'aucune partie');
    expect(() => read({...overview('7d'), 'email': 'x'}), refused, reason: 'un champ en plus');
    Map<String, Object?> part(String name, String field, Object? value) {
      final all = overview('7d');
      return {...all, name: {...all[name]! as Map<String, Object?>, field: value}};
    }
    expect(() => read(part('money', 'keptForPeopleXaf', 84746)), refused, reason: 'un franc de trop');
    expect(() => read(part('people', 'clients', 1290)), refused, reason: 'une personne qui n’est nulle part');
    expect(() => read(part('people', 'newAccounts', _count(51, 38))), refused, reason: 'le graphique dirait autre chose');
    final days = List.of((overview('7d')['money']! as Map<String, Object?>)['series']! as List<Object?>)..removeAt(2);
    expect(() => read(part('money', 'series', days)), refused, reason: 'un jour manque');
  });

  // First of the file: the contrast is measured on the plain letters of the tests. Once a real typeface is loaded, the
  // smoothed edges of small letters are taken for a colour of their own.
  testWidgets('K103 : clair ou sombre, la page se lit', (tester) async {
    addTearDown(() => AdminColors.dark = true);
    for (final dark in [true, false]) {
      final s = await w.session(tester, _founder, (server) => server.on(route, (_) => g.json(200, overview('7d'))));
      await tester.pumpWidget(const SizedBox());
      await open(tester, s, const Size(1440, 900), dark: dark);
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    }
  });

  testWidgets('K103 : l’accueil commence par les statistiques, et le travail vient après', (tester) async {
    late g.Server server;
    final s = await w.session(tester, _founder, (one) {
      server = one;
      _work(one);
      one.on(route, (request) => g.json(200, overview(request.url.queryParameters['period']!)));
    });
    await realTypeface(tester);
    await open(tester, s, const Size(1440, 900));
    expect(sectionsFor(s).first, AdminSection.today);
    for (final words in ['Inscrits', '1 350', 'Clients', '1 291', 'Chauffeurs', '59', 'Solde de Ouimoon  avant les frais de SasPay', '45 230 F',
        'Gardé pour les clients et chauffeurs  84 745 F', 'Au total chez SasPay  129 975 F',
        'Nouveaux inscrits  comptes créés', '50', '+12 · 38 avant', 'Argent reçu  63 paiements', '214 500 F', '+20 000 F · 194 500 F avant',
        'Courses terminées  en ville', '101', '−19 · 120 avant', 'Ont ouvert Ouimoon', '412', 'Comptes supprimés', '+1 · 1 avant',
        'Pas revenus', '140', '12 retraits', '40 000 F', '= 5 avant', '+12 700 F · -400 F avant', 'Comparé aux 7 jours d’avant']) {
      expect(_says(words).hitTestable(), findsOneWidget, reason: '$words : visible sans défiler');
    }
    expect(find.byType(DailyBars), findsNWidgets(3));
    final work = tester.getTopLeft(find.text('1 à traiter')).dy;
    for (final chart in find.byType(DailyBars).evaluate()) {
      expect(tester.getBottomLeft(find.byWidget(chart.widget)).dy, lessThan(work), reason: 'les statistiques passent avant le travail');
    }
    expect(find.text('1 urgence').first.hitTestable(), findsOneWidget, reason: 'une urgence se dit quand même en haut');
    await tester.tap(find.text('1 an'));
    await _settle(tester);
    expect(server.requests.lastWhere((r) => r.url.path.endsWith('/overview')).url.query, 'period=1y');
    expect(find.text('Du 1er janvier au 26 décembre 2026'), findsOneWidget);
    expect(find.textContaining('Lu à\u00a0'), findsOneWidget);
    expect(find.text('Comparé à la même période un an plus tôt'), findsOneWidget);
    expect(find.textContaining('en novembre 2026'), findsNWidgets(3), reason: 'une barre par mois');
    await tester.tap(find.text('Voir les chiffres mois par mois'));
    await tester.pumpAndSettle();
    expect(find.text('Novembre 2026'), findsOneWidget);
    await tester.tap(find.text('Que compte chaque chiffre ?'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Solde de Ouimoon : '), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('K103 : sur téléphone aussi, tout se voit sans défiler, et un chiffre touché montre son graphique', (tester) async {
    final s = await w.session(tester, _founder, (server) {
      _work(server);
      server.on(route, (request) => g.json(200, overview(request.url.queryParameters['period']!)));
    });
    await realTypeface(tester);
    await open(tester, s, const Size(390, 844));
    for (final words in ['1 350', '1 291', '59', '45 230 F', '7 jours', '1 mois', '1 an', '50', '214 500 F', '101', '63 paiements']) {
      expect(_says(words).hitTestable(), findsOneWidget, reason: '$words : visible sans défiler');
    }
    final bar = tester.getTopLeft(find.byType(NavigationBar)).dy;
    expect(tester.getBottomLeft(find.byType(DailyBars)).dy, lessThanOrEqualTo(bar), reason: 'le graphique entier est au-dessus des onglets');
    expect(tester.widget<DailyBars>(find.byType(DailyBars)).title, 'Nouveaux inscrits');
    await tester.tap(find.text('Argent reçu'));
    await tester.pumpAndSettle();
    expect(tester.widget<DailyBars>(find.byType(DailyBars)).title, 'Argent reçu');
    expect(tester.takeException(), isNull);
    for (final (size, scale) in const [(Size(280, 653), 1.0), (Size(320, 568), 1.3), (Size(360, 740), 1.6), (Size(844, 390), 1.0),
        (Size(768, 1024), 1.0), (Size(1024, 768), 1.3), (Size(1180, 820), 1.0)]) {
      tester.view.physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      await _settle(tester);
      expect(tester.takeException(), isNull, reason: 'rien ne déborde en $size, lettres × $scale');
    }
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });

  testWidgets('K103 : chacun selon ses droits, sans aucune trace de l’autre partie', (tester) async {
    Future<g.Server> enter(List<String> functions, {bool people = false, bool money = false, Size size = const Size(1440, 900)}) async {
      late g.Server server;
      final s = await w.session(tester, functions, (one) {
        server = one;
        one.on(route, (_) => g.json(200, overview('7d', people: people, money: money)));
      });
      await tester.pumpWidget(const SizedBox());
      await w.show(tester, s, size);
      return server;
    }
    for (final size in const [Size(1440, 900), Size(390, 844)]) {
      await enter(['STATISTICS', 'PROMOTIONS'], people: true, size: size);
      expect(find.text('Inscrits'), findsOneWidget);
      for (final word in ['Solde', 'Argent reçu', 'Retraits', 'SasPay', 'Gagné']) {
        expect(find.textContaining(word), findsNothing, reason: '$word : l’argent n’est pas pour le marketing');
      }
      expect(find.textContaining(' F'), findsNothing);
      expect(find.textContaining('traiter'), findsNothing, reason: 'aucun travail en attente pour ce poste');
      await enter(['FINANCE'], money: true, size: size);
      expect(find.textContaining('Solde de Ouimoon'), findsOneWidget);
      for (final word in ['Inscrits', 'Clients', 'Nouveaux inscrits', 'Pas revenus', 'Courses terminées']) {
        expect(find.textContaining(RegExp('^$word')), findsNothing, reason: '$word : pas pour les finances');
      }
      expect(tester.takeException(), isNull);
    }
    final server = await enter(['ADMISSION']);
    expect(server.requests.where((r) => r.url.path.endsWith('/overview')), isEmpty, reason: 'un examinateur garde sa page de travail');
    expect(find.text('Statistiques'), findsNothing);
  });

  testWidgets('K103 : pas de comparaison inventée avant l’ouverture ni après une remise à zéro', (tester) async {
    var answer = overview('7d', compared: false, openedOn: '2026-12-15');
    final s = await w.session(tester, ['STATISTICS'], (server) => server.on(route, (_) => g.json(200, answer)));
    await w.show(tester, s, const Size(1440, 900));
    expect(find.text('Pas encore de comparaison : Ouimoon a ouvert le 15 décembre 2026.'), findsOneWidget);
    expect(find.textContaining(' avant'), findsNothing);
    answer = overview('7d', baselines: [{'category': 'ACCOUNTS', 'countFrom': '2026-12-22T09:05:00Z'}]);
    (answer['people']! as Map<String, Object?>)['newAccounts'] = _count(50, null);
    await tester.tap(find.byTooltip('Actualiser'));
    await _settle(tester);
    expect(find.text('Compté depuis le 22 décembre 2026 à 10 h 05'), findsOneWidget);
    expect(_says('−19 · 120 avant'), findsOneWidget, reason: 'les courses, elles, se comparent toujours');
  });

  testWidgets('K103 : une panne se dit, et les chiffres d’une période ne passent jamais pour ceux d’une autre', (tester) async {
    final late = Completer<http.Response>();
    var month = 0;
    final s = await w.session(tester, ['STATISTICS'], (server) => server.on(route, (request) => switch (request.url.queryParameters['period']) {
      '7d' => g.json(200, overview('7d')),
      '30d' => month++ == 0 ? g.json(503, {'code': 'SERVICE_UNAVAILABLE'}) : g.json(200, overview('30d', newAccounts: 77)),
      _ => late.future,
    }));
    await w.show(tester, s, const Size(1440, 900));
    expect(_says('50'), findsOneWidget);
    await tester.tap(find.text('1 mois'));
    await _settle(tester);
    expect(_says('50'), findsNothing, reason: 'jamais les 7 jours sous « 1 mois »');
    expect(_says('1 350'), findsOneWidget, reason: 'les inscrits d’aujourd’hui ne dépendent pas de la période');
    await tester.tap(find.text('Réessayer'));
    await _settle(tester);
    expect(_says('77'), findsOneWidget);
    // The year answers after the week was asked again: too late, it is ignored.
    await tester.tap(find.text('1 an'));
    await tester.pump();
    await tester.tap(find.text('7 jours').first);
    await _settle(tester);
    late.complete(g.json(200, overview('1y', newAccounts: 999)));
    await _settle(tester);
    expect(_says('50'), findsOneWidget);
    expect(_says('999'), findsNothing);
  });

  testWidgets('K103 : un droit retiré pendant la visite efface aussitôt ce qui n’est plus permis', (tester) async {
    var answer = g.json(200, overview('7d'));
    final s = await w.session(tester, _founder, (server) => server.on(route, (_) => answer));
    await w.show(tester, s, const Size(1440, 900));
    expect(_says('45 230 F'), findsOneWidget);
    // The server says less than at sign-in: the money leaves, whole.
    answer = g.json(200, overview('7d', money: false));
    await tester.tap(find.byTooltip('Actualiser'));
    await _settle(tester);
    expect(_says('45 230 F'), findsNothing);
    expect(find.textContaining('Solde de Ouimoon'), findsNothing);
    expect(find.text('Argent reçu'), findsNothing);
    expect(_says('1 350'), findsOneWidget);
    // Then refuses: nothing already read stays under the refusal, whatever its period.
    answer = g.json(403, {'code': 'ACTION_NOT_ALLOWED'});
    await tester.tap(find.byTooltip('Actualiser'));
    await _settle(tester);
    expect(_says('1 350'), findsNothing);
    expect(find.text('Nouveaux inscrits'), findsNothing);
    expect(find.text('Réessayer'), findsOneWidget);
  });

  testWidgets('K103 : sur téléphone, descendre puis remonter ne relit rien et garde le graphique choisi', (tester) async {
    var asked = 0;
    final s = await w.session(tester, _founder, (server) => server.on(route, (_) { asked++; return g.json(200, overview('7d')); }));
    await open(tester, s, const Size(320, 568));
    final page = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('Argent reçu').first, 120, scrollable: page);
    await tester.ensureVisible(find.text('Argent reçu').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Argent reçu').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('F reçus le'), findsOneWidget);
    tester.state<ScrollableState>(page).position.jumpTo(tester.state<ScrollableState>(page).position.maxScrollExtent);
    await tester.pumpAndSettle();
    tester.state<ScrollableState>(page).position.jumpTo(0);
    await _settle(tester);
    expect(find.textContaining('F reçus le'), findsOneWidget);
    expect(asked, 1);
  });
}
