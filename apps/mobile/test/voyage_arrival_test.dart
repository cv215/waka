import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/home/presentation/activity_tab.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_arrival_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_models.dart';
import 'package:waka_mobile/features/voyages/presentation/voyages_page.dart';

import 'driver_document_test.dart' as fixture;
import 'voyages_page_test.dart' show VoyageFixture, iso, reservationJson, voyageJson;

/// Founder, 22 December 2026: 30 % at boarding, the rest when the passenger confirms his arrival; one meeting place for
/// everybody, or the driver who comes to the door.
Map<String, Object?> arrivalJson(String state, {bool? confirmable, int? advance}) => {
  'state': state, 'declaredAt': state == 'riding' ? null : '2026-12-22T14:00:00Z', 'dueAt': state == 'riding' ? null : '2026-12-22T18:00:00Z',
  'confirmable': ?confirmable, 'advanceXaf': ?advance,
};
const seatId = '22222222-2222-4222-8222-222222222222';

class ArrivalFixture extends VoyageFixture implements VoyageArrivalGateway {
  ArrivalFixture(super.session);
  final calls = <String>[];
  /// Leaves tomorrow: a meeting place is set for a voyage still to come.
  @override
  Future<List<VoyageView>> myVoyages(LoginSession s, String c) async {
    final start = DateTime.now().add(const Duration(days: 1));
    return mineHasVoyage ? [VoyageView.parse({...voyageJson(voyageId), 'stops': [
      {'place': 'Yaoundé', 'plannedAt': iso(start)}, {'place': 'Edéa', 'plannedAt': iso(start.add(const Duration(hours: 3)))},
      {'place': 'Douala', 'plannedAt': iso(start.add(const Duration(hours: 4)))},
    ]})] : const [];
  }
  Map<String, Object?> meeting = {'place': null, 'pickup': null, 'askable': true};
  Map<String, Object?> driver = {'meetings': <Object?>[], 'pickups': <Object?>[]};
  Map<String, Object?>? passengerArrival;
  PhotoProblem? problem;
  bool unread = false;
  /// Readings of the meeting, and one that takes its time.
  int reads = 0;
  Completer<void>? slow;

  /// What the driver earns on this seat.
  int share = 10800;
  bool absent = false;

  Map<String, Object?> pickup(String state, String? place, {String? at}) =>
      {'reservationId': seatId, 'state': state, 'place': place, 'askedAt': '2026-12-22T08:00:00Z', 'pickupAt': at};

