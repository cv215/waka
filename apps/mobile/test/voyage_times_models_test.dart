import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/config/local_api_configuration.dart';
import 'package:waka_mobile/features/identity/data/login_client.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_live_models.dart';
import 'package:waka_mobile/features/identity/data/voyage_models.dart';

// Founder, 22 December 2026 (« l'heure d'arrivée devrait être calculée par l'app directement »): the places of the list, the
// times calculated by the server, and the stopovers on the road (K78).

const _voyageId = '7d3c1a52-9f0e-4b8a-a1c2-3e4f5a6b7c8d';

Map<String, Object?> view({Object? times, bool withTimes = false}) => {
  'voyageId': _voyageId,
  'category': 'taxi',
  'seats': 4,
  'state': 'published',
  'stops': [
    {'place': 'Yaoundé', 'plannedAt': '2026-12-23T06:00:00Z'},
    {'place': 'Edéa, gare routière', 'plannedAt': '2026-12-23T07:40:00Z'},
    {'place': 'Douala', 'plannedAt': '2026-12-23T08:50:00Z'},
  ],
  'prices': {'0-1': 3000, '0-2': 6000, '1-2': 3000},
  'availableSeats': {'0-1': 4, '0-2': 4, '1-2': 4},
  'createdAt': '2026-12-22T10:00:00Z',
  'idempotentReplay': false,
  'driverFirstName': 'Paul',
  'vehicle': 'Toyota Hiace',
  if (withTimes) 'times': times,
};

const _times = [
  {'arrivesAt': '2026-12-23T06:00:00Z', 'waitMinutes': 0},
  {'arrivesAt': '2026-12-23T07:10:00Z', 'waitMinutes': 30},
  {'arrivesAt': '2026-12-23T08:50:00Z', 'waitMinutes': 0},
];

Map<String, Object?> live({bool withTimings = true}) => {
  'voyageId': _voyageId,
  'fromIndex': 0,
  'toIndex': 2,
  'stops': view()['stops'],
  'departedAt': '2026-12-23T06:05:00Z',
  'endedAt': null,
  'reachedIndex': 0,
  'position': null,
  'positionAt': null,
  'stillSince': null,
  'pausedSeconds': 0,
  'serverTime': '2026-12-23T07:30:00Z',
  if (withTimings)
    'timings': [
      {'arrivesAt': '2026-12-23T06:00:00Z', 'leavesAt': '2026-12-23T06:00:00Z', 'waitMinutes': 0, 'arrivedAt': null,
        'leftAt': '2026-12-23T06:05:00Z', 'expectedArrival': '2026-12-23T06:00:00Z', 'expectedLeave': '2026-12-23T06:05:00Z'},
      {'arrivesAt': '2026-12-23T07:10:00Z', 'leavesAt': '2026-12-23T07:40:00Z', 'waitMinutes': 30, 'arrivedAt': '2026-12-23T07:30:00Z',
        'leftAt': null, 'expectedArrival': '2026-12-23T07:30:00Z', 'expectedLeave': '2026-12-23T08:00:00Z'},
      {'arrivesAt': '2026-12-23T08:50:00Z', 'leavesAt': '2026-12-23T08:50:00Z', 'waitMinutes': 0, 'arrivedAt': null, 'leftAt': null,
        'expectedArrival': '2026-12-23T09:10:00Z', 'expectedLeave': '2026-12-23T09:10:00Z'},
    ],
};

LoginSession session() => LoginSession(randomLoginId(), randomLoginId(), base64Url.encode(List.filled(32, 6)).replaceAll('=', ''),
    DateTime.now().toUtc().add(const Duration(hours: 1)), DateTime.now().toUtc().add(const Duration(minutes: 10)));

