import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../../../core/platform/browser_location.dart';
import '../../identity/data/ride_models.dart';
import '../../rides/presentation/city_ride_page.dart' show browserPosition;

/// Where this phone is, only when the person already allowed it: while an emergency number is being dialled, no question of
/// the phone or of the browser may come over the call (K82). Null otherwise: the alert leaves without a position.
/// [within]: null too when the phone only knows where it is to more metres than that (« position approximative », a
/// computer). An emergency takes any place.
Future<RidePoint?> permittedPosition({double? within}) async {
  if (kIsWeb) {
    return await browserLocationState() == 'granted'
        ? browserPosition(read: ({timeout = const Duration(seconds: 10), precise = true}) => readBrowserPosition(timeout: timeout, precise: precise, within: within))
        : null;
  }
  final android = defaultTargetPlatform == TargetPlatform.android;
  try {
    final allowed = await Geolocator.checkPermission();
    if (allowed != LocationPermission.whileInUse && allowed != LocationPermission.always) return null;
    // On Android the phone's own location: Google's may show its « Location Accuracy » question.
    final p = await Geolocator.getCurrentPosition(locationSettings: android
        ? AndroidSettings(accuracy: LocationAccuracy.high, timeLimit: const Duration(seconds: 15), forceLocationManager: true)
        : const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 15)));
    return within != null && p.accuracy > within ? null : RidePoint(p.latitude, p.longitude);
  } on Exception {
    return null;
  }
}
