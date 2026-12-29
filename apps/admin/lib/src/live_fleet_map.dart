import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'admin_theme.dart';
import 'live_fleet.dart';

/// The background consists of public map geometry only. Current fixes stay in
/// this widget and are never used as tile addresses, URLs or persistent keys.
class LiveFleetMap extends StatefulWidget {
  const LiveFleetMap({
    super.key,
    required this.vehicles,
    required this.selectedId,
    required this.onSelect,
    required this.recenter,
  });

  final List<FleetVehicle> vehicles;
  final String? selectedId;
  final ValueChanged<String> onSelect;
  final int recenter;

  @override
  State<LiveFleetMap> createState() => _LiveFleetMapState();
}

// Mercator with one unit per degree of longitude, north at the top.
Offset _world(num lon, num lat) {
  final a = lat.clamp(-85, 85) * math.pi / 180;
  return Offset(lon.toDouble(), -math.log(math.tan(math.pi / 4 + a / 2)) * 180 / math.pi);
}

double _level(double z) => z.clamp(3.0, 17.5).toDouble();
double _scale(double z) => 512 * math.pow(2, z) / 360;

class _View {
  _View(this.center, this.zoom, this.size) : scale = _scale(zoom);
  final Offset center;
  final Size size;
  final double zoom, scale;

  Offset screen(Offset p) => (p - center) * scale + size.center(Offset.zero);
  Offset world(Offset p) => center + (p - size.center(Offset.zero)) / scale;

  factory _View.fit(Iterable<Offset> points, Size size) {
    final all = points.isEmpty ? [_world(8.35, 1.65), _world(16.76, 13.1)] : points;
    var bounds = Rect.fromPoints(all.first, all.first);
    for (final p in all) {
      bounds = bounds.expandToInclude(Rect.fromPoints(p, p));
    }
    final k = math.min(
      math.max(32, size.width - 188) / math.max(.001, bounds.width),
      math.max(32, size.height - 138) / math.max(.001, bounds.height),
    );
    final z = _level(math.log(k * 360 / 512) / math.ln2).clamp(3.0, 14.4).toDouble();
    return _View(bounds.center + Offset(16, 0) / _scale(z), z, size);
  }
}

class _Track {
  const _Track(this.vehicle, this.from, this.to, this.bearing);
  final FleetVehicle vehicle;
  final Offset from, to;
  final double bearing;
  Offset at(double t) => Offset.lerp(from, to, t)!;
}

