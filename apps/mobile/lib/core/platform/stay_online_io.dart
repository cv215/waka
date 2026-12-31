import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:geolocator/geolocator.dart';

import '../presentation/language_choice.dart';
import 'stay_online_base.dart';

/// Ouimoon Chauffeur on Android: a location service with its own lasting notification, as every driving app shows.
/// Android then lets the app run, read the GPS and reach the server with the screen off or Waze in front; the page's
/// own timers go on sending the position and reading the rides. Only while online: stopped as soon as he goes offline.
class PhoneStayOnline implements StayOnline {
  const PhoneStayOnline();

  @override
  bool get reachableHidden => defaultTargetPlatform == TargetPlatform.android;

  static const channel = MethodChannel('ouimoon/stay_online');
  static StreamSubscription<Position>? _kept;
  static bool _wanted = false, _starting = false;

  @visibleForTesting
  static bool get running => _kept != null;

  @override
  Future<void> start() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    _wanted = true;
    if (_kept != null || _starting) return;
    // Android refuses, and closes the app, when such a service starts while the app is not in front: next time then.
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return;
    _starting = true;
    try {
      // False in the client app, which never declares this service.
      if (await channel.invokeMethod<bool>('ready') != true || !_wanted) return;
      _kept = Geolocator.getPositionStream(locationSettings: AndroidSettings(
        accuracy: LocationAccuracy.high,
        intervalDuration: const Duration(seconds: 10),
        // The phone's own GPS: never Google's « Location Accuracy » question again.
        forceLocationManager: true,
        foregroundNotificationConfig: ForegroundNotificationConfig(
          notificationTitle: tr('Tu es en ligne'),
          notificationText: tr('Ouimoon garde ta position pour te proposer des courses, même téléphone verrouillé.'),
          notificationChannelName: tr('En ligne'),
          notificationIcon: const AndroidResource(name: 'ouimoon_notification'),
          enableWakeLock: true,
          enableWifiLock: true,
          setOngoing: true,
        ),
      )).listen((_) {}, onError: (_) => _drop(), onDone: _drop);
    } on Object {
      _drop();
    } finally {
      _starting = false;
    }
  }

  /// GPS turned off, for example: the next position sent with the app in front starts it again.
  static void _drop() {
    final kept = _kept;
    _kept = null;
    unawaited(kept?.cancel().catchError((Object _) {}));
  }

  @override
  Future<void> stop() async {
    _wanted = false;
    rideGone();
    _drop();
  }

  @override
  void newRide(String title, String text, Duration left, {bool call = false}) => _send('newRide', {'title': title, 'text': text,
    'stop': tr('Arrêter la sonnerie'), 'ms': left.inMilliseconds, 'call': call});

  @override
  void rideGone() => _send('rideGone');

  @override
  void callGone() => _send('callGone');

  static void _send(String method, [Object? arguments]) {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    unawaited(channel.invokeMethod<void>(method, arguments).catchError((Object _) {}));
  }
}
