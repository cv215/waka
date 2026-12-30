import 'dart:convert';
import 'dart:io' show File;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show CameraPosition, GoogleMap, LatLng;
import 'package:maplibre_gl/maplibre_gl.dart' show MapLibreMap;
import 'package:waka_mobile/core/platform/map_sources.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/driving_view.dart';
import 'package:waka_mobile/features/rides/presentation/place_sources.dart';

/// Every map is MapLibre's on OpenFreeMap's streets (founder, 19 December 2026: « passe tout sur MapLibre »): the clients'
/// and the drivers', with no key. What it draws is checked here without a map.
void main() {
  test('a MapLibre level shows the same view as the Google level above it', () {
    expect(mapLibreZoom(15), 14);
    expect(mapLibreZoom(17.6), closeTo(16.6, 1e-9));
  });

  // MapLibre writes the longitude first, the reverse of the app: swapped, everything would be drawn in the sea.
  test('lines and marks are given longitude first, in their order and colour; a missing point draws nothing', () {
    const a = RidePoint(3.8667, 11.5167), b = RidePoint(3.9070, 11.5410);
    final lines = mapLibreLines(const [
      RidePath('route', [a, b], Color(0xFF0A7B34), 5),
      RidePath('vide', [a], Color(0xFF000000), 7),
    ]);
    final line = (lines['features'] as List).single as Map<String, dynamic>;
    expect(line['geometry'], {'type': 'LineString', 'coordinates': [[11.5167, 3.8667], [11.541, 3.907]]});
    expect(line['properties'], {'rang': 0, 'largeur': 5, 'trait': 5, 'couleur': '#0a7b34', 'opacite': 1.0});
    final mark = (mapLibreMarks({'depart': a, 'arrivee': null}, heading: 90)['features'] as List).single as Map<String, dynamic>;
    expect(mark['geometry'], {'type': 'Point', 'coordinates': [11.5167, 3.8667]});
    expect(mark['properties'], {'image': 'depart', 'cap': 90});
  });

  test('the way to the client lies over the rest of the trip; seen from behind the car the lines are wider', () {
    const a = RidePoint(3.86, 11.51), b = RidePoint(3.87, 11.52);
    final paths = [RidePath.normal(const [a, b], Colors.black), RidePath.approach(const [b, a])];
    final flat = [for (final f in mapLibreLines(paths)['features'] as List) (f as Map)['properties'] as Map];
    expect([for (final p in flat) p['rang']], [0, 2], reason: 'the blue way above, whatever its place in the list');
    final driving = [for (final f in mapLibreLines(paths, follow: true)['features'] as List) (f as Map)['properties'] as Map];
    expect([for (final p in driving) p['largeur']], [10, 11]);
    expect([for (final p in driving) p['trait']], [7, 8]);
    expect([for (final p in driving) p['contour']], [12, 13]);
  });

  test('the driver sees his clients and the possible ones, and each road report knows its report', () {
    const a = RidePoint(3.86, 11.51), b = RidePoint(3.87, 11.52);
    final people = [for (final f in mapLibrePeople(const [a], const [b])['features'] as List) (f as Map)['properties'] as Map];
    expect([for (final p in people) p['image']], ['client', 'possible']);
    final reports = [
      RoadReportView('r1', 'traffic', a, true, 2, DateTime.utc(2026, 12, 19, 18), false),
      RoadReportView('r2', 'check', b, false, 1, DateTime.utc(2026, 12, 19, 18), true),
    ];
    final drawn = [for (final f in mapLibreRoad(reports)['features'] as List) (f as Map)['properties'] as Map];
    expect([for (final p in drawn) (p['image'], p['signalement'])], [('route-traffic', 'r1'), ('route-check-attention', 'r2')],
        reason: 'the kind of problem first, and whether it is confirmed');
  });

  test('the driver’s own arrow while he looks around, nothing of the passenger’s car', () {
    const a = RidePoint(3.86, 11.51);
    final drawn = (mapLibreCar(a, 45, null, picture: 'fleche')['features'] as List).single as Map;
    expect((drawn['properties'] as Map)['image'], 'fleche');
    expect((drawn['properties'] as Map)['cap'], 45);
  });

  test('the sources stay above « Urgence » during a ride', () {
    expect(mapLibreNameRoom(riding: false), 8);
    expect(mapLibreNameRoom(riding: true), greaterThan(50));
  });

  // Demo of 20 December 2026: a priced trip framed above the panel, its destination under the white strip of the sources,
  // spread out until the map is first dragged.
  test('a framed trip stays above the spread-out sources, not only above the panel', () {
    const size = Size(390, 797);
    // The panel hides the bottom 335; the sources sit 8 above it and stand 44 high.
    expect(mapLibreFree(size, top: 0, covered: 335, sourcesTop: 335 + 8 + 44), const Rect.fromLTRB(0, 0, 390, 797 - 387));
    // No strip (a phone's map shows a small button inside its margins): the panel alone.
    expect(mapLibreFree(size, top: 0, covered: 335, sourcesTop: 0), const Rect.fromLTRB(0, 0, 390, 797 - 335));
    // Always a strip to frame in, under the top of the screen.
    expect(mapLibreFree(size, top: 40, covered: 790, sourcesTop: 0).height, 120);
  });

  test('in navigation the car sits lower than the middle: the camera looks ahead of it, closer with MapLibre’s view', () {
    const car = RidePoint(3.8667, 11.5167);
    final google = lookAhead(car, below: 100, height: 600, zoom: 17.6, tilt: 55, heading: 0);
    final ours = lookAhead(car, below: 100, height: 600, zoom: 17.6, tilt: 55, heading: 0, away: mapLibreCameraAway);
    expect(google.latitude, greaterThan(car.latitude), reason: 'north of the car when it goes north');
    expect(ours.latitude, greaterThan(car.latitude));
    expect(ours.latitude, isNot(closeTo(google.latitude, 1e-9)));
    final east = lookAhead(car, below: 100, height: 600, zoom: 17.6, tilt: 55, heading: 90, away: mapLibreCameraAway);
    expect(east.longitude, greaterThan(car.longitude));
    expect(east.latitude, closeTo(car.latitude, 1e-9));
  });

  // Founder, 20 December 2026 (« qu'elle soit en 3D »): our map leans everywhere, north at the top, so its
  // raised buildings show; Google's map is not touched.
  test('our map leans on one place, on the city and on a trip, north at the top; Google’s stays flat', () {
    const place = RidePoint(3.8667, 11.5167);
    // The driver waiting for a ride: his arrow in the middle of what his panel leaves, never under it.
    const phone = Size(320, 568);
    for (final panel in [210.0, 330.0]) {
      final free = Rect.fromLTRB(0, 24, phone.width, phone.height - panel);
      final own = mapLibreOwnCamera(place, free: free, size: phone);
      final spot = spotOnLeaningMap(place, own, phone.center(Offset.zero), height: phone.height);
      expect((spot - free.center).distance, lessThan(2), reason: 'panel $panel');
      expect(own.zoom, mapLibrePlaceCamera(place).zoom);
      expect(own.tilt, mapLibrePlaceCamera(place).tilt);
    }
    final close = mapLibrePlaceCamera(place);
    expect(close.tilt, mapLibreTilt);
    expect(close.bearing, 0, reason: 'north at the top, as before');
    expect(close.zoom, placeCamera(place).zoom);
    expect(mapLibreCityCamera.tilt, mapLibreTilt);
    expect(mapLibreTilt, inInclusiveRange(45, 60), reason: 'MapLibre leans 60 degrees at most');
    expect(mapLibreTripTilt, inInclusiveRange(30, mapLibreTilt));
    expect(placeCamera(place).tilt, 0, reason: 'Google’s map is unchanged');
  });

  test('a spot on a leaning map: the flat spot when flat, where the navigation sums put the car when leaning', () {
    const car = RidePoint(3.8667, 11.5167), centre = Offset(195, 300);
    const flat = CameraPosition(target: LatLng(3.87, 11.52), zoom: 16);
    expect(spotOnLeaningMap(car, flat, centre, height: 600), spotOnMap(car, flat, centre));
    // The navigation puts the car 100 under the middle of a 600 high map leaning 55 degrees: it is drawn there.
    final target = lookAhead(car, below: 100, height: 600, zoom: 17.6, tilt: 55, heading: 0, away: mapLibreCameraAway);
    final spot = spotOnLeaningMap(car, CameraPosition(target: target, zoom: 17.6, tilt: 55), centre, height: 600);
    expect(spot.dy - centre.dy, closeTo(100, 0.5));
    expect(spot.dx, closeTo(centre.dx, 0.5));
    // The far side shrinks: a step north is drawn shorter than the same step south.
    const north = RidePoint(3.8687, 11.5167), south = RidePoint(3.8647, 11.5167);
    final leaning = CameraPosition(target: const LatLng(3.8667, 11.5167), zoom: 16, tilt: 55);
    final up = centre.dy - spotOnLeaningMap(north, leaning, centre, height: 600).dy;
    final down = spotOnLeaningMap(south, leaning, centre, height: 600).dy - centre.dy;
    expect(up, lessThan(down));
  });

  test('a whole trip on the leaning map: both ends and every point in the free part, filling it', () {
    const height = 797.0, centre = Offset(195, height / 2);
    // Under the top of the screen, above the panel and the sources.
    const free = Rect.fromLTRB(0, 47, 390, 410);
    const trips = [
      [RidePoint(3.8612, 11.5172), RidePoint(3.8640, 11.5160), RidePoint(3.8702, 11.5156), RidePoint(3.8728, 11.5163)],
      [RidePoint(3.8728, 11.5163), RidePoint(3.8612, 11.5172)],
      [RidePoint(3.8667, 11.49), RidePoint(3.8667, 11.54)],
      [RidePoint(3.8352, 11.5262), RidePoint(3.8612, 11.5172), RidePoint(3.8941, 11.5089)],
    ];
    for (final trip in trips) {
      final camera = cameraOnLeaning(trip, free: free, centre: centre, height: height, room: 0.85);
      expect(camera.tilt, mapLibreTripTilt);
      expect(camera.bearing, 0);
      final spots = [for (final p in trip) spotOnLeaningMap(p, camera, centre, height: height)];
      for (final (i, spot) in spots.indexed) {
        expect(free.contains(spot), isTrue, reason: '${trip[i]} of $trip is out of the free part: $spot');
      }
      final box = spots.skip(1).fold(spots.first & Size.zero, (b, s) => b.expandToInclude(s & Size.zero));
      expect(math.max(box.width / free.width, box.height / free.height), greaterThan(0.8), reason: 'not too far: $trip');
    }
    // Two points side by side: never closer than one place.
    final close = cameraOnLeaning(const [RidePoint(3.8667, 11.5167), RidePoint(3.8668, 11.5168)], free: free, centre: centre,
        height: height);
    expect(close.zoom, lessThanOrEqualTo(placeCamera(const RidePoint(3.8667, 11.5167)).zoom));
  });

  test('the buildings rise from zoom 14.25 to their own height, in the founder’s greys, lit, day and night', () {
    for (final night in [false, true]) {
      final paint = mapLibreBuildingsPaint(night: night);
      expect(paint['fill-extrusion-height'],
          ['interpolate', ['linear'], ['zoom'], 14.25, 0, 15.75, ['to-number', ['get', 'render_height'], 6]]);
      expect(paint['fill-extrusion-base'],
          ['interpolate', ['linear'], ['zoom'], 14.25, 0, 15.75, ['to-number', ['get', 'render_min_height'], 0]]);
      expect(paint['fill-extrusion-vertical-gradient'], isTrue);
      expect(paint['fill-extrusion-opacity'], inInclusiveRange(0.85, 1));
    }
    expect(mapLibreBuildingsPaint(night: true)['fill-extrusion-color'],
        isNot(mapLibreBuildingsPaint(night: false)['fill-extrusion-color']));
    expect(mapLibreBuildingsFrom, 14.25);
    expect(mapLibreBuildingsFilter, ['!=', ['get', 'hide_3d'], true], reason: 'a building part drawn once');
  });

  // Founder, 20 December 2026: « faut enlever cette écriture ». OpenStreetMap's rules let the sources fold after five
  // seconds or at the first touch, so long as the « i » button stays.
  test('the sources fold into their button five seconds after the opening; a phone has only the button', () {
    expect(mapSourcesShown, const Duration(seconds: 5));
    expect(foldMapSources(), isTrue, reason: 'nothing to fold on a phone');
  });

  test('our places come from our own server only, the main ones first, in OpenFreeMap’s letters, a colour for each kind', () {
    final source = placesSource(Uri.parse('https://ouimoon.com'));
    expect(source['tiles'], ['https://ouimoon.com/api/v1/public/map-places/{z}/{x}/{y}']);
    expect(source['attribution'], contains('Foursquare'));
    final layout = mapLibrePlacesLayout();
    expect(layout['symbol-sort-key'], ['-', 0, ['get', 'rang']]);
    expect(layout['text-font'], ['Noto Sans Regular'], reason: 'the only letters OpenFreeMap serves');
    expect(placeKinds.keys, containsAll(['sante', 'pharmacie', 'ecole', 'marche', 'station', 'banque', 'culte', 'hotel',
      'resto', 'transport', 'carrefour', 'etat', 'loisir', 'commerce', 'lieu']));
    expect(mapLibrePlacesPaint(night: true)['text-color'], isNot(mapLibrePlacesPaint(night: false)['text-color']));
    expect(mapLibrePlacesPaint(night: false).keys.where((k) => k.contains('emissive')), isEmpty, reason: 'Mapbox only');
  });

  test('our places follow the moment: all on the map alone, the landmarks with a trip, none while driving', () {
    expect(placesShownFor(driving: false, trip: false), PlacesShown.all);
    expect(placesShownFor(driving: false, trip: true), PlacesShown.landmarks);
    expect(placesShownFor(driving: true, trip: true), PlacesShown.none, reason: 'the driver sees the road, not the shops');
    expect(mapLibrePlacesFilter(PlacesShown.all), isNull);
    expect(mapLibrePlacesFilter(PlacesShown.none), isNull, reason: 'the layer is hidden without an invalid GL JS property filter');
    expect(mapLibrePlacesFilter(PlacesShown.landmarks), ['>=', ['to-number', ['get', 'rang']], 60]);
    expect(landmarkWeight, lessThanOrEqualTo(66), reason: 'hospitals, markets, stations and universities stay');
  });

  test('the streets come from OpenFreeMap, in greys, and MapLibre from our own site', () {
    expect(ouimoonMapDay, 'assets/carte/ouimoon-jour.json', reason: 'carried by the app: « assets/ » is how MapLibre reads it');
    expect(ouimoonMapNight, 'assets/carte/ouimoon-nuit.json');
    expect(mapLibreJs.scriptUrl, './maplibre/maplibre-gl.mjs', reason: 'a path without « ./ » is refused by the browser');
  });

  // Founder, 20 December 2026: the streets, the water and the buildings of his own map (far easier to read at night), on
  // OpenFreeMap's tiles; the emoji of our places stay. Read as the app reads them, from its own assets.
  for (final (style, name) in [(ouimoonMapDay, 'Ouimoon jour'), (ouimoonMapNight, 'Ouimoon nuit')]) {
    test('$name: OpenFreeMap’s tiles, letters and credits, the founder’s streets, room for our own layers', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final json = jsonDecode(await rootBundle.loadString(style)) as Map<String, dynamic>;
      expect(json['version'], 8);
      expect(json['name'], name);
      // The credits (OpenFreeMap, OpenMapTiles, OpenStreetMap) come with OpenFreeMap's own description of its tiles.
      expect((json['sources'] as Map)['openmaptiles'], {'type': 'vector', 'url': 'https://tiles.openfreemap.org/planet'});
      expect(json['glyphs'], startsWith('https://tiles.openfreemap.org/fonts/'));
      expect(json['sprite'], startsWith('https://tiles.openfreemap.org/sprites/'));
      final text = jsonEncode(json);
      expect(RegExp(r'https?://([^/"]+)').allMatches(text).map((m) => m.group(1)).toSet(), {'tiles.openfreemap.org'},
          reason: 'no other server, no key');
      expect(text.toLowerCase(), isNot(contains('ouimoonmap')));
      final layers = [for (final layer in json['layers'] as List) layer as Map<String, dynamic>];
      final ids = [for (final layer in layers) layer['id'] as String];
      expect(ids.toSet().length, ids.length);
      expect(ids.where((id) => id.startsWith('ouimoon-')), isEmpty, reason: 'our places, buildings, lines and car add their own');
      expect(ids, containsAll(['eau', 'rivieres', 'rues-bord', 'rues', 'boulevards', 'empreintes']));
      // The founder's light, which shades our raised buildings.
      expect((json['light'] as Map).keys.toSet(), {'anchor', 'color', 'intensity', 'position'});
      expect((json['light'] as Map)['anchor'], 'viewport');
      // Our places are written in Noto Sans Regular: the style's letters must have it.
      expect(text, contains('"Noto Sans Regular"'));
      expect([for (final layer in layers) if (layer['type'] == 'symbol') (layer['layout'] as Map?)?['text-font']].whereType<List>()
          .expand((fonts) => fonts).toSet().difference({'Noto Sans Regular', 'Noto Sans Bold', 'Noto Sans Italic'}), isEmpty);
    });
  }

  test('at night the streets stand out from the ground, which OpenFreeMap’s dark map did not', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final layers = (jsonDecode(await rootBundle.loadString(ouimoonMapNight)) as Map)['layers'] as List;
    String paint(String id, String key) => ((layers.firstWhere((l) => (l as Map)['id'] == id) as Map)['paint'] as Map)[key] as String;
    final ground = _colour(paint('background', 'background-color'));
    expect(_contrast(_colour(paint('rues', 'line-color')), ground), greaterThan(2.5));
    expect(_contrast(_colour(paint('boulevards', 'line-color')), ground), greaterThan(5));
  });

  testWidgets('our own places name their sources, Google’s do not', (tester) async {
    const ours = PlaceSuggestion('ouimoon-osmn401736801', 'Akwa', 'Douala'), google = PlaceSuggestion('ChIJ-exemple-12', 'Akwa', 'Douala');
    expect(PlaceSources.due(const []), isFalse);
    expect(PlaceSources.due(const [google]), isFalse);
    expect(PlaceSources.due(const [google, ours]), isTrue);
    // The French State's addresses of the Nord (IGN, open licence) are named too.
    expect(PlaceSources.due(const [PlaceSuggestion('fr_50637117_3070894', 'Gare Lille Flandres', 'Lille 59000')]), isTrue);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: PlaceSources())));
    expect(find.textContaining('OpenStreetMap'), findsOneWidget);
    expect(find.textContaining('IGN, Base Adresse Nationale'), findsOneWidget);
  });

  testWidgets('clients and drivers get MapLibre’s map, never Google’s', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(
        builder: (context) => ouimoonRideMap(context, yaoundeCentre, null, (_) {})))));
    expect(find.byType(MapLibreMap), findsOneWidget);
    expect(find.byType(GoogleMap), findsNothing);
  });

  // Founder's iPhone, 30 December 2026 (« retire ce truc qui s'affiche »): the sources opened as a white box over the
  // panel « Enregistrer comme Maison » and hid its second row, a touch on the panel having gone through to the « i ».
  testWidgets('a panel over the map hides the sources and keeps the touches off the map; both come back after it', (tester) async {
    late BuildContext page;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (context) {
      page = context;
      return ouimoonRideMap(context, yaoundeCentre, null, (_) {});
    }))));
    expect(mapSourcesCovered, isFalse);
    showModalBottomSheet<void>(context: page, builder: (_) => const SizedBox(height: 200, child: Text('Odza')));
    await tester.pumpAndSettle();
    expect(find.text('Odza'), findsOneWidget);
    expect(mapSourcesCovered, isTrue);
    Navigator.of(page).pop();
    await tester.pumpAndSettle();
    expect(mapSourcesCovered, isFalse);
    showDialog<void>(context: page, builder: (_) => const AlertDialog(title: Text('Fermer ?')));
    await tester.pumpAndSettle();
    expect(mapSourcesCovered, isTrue, reason: 'a window in the middle of the screen covers it too');
    await tester.pumpWidget(const SizedBox());
    expect(mapSourcesCovered, isFalse, reason: 'the map is gone: nothing is held back for the next one');
  });

  testWidgets('a map on a page above another map keeps its own sources', (tester) async {
    late BuildContext page;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (context) {
      page = context;
      return ouimoonRideMap(context, yaoundeCentre, null, (_) {});
    }))));
    Navigator.of(page).push(MaterialPageRoute<void>(builder: (context) =>
        Scaffold(body: ouimoonRideMap(context, yaoundeCentre, null, (_) {}))));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(mapSourcesCovered, isFalse);
    Navigator.of(page).pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(mapSourcesCovered, isFalse);
  });

  test('in a browser the map is a layer of its own: nothing it writes rises over the app’s panels, on Safari either', () {
    final page = File('web/index.html').readAsStringSync();
    expect(page, contains('.maplibregl-map { position: relative; z-index: 0; isolation: isolate; }'),
        reason: 'on the map itself: its frame is an inline element, of which Safari may not make a layer');
    expect(page, contains('html[data-ouimoon-carte-couverte] .maplibregl-map, html[data-ouimoon-carte-couverte] .maplibregl-map * { pointer-events: none !important; }'));
    expect(page, contains('html[data-ouimoon-carte-couverte] .maplibregl-ctrl-attrib { visibility: hidden; }'));
  });
}

/// A colour of a style: « #rrggbb » or « rgb(r, g, b) ».
Color _colour(String written) {
  final hex = RegExp(r'^#([0-9a-fA-F]{6})$').firstMatch(written);
  if (hex != null) return Color(0xFF000000 | int.parse(hex.group(1)!, radix: 16));
  final rgb = RegExp(r'^rgb\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*\)$').firstMatch(written)!;
  return Color.fromARGB(255, int.parse(rgb.group(1)!), int.parse(rgb.group(2)!), int.parse(rgb.group(3)!));
}

/// The contrast of two colours, as the accessibility rules count it (1 to 21).
double _contrast(Color a, Color b) {
  final (light, dark) = (math.max(a.computeLuminance(), b.computeLuminance()), math.min(a.computeLuminance(), b.computeLuminance()));
  return (light + 0.05) / (dark + 0.05);
}
