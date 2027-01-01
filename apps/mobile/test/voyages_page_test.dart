import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/driver_access_models.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/referral_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_live_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_models.dart';
import 'package:waka_mobile/features/voyages/presentation/voyages_page.dart';

import 'driver_document_test.dart' as fixture;

String iso(DateTime t) => '${t.toUtc().toIso8601String().substring(0, 19)}Z';
final departure = DateTime.utc(2026, 11, 15, 6);

Map<String, Object?> voyageJson(String id, {Map<String, int>? available, bool times = false}) => {
  'voyageId': id, 'category': 'private', 'seats': 4, 'state': 'published',
  'stops': [
    {'place': 'Yaoundé', 'plannedAt': iso(departure)},
    {'place': 'Edéa', 'plannedAt': iso(departure.add(const Duration(hours: 3)))},
    {'place': 'Douala', 'plannedAt': iso(departure.add(const Duration(hours: 4)))},
  ],
  'prices': {'0-1': 4000, '0-2': 6000, '1-2': 2000},
  'availableSeats': available ?? {'0-1': 4, '0-2': 4, '1-2': 4},
  'createdAt': iso(departure.subtract(const Duration(days: 2))), 'idempotentReplay': false, 'driverFirstName': 'Paul', 'vehicle': 'Toyota Hiace',
  // Founder, 22 December 2026: a voyage whose times the server calculated, with half an hour of stopover at Edéa.
  if (times) 'times': [
    {'arrivesAt': iso(departure), 'waitMinutes': 0},
    {'arrivesAt': iso(departure.add(const Duration(hours: 2, minutes: 30))), 'waitMinutes': 30},
    {'arrivesAt': iso(departure.add(const Duration(hours: 4))), 'waitMinutes': 0},
  ],
};

Map<String, Object?> reservationJson(String voyage, {String state = 'awaiting_payment', int? refund, int? fee}) => {
  'reservationId': randomLoginId(), 'voyageId': voyage, 'fromIndex': 0, 'toIndex': 2, 'seats': 2, 'seatPriceXaf': 6000,
  'totalXaf': 12000, 'state': state, 'holdExpiresAt': iso(departure), 'boardingAt': iso(departure),
  'refundXaf': refund, 'driverXaf': null,
  'wakaXaf': null, 'feePercent': fee,
  'boardingCode': {'awaiting_payment', 'confirmed'}.contains(state) ? '482913' : null, 'idempotentReplay': false,
};

/// Three places of Ouimoon's list.
const listedPlaces = [VoyagePlace('yde', 'Yaoundé', 'Centre'), VoyagePlace('eda', 'Edéa', 'Littoral'), VoyagePlace('dla', 'Douala', 'Littoral')];

class VoyageFixture extends fixture.Gateway implements VoyageGateway, VoyageTimesGateway, DriverAccessGateway {
  VoyageFixture(LoginSession session) : super(session, 'private', 'holder');
  /// The account's driver access; 'none' for a client who is not a driver.
  String access = 'active';
  @override
  Future<DriverAccessView> driverAccess(LoginSession s, String client) async => DriverAccessView.parse({
    'access': access, 'basis': access == 'active' ? 'paid_period' : null, 'applicationId': access == 'none' ? null : randomLoginId(),
    'category': access == 'none' ? null : 'private', 'admissionState': access == 'none' ? null : 'approved', 'reasons': <String>[],
    'documentsToRenew': <String>[], 'trial': null, 'serverTime': iso(departure), 'withdrawal': null,
  });
  final voyageId = randomLoginId();
  final reserved = <String>[];
  final published = <({DateTime departure, List<StopChoice> stops, int seats, Map<String, int> prices, int shortBreaks, int mealBreaks})>[];
  /// The road from one stop to the next, as the server calculates it.
  Duration road = const Duration(hours: 4);
  int publishAttempts = 0;
  /// The seats an examiner set for the driver's minibus (founder, 11 December 2026), or the file's.
  int voyageSeats = 4;
  /// What the server answers instead of the seats, or instead of taking the next voyage.
  PhotoProblem? seatsProblem, publishProblem;
  final reservations = <Map<String, Object?>>[];
  final boardings = <String>[];
  final absents = <String>[];
  final cancelledVoyages = <String>[];
  final incidents = <Map<String, Object?>>[];
  final sentMessages = <String>[];

  Map<String, Object?> incidentJson(String state, List<Map<String, Object?>> messages) => {
    'incidentId': '11111111-1111-4111-8111-111111111111', 'reservationId': voyageId, 'category': 'behaviour', 'state': state,
    'version': messages.length, 'viewerRole': 'client', 'createdAt': iso(departure), 'messages': messages, 'idempotentReplay': false,
  };
  Map<String, Object?> msg(String kind, String role, String? text, {String? decision}) => {
    'kind': kind, 'authorRole': role, 'decision': decision, 'reasonCode': decision == null ? null : 'SPEEDING_REPORTED',
    'text': text, 'at': iso(departure),
  };

  /// Each report as sent: reservation, category, text, reservation kind, acknowledged.
  final reports = <(String, String, String, String, bool)>[];
  /// What the server answers to the next reports instead of taking them.
  PhotoProblem? reportProblem;
  final objects = <String?>[];
  /// The server says the next reports found the person's incident already there on the trip (`existing`).
  bool reportExisting = false;

