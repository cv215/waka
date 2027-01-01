import 'models.dart';

/// Founder, 21 December 2026 (« une main mise total sur l'app »): what he decides for the whole app, as the contract K77
/// writes it. Read strictly: an answer with another field, another word or a number out of its bounds is refused.
const controlServices = ['rides', 'vip', 'voyages', 'sign_ups', 'top_ups', 'withdrawals'];
const controlApps = ['client', 'driver'];
const controlAudiences = ['everyone', 'passengers', 'drivers'];

/// The server's bounds: nothing outside them is sent.
const controlChangesPerDay = 40, controlPushesPerDay = 3;
const subscriptionMinPrice = 500, subscriptionMaxPrice = 20000, subscriptionMaxTrial = 90;
const messageMin = 3, messageMax = 240, messageMaxDays = 30, buildMax = 100000;
const priceMinPercent = -30, priceMaxPercent = 50;
/// The prices of 30 December 2026, on sale until the founder changes them; no seat ever goes under [seatFloor],
/// nor a VIP under [vipFloor].
const firstPricesVersion = 'launch-v11';
const seatFloor = 300, vipFloor = 700;

int _count(Object? value, [int max = 1000000000]) {
  if (value is! int || value < 0 || value > max) throw const ResponseShapeError();
  return value;
}

List<T> _list<T>(Object? value, int max, T Function(Object?) read) {
  if (value is! List || value.length > max) throw const ResponseShapeError();
  return List.unmodifiable(value.map(read));
}

T _one<T>(Object? value, List<T> known) {
  if (!known.contains(value)) throw const ResponseShapeError();
  return value as T;
}

class ServiceControl {
  const ServiceControl(this.service, this.paused, this.changedAt);
  final String service;
  final bool paused;
  final DateTime? changedAt;
  static ServiceControl parse(Object? value) {
    final m = exact(value, {'service', 'paused', 'changedAt'});
    final at = optionalInstant(m['changedAt']), paused = m['paused'];
    if (paused is! bool || (paused && at == null)) throw const ResponseShapeError();
    return ServiceControl(_one(m['service'], controlServices), paused, at);
  }
}

/// [startsAt] and [trialUntil] only while [active]: the day it starts, and the day everybody's trial ends.
class SubscriptionControl {
  const SubscriptionControl(this.active, this.priceXaf, this.trialDays, this.startsAt, this.trialUntil, this.changedAt,
      this.privateDrivers, this.paidPeriods);
  final bool active;
  final int priceXaf, trialDays, privateDrivers, paidPeriods;
  final DateTime? startsAt, trialUntil, changedAt;

  /// Turned on « at once », it starts at the instant of that change, by the server's clock: a device a little late still
  /// says it has started.
  bool started(DateTime now) => active && (!startsAt!.isAfter(now) || (changedAt != null && !startsAt!.isAfter(changedAt!)));

  static bool valid(int price, int trial) =>
      price >= subscriptionMinPrice && price <= subscriptionMaxPrice && trial >= 1 && trial <= subscriptionMaxTrial;

  static SubscriptionControl parse(Object? value) {
    final m = exact(value, {'active', 'priceXaf', 'trialDays', 'startsAt', 'trialUntil', 'changedAt', 'privateDrivers', 'paidPeriods'});
    final active = m['active'], starts = optionalInstant(m['startsAt']), until = optionalInstant(m['trialUntil']);
    final price = _count(m['priceXaf']), trial = _count(m['trialDays']);
    if (active is! bool || !valid(price, trial) || active != (starts != null) || active != (until != null) ||
        (active && !until!.isAfter(starts!))) {
      throw const ResponseShapeError();
    }
    return SubscriptionControl(active, price, trial, starts, until, optionalInstant(m['changedAt']), _count(m['privateDrivers']),
        _count(m['paidPeriods']));
  }
}

class BuildControl {
  const BuildControl(this.app, this.minimum, this.latest, this.changedAt);
  final String app;
  final int minimum, latest;
  final DateTime? changedAt;
  static BuildControl parse(Object? value) {
    final m = exact(value, {'app', 'minimum', 'latest', 'changedAt'});
    final minimum = _count(m['minimum'], buildMax), latest = _count(m['latest'], buildMax);
    if (minimum > latest) throw const ResponseShapeError();
    return BuildControl(_one(m['app'], controlApps), minimum, latest, optionalInstant(m['changedAt']));
  }
}

class ControlMessage {
  const ControlMessage(this.id, this.fr, this.en, this.audience, this.tone, this.state, this.shown, this.push, this.pushPeople,
      this.pushSent, this.createdAt, this.endsAt);
  final String id, fr, en, audience, tone, state, push;
  final bool shown;
  final int pushPeople, pushSent;
  final DateTime createdAt, endsAt;

  /// Still something to take back: on the screens, or notifications not sent yet.
  bool get live => state == 'shown' && (shown || push == 'waiting');

  /// What the server accepts: one line of plain text.
  static bool valid(String text) {
    final line = text.trim();
    return line.length >= messageMin && line.length <= messageMax && !line.contains('\n');
  }

