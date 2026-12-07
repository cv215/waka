import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'admin_theme.dart';
import 'agent_session.dart';
import 'models.dart';
import 'statistics_page.dart' show grouped;

/// « Connexions par zone » (founder, 7 December 2026): « le nombre de personnes par zone, et quelles proportions sont
/// actives et qui sont chauffeurs ». Counts only, read once when the page opens (each reading is in the journal), drawn
/// as squares on a plain grid and listed below, the busiest first.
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
  int _shown = 50;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() { _loading = true; _message = null; });
    try {
      final view = await s.api.connectionZones(s.client!, s.clientRef, s.admin!);
      if (mounted) setState(() { _view = view; _shown = 50; });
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
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final side = narrow ? 16.0 : 24.0;
    final view = _view;
    final muted = text.bodyMedium?.copyWith(color: AdminColors.mute);
    return ListView(
      padding: EdgeInsets.fromLTRB(side, narrow ? 12 : 28, side, 32),
      children: [
        Row(children: [
          Expanded(child: Semantics(header: true, child: Text('Connexions par zone', style: text.headlineSmall))),
          IconButton(tooltip: 'Actualiser', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
        ]),
        const SizedBox(height: 2),
        Text('Combien de personnes se connectent, et où, sur les 30 derniers jours. Des nombres seulement : aucun nom, aucun '
            'compte. Chaque consultation de cette page est inscrite au journal.', style: muted),
        const SizedBox(height: 6),
        SizedBox(height: 2, child: _loading ? const LinearProgressIndicator(minHeight: 2) : null),
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Row(children: [
          Expanded(child: Semantics(liveRegion: true, child: Text(_message!))),
          TextButton(onPressed: _loading ? null : _load, child: const Text('Réessayer')),
        ])),
        if (view != null) ...[
          const SizedBox(height: 12),
          _Totals(view: view),
          const SizedBox(height: 20),
          if (view.zones.isEmpty)
            Text('Aucune zone de 5 personnes ou plus pour l’instant : les téléphones envoient leur zone à l’ouverture de l’app, '
                'ou au départ d’une course.', style: muted)
          else ...[
            Semantics(header: true, child: Text('Carte des zones', style: text.titleLarge)),
            const SizedBox(height: 6),
            Text('Chaque carré est une zone d’environ 1 km, le nord en haut ; plus il est foncé, plus il y a de monde. Seules les '
                'zones de 5 personnes ou plus y figurent.', style: muted),
            const SizedBox(height: 10),
            _ZoneMap(zones: view.zones),
            const SizedBox(height: 20),
            Semantics(header: true, child: Text('Toutes les zones', style: text.titleLarge)),
            const SizedBox(height: 6),
            _ZoneTable(zones: view.zones.take(_shown).toList()),
            if (view.zones.length > _shown) Padding(padding: const EdgeInsets.only(top: 8), child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: () => setState(() => _shown += 200),
                  child: Text('Afficher plus (${grouped(view.zones.length - _shown)} autres zones)')),
            )),
          ],
          const SizedBox(height: 20),
          Semantics(header: true, child: Text('Ce que disent ces chiffres', style: text.titleMedium)),
          const SizedBox(height: 6),
          for (final line in const [
            'Connecté : un compte ouvert, utilisé dans les 30 derniers jours.',
            'Zone : celle où son téléphone a ouvert l’app ; s’il a refusé la position, le départ de sa dernière course. Une '
                'zone sert 30 jours, puis elle est effacée ; elle l’est tout de suite si le compte est fermé.',
            'Actif : au moins un trajet dans les 30 derniers jours (course en ville terminée, comme client ou chauffeur, place '
                'de voyage embarquée, voyage conduit).',
            'Chauffeur : son dossier est accepté.',
            'Une zone de moins de 5 personnes n’est ni listée ni dessinée : ces personnes, et celles sans zone, forment « Autres '
                'zones », sans lieu. Si elles sont moins de 5 en tout, c’est « moins de 5 », sans part, et le total les laisse de '
                'côté, pour que personne ne soit reconnaissable.',
            'Les parts sont calculées exactement, puis arrondies une seule fois au pour cent le plus proche.',
          ]) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('· $line', style: muted)),
          Text('Chiffres calculés le ${_moment(view.generatedAt)}.', style: muted),
        ],
      ],
    );
  }
}

/// « 3,89° N · 11,51° E »: the square's south-west corner, its sides a hundredth of a degree.
String zoneLabel(ConnectionZone z) => '${_degrees(z.cellLat)}° N · ${_degrees(z.cellLng)}° E';
String _degrees(int hundredths) => '${hundredths ~/ 100},${(hundredths % 100).toString().padLeft(2, '0')}';

String _moment(DateTime at) {
  final d = at.toUtc().add(const Duration(hours: 1)); // Douala, no summer time
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)}/${d.year} à ${two(d.hour)} h ${two(d.minute)} (heure de Douala)';
}

String countText(ZoneCount c) => c.fewerThanFive ? 'moins de 5' : c.connected == null ? '0' : grouped(c.connected!);
String zoneCount(ConnectionZone z) => grouped(z.connected);
String shareText(int? percent) => percent == null ? '·' : '$percent %';

