import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'activity_notifications_page.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'device_kinds_section.dart';
import 'models.dart';
import 'statistics_reset.dart';
import 'tasks.dart' show LoadingBar;

/// 12 345 with a narrow no-break space between thousands, as French writes it.
String grouped(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '\u202f');

/// The months in French, for every page that writes one.
const monthNames = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre',
  'décembre'];
const _shortMonths = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];
const _weekdays = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];

/// The days are calendar days of Douala, read as they come: never moved to the browser's time zone.
String _dayNumber(DateTime d) => d.day == 1 ? '1er' : '${d.day}';
String dayLabel(DateTime d) => '${_dayNumber(d)} ${monthNames[d.month - 1]}';
String shortDayLabel(DateTime d) => '${d.day} ${_shortMonths[d.month - 1]}';
/// A bar that stands for a whole month: « Octobre 2026 », « oct. 2026 ».
String longMonthLabel(DateTime d) => '${monthNames[d.month - 1][0].toUpperCase()}${monthNames[d.month - 1].substring(1)} ${d.year}';
String shortMonthLabel(DateTime d) => '${_shortMonths[d.month - 1]} ${d.year}';
String longDayLabel(DateTime d) {
  final w = _weekdays[d.weekday - 1];
  return '${w[0].toUpperCase()}${w.substring(1)} ${dayLabel(d)}';
}
String periodLabel(DateTime from, DateTime to) => from.year == to.year
    ? 'Du ${dayLabel(from)} au ${dayLabel(to)} ${to.year}'
    : 'Du ${dayLabel(from)} ${from.year} au ${dayLabel(to)} ${to.year}';

/// The totals, as tiles: (field, label, what it counts).
const _figures = [
  ('newAccounts', 'Nouveaux comptes', 'ouverts sur la période'),
  ('newDriverApplications', 'Candidatures', 'de chauffeurs, envoyées'),
  ('approvedDrivers', 'Chauffeurs approuvés', 'dossiers acceptés'),
  ('ridesFinished', 'Courses terminées', 'en ville'),
  ('voyageSeatsBoarded', 'Places de voyage', 'passagers embarqués'),
  ('activeClients', 'Clients actifs', 'avec une course ou un voyage'),
  ('referralLinks', 'Parrainages', 'comptes liés à un parrain'),
  ('offersUsed', 'Offres utilisées', 'offres de lancement et codes promo'),
  // Founder, 13 December 2026: the rides that failed, beside those that succeeded.
  ('ridesCancelled', 'Courses annulées', 'par le client ou le chauffeur'),
  ('ridesClientAbsent', 'Client absent', 'course payée, client pas venu'),
];

/// The share of the city rides that did not happen (cancelled or client absent), from the server's exact counts;
/// « – » when there was no ride at all. One decimal, rounded once at the end.
String cancellationShare(Map<String, int> totals) {
  final failed = totals['ridesCancelled']! + totals['ridesClientAbsent']!;
  final all = failed + totals['ridesFinished']!;
  if (all == 0) return '–';
  final tenths = (failed * 1000 / all).round();
  final whole = '${tenths ~/ 10}', decimal = tenths % 10;
  return '${decimal == 0 ? whole : '$whole,$decimal'}\u202f%';
}

/// One chart per measure (small multiples, one scale each): (field, title, singular, plural, nothing at all).
const _charts = [
  ('newAccounts', 'Nouveaux comptes par jour', 'nouveau compte', 'nouveaux comptes', 'Aucun nouveau compte sur la période.'),
  ('ridesFinished', 'Courses terminées par jour', 'course terminée', 'courses terminées', 'Aucune course terminée sur la période.'),
  ('activeClients', 'Clients actifs par jour', 'client actif', 'clients actifs', 'Aucun client actif sur la période.'),
];

/// E6 (founder, 5 December 2026), « Statistiques »: Ouimoon's global figures for the Marketing and Publicité posts. Counts
/// only, never a person: the server sends nothing else and the page refuses any other field.
class StatisticsPage extends StatefulWidget {
  const StatisticsPage({super.key, required this.session});
  final AgentSession session;
  @override
  State<StatisticsPage> createState() => _StatisticsPageState();
}

