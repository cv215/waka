import 'dart:typed_data';

/// A picture chosen for a message, already made smaller by the browser. [bytes]: a JPEG or a PNG.
class ChatPicture {
  const ChatPicture(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
  String get type => bytes.length > 1 && bytes[0] == 0xFF && bytes[1] == 0xD8 ? 'image/jpeg' : 'image/png';
}

/// What came out of the device's chooser: the pictures ready to leave, how many could not be read, and how many were too many.
class ChosenPictures {
  const ChosenPictures(this.pictures, {this.unreadable = 0, this.tooMany = 0});
  final List<ChatPicture> pictures;
  final int unreadable, tooMany;
}

/// Opens the device's picture chooser (the camera too, on a phone). [reading] is called once something was chosen: an older
/// browser never says that the chooser was closed with nothing.
typedef PicturePicker = Future<ChosenPictures> Function(int most, void Function() reading);

/// What the server takes at most.
const chatPictureMaxBytes = 10 * 1024 * 1024;
