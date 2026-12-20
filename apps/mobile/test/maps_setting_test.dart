import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/app_variant.dart';
import 'package:waka_mobile/core/config/local_api_configuration.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart' show randomLoginId;
import 'package:waka_mobile/features/rides/application/maps_setting.dart';

import 'driver_document_test.dart' as fixture;

/// The server's answer to GET /api/v1/public/maps, or no answer at all.
class _Gateway implements MapsGateway {
  ({MapChoice passengers, MapChoice drivers})? answer;
  int calls = 0;
  @override
  Future<({MapChoice passengers, MapChoice drivers})> maps() async {
    calls++;
    final value = answer;
    if (value == null) throw const SocketException('pas de réseau');
    return value;
  }
}

/// The phone's small store, in memory.
class _Kept extends KeptMapChoice {
  MapChoice? value;
  @override
  Future<MapChoice?> read() async => value;
  @override
  Future<void> write(MapChoice choice) async => value = choice;
}

const _rideId = '7a1c2f4e-58b3-4d0a-9e61-2b7c9d3f0a15';

void main() {
  late AppVariant before;
  setUp(() => before = appVariant);
  tearDown(() => appVariant = before);

  test('googleTheFirstTimeWithoutServer : sans réponse et sans rien de gardé, Google', () async {
    appVariant = AppVariant.client;
    final setting = MapsSetting(_Gateway(), kept: _Kept());
    expect(setting.shown, MapChoice.google);
    await setting.refresh();
    expect(setting.shown, MapChoice.google);
  });

  test('keepsTheLastKnownChoice : sans réponse, le dernier choix connu de ce téléphone', () async {
    appVariant = AppVariant.client;
    final kept = _Kept();
    final answering = _Gateway()..answer = (passengers: MapChoice.ouimoon, drivers: MapChoice.google);
    final first = MapsSetting(answering, kept: kept);
    await first.refresh();
    expect((first.shown, kept.value), (MapChoice.ouimoon, MapChoice.ouimoon));
    final again = MapsSetting(_Gateway(), kept: kept);
    await again.refresh();
    expect(again.shown, MapChoice.ouimoon, reason: 'le serveur ne répond pas : la carte d’hier reste');
  });

  test('chaque public lit sa carte : les chauffeurs la leur, les passagers la leur', () async {
    final gateway = _Gateway()..answer = (passengers: MapChoice.google, drivers: MapChoice.ouimoon);
    appVariant = AppVariant.driver;
    final driver = MapsSetting(gateway, kept: _Kept());
    await driver.refresh();
    expect(driver.shown, MapChoice.ouimoon);
    appVariant = AppVariant.client;
    final client = MapsSetting(gateway, kept: _Kept());
    await client.refresh();
    expect(client.shown, MapChoice.google);
  });

  test('oneCallPerMinute : une question par minute au plus, sauf quand il le faut', () async {
    appVariant = AppVariant.client;
    var now = DateTime.utc(2026, 12, 20, 10);
    final gateway = _Gateway()..answer = (passengers: MapChoice.google, drivers: MapChoice.google);
    final setting = MapsSetting(gateway, now: () => now, kept: _Kept());
    await setting.refresh();
    now = now.add(const Duration(seconds: 30));
    await setting.refresh();
    expect(gateway.calls, 1);
    now = now.add(const Duration(seconds: 31));
    await setting.refresh();
    expect(gateway.calls, 2);
    await setting.refresh(force: true);
    expect(gateway.calls, 3);
  });

  test('aRideKeepsItsMap : une course garde sa carte jusqu’au bout, puis la nouvelle arrive', () async {
    appVariant = AppVariant.client;
    final gateway = _Gateway()..answer = (passengers: MapChoice.google, drivers: MapChoice.google);
    final setting = MapsSetting(gateway, kept: _Kept());
    var told = 0;
    setting.addListener(() => told++);
    await setting.refresh();
    setting.holdForRide('r1');
    gateway.answer = (passengers: MapChoice.ouimoon, drivers: MapChoice.ouimoon);
    await setting.refresh(force: true);
    expect((setting.shown, told), (MapChoice.google, 0), reason: 'la course en cours garde Google');
    setting.release('r1');
    expect((setting.shown, told), (MapChoice.ouimoon, 1));
  });

  test('les courses en cours d’un écran : chacune tenue, et lâchée quand elle finit', () async {
    appVariant = AppVariant.driver;
    final gateway = _Gateway()..answer = (passengers: MapChoice.google, drivers: MapChoice.google);
    final setting = MapsSetting(gateway, kept: _Kept());
    await setting.refresh();
    setting.underWay({'a', 'b'});
    gateway.answer = (passengers: MapChoice.google, drivers: MapChoice.ouimoon);
    await setting.refresh(force: true);
    setting.underWay({'b'});
    expect(setting.shown, MapChoice.google, reason: 'une course encore en route');
    setting.underWay(const {});
    expect(setting.shown, MapChoice.ouimoon);
  });

  test('theHeaderGoesWithPaths : les tracés et les lieux partent avec la carte de l’écran ; le choix se lit sans clé', () async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    final previous = mapsSetting;
    addTearDown(() => mapsSetting = previous);
    appVariant = AppVariant.client;
    mapsSetting = MapsSetting(_Gateway()..answer = (passengers: MapChoice.ouimoon, drivers: MapChoice.google), kept: _Kept());
    await mapsSetting.refresh();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final seen = <String>[];
    server.listen((request) async {
      seen.add('${request.uri.path} ${request.headers.value('x-ouimoon-carte')}');
      await utf8.decodeStream(request);
      if (request.uri.path == '/api/v1/public/maps') {
        request.response.headers.set('Cache-Control', 'max-age=30');
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({'passengers': 'google', 'drivers': 'ouimoon', 'streets': {'day': 'https://tiles.openfreemap.org/styles/positron', 'night': 'https://tiles.openfreemap.org/styles/dark'}}));
      } else {
        request.response.statusCode = 503;
        request.response.headers.set('Cache-Control', 'no-store');
      }
      await request.response.close();
    });
    final client = LoginClient(LocalApiConfiguration.parse(environment: 'dev', baseUrl: 'http://127.0.0.1:${server.port}',
        releaseMode: false));
    addTearDown(client.dispose);
    final session = fixture.grant();
    const phone = '41111111-2222-4333-8444-555555555555';
    await expectLater(client.driverWay(session, phone, _rideId), throwsA(anything));
    await expectLater(client.placeSuggestions(session, phone, 'Akwa', randomLoginId()), throwsA(anything));
    await expectLater(client.previewSuggestions('Akwa', randomLoginId()), throwsA(anything));
    expect(seen, ['/api/v1/rides/$_rideId/driver-way ouimoon', '/api/v1/places/suggestions ouimoon',
      '/api/v1/public/places/suggestions ouimoon']);
    final maps = await client.maps();
    expect((maps.passengers, maps.drivers), (MapChoice.google, MapChoice.ouimoon), reason: 'une réponse publique, gardée 30 s');
  });

  test('une réponse du choix qui n’est pas comprise ne change rien', () {
    for (final bad in [null, 'mapbox', 'Google', '', 3]) {
      expect(MapChoice.parse(bad), isNull, reason: '$bad');
    }
    expect((MapChoice.parse('google'), MapChoice.parse('ouimoon')), (MapChoice.google, MapChoice.ouimoon));
  });
}
