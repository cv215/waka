import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../../core/net/single_flight.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/vehicle_photo_models.dart';

/// Founder, 15 December 2026 (« Oui, après l'installation »): the server tells the open screens that something changed,
/// instead of being asked every four seconds. One question is kept open for the whole app, whatever the number of
/// screens; its answer only names the parts to read again, and each screen then reads them by its usual route.
class ScreenChanges {
  ScreenChanges._(this._login);
  static final _ofLogin = Expando<ScreenChanges>();
  static ScreenChanges of(LoginFlow login) => _ofLogin[login] ??= ScreenChanges._(login);

  /// The server answers within 25 seconds; a little more, and the line is dead.
  static const answerWithin = Duration(seconds: 33);
  /// Never two questions closer than this, whatever the server answers.
  static const _apart = Duration(milliseconds: 500);
  static final _random = math.Random();

  final LoginFlow _login;
  final _heard = <void Function(Set<String> parts)>[];
  String? _mark;
  DateTime _askedAt = DateTime(2000);
  bool _telling = false;
  int _failures = 0;
  Timer? _next;
  /// Each time the listening starts again: a former question still on its way says nothing any more.
  int _turn = 0;

  /// The server answered the last question and the next one is open: what changes is told.
  bool get telling => _telling;

  void listen(void Function(Set<String> parts) heard) {
    _heard.add(heard);
    if (_heard.length == 1) unawaited(_ask());
  }

  void leave(void Function(Set<String> parts) heard) {
    _heard.remove(heard);
    if (_heard.isEmpty) _hush();
  }

  /// A screen could not read: the line is dead too, even if nobody has said so yet.
  void lost() {
    if (!_telling) return;
    _hush();
    _askIn(_pause(++_failures));
  }

  /// Back in front: a question asked before the phone slept will never be answered.
  void wake() {
    if (_heard.isEmpty || (_telling && DateTime.now().difference(_askedAt) < answerWithin)) return;
    _hush();
    unawaited(_ask());
  }

  void _hush() {
    _turn++;
    _telling = false;
    _next?.cancel();
  }

  void _askIn(Duration delay) {
    _next?.cancel();
    if (_heard.isNotEmpty) _next = Timer(delay, () => unawaited(_ask()));
  }

  Future<void> _ask() async {
    final gateway = _login.gateway, turn = ++_turn;
    if (gateway is! ChangesGateway) return;
    _askedAt = DateTime.now();
    try {
      final session = _login.session, client = _login.clientInstance;
      if (!_login.confirmedNow || session == null || client == null) throw const PhotoProblem(PhotoFailure.denied);
      final news = await (gateway as ChangesGateway).changes(session, client, _mark);
      if (turn != _turn) return;
      _failures = 0;
      _mark = news.next.isEmpty ? null : news.next;
      _telling = true;
      _askIn(_apart);
      if (news.parts.isEmpty) return;
      for (final heard in [..._heard]) {
        heard(news.parts);
      }
    } on PhotoProblem catch (problem) {
      if (turn != _turn) return;
      _telling = false;
      _askIn(switch (problem.failure) {
        // A server older than this question: no use asking often.
        PhotoFailure.notFound => const Duration(minutes: 5),
        PhotoFailure.tooManyAttempts => (problem.retryAfter ?? const Duration(seconds: 30)) + _pause(1),
        _ => _pause(++_failures),
      });
    }
  }

  /// 5 to 10 seconds, then longer, 30 to 35 at most: after a restart, the phones do not all come back together.
  static Duration _pause(int failures) =>
      Duration(milliseconds: math.min(30000, 5000 * failures) + _random.nextInt(5000));
}

/// What became of a reading.
enum Reading {
  answered,
  /// The server said that it cannot for now: it is full, or starting again.
  refused,
  /// No answer at all: no network.
  lost;

  static Reading of(PhotoFailure failure) => switch (failure) {
    PhotoFailure.unavailable => refused,
    PhotoFailure.uncertain => lost,
    _ => answered,
  };
}

/// One screen kept up to date: read as soon as the server tells it, and every [quiet] in any case. While the server says
/// nothing (no network, places taken, older server), every [every], as before 15 December 2026. A full server is asked
/// again less and less often: phones that insist would keep it full.
class LiveRefresh {
  LiveRefresh({required LoginFlow login, required this.parts, required this.read, required this.every,
      this.quiet = const Duration(seconds: 20), this.always}) : _changes = ScreenChanges.of(login);

  /// What this screen shows: {'rides'}, {'proposals'} or both.
  final Set<String> parts;
  /// Reads these parts again.
  final Future<Reading> Function(Set<String> parts) read;
  final Duration every, quiet;
  /// True while the screen is to be read every [every] even if the server speaks (a search goes on because it is read).
  final bool Function()? always;

  final ScreenChanges _changes;
  final _flight = SingleFlight();
  final _waiting = <String>{};
  Timer? _tick, _moment;
  int _ticks = 0;
  /// Readings refused one after the other.
  int _refused = 0;
  AppLifecycleListener? _lifecycle;

  void start() {
    if (_tick != null) return;
    _ticks = _refused = 0;
    _tick = Timer.periodic(every, (_) {
      _ticks++;
      final wait = _refused > 0 ? afterRefusals(_refused, every, quiet) : _changes.telling ? quiet : every;
      if (!(always?.call() ?? false) && every * _ticks < wait) return;
      _again(parts);
    });
    _lifecycle = AppLifecycleListener(onResume: () { _changes.wake(); _again(parts); });
    _changes.listen(_told);
  }

  void stop() {
    if (_tick == null) return;
    _changes.leave(_told);
    _tick?.cancel();
    _tick = null;
    _moment?.cancel();
    _lifecycle?.dispose();
    _flight.cancel();
    _waiting.clear();
  }

  /// Once [every], then twice as long each time, [most] at most.
  static Duration afterRefusals(int refusals, Duration every, Duration most) {
    final wait = every * (1 << math.min(math.max(refusals - 1, 0), 10));
    return wait < most ? wait : most;
  }

  /// Also reads once in [delay]: something shown runs out then.
  void readIn(Duration delay) {
    _moment?.cancel();
    if (_tick != null) _moment = Timer(delay, () => _again(parts));
  }

  void _told(Set<String> changed) {
    final mine = changed.intersection(parts);
    if (mine.isNotEmpty) _again(mine);
  }

  /// One read at a time: what changes meanwhile is read once, right after.
  void _again(Set<String> changed) {
    if (changed.length == parts.length) _ticks = 0;
    _waiting.addAll(changed);
    _flight.run(() async {
      if (_tick == null || _waiting.isEmpty) return;
      final now = {..._waiting};
      _waiting.clear();
      switch (await read(now)) {
        case Reading.answered:
          _refused = 0;
        case Reading.refused:
          // The line the server keeps open is still good. What it refused is read with the next reading, whatever it is for.
          _refused++;
          _ticks = 0;
          _waiting.addAll(now);
        case Reading.lost:
          _refused = 0;
          _changes.lost();
      }
    });
  }
}
