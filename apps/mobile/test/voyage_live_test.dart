import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/features/home/application/new_version.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_live_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_search_models.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/voyages/data/voyage_beacon.dart';
import 'package:waka_mobile/features/voyages/data/voyage_eta.dart';
import 'package:waka_mobile/features/voyages/presentation/voyages_page.dart';

import 'driver_document_test.dart' as fixture;
import 'voyages_page_test.dart' show VoyageFixture, iso, settle, timesRead, writeRoad;

/// Founder, 15 December 2026: « visualisation et estimation du temps de route […] tout au long du trajet le calcul du temps
/// d'arrivé en temps réelle », with the driver's breaks, for the passengers who paid, by the two phones.
const yaounde = RidePoint(3.866, 11.5167), edea = RidePoint(3.8, 10.1333), douala = RidePoint(4.0511, 9.7085);
RidePoint between(RidePoint a, RidePoint b, double t) =>
    RidePoint(a.latitude + (b.latitude - a.latitude) * t, a.longitude + (b.longitude - a.longitude) * t);

final start = DateTime.utc(2026, 12, 16, 6);
final stops = [VoyageStop('Yaoundé', start), VoyageStop('Edéa', start.add(const Duration(hours: 3))), VoyageStop('Douala', start.add(const Duration(hours: 4)))];

VoyageRoad road({int short = 0, int meal = 0}) => VoyageRoad(short, meal, [
  RoadLeg(0, 1, 180000, 9000, [yaounde, between(yaounde, edea, 0.5), edea]),
  const RoadLeg(1, 2, 60000, 3600, [edea, douala]),
]);

VoyageLive live({DateTime? departed, DateTime? ended, int? reached, RidePoint? at, DateTime? positionAt, DateTime? still, int paused = 0,
    int from = 0, int to = 2, DateTime? now, String? id, List<StopTiming> timings = const []}) => VoyageLive(voyageId: id ?? randomLoginId(),
    fromIndex: from, toIndex: to, stops: stops, serverTime: now ?? start, departedAt: departed, endedAt: ended, reachedIndex: reached,
    position: at, positionAt: at == null ? null : positionAt ?? now ?? start, stillSince: still, pausedSeconds: paused, timings: timings);

/// Founder, 22 December 2026: Edéa a stopover of [wait] minutes, the times as the server calculated them; [late] minutes
/// late as the driver's stopovers say.
List<StopTiming> timings({int wait = 30, int late = 0, DateTime? arrivedAt, DateTime? leftAt}) {
  final edeaIn = stops[1].plannedAt.subtract(Duration(minutes: wait)), shift = Duration(minutes: late);
  return [
    StopTiming(arrivesAt: start, leavesAt: start, waitMinutes: 0, expectedArrival: start, expectedLeave: start, arrivedAt: start, leftAt: start),
    StopTiming(arrivesAt: edeaIn, leavesAt: stops[1].plannedAt, waitMinutes: wait, expectedArrival: edeaIn.add(shift),
        expectedLeave: stops[1].plannedAt.add(shift), arrivedAt: arrivedAt, leftAt: leftAt),
    StopTiming(arrivesAt: stops[2].plannedAt, leavesAt: stops[2].plannedAt, waitMinutes: 0, expectedArrival: stops[2].plannedAt.add(shift),
        expectedLeave: stops[2].plannedAt.add(shift)),
  ];
}

class RoadFixture extends VoyageFixture implements VoyageLiveGateway {
  RoadFixture(super.session);
  VoyageRoad? known = road(short: 1, meal: 1);
  VoyageLive followed = live(), driven = live();
  PhotoProblem? problem, listProblem;
  /// The paid seats the driver still waits for, as (stop they get on at, seats, state).
  List<(int, int, String)> seated = const [];
  @override
  Future<List<PassengerView>> voyagePassengers(LoginSession s, String c, String voyage) async => listProblem != null ? throw listProblem! : [
    for (final (from, seats, state) in seated) PassengerView.parse({'reservationId': randomLoginId(), 'fromIndex': from, 'toIndex': 2,
      'seats': seats, 'state': state, 'boardingAt': iso(start), 'driverXaf': state == 'boarded' ? 5400 : null}),
  ];
  final moves = <RidePoint>[], followedIds = <String>[], asked = <String>[], done = <String>[];
  int roadReads = 0;

  @override
  Future<VoyageRoad> voyageRoad(LoginSession s, String c, String voyage) async {
    roadReads++;
    return known ?? (throw const PhotoProblem(PhotoFailure.uncertain));
  }
  @override
  Future<RoadLeg?> townRoad(LoginSession s, String c, String from, String to) async {
    asked.add('$from-$to');
    return const RoadLeg(0, 1, 240000, 12600, [yaounde, douala]);
  }
  /// The departures of the driver's own voyages.
  List<DateTime> mine = const [];
  @override
  Future<List<VoyageView>> myVoyages(LoginSession s, String c) async => VoyageView.parseList([for (final at in mine) {
    'voyageId': randomLoginId(), 'category': 'private', 'seats': 4, 'state': 'published',
    'stops': [for (final (i, s) in stops.indexed) {'place': s.place, 'plannedAt': iso(at.add(Duration(hours: 2 * i)))}],
    'prices': {'0-1': 4000, '0-2': 6000, '1-2': 2000}, 'availableSeats': {'0-1': 4, '0-2': 4, '1-2': 4}, 'createdAt': iso(at.subtract(const Duration(days: 2))),
    'idempotentReplay': false, 'driverFirstName': 'Paul', 'vehicle': 'Toyota Hiace',
  }]);
  Future<VoyageLive> _answer(String what, VoyageLive Function() answer) async {
    if (problem case final refused?) throw refused;
    done.add(what);
    return answer();
  }
  @override
  Future<VoyageLive> departVoyage(LoginSession s, String c, String voyage) =>
      _answer('depart', () => driven = live(id: voyage, departed: start));
  @override
  Future<VoyageLive> moveVoyage(LoginSession s, String c, String voyage, RidePoint at) {
    moves.add(at);
    return _answer('move', () => driven = live(id: voyage, departed: start, at: at, reached: 0));
  }
  @override
  Future<VoyageLive> arriveVoyage(LoginSession s, String c, String voyage) =>
      _answer('arrive', () => driven = live(id: voyage, departed: start, ended: start.add(const Duration(hours: 4))));
  @override
  Future<VoyageLive> drivenVoyage(LoginSession s, String c, String voyage) => _answer('driven', () => driven);
  @override
  Future<VoyageLive> followVoyage(LoginSession s, String c, String reservation) {
    followedIds.add(reservation);
    return _answer('follow', () => followed);
  }
}

