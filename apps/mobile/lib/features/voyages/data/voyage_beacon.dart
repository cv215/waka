import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../../core/net/single_flight.dart';
import '../../home/application/new_version.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../identity/data/voyage_live_models.dart';

enum BeaconProblem { noPosition, noNetwork }

/// The driver's car on an intercity voyage: from « Démarrer le voyage » to « Je suis arrivé », his phone sends where it is
/// while Ouimoon is open, on whatever page. Nothing is sent before, after, or signed out.
class VoyageBeacon extends ChangeNotifier {
  VoyageBeacon({this.every = const Duration(seconds: 20)});
  static final instance = VoyageBeacon();

  final Duration every;
  LoginFlow? _login;
  Future<RidePoint?> Function()? _readPosition;
  Timer? _timer;
  final _flight = SingleFlight();
  /// The voyage on the road as last read; null when this phone drives none.
  VoyageLive? live;
  BeaconProblem? problem;

  bool drives(String voyageId) => live?.voyageId == voyageId;

  void start(LoginFlow login, VoyageLive voyage, Future<RidePoint?> Function() readPosition) {
    _login = login;
    _readPosition = readPosition;
    if (drives(voyage.voyageId) && _timer != null) return;
    live = voyage;
    newVersion.busy(this, true);
    problem = null;
    _timer?.cancel();
    _timer = Timer.periodic(every, (_) => _tick());
    _tick();
    notifyListeners();
  }

  /// A newer reading of the voyage this phone drives (a stopover said): shown at once.
  void refresh(VoyageLive voyage) {
    if (!drives(voyage.voyageId)) return;
    live = voyage;
    notifyListeners();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _flight.cancel();
    if (live == null) return;
    live = null;
    newVersion.busy(this, false);
    problem = null;
    notifyListeners();
  }

  void _tick() => _flight.run(_send);

  Future<void> _send() async {
    final login = _login, voyage = live, session = login?.session, client = login?.clientInstance;
    if (login == null || voyage == null) return;
    if (session == null || client == null) return stop();
    final here = await _readPosition!();
    if (!drives(voyage.voyageId)) return; // he arrived meanwhile
    if (here == null) return _say(BeaconProblem.noPosition);
    try {
      final moved = await (login.gateway as VoyageLiveGateway).moveVoyage(session, client, voyage.voyageId, here);
      if (!drives(voyage.voyageId)) return;
      live = moved;
      problem = null;
      notifyListeners();
    } on PhotoProblem catch (refused) {
      if (!drives(voyage.voyageId)) return;
      // Ended by itself, cancelled, or signed out: nothing more to send.
      if ({PhotoFailure.notEditable, PhotoFailure.notFound, PhotoFailure.denied}.contains(refused.failure)) return stop();
      _say(BeaconProblem.noNetwork);
    }
  }

  void _say(BeaconProblem? value) {
    if (problem == value) return;
    problem = value;
    notifyListeners();
  }
}
