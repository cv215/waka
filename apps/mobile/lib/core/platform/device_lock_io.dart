import 'package:flutter/services.dart';

import 'device_lock_base.dart';

/// Android asks by itself (MainActivity.kt): the face, the fingerprint or, without them, the phone's code.
class PhoneDeviceLock implements DeviceLock {
  const PhoneDeviceLock();

  static const channel = MethodChannel('ouimoon/device_lock');

  @override
  Future<bool> ready() async {
    try {
      return await channel.invokeMethod<bool>('ready') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<DeviceLockAnswer> confirm(String title, String reason) async {
    try {
      return switch (await channel.invokeMethod<String>('confirm', {'title': title, 'reason': reason})) {
        'confirmed' => DeviceLockAnswer.confirmed,
        'none' => DeviceLockAnswer.none,
        // Never a yes that the phone did not say.
        _ => DeviceLockAnswer.refused,
      };
    } on MissingPluginException {
      // Not the Android app: nothing here can ask.
      return DeviceLockAnswer.none;
    } on PlatformException {
      return DeviceLockAnswer.refused;
    }
  }
}
