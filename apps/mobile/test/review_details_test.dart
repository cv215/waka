import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/presentation/language_choice.dart';
import 'package:waka_mobile/core/presentation/ouimoon_glass.dart';
import 'package:waka_mobile/core/presentation/waka_theme.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/rides/data/driving_road.dart';
import 'package:waka_mobile/features/rides/presentation/car_pictures.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/road_signs.dart';

import 'city_ride_test.dart' show RideFixture;
import 'driver_document_test.dart' as fixture;

/// The second independent look at every screen (28 December 2026), each point kept from coming back.
double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + .05) / (math.min(x, y) + .05);
}

Future<Uint8List> _sign(String kind) async {
  final recorder = ui.PictureRecorder();
  paintRoadSign(Canvas(recorder), kind, confirmed: true);
  final image = await recorder.endRecording().toImage(roadSignCanvas.width.toInt(), roadSignCanvas.height.toInt());
  return (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => appLanguage.value = AppLanguage.fr);

  test('une somme n’est jamais coupée de son F, dans les deux langues ; les autres mots en F ne bougent pas', () {
    for (final language in AppLanguage.values) {
      appLanguage.value = language;
      final said = tr('Tu gagnes {driverXaf} F. Réponds vite.', {'driverXaf': 561});
      expect(said, contains('561\u00a0F'));
      expect(said, isNot(contains('561 F')));
    }
    expect(francs(561), '561\u00a0F');
    expect(tr('{n} Francs', {'n': 1600}), '1600 Francs');
    expect(tr('La porte 3 Fermée'), 'La porte 3 Fermée');
  });

  test('la passagère lit la même durée que son chauffeur : la route qui reste devant la voiture', () {
    CityRideView ride(String state, int? eta) =>
        CityRideView.parse({...(RideFixture(fixture.grant())..rideState = state).rideJson(), 'etaSeconds': eta});
    final driver = (townTime(5400).inSeconds / 60).ceil();
    expect(rideHeadline(ride('boarded', 640), metresLeft: 5400), 'Arrivée dans $driver min');
    expect(rideHeadline(ride('confirmed', 60), metresLeft: 5400), 'Ton chauffeur arrive dans $driver\u00a0min');
    expect(rideHeadline(ride('boarded', 640)), 'Arrivée dans 11 min', reason: 'no road drawn: the time of the server');
    expect(rideHeadline(ride('boarded', null), metresLeft: 5400), rideStateLabel('boarded'), reason: 'an old position promises nothing');
    expect(rideHeadline(ride('driver_arrived', 0), metresLeft: 5400), 'Ton chauffeur est là');
  });

  test('un signe de ponctuation français ne commence jamais une ligne', () {
    expect(tr('Annuler cette course ?'), 'Annuler cette course\u00a0?');
    expect(tr('Un « ? » sur la carte : à confirmer ; merci !'), 'Un «\u00a0?\u00a0» sur la carte\u00a0: à confirmer\u00a0; merci\u00a0!');
    appLanguage.value = AppLanguage.en;
    expect(tr('Annuler cette course ?'), 'Cancel this ride?');
  });

  test('une date de cette année se dit sans l’année, une autre avec', () {
    expect(momentText(DateTime(2026, 12, 9, 0, 33)), '9 déc. à 00:33');
    expect(momentText(DateTime(2025, 12, 9, 14, 5)), '9 déc. 2025 à 14:05');
    expect(momentText(DateTime(2027, 1, 1, 9)), '1er janv. 2027 à 09:00');
    appLanguage.value = AppLanguage.en;
    expect(momentText(DateTime(2026, 12, 9, 0, 33)), '9 Dec at 00:33');
  });

  test('la couleur de la voiture se dit dans la langue du lecteur', () {
    expect([for (final c in ['Jaune', 'Grise', 'Yellow', 'grey']) carColourName(c)], ['Jaune', 'Grise', 'Jaune', 'Gris']);
    appLanguage.value = AppLanguage.en;
    expect([for (final c in ['Jaune', 'grise', 'NOIR', 'bordeaux', 'marron', 'White']) carColourName(c)],
        ['Yellow', 'Grey', 'Black', 'Burgundy', 'Brown', 'White']);
    expect(carColourName('bleu nuit'), 'bleu nuit', reason: 'never guessed');
    expect(carColourName(null), isNull);
  });

  test('l’heure s’écrit partout sur 24 heures', () {
    expect([clockTime(DateTime(2026, 12, 28, 23, 40)), clockTime(DateTime(2026, 12, 28, 7, 5))], ['23:40', '07:05']);
  });

  test('le radar ne ressemble pas aux disques de la carte (hôtels, commerces)', () async {
    final camera = await _sign('camera');
    final side = roadSignCanvas.width.toInt();
    bool filled(double x, double y) => camera[((y * side / 48).round() * side + (x * side / 48).round()) * 4 + 3] > 200;
    expect([filled(24, 5), filled(5, 24), filled(43, 24), filled(24, 43)], everyElement(isTrue), reason: 'its four points');
    // On a disc of the same size, the diagonal is as far as the points.
    expect([filled(9, 9), filled(39, 9), filled(9, 39), filled(39, 39)], everyElement(isFalse));
  });

  test('le chauffeur est une flèche, le point de départ un rond ; le client a des épaules plus larges que sa tête', () async {
    Future<Uint8List> pixels(void Function(Canvas) paint, int width, int height) async {
      final recorder = ui.PictureRecorder();
      paint(Canvas(recorder));
      final image = await recorder.endRecording().toImage(width, height);
      return (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!.buffer.asUint8List();
    }

    final own = await pixels(paintOwnMark, 48, 48), start = await pixels((c) => paintEndMark(c, square: false, night: false), 48, 48);
    int red(Uint8List picture, int width, int x, int y) => picture[(y * width + x) * 4];
    expect(red(own, 48, 24, 24), lessThan(60), reason: 'the arrow fills the middle');
    expect(red(start, 48, 24, 24), greaterThan(200), reason: 'the ring is empty in the middle');

    final person = await pixels((c) => paintPersonFigure(c, const Color(0xFFEF6C00)), 64, 84);
    int wide(int y) => [for (var x = 0; x < 64; x++) if (person[(y * 64 + x) * 4 + 3] > 250) x].length;
    expect(wide(64), greaterThan(wide(22) + 12));
  });

  test('de nuit, une fenêtre et la barre d’onglets se détachent du noir de la page', () {
    for (final choice in WakaThemeChoice.values) {
      final theme = buildWakaTheme(choice);
      if (theme.brightness != Brightness.dark) continue;
      for (final raised in [theme.dialogTheme.backgroundColor!, theme.bottomSheetTheme.backgroundColor!]) {
        expect(raised, isNot(theme.scaffoldBackgroundColor), reason: '$choice');
        expect(_contrast(raised, theme.colorScheme.onSurface), greaterThan(4.5), reason: 'and the words still read');
        expect(_contrast(raised, theme.colorScheme.onSurfaceVariant), greaterThan(4.5), reason: 'the small ones too');
      }
    }
  });

  testWidgets('la barre flottante est d’un ton plus claire que la page, de nuit seulement', (tester) async {
    for (final choice in WakaThemeChoice.values) {
      final theme = buildWakaTheme(choice);
      await tester.pumpWidget(MaterialApp(theme: theme, home: const Scaffold(body: OuimoonGlass(radius: 20, child: Text('Ouimoon')))));
      await tester.pumpAndSettle();
      final colours = [for (final box in tester.widgetList<Container>(find.descendant(of: find.byType(OuimoonGlass), matching: find.byType(Container))))
        if (box.decoration case BoxDecoration(:final color?)) color,
        for (final box in tester.widgetList<DecoratedBox>(find.descendant(of: find.byType(OuimoonGlass), matching: find.byType(DecoratedBox))))
          if (box.decoration case BoxDecoration(:final color?)) color];
      expect(colours, contains(theme.brightness == Brightness.dark ? theme.colorScheme.surfaceContainer : theme.colorScheme.surface), reason: '$choice');
    }
  });
}
