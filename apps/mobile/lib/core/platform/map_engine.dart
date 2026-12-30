import 'package:flutter/foundation.dart';

import 'map_engine_io.dart' if (dart.library.js_interop) 'map_engine_web.dart' as device;

/// Tests say whether the device draws our map; null: the device itself says.
@visibleForTesting
bool? mapLibreAvailableForTest;

/// Whether this device can draw our map (MapLibre): an Android phone always, a browser when WebGL works there
/// (web/flutter_bootstrap.js sets window.OUIMOON_WEBGL). Otherwise the screens keep Google's map, with our lines.
bool get mapLibreAvailable => mapLibreAvailableForTest ?? device.drawsMapLibre;
