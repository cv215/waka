import 'package:flutter/material.dart';

Color _logoInk(BuildContext context) => Theme.of(context).colorScheme.onSurface;

/// The Ouimoon loop: a road drawn as an infinity sign, departure dot and arrival ring. It is also the app icon.
class WakaInfinityMark extends StatelessWidget {
  const WakaInfinityMark({
    super.key,
    this.width = 96,
    this.height,
    this.color,
    this.backgroundColor,
    this.semanticLabel = true,
    this.car,
  });

  final double width;
  final double? height;
  final Color? color;
  final Color? backgroundColor;
  final bool semanticLabel;

  /// Where a small car is on the loop, from 0 (the departure, heading left) to 1 (back there after one figure eight);
  /// null draws the road alone. Only the opening animation sets it.
  final double? car;

  @override
  Widget build(BuildContext context) {
    final mark = CustomPaint(
      size: Size(width, height ?? width * 0.6),
      painter: _InfinityRoad(
        color: color ?? _logoInk(context),
        background: backgroundColor ?? Theme.of(context).colorScheme.surface,
        car: car,
      ),
    );
    return semanticLabel
        ? Semantics(label: 'Ouimoon', image: true, child: mark)
        : ExcludeSemantics(child: mark);
  }
}

/// The signature: "ouim", the loop in place of the two o of "moon", then "n". Same composition as the launch intro
/// (letters 64, loop 96 wide, 2 apart, loop 5 lower), scaled to [height] and never wider than the room it is given.
class WakaLogo extends StatelessWidget {
  const WakaLogo({super.key, this.height = 40});
  final double height;

  @override
  Widget build(BuildContext context) {
    final ink = _logoInk(context);
    final lettering = TextStyle(color: ink, fontSize: 64, height: 1, fontWeight: FontWeight.w900, letterSpacing: -2);
    return Semantics(
      label: 'Ouimoon',
      image: true,
      child: ExcludeSemantics(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: height),
          child: FittedBox(
            fit: BoxFit.contain,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('ouim', style: lettering, textScaler: TextScaler.noScaling),
                const SizedBox(width: 2),
                Transform.translate(
                  offset: const Offset(0, 5),
                  child: WakaInfinityMark(
                    width: 96,
                    color: ink,
                    backgroundColor: Theme.of(context).colorScheme.surface,
                    semanticLabel: false,
                  ),
                ),
                const SizedBox(width: 2),
                Text('n', style: lettering, textScaler: TextScaler.noScaling),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InfinityRoad extends CustomPainter {
  const _InfinityRoad({required this.color, required this.background, this.car});
  final Color color;
  final Color background;
  final double? car;

  /// The part of the loop (as a share of its length) where the car's centre is on the bridge: drawn above it there,
  /// below it everywhere else (it then passes under the bridge on the way back).
  static const _onBridge = (0.29, 0.43);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 200, size.height / 120);
    final path = Path()
      ..moveTo(48, 30)
      ..cubicTo(10, 30, 10, 96, 48, 96)
      ..cubicTo(86, 96, 114, 30, 152, 30)
      ..cubicTo(190, 30, 190, 96, 152, 96)
      ..cubicTo(114, 96, 86, 30, 48, 30);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 18
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    final marking = Paint()
      ..color = background
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2;
    for (final metric in path.computeMetrics()) {
      for (double at = 10; at < metric.length - 10; at += 19) {
        canvas.drawPath(metric.extractPath(at, (at + 10).clamp(0, metric.length)), marking);
      }
    }
    const departure = Offset(45, 28), arrival = Offset(155, 28);
    canvas.drawCircle(departure, 12, Paint()..color = color);
    canvas.drawCircle(arrival, 12, Paint()..color = background);
    canvas.drawCircle(arrival, 12, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 5);
    final at = car, over = at != null && at % 1 >= _onBridge.$1 && at % 1 <= _onBridge.$2;
    if (at != null && !over) _drawCar(canvas, path, at);
    // The road crossing over itself in the middle.
    final bridge = Path()
      ..moveTo(84.8175, 77.4075)
      ..cubicTo(95.0325, 68.3985, 104.9675, 57.6015, 115.1825, 48.5925);
    canvas.drawPath(bridge, Paint()..color = background..style = PaintingStyle.stroke..strokeWidth = 23);
    canvas.drawPath(bridge, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 18);
    for (final metric in bridge.computeMetrics()) {
      for (double at = 3; at < metric.length; at += 19) {
        canvas.drawPath(metric.extractPath(at, (at + 10).clamp(0, metric.length)), marking);
      }
    }
    if (at != null && over) _drawCar(canvas, path, at);
  }

  /// A car seen from above, 22 long and 13 wide on the 18-wide road: body in the background colour, windows in ink.
  void _drawCar(Canvas canvas, Path road, double at) {
    final metric = road.computeMetrics().first;
    final tangent = metric.getTangentForOffset(metric.length * (at % 1));
    if (tangent == null) return;
    canvas.save();
    canvas.translate(tangent.position.dx, tangent.position.dy);
    canvas.rotate(-tangent.angle);
    final body = RRect.fromRectAndRadius(const Rect.fromLTWH(-11, -6.5, 22, 13), const Radius.circular(4));
    canvas.drawRRect(body, Paint()..color = background);
    canvas.drawRRect(body, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 1.2);
    final ink = Paint()..color = color;
    canvas.drawPath(Path()..moveTo(2.5, -5)..lineTo(7, -4.3)..lineTo(7, 4.3)..lineTo(2.5, 5)..close(), ink);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-8.5, -4.5, 2.6, 9), const Radius.circular(1)), ink);
    final lights = Paint()..color = const Color(0xFFFFC83D);
    canvas.drawCircle(const Offset(10, -4), 1.4, lights);
    canvas.drawCircle(const Offset(10, 4), 1.4, lights);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_InfinityRoad old) => old.color != color || old.background != background || old.car != car;
}
