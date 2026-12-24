import 'models.dart';

/// K92 (founder, 24 December 2026): who signs drivers up in the street, what each brought, and how people heard about
/// Ouimoon. No amount anywhere: what a commercial receives is settled outside the administration.
const commercialCities = {'YAOUNDE': 'Yaoundé', 'DOUALA': 'Douala', 'OTHER': 'Autre ville'};
const welcomeSourceNames = {
  'COMMERCIAL': 'Un commercial',
  'FRIEND': 'Un proche',
  'DRIVER': 'Un chauffeur',
  'FLYER': 'Un flyer ou une affiche',
  'SOCIAL': 'Les réseaux sociaux',
  'SEARCH': 'Une recherche internet',
  'OTHER': 'Autre',
  'SKIPPED': 'Question passée',
};
final _code = RegExp(r'^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}$');
const _categories = {'taxi', 'private'};
const _states = {'draft', 'submitted', 'correction_requested', 'approved', 'refused', 'replaced', 'withdrawn'};

int _count(Object? value) => value is int && value >= 0 ? value : throw const ResponseShapeError();
String _name(Object? value) => value is String && value.isNotEmpty && value.length <= 80 ? value : throw const ResponseShapeError();
bool _flag(Object? value) => value is bool ? value : throw const ResponseShapeError();

/// One commercial: the month's drivers ([registered], [sent], [approved]) and all of them since the start.
class CommercialView {
  const CommercialView(this.id, this.name, this.city, this.code, this.active, this.registered, this.sent, this.approved, this.toCheck,
      this.allRegistered, this.allSent, this.allApproved);
  final String id, name, city, code;
  final bool active;
  /// Among the month's approved drivers: how many to look at before paying.
  final int toCheck;
  final int registered, sent, approved, allRegistered, allSent, allApproved;

  factory CommercialView.parse(Object? value) {
    final m = exact(value, {'id', 'name', 'city', 'code', 'active', 'createdAt', 'registered', 'sent', 'approved', 'toCheck', 'allRegistered', 'allSent', 'allApproved'});
    instant(m['createdAt']);
    final city = m['city'], code = m['code'];
    if (!commercialCities.containsKey(city) || code is! String || !_code.hasMatch(code)) throw const ResponseShapeError();
    final c = CommercialView(uuid(m['id']), _name(m['name']), city as String, code, _flag(m['active']), _count(m['registered']), _count(m['sent']),
        _count(m['approved']), _count(m['toCheck']), _count(m['allRegistered']), _count(m['allSent']), _count(m['allApproved']));
    if (c.registered > c.allRegistered || c.sent > c.allSent || c.approved > c.allApproved || c.allSent > c.allRegistered || c.toCheck > c.approved) throw const ResponseShapeError();
    return c;
  }
}

class CommercialMonth {
  const CommercialMonth(this.month, this.commercials, this.sources, this.mayManage, this.mayReadDrivers);
  final String month;
  final List<CommercialView> commercials;
  final Map<String, int> sources;
  final bool mayManage, mayReadDrivers;

  factory CommercialMonth.parse(Object? value) {
    final m = exact(value, {'month', 'commercials', 'sources', 'mayManage', 'mayReadDrivers'});
    final month = m['month'], list = m['commercials'], sources = m['sources'];
    if (month is! String || !RegExp(r'^20\d\d-(0[1-9]|1[0-2])$').hasMatch(month) || list is! List || list.length > 500 || sources is! List) {
      throw const ResponseShapeError();
    }
    final counts = <String, int>{};
    for (final entry in sources) {
      final s = exact(entry, {'source', 'count'});
      if (!welcomeSourceNames.containsKey(s['source']) || counts.containsKey(s['source'])) throw const ResponseShapeError();
      counts[s['source'] as String] = _count(s['count']);
    }
    return CommercialMonth(month, List.unmodifiable(list.map(CommercialView.parse)), Map.unmodifiable(counts), _flag(m['mayManage']), _flag(m['mayReadDrivers']));
  }
}

/// A driver of one commercial. [name] is null when he gave none, or closed his account.
class CommercialDriver {
  const CommercialDriver(this.accountId, this.name, this.category, this.fileState, this.account, this.sameCar, this.linkedAt, this.sentAt, this.approvedAt);
  final String accountId;
  final String? name, category, fileState;
  /// open, suspended or closed.
  final String account;
  /// Another account sent a file for the same car.
  final bool sameCar;
  final DateTime linkedAt;
  final DateTime? sentAt, approvedAt;

  static (List<CommercialDriver>, bool) parseList(Object? value) {
    final m = exact(value, {'drivers', 'more'});
    final list = m['drivers'];
    if (list is! List || list.length > 300) throw const ResponseShapeError();
    return (List.unmodifiable(list.map(CommercialDriver.parse)), _flag(m['more']));
  }

  factory CommercialDriver.parse(Object? value) {
    final m = exact(value, {'accountId', 'name', 'category', 'fileState', 'account', 'sameCar', 'linkedAt', 'sentAt', 'approvedAt'});
    final category = m['category'], state = m['fileState'];
    if ((category == null) != (state == null) || (category != null && (!_categories.contains(category) || !_states.contains(state)))) throw const ResponseShapeError();
    final account = m['account'];
    if (!{'open', 'suspended', 'closed'}.contains(account)) throw const ResponseShapeError();
    return CommercialDriver(uuid(m['accountId']), m['name'] == null ? null : _name(m['name']), category as String?, state as String?, account as String, _flag(m['sameCar']), instant(m['linkedAt']),
        m['sentAt'] == null ? null : instant(m['sentAt']), m['approvedAt'] == null ? null : instant(m['approvedAt']));
  }

  /// What to look at before paying him; empty when nothing stands out.
  List<String> get doubts => [
    if (account == 'suspended') 'Compte suspendu',
    if (account == 'closed') 'Compte fermé',
    if (sameCar) 'Même voiture qu’un autre compte',
  ];

  /// Where he stands, in one word the founder pays on: approved once is approved for good.
  String get standing => approvedAt != null ? 'Validé' : switch (fileState) {
    null => 'Inscrit, pas de dossier',
    'draft' => 'Dossier commencé',
    'submitted' => 'Dossier à examiner',
    'correction_requested' => 'Correction demandée',
    'refused' => 'Refusé',
    _ => 'Dossier fermé',
  };
}
