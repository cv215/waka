import 'models.dart';

/// The lengths of time of the home page (K103): the chart has one bar per day, or per month for the year.
enum OverviewPeriod {
  week('7d', '7 jours', 7), month('30d', '1 mois', 30), year('1y', '1 an', 12);
  const OverviewPeriod(this.code, this.label, this.bars);
  final String code, label;
  final int bars;
  bool get monthly => this == year;
}

int _count(Object? value) => value is int && value >= 0 ? value : throw const ResponseShapeError();
int _signed(Object? value) => value is int ? value : throw const ResponseShapeError();
DateTime _day(Object? value) => day(value) ?? (throw const ResponseShapeError());

/// A measure over the period and over the same time just before; [before] is null when there is nothing to compare with.
class Compared {
  const Compared(this.now, this.before);
  final int now;
  final int? before;
  factory Compared.parse(Object? value, {bool signed = false}) {
    final m = exact(value, {'now', 'before'});
    final read = signed ? _signed : _count;
    return Compared(read(m['now']), m['before'] == null ? null : read(m['before']));
  }
}

/// Money that really moved: how many times, and how much.
class MoneyFlow {
  const MoneyFlow(this.count, this.xaf);
  final int count;
  final Compared xaf;
  factory MoneyFlow.parse(Object? value) {
    final m = exact(value, {'count', 'xaf', 'countBefore', 'xafBefore'});
    if ((m['countBefore'] == null) != (m['xafBefore'] == null)) throw const ResponseShapeError();
    if (m['countBefore'] != null) _count(m['countBefore']);
    return MoneyFlow(_count(m['count']), Compared(_count(m['xaf']), m['xafBefore'] == null ? null : _count(m['xafBefore'])));
  }
}

/// The bars of the period, oldest first with no gap: a bar's place is its date.
List<T> _series<T>(Object? value, OverviewPeriod period, DateTime from, Set<String> fields, T Function(DateTime day, Map<String, dynamic> bar) read) {
  if (value is! List || value.length != period.bars) throw const ResponseShapeError();
  return List.unmodifiable([
    for (final (i, item) in value.indexed) () {
      final bar = exact(item, {'day', ...fields});
      final expected = period.monthly ? DateTime.utc(from.year, from.month + i) : DateTime.utc(from.year, from.month, from.day + i);
      final at = _day(bar['day']);
      if (at.year != expected.year || at.month != expected.month || at.day != expected.day) throw const ResponseShapeError();
      return read(at, bar);
    }(),
  ]);
}

class PeopleFigures {
  const PeopleFigures({required this.accounts, required this.clients, required this.drivers, required this.openedApp, required this.away,
      required this.newAccounts, required this.closedAccounts, required this.ridesFinished, required this.ridesFailed,
      required this.voyageSeatsBoarded, required this.newAccountsBars, required this.ridesBars, required this.baselines});
  final int accounts, clients, drivers, openedApp, away;
  final Compared newAccounts, closedAccounts, ridesFinished, ridesFailed, voyageSeatsBoarded;
  final List<int> newAccountsBars, ridesBars;
  /// The categories reset, with the moment they count from.
  final Map<String, DateTime> baselines;

  factory PeopleFigures.parse(Object? value, OverviewPeriod period, DateTime from) {
    final m = exact(value, {'accounts', 'clients', 'drivers', 'openedApp', 'away', 'newAccounts', 'closedAccounts', 'ridesFinished',
      'ridesFailed', 'voyageSeatsBoarded', 'series', 'baselines'});
    final series = _series(m['series'], period, from, {'newAccounts', 'closedAccounts', 'ridesFinished', 'voyageSeatsBoarded'},
        (_, bar) => [_count(bar['newAccounts']), _count(bar['closedAccounts']), _count(bar['ridesFinished']), _count(bar['voyageSeatsBoarded'])]);
    final resets = m['baselines'];
    if (resets is! List || resets.length > 3) throw const ResponseShapeError();
    final baselines = <String, DateTime>{};
    for (final item in resets) {
      final b = StatisticsBaseline.parse(item);
      if (b.countFrom == null || baselines.containsKey(b.category)) throw const ResponseShapeError();
      baselines[b.category] = b.countFrom!;
    }
    final figures = PeopleFigures(accounts: _count(m['accounts']), clients: _count(m['clients']), drivers: _count(m['drivers']),
        openedApp: _count(m['openedApp']), away: _count(m['away']), newAccounts: Compared.parse(m['newAccounts']),
        closedAccounts: Compared.parse(m['closedAccounts']), ridesFinished: Compared.parse(m['ridesFinished']),
        ridesFailed: Compared.parse(m['ridesFailed']), voyageSeatsBoarded: Compared.parse(m['voyageSeatsBoarded']),
        newAccountsBars: [for (final bar in series) bar[0]], ridesBars: [for (final bar in series) bar[2]],
        baselines: Map.unmodifiable(baselines));
    int sum(int i) => series.fold(0, (total, bar) => total + bar[i]);
    // Everyone is a client or a driver, and a chart never tells another story than the figure above it.
    if (figures.clients + figures.drivers != figures.accounts || sum(0) != figures.newAccounts.now || sum(1) != figures.closedAccounts.now ||
        sum(2) != figures.ridesFinished.now || sum(3) != figures.voyageSeatsBoarded.now) {
      throw const ResponseShapeError();
    }
    return figures;
  }
}

