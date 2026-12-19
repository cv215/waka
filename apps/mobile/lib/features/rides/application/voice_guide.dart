import 'dart:math' as math;

import '../../../core/presentation/language_choice.dart';
import '../../identity/data/ride_models.dart';
import '../data/driving_road.dart';
import '../data/guide_models.dart';

/// How near a manoeuvre is when it is told: from afar, nearby, now.
enum _Stage { none, far, near, now }

/// K69, the driver's voice guide (founder, 18 December 2026: « Oui, développe-le »). It follows the car along a road of our
/// own engine (OpenStreetMap, never Google: its terms forbid a voice to read its directions) and says each manoeuvre
/// three times at most: about 500 m before, about 200 m before, then as it comes. Worked out on the phone alone; it says
/// when the car left the road, and goes quiet at the arrival.
class VoiceGuide {
  VoiceGuide(this.view) : road = DrivingRoad(view.path!);

  final GuideView view;
  final DrivingRoad road;
  final Map<int, _Stage> _said = {};
  final Map<int, double> _saidAt = {};
  bool _arrived = false;
  int _offCount = 0;
  RidePoint? _last;

  /// The end of the road is reached: nothing more is said.
  bool get arrived => _arrived;

  static const farMetres = 600.0, nearMetres = 250.0, nowMetres = 60.0;
  /// Farther than this from the road on two positions in a row (or three times as far once), the car took another road.
  static const offRoadMetres = 50.0;

  /// The car is [here]; true when it left the road and a new one is needed.
  bool moved(RidePoint here) {
    // The same fix read twice (the map and the server ask for it apart) counts once.
    final last = _last;
    if (last == null || last.latitude != here.latitude || last.longitude != here.longitude) {
      _last = here;
      road.moved(here, firstPassage: true);
      _offCount = road.offBy > offRoadMetres ? _offCount + 1 : 0;
    }
    return _offCount >= 2 || road.offBy > offRoadMetres * 3;
  }

  /// The first words of a new road: its next manoeuvre whatever its distance, or how long to follow the road first.
  String? first() {
    final said = next();
    if (said != null) return said;
    final at = road.progress, i = at == null ? null : _nextStep(at);
    if (at == null || i == null || _arrived) return null;
    return tr('Suis la route sur {distance}.', {'distance': guideDistance(view.steps[i].along - at)});
  }

  /// What to say now, if anything.
  String? next() {
    final at = road.progress;
    if (at == null || _arrived || road.offBy > offRoadMetres) return null;
    if (at >= road.length - 25) {
      _arrived = true;
      return null;
    }
    final i = _nextStep(at);
    if (i == null) return null;
    final step = view.steps[i], left = math.max(0.0, step.along - at);
    // Lille, 18 December 2026 trial: a far notice reached 253 m away said « 250 mètres », and the near one the same two
    // seconds later. Under 325 m the far notice is the near one.
    final stage = left <= nowMetres ? _Stage.now : left <= nearMetres + 75 ? _Stage.near : left <= farMetres ? _Stage.far : _Stage.none;
    if (stage == _Stage.none || stage.index <= (_said[i] ?? _Stage.none).index) return null;
    _said[i] = stage;
    // Same trial: a far notice met 340 m away said « 300 mètres », and the near one again. One notice of a manoeuvre
    // ahead is enough until the car has gone 150 m more; the manoeuvre itself is always said.
    final before = _saidAt[i];
    _saidAt[i] = at;
    if (stage != _Stage.now && before != null && at - before < 150) return null;
    // The meeting point and the arrival as they come: the page already says « Tu es arrivé… » there.
    if (stage == _Stage.now && (step.kind == 'stop' || step.kind == 'arrive')) return null;
    if (stage != _Stage.now) return tr('Dans {distance}, {action}.', {'distance': guideDistance(left), 'action': guideAction(step)});
    // Two manoeuvres close together are said at once.
    final then = i + 1 < view.steps.length ? view.steps[i + 1] : null;
    if (then != null && then.kind != 'stop' && then.kind != 'arrive' && then.along - step.along <= 120) {
      _said[i + 1] = then.along - step.along <= nowMetres ? _Stage.now : _Stage.near;
      return _capital(tr('{action}, puis {then}.', {'action': guideAction(step), 'then': guideAction(then)}));
    }
    return _capital('${guideAction(step)}.');
  }

