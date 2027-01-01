import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:waka_mobile/core/config/local_api_configuration.dart';
import 'package:waka_mobile/features/home/presentation/home_shell.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_models.dart';
import 'package:waka_mobile/features/incidents/presentation/incident_forms.dart';
import 'package:waka_mobile/features/incidents/presentation/urgency_sheet.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/driver_ride_page.dart';

import 'city_ride_test.dart' show RideFixture;
import 'driver_document_test.dart' as fixture;
import 'driver_ride_test.dart' show DriverFixture;
import 'voyages_page_test.dart' show iso, settle, reservationJson;

/// The ride of [RideFixture].
const _rideId = '11111111-2222-4333-8444-555555555555';
const _context = '41111111-2222-4333-8444-555555555555';
const _lostBag = 'J’ai oublié mon sac noir sur la banquette arrière.';
const _extra = 'Le chauffeur a demandé 500\u00a0F de plus à l’arrivée, en espèces.';

/// Stands in for the phone's dialer: records each link and answers whether it opened.
class _Dialer extends UrlLauncherPlatform {
  final calls = <String>[];
  bool opens = true;
  @override
  LinkDelegate? get linkDelegate => null;
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    calls.add(url);
    return opens;
  }
}

Widget _map(BuildContext context, RidePoint? origin, RidePoint? destination, void Function(RidePoint) onTap,
        {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow = false, double? heading,
        String? carColour, List<RidePoint>? prospects, void Function(RidePoint)? onCentre}) =>
    const ColoredBox(color: Color(0xFFDDDDDD));

/// The widget tests of this file replace every HttpClient with one that answers 400; the client tests below talk to a
/// real local server, so they run with the platform's own HttpClient.
/// A server that says until when the payment of a voyage seat is contested.
class _DeadlineFixture extends RideFixture implements VoyageDisputeGateway {
  _DeadlineFixture(super.session);
  DateTime? deadline;
  int cuts = 0;
  @override
  Future<DateTime?> voyageDisputeDeadline(LoginSession session, String client, String reservationId) async {
    if (cuts > 0) {
      cuts--;
      throw const PhotoProblem(PhotoFailure.unavailable);
    }
    return deadline;
  }
}

class _RealHttp extends HttpOverrides {}
Future<void> _realHttp(Future<void> Function() body) => HttpOverrides.runWithHttpOverrides(body, _RealHttp());

/// A local server answering every incident report with [status] and [answer]; the bodies received, decoded.
Future<(LoginClient, List<Map<String, Object?>>)> _serve(int status, Object? answer, {Map<String, String> headers = const {}}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final bodies = <Map<String, Object?>>[];
  server.listen((request) async {
    final text = await utf8.decoder.bind(request).join();
    if (request.uri.path == '/api/v1/incidents') bodies.add(jsonDecode(text) as Map<String, Object?>);
    request.response.statusCode = status;
    request.response.headers.set('Cache-Control', 'no-store');
    headers.forEach(request.response.headers.set);
    request.response.headers.set('Content-Type', status < 300 ? 'application/json' : 'application/problem+json');
    request.response.add(utf8.encode(jsonEncode(answer)));
    await request.response.close();
  });
  addTearDown(() => server.close(force: true));
  final client = LoginClient(LocalApiConfiguration.parse(environment: 'dev', baseUrl: 'http://127.0.0.1:${server.port}',
      releaseMode: false));
  addTearDown(client.dispose);
  return (client, bodies);
}

Map<String, Object?> _message(String kind, String role, String? text, {String? decision}) =>
    {'kind': kind, 'authorRole': role, 'decision': decision, 'reasonCode': null, 'text': text, 'at': '2026-12-05T08:00:00Z'};

Map<String, Object?> _incident(String category, {String? kind = 'ride', List<Map<String, Object?>>? messages}) => {
  'incidentId': '51111111-2222-4333-8444-555555555555', 'reservationId': _rideId, 'category': category, 'state': 'open',
  'version': 1, 'viewerRole': 'client', 'createdAt': '2026-12-05T08:00:00Z',
  'messages': messages ?? [_message('report', 'client', _lostBag)], 'idempotentReplay': false, 'reservationKind': ?kind,
};

Map<String, Object?> _past(String id, int price, String state, Duration ago, {Duration? endedAgo}) => {
  'reservationId': id, 'mode': 'shared', 'seats': 1, 'priceXaf': price, 'refundXaf': null, 'state': state,
  'createdAt': iso(DateTime.now().subtract(ago)), 'dropoff': null,
  if (endedAgo != null) 'endedAt': iso(DateTime.now().subtract(endedAgo)),
};

Future<(LoginFlow, T)> _signedIn<T extends RideFixture>(WidgetTester tester, T Function(LoginSession) make, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  return (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final server = make(session);
    final login = LoginFlow(server, store);
    await login.initialize();
    return (login, server);
  }))!;
}

/// The client's ride in [state], on the map page alone or inside the home with its floating tabs.
Future<(LoginFlow, RideFixture)> _openRide(WidgetTester tester, String state, {Size size = const Size(900, 2000),
    bool inShell = false}) async {
  final (login, server) = await _signedIn(tester, (s) => RideFixture(s)..inProgress = true..rideState = state, size);
  final page = CityRidePage(login: login, mapBuilder: _map, pollEvery: null, readPosition: () async => null,
      typingDelay: Duration.zero);
  await tester.pumpWidget(MaterialApp(home: inShell ? HomeShell(login: login, course: page, voyages: const Text('voyages')) : page));
  await settle(tester);
  return (login, server);
}

/// Activité, with the past rides and trips [before] gives the server.
Future<(LoginFlow, RideFixture)> _openActivity(WidgetTester tester, void Function(RideFixture) before) async {
  final (login, server) = await _signedIn(tester, (s) => RideFixture(s)..access = 'none', const Size(900, 2000));
  before(server);
  await tester.pumpWidget(MaterialApp(home: HomeShell(login: login, course: const Text('carte'), voyages: const Text('voyages'))));
  await settle(tester);
  await tester.tap(find.text('Activité'));
  await settle(tester);
  return (login, server);
}

Future<void> _tapText(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text));
  await tester.tap(find.text(text));
  await settle(tester);
}

Future<void> _openLine(WidgetTester tester, String part) async {
  await tester.tap(find.textContaining(part));
  await settle(tester);
}

/// « Signaler un problème » from the page shown: the type, the words, « Envoyer ».
Future<void> _quickReport(WidgetTester tester, String type, String text) async {
  await _tapText(tester, 'Signaler un problème');
  await tester.tap(find.text(type));
  await tester.pumpAndSettle();
  if (type == 'Objet oublié') await tester.tap(find.byKey(const ValueKey('objet-bag')));
  await tester.enterText(find.widgetWithText(TextField, 'Ce qui s’est passé'), text);
  await tester.pump();
  await tester.tap(find.widgetWithText(FilledButton, 'Envoyer'));
  await settle(tester);
}

/// « Contester le paiement » from a trip of Activité: the motive, a detailed account, the warning ticked, sent.
Future<void> _dispute(WidgetTester tester, String motive) async {
  await _tapText(tester, 'Contester le paiement');
  await tester.tap(find.text(motive));
  await tester.enterText(find.widgetWithText(TextField, 'Ce qui s’est passé, en détail'), _extra);
  await tester.tap(find.byType(Checkbox));
  await tester.pump();
  await _tapText(tester, 'Envoyer la contestation');
}

Future<void> _back(WidgetTester tester) async {
  await tester.pageBack();
  await settle(tester);
}

Future<void> _close(WidgetTester tester, LoginFlow login) async {
  await tester.pumpWidget(const SizedBox());
  login.dispose();
}

/// The three call buttons of the Urgence sheet: whole on a screen of [screen] without scrolling, big enough for a thumb,
/// in a column, or in a row on a phone held sideways.
void _expectCallButtonsInView(WidgetTester tester, Size screen, {required bool sideways}) {
  final rects = [
    for (final label in ['Appeler la police (117)', 'Appeler la gendarmerie (113)', 'Appeler les pompiers (118)'])
      tester.getRect(find.ancestor(of: find.text(label), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)).first),
  ];
  for (final rect in rects) {
    expect((Offset.zero & screen).intersect(rect), rect, reason: 'whole, on the screen, without scrolling');
    expect(rect.height, greaterThanOrEqualTo(48), reason: 'a target big enough for a thumb');
    expect(rect.width, greaterThanOrEqualTo(48));
  }
  for (var i = 1; i < rects.length; i++) {
    if (sideways) {
      expect(rects[i].top, rects[0].top, reason: 'side by side');
      expect(rects[i].height, rects[0].height, reason: 'the same size');
      expect(rects[i].left, greaterThan(rects[i - 1].right), reason: 'police, gendarmerie, fire brigade, apart');
    } else {
      expect(rects[i].top, greaterThan(rects[i - 1].bottom), reason: 'police, gendarmerie, fire brigade, one under the other');
    }
  }
}

