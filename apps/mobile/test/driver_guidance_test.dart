import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart' show RidePath;
import 'package:waka_mobile/features/rides/presentation/driver_ride_page.dart';

import 'driver_document_test.dart' as fixture;
import 'driver_ride_test.dart' show DriverFixture;
import 'voyages_page_test.dart' show departure, iso, settle;

/// Google's encoded polyline, as the server sends the road.
String encode(List<RidePoint> points) {
  final out = StringBuffer();
  var lat = 0, lon = 0;
  void one(int value) {
    var v = value < 0 ? -value * 2 - 1 : value * 2;
    while (v >= 32) {
      out.writeCharCode(v % 32 + 32 + 63);
      v ~/= 32;
    }
    out.writeCharCode(v + 63);
  }
  for (final p in points) {
    final nextLat = (p.latitude * 1e5).round(), nextLon = (p.longitude * 1e5).round();
    one(nextLat - lat);
    one(nextLon - lon);
    lat = nextLat;
    lon = nextLon;
  }
  return '$out';
}

/// North for about 1.1 km, a right turn, then east: the driver goes to [arrival] without a client.
const start = RidePoint(3.86, 11.52), corner = RidePoint(3.87, 11.52), arrival = RidePoint(3.87, 11.53);

class GuidedFixture extends DriverFixture {
  GuidedFixture(super.session);
  bool older = false;

  @override
  Future<DriverPresenceView> setPresence(LoginSession s, String c, bool online, RidePoint? at, {RidePoint? destination}) async =>
      DriverPresenceView.parse({'online': online, 'positionAt': online ? iso(departure) : null, 'destination': destination?.toJson(),
        'route': destination == null ? null : encode(const [start, corner, arrival]), 'plan': null, 'stops': <Object?>[],
        if (!older) 'steps': destination == null ? <Object?>[] : [{'at': corner.toJson(), 'manoeuvre': 'right', 'exit': null}]});
}

RidePoint _gps = start;
final _spoken = <String>[];

Widget _map(BuildContext context, RidePoint? a, RidePoint? b, void Function(RidePoint) onTap,
        {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow = false, double? heading,
        String? carColour, List<RidePoint>? prospects, void Function(RidePoint)? onCentre}) =>
    GestureDetector(key: const Key('carte'), onTap: () => onTap(arrival), child: ColoredBox(color: Colors.green, child: Text(follow ? 'suivi' : 'carte')));

Future<void> _open(WidgetTester tester, {bool older = false}) async {
  _gps = start;
  _spoken.clear();
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final login = (await tester.runAsync(() async {
    final session = fixture.grant(), store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final login = LoginFlow(GuidedFixture(session)..older = older, store);
    await login.initialize();
    return login;
  }))!;
  await tester.pumpWidget(MaterialApp(home: DriverRidePage(login: login, mapBuilder: _map, readPosition: () async => _gps,
      newRideAlert: () => true, voice: (sentence) { _spoken.add(sentence); return true; }, pollEvery: null, presenceEvery: null)));
  await settle(tester);
  // His direction, then online and « Démarrer le trajet ».
  await tester.enterText(find.widgetWithText(TextField, 'Où vas-tu ? (facultatif)'), 'Bast');
  await tester.pump(const Duration(milliseconds: 450));
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await settle(tester);
  await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
  await settle(tester);
  await tester.tap(find.byKey(const Key('en-ligne')));
  await settle(tester);
  await tester.ensureVisible(find.text('Démarrer le trajet'));
  await tester.tap(find.text('Démarrer le trajet'));
  await _wait(tester);
}

/// The car's position is read every two seconds while driving.
Future<void> _wait(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 2));
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
  await tester.pump();
}

Future<void> _driveTo(WidgetTester tester, double latitude, [double longitude = 11.52]) async {
  _gps = RidePoint(latitude, longitude);
  await _wait(tester);
}

void main() {
  testWidgets('le chauffeur est guidé jusqu’au virage, à l’écran et à voix haute, et peut couper la voix', (tester) async {
    await _open(tester);
    expect(find.text('suivi'), findsOneWidget);
    expect(find.text('Tourne à droite'), findsOneWidget);
    expect(find.text('1,1 km'), findsOneWidget);
    expect(_spoken, isEmpty, reason: 'too early to say it');

    await _driveTo(tester, 3.8677);
    expect(_spoken, ['Dans 250 mètres, tourne à droite']);
    expect(find.text('250 m'), findsOneWidget);
    await _driveTo(tester, 3.8678);
    expect(_spoken, hasLength(1), reason: 'never repeated');

    await tester.tap(find.byTooltip('Couper la voix du guidage'));
    await tester.pump();
    await _driveTo(tester, 3.8697);
    expect(_spoken, hasLength(1), reason: 'the voice is off');
    expect(find.text('30 m'), findsOneWidget, reason: 'the banner still shows it');
    await tester.tap(find.byTooltip('Remettre la voix du guidage'));
    await tester.pump();
    await _driveTo(tester, 3.8698);
    expect(_spoken.last, 'Tourne à droite');

    await _driveTo(tester, 3.87, 11.525);
    expect(find.text('Continue tout droit'), findsOneWidget);
    await _driveTo(tester, 3.865, 11.53);
    expect(find.text('Tu es hors du trajet tracé'), findsOneWidget);
    expect(_spoken, hasLength(2));

    await tester.ensureVisible(find.text('Arrêter le suivi'));
    await tester.tap(find.text('Arrêter le suivi'));
    await tester.pump();
    expect(find.text('Tu es hors du trajet tracé'), findsNothing, reason: 'no banner once he stops following');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('avec un serveur d’avant le guidage, l’écran reste comme avant', (tester) async {
    await _open(tester, older: true);
    expect(find.text('suivi'), findsOneWidget);
    expect(find.byTooltip('Couper la voix du guidage'), findsNothing);
    await _driveTo(tester, 3.8697);
    expect(_spoken, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}
