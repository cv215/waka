import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/rides/application/voice_guide.dart';
import 'package:waka_mobile/features/rides/data/guide_models.dart';
import 'package:waka_mobile/features/rides/presentation/road_reports.dart' show metresBetween;

/// Google's polyline format, as the server writes it.
String encodePath(List<RidePoint> points) {
  final out = StringBuffer();
  var lastLat = 0, lastLon = 0;
  void put(int value) {
    var v = value < 0 ? ~(value << 1) : value << 1;
    while (v >= 0x20) {
      out.writeCharCode((0x20 | (v & 0x1f)) + 63);
      v >>= 5;
    }
    out.writeCharCode(v + 63);
  }
  for (final p in points) {
    final lat = (p.latitude * 1e5).round(), lon = (p.longitude * 1e5).round();
    put(lat - lastLat);
    put(lon - lastLon);
    lastLat = lat;
    lastLon = lon;
  }
  return out.toString();
}

Map<String, Object?> step(String kind, double along, RidePoint at, {String? side, int? exit, String? street}) =>
    {'kind': kind, 'side': side, 'exit': exit, 'street': street, 'at': at.toJson(), 'along': along};

/// A road in Yaoundé: about 1.1 km north, a right turn onto Avenue Kennedy, then 1.1 km east to the destination.
const a = RidePoint(3.86, 11.50), b = RidePoint(3.87, 11.50), c = RidePoint(3.87, 11.51);
final ab = metresBetween(a, b), bc = metresBetween(b, c);

GuideView yaounde({String last = 'arrive'}) => GuideView.parse({
  'path': encodePath([a, b, c]), 'metres': (ab + bc).round(), 'seconds': 360,
  'steps': [
    step('depart', 0, a, street: 'Rue de Nachtigal'),
    step('turn', ab, b, side: 'right', street: 'Avenue Kennedy'),
    step(last, ab + bc, c, side: 'left'),
  ],
});

RidePoint pointAt(double along) {
  if (along <= ab) return RidePoint(a.latitude + (b.latitude - a.latitude) * along / ab, a.longitude);
  final t = ((along - ab) / bc).clamp(0.0, 1.0);
  return RidePoint(b.latitude, b.longitude + (c.longitude - b.longitude) * t);
}

/// Everything the guide says while the car drives the whole road, 20 m at a time.
List<String> drive(VoiceGuide guide, {double from = 0, double every = 20}) {
  final said = <String>[];
  for (var along = from; along <= ab + bc + 1; along += every) {
    expect(guide.moved(pointAt(along)), isFalse, reason: 'on the road at $along m');
    final words = along == from ? guide.first() : guide.next();
    if (words != null) said.add(words);
  }
  return said;
}

