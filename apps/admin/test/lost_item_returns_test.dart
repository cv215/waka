import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/assistance_pages.dart';
import 'package:waka_admin/src/lost_item_returns.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/tasks.dart';

import 'governance_test.dart' as g;

const _list = 'GET /api/v1/admin/returns';
final _return = g.id(), _incident = g.id();

Map<String, Object?> _row(String state, {bool waits = false, bool decidable = false, bool danger = false, String? dispute, String? end, String? id, bool used = false, int? metres}) => {
  'returnId': id ?? _return, 'incidentId': _incident, 'reservationKind': 'ride', 'reservationId': g.id(), 'state': state, 'object': 'bag', 'dangerReported': danger,
  'waitsForAssistance': waits, 'decidable': decidable, 'askedAt': '2027-01-01T05:00:00Z', 'changedAt': '2027-01-01T05:20:00Z', 'codeFailures': 0, 'placesUsedUp': used,
  if (state == 'arrived' || dispute == 'client_absent') ...{'arrivedAt': '2027-01-01T05:15:00Z', 'arrivedMetres': ?metres},
  if (decidable || const {'paid', 'on_way', 'arrived', 'delivered', 'refunded'}.contains(state)) ...{'answeredAt': '2027-01-01T05:05:00Z', 'answeredBy': 'driver',
    'distanceMetres': 4500, 'minutes': 15, 'priceXaf': 900, 'driverXaf': 765, 'commissionXaf': 135, 'paidAt': '2027-01-01T05:10:00Z'},
  'disputeReason': ?dispute, 'endReason': ?end, if (end != null) 'endedAt': '2027-01-01T05:20:00Z',
};

Map<String, Object?> _report({bool unseen = false}) => {'incidentId': _incident, 'reservationId': g.id(), 'category': 'lost_item', 'state': 'open', 'version': 1,
  'viewerRole': 'assistance', 'createdAt': '2027-01-01T05:00:00Z', 'idempotentReplay': false, 'reservationKind': 'ride', 'paidXaf': 900, 'alreadyRefundedXaf': 0,
  'messages': [{'kind': 'report', 'authorRole': 'client', 'decision': null, 'reasonCode': null, 'text': 'Un sac noir sous le siège', 'at': '2027-01-01T05:00:00Z'}],
  if (unseen) 'unseenByOther': true};

Future<(g.Server, AgentSession)> _open(WidgetTester tester, void Function(g.Server) routes, {Size size = const Size(1200, 2600)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
  server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
  server.on('GET /api/v1/admin/unsettled-voyage-seats', (_) => g.json(200, []));
  routes(server);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistancePage(session: s))));
  await _settle(tester);
  return (server, s);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder what) async {
  await tester.ensureVisible(what);
  await tester.pumpAndSettle();
  await tester.tap(what);
  await _settle(tester);
}

Iterable<dynamic> _posts(g.Server server, String end) => server.requests.where((r) => r.method == 'POST' && r.url.path.endsWith(end));

