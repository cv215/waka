import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/platform/voice_line.dart';
import '../../../core/presentation/language_choice.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../rides/application/screen_changes.dart';

/// What is said once a call is over, or when it could not start. [missed]: this person was called and did not answer.
class CallNotice {
  const CallNotice(this.text, {this.missed = false, this.refused = false});
  final String text;
  final bool missed, refused;
}

/// Founder, 31 December 2026: the client and the driver of a ride call each other inside Ouimoon, for free and without any number.
/// One call at a time for the whole app, whatever the page: this holds it, from the first ring to the last word.
class VoiceCalls extends ChangeNotifier {
  VoiceCalls._(this._login);
  static final _ofLogin = Expando<VoiceCalls>();
  static VoiceCalls of(LoginFlow login) => _ofLogin[login] ??= VoiceCalls._(login);
  static VoiceCalls? _last;
  /// An emergency call, from any page: whatever rings or goes on here stops at once.
  static void hangUpAll() { if (_last?.busy ?? false) _last!.hangUp(); }

  /// The height the page keeps at the top for the driver's next stop: the call's card stays under it.
  final guide = ValueNotifier<double>(0);

  /// Tests give a line without a microphone.
  @visibleForTesting
  static VoiceLine Function() newLine = openVoiceLine;

  /// As the server: five minutes of talk at most.
  static const talksFor = Duration(minutes: 5);
  /// The server takes a phone silent for 25 seconds for gone.
  static const _here = Duration(seconds: 6);
  static const _connects = Duration(seconds: 20);

  final LoginFlow _login;
  final _talk = Stopwatch();
  final Map<Object, Set<String>> _rides = {};
  /// Null until the server has said whether voice calls exist here.
  bool? _ready;
  VoiceCallView? _call;
  VoiceLine? _line;
  CallNotice? _notice;
  bool _starting = false, _muted = false, _speaker = false, _accepted = false;
  String? _key, _keyRide;
  /// Left here: the server may still say for a moment that it rings.
  String? _left;
  LiveRefresh? _live;
  Timer? _beat, _said, _joining;
  int _asked = 0, _shown = 0, _beats = 0;

  bool get ready => _ready ?? false;
  VoiceCallView? get call => _call;
  CallNotice? get notice => _notice;
  /// « Appeler » was touched: the microphone opens, then the other phone rings.
  bool get starting => _starting && _call == null;
  /// This phone rings, and nobody has answered it yet.
  bool get ringsHere => _call != null && !_call!.mine && _line == null && _call!.state == 'ringing';
  /// « Décrocher » was touched, or the two phones look for each other.
  bool get connecting => _call != null && _line != null && !talking && (!_call!.mine || _call!.state != 'ringing');
  /// The two hear each other.
  bool get talking => _talk.isRunning;
  Duration get talked => _talk.elapsed;
  Duration get left => talksFor - _talk.elapsed;
  bool get muted => _muted;
  bool get loud => _speaker;
  bool get hasSpeaker => _line?.hasSpeaker ?? false;
  bool get busy => _starting || _call != null;

  /// Whether the two of this ride may call each other now.
  bool can(String rideId) => ready && _rides.values.any((ids) => ids.contains(rideId));

  /// The rides [who] shows where a call is possible (paid and under way, or ended less than half an hour ago). While there is
  /// one, this phone listens for a call.
  void rides(Object who, Set<String> ids) {
    if (setEquals(_rides[who] ?? const {}, ids)) return;
    if (ids.isEmpty) { _rides.remove(who); } else { _rides[who] = ids; }
    _follow();
    // A page that closes says so while the screen is being taken down: the others are told right after.
    if (ids.isEmpty) { scheduleMicrotask(() { if (hasListeners) notifyListeners(); }); } else { notifyListeners(); }
  }

  CallGateway? get _gateway => _login.gateway is CallGateway ? _login.gateway as CallGateway : null;
  (LoginSession, String) _context() {
    final session = _login.session, client = _login.clientInstance;
    if (!_login.confirmedNow || session == null || client == null) throw const PhotoProblem(PhotoFailure.denied);
    return (session, client);
  }

