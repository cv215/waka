import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/app_variant.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/features/home/presentation/home_shell.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/driver_access_models.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/rides/data/driving_road.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart' show RidePath;
import 'package:waka_mobile/features/rides/presentation/driver_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/road_reports.dart';

import 'driver_document_test.dart' as fixture;
import 'driver_ride_test.dart' show RoadFixture, typeBoardingCode;
import 'driver_voice_test.dart' show arrival, corner, encode, start;
import 'voyages_page_test.dart' show departure, iso, settle;

/// The founder, 15 December 2026: « pendant la course le chauffeur ne passe pas en mode navigation comme sur google map ».
/// While he follows the road, the screen is for driving: the map and one low bar.
const rideId = '11111111-2222-4333-8444-555555555555', _second = '61111111-2222-4333-8444-555555555555';

/// A client to fetch at [corner] (about 1.1 km north), then to set down at [arrival] (about 1.1 km east).
class DrivingFixture extends RoadFixture implements DriverAccessGateway {
  DrivingFixture(super.session) { offers = 0; }
  DateTime? holdUntil;

  @override
  Map<String, Object?> driverRide(String id) => {...super.driverRide(id), 'pickup': corner.toJson(), 'dropoff': arrival.toJson(),
    if ((states[id] ?? rideState) == 'awaiting_payment' && holdUntil != null) 'holdExpiresAt': iso(holdUntil!)};

  @override
  Future<DriverPresenceView> setPresence(LoginSession s, String c, bool online, RidePoint? at, {RidePoint? destination}) async {
    final going = [for (final id in accepted) if (activeRideStates.contains(states[id] ?? rideState)) id];
    return DriverPresenceView.parse({'online': online, 'positionAt': online ? iso(departure) : null, 'destination': null,
      'route': null, 'plan': online && going.isNotEmpty ? encode(const [start, corner, arrival]) : null,
      'stops': [if (online) for (final id in going) ...[
        if ((states[id] ?? rideState) != 'boarded') {'kind': 'pickup', 'reservationId': id, 'point': corner.toJson()},
        {'kind': 'dropoff', 'reservationId': id, 'point': arrival.toJson()},
      ]]});
  }

  @override
  Future<DriverAccessView> driverAccess(LoginSession s, String client) async => DriverAccessView.parse({'access': 'active',
    'basis': 'paid_period', 'applicationId': rideId, 'category': 'private', 'admissionState': 'approved', 'reasons': <Object?>[],
    'documentsToRenew': <Object?>[], 'trial': null, 'serverTime': iso(departure), 'withdrawal': null});
}

RidePoint _gps = start;
final _opened = <Uri>[];
final _spoken = <String>[];

Widget _map(BuildContext context, RidePoint? a, RidePoint? b, void Function(RidePoint) onTap,
        {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow = false, double? heading,
        String? carColour, List<RidePoint>? prospects, void Function(RidePoint)? onCentre}) =>
    ColoredBox(color: const Color(0xFF2B2D33), child: Text(follow ? 'suivi' : 'carte', style: const TextStyle(fontSize: 10)));

Future<DrivingFixture> _open(WidgetTester tester, {Size size = const Size(390, 844), double text = 1, String state = 'confirmed',
    void Function(DrivingFixture)? before, Widget Function(Widget page, LoginFlow login)? inside, bool told = false}) async {
  _gps = start;
  _opened.clear();
  _spoken.clear();
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final (login, server) = (await tester.runAsync(() async {
    final session = fixture.grant(), store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final server = DrivingFixture(session)..accepted.add(rideId)..rideState = state;
    before?.call(server);
    final login = LoginFlow(server, store);
    await login.initialize();
    return (login, server);
  }))!;
  final page = DriverRidePage(login: login, title: '', mapBuilder: _map, readPosition: () async => _gps, newRideAlert: () => true,
      voice: (sentence) { _spoken.add(sentence); return true; }, openLink: (link) async { _opened.add(link); return true; }, pollEvery: null, presenceEvery: null, followEvery: null);
  await tester.pumpWidget(MaterialApp(home: inside?.call(page, login) ?? page));
  await settle(tester);
  if (told) return server;
  await tester.pump(const Duration(seconds: 6)); // the short line « Tu es arrivé » and the like are gone
  await settle(tester);
  return server;
}

