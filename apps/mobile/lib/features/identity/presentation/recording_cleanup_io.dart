import 'dart:io';

/// Deletes the camera's temporary recording; a file already gone is fine.
Future<void> deleteRecording(String path) async {
  try {
    final file = File(path);
    if (await file.exists()) await file.delete();
  } on FileSystemException {
    // Left to the system's cache cleaning.
  }
}
