/// Nothing to do on a phone: the map's own margins keep its sources in sight.
void liftMapSources(double pixels) {}

/// A phone's map shows its sources as a small button inside its own margins: nothing to keep free above them.
double mapSourcesHeight() => 0;

/// A phone's map has only its button: nothing to fold.
bool foldMapSources() => true;

/// On a phone the map is under Flutter's panels, for the eye and for the finger: nothing to hide.
void writeMapSourcesCovered(bool covered) {}
