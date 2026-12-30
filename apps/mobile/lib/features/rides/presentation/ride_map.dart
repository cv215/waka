// The ride map: routes, the Google map and its styles, the drawn markers, the car and the centre pin.
// Part of city_ride_page.dart: it shares that file's imports and helpers.
part of 'city_ride_page.dart';

/// A route drawn on the map. Widths are fixed so overlapping routes stay readable: the widest underneath.
class RidePath {
  const RidePath(this.name, this.points, this.color, this.width, {this.aboard = false});
  final String name;
  final List<RidePoint> points;
  final Color color;
  final int width;
  /// The passenger's trip once he is in the car: his map then looks at the destination, no longer at the pickup.
  final bool aboard;
  /// The colours of the routes (founder, 4 December 2026): black for the way the car goes, blue for the way to the
  /// client (the driver's way to his next pickup, the passenger's trip until he gets in), orange for possible clients.
  /// « Black » is the theme's action colour, so it stays visible on the night map.
  static const blue = Color(0xFF1F6FEB), orange = Color(0xFFF28C28);
  /// The driver's own route, without client.
  static RidePath normal(List<RidePoint> p, Color black) => RidePath('normal', p, black, 7);
  /// The driver's tour with his clients, after his next pickup (or all of it once his clients are on board).
  static RidePath combined(List<RidePoint> p, Color black) => RidePath('combine', p, black, 7);
  /// The driver's way to his next client, in blue.
  static RidePath approach(List<RidePoint> p) => RidePath(toClient, p, blue, 8);
  static const toClient = 'approche';
  /// The trip of a client waiting for the driver's answer: a possible client, in orange.
  static RidePath client(List<RidePoint> p) => RidePath('client', p, orange, 4);
  /// A client near the driver whose trip leaves his way: orange, almost transparent, never hiding the road.
  static RidePath nearby(List<RidePoint> p) => RidePath('nearby', p, const Color(0x59F28C28), 4);
  /// The passenger's own trip: blue until he gets in, then black to his destination.
  static RidePath trip(List<RidePoint> p, {required bool aboard, required Color black}) =>
      RidePath('client', p, aboard ? black : blue, 6, aboard: aboard);
  /// The passenger's driver on his way to him (founder, 17 December 2026): yellow, edged in black to stand out from the
  /// day's streets. The map draws only what is left of it in front of the car (see [WayLeft]).
  static RidePath coming(List<RidePoint> p) => RidePath(toPassenger, p, yellow, 6);
  static const toPassenger = 'vient', yellow = Color(0xFFFFC400), yellowEdge = Color(0xFF1A1A1A), edgeWidth = 9;

  /// Splits the driver's tour at the point nearest to his next pickup: blue up to the client, black after.
  static List<RidePath> tour(List<RidePoint> plan, RidePoint? nextPickup, Color black) {
    if (nextPickup == null || plan.length < 2) return [combined(plan, black)];
    var nearest = 0;
    var best = double.infinity;
    for (final (i, point) in plan.indexed) {
      final dLat = point.latitude - nextPickup.latitude, dLon = point.longitude - nextPickup.longitude;
      final d = dLat * dLat + dLon * dLon;
      if (d < best) { best = d; nearest = i; }
    }
    if (nearest == 0) return [combined(plan, black)];
    return [
      approach(plan.sublist(0, nearest + 1)),
      if (nearest < plan.length - 1) combined(plan.sublist(nearest), black),
    ];
  }
}

/// Builds the map; tests replace it because platform maps need a device.
/// [follow]: navigation view on [driver] · close, tilted, turned to [heading] (degrees from north), the car drawn as an
/// arrow pointing where it goes, like a navigation app (the driver's « Démarrer » mode). [carColour]: the colour of the
/// passenger's driver's car as the driver wrote it (« grise »), so the car seen from above on the map looks like it.
/// [clients]: the driver's own clients' pickups (a blue figure); [prospects]: possible clients' pickups (orange).
/// [onCentre]: the point under the middle of the map each time it stops moving (choosing a place by moving the map).
typedef RideMapBuilder = Widget Function(BuildContext context, RidePoint? origin, RidePoint? destination,
    void Function(RidePoint point) onTap, {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow,
    double? heading, String? carColour, List<RidePoint>? prospects, void Function(RidePoint centre)? onCentre});

/// Founder, 20 December 2026 (« Bouton dans l'admin », « chauffeur compris aussi »): the map of the four screens, the one
/// the administration chose for this app's public, Google's or ours (MapLibre on OpenFreeMap's streets). A device that
/// cannot draw ours keeps Google's and still announces ours to the server, so it receives our lines only. The map changes
/// as soon as the choice does, except during a ride, which keeps its map to the end (MapsSetting).
Widget chosenRideMap(BuildContext context, RidePoint? origin, RidePoint? destination, void Function(RidePoint point) onTap,
        {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow = false, double? heading,
        String? carColour, List<RidePoint>? prospects, void Function(RidePoint centre)? onCentre}) =>
    ListenableBuilder(listenable: mapsSetting, builder: (context, _) => mapsSetting.shown == MapChoice.ouimoon && mapLibreAvailable
        ? ouimoonRideMap(context, origin, destination, onTap, driver: driver, paths: paths, clients: clients, follow: follow,
            heading: heading, carColour: carColour, prospects: prospects, onCentre: onCentre)
        : googleRideMap(context, origin, destination, onTap, driver: driver, paths: paths, clients: clients, follow: follow,
            heading: heading, carColour: carColour, prospects: prospects, onCentre: onCentre));

Widget googleRideMap(BuildContext context, RidePoint? origin, RidePoint? destination, void Function(RidePoint point) onTap,
        {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow = false, double? heading,
        String? carColour, List<RidePoint>? prospects, void Function(RidePoint centre)? onCentre}) =>
    _AfterMapsScript(child: _GoogleRideMap(origin: origin, destination: destination, driver: driver, paths: paths ?? const [],
        clients: clients ?? const [], prospects: prospects ?? const [], follow: follow, heading: heading, carColour: carColour,
        onTap: onTap, onCentre: onCentre));

/// In a browser the Google Maps script comes after the opening animation (lighter opening), or as soon as a map asks for
/// it: until it is there, the ground colour of the map stands in its place. On a phone the map is shown at once.
class _AfterMapsScript extends StatefulWidget {
  const _AfterMapsScript({required this.child});
  final Widget child;
  @override
  State<_AfterMapsScript> createState() => _AfterMapsScriptState();
}

class _AfterMapsScriptState extends State<_AfterMapsScript> {
  bool _ready = mapsScriptLoaded;

  @override
  void initState() {
    super.initState();
    if (!_ready) mapsScriptReady().then((_) { if (mounted) setState(() => _ready = true); });
  }

  @override
  Widget build(BuildContext context) => _ready ? widget.child
      : ColoredBox(color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF2B2D33) : const Color(0xFFEEEEEE));
}

