import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/agent_session.dart';
import 'package:waka_admin/src/live_fleet.dart';
import 'package:waka_admin/src/live_fleet_map.dart';
import 'package:waka_admin/src/live_fleet_page.dart';
import 'package:waka_admin/src/models.dart' show ResponseShapeError;
import 'package:waka_admin/src/shell.dart' show sectionsFor;
import 'package:waka_admin/src/tasks.dart' show AdminSection;

import 'governance_test.dart' as g;

const _path = '/api/v1/admin/live-rides';
const _get = 'GET $_path';
const _one = 'test_vehicle_A';
const _two = 'test_vehicle_B';

Map<String, Object?> _fix(DateTime at, {double latitude = 3.8667, double longitude = 11.5167}) => {
  'at': at.toUtc().toIso8601String(), 'latitude': latitude, 'longitude': longitude,
};

Map<String, Object?> _vehicle({String id = _one, String mode = 'shared', String? city = 'Yaoundé',
    int rides = 2, int? onboard = 3, int waiting = 1, int? capacity = 4, Map<String, Object?>? position}) => {
  'id': id, 'mode': mode, 'city': city, 'rides': rides, 'onboard': onboard, 'waiting': waiting,
  'capacity': capacity, 'position': position,
};

Map<String, Object?> _fleet(DateTime at, List<Map<String, Object?>> vehicles) =>
    {'generatedAt': at.toUtc().toIso8601String(), 'vehicles': vehicles};

int _reads(g.Server server) => server.requests.where((r) => r.url.path == _path).length;

void _figure(String label, String value) {
  final cell = find.byWidgetPredicate(
    (w) => w is Column && w.children.whereType<Text>().any((line) => line.data == label),
  );
  expect(find.descendant(of: cell, matching: find.text(value)), findsOneWidget);
}

Future<void> _paint(WidgetTester tester) async {
  // The fake HTTP responses and the bundled atlas finish independently.
  await tester.pump();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
  await tester.pump();
  await tester.pump();
}

Future<void> _show(WidgetTester tester, AgentSession session,
    {Size size = const Size(1366, 850), ValueNotifier<bool>? visible}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final page = LiveFleetPage(session: session);
  await tester.pumpWidget(MaterialApp(theme: buildAdminTheme(), home: Scaffold(
    body: visible == null ? page : ValueListenableBuilder<bool>(
      valueListenable: visible,
      builder: (_, enabled, child) => TickerMode(enabled: enabled, child: child!),
      child: page,
    ),
  )));
  await _paint(tester);
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  expect(tester.takeException(), isNull);
}

