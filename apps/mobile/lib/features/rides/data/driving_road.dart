import 'dart:math' as math;

import '../../identity/data/ride_models.dart';
import '../presentation/road_reports.dart' show metresBetween;

/// The road the server drew for the driver, and how far along it his car is: what is left up to his next stop, and which
/// way the road goes. Worked out on the phone alone (no maps call, nothing sent), and never any turn to take: Google Maps
/// and Waze say those.
class DrivingRoad {
  DrivingRoad(this.path) {
    _along.add(0);
    for (var i = 1; i < path.length; i++) {
      _along.add(_along.last + metresBetween(path[i - 1], path[i]));
    }
  }

  final List<RidePoint> path;
  final List<double> _along = [];
  double? _progress;
  /// The car is too far from the drawn road: nothing is measured until it is back, or until another road is drawn.
  bool offRoad = false;
  /// How far the car was from the road at its last position, in metres (the voice guide asks for a new road past 50 m).
  double offBy = 0;
  /// How many metres along the road the car is, as last seen on it; null before.
  double? get progress => _progress;
  /// The road's whole length, in metres.
  double get length => _along.last;

  static const offRoadMetres = 120.0;

  /// The car is here. A road passing twice by the same crossing keeps both: it is looked for near its last place first.
  /// With [firstPassage], the first passage of the road near the car rather than the nearest one: a road that comes back
  /// along the same street after a stop (the voice guide's, K69) is not read as already on its way back.
  void moved(RidePoint here, {bool firstPassage = false}) {
    final last = _progress, first = firstPassage ? 30.0 : null;
    var place = last == null ? _project(here, 0, double.infinity, firstUnder: first) : _project(here, last - 100, last + 1500, firstUnder: first);
    if (place.$2 > offRoadMetres && last != null) place = _project(here, 0, double.infinity, firstUnder: first);
    offRoad = place.$2 > offRoadMetres;
    offBy = place.$2;
    if (!offRoad) _progress = place.$1;
  }

  /// How many metres of road are left up to [stop], from where the car was last seen; null off the road, or when the road
  /// does not pass by that stop.
  double? leftTo(RidePoint stop) {
    final here = _progress;
    if (here == null || offRoad) return null;
    final place = _project(stop, here, double.infinity, firstUnder: 60);
    return place.$2 > offRoadMetres * 2 ? null : math.max(0, place.$1 - here);
  }

  /// Which way the road goes just ahead of the car (degrees from north), for a map that looks where it leads; null off
  /// the road. Read over a few metres, so that a tiny jog of the drawing does not swing the map.
  double? ahead({double metres = 25}) {
    final here = _progress;
    if (here == null || offRoad || path.length < 2 || _along.last < 1) return null;
    final from = math.min(here, math.max(0.0, _along.last - metres)), to = math.min(from + metres, _along.last);
    final a = _pointAt(from), b = _pointAt(to);
    final north = b.latitude - a.latitude, east = (b.longitude - a.longitude) * math.cos(a.latitude * math.pi / 180);
    return (math.atan2(east, north) * 180 / math.pi + 360) % 360;
  }

  /// What is left of the road in front of the car, from the point of the road where it is; the whole road before it is
  /// seen on it, null off the road. The map draws only this (founder, 19 December 2026, MapLibre: the line drawn is the
  /// road the voice says).
  List<RidePoint>? rest() {
    final here = _progress;
    if (offRoad) return null;
    if (here == null) return path;
    if (path.length < 2 || here >= _along.last) return null;
    var i = 1;
    while (i < path.length - 1 && _along[i] <= here) {
      i++;
    }
    return [_pointAt(here), ...path.sublist(i)];
  }

  RidePoint _pointAt(double along) {
    var i = 1;
    while (i < path.length - 1 && _along[i] < along) {
      i++;
    }
    final length = _along[i] - _along[i - 1], t = length == 0 ? 0.0 : ((along - _along[i - 1]) / length).clamp(0.0, 1.0);
    return RidePoint(path[i - 1].latitude + (path[i].latitude - path[i - 1].latitude) * t,
        path[i - 1].longitude + (path[i].longitude - path[i - 1].longitude) * t);
  }

  /// Where a point is along the road, and how far from it, between two distances along it. With [firstUnder], the first
  /// passage that near, not the nearest of all.
  (double, double) _project(RidePoint p, double from, double to, {double? firstUnder}) {
    var best = (math.max(from, 0.0), double.infinity);
    final perLat = 111320.0, perLon = 111320.0 * math.cos(p.latitude * math.pi / 180);
    for (var i = 1; i < path.length; i++) {
      if (_along[i] < from || _along[i - 1] > to) continue;
      final ax = (path[i - 1].longitude - p.longitude) * perLon, ay = (path[i - 1].latitude - p.latitude) * perLat;
      final dx = (path[i].longitude - path[i - 1].longitude) * perLon, dy = (path[i].latitude - path[i - 1].latitude) * perLat;
      final length = _along[i] - _along[i - 1], square = dx * dx + dy * dy;
      var t = square == 0 ? 0.0 : (-(ax * dx + ay * dy) / square).clamp(0.0, 1.0);
      if (length > 0) t = t.clamp(((from - _along[i - 1]) / length).clamp(0.0, 1.0), ((to - _along[i - 1]) / length).clamp(0.0, 1.0));
      final off = math.sqrt(math.pow(ax + t * dx, 2) + math.pow(ay + t * dy, 2));
      if (off < best.$2) {
        best = (_along[i - 1] + t * length, off);
      } else if (firstUnder != null && best.$2 <= firstUnder && off > firstUnder * 2) {
        break;
      }
    }
    return best;
  }
}

/// The time left over [metres] of road, at the town speed the server itself counts for the client (about 25 km/h): the two
/// phones say about the same thing. Worked out here, no maps call.
Duration townTime(double metres) => Duration(seconds: (metres * 3.6 / 25).ceil());

/// The same without a drawn road: the straight line, lengthened as the server does when it cannot tell.
double townMetres(RidePoint from, RidePoint to) => metresBetween(from, to) * 1.3;

/// The way the map looks: where the drawn road goes ([road]), unless the car clearly drives another way ([driven]).
double? drivingHeading({double? road, double? driven}) {
  if (road == null || driven == null) return road ?? driven;
  final apart = ((road - driven + 540) % 360 - 180).abs();
  return apart <= 60 ? road : driven;
}
