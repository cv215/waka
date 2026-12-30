import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

int _next = 0;

/// The video plays inside the administration, from memory only: never saved on the computer, never opened in another
/// tab, without sound (it is recorded without), and the address in memory is freed when the page is left.
class IdentityVideoPlayer extends StatefulWidget {
  const IdentityVideoPlayer({super.key, required this.bytes, required this.contentType, this.aspectRatio = 3 / 4});
  final Uint8List bytes;
  final String contentType;
  /// The box the video fits in, whole (a phone may record turned: the player turns it back).
  final double aspectRatio;
  @override
  State<IdentityVideoPlayer> createState() => _IdentityVideoPlayerState();
}

class _IdentityVideoPlayerState extends State<IdentityVideoPlayer> {
  late final String _url;
  late final String _view = 'ouimoon-identity-video-${_next++}';

  @override
  void initState() {
    super.initState();
    final blob = web.Blob(<web.BlobPart>[widget.bytes.toJS].toJS, web.BlobPropertyBag(type: widget.contentType));
    _url = web.URL.createObjectURL(blob);
    ui_web.platformViewRegistry.registerViewFactory(_view, (int _) {
      final video = web.HTMLVideoElement()
        ..src = _url
        ..controls = true
        ..muted = true
        ..playsInline = true
        ..preload = 'auto';
      // No download, no picture-in-picture, no casting from the player's own menu.
      video.setAttribute('controlsList', 'nodownload noremoteplayback');
      video.disablePictureInPicture = true;
      video.style
        ..width = '100%'
        ..height = '100%'
        ..objectFit = 'contain'
        ..backgroundColor = '#000';
      return video;
    });
  }

  @override
  void dispose() {
    web.URL.revokeObjectURL(_url);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AspectRatio(aspectRatio: widget.aspectRatio, child: HtmlElementView(viewType: _view));
}
