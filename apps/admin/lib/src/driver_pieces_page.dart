import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'agent_session.dart';
import 'admin_api.dart';
import 'admin_theme.dart';
import 'driver_withdrawals.dart';
import 'end_date.dart';
import 'models.dart';
import 'pages.dart' show ReviewPage;
import 'review_reasons.dart';
import 'tasks.dart';

/// « Pièces à examiner » (founder, 16 December 2026, K58): what drivers already approved sent afterwards. He keeps driving
/// meanwhile; an examiner (ADMISSION) accepts each piece or asks for a correction with a reason. Nobody decides his own,
/// except the founder. Each image read and each decision is written to the journal by the server.
class DriverPiecesQueuePage extends StatefulWidget {
  const DriverPiecesQueuePage({super.key, required this.session});
  final AgentSession session;
  @override
  State<DriverPiecesQueuePage> createState() => _DriverPiecesQueuePageState();
}

IconData _icon(DriverPieceItem item) => item.isPhoto ? Icons.directions_car_outlined : Icons.badge_outlined;

class _DriverPiecesQueuePageState extends State<DriverPiecesQueuePage> {
  List<DriverPieceItem>? _items;
  String? _next, _error;
  bool _loading = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool more = false}) async {
    setState(() { _loading = true; _error = null; });
    try {
      final (items, next) = await s.api.driverPieces(s.client!, s.clientRef, s.admin!, after: more ? _next : null);
      if (!mounted) return;
      setState(() {
        final known = {if (more) for (final item in _items!) item.pieceId};
        _items = [if (more) ..._items!, for (final item in items) if (!known.contains(item.pieceId)) item];
        _next = next;
      });
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _error = messageFor(problem));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now(), items = _items;
    final width = MediaQuery.sizeOf(context).width;
    final side = width > 900 ? (width - 840) / 2 : width < 600 ? 16.0 : 24.0;
    return Scaffold(
      appBar: AppBar(title: const Text('Pièces à examiner'), actions: [
        IconButton(tooltip: 'Actualiser', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
      ]),
      body: ListView(padding: EdgeInsets.fromLTRB(side, 16, side, 32), children: [
        AdminPanel(children: [
          AdminHeading(items != null && items.isEmpty ? 'Aucune pièce en attente.' : 'Pièces reçues',
              icon: Icons.badge_outlined, count: items == null || items.isEmpty ? null : '${items.length}',
              subtitle: 'Chauffeurs approuvés, toujours en circulation.'
                  '${s.canManageGrants ? '' : ' Tes propres pièces sont exclues.'}'),
        ]),
        const SizedBox(height: 12),
        if (_error != null) Semantics(liveRegion: true, child: AdminNotice(_error!, urgent: true)),
        if (items == null && _error == null) const LoadingRows(),
        for (final (i, item) in [...?items].indexed) ...[
          if (i > 0) const Divider(indent: 40),
          TaskRow(
            icon: _icon(item),
            title: '${item.name} · ${item.own ? 'ta propre pièce' : item.firstName ?? 'Chauffeur'}',
            detail: [item.category == 'taxi' ? 'Taxi' : 'Voiture personnelle',
              if (item.expired) 'envoyée ${waited(item.sentAt, now)}', if (item.car.isNotEmpty) item.car].join(' · '),
            actionLabel: 'Voir',
            pill: item.expired ? 'Expirée' : waitedShort(item.sentAt, now),
            urgency: item.expired ? Urgency.soon : byAge(item.sentAt, now),
            onTap: () async {
              await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DriverPieceReviewPage(session: s, item: item)));
              if (mounted) await _load();
            },
          ),
        ],
        if (_next != null) Padding(padding: const EdgeInsets.only(top: 12), child: OutlinedButton.icon(
            key: const Key('pieces-next'), onPressed: _loading ? null : () => _load(more: true),
            icon: const Icon(Icons.expand_more), label: const Text('Voir les 50 suivantes'))),
      ]),
    );
  }
}

