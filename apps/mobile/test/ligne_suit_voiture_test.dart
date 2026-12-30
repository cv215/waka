import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/rides/presentation/driver_ride_page.dart';
import 'package:waka_mobile/features/rides/presentation/way_left.dart';

/// Founder, 19 December 2026: « il faut que la route prise par le chauffeur pour arriver à destination se mette à jour
/// en fonction de celle du chauffeur pour un meilleur suivi ».
void main() {
  const road = [RidePoint(3.8600, 11.5000), RidePoint(3.8650, 11.5000), RidePoint(3.8700, 11.5000), RidePoint(3.8700, 11.5050)];

  test('la ligne part de la voiture : la partie déjà roulée disparaît, et elle ne revient pas', () {
    final way = WayLeft(road);
    final car = const RidePoint(3.8660, 11.5001);
    final ahead = roadAhead(way, car);
    expect(ahead.first, car);
    expect(ahead, isNot(contains(road.first)));
    expect(ahead, isNot(contains(road[1])));
    expect(ahead.last, road.last);
    final later = roadAhead(way, const RidePoint(3.8700, 11.5020));
    expect(later, isNot(contains(road[2])), reason: 'past the corner, the street behind is gone too');
  });

  test('voiture sortie de la route ou position inconnue : toute la route reste, le serveur en dessine une nouvelle', () {
    expect(roadAhead(WayLeft(road), const RidePoint(3.8800, 11.5200)), road);
    expect(roadAhead(WayLeft(road), null), road);
  });
}
