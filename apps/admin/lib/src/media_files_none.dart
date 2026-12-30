import 'dart:typed_data';

import 'media_files.dart';

/// Outside a browser (automated checks) there is no file chooser and nothing to save to.
Future<PickedMedia?> pickMedia(int maxBytes) async => null;
void saveMedia(String fileName, Uint8List bytes) {}
