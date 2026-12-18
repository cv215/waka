import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show GoogleMap, LatLng;
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' show MapWidget;
import 'package:waka_mobile/core/platform/mapbox_token.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/place_sources.dart';

/// The choice between the two maps. Without a Mapbox token (the live app, and these tests) nothing changes: Google's map
/// stays, for the clients as for the drivers.
void main() {
  test('a Mapbox level shows the same view as the Google level above it', () {
    expect(mapboxZoom(15), 14);
    expect(mapboxZoom(17), 16);
  });

  // Mapbox writes the longitude first, the reverse of the app: swapped, everything would be drawn in the sea.
  test('lines and marks are given longitude first, in their order and colour; a missing point draws nothing', () {
    const a = RidePoint(3.8667, 11.5167), b = RidePoint(3.9070, 11.5410);
    final lines = jsonDecode(mapboxLines(const [
      RidePath('route', [a, b], Color(0xFF0A7B34), 5),
      RidePath('vide', [a], Color(0xFF000000), 7),
    ])) as Map<String, dynamic>;
    final line = (lines['features'] as List).single as Map<String, dynamic>;
    expect(line['geometry'], {'type': 'LineString', 'coordinates': [[11.5167, 3.8667], [11.541, 3.907]]});
    expect(line['properties'], {'rang': 0, 'largeur': 5, 'couleur': '#0a7b34', 'opacite': 1.0});
    final marks = jsonDecode(mapboxMarks({'depart': a, 'arrivee': null}, heading: 90)) as Map<String, dynamic>;
    final mark = (marks['features'] as List).single as Map<String, dynamic>;
    expect(mark['geometry'], {'type': 'Point', 'coordinates': [11.5167, 3.8667]});
    expect(mark['properties'], {'image': 'depart', 'cap': 90});
  });

  test('Mapbox’s name stays above « Urgence » during a ride', () {
    expect(mapboxNameRoom(riding: false), 8);
    expect(mapboxNameRoom(riding: true), greaterThan(50));
  });

  test('our places come from our own server only, the main ones first, with a colour for each kind by day and by night', () {
    final source = placesSource(Uri.parse('https://ouimoon.com'));
    expect(source['tiles'], ['https://ouimoon.com/api/v1/public/map-places/{z}/{x}/{y}']);
    expect(source['attribution'], contains('OpenStreetMap'));
    final layer = jsonDecode(jsonEncode(placesNames(night: false))) as Map<String, dynamic>;
    expect((layer['layout'] as Map)['symbol-sort-key'], ['-', 0, ['get', 'rang']]);
    // The kinds the list uses (tools/lieux/construire.py), each with its drawing.
    expect(placeKinds.keys, containsAll(['sante', 'pharmacie', 'ecole', 'marche', 'station', 'banque', 'culte', 'hotel',
      'resto', 'transport', 'carrefour', 'etat', 'loisir', 'commerce', 'lieu']));
    expect(placesPaint(night: true)['text-color'], isNot(placesPaint(night: false)['text-color']));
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

  testWidgets('without a Mapbox token the clients keep Google', (tester) async {
    expect(mapboxToken, isEmpty);
    expect(clientsSeeMapbox, isFalse);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(
        builder: (context) => clientRideMap(context, yaoundeCentre, null, (_) {})))));
    expect(find.byType(MapWidget), findsNothing);
    expect(find.byType(GoogleMap), findsOneWidget);
  });

  testWidgets('Google’s map draws the same yellow line, from the car only', (tester) async {
    const start = RidePoint(3.8800, 11.5167), car = RidePoint(3.8750, 11.5167), client = RidePoint(3.8667, 11.5167);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(
        builder: (context) => clientRideMap(context, client, null, (_) {}, driver: car, paths: [RidePath.coming(const [start, client])])))));
    final lines = tester.widget<GoogleMap>(find.byType(GoogleMap)).polylines.toList();
    expect([for (final l in lines) l.color], [RidePath.yellowEdge, RidePath.yellow], reason: 'its black edge under it, never the whole road');
    for (final line in lines) {
      expect(line.points.first, const LatLng(3.8750, 11.5167));
      expect(line.points.last, const LatLng(3.8667, 11.5167));
    }
    expect(lines.last.zIndex, greaterThan(lines.first.zIndex));
  });
}
