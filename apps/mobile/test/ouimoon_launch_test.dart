import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/ouimoon_launch.dart';
import 'package:waka_mobile/core/presentation/waka_logo.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';

/// Founder, 6 December 2026: in the opening, the dot of the « i » turns into the car, drives to the loop, and the
/// opening of 4 December follows (zoom on the loop, one figure eight).
void main() {
  test('la voiture entre dans la boucle tout à gauche, en descendant comme la route', () {
    final entry = ouimoonLoopEntry;
    expect(entry.point.dx, lessThan(20), reason: 'the far left of the 200 wide loop');
    expect(entry.point.dy, closeTo(63, 3), reason: 'half way down the left lobe');
    final metric = ouimoonRoad().computeMetrics().first;
    final heading = metric.getTangentForOffset(metric.length * entry.share)!.vector;
    expect(heading.dy, greaterThan(0.99), reason: 'the road heads down there, as the car arrives');
    expect(entry.length, closeTo(metric.length, 0.001));
  });

  testWidgets('le point du i devient la voiture, puis la boucle prend le relais jusqu’à la fin', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var finished = 0;
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: OuimoonLaunch(onFinished: () => finished++)));

    double? car() => tester.widget<WakaInfinityMark>(find.byType(WakaInfinityMark)).car;
    expect(find.text('ouım'), findsOneWidget, reason: 'the dotless i: the dot is drawn, so it can leave');
    expect(car(), isNull, reason: 'the car is still the dot of the i');
    await tester.pump(const Duration(milliseconds: 700));
    expect(car(), isNull, reason: 'still on its way from the i');
    await tester.pump(const Duration(milliseconds: 40));
    expect(car(), closeTo(ouimoonLoopEntry.share, 0.02), reason: 'it joins the loop where it arrived');
    await tester.pump(const Duration(milliseconds: 2270));
    expect(finished, 0);
    await tester.pump(const Duration(milliseconds: 20));
    expect(finished, 1, reason: '0.72 s to the loop, then the 2.3 s opening');
    expect(car()! % 1, closeTo(ouimoonLoopEntry.share, 1e-9), reason: 'one whole figure eight');
  });

  testWidgets('un toucher passe l’ouverture tout de suite, une seule fois', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var finished = 0;
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: OuimoonLaunch(onFinished: () => finished++)));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tapAt(const Offset(40, 700));
    expect(finished, 1, reason: 'anywhere on the screen, during the car from the i');
    await tester.tapAt(const Offset(200, 400));
    await tester.pump(const Duration(seconds: 4));
    expect(finished, 1, reason: 'neither a second touch nor the end of the timeline finish it again');
  });
}
