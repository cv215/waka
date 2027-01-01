import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/app_variant.dart';
import 'package:waka_mobile/core/config/local_api_configuration.dart';
import 'package:waka_mobile/core/presentation/driving_tab.dart' show showDrivingTab;
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/home/data/connection_zone.dart' show LocationAccess, locationAccess;
import 'package:waka_mobile/features/home/presentation/home_shell.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/payment_models.dart';
import 'package:waka_mobile/features/identity/data/return_models.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/incidents/presentation/incident_forms.dart';
import 'package:waka_mobile/features/payments/presentation/held_money.dart';
import 'package:waka_mobile/features/returns/application/object_returns.dart';
import 'package:waka_mobile/features/returns/presentation/return_bar.dart';
import 'package:waka_mobile/features/returns/presentation/return_page.dart';
import 'package:waka_mobile/features/returns/presentation/return_words.dart' show returnMessage;
import 'package:waka_mobile/features/rides/presentation/after_ride_bar.dart' show lostItemIcon;
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart' show RidePath;
import 'package:waka_mobile/features/rides/presentation/driver_ride_page.dart';

import 'city_ride_test.dart' show RideFixture;
import 'driver_document_test.dart' as fixture;
import 'driver_ride_test.dart' show DriverFixture, openDrivingPanel;
import 'after_ride_test.dart' show AfterClient;
import 'voyages_page_test.dart' show settle;

const _id = '51111111-2222-4333-8444-555555555555', _incident = '61111111-2222-4333-8444-555555555555', _ride = '11111111-2222-4333-8444-555555555555';
const _other = '71111111-2222-4333-8444-555555555555';
const _here = RidePoint(3.8601, 11.5202), _place = {'latitude': 3.8935, 'longitude': 11.509};

String _at(Duration from) => DateTime.now().toUtc().add(from).toIso8601String();

/// The return as the server gives it (K116): only what this person may read at this moment.
mixin ReturnServer implements ReturnGateway {
  final asked = <String>[];
  String role = 'client', state = 'asked';
  String? object = 'bag', endedBy;
  int places = 3, tries = 10, price = 900;
  String changed = '2027-01-01T05:00:00Z';
  bool none = false, busyFirst = false, seen = true, stillByCode = false, timed = true, second = false, before = false;
  Duration priceLeft = const Duration(minutes: 10), waitLeft = const Duration(minutes: 10);
  PhotoProblem? refusal;
  Completer<void>? holding;
  /// Readings of the list that get no answer, one after the other.
  int unanswered = 0;

  Map<String, Object?> returnJson() {
    final client = role == 'client', paid = const {'paid', 'on_way', 'arrived', 'disputed', 'delivered', 'refunded'}.contains(state);
    final live = const {'paid', 'on_way', 'arrived'}.contains(state), priced = state == 'priced';
    return {
      'returnId': _id, 'incidentId': _incident, 'reservationKind': 'ride', 'reservationId': _ride, 'viewerRole': role, 'state': state,
      'askedAt': _at(const Duration(minutes: -5)), 'changedAt': changed, 'object': ?object,
      if (client && const {'found', 'priced'}.contains(state)) 'placesLeft': places,
      if (client && (priced || live) || !client && (live || stillByCode)) 'place': _place,
      if (client && (priced || paid)) ...{'distanceKm': 5, if (timed) 'minutes': 12, 'priceXaf': price},
      if (client && priced) 'priceExpiresAt': _at(priceLeft),
      if (client && (priced || state == 'paid')) 'afterCurrentRide': busyFirst,
      if (client && (live || stillByCode)) 'code': '048213',
      if (client && seen && const {'on_way', 'arrived'}.contains(state)) 'driverPosition': {'latitude': 3.87, 'longitude': 11.52},
      if (!client && paid) 'driverXaf': 765,
      if (!client && (live || stillByCode)) 'codeTriesLeft': tries,
      if (state == 'arrived') 'waitUntil': _at(waitLeft),
      'endedBy': ?endedBy, if (endedBy != null) 'endedAt': _at(Duration.zero),
    };
  }

  ReturnView _say(String what) {
    asked.add(what);
    if (refusal case final problem?) { refusal = null; throw problem; }
    return ReturnView.parse(returnJson());
  }

  @override
  Future<List<ReturnView>> myReturns(LoginSession s, String c) async {
    asked.add('read');
    final list = none ? <Object?>[] : [if (second) {...returnJson(), 'returnId': _other, 'state': 'paid'},
      if (before) {...returnJson(), 'returnId': _other, 'changedAt': _at(const Duration(minutes: -9))}, returnJson()];
    await holding?.future;
    if (unanswered > 0) { unanswered--; throw const PhotoProblem(PhotoFailure.uncertain); }
    return ReturnView.parseList(list);
  }
  @override
  Future<ReturnView> returnView(LoginSession s, String c, String id) async => _say('one');
  @override
  Future<ReturnView> answerReturn(LoginSession s, String c, String id, bool found, RidePoint? at) async {
    if (refusal == null) state = found ? 'found' : 'not_found';
    return _say('answer:$found:${at?.toJson()}');
  }
  @override
  Future<ReturnView> priceReturn(LoginSession s, String c, String id, RidePoint place) async {
    if (refusal == null) { state = 'priced'; places--; }
    return _say('price:${place.toJson()}');
  }
  @override
  Future<List<RidePoint>?> returnWay(LoginSession s, String c, String id) async {
    asked.add('way');
    return const [RidePoint(3.87, 11.52), RidePoint(3.88, 11.515), RidePoint(3.8935, 11.509)];
  }
  @override
  Future<ReturnView> driverReturnAction(LoginSession s, String c, String id, String action, [String? code]) async {
    if (action == 'hand_over' && code != '048213') {
      tries--;
      asked.add('hand_over:$code');
      throw const PhotoProblem(PhotoFailure.wrongCode, 'WRONG_CODE');
    }
    if (refusal == null) {
      state = switch (action) { 'leave' => 'on_way', 'arrive' => 'arrived', 'hand_over' => 'delivered', 'give_up' => 'refunded', _ => 'disputed' };
      if (action == 'hand_over') endedBy = 'code';
      if (action == 'give_up') endedBy = 'driver';
    }
    return _say(code == null ? action : '$action:$code');
  }
  @override
  Future<ReturnView> clientReturnAction(LoginSession s, String c, String id, String action) async {
    if (refusal == null) {
      final paid = state == 'paid';
      state = action == 'problem' ? 'disputed' : paid ? 'refunded' : 'cancelled';
      if (action == 'cancel') endedBy = 'client';
    }
    return _say('client:$action');
  }
}