class _LiveFleetMapState extends State<LiveFleetMap> with SingleTickerProviderStateMixin {
  late final AnimationController _movement = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 980),
  );
  late final Future<_Atlas> _atlas = rootBundle
      .load('assets/fleet_map.json')
      .then((bytes) => _Atlas.parse(utf8.decode(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes))));
  Map<String, _Track> _cars = {};
  Offset? _center;
  _View? _overview;
  bool _following = false;
  Set<String> _overlap = {};
  double _zoom = 12;
  Offset _anchor = Offset.zero;
  double _startZoom = 0;

  @override
  void initState() {
    super.initState();
    _updateCars();
    _focus();
  }

  @override
  void didUpdateWidget(LiveFleetMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    final hadSelection = _cars.containsKey(widget.selectedId);
    final old = _cars;
    _updateCars();
    _overlap.removeWhere((id) => !_cars.containsKey(id));
    if (old.length != _cars.length || !old.keys.every(_cars.containsKey)) _overview = null;
    if (widget.recenter != oldWidget.recenter ||
        _cars.isEmpty ||
        widget.selectedId == null && oldWidget.selectedId != null) {
      _center = null;
      _overview = null;
      _following = false;
      _overlap.clear();
    } else if (oldWidget.selectedId != widget.selectedId || !hadSelection) {
      _focus();
    }
  }

  void _focus() {
    final selected = _cars[widget.selectedId];
    if (selected == null) return;
    _following = true;
    _overlap.clear();
    _center = selected.to;
    _zoom = math.max(_zoom, 14.5);
  }

  void _updateCars() {
    final old = _cars;
    final t = _movement.value;
    _cars = {};
    var changed = false;
    for (final v in widget.vehicles) {
      final fix = v.position;
      if (fix == null ||
          !fix.latitude.isFinite ||
          !fix.longitude.isFinite ||
          fix.latitude.abs() > 90 ||
          fix.longitude.abs() > 180) {
        continue;
      }
      final before = old[v.id];
      final next = _world(fix.longitude, fix.latitude);
      if (before == null) {
        _cars[v.id] = _Track(v, next, next, 0);
        continue;
      }
      final previous = before.vehicle.position!;
      if (next == before.to) {
        _cars[v.id] = _Track(v, before.from, next, before.bearing);
        continue;
      }
      final delta = next - before.to;
      final gap = fix.at.difference(previous.at);
      // A long gap is a new fix, not evidence that the car drove across the map.
      final animate = gap > Duration.zero && gap <= const Duration(seconds: 60) && delta.distance < .012;
      final angle = delta.distance < .000025 ? before.bearing : math.atan2(delta.dx, -delta.dy);
      _cars[v.id] = _Track(v, animate ? before.at(t) : next, next, angle);
      changed = true;
    }
    if (!changed) return;
    // A rebuild for selection or passenger counts must not replay old movements.
    for (final entry in _cars.entries.toList()) {
      final c = entry.value;
      if (old[entry.key]?.to == c.to && c.from != c.to) {
        _cars[entry.key] = _Track(c.vehicle, c.at(t), c.to, c.bearing);
      }
    }
    _movement.forward(from: 0);
  }

  @override
  void dispose() {
    _movement.dispose();
    super.dispose();
  }

  void _changeZoom(_View view, double step, [Offset? point]) {
    final at = point ?? view.size.center(Offset.zero);
    setState(() {
      if (point != null) _following = false;
      _zoom = _level(view.zoom + step);
      _center = view.world(at) - (at - view.size.center(Offset.zero)) / _scale(_zoom);
    });
  }

  void _select(_Group g, _View view) {
    if (g.items.length == 1) {
      widget.onSelect(g.items.first.vehicle.id);
      return;
    }
    if (view.zoom < 16 && g.items.any((c) => (c.to - g.items.first.to).distance > .0004)) {
      setState(() {
        _following = false;
        _center = g.items.first.to;
        _zoom = _level(view.zoom + 2.5);
      });
      return;
    }
    // Keep the list in this map so updates, sign-out and revoked rights also
    // apply to vehicles at the same stop.
    setState(() => _overlap = g.items.map((c) => c.vehicle.id).toSet());
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: AdminRadii.tile,
    child: LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        if (_overview?.size != size) _overview = null;
        // Auto-fit only when a marker would leave the frame. A manual pan
        // always wins. The selected car is followed until a manual pan.
        final overview = _overview;
        final safe = Rect.fromLTRB(48, 50, size.width - 53, size.height - 44);
        if (overview != null && _cars.values.any((c) => !safe.contains(overview.screen(c.to)))) {
          _overview = null;
        }
        final tracked = _cars[widget.selectedId];
        if (_following &&
            tracked != null &&
            _center != null &&
            !safe.contains(_View(_center!, _zoom, size).screen(tracked.to))) {
          _center = tracked.to;
        }
        final view = _center == null
            ? (_overview ??= _View.fit(_cars.values.map((c) => c.to), size))
            : _View(_center!, _zoom, size);
        final dark = AdminColors.dark;
        final still = MediaQuery.disableAnimationsOf(context);
        return Listener(
          onPointerSignal: (event) {
            if (event is PointerScrollEvent) {
              GestureBinding.instance.pointerSignalResolver.register(event, (_) {
                if (mounted) _changeZoom(view, -event.scrollDelta.dy.clamp(-150, 150) / 220, event.localPosition);
              });
            }
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onScaleStart: (d) {
              _anchor = view.world(d.localFocalPoint);
              _startZoom = view.zoom;
            },
            onScaleUpdate: (d) => setState(() {
              _following = false;
              _zoom = _level(_startZoom + math.log(math.max(.01, d.scale)) / math.ln2);
              _center = _anchor - (d.localFocalPoint - size.center(Offset.zero)) / _scale(_zoom);
            }),
            child: Stack(
              fit: StackFit.expand,
              children: [
                RepaintBoundary(
                  child: FutureBuilder<_Atlas>(
                    future: _atlas,
                    builder: (context, snapshot) {
                      if (snapshot.hasData) return CustomPaint(painter: _BaseMap(view, snapshot.data!, dark));
                      return ColoredBox(
                        color: AdminColors.wash,
                        child: Center(
                          child: snapshot.hasError
                              ? const Text('Fond de carte indisponible')
                              : const CircularProgressIndicator(),
                        ),
                      );
                    },
                  ),
                ),
                AnimatedBuilder(
                  animation: _movement,
                  builder: (context, _) {
                    final groups = _groups(view, still ? 1 : _movement.value);
                    return Stack(
                      children: [
                        for (final group in groups)
                          Positioned(
                            left: group.point.dx - 52,
                            top: group.point.dy - 49,
                            child: _Marker(
                              group: group,
                              active: group.items.any((c) => c.vehicle.id == widget.selectedId),
                              onTap: () => _select(group, view),
                            ),
                          ),
                      ],
                    );
                  },
                ),
                if (_cars.isEmpty)
                  Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: AdminColors.paper, borderRadius: AdminRadii.control),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8, horizontal: 12),
                        child: Text('Aucune voiture en route en ce moment'),
                      ),
                    ),
                  ),
                Positioned(
                  right: 8,
                  top: 8,
                  child: Material(
                    elevation: 2,
                    color: AdminColors.paper,
                    borderRadius: AdminRadii.control,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Zoom avant',
                          icon: const Icon(Icons.add),
                          onPressed: () => _changeZoom(view, 1),
                        ),
                        IconButton(
                          tooltip: 'Zoom arrière',
                          icon: const Icon(Icons.remove),
                          onPressed: () => _changeZoom(view, -1),
                        ),
                        IconButton(
                          tooltip: 'Recentrer la flotte',
                          icon: const Icon(Icons.center_focus_strong),
                          onPressed: () => setState(() {
                            _following = false;
                            _center = null;
                            _overview = null;
                          }),
                        ),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  left: 5,
                  right: 5,
                  bottom: 3,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: ColoredBox(
                      color: AdminColors.paper.withValues(alpha: .91),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            '© OpenStreetMap · ODbL  |  Natural Earth · Wikidata',
                            style: TextStyle(color: AdminColors.soft, fontSize: 10),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (_overlap.isNotEmpty)
                  Positioned.fill(
                    child: Material(
                      color: AdminColors.paper,
                      child: Column(
                        children: [
                          Align(
                            alignment: Alignment.centerRight,
                            child: IconButton(
                              tooltip: 'Retour à la carte',
                              icon: const Icon(Icons.close),
                              onPressed: () => setState(_overlap.clear),
                            ),
                          ),
                          Expanded(
                            child: ListView(
                              children: [
                                for (final v in _overlap.map((id) => _cars[id]!.vehicle))
                                  ListTile(
                                    leading: const Icon(Icons.directions_car_outlined),
                                    title: Text(v.code),
                                    subtitle: Text(_occupants(v)),
                                    onTap: () {
                                      setState(_overlap.clear);
                                      widget.onSelect(v.id);
                                    },
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    ),
  );

  List<_Group> _groups(_View view, double t) {
    final groups = <_Group>[];
    final grid = <(int, int), _Group>{};
    final rect = Offset.zero & view.size;
    final selected = _cars[widget.selectedId];
    for (final c in [?selected, ..._cars.values.where((c) => c != selected)]) {
      final point = view.screen(c.at(t));
      if (!rect.contains(point)) continue;
      final x = (point.dx / 105).floor(), y = (point.dy / 77).floor();
      _Group? found;
      for (var i = x - 1; i <= x + 1 && found == null; i++) {
        for (var j = y - 1; j <= y + 1; j++) {
          final other = grid[(i, j)];
          if (other != null && (point.dx - other.point.dx).abs() < 105 && (point.dy - other.point.dy).abs() < 77) {
            found = other;
            break;
          }
        }
      }
      if (found != null) {
        found.items.add(c);
      } else {
        final group = _Group(point, c);
        grid[(x, y)] = group;
        groups.add(group);
      }
    }
    return groups;
  }
}

class _Group {
  _Group(this.point, _Track first) : items = [first];
  final Offset point;
  final List<_Track> items;
}

String _occupants(FleetVehicle v) {
  final inside = v.onboard == null ? 'Nombre à bord inconnu' : '${v.onboard} à bord';
  return '$inside${v.capacity == null ? '' : ' sur ${v.capacity}'} · ${v.waiting} à récupérer';
}

/// Shared: several people; VIP: a star; between towns: a road.
IconData fleetSign(String mode) => switch (mode) {
  'vip' => Icons.star_rounded,
  'voyage' => Icons.route_rounded,
  _ => Icons.groups_rounded,
};

class _Marker extends StatelessWidget {
  const _Marker({required this.group, required this.active, required this.onTap});
  final _Group group;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final car = group.items.first, v = car.vehicle;
    final n = group.items.length;
    final count = group.items.any((c) => c.vehicle.onboard == null)
        ? '—'
        : group.items.fold<int>(0, (total, c) => total + c.vehicle.onboard!).toString();
    final tone = switch (v.mode) {
      'vip' => const Color(0xFF7746C6),
      'voyage' => const Color(0xFF007D5B),
      _ => const Color(0xFF185BC9),
    };
    // The kind of trip has its own sign: colours alone are not told apart by everyone, nor in the sun.
    final kind = fleetSign(v.mode);
    final title = n > 1 ? '$n véhicules · $count à bord' : '${v.code} · ${v.type} · ${_occupants(v)}';
    final shown = n == 1 && v.capacity != null && v.mode != 'vip' ? '$count/${v.capacity}' : count;
    return Semantics(
      label: title,
      button: true,
      selected: active,
      excludeSemantics: true,
      onTap: onTap,
      child: Tooltip(
        message: title,
        excludeFromSemantics: true,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: SizedBox(
              width: 104,
              height: 76,
              child: Stack(
                alignment: Alignment.topCenter,
                children: [
                  Positioned(
                    top: 23,
                    child: Container(
                      width: 52,
                      height: 52,
                      alignment: Alignment.center,
                      decoration: active
                          ? BoxDecoration(
                              shape: BoxShape.circle,
                              color: tone.withValues(alpha: .25),
                              border: Border.all(width: 2, color: tone),
                            )
                          : null,
                      child: Transform.rotate(
                        angle: car.bearing,
                        child: const CustomPaint(size: Size(25, 41), painter: _CarIcon()),
                      ),
                    ),
                  ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: active ? tone : const Color(0xFF111821),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: Colors.white, width: 1.4),
                      boxShadow: const [BoxShadow(offset: Offset(0, 2), blurRadius: 6, color: Color(0x41000000))],
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: DefaultTextStyle(
                          style: const TextStyle(
                            color: Colors.white,
                            fontFamily: 'Manrope',
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(n > 1 ? Icons.directions_car : kind, size: 13, color: Colors.white),
                              if (n == 1) const SizedBox(width: 3),
                              Text(n > 1 ? ' $n' : v.code),
                              const SizedBox(width: 5),
                              const Icon(Icons.person, size: 13, color: Colors.white),
                              Text(shown),
                              if (n == 1 && v.waiting > 0)
                                Text(' +${v.waiting}', style: const TextStyle(color: Color(0xFFFFCD86))),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Top-down car, oriented north before the bearing is applied.
class _CarIcon extends CustomPainter {
  const _CarIcon();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 34, size.height / 56);
    final dark = Paint()..color = const Color(0xFF172431);
    final body = RRect.fromRectAndRadius(const Rect.fromLTWH(5, 2, 24, 52), const Radius.circular(7));
    canvas.drawShadow(Path()..addRRect(body), Colors.black, 4, false);
    for (final h in [16.0, 39.0]) {
      canvas.drawRect(Rect.fromLTWH(2, h, 30, 7), dark);
    }
    const finish = LinearGradient(colors: [Color(0xFF929CA9), Colors.white, Color(0xFFF9FAFC), Color(0xFF8693A2)]);
    canvas.drawRRect(body, Paint()..shader = finish.createShader(body.outerRect));
    canvas.drawRRect(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..color = dark.color,
    );
    canvas.drawPath(
      Path()
        ..moveTo(7, 16)
        ..quadraticBezierTo(17, 10, 27, 16)
        ..lineTo(24, 24)
        ..quadraticBezierTo(17, 21, 10, 24)
        ..close()
        ..moveTo(7, 19)
        ..lineTo(10, 26)
        ..lineTo(10, 38)
        ..lineTo(7, 43)
        ..close()
        ..moveTo(27, 19)
        ..lineTo(24, 26)
        ..lineTo(24, 38)
        ..lineTo(27, 43)
        ..close()
        ..moveTo(10, 40)
        ..quadraticBezierTo(17, 43, 24, 40)
        ..lineTo(27, 46)
        ..quadraticBezierTo(17, 50, 7, 46)
        ..close()
        ..moveTo(17, 25)
        ..lineTo(22, 34)
        ..lineTo(17, 32)
        ..lineTo(12, 34)
        ..close(),
      dark,
    );
    for (final x in [7.0, 22.0]) {
      canvas.drawRect(Rect.fromLTWH(x, 48, 5, 3), Paint()..color = const Color(0xFFDD352C));
      canvas.drawRect(Rect.fromLTWH(x, 6, 5, 3), Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(_CarIcon oldDelegate) => false;
}

// Vector data from the Ouimoon map. Each group is decoded only at the
// applicable zoom and inside its geographical bounds. No map SDK is involved.
class _Atlas {
  _Atlas(this.groups, this.names);
  final List<_Geometry> groups;
  final List<_Name> names;

  static _Atlas parse(String source) {
    final map = jsonDecode(source) as Map<String, dynamic>;
    final places = (map['places'] as List).cast<List>();
    return _Atlas(
      [for (final row in map['groups'] as List) _Geometry(row)],
      [
        for (final p in places)
          if (p[0] < 5) _Name(p),
        for (final p in map['streets'] as List) _Name(p, street: true),
        for (final p in places)
          if (p[0] >= 5) _Name(p),
      ],
    );
  }
}

class _Name {
  _Name(List row, {this.street = false})
    : level = row[0],
      position = _world(row[1], row[2]),
      text = row[3],
      angle = street ? row[4] * math.pi / 180 : 0,
      length = street ? (row[5] as num).toDouble() : 0;
  final int level;
  final bool street;
  final Offset position;
  final String text;
  final double angle, length;
}

class _Geometry {
  _Geometry(List row)
    : kind = row[0],
      bounds = Rect.fromPoints(_world(row[2], row[3]), _world(row[4], row[5])),
      data = row[6];
  final String kind, data;
  final Rect bounds;
  late final Path shape = _decode();

  Path _decode() {
    final bytes = base64Decode(data);
    var index = 0, x = 0, y = 0;
    int read() {
      int result = 0, shift = 0, b;
      do {
        b = bytes[index++];
        result |= (b & 127) << shift;
        shift += 7;
      } while ((b & 128) != 0);
      return result;
    }

    int delta() {
      final n = read();
      return n.isOdd ? -(n ~/ 2) - 1 : n ~/ 2;
    }

    // Local origins keep the path coordinates small, even at street zoom.
    final path = Path();
    while (index < bytes.length) {
      final count = read();
      for (var i = 0; i < count; i++) {
        x += delta();
        y += delta();
        final p = _world(x / 1e5, y / 1e5) - bounds.topLeft;
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
    }
    return path;
  }
}

class _BaseMap extends CustomPainter {
  _BaseMap(this.view, this.atlas, this.dark);
  final _View view;
  final _Atlas atlas;
  final bool dark;

  static const _layers = <String, double>{
    'sea': 6.5,
    'land': 0,
    'bay': 9.5,
    'islet': 9.5,
    'green': 8,
    'lake': 5,
    'river': 5,
    'stream': 12,
    'rail': 10.8,
    'b4': 4,
    'r0': 13.6,
    'r1': 11.8,
    'r2': 9.4,
    'r3': 7.1,
    'r4': 4,
    'r5': 4,
  };

  @override
  void paint(Canvas canvas, Size size) {
    final z = view.zoom;
    final rect = Offset.zero & size;
    final extent = Rect.fromPoints(view.world(Offset.zero), view.world(rect.bottomRight)).inflate(24 / view.scale);
    final ground = Color(dark ? 0xFF1E2228 : 0xFFE9ECEE);
    final water = Color(dark ? 0xFF192F43 : 0xFFBED9E7);
    final edge = Color(dark ? 0xFF262D34 : 0xFFCDD4D9);
    final road = Color(dark ? 0xFF49525D : 0xFFFFFFFF);
    final width = math.pow(2, (z - 13) * .46).clamp(.25, 3.8).toDouble();
    canvas.save();
    canvas.clipRect(rect);
    canvas.drawColor(z < 9 ? Color(dark ? 0xFF15181C : 0xFFF6F7F9) : ground, BlendMode.src);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    void draw(_Geometry g, Color color, [double weight = 0]) {
      final pos = view.screen(g.bounds.topLeft);
      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.scale(view.scale);
      paint
        ..color = color
        ..style = weight == 0 ? PaintingStyle.fill : PaintingStyle.stroke
        ..strokeWidth = weight / view.scale;
      canvas.drawPath(g.shape, paint);
      canvas.restore();
    }

    final roads = <(_Geometry, double)>[];
    for (final layer in _layers.entries) {
      final kind = layer.key;
      if (z < layer.value || kind == 'land' && z >= 9) continue;
      for (final g in atlas.groups) {
        if (g.kind != kind || !g.bounds.overlaps(extent)) continue;
        if (kind.length == 2 && kind[0] == 'r') {
          final level = int.parse(kind[1]);
          const bands = [.9, 1.75, 2.8, 3.8, 5.2, 6.1];
          final w = math.max(.8, bands[level] * width);
          if (level >= 2 || z >= 14) draw(g, edge, w + 1.25);
          roads.add((g, w));
        } else if (kind == 'stream' || kind == 'river') {
          draw(g, water, math.max(.9, width * (kind == 'stream' ? 1.35 : 4)));
        } else if (kind == 'rail' || kind == 'b4') {
          draw(g, Color(dark ? 0xFF5C6671 : 0xFFBBC5CC), 1);
        } else {
          draw(g, switch (kind) {
            'green' => Color(dark ? 0xFF1E3D36 : 0xFFD2E5D7),
            'land' || 'islet' => ground,
            _ => water,
          });
          if (kind == 'sea' && z >= 9.5) {
            canvas.drawRect(
              Rect.fromPoints(view.screen(_world(9.49, 4.24)), view.screen(_world(9.96, 3.795))),
              Paint()..color = ground,
            );
          }
          if (kind == 'land') draw(g, edge, 1.35);
        }
      }
    }
    for (final (g, w) in roads) {
      draw(g, road, w);
    }
    _labels(canvas, rect);
    canvas.restore();
  }

  void _labels(Canvas canvas, Rect screen) {
    final printed = <String>{};
    final occupied = <Rect>[];
    final z = view.zoom;
    final normal = Color(dark ? 0xFFB7C5CF : 0xFF596B76);
    final strong = Color(dark ? 0xFFE2EBF3 : 0xFF324651);
    for (final name in atlas.names) {
      final k = name.level;
      final place = !name.street && k >= 5;
      if (name.street) {
        if (z < 11.8 || k < 3 && z < 13.3 || name.length * view.scale < name.text.length * 5.7) continue;
      } else if (place) {
        if (z < 12 || k > 9 && z < 13 || k == 7 && z < 13.45) continue;
      } else if (z < const [4, 6.5, 10, 11.55, 13.2][k] || k == 0 && z >= 14) {
        continue;
      }
      final p = view.screen(name.position);
      if (!screen.contains(p) || printed.contains(name.text)) continue;
      final double size = name.street || place
          ? (z >= 14 ? 11 : 10)
          : k == 0
          ? (z < 6 ? 13 : 17)
          : k < 3
          ? 13
          : 11.5;
      final w = name.text.length * size * .61 + 10, h = size + 8;
      final c = math.cos(name.angle).abs(), s = math.sin(name.angle).abs();
      final box = Rect.fromCenter(center: p, width: w * c + h * s, height: w * s + h * c);
      if (!screen.contains(box.topLeft) || !screen.contains(box.bottomRight) || occupied.any(box.overlaps)) continue;
      occupied.add(box);
      printed.add(name.text);
      final painter = TextPainter(
        textDirection: TextDirection.ltr,
        maxLines: 1,
        text: TextSpan(
          text: name.text,
          style: TextStyle(
            fontFamily: 'Manrope',
            fontSize: size,
            fontWeight: name.street ? FontWeight.w500 : FontWeight.w700,
            color: place
                ? Color(dark ? 0xFF94C5BD : 0xFF346B65)
                : name.street || k >= 2
                ? normal
                : strong,
            shadows: [Shadow(color: dark ? Colors.black : Colors.white, blurRadius: 3)],
          ),
        ),
      )..layout();
      canvas.save();
      canvas.translate(p.dx, p.dy);
      canvas.rotate(name.angle);
      painter.paint(canvas, -painter.size.center(Offset.zero));
      painter.dispose();
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_BaseMap old) =>
      view.center != old.view.center || view.zoom != old.view.zoom || old.dark != dark || atlas != old.atlas;
}
