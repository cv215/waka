import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app_variant.dart';
import '../platform/mapbox_token.dart';
import '../platform/maps_script.dart';

import 'waka_logo.dart';

/// The opening (founder, 4, 6 and 12 December 2026), in relief: the word « ouim∞n » as on the web splash; the dot of
/// the « i » rises and turns into a little car while the camera comes closer and tilts, as on the app's 3D map; the
/// letters and the road show their thickness, the bridge stands above the road; the car drives from the « i » onto
/// the loop and one figure eight on it while the camera lies flat again on the loop. A touch ends it at once. Nothing
/// moves when the phone asks for less motion (the welcome page then skips this screen).
class OuimoonLaunch extends StatefulWidget {
  const OuimoonLaunch({super.key, required this.onFinished});

  final VoidCallback onFinished;

  @override
  State<OuimoonLaunch> createState() => _OuimoonLaunchState();
}

/// The moments of the opening, in milliseconds.
abstract final class _Moments {
  /// The still word, exactly the web splash; then the dot rises and the camera starts to tilt.
  static const still = 350, lift = 300;

  /// The dot becomes the car, then the car drives from the « i » to the loop.
  static const morph = 250, drive = 800;
  static const morphStart = still + lift - 100, driveStart = morphStart + morph, loopStart = driveStart + drive;

