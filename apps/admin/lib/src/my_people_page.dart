import 'package:flutter/material.dart';

import 'admin_theme.dart';
import 'agent_session.dart';
import 'commercials_models.dart';
import 'prospector_code.dart';

/// Cameroon's day, one hour ahead of UTC all year.
String _day(DateTime at) {
  final d = at.toUtc().add(const Duration(hours: 1));
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}
String _many(int count, String one, [String? many]) => '$count ${count > 1 ? many ?? '${one}s' : one}';

/// K119 (founder, 1 January 2027: « dans leur espace ils peuvent voir le nom des personnes qu'ils ont enregistré et leur
/// nombre via leur code de prospect »): the prospector's own page. His code, how many came with it, and who, by a
/// short name. The server starts from his session: no other prospector's people can be asked for.
class MyPeoplePage extends StatefulWidget {
  const MyPeoplePage({super.key, required this.session});
  final AgentSession session;
  @override
  State<MyPeoplePage> createState() => _MyPeoplePageState();
}

enum _Show { all, drivers, clients }

class _MyPeoplePageState extends State<MyPeoplePage> {
  MyPeople? _mine;
  String? _problem;
  bool _busy = false;
  _Show _show = _Show.all;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() { _busy = true; _problem = null; });
    try {
      final mine = await s.api.myPeople(s.client!, s.clientRef, s.admin!);
      if (mounted) setState(() => _mine = mine);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _problem = messageFor(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, mine = _mine;
    final narrow = MediaQuery.sizeOf(context).width < 600, side = narrow ? 16.0 : 24.0;
    return RefreshIndicator(onRefresh: _load, color: AdminColors.ink, child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(side, narrow ? 12 : 28, side, 32),
      children: [
        Row(children: [
          Expanded(child: Text('Mes inscrits', style: text.headlineSmall)),
          IconButton(tooltip: 'Actualiser', onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh)),
        ]),
        const SizedBox(height: 8),
        if (_busy) LinearProgressIndicator(color: AdminColors.ink),
        if (_problem != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Semantics(liveRegion: true, child: AdminNotice(_problem!, urgent: true))),
        if (mine == null && !_busy) AdminActions(children: [OutlinedButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('Réessayer'))]),
        if (mine != null) ..._body(mine, text),
      ],
    ));
  }

  List<Widget> _body(MyPeople mine, TextTheme text) {
    final total = mine.drivers + mine.clients, month = mine.monthDrivers + mine.monthClients;
    final shown = [for (final p in mine.people) if (_show == _Show.all || p.driver == (_show == _Show.drivers)) p];
    return [
      AdminColumns(minWidth: 318, children: [
        AdminPanel(gap: 4, children: [
          MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$total', style: text.displaySmall?.copyWith(fontWeight: FontWeight.w800, color: AdminColors.ink, fontFeatures: const [FontFeature.tabularFigures()])),
            Text(total > 1 ? 'personnes inscrites avec ton code' : 'personne inscrite avec ton code', style: text.titleSmall),
          ])),
          Text(month == 0 ? 'Personne ce mois-ci.' : 'Dont $month ce mois-ci.', style: text.bodyMedium),
          const SizedBox(height: 12),
          _Side(icon: Icons.local_taxi_outlined, title: _many(mine.drivers, 'chauffeur'),
              detail: '${_many(mine.driversSent, 'dossier envoyé', 'dossiers envoyés')} · ${_many(mine.driversApproved, 'validé')}'),
          const SizedBox(height: 10),
          _Side(icon: Icons.person_outline, title: _many(mine.clients, 'client'),
              detail: mine.clientsRidden > 1 ? '${mine.clientsRidden} ont fait leur première course'
                  : mine.clientsRidden == 1 ? '1 a fait sa première course' : 'Aucune première course pour l’instant'),
        ]),
        AdminPanel(gap: 8, children: [
          AdminHeading('Ton code', subtitle: '${mine.name} · ${commercialCities[mine.city]}'),
          if (!mine.active) const AdminNotice('Ton code ne compte plus personne pour le moment.')
          else Padding(padding: const EdgeInsets.only(top: 4), child: Center(child: ProspectorCode(code: mine.code, name: mine.name, size: 196))),
        ]),
      ]),
      const SizedBox(height: 22),
      AdminHeading('Qui s’est inscrit', icon: Icons.how_to_reg_outlined, count: '$total'),
      const SizedBox(height: 10),
      if (mine.people.isEmpty) const Text('Personne pour l’instant. Montre ton QR ou donne ton code : chaque inscrit apparaît ici.')
      else ...[
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (value, label) in [(_Show.all, 'Tous'), (_Show.drivers, 'Chauffeurs'), (_Show.clients, 'Clients')])
            ChoiceChip(label: Text(label), selected: _show == value, onSelected: (_) => setState(() => _show = value)),
        ]),
        const SizedBox(height: 6),
        if (shown.isEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_show == _Show.drivers ? 'Aucun chauffeur pour l’instant.' : 'Aucun client pour l’instant.')),
        for (final person in shown) _Line(person),
        if (mine.more) Padding(padding: const EdgeInsets.only(top: 14), child: Text('Les 300 plus récents. Les totaux comptent tout le monde.', style: text.bodySmall)),
      ],
      const SizedBox(height: 18),
      AdminHelp(title: 'Comment les personnes sont comptées', child: Text(
          'Une personne compte quand elle garde ton code à son inscription. Elle n’a alors pas de parrain. '
          'La date est celle où elle a gardé ton code. Tu vois son nom en court, comme « Serge N. », jamais son numéro ni son adresse.', style: text.bodyMedium)),
    ];
  }
}

class _Side extends StatelessWidget {
  const _Side({required this.icon, required this.title, required this.detail});
  final IconData icon;
  final String title, detail;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return MergeSemantics(child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon, size: 22, color: AdminColors.soft),
      const SizedBox(width: 10),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: text.titleMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        Text(detail, style: text.bodySmall),
      ])),
    ]));
  }
}

class _Line extends StatelessWidget {
  const _Line(this.person);
  final MyPerson person;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, p = person;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AdminColors.line))),
      child: MergeSemantics(child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(p.driver ? Icons.local_taxi_outlined : Icons.person_outline, size: 22, color: AdminColors.soft, semanticLabel: p.driver ? 'Chauffeur' : 'Client'),
        const SizedBox(width: 12),
        // The name and where the person stands on one line, the date under them on the whole width: nothing breaks in two on a phone.
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: double.infinity, child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, runSpacing: 2, children: [
            Text(p.name ?? (p.closed ? 'Compte fermé' : p.nameKept ? 'Nom pas encore écrit' : 'Sans nom : inscrit avec l’ancienne version'),
                style: p.name == null ? text.bodyMedium?.copyWith(color: AdminColors.mute) : text.titleSmall),
            Row(mainAxisSize: MainAxisSize.min, children: [
              if (p.done) ...[Icon(Icons.check_circle_outline, size: 16, color: AdminColors.green), const SizedBox(width: 4)],
              Flexible(child: Text(p.standing, style: text.bodyMedium?.copyWith(
                  color: p.done ? AdminColors.green : AdminColors.soft, fontWeight: p.done ? FontWeight.w700 : FontWeight.w400))),
            ]),
          ])),
          const SizedBox(height: 2),
          Text('${p.driver ? 'Chauffeur' : 'Client'} · inscrit le ${_day(p.linkedAt)}', style: text.bodySmall),
        ])),
      ])),
    );
  }
}
