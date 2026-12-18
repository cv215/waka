import '../../../core/geo/polyline.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../identity/data/ride_models.dart';

/// K70 (founder, 18 December 2026: « Oui, développe-le »): one manoeuvre of the driver's voice guide, computed by our own
/// engine on OpenStreetMap, never by Google or Mapbox. [kind]: depart, continue, turn, slight, sharp, uturn, keep, ramp,
/// exit, merge, roundabout, ferry, stop (his client's meeting point) or arrive. [along]: metres from the start of the road.
class GuideStep {
  const GuideStep(this.kind, this.side, this.exit, this.street, this.at, this.along);
  final String kind;
  /// left, right, straight or null.
  final String? side;
  /// The exit to take at a roundabout.
  final int? exit;
  /// The road taken, as the map names it.
  final String? street;
  final RidePoint at;
  final double along;
  @override
  String toString() => 'GuideStep[REDACTED]';
}

/// The road of the voice guide: its shape and its manoeuvres in order; empty when there is nothing to guide.
class GuideView {
  const GuideView(this.path, this.metres, this.seconds, this.steps);
  final List<RidePoint>? path;
  final int? metres, seconds;
  final List<GuideStep> steps;
  bool get empty => path == null || path!.length < 2 || steps.isEmpty;

  static const kinds = {'depart', 'continue', 'turn', 'slight', 'sharp', 'uturn', 'keep', 'ramp', 'exit', 'merge', 'roundabout',
    'ferry', 'stop', 'arrive'};

  static GuideView parse(Object? value) {
    try {
      if (value is! Map<String, dynamic>) throw const FormatException();
      final path = value['path'], metres = value['metres'], seconds = value['seconds'], steps = value['steps'];
      if (path != null && (path is! String || path.length > 20000)) throw const FormatException();
      if ((metres != null && (metres is! int || metres < 0)) || (seconds != null && (seconds is! int || seconds < 0))) {
        throw const FormatException();
      }
      if (steps is! List || steps.length > 1000) throw const FormatException();
      final read = <GuideStep>[];
      for (final s in steps) {
        if (s is! Map<String, dynamic>) throw const FormatException();
        final kind = s['kind'], side = s['side'], exit = s['exit'], street = s['street'], along = s['along'];
        if (kind is! String || (side != null && side is! String) || (exit != null && exit is! int) || (street != null && street is! String)
            || along is! num || along < 0) {
          throw const FormatException();
        }
        // A manoeuvre of a newer server that this app cannot say is left out, not the whole road.
        if (!kinds.contains(kind)) continue;
        read.add(GuideStep(kind, const {'left', 'right', 'straight'}.contains(side) ? side as String : null,
            exit is int && exit >= 1 && exit <= 12 ? exit : null,
            street is String && street.trim().isNotEmpty ? (street.length > 80 ? street.substring(0, 80) : street).trim() : null,
            RidePoint.parse(s['at']), along.toDouble()));
      }
      final shape = path is String ? List<RidePoint>.unmodifiable(decodePolyline(path).map((p) => RidePoint(p.$1, p.$2))) : null;
      return GuideView(shape, metres as int?, seconds as int?, List.unmodifiable(read));
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    } on PhotoProblem {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    } on ArgumentError {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}
