import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'admin_theme.dart';
import 'cameroon_shapes.dart';
import 'models.dart';
import 'statistics_page.dart' show grouped;

/// The colours of the founder's words (7 December 2026): « bleu pour les chauffeurs et vert pour les passagers », « les
/// innactifs en rose ». All dark enough for white figures inside (above 4.5:1), always in the same order, and the pink
/// far from the red of the errors; the exact numbers are also in the list.
const driverBlue = Color(0xFF1F5FD6);
Color get passengerGreen => AdminColors.green;
const inactivePink = Color(0xFFC8287A);

/// The map of the connections (founder, 12 December 2026): « qu'on puisse faire le choix de faire une analyse par regions
/// ca delimites sous forme de regions et une analyse par ville ca delimite en ville et on vois une coloration plus ou moin
/// forte selon l'affluence dans la zone et que lorsqu'on passe le curseur que ca affiche le nombre de personnes dans la
/// zone selon la statistique etudié ».
enum MapLevel { regions, towns }

/// What the colours count: everybody, or one of the three kinds of the page.
enum Measure {
  all('Tous', 'personne', 'personnes'),
  drivers('Chauffeurs', 'chauffeur', 'chauffeurs'),
  passengers('Passagers', 'passager', 'passagers'),
  inactive('Inactifs', 'inactif', 'inactifs');

  const Measure(this.label, this.one, this.many);
  final String label, one, many;

  int of(ConnectionCount c) => switch (this) {
        Measure.all => c.people,
        Measure.drivers => c.drivers,
        Measure.passengers => c.passengers,
        Measure.inactive => c.inactive,
      };

  /// « 1 chauffeur », « 1 204 passagers ».
  String words(int n) => '${grouped(n)} ${n > 1 ? many : one}';

  /// The colour of the kind beside its word; none for everybody.
  Color? get dot => switch (this) {
        Measure.all => null,
        Measure.drivers => driverBlue,
        Measure.passengers => passengerGreen,
        Measure.inactive => inactivePink,
      };

  /// Five steps of one hue, from close to the page (few people) to the strongest (many): dark on white, bright on black.
  List<Color> get ramp {
    final dark = AdminColors.dark;
    final top = switch (this) {
      Measure.all => dark ? const Color(0xFFFFFFFF) : const Color(0xFF000000),
      Measure.drivers => dark ? const Color(0xFF8AB4FF) : const Color(0xFF123E95),
      Measure.passengers => dark ? const Color(0xFF5BE39A) : const Color(0xFF07572A),
      Measure.inactive => dark ? const Color(0xFFFF8CC6) : const Color(0xFF8E1553),
    };
    final low = Color.lerp(AdminColors.paper, top, dark ? 0.24 : 0.14)!;
    return [for (var i = 0; i < 5; i++) Color.lerp(low, top, i / 4)!];
  }
}

/// The classes of the colours: at most five, their upper bounds growing as the square (1, 4, 9, 16, 25 % of the largest
/// figure), so that a few large towns do not paint every small one the same pale colour. Zero is never a class.
class ColorScale {
  ColorScale(this.measure, int largest) : bounds = _bounds(largest);
  final Measure measure;
  final List<int> bounds;

  static List<int> _bounds(int largest) {
    final out = <int>[];
    for (var k = 1; k <= 5 && largest > 0; k++) {
      final v = (largest * k * k / 25).ceil();
      if (out.isEmpty || v > out.last) out.add(v);
    }
    return out;
  }

  /// The class of a figure, or null for zero.
  int? classOf(int value) => value <= 0 || bounds.isEmpty ? null : bounds.indexWhere((b) => value <= b);

  /// The colour of each class, spread over the five steps of the ramp.
  List<Color> get colors {
    final ramp = measure.ramp;
    final n = bounds.length;
    return [for (var i = 0; i < n; i++) ramp[n == 1 ? 4 : (i * 4 / (n - 1)).round()]];
  }

