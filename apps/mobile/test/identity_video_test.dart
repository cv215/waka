import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/identity_video_models.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/identity/presentation/identity_camera.dart';
import 'package:waka_mobile/features/identity/presentation/identity_video_page.dart';

import 'driver_document_test.dart' as fixture;

const videoId = '33333333-3333-4333-8333-333333333333';
Map<String, dynamic> status(String state, {int left = 5, String? reasonCode, String? reason, bool replay = false}) => {
  'state': state,
  'videoId': state == 'none' ? null : videoId,
  'reasonCode': reasonCode,
  'reason': reason,
  'sentAt': state == 'none' ? null : '2026-12-06T10:00:00Z',
  'decidedAt': state == 'accepted' || state == 'refused' ? '2026-12-06T11:00:00Z' : null,
  'sendingsLeft': left,
  'idempotentReplay': replay,
};

/// An MP4's first box: enough for the phone's check; the server checks the whole file again.
final sampleRecording = [0, 0, 0, 24, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D, ...List.filled(64, 7)];

/// Mirrors the server: a sending becomes « received »; an uncertain answer keeps the same key for the retry.
class VideoFixture extends fixture.Gateway implements IdentityVideoGateway {
  VideoFixture(LoginSession session, this.current) : super(session, 'taxi', 'holder');
  Map<String, dynamic> current;
  final sent = <({String key, int bytes, String type})>[];
  bool loseNextAnswer = false;

  @override
  Future<IdentityVideoStatus> identityVideo(LoginSession s, String client) async => IdentityVideoStatus.parse(current);

  @override
  Future<IdentityVideoStatus> sendIdentityVideo(LoginSession s, String client, String key, List<int> bytes, String contentType) async {
    sent.add((key: key, bytes: bytes.length, type: contentType));
    current = status('received', left: 4);
    if (loseNextAnswer) {
      loseNextAnswer = false;
      throw const PhotoProblem(PhotoFailure.uncertain);
    }
    return IdentityVideoStatus.parse(current);
  }
}

class FakeCamera implements IdentityCamera {
  FakeCamera({this.trouble});
  final CameraTrouble? trouble;
  bool opened = false, closed = false, recording = false;

  @override
  Future<void> open() async {
    if (trouble != null) throw CameraUnavailable(trouble!);
    opened = true;
  }
  @override
  Widget preview(Widget overlay) => SizedBox(width: 300, height: 400, child: Stack(children: [
    const Positioned.fill(child: ColoredBox(color: Color(0xFF333333))),
    Positioned.fill(child: overlay),
  ]));
  @override
  Future<void> start() async => recording = true;
  @override
  Future<List<int>> stop() async {
    recording = false;
    return List.of(sampleRecording);
  }
  @override
  Future<void> close() async => closed = true;
}

Future<(LoginFlow, VideoFixture)> signedIn(WidgetTester tester, Map<String, dynamic> initial) async => (await tester.runAsync(() async {
  final session = fixture.grant();
  final store = fixture.MemoryStore();
  await store.write(LoginSnapshot(randomLoginId(), session: session));
  final gateway = VideoFixture(session, initial);
  final login = LoginFlow(gateway, store);
  await login.initialize();
  return (login, gateway);
}))!;

Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pump();
  await tester.pump();
}

