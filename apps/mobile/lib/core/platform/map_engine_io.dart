import 'package:flutter/foundation.dart';

/// The Android app draws MapLibre's map itself; it is the only phone app shipped.
bool get drawsMapLibre => defaultTargetPlatform == TargetPlatform.android;
