// The ride map of every page, drawn by MapLibre on OpenFreeMap's streets (founder, 19 December 2026: « passe tout sur
// MapLibre, d'abord sur la démo »): free, with no key and no limit, commercial use allowed, for the clients and the
// drivers alike. It replaces Mapbox's map (clients) and Google's (drivers) behind the same entry (RideMapBuilder), so the
// pages do not know which one they show. Nothing drawn on it may come from Google (their terms forbid it on another map).
// Part of city_ride_page.dart, like ride_map.dart, whose drawings and sums it shares.
part of 'city_ride_page.dart';

/// OpenFreeMap's streets in greys, like Uber's (founder, 5 December 2026): a light map by day, a dark one at night. Our own
/// day and night styles, carried by the app (assets/carte, built by tools/carte/construire-styles.mjs): OpenFreeMap's
/// positron and dark, with the streets, the water and the buildings of the founder's own map, far easier to read at night
/// (20 December 2026). The tiles, letters, shields and credits stay OpenFreeMap's; our places keep their emoji.
const ouimoonMapDay = 'assets/carte/ouimoon-jour.json', ouimoonMapNight = 'assets/carte/ouimoon-nuit.json';

/// MapLibre GL JS served by our own site (web/maplibre), not by a third party: the page asks no one else for its code. The
/// « ./ » matters: a module path without it is taken for a package name and refused.
const mapLibreJs = ml.MapLibreJsSource.urls(scriptUrl: './maplibre/maplibre-gl.mjs', styleUrl: './maplibre/maplibre-gl.css');

/// A pending passenger search or a driver's incoming offer, before live guidance.
/// [bottom] is the actual height of the panel covering the bottom of the map.
class RidePreview3D extends InheritedWidget {
  const RidePreview3D({super.key, required this.active, required this.bottom, required super.child});
  final bool active;
  final double bottom;

  static RidePreview3D? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<RidePreview3D>();

  @override
  bool updateShouldNotify(RidePreview3D old) => active != old.active || bottom != old.bottom;
}

/// The map of the pages, for the clients and the drivers. [onLongPress]: a long touch on the map (« Ajouter un lieu »).
Widget ouimoonRideMap(BuildContext context, RidePoint? origin, RidePoint? destination, void Function(RidePoint point) onTap,
        {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow = false, double? heading,
        String? carColour, List<RidePoint>? prospects, void Function(RidePoint centre)? onCentre,
        void Function(RidePoint point)? onLongPress}) =>
    _MapLibreRideMap(origin: origin, destination: destination, onTap: onTap, driver: driver, paths: paths ?? const [],
        clients: clients ?? const [], prospects: prospects ?? const [], follow: follow, heading: heading, carColour: carColour,
        onCentre: onCentre, onLongPress: onLongPress);

/// MapLibre counts its zoom levels on tiles twice as wide as Google's: the same view is one level lower.
double mapLibreZoom(double google) => google - 1;

/// The space between the page's panel and the map's sources. [riding]: « Urgence » may float there, up to 50 pixels high.
double mapLibreNameRoom({required bool riding}) => riding ? 60 : 8;

/// The part of a map of [size] left free to frame a trip: under the top of the screen ([top]), above the page's panel
/// ([covered]) and above the sources when they stand as a strip ([sourcesTop] from the bottom, 0 when they do not). Demo of
/// 20 December 2026: MapLibre spreads them out, as wide as the map, until its first drag, and they hid the destination of
/// a priced trip. Always a strip of 120 to frame in.
Rect mapLibreFree(Size size, {required double top, required double covered, required double sourcesTop}) =>
    Rect.fromLTRB(0, top, size.width, math.max(top + 120, size.height - math.max(covered, sourcesTop)));

/// MapLibre's camera stands 1.5 heights of the map away from what it looks at (a 36.87 degree view): in navigation the
/// car is put in its place with this sum ([lookAhead]), the same on a phone and in a browser.
const mapLibreCameraAway = 1.5;

/// How much our map leans (founder, 20 December 2026: « qu'elle soit en 3D »), north kept at the top so its
/// raised buildings show: on one place and on the city, and a little less on a whole trip, whose far end would otherwise
/// shrink. The driver's navigation keeps its own ([drivingTilt]); Google's map stays flat.
const mapLibreTilt = 55.0, mapLibreTripTilt = 45.0;

/// The canvas continues under the floating panel. Only the visible area above it anchors the arrow.
double _guidanceAnchor(double height, double covered, double top) {
  final free = math.max(0.0, height - covered);
  // On short screens leave the top controls and the thumb row 58 px each, plus the 26 px marker radius.
  final centre = (free + math.min(top, free)) / 2;
  return free <= 180 ? centre : math.max(centre, math.min(free * drivingAnchor, free - 84));
}

/// Keep the car on its screen anchor in both perspectives. The flat map shows a little more road.
CameraPosition mapLibreGuidanceCamera(RidePoint car,
    {required double height, required double heading, required bool flat, double covered = 0, double top = 0}) {
  final tilt = flat ? 0.0 : drivingTilt, zoom = flat ? drivingZoom - 0.6 : drivingZoom;
  return CameraPosition(zoom: zoom, tilt: tilt, bearing: heading,
      target: height <= 0 ? LatLng(car.latitude, car.longitude)
          : lookAhead(car, below: _guidanceAnchor(height, covered, top) - height / 2, height: height, zoom: zoom,
              tilt: tilt, heading: heading, away: mapLibreCameraAway));
}

/// Look along the first actual street of the passenger's route. A restored search without coordinates
/// gets a view of the city only. The camera target is never used to create a marker or a route.
CameraPosition mapLibrePreviewCamera({required RidePoint? pickup, required RidePoint? destination,
    required List<RidePoint> road, required Size size, required EdgeInsets safe, required double bottom,
    required bool overview, required bool flat, RidePoint? driver}) {
  final hidden = math.max(safe.bottom, bottom) + 44;
  final top = safe.top + 64, low = size.height - hidden;
  if (overview && pickup != null && low > top + 36 && size.width > 180) {
    final compact = size.height - safe.top - bottom < 240;
    final free = Rect.fromLTRB(safe.left + (driver == null ? 12 : 84), top,
        size.width - safe.right - (compact ? 118 : 68), low);
    if (free.width >= 60) {
      return cameraOnLeaning([?driver, pickup, ...road, ?destination], free: free,
          centre: size.center(Offset.zero), height: size.height, tilt: flat ? 0 : mapLibreTripTilt, room: 0.78);
    }
  }
  var heading = 0.0;
  if (pickup != null && road.length >= 2) {
    final next = road.skip(1).where((p) => metresBetween(road.first, p) > 3).firstOrNull;
    if (next != null) heading = bearingBetween(road.first, next);
  }
  return mapLibreGuidanceCamera(pickup ?? yaoundeCentre, height: size.height, heading: heading,
      flat: flat, covered: hidden, top: top);
}

/// The camera on one place, leaning among its buildings.
CameraPosition mapLibrePlaceCamera(RidePoint place) {
  final flat = placeCamera(place);
  return CameraPosition(target: flat.target, zoom: flat.zoom, tilt: mapLibreTilt, bearing: flat.bearing);
}

/// The same view with [place] in the middle of the [free] part of a map of this [size], above the page's panel.
CameraPosition mapLibreOwnCamera(RidePoint place, {required Rect free, required Size size}) => cameraOnLeaning([place],
    free: free, centre: size.center(Offset.zero), height: size.height, tilt: mapLibreTilt, closest: placeCamera(place).zoom);

/// The camera on the city before any place is known, leaning.
CameraPosition get mapLibreCityCamera {
  final flat = cityCamera;
  return CameraPosition(target: flat.target, zoom: flat.zoom, tilt: mapLibreTilt);
}

/// Where [point] is drawn on our map when its [camera] turns and leans, looking at the spot [centre] of a map
/// [height] points high from [mapLibreCameraAway] heights away: the far side shrinks, the near side grows. Flat, the flat
/// spot ([spotOnMap]).
Offset spotOnLeaningMap(RidePoint point, CameraPosition camera, Offset centre, {required double height}) {
  var ground = spotOnMap(point, camera, centre) - centre;
  if (camera.bearing != 0) {
    final angle = camera.bearing * math.pi / 180, c = math.cos(angle), s = math.sin(angle);
    ground = Offset(c * ground.dx + s * ground.dy, c * ground.dy - s * ground.dx);
  }
  if (camera.tilt <= 0 || height <= 0) return centre + ground;
  final lean = camera.tilt * math.pi / 180, away = mapLibreCameraAway * height;
  final depth = away - ground.dy * math.sin(lean);
  // Behind the camera (never on a framed map): far under the screen.
  if (depth < away * 0.02) return Offset(centre.dx + ground.dx, centre.dy + 1e9);
  return centre + Offset(ground.dx * away / depth, ground.dy * math.cos(lean) * away / depth);
}

