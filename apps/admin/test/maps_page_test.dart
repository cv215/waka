import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/maps_page.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/shell.dart' show sectionsFor;
import 'package:waka_admin/src/tasks.dart';

import 'governance_test.dart' as g;
import 'settings_test.dart' show phone, settle;

const _path = '/api/v1/admin/maps';

/// One public's map, as the contract of 20 December 2026 writes it.
Map<String, Object?> choice(String provider, {String? previous, String? at, String? refused}) =>
    {'provider': provider, 'previous': previous, 'changedAt': at, 'refusedReason': refused};

/// The server's view of both maps.
Map<String, Object?> maps({Map<String, Object?>? passengers, Map<String, Object?>? drivers, bool engine = true, bool google = true,
        int left = 20, bool france = false, String? franceAt}) =>
    {
      'passengers': passengers ?? choice('google'), 'drivers': drivers ?? choice('google'), 'engineAnswers': engine,
      'googleConfigured': google, 'googleRoutesUsed': 123, 'googleRoutesLimit': 1000, 'googlePlacesUsed': 45,
      'googlePlacesLimit': 300, 'changesLeftToday': left, 'franceOpen': france, 'franceChangedAt': franceAt,
    };

Iterable<http.Request> _puts(g.Server server) => server.requests.where((r) => r.method == 'PUT');

SegmentedButton<String> _segments(WidgetTester tester, String audience) =>
    tester.widget<SegmentedButton<String>>(find.byKey(ValueKey('map-$audience')));

