import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/assistance_pages.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/silent_arrivals.dart';
import 'package:waka_admin/src/tasks.dart';

import 'governance_test.dart' as g;

const _list = 'GET /api/v1/admin/silent-arrivals';
const _ride = '11111111-2222-4333-8444-555555555555';
const _contact = 'GET /api/v1/admin/silent-arrivals/$_ride/contact';

Map<String, Object?> _row({String id = _ride, bool elsewhere = true, int? client = 2140, int? driver = 40, bool closed = false,
    String contact = 'whatsapp', String? by}) => {'rideId': id, 'endedAt': '2027-01-01T13:42:00Z', 'answerBefore': '2027-01-01T14:42:00Z',
  'elsewhere': elsewhere, 'clientMetres': elsewhere ? client : null, 'driverMetres': driver, 'closedBySystem': closed, 'contact': contact,
  'contactedAt': by == null ? null : '2027-01-01T13:58:00Z', 'contactedBy': by};

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

/// The list alone, and the links it opens.
Future<(g.Server, AgentSession, List<(String, bool)>)> _open(WidgetTester tester, void Function(g.Server) routes,
    {Size size = const Size(390, 1600), double text = 1}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
  routes(server);
  final opened = <(String, bool)>[];
  await tester.pumpWidget(MaterialApp(builder: (context, child) => MediaQuery.withClampedTextScaling(minScaleFactor: text, maxScaleFactor: text, child: child!),
      home: Scaffold(body: ListView(children: [SilentArrivals(session: s, opener: (url, {required newTab}) => opened.add((url, newTab)))]))));
  await _settle(tester);
  return (server, s, opened);
}

