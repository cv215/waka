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

/// What is drawn on the map goes through sources of its own, over the streets.
const _linesSource = 'ouimoon-lignes', _endsSource = 'ouimoon-reperes', _carSource = 'ouimoon-voiture',
    _peopleSource = 'ouimoon-personnes', _roadSource = 'ouimoon-signalements';

Map<String, dynamic> _shapes(Iterable<Map<String, dynamic>> features) => {'type': 'FeatureCollection', 'features': features.toList()};

List<double> _lngLat(RidePoint p) => [p.longitude, p.latitude];

/// The lines of [paths], drawn in their order (the first one lowest), the way to the client over the rest of the trip,
/// which often comes back along the same street. A little wider in navigation, seen from behind the car.
@visibleForTesting
Map<String, dynamic> mapLibreLines(List<RidePath> paths, {bool follow = false}) => _shapes([
  for (final (i, path) in paths.indexed)
    if (path.points.length > 1 && path.name != RidePath.toPassenger)
      _line(path.name == RidePath.toClient ? paths.length : i, path.points, path.color, path.width + (follow ? 3 : 0)),
]);

Map<String, dynamic> _line(int rank, List<RidePoint> points, Color colour, int width) => {
  'type': 'Feature',
  'properties': {'rang': rank, 'largeur': width, 'couleur': _hexColour(colour), 'opacite': colour.a},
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
Map<String, dynamic> mapLibrePeople(List<RidePoint> clients, List<RidePoint> prospects) => _shapes([
  for (final client in clients) _mark('client', client, 0, more: {'rang': 2}),
  for (final prospect in prospects) _mark('possible', prospect, 0, more: {'rang': 1}),
]);

/// The road reports (drivers only): red when two drivers confirmed them, orange to watch; each knows its report.
@visibleForTesting
Map<String, dynamic> mapLibreRoad(List<RoadReportView> reports) => _shapes([
  for (final report in reports)
    _mark(report.confirmed ? 'route-rouge' : 'route-orange', report.point, 0,
        more: {'signalement': report.reportId, 'rang': report.confirmed ? 2 : 1}),
]);

const _signalementsLayer = 'ouimoon-signalements';

/// The layers over the streets, from the lowest.
final _ourLayers = <(String, String, String, Map<String, Object>, Object?)>[
  // (layer, source, kind, properties, filter)
  ('ouimoon-lignes', _linesSource, 'line', {'line-cap': 'round', 'line-join': 'round', 'line-sort-key': ['get', 'rang'],
    'line-color': ['get', 'couleur'], 'line-width': ['get', 'largeur'], 'line-opacity': ['get', 'opacite']}, null),
  ('ouimoon-voiture-trait', _carSource, 'line', {'line-cap': 'round', 'line-join': 'round', 'line-sort-key': ['get', 'rang'],
    'line-color': ['get', 'couleur'], 'line-width': ['get', 'largeur'], 'line-opacity': ['get', 'opacite']},
    ['==', ['geometry-type'], 'LineString']),
  ('ouimoon-reperes', _endsSource, 'symbol', {'icon-image': ['get', 'image'], 'icon-allow-overlap': true,
    'icon-ignore-placement': true, 'icon-rotation-alignment': 'viewport'}, null),
  (_signalementsLayer, _roadSource, 'symbol', {'icon-image': ['get', 'image'], 'icon-allow-overlap': true,
    'icon-ignore-placement': true, 'symbol-sort-key': ['get', 'rang']}, null),
  ('ouimoon-personnes', _peopleSource, 'symbol', {'icon-image': ['get', 'image'], 'icon-allow-overlap': true,
    'icon-ignore-placement': true, 'icon-anchor': 'bottom', 'symbol-sort-key': ['get', 'rang']}, null),
  // The car lies on the map and turns with it; the two ends stay upright.
  ('ouimoon-voiture', _carSource, 'symbol', {'icon-image': ['get', 'image'], 'icon-rotate': ['get', 'cap'],
    'icon-allow-overlap': true, 'icon-ignore-placement': true, 'icon-rotation-alignment': 'map', 'icon-pitch-alignment': 'map'},
    ['==', ['geometry-type'], 'Point']),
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
  PlacesShown.none => ['==', 1, 0],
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
  DrivingView? _driving;
  EdgeInsets get _inset => widget.follow ? _driving?.inset ?? EdgeInsets.zero : EdgeInsets.zero;
  // The map's own size, inside the driver's bar.
  Size _size = Size.zero;

  // How much of the bottom of the map the page's panel hides: the sources and « Recentrer » stay above it.
  double _covered = 0;
  double? _width;
  Timer? _turning;
  // Google's way of writing a camera (its zoom levels), for the sums every map shares.
  late CameraPosition _camera;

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
    _camera = place != null && !(widget.origin != null && widget.destination != null) ? placeCamera(place) : cityCamera;
  }

  @override
  void dispose() {
    _turning?.cancel();
    _heldHere?.removeListener(_heldChanged);
    _ownHeld.dispose();
    _arriving.dispose();
    _glide.dispose();
    super.dispose();
  }

  Duration get _now => WidgetsBinding.instance.currentSystemFrameTimeStamp;

  bool get _night => Theme.of(context).brightness == Brightness.dark;

  void _created(ml.MapLibreMapController map) => _map = map;

  /// The streets are there (at the opening, and again when the day or night map replaces the other): our sources, our
  /// drawings and our layers go over them.
  Future<void> _styled() async {
    final map = _map;
    if (map == null || !mounted) return;
    _ready = false;
    _linesDrawn = _endsDrawn = _peopleDrawn = _roadDrawn = null;
    _placesDrawn = null;
    _picturesAtNight = null;
    _carDrawn = null;
    final night = _night;
    try {
      await _hideTheirPlaces(map);
      await _namePlaces(map, night);
      for (final source in [_linesSource, _endsSource, _carSource, _peopleSource, _roadSource]) {
        await map.addGeoJsonSource(source, _shapes(const []));
      }
      await _picture('client', const Size(64, 84), 28, (c) => paintPersonFigure(c, RidePath.blue));
      await _picture('possible', const Size(64, 84), 28, (c) => paintPersonFigure(c, RidePath.orange));
      await _picture('route-rouge', const Size(48, 48), 26, (c) => paintRoadDot(c, roadRed));
      await _picture('route-orange', const Size(48, 48), 26, (c) => paintRoadDot(c, roadOrange));
      await _picture('fleche', const Size(96, 96), 44, paintCarArrow);
      for (final (id, source, kind, properties, filter) in _ourLayers) {
        await map.addLayer(source, id, kind == 'line' ? ml.LineLayerProperties.fromJson(properties)
            : ml.SymbolLayerProperties.fromJson(properties), filter: filter);
      }
      await _raiseBuildings(map, night);
    } catch (_) {
      // A drawing refused by one engine: the map, the trip and the car stay as far as they could be drawn.
    }
    if (!mounted) return;
    _ready = true;
    _draw();
    _afterLayout(() { _panelMoved(); if (widget.follow) { _navigate(); } else { _open(); } });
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
        sourceLayer: 'lieux', minzoom: 11.5, filter: mapLibrePlacesFilter(_placesShown));
    if (_placesShown == PlacesShown.none) await map.setLayerVisibility(placesLayer, false);
    _placesDrawn = _placesShown;
  }

  /// The buildings rise a little when the map leans (the driver's navigation); seen from above they stay flat.
  Future<void> _raiseBuildings(ml.MapLibreMapController map, bool night) => map.addFillExtrusionLayer('openmaptiles', 'ouimoon-batiments',
      ml.FillExtrusionLayerProperties(
        fillExtrusionColor: night ? '#2f323a' : '#e3e3e3',
        fillExtrusionHeight: ['interpolate', ['linear'], ['zoom'], 15, 0, 16, ['coalesce', ['get', 'render_height'], 6]],
        fillExtrusionBase: ['coalesce', ['get', 'render_min_height'], 0],
        fillExtrusionOpacity: 0.85,
      ),
      sourceLayer: 'building', minzoom: 15, belowLayerId: placesLayerIfAny);

  String? get placesLayerIfAny => kIsWeb || LocalApiConfiguration.fromDefines().baseUri != null ? placesLayer : null;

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

  PlacesShown get _placesShown => placesShownFor(driving: widget.follow, trip: widget.paths.isNotEmpty || widget.driver != null);
  PlacesShown? _placesDrawn;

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
    _linesDrawn = await _fill(_linesSource, mapLibreLines(widget.paths, follow: widget.follow), _linesDrawn);
    if (night != _picturesAtNight) {
      _picturesAtNight = night;
      await _picture('depart', const Size(48, 48), 24, (c) => paintEndMark(c, square: false, night: night));
      await _picture('arrivee', const Size(48, 48), 24, (c) => paintEndMark(c, square: true, night: night));
    }
    // In navigation the car arrow already shows where the driver starts from.
    _endsDrawn = await _fill(_endsSource,
        mapLibreMarks({'depart': widget.follow ? null : widget.origin, 'arrivee': widget.destination}), _endsDrawn);
    _peopleDrawn = await _fill(_peopleSource, mapLibrePeople(widget.clients, widget.prospects), _peopleDrawn);
    if (!mounted) return;
    final road = RoadMarks.maybeOf(context);
    _roadDrawn = await _fill(_roadSource, mapLibreRoad(road?.reports ?? const []), _roadDrawn);
    final colour = carPaint(widget.carColour);
    if (widget.driver != null && !widget.follow && colour != _carDrawn) {
      _carDrawn = colour;
      await _picture('voiture', const Size(72, 120), 30, (c) => paintCarFromAbove(c, colour));
    }
    await _placeCar();
  }

  bool _placing = false, _placeAgain = false;
  WayLeft? _way;

  /// The car alone, at its latest place: several times a second while it glides. In navigation the arrow is drawn over
  /// the map by the app ([DrivingArrow]), except while the driver looks around.
  Future<void> _placeCar() async {
    if (!_ready) return;
    if (_placing) { _placeAgain = true; return; }
    _placing = true;
    try {
      do {
        _placeAgain = false;
        final car = widget.driver == null ? null : _shown;
        if (widget.follow) {
          await _map!.setGeoJsonSource(_carSource, mapLibreCar(_riding ? null : car, _shownHeading, null, picture: 'fleche'));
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
  CameraPosition _behindCar() {
    final car = _shown ?? widget.driver!, height = _size.height;
    return CameraPosition(zoom: drivingZoom, tilt: drivingTilt, bearing: _shownHeading,
        target: lookAhead(car, below: height * (drivingAnchor - 0.5), height: height, zoom: drivingZoom,
            tilt: drivingTilt, heading: _shownHeading, away: mapLibreCameraAway));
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
    // The driver's page floats « Signaler sur la route » (64 high) just above its panel, and in navigation the thumb row
    // (« Urgence », the road report) above its bottom bar: the sources go over them.
    return widget.follow ? mapLibreThumbRoom
        : math.max(_covered, MediaQuery.paddingOf(context).bottom) + mapLibreNameRoom(riding: widget.driver != null)
            + (RoadMarks.maybeOf(context) != null ? 76 : 0);
  }

  void _show(List<RidePoint> points, {bool now = false, bool figures = false}) {
    final box = context.findRenderObject(), part = _free;
    if (part == null || points.isEmpty) return;
    // A client's figure stands above his place: room for it under the top of the screen.
    final free = figures ? Rect.fromLTRB(part.left, part.top + math.min(44, part.height / 4), part.right, part.bottom) : part;
    _goTo(cameraOn(points, free: free, centre: (box as RenderBox).size.center(Offset.zero), room: figures ? 0.78 : 0.85),
        now: now);
  }

  RidePoint? _goal(_MapLibreRideMap map) => passengerGoal(pickup: map.origin, destination: map.destination,
      aboard: map.paths.any((p) => p.aboard));

  /// What the map looks at when it opens, and each time the trip changes.
  void _open({bool now = true}) {
    if (widget.follow) return;
    final o = widget.origin, d = widget.destination, car = widget.driver;
    final all = [?o, ?d, for (final p in widget.paths) ...p.points, ...widget.clients, ...widget.prospects];
    if (car != null) {
      _show([car, ?_goal(widget)], now: now);
    } else if (widget.paths.isNotEmpty || widget.prospects.isNotEmpty || widget.clients.isNotEmpty) {
      _show(all, now: now, figures: widget.clients.isNotEmpty || widget.prospects.isNotEmpty);
    } else if (o != null && d != null) {
      _show([o, d], now: now);
    } else if (o != null || d != null) {
      _goTo(placeCamera((o ?? d)!), now: now);
    }
  }

  /// The car and where it goes stay in view; the map moves only when one of them nears an edge or could be seen closer.
  void _keepInView() {
    final car = widget.driver, box = context.findRenderObject(), free = _free;
    if (car == null || widget.follow || !_tracking || free == null) return;
    final centre = (box as RenderBox).size.center(Offset.zero), seen = [car, ?_goal(widget)];
    final framed = cameraOn([?_shown, ...seen], free: free, centre: centre);
    if (framed.zoom < _camera.zoom + 1 && !seen.any((p) => nearEdge(free, spotOnMap(p, _camera, centre)))) return;
    _goTo(framed);
  }

  /// The person moves the map himself: the passenger's map stops following, the driver's waits for him.
  void _moveStarted(ml.CameraMoveReason reason) {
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
    final before = _inset, driving = _driving = DrivingView.maybeOf(context);
    if (driving?.held != _heldHere) {
      _heldHere?.removeListener(_heldChanged);
      _heldHere = driving?.held;
      _heldHere?.addListener(_heldChanged);
    }
    // The bar grew or shrank: the car takes its place again in the part left free.
    if (before != _inset) _afterLayout(() { if (_riding && widget.driver != null) _look(_behindCar()); });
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
    _moveCar(old);
    _draw();
    final o = widget.origin, d = widget.destination, car = widget.driver;
    if (widget.follow) {
      if (!old.follow) _afterLayout(_navigate);
      return;
    }
    if (old.follow) {
      // Out of navigation: flat again, north at the top.
      _arriving.stop();
      _riding = false;
      _afterLayout(() => _held.value = false);
      final seen = old.driver ?? widget.origin;
      _goTo(CameraPosition(target: seen == null ? _camera.target : LatLng(seen.latitude, seen.longitude), zoom: 15, tilt: 0));
      return;
    }
    final look = car != old.driver || _goal(widget) != _goal(old);
    final trip = car == null && (o != old.origin || d != old.destination || _signature(widget) != _signature(old));
    final covered = _covered;
    _afterLayout(() {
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
      } else if (trip) { _open(now: false); }
    });
  }

  @override
  Widget build(BuildContext context) {
    final night = _night, inset = _inset, safe = MediaQuery.paddingOf(context);
    final sources = _sourcesLift;
    liftMapSources(sources);
    return Stack(fit: StackFit.expand, children: [
      // The ground colour of the map while it loads.
      ColoredBox(color: night ? const Color(0xFF2B2D33) : const Color(0xFFEEEEEE)),
      // In navigation the map ends where the driver's bar begins: its sources stay in sight.
      Padding(padding: inset, child: LayoutBuilder(builder: (context, constraints) {
        _size = constraints.biggest;
        return ml.MapLibreMap(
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
          // Two fingers zoom and turn the map; they do not lay it on its side (« permanent », 5 December 2026).
          tiltGesturesEnabled: false,
          rotateGesturesEnabled: widget.follow,
          attributionButtonPosition: ml.AttributionButtonPosition.bottomRight,
          attributionButtonMargins: math.Point(8, sources),
          gestureRecognizers: {Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)},
        );
      })),
      if (widget.follow && widget.driver != null && _riding)
        Positioned(left: inset.left + _size.width / 2 - DrivingArrow.size / 2,
            top: inset.top + _size.height * drivingAnchor - DrivingArrow.size / 2,
            child: const DrivingArrow()),
      // The passenger moved the map: one tap brings it back on the car, just above the panel.
      if (widget.driver != null && !widget.follow && !_tracking)
        Positioned(right: 16, bottom: math.max(_covered, safe.bottom) + 40,
            child: OuimoonGlass(radius: 24, child: Material(type: MaterialType.transparency, child: SizedBox.square(dimension: 48,
                child: IconButton(tooltip: tr('Recentrer sur le taxi'), onPressed: _recentre, icon: const Icon(Icons.my_location)))))),
    ]);
  }

  // The first view never changes: the map would go back to it at each rebuild.
  late final CameraPosition _first = _camera;
}
