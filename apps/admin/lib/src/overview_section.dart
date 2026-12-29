import 'package:flutter/material.dart';

import 'admin_api.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'overview_models.dart';
import 'statistics_page.dart' show DailyBars, dayLabel, grouped, longMonthLabel, periodLabel, shortDayLabel;
import 'statistics_reset.dart' show countedSince;
import 'tasks.dart';

/// K103 (founder, 26 December 2026: « la première des choses que l'administrateur doit tomber, c'est les statistiques de la
/// plateforme »): the figures at the top of the home page. What exists now first (accounts, clients, drivers, Ouimoon's own
/// money), then what happened over 7 days, a month or a year, beside the same time before. An agent with the figures of the
/// people alone sees no trace of the money, and the finance agent sees only the money: the server sends nothing else.
class OverviewSection extends StatefulWidget {
  const OverviewSection({super.key, required this.board});
  final TaskBoard board;

  /// Who has figures to see here.
  static bool shownTo(AgentSession s) => s.canSeeStatistics || s.canFinance;

  @override
  State<OverviewSection> createState() => OverviewSectionState();
}

class OverviewSectionState extends State<OverviewSection> with AutomaticKeepAliveClientMixin {
  PlatformOverview? _view;
  DateTime? _readAt;
  String? _message;
  bool _loading = false;
  int _generation = 0, _chosen = 0;
  AgentSession get s => widget.board.session;
  OverviewPeriod get _period => widget.board.period;
  /// The rights read at sign-in, unless the server has answered less since: a part taken away leaves the screen.
  bool get _seesPeople => s.canSeeStatistics && (_view == null || _view!.people != null);
  bool get _seesMoney => s.canFinance && (_view == null || _view!.money != null);