void main() {
  test('client sans réponse : lecture stricte', () {
    final ride = SilentRide.parse(_row(by: 'team'));
    expect((ride.elsewhere, ride.clientMetres, ride.driverMetres, ride.contact, ride.contactedBy), (true, 2140, 40, 'whatsapp', 'team'));
    for (final bad in [{..._row(), 'clientAccountId': g.id()}, {..._row(), 'contact': '+237650000000'}, {..._row(), 'clientMetres': -1},
      {..._row(), 'contactedBy': 'team'}, {..._row(by: 'robot')}, {..._row()}..remove('elsewhere'), {..._row(), 'answerBefore': null}]) {
      expect(() => SilentRide.parse(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
    expect(distanceText(940), '940\u202fm');
    expect(distanceText(2140), '2,1\u202fkm');
    expect(doualaClock(DateTime.utc(2027, 1, 1, 23, 5)), '00:05');
  });

  testWidgets('le numéro se lit sur demande, puis WhatsApp s’ouvre avec le message prêt', (tester) async {
    final (server, _, opened) = await _open(tester, (server) {
      server.on(_list, (_) => g.json(200, [_row()]));
      server.on(_list, (_) => g.json(200, [_row(by: 'team')]));
      server.on(_contact, (_) => g.json(200, {'number': '+237650000000', 'whatsapp': true, 'givenAt': '2026-12-27T10:00:00Z'}));
    });
    expect(find.textContaining('Téléphone du client à 2,1\u202fkm de l’arrivée. Sans réponse à 15:42, l’assistance décide.'), findsOneWidget);
    expect(find.text('Terminée par le chauffeur à 40\u202fm de l’arrivée.'), findsOneWidget);
    expect(server.requests.where((r) => r.url.path.endsWith('/contact')), isEmpty, reason: 'read on a press only');
    await tester.tap(find.text('Lui écrire sur WhatsApp'));
    await _settle(tester);
    expect(find.text('+237 6 50 00 00 00'), findsOneWidget);
    expect(find.text('Un membre de l’équipe a ouvert son numéro à 14:58.'), findsOneWidget);
    expect(opened, isEmpty);
    await tester.tap(find.text('Ouvrir WhatsApp'));
    final (url, newTab) = opened.single;
    expect(newTab, isTrue);
    expect(url, startsWith('https://wa.me/237650000000?text='));
    expect(Uri.parse(url).queryParameters['text'], silentArrivalMessage);
    expect(silentArrivalMessage, isNot(contains('F')), reason: 'never an amount nor a place');
    expect(silentArrivalMessage, contains('seule cette réponse compte'), reason: 'a « oui » on WhatsApp pays nobody');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('sans WhatsApp on appelle, sans numéro on le dit', (tester) async {
    final (_, _, opened) = await _open(tester, (server) {
      server.on(_list, (_) => g.json(200, [_row(elsewhere: false, driver: null, contact: 'phone'), _row(id: '21111111-2222-4333-8444-555555555555', contact: 'none', closed: true)]));
      server.on(_contact, (_) => g.json(200, {'number': '+237650000000', 'whatsapp': false, 'givenAt': '2026-12-27T10:00:00Z'}));
    });
    expect(find.text('Position du client inconnue. Sans réponse à 15:42, le chauffeur est payé.'), findsOneWidget);
    expect(find.text('Position du chauffeur à la fin inconnue.'), findsOneWidget);
    expect(find.text('Le chauffeur a oublié de terminer : Ouimoon a fermé la course.'), findsOneWidget);
    expect(find.textContaining('Ce client n’a pas donné de numéro'), findsOneWidget);
    expect(find.text('Lui écrire sur WhatsApp'), findsNothing);
    await tester.tap(find.text('L’appeler'));
    await _settle(tester);
    await tester.tap(find.text('Appeler'));
    expect(opened, [('tel:+237650000000', false)]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('le client a répondu entre-temps : c’est dit, et la course quitte la liste', (tester) async {
    await _open(tester, (server) {
      server.on(_list, (_) => g.json(200, [_row()]));
      server.on(_list, (_) => g.json(200, []));
      server.on(_contact, (_) => g.problem(404, 'RESOURCE_NOT_FOUND'));
    });
    await tester.tap(find.text('Lui écrire sur WhatsApp'));
    await _settle(tester);
    expect(find.text('Cette course n’attend plus : le client a répondu, ou elle est réglée.'), findsOneWidget);
    expect(find.textContaining('Course terminée à'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('trop de numéros lus : rien n’est montré', (tester) async {
    await _open(tester, (server) {
      server.on(_list, (_) => g.json(200, [_row()]));
      server.on(_contact, (_) => g.problem(429, 'TOO_MANY_REQUESTS'));
    });
    await tester.tap(find.text('Lui écrire sur WhatsApp'));
    await _settle(tester);
    expect(find.textContaining('Tu as lu trop de numéros aujourd’hui'), findsOneWidget);
    expect(find.text('Ouvrir WhatsApp'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('personne à joindre : rien ne s’affiche ; une nouvelle course arrive seule dans la minute', (tester) async {
    await _open(tester, (server) {
      server.on(_list, (_) => g.json(200, []));
      server.on(_list, (_) => g.json(200, [_row()]));
    });
    expect(find.text('Clients sans réponse'), findsNothing);
    await tester.pump(const Duration(minutes: 1));
    await _settle(tester);
    expect(find.text('Clients sans réponse'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  // Each reading renews the admin session: an empty desk may not keep it open for ever.
  testWidgets('page laissée seule : plus aucune lecture après deux minutes, et elle se relit dès qu’on y revient', (tester) async {
    final (server, _, _) = await _open(tester, (server) => server.on(_list, (_) => g.json(200, [_row()])));
    int read() => server.requests.where((r) => r.url.path.endsWith('/silent-arrivals')).length;
    Future<void> minutes(int n) async {
      for (var i = 0; i < n; i++) {
        await tester.pump(const Duration(minutes: 1));
        await _settle(tester);
      }
    }
    expect(read(), 1);
    await minutes(10);
    expect(read(), 3, reason: 'twice, then nobody is there');
    await tester.tapAt(const Offset(5, 1500));
    await _settle(tester);
    expect(read(), 4, reason: 'somebody is back: at once');
    await minutes(1);
    expect(read(), 5);
    // Behind another window or on a hidden tab of the workspace: nothing either.
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await minutes(2);
    expect(read(), 5);
    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await _settle(tester);
    expect(read(), 6);
    await tester.pumpWidget(const SizedBox());
    await minutes(3);
    expect(read(), 6, reason: 'nothing once the page is gone');
  });

  testWidgets('un autre onglet de l’espace est ouvert : cette page ne lit rien', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    server.on(_list, (_) => g.json(200, []));
    Future<void> shown(bool here) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: TickerMode(enabled: here, child: ListView(children: [SilentArrivals(session: s)])))));
      await _settle(tester);
    }
    int read() => server.requests.where((r) => r.url.path.endsWith('/silent-arrivals')).length;
    await shown(false);
    await tester.pump(const Duration(minutes: 1));
    await _settle(tester);
    expect(read(), 0);
    await shown(true);
    expect(read(), 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('une lecture faite seule et refusée le dit, sans fermer l’espace ; ouverte par la personne, elle le ferme', (tester) async {
    final (server, s, _) = await _open(tester, (server) {
      server.on(_list, (_) => g.json(200, [_row()]));
      server.on(_list, (_) => g.problem(401, 'INVALID_ADMIN_SESSION'));
    });
    await tester.pump(const Duration(minutes: 1));
    await _settle(tester);
    expect(s.admin, isNotNull, reason: 'nobody pressed anything');
    expect(find.textContaining('Clients sans réponse : '), findsOneWidget);
    expect(server.requests.where((r) => r.url.path.endsWith('/silent-arrivals')), hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('en haut de la page Assistance, avant les incidents', (tester) async {
    tester.view.physicalSize = const Size(390, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
    server.on('GET /api/v1/admin/incidents', (_) => g.json(200, []));
    server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
    server.on(_list, (_) => g.json(200, [_row()]));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistancePage(session: s))));
    await _settle(tester);
    expect(tester.getTopLeft(find.text('Clients sans réponse')).dy, lessThan(tester.getTopLeft(find.text('Incidents')).dy));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (size, text) in const [(Size(320, 568), 1.0), (Size(360, 780), 1.6), (Size(844, 390), 1.0), (Size(1280, 800), 1.0)]) {
    testWidgets('tient sur ${size.width.round()} × ${size.height.round()}, texte ×$text', (tester) async {
      await _open(tester, size: size, text: text, (server) {
        server.on(_list, (_) => g.json(200, [_row(), _row(id: '21111111-2222-4333-8444-555555555555', elsewhere: false, by: 'auto')]));
        server.on(_contact, (_) => g.json(200, {'number': '+237650000000', 'whatsapp': true, 'givenAt': '2026-12-27T10:00:00Z'}));
      });
      await tester.ensureVisible(find.text('Lui écrire sur WhatsApp').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lui écrire sur WhatsApp').first);
      await _settle(tester);
      expect(find.text('Ouvrir WhatsApp'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  test('« À traiter » : à faire tout de suite tant que personne ne s’en occupe', () async {
    final (server, s, _) = await g.ready(['ASSISTANCE']);
    server.on('GET /api/v1/admin/incidents', (_) => g.json(200, []));
    server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
    server.on(_list, (_) => g.json(200, [_row(), _row(id: '21111111-2222-4333-8444-555555555555', elsewhere: false, by: 'team'),
      _row(id: '31111111-2222-4333-8444-555555555555', elsewhere: false, contact: 'none')]));
    final board = TaskBoard(s, now: () => DateTime.utc(2027, 1, 1, 14, 2));
    await board.load();
    final found = {for (final t in board.tasks!) if (t.key.startsWith('silent:')) t.key: (t.title, t.urgency, t.detail, t.pill)};
    expect(found['silent:$_ride'], ('Client sans réponse : écris-lui', Urgency.urgent, 'Loin de l’arrivée · tu décides à 15:42', '20 min'));
    expect(found['silent:21111111-2222-4333-8444-555555555555'], ('Client sans réponse, déjà contacté', Urgency.normal, 'Chauffeur payé à 15:42', '20 min'));
    expect(found['silent:31111111-2222-4333-8444-555555555555'], ('Client sans réponse et sans numéro', Urgency.normal, 'Chauffeur payé à 15:42', '20 min'),
        reason: 'nobody can write to them');
    board.dispose();
  });

  testWidgets('les clients sans réponse passent en premier, jamais avant une urgence', (tester) async {
    for (final emergency in [false, true]) {
      tester.view.physicalSize = const Size(1000, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
      final incident = g.id();
      server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/unsettled-voyage-seats', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/returns', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [{'incidentId': incident, 'reservationId': g.id(), 'category': 'safety', 'state': 'open', 'version': 1,
        'viewerRole': 'assistance', 'createdAt': '2027-01-01T13:00:00Z', 'idempotentReplay': false, 'reservationKind': 'ride', 'paidXaf': 900, 'alreadyRefundedXaf': 0,
        'messages': [{'kind': 'report', 'authorRole': 'client', 'decision': null, 'reasonCode': null, 'text': 'Le chauffeur ne veut pas s’arrêter.', 'at': '2027-01-01T13:00:00Z'}]}]));
      server.on('GET /api/v1/admin/emergency-alerts', (_) => g.json(200, emergency
          ? [{'incidentId': incident, 'presses': 1, 'firstAt': '2027-01-01T13:00:00Z', 'lastAt': '2027-01-01T13:00:00Z'}] : []));
      server.on(_list, (_) => g.json(200, [_row()]));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistancePage(session: s))));
      await _settle(tester);
      await _settle(tester);
      double top(String title) => tester.getTopLeft(find.text(title)).dy;
      expect(top('Clients sans réponse') < top('Incidents'), !emergency, reason: 'urgence: $emergency');
      expect(find.text('Clients sans réponse'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
