import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import 'waka_logo.dart';

class OuimoonLaunch extends StatefulWidget {
  const OuimoonLaunch({super.key, required this.onFinished});

  final VoidCallback onFinished;

  @override
  State<OuimoonLaunch> createState() => _OuimoonLaunchState();
}

class _OuimoonLaunchState extends State<OuimoonLaunch>
    with SingleTickerProviderStateMixin {
  late final AnimationController _timeline;

  @override
  void initState() {
    super.initState();
    _timeline = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1350),
    )..forward();
    _timeline.addStatusListener(_onStatus);
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) widget.onFinished();
  }

  @override
  void dispose() {
    _timeline.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final lettering = TextStyle(
      color: colors.onSurface,
      fontSize: 64,
      height: 1,
      fontWeight: FontWeight.w900,
      letterSpacing: -2,
    );

    return Scaffold(
      body: SafeArea(
        child: Semantics(
          label: 'Ouimoon',
          image: true,
          child: ExcludeSemantics(
            child: IgnorePointer(
              child: Flow(
                delegate: _LogoZoom(_timeline),
                children: [
                  Text(
                    'ouim',
                    style: lettering,
                    textScaler: TextScaler.noScaling,
                  ),
                  WakaInfinityMark(
                    width: 96,
                    color: colors.onSurface,
                    backgroundColor: colors.surface,
                    semanticLabel: false,
                  ),
                  Text('n', style: lettering, textScaler: TextScaler.noScaling),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LogoZoom extends FlowDelegate {
  _LogoZoom(this.timeline) : super(repaint: timeline);

  final Animation<double> timeline;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      const BoxConstraints();

  @override
  void paintChildren(FlowPaintingContext context) {
    final leading = context.getChildSize(0)!;
    final loop = context.getChildSize(1)!;
    final trailing = context.getChildSize(2)!;
    final viewport = context.size;
    const gap = 2.0;
    final loopLeft = leading.width + gap;
    final trailingLeft = loopLeft + loop.width + gap;
    final wordWidth = trailingLeft + trailing.width;
    final zoom = const Interval(
      0.25,
      0.87,
      curve: Curves.easeInOutCubic,
    ).transform(timeline.value);
    final letterOpacity =
        1 -
        const Interval(
          0.36,
          0.72,
          curve: Curves.easeOut,
        ).transform(timeline.value);
    final startScale = math.min(
      viewport.width * 0.84 / wordWidth,
      viewport.height * 0.35 / leading.height,
    );
    final endScale = math.min(
      math.min(viewport.width * 0.68, 250) / loop.width,
      viewport.height * 0.55 / loop.height,
    );
    final scale = lerpDouble(
      math.min(startScale, 340 / wordWidth),
      endScale,
      zoom,
    )!;
    final center = lerpDouble(wordWidth / 2, loopLeft + loop.width / 2, zoom)!;

    void paint(
      int index,
      double left,
      Size size,
      double verticalOffset,
      double opacity,
    ) {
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
    paint(1, loopLeft, loop, 5 * (1 - zoom), 1);
    paint(2, trailingLeft, trailing, 0, letterOpacity);
  }

  @override
  bool shouldRepaint(_LogoZoom oldDelegate) => oldDelegate.timeline != timeline;
}
