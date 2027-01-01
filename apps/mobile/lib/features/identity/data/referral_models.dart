import 'vehicle_photo_models.dart';

/// Same alphabet as the server: no 0/O or 1/I.
final referralCodePattern = RegExp(r'^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{8}$');

Map<String, dynamic> _exact(Object? value, Set<String> fields) {
  if (value is! Map<String, dynamic> || value.length != fields.length || !value.keys.every(fields.contains)) {
    throw const FormatException();
  }
  return value;
}

DateTime? _instant(Object? value) {
  if (value == null) return null;
  if (value is! String || !value.endsWith('Z')) throw const FormatException();
  return DateTime.parse(value).toUtc();
}

/// A whole number of francs or of rides: 0 or more, within the same bound as the other amounts of the app.
int _count(Object? value) => value is int && value >= 0 && value <= 100000000 ? value : throw const FormatException();

/// The hours a bonus waits for a claim before it is acquired: the payment-dispute window of a city ride, 1 to 4.
int _validationHours(Object? value) => value is int && value >= 1 && value <= 4 ? value : throw const FormatException();

/// The window a server that does not say it applies (the founder's starting value, 6 December 2026).
const defaultValidationHours = 4;

class ReferralView {
  const ReferralView(this.code, this.attached, this.attachedAt, {this.bonusesXaf = 0, this.bonusCount = 0, this.pendingXaf = 0,
      this.nextPayoutAt, this.validationHours = defaultValidationHours, this.replaced = false});
  final String code;
  final bool attached;
  final DateTime? attachedAt;
  /// R05/R03: the referral bonuses this account received in all, and the number of rides that paid one. Totals only:
  /// never who the referred people are, nor where they rode. 0 from a server that does not send them yet.
  final int bonusesXaf, bonusCount;
  /// Founder, 6 December 2026: the bonuses of rides of earlier Douala days, not yet paid nor cancelled, as one total (never
  /// one line per ride, nor a ride of today). 0 from a server that does not send it.
  final int pendingXaf;
  /// The next payout, 04:00 Douala (founder, 6 December 2026: a day's bonuses are all paid together the next day at 4 h);
  /// null from a server that does not send it.
  final DateTime? nextPayoutAt;
  /// How many hours after a ride its bonus is acquired when nobody claims ([defaultValidationHours] if not sent).
  final int validationHours;
  /// K119 (founder, 1 January 2027): this person is a prospector; their prospecting code takes the place of this one, which
  /// takes nobody new. The people it already has stay, with their bonuses.
  final bool replaced;

  static const _fields = {'referralCode', 'referrerAttached', 'attachedAt'};
  static const _optional = {'bonusesXaf', 'bonusCount', 'pendingXaf', 'nextPayoutAt', 'validationHours', 'replaced'};

  static ReferralView parse(Object? value) {
    try {
      // The totals, the payout time and the window are optional (an older server), each one alone; any other field is
      // still refused.
      final m = _exact(value, {..._fields, if (value is Map) ..._optional.where(value.containsKey)});
      final code = m['referralCode'], attached = m['referrerAttached'], at = _instant(m['attachedAt']);
      if (code is! String || !referralCodePattern.hasMatch(code) || attached is! bool || attached != (at != null)) {
        throw const FormatException();
      }
      final payout = m.containsKey('nextPayoutAt') ? _instant(m['nextPayoutAt']) : null;
      if (m.containsKey('nextPayoutAt') && payout == null) throw const FormatException();
      if (m.containsKey('replaced') && m['replaced'] is! bool) throw const FormatException();
      return ReferralView(code, attached, at,
          bonusesXaf: m.containsKey('bonusesXaf') ? _count(m['bonusesXaf']) : 0,
          bonusCount: m.containsKey('bonusCount') ? _count(m['bonusCount']) : 0,
          pendingXaf: m.containsKey('pendingXaf') ? _count(m['pendingXaf']) : 0,
          nextPayoutAt: payout,
          validationHours: m.containsKey('validationHours') ? _validationHours(m['validationHours']) : defaultValidationHours,
          replaced: m['replaced'] == true);
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

/// K109 (founder, 30 December 2026). [open]: a sponsor's code can still be given: none kept, no paid ride yet. [ask]: open,
/// and the person never said « Je n’ai pas de code », nor « Plus tard » at the first ride.
class SponsorInvitation {
  const SponsorInvitation({required this.open, required this.ask});
  final bool open, ask;

  static SponsorInvitation parse(Object? value) {
    try {
      final m = _exact(value, {'open', 'ask'});
      if (m['open'] is! bool || m['ask'] is! bool || (m['ask'] as bool && !(m['open'] as bool))) throw const FormatException();
      return SponsorInvitation(open: m['open'] as bool, ask: m['ask'] as bool);
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

/// K117 (founder, 31 December 2026): [discountXaf] less on each of the [rides] first rides in town of whoever gives their
/// sponsor's code, until [endsAt]; all null while the team does not run that offer. [invite]: it runs, this person finished a
/// first ride and nobody gave their code yet.
class ReferralAdvantage {
  const ReferralAdvantage({this.discountXaf, this.rides, this.endsAt, this.invite = false});
  final int? discountXaf, rides;
  final DateTime? endsAt;
  final bool invite;
  bool get running => discountXaf != null;

  static ReferralAdvantage parse(Object? value) {
    try {
      final m = _exact(value, {'discountXaf', 'rides', 'endsAt', 'invite'});
      final discount = m['discountXaf'], rides = m['rides'], ends = _instant(m['endsAt']), invite = m['invite'];
      if (invite is! bool) throw const FormatException();
      if (discount == null && rides == null && ends == null && !invite) return const ReferralAdvantage();
      if (discount is! int || discount < 1 || discount > 50000 || rides is! int || rides < 1 || rides > 10 || ends == null) throw const FormatException();
      return ReferralAdvantage(discountXaf: discount, rides: rides, endsAt: ends, invite: invite);
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}

/// Answer to an attachment; [created] is false when the same attachment was found again.
class LinkageView {
  const LinkageView(this.attachedAt, this.created);
  final DateTime attachedAt;
  final bool created;

  static LinkageView parse(Object? value) {
    try {
      final m = _exact(value, {'attachedAt', 'created'});
      final at = _instant(m['attachedAt']);
      if (at == null || m['created'] is! bool) throw const FormatException();
      return LinkageView(at, m['created'] as bool);
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}
