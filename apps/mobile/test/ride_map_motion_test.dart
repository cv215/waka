import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// The map's own platform interface, replaced by a recorder: the real map needs a phone or a browser.
// ignore: depend_on_referenced_packages
import 'package:google_maps_flutter_platform_interface/google_maps_flutter_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/road_reports.dart' show metresBetween;

/// Stands in for Google's map: keeps the markers it is given and the camera moves it is asked, and tells the camera's
/// place back as the real one does.
class RecordedMap with MockPlatformInterfaceMixin implements GoogleMapsFlutterPlatform {
  Set<Marker> markers = {};
  int markerUpdates = 0;
  final moves = <CameraPosition>[];
  int steps = 0;
  final _events = StreamController<MapEvent<Object?>>.broadcast();
  var _created = false;

  Marker marker(String id) => markers.singleWhere((m) => m.markerId.value == id);

  Future<void> _go(CameraUpdate update, int mapId) async {
    // The whole trip, framed by its bounds before any driver: the real map alone knows the place that gives.
    if (update is! CameraUpdateNewCameraPosition) return;
    final position = update.cameraPosition;
    moves.add(position);
    _events
      ..add(CameraMoveStartedEvent(mapId))
      ..add(CameraMoveEvent(mapId, position))
      ..add(CameraIdleEvent(mapId));
  }

  @override
  Widget buildViewWithConfiguration(int creationId, void Function(int id) onPlatformViewCreated,
      {required MapWidgetConfiguration widgetConfiguration, MapConfiguration mapConfiguration = const MapConfiguration(),
      MapObjects mapObjects = const MapObjects()}) {
    markers = mapObjects.markers;
    if (!_created) {
      _created = true;
      scheduleMicrotask(() => onPlatformViewCreated(creationId));
    }
    return const ColoredBox(color: Color(0xFFEEEEEE), child: SizedBox.expand());
  }

  @override
  Future<void> updateMarkers(MarkerUpdates updates, {required int mapId}) async => markerUpdates++;
  @override
  Future<void> animateCameraWithConfiguration(CameraUpdate update, CameraUpdateAnimationConfiguration configuration,
      {required int mapId}) => _go(update, mapId);
  @override
  Future<void> moveCamera(CameraUpdate update, {required int mapId}) { steps++; return _go(update, mapId); }
  @override
  Stream<CameraMoveStartedEvent> onCameraMoveStarted({required int mapId}) => _of();
  @override
  Stream<CameraMoveEvent> onCameraMove({required int mapId}) => _of();
  @override
  Stream<CameraIdleEvent> onCameraIdle({required int mapId}) => _of();
  Stream<T> _of<T>() => _events.stream.where((e) => e is T).cast<T>();

  /// Everything else: an event that never comes, a call that does nothing.
  @override
  Object? noSuchMethod(Invocation invocation) =>
      invocation.memberName.toString().contains('"on') ? const Stream<Never>.empty() : Future<void>.value();
}

const pickup = RidePoint(3.8667, 11.5167), dropoff = RidePoint(3.8930, 11.5090);
const size = Size(390, 844);
// The passenger's panel over the bottom of the map.
const panel = 420.0;

/// A point [north] and [east] metres from [from].
RidePoint off(RidePoint from, {double north = 0, double east = 0}) => RidePoint(from.latitude + north / 111320,
    from.longitude + east / (111320 * math.cos(from.latitude * math.pi / 180)));

Widget page({RidePoint? driver, bool aboard = false, bool follow = false, double? heading, double hidden = panel, bool still = false}) =>
    MaterialApp(home: MediaQuery(
      data: MediaQueryData(size: size, disableAnimations: still),
      child: Scaffold(body: Stack(children: [
        Positioned.fill(child: Builder(builder: (context) => googleRideMap(context, pickup, dropoff, (_) {}, driver: driver,
            follow: follow, heading: heading,
            paths: [RidePath.trip(const [pickup, dropoff], aboard: aboard, black: Colors.black)]))),
        Align(alignment: Alignment.bottomCenter, child: Material(child: SizedBox(height: hidden, width: double.infinity))),
      ])),
    ));

