import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/rides/presentation/price_preview_page.dart';

/// K44: what the server answers without an account. Prices depend on the number of seats, like the real grid.
class PreviewFixture implements PreviewGateway {
  final asked = <int>[];
  final sessions = <String>{};
  bool limited = false;

  @override
  Future<List<PlaceSuggestion>> previewSuggestions(String query, String sessionToken, {RidePoint? near}) async {
    sessions.add(sessionToken);
    if (limited) throw const PhotoProblem(PhotoFailure.tooManyAttempts);
    return PlaceSuggestion.parseList([
      {'placeId': 'ChIJbastos0001', 'mainText': 'Bastos', 'secondaryText': 'Yaoundé'},
    ]);
  }

  @override
  Future<RidePoint> previewLocation(String placeId, String sessionToken) async =>
      parsePlaceLocation({'placeId': placeId, 'latitude': 3.89, 'longitude': 11.51}, placeId);

  @override
  Future<PricePreview> previewPrices(int passengerCount, RidePoint origin, RidePoint destination) async {
    asked.add(passengerCount);
    return PricePreview.parse({'distanceMetres': 3120, 'passengerCount': passengerCount, 'sharedXaf': 650 * passengerCount,
      'vipXaf': 8125, 'currency': 'XAF', 'fareVersion': 'launch-v1'}, passengerCount);
  }
}

Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pumpAndSettle();
}

/// The prices of 16 December 2026 (launch-v4) for 4.5 km: the whole car costs less than three places.
class GroupFixture extends PreviewFixture {
  @override
  Future<PricePreview> previewPrices(int passengerCount, RidePoint origin, RidePoint destination) async {
    asked.add(passengerCount);
    return PricePreview.parse({'distanceMetres': 4500, 'passengerCount': passengerCount, 'sharedXaf': passengerCount > 3 ? null : 320 * passengerCount,
      'vipXaf': 950, 'currency': 'XAF', 'fareVersion': 'launch-v4'}, passengerCount);
  }
}

