import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'waka_logo.dart';

/// The opening (founder, 4 and 6 December 2026). The word « ouim∞n » appears as in the logo; the dot of the « i »
/// turns into the little car, drives over the « m » and joins the loop on its far left; then, as before, the word zooms
/// in on the loop while the car drives one figure eight on it. A touch ends it at once. Nothing moves when the phone
/// asks for less motion (the welcome page then skips this screen).
class OuimoonLaunch extends StatefulWidget {
  const OuimoonLaunch({super.key, required this.onFinished});

  final VoidCallback onFinished;

  @override
  State<OuimoonLaunch> createState() => _OuimoonLaunchState();
}

/// The moments of the opening, in milliseconds.
abstract final class _Moments {
  /// The word as in the logo, then the dot becomes the car, then the car drives to the loop. Founder, 12 December 2026:
  /// the car must be seen leaving the « i » and joining the road, so the still word and the drive last a little longer.
  static const still = 350, morph = 200, drive = 650;
  static const prelude = still + morph + drive;

  /// The opening of 4 December, unchanged: zoom from 337 to 1175 ms, letters gone by 972 ms, one figure eight.
  static const loop = 2300;
  static const total = prelude + loop;
}

/// Manrope ExtraBold (the 700 file the logo is drawn with): the dot of the « i » is a plain rectangle, from 160 to 401
/// across and 1244 to 1465 above the baseline, in a 2000 em. The word is written with the dotless « ı » (same width)
/// and the dot drawn on top, so it can leave.
const _dotLeft = 160.0, _dotRight = 401.0, _dotBottom = 1244.0, _dotTop = 1465.0, _em = 2000.0;

/// The longest step of the opening's clock between two frames. Founder, 12 December 2026: the opening started with the
/// car already on the loop, because the first frames of a phone or a slow browser can take half a second each and a
/// clock on the wall jumps over them. This one never moves more than this per frame: a slow phone sees the car slow
/// down for a moment, never jump.
const _longestStep = Duration(milliseconds: 50);

class _OuimoonLaunchState extends State<OuimoonLaunch> with TickerProviderStateMixin {
  /// From 0 to 1 over the opening; moved by [_clock] only.
  late final AnimationController _timeline = AnimationController(vsync: this);
  late final Ticker _clock = createTicker(_tick);
  Duration _last = Duration.zero, _shown = Duration.zero;

