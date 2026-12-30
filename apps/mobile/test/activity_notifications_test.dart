import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/config/local_api_configuration.dart';
import 'package:waka_mobile/features/home/data/connection_zone.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/notifications/data/notification_models.dart';
import 'package:waka_mobile/features/notifications/data/phone_notifications.dart';

import 'driver_application_test.dart' show grant;

/// Founder, 13 December 2026: what the app tells the server for the activity notifications. Only a known town code
/// leaves the phone (never the typed text), only a real id, only « fr » or « en »; the web subscription is sent as « web ».
void main() {
  test('les villes : seul un code connu sort du téléphone, jamais le texte tapé', () {
    expect(townCode('Yaoundé, Mvan'), 'YAOUNDE');
    expect(townCode('gare de Douala'), 'DOUALA');
    expect(townCode('yde'), 'YAOUNDE');
    expect(townCode('DLA'), 'DOUALA');
    expect(townCode('Kribi plage'), 'KRIBI');
    expect(townCode('chez Paul Etoa, derrière le marché'), isNull);
    expect(townCode(''), isNull);
    expect(townCode('<script>douala</script>'), 'DOUALA', reason: 'un mot connu seulement, le reste ne part pas');
  });

  test('client : langue, trajet cherché, notification ouverte et abonnement du navigateur, vérifiés avant de partir', () async {
    final bodies = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      bodies.add('${request.method} ${request.uri.path} ${await utf8.decodeStream(request)}');
      request.response.headers.set('Cache-Control', 'no-store');
      if (request.uri.path == '/api/v1/public/web-push-key') {
        request.response.headers.set('Content-Type', 'application/json');
        request.response.write(jsonEncode({'publicKey': 'B${'x' * 86}'}));
      } else {
        request.response.statusCode = 204;
      }
      await request.response.close();
    });
    addTearDown(() => server.close(force: true));
    final client = LoginClient(LocalApiConfiguration.parse(environment: 'dev', baseUrl: 'http://127.0.0.1:${server.port}',
        releaseMode: false));
    addTearDown(client.dispose);
    final session = grant();
    const instance = '9b2f6c1e-4a51-4f6e-9a54-0d8c1f2b3a4c', opened = '0f8e7d6c-5b4a-4392-8170-6f5e4d3c2b1a';
    final browser = '${webPushTokenPrefix}aHR0cHM6Ly9mY20uZ29vZ2xlYXBpcy5jb20vZmNtL3NlbmQvYWJj.${'B' * 87}.${'a' * 22}';

    await client.notificationLanguage(session, instance, 'en');
    await client.voyageInterest(session, instance, 'DOUALA', 'KRIBI');
    await client.notificationOpened(session, instance, opened);
    await client.registerPushDevice(session, instance, browser);
    await client.registerPushDevice(session, instance, 'eJ2kP9xQ_RtY:APA91bH-telephone-de-paul-0001');
    expect(await client.webPushKey(session, instance), 'B${'x' * 86}');
    expect(bodies, [
      'PUT /api/v1/me/notification-language {"language":"en"}',
      'POST /api/v1/me/voyage-interests {"from":"DOUALA","to":"KRIBI"}',
      'POST /api/v1/me/activity-notifications/opened {"id":"$opened"}',
      'POST /api/v1/me/push-devices {"token":"$browser","platform":"web"}',
      'POST /api/v1/me/push-devices {"token":"eJ2kP9xQ_RtY:APA91bH-telephone-de-paul-0001","platform":"android"}',
      'GET /api/v1/public/web-push-key ',
    ]);

    Matcher invalid() => throwsA(isA<PhotoProblem>().having((p) => p.failure, 'failure', PhotoFailure.invalid));
    await expectLater(client.notificationLanguage(session, instance, 'de'), invalid());
    await expectLater(client.voyageInterest(session, instance, 'DOUALA', 'DOUALA'), invalid());
    await expectLater(client.voyageInterest(session, instance, 'DOUALA', 'Chez Paul'), invalid());
    await expectLater(client.notificationOpened(session, instance, '1 OR 1=1'), invalid());
    expect(bodies, hasLength(6), reason: 'rien de refusé ne part');
  });

  test("Android : une notification d'un genre inconnu, sans données ou mal formée est ignorée sans erreur "
      '(vérification anti-plantage du 13 décembre 2026)', () {
    const id = '1f0c9b2e-5d1a-4f7e-9c33-0a8d2b6e4f10';
    expect(notificationIdFrom({'kind': 'drivers_nearby', 'id': id}), id);
    expect(notificationIdFrom({'kind': 'un_genre_de_2027', 'id': id, 'extra': 'x'}), id, reason: 'an unknown kind changes nothing');
    for (final data in <Map<String, dynamic>?>[null, {}, {'kind': 'ride_wish'}, {'id': 42}, {'id': null}, {'id': ['x']},
        {'id': 'abc'}, {'id': '$id?x=1'}, {'id': id.toUpperCase()}, {'id': ' $id'}]) {
      expect(notificationIdFrom(data), isNull, reason: '$data');
    }
  });
}
