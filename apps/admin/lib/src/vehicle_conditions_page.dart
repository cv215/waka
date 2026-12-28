import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'admin_api.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'models.dart';
import 'tasks.dart';

/// « États des voitures » (founder, 11 December 2026: « nous le validons ou pas dans l'administration selon sa
/// véracité »). Each approved driver classes his car on three levels; an examiner (ADMISSION) compares it with the photos
/// of the approved file and validates it or refuses it with a reason. Only the validated level is shown, to the client
/// of a ride: it changes nothing in prices, commissions or assignment.
class VehicleConditionsPage extends StatefulWidget {
  const VehicleConditionsPage({super.key, required this.session});
  final AgentSession session;
  @override
  State<VehicleConditionsPage> createState() => _VehicleConditionsPageState();
}

class _VehicleConditionsPageState extends State<VehicleConditionsPage> {
  List<VehicleConditionItem>? _items;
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
      final items = await s.api.vehicleConditions(s.client!, s.clientRef, s.admin!);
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
    final now = DateTime.now();
    final items = [...?_items]..sort((a, b) => a.declaredAt.compareTo(b.declaredAt));
    final width = MediaQuery.sizeOf(context).width;
    final side = width > 900 ? (width - 840) / 2 : width < 600 ? 16.0 : 24.0;
    return Scaffold(
      appBar: AppBar(title: const Text('États des voitures'), actions: [
        IconButton(tooltip: 'Actualiser', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
      ]),
      body: ListView(padding: EdgeInsets.fromLTRB(side, 16, side, 32), children: [
        AdminPanel(children: [
          AdminHeading(_items != null && items.isEmpty ? 'Aucun état de voiture en attente.' : 'Déclarations à examiner',
              icon: Icons.directions_car_outlined, count: _items == null || items.isEmpty ? null : '${items.length}',
              subtitle: 'La plus ancienne en tête. Ta propre voiture n’apparaît jamais ici.'),
        ]),
        const SizedBox(height: 12),
        if (_error != null) Semantics(liveRegion: true, child: AdminNotice(_error!, urgent: true)),
        for (final (i, item) in items.indexed) ...[
          if (i > 0) const Divider(indent: 40),
          TaskRow(
            icon: Icons.directions_car_outlined,
            title: '${vehicleConditionNames[item.level]} · ${item.firstName ?? 'Chauffeur'}',
            detail: '${item.car.isEmpty ? 'Voiture du dossier' : item.car} · déclaré ${waited(item.declaredAt, now)}'
                '${item.validatedLevel == null ? '' : ' · validé avant : ${vehicleConditionNames[item.validatedLevel]}'}',
            pill: waitedShort(item.declaredAt, now),
            urgency: byAge(item.declaredAt, now),
            onTap: () async {
              await Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => VehicleConditionReviewPage(session: s, item: item)));
              if (mounted) await _load();
            },
          ),
        ],
      ]),
    );
  }
}

class VehicleConditionReviewPage extends StatefulWidget {
  const VehicleConditionReviewPage({super.key, required this.session, required this.item});
  final AgentSession session;
  final VehicleConditionItem item;
  @override
  State<VehicleConditionReviewPage> createState() => _VehicleConditionReviewPageState();
}

class _VehicleConditionReviewPageState extends State<VehicleConditionReviewPage> {
  final _images = <String, Uint8List>{};
  String _action = 'validate';
  String? _reason, _error, _key, _keyFor;
  /// A photo was asked for and could not be shown.
  bool _busy = false, _unreadable = false;
  AgentSession get s => widget.session;
  VehicleConditionItem get item => widget.item;

