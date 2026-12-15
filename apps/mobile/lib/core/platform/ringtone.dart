// The taxi two minutes away, then there: a ringtone the passenger chose (founder, 15 December 2026: « Sonnerie +
// notification », one among five, in Compte). The notification with the phone's own sound comes from the server.
import 'package:flutter/foundation.dart';

import '../presentation/language_choice.dart';
import '../presentation/preference_store.dart';

export 'ringtone_io.dart' if (dart.library.js_interop) 'ringtone_web.dart';

/// The five ringtones, in the order of the list in Compte; [playRingtone] takes their index.
const ringtoneNames = ['Clochette', 'Carillon', 'Bip bip', 'Marimba', 'Klaxon doux'];

/// The name in the chosen language.
String ringtoneLabel(int index) => switch (index) {
  1 => tr('Carillon'),
  2 => tr('Bip bip'),
  3 => tr('Marimba'),
  4 => tr('Klaxon doux'),
  _ => tr('Clochette'),
};

/// The ringtone in use; the first one unless the passenger chose another.
final ValueNotifier<int> ringtoneChoice = ValueNotifier(0);

const _key = 'ouimoon_arrival_ringtone';

Future<void>? _loading;
bool _chosen = false;

/// Reads the choice kept on this device, once (Compte and the ride both ask for it).
Future<void> loadRingtoneChoice() => _loading ??= _load();

Future<void> _load() async {
  // Kept by its name, not its place in the list: another order of the list later keeps each choice.
  final index = ringtoneNames.indexOf(await readPreference(_key) ?? '');
  // A choice made meanwhile wins over the kept one.
  if (index >= 0 && !_chosen) ringtoneChoice.value = index;
}

/// Chosen in Compte, kept on this device.
Future<void> chooseRingtone(int index) async {
  if (index < 0 || index >= ringtoneNames.length) return;
  _chosen = true;
  ringtoneChoice.value = index;
  await writePreference(_key, ringtoneNames[index]);
}

/// Tests read the kept choice again, as when the app opens.
@visibleForTesting
void forgetRingtoneForTests() {
  _loading = null;
  _chosen = false;
  ringtoneChoice.value = 0;
}
