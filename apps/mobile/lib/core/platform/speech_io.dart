import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../presentation/language_choice.dart';
import 'driver_voice.dart';

/// Ouimoon Chauffeur on Android (DriverVoice.kt): the voices already in the phone, free, never one that needs the
/// network, and the same recordings as the website. Everything said is also written on the screen.
const voiceChannel = MethodChannel('ouimoon/voice');

typedef _Voice = ({String name, String lang});

int _request = 0;
final _found = <bool, _Voice>{};

void stopDriverVoice() {
  _request++;
  if (defaultTargetPlatform != TargetPlatform.android) return;
  unawaited(voiceChannel.invokeMethod<void>('stop').catchError((Object _) {}));
}

/// Starting the phone's speech engine takes a second or two: done before the first sentence, without a sound.
void prepareDriverVoice() {
  final english = appLanguage.value == AppLanguage.en;
  if (defaultTargetPlatform != TargetPlatform.android || _found.containsKey(english)) return;
  unawaited(_find(english).then<void>((_) {}, onError: (Object _) {}));
}

/// The newest sentence replaces the one being said.
bool speak(String text, {required bool english}) {
  if (defaultTargetPlatform != TargetPlatform.android) return false;
  unawaited(_say(text, english, ++_request));
  return true;
}

Future<void> _say(String text, bool english, int request) async {
  try {
    final voice = _found[english] ?? await _find(english);
    if (request != _request) return;
    final offer = !english && isRideOffer(text);
    final clip = english ? null : qwenStreet(text) ?? (offer ? 'new' : voice == null ? recordedFallback(text) : null);
    if (voice == null && clip == null) return;
    final said = await voiceChannel.invokeMethod<bool>('say', {
      'text': voice == null ? null : text, 'voice': voice?.name, 'lang': voice?.lang,
      // [then]: the sentence follows the recording; otherwise it only replaces one that cannot be played.
      'clip': clip, 'then': offer && voice != null,
    });
    // This voice was removed or its engine changed: looked for again next time.
    if (said != true) _found.remove(english);
  } on Object {
    _found.remove(english);
  }
}

Future<_Voice?> _find(bool english) async {
  _Voice? best;
  var priority = 0, quality = -1;
  final voices = await voiceChannel.invokeListMethod<Map<Object?, Object?>>('voices', {'lang': english ? 'en' : 'fr'});
  for (final voice in voices ?? const <Map<Object?, Object?>>[]) {
    if (voice['network'] != false || voice['installed'] != true) continue;
    final name = voice['name'] as String, lang = voice['lang'] as String, own = voice['quality'] as int;
    final rank = driverVoicePriority(name, lang, english: english);
    if (rank <= 0 || rank < priority || (rank == priority && own <= quality)) continue;
    (best, priority, quality) = ((name: name, lang: lang), rank, own);
  }
  if (best != null) _found[english] = best;
  return best;
}

@visibleForTesting
void forgetVoicesForTests() => _found.clear();
