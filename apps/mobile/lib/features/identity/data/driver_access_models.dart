import 'vehicle_photo_models.dart';

const driverAccessStates = {'none', 'provisional', 'active', 'new_reservations_blocked', 'subscription_required'};
const _bases = {'taxi_no_subscription', 'provisional_before_first_service', 'trial', 'paid_period'};
const _reasons = {'NO_APPLICATION', 'NOT_APPROVED', 'DOCUMENT_EXPIRED', 'DOCUMENT_NOT_VALID', 'REQUIREMENTS_NOT_QUALIFIED',
  'SUBSCRIPTION_REQUIRED', 'AUTHORIZATION_WITHDRAWN'};
final _uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');
final _code = RegExp(r'^[A-Z][A-Z0-9_]{2,47}$');

/// Founder, 13 December 2026: the authorization withdrawn by the team, as the driver reads it. The reason is a code of
/// the closed list; the examiner's own text stays with the team and never reaches the phone.
class DriverWithdrawal {
  const DriverWithdrawal(this.reasonCode, this.category, this.withdrawnAt);
  final String reasonCode, category;
  final DateTime withdrawnAt;

  static DriverWithdrawal? parse(Object? value) {
    if (value == null) return null;
    if (value is! Map<String, dynamic> || value.length != 3) throw const FormatException();
    final reason = value['reasonCode'], category = value['category'], at = value['withdrawnAt'];
    final when = at is String ? DateTime.tryParse(at) : null;
    if (reason is! String || !_code.hasMatch(reason) || (category != 'taxi' && category != 'private') || when == null) {
      throw const FormatException();
    }
    return DriverWithdrawal(reason, category as String, when.toUtc());
  }
}

/// A32 (K23): the effective access computed by the server; the phone never decides it.
class DriverAccessView {
  const DriverAccessView(this.access, this.basis, this.category, this.reasons, this.documentsToRenew, this.trial,
      [this.withdrawal, this.applicationId]);
  final String access;
  final String? basis, category, trial;
  final List<String> reasons, documentsToRenew;
  final DriverWithdrawal? withdrawal;
  /// The file this access comes from: the one that receives the pieces sent after the approval (K58).
  final String? applicationId;

  static DriverAccessView parse(Object? value) {
    try {
      const fields = {'access', 'basis', 'applicationId', 'category', 'admissionState', 'reasons', 'documentsToRenew',
        'trial', 'serverTime', 'withdrawal'};
      // `withdrawal` may be missing (a server of before 13 December 2026, or one rolled back): no withdrawal then.
      if (value is! Map<String, dynamic> || !value.keys.every(fields.contains)
          || value.length != (value.containsKey('withdrawal') ? fields.length : fields.length - 1)) {
        throw const FormatException();
      }
      final access = value['access'], basis = value['basis'], category = value['category'], trial = value['trial'];
      final reasons = value['reasons'], renew = value['documentsToRenew'], id = value['applicationId'];
      if (!driverAccessStates.contains(access) || !(basis == null || _bases.contains(basis)) ||
          !(category == null || category == 'taxi' || category == 'private') || !(trial == null || {'not_started', 'running', 'ended'}.contains(trial)) ||
          !(id == null || id is String && _uuid.hasMatch(id)) || reasons is! List || !reasons.every(_reasons.contains) ||
          renew is! List || !renew.every((c) => c is String && _code.hasMatch(c)) ||
          (access == 'active' || access == 'provisional') != (basis != null)) {
        throw const FormatException();
      }
      final withdrawal = DriverWithdrawal.parse(value['withdrawal']);
      // A withdrawal is told only to a driver who has no access any more.
      if (withdrawal != null && access != 'none') throw const FormatException();
      return DriverAccessView(access as String, basis as String?, category as String?,
          List.unmodifiable(reasons.cast<String>()), List.unmodifiable(renew.cast<String>()), trial as String?, withdrawal,
          id as String?);
    } on FormatException {
      throw const PhotoProblem(PhotoFailure.invalidResponse);
    }
  }
}
