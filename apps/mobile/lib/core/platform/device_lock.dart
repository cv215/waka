// The phone's face, fingerprint or code, asked before the money leaves and, if the person wants it, at the opening
// (founder, 25 December 2026). On the website there is nothing to ask with.
import 'device_lock_base.dart';
import 'device_lock_io.dart' if (dart.library.js_interop) 'device_lock_web.dart';

export 'device_lock_base.dart';
export 'device_lock_io.dart' if (dart.library.js_interop) 'device_lock_web.dart';

/// This phone's lock; the checks put their own.
DeviceLock deviceLock = const PhoneDeviceLock();