  /// The colour of a figure, or null (nobody: the zone stays the colour of the land).
  Color? colorOf(int value) {
    final c = classOf(value);
    return c == null ? null : colors[c];
  }

  /// « 1 », « 2–4 », « 5–9 »…
  List<String> get ranges => [
        for (var i = 0; i < bounds.length; i++) () {
          final lo = i == 0 ? 1 : bounds[i - 1] + 1, hi = bounds[i];
          return lo == hi ? grouped(hi) : '${grouped(lo)}–${grouped(hi)}';
        }(),
      ];
}

/// A zone of the map with its counts: a region, or a town.
class ZoneCount {
  const ZoneCount(this.code, this.label, this.count, this.rings, {this.towns = const []});
  final String code, label;
  final ConnectionCount count;
  final List<List<double>> rings;
  /// For a region: its towns that have people, busiest first.
  final List<String> towns;
}

bool _inRing(List<double> ring, double lat, double lng) {
  var inside = false;
  for (var i = 0, j = ring.length - 2; i < ring.length; j = i, i += 2) {
    final aLat = ring[i], aLng = ring[i + 1], bLat = ring[j], bLng = ring[j + 1];
    if ((aLng > lng) != (bLng > lng) && lat < (bLat - aLat) * (lng - aLng) / (bLng - aLng) + aLat) inside = !inside;
  }
  return inside;
}

