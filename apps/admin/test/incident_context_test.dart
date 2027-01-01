import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/assistance_pages.dart';
import 'package:waka_admin/src/incident_context.dart';
import 'package:waka_admin/src/incident_context_page.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/people_page.dart' show PersonSheetView;

import 'governance_test.dart' as g;

const _at = '2026-12-21T09:30:00Z';

Map<String, Object?> contextJson(String incident, {Object? client, Object? driver, Object? alert, List<Object?> others = const []}) => {
  'incidentId': incident, 'reservationId': g.id(), 'reservationKind': 'ride', 'reportedBy': 'client',
  'trip': {'state': 'boarded', 'underWay': true, 'seats': 1, 'from': null, 'to': null, 'plannedAt': null, 'startedAt': _at, 'endedAt': null},
  'client': client ?? {'accountId': g.id(), 'name': 'Marie Ngo', 'state': 'active'},
  'driver': driver ?? {'accountId': g.id(), 'name': 'Paul Etoa', 'state': 'active'}, 'others': others, 'alert': alert};

Map<String, Object?> alertJson({Object? lat = 3.893412, Object? lon = 11.5, Object? at = _at, bool erased = false, Object? called = '117'}) => {
  'firstAt': _at, 'lastAt': '2026-12-21T09:31:00Z', 'presses': 2, 'called': called, 'latitude': lat, 'longitude': lon, 'positionAt': at, 'positionErased': erased};

Map<String, Object?> incidentJson(String id, {String category = 'safety', String state = 'open', bool closed = false}) => {
  'incidentId': id, 'reservationId': g.id(), 'category': category, 'state': state, 'version': 1, 'viewerRole': 'assistance', 'createdAt': _at,
  'idempotentReplay': false, 'reservationKind': 'ride', if (closed) 'decisionFinal': true,
  'messages': [{'kind': 'report', 'authorRole': 'client', 'decision': null, 'reasonCode': null, 'text': 'Urgence', 'at': _at}]};

