import 'package:flutter/material.dart';

import 'admin_theme.dart';
import 'agent_session.dart';
import 'models.dart';
import 'pages.dart' show ReviewPage;
import 'review_reasons.dart';
import 'tasks.dart';

/// An expired paper of the car an approved driver works with (K99): no account, no plate, no telephone.
class ExpiredCarPaper {
  const ExpiredCarPaper(this.documentId, this.applicationId, this.category, this.firstName, this.brand, this.model, this.color, this.year,
      this.code, this.document, this.validUntil, this.own);
  /// What the server returns at most.
  static const listed = 100;
  final String documentId, applicationId, category, code, document;
  final String? firstName, brand, model, color;
  final int? year;
  final DateTime validUntil;
  final bool own;

  String get car => [brand, model, color, if (year != null) '$year'].whereType<String>().join(' · ');
  String get name => documentNames[code] ?? document;
  /// Midnight in Douala after its last day.
  DateTime get since => DateTime.utc(validUntil.year, validUntil.month, validUntil.day, 23);

  static List<ExpiredCarPaper> parseList(Object? value) {
    if (value is! List || value.length > listed) throw const ResponseShapeError();
    final seen = <String>{};
    String? text(Object? v) => v == null ? null : v is String && v.length <= 300 ? v : throw const ResponseShapeError();
    return List.unmodifiable(value.map((item) {
      final m = exact(item, {'documentId', 'applicationId', 'category', 'firstName', 'brand', 'model', 'color', 'year', 'code', 'document',
        'validUntil', 'own'});
      final id = uuid(m['documentId']), code = m['code'], year = m['year'], document = text(m['document']), end = day(m['validUntil']);
      if (code is! String || !reasonPattern.hasMatch(code) || document == null || end == null || m['own'] is! bool ||
          !{'taxi', 'private'}.contains(m['category']) || (year != null && (year is! int || year < 1900 || year > 2100)) || !seen.add(id)) {
        throw const ResponseShapeError();
      }
      return ExpiredCarPaper(id, uuid(m['applicationId']), m['category'] as String, text(m['firstName']), text(m['brand']), text(m['model']),
          text(m['color']), year as int?, code, document, end, m['own'] as bool);
    }));
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

/// « Papiers expirés » (founder, 26 December 2026, K99: « Prévenir sans bloquer »): who drives with an expired paper of the
/// car. The driver is reminded by the server every week; nothing is blocked. The line goes when he sends the new one,
/// which then waits in « Pièces à examiner ».
class ExpiredPapersPage extends StatefulWidget {
  const ExpiredPapersPage({super.key, required this.session});
  final AgentSession session;
  @override
  State<ExpiredPapersPage> createState() => _ExpiredPapersPageState();
}

class _ExpiredPapersPageState extends State<ExpiredPapersPage> {
  List<ExpiredCarPaper>? _items;
  String? _error;
  bool _loading = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final items = await s.api.expiredCarPapers(s.client!, s.clientRef, s.admin!);
      if (mounted) setState(() => _items = items);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _error = messageFor(problem));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now(), items = _items, width = MediaQuery.sizeOf(context).width;
    final side = width > 900 ? (width - 840) / 2 : width < 600 ? 16.0 : 24.0;
    return Scaffold(
      appBar: AppBar(title: const Text('Papiers expirés'), actions: [
        IconButton(tooltip: 'Actualiser', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
      ]),
      body: ListView(padding: EdgeInsets.fromLTRB(side, 16, side, 32), children: [
        AdminPanel(children: [
          AdminHeading(items != null && items.isEmpty ? 'Aucun papier de voiture expiré.' : 'Papiers de voiture expirés',
              icon: Icons.event_busy_outlined,
              count: items == null || items.isEmpty ? null : items.length == ExpiredCarPaper.listed ? '${items.length} +' : '${items.length}',
              subtitle: 'Le chauffeur reçoit un rappel chaque semaine. Ses courses ne sont pas bloquées.'),
        ]),
        const SizedBox(height: 12),
        if (_error != null) Semantics(liveRegion: true, child: AdminNotice(_error!, urgent: true)),
        if (items == null && _error == null) const LoadingRows(),
        for (final (i, item) in [...?items].indexed) ...[
          if (i > 0) const Divider(indent: 40),
          TaskRow(
            icon: item.category == 'taxi' ? Icons.local_taxi_outlined : Icons.directions_car_outlined,
            title: '${item.name} · ${item.own ? 'ta voiture' : item.firstName ?? 'Chauffeur'}',
            detail: ['valable jusqu’au ${_two(item.validUntil.day)}/${_two(item.validUntil.month)}/${item.validUntil.year}',
              if (item.car.isNotEmpty) item.car].join(' · '),
            actionLabel: 'Voir le dossier',
            pill: waitedShort(item.since, now),
            urgency: Urgency.soon,
            onTap: () async {
              await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ReviewPage(session: s, applicationId: item.applicationId)));
              if (mounted) await _load();
            },
          ),
        ],
      ]),
    );
  }
}
