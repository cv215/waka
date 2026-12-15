import 'dart:js_interop';

import 'package:web/web.dart' as web;

web.AudioContext? _audio;

/// A new ride for the driver (founder, 15 December 2026: « Son, vibration et carte fixe »): two rising notes heard twice,
/// made by the browser itself (no sound file to load), and a double vibration where the phone allows it (Chrome on
/// Android; Safari on iPhone does not vibrate). The browser plays sound only after a first touch on the page: the driver
/// has always touched « En ligne » before a ride can come. True when the sound was started.
bool newRideAlert() {
  var sounded = false;
  try {
    final audio = _audio ??= web.AudioContext();
    if (audio.state == 'suspended') audio.resume();
    final start = audio.currentTime + 0.05;
    for (final (i, frequency) in const [880.0, 1318.5, 880.0, 1318.5].indexed) {
      final at = start + i * 0.22 + (i >= 2 ? 0.25 : 0);
      final tone = audio.createOscillator()..type = 'sine';
      tone.frequency.setValueAtTime(frequency, at);
      final volume = audio.createGain();
      volume.gain.setValueAtTime(0.0001, at);
      volume.gain.exponentialRampToValueAtTime(0.5, at + 0.02);
      volume.gain.exponentialRampToValueAtTime(0.0001, at + 0.2);
      tone.connect(volume);
      volume.connect(audio.destination);
      tone.start(at);
      tone.stop(at + 0.22);
    }
    sounded = true;
  } on Object {
    sounded = false;
  }
  try {
    web.window.navigator.vibrate(<JSNumber>[250.toJS, 120.toJS, 250.toJS].toJS);
  } on Object {
    // No vibration on this phone or browser: the sound and the fixed card remain.
  }
  return sounded;
}
