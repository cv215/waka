import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../../../core/presentation/ouimoon_glass.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../../core/presentation/waka_page.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';

import '../../../core/presentation/preference_store.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/payment_models.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../payments/presentation/pay_dialog.dart';
import '../data/recent_places.dart';

/// Launch city (R11): Yaoundé. The server alone decides whether a point is inside the area.
const yaoundeCentre = RidePoint(3.848, 11.502);

String rideMessage(PhotoFailure failure) => switch (failure) {
  PhotoFailure.denied => 'La session est refusée. Reconnecte-toi.',
  PhotoFailure.outsideServiceArea => 'Ouimoon roule pour l’instant à Yaoundé seulement : choisis un départ et une arrivée dans la ville.',
  PhotoFailure.noRoute => 'Aucune route praticable entre ces deux points. Choisis-en d’autres.',
  PhotoFailure.expired => 'Ce prix a expiré. Redemande le prix.',
  PhotoFailure.notEditable => 'Cette course ne peut plus être modifiée.',
  PhotoFailure.notFound => 'Cette course n’existe plus.',
  PhotoFailure.keyReused => 'Cette demande ne correspond plus au serveur. Recommence.',
  PhotoFailure.unavailable => 'Le service est momentanément indisponible. Réessaie plus tard.',
  PhotoFailure.uncertain => 'La réponse n’est pas arrivée. Réessaie : la même demande sera renvoyée, sans doublon.',
  // Usually an app older than the server (a page left open across an update): reloading fixes it.
  PhotoFailure.invalidResponse => 'L’application n’est plus à jour : recharge la page (ou mets l’application à jour), puis réessaie.',
  _ => 'Demande refusée : vérifie le départ, l’arrivée et le nombre de personnes.',
};

/// On board or after: the passenger's trip turns from blue to black.
bool _aboard(String state) => state == 'boarded' || state == 'finished';

String rideStateLabel(String state) => switch (state) {
  'awaiting_payment' => 'Chauffeur trouvé : paie pour confirmer',
  'confirmed' => 'Ton chauffeur arrive',
  'driver_arrived' => 'Ton chauffeur est là',
  'boarded' => 'Tu es à bord. Bonne route !',
  'finished' => 'Course terminée. Merci d’avoir voyagé avec Ouimoon.',
  'cancelled_by_client' => 'Course annulée.',
  'cancelled_by_driver' => 'Le chauffeur a annulé : la course est remboursée.',
  'client_absent' => 'Le chauffeur ne t’a pas trouvé au départ.',
  'expired' => 'Le délai de paiement est passé : la course est annulée.',
  _ => state,
};

/// Where this phone is. Null when the position cannot be read (refused, no GPS, or a page without HTTPS).
typedef ReadPosition = Future<RidePoint?> Function();

/// Android: Google's location service first. When the person declines Google's « Location Accuracy », it fails and each
/// later call would ask again (every 2 seconds while driving), so the phone's own location is used for a day, also
/// after the app is closed (kept on this device only); Google's location is tried again the next day.
DateTime? _phoneLocationUntil;

Future<RidePoint?> devicePosition() async {
  final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  try {
    if (!await Geolocator.isLocationServiceEnabled()) return null;
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
    if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) return null;
    if (android) _phoneLocationUntil ??= DateTime.tryParse(await readPreference('waka_phone_location') ?? '') ?? DateTime(2000);
    if (android && DateTime.now().isAfter(_phoneLocationUntil!)) {
      try {
        final p = await Geolocator.getCurrentPosition(
            locationSettings: AndroidSettings(accuracy: LocationAccuracy.high, timeLimit: const Duration(seconds: 10)));
        return RidePoint(p.latitude, p.longitude);
      } on Exception {
        _phoneLocationUntil = DateTime.now().add(const Duration(days: 1));
        unawaited(writePreference('waka_phone_location', _phoneLocationUntil!.toIso8601String()));
      }
    }
    final p = await Geolocator.getCurrentPosition(locationSettings: android
        ? AndroidSettings(accuracy: LocationAccuracy.high, timeLimit: const Duration(seconds: 10), forceLocationManager: true)
        : const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 10)));
    return RidePoint(p.latitude, p.longitude);
  } on Exception {
    // No fresh fix (indoors, slow GPS): the last one the phone knows is better than none.
    if (!android) return null;
    try {
      final last = await Geolocator.getLastKnownPosition(forceAndroidLocationManager: true);
      return last == null ? null : RidePoint(last.latitude, last.longitude);
    } on Exception {
      return null;
    }
  }
}

