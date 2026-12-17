// The client's ride map drawn by Mapbox (founder, 15 December 2026: « fais moi pouvoir utiliser mapbox [...] j'aime
// beaucoup le rendu de leur carte », then « Clients, en aperçu »). Same entry as the Google map (RideMapBuilder), so the
// pages do not know which one they show. The driver's side keeps Google. Whatever is drawn on this map must not come from
// Google (their terms): the server then takes its routes from Mapbox (MapboxRoutesProvider).
// Part of city_ride_page.dart, like ride_map.dart, whose drawings and sums it shares.
part of 'city_ride_page.dart';

/// Whether this build shows Mapbox to its clients: it needs its public token, and the driver app keeps Google.
bool get clientsSeeMapbox => mapboxToken.isNotEmpty && appVariant.rides;

/// The map of the client's pages: Mapbox when [clientsSeeMapbox], else Google. Navigation is always Google's.
Widget clientRideMap(BuildContext context, RidePoint? origin, RidePoint? destination, void Function(RidePoint point) onTap,
    {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow = false, double? heading,
    String? carColour, List<RidePoint>? prospects, void Function(RidePoint centre)? onCentre}) =>
    !clientsSeeMapbox || follow
        ? googleRideMap(context, origin, destination, onTap, driver: driver, paths: paths, clients: clients, follow: follow,
            heading: heading, carColour: carColour, prospects: prospects, onCentre: onCentre)
        : _MapboxRideMap(origin: origin, destination: destination, onTap: onTap, driver: driver, paths: paths ?? const [],
            carColour: carColour, onCentre: onCentre);

/// The space between the page's panel and Mapbox's name. [riding]: « Urgence » may float there, up to 50 pixels high.
double mapboxNameRoom({required bool riding}) => riding ? 60 : 8;

/// Mapbox counts its zoom levels on tiles twice as wide as Google's: the same view is one level lower.
double mapboxZoom(double google) => google - 1;

/// What is drawn on the map goes through three sources of its own (the module has no ready-made marks in a browser).
const _linesSource = 'ouimoon-lignes', _endsSource = 'ouimoon-reperes', _carSource = 'ouimoon-voiture';

String _shapes(Iterable<Map<String, Object>> features) => jsonEncode({'type': 'FeatureCollection', 'features': features.toList()});

List<double> _lngLat(RidePoint p) => [p.longitude, p.latitude];

/// The lines of [paths], drawn in their order: the first one lowest.
@visibleForTesting
String mapboxLines(List<RidePath> paths) => _shapes([
  for (final (i, path) in paths.indexed)
    if (path.points.length > 1 && path.name != RidePath.toPassenger) _line(i, path.points, path.color, path.width),
]);

Map<String, Object> _line(int rank, List<RidePoint> points, Color colour, int width) => {
  'type': 'Feature',
  'properties': {'rang': rank, 'largeur': width,
    'couleur': '#${(colour.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}', 'opacite': colour.a},
  'geometry': {'type': 'LineString', 'coordinates': [for (final p in points) _lngLat(p)]},
};

/// A mark of [points], each with the picture it shows and how far it is turned from the north.
@visibleForTesting
String mapboxMarks(Map<String, RidePoint?> points, {double heading = 0}) => _shapes(_marks(points, heading));

Iterable<Map<String, Object>> _marks(Map<String, RidePoint?> points, double heading) => [
  for (final MapEntry(key: picture, value: at) in points.entries)
    if (at != null) {
      'type': 'Feature',
      'properties': {'image': picture, 'cap': heading},
      'geometry': {'type': 'Point', 'coordinates': _lngLat(at)},
    },
];

/// The car and the yellow line left in front of it, in one drawing: the line never runs ahead of the car that eats it.
@visibleForTesting
String mapboxCar(RidePoint? car, double heading, List<RidePoint>? left) => _shapes([
  if (car != null && left != null) ...[
    _line(0, left, RidePath.yellowEdge, RidePath.edgeWidth),
    _line(1, left, RidePath.yellow, 6),
  ],
  ..._marks({'voiture': car}, heading),
]);

