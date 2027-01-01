import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/drivers/application/driver_file_plan.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_application_page.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_hub_page.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/commercial_models.dart';
import 'package:waka_mobile/features/identity/data/driver_application_models.dart';
import 'package:waka_mobile/features/identity/data/driver_document_models.dart';
import 'package:waka_mobile/features/identity/data/driver_file_steps.dart';
import 'package:waka_mobile/features/identity/data/identity_video_models.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';

import 'driver_application_test.dart' as fixture;
import 'voyages_page_test.dart' show settle;

final _jpeg = [0xFF, 0xD8, 0xFF, 0xE0, ...List.filled(64, 7)];

/// The server of K94 for one taxi file: the car, the photos, the papers, the video, what is asked before the sending,
/// and the same refusal as the real one when something asked is neither given nor answered.
class FileServer extends fixture.Gateway
    implements VehiclePhotoGateway, DriverDocumentGateway, IdentityVideoGateway, DriverFileStepsGateway {
  FileServer(super.session);
  List<String> before = [...defaultBeforeSending];
  final photos = <String, String>{}, papers = <String, String>{};
  final sentBack = <String>{};
  final uploads = <String>[];
  final refusals = <Object>[];
  final decisionsJson = <Map<String, Object?>>[];
  bool photosUnread = false;
  /// The photo arrives, then the network is cut before the list is read again.
  bool cutAfterUpload = false, papersUnread = false;
  /// No network at all, for the requests about the file or for its reading.
  bool cut = false, cutReading = false;
  Completer<void>? gate;

  static const codes = ['IDENTITY', 'DRIVING_LICENCE', 'REGISTRATION_CERTIFICATE', 'INSURANCE'];

  @override
  Future<List<String>> beforeSending(LoginSession s, String client) async => List.of(before);

  @override
  Future<DriverApplicationSnapshot?> currentApplication(LoginSession s, String client) async =>
      cutReading ? throw const ApplicationProblem(ApplicationFailure.uncertain) : super.currentApplication(s, client);

  @override
  Future<DriverApplicationSnapshot> sendApplication(LoginSession s, String client, ApplicationCommand command) async {
    if (cut) return Future.error(const ApplicationProblem(ApplicationFailure.uncertain));
    if (command is SubmitApplicationCommand) {
      final missing = {...vehicle.missing, for (final v in vehiclePhotoViews) if (!photos.containsKey(v)) v,
          for (final c in codes) if (!papers.containsKey(c)) c, identityVideoItem, ...sentBack};
      complete = missing.where((m) => before.contains(m) || sentBack.contains(m)).every(command.declarations.containsKey);
    }
    if (command is! VehicleApplicationCommand || state != 'submitted') return super.sendApplication(s, client, command);
    // K94: details of the car are added while the team examines.
    state = 'draft';
    try {
      return await super.sendApplication(s, client, command);
    } finally {
      state = 'submitted';
    }
  }

  Future<void> _receive(String code) async {
    uploads.add(code);
    if (gate != null) await gate!.future;
    final refusal = refusals.isEmpty ? null : refusals.removeAt(0);
    if (refusal is PhotoProblem) throw refusal;
    sentBack.remove(code);
  }

  @override
  Future<List<PhotoViewStatus>> listPhotos(LoginSession s, String client, String application) async {
    if (photosUnread) throw const PhotoProblem(PhotoFailure.uncertain);
    return PhotoViewStatus.parseList([for (final v in vehiclePhotoViews) {'view': v, 'state': photos.containsKey(v) ? 'received' : 'missing',
        'fileId': photos[v], 'createdAt': photos.containsKey(v) ? fixture.now() : null}]);
  }

  @override
  Future<PhotoUpload> uploadPhoto(LoginSession s, String client, String application, String view, String key, List<int> bytes,
      String contentType) async {
    await _receive(view);
    photos[view] = randomLoginId();
    if (cutAfterUpload) photosUnread = true;
    return PhotoUpload.parse({'fileId': photos[view], 'applicationId': application, 'view': view, 'state': 'received', 'width': 640,
        'height': 480, 'byteSize': bytes.length, 'createdAt': fixture.now(), 'idempotentReplay': false}, application, view);
  }

  @override
  Future<List<RequirementView>> requirements(LoginSession s, String client, String application) async => papersUnread
      ? throw const PhotoProblem(PhotoFailure.uncertain) : RequirementView.parseList([
    for (final c in codes) {'code': c, 'document': 'Document $c', 'explanation': 'Explication pour $c.', 'status': 'established',
        'requiredForSubmission': true, 'documentId': papers[c], 'reviewState': papers.containsKey(c) ? sentBack.contains(c) ? 'to_correct' : 'received' : null,
        'validUntil': null, 'expired': false, 'satisfied': false},
  ]);

  @override
  Future<List<DecisionView>> decisions(LoginSession s, String client, String application) async => DecisionView.parseList(decisionsJson);

  @override
  Future<DocumentUpload> uploadDocument(LoginSession s, String client, String application, String code, String key, List<int> bytes,
      String contentType, DateTime? validUntil) async {
    await _receive(code);
    papers[code] = randomLoginId();
    if (cutAfterUpload) papersUnread = true;
    return DocumentUpload.parse({'documentId': papers[code], 'documentType': code, 'reviewState': 'received', 'validUntil': null,
        'byteSize': bytes.length, 'createdAt': fixture.now(), 'idempotentReplay': false}, code);
  }

  @override
  Future<IdentityVideoStatus> identityVideo(LoginSession s, String client) async => IdentityVideoStatus.none;
  @override
  Future<IdentityVideoStatus> sendIdentityVideo(LoginSession s, String client, String key, List<int> bytes, String contentType) =>
      throw const PhotoProblem(PhotoFailure.unsupported);
}

