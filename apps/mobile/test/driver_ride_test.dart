import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/referral_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/rides/application/maps_setting.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart' show RidePath;
import 'package:waka_mobile/features/rides/presentation/driver_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/road_reports.dart';

import 'city_ride_test.dart' show RideFixture;
import 'driver_document_test.dart' as fixture;
import 'voyages_page_test.dart' show iso, departure, settle;
import 'package:waka_mobile/core/platform/stay_online.dart';

const _rideIds = ['11111111-2222-4333-8444-555555555555', '61111111-2222-4333-8444-555555555555'];
const _proposalIds = ['41111111-2222-4333-8444-555555555555', '71111111-2222-4333-8444-555555555555'];

/// The six digits on the driver's own big keys.
Future<void> typeBoardingCode(WidgetTester tester, String digits) async {
  for (final digit in digits.split('')) {
    await tester.tap(find.byKey(Key('chiffre-$digit')));
    await tester.pump();
  }
  await settle(tester);
}

/// A stand-in server for the driver side of K31 and R15: rides follow [rideState] until an action changes them.
class DriverFixture extends RideFixture implements DriverRideGateway {
  DriverFixture(super.session);
  final driverCalls = <String>[];
  bool allowed = true;
  /// Proposals still to offer, in order; each acceptance creates the next ride.
  int offers = 1;
  /// What the next proposal pays him.
  int gain = 333;
  /// His share of the rides he drives.
  int share = 333;
  /// The team accepted the client's identity video (K84): only the list of his rides says it.
  bool clientVerified = false;
  final accepted = <String>[];
  final states = <String, String>{};
  /// The server drew no road for his tour (not yet, or it cannot).
  bool planless = false;
  int pickupSeconds = 240;
  /// The road his client's price was counted on.
  String? rideRoute;

  Map<String, Object?> driverRide(String id) => {...rideJson(), 'reservationId': id, 'state': states[id] ?? rideState,
    'priceXaf': 0, 'driverXaf': share, 'route': rideRoute,
    'viewerRole': 'driver', 'boardingCode': null, 'refundXaf': null, 'driverPosition': null, 'driverPositionAt': null,
    'driver': null, 'clientFirstName': {'confirmed', 'driver_arrived', 'boarded'}.contains(states[id] ?? rideState) ? 'Awa' : null, 'discountXaf': 0,
    'etaSeconds': null};

  @override
  Future<CityRideView?> activeRide(LoginSession s, String c) async => null;

  @override
  Future<List<CityRideView>> driverRides(LoginSession s, String c) async => [
    for (final id in accepted)
      if (activeRideStates.contains(states[id] ?? rideState))
        CityRideView.parse({...driverRide(id), if (clientVerified && (states[id] ?? rideState) != 'awaiting_payment') 'clientIdentityVerified': true}),
  ];

  @override
  Future<DriverPresenceView> setPresence(LoginSession s, String c, bool online, RidePoint? at, {RidePoint? destination}) async {
    if (online && slow != null) await slow!.future;
    if (!online && offlineFails) throw const PhotoProblem(PhotoFailure.unavailable);
    driverCalls.add('presence:$online:${at?.toJson()}${destination == null ? '' : ':vers:${destination.toJson()}'}');
    if (!allowed) throw const PhotoProblem(PhotoFailure.driverNotAllowed);
    // The tour: each accepted ride still going, pickup (unless on board) then drop-off.
    final stops = [
      for (final id in accepted)
        if (activeRideStates.contains(states[id] ?? rideState)) ...[
          if ((states[id] ?? rideState) != 'boarded')
            {'kind': 'pickup', 'reservationId': id, 'point': {'latitude': 3.8667, 'longitude': 11.5167}},
          {'kind': 'dropoff', 'reservationId': id, 'point': {'latitude': 3.8935, 'longitude': 11.509}},
        ],
    ];
    return DriverPresenceView.parse({'online': online, 'positionAt': online ? iso(departure) : null,
      'destination': destination?.toJson(), 'route': destination == null ? null : '_p~iF~ps|U_ulLnnqC',
      'plan': online && stops.isNotEmpty && !planless ? _tour : null, 'stops': online ? stops : []});
  }

  /// A slow network: the position waits for this before it reaches the server; « hors ligne » may also not get through.
  Completer<void>? slow;
  bool offlineFails = false;

  /// A server restarting: the next proposal reads fail as unavailable.
  bool down = false;
  @override
  Future<List<DriverProposalView>> driverProposals(LoginSession s, String c) async {
    if (down) throw const PhotoProblem(PhotoFailure.unavailable);
    return _proposals();
  }
  List<DriverProposalView> _proposals() => DriverProposalView.parseList([
    if (offers > 0) {'proposalId': _proposalIds[accepted.length], 'mode': 'shared', 'seats': 1, 'driverXaf': gain,
      'pickupSeconds': pickupSeconds, 'expiresAt': iso(departure), 'pickup': {'latitude': 3.8667, 'longitude': 11.5167},
      'dropoff': {'latitude': 3.8935, 'longitude': 11.509}, 'detourSeconds': 120, 'route': '_p~iF~ps|U_ulLnnqC'},
  ]);

  /// R15: clients near him off his way, approximate; taking one makes a ride like an accepted proposal.
  final nearby = <Map<String, Object?>>[];
  @override
  Future<List<NearbyClientView>> nearbyClients(LoginSession s, String c) async {
    driverCalls.add('nearby');
    return NearbyClientView.parseList(nearby);
  }
  @override
  Future<CityRideView> takeNearby(LoginSession s, String c, String searchId) async {
    driverCalls.add('take:$searchId');
    nearby.removeWhere((n) => n['searchId'] == searchId);
    final ride = _rideIds[accepted.length];
    accepted.add(ride);
    return CityRideView.parse(driverRide(ride));
  }

  /// Ten wrong codes: the server takes no code any more.
  bool locked = false;

  /// Audit of 21 December 2026 (F3): the server takes the answer, the reply is lost on the way back.
  bool loseAnswer = false;

  @override
  Future<CityRideView?> answerProposal(LoginSession s, String c, String id, bool accept) async {
    driverCalls.add('answer:$accept');
    offers--;
    if (!accept) return null;
    final ride = _rideIds[accepted.length];
    accepted.add(ride);
    if (loseAnswer) throw const PhotoProblem(PhotoFailure.unavailable);
    return CityRideView.parse(driverRide(ride));
  }

  @override
  Future<CityRideView> driverRideAction(LoginSession s, String c, String id, String action, String? code) async {
    driverCalls.add('action:$action:${code ?? '-'}');
    if (action == 'board' && locked) throw const PhotoProblem(PhotoFailure.boardingLocked);
    if (action == 'board' && code != '048213') throw const PhotoProblem(PhotoFailure.wrongCode);
    states[id] = switch (action) { 'arrive' => 'driver_arrived', 'board' => 'boarded', 'finish' => 'finished', _ => 'cancelled_by_driver' };
    return CityRideView.parse(driverRide(id));
  }

  @override
  Future<CityRideView> cityRide(LoginSession s, String c, String id) async => CityRideView.parse(driverRide(id));

}

