import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'admin_api.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'models.dart';
import 'tasks.dart';

/// « Places des voyages » (founder, 11 December 2026: « permet aux services d'ajouter le nombre de place d'un véhicule
/// mais c'est éligible que pour les transport transville »). Examiners (ADMISSION) set the passenger seats a minibus or a
/// coach offers in voyages, after its registration certificate: from 6 to its capacity minus the driver, 30 at most.
/// City rides never change (three shared seats, a VIP group of four), and a client books five seats at most at once.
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
    final items = _items ?? const <VoyageSeatsItem>[];
    final width = MediaQuery.sizeOf(context).width;
    final side = width > 900 ? (width - 840) / 2 : width < 600 ? 16.0 : 24.0;
    return Scaffold(
      appBar: AppBar(title: const Text('Places des voyages'), actions: [
        IconButton(tooltip: 'Actualiser', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
      ]),
      body: ListView(padding: EdgeInsets.fromLTRB(side, 16, side, 32), children: [
        AdminHeading(_items != null && items.isEmpty ? 'Aucun minibus ni car approuvé pour l’instant.' : 'Minibus et cars',
            icon: Icons.airport_shuttle_outlined, count: items.isEmpty ? null : '${items.length}',
            subtitle: 'En ville, rien ne change : 3 places en partagé, un groupe de 4 en VIP.'),
        const AdminHelp(title: 'Quelles limites en voyage ?', child: Text(
            'Véhicules approuvés à partir de 7 occupants, chauffeur compris. Maximum 5 places par réservation.')),
        if (_error != null) Semantics(liveRegion: true, child: AdminNotice(_error!, urgent: true)),
        for (final (i, item) in items.indexed) ...[
          if (i > 0) const Divider(indent: 40),
          TaskRow(
            icon: Icons.airport_shuttle_outlined,
            title: '${item.firstName ?? 'Chauffeur'} · ${item.car.isEmpty ? 'Voiture du dossier' : item.car}',
            detail: 'Carte grise · ${item.authorizedTotalCapacity} occupants'
                '${item.voyageSeats == null ? ' · ${item.cityPassengers ?? '?'} places au dossier' : ''}',
            actionLabel: 'Modifier',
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
    final width = MediaQuery.sizeOf(context).width;
    final side = width > 760 ? (width - 700) / 2 : width < 600 ? 16.0 : 24.0;
    final choices = [for (var n = VoyageSeatsItem.minSet; n <= item.maxVoyageSeats; n++) n];
    return Scaffold(
      appBar: AppBar(title: const Text('Places en voyage')),
      body: ListView(padding: EdgeInsets.fromLTRB(side, 16, side, 32), children: [
        AdminPanel(children: [
          AdminHeading([if (item.firstName != null) item.firstName!, if (item.car.isNotEmpty) item.car,
              if (item.firstName == null && item.car.isEmpty) 'Voiture du dossier'].join(' · '),
              icon: Icons.airport_shuttle_outlined),
          Text('Carte grise : ${item.authorizedTotalCapacity} occupants, chauffeur compris.'),
          Text(item.cityPassengers == null ? 'En ville : nombre de places inconnu.'
              : 'En ville : ${math.min(3, item.cityPassengers!)} passagers en partagé, ${math.min(4, item.cityPassengers!)} en VIP (inchangé).'),
        ]),
        const SizedBox(height: 16),
        DropdownButtonFormField<int>(
          initialValue: _seats, isExpanded: true,
          decoration: const InputDecoration(labelText: 'Places proposées en voyage'),
          items: [for (final n in choices) DropdownMenuItem(value: n, child: Text('$n places'))],
          onChanged: _busy ? null : (value) => setState(() => _seats = value),
        ),
        const SizedBox(height: 8),
        AdminNotice('Vérifie la carte grise avant d’enregistrer. Maximum ${item.maxVoyageSeats} places hors chauffeur, '
            'sans dépasser 30.', icon: Icons.fact_check_outlined),
        const SizedBox(height: 8),
        const Text('Changement de voiture : retour aux places du dossier. Chaque modification est journalisée.'),
        const SizedBox(height: 16),
        AdminActions(children: [
          FilledButton.icon(
            onPressed: _busy || _seats == null || _seats == item.voyageSeats ? null : () => _save(_seats),
            icon: const Icon(Icons.save_outlined), label: const Text('Enregistrer les places'),
          ),
          if (item.voyageSeats != null) OutlinedButton.icon(onPressed: _busy ? null : () => _save(null),
              icon: const Icon(Icons.restore), label: const Text('Revenir aux places du dossier')),
        ]),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 12),
            child: Semantics(liveRegion: true, child: AdminNotice(_error!, urgent: true))),
      ]),
    );
  }
}
