import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'admin_theme.dart';
import 'agent_session.dart';
import 'models.dart';
import 'statistics_page.dart' show grouped;

/// The two colours of the founder's words (7 December 2026): « bleu pour les chauffeurs et vert pour les passagers ».
/// Both dark enough for white figures inside (above 4.5:1) and apart for the most common colour blindness; the exact
/// numbers are also in the list.
const driverBlue = Color(0xFF1F5FD6);
const passengerGreen = AdminColors.green;

/// « Connexions par ville » (founder, 7 December 2026): « juste la localisation (la ville) en schéma sur une carte du
/// cameroun de ceux qui se connecte et quels comptes ils ont créé [...] un truc simple ». Read once when the page opens
/// (each reading is in the journal), drawn on an outline of Cameroon made here (no map service, nothing sent elsewhere),
/// and listed beside it.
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
          IconButton(tooltip: 'Actualiser', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
        ]),
        const SizedBox(height: 2),
        Text('Où se connectent les chauffeurs et les passagers, sur les 30 derniers jours. Des nombres seulement : aucun nom, '
            'aucun compte. Chaque consultation de cette page est inscrite au journal.', style: muted),
        const SizedBox(height: 6),
        SizedBox(height: 2, child: _loading ? const LinearProgressIndicator(minHeight: 2) : null),
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Row(children: [
          Expanded(child: Semantics(liveRegion: true, child: Text(_message!))),
          TextButton(onPressed: _loading ? null : _load, child: const Text('Réessayer')),
        ])),
        if (view != null) ...[
          const SizedBox(height: 14),
          _Totals(view: view),
          const SizedBox(height: 24),
          LayoutBuilder(builder: (context, box) {
            final map = _CameroonMap(cities: view.cities);
            final list = _CityTable(view: view);
            if (box.maxWidth < 860) return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [map, const SizedBox(height: 24), list]);
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 420, child: map),
              const SizedBox(width: 32),
              Expanded(child: Align(alignment: Alignment.topLeft, child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560), child: list))),
            ]);
          }),
          const SizedBox(height: 24),
          Semantics(header: true, child: Text('Ce que disent ces chiffres', style: text.titleMedium)),
          const SizedBox(height: 6),
          for (final line in const [
            'Une personne compte si son compte est ouvert et qu’elle l’a utilisé dans les 30 derniers jours.',
            'Chauffeur : son dossier chauffeur est accepté. Passager : tous les autres comptes.',
            'Ville : celle où son téléphone a ouvert l’app ; si elle a refusé la position, le départ de sa course. Le téléphone '
                'n’envoie que le nom de la ville, jamais le point exact.',
            'La ville d’une personne est effacée 30 jours après, ou tout de suite si le compte est fermé. Seuls des comptes par '
                'jour, par ville et par type de compte, sans aucun lien avec une personne, sont gardés pour toujours.',
          ]) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('· $line', style: muted)),
          Text('Chiffres calculés le ${_moment(view.generatedAt)}.', style: muted),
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

/// « 1 chauffeur et 3 passagers », for the screen readers.
String countWords(ConnectionCount c) =>
    '${grouped(c.drivers)} ${c.drivers > 1 ? 'chauffeurs' : 'chauffeur'} et ${grouped(c.passengers)} '
    '${c.passengers > 1 ? 'passagers' : 'passager'}';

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
          Text(grouped(value), style: text.headlineMedium?.copyWith(fontWeight: FontWeight.w700, color: color ?? AdminColors.ink)),
        ])));
    return Wrap(spacing: 36, runSpacing: 14, children: [
      figure(driverBlue, 'Chauffeurs', view.total.drivers),
      figure(passengerGreen, 'Passagers', view.total.passengers),
      if (view.unknown.people > 0) figure(null, 'Dont ville non connue', view.unknown.people),
    ]);
  }
}

