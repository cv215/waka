import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/platform/stay_online.dart';
import 'package:waka_mobile/core/platform/voice_line.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/home/presentation/home_shell.dart';
import 'package:waka_mobile/features/calls/application/voice_calls.dart';
import 'package:waka_mobile/features/calls/presentation/call_card.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/incidents/application/team_alert.dart';
import 'package:waka_mobile/features/incidents/presentation/urgency_sheet.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/ride_chat_page.dart';

import 'driver_document_test.dart' as fixture;
import 'city_ride_test.dart' show RideFixture;
import 'ride_chat_test.dart' show ChatFixture;
import 'voyages_page_test.dart' show settle;

const _callId = '21111111-2222-4333-8444-555555555555';

/// The calls as the server keeps them (K112).
class CallServer extends ChatFixture implements CallGateway {
  CallServer(super.session) { inProgress = true; rideState = 'confirmed'; messages.clear(); }
  final asked = <String>[];
  bool ready = true, mine = true, lost = false;
  /// Null: no call.
  String? callState;
  String? reason, description;
  PhotoProblem? refusal;
  Completer<void>? holding;
  /// The words of this phone never reach the server.
  bool deaf = false;
  /// Another key than the first is a new call.
  bool forgivesNewKey = false;
  List<Map<String, Object?>> keptCalls = [];
  String get rideId => rideJson()['reservationId']! as String;

  Map<String, Object?> json({bool relay = false}) => {
    'callId': _callId, 'reservationId': rideId, 'mine': mine, 'otherRole': mine ? 'driver' : 'client', 'otherFirstName': mine ? 'Paul' : 'Aminata',
    'state': callState ?? 'over', 'reason': callState == 'over' || callState == null ? reason ?? 'hung_up' : null,
    'until': DateTime.now().toUtc().add(const Duration(seconds: 45)).toIso8601String(), 'description': description,
    'relay': relay ? {'urls': ['turn:relais.exemple.cm:3478?transport=udp'], 'username': '1:a', 'credential': 'b='} : null,
  };

  @override
  Future<CallNowView> callNow(LoginSession s, String c) async {
    asked.add('now');
    return CallNowView.parse({'ready': ready, 'call': callState == null || callState == 'over' ? null : json()});
  }
  @override
  Future<VoiceCallView> placeCall(LoginSession s, String c, String rideId, String key) async {
    asked.add('place:$rideId:$key');
    await holding?.future;
    if (forgivesNewKey && !asked.contains('seen:$key')) refusal = asked.where((a) => a.startsWith('seen:')).isEmpty ? refusal : null;
    asked.add('seen:$key');
    if (refusal case final problem?) throw problem;
    mine = true;
    callState = 'ringing';
    if (lost) { lost = false; throw const PhotoProblem(PhotoFailure.uncertain); }
    return VoiceCallView.parse(json(relay: true));
  }
  @override
  Future<VoiceCallView> readCall(LoginSession s, String c, String callId) async {
    asked.add('read');
    if (refusal case final problem?) throw problem;
    return VoiceCallView.parse(json());
  }
  @override
  Future<VoiceCallView> answerCall(LoginSession s, String c, String callId) async {
    asked.add('answer');
    if (refusal case final problem?) throw problem;
    callState = 'joining';
    return VoiceCallView.parse(json(relay: true));
  }
  @override
  Future<VoiceCallView> describeCall(LoginSession s, String c, String callId, String words) async {
    asked.add('words:$words');
    if (deaf) throw const PhotoProblem(PhotoFailure.uncertain);
    if (!mine) callState = 'talking';
    return VoiceCallView.parse(json());
  }
  @override
  Future<VoiceCallView> endCall(LoginSession s, String c, String callId) async {
    asked.add('end');
    callState = 'over';
    return VoiceCallView.parse(json());
  }
  @override
  Future<List<PastCallView>> pastCalls(LoginSession s, String c, String rideId) async => PastCallView.parseList(keptCalls);
}

