import 'package:flutter/material.dart';

import 'admin_theme.dart';
import 'agent_session.dart';
import 'models.dart';
import 'statistics_page.dart' show grouped;
import 'statistics_reset.dart';
import 'zones_map.dart';

export 'zones_map.dart' show driverBlue, passengerGreen, inactivePink, MapLevel, Measure;

/// « Connexions par ville » (founder, 7 December 2026): « juste la localisation (la ville) en schéma sur une carte du
/// cameroun de ceux qui se connecte et quels comptes ils ont créé [...] un truc simple ». Read once when the page opens
/// (each reading is in the journal), drawn on an outline of Cameroon made here (no map service, nothing sent elsewhere),
/// and listed beside it. Then (12 December 2026) the map by region or by town, coloured by the chosen figure.
class ZonesPage extends StatefulWidget {
  const ZonesPage({super.key, required this.session});
  final AgentSession session;
  @override
  State<ZonesPage> createState() => _ZonesPageState();
}

class _ZonesPageState extends State<ZonesPage> {
  ConnectionZonesView? _view;
  String? _message;
  bool _loading = false;
  MapLevel _level = MapLevel.towns;
  Measure _measure = Measure.all;
  String? _resetMessage;
  DateTime? _readAt;
  AgentSession get s => widget.session;

  /// Founder, 13 December 2026: the map's own reset (or the return to the full counts), then read again. The server
  /// accepts one reading every 5 seconds per session: the new reading waits for that, instead of being refused.
  Future<void> _change({required bool reset}) async {
    final done = await confirmAndChange(context, s, 'CONNECTIONS', reset: reset,
        onMessage: (message) { if (mounted) setState(() => _resetMessage = message); });
    if (done == null || !mounted) return;
    final readAt = _readAt;
    if (readAt != null) {
      final wait = const Duration(milliseconds: 5200) - DateTime.now().difference(readAt);
      if (wait > Duration.zero) await Future<void>.delayed(wait);
    }
    if (mounted) await _load();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() { _loading = true; _message = null; });
    try {
      _readAt = DateTime.now();
      final view = await s.api.connectionZones(s.client!, s.clientRef, s.admin!);
      if (mounted) setState(() => _view = view);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _message = messageFor(problem));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final width = MediaQuery.sizeOf(context).width;
    final narrow = width < 600;
    final side = narrow ? 16.0 : 24.0;
    final view = _view;
    final muted = text.bodyMedium?.copyWith(color: AdminColors.mute);
    return ListView(
      padding: EdgeInsets.fromLTRB(side, narrow ? 12 : 28, side, 32),
      children: [
        Row(children: [
          Expanded(child: Semantics(header: true, child: Text('Connexions par ville', style: text.headlineSmall))),
          if (s.canResetStatistics && view != null && view.countFrom == null && !narrow)
            Flexible(child: OutlinedButton.icon(key: const Key('reset-map'), onPressed: _loading ? null : () => _change(reset: true),
                icon: const Icon(Icons.restart_alt_rounded), label: const Text('Remettre à zéro'))),
          IconButton(tooltip: 'Actualiser', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
        ]),
        const SizedBox(height: 2),
        Text('Dernière ville · 30 jours · Comptes anonymes. Consultation inscrite au journal.', style: text.bodySmall),
        if (s.canResetStatistics && view != null && view.countFrom == null && narrow)
          Padding(padding: const EdgeInsets.only(top: 8), child: AdminActions(children: [
            OutlinedButton.icon(key: const Key('reset-map'), onPressed: _loading ? null : () => _change(reset: true),
                icon: const Icon(Icons.restart_alt_rounded), label: const Text('Remettre la carte à zéro')),
          ])),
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
        if (view != null) ...[
          if (view.countFrom != null) Padding(padding: const EdgeInsets.only(top: 12), child: ResetNotice(
              baselines: {'CONNECTIONS': view.countFrom!}, canRestore: s.canResetStatistics,
              onRestore: (_) => _change(reset: false))),
          const SizedBox(height: 10),
          AdminPanel(padding: 12, children: [_Totals(view: view)]),
          const SizedBox(height: 16),
          LayoutBuilder(builder: (context, box) {
            final zones = _level == MapLevel.regions ? regionCounts(view.cities) : townCounts(view.cities);
            final map = _CameroonMap(
              view: view, zones: zones, level: _level, measure: _measure,
              onLevel: (level) => setState(() => _level = level),
              onMeasure: (measure) => setState(() => _measure = measure),
            );
            final list = _CityTable(view: view, level: _level, regions: _level == MapLevel.regions ? zones : null);
            if (box.maxWidth < 860) return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [map, const SizedBox(height: 24), list]);
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 460, child: map),
              const SizedBox(width: 32),
              Expanded(child: Align(alignment: Alignment.topLeft, child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560), child: list))),
            ]);
          }),
          const SizedBox(height: 24),
          Semantics(header: true, child: Text('Ce que disent ces chiffres', style: text.titleMedium)),
          const SizedBox(height: 6),
          Text('Calcul du ${_moment(view.generatedAt)}.', style: muted),
          AdminHelp(title: 'Qui est compté ?', child: Text(
              'Tous les comptes ouverts comptent, même sans connexion récente. Sur les 30 derniers jours, '
              'le bleu désigne les chauffeurs approuvés qui ont conduit une course ou un voyage. Le vert désigne '
              'les autres personnes ayant effectué un trajet comme client. Le rose indique les comptes sans trajet.',
              style: muted)),
          AdminHelp(title: 'Comment situer les comptes ?', child: Text(
              'La ville est celle de l’ouverture de l’application ou, si la position a été refusée, celle du départ '
              'de la course. Le téléphone transmet la ville, jamais le point exact. La carte regroupe les communes '
              'dans un rayon de 8 à 20 km du centre selon la ville. Les comptes classés « autre ville » figurent '
              'dans les totaux, mais leur région reste inconnue.', style: muted)),
          Text('La ville s’actualise lors des déplacements et reste enregistrée jusqu’à la fermeture du compte. '
              'Totaux anonymes par jour, ville et type de compte conservés sans limite.', style: muted),
        ],
      ],
    );
  }
}