class _StatisticsPageState extends State<StatisticsPage> {
  int _days = 30;
  StatisticsView? _view;
  String? _message;
  bool _loading = false, _table = false;
  int _generation = 0;
  ActiveByCity? _cities;
  String? _citiesMessage;
  String? _resetMessage;
  AgentSession get s => widget.session;

  /// Founder, 13 December 2026: choose a category, confirm, then the figures are read again at once.
  Future<void> _reset() async {
    final code = await chooseCategory(context, _view?.baselines ?? const {});
    if (code == null || !mounted) return;
    await _change(code, reset: true);
  }

  Future<void> _change(String code, {required bool reset}) async {
    final done = await confirmAndChange(context, s, code, reset: reset,
        onMessage: (message) { if (mounted) setState(() => _resetMessage = message); });
    if (done != null && mounted) await _load();
  }

  @override
  void initState() {
    super.initState();
    _load();
    _loadCities();
  }

  /// Founder, 6 December 2026: active clients by city, with the people connected and their share of drivers and clients.
  Future<void> _loadCities() async {
    setState(() => _citiesMessage = null);
    try {
      final cities = await s.api.activeByCity(s.client!, s.clientRef, s.admin!);
      if (mounted) setState(() => _cities = cities);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _citiesMessage = messageFor(problem));
    }
  }

  final _activity = GlobalKey<ActivityMetricsSectionState>();
  final _devices = GlobalKey<DeviceKindsSectionState>();
  Future<void> _refresh() => Future.wait([_load(), _loadCities(), if (_activity.currentState != null) _activity.currentState!.load(),
    if (_devices.currentState != null) _devices.currentState!.load()]);

  /// Only the last period asked is shown, whatever order the answers come back in.
  Future<void> _load() async {
    final generation = ++_generation, days = _days;
    setState(() { _loading = true; _message = null; });
    try {
      final view = await s.api.statistics(s.client!, s.clientRef, s.admin!, days);
      if (mounted && generation == _generation) setState(() => _view = view);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted && generation == _generation) setState(() => _message = messageFor(problem));
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  void _choose(int days) {
    if (days == _days) return;
    setState(() => _days = days);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final side = narrow ? 16.0 : 24.0;
    final view = _view;
    return RefreshIndicator(onRefresh: _refresh, color: AdminColors.ink, child: ListView(
      padding: EdgeInsets.fromLTRB(side, narrow ? 12 : 28, side, 32),
      children: [
        Row(children: [
          Expanded(child: Text('Statistiques', style: text.headlineSmall)),
          if (s.canResetStatistics && !narrow)
            Flexible(child: OutlinedButton.icon(key: const Key('reset-statistics'), onPressed: _reset,
                icon: const Icon(Icons.restart_alt_rounded), label: const Text('Remettre à zéro'))),
          IconButton(tooltip: 'Actualiser', onPressed: _loading ? null : _refresh, icon: const Icon(Icons.refresh)),
        ]),
        Text('Heure de Douala · Aujourd’hui inclus · Données anonymes', style: text.bodySmall),
        if (s.canResetStatistics && narrow) Padding(padding: const EdgeInsets.only(top: 8), child: AdminActions(children: [
          OutlinedButton.icon(key: const Key('reset-statistics'), onPressed: _reset,
              icon: const Icon(Icons.restart_alt_rounded), label: const Text('Remettre à zéro')),
        ])),
        const SizedBox(height: 12),
        // The period scopes everything below it: tiles, charts and table.
        SegmentedButton<int>(
          showSelectedIcon: false,
          segments: [for (final d in statisticsPeriods) ButtonSegment(value: d, label: Text('$d jours'))],
          selected: {_days},
          onSelectionChanged: (chosen) => _choose(chosen.first),
        ),
        const SizedBox(height: 10),
        Text(view == null ? ' ' : periodLabel(view.from, view.to), style: text.titleSmall),
        const SizedBox(height: 6),
        SizedBox(height: 2, child: _loading ? const LinearProgressIndicator(minHeight: 2) : null),
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(liveRegion: true, child: Text(_message!)),
          const SizedBox(height: 8),
          AdminActions(children: [
            OutlinedButton.icon(onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh), label: const Text('Réessayer')),
          ]),
        ])),
        if (_resetMessage != null) Padding(padding: const EdgeInsets.only(top: 12),
            child: Semantics(liveRegion: true, child: Text(_resetMessage!))),
        if (view != null && view.baselines.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: ResetNotice(
            baselines: view.baselines, canRestore: s.canResetStatistics, onRestore: (code) => _change(code, reset: false))),
        const SizedBox(height: 12),
        // A new period keeps the previous figures, dimmed, until its own arrive: nothing jumps.
        AnimatedOpacity(
          opacity: _loading && view != null ? 0.5 : 1,
          duration: const Duration(milliseconds: 150),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _Figures(view: view),
            if (view != null) ...[
              for (final chart in _charts) ...[
                const SizedBox(height: 16),
                DailyBars(title: chart.$2, singular: chart.$3, plural: chart.$4, nothing: chart.$5,
                    period: periodLabel(view.from, view.to), days: [for (final d in view.series) d.day],
                    values: [for (final d in view.series) d.counts[chart.$1]!]),
              ],
              const SizedBox(height: 12),
              AdminActions(children: [
                OutlinedButton.icon(
                  onPressed: () => setState(() => _table = !_table),
                  icon: Icon(_table ? Icons.expand_less : Icons.table_rows_outlined),
                  label: Text(_table ? 'Masquer le détail quotidien' : 'Voir les chiffres jour par jour'),
                ),
              ]),
              if (_table) _DailyTable(view: view),
              if (view.maps.isNotEmpty) ...[const SizedBox(height: 28), MapsCallsSection(view: view)],
            ],
          ]),
        ),
        const SizedBox(height: 28),
        CitiesSection(view: _cities, message: _citiesMessage, retry: _loadCities),
        const SizedBox(height: 28),
        DeviceKindsSection(key: _devices, session: s),
        const SizedBox(height: 28),
        ActivityMetricsSection(key: _activity, session: s),
      ],
    ));
  }
}

