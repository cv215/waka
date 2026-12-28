import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/assistance_pages.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/tasks.dart';

import 'governance_test.dart' as g;
import 'statistics_test.dart' show nb;

const _list = 'GET /api/v1/admin/unsettled-voyage-seats';

Map<String, Object?> _seat({String? id, String? started, bool reported = false}) => {'reservationId': id ?? g.id(), 'voyageId': g.id(),
  'fromPlace': 'Douala', 'toPlace': 'Yaoundé', 'arrivalAt': '2026-12-14T15:00:00Z', 'seats': 1, 'totalXaf': 6000, 'startedAt': started,
  'reported': reported};

Future<(g.Server, AgentSession)> _open(WidgetTester tester, Size size, void Function(g.Server) routes) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (server, s, _) = (await tester.runAsync(() => g.ready(['ASSISTANCE'])))!;
  server.on('GET /api/v1/admin/incidents', (_) => g.json(200, []));
  server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
  routes(server);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: AssistancePage(session: s))));
  await _settle(tester);
  return (server, s);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

void main() {
  test('voyage à régler : lecture stricte', () {
    final seat = UnsettledSeat.parse(_seat(started: '2026-12-14T16:00:00Z', reported: true));
    expect(seat.startedInTime, isFalse);
    expect(UnsettledSeat.parse(_seat(started: '2026-12-14T10:00:00Z')).startedInTime, isTrue);
    expect(UnsettledSeat.parse(_seat()).startedInTime, isFalse);
    // Audit of 21 December 2026: why the server keeps a seat, when it is neither of the two reasons of before.
    expect(UnsettledSeat.parse(_seat(started: '2026-12-14T10:00:00Z')).absenceClaimed, isTrue);
    expect(UnsettledSeat.parse(_seat(started: '2026-12-14T10:00:00Z', reported: true)).absenceClaimed, isFalse);
    expect(seat.absenceClaimed || UnsettledSeat.parse(_seat()).absenceClaimed, isFalse);
    for (final bad in [{..._seat(), 'clientAccountId': g.id()}, {..._seat(), 'totalXaf': 0}, {..._seat(), 'seats': '1'},
      {..._seat(), 'reported': null}, {..._seat(), 'arrivalAt': null}, {..._seat()}..remove('startedAt')]) {
      expect(() => UnsettledSeat.parse(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
  });

  testWidgets('voyage à régler : une absence refusée sans preuve se lit avant de décider', (tester) async {
    await _open(tester, const Size(360, 2400), (server) => server.on(_list, (_) => g.json(200, [_seat(started: '2026-12-14T10:00:00Z')])));
    expect(find.textContaining('n’a pas montré la voiture au rendez-vous'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // Founder, 22 December 2026: a passenger on board who reports a problem; part of the money is with the driver already.
  testWidgets('voyage à régler : passager monté à bord, l’avance se lit et « absent » n’est plus proposé', (tester) async {
    await _open(tester, const Size(360, 2400), (server) => server.on(_list, (_) => g.json(200,
        [{..._seat(started: '2026-12-14T10:00:00Z', reported: true), 'boardedAt': '2026-12-14T10:05:00Z'}])));
    expect(find.textContaining('a déjà reçu 30 % de sa part'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Passager absent'), findsNothing);
    expect(find.widgetWithText(OutlinedButton, 'Rembourser le passager'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final (outcome, label, confirmLabel) in [('client', 'Rembourser le passager', 'Rembourser'),
    ('driver', 'Payer le chauffeur', 'Payer le chauffeur'), ('absent', 'Passager absent', 'Appliquer les 30 %')]) {
    testWidgets('voyage à régler : $label, après confirmation seulement', (tester) async {
      final id = g.id();
      final (server, _) = await _open(tester, const Size(1200, 2400), (server) {
        server.on(_list, (_) => g.json(200, [_seat(id: id, started: outcome == 'absent' ? '2026-12-14T16:00:00Z' : null)]));
        server.on(_list, (_) => g.json(200, []));
        server.on('POST /api/v1/admin/voyage-reservations/$id/settlements', (_) => g.json(200, _seat(id: id)));
      });
      Iterable posts() => server.requests.where((r) => r.url.path.endsWith('/settlements'));
      expect(find.textContaining('Douala → Yaoundé · 6${nb}000\u00a0F'), findsOneWidget);
      // « Passager absent » only when the car left.
      expect(find.textContaining('jamais démarré'), outcome == 'absent' ? findsNothing : findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Passager absent'), outcome == 'absent' ? findsOneWidget : findsNothing);
      final open = find.widgetWithText(OutlinedButton, label);
      await tester.tap(open);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Annuler'));
      await tester.pumpAndSettle();
      expect(posts(), isEmpty);
      await tester.tap(open);
      await tester.pumpAndSettle();
      final confirm = find.widgetWithText(FilledButton, confirmLabel);
      await tester.enterText(find.widgetWithText(TextField, 'Motif (code)'), 'non fait');
      await tester.pump();
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.enterText(find.widgetWithText(TextField, 'Motif (code)'), 'DEUX_TEMOINS');
      await tester.pump();
      await tester.tap(confirm);
      await _settle(tester);
      expect(jsonDecode(posts().single.body as String), {'outcome': outcome, 'reasonCode': 'DEUX_TEMOINS'});
      expect(find.textContaining('Décision enregistrée'), findsOneWidget);
      expect(find.text('Aucun voyage à régler.'), findsOneWidget);
    });
  }

  testWidgets('voyage à régler : déjà réglé par un collègue, la liste est relue et rien n’est promis', (tester) async {
    final id = g.id();
    await _open(tester, const Size(1200, 2400), (server) {
      server.on(_list, (_) => g.json(200, [_seat(id: id)]));
      server.on(_list, (_) => g.json(200, []));
    });
    await tester.tap(find.widgetWithText(OutlinedButton, 'Rembourser le passager'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Rembourser'));
    await _settle(tester);
    expect(find.textContaining('déjà été réglée'), findsOneWidget);
    expect(find.text('Aucun voyage à régler.'), findsOneWidget);
  });

  testWidgets('voyage à régler : le signalement du passager est annoncé, sans débordement à 320 px', (tester) async {
    final (_, s) = await _open(tester, const Size(320, 2400), (server) {
      server.on(_list, (_) => g.json(200, [_seat(started: '2026-12-14T10:00:00Z', reported: true), _seat(started: '2026-12-14T16:00:00Z')]));
    });
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Le passager a signalé un problème'), findsOneWidget);
    expect(find.textContaining('après l’arrivée prévue.'), findsOneWidget);
    final board = TaskBoard(s);
    await tester.runAsync(board.load);
    expect(board.problems, isEmpty);
    expect(board.tasks!.map((t) => t.title), everyElement('Voyage à régler · 6${nb}000\u00a0F'));
    expect(board.tasks!.map((t) => t.section).toSet(), {AdminSection.assistance});
    board.dispose();
  });
}