String _moment(DateTime at) {
  final d = at.toUtc().add(const Duration(hours: 1)); // Douala, no summer time
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year} à ${two(d.hour)} h ${two(d.minute)} (heure de Douala)';
}

/// « 1 chauffeur, 3 passagers et 2 inactifs », for the screen readers.
String countWords(ConnectionCount c) =>
    '${grouped(c.drivers)} ${c.drivers > 1 ? 'chauffeurs' : 'chauffeur'}, ${grouped(c.passengers)} '
    '${c.passengers > 1 ? 'passagers' : 'passager'} et ${grouped(c.inactive)} ${c.inactive > 1 ? 'inactifs' : 'inactif'}';

/// The three kinds in their fixed order, as the founder named them.
List<(Color, String)> get _kinds => [(driverBlue, 'Chauffeurs'), (passengerGreen, 'Passagers'), (inactivePink, 'Inactifs')];
List<int> _numbers(ConnectionCount c) => [c.drivers, c.passengers, c.inactive];

class _Dot extends StatelessWidget {
  const _Dot(this.color, {this.size = 10});
  final Color color;
  final double size;
  @override
  Widget build(BuildContext context) =>
      Container(width: size, height: size, decoration: BoxDecoration(color: color, shape: BoxShape.circle));
}

/// The key figures large, on the bare page.
class _Totals extends StatelessWidget {
  const _Totals({required this.view});
  final ConnectionZonesView view;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget figure(Color? color, String label, int value) => Semantics(container: true, label: '$label : ${grouped(value)}',
        child: ExcludeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            if (color != null) ...[_Dot(color), const SizedBox(width: 6)],
            Flexible(child: Text(label, style: text.labelLarge?.copyWith(color: AdminColors.mute))),
          ]),
          Text(grouped(value), style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700, color: AdminColors.ink)),
        ])));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AdminColumns(minWidth: 92, gap: 8, children: [
        for (final (i, (color, label)) in _kinds.indexed) figure(color, label, _numbers(view.total)[i]),
      ]),
      if (view.unknown.people > 0) ...[
        const Divider(height: 18),
        Text('Dont ville non connue · ${grouped(view.unknown.people)}', style: text.bodySmall),
      ],
    ]);
  }
}

