import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Founder, 28 December 2026: each kind of alert has its own sign on the map, told in one look by its colour and by its
/// outline (in full sun, or by who does not tell the colours apart): a jam is an amber square with cars in line, an
/// accident a red burst with a car knocked askew, a road check a blue badge, a speed camera a violet
/// diamond with a camera (never a disc: the hotels and the shops of the map are discs, some of them violet).
/// The colour no longer says « confirmed »: a report by one driver only carries a small « ? ».
Color roadKindColour(String kind) => switch (kind) {
  'traffic' => const Color(0xFFF59E0B),
  'accident' => const Color(0xFFDC2626),
  'check' => const Color(0xFF1D4ED8),
  'camera' => const Color(0xFF7C3AED),
  _ => const Color(0xFF475569),
};

/// What is drawn on the colour: dark on the amber, where white would not read.
Color roadKindInk(String kind) => kind == 'traffic' ? const Color(0xFF1A1200) : const Color(0xFFFFFFFF);

/// The name of the picture given to our own map.
String roadSignPicture(String kind, {required bool confirmed}) => 'route-$kind${confirmed ? '' : '-attention'}';

/// The canvas of [paintRoadSign], three times [roadSignWidth] so it stays sharp on every phone.
const roadSignCanvas = Size(132, 132);
const roadSignWidth = 44.0;

/// The sign, on a grid of 48 centred on 24, 24.
void paintRoadSign(Canvas canvas, String kind, {required bool confirmed}) {
  canvas.save();
  canvas.scale(roadSignCanvas.width / 48);
  final colour = roadKindColour(kind), outline = _outline(kind);
  canvas.drawPath(outline.shift(const Offset(0, 1.4)), Paint()
    ..color = const Color(0x66000000)
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.6));
  // White all around, so it stands out from the streets and from the blue, black and orange ways, day and night.
  canvas.drawPath(outline, Paint()
    ..color = const Color(0xFFFFFFFF)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 4.4
    ..strokeJoin = StrokeJoin.round);
  canvas.drawPath(outline, Paint()..color = colour);
  final ink = Paint()..color = roadKindInk(kind);
  switch (kind) {
    case 'traffic':
      // Three cars, bumper to bumper.
      _car(canvas, const Offset(24, 12.6), 9.6, ink, colour);
      _car(canvas, const Offset(24, 21), 13.4, ink, colour);
      _car(canvas, const Offset(24, 32.2), 18.4, ink, colour);
    case 'accident':
      canvas.save();
      canvas.translate(24, 25);
      canvas.rotate(-math.pi / 8);
      _car(canvas, Offset.zero, 19, ink, colour);
      canvas.restore();
    case 'check':
      canvas.drawPath(_star(const Offset(24, 23.2), 5, 9.6, 4.1), ink);
    case 'camera':
      canvas.save();
      canvas.translate(24, 24);
      canvas.scale(.86);
      canvas.translate(-24, -23.9);
      canvas.drawPath(Path.combine(PathOperation.union,
          Path()..addRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(12.4, 18, 23.2, 15.4), const Radius.circular(3.4))),
          Path()..addRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(18.6, 14.4, 10.8, 7), const Radius.circular(2.2)))), ink);
      canvas.drawCircle(const Offset(24, 25.6), 5.5, Paint()..color = colour);
      canvas.drawCircle(const Offset(24, 25.6), 2.5, ink);
      canvas.restore();
    default:
      canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(22, 13, 4, 14), const Radius.circular(2)), ink);
      canvas.drawCircle(const Offset(24, 32.6), 2.5, ink);
  }
  if (!confirmed) _question(canvas);
  canvas.restore();
}

Path _outline(String kind) => switch (kind) {
  'traffic' => Path()..addRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(7, 7, 34, 34), const Radius.circular(8))),
  'accident' => _star(const Offset(24, 24), 9, 20.4, 14.6),
  'check' => Path()
    ..moveTo(24, 4.6)
    ..cubicTo(28.4, 8, 33.6, 9.4, 39.4, 9.6)
    ..lineTo(39.4, 22)
    ..cubicTo(39.4, 32, 33, 39.4, 24, 43)
    ..cubicTo(15, 39.4, 8.6, 32, 8.6, 22)
    ..lineTo(8.6, 9.6)
    ..cubicTo(14.4, 9.4, 19.6, 8, 24, 4.6)
    ..close(),
  'camera' => Path()
    ..moveTo(20.6, 4.9)
    ..quadraticBezierTo(24, 1.5, 27.4, 4.9)
    ..lineTo(43.1, 20.6)
    ..quadraticBezierTo(46.5, 24, 43.1, 27.4)
    ..lineTo(27.4, 43.1)
    ..quadraticBezierTo(24, 46.5, 20.6, 43.1)
    ..lineTo(4.9, 27.4)
    ..quadraticBezierTo(1.5, 24, 4.9, 20.6)
    ..close(),
  _ => Path()..addOval(Rect.fromCircle(center: const Offset(24, 24), radius: 18.6)),
};

