import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/config/local_api_configuration.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_access_page.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_hub_page.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_pieces_page.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/driver_access_models.dart';
import 'package:waka_mobile/features/identity/data/driver_document_models.dart';
import 'package:waka_mobile/features/identity/data/driver_pieces_models.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';

import 'driver_document_test.dart' as fixture;
import 'driver_hub_test.dart' show HubFixture;
import 'voyages_page_test.dart' show settle;

/// Founder, 16 December 2026 (K58): an approved driver sends the pieces he lacks and keeps driving meanwhile. Here, what
/// the phone shows and sends; the rules are the server's (DriverPiecesMySqlVerificationTest).
Map<String, Object?> document(String code, String state, {String? reason, String? until, bool waiting = false, bool? sendable,
    bool blocking = false, bool needsRegistration = false}) => {
  'kind': 'document', 'code': code, 'document': 'Document $code', 'explanation': 'Explication $code.', 'state': state,
  'reasonCode': reason, 'validUntil': until, 'sentAt': waiting ? '2026-12-16T09:00:00Z' : null, 'waiting': waiting,
  'sendable': sendable ?? (state != 'accepted' && !waiting && !needsRegistration), 'blocking': blocking,
  'needsRegistration': needsRegistration,
};

Map<String, Object?> photo(String view, String state, {String? reason, bool waiting = false}) => {
  'kind': 'photo', 'code': view, 'document': null, 'explanation': null, 'state': state, 'reasonCode': reason, 'validUntil': null,
  'sentAt': waiting ? '2026-12-16T09:00:00Z' : null, 'waiting': waiting, 'sendable': state != 'accepted' && !waiting,
  'blocking': false, 'needsRegistration': false,
};

Map<String, Object?> piecesJson(String application, List<Map<String, Object?>> pieces) => {
  'applicationId': application, 'category': 'taxi', 'pieces': pieces, 'serverTime': '2026-12-16T10:00:00Z',
};

class PiecesFixture extends HubFixture implements DriverPiecesGateway, VehiclePhotoGateway {
  PiecesFixture(super.session);
  final approved = randomLoginId();
  List<Map<String, Object?>> pieces = [];
  final sent = <({String application, String code, String key, List<int> bytes, DateTime? until})>[];
  final failures = <PhotoProblem>[];
  final renew = <String>[];

  @override
  Future<DriverPieces> driverPieces(LoginSession s, String c, String application) async =>
      DriverPieces.parse(piecesJson(application, pieces), application);

  @override
  Future<DriverAccessView> driverAccess(LoginSession s, String client) async => DriverAccessView.parse({
    'access': access, 'basis': access == 'active' ? 'taxi_no_subscription' : null, 'applicationId': accessCategory == null ? null : approved,
    'category': accessCategory, 'admissionState': accessCategory == null ? null : 'approved',
    'reasons': access == 'active' ? <String>[] : ['DOCUMENT_EXPIRED'], 'documentsToRenew': renew, 'trial': null,
    'serverTime': fixture.now(), 'withdrawal': null,
  });

  /// The server's own rule after a sending: an examiner has the piece, which can no longer be sent.
  void _received(String application, String code, String key, List<int> bytes, DateTime? until) {
    sent.add((application: application, code: code, key: key, bytes: bytes, until: until));
    if (failures.isNotEmpty) throw failures.removeAt(0);
    pieces = [for (final p in pieces) p['code'] == code
        ? p['kind'] == 'photo' ? photo(code, 'received', waiting: true) : document(code, 'received', waiting: true) : p];
  }

  @override
  Future<DocumentUpload> uploadDocument(LoginSession s, String client, String application, String code, String key, List<int> bytes,
      String contentType, DateTime? validUntil) async {
    _received(application, code, key, bytes, validUntil);
    return DocumentUpload.parse({
      'documentId': randomLoginId(), 'documentType': code, 'reviewState': 'received',
      'validUntil': validUntil == null ? null : dayText(validUntil), 'byteSize': bytes.length, 'createdAt': fixture.now(),
      'idempotentReplay': false,
    }, code);
  }

  @override
  Future<PhotoUpload> uploadPhoto(LoginSession s, String client, String application, String view, String key, List<int> bytes,
      String contentType) async {
    _received(application, view, key, bytes, null);
    return PhotoUpload(randomLoginId(), view, false);
  }

  @override
  Future<List<PhotoViewStatus>> listPhotos(LoginSession s, String c, String application) async => const [];
}

