import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/core/presentation/preference_store.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_gateways.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/rides/data/guide_models.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart' show RidePath;
import 'package:waka_mobile/features/rides/presentation/driver_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/road_reports.dart' show metresBetween;

import 'driver_document_test.dart' as fixture;
import 'driver_ride_test.dart' show DriverFixture;
import 'voice_guide_test.dart' show encodePath, step;
import 'voyages_page_test.dart' show settle;

const _ride = '71111111-2222-4333-8444-555555555555';
/// Where the driver starts, and his client's meeting point (the fixture's pickup), in Yaoundé.
const start = RidePoint(3.8601, 11.5202), pickup = RidePoint(3.8667, 11.5167);

/// K69: the server of the voice guide, as our own engine answers: north up to the client's street, a left turn onto
/// Avenue Foch, then the meeting point on the right.
class GuideFixture extends DriverFixture implements DriverGuideGateway {
  GuideFixture(super.session);
  final asked = <RidePoint>[];
  PhotoFailure? fails;
  /// The road goes on past the client's door: a right turn there, the end of the road 55 m farther (Lille trial).
  bool goesPast = false;

  @override
  Future<GuideView> driverGuide(LoginSession session, String client, String rideId, RidePoint from) async {
    asked.add(from);
    if (fails != null) throw PhotoProblem(fails!);
    final corner = RidePoint(pickup.latitude, from.longitude);
    final first = metresBetween(from, corner), all = first + metresBetween(corner, pickup);
    if (goesPast) {
      final beyond = RidePoint(pickup.latitude, pickup.longitude - 0.0005);
      return GuideView.parse({'path': encodePath([from, corner, pickup, beyond]), 'metres': all.round() + 55, 'seconds': 200, 'steps': [
        step('depart', 0, from),
        step('turn', first, corner, side: 'left', street: 'Avenue Foch'),
        step('turn', all, pickup, side: 'right', street: 'Rue Joseph Essono'),
        step('stop', all + metresBetween(pickup, beyond), beyond, side: 'right'),
      ]});
    }
    return GuideView.parse({'path': encodePath([from, corner, pickup]), 'metres': all.round(), 'seconds': 200, 'steps': [
      step('depart', 0, from),
      step('turn', first, corner, side: 'left', street: 'Avenue Foch'),
      step('stop', all, pickup, side: 'right'),
    ]});
  }
}

RidePoint _gps = start;
final _spoken = <String>[];
var _now = DateTime(2026, 12, 18, 10);

/// What the map was last asked to draw: its lines and which way it looks.
List<RidePath> _paths = const [];
double? _heading;

Widget _map(BuildContext context, RidePoint? a, RidePoint? b, void Function(RidePoint) onTap,
        {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow = false, double? heading,
        String? carColour, List<RidePoint>? prospects, void Function(RidePoint)? onCentre}) {
  _paths = paths ?? const [];
  _heading = heading;
  return ColoredBox(color: Colors.green, child: Text(follow ? 'suivi' : 'carte'));
}

RidePath? _line(String name) => _paths.where((p) => p.name == name).firstOrNull;

/// The driver's screen during a paid ride: navigation starts by itself, the guide asks for its road.
Future<GuideFixture> _open(WidgetTester tester, {void Function(GuideFixture)? before, String saved = 'on', Size size = const Size(390, 844)}) async {
  _gps = start;
  _spoken.clear();
  _paths = const [];
  _heading = null;
  _now = DateTime(2026, 12, 18, 10);
  FlutterSecureStorage.setMockInitialValues({'waka_voice_guide': saved}); // the phone's own store, played here
  voiceGuideClock = () => _now;
  addTearDown(() => voiceGuideClock = DateTime.now);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final (login, server) = (await tester.runAsync(() async {
    final session = fixture.grant(), store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final server = GuideFixture(session)
      ..accepted.add(_ride)
      ..rideState = 'confirmed';
    before?.call(server);
    final login = LoginFlow(server, store);
    await login.initialize();
    return (login, server);
  }))!;
  await tester.pumpWidget(MaterialApp(home: DriverRidePage(login: login, mapBuilder: _map, readPosition: () async => _gps,
      newRideAlert: () => true, voice: (sentence) { _spoken.add(sentence); return true; }, pollEvery: null, presenceEvery: null)));
  await settle(tester);
  await _wait(tester);
  return server;
}

