import 'speech_io.dart';

/// The driver touched « En ligne » or goes on driving: the phone's voice wakes up now, so that the first ride is told in full.
void prepareNewRideAlert() => prepareDriverVoice();

/// The phone rings through PhoneStayOnline.newRide, which also works with the screen off: Flutter's own alert sound is
/// ignored by Android and iPhone, and its vibration needs a lit screen (15 December 2026). Nothing more here.
bool newRideAlert() => false;