  /// One figure eight on the loop, the camera lying flat again by its end.
  static const loop = 2200;
  static const total = loopStart + loop;
}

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
  bool _finished = false;

  /// The still shapes of the opening, drawn once as pictures for the frames in relief.
  final _textures = OuimoonLaunchTextures();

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

  /// At the end, or at once when the screen is touched (founder, 6 December 2026: the app loads meanwhile, so nobody
  /// has to wait for the car). Only once.
  void _finish() {
    if (_finished) return;
    _finished = true;
    _clock.stop();
    // The map script waits for the end of the opening, however long it took on a slow phone (review of 12 December
    // 2026: a fixed 4 s timer started it during the opening on exactly those phones).
    // With Mapbox on the client side, Google's script only comes if a page really opens one of its maps.
    if (mapboxToken.isEmpty || !appVariant.rides) startMapsScript();
    widget.onFinished();
  }

  @override
  void dispose() {
    _clock.dispose();
    _timeline.dispose();
    _textures.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _finish,
        child: Semantics(
          label: 'Ouimoon',
          image: true,
          child: ExcludeSemantics(
            // The whole screen, as the web splash: no safe area, so the first frame is that splash to the pixel.
            child: CustomPaint(
              size: Size.infinite,
              painter: OuimoonLaunchPainter(
                _timeline,
                ink: colors.onSurface,
                background: colors.surface,
                textures: _textures,
                pixelRatio: MediaQuery.devicePixelRatioOf(context),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------------------- geometry
// Everything is drawn in the units of the web splash's logo (apps/mobile/web/index.html, viewBox 0 -32 285.1 64): the
// same outlines of Manrope ExtraBold, so the first frame is the splash itself. The loop is the 200 x 120 road of
// [ouimoonRoad], placed at 149.07, -23.8 and scaled by 0.48.

const _wordCentre = Offset(142.55, 0), _wordWidth = 285.1;
const _loopAt = Offset(149.07, -23.8), _loopScale = 0.48;
const _loopCentre = Offset(149.07 + 100 * _loopScale, -23.8 + 60 * _loopScale);

/// The dot of the « i », which leaves as the car.
final _dot = Rect.fromLTRB(80.7, 21.34 - 43.72, 88.42, 28.42 - 43.72);

/// The camera's distance from the screen, for the perspective, in screen pixels.
const _perspective = 820.0;

/// How far the camera tilts and turns when the car drives (the app's map is tilted much the same).
const _tilt = 50 * math.pi / 180, _spin = -14 * math.pi / 180;

/// The thickness of the letters and of the road (5.5 units) in six layers, fewer drawings per frame for low-end phones; the bridge stands this high above the road.
const _layers = 6, _layerStep = 5.5 / _layers, _bridgeHeight = 3.4, _carHeight = 2.2;

/// « ouım » (the « i » without its dot) and « n », as on the web splash.
final Path _letters = () {
  final word = Path()
    ..addPath(_svgPath(_ouimOutline), const Offset(0, -43.72))
    ..addPath(_svgPath(_nOutline), const Offset(247.07, -43.72));
  return word;
}();

/// The road of the loop and the bridge where it crosses itself, in the logo's units, with their markings.
final _road = ouimoonRoad().transform(_loopMatrix);
final _bridge = ouimoonBridge().transform(_loopMatrix);
final _roadMarks = _dashes(ouimoonRoad(), 10).transform(_loopMatrix);
final _bridgeMarks = _dashes(ouimoonBridge(), 3).transform(_loopMatrix);
final _loopMatrix = (Matrix4.identity()
      ..translateByDouble(_loopAt.dx, _loopAt.dy, 0, 1)
      ..scaleByDouble(_loopScale, _loopScale, 1, 1))
    .storage;

Path _dashes(Path road, double from) {
  final marks = Path();
  for (final metric in road.computeMetrics()) {
    for (var at = from; at < metric.length - (from > 5 ? 10 : 0); at += 19) {
      marks.addPath(metric.extractPath(at, math.min(at + 10, metric.length)), Offset.zero);
    }
  }
  return marks;
}

/// The road the car takes from the dot of the « i » to the far left of the loop: off to the right, rising a little to
/// clear the « m », then down onto the loop, heading down as the road does there.
final ({ui.PathMetric metric, double length}) _driveRoad = () {
  final start = _dot.center;
  final entry = _loopAt + ouimoonLoopEntry.point * _loopScale;
  final path = Path()
    ..moveTo(start.dx, start.dy)
    ..cubicTo(start.dx + 0.6 * (entry.dx - start.dx), start.dy, entry.dx, start.dy - 1.4 * _dot.height, entry.dx,
        entry.dy);
  final metric = path.computeMetrics().first;
  return (metric: metric, length: metric.length);
}();

final ui.PathMetric _loopRoad = _road.computeMetrics().first;

// ------------------------------------------------------------------------------------------------------- timeline

double _between(double t, num from, num to) => ((t - from) / (to - from)).clamp(0.0, 1.0);
double _inOut(double x) => Curves.easeInOutCubic.transform(x);
double _out(double x) => Curves.easeOutCubic.transform(x);
double _lerp(double a, double b, double t) => a + (b - a) * t;

/// One figure eight, starting at the speed the car arrives with and slowing to a stop: f(0) = 0, f(1) = 1, f'(0) = 1,
/// f'(1) = 0.
double _figureEight(double u) => -u * u * u + u * u + u;

/// Where the car is on the loop at [ms], as a share of the road from the departure (0 to 1, then up to 1 more over the
/// figure eight); null while it is still the dot or on its way from the « i ».
@visibleForTesting
double? ouimoonLaunchCarShare(double ms) =>
    ms < _Moments.loopStart ? null : ouimoonLoopEntry.share + _figureEight(_between(ms, _Moments.loopStart, _Moments.total));

/// The camera at [ms] on a screen of [view]: how many pixels a unit of the logo takes, which point of the logo is in
/// the middle of the screen, and how much it is tilted (0 flat, 1 fully).
@visibleForTesting
({double scale, Offset centre, double tilt}) ouimoonLaunchCamera(double ms, Size view) {
  // As wide as the web splash draws the word: 84 % of the screen, 340 px at most, a third of its height.
  final word = math.min(math.min(view.width * 0.84, 340.0), view.height * 0.35 * 4.4547) / _wordWidth;
  final near = word * 1.35;
  final loop = math.min(math.min(view.width * 0.68, 250.0) / (200 * _loopScale), view.height * 0.55 / (120 * _loopScale));
  final closer = _inOut(_between(ms, _Moments.still, _Moments.driveStart + 150));
  final onLoop = _inOut(_between(ms, _Moments.loopStart - 350, _Moments.loopStart + 900));
  final scale = math.exp(_lerp(_lerp(math.log(word), math.log(near), closer), math.log(loop), onLoop));
  final centre = Offset.lerp(Offset.lerp(_wordCentre, const Offset(128, -6), closer), _loopCentre, onLoop)!;
  final rise = _inOut(_between(ms, _Moments.still + 80, _Moments.loopStart - 100));
  final fall = _inOut(_between(_between(ms, _Moments.loopStart, _Moments.total), 0.62, 0.98));
  return (scale: scale, centre: centre, tilt: rise * (1 - fall));
}

// ------------------------------------------------------------------------------------------------------- painting

/// Paints the opening at the moment [timeline] gives (0 to 1 over the whole opening).
class OuimoonLaunchPainter extends CustomPainter {
  OuimoonLaunchPainter(
    this.timeline, {
    required this.ink,
    required this.background,
    OuimoonLaunchTextures? textures,
    this.pixelRatio = 1,
  })  : textures = textures ?? OuimoonLaunchTextures(),
        super(repaint: timeline);

  final Animation<double> timeline;
  final Color ink, background;

  /// The letters, the road and the bridge drawn once as pictures. Founder, 12 December 2026: « fluidifie la video
  /// d'ouverture […] ca bugg un peu ». Seen in perspective, every outline was drawn again on the processor at each
  /// frame, some fifty of them for the thickness of the letters and of the road: 160 ms a frame on a mid-range phone,
  /// so the opening crawled and jerked. The pictures, made once while the word is still, are tilted by the graphics
  /// chip instead. The flat frames (the first, as the web splash, and the last) keep the exact outlines.
  final OuimoonLaunchTextures textures;

  /// Screen pixels per logical pixel, for pictures as sharp as the outlines.
  final double pixelRatio;

  /// The moment shown, in milliseconds from the start of the opening.
  double get moment => timeline.value * _Moments.total;

  bool get _dark => background.computeLuminance() < 0.5;

  /// The sides of the letters and of the road, lighter near the top.
  Color _side(int k) => Color.lerp(ink, background, 0.36 + 0.47 * k / _layers)!;

  @override
  void paint(Canvas canvas, Size size) {
    final ms = moment;
    final camera = ouimoonLaunchCamera(ms, size);
    final view = Matrix4.identity()
      ..translateByDouble(size.width / 2, size.height / 2, 0, 1)
      ..multiply(Matrix4.identity()..setEntry(3, 2, -1 / _perspective))
      ..scaleByDouble(camera.scale, camera.scale, camera.scale, 1)
      ..rotateX(_tilt * camera.tilt)
      ..rotateZ(_spin * camera.tilt)
      ..translateByDouble(-camera.centre.dx, -camera.centre.dy, 0, 1);
    // Draws [draw] on the plane [height] units above the logo (below it when negative).
    void at(double height, void Function() draw) {
      canvas.save();
      canvas.transform((view.clone()..translateByDouble(0, 0, height, 1)).storage);
      draw();
      canvas.restore();
    }

    final letters = 1 - _out(_between(_between(ms, _Moments.loopStart, _Moments.total), 0.21, 0.42));
    // The thickness grows as the camera tilts and goes as it lies flat: the first and last frames are the flat logo.
    final thickness = camera.tilt;
    // Made on the second frame, while the word is still on screen: the first one shows as soon as possible.
    final baked = ms > 0 ? textures._prepare(this, size) : null;
    final relief = baked != null && thickness > 0;
    if (thickness > 0) {
      for (var k = _layers; k >= 1; k--) {
        at(-k * _layerStep * thickness, () {
          if (relief) {
            if (letters > 0) baked.letters.draw(canvas, _side(k).withValues(alpha: _side(k).a * letters));
            baked.roadSide.draw(canvas, _side(k));
          } else {
            _silhouette(canvas, _side(k), letters);
          }
        });
      }
    }
    at(0, () {
      if (relief) {
        if (letters > 0) baked.letters.draw(canvas, ink.withValues(alpha: ink.a * letters));
        baked.roadFace.draw(canvas, null);
      } else {
        _face(canvas, letters);
      }
    });

    final car = _car(ms);
    final overBridge = car.height > _bridgeHeight / 2;
    if (car.height < 0.5) at(0, () => _shadow(canvas, car, baked?.shadow));
    void drawCar() {
      final lift = _carHeight * car.lift;
      for (var i = 0; i < 4; i++) {
        at(car.height + 0.15 + lift * (i + 1) / 4, () => _body(canvas, car, top: i == 3));
      }
    }

    void drawBridge() {
      if (thickness > 0) {
        for (var k = 1; k <= 5; k++) {
          at(k / 5 * _bridgeHeight * thickness, () => relief ? baked.bridgeSide.draw(canvas, _side(4)) : _bridgeSide(canvas));
        }
      }
      at(_bridgeHeight * thickness + 0.05, () => relief ? baked.bridgeFace.draw(canvas, null) : _bridgeFace(canvas));
    }

    if (overBridge) {
      drawBridge();
      drawCar();
    } else {
      drawCar();
      drawBridge();
    }
  }

  void _silhouette(Canvas canvas, Color color, double letters) {
    if (letters > 0) _paintLetters(canvas, color.withValues(alpha: color.a * letters));
    _roadSilhouette(canvas, color);
  }

  void _roadSilhouette(Canvas canvas, Color color) {
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 18 * _loopScale
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(_road, stroke);
    canvas.drawCircle(_loopPoint(45, 28), 12 * _loopScale, Paint()..color = color);
    canvas.drawCircle(_loopPoint(155, 28), 14.5 * _loopScale, Paint()..color = color);
  }

  void _face(Canvas canvas, double letters) {
    if (letters > 0) _paintLetters(canvas, ink.withValues(alpha: ink.a * letters));
    _roadFace(canvas);
  }

  void _roadFace(Canvas canvas) {
    canvas.drawPath(
      _road,
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 18 * _loopScale
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(_roadMarks, _marking);
    canvas.drawCircle(_loopPoint(45, 28), 12 * _loopScale, Paint()..color = ink);
    canvas.drawCircle(_loopPoint(155, 28), 12 * _loopScale, Paint()..color = background);
    canvas.drawCircle(
      _loopPoint(155, 28),
      12 * _loopScale,
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5 * _loopScale,
    );
  }

  Paint get _marking => Paint()
    ..color = background
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3.2 * _loopScale;

  void _bridgeSide(Canvas canvas, [Color? color]) => canvas.drawPath(
        _bridge,
        Paint()
          ..color = color ?? _side(4)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 18 * _loopScale,
      );

  void _bridgeFace(Canvas canvas) {
    canvas.drawPath(
      _bridge,
      Paint()
        ..color = background
        ..style = PaintingStyle.stroke
        ..strokeWidth = 23 * _loopScale,
    );
    canvas.drawPath(
      _bridge,
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 18 * _loopScale,
    );
    canvas.drawPath(_bridgeMarks, _marking);
  }

  /// The letters as the web splash draws them: filled, with a 2 wide outline that gives the ExtraBold weight.
  void _paintLetters(Canvas canvas, Color color) {
    canvas.drawPath(_letters, Paint()..color = color);
    canvas.drawPath(
      _letters,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round,
    );
  }

  /// The car at [ms]: where it is, its heading, how far the dot has turned into it, how high it has risen from the
  /// letter, and how high it drives (over the bridge).
  _Car _car(double ms) {
    final morph = _inOut(_between(ms, _Moments.morphStart, _Moments.morphStart + _Moments.morph));
    final lift = _inOut(_between(ms, _Moments.still, _Moments.still + _Moments.lift));
    final share = ouimoonLaunchCarShare(ms);
    if (share == null) {
      final d = _between(ms, _Moments.driveStart, _Moments.loopStart);
      // Arrive with the speed the figure eight starts with (Hermite curve, f'(1) = m), from a standstill.
      final loopSpeed = _loopRoad.length / _Moments.loop;
      final m = (loopSpeed * _Moments.drive / _driveRoad.length).clamp(0.0, 3.0);
      final travelled = (m - 2) * d * d * d + (3 - m) * d * d;
      final tangent = _driveRoad.metric.getTangentForOffset(_driveRoad.length * travelled)!;
      return _Car(tangent.position, d == 0 ? 0 : -tangent.angle, morph, lift, 0);
    }
    final along = share % 1;
    final tangent = _loopRoad.getTangentForOffset(_loopRoad.length * along)!;
    final height = _bridgeHeight * (_inOut(_between(along, 0.24, 0.30)) - _inOut(_between(along, 0.42, 0.48)));
    return _Car(tangent.position, -tangent.angle, morph, lift, height);
  }

  /// The car's soft shadow; from its [picture] once made (a blur seen in perspective was the costliest drawing left).
  void _shadow(Canvas canvas, _Car car, [_Texture? picture]) {
    if (car.lift == 0) return;
    final color = const Color(0xFF000000).withValues(alpha: (_dark ? 0.55 : 0.28) * car.lift);
    canvas.save();
    canvas.translate(car.at.dx + 0.6, car.at.dy + 0.8);
    canvas.rotate(car.heading);
    canvas.scale(_loopScale);
    if (picture != null) {
      picture.draw(canvas, color);
    } else {
      _shadowShape(canvas, color);
    }
    canvas.restore();
  }

  static void _shadowShape(Canvas canvas, Color color) => canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: 25, height: 15), const Radius.circular(6)),
        Paint()
          ..color = color
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.2),
      );

  /// One layer of the car, seen from above and heading right, in the units of the 200 x 120 loop: 22 long and 13 wide.
  /// The lower layers are its sides; the [top] one has the body, roof, windows and lights. While [_Car.morph] goes from
  /// 0 to 1, the dot of the « i » stretches and rounds into it.
  void _body(Canvas canvas, _Car car, {required bool top}) {
    final m = car.morph;
    final dot = Size(_dot.width / _loopScale, _dot.height / _loopScale);
    final width = _lerp(dot.width, 22, m), height = _lerp(dot.height, 13, m);
    final body = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: width, height: height),
      Radius.circular(4 * m),
    );
    canvas.save();
    canvas.translate(car.at.dx, car.at.dy);
    canvas.rotate(car.heading);
    canvas.scale(_loopScale);
    if (!top) {
      if (car.lift > 0) canvas.drawRRect(body, Paint()..color = Color.lerp(ink, background, _dark ? 0.45 : 0.23)!);
      canvas.restore();
      return;
    }
    canvas.drawRRect(body, Paint()..color = ink);
    if (m > 0) {
      Color shade(double t) => Color.lerp(ink, background, t)!.withValues(alpha: m);
      final paint = _dark ? [shade(0.26), shade(0.02), shade(0), shade(0.38)] : [shade(0.05), shade(0.24), shade(0.17), shade(0.02)];
      canvas.drawRRect(
        body,
        Paint()..shader = ui.Gradient.linear(Offset(0, -height / 2), Offset(0, height / 2), paint, const [0, 0.28, 0.62, 1]),
      );
      canvas.drawRRect(
        body,
        Paint()
          ..color = const Color(0xFF000000).withValues(alpha: m)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8,
      );
      canvas.scale(width / 22, height / 13);
      final roof = RRect.fromRectAndRadius(const Rect.fromLTWH(-4.6, -4.9, 7.4, 9.8), const Radius.circular(2.2));
      canvas.drawRRect(roof, Paint()..color = Color.lerp(ink, background, _dark ? 0.05 : 0.15)!.withValues(alpha: m));
      canvas.drawRRect(
        roof,
        Paint()
          ..color = Color.lerp(ink, background, _dark ? 0.19 : 0.07)!.withValues(alpha: m)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.5,
      );
      final glass = [
        const Color(0xFF5D6670).withValues(alpha: m),
        const Color(0xFF141618).withValues(alpha: m),
        const Color(0xFF2B3036).withValues(alpha: m),
      ];
      final front = Path()
        ..moveTo(2.8, -5.2)
        ..quadraticBezierTo(7.4, -4.6, 7.4, 0)
        ..quadraticBezierTo(7.4, 4.6, 2.8, 5.2)
        ..close();
      final back = Path()
        ..moveTo(-5, -4.9)
        ..quadraticBezierTo(-8.6, -4.4, -8.6, 0)
        ..quadraticBezierTo(-8.6, 4.4, -5, 4.9)
        ..close();
      canvas.drawPath(front, Paint()..shader = ui.Gradient.linear(const Offset(2.8, -5.2), const Offset(7.4, 5.2), glass, const [0, 0.45, 1]));
      canvas.drawPath(back, Paint()..shader = ui.Gradient.linear(const Offset(-8.6, -4.9), const Offset(-5, 4.9), glass, const [0, 0.45, 1]));
      final tail = Paint()..color = const Color(0xFFFF3B30).withValues(alpha: m);
      canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-10.9, -5, 1, 2.6), const Radius.circular(0.4)), tail);
      canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(-10.9, 2.4, 1, 2.6), const Radius.circular(0.4)), tail);
      for (final y in const [-4.0, 4.0]) {
        canvas.drawCircle(
          Offset(10.2, y),
          3.2,
          Paint()
            ..shader = ui.Gradient.radial(Offset(10.2, y), 3.2, [
              const Color(0xFFFFE7A3).withValues(alpha: 0.95 * m),
              const Color(0x00FFC83D),
            ]),
        );
        canvas.drawCircle(Offset(10.1, y), 1.3, Paint()..color = const Color(0xFFFFD25C).withValues(alpha: m));
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(OuimoonLaunchPainter old) =>
      old.timeline != timeline || old.ink != ink || old.background != background || old.pixelRatio != pixelRatio;
}