/// The road of his tour, from where he is to the arrival of his client.
const _tour = r's|pVg`ieAgh@zTcrAj\ksAvQ';

const _reportIds = ['81111111-2222-4333-8444-555555555555', '91111111-2222-4333-8444-555555555555'];

/// The driver side with road reports (founder, 10 December 2026): a stand-in for the server's rules (two drivers confirm).
class RoadFixture extends DriverFixture implements RoadReportGateway {
  RoadFixture(super.session);
  final roadCalls = <String>[];
  final roadsKept = <String, Map<String, Object?>>{};
  /// The server refuses: the driver is offline or more than a kilometre from the place.
  bool farFromPlace = false;
  bool reportingDown = false;

  Map<String, Object?> report(String id, String kind, RidePoint p, int confirmations, bool mine) => {'reportId': id, 'kind': kind,
    'latitude': p.latitude, 'longitude': p.longitude, 'confirmed': confirmations >= 2, 'confirmations': confirmations,
    'expiresAt': '2026-12-10T12:00:00Z', 'mine': mine};

  @override
  Future<List<RoadReportView>> roadReports(LoginSession s, String c, RidePoint near) async {
    roadCalls.add('list');
    return [for (final r in roadsKept.values) RoadReportView.parse(r)];
  }

  @override
  Future<RoadReportView> reportRoad(LoginSession s, String c, String kind, RidePoint where) async {
    roadCalls.add('report:$kind:${where.latitude},${where.longitude}');
    if (farFromPlace) throw const PhotoProblem(PhotoFailure.tooFarFromReport);
    if (reportingDown) throw const PhotoProblem(PhotoFailure.unavailable);
    final same = roadsKept.values.where((r) => r['kind'] == kind).firstOrNull;
    final next = same == null ? report(_reportIds[roadsKept.length], kind, where, 1, true)
        : report(same['reportId'] as String, kind, RidePoint(same['latitude'] as double, same['longitude'] as double),
            (same['confirmations'] as int) + 1, true);
    roadsKept[next['reportId'] as String] = next;
    return RoadReportView.parse(next);
  }

  @override
  Future<void> roadReportGone(LoginSession s, String c, String reportId) async {
    roadCalls.add('gone:$reportId');
    roadsKept.remove(reportId);
  }
}

/// The administration's choice, changed during a test (founder, 20 December 2026: « Bouton dans l'admin »).
class _Maps implements MapsGateway {
  _Maps(this.choice);
  MapChoice choice;
  @override
  Future<({MapChoice passengers, MapChoice drivers})> maps() async => (passengers: choice, drivers: choice);
}

class _NothingKept extends KeptMapChoice {
  @override
  Future<MapChoice?> read() async => null;
  @override
  Future<void> write(MapChoice choice) async {}
}

/// Google's map until [switchTo] is called; the global setting is given back after the test.
Future<void> Function(WidgetTester) _googleThen(MapChoice next) {
  final before = mapsSetting;
  addTearDown(() => mapsSetting = before);
  final maps = _Maps(MapChoice.google);
  mapsSetting = MapsSetting(maps, kept: _NothingKept());
  return (tester) async {
    maps.choice = next;
    await tester.runAsync(() => mapsSetting.refresh(force: true));
    await tester.pump();
  };
}

Widget _fakeMap(BuildContext context, RidePoint? a, RidePoint? b, void Function(RidePoint) onTap,
        {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow = false, double? heading,
        String? carColour, List<RidePoint>? prospects, void Function(RidePoint)? onCentre}) =>
    Stack(children: [
  Positioned.fill(child: GestureDetector(
  key: const Key('carte'), onTap: () => onTap(const RidePoint(3.87, 11.51)),
  child: ColoredBox(color: Colors.green, child: Text('tracés ${(paths ?? const []).map((p) => p.name).join('+')}'
      '${(clients ?? const []).isEmpty ? '' : ' clients:${clients!.length}'}'
      '${(prospects ?? const []).isEmpty ? '' : ' possibles:${prospects!.length}'}${follow ? ' suivi' : ''}')))),
  // The road reports the real map draws as red or orange points (read below RoadMarks, as the real map does).
  Positioned(left: 0, top: 300, child: Builder(builder: (context) {
    final road = RoadMarks.maybeOf(context);
    return Column(children: [
      for (final r in road?.reports ?? const <RoadReportView>[])
        TextButton(onPressed: () => road!.onTap(r), child: Text('point ${r.confirmed ? 'rouge' : 'orange'} ${r.kind}')),
    ]);
  })),
]);

final opened = <Uri>[];
/// Each sound-and-vibration a new ride asked of the phone (founder, 15 December 2026).
var alertsPlayed = 0;
/// What the phone said aloud (founder, 15 December 2026: « Son puis voix »).
final spoken = <String>[];
/// What was asked of the phone to stay reachable when locked (founder, 15 December 2026).
final stayed = <String>[];

/// How often the browser was asked for the notifications that ring for a ride (founder, 15 December 2026).
var alertsAsked = 0;

class _FakeStay implements StayOnline {
  const _FakeStay({this.reachableHidden = true});
  @override
  final bool reachableHidden;
  @override
  Future<void> start() async => stayed.add('start');
  @override
  Future<void> stop() async => stayed.add('stop');
  @override
  void newRide(String title, String text, Duration left, {bool call = false}) => stayed.add('$title · $text');
  @override
  void rideGone() => stayed.add('gone');
  @override
  void callGone() {}
}

/// The tabs under the page, as in the app.
const _tabsHeight = 76.0;

/// K109: the sponsor's code is asked for, as for somebody whose first ride it is.
mixin _SponsorAsked implements SponsorInvitationGateway {
  final sponsorAnswers = <String>[];
  @override
  Future<SponsorInvitation> sponsorInvitation(LoginSession s, String client) async => const SponsorInvitation(open: true, ask: true);
  @override
  Future<void> answerSponsorInvitation(LoginSession s, String client, String answer) async => sponsorAnswers.add(answer);
}

class _NewDriver extends DriverFixture with _SponsorAsked {
  _NewDriver(super.session);
}

