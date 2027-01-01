import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:waka_admin/src/access_switches.dart';
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/settings_page.dart';
import 'package:waka_admin/src/withdrawal_minimum_card.dart';

import 'governance_test.dart' as g;
import 'settings_test.dart' show settle, window;
import 'statistics_test.dart' show nb;

const _path = '/api/v1/admin/settings/withdrawal-minimum';

/// The server's answer (K104).
Map<String, Object?> minimum({int xaf = 2000, int lowest = 500, String? at, String? by}) =>
    {'minimumXaf': xaf, 'lowestXaf': lowest, 'highestXaf': 10000, 'stepXaf': 100, 'updatedAt': at, 'updatedBy': by};

Iterable<http.Request> _puts(g.Server server) => server.requests.where((r) => r.method == 'PUT' && r.url.path == _path);

Future<void> mount(WidgetTester tester, Widget page, {Size size = const Size(360, 1400), double scale = 1}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: MediaQuery(
      data: MediaQueryData(size: size, textScaler: TextScaler.linear(scale)), child: Scaffold(body: page))));
  await settle(tester);
}

void main() {
  final field = find.byKey(const ValueKey('withdrawal-minimum-field'));

  test('lecture stricte : de 500 à 10 000\u00a0F par centaines, un poste et jamais une adresse pour dire qui', () {
    final first = WithdrawalMinimum.parse(minimum());
    expect((first.xaf, first.updatedAt, first.updatedBy), (2000, null, null));
    for (final (reason, bad) in <(String, Map<String, Object?>)>[
      ('un champ inconnu', {...minimum(), 'email': 'christian.ndzana@gmail.com'}),
      ('un champ manquant', {...minimum()}..remove('stepXaf')),
      ('sous 500\u00a0F', minimum(xaf: 400)),
      ('au-delà de 10 000\u00a0F', minimum(xaf: 10100)),
      ('hors des centaines', minimum(xaf: 1050)),
      ('un nombre à virgule', {...minimum(), 'minimumXaf': 1000.5}),
      ('d’autres limites', {...minimum(), 'lowestXaf': 100}),
      ('un autre pas', {...minimum(), 'stepXaf': 50}),
      ('une date sans auteur', minimum(at: '2026-12-28T20:00:00Z')),
      ('une adresse pour dire qui', minimum(at: '2026-12-28T20:00:00Z', by: 'christian.ndzana@gmail.com')),
    ]) {
      expect(() => WithdrawalMinimum.parse(bad), throwsA(isA<ResponseShapeError>()), reason: reason);
    }
  });

  testWidgets('client : le corps exact et sa clé ; rien ne part hors des limites ; une autre valeur n’est pas « incertaine »',
      (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    final key = randomKey();
    server.on('PUT $_path', (_) => g.json(200, minimum(xaf: 1000, at: g.now(), by: 'Fondateur')));
    server.on('PUT $_path', (_) => g.json(200, minimum(xaf: 1500, at: g.now(), by: 'Fondateur')));
    server.on('PUT $_path', (_) => g.json(200, {...minimum(xaf: 1000), 'extra': true}));
    await tester.runAsync(() async {
      Future<WithdrawalMinimum> set(int xaf, [String? other]) =>
          s.api.setWithdrawalMinimum(s.client!, s.clientRef, s.admin!, other ?? key, xaf);
      expect((await set(1000)).xaf, 1000);
      final sent = _puts(server).single;
      expect(jsonDecode(sent.body), {'minimumXaf': 1000});
      expect(sent.headers['Idempotency-Key'], key);
      expect(sent.headers['X-Waka-Admin-Session'], g.adminToken);
      await expectLater(set(1000), throwsA(isA<ApiProblem>()
          .having((p) => (p.code, p.uncertain), 'code', (AdminApi.settingChanged, false))));
      await expectLater(set(1000), throwsA(isA<ApiProblem>().having((p) => p.uncertain, 'uncertain', isTrue)));
      for (final xaf in [0, -1000, 499, 1050, 10100, 200000]) {
        await expectLater(set(xaf), throwsA(isA<ApiProblem>().having((p) => p.code, 'code', 'SETTING_OUT_OF_RANGE')));
      }
      await expectLater(set(1000, 'pas-une-cle'), throwsA(isA<ApiProblem>().having((p) => p.status, 'status', 400)));
      expect(_puts(server), hasLength(3), reason: 'hors des limites ou sans clé valable, rien ne part');
    });
  });

  testWidgets('carte : baisser, avec ce que cela change, et la même clé après une réponse perdue', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    server.on('GET $_path', (_) => g.json(200, minimum()));
    server.on('PUT $_path', (_) => throw http.ClientException('connexion coupée'));
    server.on('PUT $_path', (_) => g.json(200, minimum(xaf: 1000, at: '2026-12-28T20:30:00Z', by: 'Fondateur')));
    await mount(tester, SingleChildScrollView(child: WithdrawalMinimumCard(session: s)));
    expect(find.text('Minimum de retrait'), findsOneWidget);
    expect(find.text('Actuellement : 2${nb}000\u00a0F'), findsOneWidget);
    expect(find.text('Valeur de départ, jamais changée.'), findsOneWidget);
    final save = find.widgetWithText(FilledButton, 'Enregistrer');
    bool open() => tester.widget<FilledButton>(save).onPressed != null;
    expect(open(), isFalse, reason: 'rien à enregistrer tant que la valeur ne change pas');
    for (final wrong in ['', '0', '400', '1050', '10100']) {
      await tester.enterText(field, wrong);
      await tester.pump();
      expect(open(), isFalse, reason: wrong);
      expect(find.text('Écris une somme de 500 à 10${nb}000\u00a0F, par centaines.'), findsOneWidget, reason: wrong);
    }
    await tester.tap(find.widgetWithText(ChoiceChip, '1${nb}000\u00a0F'));
    await tester.pump();
    expect(open(), isTrue);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Changer le minimum ?'), findsOneWidget);
    expect(find.textContaining('à partir de 1${nb}000\u00a0F, au lieu de 2${nb}000\u00a0F'), findsOneWidget);
    expect(find.textContaining('la part fixe des frais pèse plus'), findsOneWidget);
    await tester.tap(find.text('Retour'));
    await tester.pumpAndSettle();
    expect(_puts(server), isEmpty, reason: 'rien ne part sans confirmation');
    await tester.tap(save);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Changer le minimum'));
    await settle(tester);
    expect(find.textContaining('le changement ne sera pas appliqué deux fois'), findsOneWidget);
    await tester.tap(find.text('Réessayer : 1${nb}000\u00a0F'));
    await settle(tester);
    final keys = [for (final r in _puts(server)) r.headers['Idempotency-Key']];
    expect(keys, hasLength(2));
    expect(keys.toSet(), hasLength(1), reason: 'jamais deux changements pour un');
    expect(find.text('Minimum enregistré : 1${nb}000\u00a0F, dès maintenant.'), findsOneWidget);
    expect(find.text('Actuellement : 1${nb}000\u00a0F'), findsOneWidget);
    expect(find.text('Changé le lundi 28 décembre à 21:30, heure de Douala, par Fondateur.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('carte : avec des frais plus hauts, rien sous le montant qu’ils laissent possible', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    server.on('GET $_path', (_) => g.json(200, minimum(lowest: 800)));
    await mount(tester, SingleChildScrollView(child: WithdrawalMinimumCard(session: s)));
    expect(find.widgetWithText(ChoiceChip, '500\u00a0F'), findsNothing);
    expect(find.widgetWithText(ChoiceChip, '1${nb}000\u00a0F'), findsOneWidget);
    expect(find.textContaining('un retrait de moins de 800\u00a0F ne laisserait presque rien'), findsOneWidget);
    bool open() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Enregistrer')).onPressed != null;
    await tester.enterText(field, '700');
    await tester.pump();
    expect(open(), isFalse);
    expect(find.text('Écris une somme de 800 à 10${nb}000\u00a0F, par centaines.'), findsOneWidget);
    await tester.enterText(field, '800');
    await tester.pump();
    expect(open(), isTrue);
  });

  testWidgets('carte : réponse perdue mais changement fait, la somme relue le dit et rien n’est renvoyé', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    server.on('GET $_path', (_) => g.json(200, minimum()));
    server.on('GET $_path', (_) => g.json(200, minimum(xaf: 500, at: '2026-12-28T20:30:00Z', by: 'Fondateur')));
    server.on('PUT $_path', (_) => throw http.ClientException('connexion coupée'));
    await mount(tester, SingleChildScrollView(child: WithdrawalMinimumCard(session: s)));
    await tester.enterText(field, '500');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Changer le minimum'));
    await settle(tester);
    await settle(tester);
    expect(find.text('Minimum enregistré : 500\u00a0F, dès maintenant.'), findsOneWidget);
    expect(find.text('Actuellement : 500\u00a0F'), findsOneWidget);
    expect(find.textContaining('Réessayer'), findsNothing);
    expect(_puts(server), hasLength(1));
  });

  testWidgets('carte : monter prévient que les petites sommes restent bloquées ; un refus est dit en français', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    server.on('GET $_path', (_) => g.json(200, minimum()));
    server.on('PUT $_path', (_) => g.problem(422, 'SETTING_OUT_OF_RANGE'));
    await mount(tester, SingleChildScrollView(child: WithdrawalMinimumCard(session: s)));
    await tester.enterText(field, '5000');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Une personne qui a moins de 5${nb}000\u00a0F ne pourra plus les retirer'), findsOneWidget);
    expect(find.textContaining('la part fixe des frais'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Changer le minimum'));
    await settle(tester);
    expect(find.text('Écris une somme de 500 à 10${nb}000\u00a0F, par centaines.'), findsOneWidget);
    expect(find.textContaining('Réessayer :'), findsNothing, reason: 'un refus net ne se renvoie pas');
  });

  for (final (size, scale) in const [(Size(280, 1500), 1.0), (Size(320, 1500), 1.6), (Size(800, 900), 1.0), (Size(1280, 900), 1.0)]) {
    testWidgets('« Réglages » ${size.width.toInt()} px, texte ×$scale : la carte tient, à côté des autres', (tester) async {
      final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
      server.on('GET $_path', (_) => g.json(200, minimum()));
      server.on('GET /api/v1/admin/settings/payment-dispute-window', (_) => g.json(200, window()));
      await mount(tester, SettingsPage(session: s), size: size, scale: scale);
      expect(find.text('Minimum de retrait'), findsOneWidget);
      expect(find.text('Actuellement : 2${nb}000\u00a0F'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  test('chaque droit a un nom, une explication et une place dans la liste des accès, sauf le rôle du fondateur', () {
    final listed = [for (final group in accessGroups.values) ...group];
    expect(listed.toSet(), functionLabels.keys.toSet()..remove('HABILITATIONS'));
    expect(listed.toSet(), hasLength(listed.length), reason: 'une seule place chacun');
    for (final f in listed) {
      expect(functionDetails[f], isNotNull, reason: f);
    }
  });
}
