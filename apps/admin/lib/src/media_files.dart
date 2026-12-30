import 'dart:typed_data';

/// A file chosen on this device for the media library. [bytes] is null when the file is too large to be read at all.
class PickedMedia {
  const PickedMedia(this.fileName, this.size, this.bytes);
  final String fileName;
  final int size;
  final Uint8List? bytes;
}

/// Opens the device's file chooser; null when nothing was chosen.
typedef MediaPicker = Future<PickedMedia?> Function(int maxBytes);

/// Saves bytes as a download, never opened in the page.
typedef MediaSaver = void Function(String fileName, Uint8List bytes);