Future<DriverFixture> _open(WidgetTester tester, {RidePoint? gps = const RidePoint(3.8601, 11.5202),
    void Function(DriverFixture)? before, Duration? pollEvery, bool roads = false, Future<RidePoint?> Function()? readPosition, bool tabs = false,
    StayOnline stay = const _FakeStay(), DateTime Function()? now, WakaThemeChoice theme = WakaThemeChoice.dark,
    bool newDriver = false}) async {
  opened.clear();
  alertsPlayed = 0;
  alertsAsked = 0;
  spoken.clear();
  stayed.clear();
  tester.view.physicalSize = const Size(900, 2600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (login, gateway) = (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = roads ? RoadFixture(session) : newDriver ? _NewDriver(session) : DriverFixture(session);
    before?.call(gateway);
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
  final page = DriverRidePage(login: login, mapBuilder: _fakeMap, readPosition: readPosition ?? () async => gps,
      openLink: (link) async { opened.add(link); return true; },
      newRideAlert: () { alertsPlayed++; return true; },
      voice: (sentence) { spoken.add(sentence); return true; },
      stay: stay, now: now ?? DateTime.now,
      rideAlerts: (_) async { alertsAsked++; return true; },
      pollEvery: pollEvery, presenceEvery: null);
  await tester.pumpWidget(MaterialApp(theme: tabs ? buildWakaTheme(theme) : null, home: tabs
      ? Scaffold(body: page, bottomNavigationBar: const SizedBox(height: _tabsHeight)) : page));
  await settle(tester);
  return gateway;
}

/// While he follows the road the panel is put away under a low bar (driving_view_test.dart): one touch opens it.
Future<void> openDrivingPanel(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Ouvrir le panneau de conduite'));
  await settle(tester);
}

void main() {
  test('lecture stricte : le chauffeur ne reçoit jamais le prix du client, le client jamais la part du chauffeur', () {
    expect(() => DriverProposalView.parseList([{'proposalId': _proposalIds.first, 'mode': 'shared', 'seats': 1, 'priceXaf': 370,
      'driverXaf': 333, 'pickupSeconds': 60, 'expiresAt': '2026-10-30T10:00:00Z', 'pickup': {'latitude': 3.8, 'longitude': 11.5},
      'dropoff': {'latitude': 3.9, 'longitude': 11.5}, 'detourSeconds': 0, 'route': null}]), throwsA(isA<PhotoProblem>()));
    expect(DriverProposalView.parseList([{'proposalId': _proposalIds.first, 'mode': 'shared', 'seats': 1,
      'driverXaf': 333, 'pickupSeconds': 600, 'expiresAt': '2026-10-30T10:00:00Z', 'pickup': {'latitude': 3.8, 'longitude': 11.5},
      'dropoff': {'latitude': 3.9, 'longitude': 11.5}, 'detourSeconds': 1500, 'route': null}]).single.detourSeconds, 1500,
        reason: 'revised R15: a long detour is shown, no longer refused');
    Map<String, Object?> offered(int pickup) => {'proposalId': _proposalIds.first, 'mode': 'shared', 'seats': 1,
      'driverXaf': 333, 'pickupSeconds': pickup, 'expiresAt': '2026-10-30T10:00:00Z', 'pickup': {'latitude': 50.63, 'longitude': 3.06},
      'dropoff': {'latitude': 50.69, 'longitude': 3.17}, 'detourSeconds': 0, 'route': null};
    expect(DriverProposalView.parseList([offered(678)]).single.pickupSeconds, 678,
        reason: 'Lille, 19 December: a driver 11 min away by Mapbox times must see the ride');
    expect(DriverProposalView.parseList([offered(750)]).single.pickupSeconds, 750, reason: 'MAX_PICKUP_SECONDS_MAPBOX');
    expect(DriverProposalView.parseList([offered(1800)]).single.pickupSeconds, 1800, reason: 'the base allows up to 1 800 s (V90)');
    expect(() => DriverProposalView.parseList([offered(1801)]), throwsA(isA<PhotoProblem>()));
    Map<String, Object?> seen(String role, int price, int share) => {'reservationId': _rideIds.first, 'mode': 'shared', 'seats': 1,
      'priceXaf': price, 'driverXaf': share, 'state': 'confirmed', 'holdExpiresAt': null, 'arrivedAt': null, 'viewerRole': role,
      'boardingCode': null, 'refundXaf': null, 'pickup': {'latitude': 3.8, 'longitude': 11.5}, 'dropoff': {'latitude': 3.9, 'longitude': 11.5},
      'driverPosition': null, 'driverPositionAt': null, 'route': null, 'driver': null, 'clientFirstName': null, 'discountXaf': 0, 'etaSeconds': null};
    expect(CityRideView.parse(seen('driver', 0, 333)).driverXaf, 333);
    expect(CityRideView.parse(seen('client', 370, 0)).priceXaf, 370);
    expect(() => CityRideView.parse(seen('driver', 370, 333)), throwsA(isA<PhotoProblem>()), reason: 'no client price for the driver');
    expect(() => CityRideView.parse(seen('client', 370, 333)), throwsA(isA<PhotoProblem>()), reason: 'no driver share for the client');
    expect(() => CityRideView.parse({'reservationId': _rideIds.first, 'mode': 'shared', 'seats': 1, 'priceXaf': 0, 'driverXaf': 333,
      'state': 'confirmed', 'holdExpiresAt': null, 'arrivedAt': null, 'viewerRole': 'driver', 'boardingCode': '123456',
      'refundXaf': null, 'pickup': {'latitude': 3.8, 'longitude': 11.5}, 'dropoff': {'latitude': 3.9, 'longitude': 11.5},
      'driverPosition': null, 'driverPositionAt': null, 'route': null, 'driver': null, 'clientFirstName': null, 'discountXaf': 0, 'etaSeconds': null}),
        throwsA(isA<PhotoProblem>()), reason: 'a driver never receives the client code');
  });

  // Functional audit of 21 December 2026 (F3): the ride existed, the client paid, and the driver's screen never found it.
  testWidgets('acceptation dont la réponse se perd : « Actualiser » retrouve la course, comme une acceptation', (tester) async {
    final server = await _open(tester);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.text('Tu gagnes\n333\u00a0F'), findsOneWidget);
    server.loseAnswer = true;
    await tester.tap(find.text('Accepter'));
    await settle(tester);
    expect(server.accepted, hasLength(1), reason: 'the server took it');
    expect(find.textContaining('Attends que ton client ait payé'), findsNothing, reason: 'the reply never came');
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.textContaining('Attends que ton client ait payé'), findsOneWidget, reason: 'found again, in navigation');
    expect(find.text('Tu gagnes\n333\u00a0F'), findsNothing, reason: 'the proposal is gone');
    expect(server.driverCalls.where((c) => c == 'answer:true'), hasLength(1), reason: 'never accepted twice');
  });

  testWidgets('en ligne avec le GPS, accepter, arriver, faire monter avec le bon code, terminer', (tester) async {
    final server = await _open(tester);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    expect(server.driverCalls.first, 'presence:true:{latitude: 3.8601, longitude: 11.5202}');
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.text('Client à 4 min de route'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('secondes pour répondre')), findsOneWidget, reason: 'the 30-second countdown');
    expect(find.text('Tu gagnes\n333\u00a0F'), findsOneWidget);
    expect(find.textContaining('370'), findsNothing, reason: 'the client price never shows on the driver side');
    await tester.tap(find.text('Accepter'));
    await settle(tester);
    expect(find.textContaining('Attends que ton client ait payé'), findsOneWidget, reason: 'said on the low bar of navigation');
    await openDrivingPanel(tester);
    expect(find.textContaining('Course acceptée\u00a0: le client a 3 minutes pour payer.'), findsOneWidget);
    expect(find.text('Je suis arrivé au départ'), findsNothing, reason: 'not before payment');

    server.rideState = 'confirmed';
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    await tester.tap(find.text('Je suis arrivé au départ'));
    await settle(tester);
    await tester.tap(find.text('Écrire le code du client'));
    await settle(tester);
    await typeBoardingCode(tester, '111111');
    expect(find.textContaining('Ce code ne correspond pas').hitTestable(), findsOneWidget);
    await typeBoardingCode(tester, '048213');
    await tester.tap(find.text('Terminer la course'));
    await settle(tester);
    expect(find.textContaining('Course terminée\u00a0: ta part est dans tes gains.'), findsOneWidget);
    expect(server.driverCalls, containsAllInOrder(['answer:true', 'action:arrive:-', 'action:board:111111', 'action:board:048213',
      'action:finish:-']));
  });

  // Founder, 22 December 2026 (« fais en sorte que tout marche »): after ten wrong codes nobody can unlock the ride, so the
  // driver is not sent to the assistance: he reads the true way out and has its button under his thumb.
  testWidgets('dix codes faux : le vrai texte et « Annuler la course », dans la fenêtre puis sur la course', (tester) async {
    final server = await _open(tester, before: (s) { s.offers = 0; s.accepted.add(_rideIds.first); s.rideState = 'driver_arrived'; });
    await openDrivingPanel(tester);
    await tester.tap(find.text('Écrire le code du client'));
    await settle(tester);
    server.locked = true;
    await typeBoardingCode(tester, '111111');
    final truth = find.textContaining('Annule-la\u00a0: le client est remboursé en entier');
    expect(truth.hitTestable(), findsWidgets);
    expect(find.textContaining('Contacte l’assistance'), findsNothing);
    expect(find.byKey(const Key('chiffre-1')), findsNothing, reason: 'no code is taken any more');
    await tester.tap(find.byKey(const Key('annuler-course-bloquee')));
    await tester.pumpAndSettle();
    expect(find.text('Annuler cette course\u00a0?'), findsOneWidget, reason: 'never at the first touch');
    await tester.tap(find.text('Garder'));
    await settle(tester);
    expect(server.driverCalls.where((c) => c == 'action:cancel:-'), isEmpty);

    expect(truth, findsWidgets, reason: 'the ride still says it once the window is closed');
    expect(find.text('Écrire le code du client'), findsNothing);
    final cancel = find.widgetWithText(FilledButton, 'Annuler la course').first;
    await tester.ensureVisible(cancel);
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Annuler la course')));
    await settle(tester);
    expect(server.driverCalls, contains('action:cancel:-'));
  });

  // Founder, 22 December 2026 (K84): the client's identity video serves a purpose, and nobody is shown as « not verified ».
  testWidgets('« Identité vérifiée » à côté du prénom, une fois la course payée, et jamais le contraire', (tester) async {
    final server = await _open(tester, before: (s) { s.offers = 0; s.accepted.add(_rideIds.first); s.rideState = 'awaiting_payment'; s.clientVerified = true; });
    await openDrivingPanel(tester);
    expect(find.text('Identité vérifiée'), findsNothing, reason: 'not paid yet: nothing about the client');
    server.rideState = 'confirmed';
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.text('Aller chercher Awa'), findsWidgets);
    expect(find.text('Identité vérifiée'), findsOneWidget);
    await tester.tap(find.text('Je suis arrivé au départ'));
    await settle(tester);
    expect(find.text('Identité vérifiée'), findsOneWidget, reason: 'the answer to his own touch does not repeat it');
  });

  testWidgets('client sans vidéo acceptée : rien n’est dit', (tester) async {
    await _open(tester, before: (s) { s.offers = 0; s.accepted.add(_rideIds.first); s.rideState = 'confirmed'; });
    await openDrivingPanel(tester);
    expect(find.text('Aller chercher Awa'), findsWidgets);
    expect(find.textContaining(RegExp('vérifiée', caseSensitive: false)), findsNothing);
  });

  test('identité vérifiée : pour le chauffeur seulement, et seulement « oui »', () {
    Map<String, Object?> seen(String role, Object? verified) => {'reservationId': _rideIds.first, 'mode': 'shared', 'seats': 1,
      'priceXaf': role == 'client' ? 370 : 0, 'driverXaf': role == 'client' ? 0 : 333, 'state': 'confirmed', 'holdExpiresAt': null, 'arrivedAt': null,
      'viewerRole': role, 'boardingCode': null, 'refundXaf': null, 'pickup': {'latitude': 3.8, 'longitude': 11.5}, 'dropoff': {'latitude': 3.9, 'longitude': 11.5},
      'driverPosition': null, 'driverPositionAt': null, 'route': null, 'driver': null, 'clientFirstName': null, 'discountXaf': 0,
      'clientIdentityVerified': verified};
    expect(CityRideView.parse(seen('driver', true)).clientVerified, isTrue);
    for (final (role, verified) in const [('client', true), ('driver', false), ('driver', null), ('driver', 'true')]) {
      expect(() => CityRideView.parse(seen(role, verified)), throwsA(isA<PhotoProblem>()), reason: '$role $verified');
    }
  });

  // Founder, 15 December 2026 (« Oui, ajoute »): both end the ride for good, so never at the first touch.
  for (final (state, button, title, text, keep, act, action) in const [
    ('confirmed', 'Annuler cette course (client remboursé)', 'Annuler cette course\u00a0?', 'S’il a déjà payé, il est remboursé en entier.',
        'Garder', 'Annuler la course', 'action:cancel:-'),
    ('driver_arrived', 'Client absent (après 5 min)', 'Déclarer ce client absent\u00a0?', 'Il est prévenu et remboursé en entier.',
        'Retour', 'Déclarer absent', 'action:client_absent:-'),
  ]) {
    testWidgets('« $button » demande confirmation : rien ne part au premier toucher', (tester) async {
      final server = await _open(tester, before: (s) {
        s.accepted.add(_rideIds.first);
        s.rideState = state;
        s.offers = 0;
      });
      await openDrivingPanel(tester);
      Iterable<String> sent() => server.driverCalls.where((c) => c.startsWith('action:'));
      Future<void> ask() async {
        await tester.tap(find.widgetWithText(TextButton, button));
        await tester.pumpAndSettle();
      }

      await ask();
      expect(find.text(title), findsOneWidget);
      expect(find.textContaining(text), findsOneWidget);
      expect(find.textContaining('Awa · 1 place'), findsOneWidget, reason: 'which client, when he carries several');
      await tester.tap(find.text(keep));
      await settle(tester);
      expect(sent(), isEmpty);
      // A touch beside the dialog closes it without doing anything.
      await ask();
      await tester.tapAt(const Offset(4, 4));
      await settle(tester);
      expect(find.text(title), findsNothing);
      expect(sent(), isEmpty);
      await ask();
      await tester.tap(find.widgetWithText(FilledButton, act));
      await settle(tester);
      expect(sent(), [action]);
    });
  }

  testWidgets('le client annule pendant que la question est ouverte : rien n’est envoyé', (tester) async {
    final server = await _open(tester, pollEvery: const Duration(seconds: 4), before: (s) {
      s.accepted.add(_rideIds.first);
      s.rideState = 'confirmed';
      s.offers = 0;
    });
    await tester.tap(find.byTooltip('Ouvrir le panneau de conduite'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.widgetWithText(TextButton, 'Annuler cette course (client remboursé)'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Annuler cette course\u00a0?'), findsOneWidget);
    server.states[_rideIds.first] = 'cancelled_by_client';
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.widgetWithText(FilledButton, 'Annuler la course'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 100));
    expect(server.driverCalls.where((c) => c.startsWith('action:')), isEmpty);
    expect(find.textContaining('Le client a annulé la course.'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  // Founder, 15 December 2026 (« Oui, corrige »): the card kept « tu gagnes 333 F » on a ride that pays him nothing.
  testWidgets('une course terminée sans paiement ne promet aucun gain ; une course finie garde le sien', (tester) async {
    final server = await _open(tester, before: (s) {
      s.accepted.add(_rideIds.first);
      s.rideState = 'confirmed';
      s.offers = 0;
    });
    await openDrivingPanel(tester);
    expect(find.text('333\u00a0F en attente de versement'), findsOneWidget, reason: 'a paid ride still going');
    expect(find.text('1 place · versés dès que ton client confirme l’arrivée.'), findsOneWidget);
    for (final (state, earned) in const [('cancelled_by_client', false), ('cancelled_by_driver', false), ('client_absent', false),
        ('expired', false), ('finished', true)]) {
      server.states[_rideIds.first] = 'confirmed';
      await tester.tap(find.byTooltip('Actualiser'));
      await settle(tester);
      if (find.byTooltip('Ouvrir le panneau de conduite').evaluate().isNotEmpty) await openDrivingPanel(tester);
      server.states[_rideIds.first] = state;
      await tester.tap(find.byTooltip('Actualiser'));
      await settle(tester);
      expect(find.text('1 place · aucun gain'), earned ? findsNothing : findsOneWidget, reason: state);
      expect(find.textContaining('333'), earned ? findsOneWidget : findsNothing, reason: state);
    }
  });

  testWidgets('signalements de route : un bouton, point orange puis rouge confirmé par un 2e chauffeur, « Plus là »', (tester) async {
    final server = await _open(tester, roads: true) as RoadFixture;
    expect(find.bySemanticsLabel('Signaler sur la route'), findsNothing, reason: 'only once online');
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    await tester.tap(find.bySemanticsLabel('Signaler sur la route'));
    await settle(tester);
    expect(find.text('Contrôle routier'), findsOneWidget, reason: 'police or gendarmerie, said neutrally');
    expect(find.text('Radar'), findsOneWidget);
    await tester.tap(find.text('Accident'));
    await settle(tester);
    expect(server.roadCalls, ['report:accident:3.8601,11.5202'], reason: 'one touch, from where the car is');
    expect(find.text('Accident signalé. Merci\u00a0!'), findsOneWidget);
    expect(find.text('point orange accident'), findsOneWidget, reason: 'one driver: orange, attention');

    // Another driver reports it too: the server confirms it.
    server.roadsKept[_reportIds.first] = server.report(_reportIds.first, 'accident', const RidePoint(3.8601, 11.5202), 2, true);
    await tester.tap(find.text('point orange accident'));
    await settle(tester);
    expect(find.text('Toujours là'), findsNothing, reason: 'he already reported it');
    await tester.tap(find.text('Plus là'));
    await settle(tester);
    expect(server.roadCalls.last, 'gone:${_reportIds.first}');
    expect(find.textContaining('point '), findsNothing);
    expect(find.text('Merci\u00a0: c’est noté.'), findsOneWidget);
  });

  testWidgets('loin de l’endroit, le serveur refuse : le chauffeur sait pourquoi', (tester) async {
    final server = await _open(tester, roads: true) as RoadFixture;
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    server.farFromPlace = true;
    await tester.tap(find.bySemanticsLabel('Signaler sur la route'));
    await settle(tester);
    await tester.tap(find.text('Radar'));
    await settle(tester);
    expect(find.textContaining('à moins d’un kilomètre de l’endroit'), findsOneWidget);
    expect(find.textContaining('point '), findsNothing, reason: 'nothing shown on the map');
  });

  testWidgets('une panne du bouton orange reste propre au signalement et une nouvelle tentative réussit', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final server = await _open(tester, roads: true) as RoadFixture;
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    Future<void> report() async {
      await tester.tap(find.bySemanticsLabel('Signaler sur la route'));
      await settle(tester);
      await tester.tap(find.text('Accident'));
      await settle(tester);
    }
    server.reportingDown = true;
    await report();
    expect(find.textContaining('Signalement indisponible'), findsOneWidget);
    expect(find.textContaining('Le service est momentanément'), findsNothing);
    expect(server.roadsKept, isEmpty);
    await tester.pump(const Duration(seconds: 8));
    expect(find.textContaining('Signalement indisponible'), findsNothing);
    server.reportingDown = false;
    await report();
    expect(server.roadsKept, hasLength(1));
    expect(find.text('Accident signalé. Merci\u00a0!'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('sans signalements possibles (serveur ancien), aucun bouton', (tester) async {
    await _open(tester);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    expect(find.bySemanticsLabel('Signaler sur la route'), findsNothing);
  });

  testWidgets('première mise en ligne : le code du parrain est demandé avant', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final server = await _open(tester, newDriver: true);
    await tester.tap(find.text('Passer\nen ligne'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Tu as un code de parrainage\u00a0?'), findsOneWidget);
    expect(server.driverCalls.where((c) => c.startsWith('presence:true')), isEmpty);
    await tester.tap(find.text('Je n’ai pas de code'));
    await settle(tester);
    expect(server.driverCalls.where((c) => c.startsWith('presence:true')), hasLength(1));
    expect((server as _NewDriver).sponsorAnswers, ['NONE']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('arrivé au point de rendez-vous : une voix le dit, avec le prénom du client, une seule fois', (tester) async {
    await _open(tester, gps: const RidePoint(3.8667, 11.5167),
        before: (s) { s.accepted.add(_rideIds.first); s.rideState = 'confirmed'; });
    expect(find.text('Tu es arrivé au point de rendez-vous d’Awa.'), findsOneWidget);
  });

  testWidgets('écran rouvert pendant une course payée : de nouveau en ligne, en navigation', (tester) async {
    final server = await _open(tester, before: (s) { s.accepted.add(_rideIds.first); s.rideState = 'confirmed'; });
    expect(server.driverCalls.first, 'presence:true:{latitude: 3.8601, longitude: 11.5202}',
        reason: 'the client keeps seeing the car come');
    expect(find.byKey(const Key('barre-conduite')), findsOneWidget, reason: 'the driving view, with its low bar');
    await openDrivingPanel(tester);
    expect(find.text('En ligne'), findsOneWidget);
    expect(find.text('Arrêter le guidage'), findsOneWidget, reason: 'navigation view');
    expect(find.text('Aller chercher Awa'), findsOneWidget);
  });

  testWidgets('client à bord, tracé du chauffeur pas encore arrivé : la distance de la route de la course, pas à vol d’oiseau', (tester) async {
    Future<String> left({required bool planless, required String? route}) async {
      await _open(tester, before: (s) {
        s.accepted.add(_rideIds.first);
        s.rideState = 'boarded';
        s.planless = planless;
        s.rideRoute = route;
      });
      final bar = find.descendant(of: find.byKey(const Key('barre-conduite')), matching: find.textContaining(RegExp(r'^\d.* k?m$')));
      final text = tester.widget<Text>(bar).data!;
      await tester.pumpWidget(const SizedBox());
      return text;
    }

    final drawn = await left(planless: false, route: null);
    expect(await left(planless: true, route: _tour), drawn, reason: 'the client reads this one on the same road');
    expect(await left(planless: true, route: null), isNot(drawn), reason: 'no road known at all: the estimate, as before');
  });

  testWidgets('une distance estimée se dit « environ », une route mesurée non', (tester) async {
    for (final (planless, sign) in [(true, findsOneWidget), (false, findsNothing)]) {
      await _open(tester, before: (s) { s.accepted.add(_rideIds.first); s.rideState = 'boarded'; s.planless = planless; });
      expect(find.descendant(of: find.byKey(const Key('barre-conduite')), matching: find.textContaining('≈')), sign);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('accepter est l’action principale : la couleur du thème, et « 1 min » au moins', (tester) async {
    final server = await _open(tester, tabs: true, theme: WakaThemeChoice.cameroon, before: (s) => s.pickupSeconds = 20);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    await server.driverProposals(fixture.grant(), '');
    await tester.tap(find.byTooltip('Actualiser').first);
    await settle(tester);
    final accept = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Accepter'));
    expect(accept.style?.backgroundColor?.resolve({}), buildWakaTheme(WakaThemeChoice.cameroon).colorScheme.primary);
    expect(find.textContaining('1 min'), findsWidgets);
    expect(find.textContaining('moins d’une minute'), findsNothing);
  });

  testWidgets('serveur un moment injoignable : le message rouge disparaît dès que la lecture suivante marche', (tester) async {
    final server = await _open(tester, pollEvery: const Duration(seconds: 4), before: (s) => s.offers = 0);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await tester.pump(const Duration(milliseconds: 100));
    server.down = true;
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 100));
    final shown = find.textContaining('indisponible');
    expect(shown, findsOneWidget);
    server.down = false;
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 100));
    expect(shown, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('sans GPS, le chauffeur écrit le lieu où il se trouve, puis passe en ligne à ce point', (tester) async {
    final server = await _open(tester, gps: null);
    await tester.enterText(find.widgetWithText(TextField, 'Où es-tu\u00a0?'), 'Poste');
    await tester.pump(const Duration(milliseconds: 450)); // the typing delay, on the test clock
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Poste centrale'));
    await settle(tester);
    expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    expect(server.driverCalls.single, 'presence:true:{latitude: 3.8667, longitude: 11.5167}');
    expect(find.text('En ligne'), findsOneWidget);
  });

  testWidgets('client possible en orange, bleu jusqu’à lui une fois accepté ; Démarrer suit la voiture ; tout le trajet dans Google Maps', (tester) async {
    final server = await _open(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Où vas-tu\u00a0? (facultatif)'), 'Bast');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.text('tracés normal+client possibles:1'), findsOneWidget,
        reason: 'his route in black, and the waiting client in orange with his figure');
    expect(find.text('Client qui attend ta réponse'), findsOneWidget);

    // Swiped to the right: accepted.
    await tester.drag(find.text('Client à 4 min de route'), const Offset(600, 0));
    await settle(tester);
    expect(server.driverCalls, contains('answer:true'));
    expect(find.text('tracés approche+combine clients:1 suivi'), findsOneWidget,
        reason: 'accepted: blue up to his client (his figure in blue), black for the rest; navigation starts by itself');
    await openDrivingPanel(tester);
    expect(find.text('Ton trajet avec tes clients'), findsOneWidget);
    expect(find.text('Arrêter le guidage'), findsOneWidget);

    // Founder, 20 December 2026 (« faut enlever l'option google map et l'option waze que ma map »): the Ouimoon map alone.
    expect(find.textContaining(RegExp('Google Maps|Waze|Aller au client')), findsNothing);
    expect(opened, isEmpty, reason: 'no other maps app is opened');

    server.states[server.accepted.single] = 'cancelled_by_client';
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.text('tracés normal suivi'), findsOneWidget, reason: 'the cancelled client leaves the tour at once: black again');
  });

  testWidgets('glisser à gauche refuse ; un client hors du chemin, en orange léger, se prend en glissant à droite', (tester) async {
    final server = await _open(tester);
    server.nearby.addAll([
      {'searchId': '51111111-2222-4333-8444-555555555555', 'seats': 1, 'pickup': {'latitude': 3.861, 'longitude': 11.52},
        'dropoff': {'latitude': 3.83, 'longitude': 11.5}},
      {'searchId': '52111111-2222-4333-8444-555555555555', 'seats': 2, 'pickup': {'latitude': 3.862, 'longitude': 11.52},
        'dropoff': {'latitude': 3.82, 'longitude': 11.49}},
    ]);
    await tester.enterText(find.widgetWithText(TextField, 'Où vas-tu\u00a0? (facultatif)'), 'Bast');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.text('tracés nearby+nearby+normal+client possibles:3'), findsOneWidget,
        reason: 'light orange underneath, his black route, the waiting client in orange; three possible clients');
    expect(find.text('Client hors de ton chemin'), findsOneWidget, reason: 'the legend');
    expect(find.textContaining('Client hors de ton chemin · 1 place'), findsOneWidget);

    // Swiped to the left: the proposal is refused.
    await tester.drag(find.text('Client à 4 min de route'), const Offset(-600, 0));
    await settle(tester);
    expect(server.driverCalls, contains('answer:false'));
    // Left on a red one: hidden; right on the other: taken, and the map switches to navigation.
    await tester.drag(find.textContaining('Client hors de ton chemin · 2 places'), const Offset(-600, 0));
    await settle(tester);
    expect(find.textContaining('· 2 places'), findsNothing);
    await tester.drag(find.textContaining('Client hors de ton chemin · 1 place'), const Offset(600, 0));
    await settle(tester);
    expect(server.driverCalls, contains('take:51111111-2222-4333-8444-555555555555'));
    await openDrivingPanel(tester);
    expect(find.textContaining('Course acceptée'), findsOneWidget);
    expect(find.text('Arrêter le guidage'), findsOneWidget);
  });

  testWidgets('aCaughtLineNeverChangesMap : sa route et celle du client proposé, tracées pour Google, disparaissent quand la carte passe sur Ouimoon (relecture du 20 décembre 2026)', (tester) async {
    final switchTo = _googleThen(MapChoice.ouimoon);
    await tester.runAsync(mapsSetting.refresh);
    final server = await _open(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Où vas-tu\u00a0? (facultatif)'), 'Bast');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.text('tracés normal+client possibles:1'), findsOneWidget, reason: 'drawn for Google, shown on Google');
    final held = server.slow = Completer<void>();
    final presences = server.driverCalls.where((c) => c.startsWith('presence:true')).length;
    await switchTo(tester);
    expect(find.text('tracés  possibles:1'), findsOneWidget, reason: 'no line drawn for Google stays on our map');
    held.complete();
    server.slow = null;
    await settle(tester);
    expect(server.driverCalls.where((c) => c.startsWith('presence:true')).length, presences + 1,
        reason: 'his road is asked again at once for our map');
    expect(find.text('tracés normal possibles:1'), findsOneWidget, reason: 'his road, drawn for our map');
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.text('tracés normal+client possibles:1'), findsOneWidget, reason: 'drawn again for our map');
  });

  testWidgets('avec une direction, le chauffeur prend deux clients en partagé et mène chaque course', (tester) async {
    final server = await _open(tester);
    server.offers = 2;
    await tester.enterText(find.widgetWithText(TextField, 'Où vas-tu\u00a0? (facultatif)'), 'Bast');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    expect(server.driverCalls.single, 'presence:true:{latitude: 3.8601, longitude: 11.5202}:vers:{latitude: 3.8935, longitude: 11.509}');
    expect(find.textContaining('En route vers Bastos'), findsOneWidget);
    expect(find.text('tracés normal'), findsOneWidget, reason: 'his black route as soon as he is online with a direction');
    expect(find.text('Ton trajet'), findsOneWidget);

    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.text('Détour sur ton chemin\u00a0: 2 min'), findsOneWidget);
    await tester.tap(find.text('Accepter'));
    await settle(tester);
    await openDrivingPanel(tester);
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.text('En attente d’un autre client sur ton chemin…'), findsNothing, reason: 'a second client is offered');
    await tester.tap(find.text('Accepter'));
    await settle(tester);
    expect(find.textContaining('Course acceptée'), findsNWidgets(2), reason: 'two clients in the car');

    // Each ride has its own steps: the first one is paid and boards, the second still waits for payment.
    server.states[server.accepted.first] = 'confirmed';
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    await tester.tap(find.text('Je suis arrivé au départ'));
    await settle(tester);
    await tester.tap(find.text('Écrire le code du client'));
    await settle(tester);
    await typeBoardingCode(tester, '048213');
    await openDrivingPanel(tester);
    expect(find.text('Déposer Awa'), findsOneWidget, reason: 'the first name of the client, once paid');
    expect(find.textContaining('Course acceptée'), findsOneWidget);
    expect(find.text('En attente d’un autre client sur ton chemin…'), findsOneWidget, reason: 'still receiving on the way');
  });

  // Functional audit of 21 December 2026 (F1): on the website a hidden page sends no position, and the server offers no
  // ride after a minute; the driver must know it, before and after.
  testWidgets('site : garder Ouimoon devant soi, et dire au retour qu’aucune course ne pouvait arriver', (tester) async {
    var clock = DateTime.utc(2026, 12, 21, 9);
    await _open(tester, stay: const _FakeStay(reachableHidden: false), now: () => clock);
    expect(find.byKey(const Key('site-devant')), findsNothing, reason: 'nothing before he is online');
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    expect(find.byKey(const Key('site-devant')), findsOneWidget);
    expect(find.textContaining('Garde cette page devant toi, écran allumé'), findsOneWidget);
    // Hidden 40 s: still offered rides, nothing to say.
    void hideFor(Duration gap) {
      for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden]) { tester.binding.handleAppLifecycleStateChanged(state); }
      clock = clock.add(gap);
      for (final state in [AppLifecycleState.inactive, AppLifecycleState.resumed]) { tester.binding.handleAppLifecycleStateChanged(state); }
    }
    hideFor(const Duration(seconds: 40));
    await settle(tester);
    expect(find.byKey(const Key('cache-trop-longtemps')), findsNothing);
    // Hidden 3 minutes (WhatsApp in front): told once he is back, until he closes it.
    hideFor(const Duration(minutes: 3));
    await settle(tester);
    expect(find.byKey(const Key('cache-trop-longtemps')), findsOneWidget);
    expect(find.textContaining('aucune course ne pouvait t’arriver'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byKey(const Key('cache-trop-longtemps')), matching: find.text('Compris')));
    await settle(tester);
    expect(find.byKey(const Key('cache-trop-longtemps')), findsNothing);
    // Offline: nothing is said, hidden or not.
    await tester.tap(find.text('Passer hors ligne'));
    await settle(tester);
    expect(find.byKey(const Key('site-devant')), findsNothing);
    hideFor(const Duration(minutes: 5));
    await settle(tester);
    expect(find.byKey(const Key('cache-trop-longtemps')), findsNothing);
  });

  testWidgets('application Android : joignable écran éteint, aucun avertissement du site', (tester) async {
    var clock = DateTime.utc(2026, 12, 21, 9);
    await _open(tester, now: () => clock);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    expect(find.byKey(const Key('site-devant')), findsNothing);
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden]) { tester.binding.handleAppLifecycleStateChanged(state); }
    clock = clock.add(const Duration(minutes: 3));
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.resumed]) { tester.binding.handleAppLifecycleStateChanged(state); }
    await settle(tester);
    expect(find.byKey(const Key('cache-trop-longtemps')), findsNothing);
  });

  // Founder, 15 December 2026 (« que ça fonctionne téléphone éteint »).
  testWidgets('téléphone verrouillé : maintenu en ligne, sonne pour une course, s’arrête hors ligne, se met à jour au retour', (tester) async {
    final server = await _open(tester);
    expect(stayed, isEmpty, reason: 'nothing runs before he is online');
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    expect(stayed, ['start']);
    stayed.clear();
    // Locked, then back in front: the position and the rides at once, without waiting for the next tick.
    server.driverCalls.clear();
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused,
        AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await settle(tester);
    expect(server.driverCalls.where((c) => c.startsWith('presence:true')), hasLength(1));
    expect(stayed, contains('Nouvelle course à 4 min · Tu gagnes 333\u00a0F. Réponds vite.'));
    expect(stayed, isNot(contains('gone')));
    // The client gave up: the phone stops ringing, once.
    server.offers = 0;
    stayed.clear();
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(stayed, ['gone']);
    stayed.clear();
    await tester.tap(find.text('Passer hors ligne'));
    await settle(tester);
    expect(stayed, ['stop']);
    // Offline: coming back in front sends nothing.
    server.driverCalls.clear();
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await settle(tester);
    expect(server.driverCalls, isEmpty);
    await tester.pumpWidget(const SizedBox());
    expect(stayed.last, 'stop', reason: 'leaving the screen ends it');
  });

  // Review of 15 December 2026: unlocking the phone sends the position again; « Passer hors ligne » touched right then
  // must win, or he stays online with nothing reading the rides any more.
  testWidgets('hors ligne touché pendant la lecture du GPS : la position n’est plus envoyée, il reste hors ligne', (tester) async {
    Completer<RidePoint?>? gps;
    final server = await _open(tester, readPosition: () => gps?.future ?? Future.value(const RidePoint(3.8601, 11.5202)));
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    expect(alertsAsked, 1, reason: 'the browser is asked at the touch');
    server.driverCalls.clear();
    stayed.clear();
    gps = Completer();
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    await tester.tap(find.text('Passer hors ligne'));
    await settle(tester);
    gps.complete(const RidePoint(3.8601, 11.5202));
    await settle(tester);
    expect(server.driverCalls.where((c) => c.startsWith('presence:')), ['presence:false:null']);
    expect(find.byKey(const Key('en-ligne')), findsOneWidget);
    expect(stayed, isNot(contains('start')));
  });

  testWidgets('hors ligne touché pendant un envoi lent : le serveur lit « hors ligne » en dernier', (tester) async {
    final server = await _open(tester);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    server.driverCalls.clear();
    stayed.clear();
    server.slow = Completer();
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    await tester.tap(find.text('Passer hors ligne'));
    await tester.pump();
    server.slow!.complete();
    await settle(tester);
    expect(server.driverCalls.where((c) => c.startsWith('presence:')).last, 'presence:false:null');
    expect(find.byKey(const Key('en-ligne')), findsOneWidget);
    expect(stayed, isNot(contains('start')));
  });

  testWidgets('hors ligne non reçu par le serveur : l’écran dit en ligne et continue à lire les courses', (tester) async {
    final server = await _open(tester, pollEvery: const Duration(seconds: 4), before: (s) => s.offers = 0);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    server.offlineFails = true;
    await tester.tap(find.text('Passer hors ligne'));
    await settle(tester);
    expect(find.text('Passer hors ligne'), findsOneWidget);
    server.offers = 1;
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    expect(alertsPlayed, 1, reason: 'a ride still reaches him');
    await tester.pumpWidget(const SizedBox());
  });

  // Simulation of a real tour, 15 December 2026: with clients on board, a new ride arrived above the list, out of sight,
  // and expired unseen. Now: one sound and vibration per new ride, and its card fixed at the bottom of the panel.
  testWidgets('nouvelle course : un son et une vibration une fois, carte fixée en bas du panneau même liste défilée', (tester) async {
    final server = await _open(tester);
    server.offers = 2;
    // A short screen, so that the list scrolls (the panel keeps at most two thirds of it).
    tester.view.physicalSize = const Size(900, 1000);
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Où vas-tu\u00a0? (facultatif)'), 'Bast');
    await tester.pump(const Duration(milliseconds: 450));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    expect(alertsPlayed, 0, reason: 'nothing before a ride arrives');
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.text('Tu gagnes\n333\u00a0F'), findsOneWidget);
    expect(alertsPlayed, 1, reason: 'the new ride rings and vibrates');
    expect(spoken, isEmpty, reason: 'the voice waits for the end of the chime');
    await tester.pump(const Duration(milliseconds: 1500));
    expect(spoken, ['Nouvelle course sur ton chemin, léger détour pour déposer le client\u00a0: tu gagnes 333 francs.']);
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(alertsPlayed, 1, reason: 'the same ride never rings twice');
    await tester.pump(const Duration(milliseconds: 1500));
    expect(spoken, hasLength(1), reason: 'nor is it said twice');
    await tester.tap(find.text('Accepter'));
    await settle(tester);
    expect(find.byKey(const Key('proposition-fixe')), findsNothing, reason: 'no fixed card once answered');

    await openDrivingPanel(tester);
    // A client in the car, the second ride arrives: it rings once more and sits fixed, outside the list that scrolls.
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(alertsPlayed, 2);
    final fixed = find.byKey(const Key('proposition-fixe'));
    final accept = find.descendant(of: fixed, matching: find.text('Accepter'));
    expect(accept, findsOneWidget);
    expect(find.ancestor(of: accept, matching: find.byType(SingleChildScrollView)), findsNothing, reason: 'not in the list');
    final screen = Offset.zero & tester.view.physicalSize;
    final before = tester.getRect(accept);
    expect(screen.contains(before.center), isTrue, reason: 'on screen: $before');
    // The driver scrolls his list to his client's card at the bottom, then back: the ride stays where it was.
    await tester.drag(find.byType(SingleChildScrollView).first, const Offset(0, -600));
    await settle(tester);
    expect(tester.getRect(accept), before);
    await tester.drag(find.byType(SingleChildScrollView).first, const Offset(0, 600));
    await settle(tester);
    expect(tester.getRect(accept), before);
    await tester.tap(accept);
    await settle(tester);
    expect(find.textContaining('Course acceptée'), findsNWidgets(2));
    expect(server.driverCalls.where((c) => c == 'answer:true'), hasLength(2));
  });

  // Seen on the demo, 15 December 2026, at the fourteen phone sizes: lying down, the panel ran under the tabs and hid half
  // of what he earns; on a 320 px screen « Refuser » was cut in two lines.
  testWidgets('nouvelle course : gain et deux boutons entiers au-dessus des onglets, du plus petit écran au téléphone couché', (tester) async {
    // The real letters: the stand-in font of the tests is much wider.
    await tester.runAsync(() async {
      final font = FontLoader('Manrope');
      for (final weight in const [400, 500, 600, 700]) {
        font.addFont(rootBundle.load('assets/fonts/Manrope-$weight.ttf'));
      }
      await font.load();
    });
    final server = await _open(tester, tabs: true);
    server.offers = 1;
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    for (final size in const [Size(280, 653), Size(320, 568), Size(360, 640), Size(390, 844), Size(844, 390), Size(800, 360)]) {
      tester.view.physicalSize = size;
      await settle(tester);
      expect(tester.takeException(), isNull, reason: '$size');
      final fixed = find.byKey(const Key('proposition-fixe'));
      final room = Rect.fromLTWH(0, 0, size.width, size.height - _tabsHeight);
      for (final label in ['Refuser', 'Accepter']) {
        final text = find.descendant(of: fixed, matching: find.text(label));
        final button = tester.getRect(find.ancestor(of: text, matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)).first);
        expect(button.bottom, lessThanOrEqualTo(room.bottom), reason: '$label at $size');
        expect(button.height, inInclusiveRange(44, 56), reason: '$label on one line at $size');
        expect(tester.renderObject<RenderParagraph>(text).size.height, lessThan(30), reason: '$label on one line at $size');
      }
      final gain = find.descendant(of: fixed, matching: find.text('Tu gagnes\n333\u00a0F'));
      final seen = tester.getRect(find.ancestor(of: gain, matching: find.byType(SingleChildScrollView)).first);
      expect(tester.getRect(gain).bottom, lessThanOrEqualTo(seen.bottom + 0.5), reason: 'what he earns, whole, at $size');
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('nouvelle course : au-delà de 1 000 F aussi, la somme est entière, sur sa ligne et en grand', (tester) async {
    final server = await _open(tester);
    server.gain = 1360;
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    final gain = tester.widget<Text>(find.text('Tu gagnes\n1\u202f360\u00a0F'));
    final spans = (gain.textSpan! as TextSpan).children!.cast<TextSpan>();
    expect(spans.map((s) => s.text), ['Tu gagnes\n', '1\u202f360\u00a0F']);
    expect(spans.last.style?.fontSize, greaterThan((gain.textSpan! as TextSpan).style!.fontSize!), reason: 'the sum is what he decides on');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('sans GPS, la position vient de la carte ; un compte non chauffeur est refusé clairement', (tester) async {
    final server = await _open(tester, gps: null);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    expect(find.textContaining('touche la carte'), findsWidgets);
    expect(server.driverCalls, isEmpty, reason: 'nothing sent without a position');
    await tester.tap(find.byKey(const Key('carte')));
    server.allowed = false;
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    expect(server.driverCalls.single, 'presence:true:{latitude: 3.87, longitude: 11.51}');
    expect(find.textContaining('Seul un chauffeur approuvé'), findsOneWidget);
  });
}