/// Kilometres from a point to the nearest edge of a ring (flat, good enough at this scale).
double _toRing(List<double> ring, double lat, double lng) {
  final k = math.cos(lat * math.pi / 180);
  var best = double.infinity;
  for (var i = 0, j = ring.length - 2; i < ring.length; j = i, i += 2) {
    final ax = ring[j + 1] * k, ay = ring[j], bx = ring[i + 1] * k, by = ring[i], px = lng * k, py = lat;
    final dx = bx - ax, dy = by - ay;
    final t = dx == 0 && dy == 0 ? 0.0 : (((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)).clamp(0.0, 1.0);
    final ex = ax + t * dx - px, ey = ay + t * dy - py;
    best = math.min(best, math.sqrt(ex * ex + ey * ey) * 111.2);
  }
  return best;
}

/// True when the point is inside one of the rings.
bool insideRings(List<List<double>> rings, double lat, double lng) => rings.any((r) => _inRing(r, lat, lng));

/// The region of a point: the one it is in, else the nearest (a town on the coast or on a border river, where the
/// simplified line may pass a few hundred metres inland).
CameroonShape regionOf(double lat, double lng) {
  for (final region in cameroonRegionShapes) {
    if (insideRings(region.rings, lat, lng)) return region;
  }
  CameroonShape? best;
  var km = double.infinity;
  for (final region in cameroonRegionShapes) {
    for (final ring in region.rings) {
      final d = _toRing(ring, lat, lng);
      if (d < km) { km = d; best = region; }
    }
  }
  return best!;
}

ConnectionCount _sum(ConnectionCount a, ConnectionCount b) =>
    ConnectionCount(a.drivers + b.drivers, a.passengers + b.passengers, a.inactive + b.inactive);

/// The ten regions, each with the sum of its towns; a region without anybody counts zero. The people elsewhere in
/// Cameroon (in none of the towns) have no region: the phone sends only « another town ».
List<ZoneCount> regionCounts(List<CityConnections> cities) {
  final sums = {for (final r in cameroonRegionShapes) r.code: const ConnectionCount(0, 0, 0)};
  final towns = {for (final r in cameroonRegionShapes) r.code: <String>[]};
  for (final city in cities) {
    final region = regionOf(city.lat, city.lng);
    sums[region.code] = _sum(sums[region.code]!, city.count);
    towns[region.code]!.add(city.label);
  }
  return [
    for (final r in cameroonRegionShapes) ZoneCount(r.code, r.label, sums[r.code]!, r.rings, towns: towns[r.code]!),
  ];
}

/// A circle of about 6 km, for a town the server knows and the map not yet.
List<double> _circle(double lat, double lng) {
  const km = 6.0;
  final k = math.cos(lat * math.pi / 180);
  return [
    for (var i = 0; i < 24; i++) ...[
      lat + km / 111.2 * math.sin(i * math.pi / 12),
      lng + km / (111.2 * k) * math.cos(i * math.pi / 12),
    ],
  ];
}

/// Every town of the map, with its counts (zero when nobody is there), then any town the server sent that the map has no
/// shape for, as a small circle.
List<ZoneCount> townCounts(List<CityConnections> cities) {
  final byCode = {for (final c in cities) c.code: c};
  return [
    for (final t in cameroonTownShapes)
      ZoneCount(t.code, byCode[t.code]?.label ?? t.label, byCode[t.code]?.count ?? const ConnectionCount(0, 0, 0), t.rings),
    for (final c in cities)
      if (!cameroonTownShapes.any((t) => t.code == c.code)) ZoneCount(c.code, c.label, c.count, [_circle(c.lat, c.lng)]),
  ];
}

const mapSouth = 1.6, mapNorth = 13.2, mapWest = 8.4, mapEast = 16.3;

/// Degrees to pixels: north up, the whole country at zoom 1, centred on [lat], [lng] when zoomed.
class MapProjection {
  MapProjection(this.size, this.zoom, this.lat, this.lng) : scale = size.width / (mapEast - mapWest) * zoom;
  final Size size;
  final double zoom, lat, lng, scale;

  Offset at(double pLat, double pLng) =>
      Offset((pLng - lng) * scale + size.width / 2, (lat - pLat) * scale + size.height / 2);

  Path path(List<List<double>> rings) {
    final path = Path();
    for (final ring in rings) {
      path.addPolygon([for (var i = 0; i < ring.length; i += 2) at(ring[i], ring[i + 1])], true);
    }
    return path;
  }
}

/// A zone ready to draw: its path in pixels, its box, its colour (null: nobody) and the point for its name.
class DrawnZone {
  DrawnZone(this.zone, this.path, this.fill, this.labelAt) : bounds = path.getBounds();
  final ZoneCount zone;
  final Path path;
  final Color? fill;
  final Offset labelAt;
  final Rect bounds;
}

/// The point to write a zone's name: the centre of its largest ring (area-weighted).
(double, double) labelPoint(List<List<double>> rings) {
  var bestArea = -1.0;
  var point = (0.0, 0.0);
  for (final ring in rings) {
    var a = 0.0, cx = 0.0, cy = 0.0;
    for (var i = 0, j = ring.length - 2; i < ring.length; j = i, i += 2) {
      final f = ring[j + 1] * ring[i] - ring[i + 1] * ring[j];
      a += f;
      cx += (ring[j + 1] + ring[i + 1]) * f;
      cy += (ring[j] + ring[i]) * f;
    }
    if (a.abs() > bestArea && a != 0) {
      bestArea = a.abs();
      point = (cy / (3 * a), cx / (3 * a));
    }
  }
  return point;
}

/// The map, coloured by how many people each zone holds for the chosen [measure]. The pointer over a zone (or a touch on a
/// phone) shows its name and its figures; the buttons (top left, over Nigeria, where the country leaves room) zoom in and out, and a zoomed map is moved by dragging it.
class ConnectionsMap extends StatefulWidget {
  const ConnectionsMap({super.key, required this.zones, required this.level, required this.measure, required this.scale});
  final List<ZoneCount> zones;
  final MapLevel level;
  final Measure measure;
  final ColorScale scale;

  @override
  State<ConnectionsMap> createState() => _ConnectionsMapState();
}

class _ConnectionsMapState extends State<ConnectionsMap> {
  static const _maxZoom = 8.0;
  double _zoom = 1, _lat = (mapNorth + mapSouth) / 2, _lng = (mapEast + mapWest) / 2;
  (String, Offset)? _hover, _pinned;

  @override
  void didUpdateWidget(ConnectionsMap old) {
    super.didUpdateWidget(old);
    if (old.level != widget.level) { _hover = null; _pinned = null; }
  }

  List<DrawnZone> _drawn(MapProjection p) => [
        for (final z in widget.zones) () {
          final (lat, lng) = labelPoint(z.rings);
          return DrawnZone(z, p.path(z.rings), widget.scale.colorOf(widget.measure.of(z.count)), p.at(lat, lng));
        }(),
      ];

  /// The zone under a point: the smallest that contains it; for the towns, else the nearest within 10 pixels (a small
  /// town is a few pixels wide on the whole country).
  DrawnZone? _at(List<DrawnZone> drawn, Offset point) {
    DrawnZone? best;
    for (final d in drawn) {
      if (d.bounds.contains(point) && d.path.contains(point)
          && (best == null || d.bounds.width * d.bounds.height < best.bounds.width * best.bounds.height)) {
        best = d;
      }
    }
    if (best != null || widget.level == MapLevel.regions) return best;
    var near = 10.0;
    for (final d in drawn) {
      final r = d.bounds;
      final dx = math.max(0.0, math.max(r.left - point.dx, point.dx - r.right));
      final dy = math.max(0.0, math.max(r.top - point.dy, point.dy - r.bottom));
      final dist = math.sqrt(dx * dx + dy * dy);
      if (dist <= near) { near = dist; best = d; }
    }
    return best;
  }

  /// Zooms in or out; towards [towards] (degrees) when given, else towards the zone that was touched, if any.
  void _zoomBy(double factor, {(double, double)? towards}) => setState(() {
        _zoom = (_zoom * factor).clamp(1.0, _maxZoom);
        if (_zoom == 1) {
          _lat = (mapNorth + mapSouth) / 2;
          _lng = (mapEast + mapWest) / 2;
        } else if (factor > 1) {
          final z = _pinned == null ? null : widget.zones.where((z) => z.code == _pinned!.$1).firstOrNull;
          final target = towards ?? (z == null ? null : labelPoint(z.rings));
          if (target != null) {
            _lat = target.$1.clamp(mapSouth, mapNorth);
            _lng = target.$2.clamp(mapWest, mapEast);
          }
        }
        _pinned = null;
        _hover = null;
      });
  Offset? _doubleTapAt;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return LayoutBuilder(builder: (context, box) {
      final w = math.min(box.maxWidth, 460.0);
      final size = Size(w, w * (mapNorth - mapSouth) / (mapEast - mapWest));
      final projection = MapProjection(size, _zoom, _lat, _lng);
      final drawn = _drawn(projection);
      final background = widget.level == MapLevel.towns
          ? [for (final r in cameroonRegionShapes) projection.path(r.rings)]
          : const <Path>[];
      final shown = _hover ?? _pinned;
      final shownZone = shown == null ? null : drawn.where((d) => d.zone.code == shown.$1).firstOrNull;
      return SizedBox.fromSize(size: size, child: ClipRect(child: Stack(children: [
        MouseRegion(
          cursor: _hover != null ? SystemMouseCursors.click : (_zoom > 1 ? SystemMouseCursors.grab : MouseCursor.defer),
          onHover: (e) {
            final hit = _at(drawn, e.localPosition);
            final next = hit == null ? null : (hit.zone.code, e.localPosition);
            if (next?.$1 != _hover?.$1 || next != null) setState(() => _hover = next);
          },
          onExit: (_) { if (_hover != null) setState(() => _hover = null); },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) {
              final hit = _at(drawn, d.localPosition);
              setState(() => _pinned = hit == null || hit.zone.code == _pinned?.$1 && _hover == null
                  ? null : (hit.zone.code, d.localPosition));
            },
            // A double click or a double touch zooms in there.
            onDoubleTapDown: (d) => _doubleTapAt = d.localPosition,
            onDoubleTap: () {
              final at = _doubleTapAt;
              if (at == null || _zoom >= _maxZoom) return;
              _zoomBy(2, towards: (_lat - (at.dy - size.height / 2) / projection.scale,
                  _lng + (at.dx - size.width / 2) / projection.scale));
            },
            // Moved by dragging only when zoomed: at zoom 1 the page scrolls as usual under a finger.
            onPanUpdate: _zoom == 1 ? null : (d) => setState(() {
              _lng = (_lng - d.delta.dx / projection.scale).clamp(mapWest, mapEast);
              _lat = (_lat + d.delta.dy / projection.scale).clamp(mapSouth, mapNorth);
              _hover = null;
              _pinned = null;
            }),
            child: CustomPaint(size: size, painter: ChoroplethPainter(
              level: widget.level, zones: drawn, background: background, highlight: shown?.$1,
              direction: Directionality.of(context), base: text.labelSmall ?? const TextStyle(), zoom: _zoom,
              dark: AdminColors.dark)),
          ),
        ),
        Positioned(top: 6, left: 6, child: Column(children: [
          _MapButton(icon: Icons.add, tooltip: 'Zoomer', onPressed: _zoom < _maxZoom ? () => _zoomBy(2) : null),
          const SizedBox(height: 6),
          _MapButton(icon: Icons.remove, tooltip: 'Dézoomer', onPressed: _zoom > 1 ? () => _zoomBy(0.5) : null),
        ])),
        if (shown != null && shownZone != null)
          Positioned.fill(child: IgnorePointer(child: CustomSingleChildLayout(
            delegate: _NearPoint(shown.$2),
            child: _ZoneCard(zone: shownZone.zone, level: widget.level, measure: widget.measure),
          ))),
      ])));
    });
  }
}