/// A route drawn on the map. Widths are fixed so overlapping routes stay readable: the widest underneath.
class RidePath {
  const RidePath(this.name, this.points, this.color, this.width);
  final String name;
  final List<RidePoint> points;
  final Color color;
  final int width;
  /// The colours of the routes (founder, 4 December 2026): black for the way the car goes, blue for the way to the
  /// client (the driver's way to his next pickup, the passenger's trip until he gets in), orange for possible clients.
  /// « Black » is the theme's action colour, so it stays visible on the night map.
  static const blue = Color(0xFF1F6FEB), orange = Color(0xFFF28C28);
  /// The driver's own route, without client.
  static RidePath normal(List<RidePoint> p, Color black) => RidePath('normal', p, black, 7);
  /// The driver's tour with his clients, after his next pickup (or all of it once his clients are on board).
  static RidePath combined(List<RidePoint> p, Color black) => RidePath('combine', p, black, 7);
  /// The driver's way to his next client, in blue.
  static RidePath approach(List<RidePoint> p) => RidePath('approche', p, blue, 8);
  /// The trip of a client waiting for the driver's answer: a possible client, in orange.
  static RidePath client(List<RidePoint> p) => RidePath('client', p, orange, 4);
  /// A client near the driver whose trip leaves his way: orange, almost transparent, never hiding the road.
  static RidePath nearby(List<RidePoint> p) => RidePath('nearby', p, const Color(0x59F28C28), 4);
  /// The passenger's own trip: blue until he gets in, then black to his destination.
  static RidePath trip(List<RidePoint> p, {required bool aboard, required Color black}) =>
      RidePath('client', p, aboard ? black : blue, 6);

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
typedef RideMapBuilder = Widget Function(BuildContext context, RidePoint? origin, RidePoint? destination,
    void Function(RidePoint point) onTap, {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow,
    double? heading, String? carColour, List<RidePoint>? prospects});

Widget googleRideMap(BuildContext context, RidePoint? origin, RidePoint? destination, void Function(RidePoint point) onTap,
        {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow = false, double? heading,
        String? carColour, List<RidePoint>? prospects}) =>
    _GoogleRideMap(origin: origin, destination: destination, driver: driver, paths: paths ?? const [], clients: clients ?? const [],
        prospects: prospects ?? const [], follow: follow, heading: heading, carColour: carColour, onTap: onTap);

/// Map styling (free, done on the phone; no Map ID): greys, white roads, shop icons hidden, street names kept.
const _lightMapStyle = '['
    '{"elementType":"geometry","stylers":[{"color":"#f2f2f2"}]},'
    '{"elementType":"labels.text.fill","stylers":[{"color":"#5e5e5e"}]},'
    '{"elementType":"labels.text.stroke","stylers":[{"color":"#ffffff"}]},'
    '{"featureType":"poi","elementType":"labels.icon","stylers":[{"saturation":-100},{"lightness":20}]},'
    '{"featureType":"poi.business","stylers":[{"visibility":"off"}]},'
    '{"featureType":"poi.park","elementType":"geometry","stylers":[{"color":"#e3ebe3"}]},'
    '{"featureType":"road","elementType":"geometry","stylers":[{"color":"#ffffff"}]},'
    '{"featureType":"road.arterial","elementType":"geometry","stylers":[{"color":"#ffffff"}]},'
    '{"featureType":"road.highway","elementType":"geometry","stylers":[{"color":"#dedede"}]},'
    '{"featureType":"road","elementType":"labels.icon","stylers":[{"saturation":-100}]},'
    '{"featureType":"transit","elementType":"geometry","stylers":[{"color":"#e5e5e5"}]},'
    '{"featureType":"water","elementType":"geometry","stylers":[{"color":"#c9d3dc"}]}'
    ']';
const _darkMapStyle = '['
    '{"elementType":"geometry","stylers":[{"color":"#1c1c1c"}]},'
    '{"elementType":"labels.text.fill","stylers":[{"color":"#a0a0a0"}]},'
    '{"elementType":"labels.text.stroke","stylers":[{"color":"#000000"}]},'
    '{"featureType":"poi","elementType":"labels.icon","stylers":[{"saturation":-100},{"lightness":-30}]},'
    '{"featureType":"poi.business","stylers":[{"visibility":"off"}]},'
    '{"featureType":"poi.park","elementType":"geometry","stylers":[{"color":"#1f2a22"}]},'
    '{"featureType":"road","elementType":"geometry","stylers":[{"color":"#333333"}]},'
    '{"featureType":"road.highway","elementType":"geometry","stylers":[{"color":"#454545"}]},'
    '{"featureType":"road","elementType":"labels.icon","stylers":[{"saturation":-100}]},'
    '{"featureType":"transit","elementType":"geometry","stylers":[{"color":"#2a2a2a"}]},'
    '{"featureType":"water","elementType":"geometry","stylers":[{"color":"#0e1a24"}]}'
    ']';

/// The car seen from above: a dark arrow on a white disc, drawn once and turned by the marker.
Future<BitmapDescriptor> _carArrow() async {
  const size = 96.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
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
  final image = await recorder.endRecording().toImage(size.toInt(), size.toInt());
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return BitmapDescriptor.bytes(png!.buffer.asUint8List(), width: 44, height: 44);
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
/// ground): the driver's client in blue, a possible client in orange. On a 64 × 84 canvas, feet at the bottom centre.
void paintPersonFigure(Canvas canvas, Color colour) {
  final hsl = HSLColor.fromColor(colour);
  Color tone(double delta) => hsl.withLightness((hsl.lightness + delta).clamp(0.0, 1.0)).toColor();
  canvas.drawOval(const Rect.fromLTWH(14, 70, 36, 12), Paint()..color = const Color(0x40000000)
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
  // A white ring around everything, so the figure stands out on any map.
  final ring = Paint()..color = const Color(0xFFFFFFFF);
  canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(14, 36, 36, 42), const Radius.circular(18)), ring);
  canvas.drawCircle(const Offset(32, 22), 17, ring);
  canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(18, 40, 28, 34), const Radius.circular(14)),
      Paint()..shader = ui.Gradient.linear(const Offset(18, 0), const Offset(46, 0), [tone(0.14), tone(-0.14)]));
  canvas.drawCircle(const Offset(32, 22), 13, Paint()..shader = ui.Gradient.radial(const Offset(27, 17), 16,
      [tone(0.28), colour, tone(-0.16)], const [0, 0.55, 1]));
}

