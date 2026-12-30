import 'vehicle_photo_models.dart';
import 'voyage_arrival_models.dart';
import '../../../core/presentation/language_choice.dart';

/// Seats a voyage may offer (founder, 11 December 2026): up to 30 when an examiner set them for a minibus or a coach;
/// a client still books five at most at once.
const maxVoyageSeats = 30;

/// R11 (K25): intercity voyages. Every amount and seat count comes from the server; the phone only shows them.
const maxSeatPriceXaf = 10000;
final _uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');
final _pair = RegExp(r'^[0-5]-[0-5]$');
const reservationStates = {'awaiting_payment', 'expired', 'confirmed', 'boarded', 'cancelled_by_client', 'cancelled_by_driver',
  'no_show'};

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

Map<String, int> _counts(Object? value, int min, int max) {
  if (value is! Map<String, dynamic>) throw const FormatException();
  return Map.unmodifiable(value.map((k, v) {
    if (!_pair.hasMatch(k) || v is! int || v < min || v > max) throw const FormatException();
    return MapEntry(k, v);
  }));
}

class VoyageStop {
  const VoyageStop(this.place, this.plannedAt);
  final String place;
  final DateTime plannedAt;
}

/// An optional short display text (a first name, a car model); anything else is refused.
String? _shortText(Object? v) {
  if (v == null) return null;
  if (v is! String || v.length > 80) throw const FormatException();
  return v.trim().isEmpty ? null : v.trim();
}

/// Founder, 22 December 2026 (« juste indiquer la durée de l'escale »): the lengths a stopover may have, in minutes.
const stopoverMinutes = [15, 30, 45, 60, 90, 120];
final _placeId = RegExp(r'^[A-Za-z0-9_-]{1,40}$');

/// An instant as every server of Ouimoon reads it: UTC, to the second.
String voyageInstant(DateTime at) => '${at.toUtc().toIso8601String().substring(0, 19)}Z';

String _placeText(Object? value) {
  if (value is! String || value.trim().isEmpty || value.length > 80) throw const FormatException();
  return value;
}

/// Founder, 22 December 2026 (« élargis juste la liste des villes »): a town or a village of Ouimoon's list.
class VoyagePlace {
  const VoyagePlace(this.id, this.name, this.region, [this.near]);
  final String id, name, region;
  /// For a village, the nearest town; for a town that shares its name with another of its region, the nearest other town.
  final String? near;

  @override
  bool operator ==(Object other) => other is VoyagePlace && other.id == id;
  @override
  int get hashCode => id.hashCode;

  static VoyagePlace _parse(Object? value) {
    final m = _exact(value, {'id', 'name', 'region', if (value is Map && value.containsKey('near')) 'near'});
    final id = m['id'], region = m['region'];
    if (id is! String || !_placeId.hasMatch(id) || region is! String || region.length > 80) throw const FormatException();
    return VoyagePlace(id, _placeText(m['name']), region, m.containsKey('near') ? _placeText(m['near']) : null);
  }