class DriverPieceReviewPage extends StatefulWidget {
  const DriverPieceReviewPage({super.key, required this.session, required this.item});
  final AgentSession session;
  final DriverPieceItem item;
  @override
  State<DriverPieceReviewPage> createState() => _DriverPieceReviewPageState();
}

class _DriverPieceReviewPageState extends State<DriverPieceReviewPage> {
  Uint8List? _image;
  late String _action = item.expired ? 'request_correction' : 'accept';
  late String _reason = defaultItemReason(_kind, item.code, expired: item.expired);
  final _read = EndDateEntry();
  String? _error, _key, _keyFor;
  bool _busy = false, _reading = false;
  AgentSession get s => widget.session;
  DriverPieceItem get item => widget.item;
  ItemKind get _kind => item.isPhoto ? ItemKind.photo
      : item.asksEndDate ? ItemKind.personDocument : ItemKind.vehicleDocument;

  /// Loaded only on request: each read is written to the journal.
  Future<void> _show() async {
    setState(() { _reading = true; _error = null; });
    try {
      final bytes = await s.api.image(s.client!, s.clientRef, s.admin!, photo: item.isPhoto, id: item.fileId);
      if (mounted) setState(() => _image = bytes);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _error = messageFor(problem));
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  /// The whole screen, to read a number or a date.
  void _enlarge() => Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => Scaffold(
      appBar: AppBar(title: Text(item.name)),
      body: InteractiveViewer(maxScale: 6, child: Center(child: Image.memory(_image!, fit: BoxFit.contain))))));

  Future<void> _decide() async {
    final reason = _action == 'accept' ? null : _reason;
    final read = _action == 'accept' && item.asksEndDate ? _read.wire : null;
    // The same decision as the last attempt keeps its key: a lost answer is never applied twice.
    final what = '$_action/$reason/$read';
    if (what != _keyFor) { _keyFor = what; _key = randomKey(); }
    setState(() { _busy = true; _error = null; });
    try {
      await s.api.decideDriverPiece(s.client!, s.clientRef, s.admin!, _key!, item, _action, reason, endDate: read);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_action == 'accept'
          ? 'Pièce acceptée.' : 'Correction demandée : le chauffeur lit le motif dans « Mes pièces ».')));
      Navigator.of(context).pop();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _error = _message(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _message(Object problem) => switch (problem is ApiProblem ? problem.code : null) {
    'ALREADY_DECIDED' || 'VERSION_CONFLICT' => 'Cette pièce a déjà reçu une décision, ou le chauffeur en a envoyé une autre. Reviens à la '
        'liste et actualise-la.',
    'NOT_APPROVED' => 'Ce chauffeur n’est plus approuvé : rien à décider.',
    'RESOURCE_NOT_FOUND' => 'Cette pièce n’existe plus ou son compte est fermé : rien à décider.',
    'CONFLICT_OF_INTEREST' => 'Tu ne peux pas décider de tes propres pièces.',
    _ => messageFor(problem),
  };

  Future<void> _withdraw() async {
    final asked = await askWithdrawal(context, s, item.applicationId);
    if (asked == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Demande envoyée au chef examinateur et aux administrateurs.')));
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, image = _image, until = item.validUntil;
    final width = MediaQuery.sizeOf(context).width;
    final side = width > 900 ? (width - 840) / 2 : width < 600 ? 16.0 : 24.0;
    return Scaffold(
      appBar: AppBar(title: const Text('Pièce d’un chauffeur')),
      body: ListView(padding: EdgeInsets.fromLTRB(side, 20, side, 32), children: [
        AdminHeading(item.name, icon: _icon(item), subtitle: item.document),
        const SizedBox(height: 8),
        Text([item.own ? 'Ta propre pièce' : item.firstName ?? 'Chauffeur', if (item.car.isNotEmpty) item.car].join(' · '),
            style: text.titleMedium),
        if (!item.isPhoto) Text(until == null ? 'Aucune date de fin saisie par le chauffeur.'
            : '${item.expired ? 'Expirée depuis le' : 'Valable jusqu’au'} ${frenchDay(until)}, d’après le chauffeur : compare avec la pièce.'),
        const SizedBox(height: 12),
        AdminActions(children: [
          OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => ReviewPage(session: s, applicationId: item.applicationId))),
              icon: const Icon(Icons.folder_open_outlined), label: const Text('Voir son dossier')),
          if (image == null)
            FilledButton.tonalIcon(onPressed: _reading ? null : _show, icon: const Icon(Icons.visibility_outlined),
                label: Text(_reading ? 'Lecture…' : 'Afficher la pièce (lecture tracée)')),
        ]),
        if (image != null) ...[
          const SizedBox(height: 8),
          ConstrainedBox(constraints: const BoxConstraints(maxHeight: 420), child: GestureDetector(onTap: _enlarge,
              child: Image.memory(image, fit: BoxFit.contain, semanticLabel: item.name))),
          FilledButton.tonalIcon(onPressed: _enlarge, icon: const Icon(Icons.zoom_in), label: const Text('Agrandir')),
        ],
        const Divider(height: 32),
        const AdminHeading('Décision', icon: Icons.fact_check_outlined),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 4, children: [
          ChoiceChip(label: const Text('Accepter'), selected: _action == 'accept',
              onSelected: item.expired && !item.asksEndDate ? null : (_) => setState(() => _action = 'accept')),
          ChoiceChip(label: const Text('Demander une correction'), selected: _action == 'request_correction',
              onSelected: (_) => setState(() => _action = 'request_correction')),
        ]),
        // Read on the image: the field comes with it.
        if (_action == 'accept' && item.asksEndDate && image != null)
          EndDateField(entry: _read, driver: until, onChanged: () => setState(() {})),
        if (_action == 'request_correction') ...[
          const SizedBox(height: 8),
          const Text('Motif, lu par le chauffeur :'),
          RadioGroup<String>(
            groupValue: _reason,
            onChanged: (value) => setState(() => _reason = value ?? _reason),
            child: Column(children: [
              for (final option in itemOptions(_kind, item.code, category: item.category))
                RadioListTile<String>(contentPadding: EdgeInsets.zero, value: option.code, title: Text(option.label.replaceAll(' (refus)', ''))),
            ]),
          ),
          if (reasonCatalog[_reason]?.definitive ?? false) ...[
            const AdminNotice('Une correction ne suspend pas le chauffeur. Pour l’arrêter, demande le retrait du chauffeur.'),
            Align(alignment: Alignment.centerLeft, child: OutlinedButton.icon(key: const Key('piece-ask-withdrawal'),
                onPressed: item.own ? null : _withdraw, icon: const Icon(Icons.person_off_outlined), label: const Text('Demander le retrait du chauffeur'))),
          ],
        ],
        const SizedBox(height: 12),
        Text('Le chauffeur continue de rouler. Si son identité ou son permis accepté a expiré, il reprend après validation '
            'du nouveau document. Décision, date et motif sont journalisés.', style: text.bodySmall),
        const SizedBox(height: 12),
        FilledButton(onPressed: _busy || (_action == 'accept' && (image == null || item.asksEndDate && _read.wire == null)) ? null : _decide,
            child: const Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.check_circle_outline), SizedBox(width: 8), Flexible(child: Text('Enregistrer la décision')),
            ])),
        if (_action == 'accept' && image == null)
          Padding(padding: const EdgeInsets.only(top: 6), child: Text('Affiche d’abord la pièce pour pouvoir l’accepter.', style: text.bodySmall))
        else if (_action == 'accept' && item.asksEndDate && _read.wire == null)
          Padding(padding: const EdgeInsets.only(top: 6), child: Text('Écris la date de fin lue sur la pièce, ou coche « Aucune date de fin ».',
              style: text.bodySmall)),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Semantics(liveRegion: true, child: Text(_error!))),
      ]),
    );
  }
}
