import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/expired_papers_page.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/pages.dart';
import 'package:waka_admin/src/tasks.dart';

import 'driver_pieces_test.dart' show size;
import 'governance_test.dart' as g;
import 'vehicle_conditions_test.dart' show settle;

/// K99 (founder, 26 December 2026: « Prévenir sans bloquer »). Who may read the list and what is in it is the server's
/// (DriverPiecesMySqlVerificationTest); here, what the administration reads and shows.
Map<String, Object?> paper({String? id, String code = 'INSURANCE', int daysAgo = 3, String? firstName = 'Paul', bool own = false}) {
  final end = DateTime.now().toUtc().subtract(Duration(days: daysAgo));
  return {
    'documentId': id ?? g.id(), 'applicationId': g.id(), 'category': 'taxi', 'firstName': firstName, 'brand': 'Toyota', 'model': 'Corolla',
    'color': 'Jaune', 'year': 2019, 'code': code, 'document': 'Attestation du véhicule en cours de validité',
    'validUntil': end.toIso8601String().substring(0, 10), 'own': own,
  };
}

void main() {
  const route = 'GET /api/v1/admin/expired-car-papers';

  test('lecture stricte : douze champs, aucun compte ni plaque', () {
    final item = ExpiredCarPaper.parseList([paper()]).single;
    expect((item.name, item.car), ('Attestation d’assurance', 'Toyota · Corolla · Jaune · 2019'));
    final twice = g.id();
    for (final bad in <Object?>[
      {'items': []},
      [{...paper(), 'accountId': g.id()}],
      [{...paper(), 'registration': 'CE 3187 TX'}],
      [Map.of(paper())..remove('own')],
      [{...paper(), 'validUntil': null}],
      [{...paper(), 'validUntil': '31/12/2026'}],
      [{...paper(), 'category': 'moto'}],
      [{...paper(), 'applicationId': '../1'}],
      [paper(id: twice), paper(id: twice)],
      List.generate(101, (_) => paper()),
    ]) {
      expect(() => ExpiredCarPaper.parseList(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
  });

  testWidgets('« À traiter » : une ligne jamais urgente ; « Candidatures » ouvre la liste, qui dit que rien n’est bloqué', (tester) async {
    size(tester, const Size(390, 2600));
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    server.on('GET /api/v1/admin/work-items', (_) => g.json(200, {'items': [], 'next': null}));
    server.on(route, (_) => g.json(200, [paper(daysAgo: 40), paper(code: 'TECHNICAL_INSPECTION', firstName: 'Aline')]));
    final board = TaskBoard(s);
    await tester.runAsync(board.load);
    expect(board.problems, isEmpty);
    final task = board.tasks!.single;
    expect((task.key, task.title, task.urgency), (expiredPapersTask, '2 papiers de voiture expirés', Urgency.normal));
    board.dispose();

    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(body: QueuePage(session: s))));
    await settle(tester);
    await tester.tap(find.byKey(const Key('open-expired-papers')));
    await settle(tester);
    expect(find.text('Attestation d’assurance · Paul'), findsOneWidget);
    expect(find.text('Visite technique · Aline'), findsOneWidget);
    expect(find.textContaining('Ses courses ne sont pas bloquées'), findsOneWidget);
  });

  testWidgets('sans la fonction ADMISSION, la liste n’est jamais demandée', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['FINANCE'])))!;
    final board = TaskBoard(s);
    await tester.runAsync(board.load);
    expect(server.requests.where((r) => r.url.path.contains('expired-car-papers')), isEmpty);
    board.dispose();
  });

  for (final format in const [Size(280, 653), Size(320, 568), Size(375, 812), Size(800, 360)]) {
    testWidgets('${format.width.toInt()}×${format.height.toInt()} : sans débordement, vide aussi', (tester) async {
      size(tester, format);
      final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
      server.on(route, (_) => g.json(200, [paper(own: true), paper(firstName: null)]));
      server.on(route, (_) => g.json(200, []));
      await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: ExpiredPapersPage(session: s)));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Attestation d’assurance · ta voiture'), findsOneWidget);
      await tester.tap(find.byTooltip('Actualiser'));
      await settle(tester);
      expect(find.text('Aucun papier de voiture expiré.'), findsOneWidget);
    });
  }
}
