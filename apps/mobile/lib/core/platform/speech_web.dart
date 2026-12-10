import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// The browser's own voices (on Android, Google's voices of the phone): free, nothing leaves the phone but what the
/// browser itself does. The most natural installed voice of the language is preferred; false when none can speak.
bool speak(String text, {required bool english}) {
  try {
    final synthesis = web.window.speechSynthesis;
    final language = english ? 'en' : 'fr';
    final voices = synthesis.getVoices().toDart.where((v) => v.lang.toLowerCase().startsWith(language)).toList();
    int score(web.SpeechSynthesisVoice v) {
      final name = v.name.toLowerCase();
      var points = 0;
      // Natural, neural or online voices sound far better than the old built-in ones.
      if (name.contains('natural') || name.contains('neural') || name.contains('premium') || name.contains('enhanced')) points += 4;
      if (name.contains('google')) points += 3;
      if (!v.localService) points += 1;
      // Cameroon first, then France, for the accent.
      if (v.lang == (english ? 'en-GB' : 'fr-CM')) points += 2;
      if (v.lang == (english ? 'en-US' : 'fr-FR')) points += 1;
      return points;
    }
    voices.sort((a, b) => score(b).compareTo(score(a)));
    final utterance = web.SpeechSynthesisUtterance(text)
      ..lang = english ? 'en-GB' : 'fr-FR'
      ..rate = 1.0
      ..pitch = 1.0
      ..volume = 1.0;
    if (voices.isNotEmpty) utterance.voice = voices.first;
    synthesis.cancel();
    synthesis.speak(utterance);
    return true;
  } on Object {
    return false;
  }
}
