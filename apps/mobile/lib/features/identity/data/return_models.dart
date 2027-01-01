import 'ride_models.dart';
import 'vehicle_photo_models.dart';

/// K116: what was left in the car, in one word of this list. It is all the driver reads of it.
const lostObjects = ['phone', 'bag', 'wallet', 'keys', 'papers', 'clothes', 'other'];

const returnStates = {'asked', 'found', 'not_found', 'priced', 'paid', 'on_way', 'arrived', 'disputed', 'delivered', 'refunded', 'cancelled'};
const _needed = {'returnId', 'incidentId', 'reservationKind', 'reservationId', 'viewerRole', 'state', 'askedAt', 'changedAt'};
const _allowed = {..._needed, 'object', 'placesLeft', 'place', 'distanceKm', 'minutes', 'priceXaf', 'priceExpiresAt', 'afterCurrentRide', 'code',
  'driverPosition', 'driverXaf', 'codeTriesLeft', 'waitUntil', 'endedBy', 'endedAt'};
final _uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');
final _sixDigits = RegExp(r'^[0-9]{6}$');

/// K116 (founder, 31 December 2026): the driver comes back with what was left in his car, and the client pays that way. What
/// this person may read at this moment, and nothing more: the rest is absent, never null.
class ReturnView {
  const ReturnView({required this.returnId, required this.incidentId, required this.reservationKind, required this.reservationId,
      required this.viewerRole, required this.state, required this.askedAt, required this.changedAt, this.object, this.placesLeft, this.place,
      this.distanceKm, this.minutes, this.priceXaf, this.priceExpiresAt, this.afterCurrentRide = false, this.code, this.driverPosition,
      this.driverXaf, this.codeTriesLeft, this.waitUntil, this.endedBy, this.endedAt});

  final String returnId, incidentId, reservationKind, reservationId, viewerRole, state;
  final DateTime askedAt, changedAt;
  /// One of [lostObjects]; null when the client did not say.
  final String? object;
  /// The client's: how many places may still be tried, where he wants it, how far, how long and how much.
  final int? placesLeft, distanceKm, minutes, priceXaf;
  final RidePoint? place, driverPosition;
  final DateTime? priceExpiresAt;
  /// The driver first ends the ride he is on.
  final bool afterCurrentRide;
  /// The client's six digits, once paid.
  final String? code;
  final int? driverXaf, codeTriesLeft;
  /// Until when the driver waits, once there.
  final DateTime? waitUntil;
  /// 'code', 'client', 'driver', 'assistance' or 'time'.
  final String? endedBy;
  final DateTime? endedAt;

  bool get isClient => viewerRole == 'client';
  bool get over => const {'delivered', 'refunded', 'cancelled'}.contains(state);
  /// From the payment to the hand-over: the driver is given no other ride.
  bool get goingOn => const {'paid', 'on_way', 'arrived'}.contains(state);
  /// The six digits would still end it.
  bool get byCode => isClient ? code != null : codeTriesLeft != null;

  static ReturnView parse(Object? value) {
    try {
      return _parse(value);
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }

  static List<ReturnView> parseList(Object? value) {
    try {
      if (value is! List || value.length > 20) throw const FormatException();
      return List.unmodifiable(value.map(_parse));
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }

  static ReturnView _parse(Object? value) {
    if (value is! Map<String, dynamic> || !value.keys.every(_allowed.contains) || !_needed.every(value.containsKey)) throw const FormatException();
    T? read<T>(String key, T Function(Object? v) as) => value.containsKey(key) ? as(value[key]) : null;
    String id(Object? v) => v is String && _uuid.hasMatch(v) ? v : throw const FormatException();
    String one(Object? v, Iterable<String> of) => v is String && of.contains(v) ? v : throw const FormatException();
    int whole(Object? v, int max, [int min = 0]) => v is int && v >= min && v <= max ? v : throw const FormatException();
    DateTime at(Object? v) => v is String && v.endsWith('Z') ? DateTime.parse(v).toUtc() : throw const FormatException();
    final state = one(value['state'], returnStates), role = one(value['viewerRole'], const {'client', 'driver'});
    final view = ReturnView(
      returnId: id(value['returnId']), incidentId: id(value['incidentId']), reservationId: id(value['reservationId']),
      reservationKind: one(value['reservationKind'], const {'ride', 'voyage'}), viewerRole: role, state: state,
      askedAt: at(value['askedAt']), changedAt: at(value['changedAt']),
      object: read('object', (v) => one(v, lostObjects)),
      placesLeft: read('placesLeft', (v) => whole(v, 10)),
      place: read('place', RidePoint.parse),
      distanceKm: read('distanceKm', (v) => whole(v, 2000)),
      minutes: read('minutes', (v) => whole(v, 10000)),
      priceXaf: read('priceXaf', (v) => whole(v, 1000000, 1)),
      priceExpiresAt: read('priceExpiresAt', at),
      afterCurrentRide: read('afterCurrentRide', (v) => v is bool ? v : throw const FormatException()) ?? false,
      code: read('code', (v) => v is String && _sixDigits.hasMatch(v) ? v : throw const FormatException()),
      driverPosition: read('driverPosition', RidePoint.parse),
      driverXaf: read('driverXaf', (v) => whole(v, 1000000, 1)),
      codeTriesLeft: read('codeTriesLeft', (v) => whole(v, 10)),
      waitUntil: read('waitUntil', at),
      endedBy: read('endedBy', (v) => one(v, const {'code', 'client', 'driver', 'assistance', 'time'})),
      endedAt: read('endedAt', at),
    );
    // A price without its amount, its place or its end would be paid blind.
    if (role == 'client' && state == 'priced' && (view.priceXaf == null || view.priceExpiresAt == null || view.distanceKm == null)) throw const FormatException();
    return view;
  }

  List<Object?> get _all => [returnId, state, changedAt, object, placesLeft, place, distanceKm, minutes, priceXaf, priceExpiresAt, afterCurrentRide,
    code, driverPosition, driverXaf, codeTriesLeft, waitUntil, endedBy, endedAt];
  @override
  bool operator ==(Object other) {
    if (other is! ReturnView) return false;
    final mine = _all, theirs = other._all;
    return mine.indexed.every((e) => e.$2 == theirs[e.$1]);
  }
  @override
  int get hashCode => Object.hash(returnId, state, changedAt);
  @override
  String toString() => 'ReturnView[REDACTED]';
}
