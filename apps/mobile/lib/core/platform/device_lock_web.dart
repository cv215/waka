import 'device_lock_base.dart';

/// The website: a browser page has no phone lock to ask for.
class PhoneDeviceLock implements DeviceLock {
  const PhoneDeviceLock();

  @override
  Future<bool> ready() async => false;

  @override
  Future<DeviceLockAnswer> confirm(String title, String reason) async => DeviceLockAnswer.none;
}