/// The map in greys only, like Uber's (founder, 5 December 2026: « une carte en noir ou blanc, pas verte », « que
/// l'affichage de la carte leur soit identique »): no green for parks or forests, no colour for places, only the road
/// numbers keep their shields. By day a very light grey ground and white streets; at night a dark blue-grey ground,
/// darker streets and light names, as on their night map. Free, applied on the phone and in the browser alike.
const lightMapStyle = '['
    '{"elementType":"geometry","stylers":[{"color":"#eeeeee"}]},'
    '{"elementType":"labels.text.fill","stylers":[{"color":"#6b6b6b"}]},'
    '{"elementType":"labels.text.stroke","stylers":[{"color":"#ffffff"},{"weight":3}]},'
    '{"elementType":"labels.icon","stylers":[{"saturation":-100}]},'
    '{"featureType":"administrative","elementType":"geometry.stroke","stylers":[{"color":"#d0d0d0"}]},'
    '{"featureType":"landscape.natural","elementType":"geometry","stylers":[{"color":"#ebebeb"}]},'
    '{"featureType":"landscape.man_made","elementType":"geometry","stylers":[{"color":"#e9e9e9"}]},'
    '{"featureType":"poi","elementType":"geometry","stylers":[{"color":"#e6e6e6"}]},'
    '{"featureType":"poi","elementType":"labels.text.fill","stylers":[{"color":"#8a8a8a"}]},'
    '{"featureType":"poi","elementType":"labels.icon","stylers":[{"saturation":-100},{"lightness":25}]},'
    '{"featureType":"poi.park","elementType":"geometry","stylers":[{"color":"#e4e4e4"}]},'
    '{"featureType":"road","elementType":"geometry.fill","stylers":[{"color":"#ffffff"}]},'
    '{"featureType":"road","elementType":"geometry.stroke","stylers":[{"color":"#dcdcdc"}]},'
    '{"featureType":"road.highway","elementType":"geometry.fill","stylers":[{"color":"#d6d6d6"}]},'
    '{"featureType":"road.highway","elementType":"geometry.stroke","stylers":[{"color":"#c4c4c4"}]},'
    '{"featureType":"road","elementType":"labels.icon","stylers":[{"saturation":0}]},'
    '{"featureType":"transit","elementType":"geometry","stylers":[{"color":"#e2e2e2"}]},'
    '{"featureType":"transit","elementType":"labels.icon","stylers":[{"saturation":-100}]},'
    '{"featureType":"water","elementType":"geometry","stylers":[{"color":"#d5d8db"}]},'
    '{"featureType":"water","elementType":"labels.text.fill","stylers":[{"color":"#9a9a9a"}]}'
    ']';
const darkMapStyle = '['
    '{"elementType":"geometry","stylers":[{"color":"#2b2d33"}]},'
    '{"elementType":"labels.text.fill","stylers":[{"color":"#e4e4e6"}]},'
    '{"elementType":"labels.text.stroke","stylers":[{"color":"#1d1e22"},{"weight":3}]},'
    '{"elementType":"labels.icon","stylers":[{"saturation":-100}]},'
    '{"featureType":"administrative","elementType":"geometry.stroke","stylers":[{"color":"#44464d"}]},'
    '{"featureType":"landscape.natural","elementType":"geometry","stylers":[{"color":"#2b2d33"}]},'
    '{"featureType":"landscape.man_made","elementType":"geometry","stylers":[{"color":"#30323a"}]},'
    '{"featureType":"poi","elementType":"geometry","stylers":[{"color":"#2e3036"}]},'
    '{"featureType":"poi","elementType":"labels.text.fill","stylers":[{"color":"#b9babe"}]},'
    '{"featureType":"poi","elementType":"labels.icon","stylers":[{"saturation":-100},{"lightness":-10}]},'
    '{"featureType":"poi.park","elementType":"geometry","stylers":[{"color":"#2d2f35"}]},'
    '{"featureType":"road","elementType":"geometry.fill","stylers":[{"color":"#1f2025"}]},'
    '{"featureType":"road","elementType":"geometry.stroke","stylers":[{"color":"#3a3c43"}]},'
    '{"featureType":"road.highway","elementType":"geometry.fill","stylers":[{"color":"#191b22"}]},'
    '{"featureType":"road.highway","elementType":"geometry.stroke","stylers":[{"color":"#3d4049"}]},'
    '{"featureType":"road","elementType":"labels.text.fill","stylers":[{"color":"#d6d7da"}]},'
    '{"featureType":"road","elementType":"labels.icon","stylers":[{"saturation":0}]},'
    '{"featureType":"transit","elementType":"geometry","stylers":[{"color":"#26282d"}]},'
    '{"featureType":"transit","elementType":"labels.icon","stylers":[{"saturation":-100},{"lightness":-20}]},'
    '{"featureType":"water","elementType":"geometry","stylers":[{"color":"#1c1f25"}]},'
    '{"featureType":"water","elementType":"labels.text.fill","stylers":[{"color":"#7d8087"}]}'
    ']';

/// The pickup on the map: a black ring with a white heart; the destination: a black square with a white heart (the
/// two ends of the line in the search box, as on Uber). White at night, so they stand out on the dark map.
Future<BitmapDescriptor> _endMark({required bool square, required bool night, double width = 24, bool own = false}) async {
  final recorder = ui.PictureRecorder();
  own ? paintOwnMark(Canvas(recorder)) : paintEndMark(Canvas(recorder), square: square, night: night);
  final image = await recorder.endRecording().toImage(48, 48);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return BitmapDescriptor.bytes(png!.buffer.asUint8List(), width: width, height: width);
}

/// The drawing itself, on a 48 × 48 canvas.
void paintEndMark(Canvas canvas, {required bool square, required bool night}) {
  const size = 48.0;
  final ink = night ? const Color(0xFFFFFFFF) : const Color(0xFF000000), paper = night ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
  canvas.drawCircle(const Offset(size / 2, size / 2 + 1), 15, Paint()..color = const Color(0x40000000)
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
  if (square) {
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: const Offset(size / 2, size / 2), width: 26, height: 26),
        const Radius.circular(3)), Paint()..color = ink);
    canvas.drawRect(Rect.fromCenter(center: const Offset(size / 2, size / 2), width: 9, height: 9), Paint()..color = paper);
  } else {
    canvas.drawCircle(const Offset(size / 2, size / 2), 13, Paint()..color = ink);
    canvas.drawCircle(const Offset(size / 2, size / 2), 5, Paint()..color = paper);
  }
}

/// Where the driver himself is, before he follows a road: the arrow of the guidance, never the ring of a meeting point.
void paintOwnMark(Canvas canvas) {
  const centre = Offset(24, 24), ink = Color(0xFF090909);
  canvas.drawCircle(const Offset(24, 25.5), 19, Paint()..color = const Color(0x57000000)
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5));
  canvas.drawCircle(centre, 20.5, Paint()..color = const Color(0xFFFFFFFF));
  canvas.drawCircle(centre, 19, Paint()..color = ink);
  canvas.drawCircle(centre, 17, Paint()..color = const Color(0xFFFFFFFF));
  final arrow = Path()..moveTo(24, 12)..lineTo(32.7, 33.5)..lineTo(24, 29.5)..lineTo(15.3, 33.5)..close();
  canvas.drawPath(arrow, Paint()..color = ink);
  canvas.drawPath(arrow, Paint()..color = ink..style = PaintingStyle.stroke..strokeJoin = StrokeJoin.round..strokeWidth = 2.4);
}

/// The car seen from above: a dark arrow on a white disc, drawn once and turned by the marker.
Future<BitmapDescriptor> _carArrow() async {
  final recorder = ui.PictureRecorder();
  paintCarArrow(Canvas(recorder));
  final image = await recorder.endRecording().toImage(96, 96);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return BitmapDescriptor.bytes(png!.buffer.asUint8List(), width: 44, height: 44);
}

/// The drawing itself, on a 96 × 96 canvas.
void paintCarArrow(Canvas canvas) {
  const size = 96.0;
  canvas.drawCircle(const Offset(size / 2, size / 2), size / 2 - 3, Paint()..color = const Color(0xFFFFFFFF));
  canvas.drawCircle(const Offset(size / 2, size / 2), size / 2 - 3, Paint()
    ..color = const Color(0x33000000)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3);
  final arrow = Path()
    ..moveTo(size / 2, 14)
    ..lineTo(size - 22, size - 20)
    ..lineTo(size / 2, size - 36)
    ..lineTo(22, size - 20)
    ..close();
  canvas.drawPath(arrow, Paint()..color = const Color(0xFF1565C0));
}

