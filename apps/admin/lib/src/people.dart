/// Founder, 21 December 2026 (« il nous faut garder les infos des utilisateurs dans l'admin et meme de ceux des
/// chauffeurs »): what the server says of the people, read strictly. Anything unexpected is refused, never guessed.
library;

import 'models.dart';

/// The filters of the list, in the page's order.
const peopleFilters = {'all': 'Tous', 'clients': 'Clients', 'drivers': 'Chauffeurs', 'suspended': 'Suspendus'};

/// client, application (a driver's file under way), taxi or private (an approved driver).
const peopleKinds = {
  'client': 'Client',
  'application': 'Dossier en cours',
  'taxi': 'Chauffeur taxi',
  'private': 'Chauffeur particulier',
};

String? _text(Object? value, int max) {
  if (value == null) return null;
  if (value is! String || value.isEmpty || value.runes.length > max) throw const ResponseShapeError();
  return value;
}
String _known(Object? value, Iterable<String> among) =>
    value is String && among.contains(value) ? value : throw const ResponseShapeError();
int _count(Object? value) => value is int && value >= 0 && value <= 100000000 ? value : throw const ResponseShapeError();
/// An amount in F CFA; a driver's earnings may be below zero after a refund taken back.
int _xaf(Object? value) => value is int && value.abs() <= 1000000000000 ? value : throw const ResponseShapeError();
bool _flag(Object? value) => value is bool ? value : throw const ResponseShapeError();
DateTime? _moment(Object? value) => value == null ? null : instant(value);
List<T> _list<T>(Object? value, int max, T Function(Object?) parse) =>
    value is List && value.length <= max ? List.unmodifiable(value.map(parse)) : throw const ResponseShapeError();

/// One line of the list. [email] is partly hidden for an agent of the assistance (« pa…@gmail.com »).
class PersonLine {
  const PersonLine(this.accountId, this.name, this.email, this.kind, this.team, this.registeredAt, this.lastOpenedAt, this.suspended);
  final String accountId, kind;
  final String? name, email;
  final bool team, suspended;
  final DateTime registeredAt;
  final DateTime? lastOpenedAt;
  bool get drives => kind == 'taxi' || kind == 'private';

  /// The same line after a suspension decided or lifted from the sheet.
  PersonLine withState({required bool suspended}) =>
      PersonLine(accountId, name, email, kind, team, registeredAt, lastOpenedAt, suspended);

  factory PersonLine.parse(Object? value) {
    final m = exact(value, {'accountId', 'name', 'email', 'kind', 'team', 'registeredAt', 'lastOpenedAt', 'state'});
    return PersonLine(uuid(m['accountId']), _text(m['name'], 200), _text(m['email'], 254), _known(m['kind'], peopleKinds.keys),
        _flag(m['team']), instant(m['registeredAt']), _moment(m['lastOpenedAt']),
        _known(m['state'], const ['active', 'suspended']) == 'suspended');
  }
}

/// The open accounts (suspended ones included), of which clients and approved drivers, and the suspended ones.
class PeopleTotals {
  const PeopleTotals(this.accounts, this.clients, this.drivers, this.suspended);
  final int accounts, clients, drivers, suspended;

  factory PeopleTotals.parse(Object? value) {
    final m = exact(value, {'accounts', 'clients', 'drivers', 'suspended'});
    final totals = PeopleTotals(_count(m['accounts']), _count(m['clients']), _count(m['drivers']), _count(m['suspended']));
    if (totals.clients + totals.drivers != totals.accounts || totals.suspended > totals.accounts) throw const ResponseShapeError();
    return totals;
  }
}

/// A page of the list, or of a search. [capReached]: a search by name stopped after the [namesRead] newest accounts.
/// [remaining]: the readings of the list left to this agent in 24 hours, null for the super administrator.
class PeoplePageData {
  const PeoplePageData(this.people, this.next, this.capReached, this.namesRead, this.totals, this.remaining);
  final List<PersonLine> people;
  final String? next;
  final bool capReached;
  final int namesRead;
  final PeopleTotals? totals;
  final int? remaining;

