import 'package:flutter/material.dart';

Color _logoInk(BuildContext context) => Theme.of(context).colorScheme.onSurface;

/// The selected crescent road symbol, paired with the name on the welcome page.
class WakaLogoMark extends StatelessWidget {
  const WakaLogoMark({super.key, this.size = 48});
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Ouimoon',
    image: true,
    child: CustomPaint(
      size: Size.square(size),
      painter: _RoadMark(
        infinity: false,
        color: _logoInk(context),
        background: Theme.of(context).colorScheme.surface,
      ),
    ),
  );
}

/// The two linked o letters become this route in the launch animation.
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
      painter: _RoadMark(
        infinity: true,
        color: color ?? _logoInk(context),
        background: backgroundColor ?? Theme.of(context).colorScheme.surface,
      ),
    );
    return semanticLabel
        ? Semantics(label: 'Ouimoon', image: true, child: mark)
        : ExcludeSemantics(child: mark);
  }
}

class WakaLogo extends StatelessWidget {
  const WakaLogo({super.key, this.height = 40});
  final double height;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Ouimoon',
    image: true,
    child: ExcludeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          WakaLogoMark(size: height * 1.3),
          SizedBox(width: height * 0.25),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                'ouimoon',
                maxLines: 1,
                style: TextStyle(
                  fontSize: height * 0.9,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -height * 0.025,
                  color: _logoInk(context),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _RoadMark extends CustomPainter {
  const _RoadMark({
    required this.infinity,
    required this.color,
    required this.background,
  });
  final bool infinity;
  final Color color;
  final Color background;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(
      size.width / (infinity ? 200 : 100),
      size.height / (infinity ? 120 : 100),
    );
    final path = infinity
        ? (Path()
            ..moveTo(48, 30)
            ..cubicTo(10, 30, 10, 96, 48, 96)
            ..cubicTo(86, 96, 114, 30, 152, 30)
            ..cubicTo(190, 30, 190, 96, 152, 96)
            ..cubicTo(114, 96, 86, 30, 48, 30))
        : (Path()
            ..moveTo(20, 64)
            ..cubicTo(33, 88, 77, 81, 80, 25)
            ..cubicTo(98, 83, 40, 112, 20, 64)
            ..close());
    final roadWidth = infinity ? 18.0 : 13.0;
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = infinity ? PaintingStyle.stroke : PaintingStyle.fill
        ..strokeWidth = roadWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    final marking = Paint()
      ..color = background
      ..style = PaintingStyle.stroke
      ..strokeWidth = infinity ? 3.2 : 2.5;
    for (final metric in (infinity ? path : Path()).computeMetrics()) {
      for (double at = 10; at < metric.length - 10; at += infinity ? 19 : 17) {
        canvas.drawPath(
          metric.extractPath(
            at,
            (at + (infinity ? 10 : 9)).clamp(0, metric.length),
          ),
          marking,
        );
      }
    }
    if (!infinity) {
      final crescentMarks = Path()
        ..moveTo(45, 84)
        ..quadraticBezierTo(51, 85, 56, 82)
        ..moveTo(69, 70)
        ..quadraticBezierTo(74, 65, 75, 59);
      canvas.drawPath(
        crescentMarks,
        marking
          ..strokeWidth = 3.5
          ..strokeCap = StrokeCap.round,
      );
    }
    if (infinity) {
      final bridge = Path()
        ..moveTo(84.8175, 77.4075)
        ..cubicTo(95.0325, 68.3985, 104.9675, 57.6015, 115.1825, 48.5925);
      canvas.drawPath(
        bridge,
        Paint()
          ..color = background
          ..style = PaintingStyle.stroke
          ..strokeWidth = 23,
      );
      canvas.drawPath(
        bridge,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 18,
      );
      for (final metric in bridge.computeMetrics()) {
        for (double at = 3; at < metric.length; at += 19) {
          canvas.drawPath(
            metric.extractPath(at, (at + 10).clamp(0, metric.length)),
            marking,
          );
        }
      }
    }
    final departure = infinity ? const Offset(45, 28) : const Offset(20, 64);
    final arrival = infinity ? const Offset(155, 28) : const Offset(80, 25);
    canvas.drawCircle(departure, infinity ? 12 : 8, Paint()..color = color);
    canvas.drawCircle(arrival, infinity ? 12 : 8, Paint()..color = background);
    canvas.drawCircle(
      arrival,
      infinity ? 12 : 8,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = infinity ? 5 : 4,
    );
  }

  @override
  bool shouldRepaint(_RoadMark old) =>
      old.infinity != infinity ||
      old.color != color ||
      old.background != background;
}
