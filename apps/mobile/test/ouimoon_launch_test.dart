import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/ouimoon_launch.dart';
import 'package:waka_mobile/core/presentation/waka_logo.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';

/// Founder, 6 December 2026: in the opening, the dot of the « i » turns into the car, drives to the loop, and the
/// opening of 4 December follows (zoom on the loop, one figure eight). 12 December: it starts with the still word and
/// the car leaving the « i », never with a car already on the loop; then the version in relief he chose (« B · Caméra
/// de circuit »): the camera tilts while the car drives and lies flat again on the loop.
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

  test('la caméra : le mot à plat comme l’écran web, inclinée pendant la route, à plat sur la boucle à la fin', () {
    const phone = Size(390, 844);
    final start = ouimoonLaunchCamera(0, phone);
    expect(start.tilt, 0, reason: 'the first frame is the flat web splash');
    expect(start.scale * 285.1, closeTo(327.6, 0.1), reason: '84 % of a 390 wide screen, as the splash');
    expect(start.centre, const Offset(142.55, 0));
    final driving = ouimoonLaunchCamera(1500, phone);
    expect(driving.tilt, greaterThan(0.9), reason: 'tilted like the app map while the car drives');
    expect(driving.scale, greaterThan(start.scale * 1.2), reason: 'closer, so the car is seen leaving the « i »');
    final end = ouimoonLaunchCamera(3800, phone);
    expect(end.tilt, 0, reason: 'flat again on the loop, the app icon');
    expect(end.scale * 96, closeTo(250, 0.1), reason: 'the loop 250 wide at most');
    expect(end.centre.dx, closeTo(197.07, 0.01));
  });

  testWidgets('le mot immobile, puis le point du i devient la voiture, puis la boucle jusqu’à la fin', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var finished = 0;
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: OuimoonLaunch(onFinished: () => finished++)));

    expect(find.bySemanticsLabel('Ouimoon'), findsOneWidget);
    expect(_moment(tester), 0, reason: 'the first frame is the still word');
    await _play(tester, 1500);
    expect(_moment(tester), closeTo(1490, 1));
    expect(ouimoonLaunchCarShare(_moment(tester)), isNull, reason: 'still on its way from the i');
    await _play(tester, 120);
    final share = ouimoonLaunchCarShare(_moment(tester));
    expect(share, closeTo(ouimoonLoopEntry.share, 0.02), reason: 'it joins the loop where it arrived');
    await _play(tester, 2180);
    expect(finished, 0);
    await _play(tester, 20);
    expect(finished, 1, reason: '1.6 s to the loop, then 2.2 s on it');
    expect(ouimoonLaunchCarShare(3800)! % 1, closeTo(ouimoonLoopEntry.share, 1e-9), reason: 'one whole figure eight');
  });

  testWidgets('des images lentes au démarrage ne font pas sauter la voiture sur la boucle', (tester) async {
    // Founder, 12 December 2026: « elle commence avec une voiture imaginaire sur le circuit ».
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: OuimoonLaunch(onFinished: () {})));
    // Two frames of a second each, as on a slow phone or browser while the app starts.
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(_moment(tester), closeTo(50, 0.1), reason: 'the clock took one short step, not two seconds');
    await _play(tester, 1500);
    expect(ouimoonLaunchCarShare(_moment(tester)), isNull,
        reason: 'a clock on the wall would have put the car on the loop; it is still leaving the i');
    await _play(tester, 100);
    expect(ouimoonLaunchCarShare(_moment(tester)), isNotNull, reason: 'then it reaches the loop, from the i');
  });

  testWidgets('les formes en relief sont dessinées une fois en images, puis libérées', (tester) async {
    // Founder, 12 December 2026: « fluidifie la video d'ouverture […] ca bugg un peu ».
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: OuimoonLaunch(onFinished: () {})));
    final painter = _painter(tester);
    expect(painter.textures.ready, isFalse, reason: 'the first frame, the web splash, shows at once with its outlines');
    expect(painter.pixelRatio, 3);
    await _play(tester, 1500);
    expect(painter.textures.ready, isTrue, reason: 'made while the word is still, used while the camera tilts');
    await tester.pumpWidget(const SizedBox());
    expect(painter.textures.ready, isFalse, reason: 'the pictures leave with the opening');
  });

  testWidgets('un toucher passe l’ouverture tout de suite, une seule fois', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var finished = 0;
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: OuimoonLaunch(onFinished: () => finished++)));
    await _play(tester, 300);
    await tester.tapAt(const Offset(40, 700));
    expect(finished, 1, reason: 'anywhere on the screen, during the car from the i');
    await tester.tapAt(const Offset(200, 400));
    await _play(tester, 4000);
    expect(finished, 1, reason: 'neither a second touch nor the end of the timeline finish it again');
  });
}

/// The moment the opening shows, in milliseconds.
double _moment(WidgetTester tester) => _painter(tester).moment;

OuimoonLaunchPainter _painter(WidgetTester tester) => tester
    .widget<CustomPaint>(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is OuimoonLaunchPainter))
    .painter! as OuimoonLaunchPainter;

/// Plays the opening frame by frame, 10 ms apart, as a phone does: its clock never takes a long step at once.
Future<void> _play(WidgetTester tester, int milliseconds) async {
  for (var t = 0; t < milliseconds; t += 10) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}