/// Places the card beside the pointer, on the side where it fits.
class _NearPoint extends SingleChildLayoutDelegate {
  _NearPoint(this.point);
  final Offset point;
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) => BoxConstraints(maxWidth: math.min(240, c.maxWidth - 8));
  @override
  Offset getPositionForChild(Size size, Size child) {
    var x = point.dx + 14, y = point.dy + 14;
    if (x + child.width > size.width - 4) x = point.dx - 14 - child.width;
    if (y + child.height > size.height - 4) y = point.dy - 14 - child.height;
    return Offset(x.clamp(4, math.max(4, size.width - child.width - 4)), y.clamp(4, math.max(4, size.height - child.height - 4)));
  }
  @override
  bool shouldRelayout(_NearPoint old) => old.point != point;
}

/// The zone's name, its figure for the chosen measure in large, then its three figures.
class _ZoneCard extends StatelessWidget {
  const _ZoneCard({required this.zone, required this.level, required this.measure});
  final ZoneCount zone;
  final MapLevel level;
  final Measure measure;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final small = text.bodySmall?.copyWith(color: AdminColors.mute);
    final c = zone.count;
    Widget kind(Color color, String label, int n) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 5),
          Text('${grouped(n)} $label', style: small),
        ]);
    return Material(
      color: AdminColors.paper,
      elevation: 6,
      shadowColor: Colors.black54,
      shape: RoundedRectangleBorder(borderRadius: AdminRadii.control, side: BorderSide(color: AdminColors.line)),
      child: Padding(padding: const EdgeInsets.fromLTRB(12, 10, 12, 10), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(zone.label, style: text.titleSmall),
          Text(level == MapLevel.regions ? 'Région' : 'Ville', style: small),
          const SizedBox(height: 6),
          Row(mainAxisSize: MainAxisSize.min, children: [
            if (measure.dot != null) ...[
              Container(width: 10, height: 10, decoration: BoxDecoration(color: measure.dot, shape: BoxShape.circle)),
              const SizedBox(width: 6),
            ],
            Flexible(child: Text(measure.words(measure.of(c)), style: text.titleMedium)),
          ]),
          const SizedBox(height: 4),
          Wrap(spacing: 10, runSpacing: 2, children: [
            kind(driverBlue, c.drivers > 1 ? 'chauffeurs' : 'chauffeur', c.drivers),
            kind(passengerGreen, c.passengers > 1 ? 'passagers' : 'passager', c.passengers),
            kind(inactivePink, c.inactive > 1 ? 'inactifs' : 'inactif', c.inactive),
          ]),
          if (level == MapLevel.regions && zone.towns.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(zone.towns.take(4).join(', ') + (zone.towns.length > 4 ? '…' : ''), style: small,
                maxLines: 2, overflow: TextOverflow.ellipsis),
          ],
        ])),
    );
  }
}