  /// Far down the page on a phone, the figures already read and the one chosen stay as they were.
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    load();
  }

  /// Only the last period asked is shown, whatever order the answers come back in.
  Future<void> load() async {
    final client = s.client, admin = s.admin;
    if (client == null || admin == null) return;
    final generation = ++_generation, period = _period;
    setState(() { _loading = true; _message = null; });
    try {
      final view = await s.api.overview(client, s.clientRef, admin, period);
      if (mounted && generation == _generation) setState(() { _view = view; _readAt = DateTime.now(); });
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted && generation == _generation) {
        // Refused: nothing already read may stay under the refusal.
        setState(() { _message = messageFor(problem); if (problem is ApiProblem && problem.status == 403) _view = null; });
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  void _choose(OverviewPeriod period) {
    if (period == _period) return;
    widget.board.period = period;
    load();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return LayoutBuilder(builder: _layout);
  }

  Widget _layout(BuildContext context, BoxConstraints box) {
    final text = Theme.of(context).textTheme;
    // Large letters need the narrow layout sooner.
    final space = box.maxWidth * 14 / MediaQuery.textScalerOf(context).scale(14);
    final view = _view, wide = space >= 860;
    // Figures of another period stay, dimmed, until the new ones arrive: nothing jumps. After a refusal they would lie.
    final stale = view != null && view.period != _period;
    final shown = stale && !_loading ? null : view;
    final problem = _message == null ? null : Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Wrap(
      spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Semantics(liveRegion: true, child: Text(_message!)),
        OutlinedButton.icon(onPressed: _loading ? null : load, icon: const Icon(Icons.refresh), label: const Text('Réessayer')),
      ]));
    // Nothing read, or nothing allowed any more: the reason alone, never grey bars that would seem to be on their way.
    if (view == null && problem != null) return problem;
    final subjects = _subjects(shown);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Standing(view: view, people: _seesPeople, money: _seesMoney, wide: space >= 700),
      SizedBox(height: wide ? 26 : 18),
      _periods(text, view: shown, wide: space >= 700),
      SizedBox(height: 2, child: _loading ? const LinearProgressIndicator(minHeight: 2) : null),
      ?problem,
      SizedBox(height: wide ? 16 : 12),
      AnimatedOpacity(
        opacity: _loading && view != null ? 0.5 : 1,
        duration: Duration(milliseconds: MediaQuery.maybeDisableAnimationsOf(context) ?? false ? 0 : 150),
        child: wide ? _columns(subjects, shown) : _stacked(subjects, shown),
      ),
      if (shown != null) ...[
        SizedBox(height: wide ? 14 : 10),
        _Explanations(view: shown, wide: space >= 700),
      ],
    ]);
  }

  /// The choice stands right above what it changes; the accounts and the money of today, above it, do not depend on it.
  Widget _periods(TextTheme text, {required PlatformOverview? view, required bool wide}) {
    final choice = _PeriodChoice(value: _period, onChosen: _choose);
    final dates = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(view == null ? ' ' : periodLabel(view.from, view.to), style: text.titleSmall),
      Wrap(spacing: 10, children: [
        Text(view == null ? ' ' : _comparison(view), style: text.bodySmall),
        if (view != null) Text('Lu à\u00a0${_clock(_readAt!)}', style: text.bodySmall),
      ]),
    ]);
    if (wide) return Row(children: [SizedBox(width: 330, child: choice), const SizedBox(width: 18), Expanded(child: dates)]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [choice, const SizedBox(height: 8), dates]);
  }

  static String _clock(DateTime at) {
    final douala = at.toUtc().add(const Duration(hours: 1));
    return '${'${douala.hour}'.padLeft(2, '0')}:${'${douala.minute}'.padLeft(2, '0')}';
  }

  static String _comparison(PlatformOverview view) {
    if (view.openedOn == null) return 'Personne ne s’est encore inscrit.';
    if (!view.comparable) {
      return 'Pas encore de comparaison : Ouimoon a ouvert le ${dayLabel(view.openedOn!)} ${view.openedOn!.year}.';
    }
    return switch (view.period) {
      OverviewPeriod.week => 'Comparé aux 7 jours d’avant',
      OverviewPeriod.month => 'Comparé aux 30 jours d’avant',
      OverviewPeriod.year => 'Comparé à la même période un an plus tôt',
    };
  }

  /// The subjects this agent may read, the founder's two questions first: who is new, and does money come in.
  List<_Subject> _subjects(PlatformOverview? view) {
    final people = view?.people, money = view?.money;
    String? since(String category) => people?.baselines[category] == null ? null
        : 'Compté ${countedSince(category, people!.baselines[category]!)}';
    String times(int? n, String one, String many) => n == null ? '' : '${grouped(n)} ${n <= 1 ? one : many}';
    return [
      if (_seesPeople) _Subject(
        title: 'Nouveaux inscrits', note: 'comptes créés', value: people?.newAccounts, since: since('ACCOUNTS'), upIsGood: true,
        singular: 'inscrit', plural: 'inscrits', nothing: 'Aucun nouvel inscrit sur la période.', bars: people?.newAccountsBars,
        facts: [
          _Fact('Ont ouvert Ouimoon', 'au moins une fois', people == null ? null : grouped(people.openedApp)),
          _Fact('Comptes supprimés', 'à leur demande', people == null ? null : grouped(people.closedAccounts.now),
              change: _Change.of(people?.closedAccounts, upIsGood: false)),
          _Fact('Pas revenus', 'depuis 30 jours, à ce jour', people == null ? null : grouped(people.away)),
        ],
      ),
      if (_seesMoney) _Subject(
        title: 'Argent reçu', note: money == null ? 'paiements' : times(money.received.count, 'paiement', 'paiements'),
        value: money?.received.xaf, money: true, upIsGood: true,
        singular: 'F reçu', plural: 'F reçus', nothing: 'Aucun paiement reçu sur la période.', bars: money?.receivedBars,
        facts: [
          _Fact('Gagné par Ouimoon', 'commissions et frais, moins les offres', money == null ? null : francs(money.earned.now),
              change: _Change.of(money?.earned, upIsGood: true, money: true)),
          _Fact('Retraits envoyés', money == null ? 'vers Mobile Money' : times(money.sent.count, 'retrait', 'retraits'),
              money == null ? null : francs(money.sent.xaf.now), change: _Change.of(money?.sent.xaf, money: true)),
        ],
      ),
      if (_seesPeople) _Subject(
        title: 'Courses terminées', note: 'en ville', value: people?.ridesFinished, since: since('RIDES'), upIsGood: true,
        singular: 'course', plural: 'courses', nothing: 'Aucune course terminée sur la période.', bars: people?.ridesBars,
        facts: [
          _Fact('Courses non faites', 'annulées ou client absent', people == null ? null : grouped(people.ridesFailed.now),
              change: _Change.of(people?.ridesFailed, upIsGood: false)),
          _Fact('Places de voyage', 'passagers montés à bord', people == null ? null : grouped(people.voyageSeatsBoarded.now),
              change: _Change.of(people?.voyageSeatsBoarded, upIsGood: true), since: since('VOYAGES')),
        ],
      ),
    ];
  }

  Widget _chart(_Subject subject, PlatformOverview? view, double height) => view == null || subject.bars == null
      ? SizedBox(height: height + 48, child: const Align(alignment: Alignment.bottomCenter, child: LoadingBar(width: double.infinity, height: 2)))
      : DailyBars(bare: true, monthly: view.period.monthly, height: height, title: subject.title, singular: subject.singular,
          plural: subject.plural, nothing: subject.nothing, period: periodLabel(view.from, view.to), days: view.days,
          values: subject.bars!, table: 'Les chiffres exacts sont dans le tableau plus bas.');

  /// A computer: one column per subject, its figure, its chart and what goes with it.
  Widget _columns(List<_Subject> subjects, PlatformOverview? view) => Row(
    crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final (i, subject) in subjects.indexed) ...[
        if (i > 0) const SizedBox(width: 40),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _Headline(subject: subject, size: 36),
          const SizedBox(height: 10),
          _chart(subject, view, subjects.length == 1 ? 148 : 112),
          const SizedBox(height: 8),
          _Facts(subject.facts),
        ])),
      ],
    ],
  );

  /// A phone: the figures side by side, and under them the chart of the one touched, so that all of it is seen without scrolling.
  Widget _stacked(List<_Subject> subjects, PlatformOverview? view) {
    final chosen = _chosen < subjects.length ? _chosen : 0;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (subjects.length == 1) _Headline(subject: subjects.single, size: 34)
      else LayoutBuilder(builder: (context, box) {
        final space = box.maxWidth * 14 / MediaQuery.textScalerOf(context).scale(14);
        Widget tile(int i, {bool line = false}) =>
            _Choice(subject: subjects[i], line: line, selected: i == chosen, onTap: () => setState(() => _chosen = i));
        if (space >= 560) {
          return IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = 0; i < subjects.length; i++) ...[if (i > 0) const SizedBox(width: 8), Expanded(child: tile(i))],
          ]));
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < subjects.length; i++) ...[if (i > 0) const SizedBox(height: 6), tile(i, line: space >= 290)],
        ]);
      }),
      const SizedBox(height: 12),
      _chart(subjects[chosen], view, 96),
      const SizedBox(height: 10),
      _Facts([for (final subject in subjects) ...subject.facts]),
    ]);
  }
}

