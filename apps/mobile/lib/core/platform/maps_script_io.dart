/// On a phone the map is part of the app: always there.
bool get mapsScriptLoaded => true;

void startMapsScript() {}

Future<void> mapsScriptReady() async {}

/// A phone's map always turns and tilts; its camera is moved by the map's own controller.
bool turningMap(int mapId) => true;

bool moveDrivingMap(int mapId, {required double latitude, required double longitude, required double zoom,
    required double tilt, required double heading}) => false;