  @override
  Future<IncidentView> reportIncident(LoginSession s, String c, String key, String reservation, String category, String text,
      {String reservationKind = 'voyage', bool acknowledged = false, String? object}) async {
    objects.add(object);
    reports.add((reservation, category, text, reservationKind, acknowledged));
    if (reportProblem case final problem?) throw problem;
    // V52 (6 December 2026): one incident per trip and class, a payment dispute or any other problem. A second report of
    // the same class gets the first back, unchanged, with `existing`; the other class opens its own.
    String classOf(Object? category) => category == 'payment' ? 'payment' : 'other';
    final same = incidents.where((i) => i['reservationId'] == reservation && i['reservationKind'] == reservationKind &&
        classOf(i['category']) == classOf(category));
    if (same.isNotEmpty && !reportExisting) {
      return IncidentView.parse({...same.first, 'idempotentReplay': true, 'existing': true});
    }
    final json = {...incidentJson('open', [msg('report', 'client', text)]), 'incidentId': randomLoginId(), 'reservationId': reservation,
      'category': category, 'reservationKind': reservationKind};
    incidents.add(json);
    return IncidentView.parse({...json, if (reportExisting) 'existing': true});
  }
  @override
  Future<List<IncidentView>> myIncidents(LoginSession s, String c) async => IncidentView.parseList(incidents);
  /// What the server answers to the next replies and contests instead of taking them.
  PhotoProblem? messageProblem;

  @override
  Future<IncidentView> incidentMessage(LoginSession s, String c, String key, String incident, String kind, String text) async {
    sentMessages.add('$kind:$text');
    if (messageProblem case final problem?) throw problem;
    final json = incidentJson(kind == 'contest' ? 'contested' : 'decided', [msg('report', 'client', 'Trop vite'), msg(kind, 'client', text)]);
    incidents..clear()..add(json);
    return IncidentView.parse(json);
  }

  @override
  Future<PassengerView> markNoShow(LoginSession s, String c, String voyage, String reservation) async {
    if (absentProblem case final problem?) throw problem;
    absents.add(reservation);
    return PassengerView.parse({'reservationId': reservation, 'fromIndex': 0, 'toIndex': 2, 'seats': 2, 'state': 'no_show',
      'boardingAt': iso(departure), 'driverXaf': 1800});
  }
  bool mineHasVoyage = false;
  /// What the server answers to « Absent » instead of taking it.
  PhotoProblem? absentProblem;

  @override
  Future<List<PassengerView>> voyagePassengers(LoginSession s, String c, String voyage) async => [
    PassengerView.parse({'reservationId': randomLoginId(), 'fromIndex': 0, 'toIndex': 2, 'seats': 2,
      'state': boardings.isEmpty ? 'confirmed' : 'boarded', 'boardingAt': iso(departure),
      'driverXaf': boardings.isEmpty ? null : 10800}),
  ];
  @override
  Future<PassengerView> boardPassenger(LoginSession s, String c, String voyage, String code) async {
    if (code != '482913') throw const PhotoProblem(PhotoFailure.wrongCode);
    boardings.add(code);
    return PassengerView.parse({'reservationId': randomLoginId(), 'fromIndex': 0, 'toIndex': 2, 'seats': 2, 'state': 'boarded',
      'boardingAt': iso(departure), 'driverXaf': 10800});
  }

  @override
  Future<List<VoyageView>> upcomingVoyages(LoginSession s, String c) async => [VoyageView.parse(voyageJson(voyageId, times: withTimes))];
  bool withTimes = false;
  @override
  Future<List<VoyageView>> myVoyages(LoginSession s, String c) async =>
      mineHasVoyage ? [VoyageView.parse(voyageJson(voyageId))] : const [];
  @override
  Future<List<VoyagePlace>> voyagePlaces(LoginSession s, String c, String query) async =>
      [for (final p in listedPlaces) if (p.name.toLowerCase().startsWith(query.toLowerCase())) p];
  @override
  Future<List<PlannedStop>> voyageTimes(LoginSession s, String c, DateTime departure, List<StopChoice> stops, int shortBreaks,
      int mealBreaks) async {
    final planned = [PlannedStop(stops.first.place.name, departure, departure, 0)];
    for (final stop in stops.skip(1)) {
      final arrives = planned.last.leavesAt.add(road);
      planned.add(PlannedStop(stop.place.name, arrives, arrives.add(Duration(minutes: stop.waitMinutes)), stop.waitMinutes));
    }
    return planned;
  }
  @override
  Future<VoyageView> publishPlannedVoyage(LoginSession s, String c, String key, DateTime departure, List<StopChoice> stops, int seats,
      Map<String, int> prices, int shortBreaks, int mealBreaks) async {
    publishAttempts++;
    if (publishProblem case final problem?) throw problem;
    published.add((departure: departure, stops: stops, seats: seats, prices: prices, shortBreaks: shortBreaks, mealBreaks: mealBreaks));
    return VoyageView.parse(voyageJson(randomLoginId()));
  }
  @override
  Future<VoyageLive> voyageStopArrived(LoginSession s, String c, String voyage, int index) => throw UnimplementedError();
  @override
  Future<VoyageLive> voyageStopLeft(LoginSession s, String c, String voyage, int index) => throw UnimplementedError();
  @override
  Future<int> driverVoyageSeats(LoginSession s, String c) async {
    if (seatsProblem case final problem?) throw problem;
    return voyageSeats;
  }
  @override
  Future<VoyageView> cancelVoyage(LoginSession s, String c, String id, String reason) async {
    cancelledVoyages.add(id);
    return VoyageView.parse(voyageJson(id));
  }
  @override
  Future<ReservationView> reserveVoyage(LoginSession s, String c, String key, String voyage, int from, int to, int seats) async {
    reserved.add('$key:$from-$to:$seats');
    final json = reservationJson(voyage);
    reservations.add(json);
    return ReservationView.parse(json);
  }
  @override
  Future<List<ReservationView>> myVoyageReservations(LoginSession s, String c) async {
    bookingReads++;
    return ReservationView.parseList(reservations);
  }
  /// How many times the bookings were read.
  int bookingReads = 0;
  /// The server: the car has left this passenger's stop.
  bool carGone = false;
  @override
  Future<ReservationView> cancelVoyageReservation(LoginSession s, String c, String id) async {
    if (carGone) throw const PhotoProblem(PhotoFailure.departed);
    final cancelled = reservationJson(voyageId, state: 'cancelled_by_client', refund: 10200, fee: 15);
    reservations..clear()..add(cancelled);
    return ReservationView.parse(cancelled);
  }
}

