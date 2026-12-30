import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// The five melodies play here.
const ringtonesPlay = true;

web.AudioContext? _audio;
web.GainNode? _playing;

/// Called on the passenger's own touch (« Commander », « Payer », any touch during the ride): Safari on iPhone lets a
/// page make sound later only once a touch has started its audio. After the first touch, does nothing while the audio
/// runs; a phone that stopped it (the page left, a call) has it started again.
void prepareRingtone() {
  try {
    final opened = _audio != null;
    final audio = _audio ??= web.AudioContext();
    if (!opened || audio.state != 'running') _open(audio);
  } on Object {
    // No sound possible here: the remaining time on the screen and the notification stay.
  }
}

/// Safari opens the audio when a sound really starts during the touch: a silent instant is enough.
JSPromise<JSAny?> _open(web.AudioContext audio) {
  final running = audio.resume();
  final silent = audio.createGain()..gain.value = 0;
  final tick = audio.createOscillator();
  tick.connect(silent);
  silent.connect(audio.destination);
  tick.start();
  tick.stop(audio.currentTime + 0.01);
  return running;
}

/// The ringtone [index] of the list (founder, 15 December 2026), made by the browser itself: no sound file to load.
/// Another one still playing (the preview in Compte) stops first. With a vibration where the phone allows it (Chrome
/// on Android; Safari on iPhone does not vibrate).
void playRingtone(int index) {
  try {
    final audio = _audio ??= web.AudioContext();
    if (audio.state == 'running') {
      _sound(audio, index);
    } else {
      // Not opened by a touch yet: it sounds as soon as the browser allows it, or not at all. Left waiting, it would ring
      // at the next touch, minutes after the taxi came.
      final asked = DateTime.now();
      _open(audio).toDart.then((_) {
        if (DateTime.now().difference(asked) < const Duration(seconds: 2)) _sound(audio, index);
      }).catchError((Object _) {});
    }
  } on Object {
    // The remaining time on the screen and the notification stay.
  }
  try {
    web.window.navigator.vibrate(<JSNumber>[for (final ms in _vibrations[index % _vibrations.length]) ms.toJS].toJS);
  } on Object {
    // No vibration on this phone or browser.
  }
}

void _sound(web.AudioContext audio, int index) {
  _playing?.disconnect();
  final out = audio.createGain()..gain.value = 0.9;
  out.connect(audio.destination);
  _playing = out;
  final start = audio.currentTime + 0.05;
  switch (index) {
    case 1:
      _carillon(audio, out, start);
    case 2:
      _bipBip(audio, out, start);
    case 3:
      _marimba(audio, out, start);
    case 4:
      _klaxonDoux(audio, out, start);
    default:
      _clochette(audio, out, start);
  }
}

/// Vibration and silence in turn, in milliseconds, following each melody.
const _vibrations = [
  [180, 220, 180],
  [140, 280, 140, 280, 140, 280, 350],
  [90, 70, 90, 250, 90, 70, 90, 250, 90, 70, 90],
  [70, 60, 70, 60, 70, 60, 70, 160, 70, 60, 220],
  [280, 140, 640],
];

/// One sound of [frequency] hertz starting at [at]: it rises in [attack], holds for [hold], dies away in [fade].
void _note(web.AudioContext audio, web.AudioNode out, double frequency, double at,
    {required double level, double attack = 0.005, double hold = 0, double fade = 0.4, String type = 'sine'}) {
  final tone = audio.createOscillator()..type = type;
  tone.frequency.setValueAtTime(frequency, at);
  final volume = audio.createGain();
  final held = at + attack + hold, end = held + fade;
  volume.gain.setValueAtTime(0.0001, at);
  volume.gain.exponentialRampToValueAtTime(level, at + attack);
  if (hold > 0) volume.gain.setValueAtTime(level, held);
  volume.gain.exponentialRampToValueAtTime(0.0001, end);
  tone.connect(volume);
  volume.connect(out);
  tone.start(at);
  tone.stop(end + 0.02);
}

/// A struck bell: the note, its octave and a higher, shorter partial that makes it metallic.
void _bell(web.AudioContext audio, web.AudioNode out, double frequency, double at, {double fade = 0.9}) {
  _note(audio, out, frequency, at, level: 0.32, fade: fade);
  _note(audio, out, frequency * 2, at, level: 0.12, fade: fade * 0.6);
  _note(audio, out, frequency * 2.76, at, level: 0.06, fade: fade * 0.3);
}

/// « Clochette »: a little bell, high then a little lower (1.5 s).
void _clochette(web.AudioContext audio, web.AudioNode out, double start) {
  _bell(audio, out, 1568, start);
  _bell(audio, out, 1318.5, start + 0.5, fade: 1);
}

/// « Carillon »: four slow bells, as a clock tower (2.4 s).
void _carillon(web.AudioContext audio, web.AudioNode out, double start) {
  for (final (i, frequency) in const [659.3, 523.3, 587.3, 392.0].indexed) {
    _bell(audio, out, frequency, start + i * 0.42, fade: i == 3 ? 1.1 : 0.7);
  }
}

/// « Bip bip »: three pairs of short, round beeps (1.3 s).
void _bipBip(web.AudioContext audio, web.AudioNode out, double start) {
  for (var pair = 0; pair < 3; pair++) {
    for (var i = 0; i < 2; i++) {
      _note(audio, out, 1046.5, start + pair * 0.5 + i * 0.17,
          level: 0.3, attack: 0.01, hold: 0.08, fade: 0.04, type: 'triangle');
    }
  }
}

/// « Marimba »: wooden notes going up, then the two highest again (1.3 s).
void _marimba(web.AudioContext audio, web.AudioNode out, double start) {
  for (final (at, frequency) in const [
    (0.0, 523.3), (0.13, 659.3), (0.26, 784.0), (0.39, 1046.5), (0.66, 784.0), (0.79, 1046.5),
  ]) {
    _note(audio, out, frequency, start + at, level: 0.42, fade: 0.5);
    // The fourth harmonic, very short: the mallet on the wood.
    _note(audio, out, frequency * 4, start + at, level: 0.08, fade: 0.08);
  }
}

/// « Klaxon doux »: two notes of a car horn together, softened, a short call then a longer one (1.2 s).
void _klaxonDoux(web.AudioContext audio, web.AudioNode out, double start) {
  final soft = audio.createBiquadFilter()..type = 'lowpass';
  soft.frequency.value = 1200;
  soft.connect(out);
  for (final (at, hold) in const [(0.0, 0.2), (0.42, 0.57)]) {
    for (final frequency in const [392.0, 493.9]) {
      _note(audio, soft, frequency, start + at, level: 0.16, attack: 0.04, hold: hold, fade: 0.12, type: 'sawtooth');
    }
  }
}
