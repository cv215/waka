import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/driver_pieces_page.dart';
import 'package:waka_admin/src/end_date.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/pages.dart';
import 'package:waka_admin/src/review_reasons.dart';
import 'package:waka_admin/src/tasks.dart';

import 'governance_test.dart' as g;
import 'vehicle_conditions_test.dart' show settle;

/// Founder, 16 December 2026 (K58): the pieces sent by drivers already approved. The rules are the server's
/// (DriverPiecesMySqlVerificationTest); here, what the administration reads, shows and sends.
String ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();

Map<String, Object?> piece({String? pieceId, String kind = 'document', String code = 'INSURANCE', String? fileId, String? until = '2027-06-30',
    bool expired = false, Duration age = const Duration(hours: 3), bool own = false, String firstName = 'Paul'}) => {
  'pieceId': pieceId ?? g.id(), 'kind': kind, 'code': code, 'document': kind == 'photo' ? null : 'Attestation du véhicule en cours de validité',
  'fileId': fileId ?? g.id(), 'validUntil': kind == 'photo' ? null : until, 'expired': expired, 'sentAt': ago(age), 'applicationId': g.id(),
  'category': 'taxi', 'firstName': firstName, 'brand': 'Toyota', 'model': 'Corolla', 'color': 'Jaune', 'year': 2019, 'own': own,
};

Map<String, Object?> page(List<Map<String, Object?>> items, [String? next]) => {'items': items, 'next': next};

/// A real JPEG of four grey points: the page refuses anything else.
final jpeg = base64Decode('/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAFA3PEY8MlBGQUZaVVBfeMiCeG5uePWvuZHI////////////////////////////////////////////////////'
    'wAALCAACAAIBAREA/8QAFAABAAAAAAAAAAAAAAAAAAAAAP/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AP//Z');