/// K109: somebody whose first trip it is.
class _NewTraveller extends VoyageFixture implements SponsorInvitationGateway {
  _NewTraveller(super.session);
  @override
  Future<SponsorInvitation> sponsorInvitation(LoginSession s, String client) async => const SponsorInvitation(open: true, ask: true);
  @override
  Future<void> answerSponsorInvitation(LoginSession s, String client, String answer) async {}
}

Future<(LoginFlow, VoyageFixture)> show(WidgetTester tester, {PickDateTime? pick, String access = 'active', bool newTraveller = false}) async {
  tester.view.physicalSize = const Size(900, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (login, gateway) = (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = (newTraveller ? _NewTraveller(session) : VoyageFixture(session))..access = access;
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
  await tester.pumpWidget(MaterialApp(home: VoyagesPage(login: login, pickDateTime: pick ?? (_, {initial, earliest}) async => null)));
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
  return (login, gateway);
}

DateTime tomorrowAt(int hour) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day + 1, hour);
}

/// A place typed, then touched in the list.
Future<void> choosePlace(WidgetTester tester, String field, String place) async {
  await tester.enterText(find.widgetWithText(TextField, field), place.substring(0, 3));
  await tester.pump(const Duration(milliseconds: 300));
  await settle(tester);
  await tester.tap(find.widgetWithText(ListTile, place));
  await tester.pumpAndSettle();
}

/// The times are asked 400 ms after the last change.
Future<void> timesRead(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 450));
  await settle(tester);
}

/// Yaoundé – Douala and the departure, on the open form.
Future<void> writeRoad(WidgetTester tester) async {
  await choosePlace(tester, 'Lieu de départ', 'Yaoundé');
  await choosePlace(tester, 'Lieu d’arrivée', 'Douala');
  await tester.tap(find.text('Choisir – départ'));
  await tester.pumpAndSettle();
  await timesRead(tester);
}