/// A server that knows the stopovers (22 December 2026): the driver says when he reaches and leaves each one.
class StopoverFixture extends RoadFixture implements VoyageTimesGateway {
  StopoverFixture(super.session);
  List<StopTiming> plan = const [];
  final said = <String>[];
  @override
  Future<VoyageLive> moveVoyage(LoginSession s, String c, String voyage, RidePoint at) async {
    final reached = driven.reachedIndex ?? 0; // read before the road fixture answers with its own
    await super.moveVoyage(s, c, voyage, at);
    return driven = live(id: voyage, departed: start, at: at, reached: reached, timings: plan);
  }
  @override
  Future<VoyageLive> voyageStopArrived(LoginSession s, String c, String voyage, int index) async {
    said.add('arrived $index');
    plan = timings(arrivedAt: start.add(const Duration(hours: 2, minutes: 35)));
    return driven = live(id: voyage, departed: start, reached: index, timings: plan);
  }
  @override
  Future<VoyageLive> voyageStopLeft(LoginSession s, String c, String voyage, int index) async {
    said.add('left $index');
    plan = timings(arrivedAt: start.add(const Duration(hours: 2, minutes: 35)), leftAt: start.add(const Duration(hours: 3)));
    return driven = live(id: voyage, departed: start, reached: index, timings: plan);
  }
  @override
  Future<List<VoyagePlace>> voyagePlaces(LoginSession s, String c, String query) async => const [];
  @override
  Future<List<PlannedStop>> voyageTimes(LoginSession s, String c, DateTime departure, List<StopChoice> stops, int shortBreaks,
      int mealBreaks) => throw const PhotoProblem(PhotoFailure.routeUnavailable);
  @override
  Future<VoyageView> publishPlannedVoyage(LoginSession s, String c, String key, DateTime departure, List<StopChoice> stops, int seats,
      Map<String, int> prices, int shortBreaks, int mealBreaks) => throw const PhotoProblem(PhotoFailure.invalid);
}

/// What the map was given last.
RidePoint? mapCar;
List<RidePath> mapPaths = const [];
Widget plainMap(BuildContext context, RidePoint? origin, RidePoint? destination, void Function(RidePoint) onTap,
    {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow = false, double? heading, String? carColour,
    List<RidePoint>? prospects, void Function(RidePoint centre)? onCentre}) {
  mapCar = driver;
  mapPaths = paths ?? const [];
  return const ColoredBox(key: ValueKey('map'), color: Colors.grey);
}

Future<(LoginFlow, RoadFixture)> signedIn(WidgetTester tester, {bool stopovers = false}) async => (await tester.runAsync(() async {
  final session = fixture.grant();
  final store = fixture.MemoryStore();
  await store.write(LoginSnapshot(randomLoginId(), session: session));
  final gateway = stopovers ? StopoverFixture(session) : RoadFixture(session);
  final login = LoginFlow(gateway, store);
  await login.initialize();
  return (login, gateway);
}))!;