/// The camera, leaning by [tilt] with north at the top, that shows every one of [points] in the [free] part of a map
/// [height] points high, filling the share [room] of it, never closer than [closest]: [cameraOn] on a leaning map.
CameraPosition cameraOnLeaning(List<RidePoint> points, {required Rect free, required Offset centre, required double height,
    double tilt = mapLibreTripTilt, double room = 0.6, double closest = _placeZoom}) {
  final flat = cameraOn(points, free: free, centre: centre, closest: closest, room: room);
  if (tilt <= 0 || height <= 0) return flat;
  // The view at [zoom] whose points are drawn around the middle of the free part, and whether they fit in it.
  (CameraPosition, bool) at(double zoom) {
    var camera = CameraPosition(target: flat.target, zoom: zoom, tilt: tilt);
    var box = Rect.zero;
    for (var i = 0; i < 12; i++) {
      final spots = [for (final p in points) spotOnLeaningMap(p, camera, centre, height: height)];
      box = spots.skip(1).fold(spots.first & Size.zero, (b, s) => b.expandToInclude(s & Size.zero));
      final shift = free.center - box.center;
      if (shift.distance < 0.25) break;
      camera = _lookingAt(camera, -shift, height);
    }
    return (camera, box.width <= free.width * room + 0.5 && box.height <= free.height * room + 0.5);
  }
  var low = flat.zoom - 3, high = math.min(closest, flat.zoom + 2);
  final (closer, fitsCloser) = at(high);
  if (fitsCloser) return closer;
  var best = at(low).$1;
  for (var i = 0; i < 20; i++) {
    final middle = (low + high) / 2;
    final (camera, fits) = at(middle);
    if (fits) {
      best = camera;
      low = middle;
    } else {
      high = middle;
    }
  }
  return best;
}

/// The same leaning camera, looking now at the ground drawn [offset] from the middle of the map.
CameraPosition _lookingAt(CameraPosition camera, Offset offset, double height) {
  final lean = camera.tilt * math.pi / 180, away = mapLibreCameraAway * height;
  // Never above the horizon.
  final down = math.max(offset.dy, -0.9 * away * math.cos(lean) / math.max(math.sin(lean), 1e-9));
  final south = down * away / (away * math.cos(lean) + down * math.sin(lean));
  final east = offset.dx * (away - south * math.sin(lean)) / away;
  final world = _onWorld(camera.target.latitude, camera.target.longitude) + Offset(east, south) / math.pow(2, camera.zoom).toDouble();
  final y = math.pi * (1 - 2 * world.dy / 256);
  return CameraPosition(target: LatLng(math.atan((math.exp(y) - math.exp(-y)) / 2) * 180 / math.pi, world.dx / 256 * 360 - 180),
      zoom: camera.zoom, tilt: camera.tilt, bearing: camera.bearing);
}

/// From which zoom the buildings rise, as on the founder's map: to their full height at 15.75, growing as one comes closer.
const mapLibreBuildingsFrom = 14.25;

/// A building drawn in parts is raised once.
const mapLibreBuildingsFilter = ['!=', ['get', 'hide_3d'], true];

/// During preview and guidance the charcoal roofs stand out against the white streets.
Map<String, Object> mapLibreBuildingsPaint({required bool night, bool guiding = false}) => {
  'fill-extrusion-color': ['interpolate', ['linear'], ['to-number', ['get', 'render_height'], 6],
    for (final (height, day, dark, charcoal) in const [
      (0, '#d9d9d9', '#2a2d31', '#66696c'), (6, '#d4d4d4', '#33353a', '#5a5d60'),
      (13, '#d1d1d1', '#393c41', '#55585c'), (26, '#cbcbcb', '#43464b', '#4c4f53'),
      (50, '#c7c7c7', '#4c5055', '#45484c'), (100, '#bfbfbf', '#55595d', '#3b3e42'),
    ]) ...[height, night ? dark : guiding ? charcoal : day]],
  'fill-extrusion-height': ['interpolate', ['linear'], ['zoom'], mapLibreBuildingsFrom, 0, 15.75,
    ['to-number', ['get', 'render_height'], 6]],
  'fill-extrusion-base': ['interpolate', ['linear'], ['zoom'], mapLibreBuildingsFrom, 0, 15.75,
    ['to-number', ['get', 'render_min_height'], 0]],
  'fill-extrusion-opacity': guiding ? 1.0 : 0.94,
  'fill-extrusion-vertical-gradient': true,
};

/// What is drawn on the map goes through sources of its own, over the streets.
const _linesSource = 'ouimoon-lignes', _endsSource = 'ouimoon-reperes', _carSource = 'ouimoon-voiture',
    _peopleSource = 'ouimoon-personnes', _roadSource = 'ouimoon-signalements';

Map<String, dynamic> _shapes(Iterable<Map<String, dynamic>> features) => {'type': 'FeatureCollection', 'features': features.toList()};

List<double> _lngLat(RidePoint p) => [p.longitude, p.latitude];

/// Only the previewed or guided route gets a high contrast edge. Quotes, other offers and the passenger's yellow line
/// keep their own colours. A pickup leg stays above the return trip on a shared street.
@visibleForTesting
Map<String, dynamic> mapLibreLines(List<RidePath> paths, {bool follow = false, bool night = false, RidePath? preview}) {
  final ink = night ? Colors.white : const Color(0xFF090909);
  final edge = night ? const Color(0xFF111215) : Colors.white;
  final passengerInk = night ? const Color(0xFF4B91FF) : const Color(0xFF145EDF);
  final features = <Map<String, dynamic>>[];
  for (final (i, path) in paths.indexed) {
    if (path.points.length < 2 || (!follow && path.name == RidePath.toPassenger)) continue;
    final passenger = path.name == RidePath.toPassenger || path.aboard;
    final approach = path.name == RidePath.toClient || path.name == RidePath.toPassenger;
    final guiding = follow && (passenger || approach || path.name == 'normal' || path.name == 'combine');
    final selected = !follow && identical(preview, path);
    final colour = selected ? passengerInk : guiding ? (passenger || approach ? passengerInk : ink) : path.color;
    features.add(_line(selected || approach ? paths.length : i, path.points, colour,
        selected ? 9 : path.width + (guiding ? 3 : 0), edge: guiding || selected ? edge : null));
  }
  return _shapes(features);
}

Map<String, dynamic> _line(int rank, List<RidePoint> points, Color colour, int width, {Color? edge}) => {
  'type': 'Feature',
  'properties': {'rang': rank, 'largeur': width, 'couleur': _hexColour(colour), 'opacite': colour.a,
    'trait': edge == null ? width : width - 3,
    if (edge != null) 'contour': width + 2,
    if (edge != null) 'bord': _hexColour(edge)},
  'geometry': {'type': 'LineString', 'coordinates': [for (final p in points) _lngLat(p)]},
};

String _hexColour(Color colour) => '#${(colour.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// A mark of [points], each with the picture it shows and how far it is turned from the north.
@visibleForTesting
Map<String, dynamic> mapLibreMarks(Map<String, RidePoint?> points, {double heading = 0}) => _shapes(_marks(points, heading));

Iterable<Map<String, dynamic>> _marks(Map<String, RidePoint?> points, double heading) => [
  for (final MapEntry(key: picture, value: at) in points.entries)
    if (at != null) _mark(picture, at, heading),
];

Map<String, dynamic> _mark(String picture, RidePoint at, double heading, {Map<String, Object> more = const {}}) => {
  'type': 'Feature',
  'properties': {'image': picture, 'cap': heading, ...more},
  'geometry': {'type': 'Point', 'coordinates': _lngLat(at)},
};

