/// Founder, 31 December 2026: the voice between two phones during a call inside Ouimoon. The voice always goes through our relay:
/// neither phone learns the internet address of the other, and two mobile networks reach each other.
abstract class VoiceLine {
  /// The two hear each other.
  void Function()? onConnected;
  /// The line broke, and will not come back by itself.
  void Function()? onBroken;

  /// Opens the microphone: from the person's own touch, or Safari refuses. Throws a [VoiceLineProblem].
  Future<void> open();
  /// What the caller's phone says to connect, its way through the relay included.
  Future<String> offer(VoiceRelay relay);
  /// The same for the person called, from what the caller's phone said.
  Future<String> answer(VoiceRelay relay, String offer);
  /// The caller's phone learns what the other one answered.
  Future<void> accept(String answer);
  void mute(bool muted);

  /// Whether the voice can leave the ear for the loudspeaker (the phone app; a browser decides by itself).
  bool get hasSpeaker;
  void speaker(bool on);

  /// The soft tone heard while the other phone rings.
  void waiting(bool on);
  /// Gives back the microphone, the sound and the screen. Never throws.
  Future<void> close();
}

typedef VoiceRelay = ({List<String> urls, String username, String credential});

enum VoiceLineTrouble { microphoneRefused, noMicrophone, network }

class VoiceLineProblem implements Exception {
  const VoiceLineProblem(this.trouble);
  final VoiceLineTrouble trouble;
  /// From what the browser or the phone says: refused by the person, or no microphone to open.
  static VoiceLineProblem ofMicrophone(Object error) {
    final said = '$error'.toLowerCase();
    return VoiceLineProblem(said.contains('notallowed') || said.contains('permission') || said.contains('denied')
        ? VoiceLineTrouble.microphoneRefused : VoiceLineTrouble.noMicrophone);
  }
  @override
  String toString() => 'VoiceLineProblem(${trouble.name})';
}

/// Whether the phone has found its way through the relay.
bool hasRelay(String? sdp) => sdp != null && sdp.contains(' typ relay');

/// How long the ways through the relay are looked for; the first one found, the others have [relayOthers] more.
const relaySearch = Duration(seconds: 9), relayOthers = Duration(milliseconds: 600);

/// Asks the other phone for a light voice: 20 kbit/s, nothing sent in the silences, packets twice as rare. A minute costs less
/// than half a megabyte. Written in what this phone hears from the other, as the standard wants it; anything unknown is left as is.
String lightVoice(String sdp) {
  final opus = RegExp(r'^a=rtpmap:(\d+) opus/48000', multiLine: true, caseSensitive: false).firstMatch(sdp)?.group(1);
  if (opus == null) return sdp;
  const wanted = 'usedtx=1;maxaveragebitrate=20000';
  final format = RegExp('^(a=fmtp:$opus )([^\r\n]*)', multiLine: true).firstMatch(sdp);
  final kept = [
    for (final one in (format?.group(2) ?? '').split(';'))
      if (one.trim().isNotEmpty && !RegExp(r'^\s*(usedtx|maxaveragebitrate)=').hasMatch(one)) one.trim(),
    wanted,
  ].join(';');
  final light = format != null ? sdp.replaceRange(format.start, format.end, '${format.group(1)}$kept')
      : sdp.replaceFirstMapped(RegExp('^a=rtpmap:$opus [^\r\n]*\r\n', multiLine: true), (m) => '${m[0]}a=fmtp:$opus $kept\r\n');
  if (RegExp(r'^a=ptime:', multiLine: true).hasMatch(light)) return light;
  return light.endsWith('\n') ? '${light}a=ptime:40\r\n' : light;
}