  /// Exactly {places: [...]}, ten at most.
  static List<VoyagePlace> parseList(Object? value) {
    try {
      final m = _exact(value, {'places'}), places = m['places'];
      if (places is! List || places.length > 10) throw const FormatException();
      return List.unmodifiable(places.map(_parse));
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

/// A stop as the driver chose it: a place of the list, a few words of his own (« gare routière »), and how long the car
/// waits there (0 at the departure and at the arrival). Never a time: the server calculates them.
class StopChoice {
  const StopChoice(this.place, this.detail, this.waitMinutes);
  final VoyagePlace place;
  final String detail;
  final int waitMinutes;
  Map<String, Object?> toJson() => {'placeId': place.id, if (detail.trim().isNotEmpty) 'detail': detail.trim(), 'waitMinutes': waitMinutes};
}

/// A stop as the server calculated it: when the car reaches it and when it leaves again.
class PlannedStop {
  const PlannedStop(this.place, this.arrivesAt, this.leavesAt, this.waitMinutes);
  final String place;
  final DateTime arrivesAt, leavesAt;
  final int waitMinutes;

  /// Exactly {stops: [{place, arrivesAt, leavesAt, waitMinutes}]}, 2 to 6, in order.
  static List<PlannedStop> parseList(Object? value) {
    try {
      final stops = _exact(value, {'stops'})['stops'];
      if (stops is! List || stops.length < 2 || stops.length > 6) throw const FormatException();
      final parsed = <PlannedStop>[];
      for (final s in stops) {
        final m = _exact(s, {'place', 'arrivesAt', 'leavesAt', 'waitMinutes'}), wait = m['waitMinutes'];
        final stop = PlannedStop(_placeText(m['place']), _instant(m['arrivesAt']), _instant(m['leavesAt']), wait is int ? wait : -1);
        if (!_wait(stop.waitMinutes) || stop.leavesAt.isBefore(stop.arrivesAt) ||
            parsed.isNotEmpty && !stop.arrivesAt.isAfter(parsed.last.leavesAt)) {
          throw const FormatException();
        }
        parsed.add(stop);
      }
      return List.unmodifiable(parsed);
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

bool _wait(int minutes) => minutes == 0 || stopoverMinutes.contains(minutes);

/// When the car reaches a stop of a published voyage, and how long it waits there; it leaves at the stop's planned time.
class VoyageStopTime {
  const VoyageStopTime(this.arrivesAt, this.waitMinutes);
  final DateTime arrivesAt;
  final int waitMinutes;
}

class VoyageView {
  const VoyageView(this.voyageId, this.category, this.seats, this.state, this.stops, this.prices, this.availableSeats,
      {this.driverFirstName, this.vehicle, this.times});
  final String voyageId, category, state;
  /// Who drives and with what (make and model), or null.
  final String? driverFirstName, vehicle;
  final int seats;
  final List<VoyageStop> stops;
  /// "from-to" stop indexes -> seat price in XAF, and seats still free on that section.
  final Map<String, int> prices, availableSeats;
  /// Founder, 22 December 2026: one per stop when the server calculated the times; null for an older server.
  final List<VoyageStopTime>? times;
  /// When the car reaches stop [i]; a stop's planned time is when it leaves it.
  DateTime arrivesAt(int i) => times?[i].arrivesAt ?? stops[i].plannedAt;

  static VoyageView parse(Object? value) {
    try {
      final m = _exact(value, {'voyageId', 'category', 'seats', 'state', 'stops', 'prices', 'availableSeats', 'createdAt',
        'idempotentReplay', 'driverFirstName', 'vehicle', if (value is Map && value.containsKey('times')) 'times'});
      final stops = m['stops'];
      if (!{'taxi', 'private'}.contains(m['category']) || m['seats'] is! int || (m['seats'] as int) < 1 ||
          (m['seats'] as int) > maxVoyageSeats || !{'published', 'cancelled'}.contains(m['state']) || stops is! List ||
          stops.length < 2 || stops.length > 6 || m['idempotentReplay'] is! bool) {
        throw const FormatException();
      }
      _instant(m['createdAt']);
      final parsed = [
        for (final s in stops)
          (() {
            final stop = _exact(s, {'place', 'plannedAt'});
            if (stop['place'] is! String || (stop['place'] as String).isEmpty) throw const FormatException();
            return VoyageStop(stop['place'] as String, _instant(stop['plannedAt']));
          })(),
      ];
      final prices = _counts(m['prices'], 1, maxSeatPriceXaf);
      final available = _counts(m['availableSeats'], 0, m['seats'] as int);
      if (prices.length != stops.length * (stops.length - 1) ~/ 2 || available.keys.toSet().difference(prices.keys.toSet()).isNotEmpty) {
        throw const FormatException();
      }
      List<VoyageStopTime>? times;
      if (m.containsKey('times')) {
        final raw = m['times'];
        if (raw is! List || raw.length != parsed.length) throw const FormatException();
        times = List.unmodifiable([
          for (final (i, t) in raw.indexed)
            (() {
              final time = _exact(t, {'arrivesAt', 'waitMinutes'}), wait = time['waitMinutes'], arrives = _instant(time['arrivesAt']);
              if (wait is! int || !_wait(wait) || arrives.isAfter(parsed[i].plannedAt)) throw const FormatException();
              return VoyageStopTime(arrives, wait);
            })(),
        ]);
      }
      return VoyageView(_id(m['voyageId']), m['category'] as String, m['seats'] as int, m['state'] as String,
          List.unmodifiable(parsed), prices, available,
          driverFirstName: _shortText(m['driverFirstName']), vehicle: _shortText(m['vehicle']), times: times);
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }

  static List<VoyageView> parseList(Object? value) {
    if (value is! List || value.length > 50) throw const PhotoProblem(PhotoFailure.invalidResponse);
    return List.unmodifiable(value.map(parse));
  }
}

class ReservationView {
  const ReservationView(this.reservationId, this.voyageId, this.fromIndex, this.toIndex, this.seats, this.totalXaf, this.state,
      this.boardingAt, this.refundXaf, this.feePercent, this.boardingCode, {this.fromPlace, this.toPlace, this.arrival, this.holdExpiresAt});
  /// Until when its seats wait for the payment.
  final DateTime? holdExpiresAt;
  /// Where the money of a seat on board is (22 December 2026); null before, and from an answer that does not say it.
  final VoyageArrival? arrival;
  final String reservationId, voyageId, state;
  /// The two places of its section (contract K84), or null: an answer that does not carry them.
  final String? fromPlace, toPlace;
  final int fromIndex, toIndex, seats, totalXaf;
  final DateTime boardingAt;
  final int? refundXaf, feePercent;
  /// Six digits to give the driver at boarding; shown only while the reservation can still board.
  final String? boardingCode;

  /// Paid by the client, as the server counts it: a cancellation before the payment ends without any refund. Only a paid
  /// seat may be reported (founder, 22 December 2026: no button the server always refuses).
  bool get paid => {'confirmed', 'boarded', 'no_show'}.contains(state) || (state.startsWith('cancelled') && refundXaf != null);

  /// Still to come: waiting for its payment, or paid and not boarded. A paid seat whose departure is more than two hours old
  /// (a late car is still awaited until then) belongs to the past, whatever the driver did about it.
  bool ahead(DateTime now) => state == 'awaiting_payment' ||
      (state == 'confirmed' && now.isBefore(boardingAt.add(const Duration(hours: 2))));

  static ReservationView parse(Object? value) {
    try {
      final named = value is Map && value.containsKey('fromPlace');
      final m = _exact(value, {'reservationId', 'voyageId', 'fromIndex', 'toIndex', 'seats', 'seatPriceXaf', 'totalXaf', 'state',
        'holdExpiresAt', 'boardingAt', 'refundXaf', 'driverXaf', 'wakaXaf', 'feePercent', 'boardingCode', 'idempotentReplay',
        if (named) ...const {'fromPlace', 'toPlace'},
        if (value is Map && value.containsKey('arrival')) 'arrival'});
      if (named && [m['fromPlace'], m['toPlace']].any((p) => p is! String || p.trim().isEmpty || p.length > 240)) throw const FormatException();
      final from = m['fromIndex'], to = m['toIndex'], seats = m['seats'], price = m['seatPriceXaf'], total = m['totalXaf'];
      if (from is! int || to is! int || from < 0 || to <= from || to > 5 || seats is! int || seats < 1 || seats > 5 ||
          price is! int || price < 1 || price > maxSeatPriceXaf || total != price * seats ||
          !reservationStates.contains(m['state']) || m['idempotentReplay'] is! bool) {
        throw const FormatException();
      }
      final refund = m['refundXaf'], driver = m['driverXaf'], waka = m['wakaXaf'], fee = m['feePercent'];
      final settled = refund != null;
      // The server no longer sends the driver's and Ouimoon's parts to the client (founder, 9 December 2026).
      if (driver != null || waka != null) throw const FormatException();
      if (settled && (refund is! int || fee is! int || refund < 0 || refund > total || !{0, 15, 30}.contains(fee))) {
        throw const FormatException();
      }
      final code = m['boardingCode'];
      if (code != null && (code is! String || !RegExp(r'^[0-9]{6}$').hasMatch(code))) throw const FormatException();
      final hold = _instant(m['holdExpiresAt']);
      return ReservationView(_id(m['reservationId']), _id(m['voyageId']), from, to, seats, total, m['state'] as String,
          _instant(m['boardingAt']), refund as int?, fee as int?, code as String?,
          fromPlace: m['fromPlace'] as String?, toPlace: m['toPlace'] as String?, arrival: VoyageArrival.parse(m['arrival']), holdExpiresAt: hold);
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }

  static List<ReservationView> parseList(Object? value) {
    if (value is! List || value.length > 100) throw const PhotoProblem(PhotoFailure.invalidResponse);
    return List.unmodifiable(value.map(parse));
  }
}

/// What the driver sees of a passenger (K27): the section and seats, never who it is nor the code.
class PassengerView {
  const PassengerView(this.reservationId, this.fromIndex, this.toIndex, this.seats, this.state, this.driverXaf, {this.arrival});
  /// Where his money is once the passenger is on board; null from an answer that does not say it.
  final VoyageArrival? arrival;
  final String reservationId, state;
  final int fromIndex, toIndex, seats;
  final int? driverXaf;

  static PassengerView parse(Object? value) {
    try {
      final m = _exact(value, {'reservationId', 'fromIndex', 'toIndex', 'seats', 'state', 'boardingAt', 'driverXaf',
        if (value is Map && value.containsKey('arrival')) 'arrival'});
      final from = m['fromIndex'], to = m['toIndex'], seats = m['seats'], driver = m['driverXaf'];
      if (from is! int || to is! int || from < 0 || to <= from || to > 5 || seats is! int || seats < 1 || seats > 5 ||
          !{'awaiting_payment', 'confirmed', 'boarded', 'no_show'}.contains(m['state']) || (driver != null && driver is! int) ||
          ({'boarded', 'no_show'}.contains(m['state']) != (driver != null))) {
        throw const FormatException();
      }
      _instant(m['boardingAt']);
      return PassengerView(_id(m['reservationId']), from, to, seats, m['state'] as String, driver as int?,
          arrival: VoyageArrival.parse(m['arrival']));
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }

  static List<PassengerView> parseList(Object? value) {
    if (value is! List || value.length > 100) throw const PhotoProblem(PhotoFailure.invalidResponse);
    return List.unmodifiable(value.map(parse));
  }
}
/// Every category an incident may carry (contract E1/E5 of 5 December 2026 adds lost_item and delay), with its label.
Map<String, String> get incidentCategories => {
  'no_show_dispute': tr('Absence contestée'),
  'safety': tr('Sécurité'),
  'behaviour': tr('Comportement'),
  'payment': tr('Paiement'),
  'vehicle': tr('Véhicule'),
  'lost_item': tr('Objet oublié'),
  'delay': tr('Retard'),
  // Founder, 9 December 2026: Ouimoon stays without cash; asking for cash is reported, warned, then suspended.
  'cash_request': tr('Espèces demandées'),
  'other': tr('Autre'),
};
Map<String, String> get incidentDecisions => {
  'no_action': tr('Sans suite'),
  'refund_review': tr('Remboursement à étudier'),
  'driver_warning': tr('Avertissement au chauffeur'),
  'account_review': tr('Revue du compte'),
};
/// What an incident is attached to: a voyage seat (the default) or a city ride.
const incidentReservationKinds = {'voyage', 'ride'};
final _messageWord = RegExp(r'^[a-z_]{1,32}$');

class IncidentMessage {
  const IncidentMessage(this.kind, this.authorRole, this.decision, this.reasonCode, this.text, this.at);
  final String kind, authorRole;
  final String? decision, reasonCode, text;
  final DateTime at;
}

/// R12 incident (K30), seen by one of its parties: roles only, never the other party's identity.
/// What the server confirms of an « Urgence » (K82): only then does the screen say that the team is told.
class EmergencyReceipt {
  const EmergencyReceipt(this.alertId, this.lastAt, this.positionKept);
  final String alertId;
  final DateTime lastAt;
  final bool positionKept;

  /// Read loosely on purpose: a field added later must never make a confirmed alert look like a failure.
  static EmergencyReceipt parse(Object? value) {
    try {
      if (value is! Map || value['positionKept'] is! bool) throw const FormatException();
      return EmergencyReceipt(_id(value['alertId']), _instant(value['lastAt']), value['positionKept'] as bool);
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

class IncidentView {
  const IncidentView(this.incidentId, this.reservationId, this.category, this.state, this.version, this.viewerRole, this.messages,
      {this.reservationKind, this.existing = false, this.decisionDueAt, this.decisionFinal = false});
  final String incidentId, reservationId, category, state, viewerRole;
  /// 'voyage' or 'ride' when the server says it; null from a server that does not (voyages only then).
  final String? reservationKind;
  final int version;
  final List<IncidentMessage> messages;
  /// The report found the person's own incident of the same class on that trip (a payment dispute, or a problem report
  /// of any other type: V52, 6 December 2026) and answered with it; nothing new was recorded. False from a server that
  /// does not say it.
  final bool existing;
  /// A payment dispute is decided within 24 hours (founder, 6 December 2026): the moment the server set, its creation plus
  /// 24 hours. Null for any other type, and from a server that does not send it yet.
  final DateTime? decisionDueAt;
  /// Review 8, M-1 (founder, 6 December 2026): the assistance closed the incident with a final decision (the agent chose
  /// it, or it was the twentieth): no reply or contest any more. The server writes it only when true, on a decided one.
  final bool decisionFinal;

  static const _fields = {'incidentId', 'reservationId', 'category', 'state', 'version', 'viewerRole', 'createdAt', 'messages',
    'idempotentReplay'};
  static const _optional = {'reservationKind', 'existing', 'decisionDueAt', 'decisionFinal'};

  static IncidentView parse(Object? value) {
    try {
      final m = _exact(value, {..._fields, if (value is Map) ..._optional.where(value.containsKey)});
      final messages = m['messages'], kind = m['reservationKind'], existing = m['existing'], closed = m['decisionFinal'];
      if (!incidentCategories.containsKey(m['category']) || !{'open', 'decided', 'contested'}.contains(m['state']) ||
          m['version'] is! int || !{'client', 'driver'}.contains(m['viewerRole']) || messages is! List || messages.isEmpty ||
          messages.length > 200 || m['idempotentReplay'] is! bool || (kind != null && !incidentReservationKinds.contains(kind)) ||
          (existing != null && existing is! bool) || (closed != null && (closed != true || m['state'] != 'decided'))) {
        throw const FormatException();
      }
      final created = _instant(m['createdAt']);
      final due = m['decisionDueAt'] == null ? null : _instant(m['decisionDueAt']);
      // Only a payment dispute has a decision deadline, and never before it was opened.
      if (due != null && (m['category'] != 'payment' || due.isBefore(created))) throw const FormatException();
      return IncidentView(_id(m['incidentId']), _id(m['reservationId']), m['category'] as String, m['state'] as String,
          m['version'] as int, m['viewerRole'] as String, List.unmodifiable(messages.map((item) {
            final x = _exact(item, {'kind', 'authorRole', 'decision', 'reasonCode', 'text', 'at'});
            // Messages written by the server (a refund granted or refused, an amount taken from the earnings) are shown as
            // they come: a kind, role or decision this app does not know yet is a plain message, never a broken list.
            final decision = x['decision'];
            if (x['kind'] is! String || !_messageWord.hasMatch(x['kind'] as String) || x['authorRole'] is! String ||
                !_messageWord.hasMatch(x['authorRole'] as String) || (decision != null && (decision is! String || !_messageWord.hasMatch(decision))) ||
                (x['text'] != null && x['text'] is! String) || (x['reasonCode'] != null && x['reasonCode'] is! String)) {
              throw const FormatException();
            }
            return IncidentMessage(x['kind'] as String, x['authorRole'] as String, decision as String?, x['reasonCode'] as String?,
                x['text'] as String?, _instant(x['at']));
          })), reservationKind: kind as String?, existing: existing == true, decisionDueAt: due, decisionFinal: closed == true);
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }

  static List<IncidentView> parseList(Object? value) {
    if (value is! List || value.length > 50) throw const PhotoProblem(PhotoFailure.invalidResponse);
    return List.unmodifiable(value.map(parse));
  }
}