/// Nothing to open outside a browser.
void prepareNewRideAlert() {}

/// The phone rings through PhoneStayOnline.newRide, which also works with the screen off: Flutter's own alert sound is
/// ignored by Android and iPhone, and its vibration needs a lit screen (15 December 2026). Nothing more here.
bool newRideAlert() => false;
