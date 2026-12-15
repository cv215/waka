// The public Mapbox token (pk.…) of this build: without one the app keeps Google's map. In a browser it is served beside
// the page (maps-config.js, from the private store of the computer that builds it); on a phone it is given at the build.
export 'mapbox_token_io.dart' if (dart.library.js_interop) 'mapbox_token_web.dart';
