import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/road_reports.dart' show metresBetween;
import 'package:waka_mobile/features/rides/presentation/way_left.dart';

/// Founder, 17 December 2026: the yellow line between the driver and his client, gone behind the car as it comes closer.
void main() {
  // A street going south, then one going east: about 1.1 km each.
  const start = RidePoint(4.06, 9.74), corner = RidePoint(4.05, 9.74), client = RidePoint(4.05, 9.75);
  double length(List<RidePoint> line) => [for (var i = 1; i < line.length; i++) metresBetween(line[i - 1], line[i])].fold(0.0, (a, b) => a + b);

  test('the line starts at the car, ends at the client, and only gets shorter', () {
    final way = WayLeft(const [start, corner, client]);
    var before = double.infinity;
    for (var i = 0; i <= 20; i++) {
      final car = i <= 10 ? RidePoint(4.06 - i * 0.001, 9.74) : RidePoint(4.05, 9.74 + (i - 10) * 0.001);
      final left = way.from(car)!, now = length(left);
      expect(left.first, car);
      expect(left.last, client);
      expect(now, lessThan(before));
      before = now;
    }
    expect(before, lessThan(1), reason: 'he is there: nothing left');
  });

  test('past a corner the line does not go back to it', () {
    final left = WayLeft(const [start, corner, client]).from(const RidePoint(4.05, 9.74005))!;
    expect(left.skip(1).every((p) => p.longitude >= 9.74005 - 1e-9), isTrue);
  });

  test('a few metres beside the street, the line still starts at the car', () {
    final left = WayLeft(const [start, corner, client]).from(const RidePoint(4.055, 9.7402))!;
    expect(left.first, const RidePoint(4.055, 9.7402));
    expect(length(left), closeTo(1111 * 1.5, 40));
  });

  test('a road that passes twice by the same street is not cut short, and what is behind never comes back', () {
    const back = [start, corner, RidePoint(4.05, 9.7401), RidePoint(4.06, 9.7401), RidePoint(4.06, 9.75)];
    final way = WayLeft(back);
    expect(length(way.from(const RidePoint(4.055, 9.74))!), greaterThan(2500), reason: 'still on the first pass');
    expect(way.from(const RidePoint(4.05, 9.7401)), isNotNull);
    expect(length(way.from(const RidePoint(4.055, 9.7401))!), lessThan(1700), reason: 'on the way back');
    expect(length(way.from(const RidePoint(4.055, 9.74))!), lessThan(1800), reason: 'the first pass is gone');
  });

  test('a car that took another road has no line until the server gives a new one', () {
    final way = WayLeft(const [start, corner, client]);
    expect(way.from(const RidePoint(4.055, 9.745)), isNull);
    expect(way.from(const RidePoint(4.055, 9.74)), isNotNull, reason: 'back on it');
    expect(WayLeft(const [start]).from(start), isNull);
  });

  test('on the map: a yellow line edged in black, longitude first, with the car; nothing without a car', () {
    final drawn = (jsonDecode(mapboxCar(start, 180, const [start, client])) as Map<String, dynamic>)['features'] as List;
    expect([for (final f in drawn) f['geometry']['type']], ['LineString', 'LineString', 'Point']);
    expect([for (final f in drawn.take(2)) f['properties']['couleur']], ['#1a1a1a', '#ffc400']);
    expect(drawn[0]['properties']['largeur'], greaterThan(drawn[1]['properties']['largeur'] as int));
    expect(drawn[1]['geometry']['coordinates'], [[9.74, 4.06], [9.75, 4.05]]);
    expect((jsonDecode(mapboxCar(null, 0, const [start, client])) as Map)['features'], isEmpty);
    expect(((jsonDecode(mapboxCar(start, 0, null)) as Map)['features'] as List), hasLength(1));
    expect((jsonDecode(mapboxLines([RidePath.coming(const [start, client])])) as Map)['features'], isEmpty, reason: 'never drawn whole as well');
  });

  test('the answer of the server: a road, none, or nothing readable', () {
    expect(parseDriverWay({'path': '_p~iF~ps|U_ulLnnqC_mqNvxq`@'}), hasLength(3));
    expect(parseDriverWay({'path': null, 'plusTard': 1}), isNull);
    expect(parseDriverWay({'path': '\u0001'}), isNull, reason: 'display only: dropped');
    expect(() => parseDriverWay({'path': 3}), throwsA(isA<PhotoProblem>()));
    expect(() => parseDriverWay([]), throwsA(isA<PhotoProblem>()));
  });
}