void main() {
  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
  }

  void phone(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  test('lecture stricte : une fiche hors de portée ne porte ni nom ni identifiant, une position est entière', () {
    final id = g.id();
    expect(IncidentContext.parse(contextJson(id, alert: alertJson())).alert!.position, '3.893412, 11.500000');
    expect(IncidentContext.parse(contextJson(id, alert: alertJson(lat: null, lon: null, at: null, erased: true))).alert!.position, isNull);
    for (final wrong in [
      contextJson(id, driver: {'accountId': g.id(), 'name': null, 'state': 'restricted'}),
      contextJson(id, driver: {'accountId': null, 'name': 'Paul Etoa', 'state': 'restricted'}),
      contextJson(id, driver: {'accountId': null, 'name': null, 'state': 'active'}),
      contextJson(id, alert: alertJson(lon: null)),
      contextJson(id, alert: alertJson(lat: 91)),
      contextJson(id, alert: alertJson(called: '112')),
      {...contextJson(id), 'phone': '+237650000000'},
    ]) {
      expect(() => IncidentContext.parse(wrong), throwsA(isA<ResponseShapeError>()), reason: '$wrong');
    }
  });

  testWidgets('urgence : repérée dans la liste, puis les comptes, l’heure et la position, et la fiche où suspendre', (tester) async {
    phone(tester, const Size(1000, 2400));
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    final urgent = g.id(), ordinary = g.id(), closed = g.id(), driver = g.id();
    server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [incidentJson(urgent), incidentJson(ordinary, category: 'behaviour'),
      incidentJson(closed, state: 'decided', closed: true)]));
    server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
    server.on('GET /api/v1/admin/emergency-alerts', (_) => g.json(200, [{'incidentId': urgent, 'firstAt': _at, 'lastAt': _at, 'presses': 1}]));
    server.on('GET /api/v1/admin/incidents/$urgent/context', (_) => g.json(200, contextJson(urgent, alert: alertJson(),
        driver: {'accountId': driver, 'name': 'Paul Etoa', 'state': 'active'},
        others: [{'person': {'accountId': null, 'name': null, 'state': 'restricted'}, 'state': 'boarded', 'seats': 2}])));
    final copied = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text']);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistancePage(session: s))));
    await settle(tester);
    expect(find.textContaining('URGENCE · dernier appui'), findsOneWidget);
    expect(find.textContaining('Marie Ngo'), findsNothing, reason: 'no name in the list');
    expect(find.text('Voir les comptes et le trajet'), findsNWidgets(2), reason: 'not on a report closed for good');
    expect(server.requests.where((r) => r.url.path.endsWith('/context')), isEmpty, reason: 'a reading is asked for, never automatic');

    await tester.tap(find.text('Voir les comptes et le trajet').first);
    await settle(tester);
    expect(find.text('Urgence envoyée par le client'), findsOneWidget);
    expect(find.textContaining('2 appuis'), findsOneWidget);
    expect(find.textContaining('117 (police)'), findsOneWidget);
    expect(find.text('Course en ville · en cours'), findsOneWidget);
    expect(find.text('Client · a signalé'), findsOneWidget);
    expect(find.text('Paul Etoa'), findsOneWidget);
    expect(find.text('Compte fermé, ou fiche réservée au fondateur.'), findsOneWidget);
    expect(find.text('Ouvrir la fiche'), findsNWidgets(2));
    await tester.tap(find.text('Copier la position'));
    await tester.pump();
    expect(copied, ['3.893412, 11.500000']);
    expect(find.textContaining('Position copiée'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('fiche-chauffeur')));
    await settle(tester);
    expect(tester.widget<PersonSheetView>(find.byType(PersonSheetView)).accountId, driver);
    expect(server.requests.last.url.path, '/api/v1/admin/people/$driver');
  });

  // Founder, 1 January 2027: nobody answered, the client's phone was elsewhere. They reported nothing.
  testWidgets('dossier ouvert par un silence : le client n’est montré ni comme auteur ni comme plaignant', (tester) async {
    phone(tester, const Size(1000, 2400));
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    final silent = g.id();
    final read = incidentJson(silent, category: 'payment');
    (read['messages']! as List<Map<String, Object?>>).single['text'] =
        'Le client n’a pas répondu à la question « Es-tu bien arrivé ? ». Son téléphone était à 2,1 km de l’arrivée.';
    server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [read]));
    server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
    server.on('GET /api/v1/admin/emergency-alerts', (_) => g.json(200, []));
    server.on('GET /api/v1/admin/incidents/$silent/context', (_) => g.json(200, contextJson(silent, driver: {'accountId': g.id(), 'name': 'Paul Etoa', 'state': 'active'})));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistancePage(session: s))));
    await settle(tester);
    expect(find.textContaining('Ouimoon : Le client n’a pas répondu'), findsOneWidget);
    expect(find.textContaining('Client : Le client'), findsNothing);
    await tester.tap(find.text('Voir les comptes et le trajet'));
    await settle(tester);
    expect(find.text('Ouvert par Ouimoon : le client n’a pas dit s’il est arrivé.'), findsOneWidget);
    expect(find.text('Client · a signalé'), findsNothing);
    expect(find.text('Chauffeur · a signalé'), findsNothing);
    expect(find.textContaining('Signalé par'), findsNothing);
  });

  testWidgets('signalement hors de portée : le refus est dit, sans plantage sur un petit téléphone', (tester) async {
    phone(tester, const Size(320, 640));
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    final own = g.id(), erased = g.id();
    server.on('GET /api/v1/admin/incidents/$own/context', (_) => g.problem(404, 'RESOURCE_NOT_FOUND'));
    server.on('GET /api/v1/admin/incidents/$erased/context', (_) => g.json(200, contextJson(erased,
        alert: alertJson(lat: null, lon: null, at: null, erased: true, called: null), driver: {'accountId': g.id(), 'name': null, 'state': 'suspended'})));
    await tester.pumpWidget(MaterialApp(home: IncidentContextPage(session: s, incidentId: own)));
    await settle(tester);
    expect(find.textContaining('tu es l’une des deux personnes du trajet'), findsOneWidget);
    expect(find.text('Réessayer'), findsOneWidget);
    await tester.pumpWidget(MaterialApp(home: IncidentContextPage(key: UniqueKey(), session: s, incidentId: erased)));
    await settle(tester);
    expect(find.textContaining('elle est gardée 30 jours'), findsOneWidget);
    expect(find.textContaining('seule l’équipe a été prévenue'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Compte suspendu'), 200);
    expect(find.text('Nom non renseigné'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('décision sur un danger : l’explication n’est lue que par la personne qui signale', (tester) async {
    phone(tester, const Size(1000, 2400));
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [incidentJson(g.id())]));
    server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
    server.on('GET /api/v1/admin/emergency-alerts', (_) => g.problem(503, 'UNAVAILABLE'));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistancePage(session: s))));
    await settle(tester);
    expect(find.textContaining('Les urgences n’ont pas pu être repérées'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Décider'));
    await tester.pumpAndSettle();
    expect(find.text('Explication lue par la personne qui a signalé (facultative)'), findsOneWidget);
    expect(find.textContaining('lue par les deux parties'), findsNothing);
  });

  testWidgets('les « Non » du client : comptés pour l’assistance, jamais devant une urgence ni un voyage', (tester) async {
    phone(tester, const Size(320, 640));
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    final often = g.id(), never = g.id(), hidden = g.id(), broken = g.id(), urgent = g.id(), voyage = g.id();
    Map<String, Object?> answers(String id, Object? denied, Object? dismissed) => {'incidentId': id, 'days': 30, 'denied': denied, 'dismissed': dismissed};
    for (final id in [often, never, hidden, broken]) {
      server.on('GET /api/v1/admin/incidents/$id/context', (_) => g.json(200, contextJson(id)));
    }
    server.on('GET /api/v1/admin/incidents/$urgent/context', (_) => g.json(200, contextJson(urgent, alert: alertJson())));
    server.on('GET /api/v1/admin/incidents/$voyage/context', (_) => g.json(200, {...contextJson(voyage), 'reservationKind': 'voyage'}));
    server.on('GET /api/v1/admin/incidents/$often/arrival-answers', (_) => g.json(200, answers(often, 3, 2)));
    server.on('GET /api/v1/admin/incidents/$never/arrival-answers', (_) => g.json(200, answers(never, 0, 0)));
    server.on('GET /api/v1/admin/incidents/$hidden/arrival-answers', (_) => g.json(200, answers(hidden, null, null)));
    server.on('GET /api/v1/admin/incidents/$broken/arrival-answers', (_) => g.problem(404, 'RESOURCE_NOT_FOUND'));
    Future<void> show(String id) async {
      await tester.pumpWidget(MaterialApp(home: IncidentContextPage(key: UniqueKey(), session: s, incidentId: id)));
      await settle(tester);
      await settle(tester);
    }
    final panel = find.byKey(const ValueKey('compte-des-non'), skipOffstage: false);
    await show(often);
    await tester.scrollUntilVisible(panel, 200);
    expect(find.text('3 fois « Non » en 30 jours, dont 2 sans suite.', skipOffstage: false), findsOneWidget);
    expect(find.textContaining('il ne prouve rien', skipOffstage: false), findsOneWidget);
    await show(never);
    await tester.scrollUntilVisible(panel, 200);
    expect(find.text('Aucun « Non » en 30 jours.', skipOffstage: false), findsOneWidget);
    expect(find.textContaining('il ne prouve rien', skipOffstage: false), findsNothing);
    await show(broken);
    await tester.scrollUntilVisible(panel, 200);
    expect(find.textContaining('Nombre non lu', skipOffstage: false), findsOneWidget, reason: 'the report itself stays readable');
    for (final id in [hidden, urgent, voyage]) {
      await show(id);
      expect(panel, findsNothing);
      expect(find.textContaining('Trajet'), findsWidgets);
    }
    expect(server.requests.where((r) => r.url.path.endsWith('/arrival-answers')).map((r) => r.url.path.split('/')[5]), [often, never, broken, hidden]);
    expect(tester.takeException(), isNull);
    for (final wrong in [answers(often, 1, 2), answers(often, -1, 0), answers(often, null, 0), {...answers(often, 1, 0), 'name': 'Marie Ngo'}]) {
      expect(() => ArrivalAnswers.parse(wrong), throwsA(isA<ResponseShapeError>()), reason: '$wrong');
    }
  });
}