/// The colour a driver wrote for the car (« Grise », « blanc », « bleu nuit »), as a paint colour; an unknown word
/// gives a neutral grey. Only the first colour word counts.
Color carPaint(String? written) {
  final words = (written ?? '').toLowerCase().replaceAll(RegExp(r'[^a-zàâçéèêëîïôûùüÿ ]'), ' ').split(' ');
  const colours = <String, Color>{
    'blanc': Color(0xFFF4F4F2), 'blanche': Color(0xFFF4F4F2), 'noir': Color(0xFF1E1E1E), 'noire': Color(0xFF1E1E1E),
    'gris': Color(0xFF9AA0A6), 'grise': Color(0xFF9AA0A6), 'argent': Color(0xFFC2C6CA), 'argentée': Color(0xFFC2C6CA),
    'argenté': Color(0xFFC2C6CA), 'rouge': Color(0xFFC62828), 'bordeaux': Color(0xFF7B1F2B), 'bleu': Color(0xFF1E4FA3),
    'bleue': Color(0xFF1E4FA3), 'vert': Color(0xFF2E6B3A), 'verte': Color(0xFF2E6B3A), 'jaune': Color(0xFFF2C200),
    'orange': Color(0xFFEF6C00), 'marron': Color(0xFF6D4C41), 'brun': Color(0xFF6D4C41), 'brune': Color(0xFF6D4C41),
    'beige': Color(0xFFD8C7A3), 'doré': Color(0xFFC9A44C), 'dorée': Color(0xFFC9A44C), 'violet': Color(0xFF5E3A8C),
  };
  for (final word in words) {
    final colour = colours[word];
    if (colour != null) return colour;
  }
  return const Color(0xFF9AA0A6);
}

/// The passenger's driver seen from above, as the big ride apps draw it: a car in its own colour with its shadow, the
/// light on the roof and dark windows, its nose pointing north (the marker turns it to where it goes).
Future<BitmapDescriptor> _carFromAbove(Color body) async {
  final recorder = ui.PictureRecorder();
  paintCarFromAbove(Canvas(recorder), body);
  final image = await recorder.endRecording().toImage(72, 120);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return BitmapDescriptor.bytes(png!.buffer.asUint8List(), width: 30, height: 50);
}

/// The drawing itself, on a 72 × 120 canvas.
void paintCarFromAbove(Canvas canvas, Color body) {
  // The shadow on the road, a little behind and to the right, as under a sun high in the sky.
  canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(15, 13, 46, 100), const Radius.circular(20)),
      Paint()..color = const Color(0x55000000)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5));
  final hull = RRect.fromRectAndCorners(const Rect.fromLTWH(12, 6, 48, 104),
      topLeft: const Radius.circular(22), topRight: const Radius.circular(22),
      bottomLeft: const Radius.circular(16), bottomRight: const Radius.circular(16));
  final hsl = HSLColor.fromColor(body);
  Color tone(double delta) => hsl.withLightness((hsl.lightness + delta).clamp(0.0, 1.0)).toColor();
  // Body: lighter in the middle, darker on the sides, so it reads as a curved shell.
  canvas.drawRRect(hull, Paint()..shader = ui.Gradient.linear(const Offset(12, 0), const Offset(60, 0),
      [tone(-0.16), tone(0.10), tone(0.10), tone(-0.16)], const [0, 0.42, 0.58, 1]));
  canvas.drawRRect(hull, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.5..color = tone(-0.30));
  // Mirrors.
  final mirror = Paint()..color = tone(-0.22);
  canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(6, 38, 8, 6), const Radius.circular(3)), mirror);
  canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(58, 38, 8, 6), const Radius.circular(3)), mirror);
  final glass = Paint()..shader = ui.Gradient.linear(const Offset(0, 30), const Offset(0, 90),
      [const Color(0xFF2B3440), const Color(0xFF0E1116)]);
  // Windscreen, rear window and side windows around a roof that catches the light.
  canvas.drawPath(Path()..moveTo(18, 40)..quadraticBezierTo(36, 30, 54, 40)..lineTo(50, 52)..lineTo(22, 52)..close(), glass);
  canvas.drawPath(Path()..moveTo(22, 86)..lineTo(50, 86)..lineTo(53, 96)..quadraticBezierTo(36, 101, 19, 96)..close(), glass);
  canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(22, 52, 28, 34), const Radius.circular(6)),
      Paint()..shader = ui.Gradient.linear(const Offset(22, 0), const Offset(50, 0), [tone(0.04), tone(0.18), tone(0.04)], const [0, 0.5, 1]));
  canvas.drawRect(const Rect.fromLTWH(17, 54, 4, 30), glass);
  canvas.drawRect(const Rect.fromLTWH(51, 54, 4, 30), glass);
  // Headlights at the front, red lights at the back.
  final front = Paint()..color = const Color(0xFFFFF6D8);
  canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(17, 9, 10, 4), const Radius.circular(2)), front);
  canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(45, 9, 10, 4), const Radius.circular(2)), front);
  final back = Paint()..color = const Color(0xFFB71C1C);
  canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(16, 104, 10, 3), const Radius.circular(1.5)), back);
  canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(46, 104, 10, 3), const Radius.circular(1.5)), back);
}

/// A person standing, seen from a little above, in relief (a lit sphere for the head, a rounded body, a shadow on the
/// ground): the driver's client in blue, a possible client in orange, white edged with orange ([hollow]) when he waits off
/// the driver's way. On a 64 × 84 canvas, feet at the bottom centre.
void paintPersonFigure(Canvas canvas, Color colour, {bool hollow = false}) {
  final hsl = HSLColor.fromColor(hollow ? const Color(0xFFF1F3F5) : colour);
  Color tone(double delta) => hsl.withLightness((hsl.lightness + delta).clamp(0.0, 1.0)).toColor();
  canvas.drawOval(const Rect.fromLTWH(14, 70, 36, 12), Paint()..color = const Color(0x40000000)
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
  // A white ring around everything, so the figure stands out on any map.
  final ring = Paint()..color = hollow ? colour : const Color(0xFFFFFFFF);
  // Shoulders wider than the head: a round head on a narrow body read as an « i » (« information »).
  RRect shoulders(double grown) => RRect.fromRectAndCorners(Rect.fromLTRB(8 - grown, 42 - grown, 56 + grown, 74 + grown),
      topLeft: Radius.circular(22 + grown), topRight: Radius.circular(22 + grown), bottomLeft: Radius.circular(9 + grown), bottomRight: Radius.circular(9 + grown));
  canvas.drawRRect(shoulders(4), ring);
  canvas.drawCircle(const Offset(32, 22), 17, ring);
  canvas.drawRRect(shoulders(0), Paint()..shader = ui.Gradient.linear(const Offset(8, 0), const Offset(56, 0), [tone(0.14), tone(-0.14)]));
  canvas.drawCircle(const Offset(32, 22), 13, Paint()..shader = ui.Gradient.radial(const Offset(27, 17), 16,
      [tone(0.28), tone(0), tone(-0.16)], const [0, 0.55, 1]));
}

/// The sign of a road report (see [paintRoadSign]).
Future<BitmapDescriptor> _roadSign(String kind, bool confirmed) async {
  final image = await roadSignImage(kind, confirmed: confirmed);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return BitmapDescriptor.bytes(png!.buffer.asUint8List(), width: roadSignWidth, height: roadSignWidth);
}

Future<BitmapDescriptor> _personFigure(Color colour, {bool hollow = false}) async {
  final recorder = ui.PictureRecorder();
  paintPersonFigure(Canvas(recorder), colour, hollow: hollow);
  final image = await recorder.endRecording().toImage(64, 84);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return BitmapDescriptor.bytes(png!.buffer.asUint8List(), width: 28, height: 37);
}

/// Degrees from north, from [from] to [to] (the car's direction between two positions it sent).
double bearingBetween(RidePoint from, RidePoint to) {
  final f1 = from.latitude * math.pi / 180, f2 = to.latitude * math.pi / 180;
  final dl = (to.longitude - from.longitude) * math.pi / 180;
  final y = math.sin(dl) * math.cos(f2);
  final x = math.cos(f1) * math.sin(f2) - math.sin(f1) * math.cos(f2) * math.cos(dl);
  return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
}

// The car that glides and the map that follows it (founder, 15 December 2026: « Comme Google Maps »): the sums, apart
// from the map so they are tested without one.

/// A share [t] of the straight way from [a] (0) to [b] (1).
RidePoint lerpRidePoint(RidePoint a, RidePoint b, double t) => t <= 0 ? a : t >= 1 ? b
    : RidePoint(a.latitude + (b.latitude - a.latitude) * t, a.longitude + (b.longitude - a.longitude) * t);

/// A share [t] of the turn from [from] to [to] (degrees from north), by the shorter side: 350 to 10 goes through 0.
double lerpHeading(double from, double to, double t) {
  final turn = (to - from + 540) % 360 - 180;
  return (from + turn * t.clamp(0.0, 1.0)) % 360;
}

/// Where the car's nose points after it went from [last] to [next]: the way it drove. [current] is kept under about 3 m,
/// where a parked car's GPS wanders.
double headingAfterMove(RidePoint last, RidePoint next, double current) =>
    metresBetween(last, next) > 3 ? bearingBetween(last, next) : current;

/// How long the car glides to a new position: the time since the one before, so it arrives as the next one comes, within
/// 1 to 5 seconds.
Duration glideFor(Duration sincePrevious) {
  const shortest = Duration(seconds: 1), longest = Duration(seconds: 5);
  return sincePrevious < shortest ? shortest : sincePrevious > longest ? longest : sincePrevious;
}

/// What the passenger's map keeps in view beside the car: the pickup while the driver comes, the destination on board.
RidePoint? passengerGoal({required RidePoint? pickup, required RidePoint? destination, required bool aboard}) =>
    aboard ? destination : pickup;

/// A place on the world map drawn 256 points wide (Google's zoom 0, Mercator); each zoom level doubles it.
Offset _onWorld(double latitude, double longitude) {
  final s = math.sin(latitude * math.pi / 180);
  return Offset((longitude + 180) / 360 * 256, (0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi)) * 256);
}

