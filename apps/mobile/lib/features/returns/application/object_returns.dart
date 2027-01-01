import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;

import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/return_models.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../rides/application/screen_changes.dart';

/// K116 (founder, 31 December 2026): the returns of this account, once for the whole app. Read again when the server says that
/// something moved, while one goes on and a screen shows it, or while a reading got no answer. The rest of the time: what the
/// screens ask, and the phone of a driver ([drives], [heard]).
class ObjectReturns extends ChangeNotifier {
  ObjectReturns._(this._login);
  static final _ofLogin = Expando<ObjectReturns>();
  static ObjectReturns of(LoginFlow login) => _ofLogin[login] ??= ObjectReturns._(login);

  static const _retry = Duration(seconds: 15), _most = Duration(minutes: 1);

  final LoginFlow _login;
  List<ReturnView> _all = const [];
  LiveRefresh? _live;
  Timer? _rounds;
  /// [_failed]: readings without an answer, one after the other.
  int _asked = 0, _shown = 0, _readings = 0, _failed = 0;

  /// Newest first; those that ended this week too.
  List<ReturnView> get all => _all;
  /// Grows with each answer of the server: before the first one, an empty list says nothing.
  int get readings => _readings;
  ReturnView? byId(String id) => _all.where((r) => r.returnId == id).firstOrNull;
  /// The one under way for this trip, else the last one.
  ReturnView? ofTrip(String kind, String reservationId) {
    final mine = _all.where((r) => r.reservationKind == kind && r.reservationId == reservationId);
    return mine.where((r) => !r.over).firstOrNull ?? mine.firstOrNull;
  }

  /// The one this driver is paid to bring back, if any: no other ride is offered to him meanwhile.
  /// Two paid in the same second: the one he left for comes first.
  ReturnView? get driven {
    final mine = _all.where((r) => !r.isClient && r.goingOn);
    return mine.where((r) => r.state != 'paid').firstOrNull ?? mine.firstOrNull;
  }

  (LoginSession, String)? _who() {
    final session = _login.session, client = _login.clientInstance;
    return !_login.confirmedNow || session == null || client == null ? null : (session, client);
  }

  Future<Reading> read() async {
    final gateway = _login.gateway;
    if (gateway is! ReturnGateway) return Reading.answered;
    final asked = ++_asked, who = _who();
    if (who == null) {
      _show(asked, const []);
      return Reading.answered;
    }
    try {
      final list = await (gateway as ReturnGateway).myReturns(who.$1, who.$2);
      // Somebody else signed in on this phone while the answer was on its way: it is not theirs.
      if (_login.session?.accountId == who.$1.accountId) _show(asked, list);
      return Reading.answered;
    } on PhotoProblem catch (problem) {
      final reading = Reading.of(problem.failure);
      if (reading != Reading.answered && asked == _asked && _login.session?.accountId == who.$1.accountId) {
        _failed++;
        _follow();
      }
      return reading;
    }
  }

  /// A client who looks for something opens a return while the page of his driver is already there: read again, unless one goes
  /// on, which is followed by itself.
  void heard() {
    if (hasListeners && _failed == 0 && _all.every((r) => r.over)) unawaited(read());
  }

  /// The phone of a driver, whatever its screen, as long as one listens: two minutes at most without the word of the server, out
  /// of the fifteen he has to answer. Nothing leaves a hidden app.
  void drives() {
    if (!hasListeners) return;
    _rounds ??= Timer.periodic(const Duration(minutes: 2), (_) {
      const away = {AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.detached};
      if (!away.contains(WidgetsBinding.instance.lifecycleState)) heard();
    });
  }

  /// One of them alone, as often as its screen needs it (the car on its way).
  Future<void> readOne(String id) => _one((gateway, session, client) => gateway.returnView(session, client, id));

  Future<ReturnView> answer(String id, {required bool found, RidePoint? at}) =>
      _one((gateway, session, client) => gateway.answerReturn(session, client, id, found, at));
  Future<ReturnView> price(String id, RidePoint place) => _one((gateway, session, client) => gateway.priceReturn(session, client, id, place));
  Future<ReturnView> drive(String id, String action, [String? code]) =>
      _one((gateway, session, client) => gateway.driverReturnAction(session, client, id, action, code));
  Future<ReturnView> ask(String id, String action) => _one((gateway, session, client) => gateway.clientReturnAction(session, client, id, action));

  Future<List<RidePoint>?> way(String id) async {
    final gateway = _login.gateway, who = _who();
    if (gateway is! ReturnGateway || who == null) return null;
    return (gateway as ReturnGateway).returnWay(who.$1, who.$2, id);
  }

  Future<ReturnView> _one(Future<ReturnView> Function(ReturnGateway gateway, LoginSession session, String client) call) async {
    final gateway = _login.gateway, who = _who();
    if (gateway is! ReturnGateway || who == null) throw const PhotoProblem(PhotoFailure.denied);
    final asked = ++_asked, fresh = await call(gateway as ReturnGateway, who.$1, who.$2);
    if (_login.session?.accountId != who.$1.accountId) throw const PhotoProblem(PhotoFailure.denied);
    // A list read before this answer never puts the former state back.
    _show(asked, [for (final r in _all) r.returnId == fresh.returnId ? fresh : r, if (byId(fresh.returnId) == null) fresh], whole: false);
    return fresh;
  }

  void _show(int asked, List<ReturnView> list, {bool whole = true}) {
    if (asked < _shown || !hasListeners) return;
    _shown = asked;
    if (whole) { _readings++; _failed = 0; }
    final same = listEquals(list, _all);
    _all = list;
    _follow();
    if (!same || whole && _readings == 1) notifyListeners();
  }

  void _follow() {
    if (!hasListeners || _failed == 0 && _all.every((r) => r.over)) return _live?.stop();
    final live = _live ??= LiveRefresh(login: _login, parts: const {'rides'}, every: _retry, quiet: _most, read: (_) => read());
    live.start();
    if (_failed > 0) live.readIn(LiveRefresh.afterRefusals(_failed, _retry, _most));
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
    _rounds?.cancel();
    _rounds = null;
    _all = const [];
    _readings = _failed = 0;
  }
}
