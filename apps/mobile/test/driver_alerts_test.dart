import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_hub_page.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_request_models.dart';
import 'package:waka_mobile/features/voyages/presentation/voyages_page.dart';

import 'driver_document_test.dart' as fixture;
import 'driver_hub_test.dart' show HubFixture;
import 'voyages_page_test.dart' show VoyageFixture, settle;

/// Founder, 4 and 5 December 2026: the drivers around a client and those of an intercity trip are told. Here, what the
/// phone shows and sends; the rules themselves are the server's (DriverAlertsTest, AdmissionReviewMySqlVerificationTest).
Map<String, Object?> requestJson(String id, String from, String to, DateTime day, int seats, {String state = 'open', int alerted = 2}) => {
  'requestId': id, 'fromPlace': from, 'toPlace': to, 'travelDay': requestDay(day), 'seats': seats, 'state': state,
  'driversAlerted': alerted, 'createdAt': '2026-12-05T10:00:00Z', 'idempotentReplay': false,
};

class AskingFixture extends VoyageFixture implements VoyageRequestGateway {
  AskingFixture(super.session);
  final asked = <(String, String, String, DateTime, int)>[];
  final cancelled = <String>[];
  final requests = <Map<String, Object?>>[];

  @override
  Future<VoyageRequestView> requestVoyage(LoginSession s, String c, String key, String from, String to, DateTime day, int seats) async {
    asked.add((key, from, to, day, seats));
    final json = requestJson(randomLoginId(), from, to, day, seats);
    requests.add(json);
    return VoyageRequestView.parse(json);
  }
  @override
  Future<List<VoyageRequestView>> myVoyageRequests(LoginSession s, String c) async => VoyageRequestView.parseList(requests);
  @override
  Future<VoyageRequestView> cancelVoyageRequest(LoginSession s, String c, String id) async {
    cancelled.add(id);
    final index = requests.indexWhere((r) => r['requestId'] == id);
    requests[index] = {...requests[index], 'state': 'cancelled'};
    return VoyageRequestView.parse(requests[index]);
  }
}

class AlertHubFixture extends HubFixture implements DriverAlertGateway {
  AlertHubFixture(super.session);
  bool nearby = true, failing = false;
  final changes = <bool>[];
  @override
  Future<bool> nearbyAlerts(LoginSession s, String c) async => nearby;
  @override
  Future<bool> changeNearbyAlerts(LoginSession s, String c, bool on) async {
    changes.add(on);
    if (failing) throw const PhotoProblem(PhotoFailure.unavailable);
    return nearby = on;
  }
}

