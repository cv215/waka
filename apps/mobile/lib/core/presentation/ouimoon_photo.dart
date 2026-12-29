import 'package:flutter/material.dart';

import 'waka_theme.dart';

/// Real photos (Unsplash licence, assets/photos-credits.md) on the pages that present a service only: the welcome,
/// trips, becoming a driver, offers and referral (founder, 4 December 2026). Never on work screens (map, ride,
/// payment, documents). Decorative: screen readers skip the picture; the caption, when there is one, is read as text.
class OuimoonPhoto extends StatelessWidget {
  const OuimoonPhoto(this.name, {super.key, this.height = 180, this.radius = OuimoonRadius.medium, this.alignment = Alignment.center,
      this.caption});

  /// File name in assets/photos, for example 'chauffeur.webp'.
  final String name;
  final double height;
  final double radius;
  final Alignment alignment;
  /// A short line in white over a shade at the bottom of the photo.
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final media = MediaQuery.of(context);
    // Decoded at most at the screen's width: low memory on entry-level phones (no layout pass needed, so the photo
    // also fits in intrinsic-height layouts).
    final decode = (media.size.width * media.devicePixelRatio).clamp(320, 1400).round();
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Container(
        height: height,
        width: double.infinity,
        color: scheme.surfaceContainerHigh, // shown while the photo is decoded: no jump, no white flash
        child: Stack(fit: StackFit.expand, children: [
          Image.asset(
            'assets/photos/$name',
            fit: BoxFit.cover,
            alignment: alignment,
            excludeFromSemantics: true,
            cacheWidth: decode,
            frameBuilder: (context, child, frame, sync) => sync ? child : AnimatedOpacity(
              opacity: frame == null ? 0 : 1,
              duration: media.disableAnimations ? Duration.zero : const Duration(milliseconds: 220),
              curve: Curves.easeOut,
              child: child,
            ),
            errorBuilder: (context, error, stack) => const SizedBox.shrink(),
          ),
          if (caption != null) ...[
            const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
              begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: [0.15, 0.75],
              colors: [Color(0x00000000), Color(0xC7000000)],
            ))),
            Positioned(left: 16, right: 16, bottom: 14, child: Text(caption!,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w700, height: 1.2))),
          ],
        ]),
      ),
    );
  }
}