/// The app's own way to choose one of a few (« Personnes 1 2 3 4 » when ordering a ride): a grey block, the chosen one filled.
class _PeriodChoice extends StatelessWidget {
  const _PeriodChoice({required this.value, required this.onChosen});
  final OverviewPeriod value;
  final ValueChanged<OverviewPeriod> onChosen;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelLarge;
    return Material(color: AdminColors.chip, borderRadius: AdminRadii.tile, child: Padding(padding: const EdgeInsets.all(3), child: Row(children: [
      for (final period in OverviewPeriod.values) Expanded(child: Semantics(
        button: true, inMutuallyExclusiveGroup: true, selected: period == value,
        child: InkWell(
          borderRadius: AdminRadii.control,
          onTap: () => onChosen(period),
          child: Ink(
            decoration: BoxDecoration(color: period == value ? AdminColors.ink : null, borderRadius: AdminRadii.control),
            child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 44), child: Center(widthFactor: 1, heightFactor: 1,
                child: FittedBox(fit: BoxFit.scaleDown, child: Text(period.label, maxLines: 1, style: style?.copyWith(
                    fontWeight: FontWeight.w700, color: period == value ? AdminColors.paper : AdminColors.ink))))),
          ),
        ),
      )),
    ])));
  }
}

/// How a figure moved, in words and with its sign; the colour only repeats them.
class _Change {
  const _Change(this.sign, this.amount, this.before, this.good);
  final int sign;
  final String amount, before;
  final bool? good;

  static _Change? of(Compared? value, {bool? upIsGood, bool money = false}) {
    final before = value?.before;
    if (value == null || before == null) return null;
    final gap = value.now - before;
    String write(int n) => money ? francs(n) : grouped(n);
    return _Change(gap.sign, write(gap.abs()), write(before), upIsGood == null || gap == 0 ? null : (gap > 0) == upIsGood);
  }

  String get mark => sign == 0 ? '=' : sign > 0 ? '+$amount' : '−$amount';
  String get spoken => sign == 0 ? 'comme avant, $before' : '$amount de ${sign > 0 ? 'plus' : 'moins'} qu’avant, $before avant';
  Color get color => switch (good) { null => AdminColors.soft, true => AdminColors.green, false => AdminColors.red };
}

