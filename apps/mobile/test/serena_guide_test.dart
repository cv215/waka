import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/core/platform/driver_voice.dart';
import 'package:waka_mobile/features/identity/data/ride_models.dart';
import 'package:waka_mobile/features/rides/data/street_index.dart';

void main() {
  test('Voix du chauffeur, sans bascule vers une voix masculine', () {
    int rank(String name) => driverVoicePriority(name, 'fr-FR', english: false);
    expect(rank('Microsoft Hortense Desktop'), greaterThan(0));
    expect(rank('Amélie'), greaterThan(0));
    expect(rank('Microsoft Henri Online (Natural)'), -1);
    expect(rank('French Male'), -1);
    expect(rank('Thomas'), -1);
    expect(rank('indéterminée'), inInclusiveRange(1, rank('Amélie') - 1), reason: 'le téléphone parle, après une voix reconnue');
    expect(qwenStreet('Tu roules sur Boulevard du 20 Mai.'), 'st1');
    expect(qwenStreet('Tu roules sur Rue inconnue.'), isNull);
  });
  test('Les voix d’Android, nommées par la langue et le pays, annoncent les gains et les alertes', () {
    // Chrome sur Android ne donne ni prénom ni genre : « français France », ou « French France » sur un téléphone en anglais.
    int rank(String name, String language, {bool english = false}) => driverVoicePriority(name, language, english: english);
    expect(rank('français France', 'fr_FR'), greaterThan(0));
    expect(rank('French France', 'fr_FR'), greaterThan(0));
    expect(rank('English United Kingdom', 'en_GB', english: true), greaterThan(0));
    expect(rank('Amélie', 'fr-CA'), greaterThan(rank('français France', 'fr_FR')), reason: 'une voix de femme connue d’abord');
    expect(rank('Thomas', 'fr-FR'), -1, reason: 'jamais une voix d’homme connue');
    expect(rank('English United States', 'en_US'), -1, reason: 'jamais une autre langue');
  });
  test('Changement de rue avant, jamais après la dépose', () {
    const from = RidePoint(3.86, 11.52);
    const bend = RidePoint(3.8606, 11.52);
    const right = RidePoint(3.8606, 11.521);
    const left = RidePoint(3.8606, 11.519);
    final streets = StreetIndex()..read(StreetIndex.area(from),
        '[["A",0,386000,1152000,386060,1152000],["B",0,386060,1151900,386060,1152100],["Hôtel",1,386001,1152002]]');
    expect(streets.near(from), 'Hôtel');
    expect(streets.near(from, driving: true), 'A');
    expect(streets.near(right, driving: true), 'B');
    expect(streets.near(const RidePoint(3.9, 11.52)), isNull);
    final turn = streets.upcoming([from, bend, right], 180);
    expect(turn?.street, 'B');
    expect(turn?.right, isTrue);
    expect(turn?.metres, closeTo(67, 1));
    expect(streets.upcoming([from, bend, left], 180)?.right, isFalse);
    expect(streets.upcoming([from, bend, right], 75), isNull);
    expect(streets.upcoming([from, bend], 180), isNull);
  });
}