/// The same server, with the question « Un prospecteur Ouimoon t’a aidé ? » still open.
class _CommercialServer extends FileServer implements WelcomeGateway {
  _CommercialServer(super.session);
  @override
  Future<WelcomeView> welcome(LoginSession session, String client) async => const WelcomeView(ask: false, codeOpen: true);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Phone {
  _Phone(this.login, this.server, this.store);
  LoginFlow login;
  final FileServer server;
  final fixture.MemoryStore store;
}

Future<_Phone> _phone(WidgetTester tester, [void Function(FileServer)? setUp, bool commercial = false]) async => (await tester.runAsync(() async {
  final session = fixture.grant();
  final store = fixture.MemoryStore();
  await store.write(LoginSnapshot(randomLoginId(), session: session));
  final server = (commercial ? _CommercialServer(session) : FileServer(session))..id = randomLoginId()..category = 'taxi'..version = 1;
  setUp?.call(server);
  final login = LoginFlow(server, store);
  await login.initialize();
  return _Phone(login, server, store);
}))!;

Future<void> _show(WidgetTester tester, _Phone phone, {int? step, Future<List<int>?> Function()? lost, Size size = const Size(390, 844), ThemeData? theme}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: theme, home: DriverApplicationPage(key: UniqueKey(), flow: phone.login, initialStep: step,
      pickPhoto: ({required bool camera}) async => _jpeg, pickDate: (_) async => null, lostPhoto: lost ?? () async => null)));
  await settle(tester);
}

/// The app closed, then opened again on the same phone.
Future<void> _reopen(WidgetTester tester, _Phone phone, {int? step, Future<List<int>?> Function()? lost}) async {
  await tester.pumpWidget(const SizedBox());
  await settle(tester);
  phone.login.dispose();
  phone.login = LoginFlow(phone.server, phone.store);
  await tester.runAsync(phone.login.initialize);
  await _show(tester, phone, step: step, lost: lost);
}

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.ensureVisible(what);
  await tester.tap(what);
  await settle(tester);
}

Future<void> _press(WidgetTester tester, String text) => _tap(tester, find.text(text));
Future<void> _fill(WidgetTester tester, String label, String value) async {
  await tester.enterText(find.widgetWithText(TextField, label), value);
  await tester.pump();
}

