import 'models.dart';

/// K92 (founder, 24 December 2026), K119 (1 January 2027): who signs people up in the street, the drivers and the clients each
/// brought, never mixed, and how people heard about Ouimoon. No amount anywhere: what a prospector receives is settled outside
/// the administration.
const commercialCities = {'YAOUNDE': 'Yaoundé', 'DOUALA': 'Douala', 'OTHER': 'Autre ville'};
const welcomeSourceNames = {
  'COMMERCIAL': 'Un prospecteur',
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
/// NONE: a commercial of before, without an account. LEFT: no longer a prospector, his people stay counted.
const _holders = {'NONE', 'WORKING', 'PAUSED', 'LEFT'};

int _count(Object? value) => value is int && value >= 0 ? value : throw const ResponseShapeError();
String _name(Object? value) => value is String && value.isNotEmpty && value.length <= 80 ? value : throw const ResponseShapeError();
bool _flag(Object? value) => value is bool ? value : throw const ResponseShapeError();

/// One prospector: the month's drivers ([registered], [sent], [approved]) and clients ([clients], [clientsRidden]: of them, after a
/// first ride), and all of them since the start. [active]: the code counts people today.
class CommercialView {
  const CommercialView(this.id, this.name, this.city, this.code, this.active, this.registered, this.sent, this.approved, this.toCheck,
      this.allRegistered, this.allSent, this.allApproved,
      {this.holder = 'WORKING', this.accountId, this.clients = 0, this.clientsRidden = 0, this.allClients = 0, this.allClientsRidden = 0});
  final String id, name, city, code, holder;
  /// The prospector's account while in post, for whoever may open their sheet.
  final String? accountId;
  final bool active;
  /// Among the month's approved drivers: how many to look at before paying.
  final int toCheck;
  final int registered, sent, approved, allRegistered, allSent, allApproved, clients, clientsRidden, allClients, allClientsRidden;
  /// Somebody of before, whose code still waits for an Ouimoon account.
  bool get withoutAccount => holder == 'NONE';

  factory CommercialView.parse(Object? value) {
    final m = exact(value, {'id', 'name', 'city', 'code', 'active', 'holder', 'accountId', 'createdAt', 'registered', 'sent', 'approved', 'toCheck', 'allRegistered', 'allSent',
      'allApproved', 'clients', 'clientsRidden', 'allClients', 'allClientsRidden'});
    instant(m['createdAt']);
    final city = m['city'], code = m['code'];
    if (!commercialCities.containsKey(city) || code is! String || !_code.hasMatch(code) || !_holders.contains(m['holder'])) throw const ResponseShapeError();
    final c = CommercialView(uuid(m['id']), _name(m['name']), city as String, code, _flag(m['active']), _count(m['registered']), _count(m['sent']),
        _count(m['approved']), _count(m['toCheck']), _count(m['allRegistered']), _count(m['allSent']), _count(m['allApproved']), holder: m['holder'] as String, accountId: m['accountId'] == null ? null : uuid(m['accountId']), clients: _count(m['clients']),
        clientsRidden: _count(m['clientsRidden']), allClients: _count(m['allClients']), allClientsRidden: _count(m['allClientsRidden']));
    if (c.accountId != null && c.holder != 'WORKING' && c.holder != 'PAUSED') throw const ResponseShapeError();
    if (c.clients > c.allClients || c.clientsRidden > c.allClientsRidden || c.allClientsRidden > c.allClients || c.registered > c.allRegistered || c.sent > c.allSent || c.approved > c.allApproved || c.allSent > c.allRegistered || c.toCheck > c.approved) throw const ResponseShapeError();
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

/// Somebody who came with one prospector, a driver or a client. [name] is null when they gave none, or closed the account.
class CommercialDriver {
  const CommercialDriver(this.accountId, this.name, this.category, this.fileState, this.account, this.sameCar, this.linkedAt, this.sentAt, this.approvedAt,
      {this.client = false, this.firstRideAt});
  final bool client;
  /// A client's first ride or voyage.
  final DateTime? firstRideAt;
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
    final m = exact(value, {'accountId', 'name', 'category', 'fileState', 'account', 'sameCar', 'linkedAt', 'sentAt', 'approvedAt', 'side', 'firstRideAt'});
    final category = m['category'], state = m['fileState'];
    if ((category == null) != (state == null) || (category != null && (!_categories.contains(category) || !_states.contains(state)))) throw const ResponseShapeError();
    final account = m['account'];
    final client = m['side'] == 'client';
    if (!{'open', 'suspended', 'closed'}.contains(account) || !{'driver', 'client'}.contains(m['side']) || (client && category != null)) {
      throw const ResponseShapeError();
    }
    return CommercialDriver(uuid(m['accountId']), m['name'] == null ? null : _name(m['name']), category as String?, state as String?, account as String, _flag(m['sameCar']), instant(m['linkedAt']),
        m['sentAt'] == null ? null : instant(m['sentAt']), m['approvedAt'] == null ? null : instant(m['approvedAt']),
        client: client, firstRideAt: m['firstRideAt'] == null ? null : instant(m['firstRideAt']));
  }

  /// What to look at before paying him; empty when nothing stands out.
  List<String> get doubts => [
    if (account == 'suspended') 'Compte suspendu',
    if (account == 'closed') 'Compte fermé',
    if (sameCar) 'Même voiture qu’un autre compte',
  ];

  /// Where he stands, in one word the founder pays on: approved once is approved for good.
  String get standing => client ? (firstRideAt == null ? 'Inscrit, pas encore de course' : 'Première course faite') : approvedAt != null ? 'Validé' : switch (fileState) {
    null => 'Inscrit, pas de dossier',
    'draft' => 'Dossier commencé',
    'submitted' => 'Dossier à examiner',
    'correction_requested' => 'Correction demandée',
    'refused' => 'Refusé',
    _ => 'Dossier fermé',
  };
}

/// One person of « Mes inscrits » (K119), as their prospector sees them: a short name, never more. [nameKept] is
/// false for somebody who came before being told that the prospector sees it. [closed]: this account is closed, no name will come.
class MyPerson {
  const MyPerson(this.name, this.nameKept, this.closed, this.driver, this.step, this.linkedAt);
  final String? name;
  final bool nameKept, closed, driver;
  final String step;
  final DateTime linkedAt;

  factory MyPerson.parse(Object? value) {
    final m = exact(value, {'name', 'nameKept', 'closed', 'side', 'step', 'linkedAt'});
    final driver = m['side'] == 'driver', kept = _flag(m['nameKept']), closed = _flag(m['closed']);
    if (!{'driver', 'client'}.contains(m['side']) || !(driver ? const {'registered', 'sent', 'approved'} : const {'registered', 'ridden'}).contains(m['step'])
        || (m['name'] != null && (!kept || closed))) {
      throw const ResponseShapeError();
    }
    return MyPerson(m['name'] == null ? null : _name(m['name']), kept, closed, driver, m['step'] as String, instant(m['linkedAt']));
  }

  /// Where this person stands.
  String get standing => switch (step) { 'approved' => 'Validé', 'sent' => 'Dossier envoyé', 'ridden' => 'Première course faite', _ => 'Inscrit' };
  /// The step the prospector works for is reached.
  bool get done => step == 'approved' || step == 'ridden';
}

/// « Mes inscrits »: the prospector's own code, and the people who came with it. [active]: the code counts people today.
class MyPeople {
  const MyPeople(this.name, this.city, this.code, this.active, this.drivers, this.driversSent, this.driversApproved, this.clients,
      this.clientsRidden, this.monthDrivers, this.monthClients, this.people, this.more);
  final String name, city, code;
  final bool active, more;
  final int drivers, driversSent, driversApproved, clients, clientsRidden, monthDrivers, monthClients;
  final List<MyPerson> people;

  factory MyPeople.parse(Object? value) {
    final m = exact(value, {'name', 'city', 'code', 'active', 'drivers', 'driversSent', 'driversApproved', 'clients', 'clientsRidden', 'monthDrivers',
      'monthClients', 'people', 'more'});
    final city = m['city'], code = m['code'], people = m['people'];
    if (!commercialCities.containsKey(city) || code is! String || !_code.hasMatch(code) || people is! List || people.length > 300) throw const ResponseShapeError();
    final mine = MyPeople(_name(m['name']), city as String, code, _flag(m['active']), _count(m['drivers']), _count(m['driversSent']), _count(m['driversApproved']),
        _count(m['clients']), _count(m['clientsRidden']), _count(m['monthDrivers']), _count(m['monthClients']), List.unmodifiable(people.map(MyPerson.parse)),
        _flag(m['more']));
    if (mine.driversSent > mine.drivers || mine.driversApproved > mine.drivers || mine.clientsRidden > mine.clients || mine.monthDrivers > mine.drivers
        || mine.monthClients > mine.clients) {
      throw const ResponseShapeError();
    }
    return mine;
  }
}