void main() {
  test('lecture stricte de l’état : champ en trop, refus sans motif ou décision sans date refusés', () {
    expect(IdentityVideoStatus.parse(status('none')).state, 'none');
    final refused = IdentityVideoStatus.parse(status('refused', left: 4, reasonCode: 'CARD_UNREADABLE', reason: 'La carte n’est pas lisible.'));
    expect(refused.refused, isTrue);
    expect(refused.reason, 'La carte n’est pas lisible.');
    expect(IdentityVideoStatus.parse(status('accepted', left: 0)).provided, isTrue);
    expect(IdentityVideoStatus.parse(status('received', left: 4)).provided, isTrue);
    expect(() => IdentityVideoStatus.parse({...status('none'), 'accountId': videoId}), throwsA(isA<PhotoProblem>()));
    expect(() => IdentityVideoStatus.parse(status('refused')), throwsA(isA<PhotoProblem>()), reason: 'un refus dit toujours pourquoi');
    expect(() => IdentityVideoStatus.parse({...status('accepted'), 'decidedAt': null}), throwsA(isA<PhotoProblem>()));
    expect(() => IdentityVideoStatus.parse({...status('received'), 'videoId': 'x'}), throwsA(isA<PhotoProblem>()));
    expect(() => IdentityVideoStatus.parse(status('received', left: 9)), throwsA(isA<PhotoProblem>()));
    expect(() => IdentityVideoStatus.parse(status('verified')), throwsA(isA<PhotoProblem>()));
  });

  test('seuls MP4, QuickTime et WebM partent ; une image ou une page jamais', () {
    expect(videoContentType(sampleRecording), 'video/mp4');
    expect(videoContentType([0, 0, 0, 20, 0x66, 0x74, 0x79, 0x70, 0x71, 0x74, 0x20, 0x20]), 'video/quicktime');
    expect(videoContentType([0x1A, 0x45, 0xDF, 0xA3, 1, 2]), 'video/webm');
    expect(videoContentType([0xFF, 0xD8, 0xFF, 0xE0]), isNull);
    expect(videoContentType('<html>'.codeUnits), isNull);
    expect(videoContentType(const []), isNull);
  });

  testWidgets('se filmer avec sa carte : consentement, 4 secondes au moins, envoi, et une réponse perdue reprise avec la même clé',
      (tester) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (login, gateway) = await signedIn(tester, status('none'));
    final camera = FakeCamera();
    await tester.pumpWidget(MaterialApp(home: IdentityVideoPage(login: login, camera: () => camera)));
    await settle(tester);
    expect(find.text('Pas encore de vidéo'), findsOneWidget);
    // Without the consent the camera stays closed.
    final open = find.widgetWithText(FilledButton, 'Ouvrir la caméra');
    expect(tester.widget<FilledButton>(open).onPressed, isNull);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    await tester.tap(open);
    await settle(tester);
    expect(camera.opened, isTrue);
    expect(find.text('Ton visage'), findsOneWidget);
    expect(find.text('Ta carte d’identité'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Commencer l’enregistrement'));
    await settle(tester);
    expect(camera.recording, isTrue);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Encore 2 s'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Arrêter l’enregistrement'));
    await tester.pump();
    expect(camera.recording, isTrue, reason: 'pas d’arrêt avant 4 secondes');
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(find.bySemanticsLabel('Arrêter l’enregistrement'));
    await settle(tester);
    expect(camera.closed, isTrue, reason: 'la caméra est rendue dès la fin');
    expect(find.text('Ta vidéo est prête'), findsOneWidget);
    expect(find.textContaining('5 secondes'), findsOneWidget);

    gateway.loseNextAnswer = true;
    await tester.tap(find.text('Envoyer ma vidéo'));
    await settle(tester);
    expect(find.textContaining('sans compter deux envois'), findsOneWidget);
    await tester.tap(find.text('Réessayer l’envoi'));
    await settle(tester);
    expect(gateway.sent.length, 2);
    expect(gateway.sent[0].key, gateway.sent[1].key, reason: 'la même vidéo, la même clé');
    expect(gateway.sent[0].type, 'video/mp4');
    expect(find.text('Vidéo envoyée'), findsOneWidget);
    expect(find.text('Encore 4 envois possibles aujourd’hui.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('un refus donne son motif ; une caméra refusée le dit ; une identité vérifiée ne propose plus rien', (tester) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (login, gateway) = await signedIn(tester,
        status('refused', left: 3, reasonCode: 'CARD_UNREADABLE', reason: 'La carte n’est pas lisible : approche-la de la caméra.'));
    await tester.pumpWidget(MaterialApp(home: IdentityVideoPage(login: login, camera: () => FakeCamera(trouble: CameraTrouble.denied))));
    await settle(tester);
    expect(find.text('Vidéo à refaire'), findsOneWidget);
    expect(find.text('La carte n’est pas lisible : approche-la de la caméra.'), findsOneWidget);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Refaire la vidéo'));
    await settle(tester);
    expect(find.textContaining('Autorise-la dans les réglages'), findsOneWidget);
    // The way out (founder, 16 December 2026): the steps of this phone, then the camera is tried again by itself.
    await tester.tap(find.text('Autoriser la caméra'));
    await settle(tester);
    expect(find.text('Ouvrir les réglages'), findsOneWidget);
    await tester.tap(find.text('J’ai autorisé'));
    await settle(tester);
    expect(find.textContaining('Autorise-la dans les réglages'), findsOneWidget, reason: 'still refused: said again, with its button');
    expect(find.text('Autoriser la caméra'), findsOneWidget);

    gateway.current = status('accepted', left: 0);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(home: IdentityVideoPage(login: login, camera: FakeCamera.new)));
    await settle(tester);
    expect(find.text('Identité vérifiée'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.text('Ouvrir la caméra'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
