import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/rides/presentation/driver_ride_page.dart';

/// Founder, 19 December 2026: the driver's voice says only the time left before the next client or the client's
/// destination: never a distance, never a turn.
void main() {
  test('le temps restant se dit au départ, puis à 10, 5, 2 et 1 minute', () {
    expect(minutesToSay(lastSaid: null, minutes: 14), 14);
    expect(minutesToSay(lastSaid: 14, minutes: 12), isNull);
    expect(minutesToSay(lastSaid: 14, minutes: 10), 10);
    expect(minutesToSay(lastSaid: 10, minutes: 9), isNull);
    expect(minutesToSay(lastSaid: 10, minutes: 5), 5);
    expect(minutesToSay(lastSaid: 5, minutes: 2), 2);
    expect(minutesToSay(lastSaid: 2, minutes: 1), 1);
    expect(minutesToSay(lastSaid: 1, minutes: 1), isNull);
    // Just said a minute above a mark: not said again at once.
    expect(minutesToSay(lastSaid: 11, minutes: 10), isNull);
    expect(minutesToSay(lastSaid: 11, minutes: 5), 5);
    expect(minutesToSay(lastSaid: 6, minutes: 5), isNull);
    expect(minutesToSay(lastSaid: 6, minutes: 2), 2);
  });

  test('la phrase parle de temps, jamais de mètres ni de virages', () {
    final pickup = timeLeftSentence(pickup: true, who: 'Aline', minutes: 5);
    final dropOff = timeLeftSentence(pickup: false, who: 'Aline', minutes: 1);
    expect(pickup, 'Aline dans 5 minutes.');
    expect(dropOff, 'Arrivée dans moins d’une minute.');
    for (final s in [pickup, dropOff]) {
      expect(s, isNot(matches(RegExp(r'mètre|tourne|gauche|droite|km'))));
    }
  });

  test('le détour pour déposer le client : aucun, léger, moyen ou grand', () {
    expect(detourOf(0), Detour.none);
    expect(detourOf(120), Detour.slight);
    expect(detourOf(300), Detour.medium);
    expect(detourOf(900), Detour.long);
  });
}
