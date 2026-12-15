import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/rides/data/guidance.dart';
import 'package:waka_mobile/features/rides/presentation/guidance_banner.dart';

/// Metres to the east and north of a point in Yaoundé, as a position.
RidePoint at(double east, double north) => RidePoint(3.86 + north / 111320, 11.52 + east / 111064);

/// One kilometre north, then one kilometre east, with a right turn; a left turn 60 m later is added by [close].
Guidance road({bool close = false}) => Guidance(
    [at(0, 0), at(0, 1000), if (close) ...[at(60, 1000), at(60, 2000)] else at(1000, 1000)],
    [RouteStep(at(0, 1000), 'right'), if (close) RouteStep(at(60, 1000), 'left')]);

/// Drives along the points every two seconds and returns what the voice said.
List<String> drive(Guidance guidance, List<RidePoint> positions) {
  final said = <String>[];
  var now = DateTime(2026, 12, 15, 8);
  for (final p in positions) {
    final turn = guidance.moved(p, now);
    final sentence = turn == null ? null : guidance.toSay(turn);
    if (sentence != null) said.add(sentence);
    now = now.add(const Duration(seconds: 2));
  }
  return said;
}

void main() {
  tearDown(() => appLanguage.value = AppLanguage.fr);

  test('chaque virage est annoncé de loin, à 300 mètres, puis au bon moment, une seule fois', () {
    final said = drive(road(), [for (var n = 100.0; n < 1000; n += 16) at(3, n), for (var e = 5.0; e < 900; e += 16) at(e, 1000)]);
    expect(said, ['Dans 900 mètres, tourne à droite', 'Dans 300 mètres, tourne à droite', 'Tourne à droite']);
  });

  test('deux virages rapprochés sont dits ensemble', () {
    final said = drive(road(close: true), [for (var n = 720.0; n < 1000; n += 16) at(0, n)]);
    expect(said.first, 'Dans 300 mètres, tourne à droite, puis tourne à gauche');
    expect(said.last, 'Tourne à droite, puis tourne à gauche');
  });

  test('une voiture rapide est prévenue plus tôt qu’une voiture lente', () {
    double warnedAt(double step) {
      final guidance = road();
      var now = DateTime(2026, 12, 15, 8);
      for (var n = 300.0; n < 1000; n += step) {
        final turn = guidance.moved(at(0, n), now)!;
        if (guidance.toSay(turn) == 'Tourne à droite') return turn.metres;
        now = now.add(const Duration(seconds: 2));
      }
      return 0;
    }
    expect(warnedAt(40), greaterThan(warnedAt(8) + 20));
    expect(warnedAt(8), greaterThan(20), reason: 'still before the turn');
  });

  test('hors du trajet, rien n’est annoncé ; de retour dessus, le guidage reprend', () {
    final guidance = road(), now = DateTime(2026, 12, 15, 8);
    expect(guidance.moved(at(0, 500), now), isNotNull);
    expect(guidance.moved(at(400, 500), now.add(const Duration(seconds: 30))), isNull);
    expect(guidance.offRoad, isTrue);
    final back = guidance.moved(at(0, 700), now.add(const Duration(seconds: 60)));
    expect(guidance.offRoad, isFalse);
    expect(back!.metres, closeTo(300, 5));
    expect(guidance.moved(at(300, 1000), now.add(const Duration(seconds: 90))), isNull, reason: 'the only turn is behind');
    expect(guidance.offRoad, isFalse);
  });

  test('une route qui repasse au même carrefour garde ses deux virages dans l’ordre', () {
    // A loop: north through the crossing, around a block, and back through it towards the west.
    final guidance = Guidance([at(0, 0), at(0, 500), at(0, 800), at(300, 800), at(300, 500), at(0, 500), at(-500, 500)],
        [RouteStep(at(0, 800), 'right'), RouteStep(at(300, 800), 'right'), RouteStep(at(300, 500), 'right'), RouteStep(at(0, 500), 'slight_left')]);
    final now = DateTime(2026, 12, 15, 8);
    expect(guidance.moved(at(0, 490), now)!.step.manoeuvre, 'right', reason: 'straight through the crossing the first time');
    for (final (i, p) in [at(0, 790), at(150, 800), at(300, 650), at(200, 500)].indexed) {
      guidance.moved(p, now.add(Duration(seconds: 30 * (i + 1))));
    }
    final last = guidance.moved(at(100, 500), now.add(const Duration(seconds: 160)))!;
    expect(last.step.manoeuvre, 'slight_left');
    expect(last.metres, closeTo(100, 3));
  });

  test('pendant une autre phrase, seul le virage à prendre maintenant est dit', () {
    final guidance = road(), now = DateTime(2026, 12, 15, 8);
    expect(guidance.toSay(guidance.moved(at(0, 720), now)!, nowOnly: true), isNull);
    expect(guidance.toSay(guidance.moved(at(0, 735), now)!), 'Dans 250 mètres, tourne à droite', reason: 'kept for after the sentence');
    expect(guidance.toSay(guidance.moved(at(0, 960), now)!, nowOnly: true), 'Tourne à droite');
  });

  test('rond-point, demi-tour, et les mêmes phrases en anglais', () {
    final second = RouteStep(at(0, 0), 'roundabout', 2);
    expect(manoeuvreTitle(second), 'Au rond-point, prends la 2e sortie');
    expect(manoeuvreTitle(RouteStep(at(0, 0), 'roundabout', 1)), 'Au rond-point, prends la 1re sortie');
    expect(manoeuvreTitle(RouteStep(at(0, 0), 'roundabout')), 'Traverse le rond-point');
    appLanguage.value = AppLanguage.en;
    expect(manoeuvreTitle(second), 'At the roundabout, take the 2nd exit');
    expect(manoeuvreTitle(RouteStep(at(0, 0), 'uturn')), 'Make a U-turn');
    for (final manoeuvre in RouteStep.manoeuvres) {
      expect(manoeuvreTitle(RouteStep(at(0, 0), manoeuvre)), isNot(matches(RegExp('[éàè]|gauche|droite'))));
    }
  });

  test('les distances se lisent d’un coup d’œil', () {
    expect([for (final m in [4.0, 63.0, 180.0, 960.0, 985.0, 1240.0]) shortDistance(m)], ['10 m', '60 m', '200 m', '950 m', '1,0 km', '1,2 km']);
  });

  test('lecture stricte des virages ; un serveur d’avant n’en envoie pas', () {
    final before = {'online': true, 'positionAt': null, 'destination': null, 'route': null, 'plan': null, 'stops': <Object?>[]};
    expect(DriverPresenceView.parse(before).steps, isEmpty);
    Object? step(Object? manoeuvre, Object? exit) => {'at': {'latitude': 3.8, 'longitude': 11.5}, 'manoeuvre': manoeuvre, 'exit': exit};
    expect(DriverPresenceView.parse({...before, 'steps': [step('roundabout', 3)]}).steps.single.exit, 3);
    for (final wrong in [step('tout droit', null), step('left', 0), step('left', 12), step('left', '2'), step(null, null),
        {...step('left', null) as Map, 'texte': 'x'}, 'left']) {
      expect(() => DriverPresenceView.parse({...before, 'steps': [wrong]}), throwsA(isA<PhotoProblem>()), reason: '$wrong');
    }
    expect(() => DriverPresenceView.parse({...before, 'steps': List.filled(151, step('left', null))}), throwsA(isA<PhotoProblem>()));
  });

  testWidgets('la bannière tient sur un petit téléphone, même avec de grandes lettres', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var touched = 0;
    final guidance = road(close: true), turn = guidance.moved(at(0, 820), DateTime(2026, 12, 15, 8));
    await tester.pumpWidget(MaterialApp(home: MediaQuery(data: const MediaQueryData(size: Size(320, 640), textScaler: TextScaler.linear(1.6)),
        child: Scaffold(body: Padding(padding: const EdgeInsets.fromLTRB(72, 12, 12, 0),
            child: GuidanceBanner(turn: turn, offRoad: false, voiceOn: true, onVoice: () => touched++))))));
    expect(tester.takeException(), isNull);
    expect(find.text('200 m'), findsOneWidget);
    expect(find.text('Tourne à droite'), findsOneWidget);
    expect(find.text('Puis tourne à gauche'), findsOneWidget);
    final button = find.byTooltip('Couper la voix du guidage');
    expect(tester.getSize(button).shortestSide, greaterThanOrEqualTo(48));
    await tester.tap(button);
    expect(touched, 1);
  });
}