/// A star with its first point up.
Path _star(Offset centre, int points, double out, double inside) {
  final path = Path();
  for (var i = 0; i < points * 2; i++) {
    final angle = -math.pi / 2 + i * math.pi / points, radius = i.isEven ? out : inside;
    final at = centre + Offset(math.cos(angle), math.sin(angle)) * radius;
    i == 0 ? path.moveTo(at.dx, at.dy) : path.lineTo(at.dx, at.dy);
  }
  return path..close();
}

/// A car seen from the front, [width] wide, its middle on [centre]; the windscreen and the lights let [colour] through.
void _car(Canvas canvas, Offset centre, double width, Paint ink, Color colour) {
  canvas.save();
  canvas.translate(centre.dx, centre.dy);
  canvas.scale(width / 20);
  // A thin edge of the sign's colour keeps the car behind apart.
  final shape = Path()
    ..moveTo(-6.2, -7)
    ..quadraticBezierTo(-5.8, -8, -4.8, -8)
    ..lineTo(4.8, -8)
    ..quadraticBezierTo(5.8, -8, 6.2, -7)
    ..lineTo(8, -1.6)
    ..quadraticBezierTo(10, -1, 10, 1)
    ..lineTo(10, 7)
    ..quadraticBezierTo(10, 8, 9, 8)
    ..lineTo(7.4, 8)
    ..quadraticBezierTo(6.4, 8, 6.4, 7)
    ..lineTo(6.4, 5.6)
    ..lineTo(-6.4, 5.6)
    ..lineTo(-6.4, 7)
    ..quadraticBezierTo(-6.4, 8, -7.4, 8)
    ..lineTo(-9, 8)
    ..quadraticBezierTo(-10, 8, -10, 7)
    ..lineTo(-10, 1)
    ..quadraticBezierTo(-10, -1, -8, -1.6)
    ..close();
  canvas.drawPath(shape, Paint()
    ..color = colour
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3
    ..strokeJoin = StrokeJoin.round);
  canvas.drawPath(shape, ink);
  final through = Paint()..color = colour;
  canvas.drawPath(Path()
    ..moveTo(-4.4, -6)
    ..lineTo(4.4, -6)
    ..lineTo(5.8, -1.8)
    ..lineTo(-5.8, -1.8)
    ..close(), through);
  canvas.drawCircle(const Offset(-6.6, 2), 1.7, through);
  canvas.drawCircle(const Offset(6.6, 2), 1.7, through);
  canvas.restore();
}

/// « ? » in the upper right corner: one driver reported it, nobody confirmed it yet.
void _question(Canvas canvas) {
  const centre = Offset(38, 10);
  canvas.drawCircle(centre, 8.6, Paint()..color = const Color(0xFF1A1A1A));
  canvas.drawCircle(centre, 7.4, Paint()..color = const Color(0xFFFFFFFF));
  final ink = Paint()..color = const Color(0xFF1A1A1A);
  canvas.drawPath(Path()
    ..moveTo(35.4, 8.2)
    ..cubicTo(35.4, 4.4, 40.6, 4.4, 40.6, 8)
    ..cubicTo(40.6, 10.2, 38, 10, 38, 12), Paint()
    ..color = ink.color
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.9
    ..strokeCap = StrokeCap.round);
  canvas.drawCircle(const Offset(38, 14.7), 1.15, ink);
}

/// The same sign in a page: what the map shows is what the driver chooses and what he opens.
class RoadSign extends StatelessWidget {
  const RoadSign({super.key, required this.kind, this.confirmed = true, this.size = roadSignWidth});
  final String kind;
  final bool confirmed;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(child: CustomPaint(size: Size.square(size),
      painter: _RoadSignPainter(kind, confirmed)));
}

class _RoadSignPainter extends CustomPainter {
  const _RoadSignPainter(this.kind, this.confirmed);
  final String kind;
  final bool confirmed;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / roadSignCanvas.width);
    paintRoadSign(canvas, kind, confirmed: confirmed);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RoadSignPainter old) => old.kind != kind || old.confirmed != confirmed;
}

/// The picture of a sign, as PNG.
Future<ui.Image> roadSignImage(String kind, {required bool confirmed}) {
  final recorder = ui.PictureRecorder();
  paintRoadSign(Canvas(recorder), kind, confirmed: confirmed);
  return recorder.endRecording().toImage(roadSignCanvas.width.toInt(), roadSignCanvas.height.toInt());
}
