import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_live_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_models.dart';
import 'package:waka_mobile/features/voyages/data/voyage_eta.dart';
import 'package:waka_mobile/features/voyages/presentation/voyages_page.dart';

import 'voyages_page_test.dart' show show, settle;

/// Founder, 31 December 2026 (« quand le client vient pour réserver sa place de voyage, il peut voir complètement comment le
/// voyage va se passer », then « Oui, étape par étape »): the trip told step by step before the button that books it.
void main() {
  final start = DateTime(2038, 3, 10, 7);
  DateTime at(int hours, [int minutes = 0]) => start.add(Duration(hours: hours, minutes: minutes));
  VoyageView voyage({int wait = 15, bool times = true, DateTime? leaves}) {
    final first = leaves ?? start;
    return VoyageView('v', 'private', 4, 'published', [
      VoyageStop('Yaoundé, gare de Mvan', first), VoyageStop('Edéa', first.add(Duration(hours: 4, minutes: 25 + wait))),
      VoyageStop('Douala, Akwa', first.add(const Duration(hours: 6, minutes: 45))),
    ], const {'0-1': 4000, '0-2': 6000, '1-2': 2000}, const {'0-1': 4, '0-2': 4, '1-2': 4}, times: !times ? null : [
      VoyageStopTime(first, 0), VoyageStopTime(first.add(const Duration(hours: 4, minutes: 25)), wait),
      VoyageStopTime(first.add(const Duration(hours: 6, minutes: 45)), 0),
    ]);
  }
  VoyagePlan plan(VoyageView v, {int short = 0, int meal = 0}) => VoyagePlan(v.stops, VoyageRoad(short, meal, const [
    RoadLeg(0, 1, 170000, 14400, [RidePoint(3.85, 11.5), RidePoint(3.8, 10.13)]),
    RoadLeg(1, 2, 65000, 6000, [RidePoint(3.8, 10.13), RidePoint(4.05, 9.7)]),
  ]));

  group('les étapes', () {
    test('le trajet complet : payer, monter, l’escale où l’on descend, arriver', () {
      final v = voyage(), steps = voyageJourney(v, 0, 2, plan(v));
      expect([for (final s in steps) (s.sign, s.time, s.title)], [
        (JourneySign.pay, null, 'Tu réserves et tu paies'),
        (JourneySign.board, '07:00', 'Yaoundé, gare de Mvan'),
        (JourneySign.stopover, '11:25', 'Edéa'),
        (JourneySign.arrive, '13:45', 'Douala, Akwa'),
      ]);
      expect(steps[2].lines, ['Arrêt de 15 min\u00a0: tu peux descendre un moment.', 'La voiture repart à 11:40, sois là avant.']);
    });

    test('un tronçon ne raconte que lui : la montée à l’escale, à l’heure où la voiture repart', () {
      final v = voyage();
      expect([for (final s in voyageJourney(v, 1, 2, plan(v))) (s.sign, s.time)],
          [(JourneySign.pay, null), (JourneySign.board, '11:40'), (JourneySign.arrive, '13:45')]);
      expect(voyageJourney(v, 1, 2, plan(v))[1].lines.first, 'La voiture arrive vers 11:25.', reason: 'it is there before it leaves again');
      expect(voyageJourney(v, 0, 2, plan(v))[1].lines.first, isNot(contains('arrive vers')));
      expect([for (final s in voyageJourney(v, 0, 1, plan(v))) (s.sign, s.time)],
          [(JourneySign.pay, null), (JourneySign.board, '07:00'), (JourneySign.arrive, '11:25')]);
    });

    test('les pauses annoncées : leur nombre et leur durée, et que l’on peut descendre', () {
      final v = voyage();
      final whole = voyageJourney(v, 0, 2, plan(v, short: 1, meal: 1)).singleWhere((s) => s.sign == JourneySign.breaks);
      expect(whole.title, 'Pauses en route');
      expect(whole.lines.first, '1 courte pause, 1 pause repas\u00a0: environ 40\u00a0min en tout.');
      expect(whole.lines.last, startsWith('Tu peux descendre te détendre ou manger.'));
      final short = voyageJourney(v, 0, 2, plan(v, short: 2)).singleWhere((s) => s.sign == JourneySign.breaks);
      expect(short.lines.last, startsWith('Tu peux descendre te détendre.'), reason: 'no meal in ten minutes');
      final part = voyageJourney(v, 1, 2, plan(v, short: 1, meal: 1)).singleWhere((s) => s.sign == JourneySign.breaks);
      expect(part.lines.first, 'Environ 10\u00a0min sur ton trajet.', reason: 'where the driver stops is not known: never a number of breaks');
      expect(voyageJourney(v, 0, 2, plan(v)).where((s) => s.sign == JourneySign.breaks), isEmpty);
      expect(voyageJourney(v, 0, 2, null).where((s) => s.sign == JourneySign.breaks), isEmpty, reason: 'the road could not be read');
    });

    test('un arrêt sans durée connue n’invite jamais à descendre', () {
      for (final v in [voyage(times: false), voyage(wait: 0)]) {
        final stop = voyageJourney(v, 0, 2, null).singleWhere((s) => s.sign == JourneySign.stopover);
        expect(stop.lines, ['Des passagers peuvent monter ou descendre.']);
      }
    });

    test('une escale à cheval sur minuit : la reprise se lit à la suite, l’arrivée dit son jour', () {
      final v = voyage(leaves: DateTime(2038, 3, 10, 19, 25));
      final steps = voyageJourney(v, 0, 2, null);
      expect((steps[2].time, steps[2].lines.last), ('23:50', 'La voiture repart à 00:05, sois là avant.'));
      expect(steps[3].time, 'jeu. 11, 02:10');
    });

    test('un voyage de nuit : le jour est dit dès qu’il change', () {
      final v = voyage(leaves: DateTime(2038, 3, 10, 21));
      final steps = voyageJourney(v, 0, 2, null);
      expect(steps[1].time, '21:00');
      expect(steps[2].time, 'jeu. 11, 01:25', reason: 'a year far away: the page says « Demain » for tomorrow');
      expect(steps[2].lines.last, 'La voiture repart à 01:40, sois là avant.');
      expect(steps[3].time, '03:45', reason: 'the same day as the step before');
    });
  });

  group('changer d’avis', () {
    List<(String, String)> tiers(Duration before) => cancellationTiers(at(0), at(0).subtract(before));
    test('plus de 12 h avant : gratuit, puis 15 %, puis 30 %, avec les vraies heures', () {
      expect(tiers(const Duration(days: 2)), [
        ('Jusqu’au ${momentText(at(-12))}', 'Tout t’est rendu'), ('Jusqu’au ${momentText(at(-3))}', '15 % retenus'), ('Ensuite', '30 % retenus'),
      ]);
      expect(tiers(const Duration(hours: 12)), hasLength(3), reason: 'the exact limit is still free, as on the server');
    });
    test('moins de 12 h avant : jamais « gratuit »', () {
      expect(tiers(const Duration(hours: 11, minutes: 59)), [('Jusqu’au ${momentText(at(-3))}', '15 % retenus'), ('Ensuite', '30 % retenus')]);
      expect(tiers(const Duration(hours: 3)), hasLength(2));
      expect(tiers(const Duration(hours: 2, minutes: 59)), [('Dès maintenant', '30 % retenus')]);
    });
  });

  /// The page of a trip, opened, on a phone of [size]; the list it comes from is read on a large one.
  Future<LoginFlow> opened(WidgetTester tester, Size size, {double scale = 1}) async {
    final (login, gateway) = await show(tester);
    gateway.withTimes = true;
    await tester.tap(find.byIcon(Icons.refresh));
    await settle(tester);
    await tester.tap(find.text('Yaoundé – Edéa – Douala'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    return login;
  }
  Finder page() => find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;
  final button = find.text('Réserver · 6 000\u00a0F');

  testWidgets('avant « Réserver », la page raconte le voyage ; le bouton reste visible, et suit le tronçon choisi', (tester) async {
    final login = await opened(tester, const Size(360, 640));
    expect(button.hitTestable(), findsOneWidget, reason: 'in sight without scrolling');
    expect(find.textContaining('Annulation gratuite'), findsNothing, reason: 'this departure is less than 12 h away');
    for (final text in ['Comment ton voyage va se passer', 'Arrêt de 30 min\u00a0: tu peux descendre un moment.', 'Si tu changes d’avis', '30 % retenus']) {
      await tester.scrollUntilVisible(find.text(text), 120, scrollable: page());
      expect(button.hitTestable(), findsOneWidget, reason: text);
    }
    await tester.scrollUntilVisible(find.text('Je descends à'), -120, scrollable: page());
    await tester.tap(find.text('Je descends à'), warnIfMissed: false);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edéa').last);
    await tester.pumpAndSettle();
    expect(find.text('Réserver · 4 000\u00a0F').hitTestable(), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Si tu changes d’avis'), 120, scrollable: page());
    expect(find.textContaining('tu peux descendre un moment'), findsNothing, reason: 'he gets off at Edéa: no stopover any more');
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  for (final (size, scale) in [(const Size(640, 320), 1.0), (const Size(844, 390), 1.0), (const Size(280, 653), 1.0), (const Size(320, 568), 2.0)]) {
    testWidgets('${size.width.toInt()} × ${size.height.toInt()}, écriture × $scale : rien ne déborde, et le bouton se trouve', (tester) async {
      final login = await opened(tester, size, scale: scale);
      await tester.scrollUntilVisible(find.textContaining('S’il n’est pas parti'), 100, scrollable: page());
      if (size.height < 480) await tester.scrollUntilVisible(button, 60, scrollable: page());
      expect(button.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      login.dispose();
    });
  }

  testWidgets('un départ à venir : « gratuit » avec la vraie heure, et les règles suivent l’arrêt où l’on monte', (tester) async {
    tester.view.physicalSize = const Size(390, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final leaves = DateTime.now().add(const Duration(days: 3)), v = voyage(leaves: leaves);
    Future<void> tell(int from) => tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
        child: VoyageJourney(voyage: v, from: from, to: 2, plan: null)))));
    String until(int from, int hours) => 'Jusqu’au ${momentText(v.stops[from].plannedAt.subtract(Duration(hours: hours)))}';
    await tell(0);
    for (final hours in [12, 3]) {
      expect(find.text(until(0, hours)), findsOneWidget);
    }
    expect(find.text('Une fois la voiture partie, tu ne peux plus annuler.'), findsOneWidget);
    // The server gives everything back by itself only when the driver cancels before leaving; an hour late, he must cancel.
    expect(find.text('Si ton chauffeur annule avant le départ, tout t’est rendu.'), findsOneWidget);
    expect(find.text('S’il n’est pas parti 1 h après l’heure prévue, annule\u00a0: tout t’est rendu.'), findsOneWidget);
    expect(find.text('L’argent rendu va dans ton crédit Ouimoon.'), findsOneWidget);
    await tell(1);
    for (final hours in [12, 3]) {
      expect(find.text(until(1, hours)), findsOneWidget);
    }
    expect(find.text(until(0, 12)), findsNothing);
    expect(find.text('Une fois la voiture arrivée dans ta ville, ou l’heure passée, tu ne peux plus annuler.'), findsOneWidget);
  });

  testWidgets('en anglais, aucune phrase française', (tester) async {
    appLanguage.value = AppLanguage.en;
    addTearDown(() => appLanguage.value = AppLanguage.fr);
    final v = voyage();
    final words = [for (final s in voyageJourney(v, 0, 2, plan(v, short: 1, meal: 1))) ...[if (s.sign == JourneySign.pay || s.sign == JourneySign.breaks) s.title, ...s.lines],
      for (final (until, what) in cancellationTiers(at(0), at(-48))) ...[until, what]].join(' ');
    expect(words, isNot(matches(RegExp(r'\b(tu|ton|la|le|les|voiture|retenus|jusqu|ensuite|pause|arrêt)\b', caseSensitive: false))));
    await tester.pumpWidget(MaterialApp(theme: buildWakaTheme(), home: Scaffold(body: SingleChildScrollView(child: VoyageJourney(voyage: v, from: 0, to: 2, plan: null)))));
    expect(find.text('How your trip will go'), findsOneWidget);
    expect(find.text('If you change your mind'), findsOneWidget);
  });
}