/// The still shapes of the opening as pictures, made once with the painter's own drawing code: the letters and the
/// sides of the road and of the bridge in white, tinted when drawn, and the top of the road and of the bridge in their
/// colours. Sharp enough for the closest the camera comes (a quarter more than the pixels the loop takes at the end).
class OuimoonLaunchTextures {
  _Baked? _baked;
  Object? _key;

  /// Whether the pictures are made; for tests.
  @visibleForTesting
  bool get ready => _baked != null;

  _Baked? _prepare(OuimoonLaunchPainter painter, Size size) {
    if (size.isEmpty) return null;
    final key = (painter.ink, painter.background, painter.pixelRatio, size);
    if (_key == key) return _baked;
    dispose();
    final pixels = ouimoonLaunchCamera(_Moments.total.toDouble(), size).scale * painter.pixelRatio * 1.25;
    const white = Color(0xFFFFFFFF);
    final road = _road.getBounds().inflate(10 * _loopScale).expandToInclude(
          Rect.fromCircle(center: _loopPoint(155, 28), radius: 15.5 * _loopScale),
        );
    final bridge = _bridge.getBounds().inflate(13 * _loopScale);
    _baked = _Baked(
      letters: _Texture.bake(_letters.getBounds().inflate(2), pixels, (c) => painter._paintLetters(c, white)),
      roadSide: _Texture.bake(road, pixels, (c) => painter._roadSilhouette(c, white)),
      roadFace: _Texture.bake(road, pixels, painter._roadFace),
      bridgeSide: _Texture.bake(bridge, pixels, (c) => painter._bridgeSide(c, white)),
      bridgeFace: _Texture.bake(bridge, pixels, painter._bridgeFace),
      shadow: _Texture.bake(
        Rect.fromCenter(center: Offset.zero, width: 25 + 16, height: 15 + 16),
        pixels * _loopScale,
        (c) => OuimoonLaunchPainter._shadowShape(c, const Color(0xFF000000)),
      ),
    );
    _key = key;
    _warmUp(painter, _baked!);
    return _baked;
  }

