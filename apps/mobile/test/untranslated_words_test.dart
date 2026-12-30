import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Review of 28 December 2026: « 3 personnes » stayed French in the English app, because the sentence was built around the
/// number instead of being asked from the dictionary.
void main() {
  test('no French word is glued to a number outside the dictionary', () {
    final glued = RegExp(r"'(?:\$\w+|\$\{[^']*\}) (?:personne|place|course|voyage|trajet|client|jour|heure|minute|chauffeur)\w*(?:\(s\))?'");
    final found = [
      for (final file in Directory('lib').listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.dart'))
          for (final (i, line) in file.readAsLinesSync().indexed)
            if (glued.hasMatch(line)) '${file.path}:${i + 1} ${glued.firstMatch(line)!.group(0)}',
    ];
    expect(found, isEmpty);
  });
}