/// The car and the yellow line left in front of it, in one drawing: the line never runs ahead of the car that eats it.
/// [picture]: the passenger's driver (« voiture ») or the driver's own arrow while he looks around (« fleche »).
@visibleForTesting
Map<String, dynamic> mapLibreCar(RidePoint? car, double heading, List<RidePoint>? left, {String picture = 'voiture'}) => _shapes([
  if (car != null && left != null) ...[
    _line(0, left, RidePath.yellowEdge, RidePath.edgeWidth),
    _line(1, left, RidePath.yellow, 6),
  ],
  ..._marks({picture: car}, heading),
]);

/// The driver's clients (blue) and the possible ones (orange), their figure standing over their place.
@visibleForTesting
Map<String, dynamic> mapLibrePeople(List<RidePoint> clients, List<RidePoint> prospects,
    {List<RidePoint> nearbyCars = const [], Set<RidePoint> offWay = const {}}) => _shapes([
  for (final cell in nearbyCars) _mark('voiture-proche', cell, 0, more: {'rang': 0}),
  for (final client in clients) _mark('client', client, 0, more: {'rang': 2}),
  for (final prospect in prospects) _mark(offWay.contains(prospect) ? 'hors-chemin' : 'possible', prospect, 0, more: {'rang': 1}),
]);

/// The road reports (drivers only): the sign of their kind (see [paintRoadSign]); each knows its report.
@visibleForTesting
Map<String, dynamic> mapLibreRoad(List<RoadReportView> reports) => _shapes([
  for (final report in reports)
    _mark(roadSignPicture(report.kind, confirmed: report.confirmed), report.point, 0,
        more: {'signalement': report.reportId, 'rang': report.confirmed ? 2 : 1}),
]);

const _signalementsLayer = 'ouimoon-signalements';

/// The layers over the streets, from the lowest.
final _ourLayers = <(String, String, String, Map<String, Object>, Object?)>[
  // (layer, source, kind, properties, filter)
  ('ouimoon-guidage-bord', _linesSource, 'line', {'line-cap': 'round', 'line-join': 'round',
    'line-color': ['get', 'bord'], 'line-width': ['get', 'contour']}, ['has', 'bord']),
  ('ouimoon-lignes', _linesSource, 'line', {'line-cap': 'round', 'line-join': 'round', 'line-sort-key': ['get', 'rang'],
    'line-color': ['get', 'couleur'], 'line-width': ['get', 'trait'],
    'line-opacity': ['get', 'opacite']}, null),
  ('ouimoon-voiture-trait', _carSource, 'line', {'line-cap': 'round', 'line-join': 'round', 'line-sort-key': ['get', 'rang'],
    'line-color': ['get', 'couleur'], 'line-width': ['get', 'largeur'], 'line-opacity': ['get', 'opacite']},
    ['==', ['geometry-type'], 'LineString']),
  ('ouimoon-reperes', _endsSource, 'symbol', {'icon-image': ['get', 'image'], 'icon-allow-overlap': true,
    'icon-ignore-placement': true, 'icon-rotation-alignment': 'viewport'}, ['!=', ['get', 'image'], 'moi']),
  // The driver's own arrow points where the car goes, like the arrow of the guidance.
  ('ouimoon-moi', _endsSource, 'symbol', {'icon-image': ['get', 'image'], 'icon-rotate': ['get', 'cap'], 'icon-allow-overlap': true,
    'icon-ignore-placement': true, 'icon-rotation-alignment': 'map', 'icon-pitch-alignment': 'viewport'}, ['==', ['get', 'image'], 'moi']),
  (_signalementsLayer, _roadSource, 'symbol', {'icon-image': ['get', 'image'], 'icon-allow-overlap': true,
    'icon-ignore-placement': true, 'symbol-sort-key': ['get', 'rang']}, null),
  ('ouimoon-personnes', _peopleSource, 'symbol', {'icon-image': ['get', 'image'], 'icon-allow-overlap': true,
    'icon-ignore-placement': true, 'icon-anchor': 'bottom', 'symbol-sort-key': ['get', 'rang']}, null),
  // The vehicle lies on the map. The arrow remains circular while panning and rotates with the road.
  ('ouimoon-voiture', _carSource, 'symbol', {'icon-image': ['get', 'image'], 'icon-rotate': ['get', 'cap'],
    'icon-allow-overlap': true, 'icon-ignore-placement': true, 'icon-rotation-alignment': 'map', 'icon-pitch-alignment': 'map'},
    ['==', ['get', 'image'], 'voiture']),
  ('ouimoon-fleche', _carSource, 'symbol', {'icon-image': ['get', 'image'], 'icon-rotate': ['get', 'cap'],
    'icon-allow-overlap': true, 'icon-ignore-placement': true, 'icon-rotation-alignment': 'map', 'icon-pitch-alignment': 'viewport'},
    ['==', ['get', 'image'], 'fleche']),
];

/// Our places, with their pictures, drawn according to the moment (founder, 19 December 2026: « laisse les emoji, la map est
/// bonne, mais adapte-la selon la situation »): all of them while one looks at the map, only the big landmarks (hospitals,
/// markets, stations, universities, stadiums, towns) once a trip is drawn, none in the driving view. The search knows all.
enum PlacesShown { all, landmarks, none }

PlacesShown placesShownFor({required bool driving, required bool trip}) =>
    driving ? PlacesShown.none : trip ? PlacesShown.landmarks : PlacesShown.all;

/// Room left under the map's sources in navigation: the thumb row (a 64 high button, its 10 below) and a little air.
const mapLibreThumbRoom = 84.0;

/// What a landmark weighs at least (tools/lieux/construire.py: hospital and market 68, station 66, town 100).
const landmarkWeight = 60;

/// The filter of our places' layer: null shows them all.
Object? mapLibrePlacesFilter(PlacesShown shown) => switch (shown) {
  PlacesShown.all => null,
  PlacesShown.landmarks => ['>=', ['to-number', ['get', 'rang']], landmarkWeight],
  // Visibility is already set to 'none'. A numeric comparison without an
  // expression is read as a legacy property filter and rejected by GL JS.
  PlacesShown.none => null,
};

/// The names of our own list, in the place of the map's own points of interest, which are far fewer: same rules as on the
/// Mapbox map, in OpenFreeMap's letters.
Map<String, Object> mapLibrePlacesLayout() {
  final layout = Map<String, Object>.of(placesNames(night: false)['layout']! as Map<String, Object>);
  layout['text-font'] = ['Noto Sans Regular'];
  return layout;
}

Map<String, Object> mapLibrePlacesPaint({required bool night}) =>
    Map.of(placesPaint(night: night))..removeWhere((key, _) => key.endsWith('emissive-strength'));

/// Place the two quote labels on the visible map. Keep both markers clear even if a trip is very short.
@visibleForTesting
(Rect?, Rect?) mapLibreLabelRects(Offset origin, Offset destination, Rect free) {
  if (free.height < 30 || free.width < 80) return (null, null);
  final width = math.min(148.0, free.width * 0.48);
  final marks = [for (final p in [origin, destination]) Rect.fromCircle(center: p, radius: 15)];
  List<Rect> positions(Offset p, {required bool above}) {
    if (!free.inflate(20).contains(p)) return [];
    final left = (p.dx - width / 2).clamp(free.left, free.right - width).toDouble();
    final up = Rect.fromLTWH(left, p.dy - 48, width, 30);
    final down = Rect.fromLTWH(left, p.dy + 18, width, 30);
    return [
      for (final box in [
        if (above) ...[up, down] else ...[down, up],
        Rect.fromLTWH(p.dx + 18, p.dy - 15, width, 30),
        Rect.fromLTWH(p.dx - 18 - width, p.dy - 15, width, 30),
      ])
        if (free.intersect(box) == box && !marks.any(box.overlaps)) box,
    ];
  }
  final starts = positions(origin, above: false), ends = positions(destination, above: true);
  for (final start in starts) {
    for (final end in ends) {
      if (!start.inflate(5).overlaps(end)) return (start, end);
    }
  }
  return starts.isNotEmpty ? (starts.first, null) : (null, ends.firstOrNull);
}

Widget _quoteBubble(Rect rect, String name, {required bool square}) =>
    Positioned.fromRect(rect: rect, child: DecoratedBox(
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
          boxShadow: OuimoonGlass.shadows(dark: false)),
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Row(children: [
        Icon(square ? Icons.square_rounded : Icons.circle, color: Colors.black, size: 9),
        const SizedBox(width: 6),
        Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: Colors.black))),
      ])),
    ));

