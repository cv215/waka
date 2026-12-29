import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/ride_chat_page.dart';

import 'city_ride_test.dart' show RideFixture;
import 'driver_document_test.dart' as fixture;
import 'voyages_page_test.dart' show iso, departure, settle;

/// A 1 x 1 PNG: what a photo picker could give back.
final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

/// Founder, 9 December 2026: messages between the ride's client and its driver, the server refusing phone numbers.
class ChatFixture extends RideFixture implements RideChatGateway {
  ChatFixture(super.session);
  final chatCalls = <String>[];
  final messages = <Map<String, Object?>>[
    {'messageId': '41111111-2222-4333-8444-555555555551', 'by': 'driver', 'kind': 'text', 'text': 'Je suis devant la pharmacie',
      'at': iso(departure), 'mine': false, 'idempotentReplay': false},
  ];

  @override
  Map<String, Object?> rideJson() => {...super.rideJson(), 'messagesFromOther': messages.where((m) => m['by'] == 'driver').length};

  @override
  Future<List<RideMessageView>> rideMessages(LoginSession s, String c, String rideId) async => RideMessageView.parseList(messages);

  @override
  Future<RideMessageView> sendRideMessage(LoginSession s, String c, String rideId, String key, String text) async {
    chatCalls.add('text:$text');
    if (RegExp(r'[0-9]{8,}').hasMatch(text.replaceAll(' ', ''))) throw const PhotoProblem(PhotoFailure.invalid, 'CONTACT_BLOCKED');
    final m = {'messageId': '41111111-2222-4333-8444-55555555555${messages.length + 1}', 'by': 'client', 'kind': 'text', 'text': text,
      'at': iso(departure), 'mine': true, 'idempotentReplay': false};
    messages.add(m);
    return RideMessageView.parse(m);
  }

  @override
  Future<RideMessageView> sendRidePhoto(LoginSession s, String c, String rideId, String key, List<int> bytes, String contentType) async {
    chatCalls.add('photo:$contentType:${bytes.length}');
    final m = {'messageId': '41111111-2222-4333-8444-55555555555${messages.length + 1}', 'by': 'client', 'kind': 'photo', 'text': null,
      'at': iso(departure), 'mine': true, 'idempotentReplay': false};
    messages.add(m);
    return RideMessageView.parse(m);
  }

  @override
  Future<List<int>> ridePhoto(LoginSession s, String c, String rideId, String messageId) async {
    chatCalls.add('read-photo:$messageId');
    return _png;
  }
}

Widget _map(BuildContext context, RidePoint? origin, RidePoint? destination, void Function(RidePoint) onTap,
        {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow = false, double? heading,
        String? carColour, List<RidePoint>? prospects, void Function(RidePoint)? onCentre}) =>
    const ColoredBox(color: Colors.grey);

Future<(LoginFlow, ChatFixture)> _login(WidgetTester tester) async {
  tester.view.physicalSize = const Size(900, 2600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  return (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = ChatFixture(session)..inProgress = true..rideState = 'confirmed';
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
}

void main() {
  test('un message se lit strictement : un texte de 300 caractères au plus, une photo sans texte', () {
    final base = {'messageId': '41111111-2222-4333-8444-555555555551', 'by': 'driver', 'kind': 'text', 'text': 'J’arrive',
      'at': iso(departure), 'mine': false, 'idempotentReplay': false};
    expect(RideMessageView.parse(base).text, 'J’arrive');
    for (final bad in [
      {...base, 'text': 'x' * 301},
      {...base, 'kind': 'photo'},
      {...base, 'by': 'admin'},
      {...base, 'phone': '690123456'},
    ]) {
      expect(() => RideMessageView.parse(bad), throwsA(isA<PhotoProblem>()));
    }
  });

  testWidgets('le client lit le message du chauffeur, répond d’un toucher ; un numéro est refusé', (tester) async {
    final (login, server) = await _login(tester);
    await tester.pumpWidget(MaterialApp(home: CityRidePage(login: login, mapBuilder: _map, pollEvery: null,
        readPosition: () async => null, typingDelay: Duration.zero)));
    await settle(tester);
    expect(find.text('Messages · 1 nouveau(x)'), findsOneWidget);
    await tester.tap(find.text('Messages · 1 nouveau(x)'));
    await settle(tester);
    expect(find.text('Je suis devant la pharmacie'), findsOneWidget);
    expect(find.textContaining('Ne partage jamais ton numéro'), findsOneWidget);
    await tester.tap(find.text('J’arrive'));
    await settle(tester);
    expect(server.chatCalls, ['text:J’arrive']);
    expect(find.text('J’arrive'), findsNWidgets(2), reason: 'the ready-made button and the message sent');
    await tester.enterText(find.byType(TextField), 'Appelle-moi au 690 12 34 56');
    await tester.tap(find.byTooltip('Envoyer'));
    await settle(tester);
    expect(find.text('Pas de numéro, de lien ni d’adresse e-mail dans les messages\u00a0: tout passe par Ouimoon.'), findsOneWidget);
    expect(server.messages, hasLength(2), reason: 'nothing recorded');
    await tester.pageBack();
    await settle(tester);
    expect(find.text('Messages'), findsOneWidget, reason: 'the message was seen');
  });

  testWidgets('course simulée du 11 décembre : toucher « Envoyer » garde le clavier ouvert et envoie le message tapé',
      (tester) async {
    // Windows unfocuses a field on any touch outside it, as a phone's browser does: the button must count as the field.
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final (login, server) = await _login(tester);
    await tester.pumpWidget(MaterialApp(home: CityRidePage(login: login, mapBuilder: _map, pollEvery: null,
        readPosition: () async => null, typingDelay: Duration.zero)));
    await settle(tester);
    await tester.tap(find.text('Messages · 1 nouveau(x)'));
    await settle(tester);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Je suis sous l’abri de bus');
    await tester.tap(find.byKey(const Key('envoyer-message')));
    await settle(tester);
    expect(server.chatCalls, ['text:Je suis sous l’abri de bus']);
    expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue, reason: 'the keyboard stays open');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('une photo de l’endroit part et s’affiche', (tester) async {
    final (login, server) = await _login(tester);
    final ride = CityRideView.parse(server.rideJson());
    await tester.pumpWidget(MaterialApp(home: RideChatPage(login: login, ride: ride, pollEvery: null,
        pickPhoto: ({required camera}) async => _png)));
    await settle(tester);
    await tester.tap(find.byTooltip('Envoyer une photo'));
    await settle(tester);
    await tester.tap(find.text('Choisir une photo'));
    await settle(tester);
    expect(server.chatCalls.first, 'photo:image/png:${_png.length}');
    expect(server.chatCalls, contains('read-photo:41111111-2222-4333-8444-555555555552'));
    expect(find.bySemanticsLabel('Ta photo'), findsOneWidget);
  });

  test('les messages tout faits du client et du chauffeur', () {
    expect(rideChatPresets('client'), contains('Je suis devant'));
    expect(rideChatPresets('driver'), contains('Je suis là dans 2 minutes'));
    expect(rideChatLabel(0), 'Messages');
    expect(rideChatLabel(2), 'Messages · 2 nouveau(x)');
  });
}
