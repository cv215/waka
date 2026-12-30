import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/admin_api.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/models.dart';
import 'package:waka_admin/src/voyage_seats_page.dart';

import 'admin_test.dart' show id, now;
import 'governance_test.dart' as g;

/// Founder, 11 December 2026: examiners set the passenger seats of a minibus or a coach for voyages only (up to 30). The
/// rules are the server's (VoyageSeatsMySqlVerificationTest); here, what the administration reads, shows and sends.
Map<String, Object?> item({String? applicationId, int total = 16, int? max, int? seats, String? setAt, int city = 4}) => {
  'applicationId': applicationId ?? id(), 'firstName': 'Paul', 'brand': 'Toyota', 'model': 'Hiace', 'year': 2019,
  'color': 'Blanc', 'authorizedTotalCapacity': total, 'cityPassengers': city, 'voyageSeats': seats,
  'maxVoyageSeats': max ?? (total - 1 > 30 ? 30 : total - 1), 'setAt': seats == null ? null : (setAt ?? now()),
};

Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

void main() {
  test('lecture stricte : 7 occupants au moins, 6 à 30 places, aucun compte ni plaque', () {
    final items = VoyageSeatsItem.parseList([item(), item(total: 40, seats: 30)]);
    expect(items.first.car, 'Toyota · Hiace · Blanc · 2019');
    expect(items.first.maxVoyageSeats, 15);
    expect(items.last.maxVoyageSeats, 30, reason: 'never above 30');
    for (final bad in [
      [item(total: 6)],
      [item(max: 16)],
      [item(seats: 16)],
      [item(seats: 5)],
      [{...item(), 'voyageSeats': 10}],
      [{...item(seats: 10), 'setAt': null}],
      [{...item(), 'accountId': id()}],
      [{...item(), 'registration': 'CE 3187 TX'}],
      [item(applicationId: '33333333-3333-4333-8333-333333333333'), item(applicationId: '33333333-3333-4333-8333-333333333333')],
    ]) {
      expect(() => VoyageSeatsItem.parseList(bad), throwsA(isA<ResponseShapeError>()), reason: '$bad');
    }
  });

  testWidgets('un nombre hors limites ne part pas', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    final before = server.requests.length;
    for (final seats in [0, 5, 31]) {
      await tester.runAsync(() => expectLater(s.api.setVoyageSeats(s.client!, s.clientRef, s.admin!, id(), seats),
          throwsA(isA<ApiProblem>().having((p) => p.status, 'status', 400))));
    }
    expect(server.requests.length, before, reason: 'nothing sent');
  });

  testWidgets('fixer 15 places pour un minibus de 16 occupants, puis la liste se recharge', (tester) async {
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (server, s, _) = (await tester.runAsync(() => g.ready(['ADMISSION'])))!;
    final file = id();
    server.on('GET /api/v1/admin/voyage-seats', (_) => g.json(200, [item(applicationId: file, city: 5)]));
    server.on('POST /api/v1/admin/voyage-seats/$file', (_) => g.json(200, item(applicationId: file, seats: 15)));
    server.on('GET /api/v1/admin/voyage-seats', (_) => g.json(200, [item(applicationId: file, seats: 15)]));
    await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: VoyageSeatsPage(session: s)));
    await settle(tester);
    expect(find.text('À fixer'), findsOneWidget);
    expect(find.text('En ville, rien ne change : 3 places en partagé, un groupe de 4 en VIP.'), findsOneWidget, reason: 'founder, 30 December 2026');
    await tester.tap(find.textContaining('Paul · Toyota'));
    await settle(tester);
    expect(find.textContaining('En ville : 3 passagers en partagé, 4 en VIP'), findsOneWidget, reason: 'five seats on the file, four in town');
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await settle(tester);
    await tester.tap(find.text('15 places').last);
    await settle(tester);
    await tester.tap(find.text('Enregistrer les places'));
    await settle(tester);
    final sent = server.requests.where((r) => r.method == 'POST' && r.url.path == '/api/v1/admin/voyage-seats/$file').toList();
    expect(sent, hasLength(1));
    expect(sent.single.body, '{"seats":"15"}');
    expect(find.text('15'), findsOneWidget, reason: 'the list was reloaded');
  });
}
