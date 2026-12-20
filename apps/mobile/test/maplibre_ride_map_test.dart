import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show GoogleMap;
import 'package:maplibre_gl/maplibre_gl.dart' show MapLibreMap;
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
    expect(line['properties'], {'rang': 0, 'largeur': 5, 'couleur': '#0a7b34', 'opacite': 1.0});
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
  });

  test('the driver sees his clients and the possible ones, and each road report knows its report', () {
    const a = RidePoint(3.86, 11.51), b = RidePoint(3.87, 11.52);
    final people = [for (final f in mapLibrePeople(const [a], const [b])['features'] as List) (f as Map)['properties'] as Map];
    expect([for (final p in people) p['image']], ['client', 'possible']);
    final reports = [
      RoadReportView('r1', 'bouchon', a, true, 2, DateTime.utc(2026, 12, 19, 18), false),
      RoadReportView('r2', 'police', b, false, 1, DateTime.utc(2026, 12, 19, 18), true),
    ];
    final drawn = [for (final f in mapLibreRoad(reports)['features'] as List) (f as Map)['properties'] as Map];
    expect([for (final p in drawn) (p['image'], p['signalement'])], [('route-rouge', 'r1'), ('route-orange', 'r2')]);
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
