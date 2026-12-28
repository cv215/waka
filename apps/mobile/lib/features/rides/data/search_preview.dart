import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;

import '../../identity/data/ride_models.dart';
import '../application/maps_setting.dart';
import 'search_preview_store_stub.dart' if (dart.library.js_interop) 'search_preview_store_web.dart' as store;

/// One tab's display while waiting for a driver. Never a quote, a payment or
/// evidence of a search: only the authenticated server response can reopen it.
class SearchPreview {
  const SearchPreview({
    required this.origin,
    required this.destination,
    required this.originLabel,
    required this.destinationLabel,
    required this.mode,
    required this.totalXaf,
    required this.people,
    required this.route,
    required this.map,
  });

  final RidePoint origin, destination;
  final String originLabel, destinationLabel, mode;
  final int totalXaf, people;
  final List<RidePoint>? route;
  final MapChoice map;

  // Same upper bound as the server. A reload must not restart this clock.
  static const _maxAge = Duration(minutes: 2);
  static Timer? _timer;

  static bool _active(RideSearchView search, DateTime now) =>
      search.state == 'searching' && search.searchId.isNotEmpty && search.ride == null && search.expiresAt.isAfter(now);

  static void _expireAfter(Duration remaining) {
    _timer?.cancel();
    if (kIsWeb) _timer = Timer(remaining, clear);
  }

  static void clear() {
    _timer?.cancel();
    _timer = null;
    try {
      store.remove();
    } on Object {
      // Private browsing may deny access, including removal.
    }
  }

  void save(RideSearchView search) {
    clear();
    final now = DateTime.now();
    if (!_active(search, now)) return;
    final limit = now.add(_maxAge);
    final until = search.expiresAt.isBefore(limit) ? search.expiresAt : limit;
    try {
      store.write(
        jsonEncode({
          'id': search.searchId,
          'until': until.millisecondsSinceEpoch,
          'map': map.name,
          'origin': origin.toJson(),
          'destination': destination.toJson(),
          'originLabel': originLabel,
          'destinationLabel': destinationLabel,
          'mode': mode,
          'totalXaf': totalXaf,
          'people': people,
          'route': route?.map((p) => p.toJson()).toList(),
        }),
      );
      _expireAfter(until.difference(now));
    } on Object {
      // A blocked or full store cannot affect the live search.
      clear();
    }
  }

  static SearchPreview? restore(RideSearchView search, MapChoice map) {
    try {
      final now = DateTime.now();
      if (!_active(search, now)) {
        clear();
        return null;
      }
      final raw = store.read();
      if (raw == null) return null;
      if (raw.length > 320000) throw const FormatException();
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final until = DateTime.fromMillisecondsSinceEpoch(data['until'] as int);
      if (data['id'] != search.searchId ||
          data['map'] != map.name ||
          !until.isAfter(now) ||
          until.isAfter(search.expiresAt) ||
          until.isAfter(now.add(_maxAge))) {
        throw const FormatException();
      }
      final originLabel = data['originLabel'] as String;
      final destinationLabel = data['destinationLabel'] as String;
      final mode = data['mode'] as String;
      final price = data['totalXaf'] as int, people = data['people'] as int;
      final line = data['route'] as List?;
      if (originLabel.length > 256 ||
          destinationLabel.length > 256 ||
          !{'shared', 'vip'}.contains(mode) ||
          price < 1 ||
          price > 1000000 ||
          people < 1 ||
          people > cityPeopleMax ||
          (line != null && (line.length < 2 || line.length > 5000))) {
        throw const FormatException();
      }
      final preview = SearchPreview(
        origin: RidePoint.parse(data['origin']),
        destination: RidePoint.parse(data['destination']),
        originLabel: originLabel,
        destinationLabel: destinationLabel,
        mode: mode,
        totalXaf: price,
        people: people,
        route: line == null ? null : List<RidePoint>.unmodifiable(line.map(RidePoint.parse)),
        map: map,
      );
      _expireAfter(until.difference(now));
      return preview;
    } on Object {
      clear();
      return null;
    }
  }
}