  /// Loaded only on request: each read of a photo of the file is written to the audit journal.
  Future<void> _show(String fileId) async {
    setState(() => _error = null);
    try {
      final bytes = await s.api.image(s.client!, s.clientRef, s.admin!, photo: true, id: fileId);
      if (mounted) setState(() => _images[fileId] = bytes);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() { _error = messageFor(problem); _unreadable = true; });
    }
  }

  Future<void> _decide() async {
    final reason = _action == 'refuse' ? _reason : null;
    // The same decision as the last attempt keeps its key: a lost answer is never applied twice.
    final what = '$_action/$reason';
    if (what != _keyFor) { _keyFor = what; _key = randomKey(); }
    setState(() { _busy = true; _error = null; });
    try {
      await s.api.decideVehicleCondition(s.client!, s.clientRef, s.admin!, _key!, item.declarationId, _action, reason);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_action == 'validate'
          ? 'État validé : les clients de ce chauffeur le verront pendant la course.'
          : 'État refusé : le chauffeur lit le motif et peut choisir un autre niveau.')));
      Navigator.of(context).pop();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _error = _message(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _message(Object problem) => problem is ApiProblem && problem.code == 'ALREADY_DECIDED'
      ? 'Cet état a déjà reçu une décision, ou le chauffeur en a choisi un autre. Reviens à la liste et actualise-la.'
      : problem is ApiProblem && problem.code == 'RESOURCE_NOT_FOUND'
          ? 'Ce chauffeur n’est plus approuvé ou son compte est fermé : rien à décider.'
          : messageFor(problem);

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    // Clients see this level: it is never decided without one look at the car. Without a photo to show, only a refusal is
    // possible.
    final missing = _action == 'validate' && item.photos.isEmpty ? 'Sans photo, le niveau ne peut pas être validé.'
        : _images.isEmpty && item.photos.isNotEmpty && (_action == 'validate' || !_unreadable) ? 'Regarde d’abord les photos pour pouvoir décider.'
        : _action != 'validate' && _reason == null ? 'Choisis un motif : le chauffeur le lit.' : null;
    final ready = !_busy && missing == null;
    final width = MediaQuery.sizeOf(context).width;
    final side = width > 900 ? (width - 840) / 2 : width < 600 ? 16.0 : 24.0;
    return Scaffold(
      appBar: AppBar(title: const Text('État de la voiture')),
      body: ListView(padding: EdgeInsets.fromLTRB(side, 16, side, 32), children: [
        AdminHeading('Niveau déclaré : ${vehicleConditionNames[item.level]}',
            icon: Icons.directions_car_outlined, subtitle: vehicleConditionCriteria[item.level]!),
        const SizedBox(height: 8),
        Text([if (item.firstName != null) item.firstName!, if (item.car.isNotEmpty) item.car].join(' · '), style: text.titleMedium),
        if (item.validatedLevel != null) Text('Niveau validé jusqu’ici : ${vehicleConditionNames[item.validatedLevel]}'),
        const SizedBox(height: 16),
        const AdminPanel(children: [
          AdminHeading('Compare avec les photos du dossier approuvé :', icon: Icons.photo_library_outlined),
          Text('• Correct : propre, roule bien, quelques traces d’usure ;\n'
              '• Bon : carrosserie et intérieur soignés, pneus en bon état ;\n'
              '• Excellent : comme neuve, aucune trace, climatisation qui marche.'),
        ]),
        const SizedBox(height: 12),
        if (item.photos.isEmpty) const Text('Aucune photo dans le dossier : refuse avec le motif « Photos insuffisantes ».'),
        for (final (view, fileId) in item.photos) ...[
          const SizedBox(height: 8),
          Text(photoLabels[view] ?? view, style: text.labelLarge),
          if (_images[fileId] case final image?)
            ConstrainedBox(constraints: const BoxConstraints(maxHeight: 360), child: Image.memory(image, fit: BoxFit.contain))
          else
            Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: () => _show(fileId),
                icon: const Icon(Icons.photo_outlined), label: const Text('Voir la photo (lecture tracée)'))),
        ],
        const Divider(height: 32),
        const AdminHeading('Décision', icon: Icons.fact_check_outlined),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'validate', label: Text('Valider')),
            ButtonSegment(value: 'refuse', label: Text('Refuser')),
          ],
          selected: {_action},
          onSelectionChanged: (value) => setState(() => _action = value.first),
        ),
        if (_action == 'refuse') ...[
          const SizedBox(height: 8),
          const Text('Motif, lu par le chauffeur :'),
          RadioGroup<String>(
            groupValue: _reason,
            onChanged: (value) => setState(() => _reason = value),
            child: Column(children: [
              for (final entry in vehicleConditionReasons.entries)
                RadioListTile<String>(contentPadding: EdgeInsets.zero, value: entry.key, title: Text(entry.value)),
            ]),
          ),
        ],
        const SizedBox(height: 12),
        Text('Seul le niveau validé est montré aux clients. Il ne change ni les prix, ni les commissions, ni l’attribution des '
            'courses. Ta décision, sa date et son motif restent au journal.', style: text.bodySmall),
        const SizedBox(height: 12),
        FilledButton(onPressed: ready ? _decide : null, child: const Text('Enregistrer la décision')),
        if (missing != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(missing, style: text.bodySmall)),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Semantics(liveRegion: true, child: Text(_error!))),
      ]),
    );
  }
}