Future<(LoginFlow, T)> _login<T extends fixture.Gateway>(WidgetTester tester, T Function(LoginSession) make) async {
  tester.view.physicalSize = const Size(900, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  return (await tester.runAsync(() async {
    final session = fixture.grant();
    final store = fixture.MemoryStore();
    await store.write(LoginSnapshot(randomLoginId(), session: session));
    final gateway = make(session);
    final login = LoginFlow(gateway, store);
    await login.initialize();
    return (login, gateway);
  }))!;
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test('lecture stricte d’une demande : champs exacts, villes en texte simple, 1 à 5 places', () {
    final id = randomLoginId(), day = DateTime(2026, 12, 12);
    final view = VoyageRequestView.parse(requestJson(id, 'Kribi', 'Douala', day, 3));
    expect((view.fromPlace, view.toPlace, view.seats, view.open, view.travelDay), ('Kribi', 'Douala', 3, true, day));
    for (final wrong in <Map<String, Object?>>[
      {...requestJson(id, 'Kribi', 'Douala', day, 3), 'clientAccountId': id},
      requestJson(id, '<img src=x>', 'Douala', day, 3),
      requestJson(id, 'Kribi', 'Douala', day, 6),
      {...requestJson(id, 'Kribi', 'Douala', day, 3), 'travelDay': '2026-02-30'},
      {...requestJson(id, 'Kribi', 'Douala', day, 3), 'state': 'matched'},
    ]) {
      expect(() => VoyageRequestView.parse(wrong), throwsFormatException, reason: '$wrong');
    }
    expect(validTown('Yaoundé, gare de Mvan'), isTrue);
    expect(validTown('Douala\nKribi'), isFalse);
    expect(validTown('D'), isFalse);
    expect(validTown('x' * 61), isFalse);
    expect(validTown('12'), isFalse, reason: 'a town has a letter');
    expect(validTown('Ébolowa'), isTrue);
    expect(validTown('${String.fromCharCode(0x3164)}${String.fromCharCode(0x3164)}'), isFalse, reason: 'blank-looking');
  });

  testWidgets('aucun voyage : le client publie sa demande, les chauffeurs du trajet sont prévenus, il peut l’annuler', (tester) async {
    final (login, gateway) = await _login(tester, AskingFixture.new);
    await tester.pumpWidget(MaterialApp(home: VoyagesPage(login: login, pickDateTime: (_, {initial, earliest}) async => null)));
    await settle(tester);
    expect(find.text('Pas de voyage qui te convient\u00a0?'), findsOneWidget, reason: 'offered under the results too');

    await tester.enterText(find.byType(TextField).at(0), 'Kribi');
    await tester.enterText(find.byType(TextField).at(1), 'Douala');
    await tester.pumpAndSettle();
    expect(find.text('Aucun voyage pour cette recherche.'), findsOneWidget);
    expect(find.text('Personne ne fait encore ce voyage\u00a0?'), findsOneWidget);

    await tester.tap(find.text('Publier une demande'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Kribi'), findsOneWidget, reason: 'the towns of the search are kept');
    expect(find.text('Demain'), findsOneWidget);
    await tester.tap(find.byTooltip('Plus'));
    await tester.tap(find.byTooltip('Plus'));
    await tester.pump();
    await tester.tap(find.text('Publier ma demande'));
    await settle(tester);

    final today = DateTime.now();
    expect(gateway.asked.single.$2, 'Kribi');
    expect(gateway.asked.single.$3, 'Douala');
    expect(gateway.asked.single.$4, DateTime(today.year, today.month, today.day + 1));
    expect(gateway.asked.single.$5, 3);
    expect(find.textContaining('2 chauffeurs qui font ce trajet sont prévenus'), findsOneWidget);
    expect(find.text('Kribi → Douala'), findsOneWidget);
    expect(find.textContaining('3 places · 2 chauffeurs prévenus'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Annuler'));
    await settle(tester);
    expect(gateway.cancelled, hasLength(1));
    expect(find.text('Kribi → Douala'), findsNothing);
    expect(find.text('Demande annulée.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('une demande demande deux villes différentes, en texte simple', (tester) async {
    tester.view.physicalSize = const Size(900, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: VoyageRequestPage(fromPlace: 'Douala', toPlace: 'douala', today: DateTime(2026, 12, 5))));
    FilledButton button() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Publier ma demande'));
    expect(find.text('Choisis deux villes différentes.'), findsOneWidget);
    expect(button().onPressed, isNull);
    await tester.enterText(find.byType(TextField).at(1), 'Yaoundé <b>');
    await tester.pump();
    expect(button().onPressed, isNull);
    await tester.enterText(find.byType(TextField).at(1), 'Yaoundé');
    await tester.pump();
    expect(button().onPressed, isNotNull);
    for (var i = 0; i < 6; i++) {
      final plus = find.widgetWithIcon(IconButton, Icons.add_circle_outline);
      if (tester.widget<IconButton>(plus).onPressed != null) await tester.tap(plus);
      await tester.pump();
    }
    expect(find.text('5'), findsOneWidget, reason: 'five passengers at most');
  });

  testWidgets('chauffeur : « Me prévenir des courses près de moi » se coupe, et revient si le serveur refuse', (tester) async {
    final (login, gateway) = await _login(tester, (s) => AlertHubFixture(s)
      ..fileCategory = 'taxi'..fileState = 'approved'..access = 'active'..accessCategory = 'taxi');
    await tester.pumpWidget(MaterialApp(home: DriverHubPage(login: login)));
    await settle(tester);
    SwitchListTile tile() => tester.widget<SwitchListTile>(find.byType(SwitchListTile));
    expect(find.text('Me prévenir des courses près de moi'), findsOneWidget);
    expect(tile().value, isTrue, reason: 'on unless the driver turns it off');

    await tester.tap(find.byType(SwitchListTile));
    await settle(tester);
    expect(gateway.changes, [false]);
    expect(tile().value, isFalse);

    gateway.failing = true;
    await tester.tap(find.byType(SwitchListTile));
    await settle(tester);
    expect(gateway.changes, [false, true]);
    expect(tile().value, isFalse, reason: 'shown as the server keeps it');
    expect(find.text('Le réglage n’a pas pu être enregistré. Réessaie.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('sans profil chauffeur approuvé : pas d’interrupteur', (tester) async {
    final (login, _) = await _login(tester, AlertHubFixture.new);
    await tester.pumpWidget(MaterialApp(home: DriverHubPage(login: login)));
    await settle(tester);
    expect(find.byType(SwitchListTile), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });
}
