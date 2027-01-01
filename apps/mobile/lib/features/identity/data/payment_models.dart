import 'vehicle_photo_models.dart';

/// R14 (K33): what the server says about money. The phone never decides an amount or a status.
const paymentPurposes = {'ride', 'voyage', 'subscription', 'topup', 'return'};
const paymentMethods = {'cm.mtn', 'cm.orange', 'credit', 'earnings'};
const paymentStates = {'pending', 'succeeded', 'failed', 'review'};
const withdrawalStates = {'pending', 'succeeded', 'failed'};
const pockets = {'credit', 'earnings'};
/// 'referral_bonus' (R05/R03): a bonus paid to the earnings for a ride of a referred person; the line says only the
/// amount and the date, never who rode. 'referral_bonus_reversal' (founder, 6 December 2026): that bonus taken back from
/// the earnings once the ride or seat it came from is refunded in full; always money leaving, the day only as well.
const walletKinds = {'deposit', 'service_payment', 'settlement', 'withdrawal', 'withdrawal_reversed', 'referral_bonus',
  'referral_bonus_reversal', 'other'};
/// By pocket, then by network: thousandths of the sum received, and francs.
typedef WithdrawalFees = Map<String, Map<String, ({int perMille, int fixed})>>;

/// R14 withdrawal fees, the server's rule shown before confirming (the server's amount always wins).
/// Founder, 3 December 2026, in thousandths and francs, rounded up once to the franc; SasPay's prices of 30 December,
/// the same by MTN and by Orange. Earnings: the payout price plus 1 % (3.7 % + 100 F). Credit: 7 % + 210 F, so a deposit
/// taken back without riding still pays the collection fee and leaves Ouimoon 1 %.
/// Founder, 30 December 2026 (K108): these until the server says today's ([withdrawalFeesOf]); they follow the provider's.
const WithdrawalFees withdrawalPrice = {
  'earnings': {'cm.mtn': (perMille: 37, fixed: 100), 'cm.orange': (perMille: 37, fixed: 100)},
  'credit': {'cm.mtn': (perMille: 70, fixed: 210), 'cm.orange': (perMille: 70, fixed: 210)},
};
const topupMin = 500, topupMax = 200000, withdrawMax = 200000;
/// The smallest withdrawal until the server says the founder's own ([withdrawalMinimumXaf]).
const withdrawMin = 2000;
final _uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');

/// What arrives on the number when [total] leaves the pocket (founder, 15 December 2026: the fee is part of the sum
/// withdrawn). The fee is the rest, to the franc; the prices above apply to the sum received.
int withdrawalReceived(String pocket, String method, int total, [WithdrawalFees fees = withdrawalPrice]) {
  final price = fees[pocket]![method]!;
  return (total - price.fixed) * 1000 ~/ (1000 + price.perMille);
}

Never _bad() => throw const PhotoProblem(PhotoFailure.invalidResponse);
Map<String, dynamic> _exact(Object? value, Set<String> fields) {
  if (value is! Map<String, dynamic> || value.length != fields.length || !value.keys.every(fields.contains)) _bad();
  return value;
}
int _amount(Object? v) => v is int && v >= 0 && v <= 100000000 ? v : _bad();
/// A pocket's balance may be below zero: a driver's earnings after a refund taken back from them (review of 6 December
/// 2026). His next rides fill the hole; withdrawals and account deletion wait until then.
int _balance(Object? v) => v is int && v >= -100000000 && v <= 100000000 ? v : _bad();
DateTime? _time(Object? v, {bool required = true}) {
  if (v == null && !required) return null;
  final parsed = v is String ? DateTime.tryParse(v) : null;
  return parsed ?? _bad();
}
String _id(Object? v) => v is String && _uuid.hasMatch(v) ? v : _bad();
String _in(Object? v, Set<String> allowed) => v is String && allowed.contains(v) ? v : _bad();

