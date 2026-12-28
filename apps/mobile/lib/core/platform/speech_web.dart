import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'driver_voice.dart';

web.HTMLAudioElement? _clip;
int _request = 0;
Timer? _retry;
bool _usingSynthesis = false;

void stopDriverVoice() {
  _request++;
  _retry?.cancel();
  _clip?.pause();
  _clip = null;
  if (_usingSynthesis) {
    try { web.window.speechSynthesis.cancel(); } on Object { /* No speech engine. */ }
    _usingSynthesis = false;
  }
}

/// Play Serena clips locally, and use an identified female voice on the phone
/// for names and amounts that cannot be recorded ahead of the ride.
bool speak(String text, {required bool english}) {
  stopDriverVoice();
  final request = _request;
  final offer = !english && (text.startsWith('Nouvelle course') || text.startsWith('Départ près de'));
  bool local({bool retry = true}) {
    if (request != _request) return false;
    try {
      final synthesis = web.window.speechSynthesis;
      web.SpeechSynthesisVoice? chosen;
      var best = -1;
      for (final voice in synthesis.getVoices().toDart) {
        if (!voice.localService) continue;
        final priority = driverVoicePriority(voice.name, voice.lang, english: english);
        if (priority > best) { chosen = voice; best = priority; }
      }
      if (chosen != null) {
        final line = web.SpeechSynthesisUtterance(text)
          ..lang = chosen.lang
          ..voice = chosen
          ..rate = 1.0;
        _usingSynthesis = true;
        synthesis.speak(line);
        return true;
      }
    } on Object { /* The same information is on the map. */ }
    if (retry) {
      _retry = Timer(const Duration(milliseconds: 400), () => local(retry: false));
      return true;
    }
    if (english || offer) return false;
    final fallback = text.startsWith('Tourne à gauche') ? 'left'
        : text.startsWith('Tourne à droite') ? 'right'
        : text.startsWith('Tu es arrivé au point') ? 'arrive'
        : text.startsWith('Tu es arrivé à la destination') ? 'end' : null;
    if (fallback == null) return false;
    return _play(fallback, request);
  }

  final known = english ? null : qwenStreet(text);
  if (offer || known != null) {
    if (_play(known ?? 'new', request, after: offer ? () => local() : null, failed: () => local())) return true;
  }
  return local();
}

bool _play(String key, int request, {void Function()? after, void Function()? failed}) {
  try {
    final clip = web.HTMLAudioElement()..src = '/guide-cm-v1/serena/$key.mp3';
    _clip = clip;
    void finish(void Function()? use) {
      if (_request != request || !identical(clip, _clip)) return;
      _clip = null;
      use?.call();
    }
    clip.onEnded.first.then((_) => finish(after));
    clip.play().toDart.then<void>((_) {}, onError: (Object _) => finish(failed));
    return true;
  } on Object {
    return false;
  }
}