final _open1 = find.byTooltip('Ouvrir le panneau de conduite');

/// On screen, large enough for a thumb, and the one a touch at its middle reaches.
void _reachable(WidgetTester tester, Finder finder, String name) {
  expect(finder, findsOneWidget, reason: name);
  final box = tester.getRect(finder), screen = Offset.zero & tester.view.physicalSize;
  expect(box.width, greaterThanOrEqualTo(48), reason: '$name $box');
  expect(box.height, greaterThanOrEqualTo(47.999), reason: '$name $box'); // 48, less the rounding of a scrolled card
  expect(screen.contains(box.topLeft) && screen.contains(box.bottomRight - const Offset(1, 1)), isTrue, reason: '$name $box in $screen');
  expect(finder.hitTestable(), findsOneWidget, reason: '$name is covered');
}

Finder _button(String label) => find.ancestor(of: find.text(label), matching: find.bySubtype<ButtonStyleButton>()).first;

void main() {
  test('la route qui reste, le sens de la route et les minutes se calculent sur le téléphone', () {
    final road = DrivingRoad(const [start, corner, arrival]);
    expect(road.leftTo(arrival), isNull, reason: 'before the first position');
    road.moved(RidePoint((start.latitude + corner.latitude) / 2, start.longitude));
    final half = metresBetween(start, corner) / 2;
    expect(road.leftTo(corner), closeTo(half, 3));
    expect(road.leftTo(arrival), closeTo(half + metresBetween(corner, arrival), 5));
    expect(road.leftTo(const RidePoint(3.9, 11.6)), isNull, reason: 'the road does not go there');
    expect(road.ahead(), closeTo(0, 0.5), reason: 'north');
    road.moved(corner);
    expect(road.ahead(), closeTo(90, 1), reason: 'the map looks into the turn');
    road.moved(arrival);
    expect(road.leftTo(arrival), closeTo(0, 3));
    expect(road.ahead(), closeTo(90, 1), reason: 'at the very end too');
    road.moved(const RidePoint(3.85, 11.54));
    expect(road.offRoad, isTrue);
    expect(road.leftTo(arrival), isNull);
    expect(road.ahead(), isNull);
    // The server's own town speed, 25 km/h.
    expect(townTime(2500).inSeconds, 360);
    expect(townMetres(start, corner), closeTo(half * 2 * 1.3, 1));
  });

  test('la carte suit la route, sauf s’il roule vraiment ailleurs', () {
    expect(drivingHeading(road: 90, driven: 120), 90);
    expect(drivingHeading(road: 350, driven: 20), 350, reason: 'through north');
    expect(drivingHeading(road: 90, driven: 270), 270, reason: 'he turned back');
    expect(drivingHeading(road: null, driven: 45), 45);
    expect(drivingHeading(road: 45, driven: null), 45);
  });

  // Google's terms (3.2.3) forbid a voice to read its turns, and the founder gave them up (15 December 2026); since
  // 20 December 2026 no other app is offered either (« faut enlever l'option google map et l'option waze que ma map »).
  testWidgets('en suivi, aucun virage écrit ni dit, et ni Google Maps ni Waze : la carte Ouimoon seule', (tester) async {
    await _open(tester);
    for (final latitude in [3.8677, 3.8697, 3.8700]) {
      _gps = RidePoint(latitude, 11.52);
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);
    }
    expect(find.textContaining(RegExp('ourne à|rond-point|Continue tout droit')), findsNothing);
    expect(_spoken.where((s) => !s.startsWith('Tu es arrivé')), isEmpty);
    expect(find.textContaining(RegExp('Google Maps|Waze')), findsNothing);
    await tester.tap(find.text('Awa'));
    await settle(tester);
    expect(find.textContaining(RegExp('Google Maps|Waze')), findsNothing, reason: 'nor in the open panel');
    expect(_opened, isEmpty, reason: 'no other maps app is ever opened');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('en suivi, une barre basse : minutes, kilomètres, heure d’arrivée, prochain arrêt ; le panneau est rangé', (tester) async {
    await _open(tester);
    expect(find.text('suivi'), findsOneWidget);
    // About 1.1 km at the server's own town speed (25 km/h).
    expect(find.text('3 min'), findsOneWidget);
    expect(find.textContaining('1,1 km'), findsWidgets);
    final at = TimeOfDay.fromDateTime(DateTime.now().add(const Duration(seconds: 161)));
    expect(find.textContaining(RegExp('${at.hour}:|${at.hour.toString().padLeft(2, '0')}:')), findsOneWidget, reason: 'the arrival time');
    expect(find.text('Awa'), findsOneWidget, reason: 'the next stop');
    expect(find.text('Arrêter le guidage'), findsNothing, reason: 'the whole panel is put away');
    expect(find.text('Position envoyée à'), findsNothing);
    final bar = tester.getRect(find.byKey(const Key('barre-conduite')));
    expect(bar.height, lessThan(844 * 0.2), reason: 'the map keeps the screen: $bar');
    expect(bar.bottom, 844);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('toucher la barre ouvre tout le panneau, « Réduire » et le retour du téléphone le rangent, un glissement aussi', (tester) async {
    await _open(tester);
    await tester.tap(find.text('Awa'));
    await settle(tester);
    for (final label in ['Arrêter le guidage', 'Aller chercher Awa', 'Je suis arrivé au départ']) {
      await tester.ensureVisible(find.text(label).first);
      expect(find.text(label), findsWidgets, reason: label);
    }
    await tester.tap(find.byTooltip('Réduire le panneau de conduite'));
    await settle(tester);
    expect(find.text('Arrêter le guidage'), findsNothing);
    await tester.fling(find.text('Awa'), const Offset(0, -120), 800);
    await settle(tester);
    expect(find.text('Arrêter le guidage'), findsOneWidget, reason: 'dragged up');
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('Arrêter le guidage'), findsNothing, reason: 'the back button of the phone closes the panel first');
    expect(find.text('suivi'), findsOneWidget);
    await tester.tap(find.byTooltip('Arrêter le guidage'));
    await settle(tester);
    expect(find.text('carte'), findsOneWidget, reason: 'out of navigation in one touch');
    expect(find.text('Démarrer le trajet'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (size, text) in const [(Size(320, 568), 1.0), (Size(320, 568), 2.0), (Size(390, 844), 1.0), (Size(390, 844), 2.0),
      (Size(844, 390), 1.0), (Size(844, 390), 1.6), (Size(568, 320), 1.0)]) {
    testWidgets('sans ouvrir le panneau, tout ce qui sert au volant est sous le pouce : $size, texte ×$text', (tester) async {
      await _open(tester, size: size, text: text);
      _reachable(tester, find.byKey(const Key('urgence')), 'Urgence');
      _reachable(tester, find.byType(RoadReportButton), 'signalement');
      _reachable(tester, find.byTooltip('Arrêter le guidage'), 'sortie du suivi');
      _reachable(tester, _open1, 'panneau');
      _reachable(tester, _button('Je suis arrivé au départ'), 'arrivé');
      // Nothing over the way ahead: the middle of the map is free.
      final free = find.text('suivi');
      expect(free, findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(_open1);
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'the open panel fits too');
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('le panneau ouvert sur un petit écran, « Urgence » reste joignable et aucune autre carte n’est proposée', (tester) async {
    await _open(tester, size: const Size(390, 568));
    await tester.tap(_open1);
    await settle(tester);
    _reachable(tester, find.byKey(const Key('urgence')), 'Urgence');
    expect(find.textContaining(RegExp('Google Maps|Waze')), findsNothing);
    await tester.tap(find.byTooltip('Réduire le panneau de conduite'));
    await settle(tester);
    expect(find.textContaining(RegExp('Google Maps|Waze')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('l’action du moment suit la course : arrivé, faire monter, terminer', (tester) async {
    final server = await _open(tester);
    await tester.tap(_button('Je suis arrivé au départ'));
    await settle(tester);
    expect(server.driverCalls, contains('action:arrive:-'));
    expect(find.text('Au point de départ'), findsOneWidget);
    expect(_button('Scanner le QR code'), findsOneWidget);
    // Without the QR code: the six digits at once, over the map.
    await tester.tap(_button('Code'));
    await settle(tester);
    await typeBoardingCode(tester, '048213');
    expect(server.driverCalls, contains('action:board:048213'));
    expect(find.text('Arrêter le guidage'), findsNothing, reason: 'the client is in: back to the road');
    expect(find.text('Arrivée'), findsOneWidget, reason: 'the next stop');
    expect(find.textContaining('2,2 km'), findsOneWidget);
    await tester.tap(_button('Terminer la course'));
    await settle(tester);
    expect(server.driverCalls, contains('action:finish:-'));
    expect(find.text('carte'), findsOneWidget, reason: 'no one left to drive: the usual screen comes back');
    expect(find.textContaining('Course terminée'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('l’attente du paiement et une course annulée se voient sans ouvrir le panneau', (tester) async {
    final server = await _open(tester, state: 'awaiting_payment',
        before: (s) => s.holdUntil = DateTime.now().toUtc().add(const Duration(minutes: 2, seconds: 30)));
    expect(find.text('Attends que ton client ait payé'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^2:\d\d$')), findsOneWidget, reason: 'the time left stands apart from the words');
    expect(find.text('Je suis arrivé au départ'), findsNothing, reason: 'not before payment');
    server.accepted.add(_second);
    server.states[rideId] = 'boarded';
    server.states[_second] = 'confirmed';
    await tester.tap(_open1);
    await settle(tester);
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    server.states[_second] = 'cancelled_by_client';
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    await tester.tap(find.byTooltip('Réduire le panneau de conduite'));
    await settle(tester);
    expect(find.text('Le client a annulé la course.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  // Seen on the demo, 29 December 2026: the client pays and the driver, already in navigation, read it nowhere.
  for (final size in const [Size(390, 844), Size(320, 568)]) {
    testWidgets('le client a payé : la part en attente se lit en conduisant, ${size.width.toInt()}×${size.height.toInt()}', (tester) async {
      final server = await _open(tester, size: size, state: 'awaiting_payment',
          before: (s) => s.holdUntil = DateTime.now().toUtc().add(const Duration(minutes: 2, seconds: 30)));
      expect(find.textContaining('en attente de versement'), findsNothing, reason: 'not paid yet');
      server.states[rideId] = 'confirmed';
      await tester.tap(_open1);
      await settle(tester);
      await tester.tap(find.byTooltip('Actualiser'));
      await settle(tester);
      await tester.tap(find.byTooltip('Réduire le panneau de conduite'));
      await settle(tester);
      expect(find.text('Payé\u00a0: 333\u00a0F en attente de versement'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(_button('Je suis arrivé au départ').hitTestable(), findsOneWidget);
      final high = tester.getSize(find.byKey(const Key('barre-conduite'))).height;
      await tester.pump(const Duration(seconds: 13));
      await settle(tester);
      expect(find.text('Payé\u00a0: 333\u00a0F en attente de versement'), findsNothing, reason: 'said, then the road again');
      expect(tester.getSize(find.byKey(const Key('barre-conduite'))).height, lessThan(high));
      await tester.pumpWidget(const SizedBox());
    });
  }

  // Seen on the demo, 15 December 2026: « Tu es arrivé (…) Tu peux terminer la course. » lay on « Terminer la course » for
  // five seconds, and his touch was lost.
  for (final (size, text) in const [(Size(320, 568), 1.0), (Size(320, 568), 1.6), (Size(390, 844), 1.0), (Size(844, 390), 1.0),
      (Size(800, 360), 1.0)]) {
    testWidgets('arrivé chez le client, le message ne cache ni l’action, ni « Urgence », ni le signalement : $size, texte ×$text', (tester) async {
      final server = await _open(tester, size: size, text: text, before: (_) => _gps = corner, told: true);
      final message = find.textContaining('Tu es arrivé au point de rendez-vous');
      expect(message, findsOneWidget, reason: 'the message is on screen');
      expect((Offset.zero & size).contains(tester.getRect(message).topLeft), isTrue);
      expect((Offset.zero & size).contains(tester.getRect(message).bottomRight), isTrue);
      _reachable(tester, _button('Je suis arrivé au départ'), 'arrivé');
      _reachable(tester, find.byKey(const Key('urgence')), 'urgence');
      _reachable(tester, find.byType(RoadReportButton), 'signalement');
      await tester.tap(_button('Je suis arrivé au départ'));
      await settle(tester);
      expect(server.states[rideId], 'driver_arrived');
      await tester.pump(const Duration(seconds: 6));
      expect(message, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final (size, text) in const [(Size(320, 568), 1.0), (Size(320, 568), 1.6), (Size(390, 844), 1.0), (Size(390, 844), 2.0),
      (Size(844, 390), 1.0), (Size(568, 320), 1.0)]) {
    testWidgets('en route, une nouvelle course garde sa carte et ses boutons : $size, texte ×$text', (tester) async {
      // He drives towards his own direction and may receive clients on his way (R15).
      final server = await _open(tester, text: text, before: (s) => s.accepted.clear());
      await tester.enterText(find.widgetWithText(TextField, 'Où vas-tu\u00a0? (facultatif)'), 'Bast');
      await tester.pump(const Duration(milliseconds: 450));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await settle(tester);
      await tester.ensureVisible(find.widgetWithText(ListTile, 'Bastos'));
      await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
      await settle(tester);
      await tester.ensureVisible(find.byKey(const Key('en-ligne')));
      await tester.tap(find.byKey(const Key('en-ligne')));
      await settle(tester);
      await tester.ensureVisible(find.text('Démarrer le trajet'));
      await tester.tap(find.text('Démarrer le trajet'));
      await settle(tester);
      server.offers = 1;
      await tester.tap(_open1);
      await settle(tester);
      await tester.ensureVisible(find.byTooltip('Actualiser'));
      await tester.tap(find.byTooltip('Actualiser'));
      await settle(tester);
      await tester.tap(find.byTooltip('Réduire le panneau de conduite'));
      tester.view.physicalSize = size;
      await settle(tester);
      expect(find.byKey(const Key('proposition-fixe')), findsOneWidget);
      _reachable(tester, _button('Accepter'), 'Accepter');
      _reachable(tester, _button('Refuser'), 'Refuser');
      _reachable(tester, find.byType(RoadReportButton), 'signalement');
      expect(tester.takeException(), isNull);
      await tester.tap(_button('Accepter'));
      await settle(tester);
      expect(server.driverCalls, contains('answer:true'));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('plein écran : les onglets et le choix Client | Chauffeur s’effacent en suivi, et reviennent après', (tester) async {
    appVariant = AppVariant.driver;
    addTearDown(() => appVariant = AppVariant.combined);
    await _open(tester, inside: (page, login) => HomeShell(login: login, course: const Text('client'), voyages: const Text('voyages'),
        driver: page, readPosition: () async => null));
    expect(find.text('suivi'), findsOneWidget);
    expect(find.byType(FloatingTabs), findsNothing);
    expect(tester.getRect(find.byKey(const Key('barre-conduite'))).bottom, 844);
    await tester.tap(find.byTooltip('Arrêter le guidage'));
    await settle(tester);
    expect(find.byType(FloatingTabs), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('en anglais aussi', (tester) async {
    appLanguage.value = AppLanguage.en;
    addTearDown(() => appLanguage.value = AppLanguage.fr);
    await _open(tester);
    expect(find.byTooltip('Open the driving panel'), findsOneWidget);
    expect(find.byTooltip('Stop guidance'), findsOneWidget);
    expect(find.textContaining('1.1 km'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });
}