/// Cameroon simplified (degrees: latitude, longitude), clockwise from Campo on the coast. A sketch, not a survey map:
/// good to place a town, nothing more.
const cameroonOutline = <(double, double)>[
  (2.17, 9.80), (2.60, 9.82), (2.95, 9.90), (3.30, 9.95), (3.60, 9.70), (3.85, 9.60), (3.95, 9.45), (4.02, 9.20),
  (4.10, 8.95), (4.45, 8.85), (4.55, 8.55), (4.75, 8.55), (5.00, 8.85), (5.40, 8.85), (5.80, 9.00), (6.10, 9.40),
  (6.45, 9.70), (6.55, 10.20), (6.95, 10.55), (6.90, 11.05), (7.10, 11.15), (7.40, 11.70), (7.95, 11.85), (8.40, 12.20),
  (8.70, 12.45), (9.00, 12.85), (9.60, 12.85), (10.00, 13.25), (10.60, 13.55), (11.00, 13.95), (11.50, 14.20),
  (11.95, 14.60), (12.40, 14.20), (12.80, 14.15), (13.08, 14.45), (12.75, 14.85), (12.30, 14.90), (12.05, 15.05),
  (11.50, 15.10), (10.95, 15.05), (10.50, 15.25), (10.00, 15.65), (9.95, 15.20), (9.95, 14.50), (9.60, 13.95),
  (8.95, 14.30), (8.45, 14.95), (8.00, 15.40), (7.55, 15.55), (7.10, 15.30), (6.60, 15.00), (6.00, 14.80), (5.30, 14.65),
  (4.75, 14.70), (4.30, 15.10), (3.60, 15.05), (3.00, 15.70), (2.55, 16.10), (2.10, 16.15), (1.70, 16.05), (1.85, 15.60),
  (2.10, 15.20), (2.20, 14.60), (2.15, 13.80), (2.25, 13.25), (2.20, 12.50), (2.25, 11.80), (2.20, 11.35), (2.15, 10.50),
];
const _south = 1.6, _north = 13.2, _west = 8.4, _east = 16.3;

class _CameroonMap extends StatelessWidget {
  const _CameroonMap({required this.cities});
  final List<CityConnections> cities;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final spoken = cities.take(12).map((c) => '${c.label}, ${countWords(c.count)}').join(' ; ');
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Semantics(header: true, child: Text('Carte du Cameroun', style: text.titleLarge)),
      const SizedBox(height: 6),
      Wrap(spacing: 16, runSpacing: 4, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [const _Dot(driverBlue), const SizedBox(width: 6), Flexible(child: Text('Chauffeurs', style: text.bodyMedium))]),
        Row(mainAxisSize: MainAxisSize.min, children: [const _Dot(passengerGreen), const SizedBox(width: 6), Flexible(child: Text('Passagers', style: text.bodyMedium))]),
      ]),
      const SizedBox(height: 10),
      Semantics(
        label: cities.isEmpty ? 'Carte du Cameroun : aucune ville pour l’instant.' : 'Carte du Cameroun : $spoken.',
        child: ExcludeSemantics(child: LayoutBuilder(builder: (context, box) {
          final w = math.min(box.maxWidth, 420.0);
          final h = w * (_north - _south) / (_east - _west);
          return SizedBox(width: w, height: h, child: CustomPaint(painter: CameroonPainter(cities, Directionality.of(context),
              text.labelSmall ?? const TextStyle())));
        })),
      ),
      const SizedBox(height: 6),
      Text('Schéma : chaque ville à sa place, le nord en haut. Les nombres exacts sont dans la liste.',
          style: text.bodySmall?.copyWith(color: AdminColors.mute)),
    ]);
  }
}

/// The outline, then each town: a blue point for its drivers and a green one for its passengers, side by side on its
/// place, their numbers inside; the busiest drawn first, so that a small town near a large one stays on top. A town's
/// name goes below its points, else above, right or left: only where it covers no other name nor point (the list has
/// them all). The busiest choose first.
class CameroonPainter extends CustomPainter {
  CameroonPainter(this.cities, this.direction, this.base);
  final List<CityConnections> cities;
  final TextDirection direction;
  final TextStyle base;

  Offset _at(Size size, double lat, double lng) =>
      Offset((lng - _west) / (_east - _west) * size.width, (_north - lat) / (_north - _south) * size.height);

  TextPainter _text(String value, TextStyle style) =>
      TextPainter(text: TextSpan(text: value, style: style), textDirection: direction, maxLines: 1)..layout();

