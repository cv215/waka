import '../../../core/geo/polyline.dart';
import 'ride_models.dart';
import 'vehicle_photo_models.dart';
import 'voyage_models.dart';

// The road of a voyage and the voyage on the road (founder, 15 December 2026: « visualisation et estimation du temps de
// route […] le calcul du temps d'arrivé en temps réelle »). A field added later by the server is ignored here, so an
// older app keeps working.

Map<String, dynamic> _object(Object? value) => value is Map<String, dynamic> ? value : throw const FormatException();

int _count(Object? value, int min, int max) =>
    value is int && value >= min && value <= max ? value : throw const FormatException();

DateTime _time(Object? value) => value is String && value.endsWith('Z') ? DateTime.parse(value).toUtc() : throw const FormatException();

T _checked<T>(T Function() read) {
  try {
    return read();
  } on FormatException {
    throw const PhotoProblem(PhotoFailure.invalidResponse);
  }
}

/// A part of the road between two stops of a voyage (by their place in its list), or between two searched towns.
class RoadLeg {
  const RoadLeg(this.fromIndex, this.toIndex, this.metres, this.seconds, this.points);
  final int fromIndex, toIndex, metres, seconds;
  final List<RidePoint> points;

  static RoadLeg _parse(Object? value, {int? from, int? to}) {
    final m = _object(value), path = m['path'];
    if (path is! String) throw const FormatException();
    final a = from ?? _count(m['fromIndex'], 0, 5), b = to ?? _count(m['toIndex'], 1, 5);
    if (b <= a) throw const FormatException();
    return RoadLeg(a, b, _count(m['metres'], 1, 5000000), _count(m['seconds'], 1, 604800),
        List.unmodifiable([for (final (lat, lon) in decodePolyline(path)) RidePoint(lat, lon)]));
  }

  /// The road between two towns, without a voyage.
  static RoadLeg parseTowns(Object? value) => _checked(() => _parse(value, from: 0, to: 1));
}

/// The road of a voyage, leg after leg, and the breaks its driver announced. Without any leg, the road is not known.
class VoyageRoad {
  const VoyageRoad(this.shortBreaks, this.mealBreaks, this.legs);
  final int shortBreaks, mealBreaks;
  final List<RoadLeg> legs;

  static VoyageRoad parse(Object? value) => _checked(() {
    final m = _object(value), legs = m['legs'];
    if (legs is! List || legs.length > 5) throw const FormatException();
    final parsed = [for (final leg in legs) RoadLeg._parse(leg)];
    for (var i = 1; i < parsed.length; i++) {
      if (parsed[i].fromIndex != parsed[i - 1].toIndex) throw const FormatException();
    }
    return VoyageRoad(_count(m['shortBreaks'], 0, maxShortBreaks), _count(m['mealBreaks'], 0, maxMealBreaks), List.unmodifiable(parsed));
  });
}

/// The breaks a driver may announce: short ones (10 minutes) and meals (30 minutes).
const maxShortBreaks = 6, maxMealBreaks = 3;
const shortBreakMinutes = 10, mealBreakMinutes = 30;

/// Founder, 22 December 2026 (« un système qui fait dire au chauffeur quand il quitte et quand il arrive effectivement à une
/// escale »): the times of a stop, planned ([arrivesAt], [leavesAt], the stopover between them), said by the driver
/// ([arrivedAt], [leftAt]: the departure for the first stop) and expected now. A voyage published before has its typed
/// time twice and no stopover.
class StopTiming {
  const StopTiming({required this.arrivesAt, required this.leavesAt, required this.waitMinutes, required this.expectedArrival,
      required this.expectedLeave, this.arrivedAt, this.leftAt});
  final DateTime arrivesAt, leavesAt, expectedArrival, expectedLeave;
  final DateTime? arrivedAt, leftAt;
  final int waitMinutes;

  static StopTiming _parse(Object? value) {
    final m = _object(value), wait = m['waitMinutes'];
    DateTime? optional(String field) => m[field] == null ? null : _time(m[field]);
    if (wait is! int || wait != 0 && !stopoverMinutes.contains(wait)) throw const FormatException();
    final timing = StopTiming(arrivesAt: _time(m['arrivesAt']), leavesAt: _time(m['leavesAt']), waitMinutes: wait,
        expectedArrival: _time(m['expectedArrival']), expectedLeave: _time(m['expectedLeave']), arrivedAt: optional('arrivedAt'),
        leftAt: optional('leftAt'));
    if (timing.leavesAt.isBefore(timing.arrivesAt)) throw const FormatException();
    return timing;
  }
}

/// A voyage on the road, as its driver or a passenger who paid sees it.
class VoyageLive {
  const VoyageLive({required this.voyageId, required this.fromIndex, required this.toIndex, required this.stops, required this.serverTime,
      this.departedAt, this.endedAt, this.reachedIndex, this.position, this.positionAt, this.stillSince, this.pausedSeconds = 0,
      this.timings = const []});
  final String voyageId;
  final int fromIndex, toIndex, pausedSeconds;
  final List<VoyageStop> stops;
  final DateTime serverTime;
  final DateTime? departedAt, endedAt, positionAt, stillSince;
  /// The last stop whose town the car entered.
  final int? reachedIndex;
  /// Null when the car may not be seen now, or has not been heard of lately.
  final RidePoint? position;
  /// One per stop; empty from a server of before 22 December 2026.
  final List<StopTiming> timings;
  bool get onRoad => departedAt != null && endedAt == null;

  static VoyageLive parse(Object? value) => _checked(() {
    final m = _object(value), stops = m['stops'], id = m['voyageId'];
    if (id is! String || stops is! List || stops.length < 2 || stops.length > 6) throw const FormatException();
    final parsed = [
      for (final s in stops)
        if (_object(s)['place'] case final String place) VoyageStop(place, _time(_object(s)['plannedAt'])) else throw const FormatException(),
    ];
    final from = _count(m['fromIndex'], 0, parsed.length - 2), to = _count(m['toIndex'], from + 1, parsed.length - 1);
    DateTime? time(String field) => m[field] == null ? null : _time(m[field]);
    final position = m['position'], timings = m['timings'];
    if ((position == null) != (m['positionAt'] == null)) throw const FormatException();
    if (timings != null && (timings is! List || timings.length != parsed.length)) throw const FormatException();
    return VoyageLive(voyageId: id, fromIndex: from, toIndex: to, stops: List.unmodifiable(parsed), serverTime: _time(m['serverTime']),
        departedAt: time('departedAt'), endedAt: time('endedAt'), positionAt: time('positionAt'), stillSince: time('stillSince'),
        reachedIndex: m['reachedIndex'] == null ? null : _count(m['reachedIndex'], 0, parsed.length - 1),
        position: position == null ? null : RidePoint.parse(position), pausedSeconds: _count(m['pausedSeconds'], 0, 1000000000),
        timings: timings == null ? const [] : List.unmodifiable([for (final t in timings as List) StopTiming._parse(t)]));
  });

  @override
  String toString() => 'VoyageLive[REDACTED]';
}