class FakeLine extends VoiceLine {
  final did = <String>[];
  VoiceLineTrouble? trouble;
  /// The phone's question about the microphone, not answered yet.
  Completer<void>? question;
  /// The browser refuses to make the connection, in its own words.
  bool odd = false;
  @override
  Future<void> open() async {
    did.add('open');
    await question?.future;
    if (trouble case final t?) throw VoiceLineProblem(t);
  }
  @override
  Future<String> offer(VoiceRelay relay) async {
    if (odd) throw StateError('InvalidStateError');
    did.add('offer:${relay.username}');
    return 'offre';
  }
  @override
  Future<String> answer(VoiceRelay relay, String offer) async { did.add('answer:$offer'); return 'reponse'; }
  @override
  Future<void> accept(String answer) async => did.add('accept:$answer');
  @override
  void mute(bool muted) => did.add('mute:$muted');
  @override
  bool get hasSpeaker => true;
  @override
  void speaker(bool on) => did.add('speaker:$on');
  @override
  void waiting(bool on) => did.add('waiting:$on');
  @override
  Future<void> close() async => did.add('close');
}

class _Stay implements StayOnline {
  final rings = <String>[];
  @override
  bool get reachableHidden => true;
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  void newRide(String title, String text, Duration left, {bool call = false}) => rings.add(title);
  @override
  void rideGone() => rings.add('silence');
  @override
  void callGone() => rings.add('silence');
}

Widget _map(BuildContext context, RidePoint? origin, RidePoint? destination, void Function(RidePoint) onTap,
        {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow = false, double? heading,
        String? carColour, List<RidePoint>? prospects, void Function(RidePoint)? onCentre}) => const ColoredBox(color: Colors.grey);

