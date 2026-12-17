import 'dart:math' as math;

import '../../identity/data/ride_models.dart';

/// The road a car still has to drive (founder, 17 December 2026: « met un tracé jaune entre lui et le passager qui
/// disparait au fur et à mesure qu'il se rapproche »): what lies behind the car is gone, and never comes back, even where
/// the road passes twice by the same street.
class WayLeft {
  WayLeft(this.road);
  final List<RidePoint> road;

  /// Farther than this from its road, the car took another one (the same distance as the server's DriverRoads).
  static const offRoad = 150.0;
  /// Two streets this close to the car are told apart by the order of the road, not by the distance.
  static const _asClose = 10.0;

  /// The piece of road the car is on, and how much of it is behind.
  int _piece = 0;
  double _done = 0;

  /// What is left from [car], which it starts at; null when the car is not on this road.
  List<RidePoint>? from(RidePoint car) {
    if (road.length < 2) return null;
    final pieces = [for (var i = _piece; i < road.length - 1; i++) _nearest(car, road[i], road[i + 1], i == _piece ? _done : 0)];
    final best = pieces.map((p) => p.$1).reduce(math.min);
    if (best > offRoad) return null;
    var at = pieces.indexWhere((p) => p.$1 <= best + _asClose);
    while (at < pieces.length - 1 && pieces[at + 1].$1 <= pieces[at].$1) { at++; }
    _piece += at;
    _done = pieces[at].$2;
    final a = road[_piece], b = road[_piece + 1];
    return [
      car,
      RidePoint(a.latitude + (b.latitude - a.latitude) * _done, a.longitude + (b.longitude - a.longitude) * _done),
      ...road.skip(_piece + 1),
    ];
  }

  /// How far [p] is from the piece [a]–[b], in metres, and where on it (0 at [a], 1 at [b]), never before [least].
  static (double, double) _nearest(RidePoint p, RidePoint a, RidePoint b, double least) {
    final perLon = 111320 * math.cos(p.latitude * math.pi / 180);
    final ax = (a.longitude - p.longitude) * perLon, ay = (a.latitude - p.latitude) * 111320;
    final dx = (b.longitude - a.longitude) * perLon, dy = (b.latitude - a.latitude) * 111320, length = dx * dx + dy * dy;
    final at = length == 0 ? 1.0 : (-(ax * dx + ay * dy) / length).clamp(least, 1.0);
    final x = ax + at * dx, y = ay + at * dy;
    return (math.sqrt(x * x + y * y), at);
  }
}