class _MapButton extends StatelessWidget {
  const _MapButton({required this.icon, required this.tooltip, required this.onPressed});
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => Material(
        color: AdminColors.paper,
        shape: RoundedRectangleBorder(borderRadius: AdminRadii.control, side: BorderSide(color: AdminColors.line)),
        child: IconButton(tooltip: tooltip, onPressed: onPressed, icon: Icon(icon, size: 20),
            style: IconButton.styleFrom(minimumSize: const Size(40, 40), foregroundColor: AdminColors.ink)),
      );
}

/// The land, then the zones of the chosen level in their colours, a thin line of the page's colour between them, the zone
/// under the pointer outlined; the names where they fit (the list has them all).
class ChoroplethPainter extends CustomPainter {
  ChoroplethPainter({required this.level, required this.zones, required this.background, required this.highlight,
      required this.direction, required this.base, required this.zoom, required this.dark});
  final MapLevel level;
  final List<DrawnZone> zones;
  final List<Path> background;
  final String? highlight;
  final TextDirection direction;
  final TextStyle base;
  final double zoom;
  final bool dark;

  TextPainter _text(String value, TextStyle style) =>
      TextPainter(text: TextSpan(text: value, style: style), textDirection: direction, maxLines: 1)..layout();

  @override
  void paint(Canvas canvas, Size size) {
    final paper = AdminColors.paper, wash = AdminColors.wash, ink = AdminColors.ink;
    final border = dark ? const Color(0xFF4A4A4A) : const Color(0xFFBDBDBD);
    final stroke = Paint()..style = PaintingStyle.stroke..strokeJoin = StrokeJoin.round;
    for (final p in background) {
      canvas.drawPath(p, Paint()..color = wash);
      canvas.drawPath(p, stroke..color = border..strokeWidth = 0.8);
    }
    for (final z in zones) {
      if (z.fill != null) {
        canvas.drawPath(z.path, Paint()..color = z.fill!);
        canvas.drawPath(z.path, stroke..color = paper..strokeWidth = level == MapLevel.regions ? 1.4 : 0.8);
      } else {
        if (level == MapLevel.regions) canvas.drawPath(z.path, Paint()..color = wash);
        canvas.drawPath(z.path, stroke..color = border..strokeWidth = level == MapLevel.regions ? 1.0 : 0.8);
      }
    }
    final names = base.copyWith(fontSize: 11, fontWeight: FontWeight.w600, height: 1);
    final taken = <Rect>[];
    if (level == MapLevel.regions) {
      for (final z in zones) {
        // Black or white, whichever reads best on the zone's colour.
        final on = z.fill ?? wash;
        final colour = on.computeLuminance() > 0.35 ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
        final t = _text(z.zone.label, names.copyWith(color: colour));
        final box = Rect.fromCenter(center: z.labelAt, width: t.width + 4, height: t.height + 2);
        final fits = [box.topLeft, box.topRight, box.bottomLeft, box.bottomRight].every(z.path.contains);
        if (!fits) continue;
        t.paint(canvas, box.center - Offset(t.width / 2, t.height / 2));
        taken.add(box);
      }
    } else {
      // The towns with people, busiest first: their name below, above, right or left of their zone, where it covers no
      // other name.
      final order = [...zones.where((z) => z.fill != null)]..sort((a, b) => b.zone.count.people.compareTo(a.zone.count.people));
      for (final z in order) {
        final t = _text(z.zone.label, names.copyWith(color: ink));
        final r = z.bounds;
        final (w, h) = (t.width, t.height);
        for (final box in [
          Rect.fromLTWH(r.center.dx - w / 2, r.bottom + 3, w, h),
          Rect.fromLTWH(r.center.dx - w / 2, r.top - 3 - h, w, h),
          Rect.fromLTWH(r.right + 4, r.center.dy - h / 2, w, h),
          Rect.fromLTWH(r.left - 4 - w, r.center.dy - h / 2, w, h),
          Rect.fromLTWH(r.right + 2, r.top - 2 - h, w, h),
          Rect.fromLTWH(r.right + 2, r.bottom + 2, w, h),
          Rect.fromLTWH(r.left - 2 - w, r.top - 2 - h, w, h),
          Rect.fromLTWH(r.left - 2 - w, r.bottom + 2, w, h),
        ]) {
          final inside = box.left >= 0 && box.right <= size.width && box.top >= 0 && !(box.left < 50 && box.top < 92) && box.bottom <= size.height;
          final covers = taken.any((o) => o.overlaps(box.inflate(2)))
              || zones.any((o) => o != z && o.fill != null && _covers(box.inflate(1), o));
          if (!inside || covers) continue;
          final halo = _text(z.zone.label, names.copyWith(foreground: Paint()..style = PaintingStyle.stroke..strokeWidth = 3
            ..color = paper..strokeJoin = StrokeJoin.round));
          halo.paint(canvas, box.topLeft);
          t.paint(canvas, box.topLeft);
          taken.add(box);
          break;
        }
      }
    }
    if (highlight != null) {
      for (final z in zones.where((z) => z.zone.code == highlight)) {
        canvas.drawPath(z.path, stroke..color = paper..strokeWidth = 4);
        canvas.drawPath(z.path, stroke..color = ink..strokeWidth = 2);
      }
    }
  }

