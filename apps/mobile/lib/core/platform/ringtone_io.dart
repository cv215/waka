import 'package:flutter/services.dart';

/// The five melodies are made by the browser: in the Android app the sound heard is the notification's.
const ringtonesPlay = false;

/// Nothing to open outside a browser.
void prepareRingtone() {}

/// Outside a browser, whatever the ringtone chosen (the five melodies are made by the browser): the system alert sound,
/// which Android does not play, and a vibration. On the Android app the sound heard is the notification's.
void playRingtone(int index) {
  try {
    SystemSound.play(SystemSoundType.alert);
    HapticFeedback.vibrate();
  } on Object {
    // No sound possible here: the remaining time on the screen and the notification stay.
  }
}