class PaymentView {
  const PaymentView(this.paymentId, this.purpose, this.targetId, this.method, this.chargedXaf, this.state, this.applied,
      {this.checkoutUrl, this.replay = false});
  final String paymentId, purpose, method, state;
  final String? targetId;
  /// The server answered with a payment that already existed (same request, or a payment of the same service on its way).
  final bool replay;
  /// The provider's own payment page (SasPay for Orange Money, MoneyFusion): the payer confirms there.
  final Uri? checkoutUrl;
  final int chargedXaf;
  final bool applied;
  bool get pending => state == 'pending';

  static PaymentView parse(Object? value) {
    final v = _exact(value, const {'paymentId', 'purpose', 'targetId', 'method', 'chargedXaf', 'creditedXaf', 'feeXaf', 'state',
      'applied', 'createdAt', 'settledAt', 'idempotentReplay', 'checkoutUrl'});
    _amount(v['creditedXaf']);
    _amount(v['feeXaf']);
    _time(v['createdAt']);
    _time(v['settledAt'], required: false);
    if (v['applied'] is! bool || v['idempotentReplay'] is! bool) _bad();
    return PaymentView(_id(v['paymentId']), _in(v['purpose'], paymentPurposes), v['targetId'] == null ? null : _id(v['targetId']),
        _in(v['method'], paymentMethods), _amount(v['chargedXaf']), _in(v['state'], paymentStates), v['applied'] as bool,
        checkoutUrl: _page(v['checkoutUrl']), replay: v['idempotentReplay'] as bool);
  }

  /// The providers whose page the server may send (SasPayProvider.page, MoneyFusionProvider).
  static const _pageHosts = ['saspay.me', 'moneyfusion.net'];

  /// Only an https page of the provider is ever opened.
  static Uri? _page(Object? v) {
    if (v == null) return null;
    final uri = v is String && v.length <= 300 ? Uri.tryParse(v) : null;
    final host = uri?.host ?? '';
    if (uri == null || uri.scheme != 'https' || !_pageHosts.any((h) => host == h || host.endsWith('.$h'))) _bad();
    return uri;
  }
}

class WithdrawalView {
  const WithdrawalView(this.withdrawalId, this.pocket, this.method, this.amountXaf, this.feeXaf, this.state);
  final String withdrawalId, pocket, method, state;
  final int amountXaf, feeXaf;

  static WithdrawalView parse(Object? value) {
    final v = _exact(value, const {'withdrawalId', 'pocket', 'method', 'amountXaf', 'feeXaf', 'state', 'createdAt', 'settledAt',
      'idempotentReplay'});
    _time(v['createdAt']);
    _time(v['settledAt'], required: false);
    if (v['idempotentReplay'] is! bool) _bad();
    return WithdrawalView(_id(v['withdrawalId']), _in(v['pocket'], pockets), _in(v['method'], const {'cm.mtn', 'cm.orange'}), _amount(v['amountXaf']), _amount(v['feeXaf']),
        _in(v['state'], withdrawalStates));
  }
}

class WalletLine {
  const WalletLine(this.at, this.pocket, this.amountXaf, this.kind);
  final DateTime at;
  final String pocket, kind;
  /// Positive when money came in, negative when it went out.
  final int amountXaf;
}

class WalletView {
  const WalletView(this.creditXaf, this.earningsXaf, this.lines);
  final int creditXaf, earningsXaf;
  final List<WalletLine> lines;

  static WalletView parse(Object? value) {
    final v = _exact(value, const {'creditXaf', 'earningsXaf', 'lines'});
    final lines = v['lines'];
    if (lines is! List || lines.length > 50) _bad();
    return WalletView(_balance(v['creditXaf']), _balance(v['earningsXaf']), List.unmodifiable([
      for (final line in lines)
        (() {
          final l = _exact(line, const {'at', 'pocket', 'amountXaf', 'kind'});
          final amount = l['amountXaf'];
          if (amount is! int || amount == 0 || amount.abs() > 100000000) _bad();
          final kind = _in(l['kind'], walletKinds);
          // A bonus taken back is a debit: never shown as money coming in.
          if (kind == 'referral_bonus_reversal' && amount > 0) _bad();
          return WalletLine(_time(l['at'])!, _in(l['pocket'], pockets), amount, kind);
        })(),
    ]));
  }
}