/// The map with its two choices above it (by region or by town; which figure colours it), its scale, and the credit of
/// its shapes.
class _CameroonMap extends StatelessWidget {
  const _CameroonMap({required this.view, required this.zones, required this.level, required this.measure,
      required this.onLevel, required this.onMeasure});
  final ConnectionZonesView view;
  final List<ZoneCount> zones;
  final MapLevel level;
  final Measure measure;
  final ValueChanged<MapLevel> onLevel;
  final ValueChanged<Measure> onMeasure;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final small = text.bodySmall?.copyWith(color: AdminColors.mute);
    final scale = ColorScale(measure, zones.fold(0, (m, z) => m > measure.of(z.count) ? m : measure.of(z.count)));
    final where = level == MapLevel.regions ? 'région' : 'ville';
    final spoken = [
      for (final z in [...zones]..sort((a, b) => measure.of(b.count).compareTo(measure.of(a.count))))
        if (measure.of(z.count) > 0) '${z.label}, ${measure.words(measure.of(z.count))}',
    ].take(12).join(' ; ');
    final outside = view.elsewhere.people;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Semantics(header: true, child: Text('Carte du Cameroun', style: text.titleLarge)),
      const SizedBox(height: 10),
      SegmentedButton<MapLevel>(
        segments: const [
          ButtonSegment(value: MapLevel.regions, label: Text('Par région')),
          ButtonSegment(value: MapLevel.towns, label: Text('Par ville')),
        ],
        selected: {level},
        showSelectedIcon: false,
        onSelectionChanged: (chosen) => onLevel(chosen.single),
      ),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final m in Measure.values)
          ChoiceChip(
            label: Row(mainAxisSize: MainAxisSize.min, children: [
              if (m.dot != null) ...[
                Container(width: 9, height: 9, decoration: BoxDecoration(color: m.dot, shape: BoxShape.circle,
                    border: Border.all(color: AdminColors.paper, width: 1))),
                const SizedBox(width: 6),
              ],
              Text(m.label),
            ]),
            selected: m == measure,
            showCheckmark: false,
            onSelected: (_) => onMeasure(m),
          ),
      ]),
      const SizedBox(height: 14),
      ScaleLegend(scale: scale, level: level),
      const SizedBox(height: 12),
      Semantics(
        label: spoken.isEmpty
            ? 'Carte du Cameroun par $where : personne pour l’instant.'
            : 'Carte du Cameroun par $where, ${measure == Measure.all ? 'personnes' : measure.many} : $spoken.',
        child: ExcludeSemantics(child: ConnectionsMap(zones: zones, level: level, measure: measure, scale: scale)),
      ),
      const SizedBox(height: 8),
      Text('Touche ou survole une zone pour lire ses chiffres. Zoom par double appui ou avec + et −.', style: small),
      AdminHelp(title: 'Comment lire la carte ?', child: Text('Une couleur plus intense indique plus de '
          '${measure == Measure.all ? 'personnes' : measure.many}. La liste donne les chiffres exacts.', style: small)),
      if (level == MapLevel.regions && outside > 0) ...[
        const SizedBox(height: 4),
        Text('${grouped(outside)} ${outside > 1 ? 'personnes' : 'personne'} hors carte · Autre ville du Cameroun, '
            'région inconnue.', style: small),
      ],
      const SizedBox(height: 4),
      Text('Régions Natural Earth (domaine public) · Communes © les contributeurs d’OpenStreetMap (ODbL), '
          'via geoBoundaries.', style: small),
    ]);
  }
}

