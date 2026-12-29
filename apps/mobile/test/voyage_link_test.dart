import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/features/home/data/connection_zone.dart';
import 'package:waka_mobile/features/home/presentation/home_shell.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_request_models.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/voyages/data/voyage_route.dart';
import 'package:waka_mobile/features/voyages/presentation/voyages_page.dart';

import 'city_ride_test.dart' show RideFixture;
import 'driver_document_test.dart' as fixture;
import 'voyages_page_test.dart' show iso, settle;

/// Founder, 15 December 2026, on a ride refused as too long: « il faut un bouton de redirection pour la catégorie voyage
/// en plus de la proposition de liaison entre les deux villes concernées ».
const yaounde = RidePoint(3.8667, 11.5167), douala = RidePoint(4.0511, 9.7085), bafoussam = RidePoint(5.478, 10.418);
/// A village about 14 km from Dschang, and a point on the road at the gate of Dschang: the founder's own capture.
const fombap = RidePoint(5.3231, 10.0808), santchouRoad = RidePoint(5.362, 10.022);
/// Far from every town of the list.
const deepEast = RidePoint(3.0, 15.0);

/// Tomorrow at 06:00 on this phone, whatever the day the test runs.
final tomorrow = () { final n = DateTime.now(); return DateTime(n.year, n.month, n.day + 1, 6); }();

Map<String, Object?> voyage(List<String> places, {int free = 3, int price = 5000, DateTime? at}) => {
  'voyageId': randomLoginId(), 'category': 'private', 'seats': 4, 'state': 'published',
  'stops': [for (final (i, place) in places.indexed) {'place': place, 'plannedAt': iso((at ?? tomorrow).add(Duration(hours: 2 * i)))}],
  'prices': {for (var a = 0; a < places.length; a++) for (var b = a + 1; b < places.length; b++) '$a-$b': price + 100 * a + b},
  'availableSeats': {for (var a = 0; a < places.length; a++) for (var b = a + 1; b < places.length; b++) '$a-$b': free},
  'createdAt': iso(tomorrow.subtract(const Duration(days: 2))), 'idempotentReplay': false, 'driverFirstName': 'Paul', 'vehicle': 'Toyota Hiace',
};
List<VoyageView> views(List<Map<String, Object?>> list) => VoyageView.parseList(list);

class LinkFixture extends RideFixture implements VoyageRequestGateway {
  LinkFixture(super.session);
  List<Map<String, Object?>> departures = [];
  bool listLost = false;
  int reads = 0;
  @override
  Future<List<VoyageView>> upcomingVoyages(LoginSession s, String c) async {
    reads++;
    if (listLost) throw const PhotoProblem(PhotoFailure.uncertain);
    return VoyageView.parseList(departures);
  }
  @override
  Future<VoyageRequestView> requestVoyage(LoginSession s, String c, String key, String from, String to, DateTime day, int seats) =>
      throw UnimplementedError();
  @override
  Future<List<VoyageRequestView>> myVoyageRequests(LoginSession s, String c) async => const [];
  @override
  Future<VoyageRequestView> cancelVoyageRequest(LoginSession s, String c, String id) => throw UnimplementedError();
}

void Function(RidePoint)? _centre;
Widget _map(BuildContext context, RidePoint? origin, RidePoint? destination, void Function(RidePoint) onTap,
        {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow = false, double? heading,
        String? carColour, List<RidePoint>? prospects, void Function(RidePoint)? onCentre}) {
  _centre = onCentre;
  return const ColoredBox(color: Colors.black);
}

/// The home as a client has it (the real Course and Voyages tabs), then a ride from [from] to [to].
Future<LinkFixture> _ride(WidgetTester tester, RidePoint from, RidePoint to, {void Function(LinkFixture)? before,
    Size size = const Size(390, 844), bool farAway = true}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (login, gateway) = (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = LinkFixture(session)..access = 'none'..farAway = farAway;
    before?.call(gateway);
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
  addTearDown(login.dispose);
  addTearDown(() => tester.pumpWidget(const SizedBox()));
  await tester.pumpWidget(MaterialApp(home: _Home(login: login, from: from)));
  await settle(tester);
  await tester.tap(find.text('Où vas-tu\u00a0?'));
  await settle(tester);
  await tester.tap(find.text('Choisir sur la carte'));
  await settle(tester);
  _centre!(to);
  await tester.tap(find.text('Confirmer la destination'));
  await settle(tester);
  return gateway;
}

class _Home extends StatelessWidget {
  const _Home({required this.login, required this.from});
  final LoginFlow login;
  final RidePoint from;
  @override
  Widget build(BuildContext context) => HomeShell(login: login, mapBuilder: _map, readPosition: () async => from);
}

String _searched(WidgetTester tester, String hint) =>
    tester.widget<TextField>(find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == hint, skipOffstage: false)).controller!.text;
