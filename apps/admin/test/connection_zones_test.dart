import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/access_switches.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/cameroon_shapes.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/shell.dart';
import 'package:waka_admin/src/tasks.dart';
import 'package:waka_admin/src/zones_map.dart';
import 'package:waka_admin/src/zones_page.dart';

import 'governance_test.dart' as g;
import 'identity_videos_test.dart' show settle;

const _path = '/api/v1/admin/statistics/zones';

Map<String, Object?> city(String code, String label, double lat, double lng, int drivers, int passengers, int inactive) =>
    {'code': code, 'label': label, 'lat': lat, 'lng': lng, 'drivers': drivers, 'passengers': passengers, 'inactive': inactive};
Map<String, Object?> count(int drivers, int passengers, int inactive) => {'drivers': drivers, 'passengers': passengers, 'inactive': inactive};

Map<String, Object?> zones() => {
  'generatedAt': '2026-12-07T08:00:00.123456Z',
  'days': 30,
  'cities': [
    city('YAOUNDE', 'Yaoundé', 3.848, 11.502, 12, 148, 57),
    city('DOUALA', 'Douala', 4.051, 9.768, 7, 61, 30),
    city('MBALMAYO', 'Mbalmayo', 3.517, 11.5, 1, 4, 2),
    city('KUMBO', 'Kumbo', 6.2, 10.667, 0, 0, 1),
  ],
  'elsewhere': count(0, 3, 1),
  'unknown': count(2, 9, 40),
  'total': count(22, 225, 131),
};

