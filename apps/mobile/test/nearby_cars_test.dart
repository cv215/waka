import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/data/login_gateways.dart';
import 'package:waka_mobile/features/identity/data/login_models.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/identity/data/vehicle_photo_models.dart';
import 'package:waka_mobile/features/rides/presentation/city_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/nearby_cars.dart';

const _point = RidePoint(3.876, 11.52);

class _Cars implements NearbyCarsGateway {
  final calls = <String>[];
  final replies = <Completer<List<RidePoint>>>[];

  @override
  Future<List<RidePoint>> nearbyCars(LoginSession session, String client, String reference, {required bool searching}) {
    calls.add('$reference/$searching');
    final pending = Completer<List<RidePoint>>();
    replies.add(pending);
    return pending.future;
  }
}

void main() {
  test('only anonymous rounded cells can become car symbols', () {
    final point = {'latitude': 3.876, 'longitude': 11.52};
    expect(parseNearbyCars([point, point]), [_point]);
    for (final bad in [
      [{...point, 'driverId': 'example'}],
      [{...point, 'latitude': 3.876182}],
      List.filled(11, point),
    ]) {
      expect(() => parseNearbyCars(bad), throwsA(isA<PhotoProblem>()));
    }
    final cars = mapLibrePeople(const [], const [], nearbyCars: const [_point])['features'] as List;
    expect(cars, hasLength(1));
    expect(cars.single['properties']['image'], 'voiture-proche');
    expect(cars.single['geometry']['coordinates'], [11.52, 3.876]);
    expect(mapLibrePeople(const [], const [])['features'], isEmpty);
  });

  testWidgets('a quote, its search and the assigned driver have separate lifetimes', (tester) async {
    final gateway = _Cars();
    final end = DateTime.now().add(const Duration(minutes: 2));
    final session = LoginSession('session', 'account', 'test', end, end);
    final map = Builder(builder: (context) => Text('${NearbyCarsLayer.of(context).length}', textDirection: TextDirection.ltr));
    Widget show(String? ref) => NearbyCarsLayer(
      request: ref == null ? null : (
        gateway: gateway, session: session, client: 'client', reference: ref,
        searching: ref == 'search', expiresAt: end,
      ),
      child: map,
    );
    await tester.pumpWidget(show('quote'));
    expect(gateway.calls, ['quote/false']);
    await tester.pumpWidget(show('search'));
    gateway.replies.first.complete([_point]);
    await tester.pump();
    expect(find.text('0'), findsOneWidget);
    gateway.replies[1].complete([_point]);
    await tester.pump();
    await tester.pump();
    expect(find.text('1'), findsOneWidget);
    await tester.pump(const Duration(seconds: 20));
    expect(gateway.calls, ['quote/false', 'search/true', 'search/true']);
    await tester.pumpWidget(show(null));
    expect(find.text('0'), findsOneWidget);
    gateway.replies.last.complete([_point]);
    await tester.pump(const Duration(seconds: 30));
    expect(find.text('0'), findsOneWidget);
    expect(gateway.calls, hasLength(3));
  });
}
