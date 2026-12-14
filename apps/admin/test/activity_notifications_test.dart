import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:waka_admin/src/activity_notifications_page.dart';
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/models.dart';

import 'governance_test.dart' as g;
import 'settings_test.dart' show phone, settle;

const _path = '/api/v1/admin/settings/activity-notifications', _metrics = '/api/v1/admin/statistics/activity-notifications';
const _nb = ' ';

/// The server's answer, as the contract of 13 December 2026 writes it.
Map<String, Object?> setting({int perDay = 5, int start = 8, int end = 20, int rides = 100, String? at, String? by}) => {
  'perDay': perDay, 'startHour': start, 'endHour': end, 'weeklyRidesMin': rides, 'maxPerDay': 10, 'earliestHour': 7, 'latestHour': 21,
  'updatedAt': at, 'updatedBy': by,
};

Map<String, Object?> metrics() {
  List<Map<String, Object?>> rows(int factor) => [
    for (final (i, kind) in activityKinds.indexed)
      {'kind': kind, 'sent': kind == 'none' ? 0 : (i + 1) * 10 * factor, 'opened': kind == 'none' ? 0 : (i + 1) * 3 * factor, 'turnedOff': i % 2},
  ];
  return {'lastSevenDays': rows(1), 'lastThirtyDays': rows(4), 'countedAt': '2026-12-14T09:00:00Z'};
}

Iterable<http.Request> _puts(g.Server server) => server.requests.where((r) => r.method == 'PUT' && r.url.path == _path);