class _Fact {
  const _Fact(this.label, this.note, this.value, {this.change, this.since});
  final String label, note;
  final String? value, since;
  final _Change? change;
}

class _Subject {
  const _Subject({required this.title, required this.note, required this.value, required this.singular, required this.plural,
      required this.nothing, required this.bars, required this.facts, required this.upIsGood, this.money = false, this.since});
  final String title, note, singular, plural, nothing;
  final Compared? value;
  final bool money, upIsGood;
  final String? since;
  final List<int>? bars;
  final List<_Fact> facts;
  String? get written => value == null ? null : money ? francs(value!.now) : grouped(value!.now);
  _Change? get change => _Change.of(value, upIsGood: upIsGood, money: money);
}

/// « +12 · 38 avant », or since when the figure counts after a reset; a blank line when there is nothing to compare with,
/// so that the charts stay on one line.
class _ChangeLine extends StatelessWidget {
  const _ChangeLine(this.change, {this.since});
  final _Change? change;
  final String? since;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    final change = this.change;
    if (change == null) return Text(since ?? ' ', style: style, semanticsLabel: since ?? '');
    return Text.rich(TextSpan(children: [
      TextSpan(text: change.mark, style: TextStyle(color: change.color, fontWeight: FontWeight.w700)),
      TextSpan(text: change.sign == 0 ? ' ${change.before} avant' : ' · ${change.before} avant'),
    ]), style: style, semanticsLabel: change.spoken);
  }
}

/// A figure on a bare ground; a grey bar of the same height while it is read, so nothing jumps. Its thousands are set apart by
/// a full space: the narrow one of the small figures closes up at this size, and 1 304 136 has to be read at a glance.
class _Number extends StatelessWidget {
  const _Number(this.value, {required this.size, this.end = false});
  final String? value;
  final double size;
  final bool end;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: MediaQuery.textScalerOf(context).scale(size) * 1.18,
    child: Align(alignment: end ? Alignment.centerRight : Alignment.centerLeft, child: value == null ? LoadingBar(width: size * 2.2, height: size * 0.72)
        : FittedBox(fit: BoxFit.scaleDown, alignment: end ? Alignment.centerRight : Alignment.centerLeft, child: Text(value!.replaceAll('\u202f', '\u00a0'), maxLines: 1, style: TextStyle(
            fontSize: size, height: 1.18, fontWeight: FontWeight.w700, letterSpacing: size * -0.01, color: AdminColors.ink)))),
  );
}

class _Headline extends StatelessWidget {
  const _Headline({required this.subject, required this.size});
  final _Subject subject;
  final double size;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text.rich(TextSpan(children: [
        TextSpan(text: subject.title),
        TextSpan(text: '  ${subject.note}', style: text.bodySmall),
      ]), style: text.titleSmall),
      const SizedBox(height: 2),
      _Number(subject.written, size: size),
      _ChangeLine(subject.change, since: subject.since),
    ]));
  }
}

/// On a phone, a figure that also chooses the chart under it; the chosen one has a firm frame, as the chosen ride in the app.
class _Choice extends StatelessWidget {
  const _Choice({required this.subject, required this.selected, required this.onTap, required this.line});
  final _Subject subject;
  /// On a phone: what it is on the left, how much on the right, as the smaller figures below.
  final bool selected, line;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Semantics(button: true, selected: selected, child: Material(
      color: selected ? AdminColors.paper : AdminColors.wash,
      shape: RoundedRectangleBorder(borderRadius: AdminRadii.tile,
          side: selected ? BorderSide(color: AdminColors.ink, width: 2) : BorderSide.none),
      child: InkWell(onTap: onTap, borderRadius: AdminRadii.tile, child: Padding(
        padding: EdgeInsets.fromLTRB(12, line ? 6 : 9, line ? 12 : 10, line ? 7 : 9),
        // The same height with and without a comparison: nothing moves from one period to the next.
        child: line ? ConstrainedBox(constraints: const BoxConstraints(minHeight: 47), child: Row(children: [
          Expanded(flex: 9, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(subject.title, style: text.labelMedium?.copyWith(color: AdminColors.soft)),
            Text(subject.note, style: text.bodySmall),
          ])),
          const SizedBox(width: 8),
          Expanded(flex: 11, child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            _Number(subject.written, size: 25, end: true),
            if (subject.change != null || subject.since != null)
              FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: _ChangeLine(subject.change, since: subject.since)),
          ])),
        ])) : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(subject.title, style: text.labelMedium?.copyWith(color: AdminColors.soft)),
          _Number(subject.written, size: 25),
          Text(subject.note, style: text.bodySmall),
          _ChangeLine(subject.change, since: subject.since),
        ]),
      )),
    ));
  }
}

