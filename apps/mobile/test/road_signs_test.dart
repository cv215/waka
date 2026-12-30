import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/rides/presentation/road_reports.dart';
import 'package:waka_mobile/features/rides/presentation/road_signs.dart';

/// Founder, 28 December 2026: « met en signe distinct les différents types d'alerte avec des couleurs distinctes […] pour
/// qu'ils sachent la nature du problème en un regard ».
Future<Uint8List> _drawn(String kind, {bool confirmed = true}) async {
  final recorder = ui.PictureRecorder();
  paintRoadSign(Canvas(recorder), kind, confirmed: confirmed);
  final image = await recorder.endRecording().toImage(roadSignCanvas.width.toInt(), roadSignCanvas.height.toInt());
  return (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!.buffer.asUint8List();
}

double _light(Color c) {
  double part(double v) => v <= .04045 ? v / 12.92 : math.pow((v + .055) / 1.055, 2.4).toDouble();
  return .2126 * part(c.r) + .7152 * part(c.g) + .0722 * part(c.b);
}
double _contrast(Color a, Color b) {
  final x = _light(a), y = _light(b);
  return (math.max(x, y) + .05) / (math.min(x, y) + .05);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('each kind of alert has its own colour, far from the three others', () {
    for (final a in roadReportKinds) {
      for (final b in roadReportKinds) {
        if (a == b) continue;
        final gap = (HSVColor.fromColor(roadKindColour(a)).hue - HSVColor.fromColor(roadKindColour(b)).hue).abs();
        expect(math.min(gap, 360 - gap), greaterThan(30), reason: '$a and $b');
      }
      expect(_contrast(roadKindColour(a), roadKindInk(a)), greaterThan(3), reason: 'the drawing of $a reads on its colour');
    }
  });

  test('each kind of alert has its own outline too, for who does not tell the colours apart', () async {
    final masks = {for (final kind in roadReportKinds) kind: await _drawn(kind)};
    for (final a in roadReportKinds) {
      for (final b in roadReportKinds) {
        if (a.compareTo(b) >= 0) continue;
        var apart = 0, inside = 0;
        for (var i = 3; i < masks[a]!.length; i += 4) {
          final x = masks[a]![i] > 200, y = masks[b]![i] > 200;
          if (x || y) inside++;
          if (x != y) apart++;
        }
        expect(apart / inside, greaterThan(.07), reason: '$a and $b');
      }
    }
  });

  test('one driver only: the same sign with a mark to check, never another colour', () async {
    for (final kind in roadReportKinds) {
      final sure = await _drawn(kind), toCheck = await _drawn(kind, confirmed: false);
      expect(sure, isNot(equals(toCheck)), reason: kind);
      // Left half and bottom right untouched: the kind is still what is seen first.
      final side = roadSignCanvas.width.toInt();
      for (final (x, y) in [(side ~/ 3, side ~/ 2), (side ~/ 2, side * 3 ~/ 4)]) {
        final at = (y * side + x) * 4;
        expect(toCheck.sublist(at, at + 4), sure.sublist(at, at + 4), reason: '$kind at $x, $y');
      }
    }
  });

  for (final (name, screen) in const [('a small phone', Size(320, 568)), ('a phone on its side', Size(640, 360))]) {
    testWidgets('on $name the choice « Signaler ici » is whole, each kind within reach', (tester) async {
      tester.view.physicalSize = screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late BuildContext page;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) { page = context; return const Scaffold(); })));
      for (final kind in roadReportKinds) {
        final chosen = chooseRoadKind(page);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text(roadKindLabel(kind)));
        await tester.pumpAndSettle();
        await tester.tap(find.text(roadKindLabel(kind)));
        await tester.pumpAndSettle();
        expect(await chosen, kind);
      }
    });
  }

  testWidgets('the choice « Signaler ici » and the opened alert show the sign of the map', (tester) async {
    late BuildContext page;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) { page = context; return const Scaffold(); })));
    chooseRoadKind(page);
    await tester.pumpAndSettle();
    expect([for (final sign in tester.widgetList<RoadSign>(find.byType(RoadSign))) (sign.kind, sign.confirmed)],
        [for (final kind in roadReportKinds) (kind, true)]);
    await tester.tap(find.text('Radar'));
    await tester.pumpAndSettle();
    showRoadReport(page, RoadReportView('r', 'accident', const RidePoint(3.86, 11.51), false, 1, DateTime.utc(2026, 12, 28, 18), false), null);
    await tester.pumpAndSettle();
    final sign = tester.widget<RoadSign>(find.byType(RoadSign));
    expect((sign.kind, sign.confirmed), ('accident', false));
    expect(find.text('Attention\u00a0: à confirmer'), findsOneWidget, reason: 'said in words too');
  });
}
