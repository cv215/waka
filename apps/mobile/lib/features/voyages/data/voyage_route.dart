import '../../home/data/connection_zone.dart';
import '../../identity/data/ride_models.dart';
import '../../identity/data/voyage_models.dart';

/// A trip between two towns, to open the Voyages tab on (founder, 15 December 2026: « un bouton de redirection pour la
/// catégorie voyage en plus de la proposition de liaison entre les deux villes concernées »). A town that is not known
/// stays empty: the person writes it.
class VoyageRoute {
  const VoyageRoute({this.from = '', this.to = '', this.near = false});
  final String from, to;
  /// At least one point is outside its town (a village, a point on a road): the town is the nearest one, and it is said.
  final bool near;
  bool get complete => from.isNotEmpty && to.isNotEmpty;

  /// The towns of a ride's two points, worked out on the phone (no question to Google). The same town on both sides is
  /// no trip between towns: nothing is proposed.
  factory VoyageRoute.between(RidePoint origin, RidePoint destination) {
    final a = rideTown(origin.latitude, origin.longitude), b = rideTown(destination.latitude, destination.longitude);
    if (a != null && b != null && a.code == b.code) return const VoyageRoute();
    return VoyageRoute(from: a == null ? '' : townLabel(a.code), to: b == null ? '' : townLabel(b.code),
        near: (a != null && !a.inside) || (b != null && !b.inside));
  }
}

/// A stop matches what is searched: the text is part of its name, or both name the same town (« Yaoundé » finds a
/// driver's « Yaounde Mvan » and « Yde »).
bool _stopMatches(String place, String search) {
  if (place.toLowerCase().contains(search.toLowerCase())) return true;
  final town = search.contains(RegExp(r'\s')) ? null : townCode(search);
  return town != null && townCode(place) == town;
}

/// The stops a voyage serves for this search: the first one matching the departure, a later one matching the arrival;
/// null when it does not go that way. An empty text matches any stop.
(int, int)? voyageSection(VoyageView voyage, String from, String to) {
  final start = from.trim(), end = to.trim(), stops = voyage.stops;
  final a = start.isEmpty ? 0 : stops.indexWhere((s) => _stopMatches(s.place, start));
  if (a < 0 || a == stops.length - 1) return null;
  if (end.isEmpty) return (a, stops.length - 1);
  for (var b = a + 1; b < stops.length; b++) {
    if (_stopMatches(stops[b].place, end)) return (a, b);
  }
  return null;
}

/// The server sends the 50 earliest voyages at most: with that many, a route not among them may still exist.
const maxUpcomingVoyages = 50;

/// What the published voyages really say of a route: the next departure with a free seat, or that all are full, or that
/// there is none; [unknown] when the list is not complete.
enum RouteDepartures { available, full, none, unknown }

({RouteDepartures state, DateTime? at, int? priceXaf}) nextDeparture(List<VoyageView> voyages, VoyageRoute route) => departuresOf([
      for (final voyage in voyages)
        if (voyageSection(voyage, route.from, route.to) case (final a, final b)) (voyage, a, b),
    ], complete: voyages.length < maxUpcomingVoyages);

/// The same, from the voyages of a route already found with their section (K80: by the server); [complete]: all of them.
({RouteDepartures state, DateTime? at, int? priceXaf}) departuresOf(Iterable<(VoyageView, int, int)> found, {required bool complete}) {
  DateTime? at;
  int? price;
  var full = false;
  for (final (voyage, a, b) in found) {
    if ((voyage.availableSeats['$a-$b'] ?? 0) < 1) {
      full = true;
    } else if (at == null || voyage.stops[a].plannedAt.isBefore(at)) {
      at = voyage.stops[a].plannedAt;
      price = voyage.prices['$a-$b'];
    }
  }
  final state = at != null ? RouteDepartures.available
      : !complete ? RouteDepartures.unknown
      : full ? RouteDepartures.full : RouteDepartures.none;
  return (state: state, at: at, priceXaf: price);
}