/// The car's position is read every two seconds while driving.
Future<void> _wait(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 2));
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
  await tester.pump();
  await tester.pump();
}

Future<void> _driveTo(WidgetTester tester, double latitude, double longitude) async {
  _gps = RidePoint(latitude, longitude);
  _now = _now.add(const Duration(seconds: 2));
  await _wait(tester);
}

/// Up the street, the left turn, then along Avenue Foch to Awa.
Future<void> _driveToClient(WidgetTester tester) async {
  for (final latitude in [3.8612, 3.8616, 3.8645, 3.8662]) {
    await _driveTo(tester, latitude, 11.5202);
  }
  for (final longitude in [11.5191, 11.5170, 11.5167]) {
    await _driveTo(tester, 3.8667, longitude);
  }
}

void main() {
  testWidgets('guide vocal : chaque manœuvre dite à l’avance puis au moment, silencieux au rendez-vous', (tester) async {
    final server = await _open(tester);
    expect(find.text('suivi'), findsOneWidget, reason: 'navigation started by itself');
    expect(server.asked, [start], reason: 'one road asked, from the car');
    await _driveToClient(tester);
    expect(_spoken, [
      'Suis la route sur 700 mètres.',
      'Dans 600 mètres, tourne à gauche sur Avenue Foch.',
      'Dans 250 mètres, tourne à gauche sur Avenue Foch.',
      'Tourne à gauche sur Avenue Foch.',
      'Dans 250 mètres, ton point de rendez-vous est sur ta droite.',
    ], reason: 'at the meeting point itself the page says it, with the client’s first name');
    expect(find.text('Tu es arrivé au point de rendez-vous d’Awa.'), findsOneWidget);
    expect(find.byKey(const Key('manoeuvre-guide')), findsNothing, reason: 'arrived: no « Dans 50 mètres » left on screen (Yaoundé trial)');
    expect(server.asked, hasLength(1), reason: 'the car stayed on the road: nothing asked again');
    // Founder, 19 December 2026: « enlève aussi Waze et Google Maps, ils doivent rester sur mon app ».
    expect(find.text('Google Maps'), findsNothing);
    expect(find.text('Waze'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  // Lille, 18 December 2026 trial: « Tourne à droite sur Cour Tirlemont » came just after « Tu es arrivé à la destination ».
  testWidgets('une fois « Tu es arrivé » dit par la page, le guide se tait même si sa route continue', (tester) async {
    await _open(tester, before: (server) => server.goesPast = true);
    await _driveToClient(tester);
    await _driveTo(tester, 3.8667, 11.5164);
    expect(find.text('Tu es arrivé au point de rendez-vous d’Awa.'), findsOneWidget);
    expect(_spoken, contains('Dans 250 mètres, tourne à droite sur Rue Joseph Essono.'));
    expect(_spoken, isNot(contains('Tourne à droite sur Rue Joseph Essono.')));
    expect(find.byKey(const Key('manoeuvre-guide')), findsNothing,
        reason: 'arrived: no last turn left on screen either (Lille trial, « Dans 70 mètres, tourne à droite »)');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('en anglais, la même route', (tester) async {
    appLanguage.value = AppLanguage.en;
    addTearDown(() => appLanguage.value = AppLanguage.fr);
    await _open(tester);
    await _driveTo(tester, 3.8616, 11.5202);
    await _driveTo(tester, 3.8662, 11.5202);
    expect(_spoken, ['Follow the road for 700 metres.', 'In 600 metres, turn left onto Avenue Foch.', 'Turn left onto Avenue Foch.']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('la voiture quitte la route de plus de 50 m : un nouvel itinéraire depuis là où elle est', (tester) async {
    final server = await _open(tester);
    await _driveTo(tester, 3.8612, 11.5202);
    _now = _now.add(const Duration(seconds: 15));
    await _driveTo(tester, 3.8625, 11.5208);
    expect(server.asked, hasLength(1), reason: 'one position 66 m away may be the GPS');
    await _driveTo(tester, 3.8630, 11.5210);
    expect(server.asked, [start, const RidePoint(3.8630, 11.5210)]);
    expect(_spoken.last, 'Nouvel itinéraire. Dans 400 mètres, tourne à gauche sur Avenue Foch.');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('le bouton « Guide vocal » coupe et rallume, et le téléphone s’en souvient', (tester) async {
    final server = await _open(tester);
    final button = find.byKey(const Key('guide-vocal'));
    expect(button, findsOneWidget);
    expect(tester.getSemantics(button.first), matchesSemantics(isToggled: true, hasToggledState: true, label: 'Guide vocal',
        isButton: true, hasTapAction: true, isEnabled: true, hasEnabledState: true, isFocusable: true, hasFocusAction: true,
        tooltip: 'Couper le guide vocal'));
    expect(tester.getSize(button).height, greaterThanOrEqualTo(44));
    await tester.tap(button);
    await settle(tester);
    expect(await tester.runAsync(() => readPreference('waka_voice_guide')), 'off');
    _spoken.clear();
    _now = _now.add(const Duration(minutes: 1));
    await _driveTo(tester, 3.8616, 11.5202);
    await _driveTo(tester, 3.8662, 11.5202);
    expect(_spoken, isEmpty, reason: 'off: not a word, nothing asked');
    expect(server.asked, hasLength(1));
    await tester.tap(button);
    await settle(tester);
    await _wait(tester);
    expect(await tester.runAsync(() => readPreference('waka_voice_guide')), 'on');
    expect(_spoken.single, 'Guide vocal activé. Tourne à gauche sur Avenue Foch.');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('coupé la dernière fois : il reste coupé à la course suivante', (tester) async {
    final server = await _open(tester, saved: 'off');
    await _driveTo(tester, 3.8616, 11.5202);
    expect(server.asked, isEmpty);
    expect(_spoken, isEmpty);
    expect(tester.getSemantics(find.byKey(const Key('guide-vocal'))), isSemantics(hasToggledState: true, isToggled: false,
        label: 'Guide vocal', tooltip: 'Allumer le guide vocal'));
    expect(find.byIcon(Icons.voice_over_off), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  // Founder's rule (20 November 2026): well on the most phones, small, folded or lying down.
  for (final size in const [Size(280, 653), Size(320, 568), Size(430, 932), Size(844, 390)]) {
    testWidgets('bouton « Guide vocal » sur un écran ${size.width.toInt()}×${size.height.toInt()} : entier, touchable, rien ne déborde', (tester) async {
      await _open(tester, size: size);
      expect(tester.takeException(), isNull);
      final button = find.byKey(const Key('guide-vocal'));
      final box = tester.getRect(button);
      expect(box.height, greaterThanOrEqualTo(44));
      expect(box.left >= 0 && box.right <= size.width && box.top >= 0 && box.bottom <= size.height, isTrue, reason: '$box');
      expect(find.text('Google Maps'), findsNothing);
      expect(find.text('Waze'), findsNothing);
      // The manoeuvre over the map (19 December 2026): whole, and never over the buttons.
      final card = tester.getRect(find.byKey(const Key('manoeuvre-guide')));
      expect(card.left >= 0 && card.right <= size.width && card.top >= 0 && card.bottom <= size.height, isTrue, reason: '$card');
      expect(card.overlaps(box), isFalse, reason: '$card $box');
      expect(button.hitTestable(), findsOneWidget);
      await tester.tap(button);
      await settle(tester);
      expect(find.byIcon(Icons.voice_over_off), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('moteur indisponible : dit une fois à l’écran, rien à voix haute, il se relance seul 30 secondes plus tard', (tester) async {
    final server = await _open(tester, before: (s) => s.fails = PhotoFailure.unavailable);
    expect(find.text('Le guide vocal est indisponible pour le moment : il se relance tout seul.'), findsOneWidget);
    expect(_spoken, isEmpty);
    await _driveTo(tester, 3.8612, 11.5202);
    expect(server.asked, hasLength(1), reason: 'it rests 30 seconds before asking again');
    server.fails = null;
    _now = _now.add(const Duration(seconds: 31));
    await _driveTo(tester, 3.8616, 11.5202);
    expect(server.asked, hasLength(2));
    expect(_spoken.single, 'Dans 600 mètres, tourne à gauche sur Avenue Foch.');
    await tester.pumpWidget(const SizedBox());
  });

  // Founder, 19 December 2026: « passe tout sur MapLibre, d'abord sur la démo et commence le suivi vocal ».
  testWidgets('suivi vocal : la ligne bleue est la route dite, coupée derrière la voiture, et la carte regarde où elle va', (tester) async {
    await _open(tester);
    var blue = _line(RidePath.toClient)!;
    expect(metresBetween(blue.points.first, start), lessThan(5));
    expect(metresBetween(blue.points.last, pickup), lessThan(5));
    expect(blue.color, RidePath.blue);
    // North up the street.
    expect(_heading, closeTo(0, 1));
    await _driveTo(tester, 3.8645, 11.5202);
    blue = _line(RidePath.toClient)!;
    expect(metresBetween(blue.points.first, const RidePoint(3.8645, 11.5202)), lessThan(5));
    expect(blue.points.length, 3);
    // Past the corner, west along Avenue Foch.
    await _driveTo(tester, 3.8667, 11.5200);
    await _driveTo(tester, 3.8667, 11.5191);
    expect(_heading, closeTo(270, 2));
    expect(_line(RidePath.toClient)!.points.length, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('suivi vocal : la prochaine manœuvre à l’écran, sa flèche, sa distance et sa rue', (tester) async {
    await _open(tester);
    expect(find.byKey(const Key('manoeuvre-guide')), findsOneWidget);
    expect(find.text('Avenue Foch'), findsOneWidget);
    expect(find.byIcon(Icons.turn_left), findsOneWidget);
    expect(find.text('700 mètres'), findsOneWidget);
    expect(find.bySemanticsLabel('Dans 700 mètres, tourne à gauche sur Avenue Foch.'), findsOneWidget);
    await _driveTo(tester, 3.8667, 11.5191);
    // Then the meeting point: no street, what to look for.
    expect(find.text('Ton point de rendez-vous est sur ta droite'), findsOneWidget);
    expect(find.byIcon(Icons.person_pin_circle), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('guide coupé : ni bandeau ni ligne du guide, la ligne du serveur revient', (tester) async {
    await _open(tester);
    expect(_line(RidePath.toClient)!.points.length, 3);
    await tester.tap(find.byKey(const Key('guide-vocal')));
    await tester.pump();
    expect(find.byKey(const Key('manoeuvre-guide')), findsNothing);
    final blue = _line(RidePath.toClient);
    expect(blue == null || blue.points.length != 3 || metresBetween(blue.points[1], const RidePoint(3.8667, 11.5202)) > 5, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('hors de la route du guide : plus de bandeau tant qu’un nouvel itinéraire n’est pas là', (tester) async {
    final server = await _open(tester);
    server.fails = PhotoFailure.tooManyAttempts;
    await _driveTo(tester, 3.8612, 11.5230);
    await _driveTo(tester, 3.8616, 11.5232);
    expect(find.byKey(const Key('manoeuvre-guide')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  group('guidedPaths', () {
    const black = Colors.black, a = RidePoint(3.86, 11.52), b = RidePoint(3.87, 11.52), c = RidePoint(3.88, 11.52), d = RidePoint(3.89, 11.52);
    final nearby = RidePath.nearby([a, d]), possible = RidePath.client([c, d]);

    test('vers le client : la route du guide en bleu, la suite de la tournée du serveur en noir, l’ordre gardé', () {
      final served = [nearby, RidePath.approach([a, const RidePoint(3.865, 11.53), b]), RidePath.combined([b, c, d], black), possible];
      final out = guidedPaths(served, [a, const RidePoint(3.865, 11.52), b], b, toClient: true, black: black);
      expect(out.map((p) => p.name), ['nearby', RidePath.toClient, 'combine', 'client']);
      expect(out[1].points, [a, const RidePoint(3.865, 11.52), b]);
      expect(out[2].points, [b, c, d]);
    });

    test('client à bord : la route du guide puis la suite, en noir, d’un seul trait', () {
      final served = [RidePath.combined([a, const RidePoint(3.875, 11.53), c, d], black)];
      final out = guidedPaths(served, [a, b, c], c, toClient: false, black: black);
      expect(out.single.name, 'combine');
      expect(out.single.points, [a, b, c, d]);
    });

    test('sans tournée du serveur : la route du guide seule, au-dessus des lignes orange', () {
      final out = guidedPaths([nearby, possible], [a, b], b, toClient: true, black: black);
      expect(out.map((p) => p.name), ['nearby', RidePath.toClient, 'client']);
    });

    test('une tournée qui ne passe pas près du but : rien de la suite n’est inventé', () {
      final out = guidedPaths([RidePath.combined([c, d], black)], [a, b], b, toClient: true, black: black);
      expect(out.map((p) => p.name), [RidePath.toClient]);
    });

    test('moins de deux points : les lignes du serveur telles quelles', () {
      final served = [nearby];
      expect(guidedPaths(served, [a], b, toClient: true, black: black), same(served));
    });
  });
}