void main() {
  group('les modèles', () {
    test('un voyage sans heures se lit comme avant', () {
      final parsed = VoyageView.parse(jsonDecode(jsonEncode(view())));
      expect(parsed.times, isNull);
      expect(parsed.stops[1].place, 'Edéa, gare routière');
    });

    test('un voyage avec ses heures calculées les garde, une par arrêt', () {
      final parsed = VoyageView.parse(jsonDecode(jsonEncode(view(withTimes: true, times: _times))));
      expect(parsed.times!.map((t) => (t.arrivesAt, t.waitMinutes)),
          [(DateTime.utc(2026, 12, 23, 6), 0), (DateTime.utc(2026, 12, 23, 7, 10), 30), (DateTime.utc(2026, 12, 23, 8, 50), 0)]);
      for (final wrong in [
        _times.sublist(1),
        [..._times.sublist(0, 2), {'arrivesAt': '2026-12-23T08:50:00Z', 'waitMinutes': 20}],
        [..._times.sublist(0, 2), {'arrivesAt': '2026-12-23T08:50:00Z'}],
        'heures',
      ]) {
        expect(() => VoyageView.parse(jsonDecode(jsonEncode(view(withTimes: true, times: wrong)))),
            throwsA(isA<PhotoProblem>().having((p) => p.failure, 'failure', PhotoFailure.invalidResponse)), reason: '$wrong');
      }
    });

    test('un champ inconnu reste refusé', () {
      expect(() => VoyageView.parse({...view(), 'x': 1}), throwsA(isA<PhotoProblem>()));
    });

    test('les heures en route se lisent', () {
      final parsed = VoyageLive.parse(jsonDecode(jsonEncode(live())));
      expect(parsed.timings, hasLength(3));
      expect(parsed.timings[1].waitMinutes, 30);
      expect(parsed.timings[1].arrivedAt, DateTime.utc(2026, 12, 23, 7, 30));
      expect(parsed.timings[1].leftAt, isNull);
      expect(parsed.timings[1].expectedLeave, DateTime.utc(2026, 12, 23, 8));
      expect(parsed.timings[2].expectedArrival, DateTime.utc(2026, 12, 23, 9, 10));
      expect(parsed.timings[2].arrivesAt, DateTime.utc(2026, 12, 23, 8, 50));
      final short = jsonDecode(jsonEncode(live())) as Map<String, dynamic>;
      (short['timings'] as List).removeLast();
      expect(() => VoyageLive.parse(short), throwsA(isA<PhotoProblem>()), reason: 'one per stop');
    });

    test('un serveur d’avant, sans heures en route, se suit comme avant', () {
      expect(VoyageLive.parse(jsonDecode(jsonEncode(live(withTimings: false)))).timings, isEmpty);
    });

    test('un lieu de la liste : une ville sans « près de », un village avec', () {
      final places = VoyagePlace.parseList({
        'places': [
          {'id': 'osmn331136682', 'name': 'Yaoundé', 'region': 'Centre'},
          {'id': 'osmn9', 'name': 'Nkolbisson', 'region': 'Centre', 'near': 'Yaoundé'},
        ],
      });
      expect(places.map((p) => (p.id, p.name, p.region, p.near)),
          [('osmn331136682', 'Yaoundé', 'Centre', null), ('osmn9', 'Nkolbisson', 'Centre', 'Yaoundé')]);
      for (final wrong in [
        {'places': [{'id': 'a b', 'name': 'Yaoundé', 'region': 'Centre'}]},
        {'places': [{'id': 'osmn1', 'name': '', 'region': 'Centre'}]},
        {'places': [{'id': 'osmn1', 'name': 'Yaoundé', 'region': 'Centre', 'x': 1}]},
        {'places': List.filled(11, {'id': 'osmn1', 'name': 'Yaoundé', 'region': 'Centre'})},
        [],
      ]) {
        expect(() => VoyagePlace.parseList(wrong), throwsA(isA<PhotoProblem>()), reason: '$wrong');
      }
    });

    test('un choix d’arrêt n’envoie que le lieu, la précision et la durée, jamais une heure', () {
      const edea = VoyagePlace('osmn331133522', 'Edéa', 'Littoral');
      expect(const StopChoice(edea, ' gare routière ', 30).toJson(), {'placeId': 'osmn331133522', 'detail': 'gare routière', 'waitMinutes': 30});
      expect(const StopChoice(edea, '  ', 0).toJson(), {'placeId': 'osmn331133522', 'waitMinutes': 0});
      expect(stopoverMinutes, [15, 30, 45, 60, 90, 120]);
    });
  });

  group('les appels', () {
    late HttpServer http;
    late LoginClient client;
    late List<(String, String, Object?)> seen;
    late FutureOr<void> Function(HttpRequest request, Object? body) answer;

    setUp(() async {
      final overrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = overrides);
      seen = [];
      http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      http.listen((request) async {
        final text = await utf8.decodeStream(request);
        final body = text.isEmpty ? null : jsonDecode(text);
        seen.add((request.method, request.uri.toString(), body));
        await answer(request, body);
        await request.response.close();
      });
      client = LoginClient(LocalApiConfiguration.parse(environment: 'dev', baseUrl: 'http://127.0.0.1:${http.port}', releaseMode: false));
      addTearDown(client.dispose);
    });

    void reply(HttpRequest request, int status, Object body, {String type = 'application/json'}) {
      request.response
        ..statusCode = status
        // Dart writes Latin-1 unless told otherwise; the server writes UTF-8 (« Edéa »).
        ..headers.contentType = ContentType.parse('$type; charset=utf-8')
        ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
        ..write(jsonEncode(body));
    }

    test('les listes de voyages demandent les heures', () async {
      answer = (r, _) => reply(r, 200, [view(withTimes: true, times: _times)]);
      expect((await client.upcomingVoyages(session(), randomLoginId())).single.times, hasLength(3));
      expect((await client.myVoyages(session(), randomLoginId())).single.times, hasLength(3));
      expect(seen.map((s) => (s.$1, s.$2)), [('GET', '/api/v1/voyages?heures=1'), ('GET', '/api/v1/driver/voyages?heures=1')]);
    });

    test('chercher un lieu, calculer, publier : les lieux et les durées, jamais une heure sauf le départ', () async {
      const yaounde = VoyagePlace('osmn331136682', 'Yaoundé', 'Centre'), douala = VoyagePlace('osmn732125487', 'Douala', 'Littoral');
      final stops = [const StopChoice(yaounde, '', 0), const StopChoice(douala, 'Akwa', 0)];
      final departure = DateTime.utc(2026, 12, 23, 6);
      answer = (r, _) => switch (r.uri.path) {
        '/api/v1/voyage-places/search' => reply(r, 200, {'places': [{'id': 'osmn331136682', 'name': 'Yaoundé', 'region': 'Centre'}]}),
        '/api/v1/voyage-times' => reply(r, 200, {'stops': [
          {'place': 'Yaoundé', 'arrivesAt': '2026-12-23T06:00:00Z', 'leavesAt': '2026-12-23T06:00:00Z', 'waitMinutes': 0},
          {'place': 'Douala, Akwa', 'arrivesAt': '2026-12-23T10:00:00Z', 'leavesAt': '2026-12-23T10:00:00Z', 'waitMinutes': 0},
        ]}),
        _ => reply(r, 201, view(withTimes: true, times: _times)),
      };
      expect((await client.voyagePlaces(session(), randomLoginId(), ' Yaou ')).single.name, 'Yaoundé');
      expect(await client.voyagePlaces(session(), randomLoginId(), 'Y'), isEmpty, reason: 'too short: nothing asked');
      final planned = await client.voyageTimes(session(), randomLoginId(), departure, stops, 1, 0);
      expect(planned.map((p) => (p.place, p.arrivesAt, p.leavesAt, p.waitMinutes)),
          [('Yaoundé', departure, departure, 0), ('Douala, Akwa', DateTime.utc(2026, 12, 23, 10), DateTime.utc(2026, 12, 23, 10), 0)]);
      final published = await client.publishPlannedVoyage(session(), randomLoginId(), randomLoginId(), departure, stops, 4,
          {'0-1': 6000}, 0, 0);
      expect(published.times, hasLength(3));
      // Lists, not records: a record compares its maps by identity.
      expect([for (final s in seen) [s.$1, s.$2, s.$3]], [
        ['POST', '/api/v1/voyage-places/search', {'query': 'Yaou'}],
        ['POST', '/api/v1/voyage-times', {'departureAt': '2026-12-23T06:00:00Z', 'stops': [
          {'placeId': 'osmn331136682', 'waitMinutes': 0}, {'placeId': 'osmn732125487', 'detail': 'Akwa', 'waitMinutes': 0}],
          'shortBreaks': 1, 'mealBreaks': 0}],
        ['POST', '/api/v1/voyages', {'departureAt': '2026-12-23T06:00:00Z', 'stops': [
          {'placeId': 'osmn331136682', 'waitMinutes': 0}, {'placeId': 'osmn732125487', 'detail': 'Akwa', 'waitMinutes': 0}],
          'seats': 4, 'prices': {'0-1': 6000}}],
      ]);
    });

    test('les escales en route', () async {
      answer = (r, _) => reply(r, 200, live());
      expect((await client.voyageStopArrived(session(), randomLoginId(), _voyageId, 1)).timings[1].waitMinutes, 30);
      await client.voyageStopLeft(session(), randomLoginId(), _voyageId, 1);
      expect(seen.map((s) => (s.$1, s.$2)),
          [('POST', '/api/v1/voyages/$_voyageId/stops/1/arrival'), ('POST', '/api/v1/voyages/$_voyageId/stops/1/departure')]);
      await expectLater(client.voyageStopLeft(session(), randomLoginId(), _voyageId, 0), throwsA(isA<PhotoProblem>()));
      expect(seen, hasLength(2), reason: 'the departure is not a stopover: nothing asked');
    });

    test('les refus nouveaux se disent', () async {
      const yaounde = VoyagePlace('osmn331136682', 'Yaoundé', 'Centre'), douala = VoyagePlace('osmn732125487', 'Douala', 'Littoral');
      final stops = [const StopChoice(yaounde, '', 0), const StopChoice(douala, '', 0)];
      for (final (status, code, failure) in [
        (503, 'ROUTE_UNAVAILABLE', PhotoFailure.routeUnavailable),
        (400, 'UNKNOWN_PLACE', PhotoFailure.unknownPlace),
        (422, 'NO_ROAD', PhotoFailure.noRoute),
        (429, 'RATE_LIMITED', PhotoFailure.tooManyAttempts),
      ]) {
        answer = (r, _) => reply(r, status, {'status': status, 'code': code}, type: 'application/problem+json');
        await expectLater(client.voyageTimes(session(), randomLoginId(), DateTime.utc(2026, 12, 23, 6), stops, 0, 0),
            throwsA(isA<PhotoProblem>().having((p) => p.failure, 'failure', failure)), reason: code);
      }
    });

    // Final review, 22 December 2026: a ride in town whose road cannot be read keeps « momentanément indisponible » and
    // its « Réessayer »; only the voyages say why.
    test('une course en ville sans route reste « indisponible »', () async {
      answer = (r, _) => reply(r, 503, {'status': 503, 'code': 'ROUTE_UNAVAILABLE'}, type: 'application/problem+json');
      await expectLater(client.quoteRide(session(), randomLoginId(), randomLoginId(), 'shared', 1, const RidePoint(3.87, 11.52),
          const RidePoint(3.86, 11.5)), throwsA(isA<PhotoProblem>().having((p) => p.failure, 'failure', PhotoFailure.unavailable)));
    });
  });
}