void size(WidgetTester tester, Size value) {
  tester.view.physicalSize = value;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  test('lecture stricte : seize champs, pièces et vues connues, aucun compte ni plaque', () {
    final (items, next) = DriverPieceItem.parsePage(page([piece(), piece(kind: 'photo', code: 'PH02')]));
    expect((items.first.name, items.last.name, next), ('Attestation d’assurance', 'Photo « Arrière avec plaque lisible »', null));
    expect(items.first.car, 'Toyota · Corolla · Jaune · 2019');
    final twice = g.id();
    for (final bad in <List<Map<String, Object?>>>[
      [{...piece(), 'accountId': g.id()}],
      [{...piece(), 'registration': 'CE 3187 TX'}],
      [Map.of(piece())..remove('own')],
      [{...piece(), 'kind': 'video'}],
      [{...piece(), 'kind': 'photo'}],
      [{...piece(kind: 'photo', code: 'PH02'), 'code': 'PH09'}],
      [{...piece(), 'fileId': '../../etc/passwd'}],
      [{...piece(), 'expired': 'no'}],
      [{...piece(), 'category': 'moto'}],
      [piece(pieceId: twice), piece(pieceId: twice)],
      List.generate(51, (_) => piece()),
    ]) {
      expect(() => DriverPieceItem.parsePage(page(bad)), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
    expect(() => DriverPieceItem.parsePage([piece()]), throwsA(isA<ResponseShapeError>()));
    expect(() => DriverPieceItem.parsePage(page([], 'x&y=1')), throwsA(isA<ResponseShapeError>()));
  });

  testWidgets('une décision ou un curseur mal formé ne part pas', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    final item = DriverPieceItem.parsePage(page([piece()])).$1.single, before = server.requests.length;
    for (final (action, reason) in [('accept', 'DOCUMENT_EXPIRED'), ('request_correction', null), ('request_correction', 'flou'), ('refuse', null)]) {
      await tester.runAsync(() => expectLater(s.api.decideDriverPiece(s.client!, s.clientRef, s.admin!, g.id(), item, action, reason),
          throwsA(isA<ApiProblem>().having((p) => p.status, 'status', 400))));
    }
    await tester.runAsync(() => expectLater(s.api.driverPieces(s.client!, s.clientRef, s.admin!, after: '1&admin=1'), throwsA(isA<Object>())));
    expect(server.requests.length, before, reason: 'nothing sent');
  });

  testWidgets('file puis examen : l’image d’abord, accepter, puis retour à la file relue', (tester) async {
    size(tester, const Size(390, 2400));
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    final waiting = g.id(), file = g.id(), decisions = '/api/v1/admin/driver-pieces/$waiting/decisions';
    server.on('GET /api/v1/admin/driver-pieces', (_) => g.json(200, page([piece(pieceId: waiting, fileId: file, age: const Duration(days: 2)),
      piece(kind: 'photo', code: 'PH01', firstName: 'Aline')])));
    server.on('GET /api/v1/admin/driver-pieces', (_) => g.json(200, page([piece(kind: 'photo', code: 'PH01', firstName: 'Aline')])));
    server.on('GET /api/v1/admin/driver-documents/$file/content', (_) => http.Response.bytes(jpeg, 200,
        headers: {'content-type': 'image/jpeg', 'cache-control': 'no-store'}));
    server.on('POST $decisions', (_) => g.json(200, {'pieceId': waiting, 'state': 'accepted', 'reasonCode': null, 'decidedAt': g.now(),
      'idempotentReplay': false}));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: DriverPiecesQueuePage(session: s)));
    await settle(tester);
    expect(find.text('Photo « Avant » · Aline'), findsOneWidget);
    await tester.tap(find.text('Attestation d’assurance · Paul'));
    await settle(tester);
    expect(server.requests.where((r) => r.url.path.endsWith('/content')), isEmpty, reason: 'read only on request');
    final save = find.widgetWithText(FilledButton, 'Enregistrer la décision');
    expect(tester.widget<FilledButton>(save).onPressed, isNull, reason: 'nobody accepts a piece without having seen it');
    expect(find.text('Valable jusqu’au 30/06/2027, d’après le chauffeur : compare avec la pièce.'), findsOneWidget);
    await tester.tap(find.text('Afficher la pièce (lecture tracée)'));
    await settle(tester);
    expect(find.text('Agrandir'), findsOneWidget);
    await tester.tap(save);
    await settle(tester);
    final post = server.requests.singleWhere((r) => r.method == 'POST' && r.url.path == decisions);
    expect(jsonDecode(post.body), {'action': 'accept', 'reasonCode': ''});
    expect(post.headers['X-Waka-Admin-Session'], g.adminToken);
    expect(find.text('Attestation d’assurance · Paul'), findsNothing, reason: 'back on the list, read again');
    expect(tester.takeException(), isNull);
  });

  test('date de fin : seulement une vraie date, pas passée, ou « aucune »', () {
    final now = DateTime.now().toUtc().add(const Duration(hours: 1)), year = now.year;
    String? wire(String text) => (EndDateEntry()..text = text).wire;
    expect(wire('12/05/${year + 4}'), '${year + 4}-05-12');
    expect(wire(frenchDay(now)), '$year-${'${now.month}'.padLeft(2, '0')}-${'${now.day}'.padLeft(2, '0')}', reason: 'valable jusqu’à ce soir');
    for (final bad in ['', '12/05', '12/05/31', '31/02/${year + 4}', '12/13/${year + 4}', '00/01/${year + 4}', '12/05/${year - 1}', '12/05/${year + 60}']) {
      expect(wire(bad), isNull, reason: bad);
    }
    expect((EndDateEntry()..text = '12/05/${year - 1}'..none = true).wire, 'none');
  });

  testWidgets('permis : la date lue est demandée une fois la pièce affichée, même expirée d’après le chauffeur', (tester) async {
    size(tester, const Size(320, 2600));
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    final year = DateTime.now().year;
    final item = DriverPieceItem.parsePage(page([piece(code: 'DRIVING_LICENCE', until: '${year - 1}-06-30', expired: true)])).$1.single;
    final decisions = '/api/v1/admin/driver-pieces/${item.pieceId}/decisions', before = server.requests.length;
    for (final (action, reason, date) in [('accept', null, null), ('request_correction', 'DOCUMENT_EXPIRED', 'none')]) {
      await tester.runAsync(() => expectLater(s.api.decideDriverPiece(s.client!, s.clientRef, s.admin!, g.id(), item, action, reason, endDate: date),
          throwsA(isA<ApiProblem>())));
    }
    expect(server.requests.length, before, reason: 'nothing sent');
    server.on('GET /api/v1/admin/driver-documents/${item.fileId}/content', (_) => http.Response.bytes(jpeg, 200,
        headers: {'content-type': 'image/jpeg', 'cache-control': 'no-store'}));
    server.on('POST $decisions', (_) => g.problem(503, 'SERVICE_UNAVAILABLE'));
    server.on('POST $decisions', (_) => g.json(200, {'pieceId': item.pieceId, 'state': 'accepted', 'reasonCode': null, 'decidedAt': g.now(),
      'idempotentReplay': false}));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: DriverPieceReviewPage(session: s, item: item)));
    await settle(tester);
    final save = find.widgetWithText(FilledButton, 'Enregistrer la décision'), field = find.widgetWithText(TextField, 'Date de fin lue sur la pièce');
    expect(find.text('Motif, lu par le chauffeur :'), findsOneWidget, reason: 'expirée : correction proposée');
    await tester.tap(find.widgetWithText(ChoiceChip, 'Accepter'));
    await settle(tester);
    expect(field, findsNothing, reason: 'd’abord l’image');
    await tester.tap(find.text('Afficher la pièce (lecture tracée)'));
    await settle(tester);
    expect(find.text('Le chauffeur a écrit 30/06/${year - 1}.'), findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, isEmpty, reason: 'jamais recopiée');
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await tester.enterText(field, '3102${year + 2}');
    await settle(tester);
    expect(find.text('Cette date n’existe pas.'), findsOneWidget);
    await tester.enterText(field, '3006${year + 2}');
    await settle(tester);
    expect(find.text('Différente de celle du chauffeur : c’est la tienne qui sera gardée.'), findsOneWidget);
    await tester.tap(save);
    await settle(tester);
    // « Aucune » is another decision: another key.
    await tester.tap(find.text('Aucune date de fin sur la pièce'));
    await settle(tester);
    expect(find.text('Le chauffeur avait écrit 30/06/${year - 1} : elle sera effacée.'), findsOneWidget);
    await tester.tap(save);
    await settle(tester);
    final posts = server.requests.where((r) => r.method == 'POST' && r.url.path == decisions).toList();
    expect([for (final p in posts) jsonDecode(p.body)], [
      {'action': 'accept', 'reasonCode': '', 'endDate': '${year + 2}-06-30'},
      {'action': 'accept', 'reasonCode': '', 'endDate': 'none'},
    ]);
    expect(posts.first.headers['Idempotency-Key'], isNot(posts.last.headers['Idempotency-Key']));
    expect(tester.takeException(), isNull);
  });

  testWidgets('demander une correction : motif proposé, même clé après une réponse perdue', (tester) async {
    size(tester, const Size(1200, 2400));
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    final item = DriverPieceItem.parsePage(page([piece(code: 'DRIVING_LICENCE')])).$1.single;
    final decisions = '/api/v1/admin/driver-pieces/${item.pieceId}/decisions';
    server.on('POST $decisions', (_) => g.problem(503, 'SERVICE_UNAVAILABLE'));
    server.on('POST $decisions', (_) => g.problem(409, 'ALREADY_DECIDED'));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: DriverPieceReviewPage(session: s, item: item)));
    await tester.tap(find.text('Demander une correction'));
    await tester.pump();
    expect(find.text('Catégorie de permis insuffisante'), findsOneWidget);
    expect(find.textContaining('(refus)'), findsNothing, reason: 'nothing is refused here: the driver keeps driving');
    await tester.tap(find.text('Nom différent du compte'));
    await tester.pump();
    final save = find.widgetWithText(FilledButton, 'Enregistrer la décision');
    await tester.tap(save);
    await settle(tester);
    expect(find.text('Service momentanément indisponible.'), findsOneWidget);
    await tester.tap(save);
    await settle(tester);
    expect(find.textContaining('a déjà reçu une décision'), findsOneWidget);
    final posts = server.requests.where((r) => r.method == 'POST' && r.url.path == decisions).toList();
    expect(posts, hasLength(2));
    expect(posts[0].headers['Idempotency-Key'], posts[1].headers['Idempotency-Key']);
    expect(jsonDecode(posts[1].body), {'action': 'request_correction', 'reasonCode': 'NAME_MISMATCH'});
    await tester.tap(find.text('Non conforme ou falsifiée'));
    await tester.pump();
    expect(find.byKey(const Key('piece-ask-withdrawal')), findsOneWidget, reason: 'the only way to stop him is the withdrawal');
  });

  testWidgets('pièce expirée pendant l’attente : seule la correction « Expirée » est proposée', (tester) async {
    size(tester, const Size(1200, 2400));
    final (_, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    final item = DriverPieceItem.parsePage(page([piece(until: '2026-12-01', expired: true)])).$1.single;
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: DriverPieceReviewPage(session: s, item: item)));
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Accepter')).onSelected, isNull);
    expect(tester.widget<RadioGroup<String>>(find.byType(RadioGroup<String>)).groupValue, 'DOCUMENT_EXPIRED');
  });

  // The server keeps its own closed lists (DriverPieces.java): a reason offered here and refused there would block the agent.
  test('les motifs proposés sont exactement ceux que le serveur accepte', () {
    const photos = {'PLATE_UNREADABLE', 'PHOTO_UNUSABLE', 'PHOTO_FRAMING', 'PHOTO_VEHICLE_MISMATCH', 'VEHICLE_NOT_ELIGIBLE'};
    const person = {'DOCUMENT_UNREADABLE', 'DOCUMENT_INCOMPLETE', 'DOCUMENT_EXPIRED', 'DOCUMENT_WRONG_TYPE', 'NAME_MISMATCH',
      'LICENCE_CATEGORY_WRONG', 'DOCUMENT_FALSIFIED'};
    const vehicle = {'DOCUMENT_UNREADABLE', 'DOCUMENT_INCOMPLETE', 'DOCUMENT_EXPIRED', 'DOCUMENT_WRONG_TYPE', 'VEHICLE_MISMATCH',
      'INSURANCE_NOT_COVERING', 'VEHICLE_NOT_ELIGIBLE', 'DOCUMENT_FALSIFIED'};
    Set<String> offered(ItemKind kind, Iterable<String> keys) => {for (final key in keys) for (final o in itemOptions(kind, key)) o.code};
    expect(offered(ItemKind.photo, photoViews), photos);
    expect(offered(ItemKind.personDocument, ['IDENTITY', 'DRIVING_LICENCE']), person);
    expect(offered(ItemKind.vehicleDocument, ['REGISTRATION_CERTIFICATE', 'INSURANCE', 'TECHNICAL_INSPECTION']), vehicle);
  });

  testWidgets('« À traiter » : une seule ligne pour toutes les pièces, qui ouvre la file ; « Candidatures » la montre aussi', (tester) async {
    size(tester, const Size(390, 2600));
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    server.on('GET /api/v1/admin/work-items', (_) => g.json(200, {'items': [], 'next': null}));
    server.on('GET /api/v1/admin/driver-pieces', (_) => g.json(200, page([piece(age: const Duration(days: 3, hours: 1)), piece(code: 'TECHNICAL_INSPECTION')])));
    final board = TaskBoard(s);
    await tester.runAsync(board.load);
    expect(board.problems, isEmpty);
    final task = board.tasks!.single;
    expect((task.key, task.title, task.pill, task.urgency), (driverPiecesTask, '2 pièces à examiner', '3 j', Urgency.urgent));
    board.dispose();

    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: QueuePage(session: s))));
    await settle(tester);
    await tester.tap(find.byKey(const Key('open-driver-pieces')));
    await settle(tester);
    expect(find.byType(DriverPiecesQueuePage), findsOneWidget);
    expect(find.text('Visite technique · Paul'), findsOneWidget);
  });

  testWidgets('sans la fonction ADMISSION, la file n’est jamais demandée', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['FINANCE'])))!;
    final board = TaskBoard(s);
    await tester.runAsync(board.load);
    expect(server.requests.where((r) => r.url.path.contains('driver-pieces')), isEmpty);
    board.dispose();
  });

  for (final format in const [Size(280, 653), Size(320, 568), Size(375, 812), Size(800, 360)]) {
    testWidgets('${format.width.toInt()}×${format.height.toInt()} : file et examen, sans débordement', (tester) async {
      size(tester, format);
      final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
      server.on('GET /api/v1/admin/driver-pieces', (_) => g.json(200, page([piece(code: 'IDENTITY', own: true), piece(expired: true, until: '2026-12-01')],
          '1765879200000000_${g.id()}')));
      await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: DriverPiecesQueuePage(session: s)));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'list');
      await tester.tap(find.text('Pièce d’identité (CNI ou passeport) · ta propre pièce'));
      await settle(tester);
      final scroll = find.descendant(of: find.byType(DriverPieceReviewPage), matching: find.byType(Scrollable)).first;
      final correct = find.text('Demander une correction');
      await tester.scrollUntilVisible(correct, 120, scrollable: scroll);
      await tester.ensureVisible(correct);
      await tester.pumpAndSettle();
      await tester.tap(correct);
      await tester.pump();
      await tester.scrollUntilVisible(find.widgetWithText(FilledButton, 'Enregistrer la décision'), 120, scrollable: scroll);
      expect(tester.takeException(), isNull, reason: 'decision with its reasons');
    });
  }
}