  @override
  void paint(Canvas canvas, Size size) {
    final land = Path()..addPolygon([for (final (lat, lng) in cameroonOutline) _at(size, lat, lng)], true);
    canvas.drawPath(land, Paint()..color = AdminColors.wash);
    canvas.drawPath(land, Paint()..color = const Color(0xFFBDBDBD)..style = PaintingStyle.stroke..strokeWidth = 1.2
      ..strokeJoin = StrokeJoin.round);
    if (cities.isEmpty) return;
    final busiest = cities.map((c) => math.max(c.count.drivers, c.count.passengers)).reduce(math.max);
    final scale = (size.width / 420).clamp(0.72, 1.0);
    final figures = base.copyWith(color: Colors.white, fontSize: 11 * scale, fontWeight: FontWeight.w700, height: 1);
    final names = base.copyWith(color: AdminColors.ink, fontSize: 11.5 * scale, fontWeight: FontWeight.w600, height: 1);
    // First every point, then the names that fit.
    final points = <(int, Rect)>[];
    final places = <(Offset, Rect)>[]; // the town's place and the box around its points
    for (final (index, city) in cities.indexed) {
      final at = _at(size, city.lat, city.lng);
      final drawn = [
        for (final (color, n) in [(driverBlue, city.count.drivers), (passengerGreen, city.count.passengers)])
          if (n > 0) () {
            final label = _text(grouped(n), figures);
            return (color, label, math.max((5 + 9 * math.sqrt(n / busiest)) * scale, label.width / 2 + 3));
          }(),
      ];
      var around = Rect.fromCircle(center: at, radius: 1);
      for (final (i, (color, label, r)) in drawn.indexed) {
        // Two points touch on the town's place; one alone sits on it.
        final centre = drawn.length == 1 ? at : Offset(i == 0 ? at.dx - r : at.dx + r, at.dy);
        canvas.drawCircle(centre, r + 1.2, Paint()..color = Colors.white);
        canvas.drawCircle(centre, r, Paint()..color = color);
        label.paint(canvas, centre - Offset(label.width / 2, label.height / 2));
        points.add((index, Rect.fromCircle(center: centre, radius: r)));
        around = around.expandToInclude(Rect.fromCircle(center: centre, radius: r));
      }
      places.add((at, around));
    }
    final taken = <Rect>[];
    for (final (index, city) in cities.indexed) {
      final (at, around) = places[index];
      final name = _text(city.label, names);
      final (w, h) = (name.width, name.height);
      for (final box in [
        Rect.fromLTWH(at.dx - w / 2, around.bottom + 3, w, h),
        Rect.fromLTWH(at.dx - w / 2, around.top - 3 - h, w, h),
        Rect.fromLTWH(around.right + 4, at.dy - h / 2, w, h),
        Rect.fromLTWH(around.left - 4 - w, at.dy - h / 2, w, h),
      ]) {
        final inside = box.left >= 0 && box.right <= size.width && box.top >= 0 && box.bottom <= size.height;
        final covers = taken.any((t) => t.overlaps(box.inflate(2)))
            || points.any((p) => p.$1 != index && p.$2.overlaps(box.inflate(1)));
        if (!inside || covers) continue;
        // A white halo keeps the name readable over the outline.
        final halo = _text(city.label, names.copyWith(foreground: Paint()..style = PaintingStyle.stroke..strokeWidth = 3
          ..color = Colors.white..strokeJoin = StrokeJoin.round, color: null));
        halo.paint(canvas, box.topLeft);
        name.paint(canvas, box.topLeft);
        taken.add(box);
        break;
      }
    }
  }

  @override
  bool shouldRepaint(CameroonPainter old) => old.cities != cities || old.base != base;
}

class _CityTable extends StatelessWidget {
  const _CityTable({required this.view});
  final ConnectionZonesView view;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final muted = text.bodyMedium?.copyWith(color: AdminColors.mute);
    final rows = <(String, ConnectionCount)>[
      for (final c in view.cities) (c.label, c.count),
      if (view.elsewhere.people > 0) ('Ailleurs au Cameroun', view.elsewhere),
      if (view.unknown.people > 0) ('Ville non connue', view.unknown),
    ];
    return LayoutBuilder(builder: (context, box) {
      // Two columns of figures that always fit, the town's name taking the rest (it may go to a second line).
      final small = box.maxWidth < 340;
      final column = small ? 80.0 : 100.0;
      final body = small ? text.bodyMedium : text.bodyLarge;
      final heading = small ? text.labelMedium : text.labelLarge;
      // On a narrow screen the point goes above its word, which then keeps the whole column.
      Widget head(Color color, String label) => SizedBox(width: column, child: small
          ? Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              _Dot(color, size: 8), const SizedBox(height: 4), Text(label, style: heading, softWrap: false, overflow: TextOverflow.fade)])
          : Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              _Dot(color, size: 8), const SizedBox(width: 6),
              Flexible(child: Text(label, style: heading, softWrap: false, overflow: TextOverflow.fade))]));
      Widget figure(int n) => SizedBox(width: column, child: Text(grouped(n), textAlign: TextAlign.end, style: body));
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(header: true, child: Text('Par ville', style: text.titleLarge)),
        const SizedBox(height: 6),
        if (rows.isEmpty)
          Text('Personne pour l’instant : le téléphone envoie sa ville à l’ouverture de l’app, ou au départ d’une course.', style: muted)
        else ...[
          ExcludeSemantics(child: Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(child: Align(alignment: Alignment.bottomLeft, child: Text('Ville', style: heading))),
            head(driverBlue, 'Chauffeurs'),
            head(passengerGreen, 'Passagers'),
          ]))),
          for (final (label, count) in rows) Semantics(container: true, label: '$label : ${countWords(count)}', child: ExcludeSemantics(
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 11),
              decoration: const BoxDecoration(border: Border(top: BorderSide(color: AdminColors.line))),
              child: Row(children: [
                Expanded(child: Text(label, style: body)),
                figure(count.drivers),
                figure(count.passengers),
              ]),
            ),
          )),
        ],
      ]);
    });
  }
}
