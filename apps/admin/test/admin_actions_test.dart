import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/assistance_pages.dart';
import 'package:waka_admin/src/pages.dart';

import 'admin_layout_test.dart' show mount;
import 'admin_test.dart' show detailJson;
import 'governance_test.dart' as g;
import 'incident_context_test.dart' show contextJson, incidentJson, alertJson;
import 'staff_notices_test.dart' show settle;
import 'workspace_test.dart' show application, session;

void main() {
  testWidgets('À 320 px on peut ouvrir un dossier, voir un blocage et déplier les caractéristiques', (tester) async {
    final id = g.id();
    var reads = 0;
    final s = await session(tester, ['ADMISSION'], (server) {
      server.on('GET /api/v1/admin/work-items', (_) => g.json(200, {
        'items': [{...application('taxi', const Duration(days: 2)), 'applicationId': id}],
        'next': null,
      }));
      server.on('GET /api/v1/admin/driver-applications/$id', (_) {
        reads++;
        return g.json(200, detailJson(id));
      });
    });
    await mount(tester, QueuePage(session: s), scale: 1);
    expect(find.text('Ouvrir').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Ouvrir'));
    await settle(tester);
    final warning = find.textContaining('Approbation bloquée.');
    expect(warning.hitTestable(), findsOneWidget);
    expect(find.text('Plaque'), findsNothing);
    expect(find.textContaining('AB 12').hitTestable(), findsOneWidget);
    final details = find.text('Fiche du véhicule');
    await tester.tap(details);
    await tester.pumpAndSettle();
    expect(find.text('Plaque'), findsOneWidget);
    expect(find.text('AB 12'), findsOneWidget);
    await tester.tap(details);
    await tester.pumpAndSettle();
    expect(find.text('Plaque'), findsNothing);
    expect(warning.hitTestable(), findsOneWidget);
    expect(reads, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Sur téléphone une urgence reste visible et seule une action explicite lit le trajet', (tester) async {
    final id = g.id(), at = g.now();
    var reads = 0;
    final s = await session(tester, ['ASSISTANCE'], (server) {
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [incidentJson(id)]));
      server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/emergency-alerts', (_) => g.json(200, [
        {'incidentId': id, 'firstAt': at, 'lastAt': at, 'presses': 1},
      ]));
      server.on('GET /api/v1/admin/incidents/$id/context', (_) {
        reads++;
        return g.json(200, contextJson(id, alert: alertJson()));
      });
    });
    await mount(tester, AssistancePage(session: s), scale: 1);
    expect(find.textContaining('URGENCE · dernier appui').hitTestable(), findsOneWidget);
    for (final label in ['Décider', 'Trajet', 'Messages']) {
      expect(find.text(label).hitTestable(), findsOneWidget);
    }
    expect(reads, 0);
    await tester.tap(find.text('Trajet'));
    await settle(tester);
    expect(reads, 1);
    expect(find.text('Urgence envoyée par le client').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
