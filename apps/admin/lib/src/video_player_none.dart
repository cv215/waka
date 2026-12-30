import 'dart:typed_data';

import 'package:flutter/material.dart';

/// Outside a browser (automated checks) the video is not played: its size is said instead.
class IdentityVideoPlayer extends StatelessWidget {
  const IdentityVideoPlayer({super.key, required this.bytes, required this.contentType, this.aspectRatio = 3 / 4});
  final Uint8List bytes;
  final String contentType;
  /// The box the video fits in, whole (a phone may record turned: the player turns it back).
  final double aspectRatio;
  @override
  Widget build(BuildContext context) => Text('Vidéo chargée ($contentType, ${(bytes.length / 1048576).toStringAsFixed(1)} Mo).');
}