/// The passenger's driver, seen from above while the map turns under him: the same car as on the still map.
class _GuidedCar extends CustomPainter {
  const _GuidedCar(this.colour);
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 72);
    paintCarFromAbove(canvas, colour);
  }

  @override
  bool shouldRepaint(_GuidedCar old) => old.colour != colour;
}

/// The same ringed marker is used on the screen and on the map when panning away.
class _GuidanceArrow extends CustomPainter {
  const _GuidanceArrow();
  static const size = 60.0;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(size.width / _GuidanceArrow.size);
    const ink = Color(0xFF090909);
    canvas.drawCircle(const Offset(0, 2), 25, Paint()
      ..color = const Color(0x57000000)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
    canvas.drawCircle(Offset.zero, 26, Paint()..color = Colors.white);
    canvas.drawCircle(Offset.zero, 24, Paint()..color = ink);
    canvas.drawCircle(Offset.zero, 21.5, Paint()..color = Colors.white);
    final arrow = Path()
      ..moveTo(0, -15)
      ..lineTo(11, 12)
      ..lineTo(0, 7)
      ..lineTo(-11, 12)
      ..close();
    canvas.drawPath(arrow, Paint()..color = ink);
    canvas.drawPath(arrow, Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 3);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GuidanceArrow old) => false;
}

class _MapLibreRideMap extends StatefulWidget {
  const _MapLibreRideMap({required this.origin, required this.destination, required this.onTap, required this.paths,
      this.clients = const [], this.prospects = const [], this.follow = false, this.heading, this.driver, this.carColour,
      this.onCentre, this.onLongPress});
  final RidePoint? origin, destination, driver;
  final void Function(RidePoint point) onTap;
  final void Function(RidePoint point)? onLongPress;
  final void Function(RidePoint centre)? onCentre;
  final String? carColour;
  final List<RidePath> paths;
  final List<RidePoint> clients, prospects;
  final bool follow;
  final double? heading;
  @override
  State<_MapLibreRideMap> createState() => _MapLibreRideMapState();
}

class _MapLibreRideMapState extends State<_MapLibreRideMap> with TickerProviderStateMixin {
  ml.MapLibreMapController? _map;
  bool _ready = false;

  // The car glides from one position to the next and turns to where it goes, instead of jumping every few seconds.
  late final AnimationController _glide;
  RidePoint? _shown, _glideFrom;
  double _shownHeading = 0, _headingFrom = 0, _headingTo = 0;
  Duration _positionAt = Duration.zero, _drawnAt = Duration.zero;
  static const _drawEvery = Duration(milliseconds: 49);
  // In navigation only the camera moves: 30 times a second, smooth to the eye and bearable for a phone all day long.
  static const _rideEvery = Duration(milliseconds: 31);
  static const _turnTime = Duration(seconds: 1);
  static const _tooFar = 1500.0;

  // The passenger's map follows the car until he moves it; « Recentrer » follows it again.
  bool _tracking = true;
  // In navigation the driver's own gesture holds the camera; « Recentrer », or a while without a touch, frees it. The
  // driver's page shares the notifier to show its button ([DrivingView]).
  final _ownHeld = ValueNotifier(false);
  ValueNotifier<bool>? _heldHere;
  ValueNotifier<bool> get _held => _heldHere ?? _ownHeld;
  Duration _heldAt = Duration.zero;
  // The map coming down behind the car, then riding with it.
  late final AnimationController _arriving;
  CameraPosition? _arrivingFrom;
  bool _riding = false;
  bool _flat = false;
  RidePreview3D? _previewSettings;
  bool _overview = false, _panned = false;
  bool get _preview => !widget.follow && (_previewSettings?.active ?? false);
  double get _previewBottom => (_previewSettings?.bottom ?? 0) > 0 ? _previewSettings!.bottom : _covered;
  // For a driver, origin is the driver's position. The offer itself starts at the first passenger.
  RidePoint? get _pickup => widget.prospects.firstOrNull ?? widget.origin;
  RidePath? get _previewPath => _preview ? _previewRoad(widget) : null;

  static RidePath? _previewRoad(_MapLibreRideMap map) {
    final pickup = map.prospects.firstOrNull ?? map.origin;
    if (pickup == null) return null;
    // If the first offer has no route, a later offer must not take its place.
    return map.paths.where((p) => p.name == 'client' && p.points.length > 1
        && (map.prospects.isEmpty || metresBetween(pickup, p.points.first) <= WayLeft.offRoad)).firstOrNull;
  }

  CameraPosition _previewCamera() => mapLibrePreviewCamera(
      pickup: _pickup, destination: widget.destination, road: _previewPath?.points ?? const [],
      driver: widget.prospects.isEmpty ? null : widget.origin, size: _size, safe: MediaQuery.paddingOf(context),
      bottom: _previewBottom, overview: _overview, flat: _flat);
  // A local day/night change on this map never changes the account theme.
  bool? _mapNight;
  DrivingView? _driving;
  EdgeInsets get _inset => widget.follow ? _driving?.inset ?? EdgeInsets.zero : EdgeInsets.zero;
  // The canvas extends under the floating bar. A landscape dashboard still takes the left side.
  Size _size = Size.zero;
  double _barHeight = 0, _safeTop = 0;

  // How much of the bottom of the map the page's panel hides: the sources and « Recentrer » stay above it.
  double _covered = 0;
  double? _width;
  Timer? _turning, _folding;
  // Google's way of writing a camera (its zoom levels), for the sums every map shares.
  late CameraPosition _camera;
  // Reposition quote labels as the camera moves, without rebuilding the platform map.
  late final _quoteCamera = ValueNotifier<CameraPosition>(_camera);

  @override
  void initState() {
    super.initState();
    ml.MapLibreMap.webLibrarySource ??= mapLibreJs;
    _glide = AnimationController(vsync: this)..addListener(_drawGlide);
    _arriving = AnimationController(vsync: this, duration: drivingArrival)..addListener(_arrive);
    _ownHeld.addListener(_heldChanged);
    _shown = widget.driver;
    _shownHeading = _headingTo = widget.heading ?? 0;
    _positionAt = _now;
    final place = widget.origin ?? widget.destination;
    _camera = place != null && !(widget.origin != null && widget.destination != null)
        ? mapLibrePlaceCamera(place) : mapLibreCityCamera;
  }

  @override
  void dispose() {
    coverMapSources(this, null);
    _turning?.cancel();
    _quoteCamera.dispose();
    _folding?.cancel();
    _heldHere?.removeListener(_heldChanged);
    _ownHeld.dispose();
    _arriving.dispose();
    _glide.dispose();
    super.dispose();
  }

  Duration get _now => WidgetsBinding.instance.currentSystemFrameTimeStamp;

  bool get _night => _mapNight ?? (Theme.of(context).brightness == Brightness.dark);

  void _created(ml.MapLibreMapController map) => _map = map;

