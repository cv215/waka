import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/features/home/presentation/account_tab.dart';
import 'package:waka_mobile/features/home/presentation/activity_detail_page.dart' show activityMoment;
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/payment_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/payments/presentation/held_money.dart';
import 'package:waka_mobile/features/payments/presentation/wallet_page.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';

import 'arrival_question_test.dart' show ArrivalFixture;
import 'city_ride_test.dart' show fakeRideMap;
import 'driver_document_test.dart' as fixture;
import 'voyages_page_test.dart' show settle;

const _ride = '11111111-2222-4333-8444-555555555555', _other = '21111111-2222-4333-8444-555555555555';

Map<String, Object?> _item({String kind = 'ride', String id = _ride, int xaf = 280, String state = 'paid'}) =>
    {'kind': kind, 'reservationId': id, 'createdAt': '2026-12-16T20:52:00Z', 'amountXaf': xaf, 'state': state};
Map<String, Object?> _held(List<Map<String, Object?>> items) =>
    {'totalXaf': items.fold<int>(0, (sum, i) => sum + (i['amountXaf'] as int)), 'items': items};
Map<String, Object?> _asked() => {'reservationId': _ride, 'viewerRole': 'client', 'state': 'asked', 'createdAt': '2026-12-16T20:52:00Z',
  'answerBefore': '${DateTime.now().toUtc().add(const Duration(hours: 4)).toIso8601String().split('.').first}Z',
  'metres': 1154, 'driverXaf': 0, 'incidentId': null};

/// Founder, 16 December 2026 (« un espace visible par le client mais pas sur son solde »): a server that keeps money.
class HeldFixture extends ArrivalFixture implements HeldMoneyGateway {
  HeldFixture(super.session);
  List<Map<String, Object?>> items = [];
  bool lost = false;
  /// Nothing at all can be read: no network.
  bool noNetwork = false;
  int inCredit = 120;
  /// The answer about the kept money never comes.
  bool silent = false;
  @override
  Future<HeldMoneyView> heldMoney(LoginSession s, String c) async {
    if (lost) throw const PhotoProblem(PhotoFailure.unavailable);
    if (silent) return Completer<HeldMoneyView>().future;
    return HeldMoneyView.parse(_held(items));
  }
  @override
  Future<WalletView> wallet(LoginSession s, String c) async {
    if (noNetwork) throw const PhotoProblem(PhotoFailure.unavailable);
    return WalletView(inCredit, 0, const []);
  }
}