  factory PeoplePageData.parse(Object? value) {
    final m = exact(value, {'people', 'next', 'capReached', 'namesRead', 'totals', 'remaining'});
    final people = _list(m['people'], 30, PersonLine.parse);
    if ({for (final p in people) p.accountId}.length != people.length) throw const ResponseShapeError();
    return PeoplePageData(people, pageCursor(m['next']), _flag(m['capReached']), _count(m['namesRead']),
        m['totals'] == null ? null : PeopleTotals.parse(m['totals']), m['remaining'] == null ? null : _count(m['remaining']));
  }
}

class PersonAsClient {
  const PersonAsClient(this.ridesFinished, this.ridesCancelled, this.voyageSeats, this.spentXaf, this.heldXaf, this.creditXaf, this.earningsXaf);
  final int ridesFinished, ridesCancelled, voyageSeats, spentXaf, heldXaf, creditXaf, earningsXaf;

  factory PersonAsClient.parse(Object? value) {
    final m = exact(value, {'ridesFinished', 'ridesCancelled', 'voyageSeats', 'spentXaf', 'heldXaf', 'creditXaf', 'earningsXaf'});
    return PersonAsClient(_count(m['ridesFinished']), _count(m['ridesCancelled']), _count(m['voyageSeats']), _xaf(m['spentXaf']),
        _xaf(m['heldXaf']), _xaf(m['creditXaf']), _xaf(m['earningsXaf']));
  }
}

class PersonVehicle {
  const PersonVehicle(this.brand, this.model, this.year, this.color, this.registration, this.seats);
  final String? brand, model, color, registration;
  final int? year, seats;

  factory PersonVehicle.parse(Object? value) {
    final m = exact(value, {'brand', 'model', 'year', 'color', 'registration', 'seats'});
    int? number(Object? n) => n == null ? null : _count(n);
    return PersonVehicle(_text(m['brand'], 100), _text(m['model'], 100), number(m['year']), _text(m['color'], 100),
        _text(m['registration'], 40), number(m['seats']));
  }
}

/// The states of a driver's file, as the sheet says them.
const driverFileStates = {
  'draft': 'Commencé, pas encore envoyé',
  'submitted': 'À examiner',
  'correction_requested': 'Correction demandée',
  'approved': 'Validé',
  'refused': 'Refusé',
  'replaced': 'Remplacé par un autre dossier',
  'withdrawn': 'Accès chauffeur retiré',
};

bool _yes(Object? value) => value is bool ? value : throw const ResponseShapeError();

/// [applicationId] is given only to an agent who examines the files too.
class PersonAsDriver {
  const PersonAsDriver(this.category, this.applicationId, this.fileState, this.submittedAt, this.updatedAt, this.vehicle,
      this.subscriptionOn, this.trialStartedAt, this.trialEndsAt, this.paidUntil, this.paidDaysLeft, this.ridesDriven, this.voyagesDriven, this.earningsXaf, this.earnedXaf,
      this.withdrawnXaf);
  final String category, fileState;
  final String? applicationId;
  final DateTime updatedAt;
  final DateTime? submittedAt, trialStartedAt, trialEndsAt, paidUntil;
  final PersonVehicle? vehicle;
  final bool subscriptionOn;
  final int paidDaysLeft, ridesDriven, voyagesDriven, earningsXaf, earnedXaf, withdrawnXaf;
  bool get taxi => category == 'taxi';