  /// The streets are there (at the opening, and again when the day or night map replaces the other): our sources, our
  /// drawings and our layers go over them.
  int _styleVersion = 0;
  Future<void> _styled() async {
    final map = _map;
    if (map == null || !mounted) return;
    _ready = false;
    _linesDrawn = _endsDrawn = _peopleDrawn = _roadDrawn = null;
    _placesDrawn = null;
    _buildingsDrawn = null;
    _picturesAtNight = null;
    _carDrawn = null;
    final night = _night;
    final version = ++_styleVersion;
    bool current() => mounted && version == _styleVersion && _map == map;
    Future<void> install(String name, Future<void> Function() action) async {
      if (!current()) return;
      try {
        await action();
      } catch (e) {
        // Never log a route, street or coordinates in production.
        if (const bool.fromEnvironment('QA_MAP')) debugPrint('MapLibre $name $e');
      }
    }

    // No point of interest, device-specific icon or extruded building can
    // prevent the route from being installed. Keep the route over the buildings.
    for (final source in [_linesSource, _endsSource, _carSource, _peopleSource, _roadSource]) {
      await install(source, () => map.addGeoJsonSource(source, _shapes(const [])));
    }
    for (final (id, source, kind, properties, filter) in _ourLayers) {
      await install(id, () => map.addLayer(source, id, kind == 'line' ? ml.LineLayerProperties.fromJson(properties)
          : ml.SymbolLayerProperties.fromJson(properties), filter: filter));
    }
    if (!current()) return;
    await install('lignes', () => _drawLines(version));
    await install('bâtiments', () => _raiseBuildings(map, night));
    await install('client', () => _picture('client', const Size(64, 84), 28, (c) => paintPersonFigure(c, RidePath.blue)));
    await install('possible', () => _picture('possible', const Size(64, 84), 28, (c) => paintPersonFigure(c, RidePath.orange)));
    await install('hors-chemin', () => _picture('hors-chemin', const Size(64, 84), 28, (c) => paintPersonFigure(c, RidePath.orange, hollow: true)));
    await install('proche', () => _picture('voiture-proche', const Size(72, 120), 18, (c) => paintCarFromAbove(c, const Color(0xFFA6AFB9))));
    // Drivers only: nothing drawn for a passenger, who sees no report.
    if (mounted && RoadMarks.maybeOf(context) != null) {
      for (final kind in roadReportKinds) {
        for (final sure in [true, false]) {
          final name = roadSignPicture(kind, confirmed: sure);
          await install(name, () => _picture(name, roadSignCanvas, roadSignWidth, (c) => paintRoadSign(c, kind, confirmed: sure)));
        }
      }
    }
    await install('flèche', () => _picture('fleche', const Size.square(120), _GuidanceArrow.size,
        (canvas) => const _GuidanceArrow().paint(canvas, const Size.square(120))));
    await install('points', () => _hideTheirPlaces(map));
    await install('lieux', () => _namePlaces(map, night));
    if (!current()) return;
    _ready = true;
    if (_folding == null) _foldSourcesLater();
    _draw();
    _afterLayout(() {
      _panelMoved();
      if (!widget.follow) {
        _open();
      } else if (!_held.value) {
        // A day/night switch should not replay the arrival or pull a panned map back to the car.
        if (_riding && widget.driver != null) {
          _look(_behindCar());
        } else {
          _navigate();
        }
      }
    });
  }

  /// The sources fold into their « i » button five seconds after the opening, as OpenStreetMap's rules allow (founder,
  /// 20 December 2026: « faut enlever cette écriture »); tried again each second while the map has not written them yet.
  void _foldSourcesLater([int tries = 0]) {
    _folding = Timer(tries == 0 ? mapSourcesShown : const Duration(seconds: 1), () {
      if (mounted && !foldMapSources() && tries < 10) _foldSourcesLater(tries + 1);
    });
  }

  /// OpenFreeMap's points of interest are few and often old: ours take their place.
  Future<void> _hideTheirPlaces(ml.MapLibreMapController map) async {
    for (final id in await map.getLayerIds()) {
      if (id is String && id.startsWith('poi')) await map.setLayerVisibility(id, false);
    }
  }

  /// Our own places over the streets. Without our server (tests, a build without address) the map has no names of places.
  Future<void> _namePlaces(ml.MapLibreMapController map, bool night) async {
    final site = kIsWeb ? Uri.base : LocalApiConfiguration.fromDefines().baseUri;
    if (site == null) return;
    final source = placesSource(site);
    await map.addSource(placesLayer, ml.VectorSourceProperties(tiles: [...source['tiles']! as List<String>],
        minzoom: (source['minzoom']! as int).toDouble(), maxzoom: (source['maxzoom']! as int).toDouble(),
        attribution: source['attribution']! as String));
    for (final MapEntry(key: kind, value: (icon, colour)) in placeKinds.entries) {
      await _picture('lieu-$kind', const Size(40, 40), 20, (c) => paintPlace(c, icon, colour));
    }
    await map.addSymbolLayer(placesLayer, placesLayer,
        ml.SymbolLayerProperties.fromJson({...mapLibrePlacesLayout(), ...mapLibrePlacesPaint(night: night)}),
        sourceLayer: 'lieux', minzoom: 11.5, belowLayerId: 'ouimoon-guidage-bord',
        filter: mapLibrePlacesFilter(_placesShown));
    if (_placesShown == PlacesShown.none) await map.setLayerVisibility(placesLayer, false);
    _placesDrawn = _placesShown;
  }

  /// Only the extrusion changes. In 2D the original footprints in the street style remain visible.
  static const _buildings = 'ouimoon-batiments';
  (bool, bool)? _buildingsDrawn;

  Future<void> _raiseBuildings(ml.MapLibreMapController map, bool night) async {
    final mode = (widget.follow || _preview, (widget.follow || _preview) && _flat);
    if (_buildingsDrawn == mode) return;
    final properties = ml.FillExtrusionLayerProperties.fromJson({
      ...mapLibreBuildingsPaint(night: night, guiding: mode.$1),
      'visibility': mode.$2 ? 'none' : 'visible',
    });
    if (_buildingsDrawn == null) {
      await map.addFillExtrusionLayer('openmaptiles', _buildings, properties, sourceLayer: 'building',
          minzoom: mapLibreBuildingsFrom, filter: mapLibreBuildingsFilter, belowLayerId: 'ouimoon-guidage-bord');
    } else {
      await map.setLayerProperties(_buildings, properties);
    }
    _buildingsDrawn = mode;
  }


  // ---- What is drawn on the map ----

  bool _drawing = false, _again = false;

  /// Draws the lines and the marks; asked again while it draws, it starts over once, with the latest.
  Future<void> _draw() async {
    if (!_ready) return;
    if (_drawing) { _again = true; return; }
    _drawing = true;
    try {
      do {
        _again = false;
        await _drawOnce();
      } while (_again && mounted && _ready);
    } catch (_) {
      // The map was replaced meanwhile (day and night): it draws everything again once its streets are there.
    } finally {
      _drawing = false;
    }
  }

  String? _linesDrawn, _endsDrawn, _peopleDrawn, _roadDrawn;
  bool? _picturesAtNight;
  Color? _carDrawn;

  /// Fills [source] when [shapes] changed since the last time; returns what is drawn now.
  Future<String> _fill(String source, Map<String, dynamic> shapes, String? drawn) async {
    final written = jsonEncode(shapes);
    if (written != drawn) await _map!.setGeoJsonSource(source, shapes);
    return written;
  }

  /// Gives the map a drawing made on [canvas], shown [width] points wide.
  Future<void> _picture(String name, Size canvas, double width, void Function(Canvas canvas) paint) async {
    final recorder = ui.PictureRecorder();
    paint(Canvas(recorder));
    final image = await recorder.endRecording().toImage(canvas.width.toInt(), canvas.height.toInt());
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await _map!.addImage(name, png!.buffer.asUint8List(), false, canvas.width / width);
  }

  PlacesShown get _placesShown => placesShownFor(driving: widget.follow || _preview,
      trip: widget.paths.isNotEmpty || widget.driver != null);
  PlacesShown? _placesDrawn;

  Future<void> _drawLines(int version) async {
    final drawn = await _fill(_linesSource, mapLibreLines(widget.paths, follow: widget.follow, night: _night,
        preview: _previewPath), _linesDrawn);
    if (version == _styleVersion && mounted) _linesDrawn = drawn;
  }

  Future<void> _drawOnce() async {
    final night = _night;
    final shown = _placesShown;
    if (_placesDrawn != null && shown != _placesDrawn) {
      try {
        await _map!.setLayerVisibility(placesLayer, shown != PlacesShown.none);
        if (shown != PlacesShown.none) await _map!.setLayerFilter(placesLayer, mapLibrePlacesFilter(shown));
        _placesDrawn = shown;
      } catch (e) {
        debugPrint('Ouimoon carte, lieux : $e'); // tried again at the next drawing; the lines are drawn all the same
      }
    }
    if (_buildingsDrawn != null) {
      try {
        await _raiseBuildings(_map!, night);
      } catch (e) {
        debugPrint('Ouimoon carte, bâtiments : $e');
      }
    }
    await _drawLines(_styleVersion);
    if (night != _picturesAtNight) {
      _picturesAtNight = night;
      await _picture('depart', const Size(48, 48), 24, (c) => paintEndMark(c, square: false, night: night));
      await _picture('arrivee', const Size(48, 48), 24, (c) => paintEndMark(c, square: true, night: night));
      await _picture('moi', const Size(48, 48), 38, paintOwnMark);
    }
    if (!mounted) return;
    final road = RoadMarks.maybeOf(context);
    // In navigation the car arrow already shows where the driver starts from.
    _endsDrawn = await _fill(_endsSource,
        mapLibreMarks({
          // A driver waiting for a ride: his own place, larger than the meeting points of the others.
          road == null ? 'depart' : 'moi': widget.follow ? null : widget.origin,
          // The passenger's driver comes to the meeting point: a ring, as before he set off; the square is where one goes.
          _toMeeting ? 'depart' : 'arrivee': widget.destination,
        }, heading: widget.heading ?? 0), _endsDrawn);
    if (!mounted) return;
    final cells = widget.driver == null && !widget.follow ? NearbyCarsLayer.of(context) : const <RidePoint>[];
    _peopleDrawn = await _fill(_peopleSource, mapLibrePeople(widget.clients, widget.prospects, nearbyCars: cells, offWay: OffWayClients.of(context)), _peopleDrawn);
    if (!mounted) return;
    _roadDrawn = await _fill(_roadSource, mapLibreRoad(road?.reports ?? const []), _roadDrawn);
    final colour = carPaint(widget.carColour);
    if (widget.driver != null && (!widget.follow || _passengers) && colour != _carDrawn) {
      _carDrawn = colour;
      await _picture('voiture', const Size(72, 120), 30, (c) => paintCarFromAbove(c, colour));
    }
    await _placeCar();
  }

