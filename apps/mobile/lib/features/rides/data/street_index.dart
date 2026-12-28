import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

import '../../identity/data/ride_models.dart';
import '../presentation/road_reports.dart' show metresBetween;

/// Offline lookup in a small public OpenStreetMap extract. The phone never
/// submits a GPS fix, a reservation, or a name to a geocoder or a TTS API.
class StreetIndex {
  final _areas = <int, List<_Street>>{};
  final _pending = <int>{};
  final _retry = <int, DateTime>{};
  static int area(RidePoint point) =>
      (point.latitude * 2).floor() * 100 + (point.longitude * 2).floor();

  /// The website asks its own server. Ouimoon Chauffeur on Android carries the files (pubspec.yaml): no data used, and
  /// the names are there without a network. The passenger app has neither the files nor the voice.
  static Future<Uint8List?> _file(int id) async {
    if (!kIsWeb) return Uint8List.sublistView(await rootBundle.load('web/guide-cm-v1/$id.json'));
    final result = await http.get(Uri.base.resolve('/guide-cm-v1/$id.json')).timeout(const Duration(seconds: 9));
    return result.statusCode == 200 ? result.bodyBytes : null;
  }

  Future<bool> load(RidePoint point) async {
    if (point.latitude < 1.3 || point.latitude > 13.7 ||
        point.longitude < 8 || point.longitude > 16.5) {
      return false;
    }
    final id = area(point);
    if (_areas.containsKey(id) || (_retry[id]?.isAfter(DateTime.now()) ?? false) ||
        !_pending.add(id)) {
      return false;
    }
    try {
      final file = await _file(id);
      if (file == null) return false;
      // Yaoundé weighs more than a megabyte: read apart, so that the map never jumps on a small phone.
      _keep(id, await compute(_decode, file));
      return true;
    } on Object {
      return false;
    } finally {
      _pending.remove(id);
      if (!_areas.containsKey(id)) {
        _retry[id] = DateTime.now().add(const Duration(minutes: 5));
      }
    }
  }

  void read(int id, String json) => _keep(id, _streetsOf(json));

  static List<_Street> _decode(Uint8List file) => _streetsOf(utf8.decode(file));

  static List<_Street> _streetsOf(String json) {
    final streets = <_Street>[];
    for (final row in (jsonDecode(json) as List).cast<List>()) {
      if (row.length < 4 || row.length.isOdd) continue;
      final name = (row[0] as String).trim();
      if (name.isEmpty || name.length > 76) continue;
      streets.add(_Street(name, row[1] as int, row.skip(2).cast<int>().toList()));
    }
    return streets;
  }

  void _keep(int id, List<_Street> streets) {
    if (_areas.length >= 5) _areas.remove(_areas.keys.first);
    _areas[id] = streets;
  }

  /// A public landmark or a street close to the stop, never a passenger name.
  /// During navigation, only a named road within GPS precision is eligible.
  String? near(RidePoint p, {bool driving = false}) {
    final streets = _areas[area(p)];
    if (streets == null) return null;
    final lat = p.latitude * 1e5, lon = p.longitude * 1e5;
    final scale = math.cos(p.latitude * math.pi / 180);
    var best = driving ? 22.0 : 120.0;
    var districtDistance = 950.0;
    String? result, district;
    for (final s in streets) {
      final limit = s.kind == 2 ? 960 : (driving ? 25 : 125);
      if ((driving && s.kind != 0) || lat < s.south - limit ||
          lat > s.north + limit || lon < s.west - limit || lon > s.east + limit) {
        continue;
      }
      var distance = s.distance(lat, lon, scale);
      if (s.kind == 2) {
        if (distance < districtDistance) { district = s.name; districtDistance = distance; }
        continue;
      }
      if (s.kind == 1) {
        if (distance > 70) continue;
        distance = distance * .3 - 10;
      }
      if (distance < best) { result = s.name; best = distance; }
    }
    return result ?? district;
  }

  /// Only announce a turn when the route actually changes named roads, the
  /// new bearing lasts, and both legs precede the next stop.
  ({String street, bool right, double metres})? upcoming(List<RidePoint> path, double toStop) {
    if (path.length < 3 || toStop < 70) return null;
    final from = near(path.first, driving: true);
    if (from == null) return null;
    var metres = 0.0;
    for (var i = 1; i < path.length - 1; i++) {
      metres += metresBetween(path[i - 1], path[i]);
      if (metres > 115 || metres + 30 >= toStop) break;
      if (metres < 30) continue;
      final turn = path[i];
      var j = i + 1;
      while (j < path.length && metresBetween(turn, path[j]) < 22) {
        j++;
      }
      if (j >= path.length) return null;
      final exit = path[j], length = metresBetween(turn, exit);
      final ratio = math.min(1.0, 27 / length);
      final after = RidePoint(turn.latitude + (exit.latitude - turn.latitude) * ratio,
          turn.longitude + (exit.longitude - turn.longitude) * ratio);
      final scale = math.cos(turn.latitude * math.pi / 180);
      double angle(RidePoint a, RidePoint b) =>
          math.atan2((b.longitude - a.longitude) * scale, b.latitude - a.latitude) * 180 / math.pi;
      final delta = (angle(turn, after) - angle(path.first, turn) + 540) % 360 - 180;
      if (delta.abs() < 55 || delta.abs() > 133) continue;
      final next = near(after, driving: true);
      if (next != null && next != from) return (street: next, right: delta > 0, metres: metres);
    }
    return null;
  }
}

class _Street {
  _Street(this.name, this.kind, this.points) {
    for (var i = 0; i < points.length; i += 2) {
      south = math.min(south, points[i]);
      north = math.max(north, points[i]);
      west = math.min(west, points[i + 1]);
      east = math.max(east, points[i + 1]);
    }
  }
  final String name;
  final int kind;
  final List<int> points;
  int south = 9000000, north = -9000000, west = 18000000, east = -18000000;

  double distance(double lat, double lon, double scale) {
    var x = (points[1] - lon) * scale, y = points.first - lat;
    var best = x * x + y * y;
    for (var i = 2; i < points.length; i += 2) {
      final xx = (points[i + 1] - lon) * scale, yy = points[i] - lat;
      final dx = xx - x, dy = yy - y, square = dx * dx + dy * dy;
      final t = square == 0 ? 0.0 : (-(x * dx + y * dy) / square).clamp(0.0, 1.0);
      final a = x + t * dx, b = y + t * dy;
      best = math.min(best, a * a + b * b);
      x = xx; y = yy;
    }
    return math.sqrt(best) * 1.1132;
  }
}