/// Where [point] is drawn on a flat map, north at the top, whose [camera] looks at the spot [centre] of the screen.
Offset spotOnMap(RidePoint point, CameraPosition camera, Offset centre) =>
    centre + (_onWorld(point.latitude, point.longitude) - _onWorld(camera.target.latitude, camera.target.longitude))
        * math.pow(2, camera.zoom).toDouble();

/// Whether [spot] is out of [area] or within [margin] (a share of its width and height) of one of its edges.
bool nearEdge(Rect area, Offset spot, {double margin = 0.15}) =>
    !Rect.fromLTRB(area.left + area.width * margin, area.top + area.height * margin,
        area.right - area.width * margin, area.bottom - area.height * margin).contains(spot);

/// The road of the car on its way to the passenger among [paths], with what it already drove when it is still [known].
WayLeft? _wayOf(List<RidePath> paths, WayLeft? known) {
  final road = paths.where((p) => p.name == RidePath.toPassenger).firstOrNull?.points;
  return road == null ? null : identical(known?.road, road) ? known : WayLeft(road);
}

/// Same routes, same signature, on either map.
String _pathsSignature(List<RidePath> paths) =>
    paths.map((p) => '${p.name}:${p.points.length}:${p.points.first.latitude}:${p.points.last.longitude}').join('|');

/// The camera, north at the top, that shows every one of [points] in the [free] part of the map, filling the share [room]
/// of it (0.6 leaves more than the margin of [nearEdge], so the same view is kept while the car drives in). Never closer than [closest],
/// for a car already beside its client. [centre]: the spot of the screen the camera looks at. [wholeZoom]: a browser's
/// map only knows whole zoom levels.
CameraPosition cameraOn(List<RidePoint> points, {required Rect free, required Offset centre, double closest = _placeZoom,
    double room = 0.6, bool wholeZoom = false}) {
  var box = _onWorld(points.first.latitude, points.first.longitude) & Size.zero;
  for (final p in points.skip(1)) {
    box = box.expandToInclude(_onWorld(p.latitude, p.longitude) & Size.zero);
  }
  final scale = math.min(free.width * room / math.max(box.width, 1e-9), free.height * room / math.max(box.height, 1e-9));
  var zoom = math.min(closest, math.log(scale) / math.ln2);
  if (wholeZoom) zoom = zoom.floorToDouble();
  final target = box.center - (free.center - centre) / math.pow(2, zoom).toDouble();
  final y = math.pi * (1 - 2 * target.dy / 256);
  return CameraPosition(zoom: zoom, tilt: _mapTilt, target: LatLng(
      math.atan((math.exp(y) - math.exp(-y)) / 2) * 180 / math.pi, target.dx / 256 * 360 - 180));
}

/// How much of the bottom of the map [box] is covered by the page at the column [x] (see [_GoogleRideMapState._hidden]).
double? coveredBottom(BuildContext context, RenderBox box, double x) {
  final view = View.of(context).viewId;
  bool reached(double y) {
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, box.localToGlobal(Offset(x, y)), view);
    return result.path.any((entry) => identical(entry.target, box));
  }
  final height = box.size.height;
  if (reached(height - 1)) return 0;
  var free = 0.0, hidden = height;
  while (hidden - free > 1) {
    final middle = (free + hidden) / 2;
    reached(middle) ? free = middle : hidden = middle;
  }
  return free == 0 ? null : height - free;
}

/// A drawing in each direction, for a browser only: Google's map of a page ignores the rotation of a marker, so the car
/// and the arrow are drawn already turned, every 5 degrees, each once and only when a street needs it.
class TurnedDrawing {
  TurnedDrawing(this._paint, this._canvas, this._width, this._ready);
  final void Function(Canvas canvas) _paint;
  /// The size the drawing is made for, and its width on the map.
  final Size _canvas;
  final double _width;
  final VoidCallback _ready;
  final _icons = <int, BitmapDescriptor>{};
  final _asked = <int>{};
  BitmapDescriptor? _last;

  static const _step = 5;

  /// The drawing turned to [degrees] from north; the last one shown while that one is made, null before any.
  BitmapDescriptor? at(double degrees) {
    final step = (degrees / _step).round() % (360 ~/ _step);
    final icon = _icons[step];
    if (icon != null) return _last = icon;
    if (_asked.add(step)) {
      turned(_paint, _canvas, _width, step * _step.toDouble()).then((made) { _icons[step] = made; _ready(); });
    }
    return _last;
  }

  /// One direction. Its picture is written in its address (« data: ») rather than given as bytes: from bytes the map
  /// would make, at each move of the car, a new object of the page that it never frees.
  static Future<BitmapDescriptor> turned(void Function(Canvas canvas) paint, Size canvas, double width, double degrees) async {
    final side = math.sqrt(canvas.width * canvas.width + canvas.height * canvas.height);
    final recorder = ui.PictureRecorder();
    paint(Canvas(recorder)
      ..translate(side / 2, side / 2)
      ..rotate(degrees * math.pi / 180)
      ..translate(-canvas.width / 2, -canvas.height / 2));
    final image = await recorder.endRecording().toImage(side.ceil(), side.ceil());
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final shown = side * width / canvas.width;
    return AssetMapBitmap(Uri.dataFromBytes(png!.buffer.asUint8List(), mimeType: 'image/png').toString(), width: shown, height: shown);
  }
}

class _GoogleRideMap extends StatefulWidget {
  const _GoogleRideMap({required this.origin, required this.destination, required this.onTap, this.driver, this.paths = const [],
      this.clients = const [], this.prospects = const [], this.follow = false, this.heading, this.carColour, this.onCentre});
  final RidePoint? origin, destination, driver;
  final void Function(RidePoint centre)? onCentre;
  final String? carColour;
  final List<RidePath> paths;
  final List<RidePoint> clients, prospects;
  final bool follow;
  final double? heading;
  final void Function(RidePoint point) onTap;
  @override
  State<_GoogleRideMap> createState() => _GoogleRideMapState();
}