Future<(LoginFlow, HeldFixture)> _open(WidgetTester tester, Widget Function(LoginFlow) page, {void Function(HeldFixture)? before,
    Size size = const Size(390, 844), Future<void> Function(WidgetTester) after = settle}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final (login, gateway) = (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = HeldFixture(session);
    before?.call(gateway);
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
  await tester.pumpWidget(MaterialApp(home: page(login)));
  await after(tester);
  return (login, gateway);
}

/// A followed ride never stops moving: never « settled ».
Future<void> _moments(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  final moment = activityMoment(DateTime.utc(2026, 12, 16, 20, 52));

  test('lecture stricte de l’argent gardé', () {
    expect(HeldMoneyView.parse(_held([])).items, isEmpty);
    expect(HeldMoneyView.parse(_held([_item(), _item(kind: 'voyage', id: _other, xaf: 6000)])).totalXaf, 6280);
    for (final wrong in <Object?>[
      null, [], {'totalXaf': 0}, {..._held([]), 'creditXaf': 1}, {'totalXaf': -1, 'items': []}, {'totalXaf': 281, 'items': [_item()]},
      _held([{..._item(), 'amountXaf': 0}]), _held([{..._item(), 'kind': 'subscription'}]), _held([{..._item(), 'state': 'finished'}]),
      _held([{..._item(), 'reservationId': 'x'}]), _held([{..._item(), 'driver': 'Paul'}]),
      _held([{..._item(), 'createdAt': null}]),
    ]) {
      expect(() => HeldMoneyView.parse(wrong), throwsA(isA<PhotoProblem>()), reason: '$wrong');
    }
  });

  testWidgets('Mon argent : la somme payée se voit à part, jamais dans le crédit', (tester) async {
    await _open(tester, (login) => WalletPage(login: login), before: (s) => s.items = [_item()]);
    expect(find.text('120\u00a0F'), findsOneWidget, reason: 'the credit stays what can be spent');
    expect(find.text('Argent en sécurité'), findsOneWidget);
    expect(find.text('280\u00a0F'), findsOneWidget);
    expect(find.text('Ni dans ton crédit, ni chez ton chauffeur.'), findsOneWidget);
    expect(find.text('Course du $moment'), findsOneWidget);
    expect(find.text('Payé à ton chauffeur seulement à la fin. Revient dans ton crédit si la course ne se fait pas.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // Founder, 29 December 2026: the money leaves this space by itself, and a network lost for a moment never makes it vanish.
  testWidgets('Mon argent se relit seul : une lecture perdue ne change rien, la suivante montre l’argent revenu', (tester) async {
    final (_, server) = await _open(tester, (login) => WalletPage(login: login), before: (s) => s.items = [_item()]);
    for (final lose in <void Function(bool)>[(on) => server.lost = on, (on) => server.silent = on, (on) => server.noNetwork = on]) {
      lose(true);
      server.inCredit = 400;
      await tester.pump(const Duration(seconds: 16));
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
      expect(find.text('Argent en sécurité'), findsOneWidget);
      expect(find.text('120\u00a0F'), findsOneWidget, reason: 'the credit and the money kept come from one same reading');
      expect(find.textContaining('n’a pas pu être lu'), findsNothing);
      lose(false);
    }
    server.items = [];
    await tester.pump(const Duration(seconds: 16));
    await settle(tester);
    expect(find.text('Argent en sécurité'), findsNothing);
    expect(find.text('400\u00a0F'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('rien de gardé : pas d’espace vide', (tester) async {
    await _open(tester, (login) => WalletPage(login: login));
    expect(find.text('Argent en sécurité'), findsNothing);
  });

  for (final (state, text) in [('riding', 'Payé à ton chauffeur dès que tu confirmes ton arrivée.'), ('disputed', 'Bloqué par un signalement. L’assistance étudie, puis décide\u00a0: remboursé ou payé au chauffeur.'),
      ('leaving', 'Va être payé à ton chauffeur.')]) {
    testWidgets('chaque moment a ses mots : $state', (tester) async {
      await _open(tester, (login) => WalletPage(login: login), before: (s) => s.items = [_item(state: state)]);
      expect(find.text(text), findsOneWidget);
      expect(find.text('Répondre'), findsNothing);
    });
  }

  for (final (state, text) in [('leaving', 'Va être payé à ton chauffeur, sauf si tu signales un problème.'), ('disputed', 'Bloqué par un signalement. L’assistance étudie, puis décide\u00a0: remboursé ou payé au chauffeur.')]) {
    testWidgets('une place de voyage après l’arrivée prévue : $state', (tester) async {
      await _open(tester, (login) => WalletPage(login: login), before: (s) => s.items = [_item(kind: 'voyage', xaf: 6000, state: state)]);
      expect(find.text(text), findsOneWidget);
      expect(find.text('Une part va au chauffeur quand tu montes, le reste quand tu es arrivé.'), findsNothing, reason: 'the car has gone');
    });
  }

  testWidgets('plusieurs sommes : chacune la sienne et le total, même sur un petit téléphone', (tester) async {
    await _open(tester, (login) => WalletPage(login: login), size: const Size(320, 568),
        before: (s) => s.items = [_item(state: 'disputed'), _item(kind: 'voyage', id: _other, xaf: 6000)]);
    expect(find.text('6 280\u00a0F'), findsOneWidget);
    expect(find.text('6 000\u00a0F'), findsOneWidget);
    expect(find.text('280\u00a0F'), findsOneWidget);
    expect(find.text('Voyage réservé le $moment'), findsOneWidget);
    expect(find.text('Une part va au chauffeur quand tu montes, le reste quand tu es arrivé.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('la question sans réponse s’ouvre de là, et l’espace suit', (tester) async {
    final (_, server) = await _open(tester, (login) => WalletPage(login: login), before: (s) {
      s.items = [_item(state: 'asked')];
      s.rows = [_asked()];
    });
    expect(find.text('Attend ta réponse\u00a0: es-tu bien arrivé\u00a0?'), findsOneWidget);
    await tester.ensureVisible(find.text('Répondre'));
    await tester.tap(find.text('Répondre'));
    await settle(tester);
    server.items = [];
    await tester.tap(find.text('Oui, je suis arrivé'));
    await settle(tester);
    expect(server.said, [true]);
    expect(find.text('Argent en sécurité'), findsNothing);
  });

  testWidgets('« Répondre » sans réseau : la page le dit, jamais un bouton muet', (tester) async {
    final (_, server) = await _open(tester, (login) => WalletPage(login: login), before: (s) {
      s.items = [_item(state: 'asked')];
      s.rows = [_asked()];
    });
    server..noNetwork = true..lost = true..unread = true;
    await tester.ensureVisible(find.text('Répondre'));
    await tester.tap(find.text('Répondre'));
    await settle(tester);
    expect(find.text('Es-tu bien arrivé\u00a0?'), findsNothing);
    expect(find.textContaining('connexion'), findsWidgets);
    expect(find.text('Argent en sécurité'), findsOneWidget);
  });

  testWidgets('« Répondre » quand seule la question ne se lit pas : dit aussi', (tester) async {
    final (_, server) = await _open(tester, (login) => WalletPage(login: login), before: (s) => s.items = [_item(state: 'asked')]);
    server.unread = true;
    await tester.ensureVisible(find.text('Répondre'));
    await tester.tap(find.text('Répondre'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Le service est momentanément indisponible. Réessaie plus tard.'), findsOneWidget);
    await settle(tester);
  });

  const unread = 'Argent en sécurité\u00a0: le montant n’a pas pu être lu. Touche la flèche en haut à droite.';

  testWidgets('une première lecture perdue se dit : un crédit plus bas ne reste pas sans explication', (tester) async {
    final (_, server) = await _open(tester, (login) => WalletPage(login: login), before: (s) { s.items = [_item()]; s.lost = true; });
    expect(find.text('120\u00a0F'), findsOneWidget);
    expect(find.text(unread), findsOneWidget);
    // The page reads again by itself: still lost, the warning stays; read at last, the sum is there without a touch.
    for (final again in [1, 2]) {
      await tester.pump(const Duration(seconds: 16));
      await settle(tester);
      expect(find.text(unread), findsOneWidget, reason: 'reading $again was lost too');
    }
    server.lost = false;
    await tester.pump(const Duration(seconds: 16));
    await settle(tester);
    expect(find.text(unread), findsNothing);
    expect(find.text('280\u00a0F'), findsOneWidget);
  });

  testWidgets('jamais la même somme dans le crédit et à part : les deux viennent de la même lecture', (tester) async {
    final (_, server) = await _open(tester, (login) => WalletPage(login: login), before: (s) => s.items = [_item()]);
    server..inCredit = 400..items = []..lost = true; // the driver cancelled: the 280 F are back in the credit
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.text('400\u00a0F'), findsOneWidget);
    expect(find.text('280\u00a0F'), findsNothing);
    expect(find.text(unread), findsOneWidget);
  });

  testWidgets('sans réseau, les deux restent comme ils étaient', (tester) async {
    final (_, server) = await _open(tester, (login) => WalletPage(login: login), before: (s) => s.items = [_item()]);
    server..noNetwork = true..lost = true;
    await tester.tap(find.byTooltip('Actualiser'));
    await settle(tester);
    expect(find.text('120\u00a0F'), findsOneWidget);
    expect(find.text('280\u00a0F'), findsOneWidget);
  });

  testWidgets('une réponse qui ne vient pas ne retient ni le crédit ni les boutons', (tester) async {
    await _open(tester, (login) => WalletPage(login: login), before: (s) => s.silent = true);
    expect(find.text('120\u00a0F'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text(unread), findsOneWidget);
    expect(tester.widget<IconButton>(find.ancestor(of: find.byTooltip('Actualiser'), matching: find.byType(IconButton)).first).onPressed, isNotNull);
  });

  testWidgets('Compte : une somme revenue dans le crédit n’est pas comptée deux fois', (tester) async {
    final visit = ValueNotifier(0);
    addTearDown(visit.dispose);
    final (_, server) = await _open(tester, (login) => ValueListenableBuilder(valueListenable: visit, builder: (_, value, _) => AccountTab(login: login, visit: value)),
        before: (s) => s.items = [_item()]);
    expect(find.text('+ 280\u00a0F en sécurité'), findsOneWidget);
    server..inCredit = 400..items = []..lost = true;
    visit.value++;
    await settle(tester);
    expect(find.text('400\u00a0F'), findsOneWidget);
    expect(find.text('+ 280\u00a0F en sécurité'), findsNothing);
  });

  testWidgets('Compte : la somme gardée se lit à côté du solde', (tester) async {
    await _open(tester, (login) => AccountTab(login: login), before: (s) => s.items = [_item()], size: const Size(320, 568));
    expect(find.text('120\u00a0F'), findsOneWidget);
    expect(find.text('+ 280\u00a0F en sécurité'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pendant la course payée, l’écran dit où est l’argent et y mène', (tester) async {
    final (_, server) = await _open(tester, (login) => CityRidePage(login: login, mapBuilder: fakeRideMap, pollEvery: null, readPosition: () async => null),
        size: const Size(430, 1600), before: (s) { s.inProgress = true; s.rideState = 'confirmed'; s.items = [_item(xaf: 370)]; });
    expect(find.text('370\u00a0F en sécurité chez Ouimoon'), findsOneWidget);
    expect(find.text('370\u00a0F'), findsNothing, reason: 'the same sum is not said twice');
    await tester.ensureVisible(find.text('370\u00a0F en sécurité chez Ouimoon'));
    await tester.tap(find.text('370\u00a0F en sécurité chez Ouimoon'));
    await settle(tester);
    expect(find.text('Argent en sécurité'), findsOneWidget);
    expect(server.said, isEmpty);
  });

  // Independent review of 29 December 2026: between the last second to answer and the round that pays, nothing has left yet.
  testWidgets('délai passé, pas encore versé : l’écran de la course ne dit « payés » que quand l’argent est parti', (tester) async {
    final (_, server) = await _open(tester, (login) => CityRidePage(login: login, mapBuilder: fakeRideMap, pollEvery: const Duration(seconds: 3),
        readPosition: () async => null), before: (s) => s..rideState = 'boarded'..inProgress = true..asClient = true..items = [_item(xaf: 370, state: 'riding')],
        after: _moments);
    server..rideState = 'finished'..rows = []..items = [_item(xaf: 370, state: 'leaving')];
    await tester.pump(const Duration(seconds: 4));
    await _moments(tester);
    expect(find.text('370\u00a0F en sécurité chez Ouimoon'), findsOneWidget);
    expect(find.textContaining('payés'), findsNothing);
    server.lost = true;
    await tester.pump(const Duration(seconds: 21));
    await _moments(tester);
    expect(find.textContaining('payés'), findsNothing, reason: 'nobody knows');
    server..lost = false..items = [];
    await tester.pump(const Duration(seconds: 21));
    await _moments(tester);
    expect(find.text('370\u00a0F payés'), findsOneWidget);
    expect(find.textContaining('en sécurité chez Ouimoon'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  // Founder, 29 December 2026: « si il y'a un problème son argent sera re crédité sur son compte ».
  testWidgets('après « Non », l’argent rendu par l’assistance se lit sur l’écran resté ouvert', (tester) async {
    final (_, server) = await _open(tester, (login) => CityRidePage(login: login, mapBuilder: fakeRideMap, pollEvery: const Duration(seconds: 3),
        readPosition: () async => null), before: (s) => s..rideState = 'boarded'..inProgress = true..asClient = true..items = [_item(xaf: 370, state: 'riding')],
        after: _moments);
    server..rideState = 'finished'..rows = [{..._asked(), 'state': 'disputed', 'answerBefore': null}]..items = [_item(xaf: 370, state: 'disputed')];
    await tester.pump(const Duration(seconds: 4));
    await _moments(tester);
    expect(find.text('Course terminée. L’assistance regarde ton signalement.'), findsOneWidget);
    server..rows = []..items = []..givenBack = 370;
    await tester.pump(const Duration(minutes: 1));
    await _moments(tester);
    expect(find.text('370\u00a0F sont revenus dans ton crédit Ouimoon.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('contesté ailleurs puis remboursé : l’écran resté sur la question le lit en cinq minutes, sans attendre quatre heures', (tester) async {
    final (_, server) = await _open(tester, (login) => CityRidePage(login: login, mapBuilder: fakeRideMap, pollEvery: const Duration(seconds: 3),
        readPosition: () async => null), before: (s) => s..rideState = 'boarded'..inProgress = true..asClient = true..items = [_item(xaf: 370, state: 'riding')],
        after: _moments);
    server..rideState = 'finished'..rows = [_asked()]..items = [_item(xaf: 370, state: 'asked')];
    await tester.pump(const Duration(seconds: 4));
    await _moments(tester);
    await tester.tapAt(const Offset(20, 20));
    await _moments(tester);
    server..rows = []..items = []..givenBack = 370;
    await tester.pump(const Duration(minutes: 5));
    await _moments(tester);
    expect(find.text('370\u00a0F sont revenus dans ton crédit Ouimoon.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('voyage payé : quand l’argent part et quand il revient', (tester) async {
    await _open(tester, (login) => Scaffold(body: MoneySafeNote(xaf: 6000, purpose: 'voyage')));
    expect(find.textContaining('S’il annule avant le départ, tout revient dans ton crédit Ouimoon.'), findsOneWidget);
  });

  testWidgets('à bord aussi, et plus rien une fois la course annulée', (tester) async {
    for (final (state, shown) in [('driver_arrived', findsOneWidget), ('boarded', findsOneWidget), ('cancelled_by_client', findsNothing), ('awaiting_payment', findsNothing)]) {
      await _open(tester, (login) => CityRidePage(key: ValueKey(state), login: login, mapBuilder: fakeRideMap, pollEvery: null, readPosition: () async => null),
          size: const Size(430, 1600), before: (s) { s.inProgress = true; s.rideState = state; });
      expect(find.text('370\u00a0F en sécurité chez Ouimoon'), shown, reason: state);
    }
  });

  testWidgets('en anglais aussi', (tester) async {
    appLanguage.value = AppLanguage.en;
    addTearDown(() => appLanguage.value = AppLanguage.fr);
    await _open(tester, (login) => WalletPage(login: login), before: (s) => s.items = [_item(state: 'disputed')]);
    expect(find.text('Money kept safe'), findsOneWidget);
    expect(find.text('Argent en sécurité'), findsNothing);
  });
}