  /// Draws once, out of sight, everything the frames in relief draw (tinted pictures in perspective, the car with its
  /// gradients, its blurred shadow), so the graphics chip prepares its programs now, while the word is still, and not
  /// on the first frames of the movement, where it showed as jolts.
  static void _warmUp(OuimoonLaunchPainter painter, _Baked baked) {
    const side = 64.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..translate(side / 2, side / 2)
      ..transform((Matrix4.identity()
            ..setEntry(3, 2, -1 / _perspective)
            ..rotateX(_tilt / 2))
          .storage);
    const box = Rect.fromLTWH(-side / 2, -side / 2, side, side);
    for (final texture in [baked.letters, baked.roadSide, baked.roadFace, baked.bridgeSide, baked.bridgeFace]) {
      final paint = Paint()..filterQuality = FilterQuality.medium;
      final source = Offset.zero & Size(texture.image.width.toDouble(), texture.image.height.toDouble());
      canvas.drawImageRect(texture.image, source, box, paint);
      canvas.drawImageRect(texture.image, source, box, paint..colorFilter = ColorFilter.mode(painter.ink, BlendMode.srcIn));
    }
    final car = _Car(Offset.zero, 0.3, 1, 1, 0);
    canvas.scale(2);
    painter._shadow(canvas, car, baked.shadow);
    painter._body(canvas, car, top: false);
    painter._body(canvas, car, top: true);
    final picture = recorder.endRecording();
    picture.toImageSync(side.toInt(), side.toInt()).dispose();
    picture.dispose();
  }