const _car = VehicleData(brand: 'Toyota', model: 'Corolla', color: 'Blanc', registration: 'CE 123 AB', offeredPassengerSeats: 4);

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  tearDown(() => appLanguage.value = AppLanguage.fr);

  group('ce que le dossier demande', () {
    PhotoViewStatus photo(String v, [String? id]) => PhotoViewStatus.parseList([for (final w in vehiclePhotoViews) {'view': w,
        'state': w == v && id != null ? 'received' : 'missing', 'fileId': w == v ? id : null, 'createdAt': w == v && id != null ? fixture.now() : null}])
        .firstWhere((s) => s.view == v);

    test('l’essentiel avant l’envoi, le reste après ; le nombre d’étapes ne bouge pas quand il avance', () {
      DriverFilePlan plan(VehicleData car) => DriverFilePlan(before: defaultBeforeSending, vehicle: car,
          views: [for (final v in vehiclePhotoViews) photo(v)], requirements: const [], video: IdentityVideoStatus.none);
      final empty = plan(VehicleData.empty), described = plan(_car);
      expect(empty.asked.map((i) => i.code), ['brand', 'model', 'color', 'registration', 'offeredPassengerSeats', 'PH01']);
      expect(empty.later.map((i) => i.code), ['year', 'authorizedTotalCapacity', 'usageRight', 'PH02', 'PH03', 'PH04', 'PH05', 'PH06', 'IDENTITY_VIDEO']);
      expect(described.tasks, empty.tasks);
      expect(described.done(FileTask.car), isTrue);
    });

    test('ce qui n’a pas pu être lu n’est jamais compté comme reçu', () {
      final plan = DriverFilePlan(before: defaultBeforeSending, vehicle: _car);
      expect(plan.known, isFalse);
      expect(plan.done(FileTask.photos), isFalse);
      expect(plan.done(FileTask.identity), isFalse);
      expect(plan.done(FileTask.car), isTrue);
    });

    test('la liste du serveur : carte d’identité et permis toujours dedans, rien d’autre que des codes', () {
      expect(parseBeforeSending({'beforeSending': ['IDENTITY', 'DRIVING_LICENCE', 'PH01']}), ['IDENTITY', 'DRIVING_LICENCE', 'PH01']);
      for (final wrong in [null, {'beforeSending': <String>[]}, {'beforeSending': ['IDENTITY']}, {'beforeSending': ['IDENTITY', 'DRIVING_LICENCE', 'a b']},
          {'beforeSending': ['IDENTITY', 'DRIVING_LICENCE', 'IDENTITY']}, {'beforeSending': ['IDENTITY', 'DRIVING_LICENCE'], 'x': 1}]) {
        expect(() => parseBeforeSending(wrong), throwsA(isA<PhotoProblem>()), reason: '$wrong');
      }
    });
  });

  testWidgets('petit téléphone : le code du prospecteur s’annonce au-dessus du bouton d’envoi, car après c’est trop tard', (tester) async {
    final phone = await _phone(tester, (s) {
      s.vehicle = _car;
      s.photos['PH01'] = randomLoginId();
      for (final c in ['IDENTITY', 'DRIVING_LICENCE']) { s.papers[c] = randomLoginId(); }
    }, true);
    // Measured with the real font: the one of the tests is much wider.
    await tester.runAsync(() async {
      final font = FontLoader('Manrope');
      for (final weight in [400, 500, 600, 700]) { font.addFont(rootBundle.load('assets/fonts/Manrope-$weight.ttf')); }
      await font.load();
    });
    await _show(tester, phone, size: const Size(360, 640), theme: buildWakaTheme());
    expect(find.text('Tout est prêt'), findsOneWidget);
    expect(tester.getRect(find.text('Un prospecteur Ouimoon t’a aidé\u00a0?')).bottom,
        lessThan(tester.getRect(find.widgetWithText(FilledButton, 'Envoyer mon dossier')).top));
  });

  testWidgets('du premier écran à l’envoi : quatre étapes, huit choses, rien d’autre n’est demandé', (tester) async {
    final phone = await _phone(tester);
    await _show(tester, phone);
    expect(find.text('Étape 1 sur 4'), findsOneWidget);
    for (final later in ['Année', 'Capacité totale autorisée', 'Droit d’utiliser le véhicule']) {
      expect(find.text(later), findsNothing, reason: later);
    }
    await _fill(tester, 'Marque', 'Toyota');
    await _fill(tester, 'Modèle', 'Corolla');
    await _press(tester, 'Blanc');
    await _fill(tester, 'Immatriculation', 'ce 123 ab');
    final five = find.text('En ville, le partagé prend 3 passagers au plus, et un VIP un groupe de 4. La cinquième place sert aux voyages.');
    await _tap(tester, find.byKey(const Key('places-5')));
    expect(five, findsOneWidget);
    await _tap(tester, find.byKey(const Key('places-4')));
    expect(five, findsNothing);
    expect(find.text('En ville, le partagé prend 3 passagers au plus, et un VIP un groupe de 4.'), findsOneWidget);
    await _press(tester, 'Continuer');
    expect(phone.server.vehicle, _car);
    expect(find.text('Étape 2 sur 4'), findsOneWidget);
    expect(find.text('L’avant, avec la plaque'), findsOneWidget);
    for (final step in ['Étape 3 sur 4', 'Étape 4 sur 4', 'Tout est prêt']) {
      await _press(tester, 'Prendre la photo');
      expect(find.text('Envoyer sans date de validité\u00a0?'), findsNothing);
      await _press(tester, 'Continuer');
      expect(find.text(step), findsOneWidget);
    }
    expect(phone.server.uploads, ['PH01', 'IDENTITY', 'DRIVING_LICENCE']);
    expect(find.text('Toyota Corolla · Blanc · CE 123 AB · 4 places'), findsOneWidget);
    await _press(tester, 'Envoyer mon dossier');
    expect(phone.server.state, 'submitted');
    expect((phone.server.sent.last as SubmitApplicationCommand).declarations, isEmpty);
    expect(find.text('Dossier envoyé'), findsOneWidget);
    // While the team examines the file, the rest can be added.
    expect(find.text('Prends de l’avance'), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('suite-photos')));
    expect(find.text('Photos de ta voiture'), findsOneWidget);
    await _press(tester, 'Photo suivante');
    expect(phone.server.uploads.last, 'PH02');
    expect(tester.takeException(), isNull);
  });

  testWidgets('il s’arrête, il revient : ce qu’il a tapé est gardé et le dossier s’ouvre là où il était', (tester) async {
    final phone = await _phone(tester);
    await _show(tester, phone);
    await _fill(tester, 'Marque', 'Toyota');
    await _fill(tester, 'Immatriculation', 'C');
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    // Leaving through « Plus tard » or the arrow keeps what is right, never half a plate.
    await _show(tester, phone);
    await _fill(tester, 'Marque', 'Toyota');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await settle(tester);
    expect(phone.server.vehicle.brand, 'Toyota');
    expect(phone.server.vehicle.registration, isNull);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    phone.server..vehicle = _car..photos['PH01'] = randomLoginId();
    await _reopen(tester, phone);
    expect(find.text('Étape 3 sur 4'), findsOneWidget, reason: 'the first step still to do');
    // The arrow still goes back through what is done.
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('Étape 2 sur 4'), findsOneWidget);
    expect(find.text('Reçue'), findsOneWidget);
  });

  testWidgets('une pièce absente : une réponse, gardée au retour, et le dossier part', (tester) async {
    final phone = await _phone(tester, (s) => s..vehicle = _car..photos['PH01'] = randomLoginId());
    await _show(tester, phone);
    await _press(tester, 'Pas maintenant');
    await _press(tester, 'Je n’en ai pas');
    expect(find.text('Étape 4 sur 4'), findsOneWidget);
    await _reopen(tester, phone);
    expect(find.text('Étape 4 sur 4'), findsOneWidget, reason: 'not asked again');
    await _press(tester, 'Pas maintenant');
    await _press(tester, 'Je l’enverrai plus tard');
    expect(find.text('Tu as dit que tu n’en as pas'), findsOneWidget);
    await _press(tester, 'Envoyer mon dossier');
    expect((phone.server.sent.last as SubmitApplicationCommand).declarations, {'IDENTITY': 'absent', 'DRIVING_LICENCE': 'unable'});
    expect(phone.server.state, 'submitted');
  });

  testWidgets('voiture : un champ vide se voit, sans bloquer ; une valeur fausse dit comment l’écrire', (tester) async {
    final phone = await _phone(tester);
    await _show(tester, phone);
    await _press(tester, 'Continuer');
    expect(find.text('À remplir.'), findsNWidgets(5));
    expect(phone.server.sent, isEmpty);
    await _fill(tester, 'Marque', 'Toyota');
    expect(find.text('À remplir.'), findsNWidgets(4), reason: 'gone as soon as it is filled');
    await _fill(tester, 'Immatriculation', 'V');
    await _press(tester, 'Continuer sans tout remplir');
    expect(find.textContaining('au moins 2 caractères'), findsOneWidget);
    expect(phone.server.sent, isEmpty);
    await _fill(tester, 'Immatriculation', '');
    await _press(tester, 'Continuer');
    await _press(tester, 'Continuer sans tout remplir');
    expect(find.text('Étape 2 sur 4'), findsOneWidget);
    expect(phone.server.vehicle.brand, 'Toyota');
  });

  testWidgets('sans réseau : la voiture reste sur le téléphone, il continue, elle part au retour', (tester) async {
    final phone = await _phone(tester, (s) => s.vehicle = _car);
    await _show(tester, phone, step: 0);
    await _fill(tester, 'Modèle', 'Yaris');
    phone.server.answers.add(const ApplicationProblem(ApplicationFailure.uncertain));
    await _press(tester, 'Continuer');
    expect(find.text('Étape 2 sur 4'), findsOneWidget);
    expect(find.textContaining('Pas de réseau'), findsOneWidget);
    expect(phone.server.vehicle.model, 'Corolla');
    await _reopen(tester, phone);
    expect(phone.server.vehicle.model, 'Yaris', reason: 'the same request again, without a touch');
    expect(find.textContaining('Pas de réseau'), findsNothing);
  });

  testWidgets('photo qui ne passe pas : dite sur place, réessayée avec la même photo ; deux envois de suite partent', (tester) async {
    final phone = await _phone(tester, (s) => s.vehicle = _car);
    phone.server.refusals.add(const PhotoProblem(PhotoFailure.uncertain));
    await _show(tester, phone);
    await _press(tester, 'Prendre la photo');
    expect(find.text('Le réseau a coupé. Ta photo est gardée ici\u00a0: réessaie.'), findsOneWidget);
    await _tap(tester, find.widgetWithText(FilledButton, 'Réessayer l’envoi'));
    expect(find.text('Reçue'), findsOneWidget);
    await _press(tester, 'Continuer');
    // On a slow network he does not wait: the next photo leaves after the first one.
    phone.server.gate = Completer<void>();
    await tester.tap(find.text('Prendre la photo'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Continuer'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Prendre la photo'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Continuer'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Tout est prêt'), findsOneWidget);
    await tester.tap(find.text('Envoyer mon dossier'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Tes photos partent…'), findsOneWidget);
    expect(phone.server.state, 'draft', reason: 'the file waits for its photos');
    phone.server.gate!.complete();
    phone.server.gate = null;
    await settle(tester);
    expect(phone.server.uploads, ['PH01', 'PH01', 'IDENTITY', 'DRIVING_LICENCE']);
    expect(phone.server.state, 'submitted');
  });

  testWidgets('quitter pendant l’envoi d’une photo : on demande d’abord', (tester) async {
    final phone = await _phone(tester, (s) => s.vehicle = _car);
    await _show(tester, phone);
    phone.server.gate = Completer<void>();
    await tester.tap(find.text('Prendre la photo'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Plus tard'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Une photo est encore en cours d’envoi'), findsOneWidget);
    await tester.tap(find.text('Attendre'));
    phone.server.gate!.complete();
    await settle(tester);
    expect(find.text('Reçue'), findsOneWidget);
  });

  testWidgets('le téléphone a fermé l’application pendant la photo : elle est retrouvée', (tester) async {
    final phone = await _phone(tester, (s) => s.vehicle = _car);
    FlutterSecureStorage.setMockInitialValues({'waka.dossier-chauffeur.photo': '${phone.server.id}|PH01'});
    await _show(tester, phone, lost: () async => _jpeg);
    expect(phone.server.uploads, ['PH01']);
    // A photo taken for another file is never used.
    FlutterSecureStorage.setMockInitialValues({'waka.dossier-chauffeur.photo': '${randomLoginId()}|IDENTITY'});
    await _reopen(tester, phone, lost: () async => _jpeg);
    expect(phone.server.uploads, ['PH01']);
  });

  testWidgets('le fondateur change la liste pendant que le dossier est ouvert : ce qui manque s’affiche', (tester) async {
    final phone = await _phone(tester, (s) {
      s..vehicle = _car..photos['PH01'] = randomLoginId();
      for (final c in ['IDENTITY', 'DRIVING_LICENCE']) { s.papers[c] = randomLoginId(); }
    });
    await _show(tester, phone);
    expect(find.text('Tout est prêt'), findsOneWidget);
    phone.server.before = [...defaultBeforeSending, 'INSURANCE'];
    await _press(tester, 'Envoyer mon dossier');
    expect(phone.server.state, 'draft');
    expect(find.text('Papiers de la voiture'), findsOneWidget);
    await _press(tester, 'Ajouter ce qui manque');
    expect(find.text('Document INSURANCE'), findsOneWidget);
    expect(find.text('Document REGISTRATION_CERTIFICATE'), findsNothing);
  });

  testWidgets('correction demandée : le motif d’abord, la pièce à refaire, puis le renvoi', (tester) async {
    final phone = await _phone(tester, (s) {
      s..vehicle = _car..photos['PH01'] = randomLoginId()..state = 'correction_requested';
      for (final c in ['IDENTITY', 'DRIVING_LICENCE']) { s.papers[c] = randomLoginId(); }
      s.sentBack.add('DRIVING_LICENCE');
      s.decisionsJson.add({'decisionId': randomLoginId(), 'applicationId': s.id, 'examinedVersion': 1, 'action': 'request_correction',
          'reasonCode': 'MISSING_ITEMS', 'details': null, 'photoReviews': <Object?>[], 'documentReviews': <Object?>[], 'waivers': <Object?>[],
          'decidedAt': fixture.now(), 'idempotentReplay': false});
    });
    await _show(tester, phone);
    expect(find.text('Une correction est demandée'), findsOneWidget);
    expect(find.text('À refaire'), findsOneWidget);
    await _press(tester, 'Commencer la correction');
    expect(find.text('Ton permis de conduire'), findsOneWidget);
    await _press(tester, 'Prendre la photo');
    await _press(tester, 'Continuer');
    await _press(tester, 'Envoyer mon dossier');
    expect(phone.server.state, 'submitted');
  });

  testWidgets('photos illisibles depuis le serveur : on le dit, et on peut relire', (tester) async {
    final phone = await _phone(tester, (s) => s..vehicle = _car..photosUnread = true);
    await _show(tester, phone);
    expect(find.text('L’état des photos ou des pièces n’a pas pu être lu.'), findsOneWidget);
    expect(find.text('Reçue'), findsNothing);
    phone.server.photosUnread = false;
    await _press(tester, 'Relire mon dossier');
    expect(find.text('Prendre la photo'), findsOneWidget);
  });

  testWidgets('« Devenir chauffeur » : combien il en reste, et un bouton pour continuer', (tester) async {
    final phone = await _phone(tester, (s) => s.vehicle = _car);
    await tester.pumpWidget(MaterialApp(home: DriverHubPage(login: phone.login)));
    await settle(tester);
    expect(find.text('Encore 3 étapes'), findsOneWidget);
    await _press(tester, 'Continuer mon dossier');
    expect(find.text('Étape 2 sur 4'), findsOneWidget);
  });

  testWidgets('« Devenir chauffeur » : tout est donné, rien n’est parti : « À envoyer », jamais « À compléter »', (tester) async {
    for (final whole in [false, true]) {
      final phone = await _phone(tester, (s) {
        s.vehicle = _car;
        if (!whole) return;
        s.photos['PH01'] = randomLoginId();
        for (final c in ['IDENTITY', 'DRIVING_LICENCE']) { s.papers[c] = randomLoginId(); }
      });
      await tester.pumpWidget(MaterialApp(home: DriverHubPage(key: ValueKey(whole), login: phone.login)));
      await settle(tester);
      expect(find.textContaining('À envoyer'), whole ? findsWidgets : findsNothing, reason: '$whole');
      expect(find.textContaining('À compléter'), whole ? findsNothing : findsWidgets, reason: '$whole');
    }
  });

  testWidgets('« Devenir chauffeur » pendant l’examen : on lui dit qu’il peut ajouter le reste ; dossier complet, plus rien', (tester) async {
    final phone = await _phone(tester, (s) {
      s..vehicle = _car..photos['PH01'] = randomLoginId()..state = 'submitted';
      for (final c in ['IDENTITY', 'DRIVING_LICENCE']) { s.papers[c] = randomLoginId(); }
    });
    await tester.pumpWidget(MaterialApp(home: DriverHubPage(login: phone.login)));
    await settle(tester);
    await _press(tester, 'Ajouter les autres pièces');
    expect(find.text('Prends de l’avance'), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('suite-papers')));
    expect(find.text('Document INSURANCE'), findsOneWidget);
    expect(find.text('Photo suivante'), findsNothing, reason: 'each paper has its own buttons');
    expect(find.text('Photographier'), findsNWidgets(2));
  });

  // Found by the review of 25 December 2026.

  testWidgets('dossier envoyé : la flèche quitte la page, elle ne rouvre pas les étapes finies', (tester) async {
    final phone = await _phone(tester, (s) => s.vehicle = _car);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(body: TextButton(child: const Text('Accueil'),
        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DriverApplicationPage(flow: phone.login,
            pickPhoto: ({required bool camera}) async => _jpeg, pickDate: (_) async => null, lostPhoto: () async => null))))))));
    await _press(tester, 'Accueil');
    for (var i = 0; i < 3; i++) {
      await _press(tester, 'Prendre la photo');
      await _press(tester, 'Continuer');
    }
    await _press(tester, 'Envoyer mon dossier');
    expect(find.text('Dossier envoyé'), findsOneWidget);
    await _press(tester, 'Fermer');
    expect(find.text('Accueil'), findsOneWidget);
    expect(find.byType(DriverApplicationPage), findsNothing);
  });

  testWidgets('ouvert sans réseau avec une voiture en attente : au retour du réseau, le dossier s’affiche', (tester) async {
    final phone = await _phone(tester);
    await _show(tester, phone);
    for (final (label, value) in [('Marque', 'Toyota'), ('Modèle', 'Yaris'), ('Immatriculation', 'CE 123 AB')]) { await _fill(tester, label, value); }
    await _press(tester, 'Blanc');
    await _tap(tester, find.byKey(const Key('places-4')));
    phone.server.cut = true;
    await _press(tester, 'Continuer');
    expect(phone.login.pendingApplication, isNotNull);
    phone.server.cutReading = true;
    await _reopen(tester, phone);
    phone.server..cut = false..cutReading = false;
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.hidden,
        AppLifecycleState.inactive, AppLifecycleState.resumed]) { tester.binding.handleAppLifecycleStateChanged(state); }
    await settle(tester);
    expect(phone.server.vehicle.model, 'Yaris');
    expect(find.text('Étape 2 sur 4'), findsOneWidget);
  });

  testWidgets('sans réseau, il corrige encore sa voiture : la dernière saisie est gardée, même application fermée', (tester) async {
    final phone = await _phone(tester, (s) => s.vehicle = _car);
    await _show(tester, phone, step: 0);
    phone.server.cut = true;
    await _fill(tester, 'Modèle', 'Yaris');
    await _press(tester, 'Continuer');
    await tester.binding.handlePopRoute();
    await settle(tester);
    await _fill(tester, 'Modèle', 'Avensis');
    await _press(tester, 'Continuer');
    expect(find.text('Étape 2 sur 4'), findsOneWidget, reason: 'he goes on');
    await _reopen(tester, phone, step: 0);
    expect(find.text('Avensis'), findsOneWidget);
    phone.server.cut = false;
    await _press(tester, 'Continuer');
    expect(phone.server.vehicle.model, 'Avensis');
    expect(phone.login.pendingApplication, isNull);
  });

  testWidgets('capacité plus petite que les places déjà envoyées : ses places descendent, et c’est écrit avant d’enregistrer', (tester) async {
    final phone = await _phone(tester, (s) => s..vehicle = _car..photos['PH01'] = randomLoginId()..state = 'submitted');
    await _show(tester, phone);
    await _tap(tester, find.byKey(const ValueKey('suite-car')));
    await _fill(tester, 'Capacité totale autorisée', '4');
    expect(find.text('Tes places pour les passagers passent de 4 à 3\u00a0: la capacité compte le chauffeur.'), findsOneWidget);
    await _press(tester, 'Enregistrer');
    expect(phone.server.vehicle.authorizedTotalCapacity, 4);
    expect(phone.server.vehicle.offeredPassengerSeats, 3);
  });

  testWidgets('photo et papier arrivés, réseau coupé juste après : « Reçue », jamais « réessaie »', (tester) async {
    final phone = await _phone(tester, (s) => s.vehicle = _car);
    await _show(tester, phone);
    phone.server.cutAfterUpload = true;
    for (var i = 0; i < 2; i++) {
      await _press(tester, 'Prendre la photo');
      expect(find.text('Reçue'), findsOneWidget);
      expect(find.textContaining('réessaie'), findsNothing);
      await _press(tester, 'Continuer');
    }
    expect(phone.server.uploads, ['PH01', 'IDENTITY']);
  });

  testWidgets('pièce dite absente, puis réclamée par l’équipe : la question revient', (tester) async {
    final phone = await _phone(tester, (s) => s..vehicle = _car..photos['PH01'] = randomLoginId()..papers['DRIVING_LICENCE'] = randomLoginId());
    await _show(tester, phone);
    await _press(tester, 'Pas maintenant');
    await _press(tester, 'Je n’en ai pas');
    await _press(tester, 'Envoyer mon dossier');
    expect(phone.server.state, 'submitted');
    phone.server.state = 'correction_requested';
    await _reopen(tester, phone);
    expect(find.text('Envoyer mon dossier'), findsNothing);
    expect(find.text('Tu as dit que tu n’en as pas'), findsNothing);
  });

  testWidgets('caractère invisible collé dans la marque : enlevé, sans bloquer', (tester) async {
    final phone = await _phone(tester, (s) => s.vehicle = _car);
    await _show(tester, phone, step: 0);
    await _fill(tester, 'Modèle', 'Yar\u200Bis');
    await _press(tester, 'Continuer');
    expect(phone.server.vehicle.model, 'Yaris');
    expect(find.text('Étape 2 sur 4'), findsOneWidget);
  });

  testWidgets('« Devenir chauffeur » compte aussi ce qu’il vient de répondre dans le dossier', (tester) async {
    final phone = await _phone(tester, (s) => s..vehicle = _car..photos['PH01'] = randomLoginId());
    await tester.pumpWidget(MaterialApp(home: DriverHubPage(login: phone.login)));
    await settle(tester);
    expect(find.text('Encore 2 étapes'), findsOneWidget);
    await _press(tester, 'Continuer mon dossier');
    await _press(tester, 'Pas maintenant');
    await _press(tester, 'Je l’enverrai plus tard');
    await _press(tester, 'Plus tard');
    expect(find.text('Encore 1 étape'), findsOneWidget);
  });

  testWidgets('petits et grands téléphones, grand texte, français et anglais : aucun écran ne déborde', (tester) async {
    for (final language in AppLanguage.values) {
      for (final (size, scale) in const [(Size(280, 653), 1.3), (Size(320, 568), 1.0), (Size(360, 640), 2.0), (Size(844, 390), 1.0)]) {
        appLanguage.value = language;
        final phone = await _phone(tester, (s) => s.before = [...vehicleFieldNames, ...vehiclePhotoViews, ...FileServer.codes, identityVideoItem]);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _show(tester, phone, size: size);
        expect(tester.takeException(), isNull, reason: '$language $size step 1');
        await _press(tester, tr('Continuer'));
        expect(tester.takeException(), isNull, reason: '$language $size step 1, errors');
        await _press(tester, tr('Continuer sans tout remplir'));
        for (var i = 0; i < 5; i++) {
          expect(tester.takeException(), isNull, reason: '$language $size step ${i + 2}');
          await _press(tester, tr('Pas maintenant'));
          if (find.text(tr('Je n’en ai pas')).evaluate().isNotEmpty) await _press(tester, tr('Je n’en ai pas'));
        }
        expect(find.text(tr('Tout est prêt')), findsOneWidget, reason: '$language $size');
        await _press(tester, tr('Envoyer mon dossier'));
        expect(find.text(tr('Dossier envoyé')), findsOneWidget);
        expect(tester.takeException(), isNull, reason: '$language $size');
        await tester.pumpWidget(const SizedBox());
        await settle(tester);
      }
    }
  });
}
