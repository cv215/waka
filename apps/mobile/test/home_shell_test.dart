import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/ouimoon_glass.dart';
import 'package:waka_mobile/core/presentation/theme_choice.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/home/presentation/home_shell.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';

import 'city_ride_test.dart' show RideFixture;
import 'driver_document_test.dart' as fixture;
import 'voyages_page_test.dart' show iso, departure, settle;

Future<(LoginFlow, RideFixture)> _open(WidgetTester tester, {void Function(RideFixture)? before}) async {
  tester.view.physicalSize = const Size(900, 2000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (login, gateway) = (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = RideFixture(session);
    before?.call(gateway);
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
  await tester.pumpWidget(MaterialApp(home: HomeShell(login: login, course: const Text('carte des courses'),
      voyages: const Text('voyages'))));
  await settle(tester);
  return (login, gateway);
}

void main() {
  testWidgets('quatre onglets en bas ; la course est le premier écran', (tester) async {
    await _open(tester, before: (server) => server.access = 'none');
    expect(find.text('carte des courses'), findsOneWidget);
    for (final tab in ['Course', 'Voyages', 'Activité', 'Compte']) {
      expect(find.descendant(of: find.byType(FloatingTabs), matching: find.text(tab)), findsOneWidget);
    }
    // A screen reader opens a tab with its own touch, not only a finger on the screen.
    final semantics = tester.ensureSemantics();
    tester.semantics.tap(find.semantics.byLabel('Compte'));
    await settle(tester);
    semantics.dispose();
    for (final row in ['Mon argent', 'Devenir chauffeur', 'Apparence', 'Se déconnecter']) {
      expect(find.text(row), findsWidgets, reason: row);
    }
    await tester.tap(find.text('Devenir chauffeur'));
    await settle(tester);
    expect(find.text('Devenir chauffeur'), findsWidgets);
    expect(find.text('Chauffeur particulier'), findsOneWidget, reason: 'the file in progress, one profile at a time');
    // Founder, 10 December 2026: a file not yet sent may still switch type, in place (never a second file).
    expect(find.text('Tu t’es trompé de type\u00a0?'), findsOneWidget);
    expect(find.text('Taxi'), findsOneWidget, reason: 'the other type, to switch the same file');
  });

  testWidgets('Activité : la course en cours en haut (un toucher la rouvre), puis l’historique', (tester) async {
    final (_, server) = await _open(tester, before: (server) {
      server.inProgress = true;
      server.rideState = 'confirmed';
      server.past = [
        {'reservationId': '91111111-2222-4333-8444-555555555555', 'mode': 'shared', 'seats': 1, 'priceXaf': 370, 'refundXaf': null,
          'state': 'finished', 'createdAt': iso(departure), 'dropoff': {'latitude': 3.8935, 'longitude': 11.509}},
        {'reservationId': '81111111-2222-4333-8444-555555555555', 'mode': 'vip', 'seats': 1, 'priceXaf': 4625, 'refundXaf': 4625,
          'state': 'cancelled_by_client', 'createdAt': iso(departure), 'dropoff': null},
      ];
    });
    await tester.tap(find.text('Activité'));
    await settle(tester);
    expect(find.text('En cours'), findsOneWidget);
    expect(find.textContaining('Ton chauffeur arrive'), findsOneWidget);
    expect(find.text('Historique'), findsOneWidget);
    expect(find.textContaining('370\u00a0F · Terminée'), findsOneWidget);
    expect(find.textContaining('4 625\u00a0F · Annulée · remboursé 4 625\u00a0F'), findsOneWidget);
    await tester.tap(find.text('En cours'));
    await settle(tester);
    expect(find.text('carte des courses'), findsOneWidget, reason: 'the ride opens on the map tab');

    // Coming back keeps the list on screen while it is read again (founder, 4 December 2026: no empty screen).
    server.inProgress = false;
    server.past = [...server.past, {'reservationId': '71111111-2222-4333-8444-555555555555', 'mode': 'shared', 'seats': 2,
      'priceXaf': 740, 'refundXaf': null, 'state': 'finished', 'createdAt': iso(departure), 'dropoff': null}];
    await tester.tap(find.text('Activité'));
    await tester.pump();
    expect(find.textContaining('370\u00a0F · Terminée'), findsOneWidget, reason: 'what was read stays during the new reading');
    expect(find.byType(LoadingRows), findsNothing);
    await settle(tester);
    expect(find.textContaining('740\u00a0F · Terminée'), findsOneWidget, reason: 'then the new answer replaces it');
    expect(find.text('En cours'), findsNothing);
  });

  testWidgets('Compte : l’apparence change le thème ; se déconnecter efface la session', (tester) async {
    final (login, _) = await _open(tester);
    await tester.tap(find.text('Compte'));
    await settle(tester);
    expect(find.text('Chauffeur particulier · actif'), findsOneWidget, reason: 'the profile in service, under the name');
    expect(find.text('Mon profil chauffeur'), findsOneWidget);
    expect(find.text('3 200\u00a0F'), findsOneWidget, reason: 'credit and earnings beside « Mon argent »');
    await tester.tap(find.text('Apparence'));
    await settle(tester);
    addTearDown(() => wakaThemeChoice.value = WakaThemeChoice.dark);
    await tester.tap(find.text('Cameroun (vert, rouge, jaune)'));
    await settle(tester);
    expect(wakaThemeChoice.value, WakaThemeChoice.cameroon);
    await tester.tapAt(const Offset(450, 100));
    await settle(tester);
    await tester.tap(find.text('Se déconnecter'));
    await settle(tester);
    expect(login.session, isNull);
  });

  /// The bar alone, after a button standing for « Où vas-tu ? », with the browser's page element under the glass made
  /// focusable and readable as a platform view is (the trap of the simulation).
  Future<List<int>> tabsAlone(WidgetTester tester) async {
    MapShield.debugSurface = () => Focus(child: Semantics(label: 'surface', button: true, onTap: () {},
        child: const SizedBox.expand()));
    addTearDown(() => MapShield.debugSurface = null);
    tester.view.physicalSize = const Size(1366, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final opened = <int>[];
    var selected = 0;
    await tester.pumpWidget(MaterialApp(home: StatefulBuilder(builder: (context, setState) => Scaffold(
      extendBody: true,
      body: Center(child: TextButton(onPressed: () {}, child: const Text('Où vas-tu\u00a0?'))),
      bottomNavigationBar: FloatingTabs(selected: selected, onSelected: (i) => setState(() { opened.add(i); selected = i; })),
    ))));
    await tester.pumpAndSettle();
    return opened;
  }

  /// The name of what holds the keyboard focus: one of the tabs, the button, or something else.
  String focusedName(WidgetTester tester) {
    for (final name in ['Course', 'Voyages', 'Activité', 'Compte', 'Où vas-tu\u00a0?']) {
      if (Focus.of(tester.element(find.text(name))).hasPrimaryFocus) return name;
    }
    return FocusManager.instance.primaryFocus?.toString() ?? 'rien';
  }

  testWidgets('clavier : Tab va de Course à Compte dans l’ordre, jamais sur la surface ; Entrée et Espace ouvrent',
      (tester) async {
    final opened = await tabsAlone(tester);
    final reached = <String>[];
    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      reached.add(focusedName(tester));
    }
    expect(reached, ['Où vas-tu\u00a0?', 'Course', 'Voyages', 'Activité', 'Compte', 'Où vas-tu\u00a0?'],
        reason: 'the four tabs in order, then back to the page: the surface under them is never reached');
    // Back to Voyages, then Enter opens it; Space opens Compte.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(focusedName(tester), 'Voyages');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(opened, [1]);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(focusedName(tester), 'Compte');
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(opened, [1, 3]);
  });

  testWidgets('clavier : l’onglet atteint porte un anneau de la couleur du texte, les autres non', (tester) async {
    await tabsAlone(tester);
    Color? ring(String name) => (tester.widget<AnimatedContainer>(find.ancestor(of: find.text(name),
        matching: find.byType(AnimatedContainer))).decoration! as BoxDecoration).border?.top.color;
    final text = Theme.of(tester.element(find.text('Course'))).colorScheme.onSurface;
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    }
    await tester.pumpAndSettle();
    expect(focusedName(tester), 'Voyages');
    expect(ring('Voyages'), text);
    for (final other in ['Course', 'Activité', 'Compte']) {
      expect(ring(other), Colors.transparent, reason: other);
    }
  });

  testWidgets('lecteur d’écran : quatre boutons nommés, focalisables, l’onglet ouvert annoncé ; aucune surface lue',
      (tester) async {
    final opened = await tabsAlone(tester);
    final semantics = tester.ensureSemantics();
    for (final (i, name) in ['Course', 'Voyages', 'Activité', 'Compte'].indexed) {
      expect(tester.getSemantics(find.bySemanticsLabel(name)), isSemantics(label: name, isButton: true,
          isFocusable: true, hasSelectedState: true, isSelected: i == 0, hasTapAction: true), reason: name);
    }
    expect(find.bySemanticsLabel('surface'), findsNothing, reason: 'the page element under the glass is not read');
    tester.semantics.tap(find.semantics.byLabel('Activité'));
    await tester.pumpAndSettle();
    expect(opened, [2]);
    expect(tester.getSemantics(find.bySemanticsLabel('Activité')), isSemantics(isSelected: true));
    semantics.dispose();
  });
}