void main() {
  test('lecture stricte : de 0 à 10 par jour, jamais la nuit, un poste et jamais une adresse pour dire qui', () {
    final first = ActivitySettings.parse(setting());
    expect((first.perDay, first.startHour, first.endHour, first.weeklyRidesMin, first.updatedBy), (5, 8, 20, 100, null));
    final changed = ActivitySettings.parse(setting(perDay: 3, at: '2026-12-14T09:00:00Z', by: 'Fondateur'));
    expect((changed.perDay, changed.updatedAt, changed.updatedBy), (3, DateTime.utc(2026, 12, 14, 9), 'Fondateur'));
    for (final (reason, bad) in <(String, Map<String, Object?>)>[
      ('un champ inconnu', {...setting(), 'email': 'christian.ndzana@gmail.com'}),
      ('un champ manquant', {...setting()}..remove('weeklyRidesMin')),
      ('onze par jour', setting(perDay: 11)),
      ('la nuit', setting(start: 6)),
      ('trop tard', setting(end: 22)),
      ('moins de deux heures', setting(start: 12, end: 13)),
      ('un seuil nul', setting(rides: 0)),
      ('une borne changée', {...setting(), 'maxPerDay': 50}),
      ('un nombre non entier', {...setting(), 'perDay': 2.5}),
      ('une date sans auteur', setting(at: '2026-12-14T09:00:00Z')),
      ('une adresse pour dire qui', setting(at: '2026-12-14T09:00:00Z', by: 'christian.ndzana@gmail.com')),
    ]) {
      expect(() => ActivitySettings.parse(bad), throwsA(isA<ResponseShapeError>()), reason: reason);
    }
    final m = ActivityMetrics.parse(metrics());
    expect(m.lastSevenDays.map((r) => r.kind).toList(), activityKinds);
    expect(m.lastThirtyDays[2].sent, 120);
    for (final (reason, bad) in <(String, Map<String, Object?>)>[
      ('un type manquant', {...metrics(), 'lastSevenDays': (metrics()['lastSevenDays'] as List).sublist(1)}),
      ('un nombre négatif', {...metrics(), 'lastSevenDays': [
        for (final row in metrics()['lastSevenDays'] as List) {...row as Map<String, Object?>, 'sent': -1}]}),
      ('une personne', {...metrics(), 'lastSevenDays': [
        for (final row in metrics()['lastSevenDays'] as List) {...row as Map<String, Object?>, 'accountId': g.id()}]}),
      ('un champ en plus', {...metrics(), 'people': []}),
    ]) {
      expect(() => ActivityMetrics.parse(bad), throwsA(isA<ResponseShapeError>()), reason: reason);
    }
  });

  testWidgets('client : PUT avec sa clé et les quatre valeurs exactes ; rien ne part hors des bornes ; une autre valeur n’est pas « incertaine »',
      (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    final key = randomKey();
    server.on('PUT $_path', (_) => g.json(200, setting(perDay: 3, start: 9, end: 19, rides: 50, at: g.now(), by: 'Fondateur')));
    server.on('PUT $_path', (_) => g.json(200, setting(perDay: 4, start: 9, end: 19, rides: 50, at: g.now(), by: 'Fondateur')));
    server.on('PUT $_path', (_) => g.json(200, {...setting(), 'extra': true}));
    await tester.runAsync(() async {
      expect((await s.api.setActivitySettings(s.client!, s.clientRef, s.admin!, key, 3, 9, 19, 50)).perDay, 3);
      final sent = _puts(server).single;
      expect(jsonDecode(sent.body), {'perDay': 3, 'startHour': 9, 'endHour': 19, 'weeklyRidesMin': 50});
      expect(sent.headers['Idempotency-Key'], key);
      await expectLater(s.api.setActivitySettings(s.client!, s.clientRef, s.admin!, key, 3, 9, 19, 50),
          throwsA(isA<ApiProblem>().having((p) => (p.code, p.uncertain), 'code', (AdminApi.settingChanged, false))));
      await expectLater(s.api.setActivitySettings(s.client!, s.clientRef, s.admin!, key, 3, 9, 19, 50),
          throwsA(isA<ApiProblem>().having((p) => p.uncertain, 'uncertain', isTrue)), reason: 'une réponse illisible');
      for (final values in [[11, 8, 20, 100], [5, 6, 20, 100], [5, 8, 22, 100], [5, 12, 13, 100], [5, 8, 20, 0]]) {
        await expectLater(s.api.setActivitySettings(s.client!, s.clientRef, s.admin!, key, values[0], values[1], values[2], values[3]),
            throwsA(isA<ApiProblem>().having((p) => p.code, 'code', 'SETTING_OUT_OF_RANGE')), reason: '$values');
      }
      expect(_puts(server), hasLength(3), reason: 'hors des bornes, rien ne part');
    });
  });

  testWidgets('carte : la valeur, qui l’a changée, une confirmation claire, la même clé après une réponse perdue', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    server.on('GET $_path', (_) => g.json(200, setting()));
    server.on('PUT $_path', (_) => throw http.ClientException('connexion coupée'));
    server.on('PUT $_path', (_) => g.json(200, setting(perDay: 3, at: '2026-12-14T09:30:00Z', by: 'Fondateur')));
    await phone(tester, SingleChildScrollView(child: ActivitySettingsCard(session: s)));

    expect(find.text('Notifications d’activité des clients'), findsOneWidget);
    expect(find.text('Actuellement : 5 par jour, de 8${_nb}h à 20${_nb}h'), findsOneWidget);
    expect(find.text('Valeur de départ, jamais changée.'), findsOneWidget);
    expect(find.textContaining('Si la colonne « Coupées » des statistiques monte, baisse le nombre par jour.'), findsOneWidget);
    FilledButton save() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Enregistrer'));
    expect(save().onPressed, isNull, reason: 'rien à enregistrer tant que rien ne change');

    await tester.tap(find.widgetWithText(ChoiceChip, '3'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('Changer le réglage ?'), findsOneWidget);
    expect(find.text('Jusqu’à 3 notifications par jour et par personne, réparties entre 8${_nb}h et 20${_nb}h (heure de Douala).'),
        findsOneWidget);
    await tester.tap(find.text('Retour'));
    await tester.pumpAndSettle();
    expect(_puts(server), isEmpty, reason: 'rien ne part sans confirmation');

    await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Changer le réglage'));
    await settle(tester);
    expect(find.text('Pas de réponse fiable du serveur. Touche « Réessayer » : le changement ne sera pas appliqué deux fois.'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Réessayer'));
    await settle(tester);
    final keys = _puts(server).map((r) => r.headers['Idempotency-Key']).toList();
    expect(keys, hasLength(2));
    expect(keys.toSet(), hasLength(1), reason: 'jamais deux changements pour un');
    expect(find.text('Réglage enregistré.'), findsOneWidget);
    expect(find.text('Actuellement : 3 par jour, de 8${_nb}h à 20${_nb}h'), findsOneWidget);
    expect(find.textContaining('par Fondateur.'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, '0'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.text('Plus aucune notification d’activité ne partira. Les alertes des courses continuent.'), findsOneWidget);
    await tester.tap(find.text('Retour'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '0');
    await tester.pump();
    expect(save().onPressed, isNull, reason: 'un seuil de 0 trajet ne part pas');
    expect(find.textContaining('un seuil de 1 à 1'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'rien ne déborde sur un Android de 360 px');
  });

  testWidgets('refus : chaque code a son message ; une lecture refusée le dit', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    server.on('GET $_path', (_) => g.problem(403, 'ACTION_NOT_ALLOWED'));
    await phone(tester, SingleChildScrollView(child: ActivitySettingsCard(session: s)));
    expect(find.text('Seul le super administrateur peut voir et changer ce réglage.'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Enregistrer'), findsNothing);
    expect(activitySettingsMessage(const ApiProblem(422, 'SETTING_OUT_OF_RANGE')),
        'Choisis de 0 à 10 notifications par jour, entre 7${_nb}h et 21${_nb}h, avec au moins deux heures d’écart.');
    expect(activitySettingsMessage(const ApiProblem(200, AdminApi.settingChanged)),
        'Le réglage a changé entre-temps : vérifie les valeurs affichées avant de recommencer.');
  });

  testWidgets('statistiques : par type, envoyées, ouvertes, la part et les coupées ; 7 ou 30 jours', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['STATISTICS'])))!;
    server.on('GET $_metrics', (_) => g.json(200, metrics()));
    await phone(tester, SingleChildScrollView(child: ActivityMetricsSection(session: s)));
    expect(find.text('Notifications d’activité'), findsOneWidget);
    for (final label in activityKindLabels.values) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('Chauffeurs près de toi'), findsOneWidget);
    expect(find.text('30%'.replaceAll('%', '$_nb%')), findsWidgets, reason: '3 ouvertes pour 10 envoyées');
    expect(find.text('210'), findsOneWidget, reason: 'le total des envoyées sur 7 jours');
    await tester.tap(find.text('30 jours'));
    await tester.pumpAndSettle();
    expect(find.text('840'), findsOneWidget, reason: 'le total sur 30 jours');
    expect(find.textContaining('Compté le'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