  void dispose() {
    _baked?.dispose();
    _baked = null;
    _key = null;
  }
}

class _Baked {
  _Baked({
    required this.letters,
    required this.roadSide,
    required this.roadFace,
    required this.bridgeSide,
    required this.bridgeFace,
    required this.shadow,
  });

  final _Texture letters, roadSide, roadFace, bridgeSide, bridgeFace, shadow;

  void dispose() {
    for (final texture in [letters, roadSide, roadFace, bridgeSide, bridgeFace, shadow]) {
      texture.image.dispose();
    }
  }
}

/// A shape drawn once into a picture covering [rect] of the logo's units.
class _Texture {
  _Texture(this.image, this.rect);

  /// The largest side of a picture, for the phones with the smallest limit.
  static const _largest = 4096;

  factory _Texture.bake(Rect rect, double pixelsPerUnit, void Function(Canvas canvas) draw) {
    final scale = math.min(pixelsPerUnit, _largest / math.max(rect.width, rect.height));
    final width = (rect.width * scale).ceil(), height = (rect.height * scale).ceil();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..scale(width / rect.width, height / rect.height)
      ..translate(-rect.left, -rect.top);
    draw(canvas);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(width, height);
    picture.dispose();
    return _Texture(image, rect);
  }

  final ui.Image image;
  final Rect rect;

