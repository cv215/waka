import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/rides/data/recent_places.dart';

void main() {
  const bastos = {'label': 'Bastos, Yaoundé', 'lat': 3.894, 'lon': 11.5109, 'detail': 'Yaoundé'};

  setUp(() => FlutterSecureStorage.setMockInitialValues({
    'waka_recent_places': jsonEncode([bastos]),
    'waka_saved_places': jsonEncode({'home': bastos}),
  }));
  tearDown(() => ownPlacesForTest = null);

  test('carte Google (ancienne) : rien ne changeait pour les lieux gardés', () async {
    ownPlacesForTest = false;
    expect((await loadRecentPlaces()).single.label, 'Bastos, Yaoundé');
    expect((await loadSavedPlaces()).home?.label, 'Bastos, Yaoundé');
  });

  test('carte MapLibre, pour tous : les noms venus de Google ne sont plus montrés, « Maison » garde son point', () async {
    expect(await loadRecentPlaces(), isEmpty);
    final home = (await loadSavedPlaces()).home!;
    expect(home.label, 'Adresse enregistrée');
    expect(home.detail, '');
    expect((home.point.latitude, home.point.longitude), (3.894, 11.5109));
  });

  test('carte MapLibre : un lieu choisi dans notre liste reste avec son nom', () async {
    ownPlacesForTest = true;
    const mokolo = RecentPlace('Marché Mokolo', RidePoint(3.8741, 11.5008), detail: 'Yaoundé');
    await rememberPlace(await loadRecentPlaces(), mokolo);
    await savePlace(await loadSavedPlaces(), 'work', mokolo);
    expect((await loadRecentPlaces()).single.label, 'Marché Mokolo');
    final saved = await loadSavedPlaces();
    expect(saved.work?.label, 'Marché Mokolo');
    expect(saved.home?.label, 'Adresse enregistrée');
  });
}