/// « Par ville »: how it is counted is written above the figures, so nobody reads them differently.
class CitiesSection extends StatelessWidget {
  const CitiesSection({super.key, required this.view, this.message, this.retry});
  final ActiveByCity? view;
  final String? message;
  final VoidCallback? retry;

  static const _columns = ['Ville', 'Actifs 7 j', 'Actifs 30 j', 'Actifs 90 j', 'Connectés', 'dont chauffeurs', 'dont clients'];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final view = this.view;
    List<String> cells(CityActivity c) => [c.label, grouped(c.active7), grouped(c.active30), grouped(c.active90),
      grouped(c.connected), grouped(c.connectedDrivers), grouped(c.connectedClients)];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(header: true, child: Text('Par ville', style: text.titleLarge)),
      const SizedBox(height: 6),
      AdminHelp(title: 'Qui est compté par ville ?', child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Actifs · Au moins une course terminée ou une place de voyage embarquée sur la période. '
              'Un client est compté dans la ville de départ de chaque trajet et une seule fois dans le total.', style: text.bodySmall),
          const SizedBox(height: 8),
          Text('Connectés · Comptes ouverts et utilisés ces 30 derniers jours, par ville du dernier trajet ou « Ville non connue ». '
              'Chaque compte est classé chauffeur si son dossier est accepté, client sinon. Mise à jour chaque minute.', style: text.bodySmall),
        ],
      )),
      const SizedBox(height: 12),
      if (message != null) ...[
        Semantics(liveRegion: true, child: Text(message!)),
        if (retry != null) AdminActions(children: [
          OutlinedButton.icon(onPressed: retry, icon: const Icon(Icons.refresh), label: const Text('Réessayer')),
        ]),
      ]
      else if (view == null) const LinearProgressIndicator(minHeight: 2)
      else SingleChildScrollView(scrollDirection: Axis.horizontal, child: DataTable(
        headingTextStyle: text.labelLarge, horizontalMargin: 8, columnSpacing: 20,
        columns: [for (final (i, c) in _columns.indexed) DataColumn(label: Text(c), numeric: i > 0)],
        rows: [
          for (final city in view.cities) DataRow(cells: [for (final c in cells(city)) DataCell(Text(c))]),
          DataRow(cells: [for (final c in cells(view.total)) DataCell(Text(c, style: const TextStyle(fontWeight: FontWeight.w700)))]),
        ],
      )),
    ]);
  }
}

