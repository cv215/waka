// The position in a browser, read from the browser itself; nothing on a phone app (the geolocator plugin does it there).
export 'browser_location_base.dart';
export 'browser_location_io.dart' if (dart.library.js_interop) 'browser_location_web.dart';
