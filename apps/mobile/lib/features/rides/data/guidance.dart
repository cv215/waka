import 'dart:math' as math;

import '../../../core/presentation/language_choice.dart';
import '../../identity/data/ride_models.dart';
import '../presentation/road_reports.dart' show metresBetween, spokenDistance;

/// What to do at the next crossing: the manoeuvre, how far along the road, and the one right after it when it follows
/// within a few seconds.
class GuidanceTurn {
  const GuidanceTurn(this.index, this.step, this.metres, this.then);
  final int index;
  final RouteStep step;
  final double metres;
  final RouteStep? then;
}

/// Founder, 15 December 2026 (« Guidage dans Ouimoon »): the voice and the next turn along the road the server drew,
/// worked out on the phone alone (no maps call, nothing sent). One per drawn road; the server draws another one when the
/// driver leaves it.
class Guidance {
  Guidance(this.path, List<RouteStep> steps) : steps = List.unmodifiable(steps) {
    _along.add(0);
    for (var i = 1; i < path.length; i++) {
      _along.add(_along.last + metresBetween(path[i - 1], path[i]));
    }
    // Each turn at its place along the road, in order: a road passing twice by the same crossing keeps both.
    var from = 0.0;
    for (final step in this.steps) {
      final place = _project(step.at, from, double.infinity, firstUnder: 60);
      from = place.$1;
      _at.add(from);
    }
  }

  final List<RidePoint> path;
  final List<RouteStep> steps;
  final List<double> _along = [], _at = [];
  final Map<int, int> _said = {};
  double? _progress, _speed;
  DateTime? _when;
  /// The car is too far from the drawn road: no turn is given until it is back, or until another road is drawn.
  bool offRoad = false;

  /// Farther than this from the drawn road, nothing is said: it would be wrong.
  static const offRoadMetres = 120.0;

  /// The car is here: its next turn, or null when it has left the road or no turn is left.
  GuidanceTurn? moved(RidePoint here, DateTime now) {
    final last = _progress;
    var place = last == null ? _project(here, 0, double.infinity) : _project(here, last - 100, last + 1500);
    if (place.$2 > offRoadMetres && last != null) place = _project(here, 0, double.infinity);
    offRoad = place.$2 > offRoadMetres;
    if (offRoad) {
      _when = null;
      _speed = null;
      return null;
    }
    final when = _when;
    if (last != null && when != null) {
      final seconds = now.difference(when).inMilliseconds / 1000;
      if (seconds > 0.5) {
        final measured = ((place.$1 - last) / seconds).clamp(0.0, 40.0);
        _speed = _speed == null ? measured : _speed! * 0.5 + measured * 0.5;
      }
    }
    _progress = place.$1;
    _when = now;
    final next = _at.indexWhere((at) => at > place.$1 + 8);
    if (next < 0) return null;
    final after = next + 1 < steps.length && _at[next + 1] - _at[next] < 90 ? steps[next + 1] : null;
    return GuidanceTurn(next, steps[next], _at[next] - place.$1, after);
  }

  /// What the voice says now for this turn, or null: once from afar, once about 300 metres before, once at the turn,
  /// earlier when the car is fast. [nowOnly]: another sentence is being said, so only a turn to take now may cut it.
  String? toSay(GuidanceTurn turn, {bool nowOnly = false}) {
    final lead = ((_speed ?? 8) * 4 + 20).clamp(40.0, 120.0);
    final stage = turn.metres <= lead ? 3
        : turn.metres <= 300 && turn.metres > lead * 1.6 ? 2
        : turn.metres <= 950 && turn.metres > 600 ? 1
        : 0;
    if (stage < (nowOnly ? 3 : 1) || stage <= (_said[turn.index] ?? 0)) return null;
    _said[turn.index] = stage;
    var action = manoeuvreText(turn.step);
    if (turn.then != null && stage >= 2) action = tr('{first}, puis {second}', {'first': action, 'second': manoeuvreText(turn.then!)});
    return _sentence(stage == 3 ? action : tr('Dans {distance}, {action}', {'distance': spokenDistance(turn.metres), 'action': action}));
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

/// « tourne à gauche », as the voice says it inside a sentence. Our own words, never the maps provider's.
String manoeuvreText(RouteStep step) => switch (step.manoeuvre) {
  'left' => tr('tourne à gauche'),
  'right' => tr('tourne à droite'),
  'slight_left' => tr('prends légèrement à gauche'),
  'slight_right' => tr('prends légèrement à droite'),
  'sharp_left' => tr('tourne complètement à gauche'),
  'sharp_right' => tr('tourne complètement à droite'),
  'uturn' => tr('fais demi-tour'),
  _ => step.exit == null ? tr('traverse le rond-point')
      : tr('au rond-point, prends la {n} sortie', {'n': _ordinal(step.exit!)}),
};

/// The same, alone in the banner.
String manoeuvreTitle(RouteStep step) => _sentence(manoeuvreText(step));

String _sentence(String text) => text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);

String _ordinal(int n) => appLanguage.value == AppLanguage.en
    ? '$n${switch (n) { 1 => 'st', 2 => 'nd', 3 => 'rd', _ => 'th' }}'
    : n == 1 ? '1re' : '${n}e';