/// Cost audit (11 December 2026, founder: « Réduire les appels »): what the period cost in Google calls, and per finished
/// ride, so the real cost of a ride can be measured. Counts only.
class MapsCallsSection extends StatelessWidget {
  const MapsCallsSection({super.key, required this.view});
  final StatisticsView view;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final m = view.maps;
    final routes = m['routeQuote']! + m['routeTime']! + m['routePath']!;
    final places = m['placeSuggest']! + m['placeDetails']!;
    final rides = view.totals['ridesFinished']!;
    final perRide = rides == 0 ? '–' : (routes / rides).toStringAsFixed(1).replaceAll('.', ',');
    final tiles = [
      _Figure(label: 'Itinéraires', foot: 'Google et Mapbox', value: grouped(routes)),
      _Figure(label: 'Par course terminée', foot: 'itinéraires', value: perRide),
      _Figure(label: 'Adresses', foot: 'recherches et choix', value: grouped(places)),
      _Figure(label: 'Refusés', foot: 'plafond du jour atteint', value: grouped(m['placeRefused']! + m['routeRefused']!)),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(header: true, child: Text('Appels de cartes', style: text.titleLarge)),
      const SizedBox(height: 6),
      Text('Appels quotidiens à Google et Mapbox', style: text.bodySmall),
      const SizedBox(height: 12),
      LayoutBuilder(builder: (context, box) {
        final columns = box.maxWidth >= 640 ? 4 : box.maxWidth < MediaQuery.textScalerOf(context).scale(14) * 17 ? 1 : 2;
        return Column(children: [
          for (var row = 0; row < tiles.length; row += columns) Padding(
            padding: EdgeInsets.only(top: row == 0 ? 0 : 12),
            child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var i = row; i < row + columns; i++) ...[
                if (i > row) const SizedBox(width: 12),
                Expanded(child: tiles[i]),
              ],
            ])),
          ),
        ]);
      }),
      const SizedBox(height: 10),
      if (m['placeRefused']! + m['routeRefused']! > 0)
        const AdminNotice('Appels refusés non facturés. Les clients concernés n’ont pas reçu de réponse.')
      else
        Text('Un refus ne coûte rien mais laisse le client sans réponse.', style: text.bodySmall),
      const SizedBox(height: 8),
      AdminPanel(gap: 0, children: [
        AdminFacts([
          ('Calcul du prix', grouped(m['routeQuote']!)),
          ('Temps d’approche', grouped(m['routeTime']!)),
          ('Tracé du trajet', grouped(m['routePath']!)),
        ]),
      ]),
    ]);
  }
}

/// Period totals share a single baseline per row, including when text is enlarged.
class _Figures extends StatelessWidget {
  const _Figures({required this.view});
  final StatisticsView? view;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final data = view;
    Widget summary(String title, IconData icon, List<int> indices) => AdminPanel(gap: 0, children: [
      AdminHeading(title, icon: icon),
      const SizedBox(height: 10),
      if (data == null)
        for (final _ in indices) const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: LoadingBar(width: 92, height: 12))
      else ...[
        AdminFacts([for (final i in indices) (_figures[i].$2, grouped(data.totals[_figures[i].$1]!))]),
        if (indices.contains(8)) ...[
          const Divider(),
          const SizedBox(height: 9),
          Text('Annulations et absences · ${cancellationShare(data.totals)} des courses', style: text.bodySmall),
        ],
      ],
    ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AdminColumns(children: [
        summary('Trajets et passagers', Icons.directions_car_outlined, const [3, 4, 5, 8, 9]),
        summary('Inscriptions et offres', Icons.group_add_outlined, const [0, 1, 2, 6, 7]),
      ]),
      const SizedBox(height: 4),
      AdminHelp(title: 'Comment lire ces chiffres ?', child: AdminFacts([
        for (final f in _figures) (f.$2, f.$3),
      ])),
    ]);
  }
}

