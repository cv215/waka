import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/finance_page.dart';
import 'package:waka_admin/src/assistance_pages.dart';
import 'package:waka_admin/src/statistics_page.dart';
import 'package:waka_admin/src/governance_pages.dart';
import 'package:waka_admin/src/pages.dart';

import 'finance_test.dart' as finance;
import 'governance_test.dart' as g;
import 'staff_notices_test.dart' show realTypeface, settle;
import 'statistics_test.dart' as stats;
import 'workspace_test.dart' as w;

Future<void> mount(WidgetTester tester, Widget body, {Size size = const Size(320, 568), double scale = 1.3}) async {
  await realTypeface(tester);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildAdminTheme(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: Scaffold(body: body),
  ));
  await settle(tester);
}

void main() {
  testWidgets('Un dossier ouvert en deux colonnes garde son contenu en passant sur tablette et téléphone', (tester) async {
    var reads = 0;
    final s = await w.session(tester, ['ASSISTANCE', 'PRIVACY'], (server) {
      final item = w.incident('behaviour', 'contested', const Duration(hours: 2));
      server.on('GET /api/v1/admin/incidents', (_) { reads++; return g.json(200, [item]); });
      server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/privacy-requests', (_) => g.json(200, []));
    });
    await mount(tester, Workspace(session: s), size: const Size(1440, 900), scale: 1);
    await tester.tap(find.text('Comportement signalé'));
    await settle(tester);
    final opened = tester.state(find.byType(AssistancePage));
    final initial = reads;
    for (final size in const [Size(1180, 700), Size(1024, 768), Size(768, 1024), Size(360, 740), Size(844, 390),
                              Size(1440, 900), Size(320, 568)]) {
      tester.view.physicalSize = size;
      await settle(tester);
      expect(find.text('Incidents'), findsOneWidget);
      expect(tester.state(find.byType(AssistancePage)), same(opened), reason: 'Même état de saisie après rotation');
      expect(reads, initial);
      expect(tester.takeException(), isNull);
    }
    await tester.tap(find.byIcon(Icons.arrow_back));
    await settle(tester);
    expect(find.text('Comportement signalé'), findsOneWidget);
  });

  testWidgets('Sur téléphone, ouvrir ou refermer l’aide laisse la sécurité et les erreurs visibles', (tester) async {
    final s = await w.session(tester, ['ASSISTANCE', 'PRIVACY'], (server) {
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [w.incident('safety', 'open', const Duration(minutes: 2))]));
      server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/privacy-requests', (_) => g.json(503, {}));
    });
    await mount(tester, Workspace(session: s), size: const Size(360, 800), scale: 1.15);
    final help = find.text('Comment sont classées les demandes ?');
    final details = find.textContaining('Les plus urgentes passent');
    void alerts() {
      expect(find.text('Incident de sécurité').hitTestable(), findsOneWidget);
      expect(find.text('Urgent'), findsOneWidget);
      expect(find.textContaining('Données personnelles :').hitTestable(), findsOneWidget);
    }
    alerts();
    expect(details, findsNothing);
    await tester.tap(help);
    await settle(tester);
    alerts();
    expect(details, findsOneWidget);
    await tester.tap(help);
    await settle(tester);
    alerts();
    expect(details, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Accueil mobile : les urgences, les accès et les chiffres restent à portée de main', (tester) async {
    final s = await w.session(tester, ['HABILITATIONS', 'ADMISSION', 'ASSISTANCE', 'STATISTICS', 'TEAM', 'FINANCE'], (server) {
      server.on('GET /api/v1/admin/work-items', (_) => g.json(200, {
        'items': [w.application('taxi', const Duration(days: 3)), w.application('private', const Duration(hours: 4))], 'next': null,
      }));
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, [w.incident('safety', 'open', const Duration(minutes: 27))]));
      server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/finance/overview', (_) => g.json(200, finance.overview(credit: 184000)));
      server.on('GET /api/v1/admin/finance/cases', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/refunds', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/team', (_) => g.json(200, {'members': [], 'invitations': [], 'assignable': []}));
      server.on('GET /api/v1/admin/statistics', (_) => g.json(200, stats.statistics(7)));
    });
    await mount(tester, Workspace(session: s), size: const Size(390, 844), scale: 1);
    final page = find.byType(Scrollable).first;
    Future<void> reach(Finder target) async {
      await tester.scrollUntilVisible(target, 90, scrollable: page);
      await tester.pumpAndSettle();
    }
    // K103: the figures come first, the emergencies are said beside their title, and all that was here follows.
    expect(find.textContaining('Solde de Ouimoon').hitTestable(), findsOneWidget);
    expect(find.text('2 urgences').hitTestable(), findsOneWidget);
    await reach(find.text('Clients actifs'));
    expect(tester.getSize(find.bySemanticsLabel('Clients actifs, aujourd’hui 4, hier 2')).height, greaterThanOrEqualTo(48));
    tester.view.physicalSize = const Size(320, 568);
    await settle(tester);
    tester.state<ScrollableState>(page).position.jumpTo(0);
    await settle(tester);
    for (final label in ['3 à traiter', 'Incident de sécurité', 'Candidature taxi', 'Candidatures', 'Assistance', 'Solde attendu']) {
      await reach(find.text(label));
      expect(find.text(label).hitTestable(), findsOneWidget, reason: label);
    }
    await tester.scrollUntilVisible(find.text('Tout voir'), -90, scrollable: page);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tout voir'));
    await settle(tester);
    expect(find.text('Candidature voiture'), findsOneWidget);
    expect(find.text('Incident de sécurité'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Argent').hitTestable(), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Assistance · 1'));
    await settle(tester);
    expect(find.text('Incident de sécurité'), findsOneWidget);
    expect(find.text('Candidature voiture'), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Tout'));
    await settle(tester);
    expect(find.text('Candidature voiture'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Voyage bloqué sur téléphone : le motif et les deux actions restent disponibles', (tester) async {
    final s = await w.session(tester, ['ASSISTANCE'], (server) {
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, [
        {'voyageId': g.id(), 'departureAt': g.now(), 'failures': 10},
      ]));
    });
    await mount(tester, AssistancePage(session: s));
    final list = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.text('10 codes erronés'), 160, scrollable: list);
    await tester.pumpAndSettle();
    expect(find.text('Fiche du chauffeur').hitTestable(), findsOneWidget);
    expect(find.text('Débloquer').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Statistiques : la période et les compteurs tiennent sur un petit téléphone', (tester) async {
    final s = await w.session(tester, ['STATISTICS'], (server) {
      server.on('GET /api/v1/admin/statistics', (_) => g.json(200, stats.statistics(30)));
    });
    await mount(tester, StatisticsPage(session: s));
    expect(find.text('Du 6 novembre au 5 décembre 2026'), findsOneWidget);
    expect(find.text('Nouveaux comptes'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Connexion et candidatures en portrait, en paysage et sur tablette', (tester) async {
    final s = await w.session(tester, ['ADMISSION'], (server) {
      server.on('GET /api/v1/admin/work-items', (_) => g.json(200, {
        'items': [w.application('taxi', const Duration(hours: 4))], 'next': null,
      }));
    });
    for (final page in [AdminHome(session: AgentSession(g.Server().api())), QueuePage(session: s)]) {
      await mount(tester, page, scale: 1.15);
      for (final size in const [Size(280, 620), Size(568, 320), Size(768, 1024), Size(1024, 768)]) {
        tester.view.physicalSize = size;
        await settle(tester);
        expect(find.text(page is QueuePage ? 'Candidatures à examiner' : 'Connexion agent'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('320 px, texte agrandi : le montant et les lignes d’activité restent accessibles', (tester) async {
    final s = await w.session(tester, ['HABILITATIONS', 'STATISTICS', 'ADMISSION', 'FINANCE', 'TEAM'], (server) {
      server.on('GET /api/v1/admin/statistics', (_) => g.json(200, stats.statistics(7)));
      server.on('GET /api/v1/admin/finance/cases', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/refunds', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/finance/overview', (_) => g.json(200, finance.overview(credit: 12345678)));
      server.on('GET /api/v1/admin/team', (_) => g.json(200, {'members': [], 'invitations': [], 'assignable': []}));
      server.on('GET /api/v1/admin/work-items', (_) => g.json(200, {
        'items': [w.application('private', const Duration(days: 3))], 'next': null,
      }));
    });
    await mount(tester, Workspace(session: s));
    // K103: the figures first, then the work.
    await tester.scrollUntilVisible(find.text('Candidature voiture'), 160);
    await tester.pumpAndSettle();
    expect(find.text('3 j'), findsOneWidget);
    await tester.scrollUntilVisible(find.text(francs(12346703)), 160);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Clients actifs'), 160);
    await tester.pumpAndSettle();
    expect(find.text('↑ 4'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('700 × 320 : la cloche et la déconnexion restent accessibles en paysage', (tester) async {
    final s = await w.session(tester, ['ADMISSION', 'ASSISTANCE', 'PRIVACY'], (server) {
      server.on('GET /api/v1/admin/work-items', (_) => g.json(200, {'items': [], 'next': null}));
      server.on('GET /api/v1/admin/incidents', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/locked-voyages', (_) => g.json(200, []));
      server.on('GET /api/v1/admin/privacy-requests', (_) => g.json(200, []));
    });
    await mount(tester, Workspace(session: s), size: const Size(700, 320), scale: 1);
    await tester.tap(find.byTooltip('Rubriques'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Se déconnecter'), 100, scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    expect(find.text('Se déconnecter').hitTestable(), findsOneWidget);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Notifications').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('320 px : la jauge reste consultable et son nouveau départ annulable', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['FINANCE'])))!;
    server.on('GET /api/v1/admin/finance/overview', (_) => g.json(200, finance.overview(credit: 12345678)));
    server.on('GET /api/v1/admin/finance/cases', (_) => g.json(200, []));
    server.on('GET /api/v1/admin/refunds', (_) => g.json(200, []));
    server.on('GET /api/v1/admin/finance/provider-balance', (_) => g.json(200, finance.balance()));
    await mount(tester, FinancePage(session: s));
    final warning = find.textContaining('Il reste moins de 20 % du solde de départ');
    expect(warning.hitTestable(), findsOneWidget, reason: 'l’alerte est visible dès l’ouverture');
    expect(find.textContaining('Chaque prestataire a sa jauge'), findsNothing);
    final reset = find.text('Repartir du solde actuel');
    await tester.scrollUntilVisible(reset, 150);
    await tester.pumpAndSettle();
    await tester.tap(reset);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    final help = find.text('Comment lire la jauge ?');
    await tester.scrollUntilVisible(help, 120);
    await tester.pumpAndSettle();
    await tester.tap(help);
    await tester.pumpAndSettle();
    expect(find.textContaining('Chaque prestataire a sa jauge'), findsOneWidget);
    expect(warning, findsOneWidget);
    await tester.scrollUntilVisible(find.text('12\u202f346\u202f703\u00a0F'), 150);
    await tester.pumpAndSettle();
    expect(find.text('12\u202f346\u202f703\u00a0F').hitTestable(), findsOneWidget);
    expect(server.requests.where((r) => r.url.path.endsWith('/resets')), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('320 px : tous les droits à donner restent lisibles avant de confirmer ou annuler', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    server.on('GET /api/v1/admin/grants', (_) => g.json(200, []));
    await mount(tester, GrantsPage(session: s));
    final list = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
    await tester.enterText(find.byType(TextField), g.id());
    for (final code in grantableFunctions) {
      final check = find.widgetWithText(CheckboxListTile, functionLabels[code]!);
      await tester.scrollUntilVisible(check, 120, scrollable: list);
      await tester.pumpAndSettle();
      await tester.tap(check);
      await tester.pumpAndSettle();
    }
    final grant = find.text('Donner ces accès');
    await tester.scrollUntilVisible(grant, 120, scrollable: list);
    await tester.pumpAndSettle();
    await tester.tap(grant);
    await tester.pumpAndSettle();
    for (final code in grantableFunctions) {
      expect(find.text('• ${functionLabels[code]}'), findsOneWidget);
    }
    final last = find.text('• ${functionLabels[grantableFunctions.last]}');
    await tester.ensureVisible(last);
    await tester.pumpAndSettle();
    expect(last.hitTestable(), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(server.requests.where((r) => r.method == 'POST' && r.url.path.endsWith('/grants')), isEmpty);
    expect(tester.takeException(), isNull);
  });
}
