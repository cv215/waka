import 'package:flutter_test/flutter_test.dart';
import 'package:waka_mobile/features/identity/data/profile_models.dart';

/// Founder, 12 December 2026: « rends le choix vraiment libre ne restreint pas sauf aux gros mots »; numbers, e-mail
/// addresses and links stay out (form answer « Libre sauf numéros »). Swear words are refused by the server.
void main() {
  test('the choice is free: digits, signs and emojis', () {
    for (final name in ['Franck', 'Franck237', 'Paul_Etoa', 'Boss 😎', 'Le Grand Tonton du Mfoundi', 'Dr. Ngo']) {
      expect(normalizeNickname(name), name, reason: name);
    }
    expect(normalizeNickname('  Ma’a   Ngo '), 'Ma’a Ngo');
    expect(normalizeNickname('👨\u200D👩\u200D👧'), '👨\u200D👩\u200D👧', reason: 'an emoji sequence keeps its joiners');
  });

  test('a phone number, an e-mail address, a link or hidden characters are refused', () {
    for (final refused in ['', '   ', '699000000', '6 99 00 00', 'paul@mail', 'paul\uFF20mail', 'www.ouimoon', 'wa.me/2376',
        'paul.com', 'https://x', 'x' * 31, 'Paul\u202E', 'Pa\u200Bul', 'waka.dev', 'a\u200D.com', '\u2460\u2461\u2462\u2463\u2464\u2465', '\u3164', 'a\u0301\u0302\u0303\u0304']) {
      expect(normalizeNickname(refused), isNull, reason: refused);
    }
  });
}
