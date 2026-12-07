import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

/// Connections by zone (founder, 7 December 2026). The phone sends the square of about 1 km where the app opens, a
/// hundredth of a degree, never its point; the server keeps it 30 days at most and drops it when the account closes.
const zoneCellsPerDegree = 100;

/// The square of a latitude or a longitude, as the server computes it (floor of degrees × 100). A value that is a
/// whole hundredth in decimal (3.89) can land just under it in binary (388.99999…): it counts as the whole hundredth.
int zoneCell(double degrees) {
  final scaled = degrees * zoneCellsPerDegree;
  final whole = scaled.roundToDouble();
  return ((scaled - whole).abs() < 1e-7 ? whole : scaled).floor();
}

/// Cameroon with a margin, the same bounds as the server's (ConnectionZones.MIN_LAT…).
bool zoneInCameroon(int cellLat, int cellLng) => cellLat >= 150 && cellLat <= 1320 && cellLng >= 830 && cellLng <= 1630;

/// Whether this phone may give its position. Founder, 7 December 2026: « le partage de position des chauffeurs est
/// obligatoire ».
enum LocationAccess { granted, denied, deniedForever, serviceOff }

/// [ask] shows the system's question when it may still be asked.
typedef CheckLocation = Future<LocationAccess> Function({bool ask});

Future<LocationAccess> deviceLocationAccess({bool ask = false}) async {
  try {
    if (!await Geolocator.isLocationServiceEnabled()) return LocationAccess.serviceOff;
    var permission = await Geolocator.checkPermission();
    if (ask && (permission == LocationPermission.denied || permission == LocationPermission.unableToDetermine)) {
      permission = await Geolocator.requestPermission();
    }
    return switch (permission) {
      LocationPermission.always || LocationPermission.whileInUse => LocationAccess.granted,
      LocationPermission.deniedForever => LocationAccess.deniedForever,
      _ => LocationAccess.denied,
    };
  } on Exception {
    return LocationAccess.denied;
  }
}

/// Opens the phone's location settings (the service is off) or the app's own settings (the permission was refused for
/// good). Returns false where there are none to open (a browser).
typedef OpenLocationSettings = Future<bool> Function(LocationAccess state);

Future<bool> openDeviceLocationSettings(LocationAccess state) async {
  if (kIsWeb) return false;
  try {
    return state == LocationAccess.serviceOff ? await Geolocator.openLocationSettings() : await Geolocator.openAppSettings();
  } on Exception {
    return false;
  }
}

/// What the app uses; tests replace them (test/flutter_test_config.dart) and put them back.
CheckLocation locationAccess = deviceLocationAccess;
OpenLocationSettings openLocationSettings = openDeviceLocationSettings;