  /// True when the box lies over the coloured zone itself (a 4 × 3 grid of points), not only over its bounding box: the
  /// communes of a town can be long and thin.
  static bool _covers(Rect box, DrawnZone zone) {
    if (!zone.bounds.overlaps(box)) return false;
    for (var i = 0; i < 4; i++) {
      for (var j = 0; j < 3; j++) {
        if (zone.path.contains(Offset(box.left + box.width * i / 3, box.top + box.height * j / 2))) return true;
      }
    }
    return false;
  }

  @override
  bool shouldRepaint(ChoroplethPainter old) => old.zones != zones || old.highlight != highlight || old.base != base
      || old.level != level || old.dark != dark;
}

/// The scale of the colours: an empty swatch for nobody, then one per class with its figures.
class ScaleLegend extends StatelessWidget {
  const ScaleLegend({super.key, required this.scale, required this.level});
  final ColorScale scale;
  final MapLevel level;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final small = text.bodySmall?.copyWith(color: AdminColors.mute);
    final border = AdminColors.dark ? const Color(0xFF4A4A4A) : const Color(0xFFBDBDBD);
    Widget swatch(Color? color, String label) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 22, height: 14, decoration: BoxDecoration(color: color ?? AdminColors.wash,
              borderRadius: const BorderRadius.all(Radius.circular(3)),
              border: color == null ? Border.all(color: border) : null)),
          const SizedBox(width: 5),
          Text(label, style: small?.copyWith(color: AdminColors.ink)),
        ]);
    final m = scale.measure;
    final what = m == Measure.all ? 'Personnes' : m.label;
    final where = level == MapLevel.regions ? 'par région' : 'par ville';
    final spoken = scale.bounds.isEmpty
        ? 'Échelle : personne pour l’instant.'
        : 'Échelle : de ${scale.ranges.first} à ${grouped(scale.bounds.last)} ${m.many} ; plus la couleur est forte, plus il y en a.';
    return Semantics(label: spoken, child: ExcludeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('$what $where', style: text.labelLarge),
      const SizedBox(height: 6),
      Wrap(spacing: 12, runSpacing: 6, children: [
        swatch(null, '0'),
        for (final (i, color) in scale.colors.indexed) swatch(color, scale.ranges[i]),
      ]),
    ])));
  }
}