Future<BitmapDescriptor> _personFigure(Color colour) async {
  final recorder = ui.PictureRecorder();
  paintPersonFigure(Canvas(recorder), colour);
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

class _GoogleRideMap extends StatefulWidget {
  const _GoogleRideMap({required this.origin, required this.destination, required this.onTap, this.driver, this.paths = const [],
      this.clients = const [], this.prospects = const [], this.follow = false, this.heading, this.carColour});
  final RidePoint? origin, destination, driver;
  final String? carColour;
  final List<RidePath> paths;
  final List<RidePoint> clients, prospects;
  final bool follow;
  final double? heading;
  final void Function(RidePoint point) onTap;
  @override
  State<_GoogleRideMap> createState() => _GoogleRideMapState();
}

/// A Google Cloud map ID (free) gives the vector map, its buildings in relief and the tilt in a browser. Without it the
/// map keeps its grey style. Browser only: the phone keeps its grey (or night) style and tilts without it. Not a
/// secret: it is visible in every page that shows the map.
const _mapId = kIsWeb ? String.fromEnvironment('OUIMOON_GOOGLE_MAP_ID') : '';

/// The tilt of the map seen from above at an angle (founder, 4 December 2026: « une carte en 3D », then « accentué [...]
/// permanent comme sur les maquettes »). Google allows 67.5° only from zoom 16; farther out it lowers the tilt itself
/// (41° at zoom 13, 45° at 14, 60° at 15, measured on ouimoon.com), so the map is asked for the most and kept close.
const _mapTilt = 67.5;
/// The city before any place is known: close enough for the buildings in relief (Google raises them from zoom 17).
const _homeZoom = 17.0;
/// One place known (this phone's position, the pickup or the destination alone): the map comes down onto it, among the
/// buildings (founder, 4 December 2026: « le mode 3D dès l'entrée de sa localisation [...] les buildings représentés
/// assez grand »).
const _placeZoom = 18.0;
/// Turned a little from north on a single place, so the buildings show their sides and not only their roofs.
const _placeBearing = 20.0;

/// The camera on one place: down among the buildings, tilted, turned a little.
CameraPosition placeCamera(RidePoint place) =>
    CameraPosition(target: LatLng(place.latitude, place.longitude), zoom: _placeZoom, tilt: _mapTilt, bearing: _placeBearing);

/// The camera on the city before any place is known.
CameraPosition get cityCamera =>
    CameraPosition(target: LatLng(yaoundeCentre.latitude, yaoundeCentre.longitude), zoom: _homeZoom, tilt: _mapTilt);

class _GoogleRideMapState extends State<_GoogleRideMap> {
  GoogleMapController? _controller;
  BitmapDescriptor? _arrow, _car, _client, _prospect;
  Color? _carDrawn;
  // Where the passenger's driver goes, from the last two positions it sent: the car is turned that way.
  double _carHeading = 0;
  // Opens on the place already known, else on the city centre.
  late CameraPosition _camera;
  // Framing on bounds lays the map flat: it is tilted again once the camera stops.
  bool _tiltWhenIdle = false;
  // The tilt asked for after the last stop: when the map cannot tilt more there, it is not asked again (no loop).
  double? _tiltAsked;

  void _frame(LatLngBounds bounds, double padding) {
    if (_controller == null) return;
    _tiltWhenIdle = true;
    _controller?.animateCamera(CameraUpdate.newLatLngBounds(bounds, padding));
  }

  void _idle() {
    if (widget.follow) return;
    if (_tiltWhenIdle) {
      _tiltWhenIdle = false;
      _tiltAsked = null;
      // A little farther back, so the far end of the route stays on screen once tilted.
      _tilt(zoom: _camera.zoom - 0.4);
      return;
    }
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
      if (car != null) _navigate(car);
    } else if (widget.paths.isNotEmpty) {
      _framePaths();
    } else if (o != null && d != null) {
      _frameTrip(o, d);
    } else if (o != null || d != null) {
      _closeOn((o ?? d)!);
    } else {
      controller.moveCamera(CameraUpdate.newCameraPosition(
          CameraPosition(target: _camera.target, zoom: _camera.zoom, tilt: _mapTilt, bearing: _camera.bearing)));
    }
  }

  /// Navigation view: close, tilted, the road ahead at the top.
  void _navigate(RidePoint car) => _controller?.animateCamera(CameraUpdate.newCameraPosition(
      CameraPosition(target: _at(car), zoom: 17, tilt: _mapTilt, bearing: widget.heading ?? 0)));

  /// Every drawn route on screen.
  void _framePaths() {
    final all = [for (final p in widget.paths) ...p.points];
    double minLat = all.first.latitude, maxLat = minLat, minLon = all.first.longitude, maxLon = minLon;
    for (final p in all) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLon) minLon = p.longitude;
      if (p.longitude > maxLon) maxLon = p.longitude;
    }
    _frame(LatLngBounds(southwest: LatLng(minLat, minLon), northeast: LatLng(maxLat, maxLon)), 32);
  }

  /// The pickup and the destination on screen.
  void _frameTrip(RidePoint o, RidePoint d) => _frame(LatLngBounds(
    southwest: LatLng(o.latitude < d.latitude ? o.latitude : d.latitude, o.longitude < d.longitude ? o.longitude : d.longitude),
    northeast: LatLng(o.latitude > d.latitude ? o.latitude : d.latitude, o.longitude > d.longitude ? o.longitude : d.longitude),
  ), 48);

  void _tilt({required double zoom}) {
    _tiltAsked = zoom;
    _controller?.animateCamera(CameraUpdate.newCameraPosition(
        CameraPosition(target: _camera.target, zoom: zoom, tilt: _mapTilt, bearing: _camera.bearing)));
  }

  @override
  void initState() {
    super.initState();
    final place = widget.origin ?? widget.destination;
    _camera = place != null && !(widget.origin != null && widget.destination != null) ? placeCamera(place) : cityCamera;
    _carArrow().then((icon) { if (mounted) setState(() => _arrow = icon); });
    _personFigure(RidePath.blue).then((icon) { if (mounted) setState(() => _client = icon); });
    _personFigure(RidePath.orange).then((icon) { if (mounted) setState(() => _prospect = icon); });
    _drawCar();
  }

  void _drawCar() {
    final colour = carPaint(widget.carColour);
    if (colour == _carDrawn) return;
    _carDrawn = colour;
    _carFromAbove(colour).then((icon) { if (mounted && _carDrawn == colour) setState(() => _car = icon); });
  }

  LatLng _at(RidePoint p) => LatLng(p.latitude, p.longitude);

  /// Same routes, same signature: the camera is framed only when the drawn routes really change.
  static String _signature(List<RidePath> paths) =>
      paths.map((p) => '${p.name}:${p.points.length}:${p.points.first.latitude}:${p.points.last.longitude}').join('|');

  @override
  void didUpdateWidget(_GoogleRideMap old) {
    super.didUpdateWidget(old);
    final o = widget.origin, d = widget.destination, car = widget.driver;
    _drawCar();
    final last = old.driver;
    // A move of a few metres or more gives the direction; standing still keeps the last one.
    if (car != null && last != null && car != last &&
        ((car.latitude - last.latitude).abs() > 0.00003 || (car.longitude - last.longitude).abs() > 0.00003)) {
      _carHeading = bearingBetween(last, car);
    }
    if (widget.follow) {
      _tiltWhenIdle = false;
      // Navigation view: close, tilted, the road ahead at the top, whatever else changes.
      if (car != null && (!old.follow || car != old.driver || widget.heading != old.heading)) _navigate(car);
    } else if (widget.paths.isNotEmpty && _signature(widget.paths) != _signature(old.paths)) {
      // Frame every drawn route once, when they arrive.
      _framePaths();
    } else if (o != null && d != null && (o != old.origin || d != old.destination)) {
      _frameTrip(o, d);
    } else if (o != null && o != old.origin) {
      _closeOn(o);
    } else if (d != null && d != old.destination) {
      _closeOn(d);
    } else if (old.follow && !widget.follow) {
      // Out of navigation: back to the tilted view from above, without the heading.
      _controller?.animateCamera(CameraUpdate.newCameraPosition(
          CameraPosition(target: _camera.target, zoom: _homeZoom, tilt: _mapTilt)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final night = Theme.of(context).brightness == Brightness.dark;
    return GoogleMap(
    // With a map ID the day and night looks only apply when the map opens: a theme change opens it again.
    key: ValueKey(_mapId.isEmpty ? 'carte' : 'carte-${night ? 'nuit' : 'jour'}'),
    // A quiet grey map (founder, 4 December 2026: the look of Uber): the routes and pins are the only colours on it.
    // With a map ID the style is set in Google Cloud (its day and night variants): both together are refused.
    mapId: _mapId.isEmpty ? null : _mapId,
    colorScheme: _mapId.isEmpty ? null : night ? MapColorScheme.dark : MapColorScheme.light,
    style: _mapId.isNotEmpty ? null : night ? _darkMapStyle : _lightMapStyle,
    initialCameraPosition: _camera,
    onMapCreated: _created,
    onCameraMove: (position) => _camera = position,
    onCameraIdle: _idle,
    buildingsEnabled: true,
    // The tilt stays (founder: « permanent »): two fingers zoom and turn the map, they no longer lay it flat.
    tiltGesturesEnabled: false,
    // In navigation the panel covers the bottom of the screen: the car is centred in the part left visible.
    padding: widget.follow ? EdgeInsets.only(bottom: MediaQuery.sizeOf(context).height * 0.42)
        // Otherwise the Google logo stays above the floating bar, as Google requires.
        : EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
    onTap: (latLng) => widget.onTap(RidePoint(latLng.latitude, latLng.longitude)),
    myLocationButtonEnabled: false,
    mapToolbarEnabled: false,
    // Two fingers zoom; the + and − buttons only hid part of the map.
    zoomControlsEnabled: false,
    gestureRecognizers: {Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)},
    polylines: {
      for (final (i, path) in widget.paths.indexed)
        Polyline(polylineId: PolylineId('${path.name}$i'), points: [for (final p in path.points) _at(p)], color: path.color,
            width: path.width, zIndex: i, startCap: Cap.roundCap, endCap: Cap.roundCap, jointType: JointType.round),
    },
    markers: {
      // In navigation the car arrow already shows where the driver starts from.
      if (widget.origin != null && !widget.follow)
        Marker(markerId: const MarkerId('depart'), position: _at(widget.origin!), infoWindow: const InfoWindow(title: 'Départ'),
            icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueGreen)),
      if (widget.destination != null)
        Marker(markerId: const MarkerId('arrivee'), position: _at(widget.destination!), infoWindow: const InfoWindow(title: 'Arrivée')),
      if (widget.driver != null && widget.follow && _arrow != null)
        // The driver's own car in navigation: an arrow turned where it goes, lying flat on the map.
        Marker(markerId: const MarkerId('voiture'), position: _at(widget.driver!), icon: _arrow!, flat: true,
            rotation: widget.heading ?? 0, anchor: const Offset(0.5, 0.5), zIndexInt: 10)
      else if (widget.driver != null)
        // The passenger's driver: the car seen from above, in its colour, lying on the map and turned where it goes.
        Marker(markerId: const MarkerId('chauffeur'), position: _at(widget.driver!), infoWindow: const InfoWindow(title: 'Ton chauffeur'),
            icon: _car ?? BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure), flat: _car != null,
            rotation: _car != null ? _carHeading : 0, anchor: _car != null ? const Offset(0.5, 0.5) : const Offset(0.5, 1),
            zIndexInt: 10),
      for (final (i, client) in widget.clients.indexed)
        Marker(markerId: MarkerId('client$i'), position: _at(client), infoWindow: const InfoWindow(title: 'Ton client'),
            icon: _client ?? BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure), zIndexInt: 6),
      for (final (i, prospect) in widget.prospects.indexed)
        Marker(markerId: MarkerId('possible$i'), position: _at(prospect), infoWindow: const InfoWindow(title: 'Client possible'),
            icon: _prospect ?? BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueOrange), zIndexInt: 5),
    },
  );
  }
}