/// Founder, 16 December 2026: money this account paid for a ride or a seat and that nobody has received yet.
class HeldMoneyItem {
  const HeldMoneyItem(this.kind, this.reservationId, this.createdAt, this.amountXaf, this.state);
  /// 'ride', 'voyage' or 'return' (K116: [reservationId] is then the return's own).
  final String kind, reservationId;
  final DateTime createdAt;
  final int amountXaf;
  /// 'paid' (not boarded yet), 'riding', 'asked' (waits for « Es-tu bien arrivé ? »), 'disputed' or 'leaving'.
  final String state;
}

class HeldMoneyView {
  const HeldMoneyView(this.totalXaf, this.items);
  final int totalXaf;
  final List<HeldMoneyItem> items;

  static HeldMoneyView parse(Object? value) {
    final v = _exact(value, const {'totalXaf', 'items'});
    final rows = v['items'], total = _amount(v['totalXaf']);
    if (rows is! List || rows.length > 50) _bad();
    final items = List<HeldMoneyItem>.unmodifiable([
      for (final row in rows)
        (() {
          final i = _exact(row, const {'kind', 'reservationId', 'createdAt', 'amountXaf', 'state'});
          final amount = _amount(i['amountXaf']), kind = _in(i['kind'], const {'ride', 'voyage', 'return'});
          if (amount == 0) _bad();
          return HeldMoneyItem(kind, _id(i['reservationId']), _time(i['createdAt'])!, amount,
              _in(i['state'], const {'paid', 'riding', 'asked', 'disputed', 'leaving'}));
        })(),
    ]);
    final sum = items.fold<int>(0, (all, item) => all + item.amountXaf);
    // The list stops at fifty; the total never does.
    if (items.length < 50 ? total != sum : total < sum) _bad();
    return HeldMoneyView(total, items);
  }
}

/// Whether the payment provider has still to activate the withdrawals: {state: open|soon}, nothing else.
bool withdrawalOpeningSoon(Object? value) =>
    _in(_exact(value, const {'state'})['state'], const {'open', 'soon'}) == 'soon';

/// What a withdrawal costs now (K108): both pockets, both networks, nothing else.
WithdrawalFees withdrawalFeesOf(Object? value) {
  final pockets = _exact(_exact(value, const {'pockets'})['pockets'], const {'earnings', 'credit'});
  int bounded(Object? v, int max) => _amount(v) <= max ? v! as int : _bad();
  return Map.unmodifiable({for (final MapEntry(key: pocket, value: networks) in pockets.entries) pocket: Map<String, ({int perMille, int fixed})>.unmodifiable({
    for (final MapEntry(key: method, value: fee) in _exact(networks, const {'cm.mtn', 'cm.orange'}).entries)
      method: (perMille: bounded(_exact(fee, const {'perMille', 'fixedXaf'})['perMille'], 500), fixed: bounded((fee as Map)['fixedXaf'], 5000)),
  })});
}

/// The smallest withdrawal, set by the founder (K104, 28 December 2026): {minimumXaf}, from 500 to 10 000 F.
int withdrawalMinimumXaf(Object? value) {
  final xaf = _amount(_exact(value, const {'minimumXaf'})['minimumXaf']);
  return xaf >= 500 && xaf <= 10000 ? xaf : _bad();
}

/// A private driver's subscription period (K32): awaiting payment until the provider confirms it.
class SubscriptionPeriodView {
  const SubscriptionPeriodView(this.periodId, this.state, this.priceXaf, this.startsAt, this.endsAt);
  final String periodId, state;
  final int priceXaf;
  final DateTime? startsAt, endsAt;

  static SubscriptionPeriodView parse(Object? value) {
    final v = _exact(value, const {'periodId', 'state', 'priceXaf', 'startsAt', 'endsAt', 'createdAt'});
    _time(v['createdAt']);
    return SubscriptionPeriodView(_id(v['periodId']), _in(v['state'], const {'awaiting_payment', 'paid', 'refunded'}),
        _amount(v['priceXaf']), _time(v['startsAt'], required: false), _time(v['endsAt'], required: false));
  }
}