/// Seen from straight above, like Uber's map (founder, 5 December 2026: « identique »): no tilt, north at the top.
const _mapTilt = 0.0;
/// The city before any place is known.
const _homeZoom = 15.0;
/// One place known (this phone's position, the pickup or the destination alone): the streets around it.
const _placeZoom = 17.0;
const _placeBearing = 0.0;

/// The camera on one place: the streets around it, seen from above, north up (Uber).
CameraPosition placeCamera(RidePoint place) =>
    CameraPosition(target: LatLng(place.latitude, place.longitude), zoom: _placeZoom, tilt: _mapTilt, bearing: _placeBearing);

/// The camera on the city before any place is known.
CameraPosition get cityCamera =>
    CameraPosition(target: LatLng(yaoundeCentre.latitude, yaoundeCentre.longitude), zoom: _homeZoom, tilt: _mapTilt);

class _GoogleRideMapState extends State<_GoogleRideMap> with TickerProviderStateMixin {
  GoogleMapController? _controller;
  BitmapDescriptor? _arrow, _car, _client, _prospect, _offWay;
  /// The road signs, each drawn the first time a report needs it (null while it is drawn).
  final _signs = <String, BitmapDescriptor?>{};

  BitmapDescriptor? _signOf(RoadReportView report) {
    final name = roadSignPicture(report.kind, confirmed: report.confirmed);
    if (!_signs.containsKey(name)) {
      _signs[name] = null;
      _roadSign(report.kind, report.confirmed).then((icon) { if (mounted) setState(() => _signs[name] = icon); });
    }
    return _signs[name];
  }
  // The two ends of the trip, drawn for the day or the night map.
  BitmapDescriptor? _start, _end;
  bool? _endsNight;
  Color? _carDrawn;
  // In a browser only: the car and the arrow drawn in each direction.
  TurnedDrawing? _turnedCar, _turnedArrow;

  // The car as drawn (the passenger's driver, or the driver's own arrow in navigation): it glides from one position to
  // the next and turns to where it goes, instead of jumping every few seconds.
  late final AnimationController _glide;
  RidePoint? _shown, _glideFrom;
  double _shownHeading = 0, _headingFrom = 0, _headingTo = 0;
  Duration _positionAt = Duration.zero, _drawnAt = Duration.zero;
  // At most 20 drawings a second (10 in a browser, where each one costs more): finer than a pixel of movement anyway.
  static const _drawEvery = kIsWeb ? Duration(milliseconds: 95) : Duration(milliseconds: 49);
  // In navigation only the camera moves: 30 times a second, smooth to the eye and bearable for a phone all day long.
  static const _rideEvery = Duration(milliseconds: 31);
  // A car turns at once at the corner, not all along the next street.
  static const _turnTime = Duration(seconds: 1);
  // Farther than any drive between two positions: another car, or a long silence. It is shown there at once.
  static const _tooFar = 1500.0;

  // The passenger's map follows the car until he moves the map himself; « Recentrer » follows it again.
  bool _tracking = true;
  // In navigation, the driver's own gesture holds the camera; « Recentrer », or a while without a touch, frees it. The
  // driver's page shares the notifier to show its button ([DrivingView]).
  final _ownHeld = ValueNotifier(false);
  ValueNotifier<bool>? _heldHere;
  ValueNotifier<bool> get _held => _heldHere ?? _ownHeld;
  Duration _heldAt = Duration.zero;
  // The map coming down behind the car, then riding with it ([_riding]).
  late final AnimationController _arriving;
  CameraPosition? _arrivingFrom;
  bool _riding = false;
  DrivingView? _driving;
  // The size of the map, then of its part the driver's bar leaves free.
  Size _size = Size.zero;
  Size get _free => Size(_size.width - _inset.horizontal, _size.height - _inset.vertical);
  EdgeInsets get _inset => widget.follow ? _driving?.inset ?? EdgeInsets.zero : EdgeInsets.zero;
  // The fingers on the map and where each one landed.
  final _fingers = <int, Offset>{};
  DateTime _touchedAt = DateTime(2000);
  // A camera move asked by the map itself, not by a gesture.
  bool _ownMove = false;
  // How much of the bottom of the map the page's panel hides, on the side of the « Recentrer » button.
  double _underPanel = 0;
  // Opens on the place already known, else on the city centre.
  late CameraPosition _camera;
  // The tilt asked for after the last stop: when the map cannot tilt more there, it is not asked again (no loop).
  double? _tiltAsked;

  void _idle() {
    _ownMove = false;
    widget.onCentre?.call(RidePoint(_camera.target.latitude, _camera.target.longitude));
    if (widget.follow) return;
    // Always tilted (founder: « permanent »): after a zoom that let the map lay flatter, it is tilted again, once.
    if (_camera.tilt < _mapTilt - 1 && _tiltAsked != _camera.zoom) _tilt(zoom: _camera.zoom);
  }

  /// Down onto one place, tilted among the buildings.
  void _closeOn(RidePoint place) => _controller?.animateCamera(CameraUpdate.newCameraPosition(placeCamera(place)));

  /// The map is ready. In a browser Google only takes the centre and the zoom from the first position, so the map opens
  /// flat: it is tilted here, and brought onto the place already known when the position came before the map.
  void _created(GoogleMapController controller) {
    _controller = controller;
    final o = widget.origin, d = widget.destination, car = widget.driver;
    if (widget.follow) {
      _navigate();
    } else if (car != null) {
      _afterLayout(() => _keepInView(now: true));
    } else if (widget.paths.isNotEmpty || widget.prospects.isNotEmpty || (o != null && d != null)) {
      _afterLayout(_frameAll);
    } else if (o != null || d != null) {
      _closeOn((o ?? d)!);
    } else {
      controller.moveCamera(CameraUpdate.newCameraPosition(
          CameraPosition(target: _camera.target, zoom: _camera.zoom, tilt: _mapTilt, bearing: _camera.bearing)));
    }
  }

  Duration get _now => WidgetsBinding.instance.currentSystemFrameTimeStamp;

  /// Whether the map leans and turns: always on a phone; in a browser, only Google's vector map.
  bool get _turns => !kIsWeb || turningMap(_controller?.mapId ?? -1);

  /// Navigation: the view from behind the car as it is drawn now, the road ahead towards the top.
  CameraPosition _behindCar() {
    final car = _shown ?? widget.driver!, turns = _turns;
    final zoom = turns ? drivingZoom : _placeZoom, tilt = turns ? drivingTilt : _mapTilt, heading = turns ? _shownHeading : 0.0;
    // A phone's map puts the car in its place with its padding (see build).
    return CameraPosition(zoom: zoom, tilt: tilt, bearing: heading, target: kIsWeb
        ? lookAhead(car, below: _free.height * (drivingAnchor - 0.5), height: _free.height, zoom: zoom, tilt: tilt, heading: heading)
        : _at(car));
  }

  void _look(CameraPosition view) {
    final controller = _controller;
    if (controller == null) return;
    if (!moveDrivingMap(controller.mapId, latitude: view.target.latitude, longitude: view.target.longitude, zoom: view.zoom,
        tilt: view.tilt, heading: view.bearing)) {
      controller.moveCamera(CameraUpdate.newCameraPosition(view));
    }
  }

