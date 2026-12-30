import 'models.dart';
import 'people.dart' show reservationState;

/// K82 (audit of 21 December 2026): what a report is about, for the assistance. Read strictly, like every answer of the server.

/// One « Urgence » of the list of incidents.
class EmergencyLine {
  const EmergencyLine(this.incidentId, this.firstAt, this.lastAt, this.presses);
  final String incidentId;
  final DateTime firstAt, lastAt;
  final int presses;
  factory EmergencyLine.parse(Object? value) {
    final m = exact(value, {'incidentId', 'firstAt', 'lastAt', 'presses'});
    return EmergencyLine(uuid(m['incidentId']), instant(m['firstAt']), instant(m['lastAt']), _atLeastOne(m['presses']));
  }
  static List<EmergencyLine> parseList(Object? value) {
    if (value is! List || value.length > 100) throw const ResponseShapeError();
    return List.unmodifiable(value.map(EmergencyLine.parse));
  }
}

int _atLeastOne(Object? value) => value is int && value >= 1 ? value : throw const ResponseShapeError();
bool _yes(Object? value) => value is bool ? value : throw const ResponseShapeError();
String? _words(Object? value) => value == null || value is String && value.length <= 200 ? value as String? : throw const ResponseShapeError();

/// [accountId] and [name] are null when this account is out of the agent's reach (closed, or a member of the team).
class IncidentParty {
  const IncidentParty(this.accountId, this.name, this.state);
  final String? accountId, name;
  /// active, suspended or restricted.
  final String state;
  factory IncidentParty.parse(Object? value) {
    final m = exact(value, {'accountId', 'name', 'state'});
    final state = m['state'], restricted = state == 'restricted';
    if (!{'active', 'suspended', 'restricted'}.contains(state) || restricted != (m['accountId'] == null) || restricted && m['name'] != null) {
      throw const ResponseShapeError();
    }
    return IncidentParty(restricted ? null : uuid(m['accountId']), _words(m['name']), state as String);
  }
}

class IncidentTrip {
  const IncidentTrip(this.state, this.underWay, this.seats, this.from, this.to, this.plannedAt, this.startedAt, this.endedAt);
  /// In words.
  final String state;
  final bool underWay;
  final int seats;
  final String? from, to;
  final DateTime? plannedAt, startedAt, endedAt;
  factory IncidentTrip.parse(Object? value, String kind) {
    final m = exact(value, {'state', 'underWay', 'seats', 'from', 'to', 'plannedAt', 'startedAt', 'endedAt'});
    final state = m['state'] is String ? m['state'] as String : throw const ResponseShapeError();
    return IncidentTrip(reservationState(kind, state) ?? 'État inconnu', _yes(m['underWay']), _atLeastOne(m['seats']), _words(m['from']), _words(m['to']),
        optionalInstant(m['plannedAt']), optionalInstant(m['startedAt']), optionalInstant(m['endedAt']));
  }
}

/// Another passenger of the same car at the time of the alert.
class IncidentPassenger {
  const IncidentPassenger(this.person, this.state, this.seats);
  final IncidentParty person;
  final String state;
  final int seats;
  factory IncidentPassenger.parse(Object? value, String kind) {
    final m = exact(value, {'person', 'state', 'seats'});
    final state = m['state'] is String ? m['state'] as String : throw const ResponseShapeError();
    return IncidentPassenger(IncidentParty.parse(m['person']), reservationState(kind, state) ?? 'État inconnu', _atLeastOne(m['seats']));
  }
}

class EmergencyDetail {
  const EmergencyDetail(this.firstAt, this.lastAt, this.presses, this.called, this.latitude, this.longitude, this.positionAt, this.positionErased);
  final DateTime firstAt, lastAt;
  final int presses;
  /// The last emergency number chosen; null when only the team was told.
  final String? called;
  final double? latitude, longitude;
  final DateTime? positionAt;
  final bool positionErased;
  /// As a map application reads it; null without a position.
  String? get position => latitude == null ? null : '${latitude!.toStringAsFixed(6)}, ${longitude!.toStringAsFixed(6)}';
  factory EmergencyDetail.parse(Object? value) {
    final m = exact(value, {'firstAt', 'lastAt', 'presses', 'called', 'latitude', 'longitude', 'positionAt', 'positionErased'});
    final lat = m['latitude'], lon = m['longitude'], called = m['called'], at = optionalInstant(m['positionAt']), erased = _yes(m['positionErased']);
    final none = lat == null && lon == null && at == null;
    final some = lat is num && lon is num && at != null && lat.abs() <= 90 && lon.abs() <= 180 && !erased;
    if (!none && !some || called != null && !emergencyServices.containsKey(called)) throw const ResponseShapeError();
    return EmergencyDetail(instant(m['firstAt']), instant(m['lastAt']), _atLeastOne(m['presses']), called as String?, (lat as num?)?.toDouble(),
        (lon as num?)?.toDouble(), at, erased);
  }
}

/// « Montrer le compte » (founder, 30 December 2026): how often the client of a report answered « Non » to « Es-tu bien
/// arrivé ? », and how many of these ended without action. Both null when the account is out of the agent's reach.
class ArrivalAnswers {
  const ArrivalAnswers(this.incidentId, this.days, this.denied, this.dismissed);
  final String incidentId;
  final int days;
  final int? denied, dismissed;
  factory ArrivalAnswers.parse(Object? value) {
    final m = exact(value, {'incidentId', 'days', 'denied', 'dismissed'});
    final denied = m['denied'], dismissed = m['dismissed'], id = uuid(m['incidentId']), days = _atLeastOne(m['days']);
    if (denied == null && dismissed == null) return ArrivalAnswers(id, days, null, null);
    if (denied is! int || dismissed is! int || dismissed < 0 || dismissed > denied) throw const ResponseShapeError();
    return ArrivalAnswers(id, days, denied, dismissed);
  }

  /// In words; null when there is nothing to say.
  String? get words {
    final said = denied, closed = dismissed;
    if (said == null || closed == null) return null;
    if (said == 0) return 'Aucun « Non » en $days jours.';
    return '$said fois « Non » en $days jours${closed == 0 ? '' : ', dont $closed sans suite'}.';
  }
}

const emergencyServices = {'117': 'police', '113': 'gendarmerie', '118': 'pompiers'};

class IncidentContext {
  const IncidentContext(this.incidentId, this.reservationKind, this.reportedBy, this.trip, this.client, this.driver, this.others, this.alert);
  final String incidentId, reservationKind;
  /// client or driver.
  final String reportedBy;
  final IncidentTrip trip;
  final IncidentParty client, driver;
  final List<IncidentPassenger> others;
  /// Null for an ordinary report.
  final EmergencyDetail? alert;
  factory IncidentContext.parse(Object? value) {
    final m = exact(value, {'incidentId', 'reservationId', 'reservationKind', 'reportedBy', 'trip', 'client', 'driver', 'others', 'alert'});
    final kind = m['reservationKind'], others = m['others'];
    if (!reservationKindLabels.containsKey(kind) || !{'client', 'driver'}.contains(m['reportedBy']) || others is! List || others.length > 30) {
      throw const ResponseShapeError();
    }
    uuid(m['reservationId']);
    return IncidentContext(uuid(m['incidentId']), kind as String, m['reportedBy'] as String, IncidentTrip.parse(m['trip'], kind),
        IncidentParty.parse(m['client']), IncidentParty.parse(m['driver']),
        List.unmodifiable(others.map((other) => IncidentPassenger.parse(other, kind))), m['alert'] == null ? null : EmergencyDetail.parse(m['alert']));
  }
}