class _Facts extends StatelessWidget {
  const _Facts(this.facts);
  final List<_Fact> facts;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final fact in facts) MergeSemantics(child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(vertical: 7),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: AdminColors.line))),
        child: Row(children: [
          Expanded(flex: 6, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(fact.label, style: text.labelMedium),
            Text(fact.note, style: text.bodySmall),
          ])),
          const SizedBox(width: 10),
          Expanded(flex: 5, child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (fact.value == null) const LoadingBar(width: 44)
            else FittedBox(fit: BoxFit.scaleDown, child: Text(fact.value!, style: text.titleMedium?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()]))),
            if (fact.change != null || fact.since != null)
              FittedBox(fit: BoxFit.scaleDown, child: _ChangeLine(fact.change, since: fact.since)),
          ])),
        ]),
      )),
    ]);
  }
}

/// What exists now, whatever the period: the accounts, and the money that really belongs to Ouimoon with, in small, what it
/// keeps for the others.
class _Standing extends StatelessWidget {
  const _Standing({required this.view, required this.people, required this.money, required this.wide});
  final PlatformOverview? view;
  final bool people, money, wide;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final persons = view?.people, purse = view?.money;
    Widget count(String label, int? value) => MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      // One word: smaller on the narrowest phones, never cut in two.
      FittedBox(fit: BoxFit.scaleDown, child: Text(label, style: text.labelMedium?.copyWith(color: AdminColors.soft))),
      const SizedBox(height: 1),
      _Number(value == null ? null : grouped(value), size: wide ? 36 : 28),
    ]));
    final counts = !people ? null : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(flex: 5, child: count('Inscrits', persons?.accounts)),
      Expanded(flex: 5, child: count('Clients', persons?.clients)),
      Expanded(flex: 4, child: count('Chauffeurs', persons?.drivers)),
    ]);
    Widget part(String label, int? amount) => Text.rich(TextSpan(children: [
      TextSpan(text: '$label  '),
      TextSpan(text: amount == null ? '…' : francs(amount).replaceAll(' ', '\u00a0'), style: TextStyle(color: AdminColors.ink, fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()])),
    ]), style: text.bodySmall);
    final parts = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      part('Gardé pour les clients et chauffeurs', purse?.keptForPeople),
      const SizedBox(height: 2),
      part('Au total chez SasPay', purse?.expectedAtProvider),
    ]);
    final own = MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text.rich(TextSpan(children: [
        TextSpan(text: 'Solde de Ouimoon', style: text.labelMedium?.copyWith(color: AdminColors.soft)),
        TextSpan(text: '  avant les frais de SasPay', style: text.bodySmall),
      ])),
      const SizedBox(height: 1),
      _Number(purse == null ? null : francs(purse.own), size: wide ? 36 : 28),
    ]));
    // On a computer, the same three columns as the charts below.
    if (wide) {
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (people) ...[
          Expanded(child: count('Inscrits', persons?.accounts)),
          const SizedBox(width: 40),
          Expanded(child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: count('Clients', persons?.clients)),
            Expanded(child: count('Chauffeurs', persons?.drivers)),
          ])),
        ],
        if (people && money) const SizedBox(width: 40),
        if (money) Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [own, const SizedBox(height: 2), parts])),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ?counts,
      if (counts != null && money) const SizedBox(height: 10),
      if (money) ...[own, const SizedBox(height: 2), parts],
    ]);
  }
}

/// What each figure counts, and every bar's exact values; closed at first, as on the other pages.
class _Explanations extends StatelessWidget {
  const _Explanations({required this.view, required this.wide});
  final PlatformOverview view;
  final bool wide;

