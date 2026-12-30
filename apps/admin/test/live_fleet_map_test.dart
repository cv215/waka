import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_admin/src/admin_theme.dart';
import 'package:waka_admin/src/live_fleet.dart';
import 'package:waka_admin/src/live_fleet_map.dart';

FleetVehicle _vehicle(
  String code, {
  double? lon = 11.5159,
  double lat = 3.8648,
  int seconds = 0,
  int? onboard = 2,
  String mode = 'shared',
}) => FleetVehicle(
  id: 'opaque-$code',
  code: code,
  mode: mode,
  city: null,
  rides: 1,
  onboard: onboard,
  waiting: 1,
  capacity: 4,
  position: lon == null
      ? null
      : FleetFix(latitude: lat, longitude: lon, at: DateTime.utc(2026, 12, 27, 10, 0, seconds)),
);

Widget _map(
  List<FleetVehicle> vehicles, {
  ValueChanged<String>? onSelect,
  String? selectedId,
  int recenter = 0,
  bool dark = true,
  double width = 600,
}) => MaterialApp(
  theme: buildAdminTheme(dark: dark),
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: width,
        height: 360,
        child: LiveFleetMap(
          vehicles: vehicles,
          selectedId: selectedId,
          onSelect: onSelect ?? (_) {},
          recenter: recenter,
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('Real fixes only, animated between two readings without replay on occupancy changes', (tester) async {
    String? selected;
    await tester.pumpWidget(_map([_vehicle('V01'), _vehicle('V02', lon: null)], onSelect: (id) => selected = id));
    await tester.pumpAndSettle();
    expect(find.text('Fond de carte indisponible'), findsNothing);
    expect(find.text('V02'), findsNothing);
    expect(find.text('2/4'), findsOneWidget);
    expect(find.text(' +1'), findsOneWidget);
    final label = find.text('V01');
    await tester.tap(label);
    expect(selected, 'opaque-V01');
    final start = tester.getCenter(label);
    await tester.pumpWidget(_map([_vehicle('V01', lon: 11.5199, seconds: 5)]));
    await tester.pump(const Duration(milliseconds: 490));
    final middle = tester.getCenter(label);
    await tester.pump(const Duration(milliseconds: 600));
    final end = tester.getCenter(label);
    expect(start.dx, lessThan(middle.dx));
    expect(middle.dx, lessThan(end.dx));
    await tester.pumpWidget(_map([_vehicle('V01', lon: 11.5199, seconds: 5, onboard: 3)]));
    expect(find.text('3/4'), findsOneWidget);
    expect(tester.getCenter(label), end);
    await tester.pumpWidget(_map([_vehicle('V01', lon: null)]));
    expect(label, findsNothing);
    expect(find.text('Aucune voiture en route en ce moment'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Overlapping vehicles remain selectable and unknown passengers stay unknown', (tester) async {
    String? selected;
    final vehicles = [_vehicle('V01'), _vehicle('V02', mode: 'voyage', onboard: null)];
    await tester.pumpWidget(_map(vehicles, dark: false, width: 300, onSelect: (id) => selected = id));
    await tester.pumpAndSettle();
    expect(find.text('—'), findsOneWidget);
    await tester.tap(find.text('—'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('V02'));
    await tester.pumpAndSettle();
    expect(selected, 'opaque-V02');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Selection brings a city into view, pan, zoom and recenter work on the local map', (tester) async {
    final vehicles = [_vehicle('V01'), _vehicle('V02', lat: 4.0525, lon: 9.6963, mode: 'vip')];
    await tester.pumpWidget(_map(vehicles, selectedId: 'opaque-V02'));
    await tester.pumpAndSettle();
    expect(find.text('V02'), findsOneWidget);
    expect(find.text('V01'), findsNothing);
    await tester.tap(find.byTooltip('Zoom avant'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(LiveFleetMap), const Offset(130, 20));
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.text('V02')).dx, greaterThan(425));
    await tester.pumpWidget(_map(vehicles, selectedId: 'opaque-V02', recenter: 1));
    await tester.pumpAndSettle();
    expect(find.text('V01'), findsOneWidget);
    await tester.tap(find.byTooltip('Recentrer la flotte'));
    await tester.pumpAndSettle();
    expect(find.text('V02'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