/// The layers over the streets. « emissive »: the lines and the marks keep their colours at night, when the map dims
/// whatever lies on it.
final _layers = [
  for (final source in [_linesSource, _carSource]) {
    'id': source == _carSource ? '$source-trait' : source, 'source': source, 'type': 'line',
    'filter': ['==', ['geometry-type'], 'LineString'],
    'layout': {'line-cap': 'round', 'line-join': 'round', 'line-sort-key': ['get', 'rang']},
    'paint': {'line-color': ['get', 'couleur'], 'line-width': ['get', 'largeur'], 'line-opacity': ['get', 'opacite'], 'line-emissive-strength': 1},
  },
  for (final source in [_endsSource, _carSource]) {
    'id': source, 'source': source, 'type': 'symbol', 'filter': ['==', ['geometry-type'], 'Point'],
    'layout': {'icon-image': ['get', 'image'], 'icon-rotate': ['get', 'cap'], 'icon-allow-overlap': true, 'icon-ignore-placement': true,
      // The car lies on the map and turns with it; the two ends stay upright.
      'icon-rotation-alignment': source == _carSource ? 'map' : 'viewport'},
    'paint': {'icon-emissive-strength': 1},
  },
];

class _MapboxRideMap extends StatefulWidget {
  const _MapboxRideMap({required this.origin, required this.destination, required this.onTap, required this.paths,
      this.driver, this.carColour, this.onCentre});
  final RidePoint? origin, destination, driver;
  final void Function(RidePoint point) onTap;
  final void Function(RidePoint centre)? onCentre;
  final String? carColour;
  final List<RidePath> paths;
  @override
  State<_MapboxRideMap> createState() => _MapboxRideMapState();
}

class _MapboxRideMapState extends State<_MapboxRideMap> with SingleTickerProviderStateMixin {
  mb.MapboxMap? _map;
  bool _ready = false;
  bool? _night;
  StreamSubscription<Object?>? _pans, _zooms;

  // The car glides from one position to the next, as on the Google map.
  late final AnimationController _glide;
  RidePoint? _shown, _glideFrom;
  double _shownHeading = 0, _headingFrom = 0, _headingTo = 0;
  Duration _positionAt = Duration.zero, _drawnAt = Duration.zero;
  static const _drawEvery = Duration(milliseconds: 49);
  static const _turnTime = Duration(seconds: 1);
  static const _tooFar = 1500.0;

  // The map follows the car until the passenger moves it; « Recentrer » follows it again.
  bool _tracking = true;
  // How much of the bottom of the map the page's panel hides: Mapbox's name and its sources stay above it.
  double _covered = 0;
  double? _width;
  Timer? _turning;
  // Google's way of writing a camera, for the sums both maps share.
  late CameraPosition _camera;

  @override
  void initState() {
    super.initState();
    mb.MapboxOptions.setAccessToken(mapboxToken);
    mb.MapboxMapsOptions.setLanguage(appLanguage.value.name);
    _glide = AnimationController(vsync: this)..addListener(_drawGlide);
    _shown = widget.driver;
    _positionAt = _now;
    final place = widget.origin ?? widget.destination;
    _camera = place != null && !(widget.origin != null && widget.destination != null) ? placeCamera(place) : cityCamera;
  }

  @override
  void dispose() {
    _turning?.cancel();
    _pans?.cancel();
    _zooms?.cancel();
    _glide.dispose();
    super.dispose();
  }

  Duration get _now => WidgetsBinding.instance.currentSystemFrameTimeStamp;

  void _created(mb.MapboxMap map) {
    _map = map;
    map.compass.updateSettings(mb.CompassSettings(enabled: false));
    map.scaleBar.updateSettings(mb.ScaleBarSettings(enabled: false));
    map.addInteraction(mb.TapInteraction.onMap((touch) {
      final at = touch.point.coordinates;
      widget.onTap(RidePoint(at.lat.toDouble(), at.lng.toDouble()));
    }));
    _pans = map.gestures.pan.gestureEvents.listen((_) => _letGo());
    _zooms = map.gestures.zoom.gestureEvents.listen((_) => _letGo());
  }