  static ControlMessage parse(Object? value) {
    final m = exact(value, {'id', 'fr', 'en', 'audience', 'tone', 'state', 'shown', 'push', 'pushPeople', 'pushSent', 'createdAt', 'endsAt'});
    final fr = m['fr'], en = m['en'], shown = m['shown'];
    if (fr is! String || !valid(fr) || en is! String || !valid(en) || shown is! bool) throw const ResponseShapeError();
    return ControlMessage(uuid(m['id']), fr, en, _one(m['audience'], const [...controlAudiences, 'private_drivers']),
        _one(m['tone'], const ['info', 'important']), _one(m['state'], const ['shown', 'ended', 'withdrawn']), shown,
        _one(m['push'], const ['none', 'waiting', 'done']), _count(m['pushPeople']), _count(m['pushSent']), instant(m['createdAt']),
        instant(m['endsAt']));
  }
}

class ControlLine {
  const ControlLine(this.control, this.detail, this.changedAt);
  final String control, detail;
  final DateTime changedAt;
  static ControlLine parse(Object? value) {
    final m = exact(value, {'control', 'detail', 'changedAt'});
    final detail = m['detail'];
    if (detail is! String || detail.length > 200) throw const ResponseShapeError();
    return ControlLine(_one(m['control'], const ['service', 'subscription', 'android', 'announcement', 'prices', 'provider_rates']), detail,
        instant(m['changedAt']));
  }
}

class ControlsView {
  const ControlsView(this.services, this.subscription, this.android, this.messages, this.changes, this.changesLeftToday,
      this.pushesLeftToday, this.pushConfigured);
  final List<ServiceControl> services;
  final SubscriptionControl subscription;
  final List<BuildControl> android;
  final List<ControlMessage> messages;
  final List<ControlLine> changes;
  final int changesLeftToday, pushesLeftToday;
  final bool pushConfigured;

  ServiceControl service(String code) => services.singleWhere((s) => s.service == code);
  BuildControl build(String app) => android.singleWhere((b) => b.app == app);

  factory ControlsView.parse(Object? value) {
    final m = exact(value, {'services', 'subscription', 'android', 'messages', 'changes', 'changesLeftToday', 'pushesLeftToday',
      'pushConfigured'});
    final services = _list(m['services'], controlServices.length, ServiceControl.parse);
    final android = _list(m['android'], controlApps.length, BuildControl.parse);
    final configured = m['pushConfigured'];
    if (services.map((s) => s.service).toSet().length != controlServices.length ||
        android.map((b) => b.app).toSet().length != controlApps.length || configured is! bool) {
      throw const ResponseShapeError();
    }
    return ControlsView(services, SubscriptionControl.parse(m['subscription']), android, _list(m['messages'], 20, ControlMessage.parse),
        _list(m['changes'], 20, ControlLine.parse), _count(m['changesLeftToday'], controlChangesPerDay),
        _count(m['pushesLeftToday'], controlPushesPerDay), configured);
  }
}

/// One length of ride: what the passenger pays, what the driver and Ouimoon receive, and what is left to Ouimoon once the
/// payment's own cost is paid (it may be under zero).
class TripPrice {
  const TripPrice(this.kilometres, this.seat, this.seatDriver, this.seatOuimoon, this.seatLeft, this.vip, this.vipDriver,
      this.vipOuimoon, this.vipLeft, this.vipInSeats);
  final String kilometres;
  final int seat, seatDriver, seatOuimoon, seatLeft, vip, vipDriver, vipOuimoon, vipLeft;
  final double vipInSeats;

  /// « 4,5 km ».
  String get label => '${kilometres.replaceAll('.', ',')}\u202fkm';

  static TripPrice parse(Object? value) {
    final m = exact(value, {'kilometres', 'seatXaf', 'seatDriverXaf', 'seatOuimoonXaf', 'seatLeftXaf', 'vipXaf', 'vipDriverXaf',
      'vipOuimoonXaf', 'vipLeftXaf', 'vipInSeats'});
    final km = m['kilometres'], left = [m['seatLeftXaf'], m['vipLeftXaf']], seats = m['vipInSeats'];
    if (km is! String || !RegExp(r'^[0-9]{1,3}(\.[0-9])?$').hasMatch(km) || left.any((n) => n is! int) || seats is! num || seats < 1) {
      throw const ResponseShapeError();
    }
    final price = TripPrice(km, _count(m['seatXaf']), _count(m['seatDriverXaf']), _count(m['seatOuimoonXaf']), left[0] as int,
        _count(m['vipXaf']), _count(m['vipDriverXaf']), _count(m['vipOuimoonXaf']), left[1] as int, seats.toDouble());
    if (price.seat != price.seatDriver + price.seatOuimoon || price.vip != price.vipDriver + price.vipOuimoon) {
      throw const ResponseShapeError();
    }
    return price;
  }
}

String _version(Object? value) {
  if (value is! String || !RegExp(r'^[a-z0-9-]{3,40}$').hasMatch(value)) throw const ResponseShapeError();
  return value;
}

