import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/monthly_offer_models.dart';
import 'package:waka_mobile/features/identity/data/offer_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/offers/presentation/offers_page.dart';

import 'driver_document_test.dart' as fixture;
import 'offers_page_test.dart' show OfferFixture;

Map<String, dynamic> month(String name, {int rides = 0, int voyages = 0, int spent = 0, int saved = 0, String? favorite}) =>
    {'month': name, 'rides': rides, 'voyages': voyages, 'spentXaf': spent, 'savedXaf': saved, 'favorite': favorite};
Map<String, dynamic> view({bool active = true, Map<String, dynamic>? offer, List<Map<String, dynamic>>? months}) => {
  'active': active, 'since': active ? '2026-12-22T19:00:00Z' : null,
  'months': !active ? const [] : months ?? [month('2027-01', rides: 3, spent: 1040, saved: 100, favorite: 'shared'),
      month('2026-12', rides: 20, voyages: 1, spent: 13600, favorite: 'vip')],
  'offer': offer, 'nextAt': '2027-02-01T05:00:00Z'};
const january = {'discountXaf': 100, 'rides': 2, 'ridesLeft': 1, 'endsAt': '2027-01-31T23:00:00Z'};

/// K88: the server's answers, and what the page asked for.
class MonthlyFixture extends OfferFixture implements MonthlyOfferGateway {
  MonthlyFixture(super.session, {this.active = false, this.offer});
  bool active, failing = false;
  Map<String, dynamic>? offer;
  final asked = <bool>[];

  @override
  Future<List<OfferView>> offers(LoginSession s, String client) async => const [];
  @override
  Future<MonthlyOfferView> monthlyOffer(LoginSession s, String client) async {
    if (failing) throw const PhotoProblem(PhotoFailure.unavailable);
    return MonthlyOfferView.parse(view(active: active, offer: active ? offer : null));
  }
  @override
  Future<MonthlyOfferView> agreeToMonthlyOffer(LoginSession s, String client, bool on) async {
    if (failing) throw const PhotoProblem(PhotoFailure.unavailable);
    asked.add(on);
    active = on;
    if (!on) offer = null;
    return monthlyOffer(s, client);
  }
}