  /// The passenger's own ride: his driver is a car in its colour on every view, never the arrow of the person driving.
  bool get _passengers => widget.paths.any((p) => p.aboard || p.name == RidePath.toPassenger);
  bool get _toMeeting => widget.follow && widget.paths.any((p) => p.name == RidePath.toPassenger);

  bool _placing = false, _placeAgain = false;
  WayLeft? _way;

  /// The car alone, at its latest place: several times a second while it glides. In navigation the arrow is drawn over
  /// the map by the app ([_GuidanceArrow]), except while the driver looks around.
  Future<void> _placeCar() async {
    if (!_ready) return;
    if (_placing) { _placeAgain = true; return; }
    _placing = true;
    try {
      do {
        _placeAgain = false;
        final car = widget.driver == null ? null : _shown;
        if (widget.follow) {
          await _map!.setGeoJsonSource(_carSource, mapLibreCar(_riding ? null : car, _shownHeading, null, picture: _passengers ? 'voiture' : 'fleche'));
        } else {
          _way = _wayOf(widget.paths, _way);
          await _map!.setGeoJsonSource(_carSource, mapLibreCar(car, _shownHeading, car == null ? null : _way?.from(car)));
        }
      } while (_placeAgain && mounted && _ready);
    } catch (_) {
      // Replaced meanwhile: drawn again with the new streets.
    } finally {
      _placing = false;
    }
  }

  // ---- The car ----

  /// The car moved or turned: it glides there from where it is drawn now. At once when it was not on the map yet, when
  /// the phone asks for no animation, or when it is too far for a drive.
  void _moveCar(_MapLibreRideMap old) {
    final car = widget.driver, last = old.driver;
    if (car == null) {
      _glide.stop();
      _shown = null;
      _shownHeading = _headingTo = 0;
      _tracking = true;
      _arriving.stop();
      _riding = false;
      _afterLayout(() => _held.value = false);
      return;
    }
    final heading = widget.follow ? widget.heading ?? _headingTo
        : last == null ? _headingTo : headingAfterMove(last, car, _headingTo);
    final opened = widget.follow && !old.follow;
    final now = _now;
    final back = widget.follow && _held.value && now - _heldAt >= drivingLookAround;
    if (car == last && heading == _headingTo && !opened && !back) return;
    final since = now - _positionAt;
    if (car != last) _positionAt = now;
    _headingTo = heading;
    final from = _shown;
    if (from == null || opened || MediaQuery.disableAnimationsOf(context) || metresBetween(from, car) > _tooFar) {
      _glide.stop();
      _shown = car;
      _shownHeading = heading;
      if (widget.follow && (opened || back || (!_riding && !_held.value && !_arriving.isAnimating))) {
        _afterLayout(_navigate);
      } else if (_riding) {
        _look(_behindCar());
      }
      _placeCar();
      return;
    }
    _glideFrom = from;
    _headingFrom = _shownHeading;
    _drawnAt = -_drawEvery;
    _glide.duration = glideFor(since);
    _glide.forward(from: 0);
    if (back) _afterLayout(_navigate);
  }

  void _drawGlide() {
    final elapsed = _glide.lastElapsedDuration ?? Duration.zero, car = widget.driver, from = _glideFrom;
    final every = widget.follow && !_held.value ? _rideEvery : _drawEvery;
    if (car == null || from == null || (_glide.value < 1 && elapsed - _drawnAt < every)) return;
    _drawnAt = elapsed;
    _shown = lerpRidePoint(from, car, _glide.value);
    _shownHeading = lerpHeading(_headingFrom, _headingTo, _glide.value * _glide.duration!.inMilliseconds / _turnTime.inMilliseconds);
    // Navigation: the map alone moves, under an arrow that stays in place; nothing else is drawn again.
    if (widget.follow && _riding) {
      _look(_behindCar());
    } else {
      _placeCar();
    }
  }

  // ---- The camera ----

  ml.CameraPosition _theirs(CameraPosition view) => ml.CameraPosition(target: ml.LatLng(view.target.latitude, view.target.longitude),
      zoom: mapLibreZoom(view.zoom), tilt: view.tilt, bearing: view.bearing);

  void _moved(ml.CameraPosition position) {
    _camera = CameraPosition(target: LatLng(position.target.latitude, position.target.longitude), zoom: position.zoom + 1,
        tilt: position.tilt, bearing: position.bearing);
    if (mounted && !widget.follow) _quoteCamera.value = _camera;
    // At each movement rather than once the map is still: « still » waits for every street to be downloaded.
    widget.onCentre?.call(RidePoint(position.target.latitude, position.target.longitude));
  }

  void _goTo(CameraPosition view, {bool now = false}) {
    final map = _map;
    if (map == null || !_ready) return;
    final update = ml.CameraUpdate.newCameraPosition(_theirs(view));
    now || MediaQuery.disableAnimationsOf(context) ? map.moveCamera(update)
        : map.animateCamera(update, duration: const Duration(milliseconds: 800));
  }

  /// Navigation: the camera at once (several times a second, never animated by the map itself).
  void _look(CameraPosition view) {
    final map = _map;
    if (map == null || !_ready) return;
    map.moveCamera(ml.CameraUpdate.newCameraPosition(_theirs(view)));
  }

  /// Navigation: the view from behind the car as it is drawn now, the road ahead towards the top, the car in the lower
  /// third of the part the driver's bar leaves free.
  CameraPosition _behindCar() => mapLibreGuidanceCamera(_shown ?? widget.driver!,
      height: _size.height, heading: _shownHeading, flat: _flat, covered: _barHeight, top: _safeTop);

  void _switchPerspective() {
    setState(() => _flat = !_flat);
    _draw();
    if (_preview && !_panned) {
      _open(now: false);
    } else if (_panned || _held.value) {
      // When looking around, change perspective where the person is looking without taking the map back.
      _goTo(CameraPosition(target: _camera.target, zoom: _camera.zoom, bearing: _camera.bearing,
          tilt: _flat ? 0 : drivingTilt));
    } else if (_riding && widget.driver != null) {
      _look(_behindCar());
    }
  }

  /// Down behind the car in one movement, when navigation starts or after the driver looked around; at once when the phone
  /// asks for no animation.
  void _navigate() {
    if (_map == null || widget.driver == null || !widget.follow) return;
    if (_held.value) {
      _held.value = false;
      return;
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _arriving.stop();
      _look(_behindCar());
      if (!_riding) setState(() => _riding = true);
      _placeCar();
      return;
    }
    _arrivingFrom = _camera;
    setState(() => _riding = false);
    _arriving.forward(from: 0);
  }

  void _arrive() {
    final from = _arrivingFrom;
    if (from == null || widget.driver == null || !widget.follow) return;
    _look(betweenViews(from, _behindCar(), Curves.easeInOutCubic.transform(_arriving.value)));
    if (_arriving.isCompleted) {
      setState(() => _riding = true);
      _placeCar();
    }
  }

  /// The driver's page says the map is held, or gives it back (« Recentrer »).
  void _heldChanged() {
    if (!mounted || !widget.follow) return;
    if (_held.value) {
      _arriving.stop();
      setState(() => _riding = false);
      _placeCar();
    } else if (!_riding && !_arriving.isAnimating) {
      _navigate();
    }
  }