  void _follow() {
    if (!hasListeners || _ready == false || _rides.isEmpty && _call == null) return _live?.stop();
    (_live ??= LiveRefresh(login: _login, parts: const {'calls'}, every: const Duration(seconds: 10), quiet: const Duration(seconds: 45),
        read: (_) => read())).start();
  }

  /// What rings or goes on for this phone: at the opening, at each return to the app, and when the server tells.
  Future<Reading> read() async {
    final gateway = _gateway;
    if (gateway == null) return Reading.answered;
    final asked = ++_asked, before = _call;
    try {
      final (session, client) = _context();
      if (before != null) {
        final now = await gateway.readCall(session, client, before.callId);
        if (_newer(asked) && _call?.callId == now.callId) _show(now);
      } else {
        final now = await gateway.callNow(session, client);
        if (!_newer(asked)) return Reading.answered;
        final known = _ready;
        _ready = now.ready;
        final rings = now.call;
        if (rings != null && !rings.mine && rings.state == 'ringing' && rings.callId != _left && !busy) { _notice = null; _show(rings); }
        else if (known != now.ready) { _follow(); notifyListeners(); }
      }
      return Reading.answered;
    } on PhotoProblem catch (problem) {
      // Another phone of this person took it, or the server has started again: nothing is left of it here.
      if (problem.failure == PhotoFailure.notFound && before != null && _newer(asked) && _call?.callId == before.callId) {
        final spoke = _line != null;
        _drop();
        if (spoke) _say(_cut);
      }
      return Reading.of(problem.failure);
    }
  }
  bool _newer(int asked) {
    if (asked < _shown) return false;
    _shown = asked;
    return true;
  }

  void _show(VoiceCallView now) {
    _last = this;
    _call = now;
    if (now.over) return _ended(now);
    // Answered in another tab of this browser: nothing is left to do here.
    if (!now.mine && _line == null && now.state != 'ringing') return _drop();
    if (_line != null && now.mine && now.state != 'ringing') _line!.waiting(false);
    if (_line != null && now.mine && now.description != null && !_accepted) {
      _accepted = true;
      final line = _line!;
      unawaited(line.accept(now.description!).catchError((Object _) => _broken(line)));
    }
    if (now.state == 'talking' && !talking) _joining ??= Timer(_connects, () { if (!talking && _line != null) _broken(_line!); });
    _beat ??= Timer.periodic(_here, (_) {
      // The server ends the five minutes; without news of it, this phone does, and gives the microphone back.
      if (talking && ++_beats > talksFor.inSeconds ~/ _here.inSeconds + 1) {
        unawaited(_end(now.callId));
        _drop();
        return _say(_timeOver);
      }
      unawaited(read());
    });
    _follow();
    notifyListeners();
  }

  // ---- What the person does ----

  /// « Appeler ». Said in [notice] when it cannot be.
  Future<void> place(String rideId) async {
    final gateway = _gateway;
    if (gateway == null || busy) return;
    _say(null);
    _starting = true;
    final line = _prepare();
    notifyListeners();
    if (_keyRide != rideId) _key = null;
    _keyRide = rideId;
    try {
      await line.open();
      // « Raccrocher » while the phone asked about the microphone: nobody is called.
      if (_line != line) return;
      if (_muted) line.mute(true);
      final (session, client) = _context();
      final kept = _key != null;
      Future<VoiceCallView> ask() => _again(() => gateway.placeCall(session, client, rideId, _key ??= randomLoginId()));
      VoiceCallView placed;
      try {
        placed = await ask();
      } on PhotoProblem catch (problem) {
        // The key of a call whose answer was lost, over since: this is a new call.
        if (!kept || problem.code != 'CALL_CLOSED' || _line != line) rethrow;
        _key = null;
        placed = await ask();
      }
      _key = null;
      // « Raccrocher » came first: the other phone must not go on ringing.
      if (_line != line) return unawaited(_end(placed.callId));
      _starting = false;
      _show(placed);
      line.speaker(_speaker);
      line.waiting(true);
      final relay = placed.relay;
      if (relay == null) throw const VoiceLineProblem(VoiceLineTrouble.network);
      final words = await line.offer((urls: relay.urls, username: relay.username, credential: relay.credential));
      if (_line != line) return;
      await _tell(gateway, placed.callId, words);
    } on VoiceLineProblem catch (problem) {
      if (_line == line) _failed(problem);
    } on PhotoProblem catch (problem) {
      if (problem.failure != PhotoFailure.uncertain) _key = null;
      if (_line == line) _refused(problem);
    } on Object {
      if (_line == line) _failed(const VoiceLineProblem(VoiceLineTrouble.network));
    }
  }