class _CityTable extends StatelessWidget {
  const _CityTable({required this.view, required this.level, this.regions});
  final ConnectionZonesView view;
  final MapLevel level;
  /// By region: the ten regions, the busiest first.
  final List<ZoneCount>? regions;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final muted = text.bodyMedium?.copyWith(color: AdminColors.mute);
    final byRegion = regions == null ? null : ([...regions!]
      ..sort((a, b) => b.count.people != a.count.people ? b.count.people.compareTo(a.count.people) : a.label.compareTo(b.label)));
    final rows = <(String, ConnectionCount)>[
      if (byRegion != null) for (final r in byRegion) (r.label, r.count) else for (final c in view.cities) (c.label, c.count),
      if (view.elsewhere.people > 0)
        (byRegion != null ? 'Autre ville (région non connue)' : 'Ailleurs au Cameroun', view.elsewhere),
      if (view.unknown.people > 0) ('Ville non connue', view.unknown),
    ];
    return LayoutBuilder(builder: (context, box) {
      // Three columns of figures when they fit beside a name; on a narrow screen each town takes two lines, its name then
      // its three points with their numbers, in the order of the legend.
      final stacked = box.maxWidth < 440;
      const column = 112.0;
      final body = text.bodyLarge;
      final heading = text.labelLarge;
      Widget head(Color color, String label) => SizedBox(width: column, child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            _Dot(color, size: 8), const SizedBox(width: 6),
            Flexible(child: Text(label, style: heading, softWrap: false, overflow: TextOverflow.fade))]));
      Widget figure(int n) => SizedBox(width: column, child: Text(grouped(n), textAlign: TextAlign.end, style: body));
      Widget line(String label, ConnectionCount count) => Semantics(container: true, label: '$label : ${countWords(count)}',
          child: ExcludeSemantics(child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 11),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: AdminColors.line))),
            child: stacked
                ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(label, style: body?.copyWith(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Wrap(spacing: 20, runSpacing: 4, children: [
                      for (final (i, (color, _)) in _kinds.indexed) Row(mainAxisSize: MainAxisSize.min, children: [
                        _Dot(color, size: 8), const SizedBox(width: 6), Text(grouped(_numbers(count)[i]), style: body)]),
                    ]),
                  ])
                : Row(children: [
                    Expanded(child: Text(label, style: body)),
                    for (final n in _numbers(count)) figure(n),
                  ]),
          )));
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(header: true, child: Text(level == MapLevel.regions ? 'Par région' : 'Par ville', style: text.titleLarge)),
        const SizedBox(height: 6),
        if (rows.isEmpty)
        Text('Aucun compte. Ville transmise à l’ouverture de l’app ou au départ d’une course.', style: muted)
        else ...[
          if (stacked)
            Padding(padding: const EdgeInsets.only(bottom: 8), child: _Legend(style: text.bodyMedium))
          else
            ExcludeSemantics(child: Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Expanded(child: Align(alignment: Alignment.bottomLeft, child: Text(level == MapLevel.regions ? 'Région' : 'Ville',
                  style: heading))),
              for (final (color, label) in _kinds) head(color, label),
            ]))),
          for (final (label, count) in rows) line(label, count),
        ],
      ]);
    });
  }
}

/// Blue, green and pink, with their words, in the fixed order.
class _Legend extends StatelessWidget {
  const _Legend({required this.style});
  final TextStyle? style;
  @override
  Widget build(BuildContext context) => Wrap(spacing: 16, runSpacing: 4, children: [
        for (final (color, label) in _kinds)
          Row(mainAxisSize: MainAxisSize.min, children: [_Dot(color), const SizedBox(width: 6), Flexible(child: Text(label, style: style))]),
      ]);
}