  Future<void> _styled(Object _) async {
    final map = _map;
    if (map == null || !mounted) return;
    await _light();
    for (final source in [_linesSource, _endsSource, _carSource]) {
      await map.addStyleSource(source, jsonEncode({'type': 'geojson', 'data': {'type': 'FeatureCollection', 'features': <Object>[]}}));
    }
    for (final layer in _layers) {
      await map.addStyleLayer(jsonEncode(layer), null);
    }
    if (!mounted) return;
    _ready = true;
    _draw();
    _afterLayout(() { _panelMoved(); _open(); });
    // Last: without our names the trip and the car are there all the same.
    await _namePlaces(map);
  }

  /// Mapbox's own day or night, with the theme of the app.
  Future<void> _light() async {
    final night = Theme.of(context).brightness == Brightness.dark;
    if (_night == night || _map == null) return;
    _night = night;
    await _map!.setStyleImportConfigProperty('basemap', 'lightPreset', night ? 'night' : 'day');
    if (_named) await _map!.setStyleLayerProperties(placesLayer, jsonEncode(placesPaint(night: night)));
  }

  bool _named = false;

  /// Our own places over the streets, in the place of Mapbox's, which are fewer. Without our server the map keeps its own.
  Future<void> _namePlaces(mb.MapboxMap map) async {
    final site = LocalApiConfiguration.fromDefines().baseUri;
    if (site == null) return;
    await map.addStyleSource(placesLayer, jsonEncode(placesSource(site)));
    for (final MapEntry(key: kind, value: (icon, colour)) in placeKinds.entries) {
      await _picture('lieu-$kind', const Size(40, 40), 20, (c) => paintPlace(c, icon, colour));
    }
    if (!mounted) return;
    await map.addStyleLayer(jsonEncode(placesNames(night: _night ?? false)), null);
    await map.setStyleImportConfigProperty('basemap', 'showPointOfInterestLabels', false);
    // Seen from above the raised buildings add nothing, cut our names and slow a small phone: their flat shape stays.
    await map.setStyleImportConfigProperty('basemap', 'show3dObjects', false);
    _named = true;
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
      } while (_again && mounted);
    } finally {
      _drawing = false;
    }
  }

  String _linesDrawn = '', _endsDrawn = '';
  bool? _picturesAtNight;
  Color? _carDrawn;

  Future<void> _fill(String source, String shapes) => _map!.setStyleSourceProperty(source, 'data', shapes);

  /// Gives the map a drawing made on [canvas], shown [width] points wide.
  Future<void> _picture(String name, Size canvas, double width, void Function(Canvas canvas) paint) async {
    final recorder = ui.PictureRecorder();
    paint(Canvas(recorder));
    final image = await recorder.endRecording().toImage(canvas.width.toInt(), canvas.height.toInt());
    await _map!.addImage(name, canvas.width / width, await mb.StyleImage.fromImage(image));
    image.dispose();
  }

  Future<void> _drawOnce() async {
    final night = Theme.of(context).brightness == Brightness.dark;
    final lines = mapboxLines(widget.paths);
    if (lines != _linesDrawn) await _fill(_linesSource, _linesDrawn = lines);
    if (night != _picturesAtNight) {
      _picturesAtNight = night;
      await _picture('depart', const Size(48, 48), 24, (c) => paintEndMark(c, square: false, night: night));
      await _picture('arrivee', const Size(48, 48), 24, (c) => paintEndMark(c, square: true, night: night));
    }
    final ends = mapboxMarks({'depart': widget.origin, 'arrivee': widget.destination});
    if (ends != _endsDrawn) await _fill(_endsSource, _endsDrawn = ends);
    final colour = carPaint(widget.carColour);
    if (widget.driver != null && colour != _carDrawn) {
      _carDrawn = colour;
      await _picture('voiture', const Size(72, 120), 30, (c) => paintCarFromAbove(c, colour));
    }
    await _placeCar();
  }

  bool _placing = false, _placeAgain = false;
  WayLeft? _way;

  /// The car alone, at its latest place: several times a second while it glides.
  Future<void> _placeCar() async {
    if (!_ready) return;
    if (_placing) { _placeAgain = true; return; }
    _placing = true;
    try {
      do {
        _placeAgain = false;
        final car = widget.driver == null ? null : _shown;
        _way = _wayOf(widget.paths, _way);
        await _fill(_carSource, mapboxCar(car, _shownHeading, car == null ? null : _way?.from(car)));
      } while (_placeAgain && mounted);
    } finally {
      _placing = false;
    }
  }

  // ---- The car ----

  void _moveCar(RidePoint? last) {
    final car = widget.driver;
    if (car == null) {
      _glide.stop();
      _shown = null;
      _shownHeading = _headingTo = 0;
      _tracking = true;
      return;
    }
    final heading = last == null ? _headingTo : headingAfterMove(last, car, _headingTo);
    if (car == last && heading == _headingTo) return;
    final now = _now, since = now - _positionAt, from = _shown;
    _positionAt = now;
    _headingTo = heading;
    if (from == null || MediaQuery.disableAnimationsOf(context) || metresBetween(from, car) > _tooFar) {
      _glide.stop();
      _shown = car;
      _shownHeading = heading;
      _placeCar();
      return;
    }
    _glideFrom = from;
    _headingFrom = _shownHeading;
    _drawnAt = -_drawEvery;
    _glide.duration = glideFor(since);
    _glide.forward(from: 0);
  }

  void _drawGlide() {
    final elapsed = _glide.lastElapsedDuration ?? Duration.zero, car = widget.driver, from = _glideFrom;
    if (car == null || from == null || (_glide.value < 1 && elapsed - _drawnAt < _drawEvery)) return;
    _drawnAt = elapsed;
    _shown = lerpRidePoint(from, car, _glide.value);
    _shownHeading = lerpHeading(_headingFrom, _headingTo, _glide.value * _glide.duration!.inMilliseconds / _turnTime.inMilliseconds);
    _placeCar();
  }

  // ---- The camera ----

  void _moved(mb.CameraChangedEventData event) {
    final state = event.cameraState, at = state.center.coordinates;
    _camera = CameraPosition(target: LatLng(at.lat.toDouble(), at.lng.toDouble()), zoom: state.zoom + 1,
        tilt: state.pitch, bearing: state.bearing);
    // At each movement rather than once the map is still: « still » waits for every street to be downloaded.
    widget.onCentre?.call(RidePoint(at.lat.toDouble(), at.lng.toDouble()));
  }

  void _goTo(CameraPosition view, {bool now = false}) {
    final map = _map;
    if (map == null || !_ready) return;
    final camera = mb.CameraOptions(center: mb.Point(coordinates: mb.Position(view.target.longitude, view.target.latitude)),
        zoom: mapboxZoom(view.zoom), pitch: view.tilt, bearing: view.bearing);
    now || MediaQuery.disableAnimationsOf(context) ? map.setCamera(camera)
        : map.easeTo(camera, mb.MapAnimationOptions(duration: 800));
  }

  /// The part of the map the page leaves free, under the top of the screen and above its panel.
  Rect? get _free {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final size = box.size, top = MediaQuery.paddingOf(context).top;
    return Rect.fromLTRB(0, top, size.width, math.max(top + 120, size.height - _covered));
  }

  void _show(List<RidePoint> points, {bool now = false}) {
    final box = context.findRenderObject(), free = _free;
    if (free == null || points.isEmpty) return;
    _goTo(cameraOn(points, free: free, centre: (box as RenderBox).size.center(Offset.zero)), now: now);
  }

  RidePoint? _goal(_MapboxRideMap map) => passengerGoal(pickup: map.origin, destination: map.destination,
      aboard: map.paths.any((p) => p.aboard));

  /// What the map looks at when it opens, and each time the trip changes.
  void _open({bool now = true}) {
    final o = widget.origin, d = widget.destination, car = widget.driver;
    if (car != null) {
      _show([car, ?_goal(widget)], now: now);
    } else if (widget.paths.isNotEmpty) {
      _show([for (final path in widget.paths) ...path.points], now: now);
    } else if (o != null && d != null) {
      _show([o, d], now: now);
    } else if (o != null || d != null) {
      _goTo(placeCamera((o ?? d)!), now: now);
    }
  }

  /// The car and where it goes stay in view; the map moves only when one of them nears an edge or could be seen closer.
  void _keepInView() {
    final car = widget.driver, box = context.findRenderObject(), free = _free;
    if (car == null || !_tracking || free == null) return;
    final centre = (box as RenderBox).size.center(Offset.zero), seen = [car, ?_goal(widget)];
    final framed = cameraOn([?_shown, ...seen], free: free, centre: centre);
    if (framed.zoom < _camera.zoom + 1 && !seen.any((p) => nearEdge(free, spotOnMap(p, _camera, centre)))) return;
    _goTo(framed);
  }

  void _letGo() {
    if (mounted && widget.driver != null && _tracking) setState(() => _tracking = false);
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

  /// The page's panel grew or shrank: Mapbox's name, its sources and « Recentrer » stay just above it.
  void _panelMoved() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final hidden = coveredBottom(context, box, box.size.width / 2);
    if (hidden == null || (hidden - _covered).abs() < 1) return;
    setState(() => _covered = hidden);
    _placeNames();
  }

  /// Mapbox asks that its name stays readable: during a ride it goes above « Urgence », which floats in the same corner.
  void _placeNames() {
    _map?.logo.updateSettings(mb.LogoSettings(marginBottom: _covered + mapboxNameRoom(riding: widget.driver != null)));
    _map?.attribution.updateSettings(mb.AttributionSettings(marginBottom: _covered + mapboxNameRoom(riding: false)));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) { _light(); _draw(); }
  }

  @override
  void didUpdateWidget(_MapboxRideMap old) {
    super.didUpdateWidget(old);
    _moveCar(old.driver);
    _draw();
    final o = widget.origin, d = widget.destination, car = widget.driver;
    final look = car != old.driver || _goal(widget) != _goal(old);
    final trip = car == null && (o != old.origin || d != old.destination ||
        _pathsSignature(widget.paths) != _pathsSignature(old.paths));
    final covered = _covered;
    _afterLayout(() {
      _panelMoved();
      if ((car == null) != (old.driver == null)) _placeNames();
      // The panel grows once the ride is paid: the car must not end up under it, even standing still.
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
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
    // The ground colour of the map while it loads, as for the Google map.
    ColoredBox(color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF2B2D33) : const Color(0xFFEEEEEE)),
    mb.MapWidget(
      styleUri: mb.MapboxStyles.STANDARD,
      viewport: mb.CameraViewportState(center: mb.Point(coordinates: mb.Position(_first.target.longitude, _first.target.latitude)),
          zoom: mapboxZoom(_first.zoom), pitch: _first.tilt, bearing: _first.bearing),
      onMapCreated: _created,
      onStyleLoadedListener: _styled,
      onCameraChangeListener: _moved,
      gestureRecognizers: {Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)},
    ),
    if (widget.driver != null && !_tracking)
      Positioned(right: 16, bottom: math.max(_covered, MediaQuery.paddingOf(context).bottom) + 40,
          child: OuimoonGlass(radius: 24, child: Material(type: MaterialType.transparency, child: SizedBox.square(dimension: 48,
              child: IconButton(tooltip: tr('Recentrer sur le taxi'), onPressed: _recentre, icon: const Icon(Icons.my_location)))))),
  ]);

  // The first view never changes: the map would go back to it at each rebuild.
  late final CameraPosition _first = _camera;
}