  /// The part of the map the page leaves free, under the top of the screen and above its panel.
  Rect? get _free {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final strip = mapSourcesHeight();
    return mapLibreFree(box.size, top: MediaQuery.paddingOf(context).top, covered: _covered,
        sourcesTop: strip > 0 ? _sourcesLift + strip : 0);
  }

  /// How far above the bottom of the map its sources sit.
  double get _sourcesLift {
    if (_preview) return math.max(_previewBottom, MediaQuery.paddingOf(context).bottom) + 6;
    // The driver's page floats « Signaler sur la route » (64 high) just above its panel, and in navigation the thumb row
    // (« Urgence », the road report) above its bottom bar: the sources go over them.
    return widget.follow ? _inset.bottom + mapLibreThumbRoom
        : math.max(_covered, MediaQuery.paddingOf(context).bottom) + mapLibreNameRoom(riding: widget.driver != null)
            + (RoadMarks.maybeOf(context) != null ? 76 : 0);
  }

  void _show(List<RidePoint> points, {bool now = false, bool figures = false}) {
    final box = context.findRenderObject(), part = _free;
    if (part == null || points.isEmpty) return;
    // A client's figure stands above his place: room for it under the top of the screen.
    final margin = figures ? math.min(44.0, part.height / 4) :
        _TripLabels.maybeOf(context) != null ? math.min(68.0, part.height / 3) : 0.0;
    final free = Rect.fromLTRB(part.left, part.top + margin, part.right, part.bottom);
    final size = (box as RenderBox).size;
    _goTo(cameraOnLeaning(points, free: free, centre: size.center(Offset.zero), height: size.height, room: figures ? 0.78 : 0.85),
        now: now);
  }

  RidePoint? _goal(_MapLibreRideMap map) => passengerGoal(pickup: map.origin, destination: map.destination,
      aboard: map.paths.any((p) => p.aboard));

  /// What the map looks at when it opens, and each time the trip changes.
  void _open({bool now = true}) {
    if (widget.follow) return;
    if (_preview) {
      if (!_panned) {
        final view = _previewCamera();
        if (now) _quoteCamera.value = view;
        _goTo(view, now: now);
      }
      return;
    }
    final o = widget.origin, d = widget.destination, car = widget.driver;
    final all = [?o, ?d, for (final p in widget.paths) ...p.points, ...widget.clients, ...widget.prospects];
    if (car != null) {
      _show([car, ?_goal(widget)], now: now);
    } else if (widget.paths.isNotEmpty || widget.prospects.isNotEmpty || widget.clients.isNotEmpty) {
      _show(all, now: now, figures: widget.clients.isNotEmpty || widget.prospects.isNotEmpty);
    } else if (o != null && d != null) {
      _show([o, d], now: now);
    } else if (o != null && _alone) {
      final free = _free;
      _goTo(free == null ? mapLibrePlaceCamera(o) : mapLibreOwnCamera(o, free: free, size: context.size!), now: now);
    } else if (o != null || d != null) {
      _goTo(mapLibrePlaceCamera((o ?? d)!), now: now);
    }
  }

  /// The driver waiting for a ride: his own arrow and nothing to go to.
  bool get _alone => RoadMarks.maybeOf(context) != null && widget.driver == null && widget.origin != null && widget.destination == null
      && widget.paths.isEmpty && widget.clients.isEmpty && widget.prospects.isEmpty;

  /// The panel grew over the driver's arrow (independent review of 29 December 2026): the map goes up with it. An arrow
  /// he had moved out of sight himself stays where he left it.
  void _keepOwnInView(Rect? before) {
    final free = _free, size = context.size;
    if (!_alone || free == null || before == null || size == null) return;
    final spot = spotOnLeaningMap(widget.origin!, _camera, size.center(Offset.zero), height: size.height);
    if (before.contains(spot) && nearEdge(free, spot, margin: 0.08)) _open(now: false);
  }

  /// The car and where it goes stay in view; the map moves only when one of them nears an edge or could be seen closer.
  void _keepInView() {
    final car = widget.driver, box = context.findRenderObject(), free = _free;
    if (car == null || widget.follow || !_tracking || free == null) return;
    final size = (box as RenderBox).size, centre = size.center(Offset.zero), seen = [car, ?_goal(widget)];
    final framed = cameraOnLeaning([?_shown, ...seen], free: free, centre: centre, height: size.height);
    if (framed.zoom < _camera.zoom + 1
        && !seen.any((p) => nearEdge(free, spotOnLeaningMap(p, _camera, centre, height: size.height)))) {
      return;
    }
    _goTo(framed);
  }

  /// The person moves the map himself: the passenger's map stops following, the driver's waits for him.
  void _moveStarted(ml.CameraMoveReason reason) {
    if (reason == ml.CameraMoveReason.gesture) foldMapSources();
    if (_preview && reason == ml.CameraMoveReason.gesture && !_panned) setState(() => _panned = true);
    if (reason != ml.CameraMoveReason.gesture || widget.driver == null) return;
    if (widget.follow) {
      _heldAt = _now;
      _held.value = true;
      return;
    }
    if (_tracking) setState(() => _tracking = false);
  }

  void _recentre() {
    setState(() => _tracking = true);
    _open(now: false);
  }

  void _togglePreview() {
    setState(() {
      _overview = !_panned && !_overview && _pickup != null && (widget.destination != null || _previewPath != null);
      _panned = false;
    });
    _open(now: false);
  }

