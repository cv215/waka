import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../../core/app_variant.dart';
import '../../../core/platform/mapbox_token.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/preference_store.dart';
import '../../identity/data/ride_models.dart';

/// True when the clients see the Mapbox map: the names chosen then come from our own list of places. Those kept before
/// came from Google, whose terms forbid showing them with another map.
@visibleForTesting
bool? ownPlacesForTest;
bool get _ownPlaces => ownPlacesForTest ?? (mapboxToken.isNotEmpty && appVariant.rides);

/// What this place may show: itself, or nothing of a name kept from Google under the Mapbox map.
bool _mayShow(Object? value) => !_ownPlaces || (value is Map && value['source'] == 'ouimoon');

/// A destination chosen before, kept on this device only (five at most) to choose it again in one touch and to name
/// past rides in the history.
class RecentPlace {
  const RecentPlace(this.label, this.point, {this.detail = ''});
  final String label;
  final RidePoint point;
  /// The second line of the place (district, city), as the search gave it; empty for older entries.
  final String detail;
  Map<String, Object> toJson() => {'label': label, 'lat': point.latitude, 'lon': point.longitude, if (detail.isNotEmpty) 'detail': detail,
    if (_ownPlaces) 'source': 'ouimoon'};
}

/// A short second line, at most 120 characters, or empty.
String _detail(Object? value) => value is String && value.length <= 120 ? value : '';

const _key = 'waka_recent_places';

Future<List<RecentPlace>> loadRecentPlaces() async {
  try {
    final list = jsonDecode(await readPreference(_key) ?? '[]') as List;
    return [
      for (final e in list.take(5))
        if (_mayShow(e))
          RecentPlace((e as Map)['label'] as String, RidePoint((e['lat'] as num).toDouble(), (e['lon'] as num).toDouble()),
            detail: _detail(e['detail'])),
    ];
  } catch (_) {
    return const [];
  }
}

/// [place] first, the others after it, five at most; returns what is kept.
Future<List<RecentPlace>> rememberPlace(List<RecentPlace> current, RecentPlace place) async {
  final kept = [place, ...current.where((r) => r.label != place.label)].take(5).toList();
  await writePreference(_key, jsonEncode([for (final r in kept) r.toJson()]));
  return kept;
}

/// The name of a recent place within about 150 m of [point], or null.
String? nameNear(List<RecentPlace> places, RidePoint? point) {
  if (point == null) return null;
  for (final p in places) {
    final dLat = (p.point.latitude - point.latitude) * 111000;
    final dLon = (p.point.longitude - point.longitude) * 111000 * math.cos(point.latitude * math.pi / 180);
    if (dLat * dLat + dLon * dLon < 150 * 150) return p.label;
  }
  return null;
}

/// K44: « Maison » and « Travail », kept on this device only, one touch away on the map for everyday trips (founder,
/// 4 December 2026). Never sent to the server: a price is still asked with the point, like any other place.
class SavedPlaces {
  const SavedPlaces([this.home, this.work]);
  final RecentPlace? home, work;
  RecentPlace? of(String slot) => slot == 'home' ? home : work;
  bool get isEmpty => home == null && work == null;
}

const savedSlots = ['home', 'work'];
const _savedKey = 'waka_saved_places';

RecentPlace? _place(Object? value) {
  if (value is! Map) return null;
  final label = value['label'], lat = value['lat'], lon = value['lon'];
  if (label is! String || label.isEmpty || label.length > 120 || lat is! num || lon is! num || lat.abs() > 90 || lon.abs() > 180) {
    return null;
  }
  final point = RidePoint(lat.toDouble(), lon.toDouble());
  // « Maison » and « Travail » were chosen by the person: they stay, without the name Google gave them.
  return _mayShow(value) ? RecentPlace(label, point, detail: _detail(value['detail'])) : RecentPlace(tr('Adresse enregistrée'), point);
}

Future<SavedPlaces> loadSavedPlaces() async {
  try {
    final map = jsonDecode(await readPreference(_savedKey) ?? '{}');
    if (map is! Map) return const SavedPlaces();
    return SavedPlaces(_place(map['home']), _place(map['work']));
  } catch (_) {
    return const SavedPlaces();
  }
}

/// [place] for [slot] ('home' or 'work'); null removes it. Returns what is kept.
Future<SavedPlaces> savePlace(SavedPlaces current, String slot, RecentPlace? place) async {
  if (!savedSlots.contains(slot)) throw ArgumentError.value(slot, 'slot');
  final kept = slot == 'home' ? SavedPlaces(place, current.work) : SavedPlaces(current.home, place);
  await writePreference(_savedKey, jsonEncode({
    if (kept.home != null) 'home': kept.home!.toJson(),
    if (kept.work != null) 'work': kept.work!.toJson(),
  }));
  return kept;
}

/// On sign-out the next person on this phone sees neither the home, the work nor the recent places.
Future<void> forgetPlaces() async {
  await writePreference(_savedKey, '{}');
  await writePreference(_key, '[]');
}
