import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'admin_api.dart' show ApiProblem;
import 'admin_theme.dart';
import 'agent_session.dart';
import 'email_budget_page.dart' show doualaMoment;
import 'incident_context.dart';
import 'models.dart';
import 'people_page.dart' show PersonSheetView;

/// K82 (audit of 21 December 2026): a serious report did not say whose account to suspend. This page names the client and
/// the driver of its trip and opens the sheet of each, where « Suspendre le compte » already is, with its own rights,
/// limits, reasons and journal. For an « Urgence »: when, where, and who else is in the car.
class IncidentContextPage extends StatefulWidget {
  const IncidentContextPage({super.key, required this.session, required this.incidentId, this.bySilence = false});
  final AgentSession session;
  final String incidentId;
  /// Nobody reported it: the client did not answer ([AdminIncident.bySilence]).
  final bool bySilence;
  @override
  State<IncidentContextPage> createState() => _IncidentContextPageState();
}

class _IncidentContextPageState extends State<IncidentContextPage> {
  IncidentContext? _context;
  ArrivalAnswers? _answers;
  bool _answersUnread = false;
  String? _problem, _copyMessage;
  bool _loading = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() { _loading = true; _problem = null; });
    try {
      final read = await s.api.incidentContext(s.client!, s.clientRef, s.admin!, widget.incidentId);
      if (mounted) setState(() => _context = read);
      // The question exists for a city ride only; an « Urgence » is read without it.
      if (mounted && read.reservationKind == 'ride' && read.alert == null) await _loadAnswers();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) {
        setState(() => _problem = problem is ApiProblem && problem.status == 404
            ? 'Ce signalement n’est pas lisible ici : tu es l’une des deux personnes du trajet, ou il est clos par une décision définitive.'
            : messageFor(problem));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Beside the report, never in its way: a failure is said on its own line.
  Future<void> _loadAnswers() async {
    try {
      final read = await s.api.arrivalAnswers(s.client!, s.clientRef, s.admin!, widget.incidentId);
      if (mounted) setState(() { _answers = read; _answersUnread = false; });
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _answersUnread = true);
    }
  }

  Future<void> _open(String accountId) async {
    var changed = false;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('Fiche')),
        body: SafeArea(top: false, child: PersonSheetView(session: s, accountId: accountId, onChanged: (_) => changed = true)))));
    if (changed && mounted) await _load();
  }

  Future<void> _copy(String position) async {
    String message;
    try {
      await Clipboard.setData(ClipboardData(text: position));
      message = 'Position copiée : colle-la dans une application de carte.';
    } on Object {
      message = 'Copie refusée par le navigateur : sélectionne la position et copie-la à la main.';
    }
    if (mounted) setState(() => _copyMessage = message);
  }

  @override
  Widget build(BuildContext context) {
    final read = _context, theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Comptes et trajet'), actions: [
        IconButton(tooltip: 'Actualiser', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
      ]),
      body: SafeArea(top: false, child: Align(alignment: Alignment.topCenter, child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960), child: ListView(padding: const EdgeInsets.all(14), children: [
        if (_problem != null) ...[
          Semantics(liveRegion: true, child: Text(_problem!, style: TextStyle(color: theme.colorScheme.error))),
          AdminActions(children: [
            OutlinedButton.icon(onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh), label: const Text('Réessayer')),
          ]),
        ],
        if (_loading && read == null) const LinearProgressIndicator(),
        if (read != null) ..._body(read, theme),
      ])))),
    );
  }

  List<Widget> _body(IncidentContext read, ThemeData theme) {
    final trip = read.trip, alert = read.alert, who = read.reportedBy == 'client' ? 'le client' : 'le chauffeur';
    return [
      if (alert != null) ..._alert(alert, who, theme),
      AdminPanel(children: [
        Row(children: [
          Icon(read.reservationKind == 'ride' ? Icons.local_taxi_outlined : Icons.directions_bus_outlined, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text('Trajet', style: theme.textTheme.titleMedium)),
        ]),
        Text('${reservationKindLabels[read.reservationKind]} · ${trip.underWay ? 'en cours' : 'pas en cours'}',
            style: theme.textTheme.titleSmall),
        if (trip.from != null && trip.to != null) Text('De ${trip.from} à ${trip.to}'),
        Text('Réservation · ${trip.state} · ${trip.seats} place${trip.seats > 1 ? 's' : ''}'),
        if (trip.plannedAt != null) Text('Départ prévu : ${doualaMoment(trip.plannedAt!)}'),
        if (trip.startedAt != null) Text('${read.reservationKind == 'ride' ? 'Client à bord' : 'Voyage parti'} : ${doualaMoment(trip.startedAt!)}'),
        if (trip.endedAt != null) Text('Fin : ${doualaMoment(trip.endedAt!)}'),
        if (alert == null) Text(widget.bySilence ? 'Ouvert par Ouimoon : le client n’a pas dit s’il est arrivé.' : 'Signalé par $who.', style: theme.textTheme.titleSmall),
      ]),
      const SizedBox(height: 12),
      AdminNotice(widget.bySilence ? 'Personne n’a signalé de problème. Demande à chacun ce qui s’est passé avant de décider.'
          : 'Vérifie qui est en cause. Ne suspends pas la personne qui a signalé.'),
      const SizedBox(height: 8),
      Text('Suspension depuis la fiche. Lecture journalisée avec ton compte et l’heure.',
          style: theme.textTheme.bodySmall),
      const SizedBox(height: 10),
      AdminColumns(children: [
        _party('Client', 'client', read.client, read.reportedBy == 'client' && !widget.bySilence, theme),
        _party('Chauffeur', 'chauffeur', read.driver, read.reportedBy == 'driver', theme),
      ]),
      if (_answers?.words != null || _answersUnread) ...[
        const SizedBox(height: 12),
        AdminPanel(key: const ValueKey('compte-des-non'), children: [
          Text('Réponses du client à « Es-tu bien arrivé ? »', style: theme.textTheme.labelLarge),
          Text(_answersUnread ? 'Nombre non lu. Touche « Actualiser » pour réessayer.' : _answers!.words!, style: theme.textTheme.titleMedium),
          if (!_answersUnread && _answers!.denied! > 0)
            Text('Ce nombre aide à décider, il ne prouve rien : lis d’abord les messages.', style: theme.textTheme.bodySmall),
        ]),
      ],
      if (read.others.isNotEmpty) ...[
        const SizedBox(height: 18),
        Text('Autres passagers', style: theme.textTheme.titleMedium),
        const SizedBox(height: 10),
        AdminColumns(children: [
          for (final (index, other) in read.others.indexed)
            _party('Passager · ${other.state} · ${other.seats} place${other.seats > 1 ? 's' : ''}', 'passager-$index', other.person, false, theme),
        ]),
      ],
    ];
  }

  List<Widget> _alert(EmergencyDetail alert, String who, ThemeData theme) {
    final position = alert.position;
    return [
      Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: AdminColors.wash,
          borderRadius: AdminRadii.tile, border: Border.all(color: AdminColors.red)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(header: true, child: Text('Urgence envoyée par $who',
            style: theme.textTheme.titleMedium?.copyWith(color: AdminColors.red, fontWeight: FontWeight.w700))),
        const SizedBox(height: 6),
        Text('Premier appui : ${doualaMoment(alert.firstAt)}, heure de Douala'),
        if (alert.presses > 1) Text('Dernier appui : ${doualaMoment(alert.lastAt)} · ${alert.presses} appuis'),
        Text(alert.called == null ? 'Aucun numéro d’urgence choisi : seule l’équipe a été prévenue.'
            : 'Numéro choisi · ${alert.called} (${emergencyServices[alert.called]}). Appel non vérifié.'),
        const Divider(height: 20),
        if (position != null) ...[
          Text('Position du téléphone · ${doualaMoment(alert.positionAt!)}'),
          SelectableText(position, style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          AdminActions(children: [
            OutlinedButton.icon(onPressed: () => _copy(position), icon: const Icon(Icons.copy_outlined), label: const Text('Copier la position')),
          ]),
          if (_copyMessage != null) Semantics(liveRegion: true, child: Text(_copyMessage!)),
        ] else
          Text(alert.positionErased ? 'Position effacée : elle est gardée 30 jours.' : 'Le téléphone n’a pas donné sa position.'),
      ])),
      const SizedBox(height: 20),
    ];
  }

  Widget _party(String role, String key, IncidentParty party, bool reporter, ThemeData theme) {
    final id = party.accountId;
    return AdminPanel(children: [
      Text(reporter ? '$role · a signalé' : role, style: theme.textTheme.labelLarge),
      if (id == null) const Text('Compte fermé, ou fiche réservée au fondateur.')
      else ...[
        Text(party.name ?? 'Nom non renseigné', style: theme.textTheme.titleMedium),
        if (party.state == 'suspended') Text('Compte suspendu', style: TextStyle(color: AdminColors.red, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        AdminActions(children: [
          FilledButton.icon(key: ValueKey('fiche-$key'), onPressed: () => _open(id),
              icon: const Icon(Icons.person_outline), label: const Text('Ouvrir la fiche')),
        ]),
      ],
    ]);
  }
}
