import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/device_kinds_section.dart';
import 'package:waka_admin/src/models.dart';

import 'governance_test.dart' as g;
import 'identity_videos_test.dart' show settle;

const _totals = '/api/v1/admin/statistics/devices';
const _search = '/api/v1/admin/devices/search';

Map<String, Object?> kind(String kind, int people) => {'kind': kind, 'people': people};
Map<String, Object?> totals() => {
  'generatedAt': '2026-12-18T19:30:00.123456Z',
  'days': 30,
  'kinds': [kind('iphone_home', 12), kind('iphone_browser', 30), kind('android_store', 4), kind('android_home', 2),
    kind('android_browser', 61), kind('computer', 9)],
  'people': 110,
};

Future<void> _open(WidgetTester tester, List<String> functions, void Function(g.Server) answers) async {
  tester.view.physicalSize = const Size(360, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (server, s, _) = (await tester.runAsync(() => g.ready(functions)))!;
  answers(server);
  await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: SingleChildScrollView(
      child: Padding(padding: const EdgeInsets.all(16), child: DeviceKindsSection(session: s))))));
  await settle(tester);
}

void main() {
  // Founder, 18 December 2026 (« Oui, le type seulement », « Totaux + recherche »).
  test('les totaux : les six types dans l’ordre du serveur, des nombres seulement', () {
    final view = DeviceTotals.parse(totals());
    expect(view.kinds.map((k) => k.label), ['iPhone, icône d’accueil', 'iPhone, navigateur', 'Appli Android (Play Store)',
      'Android, icône d’accueil', 'Android, navigateur', 'Ordinateur']);
    expect(view.people, 110);
    List<Object?> kinds() => List.of(totals()['kinds'] as List);
    for (final (reason, bad) in <(String, Map<String, Object?>)>[
      ('un modèle à côté', {...totals(), 'kinds': [...kinds().take(5), {...kind('computer', 9), 'model': 'SM-S921B'}]}),
      ('un compte à côté', {...totals(), 'kinds': [...kinds().take(5), {...kind('computer', 9), 'accountId': g.id()}]}),
      ('un type inconnu', {...totals(), 'kinds': [...kinds().take(5), kind('tablet', 9)]}),
      ('un type manquant', {...totals(), 'kinds': kinds().take(5).toList()}),
      ('un autre ordre', {...totals(), 'kinds': kinds().reversed.toList()}),
      ('un nombre négatif', {...totals(), 'kinds': [...kinds().take(5), kind('computer', -1)]}),
      ('un type au-dessus du total', {...totals(), 'kinds': [...kinds().take(5), kind('computer', 111)]}),
      ('un total au-dessus de la somme', {...totals(), 'people': 119}),
      ('une autre période', {...totals(), 'days': 7}),
      ('un champ en plus', {...totals(), 'accounts': []}),
      ('un nombre en texte', {...totals(), 'people': '110'}),
    ]) {
      expect(() => DeviceTotals.parse(bad), throwsA(isA<ResponseShapeError>()), reason: reason);
    }
  });

  test('la recherche : un compte trouvé ou non, ses types du plus récent au plus ancien', () {
    final found = DeviceSearch.parse({'found': true, 'devices': [
      {'kind': 'iphone_home', 'lastOpenedAt': '2026-12-18T18:14:00Z'},
      {'kind': 'iphone_browser', 'lastOpenedAt': '2026-12-17T09:02:00.5Z'},
    ]});
    expect(found.devices.map((d) => d.label), ['iPhone, icône d’accueil', 'iPhone, navigateur']);
    expect(DeviceSearch.parse({'found': false, 'devices': []}).found, isFalse);
    for (final (reason, bad) in <(String, Object?)>[
      ('pas trouvé mais des appareils', {'found': false, 'devices': [{'kind': 'computer', 'lastOpenedAt': '2026-12-18T18:14:00Z'}]}),
      ('deux fois le même type', {'found': true, 'devices': [{'kind': 'computer', 'lastOpenedAt': '2026-12-18T18:14:00Z'},
        {'kind': 'computer', 'lastOpenedAt': '2026-12-17T18:14:00Z'}]}),
      ('le plus ancien en premier', {'found': true, 'devices': [{'kind': 'computer', 'lastOpenedAt': '2026-12-17T18:14:00Z'},
        {'kind': 'iphone_home', 'lastOpenedAt': '2026-12-18T18:14:00Z'}]}),
      ('l’adresse renvoyée', {'found': true, 'devices': [], 'email': 'paul.etoa@yahoo.fr'}),
      ('un modèle', {'found': true, 'devices': [{'kind': 'computer', 'lastOpenedAt': '2026-12-18T18:14:00Z', 'model': 'MacBook'}]}),
      ('une heure sans fuseau', {'found': true, 'devices': [{'kind': 'computer', 'lastOpenedAt': '2026-12-18T18:14:00'}]}),
    ]) {
      expect(() => DeviceSearch.parse(bad), throwsA(isA<ResponseShapeError>()), reason: reason);
    }
  });

  testWidgets('Statistiques : les totaux sur un Android de 360 px, sans la recherche', (tester) async {
    late g.Server server;
    await _open(tester, ['STATISTICS'], (s) { server = s; s.on('GET $_totals', (_) => g.json(200, totals())); });
    expect(server.requests.where((r) => r.url.path == _totals).single.url.query, isEmpty);
    expect(find.text('Appareils utilisés'), findsOneWidget);
    expect(find.text('Android, navigateur'), findsOneWidget);
    expect(find.text('61'), findsOneWidget);
    expect(find.text('Personnes en tout'), findsOneWidget);
    expect(find.text('110'), findsOneWidget);
    expect(find.textContaining('18 décembre 2026 à 20 h 30'), findsOneWidget, reason: 'heure de Douala');
    expect(find.text('Retrouver les appareils d’un compte'), findsNothing, reason: 'réservé au super administrateur');
    expect(tester.takeException(), isNull, reason: 'rien ne déborde');
  });

  testWidgets('super administrateur : l’adresse part dans le corps, jamais dans l’adresse de la page', (tester) async {
    late g.Server server;
    await _open(tester, ['HABILITATIONS', 'STATISTICS'], (s) {
      server = s;
      s.on('GET $_totals', (_) => g.json(200, totals()));
      s.on('POST $_search', (_) => g.json(200, {'found': true, 'devices': [
        {'kind': 'iphone_home', 'lastOpenedAt': '2026-12-18T18:14:00Z'},
        {'kind': 'computer', 'lastOpenedAt': '2026-12-02T07:05:00Z'},
      ]}));
      s.on('POST $_search', (_) => g.json(200, {'found': false, 'devices': []}));
      s.on('POST $_search', (_) => g.json(200, {'found': true, 'devices': []}));
      s.on('POST $_search', (_) => g.problem(429, 'RATE_LIMITED'));
    });
    expect(find.text('Retrouver les appareils d’un compte'), findsOneWidget);
    Future<void> search(String email) async {
      await tester.enterText(find.byKey(const Key('device-search-email')), email);
      await tester.ensureVisible(find.byKey(const Key('device-search')));
      await tester.tap(find.byKey(const Key('device-search')));
      await settle(tester);
    }
    await search('  Paul.Etoa@yahoo.fr ');
    final sent = server.requests.where((r) => r.url.path == _search).single;
    expect(sent.url.query, isEmpty);
    expect(jsonDecode(sent.body), {'email': 'Paul.Etoa@yahoo.fr'});
    expect(find.textContaining('dernière ouverture le 18 décembre 2026 à 19 h 14'), findsOneWidget);
    expect(find.textContaining('le 2 décembre 2026 à 8 h 05'), findsOneWidget);
    await search('personne@example.org');
    expect(find.text('Aucun compte ouvert avec cette adresse.'), findsOneWidget);
    await search('awa.ndiaye@gmail.com');
    expect(find.textContaining('aucun appareil'), findsOneWidget);
    await search('awa.ndiaye@gmail.com');
    expect(find.text('30 recherches par heure au plus. Réessaie plus tard.'), findsOneWidget);
    await search('pas une adresse');
    expect(find.textContaining('Écris une adresse e-mail complète'), findsOneWidget);
    expect(server.requests.where((r) => r.url.path == _search), hasLength(4), reason: 'une adresse incomplète ne part pas');
    expect(tester.takeException(), isNull);
  });

  testWidgets('une lecture refusée le dit et propose de réessayer', (tester) async {
    await _open(tester, ['STATISTICS'], (s) {
      s.on('GET $_totals', (_) => g.problem(429, 'RATE_LIMITED'));
      s.on('GET $_totals', (_) => g.json(200, totals()));
    });
    expect(find.textContaining('toutes les 5 secondes'), findsOneWidget);
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(find.text('Personnes en tout'), findsOneWidget);
  });

  test('une adresse incomplète ne quitte pas l’administration', () async {
    final (server, s, _) = await g.ready(['HABILITATIONS']);
    for (final bad in ['', '   ', 'paul.etoa', 'a@${'b' * 260}']) {
      await expectLater(s.api.searchDevices(s.client!, s.clientRef, s.admin!, bad),
          throwsA(isA<ApiProblem>().having((p) => p.status, 'status', 400)));
    }
    expect(server.requests.where((r) => r.url.path == _search), isEmpty);
  });
}