class _Client extends RideFixture with ReturnServer {
  _Client(super.session);
  PhotoProblem? payRefusal;
  @override
  Future<PaymentView> pay(LoginSession s, String c, String key, String purpose, String? target, String method, String? phone, int? amount, {String? replaces}) async {
    if (payRefusal case final problem?) throw problem;
    return super.pay(s, c, key, purpose, target, method, phone, amount, replaces: replaces);
  }
}
/// The 30 minutes after the ride still run.
class _After extends AfterClient with ReturnServer { _After(super.session); }
class _Driver extends DriverFixture with ReturnServer { _Driver(super.session) { role = 'driver'; offers = 0; } }
/// The same, whose server says by itself that something moved.
class _ToldDriver extends _Driver implements ChangesGateway {
  _ToldDriver(super.session);
  final _answers = <Completer<ChangesView>>[];
  int _word = 0;
  @override
  Future<ChangesView> changes(LoginSession session, String client, String? since) => (_answers..add(Completer())).last.future;
  void tell([Set<String> parts = const {}]) => _answers.last.complete(ChangesView('00112233445566aa.${++_word}', parts));
}

/// What the map was asked to draw.
String _drawn = '';
Widget _map(BuildContext context, RidePoint? origin, RidePoint? destination, void Function(RidePoint) onTap,
    {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow = false, double? heading,
    String? carColour, List<RidePoint>? prospects, void Function(RidePoint)? onCentre}) {
  _drawn = 'lieu:${origin?.toJson()} but:${destination?.toJson()} voiture:${driver?.toJson()} tracés:${[for (final p in paths ?? const <RidePath>[]) p.points.length]}${follow ? ' suivi' : ''}';
  return GestureDetector(onTap: () => onCentre?.call(const RidePoint(3.9, 11.6)), child: const ColoredBox(key: Key('carte'), color: Colors.grey));
}

