import 'package:flutter/foundation.dart';

import 'preference_store.dart';
import 'waka_theme.dart';

/// The theme in use, for the whole app; dark unless the user chose another one (founder, 10 December 2026: « le mode
/// sombre en mode par défaut partout »).
final ValueNotifier<WakaThemeChoice> wakaThemeChoice = ValueNotifier(WakaThemeChoice.dark);

Future<void> loadThemeChoice() async {
  final name = await readPreference('waka_theme');
  wakaThemeChoice.value = WakaThemeChoice.values.where((c) => c.name == name).firstOrNull ?? WakaThemeChoice.dark;
}

Future<void> chooseTheme(WakaThemeChoice choice) async {
  wakaThemeChoice.value = choice;
  await writePreference('waka_theme', choice.name);
}