  /// Down behind the car in one movement, when navigation starts or after the driver looked around; at once when the phone
  /// asks for no animation.
  void _navigate() {
    if (_controller == null || widget.driver == null) return;
    // Giving it back calls here again.
    if (_held.value) {
      _held.value = false;
      return;
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _arriving.stop();
      _look(_behindCar());
      if (!_riding) setState(() => _riding = true);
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
    if (_arriving.isCompleted) setState(() => _riding = true);
  }

  /// The driver's page says the map is held, or gives it back (« Recentrer »).
  void _heldChanged() {
    if (!mounted || !widget.follow) return;
    if (_held.value) {
      _arriving.stop();
      setState(() => _riding = false);
    } else if (!_riding && !_arriving.isAnimating) {
      _navigate();
    }
  }

  /// The car moved or turned: it glides there from where it is drawn now. At once when it was not on the map yet, when
  /// the phone asks for no animation, or when it is too far for a drive.
  void _moveCar(_GoogleRideMap old) {
    final car = widget.driver, last = old.driver;
    if (car == null) {
      _glide.stop();
      _shown = null;
      // The next car is another ride: it starts afresh.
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
    final back = widget.follow && _held.value && _fingers.isEmpty && now - _heldAt >= drivingLookAround;
    if (car == last && heading == _headingTo && !opened && !back) return;
    final since = now - _positionAt;
    if (car != last) _positionAt = now;
    _headingTo = heading;
    final from = _shown;
    if (from == null || opened || MediaQuery.disableAnimationsOf(context) || metresBetween(from, car) > _tooFar) {
      _glide.stop();
      _shown = car;
      _shownHeading = heading;
      // Same view, the car put farther on; or navigation starts.
      if (widget.follow && (opened || back || (!_riding && !_held.value && !_arriving.isAnimating))) {
        _afterLayout(_navigate);
      } else if (_riding) {
        _look(_behindCar());
      }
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
    void move() {
      _shown = lerpRidePoint(from, car, _glide.value);
      _shownHeading = lerpHeading(_headingFrom, _headingTo,
          _glide.value * _glide.duration!.inMilliseconds / _turnTime.inMilliseconds);
    }
    // Navigation: the map alone moves, under an arrow that stays in place; nothing else is drawn again.
    if (widget.follow && _riding) {
      move();
      _look(_behindCar());
    } else {
      setState(move);
    }
  }

  /// The passenger's map: the car and where it goes (the pickup, then the destination) stay in the part of the map the
  /// panel leaves free. It moves only when one of them gets near an edge or could be seen twice as close, or [now].
  void _keepInView({bool now = false}) {
    final controller = _controller, car = widget.driver, box = context.findRenderObject();
    if (controller == null || car == null || widget.follow || !_tracking || box is! RenderBox || !box.hasSize) return;
    final hidden = _hidden(box, box.size.width / 2);
    if (hidden == null) return;
    final (free, centre) = _seenPart(box.size, hidden);
    final seen = [car, ?_goal(widget)];
    final framed = cameraOn([?_shown, ...seen], free: free, centre: centre, wholeZoom: kIsWeb);
    if (!now && framed.zoom < _camera.zoom + 1 && !seen.any((p) => nearEdge(free, spotOnMap(p, _camera, centre)))) return;
    _ownMove = true;
    controller.animateCamera(CameraUpdate.newCameraPosition(framed), duration: const Duration(milliseconds: 800));
  }

  /// The part of the map above the page's panel, which hides the bottom [hidden], and the spot the camera looks at.
  (Rect, Offset) _seenPart(Size size, double hidden) {
    final insets = MediaQuery.paddingOf(context);
    return (
      // At least a strip to frame in, above a panel that leaves less.
      Rect.fromLTRB(0, insets.top, size.width, math.max(insets.top + 120, size.height - hidden)),
      // The camera looks at the middle of the part its bottom padding leaves; a browser's map knows no padding.
      Offset(size.width / 2, (size.height - (kIsWeb ? 0 : insets.bottom)) / 2),
    );
  }

  /// Everything drawn, above the panel: the routes with their two ends, the driver's own place (his [_GoogleRideMap.origin])
  /// and the clients around him. The tester's recording of 16 December 2026: a new ride's trip was framed on the whole
  /// map, and its card then hid the driver, his client and the road.
  ///
  /// [always] false: only when one of them left that part (the driver drives on while a ride waits for his answer).
  void _frameAll({bool always = true}) {
    final box = context.findRenderObject();
    if (_controller == null || widget.follow || box is! RenderBox || !box.hasSize) return;
    final all = [?widget.origin, ?widget.destination, for (final p in widget.paths) ...p.points, ...widget.clients, ...widget.prospects];
    if (all.isEmpty) return;
    // Under a sheet or another page, the panel cannot be measured: the whole map, as before.
    final (part, centre) = _seenPart(box.size, _hidden(box, box.size.width / 2) ?? 0);
    // A client's figure stands above his place ([_personFigure]): room for it under the top of the screen.
    final figures = widget.clients.isNotEmpty || widget.prospects.isNotEmpty;
    final free = Rect.fromLTRB(part.left, part.top + (figures ? math.min(44, part.height / 4) : 0), part.right, part.bottom);
    if (!always && all.every((p) => free.contains(spotOnMap(p, _camera, centre)))) return;
    _ownMove = true;
    _controller!.animateCamera(CameraUpdate.newCameraPosition(cameraOn(all, free: free, centre: centre, room: 0.78, wholeZoom: !_turns)));
  }

  static RidePoint? _goal(_GoogleRideMap map) => passengerGoal(pickup: map.origin, destination: map.destination,
      aboard: map.paths.any((p) => p.aboard));

  /// How much of the bottom of the map lies under the page's panel at the column [x]. The page lays the panel over the
  /// map without telling its height, so the map looks for the lowest spot where a touch still reaches it. Null when
  /// none does: another page or a sheet is over the map, which then waits for the car's next position.
  double? _hidden(RenderBox box, double x) => coveredBottom(context, box, x);

  /// After the page is laid out, so the panel is where the passenger sees it.
  void _afterLayout(VoidCallback action) {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) { if (mounted) action(); })
      ..ensureVisualUpdate();
  }

  void _placeButton() {
    final box = context.findRenderObject();
    if (_tracking || box is! RenderBox || !box.hasSize) return;
    final hidden = _hidden(box, box.size.width - 40);
    if (hidden != null && (hidden - _underPanel).abs() > 1) setState(() => _underPanel = hidden);
  }

  /// The person moves the map himself: the passenger's map stops following, the driver's waits for him.
  void _letGo() {
    if (widget.driver == null) return;
    if (widget.follow) {
      _heldAt = _now;
      _held.value = true;
      return;
    }
    if (!_tracking) return;
    setState(() => _tracking = false);
    _afterLayout(_placeButton);
  }

  void _recentre() {
    setState(() => _tracking = true);
    _keepInView(now: true);
  }

  void _tilt({required double zoom}) {
    _tiltAsked = zoom;
    _controller?.animateCamera(CameraUpdate.newCameraPosition(
        CameraPosition(target: _camera.target, zoom: zoom, tilt: _mapTilt, bearing: _camera.bearing)));
  }

  @override
  void initState() {
    super.initState();
    _glide = AnimationController(vsync: this)..addListener(_drawGlide);
    _arriving = AnimationController(vsync: this, duration: drivingArrival)..addListener(_arrive);
    _ownHeld.addListener(_heldChanged);
    _shown = widget.driver;
    _shownHeading = _headingTo = widget.heading ?? 0;
    _positionAt = WidgetsBinding.instance.currentSystemFrameTimeStamp;
    final place = widget.origin ?? widget.destination;
    _camera = place != null && !(widget.origin != null && widget.destination != null) ? placeCamera(place) : cityCamera;
    if (kIsWeb) {
      _turnedArrow = TurnedDrawing(paintCarArrow, const Size(96, 96), 44, _redraw);
    } else {
      _carArrow().then((icon) { if (mounted) setState(() => _arrow = icon); });
    }
    _personFigure(RidePath.blue).then((icon) { if (mounted) setState(() => _client = icon); });
    _personFigure(RidePath.orange).then((icon) { if (mounted) setState(() => _prospect = icon); });
    _personFigure(RidePath.orange, hollow: true).then((icon) { if (mounted) setState(() => _offWay = icon); });
    _drawCar();
  }

  void _drawCar() {
    final colour = carPaint(widget.carColour);
    if (colour == _carDrawn) return;
    _carDrawn = colour;
    if (kIsWeb) {
      _turnedCar = TurnedDrawing((canvas) => paintCarFromAbove(canvas, colour), const Size(72, 120), 30, _redraw);
      return;
    }
    _carFromAbove(colour).then((icon) { if (mounted && _carDrawn == colour) setState(() => _car = icon); });
  }

  void _redraw() { if (mounted) setState(() {}); }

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
  }