  /// « Décrocher ».
  Future<void> answer() async {
    final gateway = _gateway, rings = _call;
    if (gateway == null || rings == null || !ringsHere) return;
    final line = _prepare();
    notifyListeners();
    try {
      await line.open();
      if (_line != line) return;
      if (_muted) line.mute(true);
      final (session, client) = _context();
      var now = await _again(() => gateway.answerCall(session, client, rings.callId));
      final relay = now.relay;
      if (_line != line) return;
      if (relay == null) throw const VoiceLineProblem(VoiceLineTrouble.network);
      _show(now);
      line.speaker(_speaker);
      // The caller's phone may still be looking for its way: the server closes the call if it never finds it.
      while (now.description == null) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (_line != line) return;
        now = await _again(() => gateway.readCall(session, client, rings.callId));
        if (_line != line) return;
        if (now.over) return _show(now);
      }
      final words = await line.answer((urls: relay.urls, username: relay.username, credential: relay.credential), now.description!);
      if (_line != line) return;
      await _tell(gateway, rings.callId, words);
    } on VoiceLineProblem catch (problem) {
      if (_line == line) _failed(problem);
    } on PhotoProblem catch (problem) {
      if (_line == line) _refused(problem);
    } on Object {
      if (_line == line) _failed(const VoiceLineProblem(VoiceLineTrouble.network));
    }
  }

  /// « Annuler », « Refuser » or « Raccrocher »: the card leaves at once, the server is told meanwhile.
  void hangUp() {
    final call = _call, talked = _talk.elapsed, spoke = talking;
    if (call != null) unawaited(_end(call.callId));
    _drop();
    if (spoke) _say(CallNotice(_length(talked)));
  }

  void mute() {
    _muted = !_muted;
    _line?.mute(_muted);
    notifyListeners();
  }
  void speaker() {
    _speaker = !_speaker;
    _line?.speaker(_speaker);
    notifyListeners();
  }
  void dismiss() { if (_notice != null) _say(null); }

  // ---- Internals ----

  VoiceLine _prepare() {
    _last = this;
    final line = newLine();
    _muted = _accepted = false;
    // Behind the wheel, the voice comes out loud.
    _speaker = _call != null ? _call!.otherRole == 'client' : _drives;
    line.onConnected = () {
      if (_line != line || talking) return;
      _joining?.cancel();
      _talk..reset()..start();
      notifyListeners();
    };
    line.onBroken = () => _broken(line);
    return _line = line;
  }
  bool _drives = false;
  /// Which side this person is on, told by the page before a call is placed.
  set driving(bool drives) => _drives = drives;

  Future<void> _tell(CallGateway gateway, String callId, String words) async {
    final (session, client) = _context();
    final asked = ++_asked;
    final now = await _again(() => gateway.describeCall(session, client, callId, words));
    if (_newer(asked) && _call?.callId == callId) _show(now);
  }

  /// An answer lost on the way is asked again at once: a call does not wait.
  Future<T> _again<T>(Future<T> Function() ask) async {
    for (var tries = 0;; tries++) {
      try {
        return await ask();
      } on PhotoProblem catch (problem) {
        if (tries >= 2 || problem.failure != PhotoFailure.uncertain && problem.failure != PhotoFailure.unavailable || problem.code != null) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 700));
      }
    }
  }

  Future<void> _end(String callId) async {
    _left = callId;
    try {
      final (session, client) = _context();
      await _again(() => _gateway!.endCall(session, client, callId));
    } on PhotoProblem { /* without news of this phone, the server closes it by itself */ }
  }

  void _broken(VoiceLine line) {
    if (_line != line) return;
    final call = _call;
    if (call != null) unawaited(_end(call.callId));
    _drop();
    _say(_cut);
  }
  static CallNotice get _timeOver => CallNotice(tr('Les 5 minutes sont passées : l’appel est terminé.'));
  static CallNotice get _cut => CallNotice(tr('La connexion a coupé. Tu peux rappeler.'), refused: true);

  void _failed(VoiceLineProblem problem) {
    final call = _call;
    // Called, without a microphone: the other phone is told now rather than left ringing.
    if (call != null) unawaited(_end(call.callId));
    _drop();
    _say(CallNotice(switch (problem.trouble) {
      VoiceLineTrouble.microphoneRefused => tr('Ton micro est bloqué : autorise-le pour Ouimoon dans les réglages de ton téléphone, puis réessaie.'),
      VoiceLineTrouble.noMicrophone => tr('Ouimoon n’a pas pu ouvrir ton micro. Ferme l’application qui l’utilise, puis réessaie.'),
      VoiceLineTrouble.network => tr('Le réseau est trop faible pour un appel. Écris plutôt un message.'),
    }, refused: true));
  }

  void _refused(PhotoProblem problem) {
    final call = _call, gone = problem.failure == PhotoFailure.notFound || problem.code == 'CALL_CLOSED';
    // The network fell between the ring and the voice: the other phone is told rather than left waiting.
    if (call != null && !gone) unawaited(_end(call.callId));
    _drop();
    if (call != null && !gone) return _say(_cut);
    _say(CallNotice(switch (problem.code) {
      'CALL_BUSY' => tr('Déjà en ligne. Réessaie dans un instant.'),
      'CALL_TOO_SOON' => tr('Attends une minute avant de rappeler, ou écris un message.'),
      'CALLS_USED_UP' => tr('Tu as appelé 6 fois pour cette course. Écris plutôt un message.'),
      'CALL_CLOSED' => tr('Cet appel n’est plus possible.'),
      _ when gone && call != null => tr('Cet appel n’est plus possible.'),
      _ => problem.failure == PhotoFailure.uncertain ? tr('Pas de réseau : l’appel n’est pas parti.') : tr('L’appel n’est pas parti. Réessaie.'),
    }, refused: true));
  }

  void _ended(VoiceCallView over) {
    final talked = _talk.elapsed, spoke = talking, here = over.mine || _line != null;
    _drop();
    final who = over.otherFirstName ?? (over.otherRole == 'driver' ? tr('Ton chauffeur') : tr('Ton client'));
    _say(switch (over.reason) {
      'declined' when over.mine => CallNotice(tr('{who} ne peut pas répondre. Écris un message.', {'who': who}), refused: true),
      'missed' when over.mine => CallNotice(tr('{who} n’a pas répondu. Écris un message.', {'who': who}), refused: true),
      'cancelled' || 'missed' when !over.mine => CallNotice(tr('Appel manqué : {who}', {'who': who}), missed: true),
      'time_over' => _timeOver,
      // Ended by the server while this phone had no network.
      'cancelled' when over.mine => _cut,
      'lost' when here => _cut,
      'hung_up' when here => CallNotice(spoke ? _length(talked) : tr('Appel terminé.')),
      _ => null,
    });
  }

  static String _length(Duration talked) => tr('Appel terminé · {time}', {'time': callTime(talked)});

  /// The call leaves this phone: the microphone, the sound and the screen are given back.
  void _drop() {
    final line = _line;
    _line = null;
    _call = null;
    _starting = false;
    _shown = ++_asked;
    _beats = 0;
    _talk..stop()..reset();
    _beat?.cancel();
    _beat = null;
    _joining?.cancel();
    _joining = null;
    if (line != null) unawaited(line.close());
    _follow();
    if (hasListeners) notifyListeners();
  }

  void _say(CallNotice? notice) {
    _said?.cancel();
    _notice = notice;
    if (notice != null) _said = Timer(Duration(seconds: notice.missed ? 20 : notice.refused ? 8 : 4), dismiss);
    if (hasListeners) notifyListeners();
  }

  /// No screen left (signed out, or closed): the call ends with it.
  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (hasListeners) return;
    if (_call case final call?) unawaited(_end(call.callId));
    _drop();
    _said?.cancel();
    _notice = null;
    _rides.clear();
    _ready = null;
    _key = null;
  }
}

/// « 1:05 ».
String callTime(Duration time) => '${time.inMinutes}:${(time.inSeconds % 60).toString().padLeft(2, '0')}';
