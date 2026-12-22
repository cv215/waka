import 'dart:math' as math;

import '../../home/data/connection_zone.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/voyage_live_models.dart';
import '../../identity/data/voyage_models.dart';
import '../../rides/presentation/road_reports.dart' show metresBetween;

/// How long a part of a voyage takes: the driving, then the breaks. Both are estimates (« environ »).
class RoadTime {
  const RoadTime(this.metres, this.driving, this.breaks);
  final int metres;
  final Duration driving, breaks;
  Duration get total => driving + breaks;
}

/// Where the car is on its way to a stop.
class RoadArrival {
  const RoadArrival(this.metres, this.left);
  final double metres;
  /// The time left, breaks not yet taken included.
  final Duration left;
  DateTime from(DateTime now) => now.add(left);
}

/// The road of a voyage, worked out on the phone (founder, 15 December 2026): the server gives each leg once, and
/// nothing is asked of Google while the car drives.
class VoyagePlan {
  VoyagePlan(this.stops, this.road);
  final List<VoyageStop> stops;
  final VoyageRoad road;

  Duration get _announced => Duration(minutes: road.shortBreaks * shortBreakMinutes + road.mealBreaks * mealBreakMinutes);
  int get _allSeconds => road.legs.fold(0, (sum, leg) => sum + leg.seconds);

  /// A stop of the voyage and a leg's end are the same town (two stops may be in one town).
  bool _same(int stop, int legEnd) =>
      stop == legEnd || townCode(stops[stop].place) != null && townCode(stops[stop].place) == townCode(stops[legEnd].place);

  /// The legs between two stops, or none when the road there is not known (a stop outside Ouimoon's towns).
  List<RoadLeg> legs(int from, int to) {
    final a = road.legs.indexWhere((leg) => _same(from, leg.fromIndex) && leg.toIndex > from);
    final b = road.legs.lastIndexWhere((leg) => _same(to, leg.toIndex) && leg.fromIndex < to);
    return a < 0 || b < a ? const [] : road.legs.sublist(a, b + 1);
  }

  /// The time between two stops: the breaks are shared along the road in proportion to the driving.
  RoadTime? time(int from, int to) {
    final part = legs(from, to);
    if (part.isEmpty) return null;
    final seconds = part.fold(0, (sum, leg) => sum + leg.seconds);
    return RoadTime(part.fold(0, (sum, leg) => sum + leg.metres), Duration(seconds: seconds), _share(seconds));
  }

  Duration _share(int seconds) => Duration(minutes: (_announced.inMinutes * seconds / _allSeconds / 5).round() * 5);

  /// The drawn road between two stops.
  List<RidePoint> path(int from, int to) => [for (final leg in legs(from, to)) ...leg.points];

  /// From [here] to the stop [to]: along the drawn road, plus the way back to it when the car is beside it. The
  /// announced breaks count until they are taken ([stopped]: every stop so far); when the driver skips them, they fade
  /// over the second half of the way. [reached]: the last stop whose town the car entered, so that a return trip is not
  /// mistaken for the way out. [waits]: what the car will still wait at each stopover ([waitsAhead]); those after the
  /// road the car is on count, and the one it is at ([standing]: where the driver said he is). [opens]: in how long each
  /// of them may be left ([opensAhead]): ahead of time, the car waits for the hour promised to those who board there.
  RoadArrival? arrival(RidePoint here, int to, {int? reached, Duration stopped = Duration.zero, Map<int, Duration> waits = const {},
      Map<int, Duration> opens = const {}, int? standing}) {
    final all = legs(0, to);
    if (all.isEmpty) return null;
    final past = reached == null ? -1 : math.min(reached, all.last.toIndex - 1);
    var first = all.indexWhere((leg) => leg.toIndex > past);
    // A town begins kilometres before its centre: until then the car is still on the road that leads there.
    if (first > 0 && _left(all[first - 1].points, here).$2 < _left(all[first].points, here).$2 - 50) first--;
    final ahead = all.sublist(first);
    final total = all.fold(0, (sum, leg) => sum + leg.seconds);
    var best = double.infinity, metres = 0.0, seconds = 0.0;
    var on = ahead.first;
    // The road left to each stop ahead, in seconds.
    final until = <int, double>{};
    for (var i = 0; i < ahead.length; i++) {
      final (left, off) = _left(ahead[i].points, here);
      // The nearest road; of two as near (the way out and the way back), the one that comes first.
      if (off > best - 50) continue;
      best = off;
      on = ahead[i];
      final after = ahead.skip(i + 1);
      metres = left * ahead[i].metres + after.fold(0, (sum, leg) => sum + leg.metres);
      seconds = left * ahead[i].seconds + after.fold(0, (sum, leg) => sum + leg.seconds);
      until.clear();
      var road = left * ahead[i].seconds;
      until[on.toIndex] = road;
      for (final leg in after) {
        until[leg.toIndex] = road += leg.seconds;
      }
    }
    // Beside the road: in a straight line at 40 km/h, as in the streets of a town.
    if (best > 300) {
      metres += best;
      seconds += best * 3.6 / 40;
    }
    final planned = _share(total).inSeconds;
    final breaks = math.max(0.0, math.min(planned - stopped.inSeconds.toDouble(), planned * 2 * seconds / total));
    // Founder, 22 December 2026: the stopovers still ahead, and the rest of the one the car is at. Past a stopover's town,
    // it is over, even when the driver forgot to say he left.
    var waiting = Duration.zero;
    for (final stop in waits.keys.toList()..sort()) {
      final atIt = stop == standing || stop == on.fromIndex && metresBetween(here, on.points.first) < 3000;
      if (stop >= to || stop <= on.fromIndex && !atIt) continue;
      final road = stop == on.fromIndex ? 0.0 : until[stop];
      final there = road == null ? null : Duration(seconds: (road + (seconds == 0 ? 0 : breaks * road / seconds)).round()) + waiting;
      final early = there == null ? Duration.zero : (opens[stop] ?? Duration.zero) - there;
      waiting += early > waits[stop]! ? early : waits[stop]!;
    }
    return RoadArrival(metres, Duration(seconds: (seconds + breaks).round()) + waiting);
  }