void main() {
  test('lecture stricte : des villes du Cameroun et trois nombres, rien d’autre', () {
    final view = ConnectionZonesView.parse(zones());
    expect(view.cities, hasLength(4));
    expect(view.cities.first.label, 'Yaoundé');
    expect(view.total.people, 378);
    expect(countWords(view.cities.last.count), '0 chauffeur, 0 passager et 1 inactif');
    expect(countWords(view.cities.first.count), '12 chauffeurs, 148 passagers et 57 inactifs');
    for (final (reason, bad) in <(String, Map<String, Object?>)>[
      ('un nom à côté', {...zones(), 'cities': [{...city('YAOUNDE', 'Yaoundé', 3.848, 11.502, 1, 0, 0), 'accountId': g.id()}]}),
      ('un point exact à côté', {...zones(), 'cities': [{...city('YAOUNDE', 'Yaoundé', 3.848, 11.502, 1, 0, 0), 'position': '3.8667,11.5167'}]}),
      ('une ville vide', {...zones(), 'cities': [city('YAOUNDE', 'Yaoundé', 3.848, 11.502, 0, 0, 0)]}),
      ('hors du Cameroun', {...zones(), 'cities': [city('PARIS', 'Paris', 48.85, 2.35, 1, 0, 0)]}),
      ('un code en minuscules', {...zones(), 'cities': [city('yaounde', 'Yaoundé', 3.848, 11.502, 1, 0, 0)]}),
      ('deux fois la même ville', {...zones(), 'cities': [city('YAOUNDE', 'Yaoundé', 3.848, 11.502, 1, 0, 0), city('YAOUNDE', 'Yaoundé', 3.848, 11.502, 1, 0, 0)]}),
      ('un nombre négatif', {...zones(), 'elsewhere': count(-1, 3, 1)}),
      ('des inactifs négatifs', {...zones(), 'elsewhere': count(0, 3, -1)}),
      ('sans les inactifs', {...zones(), 'unknown': {'drivers': 2, 'passengers': 9}}),
      ('un total faux', {...zones(), 'total': count(22, 224, 131)}),
      ('un total des inactifs faux', {...zones(), 'total': count(22, 225, 130)}),
      ('un nombre en texte', {...zones(), 'unknown': {'drivers': '2', 'passengers': 9, 'inactive': 40}}),
      ('une autre période', {...zones(), 'days': 7}),
      ('l’ancienne forme', {...zones(), 'cellsPerDegree': 100}),
      ('un champ en plus', {...zones(), 'accounts': []}),
    ]) {
      expect(() => ConnectionZonesView.parse(bad), throwsA(isA<ResponseShapeError>()), reason: reason);
    }
  });

  // The towns of CameroonCities.java, with the region each is in.
  const towns = <(String, double, double, String)>[
    ('YAOUNDE', 3.848, 11.502, 'CE'), ('DOUALA', 4.051, 9.768, 'LT'), ('BAFOUSSAM', 5.478, 10.418, 'OU'),
    ('BAMENDA', 5.960, 10.146, 'NW'), ('GAROUA', 9.301, 13.397, 'NO'), ('MAROUA', 10.591, 14.316, 'EN'),
    ('NGAOUNDERE', 7.327, 13.584, 'AD'), ('BERTOUA', 4.578, 13.684, 'ES'), ('EBOLOWA', 2.900, 11.150, 'SU'),
    ('KRIBI', 2.940, 9.910, 'SU'), ('LIMBE', 4.023, 9.207, 'SW'), ('BUEA', 4.155, 9.241, 'SW'), ('KUMBA', 4.636, 9.446, 'SW'),
    ('EDEA', 3.800, 10.133, 'LT'), ('NKONGSAMBA', 4.955, 9.940, 'LT'), ('DSCHANG', 5.444, 10.053, 'OU'),
    ('FOUMBAN', 5.727, 10.900, 'OU'), ('MBALMAYO', 3.517, 11.500, 'CE'), ('SANGMELIMA', 2.933, 11.983, 'SU'),
    ('KOUSSERI', 12.077, 15.031, 'EN'), ('LOUM', 4.718, 9.735, 'LT'), ('OBALA', 4.167, 11.533, 'CE'),
    ('BAFANG', 5.157, 10.183, 'OU'), ('MBOUDA', 5.627, 10.254, 'OU'), ('BATOURI', 4.433, 14.364, 'ES'),
    ('MEIGANGA', 6.517, 14.300, 'AD'), ('KUMBO', 6.200, 10.667, 'NW'),
  ];

  test('les tracés : dix régions, et chaque ville du serveur dans sa zone et dans sa région', () {
    expect(cameroonRegionShapes.map((r) => r.label), ['Adamaoua', 'Centre', 'Est', 'Extrême-Nord', 'Littoral', 'Nord',
      'Nord-Ouest', 'Ouest', 'Sud', 'Sud-Ouest']);
    expect(cameroonTownShapes.map((t) => t.code).toSet(), towns.map((t) => t.$1).toSet());
    for (final (code, lat, lng, region) in towns) {
      final shape = cameroonTownShapes.singleWhere((t) => t.code == code);
      expect(insideRings(shape.rings, lat, lng), isTrue, reason: '$code dans ses communes');
      expect(regionOf(lat, lng).code, region, reason: code);
      // The town's zone lies in its region (its label point at least).
      final (pLat, pLng) = labelPoint(shape.rings);
      expect(regionOf(pLat, pLng).code, region, reason: '$code, centre de sa zone');
    }
    expect(cameroonRegionShapes.any((r) => insideRings(r.rings, 48.85, 2.35)), isFalse, reason: 'Paris');
  });

  test('par région : la somme des villes de chaque région, les dix régions, rien d’inventé', () {
    final view = ConnectionZonesView.parse(zones());
    final regions = regionCounts(view.cities);
    expect(regions, hasLength(10));
    ConnectionCount of(String code) => regions.singleWhere((r) => r.code == code).count;
    expect([of('CE').drivers, of('CE').passengers, of('CE').inactive], [13, 152, 59], reason: 'Yaoundé + Mbalmayo');
    expect([of('LT').drivers, of('LT').passengers, of('LT').inactive], [7, 61, 30]);
    expect(of('NW').people, 1);
    expect(of('EN').people, 0);
    expect(regions.singleWhere((r) => r.code == 'CE').towns, ['Yaoundé', 'Mbalmayo']);
    // The regions hold everybody but those elsewhere in Cameroon and those without a town.
    expect(regions.fold(0, (n, r) => n + r.count.people), view.total.people - view.elsewhere.people - view.unknown.people);
    // By town: the 27 zones, the empty ones at zero.
    final byTown = townCounts(view.cities);
    expect(byTown, hasLength(27));
    expect(byTown.singleWhere((t) => t.code == 'KRIBI').count.people, 0);
    expect(byTown.singleWhere((t) => t.code == 'YAOUNDE').count.passengers, 148);
  });

  test('l’échelle des couleurs : cinq classes au plus, zéro sans couleur, toujours plus forte', () {
    final big = ColorScale(Measure.all, 217);
    expect(big.bounds, [9, 35, 79, 139, 217]);
    expect(big.ranges, ['1–9', '10–35', '36–79', '80–139', '140–217']);
    expect(big.classOf(0), isNull);
    expect(big.colorOf(0), isNull);
    expect([big.classOf(1), big.classOf(9), big.classOf(10), big.classOf(217)], [0, 0, 1, 4]);
    final few = ColorScale(Measure.drivers, 3);
    expect(few.bounds, [1, 2, 3]);
    expect(few.ranges, ['1', '2', '3']);
    expect(ColorScale(Measure.inactive, 1).colors, hasLength(1));
    expect(ColorScale(Measure.passengers, 0).bounds, isEmpty);
    for (final dark in [true, false]) {
      AdminColors.dark = dark;
      for (final m in Measure.values) {
        final lum = [for (final c in m.ramp) c.computeLuminance()];
        for (var i = 1; i < lum.length; i++) {
          // Darker and darker on white, brighter and brighter on black.
          expect(dark ? lum[i] > lum[i - 1] : lum[i] < lum[i - 1], isTrue, reason: '${m.name} $dark $i');
        }
      }
    }
    AdminColors.dark = true;
  });

  testWidgets('le survol (souris) ou le toucher montre le nom et le nombre de la statistique choisie', (tester) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['CONNECTION_ZONES'])))!;
    server.on('GET $_path', (_) => g.json(200, zones()));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: ZonesPage(session: s))));
    await settle(tester);
    final paint = find.descendant(of: find.byType(ConnectionsMap), matching: find.byType(CustomPaint)).first;
    Offset point(double lat, double lng) {
      final p = MapProjection(tester.getSize(paint), 1, (mapNorth + mapSouth) / 2, (mapEast + mapWest) / 2);
      return tester.getTopLeft(paint) + p.at(lat, lng);
    }
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(point(3.87, 11.51));
    await tester.pump();
    expect(find.text('217 personnes'), findsOneWidget, reason: 'Yaoundé, everybody');
    expect(find.text('Ville'), findsWidgets);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Chauffeurs'));
    await tester.pump();
    await mouse.moveTo(point(3.87, 11.52));
    await tester.pump();
    expect(find.text('12 chauffeurs'), findsWidgets);
    // By region: the Centre holds Yaoundé and Mbalmayo.
    await tester.tap(find.text('Par région'));
    await tester.pump();
    expect(find.text('Par région'), findsWidgets);
    await mouse.moveTo(point(4.6, 12.0));
    await tester.pump();
    expect(find.text('13 chauffeurs'), findsWidgets);
    expect(find.text('Yaoundé, Mbalmayo'), findsOneWidget);
    // A region with nobody says zero.
    await mouse.moveTo(point(11.0, 14.3));
    await tester.pump();
    expect(find.text('0 chauffeur'), findsWidgets);
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    expect(find.text('0 chauffeur'), findsNothing, reason: 'the card goes with the pointer');
    // A touch on a phone: the card stays until another touch.
    await tester.tapAt(point(4.0, 9.9));
    await tester.pump(const Duration(milliseconds: 400)); // past the wait for a double touch
    await tester.pump();
    expect(find.text('7 chauffeurs'), findsWidgets, reason: 'Littoral');
    expect(find.textContaining('Natural Earth'), findsOneWidget);
    expect(find.textContaining('OpenStreetMap'), findsOneWidget);
    // A double touch zooms in there: the zone under the same point is still the Littoral, larger.
    final before = tester.getSize(paint);
    await tester.tap(find.byTooltip('Zoomer'));
    await tester.pump();
    expect(tester.getSize(paint), before, reason: 'the map keeps its size; its content grows');
    await tester.tap(find.byTooltip('Dézoomer'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('sa propre fonction : ni les statistiques ni un poste ne l’ouvrent ; le super administrateur la donne', (tester) async {
    Future<List<AdminSection>> of(List<String> functions) async => sectionsFor((await tester.runAsync(() => g.ready(functions)))!.$2);
    expect(await of(['CONNECTION_ZONES']), [AdminSection.zones]);
    expect(await of(['STATISTICS', 'MEDIA', 'TEAM']), isNot(contains(AdminSection.zones)));
    expect(await of(['HABILITATIONS', 'CONNECTION_ZONES']), contains(AdminSection.zones));
    expect(accessGroups.values.any((group) => group.contains('CONNECTION_ZONES')), isTrue, reason: 'elle a sa place parmi les accès');
    expect(functionLabels['CONNECTION_ZONES'], 'Connexions par ville');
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
      final wanted = {'Connexions par ville', 'Carte du Cameroun', 'Par ville', 'Yaoundé', '148', '57', 'Inactifs', '131',
          'Ailleurs au Cameroun', 'Ville non connue', 'Ce que disent ces chiffres', '225'};
      final seen = <String>{};
      var douala = false;
      for (var step = 0; step < 40 && (seen.length < wanted.length || !douala); step++) {
        seen.addAll(wanted.where((t) => find.text(t).evaluate().isNotEmpty));
        douala = douala || find.textContaining('heure de Douala').evaluate().isNotEmpty;
        await tester.drag(page, const Offset(0, -200));
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 500)); // a drag that began on the map: past its double-touch wait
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
    expect(find.text('Carte du Cameroun'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
