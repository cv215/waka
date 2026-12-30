import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/agent_session.dart' show randomKey;
import 'package:waka_admin/src/driver_file_steps_page.dart';
import 'package:waka_admin/src/models.dart';

import 'governance_test.dart' as g;

const _route = '/api/v1/admin/settings/driver-file-steps';
const _known = ['brand', 'model', 'year', 'color', 'registration', 'authorizedTotalCapacity', 'offeredPassengerSeats', 'usageRight',
  ...photoViews, 'IDENTITY', 'DRIVING_LICENCE', 'REGISTRATION_CERTIFICATE', 'INSURANCE', 'TECHNICAL_INSPECTION', 'USE_AUTHORIZATION',
  'TRANSPORT_LICENCE', 'PUBLIC_TRANSPORT_CARD', 'IDENTITY_VIDEO'];
const _essentials = ['brand', 'model', 'color', 'registration', 'offeredPassengerSeats', 'PH01', 'IDENTITY', 'DRIVING_LICENCE'];

Map<String, Object?> _view(List<String> before, {bool mayChange = true, String? by}) => {'before': before, 'known': _known,
  'locked': ['IDENTITY', 'DRIVING_LICENCE'], 'mayChange': mayChange, 'updatedAt': by == null ? null : '2026-12-25T09:00:00Z', 'updatedBy': by};

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

void main() {
  test('la réponse est lue strictement ; une liste impossible ne part pas', () async {
    expect(DriverFileSteps.parse(_view(_essentials)).before, _essentials);
    for (final bad in [_view(['IDENTITY']), _view([..._essentials, 'INCONNUE']), _view([..._essentials, 'PH01']),
      {..._view(_essentials), 'mayChange': 1}, {..._view(_essentials), 'extra': 1}, _view(_essentials, by: 'paul.etoa@gmail.com'),
      {..._view(_essentials), 'updatedBy': 'Fondateur'}]) {
      expect(() => DriverFileSteps.parse(bad), throwsA(isA<ResponseShapeError>()));
    }
    for (final code in _known) {
      expect(fileStepName(code), isNot(code), reason: 'chaque élément a un nom en français');
    }
    final (server, s, _) = await g.ready(['ADMISSION']);
    await expectLater(s.api.setDriverFileSteps(s.client!, s.clientRef, s.admin!, randomKey(), ['brand', 'brand']), throwsA(isA<ApiProblem>()));
    expect(server.requests.where((r) => r.url.path == _route), isEmpty);
  });

  testWidgets('sur un téléphone de 320 px : passer avant, passer après, la plaque suit, et réessayer avec la même clé', (tester) async {
    tester.view.physicalSize = const Size(320, 5000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    server.on('GET $_route', (_) => g.json(200, _view(_essentials)));
    server.on('PUT $_route', (_) => g.json(200, {'before': 'illisible'}));
    const wanted = ['brand', 'model', 'registration', 'offeredPassengerSeats', 'PH01', 'IDENTITY', 'DRIVING_LICENCE', 'INSURANCE'];
    server.on('PUT $_route', (_) => g.json(200, _view(wanted, by: 'Fondateur')));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: DriverFileStepsPage(session: s)));
    await _settle(tester);
    expect(find.text('8 choses à donner avant l’envoi'), findsOneWidget);
    final save = find.byKey(const Key('save-file-steps'));
    expect(tester.widget<FilledButton>(save).onPressed, isNull, reason: 'rien n’a changé');
    Finder on(String code, String choice) => find.descendant(of: find.byKey(Key('file-step-$code')), matching: find.text(choice));
    // Identity and licence never move.
    for (final code in ['IDENTITY', 'DRIVING_LICENCE']) {
      expect(on(code, 'Toujours demandé avant'), findsOneWidget);
      expect(on(code, 'Après'), findsNothing);
    }
    await tester.tap(on('color', 'Après'));
    await tester.pumpAndSettle();
    await tester.tap(on('registration', 'Après'));
    await tester.pumpAndSettle();
    expect(find.text('6 choses à donner avant l’envoi'), findsOneWidget);
    await tester.tap(on('INSURANCE', 'Avant'));
    await tester.pumpAndSettle();
    expect(find.text('8 choses à donner avant l’envoi'), findsOneWidget);
    expect(on('registration', 'Demandée avec un papier de la voiture'), findsOneWidget);
    await tester.tap(save);
    await _settle(tester);
    expect(find.text('Réessayer'), findsOneWidget);
    await tester.tap(save);
    await _settle(tester);
    final sent = server.requests.where((r) => r.method == 'PUT').toList();
    expect(sent, hasLength(2));
    expect(jsonDecode(sent.last.body), {'before': wanted});
    expect(sent.first.headers['Idempotency-Key'], sent.last.headers['Idempotency-Key']);
    expect(find.textContaining('Enregistré'), findsOneWidget);
    expect(find.textContaining('par Fondateur.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('un examinateur lit le réglage sans pouvoir le changer', (tester) async {
    tester.view.physicalSize = const Size(1280, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    server.on('GET $_route', (_) => g.json(200, _view(_essentials, mayChange: false)));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: DriverFileStepsPage(session: s)));
    await _settle(tester);
    expect(find.text('Réglage de départ, jamais changé.'), findsOneWidget);
    expect(find.byType(SegmentedButton<bool>), findsNothing);
    expect(find.byKey(const Key('save-file-steps')), findsNothing);
    expect(find.text('Cette liste se change avec l’accès « Décisions réservées ».'), findsOneWidget);
  });
}