class PricesView {
  const PricesView(this.version, this.previousVersion, this.changedAt, this.trips, this.changesLeftToday);
  final String version;
  final String? previousVersion;
  final DateTime? changedAt;
  final List<TripPrice> trips;
  final int changesLeftToday;

  factory PricesView.parse(Object? value) {
    final m = exact(value, {'version', 'previousVersion', 'changedAt', 'trips', 'minPercent', 'maxPercent', 'changesLeftToday'});
    final trips = _list(m['trips'], 12, TripPrice.parse);
    if (trips.isEmpty || m['minPercent'] != priceMinPercent || m['maxPercent'] != priceMaxPercent) throw const ResponseShapeError();
    return PricesView(_version(m['version']), m['previousVersion'] == null ? null : _version(m['previousVersion']),
        optionalInstant(m['changedAt']), trips, _count(m['changesLeftToday'], controlChangesPerDay));
  }
}

/// What a change would sell, before it is sold.
class PricesPreview {
  const PricesPreview(this.from, this.seatPercent, this.vipPercent, this.before, this.after);
  final String from;
  final int seatPercent, vipPercent;
  final List<TripPrice> before, after;

  factory PricesPreview.parse(Object? value) {
    final m = exact(value, {'from', 'seatPercent', 'vipPercent', 'before', 'after'});
    final seat = m['seatPercent'], vip = m['vipPercent'];
    final before = _list(m['before'], 12, TripPrice.parse), after = _list(m['after'], 12, TripPrice.parse);
    if (seat is! int || vip is! int || before.isEmpty || before.length != after.length ||
        [for (var i = 0; i < before.length; i++) before[i].kilometres == after[i].kilometres].contains(false)) {
      throw const ResponseShapeError();
    }
    return PricesPreview(_version(m['from']), seat, vip, before, after);
  }
}

/// A change confirmed by the founder, kept with its key while its answer is unknown: sent again as it was, never applied
/// twice. [prices]: the answer is the price list; [rates]: the provider's rates; else the controls.
class ControlChange {
  const ControlChange._(this.key, this.method, this.path, this.body, this.done, this.what, {this.prices = false, this.rates = false});
  final String key, method, path, done, what;
  final Map<String, Object?> body;
  final bool prices, rates;

  /// The same request asked again keeps the key of [pending].
  ControlChange after(ControlChange? pending) => pending != null && pending.method == method && pending.path == path &&
      '${pending.body}' == '$body' ? pending : this;

  factory ControlChange.service(String key, String service, {required bool paused, required String done, required String what}) =>
      ControlChange._(key, 'PUT', '/services/${_one(service, controlServices)}', {'paused': paused}, done, what);

  factory ControlChange.subscription(String key, {required bool active, required int priceXaf, required int trialDays, DateTime? startsAt,
      required String done, required String what}) =>
      ControlChange._(key, 'PUT', '/subscription', {'active': active, 'priceXaf': priceXaf, 'trialDays': trialDays,
        'startsAt': startsAt?.toUtc().toIso8601String()}, done, what);

  factory ControlChange.android(String key, String app, int minimum, int latest, {required String done, required String what}) =>
      ControlChange._(key, 'PUT', '/android/${_one(app, controlApps)}', {'minimum': minimum, 'latest': latest}, done, what);

  factory ControlChange.message(String key, {required String fr, String? en, required String audience, required String tone,
      required bool shown, required bool push, required int days, required String done, required String what}) =>
      ControlChange._(key, 'POST', '/messages', {'fr': fr.trim(), 'en': en?.trim(), 'audience': _one(audience, controlAudiences),
        'tone': tone, 'shown': shown, 'push': push, 'days': days}, done, what);

  factory ControlChange.withdraw(String key, String id, {required String done, required String what}) =>
      ControlChange._(key, 'PUT', '/messages/${uuid(id)}', {'withdrawn': true}, done, what);

  factory ControlChange.sell(String key, String from, int seatPercent, int vipPercent, {required String done, required String what}) =>
      ControlChange._(key, 'PUT', '/prices', {'from': from, 'seatPercent': seatPercent, 'vipPercent': vipPercent}, done, what, prices: true);

  factory ControlChange.restorePrices(String key, String from, {required String done, required String what}) =>
      ControlChange._(key, 'PUT', '/prices/previous', {'from': from}, done, what, prices: true);

  factory ControlChange.firstPrices(String key, String from, {required String done, required String what}) =>
      ControlChange._(key, 'PUT', '/prices/first', {'from': from}, done, what, prices: true);

  factory ControlChange.applyRates(String key, String from, String rates, {required String done, required String what}) =>
      ControlChange._(key, 'PUT', '/provider-rates', {'from': from, 'rates': rates}, done, what, rates: true);

  factory ControlChange.keepRates(String key, String notice, {required String done, required String what}) =>
      ControlChange._(key, 'PUT', '/provider-rates/kept', {'notice': uuid(notice)}, done, what, rates: true);
}