void main() {
  group('les calculs', () {
    test('la position glisse en ligne droite, exacte aux deux bouts', () {
      const a = RidePoint(3.8600, 11.5000), b = RidePoint(3.8620, 11.5040);
      expect(lerpRidePoint(a, b, 0), a);
      expect(lerpRidePoint(a, b, 1), b);
      final middle = lerpRidePoint(a, b, 0.5);
      expect(middle.latitude, closeTo(3.8610, 1e-9));
      expect(middle.longitude, closeTo(11.5020, 1e-9));
    });

    test('la voiture tourne par le côté le plus court, dans les deux sens', () {
      expect(lerpHeading(350, 10, 0.5), closeTo(0, 1e-9), reason: 'to the right, through north');
      expect(lerpHeading(350, 10, 0.25), closeTo(355, 1e-9));
      expect(lerpHeading(10, 350, 0.75), closeTo(355, 1e-9), reason: 'to the left, through north');
      expect(lerpHeading(90, 180, 0.5), closeTo(135, 1e-9));
      expect(lerpHeading(350, 10, 0), closeTo(350, 1e-9));
      expect(lerpHeading(350, 10, 1), closeTo(10, 1e-9));
      expect(lerpHeading(350, 10, 4), closeTo(10, 1e-9), reason: 'the turn is over before the street is');
    });

    test('à l’arrêt, la voiture garde son sens ; en route, son avant va où elle roule', () {
      expect(headingAfterMove(pickup, pickup, 75), 75);
      expect(headingAfterMove(pickup, off(pickup, north: 2), 75), 75, reason: 'the GPS of a parked car wanders');
      expect(headingAfterMove(pickup, off(pickup, east: 20), 75), closeTo(90, 0.1));
    });

    test('elle glisse le temps qui sépare deux positions, entre 1 et 5 secondes', () {
      expect(glideFor(Duration.zero), const Duration(seconds: 1));
      expect(glideFor(const Duration(milliseconds: 4100)), const Duration(milliseconds: 4100));
      expect(glideFor(const Duration(minutes: 2)), const Duration(seconds: 5));
    });

    test('la carte regarde le départ, puis l’arrivée une fois à bord', () {
      RidePath trip(bool aboard) => RidePath.trip(const [pickup, dropoff], aboard: aboard, black: Colors.black);
      expect(trip(false).aboard, isFalse);
      expect(trip(true).aboard, isTrue);
      expect(passengerGoal(pickup: pickup, destination: dropoff, aboard: false), pickup);
      expect(passengerGoal(pickup: pickup, destination: dropoff, aboard: true), dropoff);
      expect(passengerGoal(pickup: pickup, destination: null, aboard: true), isNull);
    });

    test('un point est près du bord hors de la zone ou dans ses 15 %', () {
      const area = Rect.fromLTWH(0, 0, 400, 200);
      expect(nearEdge(area, const Offset(200, 100)), isFalse);
      expect(nearEdge(area, const Offset(61, 31)), isFalse);
      expect(nearEdge(area, const Offset(59, 100)), isTrue);
      expect(nearEdge(area, const Offset(200, 171)), isTrue);
      expect(nearEdge(area, const Offset(200, 260)), isTrue);
    });

    test('la caméra montre la voiture et le départ au-dessus du panneau, sans jamais trop s’approcher', () {
      final free = const Rect.fromLTRB(0, 24, 390, 424), centre = const Offset(195, 422);
      for (final car in [off(pickup, north: 1800, east: -700), off(pickup, east: 900), off(pickup, north: -60)]) {
        for (final whole in [false, true]) {
          final camera = cameraOn([car, pickup], free: free, centre: centre, wholeZoom: whole);
          expect(camera.zoom, lessThanOrEqualTo(17));
          expect(camera.bearing, 0, reason: 'north stays at the top for the passenger');
          if (whole) expect(camera.zoom, camera.zoom.roundToDouble());
          final car2 = spotOnMap(car, camera, centre), pickup2 = spotOnMap(pickup, camera, centre);
          expect(nearEdge(free, car2), isFalse, reason: '$car2 in $free');
          expect(nearEdge(free, pickup2), isFalse, reason: '$pickup2 in $free');
          if (car.latitude > pickup.latitude) expect(car2.dy, lessThan(pickup2.dy), reason: 'north is up');
        }
      }
      expect(cameraOn([pickup, off(pickup, north: 3)], free: free, centre: centre).zoom, 17);
    });

    testWidgets('dans un navigateur, la voiture est dessinée déjà tournée', (tester) async {
      Future<(int, int)> drawn(double degrees) async {
        final icon = await TurnedDrawing.turned((c) => paintCarFromAbove(c, Colors.grey), const Size(72, 120), 30, degrees) as AssetMapBitmap;
        expect(icon.assetName, startsWith('data:image/png;base64,'), reason: 'no object of the page left behind at each move');
        expect(icon.width, icon.height);
        final codec = await ui.instantiateImageCodec(Uri.parse(icon.assetName).data!.contentAsBytes());
        final image = (await codec.getNextFrame()).image;
        final pixels = (await image.toByteData())!;
        var left = image.width, right = 0, top = image.height, bottom = 0;
        for (var y = 0; y < image.height; y++) {
          for (var x = 0; x < image.width; x++) {
            if (pixels.getUint8((y * image.width + x) * 4 + 3) < 250) continue;
            left = math.min(left, x); right = math.max(right, x); top = math.min(top, y); bottom = math.max(bottom, y);
          }
        }
        return (right - left, bottom - top);
      }
      await tester.runAsync(() async {
        final (northWide, northTall) = await drawn(0);
        expect(northTall, greaterThan(northWide * 1.5));
        final (eastWide, eastTall) = await drawn(90);
        expect(eastWide, greaterThan(eastTall * 1.5));
      });
    });
  });

  group('sur la carte', () {
    late RecordedMap map;

    Future<void> open(WidgetTester tester, Widget first) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      GoogleMapsFlutterPlatform.instance = map = RecordedMap();
      await tester.pumpWidget(first);
      // The drawings are real pictures: they need real time.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
      await tester.pumpAndSettle();
    }

    testWidgets('la voiture glisse d’une position à la suivante, l’avant dans son sens', (tester) async {
      final from = off(pickup, north: -600), to = off(from, east: 60);
      await open(tester, page(driver: from));
      await tester.pump(const Duration(seconds: 4));
      map.markerUpdates = 0;
      await tester.pumpWidget(page(driver: to));
      expect(map.marker('chauffeur').position, LatLng(from.latitude, from.longitude), reason: 'no jump');
      for (var i = 0; i < 120; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final half = map.marker('chauffeur');
      expect(metresBetween(from, RidePoint(half.position.latitude, half.position.longitude)), inInclusiveRange(20, 40));
      expect(half.rotation, closeTo(90, 0.2), reason: 'already turned to the east');
      expect(half.flat, isTrue);
      expect(map.markerUpdates, inInclusiveRange(20, 40), reason: 'at most 20 drawings a second');
      await tester.pump(const Duration(seconds: 3));
      expect(map.marker('chauffeur').position, LatLng(to.latitude, to.longitude));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.binding.hasScheduledFrame, isFalse, reason: 'nothing runs once it has arrived');
      // Standing still, then a wandering GPS: the nose does not move.
      await tester.pumpWidget(page(driver: off(to, north: -2)));
      await tester.pumpAndSettle();
      expect(map.marker('chauffeur').rotation, closeTo(90, 0.2));
    });

    testWidgets('sans animations demandées, ou très loin, la voiture est posée tout de suite', (tester) async {
      final from = off(pickup, north: -600), near = off(from, east: 60), far = off(from, north: 9000);
      await open(tester, page(driver: from, still: true));
      await tester.pumpWidget(page(driver: near, still: true));
      await tester.pump();
      expect(map.marker('chauffeur').position, LatLng(near.latitude, near.longitude));
      await tester.pumpWidget(page(driver: far));
      await tester.pump();
      expect(map.marker('chauffeur').position, LatLng(far.latitude, far.longitude));
    });

    testWidgets('la carte garde la voiture et son but au-dessus du panneau, et ne bouge que s’il le faut', (tester) async {
      const free = Rect.fromLTRB(0, 0, 390, 844 - panel), centre = Offset(195, 422);
      void visible(RidePoint p) => expect(nearEdge(free, spotOnMap(p, map.moves.last, centre)), isFalse);
      final far = off(pickup, north: -1200, east: 300);
      await open(tester, page(driver: far));
      visible(far);
      visible(pickup);
      final asked = map.moves.length;
      final closer = off(pickup, north: -1000, east: 250);
      await tester.pumpWidget(page(driver: closer));
      await tester.pumpAndSettle();
      expect(map.moves, hasLength(asked), reason: 'still well in view: the map stays');
      // It takes another road and leaves the view.
      final away = off(pickup, north: 900, east: -800);
      await tester.pumpWidget(page(driver: away));
      await tester.pumpAndSettle();
      expect(map.moves, hasLength(asked + 1));
      visible(away);
      visible(pickup);
      // On board: the destination takes the pickup's place.
      await tester.pumpWidget(page(driver: pickup, aboard: true));
      await tester.pumpAndSettle();
      visible(pickup);
      visible(dropoff);
      // Nearly there: close again, never closer than the streets.
      await tester.pumpWidget(page(driver: off(dropoff, east: 8), aboard: true));
      await tester.pumpAndSettle();
      expect(map.moves.last.zoom, 17);
    });

    testWidgets('le passager bouge la carte : elle ne suit plus ; « Recentrer » la ramène', (tester) async {
      final button = find.byTooltip('Recentrer sur le taxi');
      await open(tester, page(driver: off(pickup, north: -1200)));
      expect(button, findsNothing);
      // A tap alone changes nothing.
      await tester.tapAt(const Offset(200, 200));
      await tester.pump(const Duration(seconds: 2));
      expect(button, findsNothing);
      await tester.dragFrom(const Offset(200, 200), const Offset(60, 40));
      await tester.pumpAndSettle();
      expect(button, findsOneWidget);
      final place = tester.getRect(button);
      expect(place.width, greaterThanOrEqualTo(48));
      expect(place.height, greaterThanOrEqualTo(48));
      expect(place.bottom, lessThanOrEqualTo(844 - panel), reason: 'above the panel, not under it');
      expect(place.bottom, greaterThan(844 - panel - 40));
      expect(place.right, greaterThan(390 - 40));
      // The panel shrinks with the ride: the button follows it.
      final away = off(pickup, north: 2500);
      final asked = map.moves.length;
      await tester.pumpWidget(page(driver: away, hidden: 200));
      await tester.pumpAndSettle();
      expect(tester.getRect(button).bottom, inInclusiveRange(844 - 240, 844 - 200));
      expect(map.moves, hasLength(asked), reason: 'his own view is left alone');
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(button, findsNothing);
      expect(map.moves, hasLength(asked + 1));
      expect(nearEdge(const Rect.fromLTRB(0, 0, 390, 644), spotOnMap(away, map.moves.last, const Offset(195, 422))), isFalse);
    });

    testWidgets('sous une autre page, la carte attend ; elle suit de nouveau au retour', (tester) async {
      await open(tester, page(driver: off(pickup, north: -1200)));
      final asked = map.moves.length;
      unawaited(showDialog<void>(context: tester.element(find.byType(Stack).first), builder: (_) => const SizedBox.expand()));
      await tester.pumpAndSettle();
      await tester.pumpWidget(page(driver: off(pickup, north: 2000)));
      await tester.pumpAndSettle();
      expect(map.moves, hasLength(asked));
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
      final here = off(pickup, north: 1990);
      await tester.pumpWidget(page(driver: here));
      await tester.pumpAndSettle();
      expect(map.moves, hasLength(asked + 1));
      expect(nearEdge(const Rect.fromLTRB(0, 0, 390, 844 - panel), spotOnMap(here, map.moves.last, const Offset(195, 422))), isFalse);
    });

    testWidgets('avant qu’un chauffeur ne vienne, aucun bouton', (tester) async {
      await open(tester, page());
      await tester.dragFrom(const Offset(200, 200), const Offset(60, 40));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Recentrer sur le taxi'), findsNothing);
    });

    testWidgets('navigation du chauffeur : la flèche, la carte et son sens avancent ensemble', (tester) async {
      final from = pickup, to = off(pickup, east: 60);
      await open(tester, page(driver: from, follow: true, heading: 350));
      expect(map.moves.last.bearing, 350);
      await tester.pump(const Duration(seconds: 2));
      map.steps = 0;
      await tester.pumpWidget(page(driver: to, follow: true, heading: 10));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 500));
      final arrow = map.marker('voiture');
      expect(arrow.rotation, anyOf(greaterThan(350), lessThan(10)), reason: 'through north, not all the way round');
      expect(map.moves.last.target, arrow.position);
      expect(map.moves.last.bearing, arrow.rotation);
      // The driver looks around: the map waits for the next position, then comes back.
      await tester.dragFrom(const Offset(200, 200), const Offset(60, 40));
      final held = map.steps;
      await tester.pumpAndSettle();
      expect(map.steps, held);
      expect(find.byTooltip('Recentrer sur le taxi'), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpWidget(page(driver: off(to, east: 60), follow: true, heading: 90));
      await tester.pumpAndSettle();
      expect(map.steps, greaterThan(held));
      expect(map.marker('voiture').rotation, closeTo(90, 1e-6));
      expect(map.moves.last.target, map.marker('voiture').position);
      expect(map.moves.last.zoom, closeTo(17, 0.05));
    });
  });
}
