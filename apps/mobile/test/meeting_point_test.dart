import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/meeting_point.dart';

import 'city_ride_test.dart' show RideFixture;
import 'driver_document_test.dart' as fixture;
import 'voyages_page_test.dart' show iso, departure, settle;

/// Founder, 9 December 2026: the client set the base point; the driver or the client proposes another, the other answers.
class MeetingFixture extends RideFixture implements MeetingPointGateway {
  MeetingFixture(super.session);
  final meetingCalls = <String>[];
  Map<String, Object?> pickup = {'latitude': 3.8667, 'longitude': 11.5167};
  Map<String, Object?>? proposal;
  String? refuse;

  @override
  Map<String, Object?> rideJson() => {...super.rideJson(), 'pickup': pickup, 'meetingProposal': proposal};

  @override
  Future<CityRideView> proposeMeetingPoint(LoginSession s, String c, String rideId, RidePoint point) async {
    meetingCalls.add('propose:${point.toJson()}');
    if (refuse case final code?) throw PhotoProblem(PhotoFailure.invalid, code);
    proposal = {'point': point.toJson(), 'by': 'client', 'at': iso(departure)};
    return CityRideView.parse(rideJson());
  }

  @override
  Future<CityRideView> answerMeetingPoint(LoginSession s, String c, String rideId, bool accept, RidePoint point) async {
    meetingCalls.add('answer:$accept:${point.toJson()}');
    if (accept) pickup = point.toJson();
    proposal = null;
    return CityRideView.parse(rideJson());
  }
}

void Function(RidePoint)? _centre;
Widget _map(BuildContext context, RidePoint? origin, RidePoint? destination, void Function(RidePoint) onTap,
    {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow = false, double? heading,
    String? carColour, List<RidePoint>? prospects, void Function(RidePoint)? onCentre}) {
  _centre = onCentre;
  return ColoredBox(color: Colors.grey, child: Text('carte ${origin?.latitude ?? '-'}'));
}

Future<MeetingFixture> _open(WidgetTester tester, void Function(MeetingFixture) before) async {
  tester.view.physicalSize = const Size(900, 2600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (login, gateway) = (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = MeetingFixture(session)..inProgress = true..rideState = 'confirmed';
    before(gateway);
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
  await tester.pumpWidget(MaterialApp(home: CityRidePage(login: login, mapBuilder: _map, pollEvery: null,
      readPosition: () async => null, typingDelay: Duration.zero)));
  await settle(tester);
  return gateway;
}

void main() {
  test('la proposition de point se lit strictement : qui la propose, où et quand', () {
    final ride = CityRideView.parse({...MeetingFixture(fixture.grant()).rideJson(),
      'meetingProposal': {'point': {'latitude': 3.8685, 'longitude': 11.5167}, 'by': 'driver', 'at': iso(departure)}});
    expect(ride.meetingProposal!.by, 'driver');
    expect(meetingDistance(ride.pickup, ride.meetingProposal!.point), 200);
    for (final bad in [
      {'point': {'latitude': 3.8685, 'longitude': 11.5167}, 'by': 'admin', 'at': iso(departure)},
      {'point': {'latitude': 3.8685, 'longitude': 11.5167}, 'by': 'driver', 'at': iso(departure), 'phone': '690000000'},
    ]) {
      expect(() => CityRideView.parse({...MeetingFixture(fixture.grant()).rideJson(), 'meetingProposal': bad}),
          throwsA(isA<PhotoProblem>().having((p) => p.failure, "failure", PhotoFailure.invalidResponse)));
    }
  });

  testWidgets('le chauffeur propose un autre point : le client le voit, l’accepte, puis peut en proposer un', (tester) async {
    final server = await _open(tester, (s) =>
        s.proposal = {'point': {'latitude': 3.8685, 'longitude': 11.5167}, 'by': 'driver', 'at': iso(departure)});
    expect(find.text('Ton chauffeur propose un autre point de rendez-vous, à 200 m.'), findsOneWidget);
    await tester.tap(find.text('Voir sur la carte'));
    await settle(tester);
    expect(find.text('carte 3.8685'), findsOneWidget, reason: 'the proposed point on the map');
    await tester.tap(find.text('Retour'));
    await settle(tester);
    await tester.tap(find.text('Accepter'));
    await settle(tester);
    expect(server.meetingCalls, ['answer:true:{latitude: 3.8685, longitude: 11.5167}'],
        reason: 'the answer names the point the client saw');
    expect(find.text('Ton chauffeur propose un autre point de rendez-vous, à 200 m.'), findsNothing);

    await tester.tap(find.text('Changer le point de rendez-vous'));
    await settle(tester);
    _centre!(const RidePoint(3.8695, 11.5167));
    await tester.tap(find.text('Proposer ce point'));
    await settle(tester);
    expect(server.meetingCalls.last, 'propose:{latitude: 3.8695, longitude: 11.5167}');
    expect(find.text('Tu as proposé un autre point de rendez-vous (111 m)\u00a0: ton chauffeur doit répondre.'), findsOneWidget);
  });

  testWidgets('trop loin du départ commandé : le refus du serveur est expliqué', (tester) async {
    final server = await _open(tester, (s) => s.refuse = 'MEETING_TOO_FAR');
    await tester.tap(find.text('Changer le point de rendez-vous'));
    await settle(tester);
    _centre!(const RidePoint(3.8767, 11.5167));
    await tester.tap(find.text('Proposer ce point'));
    await settle(tester);
    expect(server.meetingCalls, hasLength(1));
    expect(find.text('Ce point est à plus de 500 m du départ commandé\u00a0: choisis-en un plus près.'), findsOneWidget);
  });

  testWidgets('le chauffeur est au départ : plus de changement de point', (tester) async {
    await _open(tester, (s) => s.rideState = 'driver_arrived');
    expect(find.text('Changer le point de rendez-vous'), findsNothing);
  });
}