  /// Draws it where the shape is, tinted with [tint] when it is one of the white ones.
  void draw(Canvas canvas, Color? tint) {
    final paint = Paint()..filterQuality = FilterQuality.medium;
    if (tint != null) paint.colorFilter = ColorFilter.mode(tint, BlendMode.srcIn);
    canvas.drawImageRect(image, Offset.zero & Size(image.width.toDouble(), image.height.toDouble()), rect, paint);
  }
}

Offset _loopPoint(double x, double y) => _loopAt + Offset(x, y) * _loopScale;

class _Car {
  const _Car(this.at, this.heading, this.morph, this.lift, this.height);

  /// Where its centre is, in the logo's units, and its heading (radians, clockwise from the right).
  final Offset at;
  final double heading;

  /// From the dot (0) to the car (1); from on the letter (0) to risen (1); how high it drives, over the bridge.
  final double morph, lift, height;
}

/// A path from SVG path data with absolute M, L, Q and Z commands only (the outlines of the web splash).
Path _svgPath(String data) {
  final path = Path();
  final tokens = RegExp(r'[MLQZ]|-?(?:\d+\.?\d*|\.\d+)').allMatches(data).map((m) => m[0]!).toList();
  var i = 0;
  var command = 'M';
  double next() => double.parse(tokens[i++]);
  while (i < tokens.length) {
    if (RegExp(r'^[MLQZ]$').hasMatch(tokens[i])) {
      command = tokens[i++];
      if (command == 'Z') {
        path.close();
        continue;
      }
    }
    switch (command) {
      case 'M':
        path.moveTo(next(), next());
        command = 'L';
      case 'L':
        path.lineTo(next(), next());
      case 'Q':
        path.quadraticBezierTo(next(), next(), next(), next());
    }
  }
  return path;
}