  @override
  Future<ReservationView> confirmVoyageArrival(LoginSession s, String c, String id) async {
    calls.add('arrivée');
    if (problem case final p?) throw p;
    reservations.single['arrival'] = arrivalJson('paid', confirmable: false);
    return ReservationView.parse(reservations.single);
  }
  @override
  Future<VoyageMoney> voyageMoney(LoginSession s, String c) async => VoyageMoney.parse({'totalXaf': 7560, 'seats': 2});
  @override
  Future<SeatMeeting> seatMeeting(LoginSession s, String c, String id) async {
    reads++;
    if (unread) throw const PhotoProblem(PhotoFailure.unavailable);
    return SeatMeeting.parse(meeting);
  }
  @override
  Future<SeatMeeting> askPickup(LoginSession s, String c, String id, String place) async {
    calls.add('demande:$place');
    if (problem case final p?) throw p;
    return SeatMeeting.parse(meeting = {...meeting, 'pickup': pickup('asked', place), 'askable': false});
  }
  @override
  Future<SeatMeeting> withdrawPickup(LoginSession s, String c, String id) async {
    calls.add('retrait');
    return SeatMeeting.parse(meeting = {...meeting, 'pickup': pickup('withdrawn', null), 'askable': true});
  }
  @override
  Future<DriverMeetings> driverMeetings(LoginSession s, String c, String id) async {
    reads++;
    final answer = DriverMeetings.parse(driver);
    await slow?.future;
    return answer;
  }
  @override
  Future<DriverMeetings> setMeeting(LoginSession s, String c, String id, int index, String place) async {
    calls.add('rendez-vous:$index:$place');
    if (problem case final p?) throw p;
    return DriverMeetings.parse(driver = {...driver, 'meetings': [{'stopIndex': index, 'place': place}]});
  }
  @override
  Future<DriverMeetings> answerPickup(LoginSession s, String c, String id, String reservation, DateTime? at) async {
    calls.add(at == null ? 'refus' : 'accord:${iso(at)}');
    return DriverMeetings.parse(driver = {...driver, 'pickups': at == null ? <Object?>[] : [pickup('accepted', 'Mokolo, portail bleu', at: iso(at))]});
  }
  @override
  Future<List<PassengerView>> voyagePassengers(LoginSession s, String c, String voyage) async => [
    PassengerView.parse({'reservationId': seatId, 'fromIndex': 0, 'toIndex': 2, 'seats': 2,
      'state': absent ? 'no_show' : boardings.isEmpty && passengerArrival == null ? 'confirmed' : 'boarded', 'boardingAt': iso(DateTime.utc(2026, 11, 15, 6)),
      'driverXaf': !absent && boardings.isEmpty && passengerArrival == null ? null : share,
      if (boardings.isNotEmpty || passengerArrival != null) 'arrival': passengerArrival ?? arrivalJson('riding', advance: 3240)}),
  ];
  @override
  Future<PassengerView> boardPassenger(LoginSession s, String c, String voyage, String code) async {
    if (problem case final p?) throw p;
    boardings.add(code);
    return PassengerView.parse({'reservationId': seatId, 'fromIndex': 0, 'toIndex': 2, 'seats': 2, 'state': 'boarded',
      'boardingAt': iso(DateTime.utc(2026, 11, 15, 6)), 'driverXaf': 10800});
  }
}

Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

