import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Android 8 and later cut every icon to the phone's own shape. Without an adaptive icon they shrink the picture inside a
/// coloured disc instead: the driver app showed a black square in a white circle (seen on a virtual phone, 26 December 2026).
void main() {
  for (final app in ['main', 'driver']) {
    test('icône Android de « $app » : elle remplit la forme du téléphone, et le logo reste dans la zone visible', () {
      const root = 'android/app/src';
      final icon = File('$root/$app/res/drawable-v26/waka_launcher.xml');
      expect(icon.existsSync(), isTrue, reason: 'adaptive icon');
      final text = icon.readAsStringSync();
      expect(text, contains('<adaptive-icon'));
      expect(text, contains('<background'));
      expect(text, contains('@drawable/waka_launcher_mark'));
      final mark = File('$root/$app/res/drawable/waka_launcher_mark.xml').readAsStringSync();
      final scale = double.parse(RegExp(r'android:scaleX="([\d.]+)"').firstMatch(mark)!.group(1)!);
      // The mark is 77.4 wide out of 108: a phone always shows the middle circle of 66.
      expect(77.4 * scale, lessThanOrEqualTo(66));
      expect(77.4 * scale, greaterThan(50), reason: 'large enough to be recognised');
    });
  }
}
