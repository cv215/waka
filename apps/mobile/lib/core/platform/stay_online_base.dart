/// Keeps a driver online when he locks his phone or opens another app (founder, 15 December 2026: « que ça fonctionne
/// téléphone éteint »). The server only offers a ride to a driver whose position is less than a minute old.
abstract class StayOnline {
  /// True when the position keeps going out with the screen off or another app in front (Ouimoon Chauffeur on Android);
  /// false on the website, where a hidden page sends nothing and the server offers no ride after a minute.
  bool get reachableHidden;
  /// Called at each position sent while online; does nothing when it already runs.
  Future<void> start();
  /// The driver goes offline or leaves the screen: the position is no longer read.
  Future<void> stop();
  /// A ride waits for his answer: the phone rings, also locked. [left]: how long he can still answer.
  /// [call]: a voice call, beside the ride and never in its place.
  void newRide(String title, String text, Duration left, {bool call = false});
  /// No ride waits for an answer any more: the phone stops ringing.
  void rideGone();
  /// The voice call rings no more.
  void callGone();
}
