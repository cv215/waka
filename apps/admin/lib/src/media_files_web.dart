import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'media_files.dart';

/// The browser's own file chooser, limited to PNG, JPEG and PDF. A file over [maxBytes] is not even read.
Future<PickedMedia?> pickMedia(int maxBytes) async {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = 'image/png,image/jpeg,application/pdf,.png,.jpg,.jpeg,.pdf';
  input.style.display = 'none';
  web.document.body?.append(input);
  final chosen = Completer<web.File?>();
  final listening = [
    web.EventStreamProviders.changeEvent.forTarget(input).listen((_) {
      if (!chosen.isCompleted) chosen.complete(input.files?.item(0));
    }),
    // Closing the chooser without a file (browsers that say so).
    web.EventStreamProviders.cancelEvent.forTarget(input).listen((_) {
      if (!chosen.isCompleted) chosen.complete(null);
    }),
  ];
  input.click();
  try {
    final file = await chosen.future;
    if (file == null) return null;
    if (file.size > maxBytes) return PickedMedia(file.name, file.size, null);
    final buffer = await file.arrayBuffer().toDart;
    return PickedMedia(file.name, file.size, buffer.toDart.asUint8List());
  } finally {
    for (final subscription in listening) {
      await subscription.cancel();
    }
    input.remove();
  }
}

/// A download, never a page: the bytes go out as « application/octet-stream », so no browser shows a PDF or an image
/// inside the administration.
void saveMedia(String fileName, Uint8List bytes) {
  final blob = web.Blob(<web.BlobPart>[bytes.toJS].toJS, web.BlobPropertyBag(type: 'application/octet-stream'));
  final url = web.URL.createObjectURL(blob);
  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..download = fileName;
  anchor.style.display = 'none';
  web.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
  // Some browsers start reading the file after the click returns: the address is freed a little later.
  Timer(const Duration(seconds: 30), () => web.URL.revokeObjectURL(url));
}
