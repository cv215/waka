/// What the phone answered when Ouimoon asked who holds it.
enum DeviceLockAnswer {
  /// The face, the fingerprint or the phone's code was recognised.
  confirmed,
  /// Cancelled, not recognised, or the phone could not ask.
  refused,
  /// This phone has no lock at all (or this is the website): there is nothing to ask with.
  none,
}

/// The phone's own lock (founder, 25 December 2026: « le déverrouillage par paramètres biométriques »). The phone compares
/// the face or the fingerprint by itself and only answers yes or no: Ouimoon never receives either of them.
abstract class DeviceLock {
  /// True when the phone has a face, a fingerprint or a code to ask for.
  Future<bool> ready();
  Future<DeviceLockAnswer> confirm(String title, String reason);
}
