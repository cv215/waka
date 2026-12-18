import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// On Android, the phone's own voice (its text-to-speech, Google's or the maker's): free, nothing is sent anywhere by
/// Ouimoon (MainActivity.kt, channel `ouimoon/voice`). The sentence replaces the one being said. Elsewhere (tests, a
/// desktop) nothing is said and false is returned: the screen shows it.
bool speak(String text, {required bool english}) {
  if (defaultTargetPlatform != TargetPlatform.android || text.trim().isEmpty) return false;
  try {
    const MethodChannel('ouimoon/voice')
        .invokeMethod<bool>('speak', {'text': text.length > 400 ? text.substring(0, 400) : text, 'english': english})
        .catchError((Object _) => false);
    return true;
  } on Object {
    return false;
  }
}
