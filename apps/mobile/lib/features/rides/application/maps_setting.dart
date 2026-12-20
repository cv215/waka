import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/app_variant.dart';
import '../../../core/presentation/preference_store.dart';

/// Founder, 20 December 2026 (« Bouton dans l'admin », « mais pas que le basculement sur le passager hein chauffeur compris
/// aussi »): the map a screen shows, Google or ours (MapLibre with our engine's roads).
enum MapChoice {
  google,
  ouimoon;

  /// One of the two words the server writes, or null: a word this app does not know changes nothing.
  static MapChoice? parse(Object? value) => switch (value) {
    'google' => google,
    'ouimoon' => ouimoon,
    _ => null,
  };
}

/// The server's choice for each public (GET /api/v1/public/maps): no key, no account.
abstract interface class MapsGateway {
  Future<({MapChoice passengers, MapChoice drivers})> maps();
}

/// The last choice this phone knew, in the same small store as the recent places: the map of yesterday when the server
/// does not answer.
class KeptMapChoice {
  const KeptMapChoice();
  static const _key = 'waka_map_choice';
  Future<MapChoice?> read() async => MapChoice.parse(await readPreference(_key));
  Future<void> write(MapChoice choice) => writePreference(_key, choice.name);
}

/// Nothing kept and nothing asked: the map before the app has started (tests, a screen built alone).
class _NothingKept extends KeptMapChoice {
  const _NothingKept();
  @override
  Future<MapChoice?> read() async => null;
  @override
  Future<void> write(MapChoice choice) async {}
}

class _NoServer implements MapsGateway {
  const _NoServer();
  @override
  Future<({MapChoice passengers, MapChoice drivers})> maps() => Future.error(StateError('no server'));
}

/// The map this app shows: its public's choice (passengers, or drivers for the driver app), asked at most once a minute;
/// without an answer, the last choice this phone knew, or Google the first time. A ride under way keeps the map it
/// started on until it ends (spec, point 4): the lines it received were drawn for that map.
class MapsSetting extends ChangeNotifier {
  MapsSetting(this._gateway, {DateTime Function()? now, KeptMapChoice? kept})
      : _now = now ?? DateTime.now,
        _kept = kept ?? const KeptMapChoice();
  final MapsGateway _gateway;
  final DateTime Function() _now;
  final KeptMapChoice _kept;
  MapChoice? _latest, _held;
  bool _keptRead = false;
  DateTime? _askedAt;
  Future<void>? _asking;
  final Set<String> _rides = {};

  /// What the screens draw, and what every call that brings back a line or places announces (X-Ouimoon-Carte).
  MapChoice get shown => _held ?? _latest ?? MapChoice.google;

  /// At most one question a minute; [force] asks anyway. Never throws: without an answer the shown map stays.
  Future<void> refresh({bool force = false}) {
    final asking = _asking;
    if (asking != null) return asking;
    final at = _askedAt, now = _now();
    if (!force && at != null && now.difference(at) < const Duration(minutes: 1)) return Future.value();
    _askedAt = now;
    return _asking = _ask().whenComplete(() => _asking = null);
  }

  Future<void> _ask() async {
    if (!_keptRead) {
      _keptRead = true;
      try {
        final kept = await _kept.read();
        if (_latest == null && kept != null) _set(kept);
      } on Object {
        // Nothing kept: Google until the server answers.
      }
    }
    try {
      final maps = await _gateway.maps().timeout(const Duration(seconds: 3));
      final choice = appVariant.rides ? maps.passengers : maps.drivers;
      _set(choice);
      await _kept.write(choice);
    } on Object {
      // No answer, or one that cannot be read: the map shown stays.
    }
  }

  void _set(MapChoice choice) {
    final before = shown;
    _latest = choice;
    if (shown != before) notifyListeners();
  }

  /// A ride accepted or found again keeps the map shown now until [release].
  void holdForRide(String rideId) {
    if (_rides.isEmpty) _held = shown;
    _rides.add(rideId);
  }

  /// The ride ended or was cancelled: once no ride is held, the latest choice comes.
  void release(String rideId) {
    if (!_rides.remove(rideId) || _rides.isNotEmpty) return;
    final before = shown;
    _held = null;
    if (shown != before) notifyListeners();
  }

  /// Every ride under way that a screen follows, as the server last answered: the new ones are held, the ended ones let go.
  void underWay(Set<String> rideIds) {
    for (final id in _rides.difference(rideIds).toList()) {
      release(id);
    }
    for (final id in rideIds) {
      holdForRide(id);
    }
  }
}

/// The app's one setting: main() gives it the server; before that (tests, a screen built alone) it shows Google.
MapsSetting mapsSetting = MapsSetting(const _NoServer(), kept: const _NothingKept());