Future<ArrivalFixture> open(WidgetTester tester, void Function(ArrivalFixture) ready, {Size size = const Size(360, 2600), Widget Function(LoginFlow)? page}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (login, gateway) = (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = ArrivalFixture(session);
    ready(gateway);
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
  addTearDown(login.dispose);
  await tester.pumpWidget(MaterialApp(home: page?.call(login) ?? VoyagesPage(login: login, pickDateTime: (_, {initial, earliest}) async => null)));
  await settle(tester);
  return gateway;
}

Future<void> bookings(WidgetTester tester) async {
  await tester.tap(find.text('Mes réservations'));
  await settle(tester);
}

void main() {
  test('lecture stricte : une forme inconnue est refusée', () {
    expect(VoyageArrival.parse(null), isNull);
    expect(VoyageArrival.parse(arrivalJson('asked', confirmable: true))!.confirmable, isTrue);
    for (final bad in [{...arrivalJson('asked'), 'state': 'other'}, {...arrivalJson('asked'), 'phone': '6'}, {...arrivalJson('paid'), 'advanceXaf': -1},
      {...arrivalJson('asked'), 'dueAt': 'demain'}]) {
      expect(() => VoyageArrival.parse(bad), throwsA(isA<PhotoProblem>()), reason: '$bad');
    }
    expect(() => VoyageMoney.parse({'totalXaf': -1, 'seats': 0}), throwsA(isA<PhotoProblem>()));
    // An accepted pick-up always says when.
    expect(() => VoyagePickup.parse({'reservationId': seatId, 'state': 'accepted', 'place': 'x', 'askedAt': null, 'pickupAt': null}),
        throwsA(isA<PhotoProblem>()));
  });

  test('heure de passage : le même jour, ou la veille quand on part après minuit', () {
    final morning = DateTime(2026, 12, 24, 6), night = DateTime(2026, 12, 24, 0, 30);
    expect(pickupMoment(const TimeOfDay(hour: 5, minute: 20), morning), DateTime(2026, 12, 24, 5, 20));
    expect(pickupMoment(const TimeOfDay(hour: 23, minute: 50), night), DateTime(2026, 12, 23, 23, 50));
  });

  testWidgets('le passager confirme son arrivée, jamais au premier toucher', (tester) async {
    final gateway = await open(tester, (g) => g.reservations.add({...reservationJson(g.voyageId, state: 'boarded'),
      'arrival': arrivalJson('asked', confirmable: true)}));
    await bookings(tester);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsOneWidget);
    await tester.tap(find.text('Je suis bien arrivé'));
    await tester.pumpAndSettle();
    expect(gateway.calls, isEmpty);
    await tester.tap(find.text('Pas encore'));
    await tester.pumpAndSettle();
    expect(gateway.calls, isEmpty);
    await tester.tap(find.text('Je suis bien arrivé'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Oui, je suis arrivé'));
    await settle(tester);
    expect(gateway.calls, ['arrivée']);
    expect(find.text('Merci\u00a0! Ton chauffeur est payé.'), findsOneWidget);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('de retour sur l’onglet Voyages, la question de l’arrivée est là sans rien toucher', (tester) async {
    final visit = ValueNotifier(0);
    addTearDown(visit.dispose);
    final gateway = await open(tester, (g) => g.reservations.add(reservationJson(g.voyageId, state: 'confirmed')),
        page: (login) => ValueListenableBuilder(valueListenable: visit, builder: (_, v, _) => VoyagesPage(login: login, visit: v)));
    await bookings(tester);
    expect(find.text('Je suis bien arrivé'), findsNothing);
    gateway.reservations.single.addAll({'state': 'boarded', 'boardingCode': null, 'arrival': arrivalJson('asked', confirmable: true)});
    visit.value++;
    await settle(tester);
    expect(find.text('Je suis bien arrivé'), findsOneWidget);
  });

  testWidgets('Activité : un voyage à confirmer est en cours, jamais « Avant »', (tester) async {
    var opened = 0;
    final gateway = await open(tester, (g) => g.reservations.add({...reservationJson(g.voyageId, state: 'boarded'),
      'arrival': arrivalJson('asked', confirmable: true)}), page: (login) => ActivityTab(login: login, openRide: () {}, openBookings: () => opened++));
    expect(gateway.reservations, hasLength(1));
    expect(find.text('En cours'), findsOneWidget);
    expect(find.text('Avant'), findsNothing);
    await tester.tap(find.textContaining('Arrivée à confirmer'));
    expect(opened, 1, reason: 'the bookings, where he confirms');
  });

  testWidgets('après un signalement, l’écran dit que l’argent est bloqué et ne promet plus d’heure', (tester) async {
    await open(tester, (g) => g
      ..reservations.add({...reservationJson(g.voyageId, state: 'boarded'), 'arrival': arrivalJson('asked', confirmable: true)})
      ..incidents.add({...g.incidentJson('open', [g.msg('report', 'client', 'Laissé à Edéa.')]), 'reservationId': g.reservations.single['reservationId']}));
    await bookings(tester);
    expect(find.textContaining('l’assistance décide'), findsOneWidget);
    expect(find.textContaining('Sans réponse ni signalement'), findsNothing);
    expect(find.text('Signaler un problème'), findsNothing);
    expect(find.text('Je suis bien arrivé'), findsOneWidget);
  });

  testWidgets('arrivé et payé : plus rien à suivre ni à vérifier', (tester) async {
    await open(tester, (g) => g.reservations.add({...reservationJson(g.voyageId, state: 'boarded'), 'arrival': arrivalJson('paid', confirmable: false)}));
    await bookings(tester);
    expect(find.textContaining('· arrivé'), findsOneWidget);
    expect(find.text('Suivre le voyage'), findsNothing);
    expect(find.textContaining('Vérifie la plaque'), findsNothing);
  });

  // Founder, 29 December 2026: « si il y'a un problème son argent sera re crédité sur son compte ».
  testWidgets('voyage remboursé par l’assistance : lu dans « Mes réservations » et dans Activité', (tester) async {
    Map<String, Object?> back(ArrivalFixture g) => {...reservationJson(g.voyageId, state: 'boarded', refund: 5000, fee: 0),
      'arrival': arrivalJson('paid', confirmable: false)};
    await open(tester, (g) => g.reservations.add(back(g)));
    await bookings(tester);
    expect(find.textContaining('· remboursé 5\u202f000\u00a0F'), findsOneWidget);
    expect(find.textContaining('frais'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await open(tester, (g) => g.reservations.add(back(g)), page: (login) => ActivityTab(login: login, openRide: () {}));
    expect(find.textContaining('Terminée · remboursé 5\u202f000\u00a0F'), findsOneWidget);
  });

  testWidgets('absent puis remboursé en plus : les frais retenus au départ ne se lisent plus à côté', (tester) async {
    await open(tester, (g) => g.reservations.addAll([
      {...reservationJson(g.voyageId, state: 'no_show', refund: 8400, fee: 30)},
      {...reservationJson(g.voyageId, state: 'no_show', refund: 12000, fee: 30)}]));
    await bookings(tester);
    expect(find.textContaining('· remboursé 8\u202f400\u00a0F (frais 30 %)'), findsOneWidget);
    expect(find.textContaining('· remboursé 12\u202f000\u00a0F'), findsOneWidget);
    expect(find.textContaining('12\u202f000\u00a0F (frais'), findsNothing);
  });

  testWidgets('en route, rien n’est demandé au passager', (tester) async {
    await open(tester, (g) => g.reservations.add({...reservationJson(g.voyageId, state: 'boarded'), 'arrival': arrivalJson('riding', confirmable: false)}));
    await bookings(tester);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsNothing);
    expect(find.text('Je suis bien arrivé'), findsNothing);
  });

  testWidgets('place payée : le rendez-vous exact, et la demande de prise à domicile', (tester) async {
    final gateway = await open(tester, (g) => g
      ..meeting = {'place': 'Agence Mvan, devant la station', 'pickup': null, 'askable': true}
      ..reservations.add(reservationJson(g.voyageId, state: 'confirmed')));
    await bookings(tester);
    expect(find.text('Agence Mvan, devant la station'), findsOneWidget);
    await tester.tap(find.text('Demander qu’il passe me chercher'));
    await tester.pumpAndSettle();
    gateway.problem = const PhotoProblem(PhotoFailure.invalid, 'CONTACT_BLOCKED');
    await tester.enterText(find.byType(TextField).last, 'Mokolo, 677 00 00 00');
    await tester.pump();
    await tester.tap(find.text('Envoyer'));
    await settle(tester);
    expect(find.textContaining('N’écris ni numéro'), findsOneWidget);
    gateway.problem = null;
    await tester.tap(find.text('Demander qu’il passe me chercher'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Mokolo, portail bleu');
    await tester.pump();
    await tester.tap(find.text('Envoyer'));
    await settle(tester);
    expect(find.textContaining('En attente de sa réponse'), findsOneWidget);
    await tester.tap(find.text('Je vais au rendez-vous'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('J’y vais'));
    await settle(tester);
    expect(gateway.calls, ['demande:Mokolo, 677 00 00 00', 'demande:Mokolo, portail bleu', 'retrait']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('prise à domicile acceptée : l’heure, le lieu et le code à donner', (tester) async {
    await open(tester, (g) => g
      ..meeting = {'place': null, 'pickup': g.pickup('accepted', 'Mokolo, portail bleu', at: '2026-12-24T04:30:00Z'), 'askable': false}
      ..reservations.add(reservationJson(g.voyageId, state: 'confirmed')));
    await bookings(tester);
    expect(find.textContaining('Ton chauffeur passe te chercher à'), findsOneWidget);
    expect(find.text('Donne-lui ton code quand tu montes.'), findsOneWidget);
  });

  Future<ArrivalFixture> passengers(WidgetTester tester, void Function(ArrivalFixture) ready) async {
    final gateway = await open(tester, (g) => ready(g..mineHasVoyage = true));
    await tester.ensureVisible(find.text('Mes voyages'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mes voyages'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Passagers'));
    await settle(tester);
    return gateway;
  }

  testWidgets('le chauffeur fixe le rendez-vous, voit l’argent bloqué, et reçoit l’avance à la montée', (tester) async {
    final gateway = await passengers(tester, (_) {});
    expect(find.text('7 560\u00a0F bloqués pour toi'), findsOneWidget);
    await tester.tap(find.text('Préciser').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Agence Mvan');
    await tester.pump();
    await tester.tap(find.text('Envoyer'));
    await settle(tester);
    expect(gateway.calls, ['rendez-vous:0:Agence Mvan']);
    expect(find.text('Agence Mvan'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Code du passager'), '482913');
    await tester.tap(find.widgetWithText(OutlinedButton, 'Embarquer'));
    await settle(tester);
    expect(find.text('Passager embarqué\u00a0: 2 places. 3 240\u00a0F pour ton carburant tout de suite, 7 560\u00a0F à l’arrivée.'), findsOneWidget);
    expect(find.text('À bord · 3 240\u00a0F reçus, 7 560\u00a0F à l’arrivée'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('chauffeur : sa part d’un passager remboursé se lit reprise, jamais « 0 F reçus »', (tester) async {
    await passengers(tester, (g) => g..passengerArrival = arrivalJson('paid', advance: 0)..share = 0);
    expect(find.text('Arrivé · ta part a été reprise après la décision de l’assistance'), findsOneWidget);
    expect(find.textContaining('reçus'), findsNothing);
    // Never the green sign of a passenger who paid him (founder, 28 December 2026: its nature is seen before a word is read).
    expect(find.byIcon(Icons.check_circle), findsNothing);
    expect(find.byIcon(Icons.cancel), findsOneWidget);
  });

  testWidgets('chauffeur : la part d’un absent remboursé se lit reprise, jamais « 0 F pour toi »', (tester) async {
    await passengers(tester, (g) => g..absent = true..share = 0);
    expect(find.text('Absent · ta part a été reprise après la décision de l’assistance'), findsOneWidget);
    expect(find.byIcon(Icons.cancel), findsOneWidget);
  });

  testWidgets('rendez-vous non lu : c’est dit, « Réessayer » le lit, et le retour dans l’application aussi', (tester) async {
    final gateway = await open(tester, (g) {
      g.unread = true;
      g.meeting = {'place': 'Mvan, devant la pharmacie', 'pickup': null, 'askable': true};
      g.reservations.add(reservationJson(g.voyageId, state: 'confirmed'));
    });
    await bookings(tester);
    expect(find.text('Le rendez-vous n’a pas pu être lu.'), findsOneWidget);
    gateway.unread = false;
    await tester.tap(find.text('Réessayer').last);
    await settle(tester);
    expect(find.text('Mvan, devant la pharmacie'), findsOneWidget);
    gateway.meeting = {...gateway.meeting, 'place': 'Mvan, station Total'};
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.hidden,
      AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await settle(tester);
    expect(find.text('Mvan, station Total'), findsOneWidget);
  });

  testWidgets('« viens me chercher » : la demande et la réponse paraissent sur les pages déjà ouvertes ; cachées, elles ne demandent rien', (tester) async {
    void life(List<AppLifecycleState> states) => states.forEach(tester.binding.handleAppLifecycleStateChanged);
    Future<void> minutes(int n) async {
      for (var s = 0; s < n * 60 + 2; s += 2) { await tester.pump(const Duration(seconds: 2)); }
      await settle(tester);
    }
    const away = [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused];
    const back = [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed];
    // The driver, his passengers' page open.
    final driver = await passengers(tester, (_) {});
    expect(find.text('Mokolo, portail bleu'), findsNothing);
    driver.driver = {'meetings': <Object?>[], 'pickups': [driver.pickup('asked', 'Mokolo, portail bleu')]};
    await minutes(1);
    expect(find.text('Mokolo, portail bleu'), findsOneWidget);
    life(away);
    final hidden = driver.reads;
    await minutes(3);
    expect(driver.reads, hidden);
    life(back);
    await settle(tester);
    // A reading under way never swallows what he touches.
    driver.slow = Completer();
    await tester.pump(const Duration(minutes: 1));
    await tester.tap(find.text('Je ne peux pas'));
    await tester.pump();
    driver.slow!.complete();
    driver.slow = null;
    await settle(tester);
    expect(driver.calls, ['refus']);
    expect(find.text('Mokolo, portail bleu'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    // The passenger, who waits for the answer.
    final seat = await open(tester, (g) {
      g.meeting = {'place': 'Mvan, devant la pharmacie', 'pickup': g.pickup('asked', 'Mokolo, portail bleu'), 'askable': false};
      g.reservations.add(reservationJson(g.voyageId, state: 'confirmed'));
    });
    await bookings(tester);
    expect(find.textContaining('En attente de sa réponse'), findsOneWidget);
    seat.meeting = {...seat.meeting, 'pickup': seat.pickup('refused', null)};
    await minutes(1);
    expect(find.textContaining('Il ne peut pas passer te chercher'), findsOneWidget);
    // Nothing more to wait for: the meeting place alone may still change.
    final calm = seat.reads;
    await minutes(4);
    expect(seat.reads, lessThanOrEqualTo(calm + 1));
    seat.meeting = {...seat.meeting, 'place': 'Mvan, station Total'};
    await minutes(5);
    expect(find.text('Mvan, station Total'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('code donné trop tôt : le vrai motif, et aucun passager à bord', (tester) async {
    final gateway = await passengers(tester, (g) => g.problem = const PhotoProblem(PhotoFailure.tooEarly, 'TOO_EARLY'));
    await tester.enterText(find.widgetWithText(TextField, 'Code du passager'), '482913');
    await tester.tap(find.widgetWithText(OutlinedButton, 'Embarquer'));
    await settle(tester);
    expect(find.text('C’est trop tôt\u00a0: un passager monte au plus tôt 3 h avant l’heure prévue à son arrêt.'), findsOneWidget);
    expect(gateway.boardings, isEmpty);
  });

  testWidgets('le chauffeur refuse une prise à domicile', (tester) async {
    final gateway = await passengers(tester, (g) => g.driver = {'meetings': <Object?>[], 'pickups': [g.pickup('asked', 'Mokolo, portail bleu')]});
    expect(find.text('Mokolo, portail bleu'), findsOneWidget);
    await tester.tap(find.text('Je ne peux pas'));
    await settle(tester);
    expect(gateway.calls, ['refus']);
    expect(find.text('Mokolo, portail bleu'), findsNothing);
  });

  testWidgets('le chauffeur accepte avec une heure avant le départ, jamais après', (tester) async {
    final leaves = DateTime.now().add(const Duration(days: 1)), start = DateTime(leaves.year, leaves.month, leaves.day, 10);
    final json = voyageJson(randomLoginId());
    json['stops'] = [
      {'place': 'Yaoundé', 'plannedAt': iso(start)}, {'place': 'Edéa', 'plannedAt': iso(start.add(const Duration(hours: 3)))},
      {'place': 'Douala', 'plannedAt': iso(start.add(const Duration(hours: 4)))},
    ];
    final (login, gateway) = (await tester.runAsync(() async {
      final session = fixture.grant();
      final store = fixture.MemoryStore();
      await store.write(LoginSnapshot(randomLoginId(), session: session));
      final gateway = ArrivalFixture(session);
      gateway.driver = {'meetings': <Object?>[], 'pickups': [gateway.pickup('asked', 'Mokolo, portail bleu')]};
      final login = LoginFlow(gateway, store);
      await login.initialize();
      return (login, gateway);
    }))!;
    addTearDown(login.dispose);
    var hour = const TimeOfDay(hour: 11, minute: 0);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: DriverMeetingsCard(login: login,
        voyage: VoyageView.parse(json), pickTime: (_, _) async => hour)))));
    await settle(tester);
    await tester.tap(find.text('J’accepte'));
    await settle(tester);
    expect(gateway.calls, isEmpty);
    expect(find.textContaining('Choisis une heure à venir'), findsOneWidget);
    hour = const TimeOfDay(hour: 9, minute: 15);
    await tester.tap(find.text('J’accepte'));
    await settle(tester);
    expect(gateway.calls, ['accord:${iso(start.subtract(const Duration(minutes: 45)))}']);
    expect(find.textContaining('Tu passes chercher un passager à'), findsOneWidget);
    expect(find.text('Demande-lui son code quand il monte.'), findsOneWidget);
  });
}
