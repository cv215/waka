import '../../../core/geo/polyline.dart';
import 'vehicle_photo_models.dart';

/// R13 (K31, K35): city rides. Distances, prices and states come from the server; the phone only shows them.
final _uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');
final _placeId = RegExp(r'^[A-Za-z0-9_-]{10,300}$');
const searchStates = {'searching', 'matched', 'cancelled', 'expired'};
const rideStates = {'awaiting_payment', 'confirmed', 'driver_arrived', 'boarded', 'finished', 'cancelled_by_client',
  'cancelled_by_driver', 'client_absent', 'expired'};
/// A ride still in progress: the client can follow it, pay it (awaiting_payment) or cancel it before boarding.
const activeRideStates = {'awaiting_payment', 'confirmed', 'driver_arrived', 'boarded'};
/// The most people of a city ride, by the seat and VIP (founder, 25 December 2026: « 3 places derriere et une devant »). A ride
/// of five ordered before is still read.
const cityPeopleMax = 4;

/// Founder, 30 December 2026: « baisser le nombre de place de partagé à 3 places ». A group of four goes in the VIP.
const citySharedMax = 3;

Map<String, dynamic> _exact(Object? value, Set<String> fields) {
  if (value is! Map<String, dynamic> || value.length != fields.length || !value.keys.every(fields.contains)) {
    throw const FormatException();
  }
  return value;
}

String _id(Object? value) {
  if (value is! String || !_uuid.hasMatch(value)) throw const FormatException();
  return value;
}

DateTime _instant(Object? value) {
  if (value is! String || !value.endsWith('Z')) throw const FormatException();
  return DateTime.parse(value).toUtc();
}

DateTime? _instantOrNull(Object? value) => value == null ? null : _instant(value);

int _amount(Object? value, {int min = 0, int max = 1000000}) {
  if (value is! int || value < min || value > max) throw const FormatException();
  return value;
}

double _degrees(Object? value, double limit) {
  if (value is! num || value.abs() > limit) throw const FormatException();
  return value.toDouble();
}

/// A point on the map, WGS84 degrees with at most six decimals when sent.
class RidePoint {
  const RidePoint(this.latitude, this.longitude);
  final double latitude, longitude;
  static RidePoint parse(Object? value) {
    final m = _exact(value, {'latitude', 'longitude'});
    return RidePoint(_degrees(m['latitude'], 90), _degrees(m['longitude'], 180));
  }
  Map<String, Object?> toJson() => {
    'latitude': double.parse(latitude.toStringAsFixed(6)),
    'longitude': double.parse(longitude.toStringAsFixed(6)),
  };
  @override
  bool operator ==(Object other) => other is RidePoint && other.latitude == latitude && other.longitude == longitude;
  @override
  int get hashCode => Object.hash(latitude, longitude);
  @override
  String toString() => 'RidePoint[REDACTED]';
}

