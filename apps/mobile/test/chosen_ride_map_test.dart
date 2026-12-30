import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show GoogleMap;
import 'package:maplibre_gl/maplibre_gl.dart' show MapLibreMap;
import 'package:waka_mobile/core/app_variant.dart';
import 'package:waka_mobile/core/platform/map_engine.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/rides/application/maps_setting.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';

/// The server's choice, which the founder changes in the administration.
class _Gateway implements MapsGateway {
  _Gateway(this.choice);
  MapChoice choice;
  @override
  Future<({MapChoice passengers, MapChoice drivers})> maps() async => (passengers: choice, drivers: choice);
}

class _Kept extends KeptMapChoice {
  @override
  Future<MapChoice?> read() async => null;
  @override
  Future<void> write(MapChoice choice) async {}
}

const _car = RidePoint(3.8667, 11.5167), _client = RidePoint(3.8710, 11.5202);

/// Founder, 20 December 2026 (« Bouton dans l'admin », « chauffeur compris aussi »): the map of the four screens follows
/// the choice of the administration; a phone that cannot draw ours keeps Google's, with our lines.
void main() {
  late MapsSetting before;
  late AppVariant variant;
  setUp(() { before = mapsSetting; variant = appVariant; });
  tearDown(() { mapsSetting = before; appVariant = variant; mapLibreAvailableForTest = null; });

  Future<_Gateway> choose(WidgetTester tester, MapChoice choice) async {
    final gateway = _Gateway(choice);
    mapsSetting = MapsSetting(gateway, kept: _Kept());
    await tester.runAsync(mapsSetting.refresh);
    return gateway;
  }

  Future<void> show(WidgetTester tester, {bool driving = false}) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (context) => driving
        ? chosenRideMap(context, _client, null, (_) {}, driver: _car, follow: true, heading: 90, clients: const [_client])
        : chosenRideMap(context, yaoundeCentre, null, (_) {})))));
    await tester.pump();
  }

  testWidgets('ourMapWhenOuimoonIsChosen : la carte Ouimoon, pour le passager et pour le chauffeur en vue de conduite',
      (tester) async {
    mapLibreAvailableForTest = true;
    appVariant = AppVariant.client;
    await choose(tester, MapChoice.ouimoon);
    await show(tester);
    expect(find.byType(MapLibreMap), findsOneWidget);
    // Founder, 30 December 2026: « invisibilise ça au maximum ». The « i » of the sources stays, in the site's faint grey.
    expect(tester.widget<MapLibreMap>(find.byType(MapLibreMap)).attributionButtonColor, const Color(0x668A8F98));
    expect(find.byType(GoogleMap), findsNothing);
    appVariant = AppVariant.driver;
    await choose(tester, MapChoice.ouimoon);
    await show(tester, driving: true);
    expect(find.byType(MapLibreMap), findsOneWidget);
    expect(find.byType(GoogleMap), findsNothing);
  });

  testWidgets('googleWhenGoogleIsChosen : la carte Google, jamais la nôtre', (tester) async {
    mapLibreAvailableForTest = true;
    await choose(tester, MapChoice.google);
    await show(tester);
    expect(find.byType(GoogleMap), findsOneWidget);
    expect(find.byType(MapLibreMap), findsNothing);
  });

  testWidgets('googleWithOurLinesWithoutWebGl : un téléphone qui ne sait pas dessiner notre carte garde Google, avec nos lignes',
      (tester) async {
    mapLibreAvailableForTest = false;
    await choose(tester, MapChoice.ouimoon);
    await show(tester);
    expect(find.byType(GoogleMap), findsOneWidget);
    expect(find.byType(MapLibreMap), findsNothing);
    expect(mapsSetting.shown, MapChoice.ouimoon, reason: 'l’en-tête reste « ouimoon » : aucun tracé de Google sur ce téléphone');
  });

  testWidgets('le choix change pendant que l’écran est ouvert : la carte suit, sauf pendant une course', (tester) async {
    mapLibreAvailableForTest = true;
    final gateway = await choose(tester, MapChoice.google);
    await show(tester);
    expect(find.byType(GoogleMap), findsOneWidget);
    gateway.choice = MapChoice.ouimoon;
    await tester.runAsync(() => mapsSetting.refresh(force: true));
    await tester.pump();
    expect(find.byType(MapLibreMap), findsOneWidget, reason: 'sans course, la nouvelle carte vient');
    mapsSetting.holdForRide('course-1');
    gateway.choice = MapChoice.google;
    await tester.runAsync(() => mapsSetting.refresh(force: true));
    await tester.pump();
    expect(find.byType(MapLibreMap), findsOneWidget, reason: 'la course garde sa carte');
    mapsSetting.release('course-1');
    await tester.pump();
    expect(find.byType(GoogleMap), findsOneWidget);
  });
}