class _Figure extends StatelessWidget {
  const _Figure({required this.label, required this.foot, required this.value});
  final String label, foot;
  final String? value;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return MergeSemantics(child: Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(color: AdminColors.wash, borderRadius: AdminRadii.tile),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: text.labelMedium?.copyWith(color: AdminColors.soft)),
        const SizedBox(height: 4),
        // Not read yet: a grey bar the height of the figure, so nothing jumps when it arrives.
        if (value == null) const SizedBox(height: 34, child: Align(alignment: Alignment.centerLeft, child: LoadingBar(width: 64, height: 24)))
        // A standalone figure keeps proportional digits: equal-width digits look loose this large.
        else FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value!, maxLines: 1,
            style: TextStyle(fontSize: 28, height: 1.2, fontWeight: FontWeight.w700, letterSpacing: -0.5, color: AdminColors.ink))),
        const SizedBox(height: 2),
        Text(foot, style: text.bodySmall),
      ]),
    ));
  }
}

/// A count per day as thin columns from one baseline (one series: no legend, the title names it). Hover, a touch, a drag
/// or the arrow keys read one day; without them the line above gives the highest day, and the table gives every day.
class DailyBars extends StatefulWidget {
  const DailyBars({super.key, required this.title, required this.singular, required this.plural, required this.nothing,
      required this.period, required this.days, required this.values, this.bare = false, this.monthly = false, this.height = 136,
      this.table = 'Chaque jour est dans le tableau plus bas.'});
  final String title, singular, plural, nothing, period;
  /// Under a figure that already names it (the home page): no frame and no title of its own.
  final bool bare;
  /// One column per month instead of one per day.
  final bool monthly;
  final double height;
  /// Where the exact values are, for a screen reader.
  final String table;
  final List<DateTime> days;
  final List<int> values;
  @override
  State<DailyBars> createState() => _DailyBarsState();
}

/// The chart's colours, by the job they do. Validated with the data-viz checks: the column blue clears 3:1 on its
/// surface in both modes (5.7:1 on white); the grid stays one step off the surface; text keeps the text colours.
class _ChartColors {
  const _ChartColors(this.bar, this.selected, this.grid, this.surface);
  final Color bar, selected, grid, surface;
  static _ChartColors get light => _ChartColors(const Color(0xFF1D5FD6), const Color(0xFF0E3D7E), AdminColors.line, AdminColors.paper);
  static const dark = _ChartColors(Color(0xFF338CED), Color(0xFF84B9F3), Color(0xFF383838), Color(0xFF191919));
}

