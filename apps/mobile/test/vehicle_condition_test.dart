import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/config/local_api_configuration.dart';
import 'package:waka_mobile/features/drivers/presentation/driver_hub_page.dart';
import 'package:waka_mobile/features/drivers/presentation/vehicle_condition_page.dart';
import 'package:waka_mobile/features/identity/application/login_flow.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/login_store.dart';
import 'package:waka_mobile/features/identity/data/vehicle_condition_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';

import 'driver_document_test.dart' as fixture;
import 'driver_hub_test.dart' show HubFixture;
import 'voyages_page_test.dart' show settle;

/// Founder, 11 December 2026: the approved driver classes the condition of his car on three levels; an agent checks it
/// on the car's photos. Here, what the phone shows and sends; the rules are the server's (VehicleConditionMySqlVerificationTest).
Map<String, Object?> conditionJson({int? validated, int? pending, int? refused, String? reason, int left = 5}) => {
  'validatedLevel': validated, 'validatedAt': validated == null ? null : '2026-12-10T09:00:00Z',
  'pendingLevel': pending, 'pendingSince': pending == null ? null : '2026-12-11T08:00:00Z',
  'refusedLevel': refused, 'refusalReasonCode': reason, 'refusedAt': refused == null ? null : '2026-12-11T07:00:00Z',
  'declarationsLeft': left,
};

class ConditionHubFixture extends HubFixture implements VehicleConditionGateway {
  ConditionHubFixture(super.session);
  Map<String, Object?> condition = conditionJson();
  final declared = <int>[];
  PhotoProblem? refusal;

  @override
  Future<VehicleConditionView> vehicleCondition(LoginSession s, String c) async => VehicleConditionView.parse(condition);

