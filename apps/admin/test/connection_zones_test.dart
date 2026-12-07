import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/governance_pages.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/shell.dart';
import 'package:waka_admin/src/tasks.dart';
import 'package:waka_admin/src/zones_page.dart';

import 'governance_test.dart' as g;
import 'identity_videos_test.dart' show settle;

const _path = '/api/v1/admin/statistics/zones';

Map<String, Object?> zone(int lat, int lng, int connected, {int active = 0, int drivers = 0}) => {
  'cellLat': lat, 'cellLng': lng, 'connected': connected, 'activePercent': active, 'driverPercent': drivers,
};
Map<String, Object?> group(int? connected, {int? active, int? drivers, bool few = false}) =>
    {'connected': connected, 'activePercent': active, 'driverPercent': drivers, 'fewerThanFive': few};

Map<String, Object?> zones() => {
  'generatedAt': '2026-12-07T08:00:00.123456Z',
  'cellsPerDegree': 100,
  'zones': [
    zone(389, 1151, 7, active: 43, drivers: 14),
    zone(386, 1151, 5, active: 0, drivers: 20),
  ],
  'others': group(null, few: true),
  'total': group(12, active: 25, drivers: 17),
};

void main() {
  test('lecture stricte : des nombres seulement, aucune zone de moins de 5, et rien d’autre', () {
    final view = ConnectionZonesView.parse(zones());
    expect(view.zones, hasLength(2));
    expect(zoneLabel(view.zones.first), '3,89° N · 11,51° E');
    expect(countText(view.others), 'moins de 5');
    expect(view.others.activePercent, isNull);
    expect(countText(ConnectionZonesView.parse({...zones(), 'others': group(null)}).others), '0');
    expect(countText(ConnectionZonesView.parse({...zones(), 'others': group(6, active: 50, drivers: 0)}).others), '6');
    for (final (reason, bad) in <(String, Map<String, Object?>)>[
      ('un nom à côté', {...zones(), 'zones': [{...zone(389, 1151, 7), 'accountId': g.id()}]}),
      ('une zone de moins de 5', {...zones(), 'zones': [zone(389, 1151, 4)]}),
      ('une zone masquée listée', {...zones(), 'zones': [{...zone(389, 1151, 7), 'fewerThanFive': true}]}),
      ('une zone sans nombre', {...zones(), 'zones': [{...zone(389, 1151, 7), 'connected': null}]}),
      ('une part sous 5 personnes', {...zones(), 'others': group(null, active: 50, few: true)}),
      ('moins de 5 avec un nombre', {...zones(), 'others': group(7, active: 0, drivers: 0, few: true)}),
      ('une part au-dessus de 100', {...zones(), 'zones': [zone(389, 1151, 7, active: 101)]}),
      ('hors du Cameroun', {...zones(), 'zones': [zone(4885, 235, 7)]}),
      ('deux fois la même zone', {...zones(), 'zones': [zone(389, 1151, 7), zone(389, 1151, 6)]}),
      ('un point au lieu d’un carré', {...zones(), 'zones': [{...zone(389, 1151, 7), 'cellLat': 3.89}]}),
      ('une autre taille de carré', {...zones(), 'cellsPerDegree': 1000}),
      ('l’ancienne forme', {...zones(), 'unknown': group(null)}..remove('others')),
      ('un champ en plus', {...zones(), 'accounts': []}),
    ]) {
      expect(() => ConnectionZonesView.parse(bad), throwsA(isA<ResponseShapeError>()), reason: reason);
    }
  });

  testWidgets('sa propre fonction : ni les statistiques ni un poste ne l’ouvrent ; le super administrateur la donne', (tester) async {
    Future<List<AdminSection>> of(List<String> functions) async => sectionsFor((await tester.runAsync(() => g.ready(functions)))!.$2);
    expect(await of(['CONNECTION_ZONES']), [AdminSection.zones]);
    expect(await of(['STATISTICS', 'MEDIA', 'TEAM']), isNot(contains(AdminSection.zones)));
    expect(await of(['HABILITATIONS', 'CONNECTION_ZONES']), contains(AdminSection.zones));
    expect(grantableFunctions, contains('CONNECTION_ZONES'));
    expect(functionLabels['CONNECTION_ZONES'], 'Connexions par zone');
    expect(functionDetails['CONNECTION_ZONES'], contains('inscrite au journal'));
  });

  for (final size in const [Size(280, 653), Size(320, 568), Size(360, 640), Size(800, 360), Size(1280, 800)]) {
    testWidgets('${size.width.toInt()}×${size.height.toInt()} : la page lit une fois, sans paramètre, et le dit',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final (server, s, _) = (await tester.runAsync(() => g.ready(['CONNECTION_ZONES'])))!;
      server.on('GET $_path', (_) => g.json(200, zones()));
      await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: ZonesPage(session: s))));
      await settle(tester);
      final reads = server.requests.where((r) => r.url.path == _path);
      expect(reads.single.url.query, isEmpty, reason: 'one reading, nothing in the address');
      expect(find.textContaining('inscrite au journal'), findsOneWidget);
      // The page is read from top to bottom, 200 pixels at a time: each text must appear on the way.
      final page = find.byType(Scrollable).first;
      final wanted = {'moins de 5', '3,89° N · 11,51° E', '43 %', '12', 'Autres zones', 'Carte des zones', 'Ce que disent ces chiffres'};
      final seen = <String>{};
      var douala = false;
      for (var step = 0; step < 40 && (seen.length < wanted.length || !douala); step++) {
        seen.addAll(wanted.where((t) => find.text(t).evaluate().isNotEmpty));
        douala = douala || find.textContaining('heure de Douala').evaluate().isNotEmpty;
        await tester.drag(page, const Offset(0, -200));
        await tester.pump();
      }
      expect(seen, wanted);
      expect(douala, isTrue);
      expect(tester.takeException(), isNull, reason: 'no overflow');
    });
  }

  testWidgets('une lecture refusée le dit et propose de réessayer', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['CONNECTION_ZONES'])))!;
    server.on('GET $_path', (_) => g.problem(403, 'ACTION_NOT_ALLOWED'));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: ZonesPage(session: s))));
    await settle(tester);
    expect(find.text('Réessayer'), findsOneWidget);
    expect(find.text('Carte des zones'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