/// One suggestion while typing a place (K35).
class PlaceSuggestion {
  const PlaceSuggestion(this.placeId, this.mainText, this.secondaryText);
  final String placeId, mainText, secondaryText;
  static List<PlaceSuggestion> parseList(Object? value) {
    try {
      if (value is! List || value.length > 5) throw const FormatException();
      return List.unmodifiable(value.map((item) {
        final m = _exact(item, {'placeId', 'mainText', 'secondaryText'});
        final id = m['placeId'], main = m['mainText'], secondary = m['secondaryText'];
        if (id is! String || !_placeId.hasMatch(id) || main is! String || main.isEmpty || main.length > 120 ||
            secondary is! String || secondary.length > 120) {
          throw const FormatException();
        }
        return PlaceSuggestion(id, main, secondary);
      }));
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

/// K44: the two prices of a trip shown before any account (« Voir, puis compte rapide »). Computed by the server with the
/// same grid as a real quote; nothing here can be ordered: ordering asks for an account and a real price.
class PricePreview {
  const PricePreview(this.distanceMetres, this.passengerCount, this.sharedXaf, this.vipXaf);
  final int distanceMetres, passengerCount, vipXaf;

  /// Null beyond [citySharedMax] people: those seats are not sold.
  final int? sharedXaf;

  static PricePreview parse(Object? value, int passengers) {
    try {
      final m = _exact(value, {'distanceMetres', 'passengerCount', 'sharedXaf', 'vipXaf', 'currency', 'fareVersion'});
      final distance = _amount(m['distanceMetres'], min: 1, max: 100000), count = _amount(m['passengerCount'], min: 1, max: 5);
      final shared = count > citySharedMax ? null : _amount(m['sharedXaf'], min: 1), vip = _amount(m['vipXaf'], min: 1);
      final version = m['fareVersion'];
      // Founder, 15 December 2026: the whole car can cost less than three shared seats or more; it never costs less than one.
      if (m['currency'] != 'XAF' || count != passengers || (shared != null && vip * count < shared) || version is! String || version.isEmpty ||
          version.length > 64) {
        throw const FormatException();
      }
      return PricePreview(distance, count, shared, vip);
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

/// The point of a chosen place.
RidePoint parsePlaceLocation(Object? value, String placeId) {
  try {
    final m = _exact(value, {'placeId', 'latitude', 'longitude'});
    if (m['placeId'] != placeId) throw const FormatException();
    return RidePoint(_degrees(m['latitude'], 90), _degrees(m['longitude'], 180));
  } on FormatException {
    throw const PhotoProblem(PhotoFailure.invalidResponse);
  }
}

/// The road of the driver on his way to his client (the yellow line), display only: null when there is none to draw. A
/// field added later by the server is ignored, so an older page keeps working.
List<RidePoint>? parseDriverWay(Object? value) {
  try {
    return _tripShape(value is Map<String, dynamic> ? value['path'] : throw const FormatException());
  } on FormatException {
    throw const PhotoProblem(PhotoFailure.invalidResponse);
  }
}

/// The client's trip shape (drawn in blue), display only: an unreadable one is dropped, never the price or the ride.
List<RidePoint>? _tripShape(Object? value) {
  if (value == null) return null;
  if (value is! String) throw const FormatException();
  try {
    return List.unmodifiable(decodePolyline(value).map((p) => RidePoint(p.$1, p.$2)));
  } on FormatException {
    return null;
  }
}

class RideQuoteView {
  const RideQuoteView(this.quoteId, this.mode, this.passengerCount, this.distanceMetres, this.placePriceXaf, this.totalXaf,
      this.expiresAt, [this.route]);
  final String quoteId, mode;
  final int passengerCount, distanceMetres, placePriceXaf, totalXaf;
  final DateTime expiresAt;
  /// The trip by road, from the same maps call as the price, or null.
  final List<RidePoint>? route;
  static RideQuoteView parse(Object? value) {
    try {
      final m = _exact(value, {'quoteId', 'mode', 'passengerCount', 'distanceMetres', 'fareVersion', 'bandCode', 'placePriceXaf',
        'totalXaf', 'currency', 'createdAt', 'expiresAt', 'idempotentReplay', 'route'});
      if (!{'shared', 'vip'}.contains(m['mode']) || m['currency'] != 'XAF' || m['fareVersion'] is! String ||
          m['bandCode'] is! String || m['idempotentReplay'] is! bool) {
        throw const FormatException();
      }
      _instant(m['createdAt']);
      return RideQuoteView(_id(m['quoteId']), m['mode'] as String, _amount(m['passengerCount'], min: 1, max: 5),
          _amount(m['distanceMetres'], max: 200000), _amount(m['placePriceXaf'], min: 1), _amount(m['totalXaf'], min: 1),
          _instant(m['expiresAt']), _tripShape(m['route']));
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

/// Who the paying client looks for: the driver's first name, the car, its colour and plate (each may be missing).
/// [vehicleCondition] (founder, 11 December 2026): the condition of the car validated by Ouimoon, 1 Correct, 2 Bon or
/// 3 Excellent; null without one (never a level still waiting). [taxi] (same day): the driver works as a taxi, so his
/// car wears the TAXI sign. Both optional, so an older server is still understood.
class DriverCardView {
  const DriverCardView(this.firstName, this.vehicle, this.color, this.plate, [this.vehicleCondition, this.taxi = false]);
  final String? firstName, vehicle, color, plate;
  final int? vehicleCondition;
  final bool taxi;
  static DriverCardView parse(Object? value) {
    final m = _exact(value, {
      'firstName', 'vehicle', 'color', 'plate',
      if (value is Map && value.containsKey('vehicleCondition')) 'vehicleCondition',
      if (value is Map && value.containsKey('taxi')) 'taxi',
    });
    String? text(Object? v) {
      if (v == null) return null;
      if (v is! String || v.length > 80) throw const FormatException();
      return v.trim().isEmpty ? null : v.trim();
    }
    final condition = m['vehicleCondition'], taxi = m['taxi'];
    if (taxi != null && taxi is! bool) throw const FormatException();
    return DriverCardView(text(m['firstName']), text(m['vehicle']), text(m['color']), text(m['plate']),
        condition == null ? null : _amount(condition, min: 1, max: 3), taxi == true);
  }
}

class CityRideView {
  const CityRideView(this.reservationId, this.mode, this.seats, this.priceXaf, this.state, this.holdExpiresAt, this.arrivedAt,
      this.boardingCode, this.refundXaf, this.pickup, this.dropoff, {this.driverXaf = 0, this.viewerRole = 'client',
      this.driverPosition, this.driverPositionAt, this.route, this.driver, this.clientFirstName, this.discountXaf = 0,
      this.meetingProposal, this.messagesFromOther = 0, this.etaSeconds, this.clientVerified = false});
  /// For the driver, once paid (contract K84): the team accepted this client's identity video. False says nothing more:
  /// nobody is shown as « not verified ».
  final bool clientVerified;
  /// Founder, 15 December 2026 (« Comme Google Maps »): for the client only, the seconds left as the server estimates
  /// them: until the driver reaches the pickup (0 once he is there), then, on board, until the drop-off. Null when
  /// unknown (no fresh position of the driver) and always null for the driver.
  final int? etaSeconds;
  /// How many messages the other party sent on this ride (the screen shows when a new one arrived).
  final int messagesFromOther;
  /// Founder, 9 December 2026: a meeting point proposed by one party and waiting for the other's answer, or null.
  final MeetingProposalView? meetingProposal;
  final String reservationId, mode, state;
  /// The trip by road kept from the quote (blue), or null.
  final List<RidePoint>? route;
  /// For the client, once paid: who to look for.
  final DriverCardView? driver;
  /// For the driver, once paid: the client's first name.
  final String? clientFirstName;
  /// The driver coming, for the client only, when the server has a position less than a minute old.
  final RidePoint? driverPosition;
  final DateTime? driverPositionAt;
  /// 'client' (sees the boarding code) or 'driver' (sees his share, never the code).
  final String viewerRole;
  final int seats, priceXaf, driverXaf;
  final DateTime? holdExpiresAt, arrivedAt;
  final String? boardingCode;
  final int? refundXaf;
  /// K43: the client's launch offer on this ride, paid by Ouimoon (0 without one, and always 0 for the driver).
  final int discountXaf;
  /// What the client pays: the price less his offer.
  int get toPayXaf => priceXaf - discountXaf;
  final RidePoint pickup, dropoff;
  bool get active => activeRideStates.contains(state);
  static CityRideView parse(Object? value) {
    try {
      // The meeting point proposal and the message count (9 December 2026) may be absent: none, every other field exact.
      if (value is Map<String, dynamic> && !value.containsKey('meetingProposal')) value = {...value, 'meetingProposal': null};
      if (value is Map<String, dynamic> && !value.containsKey('messagesFromOther')) value = {...value, 'messagesFromOther': 0};
      // The same for the time left (15 December 2026): a server from before it leaves it unknown.
      if (value is Map<String, dynamic> && !value.containsKey('etaSeconds')) value = {...value, 'etaSeconds': null};
      final m = _exact(value, {'reservationId', 'mode', 'seats', 'priceXaf', 'driverXaf', 'state', 'holdExpiresAt', 'arrivedAt',
        'viewerRole', 'boardingCode', 'refundXaf', 'pickup', 'dropoff', 'driverPosition', 'driverPositionAt', 'route', 'driver', 'clientFirstName', 'discountXaf',
        'meetingProposal', 'messagesFromOther', 'etaSeconds', if (value is Map && value.containsKey('clientIdentityVerified')) 'clientIdentityVerified'});
      final code = m['boardingCode'], refund = m['refundXaf'], role = m['viewerRole'];
      final seen = m['driverPosition'], seenAt = m['driverPositionAt'], eta = m['etaSeconds'];
      if (!{'shared', 'vip'}.contains(m['mode']) || !rideStates.contains(m['state']) || !{'client', 'driver'}.contains(role) ||
          (code != null && (role != 'client' || code is! String || !RegExp(r'^[0-9]{4,8}$').hasMatch(code))) ||
          ((seen == null) != (seenAt == null)) || (seen != null && role != 'client') || (m['driver'] != null && role != 'client') ||
          (eta != null && role != 'client') ||
          (m.containsKey('clientIdentityVerified') && (role != 'driver' || m['clientIdentityVerified'] != true)) ||
          (m['clientFirstName'] != null && (role != 'driver' || m['clientFirstName'] is! String || (m['clientFirstName'] as String).length > 80))) {
        throw const FormatException();
      }
      // Founder, 9 December 2026: the client receives only his price, the driver only his share (the other is 0).
      final client = role == 'client';
      final price = _amount(m['priceXaf'], min: client ? 1 : 0, max: client ? 1000000 : 0), discount = _amount(m['discountXaf']);
      final share = _amount(m['driverXaf'], max: client ? 0 : 1000000);
      if ((client && discount >= price) || (discount > 0 && !client)) throw const FormatException();
      return CityRideView(_id(m['reservationId']), m['mode'] as String, _amount(m['seats'], min: 1, max: 5),
          price, m['state'] as String, _instantOrNull(m['holdExpiresAt']), _instantOrNull(m['arrivedAt']),
          code as String?, refund == null ? null : _amount(refund), RidePoint.parse(m['pickup']), RidePoint.parse(m['dropoff']),
          driverXaf: share, viewerRole: role as String,
          driverPosition: seen == null ? null : RidePoint.parse(seen), driverPositionAt: _instantOrNull(seenAt),
          route: _tripShape(m['route']), driver: m['driver'] == null ? null : DriverCardView.parse(m['driver']),
          clientFirstName: m['clientFirstName'] as String?, discountXaf: discount,
          meetingProposal: m['meetingProposal'] == null ? null : MeetingProposalView.parse(m['meetingProposal']),
          messagesFromOther: _count(m['messagesFromOther']), etaSeconds: eta == null ? null : _amount(eta, max: 86400),
          clientVerified: m.containsKey('clientIdentityVerified'));
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

int _count(Object? value) {
  if (value is! int || value < 0 || value > 1000) throw const FormatException();
  return value;
}

/// Founder, 9 December 2026: 300 characters at most for a message of a ride.
const maxRideMessage = 300;

/// A message of a ride between its client and its driver: a text, or a photo read apart (founder, 9 December 2026).
class RideMessageView {
  const RideMessageView(this.messageId, this.by, this.kind, this.text, this.at, this.mine);
  final String messageId;
  /// 'client' or 'driver'.
  final String by;
  /// 'text' or 'photo'.
  final String kind;
  final String? text;
  final DateTime at;
  final bool mine;
  static RideMessageView parse(Object? value) {
    try {
      final m = _exact(value, {'messageId', 'by', 'kind', 'text', 'at', 'mine', 'idempotentReplay'});
      final kind = m['kind'], text = m['text'];
      if (!{'client', 'driver'}.contains(m['by']) || m['mine'] is! bool || m['idempotentReplay'] is! bool) throw const FormatException();
      if (!(kind == 'text' && text is String && text.length <= maxRideMessage) && !(kind == 'photo' && text == null)) {
        throw const FormatException();
      }
      return RideMessageView(_id(m['messageId']), m['by'] as String, kind as String, text as String?, _instant(m['at']), m['mine'] as bool);
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
  static List<RideMessageView> parseList(Object? value) {
    if (value is! List || value.length > 200) throw const PhotoProblem(PhotoFailure.invalidResponse);
    return [for (final item in value) parse(item)];
  }
}

/// Founder, 30 December 2026: a ride that ended less than 30 minutes ago. Its client and its driver still reach each other,
/// for something left in the car; the server says until when.
class AfterRideView {
  const AfterRideView(this.reservationId, this.viewerRole, this.otherFirstName, this.endedAt, this.openUntil, this.waitingMessages,
      this.ringsLeft, this.nextRingAt, this.lastRingAt);
  final String reservationId, viewerRole;
  final String? otherFirstName;
  final DateTime endedAt, openUntil;
  /// What the other person wrote since the end, or since this person's own last message.
  final int waitingMessages;
  /// The client's: how many times the driver's phone may still ring, and from when (null: no more).
  final int ringsLeft;
  final DateTime? nextRingAt;
  /// Null while nobody rang; for the driver, null too once he wrote back.
  final DateTime? lastRingAt;
  bool get isClient => viewerRole == 'client';

  static AfterRideView parse(Object? value) {
    final m = _exact(value, {'reservationId', 'viewerRole', 'otherFirstName', 'endedAt', 'openUntil', 'waitingMessages', 'ringsLeft', 'nextRingAt', 'lastRingAt'});
    final role = m['viewerRole'], name = m['otherFirstName'];
    if (!{'client', 'driver'}.contains(role) || name != null && (name is! String || name.isEmpty || name.length > 120)) throw const FormatException();
    return AfterRideView(_id(m['reservationId']), role as String, name as String?, _instant(m['endedAt']), _instant(m['openUntil']),
        _amount(m['waitingMessages']), _amount(m['ringsLeft'], max: 10), _instantOrNull(m['nextRingAt']), _instantOrNull(m['lastRingAt']));
  }

  static List<AfterRideView> parseList(Object? value) {
    try {
      if (value is! List || value.length > 10) throw const FormatException();
      return List.unmodifiable(value.map(parse));
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }

  @override
  bool operator ==(Object other) => other is AfterRideView && other.reservationId == reservationId && other.viewerRole == viewerRole
      && other.otherFirstName == otherFirstName && other.openUntil == openUntil && other.waitingMessages == waitingMessages
      && other.ringsLeft == ringsLeft && other.nextRingAt == nextRingAt && other.lastRingAt == lastRingAt;
  @override
  int get hashCode => Object.hash(reservationId, viewerRole, openUntil, waitingMessages, ringsLeft, nextRingAt, lastRingAt);
  @override
  String toString() => 'AfterRideView[REDACTED]';
}

/// The driver's phone was made to ring. [phoneReady] false: no phone of his takes notifications, he sees the call inside
/// Ouimoon only.
class RingView {
  const RingView(this.at, this.left, this.next, this.phoneReady);
  final DateTime at;
  final int left;
  final DateTime? next;
  final bool phoneReady;

  static RingView parse(Object? value) {
    try {
      final m = _exact(value, {'at', 'left', 'next', 'phoneReady', 'idempotentReplay'});
      if (m['phoneReady'] is! bool || m['idempotentReplay'] is! bool) throw const FormatException();
      return RingView(_instant(m['at']), _amount(m['left'], max: 10), _instantOrNull(m['next']), m['phoneReady'] as bool);
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

/// A phone's way to the voice relay, for one call and a few minutes.
class CallRelayView {
  const CallRelayView(this.urls, this.username, this.credential);
  final List<String> urls;
  final String username, credential;

  static CallRelayView _parse(Object? value) {
    final m = _exact(value, {'urls', 'username', 'credential'}), urls = m['urls'], name = m['username'], secret = m['credential'];
    if (urls is! List || urls.isEmpty || urls.length > 4 || !urls.every((u) => u is String && RegExp(r'^turns?:[A-Za-z0-9.:?=&-]{4,120}$').hasMatch(u))
        || name is! String || name.isEmpty || name.length > 120 || secret is! String || secret.isEmpty || secret.length > 120) {
      throw const FormatException();
    }
    return CallRelayView(List.unmodifiable(urls.cast<String>()), name, secret);
  }
  @override
  String toString() => 'CallRelayView[REDACTED]';
}

/// Founder, 31 December 2026: a voice call of a ride, as this phone sees it.
class VoiceCallView {
  const VoiceCallView(this.callId, this.reservationId, this.mine, this.otherRole, this.otherFirstName, this.state, this.reason, this.until,
      this.description, this.relay);
  final String callId, reservationId;
  /// This person called.
  final bool mine;
  final String otherRole;
  final String? otherFirstName;
  /// 'ringing', 'joining' (answered, the two phones look for each other), 'talking' or 'over'.
  final String state;
  /// Once over: 'cancelled', 'declined', 'missed', 'hung_up', 'time_over' or 'lost'.
  final String? reason;
  /// The end of the ringing, of the search or of the call.
  final DateTime until;
  /// What the other phone says to connect.
  final String? description;
  final CallRelayView? relay;
  bool get over => state == 'over';

  static const reasons = {'cancelled', 'declined', 'missed', 'hung_up', 'time_over', 'lost'};

  static VoiceCallView parse(Object? value) {
    try {
      return _parse(value);
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
  static VoiceCallView _parse(Object? value) {
    final m = _exact(value, {'callId', 'reservationId', 'mine', 'otherRole', 'otherFirstName', 'state', 'reason', 'until', 'description', 'relay'});
    final name = m['otherFirstName'], state = m['state'], reason = m['reason'], description = m['description'];
    if (m['mine'] is! bool || !{'client', 'driver'}.contains(m['otherRole']) || name != null && (name is! String || name.isEmpty || name.length > 120)
        || !{'ringing', 'joining', 'talking', 'over'}.contains(state) || (state == 'over') != reasons.contains(reason)
        || description != null && (description is! String || description.isEmpty || description.length > 12000)) {
      throw const FormatException();
    }
    return VoiceCallView(_id(m['callId']), _id(m['reservationId']), m['mine'] as bool, m['otherRole'] as String, name as String?, state as String,
        reason as String?, _instant(m['until']), description as String?, m['relay'] == null ? null : CallRelayView._parse(m['relay']));
  }
  @override
  String toString() => 'VoiceCallView[REDACTED]';
}

/// [ready]: voice calls exist on this server.
class CallNowView {
  const CallNowView(this.ready, this.call);
  final bool ready;
  final VoiceCallView? call;

  static CallNowView parse(Object? value) {
    try {
      final m = _exact(value, {'ready', 'call'});
      if (m['ready'] is! bool) throw const FormatException();
      return CallNowView(m['ready'] as bool, m['call'] == null ? null : VoiceCallView._parse(m['call']));
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

/// A call of the ride that is over; [seconds]: how long the two talked, 0 when nobody answered.
class PastCallView {
  const PastCallView(this.at, this.by, this.outcome, this.seconds);
  final DateTime at;
  final String by, outcome;
  final int seconds;

  static List<PastCallView> parseList(Object? value) {
    try {
      if (value is! List || value.length > 40) throw const FormatException();
      return List.unmodifiable(value.map((item) {
        final m = _exact(item, {'at', 'by', 'outcome', 'seconds'});
        if (!{'client', 'driver'}.contains(m['by']) || !VoiceCallView.reasons.contains(m['outcome'])) throw const FormatException();
        return PastCallView(_instant(m['at']), m['by'] as String, m['outcome'] as String, _amount(m['seconds'], max: 3600));
      }));
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

/// Founder, 16 December 2026 (« Demander au client »): a finished ride whose money waits for « Es-tu bien arrivé ? ».
class ArrivalQuestionView {
  const ArrivalQuestionView(this.reservationId, this.createdAt, this.viewerRole, this.state, this.answerBefore, this.metres, this.driverXaf, this.incidentId);
  final String reservationId;
  /// When the ride was ordered, as Activité lists it.
  final DateTime createdAt;
  /// 'client' or 'driver': which side of the ride this account is.
  final String viewerRole;
  /// 'asked' (until [answerBefore]), 'disputed' (the assistance decides) or, answering a « oui » only, 'confirmed'.
  final String state;
  final DateTime? answerBefore;
  /// How far from the arrival the driver's phone was; null when its position was not known.
  final int? metres;
  /// The share that waits, for the driver only.
  final int driverXaf;
  /// The client's payment dispute, once there is one.
  final String? incidentId;
  static ArrivalQuestionView parse(Object? value) {
    try {
      final m = _exact(value, {'reservationId', 'createdAt', 'viewerRole', 'state', 'answerBefore', 'metres', 'driverXaf', 'incidentId'});
      final role = m['viewerRole'], state = m['state'], until = _instantOrNull(m['answerBefore']);
      if (!{'client', 'driver'}.contains(role) || !{'asked', 'disputed', 'confirmed'}.contains(state) ||
          (state == 'asked') != (until != null)) {
        throw const FormatException();
      }
      return ArrivalQuestionView(_id(m['reservationId']), _instant(m['createdAt']), role as String, state as String, until,
          m['metres'] == null ? null : _amount(m['metres'], max: 100000000), _amount(m['driverXaf'], max: role == 'client' ? 0 : 1000000),
          m['incidentId'] == null ? null : _id(m['incidentId']));
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
  /// At most 50, as the server sends them: a driver's shares add up while the assistance decides.
  static List<ArrivalQuestionView> parseList(Object? value) {
    if (value is! List || value.length > 50) throw const PhotoProblem(PhotoFailure.invalidResponse);
    return [for (final item in value) parse(item)];
  }
}

/// A meeting point proposed by the client or the driver (founder, 9 December 2026), at most 500 m from the ordered one.
class MeetingProposalView {
  const MeetingProposalView(this.point, this.by, this.at);
  final RidePoint point;
  /// 'client' or 'driver': who proposed it (the other one answers).
  final String by;
  final DateTime at;
  static MeetingProposalView parse(Object? value) {
    final m = _exact(value, {'point', 'by', 'at'});
    if (!{'client', 'driver'}.contains(m['by'])) throw const FormatException();
    return MeetingProposalView(RidePoint.parse(m['point']), m['by'] as String, _instant(m['at']));
  }
}

/// A ride offered to this driver (K31): 30 seconds to answer.
class DriverProposalView {
  const DriverProposalView(this.proposalId, this.mode, this.seats, this.driverXaf, this.pickupSeconds,
      this.expiresAt, this.pickup, this.dropoff, {this.detourSeconds = 0, this.route});
  final String proposalId, mode;
  /// What the driver earns: the only amount he receives (never the client's price, founder 9 December 2026).
  final int seats, driverXaf, pickupSeconds;
  /// R15: the detour this client adds to the driver's direction (0 without a direction), shown, not capped.
  final int detourSeconds;
  /// The client's trip by road (blue on the driver's map), or null.
  final List<RidePoint>? route;
  final DateTime expiresAt;
  final RidePoint pickup, dropoff;
  static DriverProposalView parse(Object? value) {
    final m = _exact(value, {'proposalId', 'mode', 'seats', 'driverXaf', 'pickupSeconds', 'expiresAt', 'pickup', 'dropoff',
      'detourSeconds', 'route'});
    if (!{'shared', 'vip'}.contains(m['mode'])) throw const FormatException();
    final share = _amount(m['driverXaf'], min: 1);
    return DriverProposalView(_id(m['proposalId']), m['mode'] as String, _amount(m['seats'], min: 1, max: 5), share,
        // Up to the server's own bound (V90: 1 800 s): with Mapbox times a driver up to 12 min 30 away is asked, and a
        // proposal read as broken here vanishes without a word on the driver's screen (19 December 2026, Lille).
        _amount(m['pickupSeconds'], max: 1800), _instant(m['expiresAt']), RidePoint.parse(m['pickup']), RidePoint.parse(m['dropoff']),
        detourSeconds: _amount(m['detourSeconds'], max: 7200), route: _tripShape(m['route']));
  }
  static List<DriverProposalView> parseList(Object? value) {
    try {
      if (value is! List || value.length > 10) throw const FormatException();
      return List.unmodifiable(value.map(parse));
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

/// Anonymous occupied cells, never individual drivers, identities or precise GPS positions.
List<RidePoint> parseNearbyCars(Object? value) {
  bool onGrid(double n) => n.isFinite && (n / .003 - (n / .003).round()).abs() < .000001;
  try {
    if (value is! List || value.length > 10) throw const FormatException();
    final cells = <RidePoint>{};
    for (final item in value) {
      final p = RidePoint.parse(item);
      if (!onGrid(p.latitude) || !onGrid(p.longitude)) throw const FormatException();
      cells.add(p);
    }
    return List.unmodifiable(cells);
  } on FormatException {
    throw const PhotoProblem(PhotoFailure.invalidResponse);
  }
}

/// A client near the driver whose trip does not go his way (R15): points rounded to about 300 m by the server, drawn
/// faint red; the driver may still take him.
class NearbyClientView {
  const NearbyClientView(this.searchId, this.seats, this.pickup, this.dropoff);
  final String searchId;
  final int seats;
  final RidePoint pickup, dropoff;
  static List<NearbyClientView> parseList(Object? value) {
    try {
      if (value is! List || value.length > 10) throw const FormatException();
      return List.unmodifiable(value.map((v) {
        final m = _exact(v, {'searchId', 'seats', 'pickup', 'dropoff'});
        return NearbyClientView(_id(m['searchId']), _amount(m['seats'], min: 1, max: 5), RidePoint.parse(m['pickup']),
            RidePoint.parse(m['dropoff']));
      }));
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

/// One stop of the driver's tour: a client's pickup or drop-off, in the order the server chose.
class RideStop {
  const RideStop(this.kind, this.reservationId, this.point);
  final String kind, reservationId;
  final RidePoint point;
  bool get pickup => kind == 'pickup';
}

/// What the server says to an open screen (15 December 2026): the mark to come back with, and the parts to read again
/// (`rides`, `proposals`; one this version does not know is left aside). Nothing else ever comes this way.
class ChangesView {
  const ChangesView(this.next, this.parts);
  final String next;
  final Set<String> parts;

  static ChangesView parse(Object? value) {
    try {
      final json = _exact(value, const {'next', 'parts'});
      final next = json['next'], parts = json['parts'];
      if (next is! String || (next.isNotEmpty && !RegExp(r'^[0-9a-f]{16}\.[0-9]{1,18}$').hasMatch(next)) || parts is! List ||
          parts.length > 8 || !parts.every((part) => part is String && RegExp(r'^[a-z_]{1,20}$').hasMatch(part))) {
        throw const FormatException();
      }
      return ChangesView(next, {...parts.cast<String>()});
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

/// The driver's presence as the server recorded it; the position time is the server's.
class DriverPresenceView {
  const DriverPresenceView(this.online, this.positionAt, [this.destination, this.route, this.plan, this.stops = const []]);
  final bool online;
  final DateTime? positionAt;
  /// R15: the direction the server recorded, or null.
  final RidePoint? destination;
  /// The driver's own road route to his direction (drawn in green), or null.
  final List<RidePoint>? route;
  /// His tour through the clients he carries, then his direction (drawn in yellow), or null.
  final List<RidePoint>? plan;
  final List<RideStop> stops;
  static DriverPresenceView parse(Object? value) {
    try {
      final m = _exact(value, {'online', 'positionAt', 'destination', 'route', 'plan', 'stops'});
      final stops = m['stops'];
      if (m['online'] is! bool || stops is! List || stops.length > 10) throw const FormatException();
      return DriverPresenceView(m['online'] as bool, _instantOrNull(m['positionAt']),
          m['destination'] == null ? null : RidePoint.parse(m['destination']), _tripShape(m['route']), _tripShape(m['plan']),
          List.unmodifiable(stops.map((v) {
            final s = _exact(v, {'kind', 'reservationId', 'point'});
            if (!{'pickup', 'dropoff'}.contains(s['kind'])) throw const FormatException();
            return RideStop(s['kind'] as String, _id(s['reservationId']), RidePoint.parse(s['point']));
          })));
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

/// One of the client's ended city rides (history): when, how much, the outcome, any refund, and the drop-off point
/// (named on the phone from its recent places, never sent anywhere else).
class PastRideView {
  const PastRideView(this.reservationId, this.mode, this.seats, this.priceXaf, this.refundXaf, this.state, this.createdAt, this.dropoff,
      {this.endedAt, this.disputeUntil, this.disputeUntilSent = false});
  final String reservationId, mode, state;
  /// What the client paid: the price less his launch offer.
  final int seats, priceXaf;
  final int? refundXaf;
  final DateTime createdAt;
  /// When the ride ended, once the server sends it; a server without this field leaves it null.
  final DateTime? endedAt;
  /// The last moment to contest the payment of this ride (founder, 6 December 2026): its end plus the window in force
  /// then, 1 to 4 hours, frozen when the ride ended; null when its payment cannot be contested. Read only when
  /// [disputeUntilSent]: a server from before this field leaves the app to its old rule, 48 hours after the end.
  final DateTime? disputeUntil;
  /// The server sent `disputeUntil` (even null): the app then never computes a window of its own.
  final bool disputeUntilSent;
  final RidePoint? dropoff;

  /// Paid by the client, as the server counts it: a cancellation before the payment ends without any refund.
  bool get paid => {'finished', 'client_absent'}.contains(state) || (state.startsWith('cancelled') && refundXaf != null);

  static const _fields = {'reservationId', 'mode', 'seats', 'priceXaf', 'refundXaf', 'state', 'createdAt', 'dropoff'};
  /// Each one optional (an older server), alone; any other field is still refused.
  static const _optional = {'endedAt', 'disputeUntil'};

  static List<PastRideView> parseList(Object? value) {
    try {
      if (value is! List || value.length > 20) throw const FormatException();
      return List.unmodifiable(value.map((v) {
        final m = _exact(v, {..._fields, if (v is Map) ..._optional.where(v.containsKey)});
        if (!{'shared', 'vip'}.contains(m['mode']) || !rideStates.contains(m['state']) || activeRideStates.contains(m['state'])) {
          throw const FormatException();
        }
        final refund = m['refundXaf'];
        final created = _instant(m['createdAt']), ended = _instantOrNull(m['endedAt']), until = _instantOrNull(m['disputeUntil']);
        if (ended != null && ended.isBefore(created)) throw const FormatException();
        // The deadline follows the end of the ride, never comes before it.
        if (until != null && (until.isBefore(created) || (ended != null && until.isBefore(ended)))) throw const FormatException();
        return PastRideView(_id(m['reservationId']), m['mode'] as String, _amount(m['seats'], min: 1, max: 5),
            _amount(m['priceXaf'], min: 1), refund == null ? null : _amount(refund), m['state'] as String, created,
            m['dropoff'] == null ? null : RidePoint.parse(m['dropoff']), endedAt: ended, disputeUntil: until,
            disputeUntilSent: m.containsKey('disputeUntil'));
      }));
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

/// A city ride the account drove (contract K84), for Activité in the driver app: his share, never the client's price.
class DrivenRideView {
  const DrivenRideView(this.reservationId, this.mode, this.seats, this.driverXaf, this.state, this.createdAt, this.endedAt,
      this.clientFirstName, this.paid, this.shareHeld);
  final String reservationId, mode, state;
  /// What he earned: 0 when the ride did not finish.
  final int seats, driverXaf;
  final DateTime createdAt;
  final DateTime? endedAt;
  /// The first name or nickname the client chose, as during the ride; null when there is none any more.
  final String? clientFirstName;
  /// It leaves the screens with the contact, 30 minutes after a ride made (founder, 31 December 2026), even from a list read before.
  String? nameAt(DateTime now) => state == 'finished' && (endedAt?.add(const Duration(minutes: 30)).isAfter(now) ?? false) ? clientFirstName : null;
  /// The client had paid: a problem may be reported.
  final bool paid;
  /// The share still waits for the client's « Es-tu bien arrivé ? » or for the assistance.
  final bool shareHeld;

  static List<DrivenRideView> parseList(Object? value) {
    try {
      if (value is! List || value.length > 30) throw const FormatException();
      return List.unmodifiable(value.map((v) {
        final m = _exact(v, {'reservationId', 'mode', 'seats', 'driverXaf', 'state', 'createdAt', 'endedAt', 'clientFirstName', 'paid', 'shareHeld'});
        final name = m['clientFirstName'], share = _amount(m['driverXaf']);
        if (!{'shared', 'vip'}.contains(m['mode']) || !{'finished', 'client_absent', 'cancelled_by_client', 'cancelled_by_driver'}.contains(m['state']) ||
            (name != null && (name is! String || name.length > 80)) || m['paid'] is! bool || m['shareHeld'] is! bool ||
            (m['state'] != 'finished' && (share != 0 || m['shareHeld'] == true))) {
          throw const FormatException();
        }
        return DrivenRideView(_id(m['reservationId']), m['mode'] as String, _amount(m['seats'], min: 1, max: 5), share, m['state'] as String,
            _instant(m['createdAt']), _instantOrNull(m['endedAt']), name as String?, m['paid'] as bool, m['shareHeld'] as bool);
      }));
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

class RideSearchView {
  const RideSearchView(this.searchId, this.state, this.expiresAt, this.proposalPending, this.ride);
  final String searchId, state;
  final DateTime expiresAt;
  final bool proposalPending;
  final CityRideView? ride;
  static RideSearchView parse(Object? value) {
    try {
      final m = _exact(value, {'searchId', 'state', 'expiresAt', 'proposalPending', 'ride', 'idempotentReplay'});
      if (!searchStates.contains(m['state']) || m['proposalPending'] is! bool || m['idempotentReplay'] is! bool) {
        throw const FormatException();
      }
      final ride = m['ride'] == null ? null : CityRideView.parse(m['ride']);
      if ((m['state'] == 'matched') != (ride != null)) throw const FormatException();
      return RideSearchView(_id(m['searchId']), m['state'] as String, _instant(m['expiresAt']), m['proposalPending'] as bool, ride);
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

/// Founder, 10 December 2026: what drivers report on the road, Waze-style. Seen by drivers only.
const roadReportKinds = ['traffic', 'accident', 'check', 'camera'];

/// One road report near the driver: never who reported it. [confirmed] once at least two drivers reported it (its
/// sign alone and an alert), otherwise a « ? » on the sign, to check. [mine]: this driver already reported or confirmed it.
class RoadReportView {
  const RoadReportView(this.reportId, this.kind, this.point, this.confirmed, this.confirmations, this.expiresAt, this.mine);
  final String reportId, kind;
  final RidePoint point;
  final bool confirmed, mine;
  final int confirmations;
  final DateTime expiresAt;

  static RoadReportView parse(Object? value) {
    final m = _exact(value, {'reportId', 'kind', 'latitude', 'longitude', 'confirmed', 'confirmations', 'expiresAt', 'mine'});
    final kind = m['kind'], confirmed = m['confirmed'], mine = m['mine'];
    if (kind is! String || !roadReportKinds.contains(kind) || confirmed is! bool || mine is! bool) throw const FormatException();
    final confirmations = _amount(m['confirmations'], min: 1, max: 10000);
    if (confirmed != (confirmations >= 2)) throw const FormatException();
    return RoadReportView(_id(m['reportId']), kind, RidePoint(_degrees(m['latitude'], 90), _degrees(m['longitude'], 180)),
        confirmed, confirmations, _instant(m['expiresAt']), mine);
  }
}