  @override
  Future<VehicleConditionView> declareVehicleCondition(LoginSession s, String c, int level) async {
    declared.add(level);
    if (refusal case final problem?) throw problem;
    condition = {...conditionJson(validated: condition['validatedLevel'] as int?, pending: level), 'declarationsLeft': 4};
    return VehicleConditionView.parse(condition);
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

ConditionHubFixture _approved(LoginSession s) => ConditionHubFixture(s)
  ..fileCategory = 'taxi'..fileState = 'approved'..access = 'active'..accessCategory = 'taxi';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test('lecture stricte de l’état : huit champs, niveaux 1 à 3, paires complètes, motifs connus', () {
    final view = VehicleConditionView.parse(conditionJson(validated: 2, pending: 3, left: 4));
    expect((view.validatedLevel, view.pendingLevel, view.refusedLevel, view.declarationsLeft), (2, 3, null, 4));
    expect(VehicleConditionView.parse(conditionJson(refused: 3, reason: 'LEVEL_TOO_HIGH')).refusalReasonCode, 'LEVEL_TOO_HIGH');
    for (final wrong in <Map<String, Object?>>[
      {...conditionJson(), 'pendingLevel': 4, 'pendingSince': '2026-12-11T08:00:00Z'},
      {...conditionJson(), 'validatedLevel': 0, 'validatedAt': '2026-12-11T08:00:00Z'},
      {...conditionJson(), 'validatedLevel': '2', 'validatedAt': '2026-12-11T08:00:00Z'},
      {...conditionJson(), 'pendingLevel': 2},
      {...conditionJson(), 'validatedAt': '2026-12-11T08:00:00Z'},
      conditionJson(refused: 2, reason: 'PAS_PROPRE'),
      conditionJson(refused: 2),
      {...conditionJson(), 'refusalReasonCode': 'LEVEL_TOO_HIGH'},
      conditionJson(pending: 2, refused: 3, reason: 'LEVEL_TOO_HIGH'),
      conditionJson(left: 6),
      conditionJson(left: -1),
      {...conditionJson(), 'accountId': randomLoginId()},
      Map.of(conditionJson())..remove('declarationsLeft'),
      {...conditionJson(), 'validatedLevel': 2, 'validatedAt': '2026-12-11T08:00:00'},
    ]) {
      expect(() => VehicleConditionView.parse(wrong), throwsFormatException, reason: '$wrong');
    }
    expect(() => VehicleConditionView.parse(null), throwsFormatException);
  });

  testWidgets('chauffeur approuvé : « État de ma voiture » choisit Excellent et l’envoie pour vérification', (tester) async {
    final (login, gateway) = await _login(tester, _approved);
    await tester.pumpWidget(MaterialApp(home: DriverHubPage(login: login)));
    await settle(tester);
    expect(find.text('État de ma voiture'), findsOneWidget);
    await tester.tap(find.text('État de ma voiture'));
    await settle(tester);

    expect(find.text('Pas encore classée'), findsOneWidget);
    expect(find.text('Correct'), findsOneWidget);
    expect(find.text('Propre, roule bien, quelques traces d’usure'), findsOneWidget);
    expect(find.text('Carrosserie et intérieur soignés, pneus en bon état'), findsOneWidget);
    expect(find.text('Comme neuve, aucune trace, climatisation qui marche'), findsOneWidget);
    expect(find.text('Cela ne change rien à ce que tu gagnes.'), findsOneWidget);
    FilledButton send() => tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Envoyer pour vérification'));
    expect(send().onPressed, isNull, reason: 'nothing chosen yet');

    await tester.tap(find.byKey(const ValueKey('vehicle-condition-3')));
    await tester.pump();
    expect(send().onPressed, isNotNull);
    await tester.tap(find.text('Envoyer pour vérification'));
    await settle(tester);
    expect(gateway.declared, [3]);
    expect(find.text('En vérification\u00a0: Excellent'), findsOneWidget);
    expect(find.text('Envoyé. Un agent de Ouimoon va vérifier ton choix.'), findsOneWidget);
    expect(send().onPressed, isNull, reason: 'the same level again would change nothing');
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('le niveau validé, puis un refus avec son motif, sont montrés tels que le serveur les donne', (tester) async {
    final (login, gateway) = await _login(tester, _approved);
    gateway.condition = conditionJson(validated: 2, left: 3);
    await tester.pumpWidget(MaterialApp(home: VehicleConditionPage(login: login)));
    await settle(tester);
    expect(find.text('Validé\u00a0: Bon'), findsOneWidget);
    expect(find.text('C’est ce que voient tes clients pendant la course.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    gateway.condition = conditionJson(validated: 2, refused: 3, reason: 'LEVEL_TOO_HIGH', left: 3);
    await tester.pumpWidget(MaterialApp(home: VehicleConditionPage(login: login)));
    await settle(tester);
    expect(find.text('Non validé\u00a0: Excellent'), findsOneWidget);
    expect(find.text('Le niveau choisi est plus haut que ce que montrent les photos.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('trop de changements en 24 h, ou plus chauffeur approuvé : le refus du serveur est expliqué', (tester) async {
    final (login, gateway) = await _login(tester, _approved);
    gateway.refusal = const PhotoProblem(PhotoFailure.tooManyAttempts, 'TOO_MANY_DECLARATIONS', Duration(hours: 3));
    await tester.pumpWidget(MaterialApp(home: VehicleConditionPage(login: login)));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('vehicle-condition-1')));
    await tester.pump();
    await tester.tap(find.text('Envoyer pour vérification'));
    await settle(tester);
    expect(find.text('Tu as déjà changé 5 fois en 24 h. Réessaie plus tard.'), findsOneWidget);
    expect(find.text('Pas encore classée'), findsOneWidget, reason: 'nothing changed on the phone');

    gateway.refusal = const PhotoProblem(PhotoFailure.driverNotAllowed, 'DRIVER_NOT_ALLOWED');
    await tester.tap(find.text('Envoyer pour vérification'));
    await settle(tester);
    expect(find.text('Seul un chauffeur approuvé peut classer sa voiture.'), findsOneWidget);
    expect(gateway.declared, [1, 1]);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  testWidgets('sans profil chauffeur approuvé : pas d’entrée « État de ma voiture »', (tester) async {
    final (login, _) = await _login(tester, ConditionHubFixture.new);
    await tester.pumpWidget(MaterialApp(home: DriverHubPage(login: login)));
    await settle(tester);
    expect(find.text('État de ma voiture'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    login.dispose();
  });

  test('le téléphone envoie exactement {"level": n} ; 429 et 403 deviennent des refus lisibles', () async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final seen = <String>[];
    final answers = <(int, Object)>[
      (200, conditionJson(pending: 3, left: 4)),
      (429, {'code': 'TOO_MANY_DECLARATIONS'}),
      (403, {'code': 'DRIVER_NOT_ALLOWED'}),
      (200, {...conditionJson(), 'accountId': '41111111-2222-4333-8444-555555555555'}),
    ];
    server.listen((request) async {
      seen.add('${request.method} ${request.uri} ${request.headers.contentType?.mimeType} ${await utf8.decodeStream(request)}');
      final (status, body) = answers.removeAt(0);
      request.response.statusCode = status;
      request.response.headers.contentType = status == 200 ? ContentType.json : ContentType('application', 'problem+json');
      request.response.headers.set('Cache-Control', 'no-store');
      if (status == 429) request.response.headers.set('Retry-After', '7200');
      request.response.write(jsonEncode(body));
      await request.response.close();
    });
    final client = LoginClient(LocalApiConfiguration.parse(environment: 'dev', baseUrl: 'http://127.0.0.1:${server.port}',
        releaseMode: false));
    addTearDown(client.dispose);
    final session = fixture.grant();
    const phone = '41111111-2222-4333-8444-555555555555';
    expect((await client.declareVehicleCondition(session, phone, 3)).pendingLevel, 3);
    await expectLater(client.declareVehicleCondition(session, phone, 3),
        throwsA(isA<PhotoProblem>().having((p) => p.failure, 'failure', PhotoFailure.tooManyAttempts)));
    await expectLater(client.declareVehicleCondition(session, phone, 3),
        throwsA(isA<PhotoProblem>().having((p) => p.failure, 'failure', PhotoFailure.driverNotAllowed)));
    await expectLater(client.vehicleCondition(session, phone),
        throwsA(isA<PhotoProblem>().having((p) => p.failure, 'failure', PhotoFailure.invalidResponse)),
        reason: 'an answer with an account is refused');
    expect(seen.take(3), everyElement('POST /api/v1/driver/vehicle-condition application/json {"level":3}'));
    expect(seen.last, 'GET /api/v1/driver/vehicle-condition null ');
    for (final level in [0, 4, -1]) {
      await expectLater(client.declareVehicleCondition(session, phone, level),
          throwsA(isA<PhotoProblem>().having((p) => p.failure, 'failure', PhotoFailure.invalid)));
    }
    expect(seen, hasLength(4), reason: 'nothing leaves the phone for a level outside 1 to 3');
  });
}
