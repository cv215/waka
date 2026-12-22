import 'vehicle_photo_models.dart';

/// One month of the person (K88): finished rides and voyages, what they paid, what Ouimoon paid for them.
class MonthSummary {
  const MonthSummary(this.year, this.month, this.rides, this.voyages, this.spentXaf, this.savedXaf, this.favorite);
  final int year, month, rides, voyages, spentXaf, savedXaf;
  /// « shared » or « vip », the one taken most; null without a ride.
  final String? favorite;
}

/// The person's own discount of the month, once Ouimoon has accepted it: an amount on each of a few rides.
class MonthlyDiscount {
  const MonthlyDiscount(this.discountXaf, this.rides, this.ridesLeft, this.endsAt);
  final int discountXaf, rides, ridesLeft;
  final DateTime endsAt;
  /// The last day it can be used, in Douala: it ends at midnight, so the day before that moment.
  (int, int, int) get lastDay {
    final last = _douala(endsAt.subtract(const Duration(seconds: 1)));
    return (last.year, last.month, last.day);
  }
}

/// « Mes offres sur mesure » (K88): on or off, the last two months, and the discount of the month if there is one.
class MonthlyOfferView {
  const MonthlyOfferView(this.active, this.months, this.offer, this.nextAt);
  final bool active;
  final List<MonthSummary> months;
  final MonthlyDiscount? offer;
  final DateTime nextAt;
  /// The month whose first day brings the next calculation.
  int get nextMonth => _douala(nextAt).month;

  static MonthlyOfferView parse(Object? value) {
    try {
      final m = _map(value, const {'active', 'since', 'months', 'offer', 'nextAt'});
      final active = m['active'], months = m['months'];
      if (active is! bool || (m['since'] == null) == active || months is! List || months.length != (active ? 2 : 0) || (!active && m['offer'] != null)) {
        throw const FormatException();
      }
      if (active) _time(m['since']);
      return MonthlyOfferView(active, List.unmodifiable(months.map(_month)), m['offer'] == null ? null : _discount(m['offer']), _time(m['nextAt']));
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }

  static MonthSummary _month(Object? value) {
    final m = _map(value, const {'month', 'rides', 'voyages', 'spentXaf', 'savedXaf', 'favorite'});
    final name = m['month'], favorite = m['favorite'];
    final match = name is String ? RegExp(r'^(20[0-9]{2})-(0[1-9]|1[0-2])$').firstMatch(name) : null;
    if (match == null || !{null, 'shared', 'vip'}.contains(favorite)) throw const FormatException();
    return MonthSummary(int.parse(match[1]!), int.parse(match[2]!), _count(m['rides'], 0, 100000), _count(m['voyages'], 0, 100000),
        _count(m['spentXaf'], 0, 1000000000), _count(m['savedXaf'], 0, 1000000000), favorite as String?);
  }

  static MonthlyDiscount _discount(Object? value) {
    final m = _map(value, const {'discountXaf', 'rides', 'ridesLeft', 'endsAt'});
    final rides = _count(m['rides'], 1, 10);
    return MonthlyDiscount(_count(m['discountXaf'], 1, 50000), rides, _count(m['ridesLeft'], 1, rides), _time(m['endsAt']));
  }

  static Map<String, dynamic> _map(Object? value, Set<String> keys) {
    if (value is! Map<String, dynamic> || value.length != keys.length || !value.keys.every(keys.contains)) throw const FormatException();
    return value;
  }

  static int _count(Object? value, int min, int max) => value is int && value >= min && value <= max ? value : throw const FormatException();
  static DateTime _time(Object? value) => value is String && value.endsWith('Z') ? DateTime.parse(value).toUtc() : throw const FormatException();
}

/// Douala has no summer time: one hour ahead of UTC all year.
DateTime _douala(DateTime at) => at.toUtc().add(const Duration(hours: 1));