void main() {
  final time = DateTime.utc(2026, 12, 28, 10);

  test('le suivi demande uniquement les données de la session administrateur', () async {
    final (server, s, _) = await g.ready(['HABILITATIONS']);
    server.on(_get, (_) => g.json(200, _fleet(time, [_vehicle(position: _fix(time))])));
    final fleet = await s.api.liveRides(s.client!, s.clientRef, s.admin!);
    final read = server.requests.singleWhere((r) => r.url.path == _path);
    expect(read.method, 'GET');
    expect(read.url.query, isEmpty);
    expect(read.body, isEmpty);
    expect(read.headers['Authorization'], 'Bearer ${g.token}');
    expect(read.headers['X-Waka-Client-Instance'], s.clientRef);
    expect(read.headers['X-Waka-Admin-Session'], g.adminToken);
    final car = fleet.vehicles.single;
    expect((car.type, car.rides, car.onboard, car.waiting, car.capacity), ('Partagé', 2, 3, 1, 4));
    expect(car.position!.latitude, 3.8667);
    expect(car.position!.longitude, 11.5167);
    expect(car.toString(), isNot(contains(_one)));
    expect(car.position.toString(), isNot(contains('3.8667')));
  });

  test('lecture stricte des effectifs, des données anonymes et des coordonnées', () {
    final good = _vehicle(position: _fix(time));
    for (final bad in <Object?>[
      null, <String, Object?>{}, {..._fleet(time, []), 'accounts': []},
      {'generatedAt': 'hier', 'vehicles': []}, {'generatedAt': time.toIso8601String(), 'vehicles': 2},
      _fleet(time, [good, good]),
      for (final row in <Map<String, Object?>>[
        {...good, 'accountId': g.id()}, {...good, 'driverName': 'nom'}, {...good, 'id': 'a/b'},
        {...good, 'mode': 'simulated'}, {...good, 'city': ' '}, {...good, 'rides': -1},
        {...good, 'onboard': '3'}, {...good, 'onboard': -1}, {...good, 'waiting': -1},
        {...good, 'capacity': 0}, {...good}..remove('position'),
        {...good, 'position': _fix(time, latitude: 91)}, {...good, 'position': _fix(time, longitude: -181)},
        {...good, 'position': _fix(time, latitude: double.nan)},
        {...good, 'position': {..._fix(time), 'phone': 'interdit'}},
        {...good, 'position': {..._fix(time), 'at': null}},
      ]) _fleet(time, [row]),
    ]) {
      expect(() => LiveFleet.parse(bad), throwsA(isA<ResponseShapeError>()));
    }
  });

  test('une position de 60 s disparaît, le véhicule et les places inconnues restent distincts de zéro', () {
    final stamp = time.subtract(const Duration(seconds: 59));
    final row = _vehicle(mode: 'voyage', onboard: null, capacity: null, city: null, position: _fix(stamp));
    final car = LiveFleet.parse(_fleet(time, [row])).vehicles.single;
    expect(car.position, isNotNull);
    expect(car.at(time.add(const Duration(seconds: 1)), car.code).position, isNull);
    final seen = LiveFleet.parse(_fleet(time.add(const Duration(seconds: 2)), [row])).vehicles.single;
    expect((seen.position, seen.type, seen.onboard, seen.capacity), (null, 'Voyage', null, null));
    expect(LiveFleet.parse(_fleet(time, [_vehicle(position: _fix(time.add(const Duration(minutes: 1))))]))
        .vehicles.single.position, isNull);
    expect(LiveFleet.parse(_fleet(time, [_vehicle(onboard: 0)])).vehicles.single.onboard, 0);
    expect(LiveFleet.parse(_fleet(time, [])).vehicles, isEmpty);
  });

  test('les codes restent stables quand les lignes changent de place, sans conserver une course finie', () {
    final codes = FleetCodes();
    LiveFleet update(List<Map<String, Object?>> rows) => codes.assign(LiveFleet.parse(_fleet(time, rows)));
    final a = _vehicle(), b = _vehicle(id: _two, mode: 'vip');
    expect(update([a, b]).vehicles.map((v) => (v.id, v.code)), [(_one, 'V01'), (_two, 'V02')]);
    final revised = update([b, {...a, 'onboard': 4, 'waiting': 0}]);
    expect(revised.vehicles.map((v) => (v.id, v.code, v.onboard)), [(_one, 'V01', 4), (_two, 'V02', 3)]);
    expect(update([b]).vehicles.single.code, 'V02');
    expect(update([]).vehicles, isEmpty);
    expect(update([a]).vehicles.single.code, 'V03');
    codes.clear();
    expect(update([a]).vehicles.single.code, 'V01');
  });

  testWidgets('les droits de statistiques, de villes et d’assistance ne donnent aucun accès au suivi', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['STATISTICS', 'CONNECTION_ZONES', 'ASSISTANCE'])))!;
    expect(sectionsFor(s), isNot(contains(AdminSection.liveRides)));
    await _show(tester, s);
    await tester.pump(const Duration(seconds: 6));
    expect(_reads(server), 0);
    expect(find.byType(LiveFleetMap), findsNothing);
    await _close(tester);
  });

  for (final size in const [Size(1366, 850), Size(360, 800)]) {
    testWidgets('${size.width.toInt()} px, un véhicule et trois places occupées sur deux réservations', (tester) async {
      final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
      expect(sectionsFor(s), contains(AdminSection.liveRides));
      final now = DateTime.now().toUtc();
      server.on(_get, (_) => g.json(200, _fleet(now, [_vehicle(position: _fix(now))])));
      await _show(tester, s, size: size);
      expect(find.text('Suivi des courses'), findsWidgets);
      for (final label in ['Toutes', 'Partagé', 'VIP', 'Voyage']) {
        expect(find.textContaining(label), findsWidgets);
      }
      final map = find.byType(LiveFleetMap);
      final vehicle = tester.widget<LiveFleetMap>(map).vehicles.single;
      expect((vehicle.code, vehicle.onboard, vehicle.waiting), ('V01', 3, 1));
      _figure('Véhicules', '1');
      _figure('À bord', '3');
      _figure('À récupérer', '1');
      _figure('Sur la carte', '1');
      expect(find.descendant(of: map, matching: find.text('3/4')), findsOneWidget);
      expect(find.descendant(of: map, matching: find.text('V01')), findsOneWidget);
      expect(find.textContaining(_one), findsNothing);
      expect(find.text('Fond de carte indisponible'), findsNothing);
      expect(tester.getSize(map).width, lessThanOrEqualTo(size.width));
      expect(_reads(server), 1);
      await _close(tester);
    });
  }

  testWidgets('actualisation toutes les cinq secondes, montée, dépose et fin du suivi sur fermeture', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    final now = DateTime.now().toUtc();
    final a = _vehicle(position: _fix(now));
    final b = _vehicle(id: _two, mode: 'voyage', city: 'Douala', onboard: 7, capacity: 14,
        position: _fix(now, latitude: 4.051, longitude: 9.768));
    for (final rows in <List<Map<String, Object?>>>[
      [a, b], [b, {...a, 'onboard': 4, 'waiting': 0}], [{...a, 'onboard': 1, 'waiting': 0}], [],
    ]) {
      server.on(_get, (_) => g.json(200, _fleet(now, rows)));
    }
    await _show(tester, s);
    List<FleetVehicle> shown() => tester.widget<LiveFleetMap>(find.byType(LiveFleetMap)).vehicles;
    expect(shown().map((v) => (v.code, v.onboard)), [('V01', 3), ('V02', 7)]);
    _figure('À bord', '10');
    await tester.pump(const Duration(seconds: 4));
    expect(_reads(server), 1);
    await tester.pump(const Duration(milliseconds: 1100));
    await _paint(tester);
    expect(_reads(server), 2);
    expect(shown().map((v) => (v.id, v.code, v.onboard)), [(_one, 'V01', 4), (_two, 'V02', 7)]);
    _figure('À bord', '11');
    await tester.pump(const Duration(seconds: 5));
    await _paint(tester);
    expect((shown().single.code, shown().single.onboard), ('V01', 1));
    _figure('À bord', '1');
    await tester.pump(const Duration(seconds: 5));
    await _paint(tester);
    expect(find.textContaining('Aucune course en cours'), findsWidgets);
    expect(find.textContaining('V01'), findsNothing);
    expect(find.textContaining('V02'), findsNothing);
    _figure('Véhicules', '0');
    _figure('À bord', '0');
    _figure('Sur la carte', '0');
    expect(_reads(server), 4);
    await _close(tester);
    await tester.pump(const Duration(seconds: 10));
    expect(_reads(server), 4);
  });

  testWidgets('un onglet masqué ne lit rien et oublie sa carte jusqu’à sa réouverture', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    final visible = ValueNotifier(false);
    addTearDown(visible.dispose);
    server.on(_get, (_) => g.json(200, _fleet(time, [_vehicle(position: _fix(time))])));
    server.on(_get, (_) => g.json(200, _fleet(time, [])));
    await _show(tester, s, visible: visible);
    await tester.pump(const Duration(seconds: 6));
    expect(_reads(server), 0);
    visible.value = true;
    await _paint(tester);
    expect(_reads(server), 1);
    expect(find.textContaining('V01'), findsWidgets);
    visible.value = false;
    await tester.pump();
    await tester.pump(const Duration(seconds: 12));
    expect(_reads(server), 1);
    expect(find.byType(LiveFleetMap), findsNothing);
    expect(find.textContaining('V01'), findsNothing);
    visible.value = true;
    await _paint(tester);
    expect(_reads(server), 2);
    expect(find.textContaining('Aucune course en cours'), findsWidgets);
    await _close(tester);
  });

  testWidgets('le suivi s’arrête en arrière-plan et redemande les données à la reprise', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    server.on(_get, (_) => g.json(200, _fleet(time, [_vehicle(position: _fix(time))])));
    server.on(_get, (_) => g.json(200, _fleet(time, [])));
    await _show(tester, s);
    expect(find.textContaining('V01'), findsWidgets);
    final state = tester.binding.handleAppLifecycleStateChanged;
    try {
      state(AppLifecycleState.inactive);
      await tester.pump();
      expect(find.byType(LiveFleetMap), findsNothing);
      state(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 12));
      expect(_reads(server), 1);
    } finally {
      state(AppLifecycleState.resumed);
    }
    await _paint(tester);
    expect(_reads(server), 2);
    expect(find.textContaining('V01'), findsNothing);
    expect(find.textContaining('Aucune course en cours'), findsWidgets);
    await _close(tester);
  });

  testWidgets('une position expire sur la carte entre deux lectures, les sièges restent visibles', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    final at = time.subtract(const Duration(seconds: 57));
    server.on(_get, (_) => g.json(200, _fleet(time, [_vehicle(position: _fix(at))])));
    await _show(tester, s);
    _figure('Sur la carte', '1');
    await tester.pump(const Duration(milliseconds: 3100));
    expect(_reads(server), 1);
    expect(find.text('Aucune voiture en route en ce moment'), findsOneWidget);
    _figure('Sur la carte', '0');
    _figure('À bord', '3');
    await _close(tester);
  });

  testWidgets('sans position récente, aucun véhicule fictif sur le fond de carte', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    final now = DateTime.now().toUtc();
    server.on(_get, (_) => g.json(200, _fleet(now, [
      _vehicle(position: _fix(now.subtract(const Duration(minutes: 2)))), _vehicle(id: _two),
    ])));
    await _show(tester, s);
    final map = find.byType(LiveFleetMap);
    expect(tester.widget<LiveFleetMap>(map).vehicles.where((v) => v.position != null), isEmpty);
    expect(find.descendant(of: map, matching: find.textContaining(RegExp(r'V0[12]'))), findsNothing);
    expect(find.text('Aucune voiture en route en ce moment'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('un refus 403 à l’actualisation efface la liste et les positions déjà affichées', (tester) async {
    final (server, s, _) = (await tester.runAsync(() => g.ready(['HABILITATIONS'])))!;
    final now = DateTime.now().toUtc();
    server.on(_get, (_) => g.json(200, _fleet(now, [_vehicle(position: _fix(now))])));
    server.on(_get, (_) => g.problem(403, 'ACTION_NOT_ALLOWED'));
    await _show(tester, s);
    expect(find.textContaining('V01'), findsWidgets);
    await tester.tap(find.byTooltip('Actualiser'));
    await _paint(tester);
    expect(_reads(server), 2);
    expect(find.textContaining('V01'), findsNothing);
    expect(find.textContaining('Yaoundé'), findsNothing);
    for (final map in tester.widgetList<LiveFleetMap>(find.byType(LiveFleetMap))) {
      expect(map.vehicles, isEmpty);
    }
    await tester.pump(const Duration(seconds: 12));
    expect(_reads(server), 2);
    await _close(tester);
  });
}