  factory PersonAsDriver.parse(Object? value) {
    final m = exact(value, {'category', 'applicationId', 'fileState', 'submittedAt', 'updatedAt', 'vehicle', 'subscriptionOn', 'trialStartedAt',
      'trialEndsAt', 'paidUntil', 'paidDaysLeft', 'ridesDriven', 'voyagesDriven', 'earningsXaf', 'earnedXaf', 'withdrawnXaf'});
    return PersonAsDriver(_known(m['category'], const ['taxi', 'private']), m['applicationId'] == null ? null : uuid(m['applicationId']),
        _known(m['fileState'], driverFileStates.keys), _moment(m['submittedAt']), instant(m['updatedAt']),
        m['vehicle'] == null ? null : PersonVehicle.parse(m['vehicle']), _yes(m['subscriptionOn']), _moment(m['trialStartedAt']), _moment(m['trialEndsAt']),
        _moment(m['paidUntil']), _count(m['paidDaysLeft']), _count(m['ridesDriven']), _count(m['voyagesDriven']), _xaf(m['earningsXaf']), _xaf(m['earnedXaf']),
        _xaf(m['withdrawnXaf']));
  }
}

const _rideStates = {
  'awaiting_payment': 'En attente de paiement',
  'confirmed': 'Confirmée',
  'driver_arrived': 'Chauffeur arrivé',
  'boarded': 'En route',
  'finished': 'Terminée',
  'cancelled_by_client': 'Annulée par le client',
  'cancelled_by_driver': 'Annulée par le chauffeur',
  'client_absent': 'Client absent',
  'expired': 'Jamais payée',
};
const _seatStates = {
  'awaiting_payment': 'En attente de paiement',
  'confirmed': 'Place réservée',
  'boarded': 'Monté à bord',
  'cancelled_by_client': 'Annulé par le client',
  'cancelled_by_driver': 'Annulé par le chauffeur',
  'no_show': 'Absent au départ',
};
/// K82: the state of the reservation a report is about, in the words of the sheet.
String? reservationState(String kind, String state) => (kind == 'ride' ? _rideStates : _seatStates)[state];
const _voyageStates = {'published': 'Publié', 'cancelled': 'Annulé'};

/// One of the 20 latest rides and voyages. [to] is null for a city ride: the server keeps no readable arrival.
class PersonTrip {
  const PersonTrip(this.voyage, this.asDriver, this.at, this.from, this.to, this.seats, this.priceXaf, this.state);
  final bool voyage, asDriver;
  final DateTime at;
  final String? from, to;
  final int seats, priceXaf;
  /// In words.
  final String state;

  factory PersonTrip.parse(Object? value) {
    final m = exact(value, {'kind', 'role', 'at', 'from', 'to', 'seats', 'priceXaf', 'state'});
    final voyage = _known(m['kind'], const ['ride', 'voyage']) == 'voyage';
    final driver = _known(m['role'], const ['client', 'driver']) == 'driver';
    final states = !voyage ? _rideStates : driver ? _voyageStates : _seatStates;
    return PersonTrip(voyage, driver, instant(m['at']), _text(m['from'], 200), _text(m['to'], 200), _count(m['seats']), _xaf(m['priceXaf']),
        states[m['state']] ?? (throw const ResponseShapeError()));
  }
}

/// How the person signs in; « phone »: an account of before the sign-in by e-mail.
const signInWays = {'email': 'E-mail et mot de passe', 'google': 'Google', 'phone': 'Code reçu par SMS (ancien compte)'};

/// Where somebody comes from (K119), for the founder only. [sponsor]: the name of the sponsor, null without one; [given]: by the
/// founder, not by the person. [prospector]: whose code they gave, the whole name. [mayGive]: a sponsor may still be given.
class PersonOrigin {
  const PersonOrigin(this.sponsorId, this.sponsor, this.sponsoredAt, this.given, this.prospector, this.prospectedAt, this.mayGive);
  final String? sponsorId, sponsor, prospector;
  final DateTime? sponsoredAt, prospectedAt;
  final bool given, mayGive;

