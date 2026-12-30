import 'vehicle_photo_models.dart';

/// Founder, 22 December 2026: the money of a seat on board waits for the arrival, and where the passengers join the car,
/// together at a stop or at home. Every answer is read strictly: an unknown shape is refused.
Never _bad() => throw const PhotoProblem(PhotoFailure.invalidResponse);
Map<String, dynamic> _fields(Object? value, Set<String> needed, [Set<String> optional = const {}]) =>
    value is Map<String, dynamic> && needed.every(value.containsKey) && value.keys.every((k) => needed.contains(k) || optional.contains(k))
        ? value : _bad();
DateTime? _at(Object? value) => value == null ? null
    : value is String && value.endsWith('Z') ? DateTime.tryParse(value)?.toUtc() ?? _bad() : _bad();
String? _place(Object? value) => value == null ? null : value is String && value.isNotEmpty && value.length <= 400 ? value : _bad();
final _uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');

/// 'riding', 'asked' (« Es-tu bien arrivé ? ») or 'paid'. [advanceXaf]: what the driver received at boarding, for him alone.
class VoyageArrival {
  const VoyageArrival(this.state, this.dueAt, {this.confirmable = false, this.advanceXaf});
  final String state;
  /// When the driver is paid if the passenger says nothing; null while nobody declared the arrival.
  final DateTime? dueAt;
  final bool confirmable;
  final int? advanceXaf;

  static VoyageArrival? parse(Object? value) {
    if (value == null) return null;
    final m = _fields(value, {'state', 'declaredAt', 'dueAt'}, {'confirmable', 'advanceXaf'});
    final confirmable = m['confirmable'], advance = m['advanceXaf'];
    if (!const {'riding', 'asked', 'paid'}.contains(m['state']) || confirmable != null && confirmable is! bool ||
        advance != null && (advance is! int || advance < 0)) {
      _bad();
    }
    _at(m['declaredAt']);
    return VoyageArrival(m['state'] as String, _at(m['dueAt']), confirmable: confirmable == true, advanceXaf: advance as int?);
  }
}

/// The driver's money that waits for the arrival of his passengers.
class VoyageMoney {
  const VoyageMoney(this.totalXaf, this.seats);
  final int totalXaf, seats;

  static VoyageMoney parse(Object? value) {
    final m = _fields(value, {'totalXaf', 'seats'}), total = m['totalXaf'], seats = m['seats'];
    return total is int && total >= 0 && seats is int && seats >= 0 ? VoyageMoney(total, seats) : _bad();
  }
}

/// A passenger's request to be picked up: 'asked', 'accepted', 'refused' or 'withdrawn'.
class VoyagePickup {
  const VoyagePickup(this.reservationId, this.state, this.place, this.pickupAt);
  final String reservationId, state;
  final String? place;
  final DateTime? pickupAt;

  static VoyagePickup parse(Object? value) {
    final m = _fields(value, {'reservationId', 'state', 'place', 'askedAt', 'pickupAt'}), id = m['reservationId'], at = _at(m['pickupAt']);
    if (id is! String || !_uuid.hasMatch(id) || !const {'asked', 'accepted', 'refused', 'withdrawn'}.contains(m['state']) ||
        (m['state'] == 'accepted') != (at != null)) {
      _bad();
    }
    return VoyagePickup(id, m['state'] as String, _place(m['place']), at);
  }
}

/// What the passenger of a paid seat reads: the driver's own words for the meeting place, and his request.
class SeatMeeting {
  const SeatMeeting(this.place, this.pickup, this.askable);
  final String? place;
  final VoyagePickup? pickup;
  final bool askable;

  static SeatMeeting parse(Object? value) {
    final m = _fields(value, {'place', 'pickup', 'askable'}), askable = m['askable'], pickup = m['pickup'];
    return askable is bool ? SeatMeeting(_place(m['place']), pickup == null ? null : VoyagePickup.parse(pickup), askable) : _bad();
  }
}

/// What the driver reads: his meeting place at each stop (its index), and the requests of his paid passengers.
class DriverMeetings {
  const DriverMeetings(this.places, this.pickups);
  final Map<int, String> places;
  final List<VoyagePickup> pickups;

  static DriverMeetings parse(Object? value) {
    final m = _fields(value, {'meetings', 'pickups'}), meetings = m['meetings'], pickups = m['pickups'];
    if (meetings is! List || meetings.length > 6 || pickups is! List || pickups.length > 100) _bad();
    final places = <int, String>{};
    for (final one in meetings) {
      final x = _fields(one, {'stopIndex', 'place'}), index = x['stopIndex'], place = _place(x['place']);
      if (index is! int || index < 0 || index > 5 || place == null) _bad();
      places[index] = place;
    }
    return DriverMeetings(Map.unmodifiable(places), List.unmodifiable(pickups.map(VoyagePickup.parse)));
  }
}
