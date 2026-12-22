import 'ride_models.dart';
import 'vehicle_photo_models.dart';
import 'voyage_models.dart';

/// Audit of 21 December 2026 (K80): the voyages of a search, read by the server among all those published, page after page.
class FoundVoyage {
  const FoundVoyage(this.fromIndex, this.toIndex, this.voyage);
  /// The section that goes the way searched: from this stop to that one.
  final int fromIndex, toIndex;
  final VoyageView voyage;
}

class VoyageSearchPage {
  const VoyageSearchPage(this.voyages, this.next);
  final List<FoundVoyage> voyages;
  /// Asks for the following page; null at the end.
  final String? next;

  /// Exactly {voyages: [{fromIndex, toIndex, voyage}], next}, twenty at most.
  static VoyageSearchPage parse(Object? value) {
    const problem = PhotoProblem(PhotoFailure.invalidResponse);
    if (value is! Map<String, dynamic> || !value.keys.every(const {'voyages', 'next'}.contains)) throw problem;
    final list = value['voyages'], next = value['next'];
    if (list is! List || list.length > 20 || next != null && (next is! String || next.isEmpty || next.length > 80)) throw problem;
    return VoyageSearchPage(List.unmodifiable([
      for (final item in list)
        (() {
          if (item is! Map<String, dynamic> || item.length != 3) throw problem;
          final from = item['fromIndex'], to = item['toIndex'], voyage = VoyageView.parse(item['voyage']);
          if (from is! int || to is! int || from < 0 || to <= from || to >= voyage.stops.length) throw problem;
          return FoundVoyage(from, to, voyage);
        })(),
    ]), next as String?);
  }
}

/// What the passenger of a paid seat needs to find his car: whose, which one, its plate, where and when. Nobody else gets it.
class VoyageCar {
  const VoyageCar(this.driver, this.meetingPlace, this.meetingAt);
  final DriverCardView driver;
  final String meetingPlace;
  final DateTime meetingAt;

  static VoyageCar parse(Object? value) {
    try {
      if (value is! Map<String, dynamic> || value.length != 3) throw const FormatException();
      final place = value['meetingPlace'], at = value['meetingAt'];
      if (place is! String || place.trim().isEmpty || place.length > 80 || at is! String || !at.endsWith('Z')) throw const FormatException();
      return VoyageCar(DriverCardView.parse(value['driver']), place, DateTime.parse(at).toUtc());
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}
