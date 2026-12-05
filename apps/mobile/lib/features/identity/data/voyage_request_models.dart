/// Founder, 4 and 5 December 2026: a client who finds no voyage publishes a request (towns, day, seats); the drivers who
/// make that trip are told, and the client is told when a voyage answers it. Prices stay the ones the driver sets.
const maxRequestSeats = 5;
final _uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');
final _day = RegExp(r'^\d{4}-\d{2}-\d{2}$');
const _fields = {'requestId', 'fromPlace', 'toPlace', 'travelDay', 'seats', 'state', 'driversAlerted', 'createdAt',
  'idempotentReplay'};

/// A town as the server accepts it: 2 to 60 characters of plain text with a Latin letter, no line break, no `<` nor
/// `>`, no invisible or blank-looking character.
bool validTown(String text) {
  final town = text.trim();
  final length = town.runes.length;
  return length >= 2 && length <= 60
      && town.runes.any((c) => ((c | 0x20) >= 0x61 && (c | 0x20) <= 0x7a) || (c >= 0xc0 && c <= 0x24f && c != 0xd7 && c != 0xf7))
      && !town.runes.any((c) => c == 0x3c || c == 0x3e || c < 0x20 || (c >= 0x7f && c <= 0x9f)
          || (c >= 0x200b && c <= 0x200f) || (c >= 0x2028 && c <= 0x202e) || (c >= 0x2066 && c <= 0x2069) || c == 0xfeff
          || c == 0x115f || c == 0x1160 || c == 0x3164 || c == 0xffa0 || c == 0x2800);
}

/// The day as the server reads it (Douala time), « 2026-12-12 ».
String requestDay(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

class VoyageRequestView {
  const VoyageRequestView(this.requestId, this.fromPlace, this.toPlace, this.travelDay, this.seats, this.state, this.driversAlerted);
  final String requestId, fromPlace, toPlace, state;
  /// The day of travel (a date: year, month and day only).
  final DateTime travelDay;
  final int seats, driversAlerted;
  bool get open => state == 'open';

  static VoyageRequestView parse(Object? value) {
    if (value is! Map<String, dynamic> || value.length != _fields.length || !value.keys.every(_fields.contains)) {
      throw const FormatException();
    }
    final id = value['requestId'], from = value['fromPlace'], to = value['toPlace'], day = value['travelDay'];
    final seats = value['seats'], state = value['state'], alerted = value['driversAlerted'];
    if (id is! String || !_uuid.hasMatch(id) || from is! String || !validTown(from) || to is! String || !validTown(to)
        || day is! String || !_day.hasMatch(day) || seats is! int || seats < 1 || seats > maxRequestSeats
        || (state != 'open' && state != 'cancelled') || alerted is! int || alerted < 0 || alerted > 1000
        || value['createdAt'] is! String || value['idempotentReplay'] is! bool) {
      throw const FormatException();
    }
    final parsed = DateTime.parse(day);
    if (requestDay(parsed) != day) throw const FormatException();
    return VoyageRequestView(id, from, to, parsed, seats, state as String, alerted);
  }

  static List<VoyageRequestView> parseList(Object? value) {
    if (value is! List || value.length > 100) throw const FormatException();
    return List.unmodifiable(value.map(parse));
  }
}
