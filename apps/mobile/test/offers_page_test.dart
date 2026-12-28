import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/offer_models.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/offers/presentation/offers_page.dart';

import 'driver_document_test.dart' as fixture;

const welcomeId = '11111111-1111-4111-8111-111111111111', codeId = '22222222-2222-4222-8222-222222222222';
Map<String, dynamic> offer(String id, String kind, String label, String discountKind, int value, int cap, int left) => {
  'id': id, 'kind': kind, 'label': label, 'discountKind': discountKind, 'discountValue': value, 'maxDiscountXaf': cap,
  'ridesLeft': left, 'endsAt': '2027-01-31T22:00:00Z'};

/// Mirrors K43: a welcome offer, a code to type, wrong codes refused.
class OfferFixture extends fixture.Gateway implements OfferGateway {
  OfferFixture(LoginSession session) : super(session, 'taxi', 'holder');
  bool claimed = false;
  final typed = <String>[];

  @override
  Future<List<OfferView>> offers(LoginSession s, String client) async => OfferView.parseList([
    offer(welcomeId, 'first_rides', 'Bienvenue sur Ouimoon', 'percent', 50, 1000, 1),
    if (claimed) offer(codeId, 'code', 'Code de lancement', 'amount', 300, 300, 2),
  ]);

  @override
  Future<OfferView> claimOfferCode(LoginSession s, String client, String code) async {
    typed.add(code);
    if (code != 'LANCEMENT') throw const PhotoProblem(PhotoFailure.codeNotRecognized);
    claimed = true;
    return OfferView.parse(offer(codeId, 'code', 'Code de lancement', 'amount', 300, 300, 2));
  }
}

void main() {
  test('lecture stricte des offres : champ en trop, montant négatif ou genre inconnu refusés', () {
    expect(OfferView.parse(offer(welcomeId, 'first_rides', 'Bienvenue', 'percent', 50, 1000, 1)).amountText, '−50 % (jusqu’à 1\u202f000\u00a0F)');
    expect(() => OfferView.parse({...offer(welcomeId, 'code', 'X', 'amount', 300, 300, 1), 'budgetXaf': 1}), throwsA(isA<PhotoProblem>()));
    expect(() => OfferView.parse(offer(welcomeId, 'code', 'X', 'amount', -300, 300, 1)), throwsA(isA<PhotoProblem>()));
    expect(() => OfferView.parse(offer(welcomeId, 'gift', 'X', 'amount', 300, 300, 1)), throwsA(isA<PhotoProblem>()));
    expect(normalizeOfferCode(' lance-ment '), 'LANCEMENT');
  });

  test('une course avec offre : le client paie le prix moins l’offre ; le chauffeur ne la voit jamais', () {
    Map<String, dynamic> ride(String role, int discount) => {
      'reservationId': welcomeId, 'mode': 'shared', 'seats': 1, 'priceXaf': role == 'client' ? 2400 : 0,
      'driverXaf': role == 'client' ? 0 : 2040, 'state': 'awaiting_payment',
      'holdExpiresAt': '2026-12-05T10:03:00Z', 'arrivedAt': null, 'viewerRole': role, 'boardingCode': null, 'refundXaf': null,
      'pickup': {'latitude': 3.848, 'longitude': 11.502}, 'dropoff': {'latitude': 3.87, 'longitude': 11.52},
      'driverPosition': null, 'driverPositionAt': null, 'route': null, 'driver': null, 'clientFirstName': null, 'discountXaf': discount,
      'etaSeconds': null};
    expect(CityRideView.parse(ride('client', 1000)).toPayXaf, 1400);
    expect(() => CityRideView.parse(ride('driver', 1000)), throwsA(isA<PhotoProblem>()));
    expect(() => CityRideView.parse(ride('client', 2400)), throwsA(isA<PhotoProblem>()), reason: 'jamais une course gratuite');
  });

  testWidgets('les offres s’affichent ; un code faux est refusé, le bon est ajouté', (tester) async {
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final (login, gateway) = (await tester.runAsync(() async {
      final session = fixture.grant();
      final store = fixture.MemoryStore();
      await store.write(LoginSnapshot(randomLoginId(), session: session));
      final gateway = OfferFixture(session);
      final login = LoginFlow(gateway, store);
      await login.initialize();
      return (login, gateway);
    }))!;
    await tester.pumpWidget(MaterialApp(home: OffersPage(login: login)));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.text('Bienvenue sur Ouimoon'), findsOneWidget);
    expect(find.text('−50 % (jusqu’à 1\u202f000\u00a0F)'), findsOneWidget);
    expect(find.textContaining('c’est Ouimoon qui paie'), findsOneWidget);

    final field = find.widgetWithText(TextField, 'Code promo');
    await tester.enterText(field, 'devine');
    await tester.tap(find.text('Ajouter le code'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(find.textContaining('pas valable'), findsOneWidget);
    await tester.enterText(field, 'lancement');
    await tester.tap(find.text('Ajouter le code'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(gateway.typed, ['DEVINE', 'LANCEMENT']);
    expect(find.text('Code de lancement'), findsOneWidget);
    expect(find.text('−300\u00a0F'), findsOneWidget);
    expect(find.text('Sur tes 2 prochaines courses · Jusqu’au 31/01/2027'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