void main() {
  test('lecture stricte : deux publics, google ou ouimoon, une raison connue, des nombres entiers', () {
    final view = MapsSettings.parse(maps(drivers: choice('ouimoon', previous: 'google', at: '2026-12-20T09:00:00Z')));
    expect((view.passengers.provider, view.drivers.provider, view.drivers.previous), ('google', 'ouimoon', 'google'));
    expect(view.drivers.changedAt, DateTime.utc(2026, 12, 20, 9));
    expect((view.googleRoutesUsed, view.googleRoutesLimit, view.changesLeftToday), (123, 1000, 20));
    for (final (reason, bad) in <(String, Map<String, Object?>)>[
      ('un champ inconnu', {...maps(), 'key': 'AIza'}),
      ('un champ manquant', {...maps()}..remove('changesLeftToday')),
      ('une autre carte', maps(passengers: choice('mapbox'))),
      ('une raison inconnue', maps(passengers: choice('google', refused: 'PLUS_DE_CREDIT'))),
      ('une carte d’avant inconnue', maps(passengers: choice('ouimoon', previous: 'mapbox', at: '2026-12-20T09:00:00Z'))),
      ('un nombre à virgule', {...maps(), 'googleRoutesUsed': 1.5}),
      ('plus de 20 changements', maps(left: 21)),
      ('une date sans fuseau', maps(drivers: choice('ouimoon', previous: 'google', at: '2026-12-20T09:00:00'))),
      ('la France sans son champ', {...maps()}..remove('franceOpen')),
      ('la France en texte', {...maps(), 'franceOpen': 'true'}),
      ('la France ouverte sans date', maps(france: true)),
    ]) {
      expect(() => MapsSettings.parse(bad), throwsA(isA<ResponseShapeError>()), reason: reason);
    }
  });

  test('lecture de toute la France : fermée sans date, ouverte avec sa date', () {
    expect(MapsSettings.parse(maps()).franceOpen, isFalse);
    expect(MapsSettings.parse(maps()).franceChangedAt, isNull);
    final open = MapsSettings.parse(maps(france: true, franceAt: '2026-12-20T21:00:00Z'));
    expect((open.franceOpen, open.franceChangedAt), (true, DateTime.utc(2026, 12, 20, 21)));
  });

  testWidgets('client France : PUT avec sa clé et exactement {"open": vrai ou faux} ; une réponse contraire est signalée',
      (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    final key = randomKey();
    server.on('PUT $_path/france', (_) => g.json(200, maps(france: true, franceAt: g.now())));
    server.on('PUT $_path/france', (_) => g.json(200, maps()));
    await tester.runAsync(() async {
      expect((await s.api.setFrance(s.client!, s.clientRef, s.admin!, key, true)).franceOpen, isTrue);
      final sent = _puts(server).single;
      expect(jsonDecode(sent.body), {'open': true});
      expect(sent.headers['Idempotency-Key'], key);
      await expectLater(s.api.setFrance(s.client!, s.clientRef, s.admin!, key, true),
          throwsA(isA<ApiProblem>().having((p) => (p.code, p.uncertain), 'code', (AdminApi.franceChanged, false))));
      await expectLater(s.api.setFrance(s.client!, s.clientRef, s.admin!, 'pas-une-cle', false),
          throwsA(isA<ApiProblem>().having((p) => p.status, 'status', 400)));
      expect(_puts(server), hasLength(2), reason: 'rien ne part sans une vraie clé');
    });
  });

  testWidgets('franceOpensThenCloses : confirmation, envoi, état affiché ; refermer de même', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    server.on('GET $_path', (_) => g.json(200, maps()));
    server.on('PUT $_path/france', (_) => g.json(200, maps(france: true, franceAt: '2026-12-20T21:00:00Z')));
    server.on('PUT $_path/france', (_) => g.json(200, maps(franceAt: '2026-12-20T21:05:00Z')));
    await phone(tester, MapsPage(session: s));
    expect(find.text('Rouler dans toute la France'), findsOneWidget);
    expect(find.text('Fermé : le Cameroun et le Nord seulement.'), findsOneWidget);
    expect(tester.widget<SegmentedButton<bool>>(find.byKey(const ValueKey('france'))).selected, {false});
    await tester.ensureVisible(find.byKey(const ValueKey('france')));
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('france')), matching: find.text('Ouvert')));
    await tester.pumpAndSettle();
    expect(find.text('Ouvrir toute la France ?'), findsOneWidget);
    expect(find.textContaining('Nord-Pas-de-Calais'), findsOneWidget, reason: 'he knows where our engine has roads');
    await tester.tap(find.widgetWithText(FilledButton, 'Ouvrir'));
    await settle(tester);
    expect(jsonDecode(_puts(server).single.body), {'open': true});
    expect(find.text('Toute la France : ouverte.'), findsOneWidget);
    expect(tester.widget<SegmentedButton<bool>>(find.byKey(const ValueKey('france'))).selected, {true});
    expect(find.textContaining('Ouvert depuis le'), findsOneWidget);
    // He closes it himself.
    await tester.ensureVisible(find.byKey(const ValueKey('france')));
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('france')), matching: find.text('Fermé')));
    await tester.pumpAndSettle();
    expect(find.text('Refermer toute la France ?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Refermer'));
    await settle(tester);
    final sent = _puts(server).toList();
    expect(sent.map((r) => jsonDecode(r.body)['open']), [true, false]);
    expect(sent.map((r) => r.headers['Idempotency-Key']).toSet(), hasLength(2), reason: 'two changes, two keys');
    expect(tester.widget<SegmentedButton<bool>>(find.byKey(const ValueKey('france'))).selected, {false});
    expect(find.textContaining('Fermé depuis le'), findsOneWidget);
  });

  testWidgets('franceRetriesWithTheSameKey : réponse perdue, « Réessayer » ne l’applique jamais deux fois', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    server.on('GET $_path', (_) => g.json(200, maps()));
    server.on('PUT $_path/france', (_) => throw http.ClientException('connexion coupée'));
    server.on('PUT $_path/france', (_) => g.json(200, maps(france: true, franceAt: g.now())));
    await phone(tester, MapsPage(session: s));
    await tester.ensureVisible(find.byKey(const ValueKey('france')));
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('france')), matching: find.text('Ouvert')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Ouvrir'));
    await settle(tester);
    expect(find.textContaining('Pas de réponse fiable du serveur'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Réessayer : ouvrir toute la France'));
    await settle(tester);
    final sent = _puts(server).toList();
    expect(sent, hasLength(2));
    expect(sent.map((r) => r.headers['Idempotency-Key']).toSet(), hasLength(1));
    expect(find.text('Toute la France : ouverte.'), findsOneWidget);
    expect(mapsMessage(const ApiProblem(409, AdminApi.franceChanged)), startsWith('L’ouverture de la France a changé'));
  });

  testWidgets('client : PUT sur le public avec sa clé et le corps exact ; rien ne part pour un autre public ou une autre carte',
      (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    final key = randomKey();
    server.on('PUT $_path/drivers', (_) => g.json(200, maps(drivers: choice('ouimoon', previous: 'google', at: g.now()), left: 19)));
    server.on('PUT $_path/drivers', (_) => g.json(200, maps()));
    await tester.runAsync(() async {
      expect((await s.api.setMap(s.client!, s.clientRef, s.admin!, key, 'drivers', 'ouimoon')).drivers.provider, 'ouimoon');
      final sent = _puts(server).single;
      expect(jsonDecode(sent.body), {'provider': 'ouimoon'});
      expect(sent.headers['Idempotency-Key'], key);
      await expectLater(s.api.setMap(s.client!, s.clientRef, s.admin!, key, 'drivers', 'ouimoon'),
          throwsA(isA<ApiProblem>().having((p) => (p.code, p.uncertain), 'code', (AdminApi.mapChanged, false))));
      for (final (audience, provider) in [('riders', 'ouimoon'), ('drivers', 'mapbox'), ('Drivers', 'google')]) {
        await expectLater(s.api.setMap(s.client!, s.clientRef, s.admin!, key, audience, provider),
            throwsA(isA<ApiProblem>().having((p) => p.status, 'status', 400)));
      }
      await expectLater(s.api.setMap(s.client!, s.clientRef, s.admin!, 'pas-une-cle', 'drivers', 'google'),
          throwsA(isA<ApiProblem>().having((p) => p.status, 'status', 400)));
      expect(_puts(server), hasLength(2), reason: 'rien ne part hors des deux publics et des deux cartes');
    });
  });

  testWidgets('showsBothChoices : les deux cartes, la carte de chacun, le moteur, les appels du jour et les changements restants',
      (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    server.on('GET $_path', (_) => g.json(200, maps(drivers: choice('ouimoon', previous: 'google', at: '2026-12-20T09:00:00Z'), left: 19)));
    await phone(tester, MapsPage(session: s));
    expect(find.text('Carte des passagers'), findsOneWidget);
    expect(find.text('Carte des chauffeurs'), findsOneWidget);
    expect(_segments(tester, 'passengers').selected, {'google'});
    expect(_segments(tester, 'drivers').selected, {'ouimoon'});
    expect(find.textContaining('Notre moteur répond'), findsOneWidget);
    expect(find.textContaining('123 sur 1\u202f000'), findsOneWidget);
    expect(find.textContaining('45 sur 300'), findsOneWidget);
    expect(find.text('Changements restants aujourd’hui : 19 sur 20'), findsOneWidget);
    expect(find.textContaining('avant : Google'), findsOneWidget);
  });

  testWidgets('aRefusedChoiceIsGreyedWithItsReason : un choix impossible est grisé, avec sa raison en clair', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    server.on('GET $_path', (_) => g.json(200, maps(passengers: choice('google', refused: 'MAPS_ENGINE_DOWN'),
        drivers: choice('google', refused: 'MAPS_ENGINE_DOWN'), engine: false)));
    await phone(tester, MapsPage(session: s));
    for (final audience in ['passengers', 'drivers']) {
      final ours = _segments(tester, audience).segments.singleWhere((segment) => segment.value == 'ouimoon');
      expect(ours.enabled, isFalse, reason: audience);
    }
    expect(find.text('Notre moteur ne répond pas : la carte Ouimoon n’est pas possible pour l’instant.'), findsNWidgets(2));
    expect(find.textContaining('Notre moteur ne répond pas.'), findsOneWidget);
    expect(mapsMessage(const ApiProblem(409, 'MAPS_PLACES_MISSING')), 'La liste de nos lieux manque sur le serveur.');
    expect(mapsMessage(const ApiProblem(409, 'MAPS_GOOGLE_KEY_MISSING')), 'La clé Google du serveur manque.');
    expect(mapsMessage(const ApiProblem(429, 'RATE_LIMITED')), '20 changements par jour au plus. Réessaie demain.');
  });

  testWidgets('confirmsThenSendsWithOneKey : confirmation, réponse perdue, « Réessayer » avec la même clé', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    server.on('GET $_path', (_) => g.json(200, maps()));
    server.on('PUT $_path/drivers', (_) => throw http.ClientException('connexion coupée'));
    server.on('PUT $_path/drivers', (_) => g.json(200, maps(drivers: choice('ouimoon', previous: 'google', at: g.now()), left: 19)));
    await phone(tester, MapsPage(session: s));
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('map-drivers')), matching: find.text('Ouimoon')));
    await tester.pumpAndSettle();
    expect(find.text('Passer la carte des chauffeurs sur Ouimoon ?'), findsOneWidget);
    expect(find.text('Les courses en cours gardent leur carte.'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Changer la carte'));
    await settle(tester);
    expect(find.textContaining('Pas de réponse fiable du serveur'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Réessayer : Ouimoon pour les chauffeurs'));
    await settle(tester);
    final sent = _puts(server).toList();
    expect(sent, hasLength(2));
    expect(sent.map((r) => r.headers['Idempotency-Key']).toSet(), hasLength(1), reason: 'la même clé : jamais appliqué deux fois');
    expect(sent.every((r) => r.url.path == '$_path/drivers' && jsonDecode(r.body)['provider'] == 'ouimoon'), isTrue);
    expect(_segments(tester, 'drivers').selected, {'ouimoon'});
    expect(find.text('Carte des chauffeurs : Ouimoon.'), findsOneWidget);
  });

  testWidgets('onlyTheFounderSeesIt : sans HABILITATIONS, pas d’entrée « Cartes »', (tester) async {
    Future<AgentSession> of(List<String> functions) async => (await tester.runAsync(() => g.ready(functions)))!.$2;
    expect(sectionsFor(await of(['HABILITATIONS'])), contains(AdminSection.maps));
    for (final functions in [['ASSISTANCE'], ['TEAM', 'AUDIT', 'STATISTICS'], ['FINANCE', 'ADMISSION']]) {
      expect(sectionsFor(await of(functions)), isNot(contains(AdminSection.maps)), reason: functions.join(', '));
    }
  });
}
