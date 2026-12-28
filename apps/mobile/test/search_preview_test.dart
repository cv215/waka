import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/rides/application/maps_setting.dart';
import 'package:waka_mobile/features/rides/data/search_preview.dart';
import 'package:waka_mobile/features/rides/data/search_preview_store_stub.dart'
    if (dart.library.js_interop) 'package:waka_mobile/features/rides/data/search_preview_store_web.dart'
    as store;

const _here = RidePoint(3.864578, 11.515667);
const _there = RidePoint(3.892355, 11.511543);
const _line = [_here, RidePoint(3.871771, 11.514734), _there];
const _map = MapChoice.ouimoon;
const _preview = SearchPreview(
  origin: _here,
  destination: _there,
  originLabel: 'Hilton Yaoundé',
  destinationLabel: 'Carrefour Bastos',
  mode: 'shared',
  totalXaf: 950,
  people: 2,
  route: _line,
  map: _map,
);

RideSearchView _search({String id = 'search-1', String state = 'searching', int seconds = 90}) =>
    RideSearchView(id, state, DateTime.now().toUtc().add(Duration(seconds: seconds)), false, null);

void main() {
  tearDown(SearchPreview.clear);

  test('la même recherche récupère ses points, ses libellés, son prix et son tracé', () {
    final search = _search();
    _preview.save(search);
    final kept = SearchPreview.restore(search, _map)!;
    expect(kept.origin, _here);
    expect(kept.destination, _there);
    expect(kept.originLabel, _preview.originLabel);
    expect(kept.destinationLabel, _preview.destinationLabel);
    expect(kept.route, _line);
    expect(kept.mode, 'shared');
    expect(kept.totalXaf, 950);
    expect(kept.people, 2);
    expect(kept.map, _map);
    SearchPreview.clear();
    expect(SearchPreview.restore(search, _map), isNull);
  });

  test('un seul aperçu, même sans tracé, et aucune restauration pour un autre identifiant', () {
    final first = _search(), second = _search(id: 'search-2');
    _preview.save(first);
    const vip = SearchPreview(
      origin: _there,
      destination: _here,
      originLabel: '',
      destinationLabel: '',
      mode: 'vip',
      totalXaf: 2400,
      people: 1,
      route: null,
      map: _map,
    );
    vip.save(second);
    final kept = SearchPreview.restore(second, _map)!;
    expect(kept.mode, 'vip');
    expect(kept.route, isNull);
    expect(SearchPreview.restore(first, _map), isNull);
    expect(store.read(), isNull);
  });

  test('les noms et la route ne passent jamais sur un autre fond de carte', () {
    final search = _search();
    _preview.save(search);
    expect(SearchPreview.restore(search, MapChoice.google), isNull);
    expect(store.read(), isNull);
  });

  test('une recherche terminée ou périmée ne laisse aucun aperçu', () {
    for (final stopped in [
      _search(state: 'matched'),
      _search(state: 'cancelled'),
      _search(state: 'expired'),
      _search(seconds: -1),
    ]) {
      _preview.save(_search());
      expect(SearchPreview.restore(stopped, _map), isNull);
      expect(store.read(), isNull);
      _preview.save(stopped);
      expect(store.read(), isNull);
    }
  });

  test('le rechargement ne prolonge ni les deux minutes ni la durée serveur', () {
    final search = _search(seconds: 600);
    _preview.save(search);
    final data = jsonDecode(store.read()!) as Map<String, dynamic>;
    final limit = DateTime.now().add(const Duration(minutes: 2)).millisecondsSinceEpoch;
    expect(data['until'], lessThanOrEqualTo(limit));
    expect(SearchPreview.restore(search, _map), isNotNull);
    expect(jsonDecode(store.read()!)['until'], data['until']);
    data['until'] = DateTime.now().millisecondsSinceEpoch - 1;
    store.write(jsonEncode(data));
    expect(SearchPreview.restore(search, _map), isNull);
    expect(store.read(), isNull);
  });

  test('un stockage illisible ou des valeurs incohérentes ne bloquent pas le suivi', () {
    final search = _search();
    _preview.save(search);
    final data = jsonDecode(store.read()!) as Map<String, dynamic>;
    for (final raw in [
      '{',
      jsonEncode({...data, 'mode': 'wrong'}),
      jsonEncode({...data, 'totalXaf': -5}),
      jsonEncode({...data, 'people': 0}),
      jsonEncode({
        ...data,
        'route': [1, 2],
      }),
      jsonEncode({
        ...data,
        'origin': {'latitude': 400, 'longitude': 1},
      }),
    ]) {
      store.write(raw);
      expect(SearchPreview.restore(search, _map), isNull);
      expect(store.read(), isNull);
    }
  });
}