  @override
  void initState() {
    super.initState();
    // The clock starts once the first frame (the still word, the same as the web page's splash) is on screen.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_finished) _clock.start();
    });
  }

  void _tick(Duration elapsed) {
    final step = elapsed - _last;
    _last = elapsed;
    _shown += step > _longestStep ? _longestStep : step;
    final value = _shown.inMicroseconds / (_Moments.total * 1000);
    _timeline.value = value.clamp(0.0, 1.0);
    if (value >= 1) _finish();
  }

  bool _finished = false;

  /// At the end, or at once when the screen is touched (founder, 6 December 2026: the app loads meanwhile, so nobody
  /// has to wait for the car). Only once.
  void _finish() {
    if (_finished) return;
    _finished = true;
    _clock.stop();
    widget.onFinished();
  }

  @override
  void dispose() {
    _clock.dispose();
    _timeline.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // The style the Scaffold's Material gives its text, so the measured word is the word on screen.
    final lettering = Theme.of(context).textTheme.bodyMedium!.merge(
      TextStyle(color: colors.onSurface, fontSize: 64, height: 1, fontWeight: FontWeight.w900, letterSpacing: -2),
    );
    // Where the dot of the « i » is, measured on the word as it is laid out.
    final word = TextPainter(
      text: TextSpan(text: 'ouım', style: lettering),
      textDirection: TextDirection.ltr,
      textScaler: TextScaler.noScaling,
    )..layout();
    final iLeft = word.getOffsetForCaret(const TextPosition(offset: 2), Rect.zero).dx;
    final baseline = word.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    final unit = lettering.fontSize! / _em;
    final dot = Rect.fromLTRB(
      iLeft + _dotLeft * unit,
      baseline - _dotTop * unit,
      iLeft + _dotRight * unit,
      baseline - _dotBottom * unit,
    );
    final wordSize = word.size;
    word.dispose();

    return Scaffold(
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _finish,
        child: SafeArea(
          child: Semantics(
            label: 'Ouimoon',
            image: true,
            child: ExcludeSemantics(
              child: IgnorePointer(
                child: Flow(
                  delegate: _LogoZoom(_timeline),
                  children: [
                    Text('ouım', style: lettering, textScaler: TextScaler.noScaling),
                    AnimatedBuilder(
                      animation: _timeline,
                      builder: (context, _) {
                        final loop = _loopPhase(_timeline.value);
                        return WakaInfinityMark(
                          width: _loopWidth,
                          color: colors.onSurface,
                          backgroundColor: colors.surface,
                          semanticLabel: false,
                          car: _onLoop(_timeline.value) ? ouimoonLoopEntry.share + _figureEight(loop) : null,
                        );
                      },
                    ),
                    Text('n', style: lettering, textScaler: TextScaler.noScaling),
                    CustomPaint(
                      painter: _DotToCar(
                        timeline: _timeline,
                        ink: colors.onSurface,
                        background: colors.surface,
                        dot: dot,
                        word: wordSize,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

const _loopWidth = 96.0, _loopHeight = _loopWidth * 0.6, _gap = 2.0, _loopDrop = 5.0;

/// From 0 to 1 over the opening of 4 December, which starts once the car reaches the loop.
double _loopPhase(double value) => ((value * _Moments.total - _Moments.prelude) / _Moments.loop).clamp(0.0, 1.0);

bool _onLoop(double value) => value * _Moments.total >= _Moments.prelude;

/// One figure eight, starting at the speed the car arrives with and slowing to a stop: f(0) = 0, f(1) = 1, f'(0) = 1,
/// f'(1) = 0.
double _figureEight(double u) => -u * u * u + u * u + u;

/// The dot of the « i », then the car until it reaches the loop. Painted at the top left of « ouım », in its units.
class _DotToCar extends CustomPainter {
  _DotToCar({
    required this.timeline,
    required this.ink,
    required this.background,
    required this.dot,
    required this.word,
  }) : super(repaint: timeline);

  final Animation<double> timeline;
  final Color ink, background;
  final Rect dot;
  final Size word;

  @override
  void paint(Canvas canvas, Size size) {
    final ms = timeline.value * _Moments.total;
    if (ms >= _Moments.prelude) return;
    const scale = _loopWidth / 200;
    final dotSize = Size(dot.width / scale, dot.height / scale);
    final morph = Curves.easeInOutCubic.transform(((ms - _Moments.still) / _Moments.morph).clamp(0.0, 1.0));
    final drive = ((ms - _Moments.still - _Moments.morph) / _Moments.drive).clamp(0.0, 1.0);

    // The road from the dot to the loop: off to the right, rising a little to clear the « m », then down onto the far
    // left of the loop, heading down as the loop's road does there.
    final loopTop = word.height / 2 + _loopDrop - _loopHeight / 2;
    final entry = Offset(
      word.width + _gap + ouimoonLoopEntry.point.dx * scale,
      loopTop + ouimoonLoopEntry.point.dy * scale,
    );
    final start = dot.center;
    final path = Path()
      ..moveTo(start.dx, start.dy)
      ..cubicTo(
        start.dx + 0.6 * (entry.dx - start.dx),
        start.dy,
        entry.dx,
        start.dy - 1.4 * dot.height,
        entry.dx,
        entry.dy,
      );
    final metric = path.computeMetrics().first;
    // Arrive with the speed the figure eight starts with (Hermite curve, f'(1) = m), from a standstill.
    final loopSpeed = ouimoonLoopEntry.length * scale / _Moments.loop;
    final m = (loopSpeed * _Moments.drive / metric.length).clamp(0.0, 3.0);
    final travelled = (m - 2) * drive * drive * drive + (3 - m) * drive * drive;
    final tangent = metric.getTangentForOffset(metric.length * travelled)!;

    canvas.save();
    canvas.translate(tangent.position.dx, tangent.position.dy);
    canvas.rotate(-tangent.angle);
    canvas.scale(scale);
    paintOuimoonCar(canvas, ink: ink, background: background, morph: morph, dot: dotSize);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DotToCar old) =>
      old.timeline != timeline || old.ink != ink || old.background != background || old.dot != dot || old.word != word;
}

class _LogoZoom extends FlowDelegate {
  _LogoZoom(this.timeline) : super(repaint: timeline);

  final Animation<double> timeline;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) => const BoxConstraints();

  @override
  void paintChildren(FlowPaintingContext context) {
    final leading = context.getChildSize(0)!;
    final loop = context.getChildSize(1)!;
    final trailing = context.getChildSize(2)!;
    final viewport = context.size;
    final loopLeft = leading.width + _gap;
    final trailingLeft = loopLeft + loop.width + _gap;
    final wordWidth = trailingLeft + trailing.width;
    final phase = _loopPhase(timeline.value);
    // The moments of the 1.35 s opening before the car: zoom from 0.34 s to 1.18 s, letters gone by 0.97 s.
    final zoom = const Interval(337 / 2300, 1175 / 2300, curve: Curves.easeInOutCubic).transform(phase);
    final letterOpacity = 1 - const Interval(486 / 2300, 972 / 2300, curve: Curves.easeOut).transform(phase);
    final startScale = math.min(viewport.width * 0.84 / wordWidth, viewport.height * 0.35 / leading.height);
    final endScale = math.min(math.min(viewport.width * 0.68, 250) / loop.width, viewport.height * 0.55 / loop.height);
    final scale = lerpDouble(math.min(startScale, 340 / wordWidth), endScale, zoom)!;
    final center = lerpDouble(wordWidth / 2, loopLeft + loop.width / 2, zoom)!;

    void paint(int index, double left, Size size, double verticalOffset, double opacity) {
      context.paintChild(
        index,
        transform: Matrix4.diagonal3Values(scale, scale, 1)
          ..setTranslationRaw(
            viewport.width / 2 + (left - center) * scale,
            viewport.height / 2 + (verticalOffset - size.height / 2) * scale,
            0,
          ),
        opacity: opacity,
      );
    }

    paint(0, 0, leading, 0, letterOpacity);
    paint(1, loopLeft, loop, _loopDrop * (1 - zoom), 1);
    paint(2, trailingLeft, trailing, 0, letterOpacity);
    // The dot and the car on their way: painted over the word, at its top left.
    paint(3, 0, leading, 0, 1);
  }

  @override
  bool shouldRepaint(_LogoZoom oldDelegate) => oldDelegate.timeline != timeline;
}
