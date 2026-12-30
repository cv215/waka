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

  final LoginFlow _login;
  List<AfterRideView> _open = const [];
  /// What this person has already looked at: messages, then the ring.
  final Map<String, (int, DateTime?)> _seen = {};
  final _sinceRead = Stopwatch();
  AfterRideView? _rang;
  LiveRefresh? _live;
  int _asked = 0, _shown = 0;

  List<AfterRideView> get open => _open;
  AfterRideView? ride(String? id) => _open.where((r) => r.reservationId == id).firstOrNull;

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

  Future<Reading> read() async {
    final gateway = _login.gateway, session = _login.session, client = _login.clientInstance;
    if (gateway is! AfterRideGateway) return Reading.answered;
    final asked = ++_asked;
    if (!_login.confirmedNow || session == null || client == null) {
      _show(asked, const []);
      return Reading.answered;
    }
    try {
      _show(asked, await (gateway as AfterRideGateway).afterRides(session, client));
      return Reading.answered;
    } on PhotoProblem catch (problem) {
      return Reading.of(problem.failure);
    }
  }

  void _show(int asked, List<AfterRideView> list) {
    if (asked < _shown || !hasListeners) return;
    _shown = asked;
    for (final r in list) {
      final before = ride(r.reservationId), seen = _seen[r.reservationId];
      // He wrote back since: the messages are counted again from there.
      if (seen != null && seen.$1 > r.waitingMessages) _seen[r.reservationId] = (r.waitingMessages, seen.$2);
      final rang = r.lastRingAt;
      if (before != null && !r.isClient && rang != null && _sinceRead.elapsed < _watched
          && (before.lastRingAt == null || rang.isAfter(before.lastRingAt!)) && newRing(r)) {
        _rang = r;
      }
    }
    _sinceRead..reset()..start();
    final same = listEquals(list, _open);
    _open = list;
    _follow();
    if (!same || _rang != null) notifyListeners();
  }

  void _follow() {
    if (_open.isEmpty || !hasListeners) return _live?.stop();
    final live = _live ??= LiveRefresh(login: _login, parts: const {'rides'}, every: const Duration(seconds: 15),
        quiet: const Duration(minutes: 1), read: (_) => read());
    live.start();
    final left = _open.map((r) => r.openUntil).reduce((a, b) => a.isBefore(b) ? a : b).difference(DateTime.now());
    if (left > Duration.zero) live.readIn(left + const Duration(seconds: 1));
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
    _open = const [];
    _seen.clear();
    _rang = null;
  }
}
