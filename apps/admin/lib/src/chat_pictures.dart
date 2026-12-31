import 'dart:typed_data';

/// A picture chosen for a message, already made smaller by the browser. [bytes]: a JPEG or a PNG.
class ChatPicture {
  const ChatPicture(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
  String get type => bytes.length > 1 && bytes[0] == 0xFF && bytes[1] == 0xD8 ? 'image/jpeg' : 'image/png';
}

/// What came out of the device's chooser: the pictures ready to leave, and how many could not be read.
class ChosenPictures {
  const ChosenPictures(this.pictures, {this.unreadable = 0});
  final List<ChatPicture> pictures;
  final int unreadable;
}

/// Opens the device's picture chooser (the camera too, on a phone).
typedef PicturePicker = Future<ChosenPictures> Function(int most);

/// What the server takes at most.
const chatPictureMaxBytes = 10 * 1024 * 1024;