void main() {
  tearDown(() => appLanguage.value = AppLanguage.fr);

  test('lecture stricte du bilan : champ en trop, montant négatif, mois mal écrit ou offre sans accord refusés', () {
    final good = MonthlyOfferView.parse(view(offer: january));
    expect((good.active, good.offer!.discountXaf, good.offer!.ridesLeft, good.months.length), (true, 100, 1, 2));
    expect(good.offer!.lastDay, (2027, 1, 31), reason: 'le dernier jour à Douala, pas le lendemain');
    expect((good.months.first.year, good.months.first.month), (2027, 1));
    expect(good.nextMonth, 2);
    final wrong = [
      {...view(), 'accountId': 'x'}, view()..remove('offer'), view(offer: {...january, 'budgetXaf': 1}),
      view(offer: {...january, 'discountXaf': -100}), view(offer: {...january, 'ridesLeft': 3}), view(offer: {...january, 'ridesLeft': 0}),
      view(active: false)..['offer'] = january, view(active: false)..['months'] = [month('2027-01')],
      view(months: [month('2027-13')]), view(months: [month('2027-01', spent: -1)]), view(months: [month('2027-01', favorite: 'moto')]),
      view()..['since'] = null, view()..['nextAt'] = 'demain', [], null, 'on',
    ];
    for (final value in wrong) {
      expect(() => MonthlyOfferView.parse(value), throwsA(isA<PhotoProblem>()), reason: '$value');
    }
  });

  testWidgets('rien n’est activé sans l’accord : le choix dit ce qui est regardé, « Pas maintenant » n’envoie rien', (tester) async {
    final gateway = await open(tester);
    expect(find.text('Mes offres sur mesure'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isFalse);
    expect(find.text('Ton bilan'), findsNothing);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(find.text('Recevoir des offres sur mesure\u00a0?'), findsOneWidget);
    expect(find.textContaining('tes courses terminées, leur prix'), findsOneWidget);
    expect(find.textContaining('remboursées ou signalées'), findsOneWidget);
    expect(find.textContaining('tes voyages et ce que tu as payé'), findsOneWidget);
    expect(find.textContaining('tes adresses, tes trajets, tes messages'), findsOneWidget);
    await tester.tap(find.text('Pas maintenant'));
    await settle(tester);
    expect(gateway.asked, isEmpty);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isFalse);

    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Activer'));
    await settle(tester);
    expect(gateway.asked, [true]);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
    expect(find.text('Ton bilan'), findsOneWidget);
    expect(find.text('Janvier'), findsOneWidget);
    expect(find.text('3 courses, surtout partagées'), findsOneWidget);
    expect(find.text('1\u202f040\u00a0F'), findsOneWidget);
    expect(find.text('100\u00a0F économisés'), findsOneWidget);
    expect(find.text('20 courses, surtout VIP · 1 voyage'), findsOneWidget);
    expect(find.text('Aucune remise pour le moment. La prochaine sera calculée le 1er février, selon tes courses du mois.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('la remise du mois se voit en premier ; l’arrêter demande d’abord, car elle est perdue', (tester) async {
    final gateway = await open(tester, active: true, offer: january);
    expect(find.text('−100\u00a0F'), findsOneWidget);
    expect(find.text('Sur ta prochaine course · Jusqu’au 31 janvier'), findsOneWidget);
    expect(find.text('Aucune offre pour le moment'), findsNothing);
    expect(find.textContaining('c’est Ouimoon qui paie'), findsOneWidget);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(find.textContaining('Ta remise du mois sera perdue'), findsOneWidget);
    await tester.tap(find.text('Garder'));
    await settle(tester);
    expect(gateway.asked, isEmpty);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Arrêter'));
    await settle(tester);
    expect(gateway.asked, [false]);
    expect(find.text('−100\u00a0F'), findsNothing);
    expect(find.text('Ton bilan'), findsNothing);
  });

  testWidgets('sans remise à perdre, l’arrêt est immédiat ; un refus du serveur se lit à côté du bouton', (tester) async {
    final gateway = await open(tester, active: true);
    gateway.failing = true;
    await tester.tap(find.byType(SwitchListTile));
    await settle(tester);
    expect(find.text('Ce choix n’a pas pu être enregistré. Réessaie.'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue, reason: 'le bouton dit ce qui est vrai');
    gateway.failing = false;
    await tester.tap(find.byType(SwitchListTile));
    await settle(tester);
    expect(gateway.asked, [false]);
    expect(find.text('Ce choix n’a pas pu être enregistré. Réessaie.'), findsNothing);
  });

  testWidgets('le bilan illisible n’empêche ni les offres ni le code ; « Réessayer » le recharge', (tester) async {
    final gateway = await open(tester, active: true, failing: true);
    expect(find.text('Ajouter le code'), findsOneWidget);
    expect(find.text('Aucune offre pour le moment'), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);
    gateway.failing = false;
    await tester.tap(find.text('Réessayer'));
    await settle(tester);
    expect(find.text('Ton bilan'), findsOneWidget);
  });

  testWidgets('en anglais, sur le plus petit téléphone, avec un texte agrandi : rien ne déborde', (tester) async {
    appLanguage.value = AppLanguage.en;
    await open(tester, active: true, offer: january, size: const Size(280, 653), scale: 1.6);
    expect(find.text('My tailored offers'), findsOneWidget);
    expect(find.text('On your next ride · Until 31 January'), findsOneWidget);
    expect(find.text('3 rides, mostly shared'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

Future<MonthlyFixture> open(WidgetTester tester,
    {bool active = false, bool failing = false, Map<String, dynamic>? offer, Size size = const Size(390, 1600), double scale = 1}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final (login, gateway) = (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = MonthlyFixture(session, active: active, offer: offer)..failing = failing;
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
  await tester.pumpWidget(MaterialApp(home: OffersPage(login: login)));
  await settle(tester);
  return gateway;
}