void main() {
  late _Dialer dialer;
  late UrlLauncherPlatform original;
  setUp(() {
    original = UrlLauncherPlatform.instance;
    dialer = _Dialer();
    UrlLauncherPlatform.instance = dialer;
  });
  tearDown(() => UrlLauncherPlatform.instance = original);

  test('signalement rapide d’une course : reservationKind ride, jamais acknowledged ; voyage : le corps d’avant', () => _realHttp(() async {
    final session = fixture.grant();
    final (client, bodies) = await _serve(201, _incident('lost_item'));
    final view = await client.reportIncident(session, _context, randomLoginId(), _rideId, 'lost_item', _lostBag,
        reservationKind: 'ride');
    expect(view.reservationKind, 'ride');
    expect(incidentCategories[view.category], 'Objet oublié');
    expect(bodies.last, {'reservationId': _rideId, 'category': 'lost_item', 'description': _lostBag, 'reservationKind': 'ride'});
    await client.reportIncident(session, _context, randomLoginId(), _rideId, 'delay', 'Départ avec une heure de retard.');
    expect(bodies.last, {'reservationId': _rideId, 'category': 'delay', 'description': 'Départ avec une heure de retard.'},
        reason: 'a voyage keeps the body older servers know');
    await client.reportIncident(session, _context, randomLoginId(), _rideId, 'payment', 'Motif\u00a0: Payé deux fois\n$_extra',
        reservationKind: 'ride', acknowledged: true);
    expect(bodies.last, {'reservationId': _rideId, 'category': 'payment', 'description': 'Motif\u00a0: Payé deux fois\n$_extra',
      'reservationKind': 'ride', 'acknowledged': true});
    await expectLater(client.reportIncident(session, _context, randomLoginId(), _rideId, 'safety', _lostBag,
        reservationKind: 'ride', acknowledged: true), throwsA(isA<PhotoProblem>()), reason: 'the warning belongs to a dispute only');
    await expectLater(client.reportIncident(session, _context, randomLoginId(), _rideId, 'safety', _lostBag,
        reservationKind: 'taxi'), throwsA(isA<PhotoProblem>()));
    expect(bodies, hasLength(3), reason: 'nothing refused on the phone reaches the server');
  }));

  test('chaque refus du serveur garde son code (et le délai des 429) et a ses mots en français', () => _realHttp(() async {
    final session = fixture.grant();
    for (final (status, code, words) in [
      (422, 'NOT_DISPUTABLE', 'Ce paiement ne peut pas être contesté\u00a0: seule une course terminée, ou un voyage où tu es monté, peut l’être.'),
      (422, 'DISPUTE_WINDOW_CLOSED', 'Le délai est passé\u00a0: un paiement se conteste dans les 48\u202fh qui suivent la fin du trajet.'),
      (422, 'TEXT_TOO_SHORT', 'Explique ce qui s’est passé en 30 caractères au moins.'),
      (422, 'ACKNOWLEDGEMENT_REQUIRED', 'Coche la case pour confirmer que tu as lu l’avertissement.'),
      (429, 'TOO_MANY_DISPUTES', 'Tu as déjà contesté 3 paiements en 30 jours. Trop de demandes. Réessaie dans 14 minutes.'),
      (429, 'TOO_MANY_REPORTS', 'Tu as déjà envoyé 10 signalements en 24\u202fh. Trop de demandes. Réessaie dans 14 minutes.'),
    ]) {
      final (client, _) = await _serve(status, {'code': code}, headers: status == 429 ? const {'Retry-After': '840'} : const {});
      PhotoProblem? problem;
      try {
        await client.reportIncident(session, _context, randomLoginId(), _rideId, 'payment', 'Motif\u00a0: Payé deux fois\n$_extra',
            reservationKind: 'ride', acknowledged: true);
      } on PhotoProblem catch (refused) {
        problem = refused;
      }
      expect(problem?.code, code);
      expect(problem?.retryAfter, status == 429 ? const Duration(seconds: 840) : null, reason: code);
      expect(incidentRefusalText(problem!, payment: true), words, reason: code);
    }
    expect(incidentRefusalText(const PhotoProblem(PhotoFailure.tooManyAttempts, 'TOO_MANY_REPORTS')),
        'Tu as déjà envoyé 10 signalements en 24\u202fh. Réessaie plus tard.', reason: 'without Retry-After, the usual words');
  }));

  test('trajet non payé ou trop ancien : le code du serveur est gardé et a ses mots', () => _realHttp(() async {
    final session = fixture.grant();
    for (final (code, report, dispute) in [
      ('NOT_REPORTABLE', 'Tu pourras signaler un problème une fois le trajet payé.',
          'Ce trajet n’a pas été payé\u00a0: il n’y a pas de paiement à contester.'),
      ('REPORT_WINDOW_CLOSED', 'Ce trajet date de plus de 30 jours\u00a0: écris à l’assistance Ouimoon.',
          'Ce trajet date de plus de 30 jours\u00a0: écris à l’assistance Ouimoon.'),
    ]) {
      final (client, _) = await _serve(422, {'code': code});
      PhotoProblem? problem;
      try {
        await client.reportIncident(session, _context, randomLoginId(), _rideId, 'lost_item', _lostBag, reservationKind: 'ride');
      } on PhotoProblem catch (refused) {
        problem = refused;
      }
      expect(problem?.code, code);
      expect(incidentRefusalText(problem!), report, reason: code);
      expect(incidentRefusalText(problem, payment: true), dispute, reason: code);
    }
  }));

  test('signalement complété : « existing » lu (absent ou nul = faux), un autre type refusé', () => _realHttp(() async {
    expect(IncidentView.parse(_incident('lost_item')).existing, isFalse, reason: 'an older server does not say it');
    expect(IncidentView.parse({..._incident('lost_item'), 'existing': null}).existing, isFalse);
    expect(IncidentView.parse({..._incident('lost_item'), 'existing': false}).existing, isFalse);
    expect(IncidentView.parse({..._incident('lost_item'), 'existing': true}).existing, isTrue);
    expect(IncidentView.parse({..._incident('lost_item', kind: null), 'existing': true}).existing, isTrue);
    for (final bad in <Object?>['true', 1]) {
      expect(() => IncidentView.parse({..._incident('lost_item'), 'existing': bad}), throwsA(isA<PhotoProblem>()), reason: '$bad');
    }
    expect(() => IncidentView.parse({..._incident('lost_item'), 'existing': true, 'otherParty': 'Paul Etoa'}),
        throwsA(isA<PhotoProblem>()));
    final (client, _) = await _serve(200, {..._incident('delay'), 'existing': true});
    final view = await client.reportIncident(fixture.grant(), _context, randomLoginId(), _rideId, 'lost_item', _lostBag,
        reservationKind: 'ride');
    expect(view.existing, isTrue);
    expect(reportSentText(view, 'vehicle'), reportCompletedText);
    expect(reportSentText(IncidentView.parse({..._incident('lost_item'), 'existing': true}), 'lost_item'), reportCompletedText,
        reason: 'the same type, yet completed: never a plain success');
    expect(reportSentText(IncidentView.parse(_incident('lost_item')), 'lost_item'), 'Signalement envoyé à l’assistance Ouimoon.');
    expect(reportSentText(IncidentView.parse(_incident('safety')), 'lost_item'),
        'Tu as déjà un signalement en cours pour ce trajet\u00a0: l’assistance Ouimoon le suit. Écris-lui dans son suivi.',
        reason: 'an older server: recognised by the other type');
  }));

  test('suivi : nouvelles catégories, course ou voyage, messages de la finance montrés tels qu’ils arrivent', () {
    final view = IncidentView.parse(_incident('delay', messages: [
      _message('report', 'client', 'Le chauffeur est arrivé avec 40 minutes de retard.'),
      _message('decision', 'assistance', 'Retard confirmé par le trajet.', decision: 'refund_review'),
      _message('refund', 'finance', 'Remboursement accordé\u00a0: 370\u00a0F ajoutés à ton crédit Ouimoon.'),
    ]));
    expect(incidentCategories[view.category], 'Retard');
    expect(view.reservationKind, 'ride');
    expect(view.messages.map(incidentLine), [
      'Client\u00a0: Le chauffeur est arrivé avec 40 minutes de retard.',
      'Assistance Ouimoon – décision\u00a0: Remboursement à étudier · Retard confirmé par le trajet.',
      'Ouimoon\u00a0: Remboursement accordé\u00a0: 370\u00a0F ajoutés à ton crédit Ouimoon.',
    ]);
    // Opened after a silence (1 January 2027): the client wrote nothing, and is not shown as its author.
    expect(incidentLine(IncidentView.parse(_incident('payment', messages: [_message('report', 'client',
        'Le client n’a pas répondu à la question « Es-tu bien arrivé ? ». Le chauffeur a terminé la course à 40\u00a0m de l’arrivée.')])).messages.single),
        startsWith('Ouimoon\u00a0: Le client n’a pas répondu'));
    expect(IncidentView.parse(_incident('other', kind: null)).reservationKind, isNull, reason: 'a server that does not say it');
    expect(() => IncidentView.parse(_incident('other', kind: 'taxi')), throwsA(isA<PhotoProblem>()));
    expect(() => IncidentView.parse(_incident('fraud')), throwsA(isA<PhotoProblem>()));
    expect(() => IncidentView.parse(_incident('other', messages: [_message('report', 'Client <b>', 'Bonjour')])),
        throwsA(isA<PhotoProblem>()));
  });

  test('historique : la fin de la course est lue quand le serveur la donne, jamais avant le début', () {
    final rides = PastRideView.parseList([
      _past('a1111111-2222-4333-8444-555555555555', 370, 'finished', const Duration(hours: 50), endedAgo: const Duration(hours: 47)),
      _past('b1111111-2222-4333-8444-555555555555', 740, 'finished', const Duration(hours: 2)),
    ]);
    expect(rides.first.endedAt, isNotNull);
    expect(rides.last.endedAt, isNull);
    expect(() => PastRideView.parseList([_past('a1111111-2222-4333-8444-555555555555', 370, 'finished', const Duration(hours: 2),
        endedAgo: const Duration(hours: 3))]), throwsA(isA<PhotoProblem>()));
  });

  testWidgets('course payée sur un 320 × 568 : « Urgence » au-dessus du panneau, la feuille appelle le 117, le 113 puis le 118',
      (tester) async {
    final (login, _) = await _openRide(tester, 'confirmed', size: const Size(320, 568), inShell: true);
    final button = find.byKey(const Key('urgence'));
    expect(button, findsOneWidget);
    final rect = tester.getRect(button);
    expect((Offset.zero & const Size(320, 568)).intersect(rect), rect, reason: 'whole, on the screen');
    expect(rect.height, greaterThanOrEqualTo(48), reason: 'a target big enough for a thumb');
    final panel = tester.getRect(find.ancestor(of: find.text('Ton chauffeur arrive'), matching: find.byType(SingleChildScrollView)).first);
    expect(rect.bottom, lessThanOrEqualTo(panel.top), reason: 'over the map, never over the ride information');
    expect(rect.bottom, lessThanOrEqualTo(tester.getRect(find.byType(FloatingTabs)).top), reason: 'never under the tabs');
    expect(tester.takeException(), isNull);
    await tester.tap(button);
    await settle(tester);
    _expectCallButtonsInView(tester, const Size(320, 568), sideways: false);
    await tester.tap(find.text('Appeler la police (117)'));
    await settle(tester);
    expect(dialer.calls, ['tel:117']);
    expect(find.byKey(const Key('numero-urgence')), findsNothing, reason: 'the dialer opened');
    await tester.tap(find.text('Appeler la gendarmerie (113)'));
    await settle(tester);
    expect(dialer.calls, ['tel:117', 'tel:113']);
    await tester.tap(find.text('Appeler les pompiers (118)'));
    await settle(tester);
    expect(dialer.calls, ['tel:117', 'tel:113', 'tel:118']);
    expect(tester.takeException(), isNull);
    await _close(tester, login);
  });

  testWidgets('téléphone couché, 568 × 320 : les trois boutons côte à côte, en entier sans défiler ; le 118 se compose à la main '
      'si l’appel ne s’ouvre pas', (tester) async {
    tester.view.physicalSize = const Size(568, 320);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Center(child: UrgencyButton()))));
    await tester.tap(find.byKey(const Key('urgence')));
    await tester.pumpAndSettle();
    _expectCallButtonsInView(tester, const Size(568, 320), sideways: true);
    for (final (label, link) in [
      ('Appeler la police (117)', 'tel:117'),
      ('Appeler la gendarmerie (113)', 'tel:113'),
      ('Appeler les pompiers (118)', 'tel:118'),
    ]) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(dialer.calls.last, link, reason: label);
    }
    expect(dialer.calls, ['tel:117', 'tel:113', 'tel:118'], reason: 'each button its own number, once');
    dialer.opens = false;
    await tester.tap(find.text('Appeler les pompiers (118)'));
    await tester.pumpAndSettle();
    expect(dialer.calls.last, 'tel:118');
    expect(tester.widget<SelectableText>(find.byKey(const Key('numero-urgence'))).data, '118');
    expect(tester.takeException(), isNull);
  });

  testWidgets('appel impossible : le numéro s’affiche en grand pour le composer à la main', (tester) async {
    final (login, _) = await _openRide(tester, 'boarded');
    dialer.opens = false;
    await tester.tap(find.byKey(const Key('urgence')));
    await settle(tester);
    await tester.tap(find.text('Appeler la gendarmerie (113)'));
    await settle(tester);
    expect(dialer.calls, ['tel:113']);
    expect(find.text('L’appel n’a pas pu s’ouvrir. Compose ce numéro sur ton téléphone\u00a0:'), findsOneWidget);
    expect(tester.widget<SelectableText>(find.byKey(const Key('numero-urgence'))).data, '113');
    await _close(tester, login);
  });

  testWidgets('clavier : Tab atteint « Urgence », Entrée ouvre la feuille', (tester) async {
    final (login, _) = await _openRide(tester, 'driver_arrived');
    bool onUrgency() {
      final focused = FocusManager.instance.primaryFocus?.context;
      var inside = false;
      focused?.visitAncestorElements((e) {
        inside = e.widget.key == const Key('urgence');
        return !inside;
      });
      return inside;
    }
    for (var i = 0; i < 30 && !onUrgency(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(onUrgency(), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(find.text('Appeler la police (117)'), findsOneWidget);
    await _close(tester, login);
  });

  testWidgets('« Urgence » seulement de la course payée à sa fin ; « Signaler un problème » aussi après, jamais sans paiement',
      (tester) async {
    for (final (state, urgency, report) in [
      ('awaiting_payment', false, false),
      ('confirmed', true, true),
      ('driver_arrived', true, true),
      ('boarded', true, true),
      ('finished', false, true),
      ('client_absent', false, true),
      ('expired', false, false),
    ]) {
      final (login, _) = await _openRide(tester, state);
      expect(find.byKey(const Key('urgence')), urgency ? findsOneWidget : findsNothing, reason: state);
      expect(find.text('Signaler un problème'), report ? findsOneWidget : findsNothing, reason: state);
      await _close(tester, login);
    }
  });

  testWidgets('signaler pendant la course : type et texte, envoyé en reservationKind ride sans acknowledged', (tester) async {
    final (login, server) = await _openRide(tester, 'boarded');
    await _tapText(tester, 'Signaler un problème');
    final send = find.widgetWithText(FilledButton, 'Envoyer');
    // Never a grey button: it says what is missing and nothing leaves (founder, 16 December 2026).
    await tester.tap(send);
    await settle(tester);
    expect(find.text('Choisis d’abord le problème, en haut.'), findsOneWidget);
    expect(server.reports, isEmpty, reason: 'a type and a text first');
    expect(find.text('Paiement'), findsNothing, reason: 'the payment is contested from Activité only');
    await tester.tap(find.text('Objet oublié'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('objet-bag')));
    await tester.enterText(find.widgetWithText(TextField, 'Ce qui s’est passé'), _lostBag);
    await tester.pump();
    server.reportProblem = const PhotoProblem(PhotoFailure.tooManyAttempts, 'TOO_MANY_REPORTS', Duration(minutes: 30));
    await tester.tap(send);
    await settle(tester);
    expect(find.text('Tu as déjà envoyé 10 signalements en 24\u202fh. Trop de demandes. Réessaie dans 30 minutes.'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Ce qui s’est passé'), findsOneWidget, reason: 'the form stays filled in');
    server.reportProblem = null;
    await tester.tap(send);
    await settle(tester);
    expect(server.reports.last, (_rideId, 'lost_item', _lostBag, 'ride', false));
    expect(find.text('Signalement envoyé à l’assistance Ouimoon.'), findsOneWidget);
    await _close(tester, login);
  });

  testWidgets('signalement déjà fait sur la course : la personne apprend que rien de neuf n’est parti, pas un simple envoi',
      (tester) async {
    final (login, server) = await _openRide(tester, 'finished');
    server.reportExisting = true;
    await _tapText(tester, 'Signaler un problème');
    await tester.tap(find.text('Retard'));
    await tester.enterText(find.widgetWithText(TextField, 'Ce qui s’est passé'), 'Le chauffeur est arrivé avec 40 minutes de retard.');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Envoyer'));
    await settle(tester);
    expect(server.reports.single.$2, 'delay');
    expect(find.text(reportCompletedText), findsOneWidget);
    expect(reportCompletedText, contains('ce nouveau message n’a pas été envoyé'),
        reason: 'the server answers with the first report and records nothing new');
    expect(find.text('Signalement envoyé à l’assistance Ouimoon.'), findsNothing);
    await _close(tester, login);
  });

  testWidgets('signalement refusé : course pas encore payée, ou de plus de 30 jours', (tester) async {
    final (login, server) = await _openRide(tester, 'boarded');
    await _tapText(tester, 'Signaler un problème');
    await tester.tap(find.text('Objet oublié'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('objet-bag')));
    await tester.enterText(find.widgetWithText(TextField, 'Ce qui s’est passé'), _lostBag);
    await tester.pump();
    for (final (code, words) in [
      ('NOT_REPORTABLE', 'Tu pourras signaler un problème une fois le trajet payé.'),
      ('REPORT_WINDOW_CLOSED', 'Ce trajet date de plus de 30 jours\u00a0: écris à l’assistance Ouimoon.'),
    ]) {
      server.reportProblem = PhotoProblem(PhotoFailure.invalidResponse, code);
      await tester.tap(find.widgetWithText(FilledButton, 'Envoyer'));
      await settle(tester);
      expect(find.text(words), findsOneWidget, reason: code);
    }
    expect(find.widgetWithText(TextField, 'Ce qui s’est passé'), findsOneWidget, reason: 'the form stays filled in');
    await _close(tester, login);
  });

  testWidgets('chauffeur : « Urgence » pendant la course, et « Signaler un problème » sur sa course', (tester) async {
    final (login, server) = await _signedIn(tester,
        (s) => DriverFixture(s)..offers = 0..accepted.add(_rideId)..rideState = 'boarded', const Size(900, 2000));
    await tester.pumpWidget(MaterialApp(home: DriverRidePage(login: login, mapBuilder: _map,
        readPosition: () async => const RidePoint(3.8601, 11.5202), openLink: (_) async => true,
        pollEvery: null, presenceEvery: null, followEvery: null)));
    await settle(tester);
    await tester.tap(find.byKey(const Key('urgence')));
    await settle(tester);
    await tester.tap(find.text('Appeler la gendarmerie (113)'));
    await settle(tester);
    expect(dialer.calls, ['tel:113']);
    await tester.tap(find.text('Fermer'));
    await settle(tester);
    await tester.tap(find.byTooltip('Ouvrir le panneau de conduite'));
    await settle(tester);
    await _tapText(tester, 'Signaler un problème');
    await tester.tap(find.text('Sécurité'));
    await tester.pump();
    expect(find.text('En danger maintenant\u00a0? Appelle la police (117), la gendarmerie (113) ou les pompiers (118).'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Ce qui s’est passé'), 'Le client a menacé de me frapper.');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Envoyer'));
    await settle(tester);
    expect(server.reports.single, (_rideId, 'safety', 'Le client a menacé de me frapper.', 'ride', false));
    await _close(tester, login);
  });

  testWidgets('Activité : contester le paiement, seulement une course terminée et dans les 48 h après sa fin', (tester) async {
    final (login, server) = await _openActivity(tester, (s) {
      s.past = [
        _past('a1111111-2222-4333-8444-555555555555', 370, 'finished', const Duration(hours: 2)),
        _past('b1111111-2222-4333-8444-555555555555', 740, 'finished', const Duration(hours: 50)),
        _past('c1111111-2222-4333-8444-555555555555', 555, 'client_absent', const Duration(hours: 1)),
        _past('d1111111-2222-4333-8444-555555555555', 1110, 'finished', const Duration(hours: 50), endedAgo: const Duration(hours: 47)),
      ];
      s.reservations.add({...reservationJson(s.voyageId, state: 'boarded'),
        'boardingAt': iso(DateTime.now().subtract(const Duration(hours: 3)))});
    });
    for (final (line, dispute) in [
      ('370\u00a0F · Terminée', true),
      ('740\u00a0F · Terminée', false),
      ('555\u00a0F · Absent au départ', false),
      ('1 110\u00a0F · Terminée', true),
      ('12 000\u00a0F · Terminée', true),
    ]) {
      await _openLine(tester, line);
      expect(find.text('Signaler un problème'), findsOneWidget, reason: line);
      expect(find.text('Contester le paiement'), dispute ? findsOneWidget : findsNothing, reason: line);
      await _back(tester);
    }
    expect(server.reports, isEmpty);
    await _close(tester, login);
  });

  testWidgets('contester le paiement : motif, compteur en direct, 30 caractères au moins, case obligatoire', (tester) async {
    final (login, server) = await _openActivity(tester, (s) =>
        s.past = [_past('a1111111-2222-4333-8444-555555555555', 370, 'finished', const Duration(hours: 2))]);
    await _openLine(tester, '370\u00a0F · Terminée');
    await _tapText(tester, 'Contester le paiement');
    expect(find.text('0 / 30 caractères minimum'), findsOneWidget);
    await tester.tap(find.text('Payé deux fois'));
    final field = find.widgetWithText(TextField, 'Ce qui s’est passé, en détail');
    await tester.enterText(field, '  Trop cher payé  ');
    await tester.pump();
    expect(find.text('14 / 30 caractères minimum'), findsOneWidget, reason: 'spaces at either end do not count');
    await _tapText(tester, 'Envoyer la contestation');
    expect(find.text('Explique ce qui s’est passé en 30 caractères au moins.'), findsOneWidget);
    await tester.enterText(field, _extra);
    await tester.pump();
    expect(find.text('${_extra.length} caractères'), findsOneWidget);
    await _tapText(tester, 'Envoyer la contestation');
    expect(find.text('Coche la case pour confirmer que tu as lu l’avertissement.'), findsOneWidget);
    expect(server.reports, isEmpty, reason: 'nothing is sent before the box is ticked');
    await tester.tap(find.text('Je sais qu’un faux signalement peut entraîner une revue de mon compte.'));
    await tester.pump();
    await _tapText(tester, 'Envoyer la contestation');
    expect(server.reports.single, ('a1111111-2222-4333-8444-555555555555', 'payment', 'Motif\u00a0: Payé deux fois\n$_extra', 'ride', true));
    expect(find.text('Contestation envoyée à l’assistance Ouimoon. Sa réponse s’affichera dans le suivi ci-dessous.'), findsOneWidget);
    expect(find.text('Suivi'), findsOneWidget);
    expect(find.text('Paiement · en examen'), findsOneWidget, reason: 'the dispute in the same follow-up as the other incidents');
    await _close(tester, login);
  });

  testWidgets('contestation déjà faite sur ce trajet : jamais « Contestation envoyée »', (tester) async {
    final (login, server) = await _openActivity(tester, (s) =>
        s.past = [_past('a1111111-2222-4333-8444-555555555555', 370, 'finished', const Duration(hours: 2))]);
    server.reportExisting = true;
    await _openLine(tester, '370\u00a0F · Terminée');
    await _tapText(tester, 'Contester le paiement');
    await tester.tap(find.text('Payé deux fois'));
    await tester.enterText(find.widgetWithText(TextField, 'Ce qui s’est passé, en détail'), _extra);
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await _tapText(tester, 'Envoyer la contestation');
    expect(server.reports.single.$2, 'payment');
    expect(find.text(disputeCompletedText), findsOneWidget);
    expect(find.text(reportCompletedText), findsNothing, reason: 'a dispute found again is told as a dispute');
    expect(find.textContaining('Contestation envoyée'), findsNothing);
    await _close(tester, login);
  });

  testWidgets('pas d’espèces (fondateur, 9 décembre) : le client signale un chauffeur qui demande des espèces', (tester) async {
    const ride = 'c1111111-2222-4333-8444-555555555555';
    final (login, server) = await _openActivity(tester, (s) => s.past = [_past(ride, 370, 'finished', const Duration(hours: 2))]);
    await _openLine(tester, '370\u00a0F · Terminée');
    await _quickReport(tester, 'Espèces demandées', 'Le chauffeur m’a demandé 500\u00a0F en espèces en plus.');
    expect(server.reports.single, (ride, 'cash_request', 'Le chauffeur m’a demandé 500\u00a0F en espèces en plus.', 'ride', false));
    expect(find.text('Signalement envoyé à l’assistance Ouimoon.'), findsOneWidget);
  });

  testWidgets('V52 : un signalement n’empêche pas de contester le paiement du même trajet, ni l’inverse', (tester) async {
    const first = 'a1111111-2222-4333-8444-555555555555', second = 'b1111111-2222-4333-8444-555555555555';
    final (login, server) = await _openActivity(tester, (s) => s.past = [
      _past(first, 370, 'finished', const Duration(hours: 2)),
      _past(second, 740, 'finished', const Duration(hours: 3)),
    ]);
    // A problem first, then the payment of the same ride.
    await _openLine(tester, '370\u00a0F · Terminée');
    await _quickReport(tester, 'Retard', 'Le chauffeur est arrivé avec 40 minutes de retard.');
    expect(find.text('Signalement envoyé à l’assistance Ouimoon.'), findsOneWidget);
    expect(find.text('Retard · en examen'), findsOneWidget);
    expect(find.text('Contester le paiement'), findsOneWidget, reason: 'a problem report never hides the dispute');
    await _dispute(tester, 'Payé deux fois');
    expect(find.text('Contestation envoyée à l’assistance Ouimoon. Sa réponse s’affichera dans le suivi ci-dessous.'), findsOneWidget);
    expect(find.text('Retard · en examen'), findsOneWidget);
    expect(find.text('Paiement · en examen'), findsOneWidget, reason: 'both in the same follow-up');
    await _back(tester);
    // The payment first, then a problem on the other ride.
    await _openLine(tester, '740\u00a0F · Terminée');
    await _dispute(tester, 'Le chauffeur a demandé plus');
    expect(find.text('Contestation envoyée à l’assistance Ouimoon. Sa réponse s’affichera dans le suivi ci-dessous.'), findsOneWidget);
    expect(find.text('Signaler un problème'), findsOneWidget, reason: 'a dispute never hides the quick report');
    await _quickReport(tester, 'Objet oublié', _lostBag);
    expect(find.text('Signalement envoyé à l’assistance Ouimoon.'), findsOneWidget);
    expect(find.text('Objet oublié · en examen'), findsOneWidget);
    expect(find.text('Paiement · en examen'), findsOneWidget);
    expect([for (final r in server.reports) (r.$1, r.$2, r.$5)],
        [(first, 'delay', false), (first, 'payment', true), (second, 'payment', true), (second, 'lost_item', false)]);
    await _close(tester, login);
  });

  // Founder, 6 December 2026 (« Plus d’argent, le reste oui »): once a payment dispute of a trip is closed by a final
  // decision, nobody contests that payment again; every other report stays possible.
  Map<String, Object?> closedPayment(String ride) => {
    ..._incident('payment', messages: [_message('report', 'client', _extra), _message('decision', 'assistance', null, decision: 'no_action')]),
    'reservationId': ride, 'state': 'decided', 'viewerRole': 'driver', 'decisionFinal': true,
  };

  testWidgets('« Plus d’argent, le reste oui » : un paiement clos ne se conteste plus, un autre problème se signale encore', (tester) async {
    const ride = 'a1111111-2222-4333-8444-555555555555';
    final (login, server) = await _openActivity(tester, (s) {
      s.past = [_past(ride, 370, 'finished', const Duration(hours: 2))];
      s.incidents.add(closedPayment(ride));
    });
    await _openLine(tester, '370\u00a0F · Terminée');
    expect(find.text('Contester le paiement'), findsNothing, reason: 'the payment of this trip has a final decision');
    expect(find.byKey(const Key('paiement-definitif')), findsOneWidget);
    expect(find.text(paymentFinalText), findsOneWidget);
    expect(find.text('Paiement · décision définitive'), findsOneWidget, reason: 'the closed dispute in the follow-up');
    await _quickReport(tester, 'Objet oublié', _lostBag);
    expect(find.text('Signalement envoyé à l’assistance Ouimoon.'), findsOneWidget);
    expect(server.reports.single, (ride, 'lost_item', _lostBag, 'ride', false));
    await _close(tester, login);
  });

  testWidgets('paiement clos entre-temps : la contestation refusée le dit, puis Activité ne la propose plus', (tester) async {
    const ride = 'a1111111-2222-4333-8444-555555555555';
    final (login, server) = await _openActivity(tester, (s) => s.past = [_past(ride, 370, 'finished', const Duration(hours: 2))]);
    await _openLine(tester, '370\u00a0F · Terminée');
    expect(find.text('Contester le paiement'), findsOneWidget);
    // The other party's dispute is closed meanwhile; the server refuses this one.
    server.reportProblem = const PhotoProblem(PhotoFailure.invalidResponse, 'PAYMENT_DECISION_FINAL');
    server.incidents.add(closedPayment(ride));
    await _dispute(tester, 'Payé deux fois');
    expect(find.text(paymentFinalRefusalText), findsOneWidget);
    expect(server.reports.single.$2, 'payment');
    await _back(tester);
    expect(find.text('Contester le paiement'), findsNothing, reason: 'the follow-up read again shows the payment closed');
    expect(find.text(paymentFinalText), findsOneWidget);
    expect(find.text('Signaler un problème'), findsOneWidget);
    await _close(tester, login);
  });

  testWidgets('V52 : un second signalement, ou une seconde contestation, du même trajet retrouve le premier', (tester) async {
    final (login, server) = await _openActivity(tester, (s) =>
        s.past = [_past('a1111111-2222-4333-8444-555555555555', 370, 'finished', const Duration(hours: 2))]);
    await _openLine(tester, '370\u00a0F · Terminée');
    await _quickReport(tester, 'Retard', 'Le chauffeur est arrivé avec 40 minutes de retard.');
    await _quickReport(tester, 'Véhicule', 'La portière arrière ne fermait pas.');
    expect(find.text(reportCompletedText), findsOneWidget, reason: 'another type, the same class: the first report answers');
    expect(find.text('Retard · en examen'), findsOneWidget);
    expect(find.text('Véhicule · en examen'), findsNothing, reason: 'nothing new was opened');
    await _dispute(tester, 'Payé deux fois');
    expect(find.text('Contestation envoyée à l’assistance Ouimoon. Sa réponse s’affichera dans le suivi ci-dessous.'), findsOneWidget,
        reason: 'the report already there is of the other class');
    await _dispute(tester, 'Montant différent du prix affiché');
    expect(find.text(disputeCompletedText), findsOneWidget);
    expect(find.text('Paiement · en examen'), findsOneWidget);
    expect(find.text('Retard · en examen'), findsOneWidget);
    expect(server.reports, hasLength(4));
    await _close(tester, login);
  });

  test('V52 : les mots suivent la classe de l’incident rendu, y compris d’un serveur plus ancien', () => _realHttp(() async {
    // V128 (31 December 2026): a lost item and a danger each keep their own place beside the other problems.
    const apart = {'payment', 'lost_item', 'safety'};
    expect({for (final c in apart) incidentClass(c)}, hasLength(3));
    for (final category in incidentCategories.keys.where((c) => !apart.contains(c))) {
      expect(incidentClass(category), 'other', reason: category);
    }
    IncidentView view(String category, {bool? existing}) =>
        IncidentView.parse({..._incident(category), 'existing': ?existing, if (existing == true) 'idempotentReplay': true});
    const other = 'Tu as déjà un signalement en cours pour ce trajet\u00a0: l’assistance Ouimoon le suit. Écris-lui dans son suivi.';
    const disputed = 'Contestation envoyée à l’assistance Ouimoon. Sa réponse s’affichera dans le suivi ci-dessous.';
    expect(reportSentText(view('delay', existing: false), 'delay'), 'Signalement envoyé à l’assistance Ouimoon.');
    expect(reportSentText(view('delay', existing: true), 'vehicle'), reportCompletedText);
    expect(reportSentText(view('payment', existing: true), 'vehicle'), other,
        reason: 'a server from before V52 answered a report with the dispute: nothing new was recorded');
    expect(disputeSentText(view('payment', existing: false)), disputed);
    expect(disputeSentText(view('payment')), disputed, reason: 'a server that does not say it');
    expect(disputeSentText(view('payment', existing: true)), disputeCompletedText);
    expect(disputeSentText(view('delay', existing: true)), other, reason: 'a server from before V52 found the report instead');
    expect(disputeSentText(view('delay')), other);
    // The server's own answer to a dispute found again: 200, the first dispute, idempotentReplay and existing true.
    final (client, bodies) = await _serve(200, {..._incident('payment'), 'idempotentReplay': true, 'existing': true});
    final found = await client.reportIncident(fixture.grant(), _context, randomLoginId(), _rideId, 'payment',
        'Motif\u00a0: Payé deux fois\n$_extra', reservationKind: 'ride', acknowledged: true);
    expect(found.existing, isTrue);
    expect(disputeSentText(found), disputeCompletedText);
    expect(bodies.single['acknowledged'], isTrue);
  }));

  // Second review of 6 December 2026 (L-5): 20 messages per person and incident, then 422 MESSAGE_LIMIT_REACHED.
  testWidgets('course simulée du 11 décembre : la réponse de l’assistance arrive sur la page ouverte, sans « Sans suite »',
      (tester) async {
    final (login, server) = await _openActivity(tester, (s) =>
        s.past = [_past('a1111111-2222-4333-8444-555555555555', 370, 'finished', const Duration(hours: 2))]);
    await _openLine(tester, '370\u00a0F · Terminée');
    await _quickReport(tester, 'Objet oublié', 'J’ai oublié mon parapluie noir sur la banquette arrière.');
    expect(find.text('Objet oublié · en examen'), findsOneWidget);
    final first = server.incidents.last;
    server.incidents[server.incidents.length - 1] = {...first, 'state': 'decided', 'version': 2, 'messages': [
      ...(first['messages'] as List),
      _message('decision', 'assistance', 'Nous avons prévenu ton chauffeur\u00a0: il te rendra ton parapluie.', decision: 'no_action'),
    ]};
    await tester.pump(const Duration(seconds: 31));
    await settle(tester);
    expect(find.text('Objet oublié · décidé'), findsOneWidget, reason: 'read again while the page stays open');
    expect(find.text('Assistance Ouimoon\u00a0: Nous avons prévenu ton chauffeur\u00a0: il te rendra ton parapluie.'), findsOneWidget);
    expect(find.textContaining('Sans suite'), findsNothing);
    await _close(tester, login);
  });

  test('le suivi dit que l’autre personne a écrit à l’assistance, jamais quoi', () {
    const reserved = '[texte réservé à l’assistance]';
    final view = IncidentView.parse(_incident('lost_item', messages: [
      _message('report', 'client', reserved), _message('reply', 'driver', reserved), _message('contest', 'client', reserved), _message('contest', 'driver', reserved),
      _message('reply', 'driver', 'Je regarde ce soir.')]));
    expect(view.messages.map(incidentLine), ['Le client a écrit à l’assistance.', 'Le chauffeur a écrit à l’assistance.', 'Le client conteste la décision.',
      'Le chauffeur conteste la décision.', 'Chauffeur\u00a0: Je regarde ce soir.']);
  });

  test('« Sans suite » reste dit sur un litige de paiement, pas sur un objet oublié', () {
    final decision = IncidentView.parse(_incident('payment', messages: [
        _message('decision', 'assistance', 'Prix conforme au trajet.', decision: 'no_action')])).messages.single;
    expect(incidentLine(decision, category: 'payment'), 'Assistance Ouimoon – décision\u00a0: Sans suite · Prix conforme au trajet.');
    expect(incidentLine(decision, category: 'lost_item'), 'Assistance Ouimoon\u00a0: Prix conforme au trajet.');
    expect(incidentLine(decision), 'Assistance Ouimoon – décision\u00a0: Sans suite · Prix conforme au trajet.');
  });

  /// The review of 31 December 2026: the phone said « ouvre Activité », and fifteen rides looked alike.
  testWidgets('Activité : un signe dit sur quelle course répondre, et disparaît une fois la réponse écrite', (tester) async {
    FlutterSecureStorage.setMockInitialValues({}); // the phone's own store, played here
    Map<String, Object?> on(String ride, String category, List<(String, String, Duration)> lines, {String state = 'open', String viewer = 'client'}) => {
      ..._incident(category, messages: [for (final (kind, role, ago) in lines) {..._message(kind, role, role == viewer ? 'Mes mots' : 'Réponse'),
        'decision': kind == 'decision' ? 'no_action' : null, 'at': DateTime.now().toUtc().subtract(ago).toIso8601String()}]),
      'incidentId': ride.replaceRange(0, 1, 'e'), 'reservationId': ride, 'state': state, 'viewerRole': viewer};
    String ride(String letter) => '${letter}1111111-2222-4333-8444-555555555555';
    const recent = Duration(hours: 1), old = Duration(days: 3);
    final (login, server) = await _openActivity(tester, (s) {
      s.past = [for (final (i, l) in 'abcdf9'.split('').indexed) _past(ride(l), 400 + i, 'finished', Duration(hours: i + 1))];
      s.incidents.addAll([
        on(ride('a'), 'lost_item', [('report', 'driver', recent)]),
        on(ride('b'), 'lost_item', [('report', 'client', old), ('decision', 'assistance', recent)], state: 'decided'),
        on(ride('c'), 'behaviour', [('report', 'client', old), ('decision', 'assistance', old)], state: 'decided'),
        on(ride('d'), 'lost_item', [('report', 'client', recent)]),
        on(ride('f'), 'behaviour', [('report', 'driver', recent)]),
        on(ride('9'), 'behaviour', [('report', 'driver', recent), ('decision', 'assistance', recent)], state: 'decided'),
      ]);
    });
    Finder on1(int price, String sign) => find.descendant(of: find.ancestor(of: find.textContaining('$price\u00a0F · Terminée'), matching: find.byType(ListTile)), matching: find.text(sign));
    expect(on1(400, 'Objet trouvé\u00a0: réponds à l’assistance'), findsOneWidget);
    expect(on1(401, 'L’assistance t’a répondu'), findsOneWidget);
    expect(find.text('L’assistance t’a répondu'), findsOneWidget, reason: 'an old answer, or none, asks nothing');
    expect(on1(405, 'L’assistance a pris une décision'), findsOneWidget, reason: 'nobody answers somebody who wrote nothing');
    expect(find.textContaining('réponds à l’assistance'), findsOneWidget);
    // Answered from the ride itself: back on the list, nothing is asked any more.
    await _openLine(tester, '400\u00a0F · Terminée');
    server.incidents[0] = on(ride('a'), 'lost_item', [('report', 'driver', recent), ('reply', 'client', Duration.zero)]);
    await _back(tester);
    expect(find.textContaining('réponds à l’assistance'), findsNothing);
    // An answer that was read asks nothing any more; the next one does.
    await _openLine(tester, '401\u00a0F · Terminée');
    await _back(tester);
    expect(find.text('L’assistance t’a répondu'), findsNothing);
    server.incidents[1] = {...server.incidents[1], 'version': 9};
    unawaited(tester.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).show());
    await settle(tester);
    expect(find.text('L’assistance t’a répondu'), findsOneWidget);
    await _close(tester, login);
  });

  /// The third review of 31 December 2026: something is reported for thirty days, and the list keeps twenty or thirty rides.
  testWidgets('Activité : une réponse attendue sur une course sortie de la liste reste en haut, avec son suivi', (tester) async {
    final (login, server) = await _openActivity(tester, (s) => s.incidents.add({..._incident('lost_item', messages: [
      {..._message('report', 'driver', '[texte réservé à l’assistance]'), 'at': DateTime.now().toUtc().subtract(const Duration(hours: 1)).toIso8601String()}])}));
    expect(find.textContaining('Signalé le '), findsOneWidget);
    await _tapText(tester, 'Objet trouvé\u00a0: réponds à l’assistance');
    expect(find.text('Prix'), findsNothing, reason: 'nothing is known of that ride any more');
    expect(find.text('Signaler un problème'), findsNothing);
    expect(find.text('Le chauffeur a écrit à l’assistance.'), findsOneWidget);
    await _tapText(tester, 'Répondre');
    await tester.enterText(find.byType(TextField), 'Oui, c’est mon sac.');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Envoyer'));
    await settle(tester);
    expect(find.text('Réponse envoyée.'), findsOneWidget);
    await _back(tester);
    expect(find.textContaining('réponds à l’assistance'), findsNothing);
    expect(server.incidents, hasLength(1));
    await _close(tester, login);
  });

  testWidgets('Activité : au-delà de 20 messages sur un signalement, la limite est dite dans son suivi', (tester) async {
    final (login, server) = await _openActivity(tester, (s) =>
        s.past = [_past('a1111111-2222-4333-8444-555555555555', 370, 'finished', const Duration(hours: 2))]);
    await _openLine(tester, '370\u00a0F · Terminée');
    await _quickReport(tester, 'Retard', 'Le chauffeur est arrivé avec 40 minutes de retard.');
    expect(find.text('Retard · en examen'), findsOneWidget);
    server.messageProblem = const PhotoProblem(PhotoFailure.invalidResponse, 'MESSAGE_LIMIT_REACHED');
    await _tapText(tester, 'Répondre');
    await tester.enterText(find.byType(TextField).last, 'Il ne m’a toujours pas rappelé.');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Envoyer'));
    await settle(tester);
    expect(server.sentMessages, ['reply:Il ne m’a toujours pas rappelé.']);
    expect(find.text('Tu as atteint la limite de 20 messages pour ce signalement. L’assistance Ouimoon te répondra ici.'),
        findsOneWidget);
    expect(find.text('Réponse envoyée.'), findsNothing);
    expect(find.text('Retard · en examen'), findsOneWidget, reason: 'the follow-up stays');
    await _close(tester, login);
  });

  testWidgets('contester le paiement : chaque refus du serveur s’affiche en français', (tester) async {
    final (login, server) = await _openActivity(tester, (s) =>
        s.past = [_past('a1111111-2222-4333-8444-555555555555', 370, 'finished', const Duration(hours: 2))]);
    await _openLine(tester, '370\u00a0F · Terminée');
    await _tapText(tester, 'Contester le paiement');
    await tester.tap(find.text('Le chauffeur a demandé plus'));
    await tester.enterText(find.widgetWithText(TextField, 'Ce qui s’est passé, en détail'), _extra);
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    for (final (problem, words) in [
      (const PhotoProblem(PhotoFailure.invalidResponse, 'NOT_DISPUTABLE'),
          'Ce paiement ne peut pas être contesté\u00a0: seule une course terminée, ou un voyage où tu es monté, peut l’être.'),
      (const PhotoProblem(PhotoFailure.invalidResponse, 'DISPUTE_WINDOW_CLOSED'),
          'Le délai pour contester le paiement de cette course est passé.'),
      (const PhotoProblem(PhotoFailure.invalidResponse, 'TEXT_TOO_SHORT'), 'Explique ce qui s’est passé en 30 caractères au moins.'),
      (const PhotoProblem(PhotoFailure.invalidResponse, 'ACKNOWLEDGEMENT_REQUIRED'),
          'Coche la case pour confirmer que tu as lu l’avertissement.'),
      (const PhotoProblem(PhotoFailure.tooManyAttempts, 'TOO_MANY_DISPUTES', Duration(hours: 3)),
          'Tu as déjà contesté 3 paiements en 30 jours. Trop de demandes. Réessaie dans 3 heures.'),
      (const PhotoProblem(PhotoFailure.tooManyAttempts, 'TOO_MANY_REPORTS', Duration(seconds: 840)),
          'Tu as déjà envoyé 10 signalements en 24\u202fh. Trop de demandes. Réessaie dans 14 minutes.'),
    ]) {
      server.reportProblem = problem;
      await _tapText(tester, 'Envoyer la contestation');
      expect(find.text(words), findsOneWidget, reason: problem.code);
    }
    expect(find.text('Contester le paiement'), findsOneWidget, reason: 'still on the form, nothing lost');
    expect(server.reports.map((r) => r.$5), everyElement(isTrue));
    await _close(tester, login);
  });

  // Founder, 6 December 2026: a city ride's payment is contested until its own deadline (1 to 4 h after its end, frozen
  // by the server), a voyage seat still within 48 h, and a payment dispute is answered within 24 h.
  test('historique : l’heure limite de contestation est lue telle quelle, absente d’un serveur plus ancien, refusée mal formée', () {
    final base = _past('a1111111-2222-4333-8444-555555555555', 370, 'finished', const Duration(hours: 3),
        endedAgo: const Duration(hours: 2));
    final ended = DateTime.parse(base['endedAt']! as String), until = ended.add(const Duration(hours: 4));
    final older = PastRideView.parseList([base]).single;
    expect((older.disputeUntilSent, older.disputeUntil), (false, null), reason: 'an older server does not send it');
    final sent = PastRideView.parseList([{...base, 'disputeUntil': iso(until)}]).single;
    expect((sent.disputeUntilSent, sent.disputeUntil), (true, until));
    final none = PastRideView.parseList([{...base, 'disputeUntil': null}]).single;
    expect((none.disputeUntilSent, none.disputeUntil), (true, null), reason: 'sent, and nothing to contest');
    for (final bad in <Object?>[iso(until).replaceAll('Z', ''), '2026-12-07T14:05:00+01:00', 1765112700, true, 'demain',
        iso(ended.subtract(const Duration(minutes: 1)))]) {
      expect(() => PastRideView.parseList([{...base, 'disputeUntil': bad}]), throwsA(isA<PhotoProblem>()), reason: '$bad');
    }
    expect(() => PastRideView.parseList([{...base, 'disputeUntil': iso(until), 'disputeHours': 4}]), throwsA(isA<PhotoProblem>()),
        reason: 'any other field is still refused');
  });

  test('l’heure limite se lit à l’horloge du téléphone, écrite comme les autres heures', () {
    // A phone set to another zone read « jusqu’à 18 h 33 » under a clock at 17:23, beside a ride « à 17:20 »: one hour too many.
    final now = DateTime(2026, 12, 7, 10);
    expect(disputeUntilText(DateTime(2026, 12, 7, 14, 5).toUtc(), now), 'jusqu’à 14:05');
    expect(disputeUntilText(DateTime(2026, 12, 7, 14, 5), now.toUtc()), 'jusqu’à 14:05', reason: 'an instant');
    expect(disputeUntilText(DateTime(2026, 12, 7, 16).toUtc(), now), 'jusqu’à 16:00');
    expect(disputeUntilText(DateTime(2026, 12, 8, 0, 30).toUtc(), now), 'jusqu’à demain 00:30', reason: 'past midnight');
    expect(disputeUntilText(DateTime(2026, 12, 9, 14).toUtc(), now), 'jusqu’au 9 décembre à 14:00');
    expect(disputeUntilText(DateTime(2026, 12, 1, 0, 30).toUtc(), DateTime(2026, 11, 28, 9)), 'jusqu’au 1er décembre à 00:30');
    expect(hourHere(DateTime(2026, 12, 7, 9, 7).toUtc()), '09:07');
    expect(dayAndHourHere(DateTime(2027, 1, 1, 0, 5).toUtc()), '1er janvier à 00:05');
  });

  testWidgets('Activité : « Contester le paiement » jusqu’à l’heure limite de la course, jamais après ; 48 h d’un serveur plus '
      'ancien et pour un voyage', (tester) async {
    final now = DateTime.now();
    final open = DateTime.parse(iso(now.add(const Duration(hours: 1))));
    final (login, server) = await _openActivity(tester, (s) {
      s.past = [
        // Ended 3 h ago with a 4 h window: one hour left.
        {..._past('a1111111-2222-4333-8444-555555555555', 370, 'finished', const Duration(hours: 4),
            endedAgo: const Duration(hours: 3)), 'disputeUntil': iso(open)},
        // Ended 5 h ago with a 4 h window: closed, though the old 48 hours would still allow it.
        {..._past('b1111111-2222-4333-8444-555555555555', 740, 'finished', const Duration(hours: 6),
            endedAgo: const Duration(hours: 5)), 'disputeUntil': iso(now.subtract(const Duration(hours: 1)))},
        // A server with the field but no deadline for this ride: nothing to contest.
        {..._past('c1111111-2222-4333-8444-555555555555', 555, 'finished', const Duration(hours: 2),
            endedAgo: const Duration(hours: 1)), 'disputeUntil': null},
        // An older server: 48 hours after the end.
        _past('d1111111-2222-4333-8444-555555555555', 1110, 'finished', const Duration(hours: 30), endedAgo: const Duration(hours: 29)),
      ];
      s.reservations.add({...reservationJson(s.voyageId, state: 'boarded'),
        'boardingAt': iso(now.subtract(const Duration(hours: 3)))});
    });
    final older = DateTime.parse(server.past.last['endedAt']! as String).add(const Duration(hours: 48));
    for (final (line, until) in [
      ('370\u00a0F · Terminée', open),
      ('740\u00a0F · Terminée', null),
      ('555\u00a0F · Terminée', null),
      ('1 110\u00a0F · Terminée', older),
    ]) {
      await _openLine(tester, line);
      expect(find.text('Signaler un problème'), findsOneWidget, reason: line);
      expect(find.text('Contester le paiement'), until == null ? findsNothing : findsOneWidget, reason: line);
      if (until != null) {
        expect(tester.widget<Text>(find.byKey(const Key('delai-contestation'))).data,
            allOf(startsWith('Possible jusqu’'), contains(hourHere(until))), reason: line);
      }
      await _back(tester);
    }
    // The form of a city ride says its own deadline, never 48 h; a voyage seat keeps its 48 h.
    await _openLine(tester, '370\u00a0F · Terminée');
    await _tapText(tester, 'Contester le paiement');
    expect(find.textContaining('Ce paiement se conteste jusqu’'), findsOneWidget);
    expect(find.textContaining(hourHere(open)), findsOneWidget);
    expect(find.textContaining('48\u202fh'), findsNothing);
    await _back(tester);
    await _back(tester);
    await _openLine(tester, '12 000\u00a0F · Terminée');
    await _tapText(tester, 'Contester le paiement');
    expect(find.textContaining('Un paiement se conteste dans les 48\u202fh qui suivent la fin du trajet'), findsOneWidget);
    server.reportProblem = const PhotoProblem(PhotoFailure.invalidResponse, 'DISPUTE_WINDOW_CLOSED');
    await tester.tap(find.text('Payé deux fois'));
    await tester.enterText(find.widgetWithText(TextField, 'Ce qui s’est passé, en détail'), _extra);
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await _tapText(tester, 'Envoyer la contestation');
    expect(find.text('Le délai est passé\u00a0: un paiement se conteste dans les 48\u202fh qui suivent la fin du trajet.'), findsOneWidget,
        reason: 'a voyage keeps its 48 h');
    expect(server.reports, hasLength(1));
    await _close(tester, login);
  });

  testWidgets('voyage compté comme fait un jour après l’arrivée : contesté 48 h à partir de là, selon le serveur', (tester) async {
    final now = DateTime.now(), until = DateTime.parse(iso(now.add(const Duration(hours: 30))));
    final (login, server) = await _signedIn(tester, (s) => _DeadlineFixture(s)..access = 'none'..deadline = until, const Size(900, 2000));
    // Planned 60 hours ago: the old rule alone would offer nothing.
    server.reservations.add({...reservationJson(server.voyageId, state: 'boarded'),
      'boardingAt': iso(now.subtract(const Duration(hours: 60)))});
    await tester.pumpWidget(MaterialApp(home: HomeShell(login: login, course: const Text('carte'), voyages: const Text('voyages'))));
    await settle(tester);
    await tester.tap(find.text('Activité'));
    await settle(tester);
    await _openLine(tester, '12 000\u00a0F · Terminée');
    expect(find.text('Contester le paiement'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('delai-contestation'))).data, contains(hourHere(until)));
    await _back(tester);
    server.deadline = now.subtract(const Duration(minutes: 1));
    await _openLine(tester, '12 000\u00a0F · Terminée');
    expect(find.text('Contester le paiement'), findsNothing, reason: 'closed by the server');
    await _back(tester);
    server..deadline = until..cuts = 1;
    await _openLine(tester, '12 000\u00a0F · Terminée');
    expect(find.text('Contester le paiement'), findsNothing, reason: 'the network is cut');
    await tester.pump(const Duration(seconds: 31));
    await settle(tester);
    expect(find.text('Contester le paiement'), findsOneWidget, reason: 'asked again by itself');
    expect(find.text('Signaler un problème'), findsOneWidget);
    await _close(tester, login);
  });

  test('voyage : l’heure limite lue telle quelle, une réponse mal formée refusée', () => _realHttp(() async {
    final session = fixture.grant();
    for (final (body, want) in <(Object, DateTime?)>[
      ({'disputeUntil': '2026-12-18T08:00:00Z'}, DateTime.utc(2026, 12, 18, 8)),
      ({'disputeUntil': null}, null),
    ]) {
      expect(await (await _serve(200, body)).$1.voyageDisputeDeadline(session, _context, _rideId), want);
    }
    for (final bad in <Object>[<String, Object?>{}, {'disputeUntil': 5}, {'disputeUntil': '2026-12-18T08:00:00'},
      {'disputeUntil': null, 'x': 1}]) {
      await expectLater((await _serve(200, bad)).$1.voyageDisputeDeadline(session, _context, _rideId), throwsA(isA<PhotoProblem>()));
    }
  }));

  test('contestation : l’heure de réponse lue pour un paiement seulement, absente d’un serveur plus ancien, refusée mal formée', () {
    final payment = _incident('payment');
    expect(IncidentView.parse(payment).decisionDueAt, isNull, reason: 'an older server does not send it');
    expect(IncidentView.parse({...payment, 'decisionDueAt': null}).decisionDueAt, isNull);
    expect(IncidentView.parse({...payment, 'decisionDueAt': '2026-12-06T08:00:00Z'}).decisionDueAt, DateTime.utc(2026, 12, 6, 8));
    expect(IncidentView.parse({..._incident('delay'), 'decisionDueAt': null}).decisionDueAt, isNull, reason: 'null for other types');
    for (final bad in <Object?>['2026-12-06T08:00:00', '2026-12-06T09:00:00+01:00', '', 1765008000, true,
        '2026-12-05T07:59:59Z']) {
      expect(() => IncidentView.parse({...payment, 'decisionDueAt': bad}), throwsA(isA<PhotoProblem>()), reason: '$bad');
    }
    expect(() => IncidentView.parse({..._incident('delay'), 'decisionDueAt': '2026-12-06T08:00:00Z'}), throwsA(isA<PhotoProblem>()),
        reason: 'only a payment dispute has one');
    expect(() => IncidentView.parse({...payment, 'decisionDueAt': '2026-12-06T08:00:00Z', 'decidedBy': 'Amina Nkoulou'}),
        throwsA(isA<PhotoProblem>()), reason: 'any other field is still refused');
  });

  // Review 8, M-1 (founder, 6 December 2026): « 20e décision définitive », or closed earlier by the agent in charge.
  test('décision définitive : lue seulement vraie sur un incident décidé, absente d’un serveur plus ancien ; les mots du fondateur', () {
    final decided = {..._incident('delay'), 'state': 'decided'};
    expect(IncidentView.parse(decided).decisionFinal, isFalse, reason: 'an older server, or an incident not closed');
    expect(IncidentView.parse({...decided, 'decisionFinal': null}).decisionFinal, isFalse);
    expect(IncidentView.parse({...decided, 'decisionFinal': true}).decisionFinal, isTrue);
    for (final bad in <Object?>[false, 'true', 1, 0]) {
      expect(() => IncidentView.parse({...decided, 'decisionFinal': bad}), throwsA(isA<PhotoProblem>()), reason: '$bad');
    }
    for (final state in ['open', 'contested']) {
      expect(() => IncidentView.parse({..._incident('delay'), 'state': state, 'decisionFinal': true}), throwsA(isA<PhotoProblem>()),
          reason: 'only a decided incident is closed');
    }
    IncidentView closed(int decisions) => IncidentView.parse({...decided, 'decisionFinal': true, 'messages': [
      _message('report', 'client', _lostBag),
      for (var n = 0; n < decisions; n++) _message('decision', 'assistance', null, decision: 'no_action'),
    ]});
    expect(incidentFinalText(closed(1)),
        'Cette décision est définitive\u00a0: l’assistance a clos ce signalement. Tu peux écrire à l’assistance Ouimoon par e-mail.');
    expect(incidentFinalText(closed(2)), incidentFinalText(closed(1)));
    expect(incidentFinalText(closed(20)),
        'Cette décision est définitive\u00a0: l’assistance a déjà répondu 20 fois. Tu peux écrire à l’assistance Ouimoon par e-mail.');
    expect(incidentRefusalText(const PhotoProblem(PhotoFailure.invalidResponse, 'DECISION_FINAL')), incidentFinalAnyText);
  });

  test('après une contestation : « Réponse au plus tard le … », « Réponse sous 24 h » sans elle', () {
    final now = DateTime.utc(2026, 12, 5, 9);
    IncidentView view(String category, {String state = 'open', String? due}) =>
        IncidentView.parse({..._incident(category), 'state': state, 'decisionDueAt': ?due});
    expect(disputeAnswerText(view('payment', due: '2026-12-06T08:00:00Z'), now), 'Réponse au plus tard le 6 décembre à ${hourHere(DateTime.utc(2026, 12, 6, 8))}.');
    expect(disputeAnswerText(view('payment', due: '2026-12-05T13:05:00Z'), now), 'Réponse au plus tard le 5 décembre à ${hourHere(DateTime.utc(2026, 12, 5, 13, 5))}.');
    expect(disputeAnswerText(view('payment'), now), 'Réponse sous 24\u202fh.', reason: 'an older server');
    expect(disputeAnswerText(view('payment', due: '2026-12-06T08:00:00Z'), DateTime.utc(2026, 12, 6, 8)), isNull,
        reason: 'never a promise already broken');
    for (final state in ['decided', 'contested']) {
      expect(disputeAnswerText(view('payment', state: state, due: '2026-12-06T08:00:00Z'), now), isNull, reason: state);
    }
    expect(disputeAnswerText(view('delay'), now), isNull, reason: 'a problem report is not a payment dispute');
  });

  testWidgets('après une contestation : le suivi dit quand la réponse arrive, à l’heure du serveur ou « sous 24 h »', (tester) async {
    final (login, server) = await _openActivity(tester, (s) =>
        s.past = [_past('a1111111-2222-4333-8444-555555555555', 370, 'finished', const Duration(hours: 2))]);
    await _openLine(tester, '370\u00a0F · Terminée');
    await _quickReport(tester, 'Retard', 'Le chauffeur est arrivé avec 40 minutes de retard.');
    expect(find.byKey(const Key('reponse-contestation')), findsNothing, reason: 'a problem report has no 24 h answer');
    await _dispute(tester, 'Payé deux fois');
    expect(find.text('Contestation envoyée à l’assistance Ouimoon. Sa réponse s’affichera dans le suivi ci-dessous.'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('reponse-contestation'))).data, 'Réponse sous 24\u202fh.',
        reason: 'a server that does not send the deadline');
    // The server now sends the deadline: it is shown in Douala time.
    final due = DateTime.parse(iso(DateTime.now().add(const Duration(hours: 23))));
    server.incidents.firstWhere((i) => i['category'] == 'payment')['decisionDueAt'] = iso(due);
    await _back(tester);
    await _openLine(tester, '370\u00a0F · Terminée');
    expect(tester.widget<Text>(find.byKey(const Key('reponse-contestation'))).data,
        'Réponse au plus tard le ${dayAndHourHere(due)}.');
    expect(find.byKey(const Key('reponse-contestation')), findsOneWidget, reason: 'on the payment dispute only');
    await _close(tester, login);
  });
}