void main() {
  testWidgets('à trois, la voiture entière coûte moins cher : c’est dit ; à deux, non', (tester) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: PricePreviewPage(gateway: GroupFixture(),
        readPosition: () async => const RidePoint(3.8667, 11.5167), typingDelay: Duration.zero, onAccount: ({required bool signUp}) {})));
    await settle(tester);
    await tester.tap(find.byTooltip('Utiliser ma position'));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Destination'), 'Bast');
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    expect(find.text('320\u00a0F'), findsOneWidget);
    expect(find.text('950\u00a0F'), findsOneWidget);
    await tester.tap(find.byTooltip('Une personne de plus'));
    await settle(tester);
    expect(find.textContaining('Moins cher pour ton groupe'), findsNothing);
    await tester.tap(find.byTooltip('Une personne de plus'));
    await settle(tester);
    expect(find.text('960\u00a0F'), findsOneWidget);
    expect(find.textContaining('Moins cher pour ton groupe'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  /// Founder, 25 December 2026: four people at most. 30 December: three shared seats, a group of four in the VIP only.
  testWidgets('quatre personnes au plus : le bouton « plus » s’arrête là, et le partagé à trois', (tester) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final gateway = GroupFixture();
    await tester.pumpWidget(MaterialApp(home: PricePreviewPage(gateway: gateway,
        readPosition: () async => const RidePoint(3.8667, 11.5167), typingDelay: Duration.zero, onAccount: ({required bool signUp}) {})));
    await settle(tester);
    await tester.tap(find.byTooltip('Utiliser ma position'));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Destination'), 'Bast');
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    IconButton plus() => tester.widget<IconButton>(find.ancestor(of: find.byIcon(Icons.add), matching: find.byType(IconButton)).first);
    for (var n = 2; n <= 4; n++) {
      expect(plus().onPressed, isNotNull, reason: '$n personnes');
      await tester.tap(find.byTooltip('Une personne de plus'));
      await settle(tester);
    }
    expect(find.text('4 personnes'), findsOneWidget);
    expect(plus().onPressed, isNull);
    expect(find.text('950\u00a0F'), findsOneWidget);
    expect(find.textContaining('Partagé ·'), findsNothing, reason: 'four shared seats are not sold');
    expect(find.text('Le partagé prend 3 personnes au plus.'), findsOneWidget);
    expect(find.text('Rien que pour ton groupe, 4 personnes au plus.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('lecture stricte : un prix qui ne correspond pas à la demande est refusé', () {
    Map<String, Object?> body({int count = 1, int shared = 650, int vip = 8125, String currency = 'XAF'}) => {
      'distanceMetres': 3120, 'passengerCount': count, 'sharedXaf': shared, 'vipXaf': vip, 'currency': currency, 'fareVersion': 'v1'};
    expect(PricePreview.parse(body(), 1).vipXaf, 8125);
    expect(() => PricePreview.parse(body(count: 2), 1), throwsA(isA<PhotoProblem>()), reason: 'another number of people');
    expect(() => PricePreview.parse(body(vip: 600), 1), throwsA(isA<PhotoProblem>()), reason: 'the whole car never costs less than one seat');
    expect(PricePreview.parse(body(count: 3, shared: 960, vip: 800), 3).vipXaf, 800, reason: 'cheaper than three seats, founder 15/12');
    expect(PricePreview.parse({...body(count: 4), 'sharedXaf': null}, 4).sharedXaf, isNull, reason: 'a group of four: the VIP only');
    expect(PricePreview.parse(body(count: 4, shared: 2600), 4).sharedXaf, isNull, reason: 'a server of before: never shown');
    expect(() => PricePreview.parse({...body(count: 3), 'sharedXaf': null}, 3), throwsA(isA<PhotoProblem>()));
    expect(() => PricePreview.parse(body(currency: 'EUR'), 1), throwsA(isA<PhotoProblem>()));
    expect(() => PricePreview.parse({...body(), 'quoteId': 'x'}, 1), throwsA(isA<PhotoProblem>()), reason: 'nothing to order with');
  });

  testWidgets('sans compte : position, destination, les deux prix ; commander ouvre la création du compte', (tester) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final gateway = PreviewFixture();
    bool? chosen;
    await tester.pumpWidget(MaterialApp(home: PricePreviewPage(
      gateway: gateway,
      readPosition: () async => const RidePoint(3.8667, 11.5167),
      typingDelay: Duration.zero,
      onAccount: ({required bool signUp}) => chosen = signUp,
    )));
    await settle(tester);
    expect(find.text('Créer mon compte'), findsOneWidget, reason: 'an account is possible at any time');

    await tester.tap(find.byTooltip('Utiliser ma position'));
    await settle(tester);
    expect(find.widgetWithText(TextField, 'Ma position'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Destination'), 'Bast');
    await settle(tester);
    await tester.tap(find.widgetWithText(ListTile, 'Bastos'));
    await settle(tester);
    expect(find.text('650\u00a0F'), findsOneWidget);
    expect(find.text('8 125\u00a0F'), findsOneWidget);
    expect(find.text('3,1 km de route'), findsOneWidget);

    await tester.tap(find.byTooltip('Une personne de plus'));
    await settle(tester);
    expect(gateway.asked, [1, 2]);
    expect(find.text('1 300\u00a0F'), findsOneWidget);
    expect(find.text('Partagé · 2 places'), findsOneWidget);

    await tester.tap(find.text('Commander\u00a0: créer mon compte'));
    await settle(tester);
    expect(chosen, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('trop de recherches sans compte : on invite à créer un compte', (tester) async {
    tester.view.physicalSize = const Size(390, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final gateway = PreviewFixture()..limited = true;
    bool? chosen;
    await tester.pumpWidget(MaterialApp(home: PricePreviewPage(gateway: gateway, readPosition: () async => null,
        typingDelay: Duration.zero, onAccount: ({required bool signUp}) => chosen = signUp)));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Destination'), 'Bast');
    await settle(tester);
    expect(find.textContaining('Crée ton compte pour continuer'), findsOneWidget);
    await tester.tap(find.byTooltip('Utiliser ma position'));
    await settle(tester);
    expect(find.textContaining('Ta position n’est pas disponible'), findsOneWidget);
    await tester.tap(find.text('J’ai déjà un compte'));
    expect(chosen, isFalse);
  });
}
