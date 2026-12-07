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

  test('le contour du Cameroun contient chaque ville envoyée par le serveur', () {
    bool inside(double lat, double lng) {
      var c = false;
      for (var i = 0, j = cameroonOutline.length - 1; i < cameroonOutline.length; j = i++) {
        final (aLat, aLng) = cameroonOutline[i];
        final (bLat, bLng) = cameroonOutline[j];
        if ((aLng > lng) != (bLng > lng) && lat < (bLat - aLat) * (lng - aLng) / (bLng - aLng) + aLat) c = !c;
      }
      return c;
    }
    for (final c in ConnectionZonesView.parse(zones()).cities) {
      expect(inside(c.lat, c.lng), isTrue, reason: c.label);
    }
    expect(inside(48.85, 2.35), isFalse);
  });

  testWidgets('sa propre fonction : ni les statistiques ni un poste ne l’ouvrent ; le super administrateur la donne', (tester) async {
    Future<List<AdminSection>> of(List<String> functions) async => sectionsFor((await tester.runAsync(() => g.ready(functions)))!.$2);
    expect(await of(['CONNECTION_ZONES']), [AdminSection.zones]);
    expect(await of(['STATISTICS', 'MEDIA', 'TEAM']), isNot(contains(AdminSection.zones)));
    expect(await of(['HABILITATIONS', 'CONNECTION_ZONES']), contains(AdminSection.zones));
    expect(grantableFunctions, contains('CONNECTION_ZONES'));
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
