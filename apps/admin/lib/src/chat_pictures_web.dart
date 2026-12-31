import 'dart:async';
import 'dart:js_interop';
import 'dart:math';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'chat_pictures.dart';

/// Long enough to read a paper on a photo, short enough for a slow connection.
const _longest = 1600;

/// The browser's own chooser: photos of any format this device can show (an iPhone's too). Each one is drawn again here as a
/// JPEG of 1 600 pixels at most, so a photo of 5 MB leaves as a few hundred kilobytes.
Future<ChosenPictures> pickPictures(int most, void Function() reading) async {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..multiple = true
    ..accept = 'image/*';
  input.style.display = 'none';
  web.document.body?.append(input);
  final chosen = Completer<List<web.File>>();
  var tooMany = 0;
  final listening = [
    web.EventStreamProviders.changeEvent.forTarget(input).listen((_) {
      final files = input.files;
      tooMany = max(0, (files?.length ?? 0) - most);
      if (!chosen.isCompleted) chosen.complete([for (var i = 0; i < (files?.length ?? 0) && i < most; i++) files!.item(i)!]);
    }),
    web.EventStreamProviders.cancelEvent.forTarget(input).listen((_) { if (!chosen.isCompleted) chosen.complete(const []); }),
  ];
  input.click();
  try {
    final pictures = <ChatPicture>[];
    var unreadable = 0;
    final files = await chosen.future;
    if (files.isNotEmpty) reading();
    for (final file in files) {
      final bytes = await _smaller(file) ?? await _asItIs(file);
      if (bytes == null) { unreadable++; } else { pictures.add(ChatPicture(file.name, bytes)); }
    }
    return ChosenPictures(pictures, unreadable: unreadable, tooMany: tooMany);
  } finally {
    for (final subscription in listening) { await subscription.cancel(); }
    input.remove();
  }
}

Future<Uint8List?> _smaller(web.File file) async {
  try {
    final image = await web.window.createImageBitmap(file).toDart;
    final ratio = min(1.0, _longest / max(image.width, image.height));
    final canvas = web.HTMLCanvasElement()
      ..width = max(1, (image.width * ratio).round())
      ..height = max(1, (image.height * ratio).round());
    final pen = canvas.getContext('2d') as web.CanvasRenderingContext2D;
    // A picture without a background (a logo) stays readable: a JPEG has no transparency.
    pen.fillStyle = '#ffffff'.toJS;
    pen.fillRect(0, 0, canvas.width, canvas.height);
    pen.imageSmoothingQuality = 'high';
    pen.drawImage(image, 0, 0, canvas.width, canvas.height);
    image.close();
    final made = Completer<web.Blob?>();
    canvas.toBlob((web.Blob? blob) { made.complete(blob); }.toJS, 'image/jpeg', 0.84.toJS);
    final blob = await made.future;
    if (blob == null || blob.type != 'image/jpeg') return null;
    return (await blob.arrayBuffer().toDart).toDart.asUint8List();
  } on Object catch (_) {
    return null; // a format this browser does not open
  }
}

/// A browser too old to draw it again: the server does it, for a JPEG or a PNG.
Future<Uint8List?> _asItIs(web.File file) async {
  if (file.size == 0 || file.size > chatPictureMaxBytes) return null;
  final bytes = (await file.arrayBuffer().toDart).toDart.asUint8List();
  final jpeg = bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8, png = bytes.length > 8 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E;
  return jpeg || png ? bytes : null;
}