Future<(LoginFlow, T)> _login<T extends LoginGateway>(WidgetTester tester, T Function(LoginSession) server, {Size size = const Size(420, 1100)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  return (await tester.runAsync(() async {
    final session = fixture.grant(), store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = server(session), login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
}

Future<(LoginFlow, T)> _open<T extends ReturnServer>(WidgetTester tester, T Function(LoginSession) server, void Function(T) before,
    {Size size = const Size(420, 1100), WakaThemeChoice theme = WakaThemeChoice.light, double text = 1, RidePoint? gps = _here}) async {
  final (login, gateway) = await _login<LoginGateway>(tester, (s) { final made = server(s); before(made); return made as LoginGateway; }, size: size);
  await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(theme), home: MediaQuery(
      data: MediaQueryData(size: size, textScaler: TextScaler.linear(text)),
      child: ReturnPage(login: login, returnId: _id, mapBuilder: _map, readPosition: () async => gps, carEvery: null, typingDelay: Duration.zero))));
  await settle(tester);
  return (login, gateway as T);
}

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.ensureVisible(what);
  await tester.pumpAndSettle();
  await tester.tap(what);
  await settle(tester);
}

Future<void> _driving(WidgetTester tester, LoginFlow login) async {
  await tester.pumpWidget(MaterialApp(home: DriverRidePage(login: login, mapBuilder: _map, readPosition: () async => _here, newRideAlert: () => true,
      voice: (_) => true, rideAlerts: (_) async => true, pollEvery: null, presenceEvery: null)));
  await settle(tester);
}

/// The next reading of the server, as its own word brings it.
Future<void> _told(WidgetTester tester, LoginFlow login) async {
  await tester.runAsync(ObjectReturns.of(login).read);
  await settle(tester);
}

Future<void> _close(WidgetTester tester, LoginFlow login) async {
  await tester.pumpWidget(const SizedBox());
  login.dispose();
}

void main() {
  test('un retour se lit strictement : rien de trop, rien de vide, jamais un prix sans sa somme', () {
    final server = _Client(fixture.grant())..state = 'priced';
    final good = server.returnJson();
    expect(ReturnView.parse(good).priceXaf, 900);
    expect(ReturnView.parse({...good}..remove('object')).object, isNull);
    for (final bad in [
      {...good, 'phone': '690123456'}, {...good, 'object': null}, {...good, 'object': 'sac rouge'}, {...good, 'viewerRole': 'admin'},
      {...good, 'state': 'lost'}, {...good, 'priceXaf': -900}, {...good, 'priceXaf': 0}, {...good, 'code': '12345'}, {...good}..remove('priceXaf'),
      {...good}..remove('priceExpiresAt'), {...good, 'returnId': _id.toUpperCase().replaceFirst('5', 'A')}, {...good, 'place': {'latitude': 95, 'longitude': 11}},
    ]) {
      expect(() => ReturnView.parse(bad), throwsA(isA<PhotoProblem>()), reason: '$bad');
    }
    expect(ReturnView.parse(good).toString(), isNot(contains('3.89')));
    expect(HeldMoneyView.parse({'totalXaf': 900, 'items': [{'kind': 'return', 'reservationId': _id, 'amountXaf': 900, 'state': 'paid', 'createdAt': '2027-01-01T05:00:00Z'}]}).totalXaf, 900);
  });

  test('ce qui part au serveur : la réponse, le lieu, les gestes, et rien d’autre', () => HttpOverrides.runWithHttpOverrides(() async {
    final server = _Client(fixture.grant()), bodies = <(String, String, Object?)>[];
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    var missing = false;
    http.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      bodies.add((request.method, request.uri.path, body.isEmpty ? null : jsonDecode(body)));
      final list = request.uri.path.endsWith('/me/returns');
      request.response.statusCode = missing ? 404 : 200;
      request.response.headers..set('cache-control', 'no-store')..contentType = ContentType('application', missing ? 'problem+json' : 'json');
      request.response.write(jsonEncode(missing ? {'code': 'NOT_FOUND'} : list ? [server.returnJson()] : server.returnJson()));
      await request.response.close();
    });
    final client = LoginClient(LocalApiConfiguration.parse(environment: 'dev', baseUrl: 'http://127.0.0.1:${http.port}', releaseMode: false)), session = fixture.grant(), context = randomLoginId();
    expect(await client.myReturns(session, context), hasLength(1));
    await client.answerReturn(session, context, _id, true, _here);
    await client.answerReturn(session, context, _id, false, null);
    await client.priceReturn(session, context, _id, _here);
    await client.driverReturnAction(session, context, _id, 'leave');
    await client.driverReturnAction(session, context, _id, 'hand_over', '048213');
    await client.clientReturnAction(session, context, _id, 'cancel');
    expect([for (final (method, path, body) in bodies) '$method $path ${jsonEncode(body)}'], [for (final (method, path, body) in <(String, String, Object?)>[
      ('GET', '/api/v1/me/returns', null),
      ('POST', '/api/v1/returns/$_id/driver-answers', {'found': true, 'latitude': 3.8601, 'longitude': 11.5202}),
      ('POST', '/api/v1/returns/$_id/driver-answers', {'found': false}),
      ('POST', '/api/v1/returns/$_id/prices', {'latitude': 3.8601, 'longitude': 11.5202}),
      ('POST', '/api/v1/returns/$_id/driver-actions', {'action': 'leave'}),
      ('POST', '/api/v1/returns/$_id/driver-actions', {'action': 'hand_over', 'code': '048213'}),
      ('POST', '/api/v1/returns/$_id/client-actions', {'action': 'cancel'}),
    ]) '$method $path ${jsonEncode(body)}']);
    missing = true;
    expect(await client.myReturns(session, context), isEmpty, reason: 'a server without this has none');
    final before = bodies.length;
    await expectLater(client.priceReturn(session, context, '../me', _here), throwsA(isA<PhotoProblem>()));
    await expectLater(client.reportIncident(session, context, randomLoginId(), _ride, 'delay', 'En retard', reservationKind: 'ride', object: 'bag'), throwsA(isA<PhotoProblem>()));
    await expectLater(client.reportIncident(session, context, randomLoginId(), _ride, 'lost_item', 'Un sac', reservationKind: 'ride', object: 'un sac rouge'), throwsA(isA<PhotoProblem>()));
    expect(bodies, hasLength(before), reason: 'refused on the phone');
    client.dispose();
  }, _RealHttp()));

  testWidgets('le client : on cherche, il choisit le lieu, voit le prix et ce que devient son argent', (tester) async {
    final (login, server) = await _open(tester, _Client.new, (_) {});
    expect(find.text('Ton chauffeur regarde dans sa voiture'), findsOneWidget);
    expect(find.text('Comment ça se passe'), findsOneWidget);
    expect(find.textContaining('15 minutes'), findsOneWidget);
    server.state = 'found';
    await _told(tester, login);
    expect(find.text('Ton chauffeur a ton sac'), findsOneWidget);
    expect(find.byKey(const Key('retour-payer')), findsNothing, reason: 'no price yet');
    await _tap(tester, find.byKey(const Key('retour-ici')));
    expect(server.asked, contains('price:${_here.toJson()}'));
    expect(find.text('Ma position'), findsOneWidget);
    expect(find.text('5 km, environ 12 min de route'), findsOneWidget);
    expect(find.text('900\u00a0F'), findsOneWidget);
    expect(find.textContaining('pour payer'), findsOneWidget);
    expect(find.text('Ton chauffeur est payé seulement quand tu as récupéré ton objet.'), findsOneWidget);
    expect(find.text('S’il renonce avant de partir, tout t’est rendu.'), findsOneWidget);
    expect(find.text('Il t’attend 10 minutes. Si tu n’es pas là, l’assistance décide.'), findsOneWidget);
    expect(find.text('Payer 900\u00a0F'), findsOneWidget);
    // Another place, on the map this time; then the price of that one.
    await _tap(tester, find.text('Choisir un autre lieu'));
    expect(find.text('Encore 2 lieux possibles.'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('retour-carte')));
    await tester.tap(find.byKey(const Key('carte')));
    await _tap(tester, find.text('Choisir ce lieu'));
    expect(server.asked.last, 'price:${const RidePoint(3.9, 11.6).toJson()}');
    expect(find.text('Lieu choisi sur la carte'), findsOneWidget);
    await _close(tester, login);
  });

  testWidgets('le client cherche un lieu par son nom ; une position refusée mène à l’aide', (tester) async {
    final (login, server) = await _open(tester, _Client.new, (s) => s.state = 'found');
    await tester.enterText(find.byKey(const Key('retour-recherche')), 'Mess');
    await settle(tester);
    expect(server.rideCalls, contains('suggest:Mess'));
    expect(find.byKey(const Key('retour-ici')), findsNothing, reason: 'the results take the place');
    await _tap(tester, find.byIcon(Icons.place_outlined).first);
    expect(server.asked.last, startsWith('price:'));
    expect(find.byKey(const Key('retour-payer')), findsOneWidget);
    await _close(tester, login);
  });

  testWidgets('payer ouvre le paiement du retour, avec la somme du serveur et son délai', (tester) async {
    final (login, server) = await _open(tester, _Client.new, (s) => s..state = 'priced'..rideAmount = 900..credit = 5000);
    await _tap(tester, find.byKey(const Key('retour-payer')));
    expect(find.text('Payer le retour'), findsOneWidget);
    expect(find.text('Montant\u00a0: 900\u00a0F'), findsOneWidget);
    await tester.tap(find.textContaining('Mon crédit Ouimoon'));
    await tester.pumpAndSettle();
    await _tap(tester, find.descendant(of: find.byType(AlertDialog), matching: find.text('Payer 900\u00a0F')));
    expect(server.calls.where((c) => c.startsWith('pay:return:credit')), hasLength(1));
    expect(find.textContaining('S’il renonce avant de partir, tout revient dans ton crédit'), findsOneWidget);
    await _close(tester, login);
  });

  testWidgets('un prix périmé rend le choix du lieu, sans rien payer', (tester) async {
    final (login, server) = await _open(tester, _Client.new, (s) { s.state = 'priced'; s.priceLeft = const Duration(seconds: 2); });
    expect(find.byKey(const Key('retour-payer')), findsOneWidget);
    server.state = 'found';
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    expect(find.byKey(const Key('retour-payer')), findsNothing);
    expect(find.byKey(const Key('retour-ici')), findsOneWidget);
    await _close(tester, login);
  });

  testWidgets('payé : le code est là, annuler demande d’abord et dit ce qui est rendu', (tester) async {
    final (login, server) = await _open(tester, _Client.new, (s) { s.state = 'paid'; s.busyFirst = true; });
    expect(find.text('048213'), findsOneWidget);
    expect(find.text('Donne ton code seulement quand tu as ton sac en main.'), findsOneWidget);
    expect(find.textContaining('termine son trajet en cours'), findsOneWidget);
    await _tap(tester, find.text('Annuler le retour'));
    expect(find.textContaining('tes 900\u00a0F reviennent tout de suite'), findsOneWidget);
    await _tap(tester, find.text('Non, garder'));
    expect(server.asked, isNot(contains('client:cancel')));
    await _tap(tester, find.text('Annuler le retour'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Annuler le retour'));
    expect(server.asked, contains('client:cancel'));
    expect(find.text('Retour annulé\u00a0: tu es remboursé'), findsOneWidget);
    expect(find.text('048213'), findsNothing);
    await _close(tester, login);
  });

  testWidgets('en route : la voiture, sa route et le code ensemble ; la route n’est demandée qu’une fois', (tester) async {
    for (final size in const [Size(360, 640), Size(280, 653), Size(844, 390), Size(1200, 800)]) {
      final (login, server) = await _open(tester, _Client.new, (s) => s.state = 'on_way', size: size);
      expect(_drawn, 'lieu:$_place but:null voiture:{latitude: 3.87, longitude: 11.52} tracés:[4]');
      expect(find.textContaining('Ton chauffeur arrive dans'), findsOneWidget);
      expect(find.text('048213').hitTestable(), findsOneWidget, reason: '$size');
      await tester.runAsync(() => ObjectReturns.of(login).readOne(_id));
      await settle(tester);
      expect(server.asked.where((a) => a == 'way'), hasLength(1));
      expect(tester.takeException(), isNull);
      await _close(tester, login);
    }
  });

  testWidgets('sans position récente, rien n’est inventé', (tester) async {
    final (login, _) = await _open(tester, _Client.new, (s) { s.state = 'on_way'; s.seen = false; });
    expect(find.text('Ton chauffeur arrive avec ton sac'), findsOneWidget);
    expect(find.text('Sa position s’affiche dès que son téléphone l’envoie.'), findsOneWidget);
    expect(find.textContaining(' min'), findsNothing);
    await _close(tester, login);
  });

  testWidgets('chaque état du client tient sur un petit écran, en grand texte et dans les trois thèmes', (tester) async {
    for (final state in returnStates) {
      for (final (size, text, theme) in const [(Size(280, 653), 1.0, WakaThemeChoice.light), (Size(360, 640), 1.8, WakaThemeChoice.dark), (Size(800, 360), 1.3, WakaThemeChoice.cameroon)]) {
        for (final make in <ReturnServer Function(LoginSession)>[_Client.new, _Driver.new]) {
          final (login, _) = await _open<ReturnServer>(tester, make, (s) {
            s.state = state;
            s.object = 'keys';
            if (const {'delivered', 'refunded', 'cancelled'}.contains(state)) s.endedBy = 'assistance';
          }, size: size, text: text, theme: theme);
          expect(tester.takeException(), isNull, reason: '$state $size $text');
          await _close(tester, login);
        }
      }
    }
  });

  testWidgets('le chauffeur : il l’a trouvé, d’ici ; il peut se reprendre avant le paiement', (tester) async {
    final (login, server) = await _open(tester, _Driver.new, (_) {});
    expect(find.text('Un client a oublié un sac dans ta voiture'), findsOneWidget);
    server.refusal = const PhotoProblem(PhotoFailure.invalidResponse, 'POSITION_NEEDED');
    await _tap(tester, find.byKey(const Key('objet-trouve')));
    expect(find.textContaining('a besoin de ta position'), findsOneWidget);
    // The button that repairs it is right there, and his answer leaves by itself once the phone gives the position.
    final before = locationAccess;
    var allowed = false;
    locationAccess = ({bool ask = false}) async => allowed ? LocationAccess.granted : LocationAccess.deniedForever;
    addTearDown(() => locationAccess = before);
    await _tap(tester, find.text('Autoriser ma position'));
    expect(find.text('Autorise la position dans les réglages'), findsOneWidget);
    expect(find.textContaining('te proposer les clients'), findsOneWidget, reason: 'said to a driver, not to a client');
    allowed = true;
    await _tap(tester, find.text('J’ai autorisé'));
    expect(find.text('Autoriser ma position'), findsNothing);
    expect(server.asked.last, 'answer:true:${_here.toJson()}');
    expect(find.text('Tu as retrouvé le sac'), findsOneWidget);
    await _tap(tester, find.text('Finalement, je ne l’ai pas'));
    expect(server.asked.last, 'answer:false:null', reason: 'his position is not sent for nothing');
    await _close(tester, login);
  });

  testWidgets('le chauffeur sur sa page de conduite : payé, il part, il est guidé, aucune course, puis tout redevient comme avant', (tester) async {
    final (login, server) = await _login(tester, (s) => _Driver(s)..state = 'paid', size: const Size(900, 2600));
    server.offers = 1;
    await tester.pumpWidget(MaterialApp(home: DriverRidePage(login: login, mapBuilder: _map, readPosition: () async => _here, newRideAlert: () => true,
        voice: (_) => true, rideAlerts: (_) async => true, pollEvery: null, presenceEvery: null)));
    await settle(tester);
    expect(find.text('Retour payé\u00a0: 765\u00a0F pour toi'), findsOneWidget);
    expect(find.textContaining('Tu es payé pour ce trajet\u00a0: 765\u00a0F'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('retour-je-pars')));
    expect(server.asked, contains('leave'));
    expect(server.driverCalls.where((c) => c.startsWith('presence:true') && c.contains('vers:$_place')), isNotEmpty, reason: 'the place is his direction');
    expect(_drawn, contains('suivi'));
    expect(find.byKey(const Key('proposition-fixe')), findsNothing);
    expect(server.driverCalls.where((c) => c == 'proposals'), isEmpty);
    await _tap(tester, find.text('Je suis arrivé').first);
    expect(server.asked, contains('arrive'));
    expect(_drawn, isNot(contains('suivi')), reason: 'there: nothing left to follow');
    expect(server.driverCalls.last, startsWith('presence:true'), reason: 'the client still sees him');
    expect(server.driverCalls.last, isNot(contains('vers:')));
    expect(find.text('Mon client est absent'), findsNothing, reason: 'ten minutes first');
    await _tap(tester, find.byKey(const Key('retour-code')));
    for (final digit in '111111'.split('')) { await tester.tap(find.byKey(Key('chiffre-$digit'))); await tester.pump(); }
    await settle(tester);
    expect(find.textContaining('Ce code ne correspond pas'), findsOneWidget);
    for (final digit in '048213'.split('')) { await tester.tap(find.byKey(Key('chiffre-$digit'))); await tester.pump(); }
    await settle(tester);
    expect(server.asked, contains('hand_over:048213'));
    expect(find.byKey(const ValueKey('retour-$_id')), findsNothing);
    expect(server.driverCalls.last, startsWith('presence:false'), reason: 'he was offline before');
    expect(find.text('Hors ligne'), findsOneWidget);
    await _close(tester, login);
  });

  testWidgets('page rouverte en plein retour : la route est reprise, et un problème rend la main sans aucune course', (tester) async {
    final (login, server) = await _login(tester, (s) => _Driver(s)..state = 'on_way', size: const Size(900, 2600));
    await tester.pumpWidget(MaterialApp(home: DriverRidePage(login: login, mapBuilder: _map, readPosition: () async => _here, newRideAlert: () => true,
        voice: (_) => true, rideAlerts: (_) async => true, pollEvery: null, presenceEvery: null)));
    await settle(tester);
    expect(_drawn, contains('suivi'));
    expect(server.driverCalls.where((c) => c.contains('vers:$_place')), isNotEmpty);
    await openDrivingPanel(tester);
    expect(find.text('Aucune course ne t’arrive pendant le retour de l’objet.'), findsOneWidget);
    expect(find.textContaining('dans ton sens'), findsNothing);
    server.state = 'disputed';
    await _told(tester, login);
    expect(_drawn, isNot(contains('suivi')));
    expect(server.driverCalls.last, startsWith('presence:false'));
    await _close(tester, login);
  });

  testWidgets('sa page est déjà ouverte quand le client cherche son objet : la demande s’y affiche, sans rien toucher', (tester) async {
    Future<void> opened(LoginFlow login, {required bool online}) async {
      await tester.pumpWidget(MaterialApp(home: DriverRidePage(login: login, mapBuilder: _map, readPosition: () async => _here, newRideAlert: () => true,
          voice: (_) => true, rideAlerts: (_) async => true, pollEvery: const Duration(seconds: 4), presenceEvery: null)));
      await settle(tester);
      if (online) await tester.tap(find.byKey(const Key('en-ligne')));
      await settle(tester);
      expect(find.byKey(const Key('objet-trouve')), findsNothing);
    }
    final (login, server) = await _login(tester, (s) => _ToldDriver(s)..none = true, size: const Size(900, 2600));
    await opened(login, online: true);
    server.tell();
    await tester.pump(const Duration(milliseconds: 600));
    await settle(tester);
    server..none = false..state = 'asked';
    server.tell(const {'rides'});
    await settle(tester);
    expect(find.byKey(const Key('objet-trouve')), findsOneWidget, reason: 'the server has just said so');
    await _close(tester, login);
    // A server that says nothing by itself, or a driver who is not online: two minutes at most, out of the fifteen he has to answer.
    for (final online in [true, false]) {
      final (other, silent) = await _login(tester, (s) => _Driver(s)..none = true, size: const Size(900, 2600));
      await opened(other, online: online);
      silent..none = false..state = 'asked';
      int reads() => silent.asked.where((a) => a == 'read').length;
      final before = reads();
      for (var s = 0; s < 124; s += 4) { await tester.pump(const Duration(seconds: 4)); }
      await settle(tester);
      expect(find.byKey(const Key('objet-trouve')), findsOneWidget, reason: 'online: $online');
      expect(reads() - before, lessThan(12), reason: 'not at each reading of his page');
      await _close(tester, other);
    }
  });

  testWidgets('de retour sur l’application, hors ligne : la demande est là tout de suite ; cachée, sa page ne demande rien', (tester) async {
    void life(List<AppLifecycleState> states) => states.forEach(tester.binding.handleAppLifecycleStateChanged);
    final (login, server) = await _login(tester, (s) => _Driver(s)..none = true, size: const Size(900, 2600));
    // As in the app: the bar above the tabs reads again when the phone wakes, and his page shows the same list.
    await tester.pumpWidget(MaterialApp(home: Column(children: [ReturnBar(login: login, driving: true), Expanded(child: DriverRidePage(login: login,
        mapBuilder: _map, readPosition: () async => _here, newRideAlert: () => true, voice: (_) => true, rideAlerts: (_) async => true,
        pollEvery: const Duration(seconds: 4), presenceEvery: null))])));
    await settle(tester);
    int reads() => server.asked.where((a) => a == 'read').length;
    life(const [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);
    server..none = false..state = 'asked';
    final hidden = reads();
    for (var s = 0; s < 300; s += 20) { await tester.pump(const Duration(seconds: 20)); }
    expect(reads(), hidden);
    life(const [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);
    await settle(tester);
    expect(reads(), hidden + 1);
    expect(find.byKey(const Key('objet-trouve')), findsOneWidget);
    await _close(tester, login);
    // While he follows the road, the bar is not there: his page reads by itself.
    final (other, road) = await _login(tester, (s) => _Driver(s)..none = true, size: const Size(900, 2600));
    await _driving(tester, other);
    life(const [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);
    road..none = false..state = 'asked';
    life(const [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);
    await settle(tester);
    expect(find.byKey(const Key('objet-trouve')), findsOneWidget);
    await _close(tester, other);
  });

  testWidgets('chauffeur sans localisation, ou côté client : la question paraît au-dessus des onglets', (tester) async {
    final (before, variant) = (locationAccess, appVariant);
    var allowed = false;
    locationAccess = ({bool ask = false}) async => allowed ? LocationAccess.granted : LocationAccess.denied;
    addTearDown(() { locationAccess = before; appVariant = variant; });
    final bar = find.byKey(const Key('retour-objet'));
    Future<void> minutes() async {
      for (var s = 0; s < 124; s += 4) { await tester.pump(const Duration(seconds: 4)); }
      await settle(tester);
    }
    appVariant = AppVariant.driver;
    final (login, server) = await _login(tester, (s) => _Driver(s)..none = true, size: const Size(900, 2600));
    await tester.pumpWidget(MaterialApp(home: HomeShell(login: login, voyages: const Text('voyages'), driver: DriverRidePage(login: login, mapBuilder: _map,
        readPosition: () async => _here, newRideAlert: () => true, voice: (_) => true, rideAlerts: (_) async => true, pollEvery: null, presenceEvery: null))));
    await settle(tester);
    expect(find.text('Autorise ta position pour conduire'), findsOneWidget);
    expect(bar, findsNothing);
    server..none = false..state = 'asked';
    await minutes();
    expect(bar, findsOneWidget, reason: 'his page is not there to say it');
    allowed = true;
    await tester.tap(find.text('J’ai autorisé'));
    await settle(tester);
    expect(find.byKey(const Key('objet-trouve')), findsOneWidget);
    expect(bar, findsNothing, reason: 'his page says it');
    await _close(tester, login);
    // The site, on its client side.
    appVariant = AppVariant.combined;
    final (other, site) = await _login(tester, (s) => _Driver(s)..none = true, size: const Size(900, 2600));
    await tester.pumpWidget(MaterialApp(home: HomeShell(login: other, course: const Text('carte'), voyages: const Text('voyages'), driver: const Text('conduire'))));
    await settle(tester);
    site..none = false..state = 'asked';
    await minutes();
    expect(bar, findsOneWidget);
    await tester.tap(find.text('Chauffeur'));
    await settle(tester);
    expect(bar, findsNothing);
    // « Je pars » shows the driver's side, which is already there.
    showDrivingTab!();
    await settle(tester);
    expect(bar, findsNothing, reason: 'his page still says it');
    await _close(tester, other);
  });

  testWidgets('sans réseau à l’ouverture, le retour du client est relu de lui-même ; sans retour, plus rien n’est demandé', (tester) async {
    final (login, server) = await _login(tester, (s) => _Client(s)..access = 'none'..state = 'arrived'..unanswered = 2);
    await tester.pumpWidget(MaterialApp(home: Scaffold(bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [ReturnBar(login: login)]))));
    await settle(tester);
    expect(tester.getSize(find.byType(ReturnBar)).height, 0);
    for (var s = 0; s < 60; s += 5) { await tester.pump(const Duration(seconds: 5)); }
    await settle(tester);
    expect(find.byKey(const Key('retour-objet')), findsOneWidget, reason: 'his driver waits for him ten minutes');
    await _close(tester, login);
    final (other, calm) = await _login(tester, (s) => _Client(s)..access = 'none'..none = true..unanswered = 1);
    await tester.pumpWidget(MaterialApp(home: Scaffold(bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [ReturnBar(login: other)]))));
    await settle(tester);
    for (var s = 0; s < 600; s += 20) { await tester.pump(const Duration(seconds: 20)); }
    expect(calm.asked.where((a) => a == 'read').length, 2, reason: 'a client asks nothing for nothing');
    await _close(tester, other);
  });

  testWidgets('en ligne avant le retour : aucune course ne sonne jusqu’à la remise, puis elles reviennent', (tester) async {
    var rung = 0;
    final (login, server) = await _login(tester, (s) => _Driver(s)..none = true, size: const Size(900, 2600));
    await tester.pumpWidget(MaterialApp(home: DriverRidePage(login: login, mapBuilder: _map, readPosition: () async => _here, newRideAlert: () { rung++; return true; },
        voice: (_) => true, rideAlerts: (_) async => true, pollEvery: const Duration(seconds: 4), presenceEvery: null)));
    await settle(tester);
    await tester.tap(find.byKey(const Key('en-ligne')));
    await settle(tester);
    server..none = false..state = 'paid'..offers = 1;
    await _told(tester, login);
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    expect(rung, 0);
    expect(find.text('Accepter'), findsNothing);
    server..state = 'delivered'..endedBy = 'code';
    await _told(tester, login);
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    expect(rung, 1, reason: 'he was online before: he still is');
    expect(server.driverCalls.where((c) => c.startsWith('presence:false')), isEmpty);
    await _close(tester, login);
  });

  testWidgets('Activité montre le retour en haut, et la page de la course aussi', (tester) async {
    final (login, server) = await _login(tester, (s) => _Client(s)..access = 'none'..state = 'on_way', size: const Size(420, 1400));
    await tester.pumpWidget(MaterialApp(home: HomeShell(login: login, course: const Text('carte'), voyages: const Text('voyages'))));
    await settle(tester);
    expect(find.byKey(const Key('retour-objet')), findsOneWidget);
    await tester.tap(find.text('Activité'));
    await settle(tester);
    expect(find.byKey(const ValueKey('retour-$_id')), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('retour-$_id')));
    expect(find.byType(ReturnPage), findsOneWidget);
    expect(server.asked, isNot(contains('client:cancel')));
    await _close(tester, login);
  });

  testWidgets('le chauffeur attend dix minutes avant de dire son client absent', (tester) async {
    final (login, server) = await _open(tester, _Driver.new, (s) { s.state = 'arrived'; s.waitLeft = const Duration(seconds: -1); });
    await _tap(tester, find.text('Mon client est absent'));
    expect(server.asked, isNot(contains('client_absent')), reason: 'asked first');
    await _tap(tester, find.text('Il est absent'));
    expect(server.asked, contains('client_absent'));
    expect(find.text('L’assistance étudie ce retour'), findsOneWidget);
    await _close(tester, login);
  });

  testWidgets('litige : son client arrive quand même, le chauffeur garde le bouton du code sous la main', (tester) async {
    final (login, server) = await _login(tester, (s) => _Driver(s)..state = 'disputed'..stillByCode = true, size: const Size(900, 2600));
    await _driving(tester, login);
    final code = find.text('Entrer le code du client');
    await tester.ensureVisible(code);
    await tester.pumpAndSettle();
    expect(code, findsOneWidget);
    expect(ObjectReturns.of(login).driven, isNull, reason: 'the assistance decides: he works again');
    await _close(tester, login);
    final (second, _) = await _login(tester, (s) => _Driver(s)..state = 'disputed', size: const Size(900, 2600));
    await _driving(tester, second);
    expect(find.text('L’assistance étudie ce retour'), findsNothing, reason: 'nothing for him to do');
    expect(server.asked, isNot(contains('hand_over')));
    await _close(tester, second);
  });

  testWidgets('plus de lieu, ou annulé par erreur : l’assistance est toujours à portée', (tester) async {
    for (final (state, endedBy, words) in [('found', null, 'Tu as choisi 3 lieux, c’est le maximum.'), ('cancelled', 'client', 'Tu as changé d’avis ?'),
      ('refunded', 'client', 'Tu as changé d’avis ?')]) {
      final (login, _) = await _open(tester, _Client.new, (s) => s..state = state..endedBy = endedBy..places = 0);
      expect(find.textContaining(words), findsOneWidget, reason: state);
      expect(find.text('Écrire à l’assistance'), findsOneWidget, reason: state);
      await _close(tester, login);
    }
  });

  testWidgets('réglé par l’assistance : personne ne dit que l’objet est remis, et elle reste à portée', (tester) async {
    final (login, server) = await _open(tester, _Client.new, (s) => s..state = 'delivered'..endedBy = 'assistance');
    expect(find.text('L’assistance a réglé ce retour'), findsOneWidget);
    expect(find.textContaining('Tu as récupéré'), findsNothing);
    expect(find.text('Remis'), findsNothing, reason: 'no step is ticked for something nobody saw');
    expect(find.widgetWithText(FilledButton, 'Écrire à l’assistance'), findsOneWidget);
    server.endedBy = 'code';
    await _told(tester, login);
    expect(find.text('Tu as récupéré ton sac'), findsOneWidget);
    expect(find.text('Un problème\u00a0? Écris à l’assistance'), findsOneWidget);
    await _close(tester, login);
  });

  testWidgets('trop de prix demandés : le bouton vers l’assistance est sous le refus ; sans durée, aucune n’est inventée', (tester) async {
    final (login, server) = await _open(tester, _Client.new, (s) => s..state = 'found'..places = 2);
    server.refusal = const PhotoProblem(PhotoFailure.tooManyAttempts, 'TOO_MANY_PRICES');
    await _tap(tester, find.byKey(const Key('retour-ici')));
    expect(find.textContaining('Trop de prix demandés'), findsOneWidget);
    expect(find.byKey(const Key('retour-aide')), findsOneWidget);
    server.timed = false;
    await _tap(tester, find.byKey(const Key('retour-ici')));
    expect(find.byKey(const Key('retour-aide')), findsNothing);
    expect(find.text('5 km de route'), findsOneWidget);
    await _close(tester, login);
  });

  testWidgets('payer quand son chauffeur rapporte un autre objet : la vraie raison, et rien n’est parti', (tester) async {
    final (login, server) = await _open(tester, _Client.new, (s) => s..state = 'priced'..rideAmount = 900..credit = 5000);
    await _tap(tester, find.byKey(const Key('retour-payer')));
    await tester.tap(find.textContaining('Mon crédit Ouimoon'));
    await tester.pumpAndSettle();
    server.payRefusal = const PhotoProblem(PhotoFailure.notPayable, 'NOT_PAYABLE');
    await _tap(tester, find.descendant(of: find.byType(AlertDialog), matching: find.text('Payer 900\u00a0F')));
    expect(find.textContaining('ton chauffeur rapporte déjà un autre objet'), findsOneWidget);
    await _close(tester, login);
  });

  testWidgets('fini : le chauffeur lit ce qui s’est passé, et de garder l’objet s’il l’a encore', (tester) async {
    final (login, server) = await _login(tester, (s) => _Driver(s)..state = 'cancelled'..endedBy = 'client'..changed = _at(Duration.zero), size: const Size(900, 2600));
    await _driving(tester, login);
    final card = find.byKey(const ValueKey('retour-$_id'));
    Finder inCard(String text) => find.descendant(of: card, matching: find.text(text));
    expect(inCard('Demande terminée'), findsOneWidget);
    server.before = true;
    await _told(tester, login);
    expect(card, findsOneWidget);
    expect(find.byKey(const ValueKey('retour-$_other')), findsNothing, reason: 'the last one only');
    server.before = false;
    expect(inCard('Si tu as l’objet, garde-le à l’abri'), findsOneWidget);
    server..state = 'refunded'..endedBy = 'driver'..changed = _at(Duration.zero);
    await _told(tester, login);
    expect(inCard('Si tu as l’objet, garde-le à l’abri'), findsOneWidget);
    server..state = 'delivered'..endedBy = 'assistance'..changed = _at(Duration.zero);
    await _told(tester, login);
    expect(inCard('L’assistance a réglé ce retour'), findsOneWidget);
    await _tap(tester, card);
    expect(find.text('765\u00a0F sont dans tes gains.'), findsOneWidget);
    expect(find.textContaining('garde-le à l’abri'), findsOneWidget);
    await tester.pageBack();
    await settle(tester);
    server..endedBy = 'code'..changed = _at(Duration.zero);
    await _told(tester, login);
    expect(inCard('Objet remis, merci'), findsOneWidget);
    expect(inCard('765\u00a0F dans tes gains'), findsOneWidget);
    await _tap(tester, card);
    expect(find.textContaining('garde-le à l’abri'), findsNothing);
    await _close(tester, login);
  });

  testWidgets('deux retours payés dans la même seconde : celui pour lequel il est parti est suivi', (tester) async {
    final (login, _) = await _login(tester, (s) => _Driver(s)..state = 'on_way'..second = true, size: const Size(900, 2600));
    await _driving(tester, login);
    expect(ObjectReturns.of(login).all.first.returnId, _other, reason: 'the newest first');
    expect(ObjectReturns.of(login).driven!.returnId, _id);
    await _close(tester, login);
  });

  testWidgets('chaque refus se dit en clair', (tester) async {
    for (final (code, words) in [('PAYMENT_PENDING', 'attend sur ton téléphone'), ('DRIVER_RETURNING', 'rapporte déjà un autre objet'), ('RETURN_IN_PROGRESS', 'l’autre retour')]) {
      expect(returnMessage(PhotoProblem(PhotoFailure.uncertain, code)), contains(words));
    }
  });

  testWidgets('la barre mène au retour ; fini, elle ne prend plus de place', (tester) async {
    final (login, server) = await _login(tester, (s) => _Client(s)..state = 'found');
    await tester.pumpWidget(MaterialApp(home: Scaffold(bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [ReturnBar(login: login)]))));
    await settle(tester);
    expect(find.text('Ton chauffeur a ton sac'), findsOneWidget);
    await tester.tap(find.byKey(const Key('retour-objet')));
    await settle(tester);
    expect(find.byType(ReturnPage), findsOneWidget);
    await tester.pageBack();
    await settle(tester);
    server..state = 'delivered'..endedBy = 'code';
    await _told(tester, login);
    expect(tester.getSize(find.byType(ReturnBar)).height, 0);
    await _close(tester, login);
  });

  testWidgets('Activité : la carte du retour et l’envoi d’un message ne se ressemblent pas, et la barre ne répète pas la carte', (tester) async {
    final before = appVariant;
    appVariant = AppVariant.client;
    addTearDown(() => appVariant = before);
    final (login, server) = await _login(tester, (s) => _After(s)..state = 'paid');
    Widget page({required bool listed}) => MaterialApp(home: Scaffold(body: ActivityTab(login: login, openRide: () {}),
        bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [ReturnBar(login: login, listed: listed)])));
    await tester.pumpWidget(page(listed: true));
    await settle(tester);
    final card = find.byKey(const ValueKey('retour-$_id')), write = find.byKey(const ValueKey('apres-$_ride'));
    expect(find.descendant(of: card, matching: find.byIcon(lostItemIcon)), findsOneWidget);
    expect(find.descendant(of: write, matching: find.byIcon(Icons.chat_bubble_outline)), findsOneWidget);
    expect(find.descendant(of: write, matching: find.textContaining('Écris à Samuel jusqu’à')), findsOneWidget);
    expect(find.text('Objet oublié\u00a0?'), findsNothing);
    expect(tester.getSize(find.byType(ReturnBar)).height, 0, reason: 'the card says it already');
    await tester.pumpWidget(page(listed: false));
    await settle(tester);
    expect(tester.getSize(find.byType(ReturnBar)).height, greaterThan(40));
    server.state = 'arrived';
    await tester.pumpWidget(page(listed: true));
    await _told(tester, login);
    expect(tester.getSize(find.byType(ReturnBar)).height, greaterThan(40), reason: 'his driver waits for him');
    server..state = 'delivered'..endedBy = 'code';
    await _told(tester, login);
    expect(find.descendant(of: write, matching: find.byIcon(lostItemIcon)), findsOneWidget);
    await _close(tester, login);
  });

  testWidgets('retour payé : partir est la seule chose à faire, et rien ne promet de course', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS; // like the website: nothing is sent behind another app
    final (login, server) = await _login(tester, (s) => _Driver(s)..state = 'paid', size: const Size(900, 2600));
    await _driving(tester, login);
    expect(find.text('Je pars'), findsOneWidget);
    expect(find.byKey(const Key('en-ligne')), findsNothing);
    await _tap(tester, find.text('Je pars'));
    await openDrivingPanel(tester);
    expect(find.text('Garde cette page devant toi, écran allumé\u00a0: ton client te suit sur la carte.'), findsOneWidget);
    expect(find.textContaining('sinon, aucune course'), findsNothing);
    server.state = 'refunded';
    await _told(tester, login);
    expect(find.textContaining('ton client te suit'), findsNothing);
    await _close(tester, login);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('réponse du chauffeur : il lit qu’elle est partie, une demi-heure, et la change de là', (tester) async {
    final (login, server) = await _login(tester, (s) => _Driver(s), size: const Size(900, 2600));
    await _driving(tester, login);
    server.changed = _at(Duration.zero);
    await _tap(tester, find.text('Je l’ai trouvé'));
    expect(find.text('Je l’ai trouvé'), findsNothing);
    expect(find.text('Ton client choisit le lieu et paie ton trajet'), findsOneWidget);
    expect(find.byKey(const Key('en-ligne')), findsOneWidget, reason: 'nothing is paid: he works');
    await _tap(tester, find.byKey(const ValueKey('retour-$_id')));
    expect(find.byType(ReturnPage), findsOneWidget);
    await tester.pageBack();
    await settle(tester);
    server..state = 'not_found'..changed = _at(Duration.zero);
    await _told(tester, login);
    expect(find.text('Tu peux encore changer ta réponse'), findsOneWidget);
    server.changed = _at(const Duration(minutes: -31));
    await _told(tester, login);
    expect(find.byKey(const ValueKey('retour-$_id')), findsNothing);
    await _close(tester, login);
  });

  testWidgets('une lecture partie avant une réponse ne remet pas l’ancien état ; un départ oublie tout', (tester) async {
    final (login, server) = await _login(tester, (s) => _Client(s)..state = 'priced');
    final returns = ObjectReturns.of(login);
    void listen() {}
    returns.addListener(listen);
    await tester.runAsync(returns.read);
    await tester.runAsync(() async {
      server.holding = Completer<void>();
      final late = returns.read();
      await Future<void>.delayed(Duration.zero);
      await returns.ask(_id, 'cancel');
      server.holding!.complete();
      await late;
    });
    expect(returns.byId(_id)!.state, 'cancelled');
    returns.removeListener(listen);
    expect(returns.all, isEmpty);
    login.dispose();
  });

  testWidgets('« Objet oublié » demande le type, l’envoie seul au chauffeur, et ouvre le suivi du retour', (tester) async {
    final (login, server) = await _login(tester, _Client.new);
    final returns = ObjectReturns.of(login);
    void listen() {}
    returns.addListener(listen);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (context) => TextButton(
        onPressed: () => reportLostItem(context, login, 'ride', _ride), child: const Text('ouvrir'))))));
    await tester.tap(find.text('ouvrir'));
    await settle(tester);
    expect(find.textContaining('Ton chauffeur voit seulement le type d’objet'), findsOneWidget);
    expect(find.textContaining('tu vois le prix avant de payer'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('texte-du-signalement')), 'Un sac noir sous le siège');
    await _tap(tester, find.widgetWithText(FilledButton, 'Envoyer'));
    expect(find.text('Choisis d’abord le type d’objet, en haut.'), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('objet-bag')));
    await _tap(tester, find.widgetWithText(FilledButton, 'Envoyer'));
    expect(server.objects, ['bag']);
    expect(find.byType(ReturnPage), findsOneWidget);
    returns.removeListener(listen);
    await _close(tester, login);
  });

  testWidgets('« Mon argent » dit ce que devient l’argent d’un retour', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: HeldMoneyCard(onAnswer: (_) {}, held: HeldMoneyView.parse({'totalXaf': 900, 'items': [
      {'kind': 'return', 'reservationId': _id, 'amountXaf': 900, 'state': 'paid', 'createdAt': '2027-01-01T05:00:00Z'}]})))));
    expect(find.textContaining('Retour d’un objet'), findsOneWidget);
    expect(find.textContaining('quand tu as récupéré ton objet'), findsOneWidget);
  });
}

class _RealHttp extends HttpOverrides {}
