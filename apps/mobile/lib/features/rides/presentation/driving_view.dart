import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../identity/data/ride_models.dart';

// The driver's navigation view (founder, 15 December 2026: « le chauffeur ne passe pas en mode navigation comme sur
// google map »): the map seen from behind the car, leaning towards the road ahead. The sums of its camera are here, apart
// from the map, so they are tested without one. Everywhere else the map stays flat, north at the top (5 December).

/// How much the map leans, how close it is, and how far down its free part the car sits (the lower third).
const drivingTilt = 55.0, drivingZoom = 17.6, drivingAnchor = 0.70;

/// How long the map takes to come down behind the car, or back to it after the driver looked around.
const drivingArrival = Duration(milliseconds: 900);

/// After the driver moves the map himself, it comes back to the car by itself this long after his last touch (it used to
/// be at the next position, 2 seconds: too short to look at a street). « Recentrer » brings it back at once.
const drivingLookAround = Duration(seconds: 8);

/// What the driver's page tells its map, above [child]: the edges its bar covers, and whether the driver has moved the map
/// ([held]: true when he does, false again when « Recentrer » is touched or when the map comes back by itself). Its
/// presence alone says « a driver's map »: in a browser, one that can lean and turn.
class DrivingView extends InheritedWidget {
  const DrivingView({super.key, this.inset = EdgeInsets.zero, required this.held, required super.child});
  final EdgeInsets inset;
  final ValueNotifier<bool> held;

  static DrivingView? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<DrivingView>();

  @override
  bool updateShouldNotify(DrivingView old) => inset != old.inset || held != old.held;
}

/// Says to the app's shell that the driver starts or stops following the road: the tabs leave him the whole screen.
class DrivingNotification extends Notification {
  const DrivingNotification(this.following);
  final bool following;
}

/// The point of the ground a browser's map must look at so that [car] is drawn [below] points under the middle of a map
/// [height] points high: a browser's map knows no padding. Google's vector map sees as a camera of 25 degrees, that is
/// 2.257 times the height away from what it looks at (measured on the real map, 15 December 2026, upright and lying);
/// MapLibre's, 1.5 times ([away]). [zoom] in Google's levels.
LatLng lookAhead(RidePoint car, {required double below, required double height, required double zoom, required double tilt,
    required double heading, double away = 2.257}) {
  final lean = tilt * math.pi / 180;
  away *= height;
  final ahead = below * away / (away * math.cos(lean) + below * math.sin(lean));
  final metres = ahead * 156543.03392 * math.cos(car.latitude * math.pi / 180) / math.pow(2, zoom);
  final way = heading * math.pi / 180;
  return LatLng(car.latitude + metres * math.cos(way) / 111320,
      car.longitude + metres * math.sin(way) / (111320 * math.cos(car.latitude * math.pi / 180)));
}

/// The share [t] of the way from one view to another, turning by the shorter side.
CameraPosition betweenViews(CameraPosition a, CameraPosition b, double t) {
  if (t <= 0) return a;
  if (t >= 1) return b;
  double mix(double x, double y) => x + (y - x) * t;
  final turn = (b.bearing - a.bearing + 540) % 360 - 180;
  return CameraPosition(target: LatLng(mix(a.target.latitude, b.target.latitude), mix(a.target.longitude, b.target.longitude)),
      zoom: mix(a.zoom, b.zoom), tilt: mix(a.tilt, b.tilt), bearing: (a.bearing + turn * t + 360) % 360);
}

/// The driver's own car while the map follows it: an arrow lying on the road, always at the same place of the screen. It is
/// drawn by the app rather than by the map, so the map slides under it without a tremor.
class DrivingArrow extends StatelessWidget {
  const DrivingArrow({super.key, this.turn = 0, this.lying = true});
  /// Degrees from the top of the screen: 0 when the map itself turns.
  final double turn;
  final bool lying;
  static const size = 76.0;

  @override
  Widget build(BuildContext context) => IgnorePointer(child: ExcludeSemantics(child: Transform(
    alignment: Alignment.center,
    transform: lying ? (Matrix4.identity()..setEntry(3, 2, 0.0016)..rotateX(-0.62)) : Matrix4.identity(),
    child: Transform.rotate(angle: turn * math.pi / 180,
        child: const RepaintBoundary(child: CustomPaint(size: Size.square(size), painter: _ArrowPainter()))),
  )));
}

class _ArrowPainter extends CustomPainter {
  const _ArrowPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 96);
    const middle = Offset(48, 48);
    canvas.drawCircle(middle.translate(0, 5), 41, Paint()
      ..color = const Color(0x73000000)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5));
    canvas.drawCircle(middle, 41, Paint()..color = const Color(0xFFFFFFFF));
    final arrow = Path()
      ..moveTo(48, 15)
      ..lineTo(73, 73)
      ..quadraticBezierTo(48, 55, 23, 73)
      ..close();
    canvas.drawPath(arrow, Paint()..color = const Color(0xFF1F6FEB));
    canvas.drawPath(arrow, Paint()
      ..color = const Color(0xFF1F6FEB)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeJoin = StrokeJoin.round);
  }

  @override
  bool shouldRepaint(_ArrowPainter old) => false;
}
