import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/core/presentation/outcome_line.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/ride_chat_page.dart';

import 'driver_document_test.dart' as fixture;
import 'ride_chat_test.dart' show ChatFixture;

/// Founder, 28 December 2026 (« vérifie tous les petits détails comme ça partout sur l'app »): what an independent review
/// found, each kept from coming back.
class _SlowChat extends ChatFixture {
  _SlowChat(super.session);
  Completer<void> gate = Completer<void>();
  bool down = false;
  @override
  Future<List<RideMessageView>> rideMessages(LoginSession s, String c, String rideId) async {
    await gate.future;
    if (down) throw const PhotoProblem(PhotoFailure.unavailable);
    return super.rideMessages(s, c, rideId);
  }
}

void main() {
  tearDown(() => appLanguage.value = AppLanguage.fr);

  test('une somme s’écrit partout pareil, dans une phrase comme seule', () {
    expect(francs(420), '420\u00a0F');
    expect(francs(1600), '1\u202f600\u00a0F');
    expect(francs(1250000), '1\u202f250\u202f000\u00a0F');
    expect(francs(-1600), '-1\u202f600\u00a0F');
    expect(tr('Tu gagnes {driverXaf} F. Réponds vite.', {'driverXaf': 1600}), 'Tu gagnes 1\u202f600\u00a0F. Réponds vite.');
    expect(tr('Gagne {xaf} F en {year}', {'xaf': 12000, 'year': 2026}), 'Gagne 12\u202f000\u00a0F en 2026', reason: 'a year is not a sum');
    expect(tr('entre {min} et {max} F', {'min': 2000, 'max': 200000}), 'entre 2\u202f000 et 200\u202f000\u00a0F');
    expect(tr('entre {min} et {max} F', {'max': 200000, 'min': 2000}), 'entre 2\u202f000 et 200\u202f000\u00a0F');
    expect(tr('{n} Francs', {'n': 1600}), '1600 Francs', reason: 'only the sign F');
    appLanguage.value = AppLanguage.en;
    expect(tr('Tu gagnes {driverXaf} F. Réponds vite.', {'driverXaf': 1600}), 'You earn 1\u202f600\u00a0F. Answer quickly.');
  });

  test('« 1 place », « 3 places », en anglais aussi', () {
    expect([seatsText(1), seatsText(3)], ['1 place', '3 places']);
    appLanguage.value = AppLanguage.en;
    expect([seatsText(1), seatsText(3)], ['1 seat', '3 seats']);
  });

  testWidgets('réussi, en attente, refusé, information, à lire : cinq signes différents, dans les trois thèmes', (tester) async {
    for (final theme in [for (final choice in WakaThemeChoice.values) buildWakaTheme(choice)]) {
      await tester.pumpWidget(MaterialApp(theme: theme, home: Scaffold(body: Column(children: [
        for (final o in Outcome.values) OutcomeLine(o.name, o),
      ]))));
      await tester.pumpAndSettle();
      final icons = tester.widgetList<Icon>(find.byType(Icon)).toList();
      expect({for (final i in icons) i.icon}, hasLength(Outcome.values.length), reason: 'one shape each');
      final surface = theme.colorScheme.surface;
      for (final i in icons) {
        final a = i.color!.computeLuminance(), b = surface.computeLuminance();
        expect((a > b ? a + .05 : b + .05) / (a > b ? b + .05 : a + .05), greaterThanOrEqualTo(3), reason: '${i.icon} se voit');
      }
    }
  });

  testWidgets('le délai pour payer se compte à l’écran, puis dit qu’il est passé', (tester) async {
    var now = DateTime.utc(2026, 12, 28, 20);
    final until = now.add(const Duration(minutes: 2, seconds: 40));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: PayDeadline(until: until, now: () => now))));
    expect(find.text('Encore 2:40 pour payer'), findsOneWidget);
    now = now.add(const Duration(seconds: 95));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Encore 1:05 pour payer'), findsOneWidget);
    now = until;
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Le délai de paiement est passé.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('messages : ni la lecture ni une panne ne ressemblent à une conversation vide', (tester) async {
    final (login, gateway) = (await tester.runAsync(() async {
      final session = fixture.grant(), store = fixture.MemoryStore();
      await store.write(LoginSnapshot(randomLoginId(), session: session));
      final gateway = _SlowChat(session)..inProgress = true..rideState = 'confirmed';
      final login = LoginFlow(gateway, store);
      await login.initialize();
      return (login, gateway);
    }))!;
    final ride = CityRideView.parse(gateway.rideJson());
    await tester.pumpWidget(MaterialApp(home: RideChatPage(login: login, ride: ride, pollEvery: null)));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.textContaining('Écris à ton chauffeur'), findsNothing);
    gateway.down = true;
    await tester.runAsync(() async => gateway.gate.complete());
    await tester.pump();
    await tester.pump();
    expect(find.text('Messages pas encore lus\u00a0: nouvel essai dans un instant…'), findsOneWidget);
    expect(find.textContaining('Écris à ton chauffeur'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('un client hors du chemin a sa propre silhouette sur la carte', () {
    const near = RidePoint(4.05, 9.70), off = RidePoint(4.06, 9.71);
    final people = mapLibrePeople(const [], const [near, off], offWay: {off})['features'] as List;
    expect(people.map((f) => ((f as Map)['properties'] as Map)['image']), ['possible', 'hors-chemin']);
  });
}