void main() {
  test('retour d’un objet : lecture stricte, et trois sommes qui tombent juste', () {
    final good = _row('disputed', waits: true, decidable: true, dispute: 'client_absent');
    final r = AdminReturn.parse(good);
    expect((r.title, r.priceXaf, r.driverXaf, r.commissionXaf, r.over, r.answerable), ('Sac · Course en ville', 900, 765, 135, false, false));
    expect(AdminReturn.parse(_row('asked', waits: true)).answerable, isTrue);
    for (final bad in [{...good, 'driverXaf': 800}, {...good}..remove('commissionXaf'), {...good}..remove('paidAt'), {...good, 'state': 'lost'}, {...good, 'object': 'sac noir'},
      {...good, 'clientPhone': '690123456'}, {...good, 'position': 'x'}, {...good, 'dangerReported': null}, {...good, 'disputeReason': 'other'}, {...good, 'decidable': 1}]) {
      expect(() => AdminReturn.parse(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
  });

  // The words of the server (endForAssistance, dispute_reason): one it does not know would hide every return.
  test('chaque fin et chaque litige du serveur se lisent', () {
    for (final end in ['code', 'client', 'driver', 'assistance', 'time', 'danger', 'account_closed']) {
      expect(AdminReturn.parse(_row('cancelled', end: end)).endReason, end);
    }
    for (final why in ['client_absent', 'driver_problem', 'client_problem', 'code_locked', 'danger']) {
      expect(AdminReturn.parse(_row('disputed', waits: true, decidable: true, dispute: why)).disputeReason, why);
    }
  });

  testWidgets('un retour illisible ne cache ni les signalements ni les urgences', (tester) async {
    await _open(tester, (server) {
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [_report()]));
      server.on(_list, (_) => g.json(200, [_row('asked')..['state'] = 'mot inconnu']));
    });
    expect(find.textContaining('Un sac noir sous le siège'), findsOneWidget);
    expect(find.textContaining('Les retours d’objets n’ont pas pu être lus'), findsOneWidget);
  });

  testWidgets('avant l’argent : à quelle distance il était en disant « Je suis arrivé »', (tester) async {
    for (final (metres, said) in [(40, 'son téléphone était à 40\u00a0m du lieu'), (3240, 'son téléphone était à 3,2\u00a0km du lieu'), (null, 'sa position n’était pas connue')]) {
      await _open(tester, (server) {
        server.on('GET /api/v1/admin/incidents', (_) => g.json(200, []));
        server.on(_list, (_) => g.json(200, [_row('disputed', waits: true, decidable: true, dispute: 'client_absent', metres: metres)]));
      });
      expect(find.textContaining(said), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('un retour qui attend passe avant les signalements, et y reste une fois réglé ; jamais avant une urgence', (tester) async {
    for (final (waits, emergency) in [(true, false), (false, false), (true, true)]) {
      var settled = false;
      final report = _report();
      final (server, _) = await _open(tester, (server) {
        server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [report]));
        if (emergency) {
          server.on('GET /api/v1/admin/emergency-alerts', (_) => g.json(200, [{'incidentId': report['incidentId'], 'presses': 1, 'firstAt': '2027-01-01T05:00:00Z', 'lastAt': '2027-01-01T05:00:00Z'}]));
        }
        server.on(_list, (_) => g.json(200, [settled ? _row('refunded', end: 'assistance') : waits ? _row('disputed', waits: true, decidable: true, dispute: 'client_problem') : _row('on_way')]));
        server.on('POST /api/v1/admin/returns/$_return/decisions', (_) { settled = true; return g.json(200, _row('refunded', end: 'assistance')); });
      });
      double top(String title) => tester.getTopLeft(find.text(title)).dy;
      expect(top('Objets à rapporter') < top('Incidents'), waits && !emergency, reason: 'attend: $waits, urgence: $emergency');
      expect(find.textContaining('réponse du chauffeur le'), findsOneWidget);
      if (waits && !emergency) {
        await _tap(tester, find.text('Rembourser le client'));
        await tester.enterText(find.byType(TextField).last, 'RETOUR_NON_FAIT');
        await tester.pump();
        await _tap(tester, find.widgetWithText(FilledButton, 'Rembourser'));
        expect(find.textContaining('rendus au client'), findsOneWidget);
        expect(top('Objets à rapporter') < top('Incidents'), isTrue, reason: 'what was just said stays in sight');
      }
      expect(server.requests, isNotEmpty);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('le client n’a plus de lieu : l’assistance lui en redonne trois', (tester) async {
    final (server, _) = await _open(tester, (server) {
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, []));
      server.on(_list, (_) => g.json(200, [_row('found', used: true)]));
      server.on(_list, (_) => g.json(200, [_row('found')]));
      server.on('POST /api/v1/admin/returns/$_return/answers', (_) => g.json(200, _row('found')));
    });
    expect(find.textContaining('n’a plus de lieu ou de prix possible'), findsOneWidget);
    await _tap(tester, find.text('Répondre pour le chauffeur'));
    await _tap(tester, find.text('Il a l’objet'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Enregistrer'));
    expect(jsonDecode(_posts(server, '/answers').single.body as String), {'found': true, 'reasonCode': 'CHAUFFEUR_APPELE'});
    expect(find.text('C’est fait : le client peut choisir 3 autres lieux.'), findsOneWidget);
    expect(find.textContaining('n’a plus de lieu ou de prix possible'), findsNothing);
  });

  testWidgets('sans réponse du chauffeur : l’équipe appelle, puis répond à sa place, avec ou sans position', (tester) async {
    final (server, _) = await _open(tester, (server) {
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, []));
      server.on(_list, (_) => g.json(200, [_row('asked', waits: true)]));
      server.on(_list, (_) => g.json(200, [_row('asked', waits: true)]));
      server.on(_list, (_) => g.json(200, [_row('found')]));
      server.on('POST /api/v1/admin/returns/$_return/answers', (_) => g.json(422, {'code': 'POSITION_NEEDED'}));
      server.on('POST /api/v1/admin/returns/$_return/answers', (_) => g.json(200, _row('found')));
    });
    expect(find.textContaining('appelle-le'), findsOneWidget);
    expect(find.text('Payer le chauffeur'), findsNothing, reason: 'nothing was paid');
    await _tap(tester, find.text('Répondre pour le chauffeur'));
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Enregistrer')).onPressed, isNull, reason: 'yes or no first');
    await _tap(tester, find.text('Il a l’objet'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Enregistrer'));
    expect(jsonDecode(_posts(server, '/answers').last.body as String), {'found': true, 'reasonCode': 'CHAUFFEUR_APPELE'});
    expect(find.textContaining('ne connaît pas la position du chauffeur'), findsOneWidget);
    await _tap(tester, find.text('Répondre pour le chauffeur'));
    await _tap(tester, find.text('Il a l’objet'));
    await tester.enterText(find.widgetWithText(TextField, 'Où il est (facultatif)'), 'derrière le marché');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Enregistrer')).onPressed, isNull);
    await tester.enterText(find.widgetWithText(TextField, 'Où il est (facultatif)'), '3.8667, 11.5167');
    await tester.pumpAndSettle();
    await _tap(tester, find.widgetWithText(FilledButton, 'Enregistrer'));
    expect(jsonDecode(_posts(server, '/answers').last.body as String), {'found': true, 'latitude': 3.8667, 'longitude': 11.5167, 'reasonCode': 'CHAUFFEUR_APPELE'});
    expect(find.text('Objet retrouvé, le client choisit le lieu'), findsOneWidget);
  });

  for (final toDriver in [true, false]) {
    testWidgets('litige : ${toDriver ? 'payer le chauffeur' : 'rembourser le client'}, après confirmation seulement', (tester) async {
      final (server, _) = await _open(tester, (server) {
        server.on('GET /api/v1/admin/incidents', (_) => g.json(200, []));
        server.on(_list, (_) => g.json(200, [_row('disputed', waits: true, decidable: true, dispute: 'client_absent')]));
        server.on(_list, (_) => g.json(200, [_row(toDriver ? 'delivered' : 'refunded', end: 'assistance')]));
        server.on('POST /api/v1/admin/returns/$_return/decisions', (_) => g.json(200, _row(toDriver ? 'delivered' : 'refunded', end: 'assistance')));
      });
      expect(find.text('L’argent attend ta décision.'), findsOneWidget);
      expect(find.text('Le chauffeur dit que le client n’est pas venu.'), findsOneWidget);
      expect(find.text('Répondre pour le chauffeur'), findsNothing);
      final label = toDriver ? 'Payer le chauffeur' : 'Rembourser le client';
      await _tap(tester, find.text(label));
      expect(find.textContaining(toDriver ? 'reçoit 765\u00a0F et Ouimoon 135\u00a0F' : 'retrouve 900\u00a0F, la totalité'), findsOneWidget);
      await _tap(tester, find.text('Annuler'));
      expect(_posts(server, '/decisions'), isEmpty);
      await _tap(tester, find.text(label));
      await _tap(tester, find.widgetWithText(FilledButton, toDriver ? 'Payer le chauffeur' : 'Rembourser'));
      expect(_posts(server, '/decisions'), hasLength(1));
      expect(jsonDecode(_posts(server, '/decisions').single.body as String), {'outcome': toDriver ? 'driver' : 'client', 'reasonCode': toDriver ? 'RETOUR_FAIT' : 'RETOUR_NON_FAIT'});
      expect(find.textContaining('Décision enregistrée'), findsOneWidget);
      expect(find.text('Aucun objet à rapporter.'), findsOneWidget);
      await _tap(tester, find.text('1 retour terminé cette semaine'));
      expect(find.text('Réglé par l’assistance.'), findsOneWidget);
      expect(find.text(label), findsNothing);
    });
  }

  testWidgets('un signalement d’objet oublié permet de demander le retour, jamais après un danger', (tester) async {
    for (final unseen in [false, true]) {
      final (server, _) = await _open(tester, (server) {
        server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [_report(unseen: unseen)]));
        server.on(_list, (_) => g.json(200, []));
        server.on(_list, (_) => g.json(200, [_row('asked')]));
        server.on('POST /api/v1/admin/incidents/$_incident/returns', (_) => g.json(200, _row('asked')));
      });
      final ask = find.text('Demander le retour au chauffeur');
      if (unseen) {
        expect(ask, findsNothing);
      } else {
        await _tap(tester, ask);
        expect(jsonDecode(_posts(server, '/returns').single.body as String), {'reasonCode': 'DEMANDE_DU_CLIENT'});
        expect(find.textContaining('suis sa réponse dans'), findsOneWidget);
        expect(ask, findsNothing, reason: 'one is open now');
      }
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('un serveur d’avant ne montre rien ; une liste en panne le dit sans cacher le reste', (tester) async {
    await _open(tester, (server) => server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [_report()])));
    expect(find.text('Objets à rapporter'), findsNothing);
    expect(find.text('Demander le retour au chauffeur'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _open(tester, (server) {
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [_report()]));
      server.on(_list, (_) => g.json(503, {'code': 'SERVICE_UNAVAILABLE'}));
    });
    expect(find.textContaining('Les retours d’objets n’ont pas pu être lus'), findsOneWidget);
    expect(find.textContaining('Un sac noir'), findsOneWidget);
  });

  testWidgets('tous les états tiennent sur un petit téléphone', (tester) async {
    for (final size in const [Size(280, 3200), Size(360, 3200), Size(800, 3200)]) {
      await _open(tester, (server) {
        server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [_report()]));
        server.on(_list, (_) => g.json(200, [
          for (final state in returnStateLabels.keys)
            _row(state, id: g.id(), danger: state == 'disputed', waits: const {'asked', 'disputed'}.contains(state), decidable: state == 'disputed',
                dispute: state == 'disputed' ? 'danger' : null, end: const {'delivered', 'refunded', 'cancelled'}.contains(state) ? 'client' : null),
        ]));
      }, size: size);
      await _tap(tester, find.text('3 retours terminés cette semaine'));
      expect(tester.takeException(), isNull, reason: '$size');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('« À traiter » montre ce qui attend, et rien de ce qui suit son cours', (tester) async {
    final (_, s) = await _open(tester, (server) {
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, []));
      server.on(_list, (_) => g.json(200, [_row('asked', waits: true, id: g.id()), _row('on_way', id: g.id()),
        _row('disputed', waits: true, decidable: true, dispute: 'driver_problem', id: g.id())]));
    });
    final board = TaskBoard(s, now: () => DateTime.utc(2027, 1, 1, 6));
    addTearDown(board.dispose);
    await tester.runAsync(board.load);
    final lines = [for (final t in board.tasks!) if (t.key.startsWith('return:')) (t.title, t.detail, t.urgency)];
    expect(lines, [('Objet à rapporter · 900\u00a0F', 'Sac · Course en ville · argent à décider', Urgency.urgent),
      ('Objet à rapporter', 'Sac · Course en ville · chauffeur à appeler', Urgency.soon)]);
  });
}
