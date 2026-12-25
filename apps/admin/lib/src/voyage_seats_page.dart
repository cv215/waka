import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'admin_api.dart';
import 'agent_session.dart';
import 'models.dart';
import 'tasks.dart';

/// « Places des voyages » (founder, 11 December 2026: « permet aux services d'ajouter le nombre de place d'un véhicule
/// mais c'est éligible que pour les transport transville »). Examiners (ADMISSION) set the passenger seats a minibus or a
/// coach offers in voyages, after its registration certificate: from 6 to its capacity minus the driver, 30 at most.
/// City rides never change (four passengers at most), and a client books five seats at most at once.
class VoyageSeatsPage extends StatefulWidget {
  const VoyageSeatsPage({super.key, required this.session});
  final AgentSession session;
  @override
  State<VoyageSeatsPage> createState() => _VoyageSeatsPageState();
}

class _VoyageSeatsPageState extends State<VoyageSeatsPage> {
  List<VoyageSeatsItem>? _items;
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
      final items = await s.api.voyageSeats(s.client!, s.clientRef, s.admin!);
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
    final text = Theme.of(context).textTheme;
    final items = _items ?? const <VoyageSeatsItem>[];
    final side = MediaQuery.sizeOf(context).width < 600 ? 16.0 : 24.0;
    return Scaffold(
      appBar: AppBar(title: const Text('Places des voyages'), actions: [
        IconButton(tooltip: 'Actualiser', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
      ]),
      body: ListView(padding: EdgeInsets.fromLTRB(side, 16, side, 32), children: [
        Text('Seules les voitures approuvées de 7 occupants ou plus (chauffeur compris) apparaissent. Les courses en ville '
            'restent à 4 passagers au plus, et un client réserve 5 places au plus à la fois.', style: text.bodySmall),
        const SizedBox(height: 12),
        if (_error != null) Semantics(liveRegion: true, child: Text(_error!)),
        if (_items != null && items.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 24),
            child: Text('Aucun minibus ni car approuvé pour l’instant.', textAlign: TextAlign.center)),
        for (final (i, item) in items.indexed) ...[
          if (i > 0) const Divider(indent: 66),
          TaskRow(
            icon: Icons.airport_shuttle_outlined,
            title: '${item.firstName ?? 'Chauffeur'} · ${item.car.isEmpty ? 'Voiture du dossier' : item.car}',
            detail: '${item.authorizedTotalCapacity} occupants sur la carte grise · '
                '${item.voyageSeats == null ? 'voyages : ${item.cityPassengers ?? '?'} places (dossier)' : 'voyages : ${item.voyageSeats} places'}',
            pill: item.voyageSeats == null ? 'À fixer' : '${item.voyageSeats}',
            onTap: () async {
              final changed = await Navigator.of(context).push<bool>(MaterialPageRoute<bool>(
                  builder: (_) => VoyageSeatsEditPage(session: s, item: item)));
              if (changed == true && mounted) await _load();
            },
          ),
        ],
      ]),
    );
  }
}

class VoyageSeatsEditPage extends StatefulWidget {
  const VoyageSeatsEditPage({super.key, required this.session, required this.item});
  final AgentSession session;
  final VoyageSeatsItem item;
  @override
  State<VoyageSeatsEditPage> createState() => _VoyageSeatsEditPageState();
}

class _VoyageSeatsEditPageState extends State<VoyageSeatsEditPage> {
  late int? _seats = widget.item.voyageSeats;
  String? _error;
  bool _busy = false;
  AgentSession get s => widget.session;
  VoyageSeatsItem get item => widget.item;

  Future<void> _save(int? seats) async {
    setState(() { _busy = true; _error = null; });
    try {
      await s.api.setVoyageSeats(s.client!, s.clientRef, s.admin!, item.applicationId, seats);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(seats == null
          ? 'Places retirées : ses voyages reviennent aux places du dossier.'
          : 'Enregistré : ses prochains voyages pourront proposer jusqu’à $seats places.')));
      Navigator.of(context).pop(true);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _error = _message(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _message(Object problem) => problem is ApiProblem && problem.code == 'TOO_MANY_SEATS'
      ? 'Ce nombre dépasse la capacité de la carte grise de cette voiture.'
      : problem is ApiProblem && problem.code == 'RESOURCE_NOT_FOUND'
          ? 'Ce chauffeur n’est plus approuvé, a changé de voiture ou son compte est fermé. Reviens à la liste et actualise-la.'
          : messageFor(problem);

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final choices = [for (var n = VoyageSeatsItem.minSet; n <= item.maxVoyageSeats; n++) n];
    return Scaffold(
      appBar: AppBar(title: const Text('Places en voyage')),
      body: ListView(padding: const EdgeInsets.all(24), children: [
        Text([if (item.firstName != null) item.firstName!, if (item.car.isNotEmpty) item.car].join(' · '), style: text.titleMedium),
        const SizedBox(height: 4),
        Text('Carte grise : ${item.authorizedTotalCapacity} occupants, chauffeur compris.'),
        Text('Courses en ville : ${item.cityPassengers == null ? '?' : math.min(4, item.cityPassengers!)} passagers (dossier approuvé, inchangé).'),
        const SizedBox(height: 16),
        DropdownButtonFormField<int>(
          initialValue: _seats,
          decoration: const InputDecoration(labelText: 'Places proposées en voyage'),
          items: [for (final n in choices) DropdownMenuItem(value: n, child: Text('$n places'))],
          onChanged: _busy ? null : (value) => setState(() => _seats = value),
        ),
        const SizedBox(height: 8),
        Text('Au plus ${item.maxVoyageSeats} : la capacité de la carte grise moins le chauffeur, et jamais plus de 30. '
            'Vérifie sur la carte grise du dossier avant d’enregistrer. Si le chauffeur change de voiture, il revient '
            'aux places de son dossier. Chaque changement reste au journal.', style: text.bodySmall),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _busy || _seats == null || _seats == item.voyageSeats ? null : () => _save(_seats),
          child: const Text('Enregistrer les places'),
        ),
        if (item.voyageSeats != null) ...[
          const SizedBox(height: 8),
          OutlinedButton(onPressed: _busy ? null : () => _save(null), child: const Text('Revenir aux places du dossier')),
        ],
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Semantics(liveRegion: true, child: Text(_error!))),
      ]),
    );
  }
}