Finder get _open => find.widgetWithText(FilledButton, 'Voir les voyages');

/// The link to the voyages (« Yaoundé → Douala »); the line of the trip above the prices has an arrow too.
final _link = find.descendant(of: find.byType(VoyageLink), matching: find.textContaining('→'));

void main() {
  tearDown(() => appLanguage.value = AppLanguage.fr);

  group('les villes d’un trajet', () {
    test('dans la ville, à côté d’une ville, ou trop loin de toutes', () {
      expect(rideTown(yaounde.latitude, yaounde.longitude), (code: 'YAOUNDE', inside: true));
      expect(rideTown(fombap.latitude, fombap.longitude), (code: 'DSCHANG', inside: false));
      expect(rideTown(deepEast.latitude, deepEast.longitude), isNull);
      expect(rideTown(48.8566, 2.3522), isNull, reason: 'Paris');
      expect(rideTown(double.nan, 11.5), isNull);
      // Garoua has no other town around it: 39 km north is still near it, 41 km is not.
      expect(rideTown(9.301 + 39 / 110.57, 13.397), (code: 'GAROUA', inside: false));
      expect(rideTown(9.301 + 41 / 110.57, 13.397), isNull);
    });

    test('chaque nom affiché se relit comme sa ville', () {
      for (final (code, _, _, _) in connectionCities) {
        expect(townCode(townLabel(code)), code);
      }
    });

    test('deux villes connues, un village, une ville inconnue, la même des deux côtés', () {
      VoyageRoute between(RidePoint a, RidePoint b) => VoyageRoute.between(a, b);
      final towns = between(yaounde, douala);
      expect([towns.from, towns.to, towns.near, towns.complete], ['Yaoundé', 'Douala', false, true]);
      final village = between(fombap, bafoussam);
      expect([village.from, village.to, village.near, village.complete], ['Dschang', 'Bafoussam', true, true]);
      final unknown = between(deepEast, douala);
      expect([unknown.from, unknown.to, unknown.complete], ['', 'Douala', false]);
      final same = between(fombap, santchouRoad);
      expect([same.from, same.to, same.complete], ['', '', false], reason: 'no trip between a town and itself');
    });
  });

  group('les départs vraiment publiés', () {
    const route = VoyageRoute(from: 'Yaoundé', to: 'Douala');
    test('le premier départ avec une place, à son prix, depuis l’arrêt où le client monte', () {
      final next = nextDeparture(views([
        voyage(['Yaoundé', 'Douala'], free: 0),
        voyage(['Obala', 'Yaounde Mvan', 'Édéa', 'Douala, Akwa'], at: tomorrow.add(const Duration(hours: 1)), price: 4000),
        voyage(['Yde', 'Douala'], at: tomorrow.add(const Duration(days: 1))),
      ]), route);
      expect(next.state, RouteDepartures.available);
      expect(next.at!.toLocal(), tomorrow.add(const Duration(hours: 3)));
      expect(next.priceXaf, 4103);
    });
    test('l’autre sens ne compte pas ; complet, aucun et liste coupée sont distincts', () {
      expect(nextDeparture(views([voyage(['Douala', 'Yaoundé'])]), route).state, RouteDepartures.none);
      expect(nextDeparture(const [], route).state, RouteDepartures.none);
      expect(nextDeparture(views([voyage(['Yaoundé', 'Douala'], free: 0)]), route).state, RouteDepartures.full);
      expect(nextDeparture(views([for (var i = 0; i < 50; i++) voyage(['Garoua', 'Maroua'])]), route).state, RouteDepartures.unknown,
          reason: 'the server sends 50 at most: nothing can be said of the others');
    });
  });

  testWidgets('trop loin entre deux villes : la liaison, le vrai départ, puis Voyages ouvert sur ces deux villes', (tester) async {
    final server = await _ride(tester, yaounde, douala, before: (s) => s.departures = [
      voyage(['Yaounde Mvan', 'Douala']), voyage(['Garoua', 'Maroua'])]);
    expect(find.text(rideMessage(PhotoFailure.distanceOutOfRange)), findsOneWidget);
    expect(find.text('Yaoundé → Douala'), findsOneWidget);
    expect(find.text('Entre les villes les plus proches'), findsNothing);
    expect(find.text('Prochain départ\u00a0: Demain, 06:00 · 5 001\u00a0F la place'), findsOneWidget);
    expect(server.reads, 2, reason: 'the Voyages tab at opening, then this route once');
    await tester.tap(_open);
    await settle(tester);
    expect(_searched(tester, 'Départ'), 'Yaoundé');
    expect(_searched(tester, 'Arrivée'), 'Douala');
    expect(find.text('Yaounde Mvan – Douala'), findsOneWidget, reason: 'the same departure as announced, accents or not');
    expect(find.text('Garoua – Maroua'), findsNothing);
    expect(find.byType(FloatingTabs), findsOneWidget);
  });

  testWidgets('aucun départ : c’est dit, et Voyages propose de publier la demande avec les deux villes', (tester) async {
    await _ride(tester, fombap, bafoussam);
    expect(find.text('Entre les villes les plus proches'), findsOneWidget, reason: 'Fombap is a village near Dschang');
    expect(find.text('Dschang → Bafoussam'), findsOneWidget);
    expect(find.text('Aucun départ publié pour l’instant. Tu peux publier ta demande.'), findsOneWidget);
    expect(find.textContaining(' F la place'), findsNothing);
    await tester.tap(_open);
    await settle(tester);
    await tester.ensureVisible(find.text('Publier une demande'));
    await tester.tap(find.text('Publier une demande'));
    await settle(tester);
    expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Ville de départ')).controller!.text, 'Dschang');
    expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Ville d’arrivée')).controller!.text, 'Bafoussam');
  });

  testWidgets('départs complets, ou liste non lue : rien d’inventé, le bouton reste', (tester) async {
    await _ride(tester, yaounde, douala, before: (s) => s.departures = [voyage(['Yaoundé', 'Douala'], free: 0)]);
    expect(find.text('Les départs publiés sont complets. Tu peux publier ta demande.'), findsOneWidget);
    expect(_open, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await _ride(tester, yaounde, douala, before: (s) => s.listLost = true);
    expect(find.text('Les départs sont dans Voyages.'), findsOneWidget);
    expect(_open, findsOneWidget);
  });

  testWidgets('la même ville des deux côtés (capture du fondateur) : pas de liaison, le bouton seul, Voyages sans filtre', (tester) async {
    final server = await _ride(tester, fombap, santchouRoad, before: (s) => s.departures = [voyage(['Garoua', 'Maroua'])]);
    expect(_link, findsNothing);
    expect(server.reads, 1, reason: 'no route, no question');
    await tester.tap(_open);
    await settle(tester);
    expect(_searched(tester, 'Départ'), '');
    expect(_searched(tester, 'Arrivée'), '');
    expect(find.text('Garoua – Maroua'), findsOneWidget);
  });

  testWidgets('une seule ville connue : pas de liaison, mais elle est déjà remplie', (tester) async {
    await _ride(tester, deepEast, douala);
    expect(_link, findsNothing);
    await tester.tap(_open);
    await settle(tester);
    expect(_searched(tester, 'Départ'), '');
    expect(_searched(tester, 'Arrivée'), 'Douala');
  });

  testWidgets('le retour du téléphone ramène au trajet, intact ; une autre ouverture cherche de nouveau', (tester) async {
    await _ride(tester, yaounde, douala);
    await tester.tap(_open);
    await settle(tester);
    await tester.enterText(find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == 'Départ'), 'Garoua');
    await tester.tap(find.text('Mes réservations'));
    await settle(tester);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('Yaoundé → Douala'), findsOneWidget, reason: 'back on the ride, not restarted');
    await tester.tap(_open);
    await settle(tester);
    expect(_searched(tester, 'Départ'), 'Yaoundé');
    expect(_searched(tester, 'Arrivée'), 'Douala', reason: 'on « Trouver » again');
  });

  testWidgets('un trajet de ville normal n’affiche rien de tout cela', (tester) async {
    await _ride(tester, yaounde, const RidePoint(3.86, 11.52), farAway: false);
    expect(find.text('Commander · 370\u00a0F'), findsOneWidget);
    expect(_open, findsNothing);
    expect(_link, findsNothing);
  });

  for (final size in [const Size(320, 568), const Size(390, 844), const Size(844, 390)]) {
    testWidgets('écran ${size.width.toInt()} × ${size.height.toInt()} : rien ne déborde et le bouton s’atteint', (tester) async {
      await _ride(tester, fombap, bafoussam, size: size);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(_open);
      await tester.tap(_open);
      await settle(tester);
      expect(_searched(tester, 'Arrivée'), 'Bafoussam');
    });
  }

  testWidgets('en anglais', (tester) async {
    appLanguage.value = AppLanguage.en;
    expect(tr('Voir les voyages'), 'See trips');
    expect(tr('Prochain départ : {day}, {time} · {price} F la place', {'day': tr('Demain'), 'time': '06:00', 'price': 5000}),
        'Next departure: Tomorrow, 06:00 · 5 000\u00a0F per seat');
    expect(tr('Aucun départ publié pour l’instant. Tu peux publier ta demande.'),
        'No departure published yet. You can publish your request.');
  });
}