  static const _people = [
    ('Inscrits', 'les comptes qui existent aujourd’hui, équipe comprise.'),
    ('Chauffeurs', 'les personnes dont le dossier est accepté et en service. Tous les autres inscrits sont des clients.'),
    ('Nouveaux inscrits', 'les comptes créés pendant la période.'),
    ('Ont ouvert Ouimoon', 'les personnes connectées à leur compte qui ont utilisé le site ou l’application au moins une fois pendant la période.'),
    ('Comptes supprimés', 'les suppressions demandées pendant la période et non annulées.'),
    ('Pas revenus', 'les comptes que personne n’a ouverts depuis 30 jours. Ce chiffre est celui d’aujourd’hui, quelle que soit la période choisie.'),
    ('Courses terminées', 'les courses en ville allées jusqu’au bout.'),
    ('Courses non faites', 'les courses réservées, puis annulées par le client ou le chauffeur, ou sans le client.'),
    ('Places de voyage', 'les passagers montés à bord d’un voyage entre villes.'),
  ];
  static const _money = [
    ('Solde de Ouimoon', 'les commissions et les frais gagnés depuis l’ouverture, moins les offres et les bonus donnés. '
        'Ce que SasPay prend sur chaque paiement et chaque retrait n’en est pas encore retiré.'),
    ('Gardé pour les clients et chauffeurs', 'les crédits, les gains et les paiements en cours. Cet argent ne t’appartient pas.'),
    ('Au total chez SasPay', 'les deux ensemble, d’après les comptes de Ouimoon. Les frais pris par SasPay n’y sont pas déduits.'),
    ('Argent reçu', 'les paiements Mobile Money vraiment arrivés. Un trajet payé avec du crédit n’est pas compté une deuxième fois.'),
    ('Gagné par Ouimoon', 'les commissions et les frais de la période, moins les offres et les bonus.'),
    ('Retraits envoyés', 'l’argent vraiment parti vers le Mobile Money des clients et des chauffeurs.'),
  ];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final small = text.bodySmall;
    Widget definition(String term, String meaning) => Padding(padding: const EdgeInsets.only(bottom: 8), child: Text.rich(
        TextSpan(children: [
          TextSpan(text: '$term : ', style: TextStyle(color: AdminColors.ink, fontWeight: FontWeight.w600)),
          TextSpan(text: meaning),
        ]), style: small));
    final meanings = AdminHelp(title: 'Que compte chaque chiffre ?', child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (view.people != null) for (final (term, meaning) in _people) definition(term, meaning),
      if (view.money != null) for (final (term, meaning) in _money) definition(term, meaning),
      Text('Heure de Douala, aujourd’hui compris. 1 mois : 30 jours. 1 an : 12 mois. La période d’avant s’arrête à la même '
          'heure, pour comparer la même durée. « Actualiser », en haut de la page, relit les chiffres.', style: small),
    ]));
    final table = AdminHelp(title: view.period.monthly ? 'Voir les chiffres mois par mois' : 'Voir les chiffres jour par jour',
        icon: Icons.table_rows_outlined, child: _Table(view: view));
    if (!wide) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [table, const SizedBox(height: 8), meanings]);
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: table), const SizedBox(width: 12), Expanded(child: meanings),
    ]);
  }
}

/// The exact values of every bar, the most recent first.
class _Table extends StatelessWidget {
  const _Table({required this.view});
  final PlatformOverview view;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final people = view.people, money = view.money;
    final head = text.labelMedium?.copyWith(color: AdminColors.mute);
    final number = text.bodySmall?.copyWith(color: AdminColors.ink, fontFeatures: const [FontFeature.tabularFigures()]);
    final columns = [
      if (people != null) ('Inscrits', [for (final n in people.newAccountsBars) grouped(n)]),
      if (money != null) ('Reçu', [for (final n in money.receivedBars) francs(n)]),
      if (people != null) ('Courses', [for (final n in people.ridesBars) grouped(n)]),
    ];
    Widget row(Widget first, List<Widget> cells, {bool header = false}) => Container(
      constraints: const BoxConstraints(minHeight: 34),
      decoration: header ? null : BoxDecoration(border: Border(top: BorderSide(color: AdminColors.line))),
      child: Row(children: [
        Expanded(flex: 5, child: first),
        for (final cell in cells) Expanded(flex: 4, child: Align(alignment: Alignment.centerRight,
            child: FittedBox(fit: BoxFit.scaleDown, child: cell))),
      ]),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      row(Text(view.period.monthly ? 'Mois' : 'Jour', style: head), [for (final c in columns) Text(c.$1, style: head)], header: true),
      for (var i = view.days.length - 1; i >= 0; i--) MergeSemantics(child: row(
          Text(view.period.monthly ? longMonthLabel(view.days[i]) : shortDayLabel(view.days[i]), style: number),
          [for (final c in columns) Text(c.$2[i], style: number)])),
    ]);
  }
}