/// « Course en ville » (R13), step 2 of the redesign: a full-screen map and one panel at the bottom that follows the
/// moment · where to (the pickup is this phone's position), the two prices side by side and one order button, then
/// the search, the payment and the driver coming, in the same panel. Nothing about the price is computed on the phone.
class CityRidePage extends StatefulWidget {
  const CityRidePage({super.key, required this.login, this.mapBuilder = googleRideMap, this.readPosition = devicePosition,
      this.pollEvery = const Duration(seconds: 4), this.typingDelay = const Duration(milliseconds: 400), this.actions});
  final LoginFlow login;
  /// Top-right buttons (the account, when this page is the home).
  final List<Widget>? actions;
  final RideMapBuilder mapBuilder;
  final ReadPosition readPosition;
  /// Null in tests: the client refreshes by hand.
  final Duration? pollEvery;
  final Duration typingDelay;
  @override
  State<CityRidePage> createState() => _CityRidePageState();
}

enum _Field { origin, destination }

class _CityRidePageState extends State<CityRidePage> {
  RideGateway get _gateway => widget.login.gateway as RideGateway;
  final _originText = TextEditingController(), _destinationText = TextEditingController();
  RidePoint? _origin, _destination;
  /// Which point the field and a touch on the map set: the destination, unless the client changes the pickup.
  _Field _active = _Field.destination;
  /// The search panel is open (at rest only the glass « Où vas-tu ? » floats over the map).
  bool _editing = false;
  List<PlaceSuggestion> _suggestions = const [];
  List<RecentPlace> _recents = const [];
  /// « Maison » and « Travail » (K44), on this phone only. [_saving]: the slot whose address is being chosen.
  SavedPlaces _saved = const SavedPlaces();
  String? _saving;
  String _placeSession = randomLoginId();
  Timer? _typing, _poll;
  String _mode = 'shared';
  int _people = 1;
  /// Both prices of the same trip ('shared', 'vip'); the server measures the road once for the two.
  Map<String, RideQuoteView> _quotes = const {};
  RideSearchView? _search;
  CityRideView? _ride;
  String? _message;
  /// The last failure: no network (or a server restarting) gets its own banner with « Réessayer ».
  PhotoFailure? _failure;
  bool _busy = false;
  /// Same request after a lost answer: same key, so the server never records it twice.
  final Map<String, String> _keys = {};

  @override
  void initState() {
    super.initState();
    loadRecentPlaces().then((list) { if (mounted) setState(() => _recents = list); });
    loadSavedPlaces().then((saved) { if (mounted) setState(() => _saved = saved); });
    _run(() async {
      final (session, client) = _context();
      // A ride still in progress (the screen or the phone was closed) is found again.
      final ride = await _gateway.activeRide(session, client);
      if (mounted && ride != null && ride.viewerRole == 'client') {
        setState(() => _ride = ride);
        _follow();
        return;
      }
      // Otherwise the pickup is where the phone is, when it can tell.
      final here = await widget.readPosition();
      if (mounted && here != null && _origin == null) setState(() { _origin = here; _originText.text = 'Ma position'; });
    });
  }

  @override
  void dispose() {
    _typing?.cancel();
    _poll?.cancel();
    _originText.dispose();
    _destinationText.dispose();
    super.dispose();
  }

  (LoginSession, String) _context() {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (!widget.login.confirmedNow || session == null || client == null) throw const PhotoProblem(PhotoFailure.invalid);
    return (session, client);
  }

  String _key(String request) => _keys.putIfAbsent(request, randomLoginId);

  Future<void> _run(Future<void> Function() action, {bool quiet = false}) async {
    if (_busy && !quiet) return;
    if (!quiet) setState(() { _busy = true; _message = null; _failure = null; });
    try {
      await action();
    } on PhotoProblem catch (problem) {
      if (mounted) setState(() { _message = rideMessage(problem.failure); _failure = problem.failure; });
      if (problem.failure == PhotoFailure.denied) await widget.login.checkAccount();
    } finally {
      if (mounted && !quiet) setState(() => _busy = false);
    }
  }

  void _typed(_Field field, String text) {
    _active = field;
    _typing?.cancel();
    setState(() {
      if (field == _Field.origin) { _origin = null; } else { _destination = null; }
      _quotes = const {};
      if (text.trim().length < 3) _suggestions = const [];
    });
    if (text.trim().length < 3) return;
    _typing = Timer(widget.typingDelay, () => _run(() async {
      final (session, client) = _context();
      final list = await _gateway.placeSuggestions(session, client, text.trim(), _placeSession);
      if (mounted && field == _active) setState(() => _suggestions = list);
    }, quiet: true));
  }

  Future<void> _choose(PlaceSuggestion place) => _run(() async {
    final (session, client) = _context();
    final point = await _gateway.placeLocation(session, client, place.placeId, _placeSession);
    _placeSession = randomLoginId(); // one billed session per chosen place
    if (!mounted) return;
    // Inside the same busy step: the prices follow at once when both points are known.
    if (_set(_active, point, place.mainText)) await _askPrices();
  });

  void _tapped(RidePoint point) {
    if (_search != null || _ride != null) return;
    if (_set(_active, point, 'Point choisi sur la carte')) _prices();
  }

