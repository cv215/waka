import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/rides/application/screen_changes.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/driver_ride_page.dart';

import 'arrival_question_test.dart' show ArrivalFixture;
import 'driver_document_test.dart' as fixture;
import 'driver_ride_test.dart' show DriverFixture;
import 'ride_chat_test.dart' show ChatFixture;
import 'voyages_page_test.dart' show settle;

/// Founder, 15 December 2026: the server tells the open screens that something changed (POST /api/v1/me/changes).
mixin _Telling implements ChangesGateway {
  /// Each question as it came (the mark), and its answer, given by the trial.
  final asked = <String?>[];
  final answers = <Completer<ChangesView>>[];
  @override
  Future<ChangesView> changes(LoginSession session, String client, String? since) {
    asked.add(since);
    answers.add(Completer<ChangesView>());
    return answers.last.future;
  }
  void tell(String next, [Set<String> parts = const {}]) => answers.last.complete(ChangesView(next, parts));
  void fail(PhotoFailure failure, [Duration? retryAfter]) => answers.last.completeError(PhotoProblem(failure, null, retryAfter));
}
class ChangesFixture extends ChatFixture with _Telling {
  ChangesFixture(super.session);
  int rideReads = 0;
  @override
  Future<CityRideView> cityRide(LoginSession s, String c, String id) {
    rideReads++;
    return super.cityRide(s, c, id);
  }
}
class DriverChangesFixture extends DriverFixture with _Telling {
  DriverChangesFixture(super.session);
  int proposalReads = 0;
  @override
  Future<List<DriverProposalView>> driverProposals(LoginSession s, String c) {
    proposalReads++;
    return super.driverProposals(s, c);
  }
  int nearbyReads = 0;
  bool full = false;
  @override
  Future<List<NearbyClientView>> nearbyClients(LoginSession s, String c) async {
    nearbyReads++;
    if (full) throw const PhotoProblem(PhotoFailure.unavailable);
    return super.nearbyClients(s, c);
  }
}

class ArrivalChangesFixture extends ArrivalFixture with _Telling {
  ArrivalChangesFixture(super.session);
  int shareReads = 0;
  @override
  Future<List<ArrivalQuestionView>> arrivals(LoginSession s, String c) {
    shareReads++;
    return super.arrivals(s, c);
  }
}

String _mark(int n) => '00112233445566aa.$n';

Future<(LoginFlow, G)> _open<G extends LoginGateway>(WidgetTester tester, G Function(LoginSession) server) async => (await tester.runAsync(() async {
  final session = fixture.grant();
  final store = fixture.MemoryStore();
  await store.write(LoginSnapshot(randomLoginId(), session: session));
  final gateway = server(session);
  final login = LoginFlow(gateway, store);
  await login.initialize();
  return (login, gateway);
}))!;
Future<(LoginFlow, ChangesFixture)> _login(WidgetTester tester) => _open(tester, ChangesFixture.new);

Widget _map(BuildContext context, RidePoint? origin, RidePoint? destination, void Function(RidePoint) onTap,
        {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow = false, double? heading,
        String? carColour, List<RidePoint>? prospects, void Function(RidePoint)? onCentre}) =>
    const ColoredBox(color: Colors.grey);