  /// The manoeuvre shown on the screen (founder, 19 December 2026: « commence le suivi vocal »): the next one ahead of
  /// the car and how many metres are left before it; null off the road, before the car is seen on it and once arrived.
  (GuideStep, double)? get upcoming {
    final at = road.progress;
    if (at == null || _arrived || road.offRoad || road.offBy > offRoadMetres) return null;
    final i = _nextStep(at);
    return i == null ? null : (view.steps[i], math.max(0.0, view.steps[i].along - at));
  }

  /// The next manoeuvre ahead of the car; one just reached still counts for a few metres.
  int? _nextStep(double at) {
    for (var i = 0; i < view.steps.length; i++) {
      final s = view.steps[i];
      if (s.kind == 'depart') continue;
      if (s.along > at - 8) return i;
    }
    return null;
  }

  static String _capital(String text) => text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);
}

/// A distance as it is said: tens of metres when near, then fifties, hundreds, and kilometres.
String guideDistance(double metres) {
  if (metres >= 950) {
    final km = (metres / 100).round() / 10;
    final text = decimalText(km, km == km.roundToDouble() ? 0 : 1);
    if (km == 1) return tr('1 kilomètre');
    return km < 2 ? tr('{n} kilomètre', {'n': text}) : tr('{n} kilomètres', {'n': text});
  }
  final rounded = metres >= 300 ? (metres / 100).round() * 100 : metres >= 100 ? (metres / 50).round() * 50 : math.max(10, (metres / 10).round() * 10);
  return tr('{n} mètres', {'n': rounded});
}

/// « la deuxième sortie »: in words up to the eighth, as a voice says them best.
String _ordinal(int n) => switch (n) {
  1 => tr('première'),
  2 => tr('deuxième'),
  3 => tr('troisième'),
  4 => tr('quatrième'),
  5 => tr('cinquième'),
  6 => tr('sixième'),
  7 => tr('septième'),
  8 => tr('huitième'),
  _ => tr('{n}e', {'n': n}),
};

/// What to do at [s], in the app's language, with the road's name when the map gives one.
String guideAction(GuideStep s) {
  final right = s.side == 'right', left = s.side == 'left';
  final action = switch (s.kind) {
    'turn' => right ? tr('tourne à droite') : tr('tourne à gauche'),
    'slight' => right ? tr('prends légèrement à droite') : tr('prends légèrement à gauche'),
    'sharp' => right ? tr('tourne fortement à droite') : tr('tourne fortement à gauche'),
    'uturn' => tr('fais demi-tour'),
    'keep' => right ? tr('reste à droite') : left ? tr('reste à gauche') : tr('continue tout droit'),
    'ramp' => right ? tr('prends la bretelle à droite') : left ? tr('prends la bretelle à gauche') : tr('prends la bretelle'),
    'exit' => right ? tr('prends la sortie à droite') : tr('prends la sortie à gauche'),
    'merge' => tr('insère-toi dans la circulation'),
    'roundabout' => s.exit == null ? tr('au rond-point, continue') : tr('au rond-point, prends la {nth} sortie', {'nth': _ordinal(s.exit!)}),
    'ferry' => tr('prends le bac'),
    'stop' => right ? tr('ton point de rendez-vous est sur ta droite')
        : left ? tr('ton point de rendez-vous est sur ta gauche') : tr('ton point de rendez-vous est devant toi'),
    'arrive' => right ? tr('l’arrivée est sur ta droite') : left ? tr('l’arrivée est sur ta gauche') : tr('l’arrivée est devant toi'),
    _ => tr('continue tout droit'),
  };
  final street = s.street;
  if (street == null || const {'stop', 'arrive', 'uturn', 'ferry'}.contains(s.kind)) return action;
  return tr('{action} sur {street}', {'action': action, 'street': street});
}
