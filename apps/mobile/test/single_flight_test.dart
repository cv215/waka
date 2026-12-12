import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/net/single_flight.dart';

void main() {
  test('un rafraîchissement à la fois : les tours venus pendant l’attente donnent un seul nouvel envoi, juste après', () async {
    final flight = SingleFlight();
    final slow = Completer<void>();
    var started = 0;
    expect(flight.run(() { started++; return slow.future; }), isNotNull);
    expect(flight.running, isTrue);
    // Two ticks while the first answer is still on its way: nothing more is sent now.
    expect(flight.run(() async => started++), isNull);
    expect(flight.run(() async => started++), isNull);
    expect(started, 1);
    slow.complete();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    // Then one refresh at once, not two.
    expect(started, 2);
    expect(flight.running, isFalse);
  });

  test('arrêté : le rafraîchissement en attente n’est plus envoyé', () async {
    final flight = SingleFlight();
    final slow = Completer<void>();
    var started = 0;
    flight.run(() { started++; return slow.future; });
    flight.run(() async => started++);
    flight.cancel();
    slow.complete();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(started, 1);
  });

  test('après un échec, même levé avant toute attente, le rafraîchissement suivant repart', () async {
    final flight = SingleFlight();
    await expectLater(flight.run(() async => throw StateError('réseau')), throwsStateError);
    expect(flight.running, isFalse);
    await expectLater(flight.run(() => throw StateError('tout de suite')), throwsStateError);
    expect(flight.running, isFalse);
    var ran = false;
    await flight.run(() async => ran = true);
    expect(ran, isTrue);
  });
}