/// [seconds] one by one, as the timers of a page see them.
Future<void> _wait(WidgetTester tester, int seconds) async {
  for (var s = 0; s < seconds; s++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

void main() {
  /// Every read of the screen: the parts asked, and whether the server answers.
  late List<Set<String>> reads;
  late Reading answer;
  setUp(() { reads = []; answer = Reading.answered; });

  LiveRefresh screen(LoginFlow login, {bool Function()? always}) {
    final live = LiveRefresh(login: login, parts: const {'rides', 'proposals'}, every: const Duration(seconds: 4),
        quiet: const Duration(seconds: 20), always: always, read: (parts) async { reads.add(parts); return answer; });
    addTearDown(live.stop);
    return live;
  }

  testWidgets('le serveur prévient : l’écran relit tout de suite, et seulement ce qui a changé', (tester) async {
    final (login, server) = await _login(tester);
    final live = screen(login)..start();
    await tester.pump();
    expect(server.asked, [null], reason: 'one question, with no mark the first time');
    server.tell(_mark(0), {'rides', 'proposals'});
    await tester.pump();
    expect(reads, [{'rides', 'proposals'}]);
    await tester.pump(const Duration(seconds: 1));
    expect(server.asked, [null, _mark(0)], reason: 'it listens again with the mark it was given');
    // Eleven seconds without news: nothing is asked again, when it was every four seconds before.
    await tester.pump(const Duration(seconds: 11));
    expect(reads, hasLength(1));
    server.tell(_mark(1), {'proposals'});
    await tester.pump();
    expect(reads.last, {'proposals'});
    live.stop();
  });

  testWidgets('sans nouvelle, l’écran relit quand même toutes les vingt secondes', (tester) async {
    final (login, server) = await _login(tester);
    final live = screen(login)..start();
    await tester.pump();
    server.tell(_mark(0), {'rides', 'proposals'});
    await tester.pump(const Duration(milliseconds: 10));
    reads.clear();
    for (var s = 0; s < 60; s++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(reads.length, inInclusiveRange(2, 3));
    expect(reads.first, {'rides', 'proposals'}, reason: 'everything: a word of the server may have been lost');
    live.stop();
  });

  testWidgets('réseau coupé, serveur plein ou ancien serveur : la lecture toutes les quatre secondes revient', (tester) async {
    for (final failure in [PhotoFailure.uncertain, PhotoFailure.tooManyAttempts, PhotoFailure.notFound, PhotoFailure.unavailable]) {
      final (login, server) = await _login(tester);
      reads.clear();
      final live = screen(login)..start();
      await tester.pump();
      server.fail(failure, failure == PhotoFailure.tooManyAttempts ? const Duration(seconds: 30) : null);
      await tester.pump();
      for (var s = 0; s < 4; s++) {
        await tester.pump(const Duration(seconds: 4));
      }
      expect(reads.length, 4, reason: failure.name);
      live.stop();
    }
  });

  testWidgets('après une coupure, il écoute de nouveau, jamais plus de quelques fois par minute', (tester) async {
    final (login, server) = await _login(tester);
    final live = screen(login)..start();
    await tester.pump();
    server.tell(_mark(3), {'rides', 'proposals'});
    await tester.pump(const Duration(seconds: 1));
    server.fail(PhotoFailure.uncertain);
    await tester.pump(const Duration(seconds: 4));
    expect(server.asked, hasLength(2), reason: 'it leaves the server a few seconds');
    await tester.pump(const Duration(seconds: 7));
    expect(server.asked, [null, _mark(3), _mark(3)], reason: 'same mark: what changed meanwhile is told');
    for (var minute = 0; minute < 120; minute++) {
      if (!server.answers.last.isCompleted) server.fail(PhotoFailure.uncertain);
      await tester.pump(const Duration(seconds: 1));
    }
    expect(server.asked.length, inInclusiveRange(5, 14));
    live.stop();
  });

  testWidgets('une lecture qui échoue pendant l’écoute : le réseau est coupé, la lecture rapide revient', (tester) async {
    final (login, server) = await _login(tester);
    final live = screen(login)..start();
    await tester.pump();
    server.tell(_mark(0), {'rides', 'proposals'});
    await tester.pump(const Duration(seconds: 1));
    reads.clear();
    answer = Reading.lost;
    for (var s = 0; s < 9; s++) {
      await tester.pump(const Duration(seconds: 4));
    }
    // One at twenty seconds, then every four seconds.
    expect(reads.length, inInclusiveRange(4, 6));
    live.stop();
  });

  /// 16 December 2026, measured with 2 500 people on four cores: a full server refused some readings, each phone refused took
  /// its line for dead and read every four seconds again, and the server never got its breath back.
  testWidgets('serveur plein : l’écran garde sa ligne et revient de moins en moins souvent', (tester) async {
    final (login, server) = await _login(tester);
    final live = screen(login)..start();
    await tester.pump();
    server.tell(_mark(0), {'rides', 'proposals'});
    await tester.pump(const Duration(seconds: 1));
    reads.clear();
    answer = Reading.refused;
    final questions = server.asked.length;
    server.tell(_mark(1), {'proposals'});
    await _wait(tester, 5);
    expect(reads, [{'proposals'}, {'rides', 'proposals'}], reason: 'what was told is not forgotten: asked again four seconds later');
    await _wait(tester, 55);
    expect(reads.length, inInclusiveRange(4, 5), reason: '4, 8, 16, then every 20 seconds: never the fifteen of a fast reading');
    expect(server.asked.length, questions + 1, reason: 'the line the server keeps open is still good');
    answer = Reading.answered;
    await _wait(tester, 20);
    reads.clear();
    await _wait(tester, 40);
    expect(reads.length, 2, reason: 'the server answers again: the usual pace');
    live.stop();
  });

  testWidgets('serveur plein et ligne refusée : il insiste de moins en moins, puis tout repart avec la ligne', (tester) async {
    final (login, server) = await _login(tester);
    final live = screen(login)..start();
    answer = Reading.refused;
    for (var second = 0; second < 60; second++) {
      if (!server.answers.last.isCompleted) server.fail(PhotoFailure.unavailable);
      await tester.pump(const Duration(seconds: 1));
    }
    expect(reads.length, inInclusiveRange(4, 6), reason: 'fifteen before');
    reads.clear();
    answer = Reading.answered;
    for (var second = 0; second < 40 && server.answers.last.isCompleted; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    reads.clear();
    server.tell(_mark(0), {'rides', 'proposals'});
    await tester.pump(const Duration(milliseconds: 10));
    expect(reads, hasLength(1), reason: 'at once');
    live.stop();
  });

  testWidgets('serveur plein : une partie refusée est relue avec la suivante, même si le serveur a répondu entre-temps', (tester) async {
    final (login, server) = await _login(tester);
    final live = screen(login)..start();
    await tester.pump();
    server.tell(_mark(0), {'rides', 'proposals'});
    await tester.pump(const Duration(seconds: 1));
    reads.clear();
    answer = Reading.refused;
    server.tell(_mark(1), {'proposals'});
    await tester.pump(const Duration(seconds: 1));
    answer = Reading.answered;
    server.tell(_mark(2), {'rides'});
    await tester.pump();
    expect(reads, [{'proposals'}, {'rides', 'proposals'}]);
    live.stop();
  });

  testWidgets('seul un serveur qui se dit plein fait attendre ; sans réponse du tout, c’est le réseau', (tester) async {
    expect(Reading.of(PhotoFailure.unavailable), Reading.refused);
    expect(Reading.of(PhotoFailure.uncertain), Reading.lost);
    for (final failure in PhotoFailure.values) {
      if (failure != PhotoFailure.unavailable && failure != PhotoFailure.uncertain) expect(Reading.of(failure), Reading.answered);
    }
  });

  testWidgets('une recherche de chauffeur se lit toujours vite : c’est elle qui la fait avancer', (tester) async {
    final (login, server) = await _login(tester);
    var searching = true;
    final live = screen(login, always: () => searching)..start();
    await tester.pump();
    server.tell(_mark(0), {'rides', 'proposals'});
    await tester.pump(const Duration(milliseconds: 10));
    reads.clear();
    for (var s = 0; s < 3; s++) {
      await tester.pump(const Duration(seconds: 4));
    }
    expect(reads, hasLength(3));
    answer = Reading.refused;
    for (var s = 0; s < 3; s++) {
      await tester.pump(const Duration(seconds: 4));
    }
    expect(reads, hasLength(6), reason: 'even refused: it would end without being read');
    answer = Reading.answered;
    await tester.pump(const Duration(seconds: 4));
    reads.length = 3;
    searching = false;
    for (var s = 0; s < 3; s++) {
      await tester.pump(const Duration(seconds: 4));
    }
    expect(reads, hasLength(3));
    live.stop();
  });

  testWidgets('une course proposée se relit à la fin de son temps', (tester) async {
    final (login, server) = await _login(tester);
    final live = screen(login)..start();
    await tester.pump();
    server.tell(_mark(0), {'proposals'});
    await tester.pump(const Duration(milliseconds: 10));
    reads.clear();
    live.readIn(const Duration(seconds: 9));
    await tester.pump(const Duration(seconds: 8));
    expect(reads, isEmpty);
    await tester.pump(const Duration(milliseconds: 1500));
    expect(reads, hasLength(1));
    live.stop();
  });

  testWidgets('deux écrans ouverts : une seule question au serveur, chacun entend sa part', (tester) async {
    final (login, server) = await _login(tester);
    final rides = <Set<String>>[];
    final first = screen(login)..start();
    final second = LiveRefresh(login: login, parts: const {'rides'}, every: const Duration(seconds: 4),
        read: (parts) async { rides.add(parts); return Reading.answered; })..start();
    addTearDown(second.stop);
    await tester.pump();
    expect(server.asked, hasLength(1));
    server.tell(_mark(0), {'rides', 'proposals'});
    await tester.pump(const Duration(seconds: 1));
    expect(rides, [{'rides'}]);
    server.tell(_mark(1), {'proposals'});
    await tester.pump();
    expect(rides, hasLength(1), reason: 'nothing of it changed');
    expect(reads.last, {'proposals'});
    first.stop();
    second.stop();
    await tester.pump(const Duration(seconds: 1));
    final questions = server.asked.length;
    if (!server.answers.last.isCompleted) server.tell(_mark(2), {'rides'});
    await tester.pump(const Duration(seconds: 30));
    expect(server.asked, hasLength(questions), reason: 'no screen open, no question');
    expect(rides, hasLength(1));
  });

  testWidgets('changé pendant une lecture : une seule lecture de plus, juste après, avec toutes les parts', (tester) async {
    final (login, server) = await _login(tester);
    final slow = Completer<Reading>();
    final live = LiveRefresh(login: login, parts: const {'rides', 'proposals'}, every: const Duration(seconds: 4),
        read: (parts) { reads.add(parts); return reads.length == 1 ? slow.future : Future.value(Reading.answered); })..start();
    addTearDown(live.stop);
    await tester.pump();
    server.tell(_mark(0), {'rides', 'proposals'});
    await tester.pump(const Duration(seconds: 1));
    server.tell(_mark(1), {'rides'});
    await tester.pump(const Duration(seconds: 1));
    server.tell(_mark(2), {'proposals'});
    await tester.pump();
    expect(reads, hasLength(1));
    slow.complete(Reading.answered);
    await tester.pump();
    await tester.pump();
    expect(reads, hasLength(2));
    expect(reads.last, {'rides', 'proposals'});
    live.stop();
  });

  testWidgets('retour dans l’application : l’écran relit tout de suite', (tester) async {
    final (login, server) = await _login(tester);
    final live = screen(login)..start();
    await tester.pump();
    server.tell(_mark(0), {'rides', 'proposals'});
    await tester.pump(const Duration(seconds: 1));
    reads.clear();
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(reads, [{'rides', 'proposals'}]);
    live.stop();
  });

  testWidgets('chauffeur : la course proposée sonne dès que le serveur le dit, puis quitte l’écran quand le client renonce', (tester) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (login, server) = await _open(tester, (session) => DriverChangesFixture(session)..offers = 0);
    var rung = 0;
    await tester.pumpWidget(MaterialApp(home: DriverRidePage(login: login, mapBuilder: _map,
        readPosition: () async => const RidePoint(3.8601, 11.5202), newRideAlert: () { rung++; return true; },
        voice: (_) => true, rideAlerts: (_) async => true, presenceEvery: null)));
    await settle(tester);
    expect(server.asked, isEmpty, reason: 'offline: nothing to listen to');
    await tester.tap(find.byKey(const Key('en-ligne')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(server.asked, hasLength(1));
    server.tell(_mark(0), {'rides', 'proposals'});
    await _wait(tester, 2);
    final quiet = server.proposalReads;
    await _wait(tester, 12);
    expect(server.proposalReads, quiet, reason: 'nothing is asked while nothing changes');
    server.offers = 1;
    server.tell(_mark(1), {'proposals'});
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    expect(rung, 1);
    expect(find.textContaining('333'), findsWidgets);
    await _wait(tester, 1);
    server.offers = 0;
    server.tell(_mark(2), {'proposals'});
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    expect(find.textContaining('333'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('chauffeur : sa part est dans ses gains dès que son client a répondu, et sans nouvelle elle ne se relit pas sans cesse', (tester) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    const ride = '11111111-2222-4333-8444-555555555555';
    final (login, server) = await _open(tester, (session) => ArrivalChangesFixture(session)
      ..rideState = 'boarded'
      ..accepted.add(ride)
      ..offers = 0
      ..afterFinish = [{'reservationId': ride, 'viewerRole': 'driver', 'state': 'asked', 'createdAt': '2026-12-16T17:02:00Z',
        'answerBefore': '${DateTime.now().toUtc().add(const Duration(hours: 4)).toIso8601String().split('.').first}Z',
        'metres': 3152, 'driverXaf': 333, 'incidentId': null}]);
    await tester.pumpWidget(MaterialApp(home: DriverRidePage(login: login, mapBuilder: _map,
        readPosition: () async => const RidePoint(3.8667, 11.5167), newRideAlert: () => true,
        voice: (_) => true, rideAlerts: (_) async => true, presenceEvery: null)));
    await settle(tester);
    if (server.asked.isEmpty) await tester.tap(find.byKey(const Key('en-ligne')));
    await tester.pump(const Duration(milliseconds: 100));
    server.tell(_mark(0), {'rides', 'proposals'});
    await _wait(tester, 1);
    await tester.tap(find.text('Terminer la course'));
    await _wait(tester, 1);
    await tester.tap(find.text('Terminer quand même'));
    await _wait(tester, 1);
    expect(find.textContaining('attend la réponse de ton client'), findsOneWidget);
    server.shareReads = 0;
    await _wait(tester, 10);
    expect(server.shareReads, 0, reason: 'nothing is asked while nothing changes');

    server.rows = [];
    server.tell(_mark(1), {'rides'});
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    expect(server.shareReads, 1);
    expect(find.text('Course terminée\u00a0: ta part est dans tes gains.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('serveur plein : les clients proches se redemandent eux aussi de moins en moins souvent', (tester) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (login, server) = await _open(tester, (session) => DriverChangesFixture(session)..offers = 0);
    await tester.pumpWidget(MaterialApp(home: DriverRidePage(login: login, mapBuilder: _map,
        readPosition: () async => const RidePoint(3.8601, 11.5202), newRideAlert: () => true,
        voice: (_) => true, rideAlerts: (_) async => true, presenceEvery: null)));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Où vas-tu\u00a0? (facultatif)'), 'Bast');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await _wait(tester, 2);
    server.nearbyReads = 0;
    await _wait(tester, 20);
    expect(server.nearbyReads, 5, reason: 'every four seconds, as before');
    server.full = true;
    server.nearbyReads = 0;
    await _wait(tester, 60);
    expect(server.nearbyReads, inInclusiveRange(4, 6), reason: 'fifteen before');
    server.full = false;
    await _wait(tester, 20);
    server.nearbyReads = 0;
    await _wait(tester, 20);
    expect(server.nearbyReads, 5, reason: 'the server answers again');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('client : le chauffeur arrivé s’affiche dès que le serveur le dit ; un message aussi, dans la discussion', (tester) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (login, server) = await _open(tester, (session) => ChangesFixture(session)..inProgress = true..rideState = 'confirmed');
    await tester.pumpWidget(MaterialApp(home: CityRidePage(login: login, mapBuilder: _map, readPosition: () async => null,
        playRingtone: (_) {}, prepareRingtone: () {})));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    await tester.pump();
    expect(find.text('Ton chauffeur arrive'), findsOneWidget);
    expect(server.asked, hasLength(1));
    server.tell(_mark(0), {'rides', 'proposals'});
    await _wait(tester, 1);
    final reads = server.rideReads;
    await _wait(tester, 12);
    expect(server.rideReads, reads);
    server.rideState = 'driver_arrived';
    server.tell(_mark(1), {'rides'});
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    expect(find.text('Ton chauffeur est là'), findsOneWidget);
    await tester.tap(find.textContaining('Messages'));
    await _wait(tester, 2);
    expect(find.text('Je suis devant la pharmacie'), findsOneWidget);
    expect(server.answers.where((a) => !a.isCompleted), hasLength(1), reason: 'the two screens share one question');
    server.messages.add({...server.messages.first, 'messageId': '41111111-2222-4333-8444-555555555559', 'text': 'Je vois ta chemise bleue'});
    server.tell(_mark(2), {'rides'});
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    expect(find.text('Je vois ta chemise bleue'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('la réponse se lit strictement, et ne peut porter que des noms de parts', () {
    final view = ChangesView.parse({'next': _mark(7), 'parts': ['proposals', 'rides']});
    expect(view.next, _mark(7));
    expect(view.parts, {'proposals', 'rides'});
    expect(ChangesView.parse({'next': '', 'parts': <Object?>[]}).next, '', reason: 'nothing within the first question\'s time');
    for (final bad in [
      null, 'rides', {'next': _mark(7)}, {'parts': <Object?>[]}, {'next': 'x', 'parts': <Object?>[]},
      {'next': _mark(7), 'parts': ['Aline Etoa']}, {'next': _mark(7), 'parts': ['rides', 3]},
      {'next': _mark(7), 'parts': <Object?>[], 'name': 'Aline'},
    ]) {
      expect(() => ChangesView.parse(bad), throwsA(isA<PhotoProblem>()), reason: '$bad');
    }
  });
}