void main() {
  late CallServer server;
  late LoginFlow login;
  late FakeLine line;
  late _Stay stay;
  VoiceCalls calls() => VoiceCalls.of(login);

  Future<void> open(WidgetTester tester, {Size size = const Size(390, 844), void Function(CallServer)? before, Widget Function()? page}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      final session = fixture.grant(), store = fixture.MemoryStore();
      await store.write(LoginSnapshot(randomLoginId(), session: session));
      server = CallServer(session);
      before?.call(server);
      login = LoginFlow(server, store);
      await login.initialize();
    });
    line = FakeLine();
    stay = _Stay();
    VoiceCalls.newLine = () => line;
    await tester.pumpWidget(MaterialApp(home: CallHost(login: login, stay: stay, playRingtone: (_) {},
        child: page?.call() ?? CityRidePage(login: login, mapBuilder: _map, pollEvery: null))));
    await settle(tester);
  }
  /// Everything closed before the end: no clock is left running.
  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  test('ce que dit le serveur se lit strictement', () {
    final good = {'callId': _callId, 'reservationId': _callId, 'mine': true, 'otherRole': 'driver', 'otherFirstName': 'Paul', 'state': 'ringing', 'reason': null,
      'until': '2026-12-31T10:00:00Z', 'description': null, 'relay': null};
    expect(VoiceCallView.parse(good).otherFirstName, 'Paul');
    for (final bad in [{...good, 'state': 'over'}, {...good, 'reason': 'missed'}, {...good, 'phone': '690123456'}, {...good, 'otherRole': 'admin'},
      {...good, 'relay': {'urls': ['http://x'], 'username': 'a', 'credential': 'b'}}, {...good, 'relay': {'urls': <String>[], 'username': 'a', 'credential': 'b'}}]) {
      expect(() => VoiceCallView.parse(bad), throwsA(isA<PhotoProblem>()), reason: '$bad');
    }
    expect(() => PastCallView.parseList([{'at': '2026-12-31T10:00:00Z', 'by': 'client', 'outcome': 'recorded', 'seconds': 1}]), throwsA(isA<PhotoProblem>()));
  });

  test('la voix demandée est légère, et le reste ne change pas', () {
    const sdp = 'v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111 0\r\na=rtpmap:111 opus/48000/2\r\na=fmtp:111 minptime=10;useinbandfec=1\r\na=rtpmap:0 PCMU/8000\r\n';
    final light = lightVoice(sdp);
    expect(light, contains('a=fmtp:111 minptime=10;useinbandfec=1;usedtx=1;maxaveragebitrate=20000\r\n'));
    expect(light, endsWith('a=ptime:40\r\n'));
    expect(lightVoice(light), light);
    expect(lightVoice(sdp.replaceFirst('a=fmtp:111 minptime=10;useinbandfec=1\r\n', '')), contains('a=rtpmap:111 opus/48000/2\r\na=fmtp:111 usedtx=1;'));
    expect(lightVoice('v=0\r\n'), 'v=0\r\n');
  });

  testWidgets('le client appelle son chauffeur, ils se parlent, il raccroche', (tester) async {
    await open(tester);
    expect(find.text('Appeler'), findsOneWidget);
    await tester.tap(find.text('Appeler'));
    await settle(tester);
    expect(server.asked.where((a) => a.startsWith('place:${server.rideId}:')), hasLength(1));
    expect(line.did, ['open', 'speaker:false', 'waiting:true', 'offer:1:a']);
    expect(server.asked, contains('words:offre'));
    expect(find.text('Paul'), findsWidgets);
    expect(find.text('Ça sonne…'), findsOneWidget);

    server..callState = 'talking'..description = 'sa reponse';
    await tester.runAsync(calls().read);
    await tester.pump();
    expect(line.did, containsAllInOrder(['waiting:false', 'accept:sa reponse']));
    expect(find.text('Connexion…'), findsOneWidget, reason: 'nobody is heard yet');
    line.onConnected!();
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining(RegExp(r'^0:0\d$')), findsOneWidget);

    await tester.tap(find.byKey(const Key('micro')));
    await tester.tap(find.byKey(const Key('haut-parleur')));
    await tester.pump();
    expect(line.did, containsAllInOrder(['mute:true', 'speaker:true']));
    expect(find.byTooltip('Remettre mon micro'), findsOneWidget);
    await tester.tap(find.byKey(const Key('raccrocher')));
    await settle(tester);
    expect(line.did.last, 'close');
    expect(server.asked.last, 'end');
    expect(find.textContaining('Appel terminé · 0:0'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    expect(find.textContaining('Appel terminé'), findsNothing);
    await leave(tester);
  });

  testWidgets('le téléphone appelé sonne jusqu’à la réponse, puis la voix passe', (tester) async {
    await open(tester, before: (s) => s..mine = false..callState = 'ringing'..description = null);
    expect(find.text('Aminata'), findsWidgets);
    expect(find.text('Ton client t’appelle'), findsOneWidget);
    expect(stay.rings, ['Ton client t’appelle']);
    await tester.pump(const Duration(seconds: 4));
    expect(stay.rings, hasLength(2));
    await tester.tap(find.byKey(const Key('repondre-appel')));
    await settle(tester);
    expect(stay.rings.last, 'silence');
    expect(line.did, ['open', 'speaker:true'], reason: 'the driver keeps both hands');
    expect(find.text('Connexion…'), findsOneWidget);
    server.description = 'son offre';
    await tester.pump(const Duration(milliseconds: 600));
    await settle(tester);
    expect(line.did, contains('answer:son offre'));
    expect(server.asked, contains('words:reponse'));
    line.onConnected!();
    await tester.pump();
    server..callState = 'over'..reason = 'hung_up';
    await tester.runAsync(calls().read);
    await tester.pump();
    expect(line.did.last, 'close');
    expect(find.textContaining('Appel terminé ·'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('refusé, il ne sonne plus, même si le serveur le dit encore un instant', (tester) async {
    await open(tester, before: (s) => s..mine = false..callState = 'ringing');
    await tester.tap(find.byKey(const Key('refuser-appel')));
    await settle(tester);
    expect(server.asked.last, 'end');
    expect(line.did, isEmpty, reason: 'the microphone was never opened');
    server.callState = 'ringing';
    await tester.runAsync(calls().read);
    await tester.pump();
    expect(find.byKey(const Key('repondre-appel')), findsNothing);
    await leave(tester);
  });

  testWidgets('un appel manqué se dit, un appel pris sur un autre téléphone s’efface', (tester) async {
    await open(tester, before: (s) => s..mine = false..callState = 'ringing');
    server..callState = 'over'..reason = 'cancelled';
    await tester.runAsync(calls().read);
    await tester.pump();
    expect(find.text('Appel manqué\u00a0: Aminata'), findsOneWidget);
    await tester.tap(find.byTooltip('Fermer'));
    await tester.pump();
    expect(find.text('Appel manqué\u00a0: Aminata'), findsNothing);
    await leave(tester);

    await open(tester, before: (s) => s..mine = false..callState = 'ringing');
    server.refusal = const PhotoProblem(PhotoFailure.notFound);
    await tester.runAsync(calls().read);
    await tester.pump();
    expect(find.byKey(const Key('repondre-appel')), findsNothing);
    expect(calls().notice, isNull);
    await leave(tester);
  });

  testWidgets('sans micro, personne n’est appelé, et la raison se lit', (tester) async {
    await open(tester);
    line.trouble = VoiceLineTrouble.microphoneRefused;
    await tester.tap(find.text('Appeler'));
    await settle(tester);
    expect(server.asked.where((a) => a.startsWith('place')), isEmpty);
    expect(find.textContaining('Ton micro est bloqué'), findsOneWidget);
    expect(line.did.last, 'close');
    await leave(tester);
  });

  testWidgets('chaque refus du serveur se lit, et le bouton revient', (tester) async {
    for (final (code, text) in const [('CALL_BUSY', 'Déjà en ligne'), ('CALL_TOO_SOON', 'Attends une minute'), ('CALLS_USED_UP', '6 fois'), ('CALL_CLOSED', 'n’est plus possible')]) {
      await open(tester);
      server.refusal = PhotoProblem(PhotoFailure.invalid, code);
      await tester.tap(find.text('Appeler'));
      await settle(tester);
      expect(find.textContaining(text), findsOneWidget, reason: code);
      expect(calls().busy, isFalse);
      await leave(tester);
    }
  });

  testWidgets('une réponse perdue ne fait sonner qu’une fois', (tester) async {
    await open(tester, before: (s) => s.lost = true);
    await tester.tap(find.text('Appeler'));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    final placed = server.asked.where((a) => a.startsWith('place')).toList();
    expect(placed, hasLength(2));
    expect(placed.first, placed.last);
    expect(find.text('Ça sonne…'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('raccroché avant la réponse du serveur, l’autre téléphone ne reste pas à sonner', (tester) async {
    await open(tester, before: (s) => s.holding = Completer());
    await tester.tap(find.text('Appeler'));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byKey(const Key('raccrocher')));
    server.holding!.complete();
    await settle(tester);
    expect(server.asked.last, 'end');
    expect(calls().busy, isFalse);
    await leave(tester);
  });

  testWidgets('raccroché pendant la question du micro, personne n’est appelé', (tester) async {
    await open(tester);
    line.question = Completer();
    await tester.tap(find.text('Appeler'));
    await tester.pump();
    expect(find.text('Ouverture du micro…'), findsOneWidget);
    await tester.tap(find.byKey(const Key('raccrocher')));
    line.question!.complete();
    await settle(tester);
    expect(server.asked.where((a) => a.startsWith('place')), isEmpty);
    expect(calls().busy, isFalse);
    await leave(tester);
  });

  testWidgets('micro coupé avant de s’ouvrir : il s’ouvre coupé', (tester) async {
    await open(tester, before: (s) => s..mine = false..callState = 'ringing');
    line.question = Completer();
    await tester.tap(find.byKey(const Key('repondre-appel')));
    await tester.pump();
    expect(find.text('Connexion…'), findsOneWidget);
    await tester.tap(find.byKey(const Key('micro')));
    line.did.clear();
    line.question!.complete();
    await settle(tester);
    expect(line.did.first, 'mute:true');
    expect(find.byTooltip('Remettre mon micro'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('le réseau tombe après le départ de l’appel : l’autre téléphone est prévenu', (tester) async {
    await open(tester, before: (s) => s.deaf = true);
    await tester.tap(find.text('Appeler'));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(server.asked.last, 'end');
    expect(find.textContaining('La connexion a coupé'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('pris dans un autre onglet, il ne sonne plus ici ; le serveur reparti, la coupure se dit', (tester) async {
    await open(tester, before: (s) => s..mine = false..callState = 'ringing');
    server.callState = 'talking';
    await tester.runAsync(calls().read);
    await tester.pump();
    expect(calls().busy, isFalse);
    expect(stay.rings.last, 'silence');
    expect(server.asked, isNot(contains('end')));
    await leave(tester);

    await open(tester);
    await tester.tap(find.text('Appeler'));
    await settle(tester);
    server.refusal = const PhotoProblem(PhotoFailure.notFound);
    await tester.runAsync(calls().read);
    await tester.pump();
    expect(find.textContaining('La connexion a coupé'), findsOneWidget);
    expect(line.did.last, 'close');
    await leave(tester);
  });

  testWidgets('la clé d’un appel perdu puis fini ne bloque pas le suivant', (tester) async {
    await open(tester);
    server.refusal = const PhotoProblem(PhotoFailure.uncertain);
    await tester.tap(find.text('Appeler'));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(calls().busy, isFalse);
    server..refusal = const PhotoProblem(PhotoFailure.invalid, 'CALL_CLOSED')..forgivesNewKey = true;
    await tester.tap(find.text('Appeler'));
    await settle(tester);
    expect(find.text('Ça sonne…'), findsOneWidget);
    expect(server.asked.where((a) => a.startsWith('place')).toSet(), hasLength(2));
    await leave(tester);
  });

  testWidgets('« Urgence » coupe l’appel tout de suite', (tester) async {
    await open(tester);
    await tester.tap(find.text('Appeler'));
    await settle(tester);
    line.onConnected!();
    await tester.pump();
    final dialled = <String>[];
    unawaited(showUrgencySheet(tester.element(find.byType(CityRidePage)), dial: (number) async { dialled.add(number); return true; },
        trip: EmergencyTrip(login: login, kind: 'ride', reservationId: server.rideId, quietPosition: () async => null, askedPosition: () async => null)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(calls().talking, isTrue, reason: 'opening the sheet decides nothing yet');
    await tester.tap(find.textContaining('Appeler la police'));
    await settle(tester);
    expect(dialled, ['117']);
    expect(line.did.last, 'close');
    expect(server.asked, contains('end'));
    expect(calls().busy, isFalse);
    await leave(tester);
  });

  // From Compte > Aide, the sheet knows of no ride: the voice stops all the same.
  testWidgets('« Urgence » depuis l’Aide, sans la course : l’appel se coupe aussi, même s’il ne faisait que sonner', (tester) async {
    for (final rings in [false, true]) {
      await open(tester, before: (s) => s..mine = !rings..callState = rings ? 'ringing' : null);
      if (!rings) {
        await tester.tap(find.text('Appeler'));
        await settle(tester);
        line.onConnected!();
      }
      await tester.pump();
      expect(calls().busy, isTrue);
      unawaited(showUrgencySheet(tester.element(find.byType(CityRidePage)), dial: (_) async => true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.textContaining('Appeler la police'));
      await settle(tester);
      expect(server.asked, contains('end'), reason: 'rings $rings');
      if (!rings) expect(line.did.last, 'close');
      expect(calls().busy, isFalse);
      await leave(tester);
    }
  });

  testWidgets('écran fermé ou déconnexion pendant l’appel : l’autre est prévenu et le micro rendu', (tester) async {
    await open(tester);
    await tester.tap(find.text('Appeler'));
    await settle(tester);
    line.onConnected!();
    await tester.pump();
    await leave(tester);
    expect(server.asked, contains('end'));
    expect(line.did.last, 'close');
  });

  testWidgets('sans nouvelles du serveur, l’appel finit quand même à 5 minutes', (tester) async {
    await open(tester);
    await tester.tap(find.text('Appeler'));
    await settle(tester);
    line.onConnected!();
    await tester.pump();
    server.refusal = const PhotoProblem(PhotoFailure.uncertain);
    for (var i = 0; i < 49; i++) { await tester.pump(const Duration(seconds: 6)); }
    expect(calls().talking, isTrue);
    for (var i = 0; i < 5 && calls().busy; i++) { await tester.pump(const Duration(seconds: 6)); }
    expect(calls().busy, isFalse);
    expect(line.did.last, 'close');
    expect(find.textContaining('Les 5 minutes sont passées'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('une erreur du navigateur ne laisse ni carte ni micro ouverts', (tester) async {
    await open(tester);
    line.odd = true;
    await tester.tap(find.text('Appeler'));
    await settle(tester);
    expect(calls().busy, isFalse);
    expect(line.did.last, 'close');
    expect(server.asked, contains('end'));
    expect(find.textContaining('réseau est trop faible'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('la ligne casse, ou ne se fait jamais : c’est dit, et l’appel finit des deux côtés', (tester) async {
    await open(tester);
    await tester.tap(find.text('Appeler'));
    await settle(tester);
    line.onConnected!();
    line.onBroken!();
    await settle(tester);
    expect(find.textContaining('La connexion a coupé'), findsOneWidget);
    expect(server.asked.last, 'end');
    await leave(tester);

    await open(tester);
    await tester.tap(find.text('Appeler'));
    await settle(tester);
    server..callState = 'talking'..description = 'sa reponse';
    // Not in runAsync: its clocks would be the real ones.
    unawaited(calls().read());
    await tester.pump();
    await tester.pump(const Duration(seconds: 21));
    await settle(tester);
    expect(find.textContaining('La connexion a coupé'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('pas d’appel avant le paiement, ni avec un serveur sans relais', (tester) async {
    await open(tester, before: (s) => s.rideState = 'awaiting_payment');
    expect(find.text('Messages'), findsOneWidget);
    expect(find.byIcon(Icons.call), findsNothing);
    await leave(tester);
    await open(tester, before: (s) => s.ready = false);
    expect(find.byIcon(Icons.call), findsNothing);
    await leave(tester);
  });

  testWidgets('les appels passés se lisent dans la conversation, à leur heure', (tester) async {
    await open(tester, before: (s) => s.keptCalls = [
      {'at': '2026-12-31T10:00:00Z', 'by': 'client', 'outcome': 'missed', 'seconds': 0},
      {'at': '2026-12-31T10:02:00Z', 'by': 'driver', 'outcome': 'missed', 'seconds': 0},
      {'at': '2026-12-31T10:04:00Z', 'by': 'driver', 'outcome': 'hung_up', 'seconds': 75},
      {'at': '2026-12-31T10:06:00Z', 'by': 'client', 'outcome': 'declined', 'seconds': 0},
    ]);
    await tester.tap(find.byIcon(Icons.chat_bubble_outline));
    await settle(tester);
    expect(find.byType(RideChatPage), findsOneWidget);
    expect(find.descendant(of: find.byType(AppBar), matching: find.text('Appeler')), findsOneWidget);
    for (final line in ['Appel sans réponse · ', 'Appel manqué · ', 'Appel · 1:15 · ', 'Appel refusé · ']) {
      expect(find.textContaining(line), findsOneWidget, reason: line);
    }
    expect(find.textContaining('jamais enregistré'), findsOneWidget);
    await leave(tester);
  });

  // On a low screen, « Appeler » is as useful as on a tall one: never under the tabs, and nothing of the kerb is lost for it.
  for (final size in const [Size(320, 568), Size(360, 640), Size(390, 664), Size(430, 932)]) {
    testWidgets('payé, sur $size : code, QR code, « Messages », « Appeler » et plaque se touchent sans faire défiler', (tester) async {
      await tester.runAsync(() async {
        final font = FontLoader('Manrope');
        for (final weight in const [400, 500, 600, 700]) {
          font.addFont(rootBundle.load('assets/fonts/Manrope-$weight.ttf'));
        }
        await font.load();
      });
      await open(tester, size: size, before: (s) => s..etaSeconds = 170..way = RideFixture.roadOf(1100), page: () => Theme(data: buildWakaTheme(),
          child: HomeShell(login: login, course: CityRidePage(login: login, mapBuilder: _map, pollEvery: null), voyages: const Text('voyages'))));
      final tabs = tester.getRect(find.byType(FloatingTabs)).top, low = size.height < 760;
      for (final (what, one) in [('QR', low ? find.byTooltip('Montrer mon QR code') : find.text('Montrer mon QR code')), ('messages', find.byIcon(Icons.chat_bubble_outline)),
          ('appel', find.byIcon(Icons.call)), ('plaque', find.text('LT 123 AB'))]) {
        expect(one.hitTestable(), findsOneWidget, reason: what);
        expect(tester.getRect(one).bottom, lessThanOrEqualTo(tabs), reason: what);
      }
      expect(tester.takeException(), isNull);
      // « Urgence » stays under the thumb while it rings, then while they talk.
      final sos = find.ancestor(of: find.text('Urgence'), matching: find.byType(UrgencyButton));
      void free(String when) => expect(tester.getRect(sos).overlaps(tester.getRect(find.byKey(const Key('carte-appel')).first)), isFalse,
          reason: '$when : ${tester.getRect(sos)} ${tester.getRect(find.byKey(const Key('carte-appel')).first)}');
      server..mine = false..callState = 'ringing';
      await tester.runAsync(calls().read);
      await tester.pump();
      for (final key in ['refuser-appel', 'repondre-appel']) { expect(find.byKey(Key(key)).hitTestable(), findsOneWidget, reason: key); }
      free('ça sonne');
      await tester.tap(find.byKey(const Key('repondre-appel')).hitTestable());
      await settle(tester);
      line.onConnected!();
      await tester.pump();
      free('ils parlent');
      // The longest of the usual endings, on the same screens.
      await tester.tap(find.byKey(const Key('raccrocher')).hitTestable());
      await settle(tester);
      server..mine = true..callState = null;
      await tester.tap(find.byIcon(Icons.call).hitTestable());
      await settle(tester);
      server..callState = 'over'..reason = 'declined';
      await tester.runAsync(calls().read);
      await tester.pump();
      expect(find.textContaining('ne peut pas répondre'), findsWidgets);
      // A few seconds, with its cross: on the narrowest it may touch the edge of « Urgence », never what the thumb aims at.
      expect(sos.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await leave(tester);
    });
  }

  testWidgets('la carte tient sur les petits écrans, en grandes lettres et couchée', (tester) async {
    for (final size in const [Size(280, 653), Size(320, 568), Size(360, 640), Size(800, 360)]) {
      for (final rings in [true, false]) {
        await open(tester, size: size, before: (s) => s..mine = !rings..callState = rings ? 'ringing' : null,
            page: () => const MediaQuery(data: MediaQueryData(textScaler: TextScaler.linear(1.6)), child: Scaffold(body: Text('Page'))));
        if (!rings) {
          await tester.runAsync(() => calls().place(server.rideId));
          await tester.pump();
        }
        expect(tester.takeException(), isNull, reason: '$size $rings');
        final card = tester.getRect(find.byKey(const Key('carte-appel')));
        expect(card.width, lessThanOrEqualTo(size.width));
        for (final key in rings ? ['refuser-appel', 'repondre-appel'] : ['micro', 'haut-parleur', 'raccrocher']) {
          final button = tester.getRect(find.byKey(Key(key)));
          expect(button.height, greaterThanOrEqualTo(44), reason: key);
          expect(button.right, lessThanOrEqualTo(size.width), reason: '$size $key');
        }
        await leave(tester);
      }
    }
  });
}
