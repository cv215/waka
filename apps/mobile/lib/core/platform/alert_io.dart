import 'package:flutter/services.dart';

/// A new ride for the driver (founder, 15 December 2026: « Son, vibration et carte fixe »): the phone's alert sound and a
/// vibration. True when something was asked of the phone.
/// Nothing to open outside a browser.
void prepareNewRideAlert() {}

bool newRideAlert() {
  try {
    SystemSound.play(SystemSoundType.alert);
    HapticFeedback.vibrate();
    return true;
  } on Object {
    return false;
  }
}
