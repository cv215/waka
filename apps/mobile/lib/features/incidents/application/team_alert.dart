import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../rides/presentation/city_ride_page.dart' show ReadPosition, devicePosition;
import '../data/permitted_position.dart';

/// The paid ride or voyage seat the person is on when « Urgence » is touched.
class EmergencyTrip {
  const EmergencyTrip({required this.login, required this.kind, required this.reservationId, this.known,
      this.quietPosition = permittedPosition, this.askedPosition = devicePosition});
  final LoginFlow login;
  /// 'ride' or 'voyage'.
  final String kind, reservationId;
  /// A position this page read from the phone a moment ago, if any: it leaves with the alert, without waiting.
  final RidePoint? Function()? known;
  /// Read during a call: never asks for a permission.
  final ReadPosition quietPosition;
  /// Read after « Prévenir l'équipe Ouimoon » alone: the phone may ask its question.
  final ReadPosition askedPosition;
}

/// K82 (audit of 21 December 2026): tells the Ouimoon team that somebody is in danger, beside the emergency call and never
/// before it. The call does not wait for anything here. It goes on when the sheet is closed, tries again by itself for
/// about a minute, always with the same key, so that a lost answer never makes two alerts.
class TeamAlert extends ChangeNotifier {
  TeamAlert._(this._trip);
  EmergencyTrip _trip;

  /// One per trip for as long as the person stays signed in here: closed and opened again, the sheet says the same thing.
  static final _alerts = Expando<Map<String, TeamAlert>>();
  static TeamAlert? of(EmergencyTrip? trip) {
    final session = trip?.login.session;
    if (trip == null || session == null || trip.login.gateway is! EmergencyAlertGateway) return null;
    final all = _alerts[trip.login] ??= {};
    return all.putIfAbsent('${session.accountId} ${trip.kind} ${trip.reservationId}', () => TeamAlert._(trip)).._trip = trip;
  }

  static const _pauses = [Duration(seconds: 2), Duration(seconds: 5), Duration(seconds: 10), Duration(seconds: 20), Duration(seconds: 30)];

  String? _alertId;
  bool _sending = false;
  (String, String?)? _next;
  Completer<void>? _pause;
  RidePoint? _point;

  int _reading = 0;

  bool get sending => _sending;
  /// The phone is still looking for where it is.
  bool get locating => _reading > 0;
  /// When the server last confirmed that the team is told; null until it has.
  DateTime? toldAt;
  /// The server has the position of this phone.
  bool located = false;
  /// Why the last touch has not reached the team; [sending] with it: tried again by itself.
  PhotoProblem? problem;

  /// [called]: the number being dialled. [ask]: no call is under way, the phone may ask for the position.
  void tell({String? called, bool ask = false}) {
    final press = (randomLoginId(), called);
    if (_sending) {
      _next = press; // the last number chosen counts
      _pause?.complete();
      _pause = null;
    } else {
      unawaited(_send(press));
    }
    unawaited(_locate(ask ? _trip.askedPosition : _trip.quietPosition));
  }

  Future<void> _send((String, String?) press) async {
    _sending = true;
    problem = null;
    notifyListeners();
    var tries = 0;
    while (true) {
      final session = _trip.login.session, client = _trip.login.clientInstance;
      try {
        if (session == null || client == null) throw const PhotoProblem(PhotoFailure.denied);
        final receipt = await (_trip.login.gateway as EmergencyAlertGateway)
            .alertEmergency(session, client, press.$1, _trip.kind, _trip.reservationId, called: press.$2, at: _trip.known?.call());
        _alertId = receipt.alertId;
        toldAt = receipt.lastAt;
        located = located || receipt.positionKept;
        problem = null;
        unawaited(_sendPoint());
      } on PhotoProblem catch (refused) {
        problem = refused;
        // A refusal with a code of the server is its answer: only a missing answer is asked for again.
        final again = refused.code == null && {PhotoFailure.unavailable, PhotoFailure.uncertain, PhotoFailure.invalidResponse}.contains(refused.failure);
        if (again && tries < _pauses.length) {
          notifyListeners();
          final pause = _pause = Completer<void>(), wait = _pauses[tries++];
          final timer = Timer(wait, () { if (!pause.isCompleted) pause.complete(); });
          await pause.future;
          timer.cancel();
          if (identical(_pause, pause)) _pause = null;
          // Touched again meanwhile: that touch leaves instead, and the minute starts again.
          if (_next case final next?) { press = next; _next = null; tries = 0; }
          continue;
        }
      }
      if (_next case final next?) {
        press = next;
        _next = null;
        tries = 0;
        continue;
      }
      break;
    }
    _sending = false;
    notifyListeners();
  }

  Future<void> _locate(ReadPosition read) async {
    RidePoint? point;
    _reading++;
    try {
      point = await read();
      if (point != null) {
        _point = point;
        await _sendPoint();
      }
    } catch (_) {
      // No position: the alert stands without it.
    } finally {
      _reading--;
      notifyListeners();
    }
  }

  Future<void> _sendPoint() async {
    final alert = _alertId, point = _point;
    if (alert == null || point == null) return; // the first of the two to arrive waits for the other
    _point = null;
    for (var i = 0; i < 3; i++) {
      final session = _trip.login.session, client = _trip.login.clientInstance;
      if (session == null || client == null) return;
      try {
        await (_trip.login.gateway as EmergencyAlertGateway).locateEmergency(session, client, alert, point);
        located = true;
        return;
      } on PhotoProblem catch (refused) {
        if (refused.failure != PhotoFailure.unavailable && refused.failure != PhotoFailure.uncertain) return;
        await Future<void>.delayed(const Duration(seconds: 4));
        if (_point != null) return; // a fresher one is on its way
      }
    }
  }
}