  /// A point is set; true once both are known (the caller then asks the two prices).
  bool _set(_Field field, RidePoint point, String label) {
    FocusScope.of(context).unfocus();
    final slot = _saving;
    if (slot != null && field == _Field.destination) {
      setState(() { _suggestions = const []; _saving = null; _destinationText.clear(); });
      _keep(slot, RecentPlace(label, point));
      return false;
    }
    setState(() {
      _suggestions = const [];
      _quotes = const {};
      if (field == _Field.origin) {
        _origin = point;
        _originText.text = label;
      } else {
        _destination = point;
        _destinationText.text = label;
      }
      // Without a pickup yet (no GPS), the panel asks for it next.
      _active = _origin == null ? _Field.origin : _Field.destination;
    });
    if (field == _Field.destination && label != 'Point choisi sur la carte') _remember(RecentPlace(label, point));
    return _origin != null && _destination != null;
  }

  /// [place] for « Maison » or « Travail »; null removes it.
  Future<void> _keep(String slot, RecentPlace? place) async {
    final kept = await savePlace(_saved, slot, place);
    if (!mounted) return;
    setState(() => _saved = kept); // the row now shows the address: no banner over the « Où vas-tu ? » bar
  }

  /// Choose the address of a slot: the search field now looks for it.
  void _startSaving(String slot) => setState(() {
    _saving = slot;
    _editing = true;
    _active = _Field.destination;
    _suggestions = const [];
    _message = null;
    _destinationText.clear();
  });