Future<(LoginFlow, PiecesFixture)> _login(WidgetTester tester, {String access = 'active', Size size = const Size(900, 3000)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  return (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = PiecesFixture(session)..fileCategory = 'taxi'..fileState = 'approved'..access = access..accessCategory = 'taxi';
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
}

Finder _in(String code, String text) => find.descendant(of: find.byKey(ValueKey('piece-$code')), matching: find.text(text));

Widget _page(LoginFlow login, PiecesFixture gateway, {List<int>? bytes, DateTime? until}) => MaterialApp(home: DriverPiecesPage(
    login: login, applicationId: gateway.approved, pickPhoto: ({required bool camera}) async => bytes ?? fixture.jpeg,
    pickDate: (_) async => until));

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  tearDown(() => appLanguage.value = AppLanguage.fr);
  final id = randomLoginId();

  test('lecture stricte : quatre champs, douze par pièce, jamais de remplacement d’une pièce acceptée', () {
    final view = DriverPieces.parse(piecesJson(id, [document('IDENTITY', 'accepted', until: '2030-01-31'),
      document('INSURANCE', 'missing'), photo('PH01', 'to_correct', reason: 'PHOTO_UNUSABLE'), photo('PH02', 'received', waiting: true)]), id);
    expect([for (final p in view.toSend) p.code], ['INSURANCE', 'PH01']);
    expect(view.toSend.last.name, 'Avant de la voiture');
    expect([for (final p in view.examined) p.code], ['PH02']);
    expect([for (final p in view.accepted) p.code], ['IDENTITY']);
    expect(view.accepted.single.validUntil, DateTime.utc(2030, 1, 31));
    for (final wrong in <Map<String, Object?>>[
      {...document('IDENTITY', 'missing'), 'fileId': id},
      Map.of(document('IDENTITY', 'missing'))..remove('blocking'),
      document('IDENTITY', 'accepted', sendable: true),
      document('IDENTITY', 'received', waiting: true, sendable: true),
      document('IDENTITY', 'unknown'),
      document('IDENTITY', 'missing', reason: 'DOCUMENT_UNREADABLE'),
      {...document('IDENTITY', 'received', waiting: true), 'sentAt': null},
      {...document('IDENTITY', 'missing'), 'sentAt': '2026-12-16T09:00:00Z'},
      {...document('IDENTITY', 'missing'), 'sendable': 'yes'},
      {...document('IDENTITY', 'missing'), 'kind': 'photo'},
      {...photo('PH01', 'missing'), 'blocking': true},
      {...photo('PH01', 'missing'), 'code': 'PH09'},
      {...document('IDENTITY', 'missing'), 'kind': 'video'},
    ]) {
      expect(() => DriverPieces.parse(piecesJson(id, [wrong]), id),
          throwsA(isA<PhotoProblem>().having((p) => p.failure, 'failure', PhotoFailure.invalidResponse)), reason: '$wrong');
    }
    expect(() => DriverPieces.parse(piecesJson(randomLoginId(), [photo('PH01', 'missing')]), id), throwsA(isA<PhotoProblem>()),
        reason: 'another file');
    expect(() => DriverPieces.parse(piecesJson(id, [photo('PH01', 'missing'), photo('PH01', 'missing')]), id), throwsA(isA<PhotoProblem>()));
    expect(() => DriverPieces.parse(piecesJson(id, []), id), throwsA(isA<PhotoProblem>()));
    expect(() => DriverPieces.parse({...piecesJson(id, [photo('PH01', 'missing')]), 'accountId': id}, id), throwsA(isA<PhotoProblem>()));
  });

  testWidgets('chauffeur validé : « Mes pièces » depuis son dossier, il envoie son assurance et continue de rouler', (tester) async {
    final (login, gateway) = await _login(tester);
    gateway.pieces = [document('IDENTITY', 'accepted', until: '2030-01-31'), document('INSURANCE', 'missing'),
      photo('PH01', 'to_correct', reason: 'PHOTO_UNUSABLE')];
    await tester.pumpWidget(MaterialApp(home: DriverHubPage(login: login)));
    await settle(tester);
    expect(find.text('2 pièces à envoyer. Tu continues de rouler.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('my-pieces')));
    await settle(tester);
    expect(tester.widget<DriverPiecesPage>(find.byType(DriverPiecesPage)).applicationId, gateway.approved,
        reason: 'the file in service, not another');
    expect(find.text('2 pièces à envoyer'), findsOneWidget);
    expect(find.text('Tu continues de rouler pendant qu’un agent regarde tes pièces.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    await tester.pumpWidget(_page(login, gateway, until: DateTime(2027, 6, 30)));
    await settle(tester);
    expect(_in('INSURANCE', 'Attestation d’assurance'), findsOneWidget);
    expect(_in('PH01', 'À refaire\u00a0: Photo floue ou trop sombre'), findsOneWidget);
    expect(find.byKey(const ValueKey('piece-IDENTITY')), findsNothing, reason: 'accepted: one line, no button');
    expect(find.text('Valable jusqu’au 31 janvier 2030'), findsOneWidget);
    await tester.tap(_in('INSURANCE', 'Choisir une image'));
    await settle(tester);
    expect((gateway.sent.single.application, gateway.sent.single.code, gateway.sent.single.until),
        (gateway.approved, 'INSURANCE', DateTime(2027, 6, 30)));
    expect(find.text('Attestation d’assurance\u00a0: c’est envoyé. Un agent de Ouimoon va regarder.'), findsOneWidget,
        reason: 'at the bottom of the screen: his card has left for another section');
    expect(_in('INSURANCE', 'Un agent la regarde. Rien à faire.'), findsOneWidget);
    expect(_in('INSURANCE', 'Choisir une image'), findsNothing, reason: 'under examination: nothing to send');
    expect(find.text('1 pièce à envoyer'), findsOneWidget);

    await tester.tap(_in('PH01', 'Photographier'));
    await settle(tester);
    expect((gateway.sent.last.code, gateway.sent.last.until), ('PH01', null), reason: 'a photo has no end date');
    expect(find.text('Tout est envoyé'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('réponse perdue : « Réessayer » renvoie la même image avec la même clé', (tester) async {
    final (login, gateway) = await _login(tester);
    gateway.pieces = [document('INSURANCE', 'missing')];
    gateway.failures.add(const PhotoProblem(PhotoFailure.uncertain));
    await tester.pumpWidget(_page(login, gateway));
    await settle(tester);
    expect(_in('INSURANCE', 'Réessayer'), findsNothing);
    await tester.tap(_in('INSURANCE', 'Choisir une image'));
    await settle(tester);
    expect(_in('INSURANCE', 'La réponse n’est pas arrivée. Réessaie le même envoi pour connaître son résultat.'), findsOneWidget);
    await tester.tap(_in('INSURANCE', 'Réessayer'));
    await settle(tester);
    expect(gateway.sent, hasLength(2));
    expect((gateway.sent[1].key, gateway.sent[1].bytes), (gateway.sent[0].key, gateway.sent[0].bytes));
    expect(find.text('Tout est envoyé'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('chaque refus du serveur est dit en clair, sans laisser d’envoi en attente', (tester) async {
    final (login, gateway) = await _login(tester);
    for (final (problem, text) in const [
      (PhotoProblem(PhotoFailure.notEditable, 'PIECE_STILL_VALID'), 'Cette pièce est déjà acceptée et encore valable\u00a0: garde-la.'),
      (PhotoProblem(PhotoFailure.notEditable, 'PIECE_UNDER_REVIEW'), 'Un agent a déjà cette pièce. Attends sa réponse.'),
      (PhotoProblem(PhotoFailure.rejectedFile, 'FILE_REJECTED'),
          'Cette image a été refusée\u00a0: photographie la pièce en entier, nette et lisible (JPEG ou PNG).'),
      (PhotoProblem(PhotoFailure.expired, 'DOCUMENT_EXPIRED'),
          'La date de fin de validité est déjà passée\u00a0: il faut une pièce en cours de validité.'),
      (PhotoProblem(PhotoFailure.notEditable, 'NOT_EDITABLE'), 'Ce dossier ne reçoit plus de pièces. Actualise.'),
    ]) {
      gateway.pieces = [document('DRIVING_LICENCE', 'missing')];
      gateway.failures.add(problem);
      await tester.pumpWidget(_page(login, gateway));
      await settle(tester);
      await tester.tap(_in('DRIVING_LICENCE', 'Choisir une image'));
      await settle(tester);
      expect(_in('DRIVING_LICENCE', text), findsOneWidget);
      expect(_in('DRIVING_LICENCE', 'Réessayer'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
    final before = gateway.sent.length;
    await tester.pumpWidget(_page(login, gateway, bytes: utf8.encode('%PDF-1.7 pas une image')));
    await settle(tester);
    await tester.tap(_in('DRIVING_LICENCE', 'Choisir une image'));
    await settle(tester);
    expect(_in('DRIVING_LICENCE', 'Format non accepté\u00a0: seules les images JPEG ou PNG sont possibles.'), findsOneWidget);
    expect(gateway.sent, hasLength(before), reason: 'nothing leaves the phone for a file that is not an image');
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('permis expiré : l’accès bloqué mène à « Mes pièces », qui dit quand les courses reprennent', (tester) async {
    final (login, gateway) = await _login(tester, access: 'new_reservations_blocked');
    gateway
      ..pieces = [document('DRIVING_LICENCE', 'expired', until: '2026-12-01', blocking: true)]
      ..renew.add('DRIVING_LICENCE');
    await tester.pumpWidget(MaterialApp(home: DriverHubPage(login: login)));
    await settle(tester);
    expect(find.text('Une pièce est à renouveler pour recevoir de nouvelles courses.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(home: DriverAccessPage(login: login)));
    await settle(tester);
    await tester.tap(find.text('Ouvrir mes pièces'));
    await settle(tester);
    expect(_in('DRIVING_LICENCE', 'Expirée\u00a0: envoie la nouvelle'), findsOneWidget);
    expect(find.text('Une pièce obligatoire n’est plus valable\u00a0: les nouvelles courses reprennent dès que la nouvelle est acceptée.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('en anglais et sur un petit téléphone, rien ne déborde et les pièces ont leur nom anglais', (tester) async {
    final (login, gateway) = await _login(tester, size: const Size(320, 4200));
    appLanguage.value = AppLanguage.en;
    gateway.pieces = [
      for (final code in ['IDENTITY', 'DRIVING_LICENCE', 'REGISTRATION_CERTIFICATE', 'INSURANCE', 'TECHNICAL_INSPECTION', 'USE_AUTHORIZATION',
        'TRANSPORT_LICENCE', 'PUBLIC_TRANSPORT_CARD']) document(code, 'missing'),
      for (final view in vehiclePhotoViews) photo(view, 'missing'),
    ];
    await tester.pumpWidget(_page(login, gateway));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('14 documents to send'), findsOneWidget);
    expect(find.text('Driving licence'), findsOneWidget);
    expect(find.textContaining('Document '), findsNothing, reason: 'the French text of the server is not needed');
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('dossier pas encore approuvé : pas d’entrée « Mes pièces »', (tester) async {
    final (login, gateway) = await _login(tester);
    gateway..access = 'none'..accessCategory = null..fileState = 'submitted';
    await tester.pumpWidget(MaterialApp(home: DriverHubPage(login: login)));
    await settle(tester);
    expect(find.text('Mes pièces'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  test('le téléphone lit sa route et garde le code exact de chaque refus', () async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final seen = <String>[];
    final answers = <(int, Object)>[
      (200, piecesJson(id, [photo('PH01', 'missing')])),
      (409, {'code': 'PIECE_STILL_VALID'}),
      (409, {'code': 'PIECE_UNDER_REVIEW'}),
      (409, {'code': 'NOT_APPROVED'}),
      (404, {'code': 'RESOURCE_NOT_FOUND'}),
    ];
    server.listen((request) async {
      seen.add('${request.method} ${request.uri}');
      await request.drain<void>();
      final (status, body) = answers.removeAt(0);
      request.response.statusCode = status;
      request.response.headers.contentType = status == 200 ? ContentType.json : ContentType('application', 'problem+json');
      request.response.headers.set('Cache-Control', 'no-store');
      request.response.write(jsonEncode(body));
      await request.response.close();
    });
    final client = LoginClient(LocalApiConfiguration.parse(environment: 'dev', baseUrl: 'http://127.0.0.1:${server.port}', releaseMode: false));
    addTearDown(client.dispose);
    final session = fixture.grant(), phone = randomLoginId();
    expect((await client.driverPieces(session, phone, id)).toSend.single.code, 'PH01');
    Matcher refused(PhotoFailure failure, String code) =>
        throwsA(isA<PhotoProblem>().having((p) => p.failure, 'failure', failure).having((p) => p.code, 'code', code));
    await expectLater(client.uploadDocument(session, phone, id, 'INSURANCE', randomLoginId(), fixture.jpeg, 'image/jpeg', null),
        refused(PhotoFailure.notEditable, 'PIECE_STILL_VALID'));
    await expectLater(client.uploadPhoto(session, phone, id, 'PH01', randomLoginId(), fixture.jpeg, 'image/jpeg'),
        refused(PhotoFailure.notEditable, 'PIECE_UNDER_REVIEW'));
    await expectLater(client.driverPieces(session, phone, id), refused(PhotoFailure.notEditable, 'NOT_APPROVED'));
    await expectLater(client.driverPieces(session, phone, id), refused(PhotoFailure.notFound, 'RESOURCE_NOT_FOUND'));
    expect(seen.first, 'GET /api/v1/driver-applications/$id/pieces');
    await expectLater(client.driverPieces(session, phone, '../admin'), throwsA(isA<PhotoProblem>()));
    expect(seen, hasLength(5), reason: 'an identifier that is not one never leaves the phone');
  });
}
