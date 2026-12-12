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
  });

  final double width;
  final double? height;
  final Color? color;
  final Color? backgroundColor;
  final bool semanticLabel;

  @override
  Widget build(BuildContext context) {
    final mark = CustomPaint(
      size: Size(width, height ?? width * 0.6),
      painter: _InfinityRoad(
        color: color ?? _logoInk(context),
        background: backgroundColor ?? Theme.of(context).colorScheme.surface,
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
  const _InfinityRoad({required this.color, required this.background});
  final Color color;
  final Color background;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 200, size.height / 120);
    final path = ouimoonRoad();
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
    // The road crossing over itself in the middle.
    final bridge = ouimoonBridge();
    canvas.drawPath(bridge, Paint()..color = background..style = PaintingStyle.stroke..strokeWidth = 23);
    canvas.drawPath(bridge, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 18);
    for (final metric in bridge.computeMetrics()) {
      for (double at = 3; at < metric.length; at += 19) {
        canvas.drawPath(metric.extractPath(at, (at + 10).clamp(0, metric.length)), marking);
      }
    }
  }

  @override
  bool shouldRepaint(_InfinityRoad old) => old.color != color || old.background != background;
}

/// The road of the loop, in a 200 x 120 box: from the departure heading left, round the left lobe, over the bridge,
/// round the right lobe and back under the bridge.
Path ouimoonRoad() => Path()
  ..moveTo(48, 30)
  ..cubicTo(10, 30, 10, 96, 48, 96)
  ..cubicTo(86, 96, 114, 30, 152, 30)
  ..cubicTo(190, 30, 190, 96, 152, 96)
  ..cubicTo(114, 96, 86, 30, 48, 30);

/// The bridge where the road of the loop crosses over itself, in the same 200 x 120 box.
Path ouimoonBridge() => Path()
  ..moveTo(84.8175, 77.4075)
  ..cubicTo(95.0325, 68.3985, 104.9675, 57.6015, 115.1825, 48.5925);

/// Where the opening car joins the loop: the far left of the road, heading down. [point] is in the 200 x 120 box,
/// [share] is the share of the road's length from the departure, [length] is the road's whole length.
final ({Offset point, double share, double length}) ouimoonLoopEntry = () {
  final metric = ouimoonRoad().computeMetrics().first;
  var share = 0.0;
  var point = const Offset(double.infinity, 0);
  for (var i = 0; i <= 2000; i++) {
    final at = metric.getTangentForOffset(metric.length * 0.25 * i / 2000)!.position;
    if (at.dx < point.dx) {
      point = at;
      share = 0.25 * i / 2000;
    }
  }
  return (point: point, share: share, length: metric.length);
}();
