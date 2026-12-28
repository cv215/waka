import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/vehicle_conditions_page.dart';

import 'admin_test.dart' show id, now;
import 'driver_pieces_test.dart' show jpeg;
import 'governance_test.dart' as g;

/// Founder, 11 December 2026: each approved driver classes his car (Correct, Bon, Excellent); examiners (ADMISSION)
/// validate it after the photos of the approved file, or refuse it with a reason. The rules are the server's
/// (VehicleConditionMySqlVerificationTest); here, what the administration reads, shows and sends.
Map<String, Object?> item({String? declarationId, int level = 3, String? declaredAt, int? validated, List<Object?>? photos}) => {
  'declarationId': declarationId ?? id(), 'level': level, 'declaredAt': declaredAt ?? now(), 'firstName': 'Paul',
  'brand': 'Toyota', 'model': 'Corolla', 'color': 'Grise', 'year': 2019, 'validatedLevel': validated, 'applicationId': id(),
  'photos': photos ?? [{'view': 'PH01', 'fileId': id()}, {'view': 'PH05', 'fileId': id()}],
};

Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

void main() {
  test('lecture stricte de la file : niveaux 1 à 3, vues de photos connues, aucun compte ni plaque', () {
    final items = VehicleConditionItem.parseList([item(), item(level: 1, validated: 2, photos: [])]);
    expect(items.first.car, 'Toyota · Corolla · Grise · 2019');
    expect(items.first.photos.map((p) => p.$1), ['PH01', 'PH05']);
    expect(items.last.validatedLevel, 2);
    for (final bad in [
      [{...item(), 'level': 4}],
      [{...item(), 'level': 0}],
      [{...item(), 'level': '3'}],
      [{...item(), 'validatedLevel': 5}],
      [{...item(), 'accountId': id()}],
      [{...item(), 'registration': 'CE 3187 TX'}],
      [item(photos: [{'view': 'PH09', 'fileId': id()}])],
      [item(photos: [{'view': 'PH01', 'fileId': id()}, {'view': 'PH01', 'fileId': id()}])],
      [item(photos: [{'view': 'PH01', 'fileId': 'pas-un-id'}])],
      [item(declarationId: '33333333-3333-4333-8333-333333333333'), item(declarationId: '33333333-3333-4333-8333-333333333333')],
      List.generate(51, (_) => item()),
    ]) {
      expect(() => VehicleConditionItem.parseList(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
  });

  testWidgets('une décision mal formée ne part pas', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    final before = server.requests.length;
    for (final (action, reason) in [('validate', 'LEVEL_TOO_HIGH'), ('refuse', null), ('refuse', 'PAS_PROPRE'), ('accept', null)]) {
      await tester.runAsync(() => expectLater(
          s.api.decideVehicleCondition(s.client!, s.clientRef, s.admin!, id(), id(), action, reason),
          throwsA(isA<ApiProblem>().having((p) => p.status, 'status', 400))));
    }
    expect(server.requests.length, before, reason: 'nothing sent');
  });

  testWidgets('file : la plus ancienne en tête ; refuser avec un motif, une réponse perdue reprise avec la même clé', (tester) async {
    tester.view.physicalSize = const Size(390, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    final older = DateTime.now().toUtc().subtract(const Duration(hours: 5)).toIso8601String();
    final declaration = id(), photo = id();
    server.on('GET /api/v1/admin/vehicle-conditions', (_) => g.json(200, [
      item(level: 1), item(declarationId: declaration, declaredAt: older, photos: [{'view': 'PH01', 'fileId': photo}]),
    ]));
    server.on('GET /api/v1/admin/vehicle-conditions', (_) => g.json(200, [item(level: 1)]));
    server.on('GET /api/v1/admin/private-files/$photo/content', (_) => g.problem(404, 'RESOURCE_NOT_FOUND'));
    final decisions = '/api/v1/admin/vehicle-conditions/$declaration/decisions';
    server.on('POST $decisions', (_) => g.problem(503, 'SERVICE_UNAVAILABLE'));
    server.on('POST $decisions', (_) => g.json(200, {'declarationId': declaration, 'state': 'refused', 'level': 3,
      'reasonCode': 'LEVEL_TOO_HIGH', 'decidedAt': now(), 'idempotentReplay': false}));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: VehicleConditionsPage(session: s)));
    await settle(tester);
    final rows = find.textContaining(' · Paul');
    expect(tester.widget<Text>(rows.first).data, 'Excellent · Paul', reason: 'the oldest first');
    expect(find.text('Correct · Paul'), findsOneWidget);
    expect(find.textContaining('Toyota · Corolla · Grise · 2019'), findsNWidgets(2));

    await tester.tap(find.text('Excellent · Paul'));
    await settle(tester);
    expect(find.text('Niveau déclaré : Excellent'), findsOneWidget);
    expect(find.text('Comme neuve, aucune trace, climatisation qui marche'), findsOneWidget);
    expect(server.requests.where((r) => r.url.path.endsWith('/content')), isEmpty, reason: 'photos read only on request');
    await tester.tap(find.text('Voir la photo (lecture tracée)'));
    await settle(tester);
    expect(server.requests.where((r) => r.url.path == '/api/v1/admin/private-files/$photo/content'), hasLength(1),
        reason: 'through the audited route of the file photos');
    expect(find.textContaining('Élément introuvable'), findsOneWidget);

    await tester.tap(find.text('Refuser'));
    await tester.pump();
    final save = find.widgetWithText(FilledButton, 'Enregistrer la décision');
    expect(tester.widget<FilledButton>(save).onPressed, isNull, reason: 'a refusal always says why');
    await tester.ensureVisible(find.text('Niveau plus haut que ce que montrent les photos'));
    await tester.tap(find.text('Niveau plus haut que ce que montrent les photos'));
    await tester.pump();
    await tester.ensureVisible(save);
    await tester.tap(save);
    await settle(tester);
    expect(find.text('Service momentanément indisponible.'), findsOneWidget);
    await tester.tap(save);
    await settle(tester);
    final posts = server.requests.where((r) => r.method == 'POST' && r.url.path == decisions).toList();
    expect(posts, hasLength(2));
    expect(posts[0].headers['Idempotency-Key'], posts[1].headers['Idempotency-Key'], reason: 'same decision, same key');
    expect(posts[1].headers['X-Waka-Admin-Session'], g.adminToken);
    expect(jsonDecode(posts[1].body), {'action': 'refuse', 'reasonCode': 'LEVEL_TOO_HIGH'});
    expect(find.text('Excellent · Paul'), findsNothing, reason: 'back on the list, read again');
    expect(tester.takeException(), isNull);
  });

  testWidgets('valider envoie un motif vide ; déjà décidé, le dit sans « action refusée »', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    final photo = id();
    final it = VehicleConditionItem.parseList([item(validated: 2, photos: [{'view': 'PH01', 'fileId': photo}])]).single;
    final decisions = '/api/v1/admin/vehicle-conditions/${it.declarationId}/decisions';
    server.on('POST $decisions', (_) => g.problem(409, 'ALREADY_DECIDED'));
    server.on('GET /api/v1/admin/private-files/$photo/content', (_) => http.Response.bytes(jpeg, 200, headers: {'content-type': 'image/jpeg'}));
    await tester.pumpWidget(MaterialApp(home: VehicleConditionReviewPage(session: s, item: it)));
    expect(find.text('Niveau validé jusqu’ici : Bon'), findsOneWidget);
    // Never decided unseen (review of 28 December 2026).
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Enregistrer la décision')).onPressed, isNull);
    expect(find.text('Regarde d’abord les photos pour pouvoir décider.'), findsOneWidget);
    await tester.tap(find.text('Voir la photo (lecture tracée)'));
    await settle(tester);
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Enregistrer la décision'));
    await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer la décision'));
    await settle(tester);
    expect(find.textContaining('a déjà reçu une décision'), findsOneWidget);
    final post = server.requests.where((r) => r.method == 'POST' && r.url.path == decisions).single;
    expect(jsonDecode(post.body), {'action': 'validate', 'reasonCode': ''});
  });

  // Mobiles partout: the examiners may open the administration on a phone; the smallest and the lowest formats.
  for (final size in const [Size(280, 653), Size(320, 568), Size(800, 360)]) {
    testWidgets('${size.width.toInt()}×${size.height.toInt()} : file et examen d’un état, sans débordement', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
      final photo = id();
      server.on('GET /api/v1/admin/vehicle-conditions', (_) => g.json(200, [item(validated: 1, photos: [{'view': 'PH01', 'fileId': photo}])]));
      server.on('GET /api/v1/admin/private-files/$photo/content', (_) => http.Response.bytes(jpeg, 200, headers: {'content-type': 'image/jpeg'}));
      await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: VehicleConditionsPage(session: s)));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'list');
      await tester.tap(find.text('Excellent · Paul'));
      await settle(tester);
      final page = find.descendant(of: find.byType(VehicleConditionReviewPage), matching: find.byType(Scrollable)).first;
      final look = find.text('Voir la photo (lecture tracée)');
      await tester.scrollUntilVisible(look, 120, scrollable: page);
      await tester.ensureVisible(look);
      await tester.pumpAndSettle();
      await tester.tap(look);
      await settle(tester);
      final refuse = find.text('Refuser');
      await tester.scrollUntilVisible(refuse, 120, scrollable: page);
      await tester.ensureVisible(refuse);
      await tester.pumpAndSettle();
      await tester.tap(refuse);
      await tester.pump();
      final reason = find.text('Photos insuffisantes pour juger');
      await tester.scrollUntilVisible(reason, 120, scrollable: page);
      await tester.ensureVisible(reason);
      await tester.pumpAndSettle();
      await tester.tap(reason);
      await tester.pump();
      await tester.scrollUntilVisible(find.widgetWithText(FilledButton, 'Enregistrer la décision'), 120, scrollable: page);
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Enregistrer la décision')).onPressed, isNotNull);
      expect(tester.takeException(), isNull, reason: 'decision with its reasons');
    });
  }
}