  @override
  void dispose() {
    _heldHere?.removeListener(_heldChanged);
    _ownHeld.dispose();
    _arriving.dispose();
    _glide.dispose();
    super.dispose();
  }

  LatLng _at(RidePoint p) => LatLng(p.latitude, p.longitude);

  WayLeft? _way;

  /// The yellow line left in front of the car as it is drawn now, its black edge first.
  List<Polyline> _yellow(_GoogleRideMap map) {
    final left = (_way = _wayOf(map.paths, _way))?.from(_shown ?? map.driver!);
    return [
      if (left != null) for (final (i, (colour, width)) in [(RidePath.yellowEdge, RidePath.edgeWidth), (RidePath.yellow, 6)].indexed)
        Polyline(polylineId: PolylineId('${RidePath.toPassenger}$i'), points: [for (final p in left) _at(p)], color: colour, width: width,
            zIndex: map.paths.length + i, startCap: Cap.roundCap, endCap: Cap.roundCap, jointType: JointType.round),
    ];
  }

  /// Same routes and same clients around, same signature: the camera is framed only when they really change.
  static String _signature(_GoogleRideMap map) => [
    _pathsSignature(map.paths),
    for (final p in map.prospects) '${p.latitude}:${p.longitude}',
  ].join('|');

  @override
  void didUpdateWidget(_GoogleRideMap old) {
    super.didUpdateWidget(old);
    final o = widget.origin, d = widget.destination, car = widget.driver;
    _drawCar();
    _moveCar(old);
    if (widget.follow) {
      // The view from behind the car, whatever else changes.
    } else if (old.follow) {
      // Out of navigation: flat again, north at the top.
      _arriving.stop();
      _riding = false;
      _afterLayout(() => _held.value = false);
      final seen = old.driver ?? widget.origin;
      _controller?.animateCamera(CameraUpdate.newCameraPosition(
          CameraPosition(target: seen == null ? _camera.target : _at(seen), zoom: _homeZoom, tilt: _mapTilt)));
    } else if (car != null) {
      // The passenger's map follows his driver's car rather than the whole trip. The panel may change with the ride.
      final look = car != old.driver || _goal(widget) != _goal(old);
      _afterLayout(() { _placeButton(); if (look) _keepInView(); });
    } else if ((widget.paths.isNotEmpty || widget.prospects.isNotEmpty) && _signature(widget) != _signature(old)) {
      // Frame every drawn route once, when they arrive; the panel may grow with them.
      _afterLayout(_frameAll);
    } else if (widget.paths.isNotEmpty || widget.prospects.isNotEmpty) {
      if (o != old.origin || d != old.destination) _afterLayout(() => _frameAll(always: false));
    } else if (o != null && d != null && (o != old.origin || d != old.destination)) {
      _afterLayout(_frameAll);
    } else if (o != null && o != old.origin) {
      _closeOn(o);
    } else if (d != null && d != old.destination) {
      _closeOn(d);
    }
  }

  void _drawEnds(bool night) {
    if (_endsNight == night) return;
    _endsNight = night;
    // A driver waiting for a ride: his own place, larger than the meeting points of the others.
    _endMark(square: false, night: night, width: RoadMarks.maybeOf(context) == null ? 24 : 38, own: RoadMarks.maybeOf(context) != null).then((icon) { if (mounted && _endsNight == night) setState(() => _start = icon); });
    _endMark(square: true, night: night).then((icon) { if (mounted && _endsNight == night) setState(() => _end = icon); });
  }