  void _afterLayout(VoidCallback action) {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) { if (mounted) action(); })
      ..ensureVisualUpdate();
  }

  /// The page's panel grew or shrank: the sources and « Recentrer » stay just above it.
  void _panelMoved() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final hidden = coveredBottom(context, box, box.size.width / 2);
    if (hidden == null || (hidden - _covered).abs() < 1) return;
    setState(() => _covered = hidden);
  }

  /// A touch on the map: a road report when it lands on one, else the page's own use of a touch.
  Future<void> _tapped(math.Point<double> spot, ml.LatLng at) async {
    foldMapSources();
    final road = RoadMarks.maybeOf(context), map = _map;
    if (road != null && road.reports.isNotEmpty && map != null) {
      try {
        final hits = await map.queryRenderedFeatures(spot, [_signalementsLayer], null);
        for (final hit in hits) {
          final properties = hit is Map ? hit['properties'] : null;
          final id = properties is Map ? properties['signalement'] : null;
          final report = road.reports.where((r) => r.reportId == id).firstOrNull;
          if (report != null) { road.onTap(report); return; }
        }
      } catch (_) {
        // Not found: the touch is the page's.
      }
    }
    widget.onTap(RidePoint(at.latitude, at.longitude));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final wasPreview = _preview;
    _previewSettings = RidePreview3D.maybeOf(context);
    if (wasPreview != _preview) {
      _flat = _overview = _panned = false;
      if (!widget.follow) _afterLayout(() => _open(now: false));
    }
    final driving = _driving = DrivingView.maybeOf(context);
    if (driving?.held != _heldHere) {
      _heldHere?.removeListener(_heldChanged);
      _heldHere = driving?.held;
      _heldHere?.addListener(_heldChanged);
    }
    // The road reports or the theme changed.
    if (_ready) _draw();
  }

  static String _signature(_MapLibreRideMap map) => [
    _pathsSignature(map.paths),
    for (final p in map.prospects) '${p.latitude}:${p.longitude}',
    for (final p in map.clients) '${p.latitude}:${p.longitude}',
  ].join('|');

  @override
  void didUpdateWidget(_MapLibreRideMap old) {
    super.didUpdateWidget(old);
    if (!_preview && !widget.follow && (old.follow || widget.paths.isEmpty)) _mapNight = null;
    if (!_preview && !widget.follow) _flat = false;
    if (widget.follow && !old.follow) _flat = _overview = _panned = false;
    _moveCar(old);
    _draw();
    final o = widget.origin, d = widget.destination, car = widget.driver;
    if (widget.follow) {
      if (!old.follow) _afterLayout(_navigate);
      return;
    }
    if (old.follow) {
      // Leaving guidance: restore the overview in the room left by the page's panel.
      _arriving.stop();
      _riding = false;
      _tracking = true;
      _afterLayout(() {
        _held.value = false;
        if (widget.follow) return;
        _panelMoved();
        if (widget.driver != null || widget.origin != null || widget.destination != null || widget.paths.isNotEmpty) {
          _open(now: false);
        } else {
          _goTo(CameraPosition(target: _camera.target, zoom: 15, tilt: mapLibreTilt));
        }
      });
      return;
    }
    if (_preview) {
      final changed = _pickup != (old.prospects.firstOrNull ?? old.origin) || d != old.destination;
      if (changed) _overview = _panned = false;
      if (changed || !listEquals(_previewPath?.points, _previewRoad(old)?.points)) {
        _afterLayout(() => _open(now: false));
      }
      return;
    }
    final look = car != old.driver || _goal(widget) != _goal(old);
    final trip = car == null && (o != old.origin || d != old.destination || _signature(widget) != _signature(old));
    final covered = _covered;
    _afterLayout(() {
      final before = _free;
      _panelMoved();
      // The width only: the keyboard also changes the height.
      final width = context.size?.width, turned = _width != null && _width != width;
      _width = width;
      if (turned) {
        // The phone was turned: the whole view is chosen again once the panel and the map have taken their new size,
        // unless the person moved the map himself.
        _turning?.cancel();
        _turning = Timer(const Duration(milliseconds: 700), () {
          if (!mounted) return;
          _panelMoved();
          if (widget.driver == null || _tracking) _open(now: false);
        });
      } else if (car != null) {
        if (look || _covered != covered) _keepInView();
      } else if (trip) {
        _open(now: false);
      } else if (_covered != covered) {
        _keepOwnInView(before);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final night = _night, inset = _inset, safe = MediaQuery.paddingOf(context);
    final sources = _sourcesLift;
    final previewBottom = _preview ? math.max(safe.bottom, _previewBottom) : 0.0;
    final seeTrip = _preview && !_panned && !_overview && _pickup != null &&
        (widget.destination != null || _previewPath != null);
    final names = _TripLabels.maybeOf(context), origin = widget.origin, destination = widget.destination;
    final passenger = context.dependOnInheritedWidgetOfExactType<_TripLabels>() != null;
    liftMapSources(sources);
    coverMapSources(this, ModalRoute.isCurrentOf(context) == false);
    return Stack(fit: StackFit.expand, children: [
      // The ground colour of the map while it loads.
      ColoredBox(color: night ? const Color(0xFF2B2D33) : const Color(0xFFEEEEEE)),
      Padding(padding: inset.copyWith(bottom: 0), child: LayoutBuilder(builder: (context, constraints) {
        final bottom = _preview ? previewBottom : inset.bottom;
        if (_size != constraints.biggest || _barHeight != bottom || _safeTop != safe.top) {
          _size = constraints.biggest;
          _barHeight = bottom;
          _safeTop = safe.top;
          // A panel resize or rotation changes the projection even when the car has not moved.
          _afterLayout(() {
            if (widget.follow && _riding && widget.driver != null) _look(_behindCar());
            if (_preview && _ready) _open();
          });
        }
        final available = _size.height - _barHeight - safe.top;
        final short = available < 300;
        final compactPreview = available < 240;
        final map = ml.MapLibreMap(
          styleString: night ? ouimoonMapNight : ouimoonMapDay,
          initialCameraPosition: _theirs(_first),
          onMapCreated: _created,
          onStyleLoadedCallback: _styled,
          trackCameraPosition: true,
          onCameraMove: _moved,
          onCameraMoveStarted: _moveStarted,
          onMapClick: _tapped,
          onMapLongClick: widget.onLongPress == null ? null : (_, at) => widget.onLongPress!(RidePoint(at.latitude, at.longitude)),
          compassEnabled: false,
          // The perspective button controls pitch. Two fingers still zoom and turn the map.
          tiltGesturesEnabled: false,
          rotateGesturesEnabled: widget.follow || _preview,
          attributionButtonPosition: ml.AttributionButtonPosition.bottomRight,
          // On web liftMapSources already positions the attribution in CSS.
          // The web plugin expects integer margins and rejects fractional insets.
          attributionButtonMargins: kIsWeb ? null : math.Point(8, sources),
          // The « i » hardly seen, as on the site (index.html). It must stay: OpenStreetMap's licence asks for its sources.
          attributionButtonColor: const Color(0x668A8F98),
          gestureRecognizers: {Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)},
        );
        return Stack(fit: StackFit.expand, children: [
          map,
          if (names != null && !widget.follow && origin != null && destination != null)
            IgnorePointer(child: ValueListenableBuilder(valueListenable: _quoteCamera, builder: (context, camera, _) {
              final centre = _size.center(Offset.zero);
              final free = Rect.fromLTRB(safe.left + 8, safe.top + 64,
                  _size.width - safe.right - (_preview ? (compactPreview ? 118 : 68) : 8),
                  _size.height - sources - mapSourcesHeight() - 6);
              final (start, end) = mapLibreLabelRects(
                  spotOnLeaningMap(origin, camera, centre, height: _size.height),
                  spotOnLeaningMap(destination, camera, centre, height: _size.height), free);
              return Stack(children: [
                if (start != null) _quoteBubble(start, names.origin, square: false),
                if (end != null) _quoteBubble(end, names.destination, square: true),
              ]);
            })),
          if (widget.follow && widget.driver != null && _riding)
            Positioned(left: _size.width / 2 - _GuidanceArrow.size / 2,
                top: _guidanceAnchor(_size.height, _barHeight, _safeTop) - _GuidanceArrow.size / 2,
                child: IgnorePointer(child: RepaintBoundary(child: _passengers
                    ? SizedBox.square(dimension: _GuidanceArrow.size, child: Center(child: CustomPaint(
                        size: const Size(36, 60), painter: _GuidedCar(carPaint(widget.carColour)))))
                    : const CustomPaint(size: Size.square(_GuidanceArrow.size), painter: _GuidanceArrow())))),
          if (_preview || names != null || (widget.follow && widget.driver != null && (passenger || available >= 360)))
            Positioned(right: safe.right + (passenger || _preview ? 16 : 12),
                top: passenger || _preview ? safe.top + 12 : null,
                bottom: passenger || _preview ? null : _barHeight + 176,
                child: OuimoonGlass(radius: passenger || _preview ? 22 : 14, child: Material(type: MaterialType.transparency,
                  child: SizedBox.square(dimension: 44, child: IconButton(
                    tooltip: night ? tr('Carte de jour') : tr('Carte de nuit'),
                    onPressed: () => setState(() => _mapNight = !night),
                    icon: Icon(night ? Icons.light_mode_outlined : Icons.dark_mode_outlined, size: 22),
                  ))))),
          if (_preview)
            Positioned(right: safe.right + 12, bottom: previewBottom + 44,
                child: OuimoonGlass(radius: 14, child: Material(type: MaterialType.transparency,
                  child: SizedBox.square(dimension: 44, child: IconButton(
                    tooltip: seeTrip ? tr('Voir le trajet sur la carte') :
                        _pickup == null ? tr('Recentrer') : tr('Recentrer sur le départ'),
                    onPressed: _togglePreview,
                    icon: Icon(seeTrip ? Icons.map_outlined : Icons.my_location, size: 22),
                  ))))),
          if (_preview || (widget.follow && widget.driver != null))
            Positioned(right: safe.right + (_preview ? (compactPreview ? 64 : 12) : short ? 52 : 12),
                bottom: _barHeight + (_preview ? (compactPreview ? 44 : 96) : short ? math.max(0.0, available / 2 - 22) : 124),
                child: OuimoonGlass(radius: 14, child: Material(type: MaterialType.transparency, child: SizedBox.square(
                    dimension: 44,
                    child: IconButton(
                      tooltip: _flat ? tr('Afficher la carte en 3D') : tr('Afficher la carte en 2D'),
                      onPressed: _switchPerspective,
                      icon: FittedBox(child: Text(_flat ? '3D' : '2D', style: const TextStyle(fontWeight: FontWeight.w800))),
                    ))))),
        ]);
      })),
      // The passenger moved the map: one tap brings it back on the car, just above the panel.
      if (widget.driver != null && !widget.follow && !_preview && !_tracking)
        Positioned(right: 16, bottom: math.max(_covered, safe.bottom) + 40,
            child: OuimoonGlass(radius: 24, child: Material(type: MaterialType.transparency, child: SizedBox.square(dimension: 48,
                child: IconButton(tooltip: tr('Recentrer sur le taxi'), onPressed: _recentre, icon: const Icon(Icons.my_location)))))),
    ]);
  }

  // The first view never changes: the map would go back to it at each rebuild.
  late final CameraPosition _first = _preview ? _previewCamera() : _camera;
}
