import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/drivers/application/vehicle_photo_flow.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_application_page.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/driver_application_models.dart';
import 'package:waka_mobile/features/identity/data/driver_file_steps.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';

String now() => DateTime.now().toUtc().toIso8601String();
final jpeg = [0xFF, 0xD8, 0xFF, 0xE0, ...List.filled(64, 7)];
final png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, ...List.filled(64, 3)];

LoginSession grant() => LoginSession(
  randomLoginId(),
  randomLoginId(),
  base64Url.encode(List.filled(32, 5)).replaceAll('=', ''),
  DateTime.now().toUtc().add(const Duration(hours: 1)),
  DateTime.now().toUtc().add(const Duration(minutes: 10)),
);

class MemoryStore implements LoginStore {
  String? raw;
  @override
  Future<LoginSnapshot?> read() async => raw == null ? null : LoginSnapshot.parse(raw!);
  @override
  Future<void> write(LoginSnapshot value) async => raw = jsonEncode(value.toJson());
}

/// Server model for the identity, the draft and the six views.
class Gateway implements LoginGateway, DriverApplicationGateway, VehiclePhotoGateway, DriverFileStepsGateway {
  /// The founder asks the six photos before the sending: the longest photo step there can be (K94).
  @override
  Future<List<String>> beforeSending(LoginSession s, String client) async => [...defaultBeforeSending, ...vehiclePhotoViews.skip(1)];

  Gateway(this.session);
  final LoginSession session;
  final String applicationId = randomLoginId();
  final files = <String, String>{};
  final uploads = <({String view, String key, String type})>[];
  final answers = <Object>[];
  final appliedKeys = <String>{};
  LoginFailure? accountFailure;
  Completer<void>? gate;

  @override
  Future<List<PhotoViewStatus>> listPhotos(LoginSession s, String client, String application) async =>
      PhotoViewStatus.parseList([
        for (final view in vehiclePhotoViews)
          {'view': view, 'state': files.containsKey(view) ? 'received' : 'missing', 'fileId': files[view],
           'createdAt': files.containsKey(view) ? now() : null},
      ]);

  @override
  Future<PhotoUpload> uploadPhoto(LoginSession s, String client, String application, String view, String key,
      List<int> bytes, String contentType) async {
    uploads.add((view: view, key: key, type: contentType));
    if (gate != null) await gate!.future;
    final answer = answers.isEmpty ? null : answers.removeAt(0);
    if (answer is PhotoProblem) throw answer;
    final replay = appliedKeys.contains(key);
    if (!replay) {
      appliedKeys.add(key);
      files[view] = randomLoginId();
    }
    if (answer == #lose) throw const PhotoProblem(PhotoFailure.uncertain);
    return PhotoUpload.parse({
      'fileId': files[view], 'applicationId': application, 'view': view, 'state': 'received', 'width': 640,
      'height': 480, 'byteSize': bytes.length, 'createdAt': now(), 'idempotentReplay': replay,
    }, application, view);
  }

  @override
  Future<DriverApplicationSnapshot?> currentApplication(LoginSession s, String client) async =>
      DriverApplicationSnapshot.parse({
        'applicationId': applicationId, 'accountId': s.accountId, 'requestedCategory': 'taxi', 'state': 'draft',
        'version': 1, 'vehicleFields': VehicleData.empty.toJson(), 'missingVehicleFields': VehicleData.empty.missing,
        'createdAt': now(), 'updatedAt': now(), 'serverTime': now(), 'idempotentReplay': false,
      }, s);
  @override
  Future<DriverApplicationSnapshot> sendApplication(LoginSession s, String client, ApplicationCommand c) =>
      throw const ApplicationProblem(ApplicationFailure.invalid);
  @override
  Future<LoginAccount> me(LoginSession s, String client) async {
    if (accountFailure != null) throw LoginProblem(accountFailure!);
    return LoginAccount.parse({
      'accountId': s.accountId, 'sessionId': s.id, 'absoluteExpiresAt': s.absoluteExpiresAt.toIso8601String(),
      'idleExpiresAt': s.idleExpiresAt.toIso8601String(), 'accountState': 'ACTIVE', 'roles': ['CLIENT'], 'serverTime': now(),
    }, s);
  }
  @override
  Future<void> revoke(LoginSession s, String client, String key) async {}
  @override
  void dispose() {}
}

Future<(LoginFlow, Gateway, VehiclePhotoFlow)> ready() async {
  final session = grant();
  final store = MemoryStore();
  await store.write(LoginSnapshot(randomLoginId(), session: session));
  final gateway = Gateway(session);
  final login = LoginFlow(gateway, store);
  await login.initialize();
  await login.refreshApplication();
  final photos = VehiclePhotoFlow(login, gateway);
  await photos.refresh();
  return (login, gateway, photos);
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets('L’écran affiche les six vues et envoie la photo choisie', (tester) async {
    final (login, gateway, _) = await tester.runAsync(ready) as (LoginFlow, Gateway, VehiclePhotoFlow);
    await tester.pumpWidget(MaterialApp(home: DriverApplicationPage(
      flow: login,
      pickPhoto: ({required bool camera}) async => camera ? jpeg : png,
      initialStep: 1,
    )));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.text('Photos de ta voiture'), findsOneWidget);
    for (final view in vehiclePhotoViews) {
      expect(find.byKey(ValueKey('piece-$view')), findsOneWidget);
    }
    expect(find.text('Reçue'), findsNothing);
    // « Photo suivante » takes them one after the other, without looking for the right button.
    for (var i = 0; i < 5; i++) {
      await tester.tap(find.text('Photo suivante'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(gateway.uploads.last.view, vehiclePhotoViews[i]);
      expect(find.text('Reçue'), findsNWidgets(i + 1));
    }
    // Or he touches the one he wants, and may take it from the gallery.
    final last = find.byKey(const ValueKey('piece-PH06'));
    await tester.ensureVisible(last);
    await tester.pumpAndSettle();
    await tester.tap(last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choisir dans la galerie'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(gateway.uploads.last, isA<({String view, String key, String type})>().having((u) => u.type, 'type', 'image/png'));
    // The founder's dead end of 4 December 2026: six photos received, the step must follow at once.
    expect(find.text('Photo suivante'), findsNothing, reason: 'the page follows the photos');
    await tester.tap(find.widgetWithText(FilledButton, 'Continuer'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.text('Étape 1 sur 2'), findsOneWidget, reason: 'the car, not described yet');
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });
}
