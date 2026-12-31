import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import 'screen_changes.dart';

/// Founder, 30 December 2026 (« si un client se rend compte qu'il a oublié un truc, il peut contacter le chauffeur depuis le
/// chat ou bien faire sonner le téléphone du chauffeur »): the rides that ended less than 30 minutes ago, once for the whole
/// app. Read again while there is one and a screen shows it; the server alone says when the contact is closed.
class AfterRides extends ChangeNotifier {
  AfterRides._(this._login);
  static final _ofLogin = Expando<AfterRides>();
  static AfterRides of(LoginFlow login) => _ofLogin[login] ??= AfterRides._(login);

  /// Seen on the screen as it happens: beyond that, the phone's own notification has already rung.
  static const _watched = Duration(seconds: 75);
  /// A client is told of each move of a car he has just ordered: his last ride is not read again for each of them.
  static const _between = Duration(seconds: 10);
  /// A reading that failed is tried again after this, then twice as long, a minute at most.
  static const _retry = Duration(seconds: 15);

  final LoginFlow _login;
  List<AfterRideView> _open = const [];
  /// What this person has already looked at: messages, then the ring.
  final Map<String, (int, DateTime?)> _seen = {};
  final _sinceRead = Stopwatch();
  /// The last reading was made on this screen, still in front since; a ride has just ended here, its first reading is to come.
  bool _fresh = false, _expecting = false;
  /// Readings that failed, one after the other; readings that succeeded.
  int _failed = 0, _readings = 0;
  AfterRideView? _rang;
  LiveRefresh? _live;
  Timer? _pause;
  bool _due = false;
  int _asked = 0, _shown = 0;

  List<AfterRideView> get open => _open;
  AfterRideView? ride(String? id) => _open.where((r) => r.reservationId == id).firstOrNull;

  /// Grows with each answer of the server: before the first one, an empty list says nothing.
  int get readings => _readings;

  int newMessages(AfterRideView r) => math.max(0, r.waitingMessages - (_seen[r.reservationId]?.$1 ?? 0));

  /// The client's ring, not looked at yet by the driver.
  bool newRing(AfterRideView r) {
    final rang = r.lastRingAt, seen = _seen[r.reservationId]?.$2;
    return !r.isClient && rang != null && (seen == null || rang.isAfter(seen));
  }

  /// The first ride where the other person waits for an answer.
  AfterRideView? get waiting => _open.where(newRing).firstOrNull ?? _open.where((r) => newMessages(r) > 0).firstOrNull;

  /// The conversation is on the screen.
  void seen(String rideId) {
    final r = ride(rideId);
    if (r == null) return;
    final now = (r.waitingMessages, r.lastRingAt);
    if (_seen[rideId] == now) return;
    _seen[rideId] = now;
    notifyListeners();
  }

  /// The ring that has just reached this open app, once: the driver's screen makes it heard.
  AfterRideView? takeRing() {
    final rang = _rang;
    _rang = null;
    return rang;
  }

  /// A ride ends on this screen: read now, and again until the server has answered.
  Future<Reading> expect() {
    _expecting = true;
    return read();
  }

  /// The app comes back in front: what happened meanwhile has already rung on the phone. It is written, not rung again.
  Future<Reading> back() {
    _fresh = _expecting = false;
    _rang = null;
    return read();
  }

  Future<Reading> read() async {
    final gateway = _login.gateway, session = _login.session, client = _login.clientInstance;
    if (gateway is! AfterRideGateway) return Reading.answered;
    final asked = ++_asked;
    if (!_login.confirmedNow || session == null || client == null) {
      _show(asked, const []);
      return Reading.answered;
    }
    try {
      final list = await (gateway as AfterRideGateway).afterRides(session, client);
      // Somebody else signed in on this phone while the answer was on its way: it is not theirs.
      if (_login.session?.accountId != session.accountId) return Reading.answered;
      _show(asked, list);
      return Reading.answered;
    } on PhotoProblem catch (problem) {
      final reading = Reading.of(problem.failure);
      if (reading != Reading.answered && asked == _asked && _login.session?.accountId == session.accountId) {
        _failed++;
        // Without network, nothing of the other person stays past the hour the server gave.
        final still = [for (final r in _open) if (DateTime.now().isBefore(r.openUntil)) r];
        final closed = still.length != _open.length;
        _open = still;
        _follow();
        if (closed) notifyListeners();
      }
      return reading;
    }
  }

  void _show(int asked, List<AfterRideView> list) {
    if (asked < _shown || !hasListeners) return;
    _shown = asked;
    final watched = _fresh && _sinceRead.elapsed < _watched, again = _failed > 0;
    for (final r in list) {
      final before = ride(r.reservationId), seen = _seen[r.reservationId];
      // He wrote back since: the messages are counted again from there.
      if (seen != null && seen.$1 > r.waitingMessages) _seen[r.reservationId] = (r.waitingMessages, seen.$2);
      final rang = r.lastRingAt;
      final here = before == null ? _expecting : watched && (before.lastRingAt == null || rang != null && rang.isAfter(before.lastRingAt!));
      if (here && rang != null && newRing(r)) _rang = r;
    }
    _sinceRead..reset()..start();
    _fresh = true;
    _expecting = false;
    _failed = 0;
    _readings++;
    final same = listEquals(list, _open);
    _open = list;
    _pause?.cancel();
    _due = false;
    if (list.isNotEmpty) _pause = Timer(_between, _paused);
    _follow();
    if (!same || again || _rang != null) notifyListeners();
  }

  void _follow() {
    if (_open.isEmpty && _failed == 0 || !hasListeners) return _live?.stop();
    final live = _live ??= LiveRefresh(login: _login, parts: const {'rides'}, every: const Duration(seconds: 15),
        quiet: const Duration(minutes: 1), read: (_) => _readAgain());
    live.start();
    if (_failed > 0) return live.readIn(LiveRefresh.afterRefusals(_failed, _retry, const Duration(minutes: 1)));
    final left = _open.map((r) => r.openUntil).reduce((a, b) => a.isBefore(b) ? a : b).difference(DateTime.now());
    if (left > Duration.zero) live.readIn(left + const Duration(seconds: 1));
  }

  Future<Reading> _readAgain() {
    if (_failed > 0 || !(_pause?.isActive ?? false) || _open.any((r) => !r.isClient)) return read();
    _due = true;
    return Future.value(Reading.answered);
  }

  void _paused() {
    if (!_due) return;
    _due = false;
    _live?.readIn(Duration.zero);
  }

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _follow();
  }

  /// No screen left (signed out, or closed): the next person on this phone starts from nothing.
  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (hasListeners) return;
    _live?.stop();
    _pause?.cancel();
    _due = false;
    _open = const [];
    _seen.clear();
    _rang = null;
    _fresh = _expecting = false;
    _failed = 0;
  }
}
