import 'models.dart' show exact, instant, ResponseShapeError;

/// A driver position *received* by Ouimoon. No position is inferred when a
/// driver stops reporting or a ride ends.
class FleetFix {
  const FleetFix({required this.latitude, required this.longitude, required this.at});
  final double latitude, longitude;
  final DateTime at;

  bool freshAt(DateTime now) =>
      !at.isAfter(now.add(const Duration(seconds: 2))) && now.difference(at) < const Duration(seconds: 60);

  factory FleetFix.parse(Object? raw) {
    final m = exact(raw, {'latitude', 'longitude', 'at'});
    double degree(Object? x, int limit) {
      if (x is! num || !x.isFinite || x.abs() > limit) throw const ResponseShapeError();
      return x.toDouble();
    }

    return FleetFix(
      latitude: degree(m['latitude'], 90),
      longitude: degree(m['longitude'], 180),
      at: instant(m['at']),
    );
  }

  @override
  String toString() => 'FleetFix[REDACTED]';
}

class FleetVehicle {
  const FleetVehicle({
    required this.id,
    required this.code,
    required this.mode,
    required this.city,
    required this.rides,
    required this.onboard,
    required this.waiting,
    required this.capacity,
    required this.position,
  });
  final String id, code, mode;
  final String? city;
  final int rides, waiting;
  final int? onboard, capacity;
  final FleetFix? position;
  String get type => switch (mode) {
    'shared' => 'Partagé',
    'vip' => 'VIP',
    _ => 'Voyage',
  };

  FleetVehicle at(DateTime now, String displayCode) => FleetVehicle(
    id: id,
    code: displayCode,
    mode: mode,
    city: city,
    rides: rides,
    onboard: onboard,
    waiting: waiting,
    capacity: capacity,
    position: position?.freshAt(now) == true ? position : null,
  );

  factory FleetVehicle.parse(Object? raw) {
    final row = exact(raw, {'id', 'mode', 'city', 'rides', 'onboard', 'waiting', 'capacity', 'position'});
    final id = row['id'], mode = row['mode'], city = row['city'];
    if (id is! String ||
        !RegExp(r'^[A-Za-z0-9_-]{8,128}$').hasMatch(id) ||
        mode is! String ||
        !const {'shared', 'vip', 'voyage'}.contains(mode) ||
        city != null && (city is! String || city.trim().isEmpty || city.length > 128)) {
      throw const ResponseShapeError();
    }
    int seats(String k, {int min = 0}) {
      final n = row[k];
      if (n is! int || n < min || n > 100000) throw const ResponseShapeError();
      return n;
    }

    return FleetVehicle(
      id: id,
      code: '',
      mode: mode,
      city: city as String?,
      rides: seats('rides'),
      waiting: seats('waiting'),
      onboard: row['onboard'] == null ? null : seats('onboard'),
      capacity: row['capacity'] == null ? null : seats('capacity', min: 1),
      position: row['position'] == null ? null : FleetFix.parse(row['position']),
    );
  }
  @override
  String toString() => 'FleetVehicle[REDACTED]';
}

class LiveFleet {
  const LiveFleet({required this.generatedAt, required this.vehicles});
  final DateTime generatedAt;
  final List<FleetVehicle> vehicles;

  factory LiveFleet.parse(Object? raw) {
    final m = exact(raw, {'generatedAt', 'vehicles'});
    final time = instant(m['generatedAt']);
    final list = m['vehicles'];
    if (list is! List) throw const ResponseShapeError();
    final seen = <String>{};
    final cars = <FleetVehicle>[];
    for (final item in list) {
      final car = FleetVehicle.parse(item);
      if (!seen.add(car.id)) throw const ResponseShapeError();
      cars.add(car.at(time, 'V${(cars.length + 1).toString().padLeft(2, '0')}'));
    }
    return LiveFleet(generatedAt: time, vehicles: List.unmodifiable(cars));
  }
}

/// Numbers are stable as new vehicles appear and other rides finish. Keep no
/// customer, driver or position history and discard codes on leaving the view.
class FleetCodes {
  int _next = 1;
  final _codes = <String, String>{};
  LiveFleet assign(LiveFleet fleet) {
    final present = fleet.vehicles.map((v) => v.id).toSet();
    _codes.removeWhere((k, _) => !present.contains(k));
    String allocate() => 'V${(_next++).toString().padLeft(2, '0')}';
    final rows = [for (final v in fleet.vehicles) v.at(fleet.generatedAt, _codes.putIfAbsent(v.id, allocate))];
    rows.sort(
      (a, b) => a.code.length == b.code.length ? a.code.compareTo(b.code) : a.code.length.compareTo(b.code.length),
    );
    return LiveFleet(generatedAt: fleet.generatedAt, vehicles: List.unmodifiable(rows));
  }

  void clear() {
    _codes.clear();
    _next = 1;
  }
}