class MoneyFigures {
  const MoneyFigures({required this.own, required this.keptForPeople, required this.expectedAtProvider, required this.earned,
      required this.received, required this.sent, required this.receivedBars});
  final int own, keptForPeople, expectedAtProvider;
  final Compared earned;
  final MoneyFlow received, sent;
  final List<int> receivedBars;

  factory MoneyFigures.parse(Object? value, OverviewPeriod period, DateTime from) {
    final m = exact(value, {'ownXaf', 'keptForPeopleXaf', 'expectedAtProviderXaf', 'earnedXaf', 'received', 'sent', 'series'});
    final series = _series(m['series'], period, from, {'receivedCount', 'receivedXaf'},
        (_, bar) => (_count(bar['receivedCount']), _count(bar['receivedXaf'])));
    final figures = MoneyFigures(own: _signed(m['ownXaf']), keptForPeople: _signed(m['keptForPeopleXaf']),
        expectedAtProvider: _signed(m['expectedAtProviderXaf']), earned: Compared.parse(m['earnedXaf'], signed: true),
        received: MoneyFlow.parse(m['received']), sent: MoneyFlow.parse(m['sent']), receivedBars: [for (final bar in series) bar.$2]);
    // Every franc belongs to someone: amounts that do not add up are never shown.
    if (figures.own + figures.keptForPeople != figures.expectedAtProvider ||
        series.fold<int>(0, (total, bar) => total + bar.$1) != figures.received.count ||
        series.fold<int>(0, (total, bar) => total + bar.$2) != figures.received.xaf.now) {
      throw const ResponseShapeError();
    }
    return figures;
  }
}

/// K103 (founder, 26 December 2026): the platform's figures, first thing on the home page. A part this agent has no right
/// to is null: the server never sends it.
class PlatformOverview {
  const PlatformOverview({required this.period, required this.from, required this.to, required this.beforeFrom, required this.beforeTo,
      required this.openedOn, required this.days, this.people, this.money});
  final OverviewPeriod period;
  final DateTime from, to, beforeFrom, beforeTo;
  /// The day of the first account; null when there is none yet.
  final DateTime? openedOn;
  /// The date of each bar of the charts.
  final List<DateTime> days;
  final PeopleFigures? people;
  final MoneyFigures? money;
  /// Whether Ouimoon was open during the whole time before.
  bool get comparable => openedOn != null && !openedOn!.isAfter(beforeFrom);

  /// [period]: the one asked; an answer for another is refused.
  factory PlatformOverview.parse(Object? value, {required OverviewPeriod period}) {
    final m = exact(value, {'period', 'from', 'to', 'beforeFrom', 'beforeTo', 'openedOn', 'people', 'money'});
    if (m['period'] != period.code || (m['people'] == null && m['money'] == null)) throw const ResponseShapeError();
    final from = _day(m['from']), to = _day(m['to']);
    final days = [for (var i = 0; i < period.bars; i++)
      period.monthly ? DateTime.utc(from.year, from.month + i) : DateTime.utc(from.year, from.month, from.day + i)];
    final last = days.last;
    if (last.year != to.year || last.month != to.month || (!period.monthly && last.day != to.day)) throw const ResponseShapeError();
    return PlatformOverview(period: period, from: from, to: to, beforeFrom: _day(m['beforeFrom']), beforeTo: _day(m['beforeTo']),
        openedOn: m['openedOn'] == null ? null : _day(m['openedOn']), days: List.unmodifiable(days),
        people: m['people'] == null ? null : PeopleFigures.parse(m['people'], period, from),
        money: m['money'] == null ? null : MoneyFigures.parse(m['money'], period, from));
  }
}
