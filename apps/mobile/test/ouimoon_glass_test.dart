import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/ouimoon_glass.dart';

double _contrast(Color a, Color b) {
  final (x, y) = (a.computeLuminance(), b.computeLuminance());
  final (hi, lo) = x > y ? (x, y) : (y, x);
  return (hi + 0.05) / (lo + 0.05);
}

BoxDecoration _surfaceOf(WidgetTester tester) => tester
    .widgetList<DecoratedBox>(find.descendant(of: find.byType(OuimoonGlass), matching: find.byType(DecoratedBox)))
    .map((box) => box.decoration)
    .whereType<BoxDecoration>()
    .firstWhere((d) => d.color != null);

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('surface flottante pleine, sans verre (${brightness.name}) : opaque, ombrée, lisible, touchable', (tester) async {
      var taps = 0;
      final theme = ThemeData(brightness: brightness);
      await tester.pumpWidget(MaterialApp(theme: theme, home: Scaffold(body: Center(child: OuimoonGlass(radius: 24,
          child: TextButton(onPressed: () => taps++, child: const Text('Où vas-tu\u00a0?')))))));
      final surface = _surfaceOf(tester);
      expect(surface.color!.a, 1.0, reason: 'founder, 5/12: no glass, nothing of the map shows through');
      expect(surface.color, brightness == Brightness.dark ? theme.colorScheme.surfaceContainer : theme.colorScheme.surface,
          reason: 'at night, one step lighter than the page behind');
      expect(surface.boxShadow, isNotEmpty, reason: 'a soft shadow lifts it off the map, as in the demo');
      expect(find.byType(BackdropFilter), findsNothing, reason: 'no blur any more');
      expect(_contrast(theme.colorScheme.onSurface, surface.color!), greaterThanOrEqualTo(7));
      await tester.tap(find.text('Où vas-tu\u00a0?'));
      expect(taps, 1);
    });
  }
}