  /// Change or remove a saved place.
  Future<void> _manage(String slot) async {
    final name = slot == 'home' ? 'Maison' : 'Travail';
    final choice = await showModalBottomSheet<String>(context: context, showDragHandle: true, builder: (sheet) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.edit_location_alt_outlined), title: Text('Changer l’adresse : $name'),
            onTap: () => Navigator.of(sheet).pop('change')),
        ListTile(leading: const Icon(Icons.delete_outline), title: Text('Retirer $name'),
            onTap: () => Navigator.of(sheet).pop('remove')),
      ]),
    ));
    if (!mounted) return;
    if (choice == 'change') _startSaving(slot);
    if (choice == 'remove') await _keep(slot, null);
  }

  Future<void> _remember(RecentPlace place) async {
    final kept = await rememberPlace(_recents, place);
    if (mounted) setState(() => _recents = kept);
  }

  /// Partagé and VIP for the same trip and number of people, one after the other (the second reuses the road).
  Future<void> _prices() => _run(_askPrices);

  Future<void> _askPrices() async {
    final (session, client) = _context();
    final found = <String, RideQuoteView>{};
    for (final mode in const ['shared', 'vip']) {
      final request = 'quote:$mode:$_people:${_origin!.toJson()}:${_destination!.toJson()}';
      found[mode] = await _gateway.quoteRide(session, client, _key(request), mode, _people, _origin!, _destination!);
      _keys.remove(request);
      if (mounted) setState(() => _quotes = Map.unmodifiable({..._quotes, ...found}));
    }
  }

  void _changePeople(int people) {
    setState(() { _people = people; _quotes = const {}; });
    _prices();
  }

  /// [fresh]: a new price first, as after a search that found nobody (the server gives back the old search for the old
  /// price, and ends any other search of this client when a new one starts: never two at once).
  Future<void> _order({bool fresh = false}) => _run(() async {
    final (session, client) = _context();
    var quote = _quotes[_mode]!;
    if (fresh || !DateTime.now().toUtc().isBefore(quote.expiresAt)) {
      // A price is valid five minutes: ask it again before ordering, never order on a stale one.
      final request = 'quote:$_mode:$_people:${_origin!.toJson()}:${_destination!.toJson()}';
      quote = await _gateway.quoteRide(session, client, _key(request), _mode, _people, _origin!, _destination!);
      _keys.remove(request);
      if (mounted) setState(() => _quotes = Map.unmodifiable({..._quotes, _mode: quote}));
    }
    final search = await _gateway.startRideSearch(session, client, _key('search:${quote.quoteId}'), quote.quoteId);
    if (mounted) setState(() { _search = search; _ride = search.ride; });
    _follow();
  });

  void _follow() {
    _poll?.cancel();
    final every = widget.pollEvery;
    if (every == null) return;
    _poll = Timer.periodic(every, (_) {
      if (!mounted) return;
      final ride = _ride;
      if (ride != null && !ride.active) { _poll?.cancel(); return; }
      if (ride == null && _search != null && _search!.state != 'searching') { _poll?.cancel(); return; }
      _run(_refreshNow, quiet: true);
    });
  }

  Future<void> _refreshNow() async {
    final (session, client) = _context();
    final ride = _ride;
    // A fresh answer clears a message left by an earlier failed refresh (a server restarting, a lost network).
    if (ride != null) {
      final fresh = await _gateway.cityRide(session, client, ride.reservationId);
      if (mounted) setState(() { _ride = fresh; _message = null; _failure = null; });
    } else if (_search != null) {
      final search = await _gateway.rideSearch(session, client, _search!.searchId);
      if (mounted) setState(() { _search = search; _ride = search.ride; _message = null; _failure = null; });
    }
  }

  Future<void> _cancel() => _run(() async {
    final (session, client) = _context();
    final ride = _ride;
    if (ride != null) {
      final fresh = await _gateway.cancelCityRide(session, client, ride.reservationId);
      if (mounted) setState(() => _ride = fresh);
    } else if (_search != null) {
      final search = await _gateway.cancelRideSearch(session, client, _search!.searchId);
      if (mounted) setState(() { _search = search; _ride = search.ride; });
    }
  });

  Future<void> _pay(CityRideView ride) async {
    if (widget.login.gateway is! PaymentGateway) return;
    final payment = await showDialog<PaymentView>(context: context, barrierDismissible: false, builder: (_) => PayDialog(
        login: widget.login, purpose: 'ride', targetId: ride.reservationId, amountXaf: ride.toPayXaf, title: 'Payer la course',
        pollEvery: widget.pollEvery));
    if (payment != null && payment.state == 'succeeded' && payment.applied && mounted) setState(() => _message = null);
    await _run(_refreshNow);
  }

  /// Back to « Où vas-tu ? », keeping the pickup.
  void _restart() {
    _poll?.cancel();
    setState(() {
      _search = null;
      _ride = null;
      _quotes = const {};
      _destination = null;
      _destinationText.clear();
      _message = null;
      _keys.clear();
      _editing = false;
      _active = _Field.destination;
    });
  }

  /// Out of the search: from the pickup search back to the destination one, from there back to the map.
  void _closeSearch() {
    setState(() {
      _suggestions = const [];
      _message = null;
      if (_saving != null) {
        _saving = null;
        _destinationText.text = _destination == null ? '' : _destinationText.text;
      } else if (_active == _Field.origin && _origin != null) {
        _active = _Field.destination;
      } else {
        _editing = false;
      }
    });
  }

  /// The pickup at this phone's position (GPS; only over https in a browser).
  Future<void> _here() => _run(() async {
    final point = await widget.readPosition();
    if (!mounted) return;
    if (point == null) {
      setState(() => _message = 'Position introuvable : autorise la localisation, ou écris le lieu de départ.');
      return;
    }
    if (_set(_Field.origin, point, 'Ma position')) await _askPrices();
  });

  @override
  Widget build(BuildContext context) {
    final ride = _ride, search = _search;
    final choosing = ride == null && search == null;
    final priced = choosing && _origin != null && _destination != null;
    // Blue: the trip by road, from the prices onwards and during the ride.
    final trip = ride?.route ?? (_quotes[_mode] ?? _quotes.values.firstOrNull)?.route;
    final scheme = Theme.of(context).colorScheme;
    // At rest, Uber-like: only the search and the recent places float over the map, in glass (founder, 4 December 2026).
    // No network: a banner of its own at the top, the rest of the screen unchanged under it.
    final offline = _failure == PhotoFailure.uncertain || _failure == PhotoFailure.unavailable;
    // Also while the position is read, or when the phone cannot give it: the pickup is asked once the search opens
    // (founder, 4 December 2026: the glass over the map must really be seen, not a white panel over half the screen).
    final compact = choosing && !priced && !_editing && (_message == null || offline) && _active == _Field.destination;
    // The phone's back button closes the search or leaves the prices before it leaves the app.
    final backHere = priced || (choosing && _editing);
    return PopScope(
      canPop: !backHere,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _busy) return;
        if (priced) {
          _restart();
        } else {
          _closeSearch();
        }
      },
      child: Scaffold(
      body: Stack(children: [
        // The trip in the action colour of the theme: black, white at night, green on the Cameroon theme.
        Positioned.fill(child: widget.mapBuilder(context, ride?.pickup ?? _origin, ride?.dropoff ?? _destination, _tapped,
            driver: ride?.driverPosition, paths: trip == null ? null : [RidePath.trip(trip, aboard: ride != null && _aboard(ride.state), black: scheme.primary)],
            carColour: ride?.driver?.color)),
        SafeArea(child: Padding(
          padding: const EdgeInsets.fromLTRB(ouimoonEdge - 8, 10, ouimoonEdge, 0),
          child: Row(children: [
            if (priced) _round(IconButton(tooltip: 'Retour', onPressed: _busy ? null : _restart, icon: const Icon(Icons.arrow_back))),
            const Spacer(),
            for (final action in widget.actions ?? const <Widget>[]) _round(action),
          ]),
        )),
        if (offline) _offlineBanner(),
        if (compact)
          Align(alignment: Alignment.bottomCenter, child: SafeArea(top: false, minimum: const EdgeInsets.only(bottom: 12),
              child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: _compactWhere())))
        else
          // In a browser the map is a page element that would take the touches meant for what is drawn over it.
          Align(alignment: Alignment.bottomCenter, child: PointerInterceptor(child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.66, maxWidth: 640),
            // A solid panel, not glass: prices, the driver and the code must stay readable over any map.
            // The shadow under the panel, then the panel itself on top of it (a shadow painted over it would grey it).
            child: DecoratedBox(
              decoration: const BoxDecoration(
                borderRadius: BorderRadius.vertical(top: Radius.circular(OuimoonRadius.sheet)),
                boxShadow: [BoxShadow(color: Color(0x1A000000), blurRadius: 24, offset: Offset(0, -8))],
              ),
              child: Material(
                color: scheme.surface,
                elevation: 0,
                shadowColor: Colors.transparent,
                surfaceTintColor: Colors.transparent,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(OuimoonRadius.sheet)),
                child: SafeArea(top: false, child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(ouimoonEdge, 10, ouimoonEdge, 16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                    Center(child: Container(width: 38, height: 5, margin: const EdgeInsets.only(bottom: 14),
                        decoration: BoxDecoration(color: scheme.outlineVariant, borderRadius: BorderRadius.circular(3)))),
                    if (ride != null) ..._ridePanel(ride)
                    else if (search != null) ..._searchPanel(search)
                    else if (priced) ..._pricePanel()
                    else ..._wherePanel(),
                    BusyNotice(busy: _busy),
                    if (_message != null && !offline) Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(_message!, style: TextStyle(color: scheme.error)),
                    ),
                  ]),
                )),
              ),
            ),
          ))),
      ]),
    ));
  }

  /// No answer from the server: said plainly at the top, with one action to try again.
  Widget _offlineBanner() {
    final scheme = Theme.of(context).colorScheme;
    final down = _failure == PhotoFailure.unavailable;
    return SafeArea(child: Align(alignment: Alignment.topCenter, child: Padding(
      padding: const EdgeInsets.fromLTRB(ouimoonEdge, 68, ouimoonEdge, 0),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: PointerInterceptor(child: Semantics(
        liveRegion: true,
        child: OuimoonGlass(radius: OuimoonRadius.large, padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
          child: Material(type: MaterialType.transparency, child: Row(children: [
            Icon(Icons.wifi_off, color: scheme.onSurface),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(down ? 'Service momentanément indisponible' : 'Pas de connexion',
                  style: TextStyle(fontWeight: FontWeight.w700, color: scheme.onSurface)),
              Text(down ? 'Réessaie dans un instant.' : 'Vérifie ton réseau.',
                  style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
            ])),
            TextButton(onPressed: _busy ? null : _retryNow, child: const Text('Réessayer')),
          ])),
        ),
      ))),
    )));
  }

  /// The car in profile: light grey for a shared place, dark for the whole car (VIP).
  Widget _car({required bool vip}) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return CustomPaint(size: const Size(62, 30), painter: CarSilhouette(
        body: vip ? (dark ? const Color(0xFFE8E8E8) : const Color(0xFF111111)) : (dark ? const Color(0xFF6A6A6A) : const Color(0xFFD4D4D4)),
        window: vip && !dark ? const Color(0xB3A0BED2) : const Color(0x73000000)));
  }

  /// No driver accepted in time: the same trip, a new price from the server, a new search.
  void _searchAgain() => _order(fresh: true);

  /// Asks again what was lost: the ride or the search in progress, else the prices.
  void _retryNow() {
    if (_ride != null || _search != null) {
      _run(_refreshNow);
    } else if (_origin != null && _destination != null) {
      _prices();
    } else {
      setState(() { _failure = null; _message = null; });
    }
  }

  /// A round glass button over the map (back, account): 48 pixels.
  Widget _round(Widget child) => Padding(
    padding: const EdgeInsets.only(left: 8),
    child: PointerInterceptor(child: OuimoonGlass(radius: 24, child: Material(type: MaterialType.transparency,
        child: SizedBox(width: 48, height: 48, child: Center(child: child))))),
  );

  /// 1a. At rest: up to three recent places as glass shortcuts (one touch gives the prices), then the glass
  /// « Où vas-tu ? » that opens the search.
  Widget _compactWhere() {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: ouimoonEdge),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // The whole strip is shielded from the map, so a swipe between two shortcuts scrolls them, not the map.
        if (_recents.isNotEmpty || !_saved.isEmpty)
          PointerInterceptor(child: SizedBox(height: 48, child: ListView(scrollDirection: Axis.horizontal, children: [
            for (final slot in savedSlots)
              if (_saved.of(slot) case final place?)
                _shortcut(slot == 'home' ? Icons.home_outlined : Icons.work_outline, slot == 'home' ? 'Maison' : 'Travail',
                    place, semantics: '${slot == 'home' ? 'Maison' : 'Travail'} : ${place.label}'),
            for (final recent in _recents.take(3)) _shortcut(Icons.history, recent.label, recent),
          ]))),
        if (_recents.isNotEmpty || !_saved.isEmpty) const SizedBox(height: 10),
        PointerInterceptor(child: OuimoonGlass(radius: 29, child: Material(type: MaterialType.transparency, child: InkWell(
          onTap: () => setState(() => _editing = true),
          child: SizedBox(height: 58, child: Padding(padding: const EdgeInsets.only(left: 18, right: 18), child: Row(children: [
            Icon(Icons.search, color: scheme.onSurface),
            const SizedBox(width: 10),
            Expanded(child: Text('Où vas-tu ?', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, letterSpacing: -0.2,
                color: scheme.onSurface))),
            if (_busy) const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5)),
          ]))),
        )))),
      ]),
    );
  }

  /// One glass shortcut at rest: one touch gives the prices.
  Widget _shortcut(IconData icon, String text, RecentPlace place, {String? semantics}) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(padding: const EdgeInsets.only(right: 8), child: OuimoonGlass(radius: 24,
      child: Material(type: MaterialType.transparency, child: Semantics(button: true, label: semantics, child: InkWell(
        onTap: _busy ? null : () { if (_set(_Field.destination, place.point, place.label)) _prices(); },
        child: Padding(padding: const EdgeInsets.fromLTRB(12, 0, 14, 0), child: Row(children: [
          Icon(icon, size: 18, color: scheme.onSurface),
          const SizedBox(width: 6),
          ConstrainedBox(constraints: const BoxConstraints(maxWidth: 170), child: Text(text,
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: scheme.onSurface))),
        ])),
      ))),
    ));
  }

  /// « Maison » and « Travail » in the search: one touch gives the prices; « Ajouter » chooses the address.
  List<Widget> _savedRows() => [
    for (final slot in savedSlots)
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(slot == 'home' ? Icons.home_outlined : Icons.work_outline),
        title: Text(slot == 'home' ? 'Maison' : 'Travail'),
        subtitle: Text(_saved.of(slot)?.label ?? 'Ajouter l’adresse', maxLines: 1, overflow: TextOverflow.ellipsis),
        onTap: _busy ? null : () {
          final place = _saved.of(slot);
          if (place == null) {
            _startSaving(slot);
          } else if (_set(_Field.destination, place.point, place.label)) {
            _prices();
          }
        },
        trailing: _saved.of(slot) == null ? null : IconButton(
          tooltip: 'Modifier ${slot == 'home' ? 'Maison' : 'Travail'}',
          onPressed: _busy ? null : () => _manage(slot),
          icon: const Icon(Icons.more_horiz),
        ),
      ),
  ];

  /// 1b. Where to: the pickup is this phone's position (changeable), one search field, the recent places.
  List<Widget> _wherePanel() {
    final theme = Theme.of(context);
    final editingOrigin = _active == _Field.origin;
    final saving = _saving;
    return [
      Row(children: [
        Expanded(child: Text(saving != null ? (saving == 'home' ? 'Adresse de ta maison' : 'Adresse de ton travail')
            : editingOrigin ? 'D’où pars-tu ?' : 'Où vas-tu ?',
            style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700))),
        // Close the search, or give up changing the pickup: back to where one was.
        if (_origin != null || saving != null)
          IconButton(tooltip: editingOrigin || saving != null ? 'Annuler' : 'Fermer', onPressed: _closeSearch,
              icon: const Icon(Icons.close)),
      ]),
      if (saving != null)
        Padding(padding: const EdgeInsets.only(top: 4), child: Text('Gardée sur ce téléphone seulement. Tu pourras la changer ou la retirer.',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant))),
      const SizedBox(height: 12),
      TextField(
        key: ValueKey(_active),
        controller: editingOrigin ? _originText : _destinationText,
        autofocus: _editing,
        enabled: !_busy,
        onChanged: (text) => _typed(_active, text),
        decoration: InputDecoration(
          hintText: 'Chercher un lieu',
          prefixIcon: const Icon(Icons.search),
          filled: true,
          fillColor: theme.colorScheme.surfaceContainerHigh,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(OuimoonRadius.small), borderSide: BorderSide.none),
          suffixIcon: editingOrigin
              ? IconButton(tooltip: 'Ma position', icon: const Icon(Icons.my_location), onPressed: _busy ? null : _here)
              : null,
        ),
      ),
      for (final place in _suggestions)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.location_on_outlined),
          title: Text(place.mainText),
          subtitle: place.secondaryText.isEmpty ? null : Text(place.secondaryText),
          onTap: _busy ? null : () => _choose(place),
        ),
      if (_suggestions.isEmpty && !editingOrigin && saving == null) ..._savedRows(),
      if (_suggestions.isEmpty && !editingOrigin)
        for (final recent in _recents)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.history),
            title: Text(recent.label),
            onTap: _busy ? null : () { if (_set(_Field.destination, recent.point, recent.label)) _prices(); },
          ),
      const SizedBox(height: 8),
      if (saving == null) ListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        leading: Icon(Icons.trip_origin, color: theme.colorScheme.onSurface),
        title: Text(editingOrigin
            ? 'Choisis le départ, ou touche la carte'
            : 'Départ : ${_origin == null ? 'à choisir' : _originText.text}'),
        trailing: editingOrigin ? null : TextButton(
            onPressed: _busy ? null : () => setState(() { _active = _Field.origin; _suggestions = const []; }),
            child: const Text('Changer')),
      ),
      if (_busy) const LinearProgressIndicator(),
    ];
  }

  /// 2. The two prices side by side, the number of people, one order button.
  List<Widget> _pricePanel() {
    final theme = Theme.of(context);
    final shared = _quotes['shared'], vip = _quotes['vip'], chosen = _quotes[_mode];
    final km = (shared ?? vip)?.distanceMetres;
    return [
      Text('${_originText.text} – ${_destinationText.text}${km == null ? '' : ' · ${(km / 1000).toStringAsFixed(1).replaceAll('.', ',')} km'}',
          maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      const SizedBox(height: 10),
      _option('shared', 'Partagé', shared == null ? null : '${shared.totalXaf} F',
          _people == 1 ? 'une place' : '$_people places', vip: false),
      const SizedBox(height: 6),
      // People: five at most besides the driver, within the legal capacity.
      Row(children: [
        Text('Personnes', style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(width: 10),
        Expanded(child: Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
          child: Row(children: [
            for (var n = 1; n <= 5; n++)
              Expanded(child: Semantics(
                button: true,
                selected: n == _people,
                label: n == 1 ? 'une personne' : '$n personnes',
                enabled: !_busy,
                onTap: _busy || n == _people ? null : () => _changePeople(n),
                excludeSemantics: true,
                child: InkWell(
                  key: ValueKey('personnes-$n'),
                  borderRadius: BorderRadius.circular(OuimoonRadius.small),
                  onTap: _busy || n == _people ? null : () => _changePeople(n),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    constraints: const BoxConstraints(minHeight: 48),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: n == _people ? theme.colorScheme.primary : Colors.transparent,
                      borderRadius: BorderRadius.circular(OuimoonRadius.small),
                    ),
                    child: Text('$n', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15,
                        color: n == _people ? theme.colorScheme.onPrimary : theme.colorScheme.onSurface)),
                  ),
                ),
              )),
          ]),
        )),
      ]),
      const SizedBox(height: 6),
      _option('vip', 'VIP', vip == null ? null : '${vip.totalXaf} F', 'voiture entière', vip: true),
      const SizedBox(height: 12),
      FilledButton(
        onPressed: _busy || chosen == null ? null : _order,
        child: _busy && chosen == null
            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
            : Text(chosen == null ? 'Commander' : 'Commander · ${chosen.totalXaf} F'),
      ),
    ];
  }

  /// One choice as a row, like Uber: the car in profile, the name and what it means, the price on the right; the
  /// chosen one has a firm frame of the action colour.
  Widget _option(String mode, String title, String? price, String detail, {required bool vip}) {
    final theme = Theme.of(context);
    final on = _mode == mode;
    return Semantics(
      selected: on,
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(OuimoonRadius.medium),
        onTap: () => setState(() => _mode = mode),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(OuimoonRadius.medium),
            border: Border.all(color: on ? theme.colorScheme.primary : Colors.transparent, width: 2),
          ),
          child: Row(children: [
            _car(vip: vip),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              Text(detail, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ])),
            Text(price ?? '…', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700,
                fontFeatures: const [ui.FontFeature.tabularFigures()])),
          ]),
        ),
      ),
    );
  }

  /// 3a. The search for a driver.
  List<Widget> _searchPanel(RideSearchView search) {
    final theme = Theme.of(context);
    final searching = search.state == 'searching';
    final quote = _quotes[_mode];
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return [
      // Like Uber: a firm title, a thin bar that runs while drivers are asked, what was ordered underneath.
      Text(switch (search.state) {
        'searching' => 'Recherche d’un chauffeur proche…',
        'expired' => 'Aucun chauffeur disponible pour l’instant.',
        _ => 'Recherche annulée.',
      }, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, fontSize: 22)),
      const SizedBox(height: 14),
      if (searching)
        ClipRRect(borderRadius: BorderRadius.circular(2),
            child: const LinearProgressIndicator(minHeight: 4, semanticsLabel: 'Recherche en cours'))
      else
        Divider(height: 4, thickness: 1, color: theme.colorScheme.outlineVariant),
      const SizedBox(height: 14),
      if (quote != null)
        Row(children: [
          _car(vip: quote.mode == 'vip'),
          const SizedBox(width: 12),
          Expanded(child: Text(quote.mode == 'vip' ? 'VIP · voiture entière'
              : 'Partagé · ${quote.passengerCount == 1 ? 'une place' : '${quote.passengerCount} places'}', style: muted)),
          Text('${quote.totalXaf} F', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700,
              fontFeatures: const [ui.FontFeature.tabularFigures()])),
        ]),
      const SizedBox(height: 16),
      if (searching)
        OutlinedButton(onPressed: _busy ? null : _cancel, child: const Text('Annuler la recherche'))
      else ...[
        if (search.state == 'expired' && quote != null)
          FilledButton(onPressed: _busy ? null : _searchAgain, child: const Text('Chercher encore')),
        if (search.state == 'expired' && quote != null) const SizedBox(height: 10),
        (search.state == 'expired' && quote != null)
            ? OutlinedButton(onPressed: _restart, child: const Text('Nouvelle course'))
            : FilledButton(onPressed: _restart, child: const Text('Nouvelle course')),
      ],
    ];
  }

  /// 3b. The ride: pay, then who is coming and the code, in the same panel.
  List<Widget> _ridePanel(CityRideView ride) {
    final theme = Theme.of(context);
    final card = ride.driver;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return [
      Text(rideStateLabel(ride.state), style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, fontSize: 24)),
      // The code first: the passenger reads it out to the driver at the door.
      if (ride.boardingCode != null && {'confirmed', 'driver_arrived'}.contains(ride.state)) ...[
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
          child: Row(children: [
            Expanded(child: Text('Ton code à donner au chauffeur', style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
            SelectableText(ride.boardingCode!, style: theme.textTheme.headlineSmall?.copyWith(letterSpacing: 4, fontWeight: FontWeight.w700,
                fontFeatures: const [ui.FontFeature.tabularFigures()])),
          ]),
        ),
      ],
      if (card != null) ...[
        const SizedBox(height: 14),
        // As in the big ride apps: the car in its colour with the driver's initial, then the plate first (what the
        // passenger checks at the kerb), the model and colour, the first name.
        Row(children: [
          SizedBox(width: 116, height: 70, child: Stack(clipBehavior: Clip.none, children: [
            Positioned(left: 0, right: 0, top: 0, bottom: 10, child: DecoratedBox(
              decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
              child: Padding(padding: const EdgeInsets.fromLTRB(30, 10, 6, 4), child: CustomPaint(painter: CarSilhouette(
                  body: carPaint(card.color), window: const Color(0xFF1B2028)))),
            )),
            Positioned(left: -4, bottom: 0, child: Container(
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: theme.colorScheme.surface, width: 3)),
              child: CircleAvatar(radius: 18, backgroundColor: theme.colorScheme.onSurface, foregroundColor: theme.colorScheme.surface,
                  child: Text((card.firstName ?? '').trim().isEmpty ? '?' : card.firstName!.trim().characters.first.toUpperCase(),
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
            )),
          ])),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (card.plate != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(border: Border.all(color: theme.colorScheme.onSurface, width: 2),
                    borderRadius: BorderRadius.circular(6)),
                child: Text(card.plate!, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800,
                    letterSpacing: 0.8, fontFeatures: const [ui.FontFeature.tabularFigures()])),
              ),
            if (card.vehicle != null || card.color != null) ...[
              const SizedBox(height: 6),
              Text([card.vehicle, card.color].whereType<String>().join(' · '), textAlign: TextAlign.end,
                  style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
            ],
            if (card.firstName != null) Text(card.firstName!, textAlign: TextAlign.end, style: muted),
          ])),
        ]),
      ],
      const SizedBox(height: 8),
      Text(ride.discountXaf > 0
          ? '${ride.priceXaf} F · offre Ouimoon −${ride.discountXaf} F · tu paies ${ride.toPayXaf} F'
              '${ride.refundXaf != null ? ' · remboursé : ${ride.refundXaf} F' : ''}'
          : '${ride.priceXaf} F${ride.refundXaf != null ? ' · remboursé : ${ride.refundXaf} F' : ''}',
          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      const SizedBox(height: 12),
      if (ride.state == 'awaiting_payment')
        FilledButton(onPressed: _busy ? null : () => _pay(ride), child: Text('Payer ${ride.toPayXaf} F')),
      if (ride.active && ride.state != 'boarded')
        TextButton(onPressed: _busy ? null : _cancel, child: const Text('Annuler la course')),
      if (!ride.active) FilledButton(onPressed: _restart, child: const Text('Nouvelle course')),
    ];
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