class _Totals extends StatelessWidget {
  const _Totals({required this.view});
  final ConnectionZonesView view;

  @override
  Widget build(BuildContext context) {
    final t = view.total, o = view.others;
    final tiles = [
      ('Connectés', countText(t), o.fewerThanFive ? 'sur 30 jours, sans les autres zones' : 'sur 30 jours, toutes zones'),
      ('Actifs', shareText(t.activePercent), 'des connectés ont voyagé'),
      ('Chauffeurs', shareText(t.driverPercent), 'des connectés'),
      ('Autres zones', countText(o), 'zones de moins de 5, ou sans zone'),
    ];
    return LayoutBuilder(builder: (context, box) {
      final columns = box.maxWidth >= 640 ? 4 : 2;
      return Column(children: [
        for (var row = 0; row < tiles.length; row += columns) Padding(
          padding: EdgeInsets.only(top: row == 0 ? 0 : 12),
          child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = row; i < row + columns; i++) ...[
              if (i > row) const SizedBox(width: 12),
              Expanded(child: i < tiles.length ? _Tile(label: tiles[i].$1, value: tiles[i].$2, foot: tiles[i].$3) : const SizedBox()),
            ],
          ])),
        ),
      ]);
    });
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.label, required this.value, required this.foot});
  final String label, value, foot;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Semantics(container: true, label: '$label : $value, $foot', child: ExcludeSemantics(child: Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: AdminColors.wash, borderRadius: AdminRadii.tile),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: text.labelLarge),
        const SizedBox(height: 6),
        Text(value, style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 2),
        Text(foot, style: text.bodySmall?.copyWith(color: AdminColors.mute)),
      ]),
    )));
  }
}

/// The squares on a plain grid (no map service, nothing sent elsewhere): the box around the zones listed, north up.
class _ZoneMap extends StatelessWidget {
  const _ZoneMap({required this.zones});
  final List<ConnectionZone> zones;

  @override
  Widget build(BuildContext context) {
    final lats = zones.map((z) => z.cellLat), lngs = zones.map((z) => z.cellLng);
    final south = lats.reduce(math.min), north = lats.reduce(math.max), west = lngs.reduce(math.min), east = lngs.reduce(math.max);
    final rows = north - south + 1, columns = east - west + 1;
    final busiest = zones.map((z) => z.connected).reduce(math.max);
    return Semantics(
      label: 'Carte de ${grouped(zones.length)} zones, de ${_degrees(south)}° à ${_degrees(north + 1)}° nord et de '
          '${_degrees(west)}° à ${_degrees(east + 1)}° est. Le détail est dans la liste.',
      child: ExcludeSemantics(child: LayoutBuilder(builder: (context, box) {
        final cell = math.max(2.0, math.min(28.0, math.min(box.maxWidth / columns, 360 / rows)));
        final width = math.min(box.maxWidth, cell * columns);
        return Container(
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(border: Border.all(color: AdminColors.line), borderRadius: AdminRadii.tile),
          padding: const EdgeInsets.all(8),
          child: SizedBox(width: width, height: cell * rows, child: CustomPaint(painter: _ZonePainter(
              zones, south: south, west: west, rows: rows, cell: width / columns, height: cell, busiest: busiest))),
        );
      })),
    );
  }
}

class _ZonePainter extends CustomPainter {
  _ZonePainter(this.zones, {required this.south, required this.west, required this.rows, required this.cell,
      required this.height, required this.busiest});
  final List<ConnectionZone> zones;
  final int south, west, rows, busiest;
  final double cell, height;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (final z in zones) {
      final x = (z.cellLng - west) * cell, y = (rows - 1 - (z.cellLat - south)) * height;
      paint.color = Color.lerp(const Color(0xFF9E9E9E), AdminColors.ink, busiest <= 5 ? 1 : (z.connected - 5) / (busiest - 5))!;
      final gap = cell >= 6 ? 1.0 : 0.0;
      canvas.drawRect(Rect.fromLTWH(x, y, math.max(1, cell - gap), math.max(1, height - gap)), paint);
    }
  }

  @override
  bool shouldRepaint(_ZonePainter old) => old.zones != zones || old.cell != cell || old.height != height;
}

class _ZoneTable extends StatelessWidget {
  const _ZoneTable({required this.zones});
  final List<ConnectionZone> zones;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return SingleChildScrollView(scrollDirection: Axis.horizontal, child: DataTable(
      headingTextStyle: text.labelLarge,
      columns: const [
        DataColumn(label: Text('Zone (coin sud-ouest)')),
        DataColumn(label: Text('Connectés'), numeric: true),
        DataColumn(label: Text('Actifs'), numeric: true),
        DataColumn(label: Text('Chauffeurs'), numeric: true),
      ],
      rows: [
        for (final z in zones) DataRow(cells: [
          DataCell(Text(zoneLabel(z))),
          DataCell(Text(zoneCount(z))),
          DataCell(Text(shareText(z.activePercent))),
          DataCell(Text(shareText(z.driverPercent))),
        ]),
      ],
    ));
  }
}