  @override
  Widget build(BuildContext context) {
    final night = Theme.of(context).brightness == Brightness.dark;
    _drawEnds(night);
    final road = RoadMarks.maybeOf(context);
    final carIcon = kIsWeb ? _turnedCar?.at(_shownHeading - _camera.bearing) : _car;
    final cells = widget.driver == null && !widget.follow ? NearbyCarsLayer.of(context) : const <RidePoint>[];
    final arrowIcon = kIsWeb ? _turnedArrow?.at(_shownHeading - _camera.bearing) : _arrow;
    final turn = kIsWeb ? 0.0 : _shownHeading;
    final browser = kIsWeb && _driving != null, inset = _inset;
    return LayoutBuilder(builder: (context, constraints) {
    _size = constraints.biggest;
    // In a browser the map has no padding: it ends where the driver's bar begins, so Google's name stays in sight.
    return Stack(fit: StackFit.expand, children: [
    Padding(padding: kIsWeb ? inset : EdgeInsets.zero, child: Listener(
    onPointerDown: (event) {
      _fingers[event.pointer] = event.localPosition;
      _touchedAt = DateTime.now();
      if (_fingers.length > 1) _letGo();
    },
    onPointerMove: (event) {
      final landed = _fingers[event.pointer];
      if (landed != null && (event.localPosition - landed).distance > kTouchSlop) _letGo();
    },
    onPointerUp: (event) => _fingers.remove(event.pointer),
    onPointerCancel: (event) => _fingers.remove(event.pointer),
    // A mouse wheel or a touchpad.
    onPointerSignal: (_) => _letGo(),
    onPointerPanZoomStart: (_) => _letGo(),
    child: GoogleMap(
    // A browser's vector map keeps the colours it was created with: another one when the driver changes the theme.
    key: browser ? ValueKey(night) : null,
    // Named for the driver's map of a browser only: that is how web/flutter_bootstrap.js knows it must lean and turn.
    colorScheme: !browser ? null : night ? MapColorScheme.dark : MapColorScheme.light,
    // Google's camera arrows would sit under the road report button.
    webCameraControlEnabled: !browser,
    // Greys only, by day and by night (no Map ID: its Google Cloud style would bring the green back in a browser).
    style: night ? darkMapStyle : lightMapStyle,
    initialCameraPosition: _camera,
    onMapCreated: _created,
    onCameraMove: (position) => _camera = position,
    // A double tap zooms without any finger moving: a move the map did not ask for, just after a touch.
    onCameraMoveStarted: () {
      if (!_ownMove && !widget.follow && DateTime.now().difference(_touchedAt) < const Duration(seconds: 1)) _letGo();
    },
    onCameraIdle: _idle,
    buildingsEnabled: true,
    // The tilt stays (founder: « permanent »): two fingers zoom and turn the map, they no longer lay it flat.
    tiltGesturesEnabled: false,
    // In navigation the car sits in the lower third of the part the driver's bar leaves free.
    padding: widget.follow ? inset + EdgeInsets.only(top: math.max(0, _free.height * (2 * drivingAnchor - 1)))
        // Otherwise the Google logo stays above the floating bar, as Google requires.
        : EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
    onTap: (latLng) => widget.onTap(RidePoint(latLng.latitude, latLng.longitude)),
    myLocationButtonEnabled: false,
    mapToolbarEnabled: false,
    // Two fingers zoom; the + and − buttons only hid part of the map.
    zoomControlsEnabled: false,
    gestureRecognizers: {Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)},
    // One finger moves the map: it fills the page, nothing scrolls behind it. Left alone, Google asks an iPhone for two
    // fingers with a message over the whole map (the tester's recording, 16 December 2026).
    webGestureHandling: WebGestureHandling.greedy,
    polylines: {
      if (widget.driver != null) ..._yellow(widget),
      for (final (i, path) in widget.paths.indexed)
        if (path.name != RidePath.toPassenger) Polyline(polylineId: PolylineId('${path.name}$i'), points: [for (final p in path.points) _at(p)], color: path.color,
            width: path.width + (widget.follow ? 3 : 0),
            // The way to the client over the rest of the trip, which often comes back along the same street.
            zIndex: path.name == RidePath.toClient ? widget.paths.length : i, startCap: Cap.roundCap, endCap: Cap.roundCap, jointType: JointType.round),
    },
    markers: {
      if (carIcon != null)
        for (final (i, cell) in cells.indexed)
          Marker(markerId: MarkerId('voiture-proche-$i'), position: _at(cell), icon: carIcon,
              alpha: .68, zIndexInt: -1, anchor: const Offset(.5, 1)),
      // In navigation the car arrow already shows where the driver starts from.
      if (widget.origin != null && !widget.follow)
        Marker(markerId: const MarkerId('depart'), position: _at(widget.origin!), infoWindow: InfoWindow(title: tr('Départ')),
            icon: _start ?? BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure), anchor: _start != null ? const Offset(0.5, 0.5) : const Offset(0.5, 1),
            // The driver's own arrow points where the car goes; the ring of a departure has no direction.
            rotation: _start != null && RoadMarks.maybeOf(context) != null ? widget.heading ?? 0 : 0, flat: RoadMarks.maybeOf(context) != null),
      if (widget.destination != null)
        Marker(markerId: const MarkerId('arrivee'), position: _at(widget.destination!), infoWindow: InfoWindow(title: tr('Arrivée')),
            icon: _end ?? BitmapDescriptor.defaultMarker, anchor: _end != null ? const Offset(0.5, 0.5) : const Offset(0.5, 1)),
      if (widget.driver != null && widget.follow) ...[
        // The driver's own car while he looks around: an arrow turned where it goes, lying flat on the map. The rest of the
        // time the arrow is drawn over the map (see below).
        if (!_riding && arrowIcon != null)
        Marker(markerId: const MarkerId('voiture'), position: _at(_shown ?? widget.driver!), icon: arrowIcon, flat: true,
            rotation: turn, anchor: const Offset(0.5, 0.5), zIndexInt: 10),
      ] else if (widget.driver != null)
        // The passenger's driver: the car seen from above, in its colour, lying on the map and turned where it goes.
        Marker(markerId: const MarkerId('chauffeur'), position: _at(_shown ?? widget.driver!), infoWindow: InfoWindow(title: tr('Ton chauffeur')),
            icon: carIcon ?? BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure), flat: carIcon != null,
            rotation: carIcon != null ? turn : 0, anchor: carIcon != null ? const Offset(0.5, 0.5) : const Offset(0.5, 1),
            zIndexInt: 10),
      for (final (i, client) in widget.clients.indexed)
        Marker(markerId: MarkerId('client$i'), position: _at(client), infoWindow: InfoWindow(title: tr('Ton client')),
            icon: _client ?? BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure), zIndexInt: 6),
      for (final (i, prospect) in widget.prospects.indexed)
        Marker(markerId: MarkerId('possible$i'), position: _at(prospect), infoWindow: InfoWindow(title: tr('Client possible')),
            icon: (OffWayClients.of(context).contains(prospect) ? _offWay : _prospect) ?? BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueOrange), zIndexInt: 5),
      // Drivers only (founder, 10 December 2026): one sign and one colour per kind of alert (28 December 2026).
      if (road != null)
        for (final report in road.reports)
          Marker(markerId: MarkerId('route-${report.reportId}'), position: _at(report.point), anchor: const Offset(0.5, 0.5),
              icon: _signOf(report) ?? BitmapDescriptor.defaultMarkerWithHue(HSVColor.fromColor(roadKindColour(report.kind)).hue),
              zIndexInt: report.confirmed ? 4 : 3, onTap: () => road.onTap(report)),
    },
    ))),
    if (widget.follow && widget.driver != null && _riding)
      Positioned(left: inset.left + _free.width / 2 - DrivingArrow.size / 2,
          top: inset.top + _free.height * drivingAnchor - DrivingArrow.size / 2,
          child: _turns ? const DrivingArrow() : AnimatedBuilder(animation: _glide,
              builder: (context, _) => DrivingArrow(turn: _shownHeading, lying: false))),
    // The passenger moved the map: one tap brings it back on the car, just above the panel.
    if (widget.driver != null && !widget.follow && !_tracking)
      Positioned(right: 16, bottom: math.max(_underPanel, MediaQuery.paddingOf(context).bottom) + 16,
          child: OuimoonGlass(radius: 24, child: Material(type: MaterialType.transparency, child: SizedBox.square(dimension: 48,
              child: IconButton(tooltip: tr('Recentrer sur le taxi'), onPressed: _recentre, icon: const Icon(Icons.my_location)))))),
    ]);
    });
  }
}

/// A car seen from the side, drawn rather than an icon (the shared car light, the VIP car dark), like the ride choices
/// of the big transport apps.
class CarSilhouette extends CustomPainter {
  const CarSilhouette({required this.body, required this.window});
  final Color body, window;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 64, size.height / 30);
    final shell = Path()
      ..moveTo(3, 20.5)
      ..cubicTo(3, 17.9, 4.8, 15.9, 7.4, 15.5)
      ..lineTo(16, 13.9)
      ..lineTo(23.4, 7.8)
      ..cubicTo(24.8, 6.7, 26.4, 6.1, 28.2, 6.1)
      ..lineTo(40.8, 6.1)
      ..cubicTo(43.1, 6.1, 45.1, 7, 46.6, 8.6)
      ..lineTo(51.6, 13.9)
      ..lineTo(57.2, 14.8)
      ..cubicTo(59.6, 15.2, 61.2, 17.1, 61.2, 19.4)
      ..lineTo(61.2, 22.5)
      ..lineTo(3, 22.5)
      ..close();
    canvas.drawPath(shell, Paint()..color = body);
    final glass = Paint()..color = window;
    canvas.drawPath(Path()
      ..moveTo(25.4, 8.6)..cubicTo(26.3, 7.8, 27.4, 7.4, 28.7, 7.4)..lineTo(33.6, 7.4)..lineTo(33.6, 13.7)..lineTo(19.6, 13.7)..close(), glass);
    canvas.drawPath(Path()
      ..moveTo(36.6, 7.4)..lineTo(41.2, 7.4)..cubicTo(42.8, 7.4, 44.2, 8, 45.3, 9.1)..lineTo(49.6, 13.7)..lineTo(36.6, 13.7)..close(), glass);
    for (final x in const [15.5, 48.5]) {
      canvas.drawCircle(Offset(x, 23.4), 4.6, Paint()..color = const Color(0xFF111111));
      canvas.drawCircle(Offset(x, 23.4), 1.8, Paint()..color = const Color(0xFF9A9A9A));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(CarSilhouette old) => old.body != body || old.window != window;
}

/// The pin of « Choisir sur la carte », its foot on the point (Uber): a round head in the ink of the theme with a
/// square of the paper colour, a stick, a small shadow on the ground.
class _CentrePin extends StatelessWidget {
  const _CentrePin();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(label: tr('Repère au centre de la carte'), child: SizedBox(width: 40, height: 64, child: Column(children: [
      Container(
        width: 38, height: 38, alignment: Alignment.center,
        decoration: BoxDecoration(shape: BoxShape.circle, color: scheme.onSurface,
            boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 8, offset: Offset(0, 3))]),
        child: Container(width: 11, height: 11, color: scheme.surface),
      ),
      Container(width: 3, height: 20, color: scheme.onSurface),
      Container(width: 10, height: 4, decoration: BoxDecoration(color: const Color(0x55000000), borderRadius: BorderRadius.circular(5))),
    ])));
  }
}