/// Manrope ExtraBold outlines (SIL Open Font License 1.1, assets/fonts/Manrope-OFL.txt) of « o », « u », the stem of
/// the « i » and « m », as in apps/mobile/web/index.html.
const _ouimOutline =
    'M19.74 69.18Q14.56 69.18 10.69 66.85Q6.82 64.51 4.69 60.4Q2.56 56.29 2.56 50.94Q2.56 45.5 4.74 41.41Q6.91 37.31 10.78 35.01Q14.66 32.7 19.74 32.7Q24.96 32.7 28.83 35.04Q32.7 37.38 34.85 41.49Q36.99 45.6 36.99 50.94Q36.99 56.32 34.83 60.43Q32.67 64.54 28.8 66.86Q24.93 69.18 19.74 69.18ZM19.74 61.95Q24.35 61.95 26.59 58.88Q28.83 55.81 28.83 50.94Q28.83 45.92 26.56 42.93Q24.29 39.94 19.74 39.94Q16.64 39.94 14.64 41.33Q12.64 42.72 11.68 45.2Q10.72 47.68 10.72 50.94Q10.72 55.97 13.01 58.96Q15.3 61.95 19.74 61.95Z'
    'M54.99 69.22Q51.15 69.22 48.66 67.94Q46.16 66.66 44.69 64.67Q43.22 62.69 42.51 60.45Q41.81 58.21 41.6 56.21Q41.39 54.21 41.39 52.96L41.39 33.66L49.2 33.66L49.2 50.3Q49.2 51.9 49.42 53.9Q49.65 55.9 50.46 57.74Q51.28 59.58 52.9 60.77Q54.51 61.95 57.26 61.95Q58.74 61.95 60.18 61.47Q61.62 60.99 62.78 59.82Q63.95 58.66 64.66 56.61Q65.36 54.56 65.36 51.42L69.94 53.38Q69.94 57.79 68.22 61.38Q66.51 64.96 63.18 67.09Q59.86 69.22 54.99 69.22ZM66.29 68.22L66.29 57.5L65.36 57.5L65.36 33.66L73.1 33.66L73.1 68.22Z'
    'M80.7 68.22L80.7 33.66L88.42 33.66L88.42 68.22Z'
    'M137.52 68.22L137.52 47.23Q137.52 43.68 135.76 41.68Q134 39.68 130.99 39.68Q129.14 39.68 127.66 40.53Q126.19 41.38 125.33 43.02Q124.46 44.67 124.46 46.94L121.04 44.93Q121.01 41.34 122.66 38.61Q124.3 35.87 127.12 34.34Q129.94 32.8 133.39 32.8Q139.12 32.8 142.18 36.24Q145.23 39.68 145.23 45.28L145.23 68.22ZM95.95 68.22L95.95 33.66L102.77 33.66L102.77 44.38L103.73 44.38L103.73 68.22ZM116.78 68.22L116.78 47.33Q116.78 43.71 115.02 41.7Q113.26 39.68 110.22 39.68Q107.28 39.68 105.5 41.7Q103.73 43.71 103.73 46.94L100.27 44.64Q100.27 41.28 101.94 38.59Q103.6 35.9 106.43 34.35Q109.26 32.8 112.78 32.8Q116.66 32.8 119.26 34.45Q121.87 36.1 123.17 38.93Q124.46 41.76 124.46 45.31L124.46 68.22Z';

/// The outline of « n », as in apps/mobile/web/index.html.
const _nOutline =
    'M28.38 68.22L28.38 51.58Q28.38 49.95 28.16 47.97Q27.94 45.98 27.12 44.14Q26.3 42.3 24.69 41.12Q23.07 39.94 20.32 39.94Q18.85 39.94 17.41 40.42Q15.97 40.9 14.8 42.06Q13.63 43.23 12.93 45.26Q12.22 47.3 12.22 50.46L7.65 48.51Q7.65 44.1 9.36 40.51Q11.07 36.93 14.4 34.8Q17.73 32.67 22.59 32.67Q26.43 32.67 28.93 33.95Q31.42 35.23 32.9 37.22Q34.37 39.2 35.07 41.44Q35.78 43.68 35.98 45.68Q36.19 47.68 36.19 48.93L36.19 68.22ZM4.42 68.22L4.42 33.66L11.3 33.66L11.3 44.38L12.22 44.38L12.22 68.22Z';
