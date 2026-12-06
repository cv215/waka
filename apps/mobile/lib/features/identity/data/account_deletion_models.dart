/// Deleting one's own account (simulation of 5 December 2026, blocker B2; Google Play asks for it in the app).
library;

/// What must be finished before deleting, as the server names it. Null: nothing, the deletion can start.
/// DEBT_TO_SETTLE (review of 6 December 2026): a pocket is below zero, for instance a driver's earnings after a refund
/// taken back from them; the debt is settled first, never erased with the account.
/// PAYMENT_DISPUTE_OPEN (second review of 6 December 2026): a client contests the payment of one of the driver's rides or
/// voyages; the driver waits for the decision, so a refund is never escaped by deleting the account.
const accountDeletionBlockers = {
  'STAFF', 'RIDE_IN_PROGRESS', 'VOYAGE_AHEAD', 'PAYMENT_IN_PROGRESS', 'DEBT_TO_SETTLE', 'PAYMENT_DISPUTE_OPEN',
  'MONEY_TO_WITHDRAW', 'RENOUNCE_REQUIRED', 'NO_EMAIL',
};

/// The shape of every blocker name: uppercase letters and underscores, 3 to 48 of them.
final _blockerShape = RegExp(r'^[A-Z][A-Z_]{2,47}$');

/// A blocker the server may name: one this app knows, or one a newer server added, of the same shape. A newer one is
/// kept and told in general words, so the page still works; anything else is refused as an unreadable answer.
bool isDeletionBlocker(String code) => accountDeletionBlockers.contains(code) || _blockerShape.hasMatch(code);

/// GET /api/v1/me/account-deletion: whether the account can be deleted now, and the balance left.
class AccountDeletionCheck {
  const AccountDeletionCheck(this.creditXaf, this.earningsXaf, this.blocker, this.renounceNeeded, this.delayDays,
      this.withdrawFirstXaf);
  final int creditXaf, earningsXaf, delayDays, withdrawFirstXaf;
  final String? blocker;
  /// A balance is left, below the withdrawal minimum: the person gives it up in writing to go on.
  final bool renounceNeeded;
  int get leftXaf => creditXaf + earningsXaf;

  static AccountDeletionCheck parse(Object? value) {
    const fields = {'creditXaf', 'earningsXaf', 'blocker', 'renounceNeeded', 'delayDays', 'withdrawFirstXaf'};
    if (value is! Map<String, dynamic> || value.length != fields.length || !value.keys.every(fields.contains)) {
      throw const FormatException();
    }
    final credit = _amount(value['creditXaf']), earnings = _amount(value['earningsXaf']);
    final days = value['delayDays'], minimum = value['withdrawFirstXaf'], blocker = value['blocker'], renounce = value['renounceNeeded'];
    if (days is! int || days < 1 || days > 365 || minimum is! int || minimum < 1 || minimum > 1000000 || renounce is! bool
        || (blocker != null && (blocker is! String || !isDeletionBlocker(blocker)))
        || (renounce && (blocker != null || credit + earnings == 0))) {
      throw const FormatException();
    }
    return AccountDeletionCheck(credit, earnings, blocker as String?, renounce, days, minimum);
  }

  static int _amount(Object? value) {
    if (value is! int || value < 0 || value > 100000000) throw const FormatException();
    return value;
  }
}

/// POST …/verifications: the account is closed and will be erased at [dueAt], unless the person signs in again before.
DateTime parseDeletionDue(Object? value) {
  if (value is! Map<String, dynamic> || value.length != 1 || value['dueAt'] is! String) throw const FormatException();
  final text = value['dueAt'] as String;
  if (!text.endsWith('Z')) throw const FormatException();
  return DateTime.parse(text).toUtc();
}
