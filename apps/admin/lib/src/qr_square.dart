import 'package:flutter/widgets.dart';
import 'package:qr/qr.dart';

/// A QR code drawn on the page itself: the configuration link never leaves the browser (no image service).
/// Black on white with the standard 4-module quiet zone, whatever the theme, so every phone camera reads it.
class QrSquare extends StatelessWidget {
  const QrSquare({super.key, required this.data, this.size = 232});
  final String data;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _QrPainter(QrImage(QrCode(payload: QrPayload.fromString(data),
            errorCorrectLevel: QrErrorCorrectLevel.medium)))),
      );
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.image);
  final QrImage image;
  static const _quiet = 4;

  @override
  void paint(Canvas canvas, Size size) {
    final count = image.moduleCount + 2 * _quiet;
    // Whole pixels per module keep the edges sharp; the remainder is shared out as extra white margin.
    final module = (size.shortestSide / count).floorToDouble().clamp(1.0, double.infinity);
    final offset = (size.shortestSide - module * count) / 2 + _quiet * module;
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFFFFFFF));
    final dark = Paint()..color = const Color(0xFF000000)..isAntiAlias = false;
    for (var row = 0; row < image.moduleCount; row++) {
      for (var col = 0; col < image.moduleCount; col++) {
        if (image.isDark(row, col)) {
          canvas.drawRect(Rect.fromLTWH(offset + col * module, offset + row * module, module, module), dark);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => !identical(old.image, image);
}