/// Opens « Publier un voyage » and fills in Yaoundé – Douala, all but what the test sets itself.
Future<void> writeVoyage(WidgetTester tester, {String price = '6000'}) async {
  await tester.tap(find.text('Mes voyages'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Publier un voyage'));
  await settle(tester);
  await writeRoad(tester);
  await tester.enterText(find.widgetWithText(TextField, 'Yaoundé – Douala (F)'), price);
  await tester.pump();
}

Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

void main() {
  test('lecture stricte : total incohérent, règlement faux ou prix au-dessus du plafond refusés', () {
    final id = randomLoginId();
    expect(() => ReservationView.parse({...reservationJson(id), 'totalXaf': 11000}), throwsA(isA<PhotoProblem>()));
    expect(() => ReservationView.parse({...reservationJson(id, state: 'cancelled_by_client', refund: 10200, fee: 15), 'wakaXaf': 1}),
        throwsA(isA<PhotoProblem>()));
    expect(() => VoyageView.parse({...voyageJson(id), 'prices': {'0-1': 4000, '0-2': 10001, '1-2': 2000}}), throwsA(isA<PhotoProblem>()));
    expect(() => VoyageView.parse({...voyageJson(id), 'driverAccountId': 'x'}), throwsA(isA<PhotoProblem>()));
  });

  testWidgets('sans compte chauffeur actif : chercher et réserver, jamais publier', (tester) async {
    final (login, gateway) = await show(tester, access: 'none');
    expect(find.text('Trouver'), findsOneWidget);
    expect(find.text('Mes réservations'), findsOneWidget);
    expect(find.text('Mes voyages'), findsNothing);
    expect(find.text('Publier un voyage'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('réserver le trajet complet : prix du chauffeur, paiement demandé dans les 3 minutes', (tester) async {
    final (login, gateway) = await show(tester);
    expect(find.text('Yaoundé – Edéa – Douala'), findsOneWidget);
    expect(find.text('6 000\u00a0F'), findsOneWidget, reason: 'the whole trip, on the card');
    expect(find.textContaining('Paul · Toyota Hiace · 4 places'), findsOneWidget);
    await tester.tap(find.text('Yaoundé – Edéa – Douala'));
    await tester.pumpAndSettle();
    expect(find.text('Total\u00a0: 6 000\u00a0F (6 000\u00a0F la place).'), findsOneWidget);
    await tester.tap(find.text('Réserver · 6 000\u00a0F'));
    await settle(tester);
    expect(gateway.reserved.single, endsWith(':0-2:1'));
    expect(find.textContaining('Tes places sont gardées 3 minutes\u00a0: paie maintenant.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('premier voyage : le code du parrain est demandé avant la réservation', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final (login, gateway) = await show(tester, newTraveller: true);
    await tester.tap(find.text('Yaoundé – Edéa – Douala'));
    await settle(tester);
    await tester.tap(find.text('Réserver · 6 000\u00a0F'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Tu as un code de parrainage\u00a0?'), findsOneWidget);
    expect(gateway.reserved, isEmpty);
    await tester.tap(find.text('Plus tard'));
    await settle(tester);
    expect(gateway.reserved, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('premier voyage publié : le code du parrain est demandé au chauffeur avant le formulaire', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final (login, _) = await show(tester, newTraveller: true);
    await tester.tap(find.text('Mes voyages'));
    await settle(tester);
    await tester.tap(find.text('Publier un voyage'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Tu as un code de parrainage\u00a0?'), findsOneWidget);
    expect(find.byType(PublishVoyagePage), findsNothing);
    await tester.tap(find.text('Je n’ai pas de code'));
    await settle(tester);
    await tester.pumpAndSettle();
    expect(find.byType(PublishVoyagePage), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('le détail d’un voyage aux heures calculées : l’arrivée et la reprise de la route à chaque escale', (tester) async {
    expect(voyageHour(DateTime(2026, 12, 23, 9, 25)), '9 h 25');
    final (login, gateway) = await show(tester);
    await tester.tap(find.text('Yaoundé – Edéa – Douala'));
    await tester.pumpAndSettle();
    expect(find.textContaining('La voiture repart à '), findsNothing, reason: 'a voyage of before: the driver typed his times');
    await tester.pageBack();
    await tester.pumpAndSettle();
    gateway.withTimes = true;
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    await tester.tap(find.text('Yaoundé – Edéa – Douala'));
    await tester.pumpAndSettle();
    final reached = departure.add(const Duration(hours: 2, minutes: 30)), leaves = departure.add(const Duration(hours: 3));
    String clock(DateTime at) => at.toLocal().toString().substring(11, 16);
    expect(find.textContaining('${clock(reached)}  Edéa'), findsOneWidget);
    expect(find.text('La voiture repart à ${clock(leaves)}, sois là avant.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('annuler une réservation affiche le remboursement calculé par le serveur', (tester) async {
    final (login, gateway) = await show(tester);
    gateway.reservations.add(reservationJson(gateway.voyageId, state: 'confirmed'));
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    await tester.tap(find.text('Mes réservations'));
    await tester.pumpAndSettle();
    expect(find.text('12 000\u00a0F en sécurité chez Ouimoon'), findsOneWidget, reason: 'paid, before the departure');
    await tester.tap(find.widgetWithText(TextButton, 'Annuler'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Gratuit jusqu’à 12 h avant le départ'), findsOneWidget);
    await tester.tap(find.text('Annuler la réservation'));
    await settle(tester);
    expect(find.text('Réservation annulée\u00a0: 10 200\u00a0F sont revenus dans ton crédit Ouimoon (frais 15 %).'), findsOneWidget);
    expect(find.textContaining('482913'), findsNothing, reason: 'a cancelled reservation no longer shows its code');
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('embarqué dans la voiture, le QR code du passager se ferme tout seul', (tester) async {
    final (login, gateway) = await show(tester);
    final booked = reservationJson(gateway.voyageId, state: 'confirmed');
    gateway.reservations.add(booked);
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    await tester.tap(find.text('Mes réservations'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Montrer mon QR code'));
    await settle(tester);
    expect(find.text('Montre ce QR code au chauffeur'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    expect(find.text('Montre ce QR code au chauffeur'), findsOneWidget, reason: 'the driver has not read it yet');
    gateway.reservations..clear()..add({...booked, 'state': 'boarded', 'boardingCode': null});
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    expect(find.text('Montre ce QR code au chauffeur'), findsNothing);
    expect(find.byTooltip('Montrer mon QR code'), findsNothing, reason: 'the list says it too');
    expect(find.text('Mes réservations'), findsOneWidget, reason: 'only the window went');
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  // Founder, 23 December 2026: seen while filming a whole voyage, the page left open still said « confirmée » after boarding.
  testWidgets('la page restée ouverte dit toute seule que le passager est embarqué', (tester) async {
    final (login, gateway) = await show(tester);
    final booked = {...reservationJson(gateway.voyageId, state: 'confirmed'), 'boardingAt': iso(DateTime.now())};
    gateway.reservations.add(booked);
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    await tester.tap(find.text('Mes réservations'));
    await tester.pumpAndSettle();
    expect(find.textContaining(' · payée'), findsOneWidget);
    gateway.reservations..clear()..add({...booked, 'state': 'boarded', 'boardingCode': null});
    await tester.pump(const Duration(seconds: 30));
    await settle(tester);
    expect(find.textContaining(' · payée'), findsNothing);
    expect(find.textContaining(' · à bord'), findsOneWidget);
    expect(find.textContaining('Code d’embarquement'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('rien n’est demandé au serveur pour un voyage lointain, un onglet caché ou une application en arrière-plan', (tester) async {
    final (login, gateway) = await show(tester);
    Future<int> asked() async {
      final before = gateway.bookingReads;
      await tester.pump(const Duration(seconds: 61));
      await settle(tester);
      return gateway.bookingReads - before;
    }
    final booked = reservationJson(gateway.voyageId, state: 'confirmed');
    gateway.reservations.add({...booked, 'boardingAt': iso(DateTime.now().add(const Duration(hours: 5)))});
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    expect(await asked(), 0, reason: 'the trip is far');
    gateway.reservations..clear()..add({...booked, 'boardingAt': iso(DateTime.now())});
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    expect(await asked(), 2, reason: 'the trip is now');
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    expect(await asked(), 0, reason: 'nobody looks at the phone');
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await settle(tester);
    await tester.pumpWidget(MaterialApp(home: IndexedStack(index: 1, children: [VoyagesPage(login: login), const SizedBox()])));
    await settle(tester);
    expect(await asked(), 0, reason: 'another tab is shown');
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('la voiture est partie : l’annulation est refusée, avec quoi faire à la place', (tester) async {
    final (login, gateway) = await show(tester);
    gateway..carGone = true..reservations.add(reservationJson(gateway.voyageId, state: 'confirmed'));
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    await tester.tap(find.text('Mes réservations'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Annuler'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Une fois la voiture partie, tu ne peux plus annuler.'), findsOneWidget);
    await tester.tap(find.text('Annuler la réservation'));
    await settle(tester);
    expect(find.text('Le voyage a commencé\u00a0: cette réservation ne s’annule plus. En cas de problème, touche «\u00a0Signaler\u00a0».'), findsOneWidget);
    expect(find.text('Signaler'), findsOneWidget);
    expect(find.textContaining('482913'), findsWidgets, reason: 'still booked: the driver can take the code late');
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('publier : un prix par paire d’arrêts, plafonné à 10 000\u00a0F', (tester) async {
    var calls = 0;
    final (login, gateway) = await show(tester, pick: (_, {initial, earliest}) async => tomorrowAt(6 + 4 * calls++));
    await tester.tap(find.text('Mes voyages'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Publier un voyage'));
    await tester.pumpAndSettle();
    await writeRoad(tester);
    final price = find.widgetWithText(TextField, 'Yaoundé – Douala (F)');
    await tester.enterText(price, '10001');
    await tester.pump();
    expect(find.text('Chaque prix va de 1 à 10 000\u00a0F la place.'), findsOneWidget);
    await tester.enterText(price, '6000');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Publier'));
    await settle(tester);
    final sent = gateway.published.single;
    expect(sent.stops.map((s) => s.place.name), ['Yaoundé', 'Douala']);
    expect(sent.departure, tomorrowAt(6));
    expect(sent.seats, 1);
    expect(sent.prices, {'0-1': 6000});
    expect(find.text('Voyage publié.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('publier avec un minibus : les places fixées par l’examinateur (15) sont proposées', (tester) async {
    var calls = 0;
    final (login, gateway) = await show(tester, pick: (_, {initial, earliest}) async => tomorrowAt(6 + 4 * calls++));
    gateway.voyageSeats = 15;
    await tester.tap(find.text('Mes voyages'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Publier un voyage'));
    await settle(tester);
    await writeRoad(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Yaoundé – Douala (F)'), '6000');
    await tester.pump();
    expect(find.text('Temps de trajet\u00a0: 4 h'), findsOneWidget, reason: 'calculated by the server');
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    expect(find.text('16'), findsNothing, reason: 'never above the seats set');
    await tester.tap(find.text('15').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Publier'));
    await settle(tester);
    expect(gateway.published.single.seats, 15);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  // Founder, 16 December 2026: « je n'arrive pas à publier de façon effective un trajet et ça ne met même pas d'erreur ».
  testWidgets('publier : un refus du serveur se lit sur le formulaire, qui reste rempli, et le second essai passe', (tester) async {
    var calls = 0;
    final (login, gateway) = await show(tester, pick: (_, {initial, earliest}) async => tomorrowAt(6 + 4 * calls++));
    for (final (failure, words) in [
      (PhotoFailure.tooManySeats, 'Ta voiture ne peut pas proposer autant de places'),
      (PhotoFailure.invalid, 'Voyage refusé'),
      (PhotoFailure.driverNotAllowed, 'Seul un chauffeur approuvé'),
      (PhotoFailure.uncertain, 'La réponse n’est pas arrivée'),
    ]) {
      gateway.publishProblem = PhotoProblem(failure);
      if (gateway.publishAttempts == 0) await writeVoyage(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Publier'));
      await settle(tester);
      expect(find.textContaining(words).hitTestable(), findsOneWidget, reason: '$failure is told on the page he sees');
      expect(find.widgetWithText(TextField, 'Lieu de départ'), findsOneWidget, reason: 'the form stays');
      expect(find.text('6000'), findsOneWidget);
    }
    expect(gateway.publishAttempts, 4);
    gateway.publishProblem = null;
    await tester.tap(find.widgetWithText(FilledButton, 'Publier'));
    await settle(tester);
    expect(gateway.published, hasLength(1));
    expect(find.text('Voyage publié.'), findsOneWidget);
    expect(find.textContaining('La réponse n’est pas arrivée'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('publier sans le nombre de places de la voiture : il le sait à l’ouverture, rien ne part', (tester) async {
    var calls = 0;
    final (login, gateway) = await show(tester, pick: (_, {initial, earliest}) async => tomorrowAt(6 + 4 * calls++));
    gateway.seatsProblem = const PhotoProblem(PhotoFailure.driverNotAllowed);
    await writeVoyage(tester);
    expect(find.text('Il manque le nombre de places de ta voiture'), findsOneWidget);
    expect(find.text('Compléter ma voiture'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Publier'), warnIfMissed: false);
    await settle(tester);
    expect(gateway.publishAttempts, 0);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('publier : un départ trop proche, trop loin ou un trajet trop long est dit avant l’envoi', (tester) async {
    DateTime? next;
    final (login, gateway) = await show(tester, pick: (_, {initial, earliest}) async => next);
    final now = DateTime.now();
    next = now.add(const Duration(minutes: 40));
    await writeVoyage(tester);
    Future<void> leave(DateTime at) async {
      next = at;
      await tester.tap(find.text('Choisir – départ'));
      await tester.pumpAndSettle();
      await timesRead(tester);
    }
    expect(find.textContaining('au moins 1 h après maintenant'), findsOneWidget);
    await leave(now.add(const Duration(days: 61)));
    expect(find.textContaining('60 jours'), findsOneWidget);
    gateway.road = const Duration(hours: 49);
    await leave(now.add(const Duration(hours: 3)));
    expect(find.textContaining('48 h'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Publier'), warnIfMissed: false);
    await settle(tester);
    expect(gateway.publishAttempts, 0);
    gateway.road = const Duration(hours: 5);
    await leave(now.add(const Duration(hours: 3)));
    await tester.tap(find.widgetWithText(FilledButton, 'Publier'));
    await settle(tester);
    expect(gateway.published, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  // Founder, 16 December 2026: « une fois une escale mise je ne vois rien pour l'enlever ».
  testWidgets('publier : une escale ajoutée par erreur se retire et se remet, les prix déjà écrits restent', (tester) async {
    var calls = 0;
    final (login, gateway) = await show(tester, pick: (_, {initial, earliest}) async => tomorrowAt(6 + 4 * calls++));
    await writeVoyage(tester);
    expect(find.textContaining('Retirer'), findsNothing, reason: 'the departure and the arrival always stay');
    await tester.tap(find.text('Ajouter une escale'));
    await tester.pumpAndSettle();
    expect(find.text('6000'), findsOneWidget, reason: 'adding a stopover keeps the price already written');
    await choosePlace(tester, 'Escale 1', 'Edéa');
    await tester.enterText(find.widgetWithText(TextField, 'Yaoundé – Edéa (F)'), '4000');
    await tester.tap(find.text('Retirer cette escale'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Escale 1'), findsNothing);
    expect(find.widgetWithText(TextField, 'Yaoundé – Edéa (F)'), findsNothing);
    expect(find.text('6000'), findsOneWidget);
    await tester.tap(find.text('Remettre'));
    await tester.pumpAndSettle();
    expect(find.text('Edéa'), findsOneWidget);
    expect(find.text('4000'), findsOneWidget);
    await tester.tap(find.text('Retirer cette escale'));
    await tester.pumpAndSettle();
    await timesRead(tester);
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Publier'));
    await tester.tap(find.widgetWithText(FilledButton, 'Publier'));
    await settle(tester);
    expect(gateway.published.single.stops.map((s) => s.place.name), ['Yaoundé', 'Douala']);
    expect(gateway.published.single.prices, {'0-1': 6000});
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('publier : quitter un formulaire commencé demande confirmation, un formulaire vide non', (tester) async {
    var calls = 0;
    final (login, _) = await show(tester, pick: (_, {initial, earliest}) async => tomorrowAt(6 + 4 * calls++));
    await writeVoyage(tester);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.textContaining('Quitter sans publier'), findsOneWidget);
    await tester.tap(find.text('Continuer'));
    await tester.pumpAndSettle();
    expect(find.text('6000'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Quitter'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Lieu de départ'), findsNothing);
    await tester.tap(find.text('Publier un voyage'));
    await settle(tester);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.textContaining('Quitter sans publier'), findsNothing);
    expect(find.widgetWithText(TextField, 'Lieu de départ'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('le client voit son code ; le chauffeur embarque avec ce code et voit son gain', (tester) async {
    final (login, gateway) = await show(tester);
    gateway.reservations.add(reservationJson(gateway.voyageId, state: 'confirmed'));
    gateway.mineHasVoyage = true;
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    await tester.tap(find.text('Mes réservations'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Code d’embarquement\u00a0: 482913'), findsOneWidget);
    await tester.tap(find.text('Mes voyages'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Passagers'));
    await settle(tester);
    expect(find.text('Yaoundé – Douala · 2 places'), findsOneWidget);
    expect(find.text('Payé, à embarquer'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Code du passager'), '111111');
    await tester.tap(find.widgetWithText(OutlinedButton, 'Embarquer'));
    await settle(tester);
    expect(find.text('Ce code ne correspond à aucun passager de ce voyage.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Code du passager'), '482913');
    await tester.tap(find.widgetWithText(OutlinedButton, 'Embarquer'));
    await settle(tester);
    expect(find.text('Passager embarqué\u00a0: 2 places.'), findsOneWidget);
    expect(find.text('Embarqué · 10 800\u00a0F pour toi'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('le chauffeur déclare un passager payé absent : 30 % retenus', (tester) async {
    final (login, gateway) = await show(tester);
    gateway.mineHasVoyage = true;
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    await tester.tap(find.text('Mes voyages'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Passagers'));
    await settle(tester);
    // Founder, 15 December 2026: not from a car that never left, nor when the passenger reported a problem.
    // One neutral answer: a confidential report is never revealed to the driver.
    gateway.absentProblem = const PhotoProblem(PhotoFailure.notEditable, 'NOT_ON_ROAD');
    await tester.tap(find.widgetWithText(TextButton, 'Déclarer absent'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Déclarer absent'));
    await settle(tester);
    expect(find.textContaining('l’assistance Ouimoon règle cette place'), findsOneWidget);
    expect(find.textContaining('signalé'), findsNothing);
    gateway.absentProblem = null;
    // Founder, 15 December 2026: nothing leaves at the first touch, and « Retour » changes nothing.
    await tester.tap(find.widgetWithText(TextButton, 'Déclarer absent'));
    await tester.pumpAndSettle();
    expect(find.text('Déclarer ce passager absent\u00a0?'), findsOneWidget);
    expect(find.textContaining('30 % du prix sont retenus'), findsOneWidget);
    await tester.tap(find.text('Retour'));
    await settle(tester);
    expect(gateway.absents, isEmpty);
    await tester.tap(find.widgetWithText(TextButton, 'Déclarer absent'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Déclarer absent'));
    await settle(tester);
    expect(gateway.absents, hasLength(1));
    expect(find.text('Passager déclaré absent\u00a0: 30 % retenus, 1 800\u00a0F pour toi, le reste lui est remboursé.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('annuler un voyage demande confirmation : rien ne part au premier toucher', (tester) async {
    final (login, gateway) = await show(tester);
    gateway.mineHasVoyage = true;
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    await tester.tap(find.text('Mes voyages'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Annuler'));
    await tester.pumpAndSettle();
    expect(find.text('Annuler ce voyage\u00a0?'), findsOneWidget);
    expect(find.textContaining('Chaque passager pas encore monté est prévenu et remboursé en entier.'), findsOneWidget);
    await tester.tap(find.text('Garder'));
    await settle(tester);
    expect(gateway.cancelledVoyages, isEmpty);
    // A touch beside the dialog closes it without cancelling.
    await tester.tap(find.widgetWithText(TextButton, 'Annuler'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(4, 4));
    await settle(tester);
    expect(gateway.cancelledVoyages, isEmpty);
    await tester.tap(find.widgetWithText(TextButton, 'Annuler'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Annuler le voyage'));
    await settle(tester);
    expect(gateway.cancelledVoyages, [gateway.voyageId]);
    expect(find.text('Voyage annulé\u00a0: chaque passager est remboursé en entier.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('signaler un problème puis contester la décision de l’assistance', (tester) async {
    final (login, gateway) = await show(tester);
    gateway.reservations.add(reservationJson(gateway.voyageId, state: 'confirmed'));
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    await tester.tap(find.text('Mes réservations'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Signaler'));
    await tester.pumpAndSettle();
    expect(find.text('Paiement'), findsNothing, reason: 'the payment is contested from Activité only');
    await tester.tap(find.text('Comportement'));
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, 'Ce qui s’est passé'), 'Trop vite');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Envoyer'));
    await settle(tester);
    expect(find.text('Signalement envoyé à l’assistance Ouimoon.'), findsOneWidget);
    expect(gateway.reports.single.$2, 'behaviour');
    expect(gateway.reports.single.$4, 'voyage');
    expect(gateway.reports.single.$5, isFalse);
    gateway.incidents
      ..clear()
      ..add(gateway.incidentJson('decided', [gateway.msg('report', 'client', 'Trop vite'),
        gateway.msg('decision', 'assistance', 'Rappel envoyé.', decision: 'driver_warning')]));
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    await tester.tap(find.text('Mes signalements'));
    await tester.pumpAndSettle();
    expect(find.text('Assistance Ouimoon – décision\u00a0: Avertissement au chauffeur · Rappel envoyé.'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Contester'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Pas suffisant');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Envoyer'));
    await settle(tester);
    expect(gateway.sentMessages, ['contest:Pas suffisant']);
    expect(find.text('Contestation envoyée\u00a0: l’examen est rouvert.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  // Second review of 6 December 2026 (L-5): 20 messages per person and incident, then 422 MESSAGE_LIMIT_REACHED.
  testWidgets('Incidents : au-delà de 20 messages, la limite est dite en français, la réponse viendra dans le suivi', (tester) async {
    final (login, gateway) = await show(tester);
    gateway.incidents.add(gateway.incidentJson('decided', [gateway.msg('report', 'client', 'Trop vite'),
      gateway.msg('decision', 'assistance', 'Rappel envoyé.', decision: 'driver_warning')]));
    gateway.messageProblem = const PhotoProblem(PhotoFailure.invalidResponse, 'MESSAGE_LIMIT_REACHED');
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    await tester.tap(find.text('Mes signalements'));
    await tester.pumpAndSettle();
    const limit = 'Tu as atteint la limite de 20 messages pour ce signalement. L’assistance Ouimoon te répondra ici.';
    for (final (button, words) in [('Répondre', 'Le chauffeur ne m’a toujours pas rappelé.'), ('Contester', 'Le rappel ne suffit pas.')]) {
      await tester.tap(find.widgetWithText(TextButton, button));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, words);
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Envoyer'));
      await settle(tester);
      expect(find.text(limit), findsOneWidget, reason: button);
      expect(find.text('Demande refusée\u00a0: vérifie les informations saisies.'), findsNothing, reason: button);
      expect(find.text('Réponse envoyée.'), findsNothing, reason: button);
    }
    expect(gateway.sentMessages, ['reply:Le chauffeur ne m’a toujours pas rappelé.', 'contest:Le rappel ne suffit pas.']);
    expect(find.text('Assistance Ouimoon – décision\u00a0: Avertissement au chauffeur · Rappel envoyé.'), findsOneWidget,
        reason: 'the follow-up stays as it was');
    // Another refusal keeps its usual words.
    gateway.messageProblem = const PhotoProblem(PhotoFailure.unavailable);
    await tester.tap(find.widgetWithText(TextButton, 'Répondre'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Toujours rien.');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Envoyer'));
    await settle(tester);
    expect(find.text('Les voyages sont momentanément indisponibles. Réessaie plus tard.'), findsOneWidget);
    expect(find.text(limit), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  // Review 7, H1: a message over 1 000 code points or 2 000 UTF-8 bytes gets 422 TEXT_TOO_LONG.
  testWidgets('Incidents : un message trop long est dit en français, le suivi reste tel quel', (tester) async {
    final (login, gateway) = await show(tester);
    gateway.incidents.add(gateway.incidentJson('decided', [gateway.msg('report', 'client', 'Trop vite'),
      gateway.msg('decision', 'assistance', 'Rappel envoyé.', decision: 'driver_warning')]));
    gateway.messageProblem = const PhotoProblem(PhotoFailure.invalidResponse, 'TEXT_TOO_LONG');
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    await tester.tap(find.text('Mes signalements'));
    await tester.pumpAndSettle();
    const tooLong = 'Message trop long\u00a0: 1\u202f000 caractères au plus (moins avec des émojis).';
    for (final button in ['Répondre', 'Contester']) {
      await tester.tap(find.widgetWithText(TextButton, button));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'Le chauffeur roulait trop vite sur le pont du Wouri.');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Envoyer'));
      await settle(tester);
      expect(find.text(tooLong), findsOneWidget, reason: button);
      expect(find.text('Demande refusée\u00a0: vérifie les informations saisies.'), findsNothing, reason: button);
      expect(find.text('Réponse envoyée.'), findsNothing, reason: button);
    }
    expect(gateway.sentMessages, hasLength(2));
    expect(find.text('Assistance Ouimoon – décision\u00a0: Avertissement au chauffeur · Rappel envoyé.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  // Review 8, M-1 (founder, 6 December 2026): a final decision closes the follow-up; after twenty decisions, his words.
  const closedByAgent = 'Cette décision est définitive\u00a0: l’assistance a clos ce signalement. Tu peux écrire à l’assistance Ouimoon par e-mail.';
  const closedAfter20 = 'Cette décision est définitive\u00a0: l’assistance a déjà répondu 20 fois. Tu peux écrire à l’assistance Ouimoon par e-mail.';

  testWidgets('Incidents : une décision définitive ferme le suivi, sans « Répondre » ni « Contester »', (tester) async {
    final (login, gateway) = await show(tester);
    gateway.incidents.add({...gateway.incidentJson('decided', [gateway.msg('report', 'client', 'Trop vite'),
      gateway.msg('decision', 'assistance', 'Rappel envoyé.', decision: 'driver_warning')]), 'decisionFinal': true});
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    await tester.tap(find.text('Mes signalements'));
    await tester.pumpAndSettle();
    expect(find.text(closedByAgent), findsOneWidget, reason: 'closed by the agent at the first decision');
    expect(find.textContaining('· décision définitive'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Répondre'), findsNothing);
    expect(find.widgetWithText(TextButton, 'Contester'), findsNothing);
    // Closed by the twentieth decision: the founder's own words.
    gateway.incidents..clear()..add({...gateway.incidentJson('decided', [gateway.msg('report', 'client', 'Trop vite'),
      for (var n = 0; n < 20; n++) gateway.msg('decision', 'assistance', null, decision: 'no_action')]), 'decisionFinal': true});
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    await tester.tap(find.text('Mes signalements'));
    await tester.pumpAndSettle();
    expect(find.text(closedAfter20), findsOneWidget);
    expect(find.text(closedByAgent), findsNothing);
    expect(find.widgetWithText(TextButton, 'Contester'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('Incidents : clos entre-temps, la contestation refusée relit le suivi et dit pourquoi', (tester) async {
    final (login, gateway) = await show(tester);
    gateway.incidents.add(gateway.incidentJson('decided', [gateway.msg('report', 'client', 'Trop vite'),
      gateway.msg('decision', 'assistance', 'Rappel envoyé.', decision: 'driver_warning')]));
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    await tester.tap(find.text('Mes signalements'));
    await tester.pumpAndSettle();
    // Meanwhile the assistance answered for the twentieth time: the server refuses the contest (409 DECISION_FINAL).
    gateway.messageProblem = const PhotoProblem(PhotoFailure.invalidResponse, 'DECISION_FINAL');
    gateway.incidents..clear()..add({...gateway.incidentJson('decided', [gateway.msg('report', 'client', 'Trop vite'),
      for (var n = 0; n < 20; n++) gateway.msg('decision', 'assistance', null, decision: 'no_action')]), 'decisionFinal': true});
    await tester.tap(find.widgetWithText(TextButton, 'Contester'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Le rappel ne suffit pas.');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Envoyer'));
    await settle(tester);
    expect(gateway.sentMessages, ['contest:Le rappel ne suffit pas.']);
    expect(find.text(closedAfter20), findsNWidgets(2), reason: 'the answer, and the card read again');
    expect(find.text('Contestation envoyée\u00a0: l’examen est rouvert.'), findsNothing);
    expect(find.widgetWithText(TextButton, 'Contester'), findsNothing);
    expect(find.widgetWithText(TextButton, 'Répondre'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  test('temps de trajet : minutes, heures, heures et minutes', () {
    final start = DateTime.utc(2026, 12, 12, 6);
    expect(tripTime(start, start.add(const Duration(minutes: 45))), '45 min');
    expect(tripTime(start, start.add(const Duration(hours: 4))), '4 h');
    expect(tripTime(start, start.add(const Duration(hours: 4, minutes: 5))), '4 h 05');
    expect(tripTime(start, start.add(const Duration(hours: 26, minutes: 30))), '26 h 30');
  });
}