class _DailyBarsState extends State<DailyBars> {
  int? _selected;
  final _focus = FocusNode(debugLabel: 'Graphique');

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
  }

  @override
  void didUpdateWidget(DailyBars old) {
    super.didUpdateWidget(old);
    if (old.values.length != widget.values.length) _selected = null;
  }

  @override
  void dispose() {
    _focus.removeListener(_focusChanged);
    _focus.dispose();
    super.dispose();
  }

  void _focusChanged() => setState(() {
    if (_focus.hasFocus) {
      _selected ??= widget.values.length - 1;
    }
  });

  String _when(DateTime d) => widget.monthly ? 'en ${longMonthLabel(d).toLowerCase()}' : 'le ${dayLabel(d)}';
  String _long(DateTime d) => widget.monthly ? longMonthLabel(d) : longDayLabel(d);
  String _short(DateTime d) => widget.monthly ? shortMonthLabel(d) : shortDayLabel(d);

  /// French counts 0 and 1 in the singular.
  String _words(int n) => '${grouped(n)} ${n <= 1 ? widget.singular : widget.plural}';

  static int _top(int max) {
    final half = (max / 2).ceil();
    for (var power = 1; ; power *= 10) {
      for (final m in const [1, 2, 5]) {
        if (m * power >= half) return 2 * m * power;
      }
    }
  }

  void _pick(double dx, double width, double gutter) {
    final n = widget.values.length;
    if (n == 0 || width <= gutter) return;
    final i = ((dx - gutter) / ((width - gutter) / n)).floor().clamp(0, n - 1);
    if (i != _selected) setState(() => _selected = i);
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final last = widget.values.length - 1, current = _selected ?? last;
    final next = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => math.max(0, current - 1),
      LogicalKeyboardKey.arrowRight => math.min(last, current + 1),
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => last,
      _ => null,
    };
    if (next == null) return KeyEventResult.ignored;
    setState(() => _selected = next);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), text = theme.textTheme;
    final colors = theme.brightness == Brightness.dark ? _ChartColors.dark : _ChartColors.light;
    final values = widget.values, days = widget.days;
    final max = values.fold(0, math.max);
    final peak = values.indexOf(max);
    final top = _top(max);
    final selected = _selected != null && _selected! < values.length ? _selected : null;
    final readout = selected != null ? '${_long(days[selected])} : ${_words(values[selected])}'
        : max == 0 ? widget.nothing : 'Plus haut : ${_words(max)} ${_when(days[peak])}';
    final tickStyle = (text.bodySmall ?? const TextStyle()).copyWith(fontSize: 12,
        fontFeatures: const [FontFeature.tabularFigures()]);
    final scale = MediaQuery.textScalerOf(context);
    final tick = TextPainter(text: TextSpan(text: grouped(top), style: tickStyle), textDirection: TextDirection.ltr,
        textScaler: scale)..layout();
    final gutter = tick.width + 8;
    tick.dispose();
    final summary = '${widget.title}, ${widget.period.replaceFirst('Du', 'du')}. '
        '${max == 0 ? widget.nothing : 'Plus haut : ${_words(max)} ${_when(days[peak])}.'} ${widget.table}';
    return Container(
      padding: widget.bare ? EdgeInsets.zero : const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: widget.bare ? null : BoxDecoration(color: colors.surface, borderRadius: AdminRadii.tile,
          border: Border.all(color: _focus.hasFocus ? AdminColors.ink : AdminColors.line, width: _focus.hasFocus ? 2 : 1)),
      // Without a frame, the keyboard's place is drawn around the chart only while it is there.
      foregroundDecoration: widget.bare && _focus.hasFocus
          ? BoxDecoration(borderRadius: AdminRadii.control, border: Border.all(color: AdminColors.ink, width: 2)) : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!widget.bare) ...[
          Text(widget.title, style: text.titleMedium),
          const SizedBox(height: 2),
        ],
        Semantics(liveRegion: true, child: Text(readout, maxLines: widget.bare ? 1 : 2, overflow: TextOverflow.ellipsis,
            style: (widget.bare ? text.bodySmall : text.bodyMedium)?.copyWith(color: AdminColors.mute,
                fontFeatures: const [FontFeature.tabularFigures()]))),
        SizedBox(height: widget.bare ? 6 : 10),
        Semantics(
          label: summary,
          child: ExcludeSemantics(child: Focus(
            focusNode: _focus,
            onKeyEvent: _key,
            child: LayoutBuilder(builder: (context, box) => MouseRegion(
              cursor: SystemMouseCursors.precise,
              onHover: (e) => _pick(e.localPosition.dx, box.maxWidth, gutter),
              onExit: (_) { if (!_focus.hasFocus) setState(() => _selected = null); },
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => _pick(d.localPosition.dx, box.maxWidth, gutter),
                onHorizontalDragUpdate: (d) => _pick(d.localPosition.dx, box.maxWidth, gutter),
                child: CustomPaint(
                  key: const ValueKey('daily-bars'),
                  size: Size(box.maxWidth, widget.height),
                  painter: _BarsPainter(values: values, top: top, gutter: gutter, selected: selected, colors: colors,
                      tickStyle: tickStyle, scale: scale),
                ),
              ),
            )),
          )),
        ),
        const SizedBox(height: 6),
        ExcludeSemantics(child: Padding(padding: EdgeInsets.only(left: gutter), child: Row(children: [
          Expanded(child: Text(_short(days.first), style: tickStyle)),
          Expanded(child: Text(_short(days.last), style: tickStyle, textAlign: TextAlign.end)),
        ]))),
      ]),
    );
  }
}

