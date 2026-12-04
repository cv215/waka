import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/ouimoon_glass.dart';

/// Text over the tint, the tint over what the map shows there.
double _contrast(Color text, Color tint, double alpha, Color under) {
  Color over(Color top, double a, Color base) => Color.fromARGB(255,
      (top.r * 255 * a + base.r * 255 * (1 - a)).round(), (top.g * 255 * a + base.g * 255 * (1 - a)).round(),
      (top.b * 255 * a + base.b * 255 * (1 - a)).round());
  final back = over(tint, alpha, under).computeLuminance(), front = text.computeLuminance();
  final (hi, lo) = back > front ? (back, front) : (front, back);
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  test('verre liquide : la carte se voit au travers quand elle est floutée, le texte reste lisible', () {
    final day = OuimoonGlass.tintOpacity(dark: false, blurred: true), night = OuimoonGlass.tintOpacity(dark: true, blurred: true);
    expect(day, lessThan(0.6), reason: 'with a real blur the map clearly shows through');
    expect(night, lessThan(0.6));
    expect(OuimoonGlass.tintOpacity(dark: false, blurred: false), greaterThanOrEqualTo(0.85),
        reason: 'without blur (Android) the map would show sharp under the text: the tint stays dense');
    expect(OuimoonGlass.tintOpacity(dark: true, blurred: false), greaterThanOrEqualTo(0.85));
    // By day: black text, a mid-grey under it (a blurred route); at night: white text, a bright label blurred under it.
    expect(_contrast(Colors.black, Colors.white, day, const Color(0xFF808080)), greaterThanOrEqualTo(4.5));
    expect(_contrast(Colors.white, const Color(0xFF1C1C1F), night, const Color(0xFFE0E0E0)), greaterThanOrEqualTo(4.5));
  });

  testWidgets('verre liquide : un liseré lumineux sur le bord, le contenu reste touchable', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(child: OuimoonGlass(radius: 24,
        child: TextButton(onPressed: () => taps++, child: const Text('Où vas-tu ?')))))));
    expect(find.byWidgetPredicate((w) => w is CustomPaint && w.foregroundPainter is GlassRimPainter), findsOneWidget);
    await tester.tap(find.text('Où vas-tu ?'));
    expect(taps, 1);
  });
}