  /// The car has not left [stop] yet: it is on the road that leads there rather than on the next one.
  bool before(RidePoint here, int stop) {
    final into = legs(0, stop), out = legs(stop, stops.length - 1);
    return into.isNotEmpty && (out.isEmpty || _left(into.last.points, here).$2 <= _left(out.first.points, here).$2 + 50);
  }

  /// At [stop]: near enough to its town's centre (where in the town the car stops is not known).
  bool at(RidePoint here, int stop) {
    final into = legs(0, stop);
    return into.isNotEmpty && metresBetween(here, into.last.points.last) < 3000;
  }

  /// The part of a leg still to drive (1 at its start, 0 at its end) from the point of it nearest to [here], and how far
  /// that point is, in metres.
  static (double, double) _left(List<RidePoint> points, RidePoint here) {
    var length = 0.0, at = 0.0, best = double.infinity;
    final perLat = 111320.0, perLon = 111320.0 * math.cos(here.latitude * math.pi / 180);
    for (var i = 1; i < points.length; i++) {
      final step = metresBetween(points[i - 1], points[i]);
      final ax = (points[i - 1].longitude - here.longitude) * perLon, ay = (points[i - 1].latitude - here.latitude) * perLat;
      final dx = (points[i].longitude - points[i - 1].longitude) * perLon, dy = (points[i].latitude - points[i - 1].latitude) * perLat;
      final square = dx * dx + dy * dy;
      final t = square == 0 ? 0.0 : (-(ax * dx + ay * dy) / square).clamp(0.0, 1.0);
      final off = math.sqrt(math.pow(ax + t * dx, 2) + math.pow(ay + t * dy, 2));
      if (off < best) {
        best = off;
        at = length + t * step;
      }
      length += step;
    }
    return (length == 0 ? 0 : 1 - at / length, best);
  }
}

/// Founder, 22 December 2026: what the car will still wait at each stopover. The whole stop before it gets there; while
/// there, until the start again the driver reads; nothing once it left or once that hour is past.
Map<int, Duration> waitsAhead(VoyageLive live, DateTime now) {
  final waits = <int, Duration>{};
  for (final (i, timing) in live.timings.indexed) {
    if (timing.waitMinutes == 0 || timing.leftAt != null) continue;
    final left = timing.arrivedAt == null ? Duration(minutes: timing.waitMinutes) : timing.expectedLeave.difference(now);
    if (left > Duration.zero) waits[i] = left;
  }
  return waits;
}

/// In how long each stopover the car has not reached may be left: never before the hour planned, promised to those who
/// board there.
Map<int, Duration> opensAhead(VoyageLive live, DateTime now) => {
  for (final (i, timing) in live.timings.indexed)
    if (timing.waitMinutes > 0 && timing.arrivedAt == null && timing.leftAt == null && timing.leavesAt.isAfter(now))
      i: timing.leavesAt.difference(now),
};

/// The stopover before [to] where the driver said he is and that the car has not left behind; null on the road.
int? standingAt(VoyageLive live, VoyagePlan? plan, int to) {
  for (var i = math.min(to, live.timings.length) - 1; i > 0; i--) {
    final timing = live.timings[i], at = live.position;
    if (timing.arrivedAt == null) continue;
    if (timing.waitMinutes == 0 || timing.leftAt != null || (live.reachedIndex ?? i) > i) return null;
    final town = townCode(live.stops[i].place);
    final away = at != null && plan != null && plan.legs(0, i).isNotEmpty && !plan.at(at, i) &&
        (town == null || connectionCity(at.latitude, at.longitude) != town);
    return away ? null : i;
  }
  return null;
}

/// Every stop of the car so far: those that are over, and the one it is in.
Duration stoppedSoFar(VoyageLive live) =>
    Duration(seconds: live.pausedSeconds) + (live.stillSince == null ? Duration.zero : live.serverTime.difference(live.stillSince!));