class _BarsPainter extends CustomPainter {
  _BarsPainter({required this.values, required this.top, required this.gutter, required this.selected, required this.colors,
      required this.tickStyle, required this.scale});
  final List<int> values;
  final int top;
  final double gutter;
  final int? selected;
  final _ChartColors colors;
  final TextStyle tickStyle;
  final TextScaler scale;

  @override
  void paint(Canvas canvas, Size size) {
    const headroom = 8.0;
    final plotBottom = size.height - 1, plotHeight = plotBottom - headroom;
    final plotWidth = size.width - gutter;
    // Three hairline gridlines, solid, one step off the surface; their values on the left.
    final grid = Paint()..color = colors.grid..strokeWidth = 1;
    for (final value in [0, top ~/ 2, top]) {
      final y = (plotBottom - plotHeight * value / top).roundToDouble() + 0.5;
      canvas.drawLine(Offset(gutter, y), Offset(size.width, y), grid);
      final label = TextPainter(text: TextSpan(text: grouped(value), style: tickStyle), textDirection: TextDirection.ltr,
          textScaler: scale)..layout();
      label.paint(canvas, Offset(gutter - 8 - label.width, (y - label.height / 2).clamp(0, size.height - label.height)));
      label.dispose();
    }
    if (values.isEmpty || plotWidth <= 0) return;
    // Columns at most 24 px wide, a 2 px surface gap between neighbours (less when 90 days share a phone), rounded at the
    // data end only and square on the baseline. A day at zero draws nothing.
    final slot = plotWidth / values.length;
    final gap = slot >= 6 ? 2.0 : slot >= 3 ? 1.0 : 0.0;
    final width = math.min(24.0, slot - gap);
    final radius = Radius.circular(math.min(4, width / 2));
    for (final (i, value) in values.indexed) {
      if (value == 0) continue;
      final height = math.max(1.5, plotHeight * value / top);
      final rect = Rect.fromLTWH(gutter + slot * i + (slot - width) / 2, plotBottom - height, width, height);
      canvas.drawRRect(RRect.fromRectAndCorners(rect, topLeft: radius, topRight: radius),
          Paint()..color = i == selected ? colors.selected : colors.bar);
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) => old.values != values || old.top != top || old.gutter != gutter ||
      old.selected != selected || old.colors != colors || old.tickStyle != tickStyle || old.scale != scale;
}

/// The table view: every day's counts, the most recent first, for reading exact values without pointing at a column.
class _DailyTable extends StatelessWidget {
  const _DailyTable({required this.view});
  final StatisticsView view;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final number = text.bodyMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    final head = text.labelMedium?.copyWith(color: AdminColors.mute);
    const fields = ['newAccounts', 'ridesFinished', 'voyageSeatsBoarded', 'activeClients'];
    const titles = ['Comptes', 'Courses', 'Places', 'Actifs'];
    Widget row(Widget first, List<Widget> cells, {bool header = false}) => Container(
      constraints: const BoxConstraints(minHeight: 40),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: header ? null : BoxDecoration(border: Border(top: BorderSide(color: AdminColors.line))),
      child: Row(children: [
        Expanded(flex: 5, child: first),
        for (final cell in cells) Expanded(flex: 4, child: Align(alignment: Alignment.centerRight, child: cell)),
      ]),
    );
    return Semantics(label: 'Tableau jour par jour : nouveaux comptes, courses terminées, places de voyage embarquées et clients actifs.',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      row(Text('Jour', style: head), [for (final t in titles) Text(t, style: head)], header: true),
      for (final day in view.series.reversed)
        row(Text(shortDayLabel(day.day), style: text.bodyMedium),
            [for (final f in fields) Text(grouped(day.counts[f]!), style: number)]),
      const SizedBox(height: 6),
      AdminHelp(title: 'Places et clients actifs', child: Text('Les places sont celles des passagers embarqués. '
          'Un client actif a terminé une course ou embarqué sur un voyage ce jour-là.', style: text.bodySmall)),
    ]));
  }
}