void phone(WidgetTester tester, {double width = 390, double height = 800, double letters = 1}) {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = letters;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

ReservationView reservation(String voyage, {String state = 'confirmed', int from = 0, int to = 2}) => ReservationView.parse({
  'reservationId': randomLoginId(), 'voyageId': voyage, 'fromIndex': from, 'toIndex': to, 'seats': 1, 'seatPriceXaf': 6000,
  'totalXaf': 6000, 'state': state, 'holdExpiresAt': iso(start), 'boardingAt': iso(start), 'refundXaf': null,
  'driverXaf': null, 'wakaXaf': null, 'feePercent': null,
  'boardingCode': state == 'confirmed' ? '482913' : null, 'idempotentReplay': false,
});

Future<void> follow(WidgetTester tester, LoginFlow login, ReservationView r, {RidePoint? here, DateTime? now, VoidCallback? onRead}) async {
  await tester.pumpWidget(MaterialApp(home: VoyageLivePage(login: login, reservation: r, mapBuilder: plainMap,
      readPosition: () async { onRead?.call(); return here; }, now: () => now ?? start)));
  await settle(tester);
}

Future<void> close(WidgetTester tester, LoginFlow login) async {
  await tester.pumpWidget(const SizedBox());
  login.dispose();
}

void main() {
  tearDown(() {
    appLanguage.value = AppLanguage.fr;
    VoyageBeacon.instance.stop();
    mapCar = null;
    mapPaths = const [];
  });

  group('calcul', () {
    test('les escales encore à faire s’ajoutent à l’arrivée ; celle qu’il a quittée, non', () {
      final plan = VoyagePlan(stops, road()), mid = between(yaounde, edea, 0.5);
      const half = Duration(minutes: 30), rest = Duration(minutes: 10);
      expect(plan.arrival(mid, 2, waits: {1: half})!.left, plan.arrival(mid, 2)!.left + half);
      expect(plan.arrival(mid, 1, waits: {1: half})!.left, plan.arrival(mid, 1)!.left, reason: 'the stop he drives to is not waited at');
      expect(plan.arrival(edea, 2, reached: 1, waits: {1: rest})!.left.inSeconds, closeTo(3600 + 600, 60), reason: 'at Edéa, 10 minutes left');
      expect(plan.arrival(between(edea, douala, 0.5), 2, reached: 1, waits: {1: rest})!.left.inSeconds, closeTo(1800, 60),
          reason: 'past Edéa, the stop is over even when he forgot to say it');
    });

    test('ce qui reste à attendre à chaque escale : tout avant, le reste pendant, rien après', () {
      final now = start.add(const Duration(hours: 2, minutes: 40));
      expect(waitsAhead(live(timings: timings()), now), {1: const Duration(minutes: 30)});
      expect(waitsAhead(live(timings: timings(arrivedAt: start.add(const Duration(hours: 2, minutes: 30)))), now),
          {1: const Duration(minutes: 20)});
      expect(waitsAhead(live(timings: timings(arrivedAt: start.add(const Duration(hours: 2, minutes: 30)))),
          start.add(const Duration(hours: 3, minutes: 10))), isEmpty, reason: 'overdue');
      expect(waitsAhead(live(timings: timings(arrivedAt: start, leftAt: start.add(const Duration(minutes: 30)))), now), isEmpty);
      expect(waitsAhead(live(), now), isEmpty, reason: 'a server of before');
    });

    // Android trial, 22 December 2026: at Edéa ahead of time, the driver read « reprise vers 18 h 11 » and his passenger an
    // arrival counted from now. The start again is promised to those who board there: the car waits for it.
    test('en avance à une escale : la voiture attend l’heure de reprise promise', () {
      final plan = VoyagePlan(stops, road()), mid = between(yaounde, edea, 0.5);
      const half = Duration(minutes: 30);
      expect(plan.arrival(mid, 2, waits: {1: half}, opens: {1: const Duration(hours: 3)})!.left.inMinutes, closeTo(240, 1),
          reason: 'the start again in 3 hours, then one hour of road');
      expect(plan.arrival(mid, 2, waits: {1: half}, opens: {1: const Duration(hours: 1)})!.left,
          plan.arrival(mid, 2, waits: {1: half})!.left, reason: 'late: the length of the stop, no more');
      expect(plan.arrival(mid, 1, waits: {1: half}, opens: {1: const Duration(hours: 3)})!.left, plan.arrival(mid, 1)!.left);
      final early = start.add(const Duration(hours: 1));
      expect(waitsAhead(live(timings: timings(arrivedAt: early)), early.add(const Duration(minutes: 10))),
          {1: const Duration(hours: 1, minutes: 50)});
      expect(opensAhead(live(timings: timings()), early), {1: const Duration(hours: 2)});
      expect(opensAhead(live(timings: timings(arrivedAt: early, leftAt: early)), early), isEmpty);
    });

    test('le trajet entier : la route, puis les pauses annoncées', () {
      final time = VoyagePlan(stops, road(short: 1, meal: 1)).time(0, 2)!;
      expect((time.metres, time.driving, time.breaks), (240000, const Duration(minutes: 210), const Duration(minutes: 40)));
      expect(VoyagePlan(stops, road()).time(0, 2)!.breaks, Duration.zero);
    });

    test('une partie du trajet ne compte que sa route et sa part des pauses', () {
      final plan = VoyagePlan(stops, road(short: 1, meal: 1));
      expect(plan.time(0, 1)!.driving, const Duration(minutes: 150));
      expect(plan.time(0, 1)!.breaks, const Duration(minutes: 30), reason: '40 min x 150/210, to 5 minutes');
      expect(plan.time(1, 2)!.breaks, const Duration(minutes: 10));
    });

    test('un arrêt hors des villes connues : aucune durée inventée', () {
      final places = [stops[0], VoyageStop('Carrefour du marché', start.add(const Duration(hours: 1))), stops[2]];
      final plan = VoyagePlan(places, const VoyageRoad(0, 0, [RoadLeg(0, 2, 240000, 12600, [yaounde, douala])]));
      expect(plan.time(0, 2)!.driving, const Duration(minutes: 210));
      expect(plan.time(0, 1), isNull);
      expect(plan.time(1, 2), isNull);
      expect(VoyagePlan(stops, const VoyageRoad(0, 0, [])).time(0, 2), isNull);
      expect(VoyagePlan(stops, const VoyageRoad(0, 0, [])).arrival(yaounde, 2), isNull);
    });

    test('au milieu de la première partie, il reste la moitié puis la seconde partie', () {
      final plan = VoyagePlan(stops, road());
      final arrival = plan.arrival(between(yaounde, edea, 0.5), 2)!;
      expect(arrival.left.inSeconds, closeTo(4500 + 3600, 60));
      expect(arrival.metres, closeTo(90000 + 60000, 1200));
      expect(plan.arrival(yaounde, 2)!.left.inSeconds, closeTo(12600, 60));
      expect(plan.arrival(douala, 2)!.left.inSeconds, closeTo(0, 5));
    });

    test('plus la voiture avance, plus l’arrivée approche', () {
      final plan = VoyagePlan(stops, road(short: 2, meal: 1));
      var last = const Duration(days: 1);
      for (var t = 0.0; t <= 1; t += 0.1) {
        final left = plan.arrival(between(yaounde, edea, t), 2)!.left;
        expect(left, lessThan(last), reason: 'at $t');
        last = left;
      }
    });

    test('une pause prévue déjà prise n’est plus comptée ; au-delà, l’arrivée recule d’elle-même', () {
      final plan = VoyagePlan(stops, road(short: 1, meal: 1));
      final before = plan.arrival(yaounde, 2)!, after = plan.arrival(yaounde, 2, stopped: const Duration(minutes: 40))!;
      expect(before.left - after.left, const Duration(minutes: 40));
      // The rest never goes below the driving: each minute more at a standstill is a minute later.
      expect(plan.arrival(yaounde, 2, stopped: const Duration(hours: 3))!.left, after.left);
    });

    test('les pauses que le chauffeur saute s’effacent vers la fin', () {
      final plan = VoyagePlan(stops, road(short: 1, meal: 1)), bare = VoyagePlan(stops, road());
      Duration extra(RidePoint at) => plan.arrival(at, 2, reached: 1)!.left - bare.arrival(at, 2, reached: 1)!.left;
      expect(extra(edea), greaterThan(extra(between(edea, douala, 0.5))));
      expect(extra(douala).inSeconds, 0);
    });

    test('à côté de la route, le chemin pour la rejoindre est compté', () {
      final plan = VoyagePlan(stops, road());
      final on = between(yaounde, edea, 0.5), off = RidePoint(on.latitude + 0.1, on.longitude);
      expect(plan.arrival(off, 2)!.left, greaterThan(plan.arrival(on, 2)!.left));
    });

    test('une ville commence avant son centre : l’arrivée reste estimée jusqu’au bout', () {
      final plan = VoyagePlan(stops, road());
      // About 12 km before Douala, whose town the car has just entered.
      final gate = between(edea, douala, 0.78);
      expect(plan.arrival(gate, 2, reached: 2)!.left.inMinutes, closeTo(13, 2));
      expect((plan.at(gate, 2), plan.at(douala, 2)), (false, true));
      // The same before Edéa: still on the road that leads there.
      final before = between(yaounde, edea, 0.95);
      expect(plan.arrival(before, 2, reached: 1)!.left.inSeconds, closeTo(450 + 3600, 60));
      expect((plan.before(before, 1), plan.before(between(edea, douala, 0.2), 1)), (true, false));
    });

    test('un aller-retour : l’aller n’est pas pris pour le retour', () {
      final back = [stops[0], VoyageStop('Douala', start.add(const Duration(hours: 4))), VoyageStop('Yaoundé', start.add(const Duration(hours: 9)))];
      final plan = VoyagePlan(back, const VoyageRoad(0, 0,
          [RoadLeg(0, 1, 240000, 12600, [yaounde, douala]), RoadLeg(1, 2, 240000, 12600, [douala, yaounde])]));
      final middle = between(yaounde, douala, 0.5);
      expect(plan.arrival(middle, 2, reached: 0)!.left.inSeconds, closeTo(6300 + 12600, 60));
      expect(plan.arrival(middle, 2, reached: 1)!.left.inSeconds, closeTo(6300, 60));
      expect(plan.time(0, 2)!.driving, const Duration(hours: 7));
      expect(plan.time(0, 1)!.driving, const Duration(minutes: 210));
    });
  });

  group('réponses du serveur', () {
    // Google's documented example: three points.
    const drawn = '_p~iF~ps|U_ulLnnqC_mqNvxq`@';
    Map<String, Object?> leg(int a, int b, {Object? metres = 1000, Object? path = drawn}) =>
        {'fromIndex': a, 'toIndex': b, 'metres': metres, 'seconds': 60, 'path': path};
    Map<String, Object?> body(List<Object?> legs) => {'voyageId': randomLoginId(), 'shortBreaks': 2, 'mealBreaks': 1, 'legs': legs};

    test('la route : tronçons qui se suivent, champ ajouté plus tard ignoré', () {
      final read = VoyageRoad.parse({...body([leg(0, 1), leg(1, 3)]), 'later': true});
      expect((read.shortBreaks, read.mealBreaks, read.legs.length, read.legs.first.points.length), (2, 1, 2, 3));
      expect(VoyageRoad.parse(body([])).legs, isEmpty);
    });

    test('une route incohérente est refusée', () {
      for (final bad in [
        body([leg(0, 1), leg(2, 3)]), body([leg(1, 1)]), body([leg(0, 1, metres: 0)]), body([leg(0, 1, path: 'x')]),
        {...body([]), 'shortBreaks': 7}, {...body([]), 'mealBreaks': -1}, null, 'route',
      ]) {
        expect(() => VoyageRoad.parse(bad), throwsA(isA<PhotoProblem>()), reason: '$bad');
      }
    });

    Map<String, Object?> liveBody(Map<String, Object?> more) => {
      'voyageId': randomLoginId(), 'fromIndex': 0, 'toIndex': 2, 'stops': [for (final s in stops) {'place': s.place, 'plannedAt': iso(s.plannedAt)}],
      'departedAt': null, 'endedAt': null, 'reachedIndex': null, 'position': null, 'positionAt': null, 'stillSince': null,
      'pausedSeconds': 0, 'serverTime': iso(start), ...more,
    };

    test('le voyage en direct', () {
      final read = VoyageLive.parse(liveBody({'departedAt': iso(start), 'reachedIndex': 1, 'pausedSeconds': 600,
        'position': {'latitude': 3.8, 'longitude': 10.1}, 'positionAt': iso(start)}));
      expect((read.onRoad, read.reachedIndex, read.pausedSeconds, read.position!.latitude), (true, 1, 600, 3.8));
      expect(VoyageLive.parse(liveBody({})).onRoad, isFalse);
      expect('$read', isNot(contains('3.8')), reason: 'a position never goes to a log');
    });

    test('un direct incohérent est refusé', () {
      for (final bad in <Map<String, Object?>>[{'toIndex': 3}, {'fromIndex': 2}, {'position': {'latitude': 3.8, 'longitude': 10.1}},
        {'positionAt': iso(start)}, {'position': {'latitude': 300.0, 'longitude': 10.1}, 'positionAt': iso(start)},
        {'serverTime': 'hier'}, {'pausedSeconds': -1}, {'stops': <Object>[]}]) {
        expect(() => VoyageLive.parse(liveBody(bad)), throwsA(isA<PhotoProblem>()), reason: '$bad');
      }
    });
  });

  group('consulter', () {
    Future<(LoginFlow, RoadFixture)> open(WidgetTester tester, {void Function(RoadFixture)? before}) async {
      phone(tester, height: 1600);
      final (login, gateway) = await signedIn(tester);
      before?.call(gateway);
      await tester.pumpWidget(MaterialApp(home: VoyagesPage(login: login, pickDateTime: (_, {initial, earliest}) async => null, mapBuilder: plainMap,
          readPosition: () async => null)));
      await settle(tester);
      return (login, gateway);
    }

    testWidgets('la fiche du trajet dit la route, les pauses et l’arrivée ; un toucher ouvre la carte', (tester) async {
      final (login, _) = await open(tester);
      await tester.tap(find.text('Yaoundé – Edéa – Douala'));
      await settle(tester);
      expect(find.text('Environ 3\u00A0h\u00A030 de route · 240\u00A0km'), findsOneWidget);
      expect(find.text('+ 40\u00A0min de pauses prévues par le chauffeur (1 courte pause, 1 pause repas)'), findsOneWidget);
      expect(find.textContaining('Arrivée estimée vers'), findsOneWidget);
      expect(find.byKey(const ValueKey('map')), findsNothing, reason: 'no paid map before it is asked for');
      await tester.tap(find.text('Voir la route sur la carte'));
      await settle(tester);
      expect(find.byKey(const ValueKey('map')), findsOneWidget);
      expect(mapPaths.single.points.length, 5);
      await close(tester, login);
    });

    // Final review, 22 December 2026: with the times the server calculated, the road card gives the same arrival as the
    // line above it (stopovers and margin included), never a second one.
    testWidgets('heures calculées : la fiche du trajet dit la même arrivée que la page', (tester) async {
      final arrival = start.add(const Duration(hours: 4, minutes: 25));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: RoadCard(plan: VoyagePlan(stops, road(short: 1, meal: 1)), from: 0, to: 2,
          arrival: arrival, mapBuilder: plainMap))));
      expect(find.text('Arrivée estimée vers ${arrival.toLocal().toString().substring(11, 16)}'), findsOneWidget);
    });

    testWidgets('un arrêt en route : il est compris dans l’arrivée, jamais « pas de pause » sous un arrêt de 15 minutes', (tester) async {
      Future<void> card(int to, DateTime? arrival) => tester.pumpWidget(MaterialApp(home: Scaffold(body: RoadCard(plan: VoyagePlan(stops, road()),
          from: 0, to: to, arrival: arrival, mapBuilder: plainMap))));
      final none = find.text('Le chauffeur n’a pas annoncé de pause.'), within = find.text('Les arrêts en route sont compris dans l’heure d’arrivée.');
      await card(2, start.add(const Duration(hours: 4, minutes: 25)));
      expect((none.evaluate().length, within.evaluate().length), (0, 1));
      await card(1, start.add(const Duration(hours: 3)));
      expect((none.evaluate().length, within.evaluate().length), (1, 0), reason: 'nothing between the two towns');
      await card(2, null);
      expect((none.evaluate().length, within.evaluate().length), (1, 0), reason: 'this arrival counts the road only');
    });

    testWidgets('deux villes cherchées : leur route, demandée une seule fois', (tester) async {
      final (login, gateway) = await open(tester);
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'Yaoundé');
      await tester.enterText(fields.at(1), 'Douala');
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
      expect(gateway.asked, ['YAOUNDE-DOUALA']);
      expect(find.text('De Yaoundé à Douala, sans les pauses.'), findsOneWidget);
      await tester.enterText(fields.at(1), 'Dou');
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
      expect(find.text('De Yaoundé à Douala, sans les pauses.'), findsNothing);
      await tester.enterText(fields.at(1), 'Douala');
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
      expect(gateway.asked.length, 1);
      expect(find.text('De Yaoundé à Douala, sans les pauses.'), findsOneWidget);
      await close(tester, login);
    });

    testWidgets('route inconnue : les heures du chauffeur restent, rien n’est inventé', (tester) async {
      final (login, _) = await open(tester, before: (g) => g.known = null);
      await tester.tap(find.text('Yaoundé – Edéa – Douala'));
      await settle(tester);
      expect(find.textContaining('de route'), findsNothing);
      expect(find.textContaining('Réserver'), findsWidgets);
      await close(tester, login);
    });
  });

  group('passager', () {
    testWidgets('sans la position de la voiture : l’heure attendue, corrigée par les escales, avec l’heure prévue', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester);
      gateway.known = null;
      final planned = stops[2].plannedAt;
      gateway.followed = live(departed: start, reached: 1, timings: timings(late: 20));
      await follow(tester, login, reservation(gateway.voyageId));
      expect(find.textContaining('vers ${voyageHour(planned.add(const Duration(minutes: 20)))} (prévu ${voyageHour(planned)})'), findsOneWidget);
      gateway.followed = live(departed: start, reached: 1, timings: timings());
      await tester.pumpWidget(const SizedBox());
      await follow(tester, login, reservation(gateway.voyageId));
      expect(find.text('Arrivée à Douala vers ${voyageHour(planned)}'), findsOneWidget);
      expect(find.textContaining('prévu'), findsNothing, reason: 'on time: one hour only');
      await close(tester, login);
    });

    testWidgets('avant le départ : l’heure prévue, la route, et jamais la position de son téléphone', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester);
      var reads = 0;
      await follow(tester, login, reservation(gateway.voyageId), onRead: () => reads++);
      expect(find.textContaining('Départ prévu'), findsOneWidget);
      expect(find.text('Environ 3\u00A0h\u00A030 de route · 240\u00A0km, + 40\u00A0min de pauses'), findsOneWidget);
      expect((reads, mapCar), (0, null));
      await close(tester, login);
    });

    testWidgets('au rendez-vous, la page du voyage montre la voiture à chercher ; à bord, plus besoin', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester);
      final car = VoyageCar(const DriverCardView('Paul', 'Toyota Hiace', 'Blanc', 'CE 482 AK'), 'Yaoundé Mvan', start);
      for (final (state, shown) in [('confirmed', findsOneWidget), ('boarded', findsNothing)]) {
        await tester.pumpWidget(MaterialApp(home: VoyageLivePage(key: ValueKey(state), login: login, reservation: reservation(gateway.voyageId, state: state),
            mapBuilder: plainMap, readPosition: () async => null, now: () => start, car: car)));
        await settle(tester);
        expect(find.text('CE 482 AK', skipOffstage: false), shown, reason: state);
      }
      await close(tester, login);
    });

    testWidgets('la voiture à une escale : le passager lit la reprise de la route, et une arrivée qui en tient compte', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester);
      gateway.known = road();
      final early = start.add(const Duration(hours: 1)), now = early.add(const Duration(minutes: 10));
      final resume = 'Escale à Edéa\u00a0: reprise de la route vers ${voyageHour(stops[1].plannedAt)}.';
      final arrives = stops[2].plannedAt.toLocal().toString().substring(11, 16);
      gateway.followed = live(departed: start, reached: 1, from: 1, at: edea, now: now, timings: timings(arrivedAt: early));
      await follow(tester, login, reservation(gateway.voyageId, from: 1), now: now);
      expect(find.text(resume), findsOneWidget);
      expect(find.textContaining('Vers $arrives à Douala'), findsOneWidget);
      // On the road again without a word: the stopover is over.
      gateway.followed = live(departed: start, reached: 1, from: 1, at: between(edea, douala, 0.5), now: now, timings: timings(arrivedAt: early));
      await tester.pumpWidget(const SizedBox());
      await follow(tester, login, reservation(gateway.voyageId, from: 1), now: now);
      expect(find.text(resume), findsNothing);
      gateway.followed = live(departed: start, reached: 1, from: 1, at: edea, now: now, timings: timings(arrivedAt: early, leftAt: now));
      await tester.pumpWidget(const SizedBox());
      await follow(tester, login, reservation(gateway.voyageId, from: 1), now: now);
      expect(find.text(resume), findsNothing);
      await close(tester, login);
    });

    testWidgets('à son arrêt : la voiture arrive vers lui', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester);
      gateway.known = road();
      gateway.followed = live(departed: start, reached: 0, from: 1, at: between(yaounde, edea, 0.5));
      await follow(tester, login, reservation(gateway.voyageId, from: 1));
      expect(find.text('La voiture arrive dans environ 1\u00A0h\u00A015'), findsOneWidget);
      expect(find.textContaining('à Edéa · encore 90\u00A0km'), findsOneWidget);
      expect(mapPaths.length, 2, reason: 'the way to the stop, then his own trip');
      await close(tester, login);
    });

    testWidgets('la voiture entre dans la ville de son arrêt : elle arrive toujours vers lui', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester);
      gateway.known = road();
      gateway.followed = live(departed: start, reached: 1, from: 1, at: between(yaounde, edea, 0.95));
      await follow(tester, login, reservation(gateway.voyageId, from: 1));
      expect(find.text('La voiture arrive dans environ 8\u00A0min'), findsOneWidget);
      await close(tester, login);
    });

    testWidgets('à l’entrée de la ville d’arrivée, l’heure est encore donnée ; au centre, il est arrivé', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester);
      gateway.known = road();
      gateway.followed = live(departed: start, reached: 2, at: between(edea, douala, 0.75));
      await follow(tester, login, reservation(gateway.voyageId));
      expect(find.textContaining('Arrivée dans environ 15\u00A0min'), findsOneWidget);
      gateway.followed = live(departed: start, reached: 2, at: douala);
      await tester.pump(const Duration(seconds: 20));
      await settle(tester);
      expect(find.text('Arrivé à Douala'), findsOneWidget);
      await close(tester, login);
    });

    testWidgets('à bord : son téléphone suffit, même si celui du chauffeur est éteint', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester);
      gateway.known = road();
      await follow(tester, login, reservation(gateway.voyageId, state: 'boarded'), here: edea);
      expect(find.text('Arrivée dans environ 1\u00A0h'), findsOneWidget, reason: 'one hour of road from Edéa to Douala');
      expect(find.text('Calculé avec la position de ton téléphone.'), findsOneWidget);
      expect(mapCar, edea);
      await close(tester, login);
    });

    testWidgets('à bord sans sa position : celle de la voiture', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester);
      gateway.known = road();
      gateway.followed = live(departed: start, reached: 1, at: edea);
      await follow(tester, login, reservation(gateway.voyageId, state: 'boarded'));
      expect(find.text('Arrivée dans environ 1\u00A0h'), findsOneWidget);
      expect(find.text('Calculé avec la position de ton téléphone.'), findsNothing);
      await close(tester, login);
    });

    testWidgets('l’heure d’arrivée bouge avec la voiture, la route n’est lue qu’une fois', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester);
      gateway.known = road();
      gateway.followed = live(departed: start, reached: 0, at: yaounde);
      await follow(tester, login, reservation(gateway.voyageId));
      expect(find.text('Arrivée dans environ 3\u00A0h\u00A030'), findsOneWidget);
      gateway.followed = live(departed: start, reached: 1, at: edea);
      await tester.pump(const Duration(seconds: 20));
      await settle(tester);
      expect(find.text('Arrivée dans environ 1\u00A0h'), findsOneWidget);
      expect((gateway.roadReads, gateway.followedIds.length), (1, 2));
      await close(tester, login);
    });

    testWidgets('une position ancienne, un arrêt et un silence sont dits', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester);
      gateway.followed = live(departed: start, reached: 0, at: yaounde, positionAt: start.subtract(const Duration(minutes: 12)));
      await follow(tester, login, reservation(gateway.voyageId));
      expect(find.text('Dernière position de la voiture\u00a0: il y a 12\u00A0min.'), findsOneWidget);
      gateway.followed = live(departed: start, reached: 0, at: yaounde, still: start.subtract(const Duration(minutes: 25)));
      await tester.pump(const Duration(seconds: 20));
      await settle(tester);
      expect(find.text('La voiture est à l’arrêt depuis 25\u00A0min.'), findsOneWidget);
      gateway.followed = live(departed: start, reached: 0);
      await tester.pump(const Duration(seconds: 20));
      await settle(tester);
      expect(find.textContaining('La position de la voiture n’arrive plus'), findsOneWidget);
      await close(tester, login);
    });

    testWidgets('un téléphone mal réglé : l’heure du serveur compte', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester);
      gateway.known = road();
      gateway.followed = live(departed: start, reached: 1, at: edea);
      await follow(tester, login, reservation(gateway.voyageId), now: start.add(const Duration(hours: 5)));
      expect(find.text('Arrivée dans environ 1\u00A0h'), findsOneWidget);
      expect(find.textContaining('Dernière position'), findsNothing);
      await close(tester, login);
    });

    testWidgets('arrivé, puis réservation qui n’a plus droit : plus rien n’est demandé', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester);
      gateway.followed = live(departed: start, ended: start);
      await follow(tester, login, reservation(gateway.voyageId));
      expect(find.text('Arrivé à Douala'), findsOneWidget);
      gateway.problem = const PhotoProblem(PhotoFailure.notFound);
      await tester.pump(const Duration(seconds: 20));
      await settle(tester);
      expect(find.text('Ce voyage ne peut plus être suivi.'), findsOneWidget);
      final reads = gateway.followedIds.length;
      await tester.pump(const Duration(minutes: 2));
      expect(gateway.followedIds.length, reads);
      await close(tester, login);
    });

    testWidgets('réseau perdu : l’écran le dit et reprend seul', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester);
      gateway.problem = const PhotoProblem(PhotoFailure.uncertain);
      await follow(tester, login, reservation(gateway.voyageId));
      expect(find.text('Connexion perdue. On réessaie tout seul.'), findsOneWidget);
      gateway.problem = null;
      await tester.pump(const Duration(seconds: 20));
      await settle(tester);
      expect(find.text('Connexion perdue. On réessaie tout seul.'), findsNothing);
      expect(find.textContaining('Départ prévu'), findsOneWidget);
      await close(tester, login);
    });

    testWidgets('petit téléphone, grandes lettres, en anglais : rien ne déborde', (tester) async {
      phone(tester, width: 320, height: 568, letters: 2);
      appLanguage.value = AppLanguage.en;
      final (login, gateway) = await signedIn(tester);
      gateway.followed = live(departed: start, reached: 0, at: yaounde, still: start.subtract(const Duration(minutes: 25)));
      await follow(tester, login, reservation(gateway.voyageId));
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Arrival in about'), findsOneWidget);
      await close(tester, login);
    });

    testWidgets('« Mes réservations » : seulement une place payée, récente', (tester) async {
      phone(tester, height: 1400);
      final (login, gateway) = await signedIn(tester);
      final soon = DateTime.now().add(const Duration(hours: 1));
      Map<String, Object?> seat(String state, DateTime at) => {
        'reservationId': randomLoginId(), 'voyageId': gateway.voyageId, 'fromIndex': 0, 'toIndex': 2, 'seats': 2, 'seatPriceXaf': 6000,
        'totalXaf': 12000, 'state': state, 'holdExpiresAt': iso(at), 'boardingAt': iso(at), 'refundXaf': null, 'driverXaf': null, 'wakaXaf': null,
        'feePercent': null, 'boardingCode': '482913', 'idempotentReplay': false,
      };
      gateway.reservations.addAll([seat('confirmed', soon), seat('awaiting_payment', soon), seat('confirmed', soon.subtract(const Duration(days: 3)))]);
      await tester.pumpWidget(MaterialApp(home: VoyagesPage(login: login, pickDateTime: (_, {initial, earliest}) async => null, mapBuilder: plainMap,
          readPosition: () async => null)));
      await settle(tester);
      await tester.tap(find.text('Mes réservations'));
      await settle(tester);
      expect(find.text('Suivre le voyage'), findsOneWidget);
      // The words keep the width of the phone, the buttons are under them.
      expect(tester.getSize(find.textContaining('Code d’embarquement').first).width, greaterThan(250));
      await tester.tap(find.text('Suivre le voyage'));
      await settle(tester);
      expect(find.textContaining('Départ prévu'), findsOneWidget);
      expect(gateway.followedIds.single, gateway.reservations.first['reservationId']);
      await close(tester, login);
    });
  });

  group('chauffeur', () {
    VoyageView voyage(RoadFixture g) => VoyageView.parse({
      'voyageId': g.voyageId, 'category': 'private', 'seats': 4, 'state': 'published',
      'stops': [for (final s in stops) {'place': s.place, 'plannedAt': iso(s.plannedAt)}],
      'prices': {'0-1': 4000, '0-2': 6000, '1-2': 2000}, 'availableSeats': {'0-1': 4, '0-2': 4, '1-2': 4},
      'createdAt': iso(start.subtract(const Duration(days: 2))), 'idempotentReplay': false, 'driverFirstName': 'Paul', 'vehicle': 'Toyota Hiace',
    });
    Future<void> card(WidgetTester tester, LoginFlow login, RoadFixture g, VoyageBeacon beacon, {DateTime? now, RidePoint? here = edea}) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: DriveVoyageCard(key: UniqueKey(), login: login,
          voyage: voyage(g), readPosition: () async => here, beacon: beacon, now: () => now ?? start)))));
      await settle(tester);
    }

    testWidgets('aux escales : « Arrivé à Edéa », puis « Je repars d’Edéa » ; « Je suis arrivé » au dernier arrêt seulement', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester, stopovers: true);
      final g = gateway as StopoverFixture;
      g.plan = timings();
      g.driven = live(id: g.voyageId, departed: start, reached: 0, timings: g.plan);
      final beacon = VoyageBeacon();
      await card(tester, login, g, beacon);
      expect(find.text('Arrivé à Edéa'), findsOneWidget);
      expect(find.text('Je suis arrivé'), findsNothing);
      await tester.tap(find.text('Arrivé à Edéa'));
      await settle(tester);
      expect(g.said, ['arrived 1']);
      expect(find.text('Arrivé à Edéa'), findsNothing);
      expect(find.text('Je repars d’Edéa'), findsOneWidget);
      expect(find.text('Je suis arrivé'), findsNothing);
      await tester.tap(find.text('Je repars d’Edéa'));
      await settle(tester);
      expect(g.said, ['arrived 1', 'left 1']);
      expect(find.text('Je repars d’Edéa'), findsNothing);
      expect(find.text('Je suis arrivé'), findsOneWidget);
      beacon.stop();
      await close(tester, login);
    });

    testWidgets('repartir d’une escale où un passager payé n’est pas monté : une question, et il reste libre', (tester) async {
      phone(tester, width: 320, height: 640, letters: 1.3);
      final (login, gateway) = await signedIn(tester, stopovers: true);
      final g = gateway as StopoverFixture;
      g.plan = timings(arrivedAt: start.add(const Duration(hours: 2, minutes: 35)));
      g.driven = live(id: g.voyageId, departed: start, reached: 1, timings: g.plan);
      g.seated = const [(1, 1, 'confirmed'), (1, 1, 'boarded'), (0, 1, 'confirmed')];
      final beacon = VoyageBeacon();
      await card(tester, login, g, beacon);
      await tester.tap(find.text('Je repars d’Edéa'));
      await settle(tester);
      expect(find.text('1 passager n’est pas encore monté. Partir quand même\u00a0?'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Attendre'));
      await settle(tester);
      expect(g.said, isEmpty);
      await tester.tap(find.text('Je repars d’Edéa'));
      await settle(tester);
      await tester.tap(find.text('Partir quand même'));
      await settle(tester);
      expect(g.said, ['left 1']);
      beacon.stop();
      await close(tester, login);
    });

    // Final review, 22 December 2026: Edéa crossed without a word; at Douala he ends his voyage, nothing is asked about Edéa.
    testWidgets('une escale déjà dépassée sans un mot : plus de bouton pour elle, « Je suis arrivé » à la fin', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester, stopovers: true);
      final g = gateway as StopoverFixture;
      g.plan = timings();
      g.driven = live(id: g.voyageId, departed: start, reached: 2, timings: g.plan);
      final beacon = VoyageBeacon();
      await card(tester, login, g, beacon, here: douala);
      expect(find.text('Arrivé à Edéa'), findsNothing);
      expect(find.text('Je repars d’Edéa'), findsNothing);
      expect(find.text('Je suis arrivé'), findsOneWidget);
      beacon.stop();
      await close(tester, login);
    });

    testWidgets('un voyage d’avant, sans durée d’escale : aucun bouton d’escale, « Je suis arrivé » comme avant', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester, stopovers: true);
      final g = gateway as StopoverFixture;
      for (final plan in [const <StopTiming>[], timings(wait: 0)]) {
        g.plan = plan;
        g.driven = live(id: g.voyageId, departed: start, reached: 0, timings: plan);
        final beacon = VoyageBeacon();
        await card(tester, login, g, beacon);
        expect(find.textContaining('Arrivé à'), findsNothing);
        expect(find.text('Je suis arrivé'), findsOneWidget);
        beacon.stop();
      }
      await close(tester, login);
    });

    testWidgets('démarrer, rouler, arriver : la position part toutes les 20 secondes, puis plus jamais', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester);
      gateway.driven = live(id: gateway.voyageId);
      final beacon = VoyageBeacon();
      await card(tester, login, gateway, beacon);
      expect(gateway.moves, isEmpty, reason: 'nothing before he starts');
      // « Nouvelle version » (17 December 2026): never offered while this phone tells where the car is.
      var mark = 'a';
      newVersion = NewVersion(read: () async => mark, reload: () {});
      addTearDown(() => newVersion = NewVersion());
      await newVersion.start();
      mark = 'b';
      await newVersion.check();
      expect(newVersion.offered, isTrue);
      await tester.tap(find.text('Démarrer le voyage'));
      await settle(tester);
      expect(newVersion.offered, isFalse);
      expect(gateway.moves, [edea]);
      expect(find.text('Tu es en route'), findsOneWidget);
      expect(find.textContaining('Edéa dans environ'), findsOneWidget);
      await tester.pump(const Duration(seconds: 20));
      await settle(tester);
      expect(gateway.moves.length, 2);
      // Another page of the app: it goes on.
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pump(const Duration(seconds: 20));
      await settle(tester);
      expect(gateway.moves.length, 3);
      await card(tester, login, gateway, beacon);
      await tester.tap(find.text('Je suis arrivé'));
      await settle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Je suis arrivé'));
      await settle(tester);
      expect(find.text('Voyage terminé'), findsOneWidget);
      expect(newVersion.offered, isTrue);
      final sent = gateway.moves.length;
      await tester.pump(const Duration(minutes: 3));
      expect(gateway.moves.length, sent);
      await close(tester, login);
    });

    testWidgets('des passagers payés sans code : il est prévenu avant de partir, et reste libre de partir', (tester) async {
      phone(tester, width: 320, height: 640, letters: 1.3);
      final (login, gateway) = await signedIn(tester);
      gateway.driven = live(id: gateway.voyageId);
      gateway.seated = const [(0, 2, 'confirmed'), (0, 1, 'confirmed'), (0, 1, 'boarded'), (0, 1, 'awaiting_payment'), (1, 1, 'confirmed')];
      final beacon = VoyageBeacon();
      await card(tester, login, gateway, beacon);
      await tester.tap(find.text('Démarrer le voyage'));
      await settle(tester);
      expect(find.textContaining('Places payées sans code\u00a0: 3'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Demander les codes'));
      await settle(tester);
      expect(gateway.done, isNot(contains('depart')));
      await tester.tap(find.text('Démarrer le voyage'));
      await settle(tester);
      await tester.tap(find.text('Partir quand même'));
      await settle(tester);
      expect(gateway.done, contains('depart'));
      expect(find.text('Tu es en route'), findsOneWidget);
      beacon.stop();
      await close(tester, login);
    });

    testWidgets('tous embarqués, ou liste introuvable : le départ n’est pas retenu', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester);
      for (final lost in [false, true]) {
        gateway.driven = live(id: gateway.voyageId);
        gateway.seated = const [(0, 2, 'boarded'), (1, 1, 'confirmed')];
        gateway.listProblem = lost ? const PhotoProblem(PhotoFailure.uncertain) : null;
        gateway.done.clear();
        final beacon = VoyageBeacon();
        await card(tester, login, gateway, beacon);
        await tester.tap(find.text('Démarrer le voyage'));
        await settle(tester);
        expect(gateway.done, contains('depart'));
        expect(find.text('Partir quand même'), findsNothing);
        beacon.stop();
      }
      await close(tester, login);
    });

    testWidgets('« Mes voyages » : à l’heure du départ, « Départ et passagers » mène au bouton', (tester) async {
      phone(tester, height: 1400);
      final (login, gateway) = await signedIn(tester);
      gateway.mine = [DateTime.now().add(const Duration(minutes: 10)), DateTime.now().add(const Duration(days: 2))];
      await tester.pumpWidget(MaterialApp(home: VoyagesPage(login: login, pickDateTime: (_, {initial, earliest}) async => null, mapBuilder: plainMap,
          readPosition: () async => null)));
      await settle(tester);
      await tester.ensureVisible(find.text('Mes voyages'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mes voyages'));
      await settle(tester);
      expect((find.text('Départ et passagers').evaluate().length, find.text('Passagers').evaluate().length), (1, 1));
      await tester.tap(find.text('Départ et passagers'));
      await settle(tester);
      expect(find.text('Démarrer le voyage'), findsOneWidget);
      await close(tester, login);
    });

    testWidgets('trop tôt : le bouton attend 30 minutes avant le départ', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester);
      final beacon = VoyageBeacon();
      await card(tester, login, gateway, beacon, now: start.subtract(const Duration(hours: 2)));
      expect(find.textContaining('Possible 30 minutes avant le départ'), findsOneWidget);
      await tester.tap(find.text('Démarrer le voyage'), warnIfMissed: false);
      await settle(tester);
      expect(gateway.done, ['driven']);
      await close(tester, login);
    });

    testWidgets('sans localisation, il est prévenu et rien ne part', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester);
      gateway.driven = live(id: gateway.voyageId, departed: start);
      final beacon = VoyageBeacon();
      await card(tester, login, gateway, beacon, here: null);
      expect(find.textContaining('active la localisation'), findsOneWidget);
      expect(gateway.moves, isEmpty);
      beacon.stop();
      await close(tester, login);
    });

    testWidgets('sans réseau, il est prévenu ; un voyage fermé par le serveur arrête tout', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester);
      gateway.driven = live(id: gateway.voyageId, departed: start);
      final beacon = VoyageBeacon();
      await card(tester, login, gateway, beacon);
      expect(gateway.moves.length, 1, reason: 'opened again, a voyage on the road takes up where it was');
      gateway.problem = const PhotoProblem(PhotoFailure.uncertain);
      await tester.pump(const Duration(seconds: 20));
      await settle(tester);
      expect(find.textContaining('Pas de réseau'), findsOneWidget);
      gateway.problem = const PhotoProblem(PhotoFailure.notEditable);
      await tester.pump(const Duration(seconds: 20));
      await settle(tester);
      expect(beacon.live, isNull);
      final sent = gateway.moves.length;
      await tester.pump(const Duration(minutes: 3));
      expect(gateway.moves.length, sent);
      await close(tester, login);
    });

    testWidgets('déconnecté : la position ne part plus', (tester) async {
      phone(tester);
      final (login, gateway) = await signedIn(tester);
      gateway.driven = live(id: gateway.voyageId, departed: start);
      final beacon = VoyageBeacon();
      await card(tester, login, gateway, beacon);
      expect(gateway.moves.length, 1);
      await tester.runAsync(login.revoke);
      await tester.pump(const Duration(seconds: 20));
      await settle(tester);
      expect((gateway.moves.length, beacon.live), (1, null));
      await close(tester, login);
    });

    testWidgets('publier avec ses pauses', (tester) async {
      phone(tester, width: 900, height: 2400);
      var calls = 0;
      final (login, gateway) = await signedIn(tester);
      await tester.pumpWidget(MaterialApp(home: VoyagesPage(login: login, mapBuilder: plainMap, readPosition: () async => null,
          pickDateTime: (_, {initial, earliest}) async => DateTime.now().add(Duration(hours: 2 + 4 * calls++)))));
      await settle(tester);
      await tester.tap(find.text('Mes voyages'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Publier un voyage'));
      await tester.pumpAndSettle();
      await writeRoad(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Yaoundé – Douala (F)'), '6000');
      await tester.pump();
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byTooltip('Courtes pauses (10 min)\u00a0: Plus'));
        await tester.pump();
      }
      for (var i = 0; i < 5; i++) {
        await tester.tap(find.byTooltip('Pauses repas (30 min)\u00a0: Plus'), warnIfMissed: false);
        await tester.pump();
      }
      await timesRead(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Publier'));
      await settle(tester);
      final sent = gateway.published.single;
      expect((sent.shortBreaks, sent.mealBreaks), (2, maxMealBreaks), reason: 'three meals at most');
      await close(tester, login);
    });
  });
}