void main() {
  tearDown(() => appLanguage.value = AppLanguage.fr);

  test('the whole road in Yaoundé is said in French, each manoeuvre three times at most, quiet at the arrival', () {
    final guide = VoiceGuide(yaounde());
    expect(drive(guide), [
      'Suis la route sur 1,1 kilomètre.',
      'Dans 600 mètres, tourne à droite sur Avenue Kennedy.',
      'Dans 300 mètres, tourne à droite sur Avenue Kennedy.',
      'Tourne à droite sur Avenue Kennedy.',
      'Dans 600 mètres, l’arrivée est sur ta gauche.',
      'Dans 300 mètres, l’arrivée est sur ta gauche.',
    ]);
    expect(guide.arrived, isTrue);
    expect(guide.next(), isNull);
  });

  test('in English, and the meeting point instead of the destination', () {
    appLanguage.value = AppLanguage.en;
    final said = drive(VoiceGuide(yaounde(last: 'stop')));
    expect(said, [
      'Follow the road for 1.1 kilometres.',
      'In 600 metres, turn right onto Avenue Kennedy.',
      'In 300 metres, turn right onto Avenue Kennedy.',
      'Turn right onto Avenue Kennedy.',
      'In 600 metres, your pickup point is on your left.',
      'In 300 metres, your pickup point is on your left.',
    ]);
  });

  test('a new road started near a turn says it at once, whatever its distance', () {
    final guide = VoiceGuide(yaounde());
    guide.moved(pointAt(ab - 400));
    expect(guide.first(), 'Dans 400 mètres, tourne à droite sur Avenue Kennedy.');
    expect(guide.next(), isNull, reason: 'not twice in a row');
  });

  test('two manoeuvres close together are said in one sentence', () {
    final d = RidePoint(3.8708, 11.51);
    final bd = metresBetween(c, d);
    final view = GuideView.parse({
      'path': encodePath([a, b, c, d]),
      'steps': [
        step('depart', 0, a),
        step('turn', ab, b, side: 'right', street: 'Avenue Kennedy'),
        step('roundabout', ab + bc - 80, c, exit: 2, street: 'Boulevard du 20 Mai'),
        step('arrive', ab + bc + bd, d),
      ],
    });
    final guide = VoiceGuide(view);
    guide.moved(pointAt(ab + bc - 200));
    expect(guide.next(), 'Dans 100 mètres, au rond-point, prends la deuxième sortie sur Boulevard du 20 Mai.');
    guide.moved(pointAt(ab + bc - 120));
    expect(guide.next(), 'Au rond-point, prends la deuxième sortie sur Boulevard du 20 Mai.',
        reason: 'the arrival is never joined to another manoeuvre: the page says it as it comes');
  });

  test('a turn then another within 120 m', () {
    final e = RidePoint(3.87, 11.5008);
    final view = GuideView.parse({
      'path': encodePath([a, b, e, c]),
      'steps': [
        step('depart', 0, a),
        step('turn', ab, b, side: 'right', street: 'Avenue Kennedy'),
        step('turn', ab + metresBetween(b, e), e, side: 'left', street: 'Rue Joseph Essono Balla'),
        step('arrive', ab + bc, c),
      ],
    });
    final guide = VoiceGuide(view);
    guide.moved(pointAt(ab - 50));
    expect(guide.next(), 'Tourne à droite sur Avenue Kennedy, puis tourne à gauche sur Rue Joseph Essono Balla.');
  });

  // Yaoundé, 18 December 2026 trial: after the meeting point the road came back along the same street, and the guide took
  // the car for already on its way back; the meeting point was never told.
  test('a road that comes back along the same street after the meeting point', () {
    const east = 3 / 111000, gps = 2 / 111000;
    final back = RidePoint(a.latitude, a.longitude + east), turn = RidePoint(b.latitude, b.longitude + east);
    final view = GuideView.parse({'path': encodePath([a, b, turn, back]), 'steps': [
      step('depart', 0, a),
      step('stop', ab, b, side: 'left'),
      step('arrive', ab + metresBetween(b, turn) + metresBetween(turn, back), back),
    ]});
    final guide = VoiceGuide(view), said = <String>[];
    for (var along = 0.0; along < ab - 30; along += 20) {
      expect(guide.moved(RidePoint(pointAt(along).latitude, a.longitude + gps)), isFalse);
      final words = along == 0 ? guide.first() : guide.next();
      if (words != null) said.add(words);
    }
    expect(said, [
      'Suis la route sur 1,1 kilomètre.',
      'Dans 600 mètres, ton point de rendez-vous est sur ta gauche.',
      'Dans 300 mètres, ton point de rendez-vous est sur ta gauche.',
    ]);
  });

  // Lille, 18 December 2026 trial: a turn first met 253 m away was said « Dans 250 mètres » twice, two seconds apart.
  test('a turn first met between 250 and 325 m away is said once before the turn itself', () {
    final view = GuideView.parse({'path': encodePath([a, b, c]), 'steps': [
      step('depart', 0, a),
      step('turn', ab, b, side: 'right', street: 'Avenue Kennedy'),
      step('arrive', ab + metresBetween(b, c), c, side: 'left'),
    ]});
    final guide = VoiceGuide(view), said = <String>[];
    for (final along in [ab - 253, ab - 235, ab - 217, ab - 199, ab - 181]) {
      guide.moved(pointAt(along));
      final words = guide.next();
      if (words != null) said.add(words);
    }
    expect(said, ['Dans 250 mètres, tourne à droite sur Avenue Kennedy.']);
  });

  test('a turn first met 340 m away: one notice, then the turn itself', () {
    final view = GuideView.parse({'path': encodePath([a, b, c]), 'steps': [
      step('depart', 0, a),
      step('turn', ab, b, side: 'left', street: 'Rue des Jardins'),
      step('arrive', ab + metresBetween(b, c), c, side: 'left'),
    ]});
    final guide = VoiceGuide(view), said = <String>[];
    for (var along = ab - 340; along <= ab; along += 18) {
      guide.moved(pointAt(along));
      final words = guide.next();
      if (words != null) said.add(words);
    }
    expect(said, ['Dans 300 mètres, tourne à gauche sur Rue des Jardins.', 'Tourne à gauche sur Rue des Jardins.']);
  });

  test('the car leaving the road: twice over 50 m, or once over 150 m', () {
    final guide = VoiceGuide(yaounde());
    expect(guide.moved(pointAt(300)), isFalse);
    final aside = RidePoint(pointAt(400).latitude, 11.50 + 70 / 111000);
    expect(guide.moved(aside), isFalse, reason: 'one position 70 m away may be the GPS');
    expect(guide.next(), isNull, reason: 'nothing said off the road');
    expect(guide.moved(aside), isFalse, reason: 'the same fix read twice counts once');
    expect(guide.moved(RidePoint(pointAt(410).latitude, aside.longitude)), isTrue);
    expect(guide.moved(pointAt(420)), isFalse, reason: 'back on the road');
    expect(guide.moved(RidePoint(pointAt(450).latitude, 11.50 + 200 / 111000)), isTrue);
  });

  test('distances as they are said', () {
    expect(guideDistance(7), '10 mètres');
    expect(guideDistance(44), '40 mètres');
    expect(guideDistance(162), '150 mètres');
    expect(guideDistance(449), '400 mètres');
    expect(guideDistance(960), '1 kilomètre');
    expect(guideDistance(1540), '1,5 kilomètre');
    expect(guideDistance(12300), '12,3 kilomètres');
    expect(guideDistance(3000), '3 kilomètres');
    appLanguage.value = AppLanguage.en;
    expect(guideDistance(1540), '1.5 kilometres');
    expect(guideDistance(250), '250 metres');
  });

  test('every manoeuvre has words in both languages, the street only where it helps', () {
    const here = RidePoint(3.87, 11.5);
    GuideStep s(String kind, {String? side, int? exit, String? street = 'Rue Foch'}) => GuideStep(kind, side, exit, street, here, 0);
    expect(guideAction(s('sharp', side: 'left')), 'tourne fortement à gauche sur Rue Foch');
    expect(guideAction(s('uturn')), 'fais demi-tour');
    expect(guideAction(s('roundabout', exit: 11)), 'au rond-point, prends la 11e sortie sur Rue Foch');
    expect(guideAction(s('roundabout')), 'au rond-point, continue sur Rue Foch');
    expect(guideAction(s('keep', street: null)), 'continue tout droit');
    expect(guideAction(s('stop', side: 'right')), 'ton point de rendez-vous est sur ta droite');
    appLanguage.value = AppLanguage.en;
    for (final kind in GuideView.kinds) {
      for (final side in [null, 'left', 'right', 'straight']) {
        final words = guideAction(s(kind, side: side, exit: 3));
        expect(RegExp('[àâçéèêëîïôûùü’]').hasMatch(words.replaceAll('Rue Foch', '')), isFalse, reason: '$kind $side: $words');
      }
    }
    expect(guideAction(s('roundabout', exit: 3)), 'at the roundabout, take the third exit onto Rue Foch');
  });

  test('the answer of the server is read strictly', () {
    final view = yaounde();
    expect(view.empty, isFalse);
    expect(view.steps.map((s) => s.kind), ['depart', 'turn', 'arrive']);
    expect(view.steps[1].toString(), 'GuideStep[REDACTED]');
    expect(GuideView.parse({'path': null, 'metres': null, 'seconds': null, 'steps': []}).empty, isTrue);
    // A manoeuvre of a newer server is left out, an odd side or exit forgotten, a long street name cut.
    final odd = GuideView.parse({'path': encodePath([a, b]), 'steps': [
      step('teleport', 5, a),
      {...step('roundabout', 10, a, exit: 40, street: 'R' * 120), 'side': 'up'},
    ]});
    expect(odd.steps.single.exit, isNull);
    expect(odd.steps.single.side, isNull);
    expect(odd.steps.single.street!.length, 80);
    for (final bad in <Object?>[
      null, [], {'steps': null}, {'path': 5, 'steps': []}, {'metres': -1, 'steps': []}, {'steps': ['turn']},
      {'steps': [step('turn', 10, a)..['along'] = -3]}, {'steps': [step('turn', 10, a)..['at'] = null]},
      {'path': 'x' * 20001, 'steps': []}, {'steps': List.filled(1001, step('turn', 1, a))},
    ]) {
      expect(() => GuideView.parse(bad), throwsA(isA<PhotoProblem>()), reason: '$bad');
    }
  });
}
