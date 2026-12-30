import 'package:camera/camera.dart';
import 'package:flutter/widgets.dart';

import 'recording_cleanup.dart';

/// Why the camera could not be opened: none on this phone, or the person (or the phone's settings) refused it.
enum CameraTrouble { none, denied, failed }

class CameraUnavailable implements Exception {
  const CameraUnavailable(this.trouble);
  final CameraTrouble trouble;
}

/// The front camera for the identity video, behind a small interface so the screen can be tested without a device.
abstract class IdentityCamera {
  /// Opens the camera; throws [CameraUnavailable].
  Future<void> open();
  /// The live picture, with [overlay] drawn over it.
  Widget preview(Widget overlay);
  Future<void> start();
  /// The recording's bytes; its temporary file is deleted from the phone once read.
  Future<List<int>> stop();
  Future<void> close();
}

typedef IdentityCameraFactory = IdentityCamera Function();

IdentityCamera deviceIdentityCamera() => DeviceIdentityCamera();

/// 720p at about 2.5 Mbit/s and without sound: 20 seconds stay near 6 MB, under the server's 10 MB.
class DeviceIdentityCamera implements IdentityCamera {
  CameraController? _controller;

  @override
  Future<void> open() async {
    final List<CameraDescription> cameras;
    try {
      cameras = await availableCameras();
    } on CameraException catch (error) {
      throw CameraUnavailable(_trouble(error));
    }
    if (cameras.isEmpty) throw const CameraUnavailable(CameraTrouble.none);
    final front = cameras.firstWhere((c) => c.lensDirection == CameraLensDirection.front, orElse: () => cameras.first);
    final controller = CameraController(front, ResolutionPreset.high, enableAudio: false, fps: 30, videoBitrate: 2500000);
    try {
      await controller.initialize();
    } on CameraException catch (error) {
      await controller.dispose();
      throw CameraUnavailable(_trouble(error));
    }
    _controller = controller;
  }

  static CameraTrouble _trouble(CameraException error) => switch (error.code) {
    'CameraAccessDenied' || 'CameraAccessDeniedWithoutPrompt' || 'CameraAccessRestricted' || 'cameraPermission' => CameraTrouble.denied,
    'cameraNotFound' || 'notFound' => CameraTrouble.none,
    _ => CameraTrouble.failed,
  };

  @override
  Widget preview(Widget overlay) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return const SizedBox.shrink();
    return CameraPreview(controller, child: overlay);
  }

  @override
  Future<void> start() async {
    final controller = _controller;
    if (controller == null) throw const CameraUnavailable(CameraTrouble.failed);
    try {
      await controller.prepareForVideoRecording();
      await controller.startVideoRecording();
    } on CameraException {
      throw const CameraUnavailable(CameraTrouble.failed);
    }
  }

  @override
  Future<List<int>> stop() async {
    final controller = _controller;
    if (controller == null || !controller.value.isRecordingVideo) throw const CameraUnavailable(CameraTrouble.failed);
    final XFile file;
    try {
      file = await controller.stopVideoRecording();
    } on CameraException {
      throw const CameraUnavailable(CameraTrouble.failed);
    }
    try {
      return await file.readAsBytes();
    } finally {
      await deleteRecording(file.path);
    }
  }

  @override
  Future<void> close() async {
    final controller = _controller;
    _controller = null;
    if (controller == null) return;
    try {
      if (controller.value.isRecordingVideo) {
        final file = await controller.stopVideoRecording();
        await deleteRecording(file.path);
      }
    } on CameraException {
      // Closing anyway.
    }
    await controller.dispose();
  }
}
