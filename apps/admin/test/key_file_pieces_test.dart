import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/agent_session.dart' show randomKey;
import 'package:waka_admin/src/key_file_pieces_page.dart';
import 'package:waka_admin/src/models.dart';

import 'governance_test.dart' as g;

const _route = '/api/v1/admin/settings/key-file-pieces';
const _known = ['IDENTITY', 'DRIVING_LICENCE', 'REGISTRATION_CERTIFICATE', 'INSURANCE', 'TECHNICAL_INSPECTION', 'USE_AUTHORIZATION',
  'TRANSPORT_LICENCE', 'PUBLIC_TRANSPORT_CARD', 'IDENTITY_VIDEO', 'VEHICLE_PHOTOS'];

Map<String, Object?> _view(List<String> pieces, {bool mayChange = true, String? by}) => {'pieces': pieces, 'known': _known,
  'mayChange': mayChange, 'updatedAt': by == null ? null : '2026-12-24T09:00:00Z', 'updatedBy': by};

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

void main() {
  test('la réponse est lue strictement ; une liste impossible ne part pas', () async {
    expect(KeyFilePieces.parse(_view([])).pieces, isEmpty);
    for (final bad in [_view(['PH01']), _view(['IDENTITY', 'IDENTITY']), {..._view([]), 'mayChange': 'oui'}, {..._view([]), 'extra': 1},
      {..._view([]), 'updatedBy': 'Fondateur'}, _view([], by: 'paul.etoa@gmail.com')]) {
      expect(() => KeyFilePieces.parse(bad), throwsA(isA<ResponseShapeError>()));
    }
    for (final code in _known) {
      expect(keyPieceName(code), isNot(code), reason: 'chaque pièce a un nom en français');
    }
    final (server, s, _) = await g.ready(['ADMISSION']);
    await expectLater(s.api.setKeyFilePieces(s.client!, s.clientRef, s.admin!, randomKey(), ['IDENTITY', 'IDENTITY']), throwsA(isA<ApiProblem>()));
    expect(server.requests.where((r) => r.url.path == _route), isEmpty);
  });

  testWidgets('sur un téléphone de 320 px : ajouter, monter, retirer, enregistrer, et réessayer avec la même clé', (tester) async {
    tester.view.physicalSize = const Size(320, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    server.on('GET $_route', (_) => g.json(200, _view(['IDENTITY', 'DRIVING_LICENCE', 'IDENTITY_VIDEO'])));
    server.on('PUT $_route', (_) => g.json(200, {'pieces': 'illisible'}));
    server.on('PUT $_route', (_) => g.json(200, _view(['INSURANCE', 'IDENTITY', 'IDENTITY_VIDEO'], by: 'Suppléant')));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: KeyFilePiecesPage(session: s)));
    await _settle(tester);
    expect(find.text('Liste de départ, jamais changée.'), findsOneWidget);
    final save = find.byKey(const Key('save-key-pieces'));
    expect(tester.widget<FilledButton>(save).onPressed, isNull, reason: 'rien n’a changé');

    Finder on(String code, String action) => find.descendant(of: find.byKey(Key('key-piece-$code')), matching: find.byTooltip(action));
    await tester.tap(find.byKey(const Key('add-piece-INSURANCE')));
    await tester.pumpAndSettle();
    await tester.tap(on('DRIVING_LICENCE', 'Retirer'));
    await tester.pumpAndSettle();
    await tester.tap(on('INSURANCE', 'Monter'));
    await tester.pumpAndSettle();
    await tester.tap(on('IDENTITY', 'Descendre'));
    await tester.pumpAndSettle();
    await tester.tap(save);
    await _settle(tester);
    expect(find.text('Réessayer'), findsOneWidget);
    await tester.tap(save);
    await _settle(tester);
    final sent = server.requests.where((r) => r.method == 'PUT').toList();
    expect(sent, hasLength(2));
    expect(jsonDecode(sent.last.body), {'pieces': ['INSURANCE', 'IDENTITY', 'IDENTITY_VIDEO']});
    expect(sent.first.headers['Idempotency-Key'], sent.last.headers['Idempotency-Key']);
    expect(find.text('Liste enregistrée.'), findsOneWidget);
    expect(find.textContaining('par Suppléant.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('un examinateur lit la liste sans aucun bouton pour la changer', (tester) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    server.on('GET $_route', (_) => g.json(200, _view(['INSURANCE'], mayChange: false, by: 'Fondateur')));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: KeyFilePiecesPage(session: s)));
    await _settle(tester);
    expect(find.text('Attestation d’assurance'), findsOneWidget);
    expect(find.byTooltip('Retirer'), findsNothing);
    expect(find.byType(ActionChip), findsNothing);
    expect(find.byKey(const Key('save-key-pieces')), findsNothing);
    expect(find.textContaining('Seuls le fondateur'), findsOneWidget);
  });
}