  factory PersonOrigin.parse(Object? value) {
    final m = exact(value, {'sponsor', 'sponsoredAt', 'given', 'prospector', 'prospectedAt', 'mayGive'});
    final sponsor = m['sponsor'] == null ? null : SponsorName.parse(m['sponsor']), at = _moment(m['sponsoredAt']), came = _moment(m['prospectedAt']);
    final given = _flag(m['given']), mayGive = _flag(m['mayGive']), prospector = _text(m['prospector'], 200);
    if ((sponsor == null) != (at == null) || (prospector != null && came == null) || (sponsor == null ? given : mayGive)) throw const ResponseShapeError();
    return PersonOrigin(sponsor?.accountId, sponsor == null ? null : sponsor.name ?? 'Nom non renseigné', at, given, prospector, came, mayGive);
  }
}

/// Whose sponsor code it is, read before giving it.
class SponsorName {
  const SponsorName(this.accountId, this.name);
  final String accountId;
  final String? name;
  factory SponsorName.parse(Object? value) {
    final m = exact(value, {'accountId', 'name'});
    return SponsorName(uuid(m['accountId']), _text(m['name'], 200));
  }
}

/// The whole sheet of one person. [account] is the block of the suspension, the same as in « Assistance ».
class PersonSheet {
  const PersonSheet(this.accountId, this.name, this.shownToDrivers, this.email, this.emailVerified, this.signIn, this.kind, this.registeredAt,
      this.lastOpenedAt, this.devices, this.account, this.client, this.driver, this.numberRegistered, this.numberEnd, this.reported,
      this.against, this.latest, this.remaining, {this.origin});
  /// For the founder only, null for everybody else.
  final PersonOrigin? origin;
  final String accountId, kind;
  final String? name, shownToDrivers, email;
  final bool emailVerified;
  final List<String> signIn;
  final DateTime registeredAt;
  final DateTime? lastOpenedAt;
  final List<DeviceSeen> devices;
  final AccountSheet account;
  final PersonAsClient client;
  final PersonAsDriver? driver;
  final bool numberRegistered;
  final String? numberEnd;
  final int reported, against;
  final List<PersonTrip> latest;
  /// The different sheets left to this agent in 24 hours, null for the super administrator.
  final int? remaining;

  factory PersonSheet.parse(Object? value) {
    final m = exact(value, {'accountId', 'name', 'shownToDrivers', 'email', 'emailVerified', 'signIn', 'kind', 'registeredAt', 'lastOpenedAt',
      'devices', 'account', 'client', 'driver', 'withdrawalNumber', 'incidents', 'latest', 'remaining', 'origin'});
    final account = AccountSheet.parse(m['account']), id = uuid(m['accountId']);
    if (account.accountId != id) throw const ResponseShapeError();
    final signIn = _list(m['signIn'], 3, (way) => _known(way, signInWays.keys));
    if (signIn.isEmpty) throw const ResponseShapeError();
    final number = exact(m['withdrawalNumber'], {'registered', 'lastDigits'}), incidents = exact(m['incidents'], {'reported', 'against'});
    final end = number['lastDigits'], registered = _flag(number['registered']);
    // Never more than two digits of a number.
    if (end != null && (!registered || end is! String || !RegExp(r'^[0-9]{2}$').hasMatch(end))) throw const ResponseShapeError();
    return PersonSheet(id, _text(m['name'], 200), _text(m['shownToDrivers'], 200), _text(m['email'], 254), _flag(m['emailVerified']), signIn,
        _known(m['kind'], peopleKinds.keys), instant(m['registeredAt']), _moment(m['lastOpenedAt']),
        DeviceSearch.parse({'found': true, 'devices': m['devices']}).devices, account, PersonAsClient.parse(m['client']),
        m['driver'] == null ? null : PersonAsDriver.parse(m['driver']), registered, end as String?, _count(incidents['reported']),
        _count(incidents['against']), _list(m['latest'], 20, PersonTrip.parse), m['remaining'] == null ? null : _count(m['remaining']),
        origin: m['origin'] == null ? null : PersonOrigin.parse(m['origin']));
  }
}
