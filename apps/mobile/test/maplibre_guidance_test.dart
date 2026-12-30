import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart' show MapLibreMap;
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/driving_view.dart';

const _car = RidePoint(3.8667, 11.5167);
const _road = [_car, RidePoint(3.8712, 11.5181)];

List<Map<String, dynamic>> _lines(List<RidePath> paths, {bool follow = true, bool night = false}) {
  final shapes = mapLibreLines(paths, follow: follow, night: night);
  return [for (final item in shapes['features'] as List) (item as Map)['properties'] as Map<String, dynamic>];
}

void main() {
  test('search and offer previews face the first street, clear the panel and can frame the full route', () {
    const east = RidePoint(3.8667, 11.5177), driver = RidePoint(3.8652, 11.5158);
    final road = [_car, _car, east, _road.last];
    for (final (size, bottom) in [(const Size(320, 568), 393.0), (const Size(390, 844), 290.0)]) {
      final centre = size.center(Offset.zero);
      for (final flat in [false, true]) {
        final close = mapLibrePreviewCamera(pickup: _car, destination: road.last, road: road, size: size,
            safe: EdgeInsets.zero, bottom: bottom, overview: false, flat: flat, driver: driver);
        expect(close.bearing, closeTo(90, 0.1));
        expect(close.tilt, flat ? 0 : drivingTilt);
        expect(mapLibreZoom(close.zoom), greaterThan(15.75));
        final pickup = spotOnLeaningMap(_car, close, centre, height: size.height);
        expect(pickup.dx, closeTo(centre.dx, 0.5));
        expect(pickup.dy, inInclusiveRange(64, size.height - bottom - 44));
        expect(spotOnLeaningMap(east, close, centre, height: size.height).dy, lessThan(pickup.dy));
        final all = mapLibrePreviewCamera(pickup: _car, destination: road.last, road: road, size: size,
            safe: EdgeInsets.zero, bottom: bottom, overview: true, flat: flat, driver: driver);
        for (final point in [driver, ...road]) {
          final spot = spotOnLeaningMap(point, all, centre, height: size.height);
          expect(spot.dy, inInclusiveRange(64, size.height - bottom - 44));
          expect(spot.dx, inInclusiveRange(84, size.width - 68));
        }
      }
    }
  });

  test('only the previewed offer turns blue, the other routes keep their normal colours', () {
    final selected = RidePath.client(_road), second = RidePath.client(_road.reversed.toList());
    for (final night in [false, true]) {
      final shapes = mapLibreLines([selected, second], preview: selected, night: night);
      final lines = [for (final item in shapes['features'] as List) (item as Map)['properties'] as Map];
      expect(lines.first['couleur'], night ? '#4b91ff' : '#145edf');
      expect(lines.first['bord'], night ? '#111215' : '#ffffff');
      expect(lines.last['couleur'], '#f28c28');
      expect(lines.last.containsKey('bord'), isFalse);
    }
  });

  testWidgets('a preview has its own controls, remembers 2D on refresh and never creates a car', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    Widget show(bool active) => MaterialApp(home: Scaffold(body: RidePreview3D(
        active: active, bottom: 393, child: Builder(builder: (context) => ouimoonRideMap(
            context, _car, _road.last, (_) {}, paths: [RidePath.trip(_road, aboard: false, black: Colors.black)])))));
    await tester.pumpWidget(show(true));
    final camera = tester.widget<MapLibreMap>(find.byType(MapLibreMap)).initialCameraPosition!;
    expect(camera.tilt, drivingTilt);
    expect(camera.zoom, greaterThan(15.75));
    final mode = tester.getRect(find.widgetWithText(IconButton, '2D'));
    final overview = tester.getRect(find.widgetWithIcon(IconButton, Icons.map_outlined));
    final night = tester.getRect(find.widgetWithIcon(IconButton, Icons.dark_mode_outlined));
    expect(mode.overlaps(overview), isFalse);
    expect(overview.overlaps(night), isFalse);
    expect(overview.bottom, lessThanOrEqualTo(175 - 44));
    await tester.tap(find.text('2D'));
    await tester.pumpWidget(show(true));
    expect(find.text('3D'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.map_outlined));
    await tester.pump();
    expect(find.byIcon(Icons.my_location), findsOneWidget);
    await tester.tap(find.byIcon(Icons.my_location));
    await tester.pump();
    expect(find.byIcon(Icons.map_outlined), findsOneWidget);
    await tester.pumpWidget(show(false));
    expect(find.text('3D'), findsNothing);
    expect(find.text('2D'), findsNothing);
    expect(find.byIcon(Icons.map_outlined), findsNothing);
  });

  testWidgets('a restored search without real coordinates only shows the city and map controls', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: RidePreview3D(active: true, bottom: 220,
        child: Builder(builder: (context) => ouimoonRideMap(context, null, null, (_) {}))))));
    final camera = tester.widget<MapLibreMap>(find.byType(MapLibreMap)).initialCameraPosition!;
    expect(camera.tilt, drivingTilt);
    expect(camera.bearing, 0);
    expect(find.byIcon(Icons.map_outlined), findsNothing);
    expect(find.byIcon(Icons.my_location), findsOneWidget);
    expect(find.text('2D'), findsOneWidget);
  });

  test('both perspectives anchor the actual GPS point under the arrow at every bearing and screen height', () {
    for (final (height, covered, top, anchor) in [
      (568.0, 393.0, 0.0, 87.5),  // 175 px above the passenger sheet
      (568.0, 373.0, 20.0, 111.0),
      (256.0, 0.0, 0.0, 172.0),
      (480.0, 0.0, 0.0, 480 * drivingAnchor),
      (844.0, 194.0, 0.0, 650 * drivingAnchor),
    ]) {
      for (final flat in [false, true]) {
        for (final heading in [0.0, 45.0, 90.0, 180.0, 270.0, 359.0]) {
          final view = mapLibreGuidanceCamera(_car, height: height, heading: heading,
              flat: flat, covered: covered, top: top);
          expect(view.tilt, flat ? 0 : drivingTilt);
          expect(view.bearing, heading);
          final car = spotOnLeaningMap(_car, view, Offset(195, height / 2), height: height);
          expect(car.dx, closeTo(195, 0.5));
          expect(car.dy, closeTo(anchor, 0.5));
        }
      }
    }
    final waiting = mapLibreGuidanceCamera(_car, height: 0, heading: 0, flat: false);
    expect(waiting.target.latitude, _car.latitude);
    expect(waiting.target.longitude, _car.longitude);
  });

  test('driver guidance reverses the line and casing at night and leaves other offers untouched', () {
    final paths = [
      RidePath.normal(_road, Colors.black),
      RidePath.combined(_road, Colors.black),
      RidePath.approach(_road),
      RidePath.nearby(_road),
      RidePath.client(_road),
    ];
    for (final night in [false, true]) {
      final lines = _lines(paths, night: night);
      for (final line in lines.take(2)) {
        expect(line['couleur'], night ? '#ffffff' : '#090909');
        expect(line['bord'], night ? '#111215' : '#ffffff');
      }
      expect(lines[2]['couleur'], night ? '#4b91ff' : '#145edf', reason: 'the active pickup stays blue');
      expect(lines[2]['bord'], night ? '#111215' : '#ffffff');
      expect(lines.skip(3).toList(), _lines(paths, follow: false).skip(3).toList());
    }
  });

  test('passenger guidance is blue on both legs, the quote and waiting map keep their own drawings', () {
    final quote = RidePath.trip(_road, aboard: false, black: Colors.black);
    final legs = [RidePath.coming(_road), RidePath.trip(_road, aboard: true, black: Colors.black)];
    for (final night in [false, true]) {
      final lines = _lines(legs, night: night);
      expect(lines, hasLength(2));
      for (final line in lines) {
        expect(line['couleur'], night ? '#4b91ff' : '#145edf');
        expect(line['bord'], night ? '#111215' : '#ffffff');
      }
      final price = _lines([quote, legs.first], follow: false, night: night).single;
      expect(price['couleur'], '#1f6feb');
      expect(price.containsKey('bord'), isFalse);
    }
  });

  test('charcoal roofs only during guidance, with actual building heights', () {
    final buildings = mapLibreBuildingsPaint(night: false, guiding: true);
    final regular = mapLibreBuildingsPaint(night: false);
    expect(buildings['fill-extrusion-color'], contains('#5a5d60'));
    expect(regular['fill-extrusion-color'], isNot(contains('#5a5d60')));
    expect(buildings['fill-extrusion-height'], regular['fill-extrusion-height']);
    expect(buildings['fill-extrusion-base'], regular['fill-extrusion-base']);
  });

  test('quote labels avoid the two markers, each other, the top buttons and the bottom panel', () {
    const free = Rect.fromLTRB(8, 64, 312, 280);
    for (final (a, b) in [
      (const Offset(24, 75), const Offset(290, 255)),
      (const Offset(135, 162), const Offset(140, 171)),
      (const Offset(160, 247), const Offset(160, 84)),
    ]) {
      final (start, end) = mapLibreLabelRects(a, b, free);
      expect(start, isNotNull);
      expect(end, isNotNull);
      expect(start!.overlaps(end!), isFalse);
      for (final box in [start, end]) {
        expect(free.intersect(box), box);
        expect(box.overlaps(Rect.fromCircle(center: a, radius: 15)), isFalse);
        expect(box.overlaps(Rect.fromCircle(center: b, radius: 15)), isFalse);
      }
    }
    expect(mapLibreLabelRects(const Offset(30, 30), const Offset(55, 60), Rect.zero), (null, null));
  });

  testWidgets('on a 320 × 568 phone the perspective button clears both control rows in 175 px', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final held = ValueNotifier(false);
    addTearDown(held.dispose);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DrivingView(
        inset: const EdgeInsets.only(bottom: 393), held: held,
        child: Builder(builder: (context) => ouimoonRideMap(context, _car, _road.last, (_) {},
            driver: _car, follow: true, heading: 45))))));
    final rect = tester.getRect(find.widgetWithText(IconButton, '2D'));
    expect(rect.top, greaterThan(58));
    expect(rect.bottom, lessThan(175 - 58));
    expect(rect.left, greaterThan(160 + 26));
  });

  testWidgets('the perspective control is available only during guidance and clears the lower bar', (tester) async {
    final held = ValueNotifier(false);
    addTearDown(held.dispose);
    Widget show(bool follow) => MaterialApp(home: Scaffold(body: DrivingView(
        inset: const EdgeInsets.only(bottom: 155), held: held,
        child: Builder(builder: (context) => ouimoonRideMap(context, _car, _road.last, (_) {},
            driver: _car, follow: follow, heading: 45)))));
    await tester.pumpWidget(show(true));
    final button = find.text('2D');
    expect(button, findsOneWidget);
    expect(tester.getBottomLeft(button).dy, lessThan(tester.getSize(find.byType(Scaffold)).height - 155 - mapLibreThumbRoom));
    await tester.tap(button);
    await tester.pump();
    expect(find.text('3D'), findsOneWidget);
    await tester.pumpWidget(show(false));
    expect(find.text('3D'), findsNothing);
    expect(find.text('2D'), findsNothing);
    await tester.pumpWidget(show(true));
    expect(find.text('2D'), findsOneWidget);
  });
}
