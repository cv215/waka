import 'package:flutter/material.dart';

import 'add_person.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'commercials_models.dart';
import 'member_page.dart';
import 'models.dart' show AssignablePost;
import 'people_page.dart' show PersonSheetView;
import 'prospector_code.dart';
import 'tasks.dart' show Urgency, UrgencyPill;

const _months = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];
final _first = DateTime.utc(2026, 12);

String _monthName(DateTime month) => '${_months[month.month - 1]} ${month.year}';
String _monthKey(DateTime month) => '${month.year}-${month.month.toString().padLeft(2, '0')}';
/// Cameroon's day, one hour ahead of UTC all year.
String _day(DateTime at) {
  final d = at.toUtc().add(const Duration(hours: 1));
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

/// K92 (founder, 24 December 2026), K119 (1 January 2027): « Prospecteurs ». Who signs people up, the drivers and the clients of
/// each, counted apart (« les clients compte mais ne sont pas mis dans la meme catégorie »). He, the deputy and the chief of
/// finances read the counts; he and the deputy the names, and name a prospector. The server decides each time.
class CommercialsPage extends StatefulWidget {
  const CommercialsPage({super.key, required this.session, this.clock = DateTime.now});
  final AgentSession session;
  final DateTime Function() clock;
  @override
  State<CommercialsPage> createState() => _CommercialsPageState();
}

class _CommercialsPageState extends State<CommercialsPage> {
  AgentSession get s => widget.session;
  late final DateTime _now = () {
    final d = widget.clock().toUtc().add(const Duration(hours: 1));
    final month = DateTime.utc(d.year, d.month);
    return month.isBefore(_first) ? _first : month;
  }();
  late DateTime _month = _now;
  CommercialMonth? _view;
  /// « Prospecteur » when the server lets this session give that post; null otherwise.
  AssignablePost? _post;
  String? _message;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _run(_load);
  }

  Future<void> _load() async {
    final view = await s.api.commercials(s.client!, s.clientRef, s.admin!, _monthKey(_month));
    if (mounted) setState(() => _view = view);
    if (_post != null || !s.canManageTeam) return;
    try {
      final team = await s.api.team(s.client!, s.clientRef, s.admin!);
      if (mounted) setState(() => _post = team.assignable.where((p) => p.post == 'PROSPECTEUR').firstOrNull);
    } on Object catch (problem) {
      // The counts still show; the button comes back with the next reading.
      s.handleSessionLoss(problem);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      await action();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _message = messageFor(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _go(int months) {
    if (_busy) return;
    setState(() { _month = DateTime.utc(_month.year, _month.month + months); _view = null; });
    _run(_load);
  }

  /// A new prospector, or the account of somebody of before ([linked]), who keeps the same code.
  Future<void> _name({CommercialView? linked}) async {
    final sent = await showDialog<String>(context: context, builder: (_) => AddPersonDialog(session: s, choices: [_post!], post: _post, linked: linked,
        former: [for (final c in _view?.commercials ?? const <CommercialView>[]) if (c.withoutAccount) c]));
    if (sent == null || !mounted) return;
    await _run(_load);
    if (mounted) setState(() => _message = '$sent Son code marchera dès qu’il l’aura acceptée.');
  }

  Future<void> _change(CommercialView c) async {
    if (c.active) {
      final sure = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        scrollable: true, insetPadding: const EdgeInsets.all(16),
        title: Text('Arrêter ${c.name}\u00a0?'),
        content: const Text('Code désactivé immédiatement. Les inscrits restent comptés. Reprise possible avec le même code.'),
        actions: [
          OutlinedButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Arrêter')),
        ],
      ));
      if (sure != true) return;
    }
    await _run(() async {
      await s.api.changeCommercial(s.client!, s.clientRef, s.admin!, c.id, active: !c.active);
      await _load();
      _message = c.active ? '${c.name} est arrêté : son code ne marche plus.' : '${c.name} reprend, avec le même code.';
    });
  }

  /// The same person in « Équipe »: a break, another post or the end are decided there.
  Future<void> _openMember(CommercialView c) => _run(() async {
    final team = await s.api.team(s.client!, s.clientRef, s.admin!);
    final member = team.members.where((m) => m.accountId == c.accountId).firstOrNull;
    if (!mounted) return;
    final done = member == null ? null : await Navigator.of(context).push<String>(MaterialPageRoute<String>(builder: (_) => MemberPage(session: s, member: member, team: team)));
    await _load();
    if (mounted) setState(() => _message = member == null ? '${c.name} n’est plus dans l’équipe.' : done);
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final side = narrow ? 16.0 : 24.0;
    final view = _view;
    final drivers = view?.commercials.fold<int>(0, (sum, c) => sum + c.registered) ?? 0, clients = view?.commercials.fold<int>(0, (sum, c) => sum + c.clients) ?? 0;
    return RefreshIndicator(onRefresh: () => _run(_load), color: AdminColors.ink, child: ListView(
      padding: EdgeInsets.fromLTRB(side, narrow ? 12 : 28, side, 32),
      children: [
        Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.spaceBetween, children: [
          Text('Prospecteurs', style: text.headlineSmall),
          if (_post != null) FilledButton.icon(onPressed: _busy ? null : _name, icon: const Icon(Icons.person_add_alt_outlined), label: const Text('Nommer un prospecteur')),
        ]),
        const SizedBox(height: 12),
        AdminPanel(padding: 4, children: [Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          IconButton.filledTonal(tooltip: 'Mois précédent', onPressed: _busy || !_month.isAfter(_first) ? null : () => _go(-1),
              icon: const Icon(Icons.chevron_left)),
          Flexible(child: Text(_monthName(_month), textAlign: TextAlign.center, style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
          IconButton.filledTonal(tooltip: 'Mois suivant', onPressed: _busy || !_month.isBefore(_now) ? null : () => _go(1),
              icon: const Icon(Icons.chevron_right)),
        ])]),
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 8), child: Semantics(liveRegion: true, child: Text(_message!))),
        const SizedBox(height: 8),
        if (view == null && _busy) LinearProgressIndicator(color: AdminColors.ink),
        if (view == null && !_busy) OutlinedButton.icon(onPressed: () => _run(_load),
            icon: const Icon(Icons.refresh), label: const Text('Réessayer')),
        if (view != null) ...[
          if (view.commercials.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 16),
              child: AdminHeading('Aucun prospecteur pour l’instant.', icon: Icons.people_outline))
          else Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(drivers + clients == 0 ? 'Personne ne s’est inscrit ce mois-ci.'
              : 'Inscrits ce mois-ci : $drivers\u00a0chauffeur${drivers > 1 ? 's' : ''}, $clients\u00a0client${clients > 1 ? 's' : ''}.', style: text.titleMedium)),
          for (final c in view.commercials) ...[_card(c, view), const SizedBox(height: 12)],
          const AdminHelp(title: 'Qui compte, et pour qui', child: Text(
              'Une personne compte quand elle garde le code d’un prospecteur à son inscription. Elle n’a alors pas de parrain, sauf si le fondateur lui en donne un. '
              'Le code d’un prospecteur remplace son code de parrain. Ensuite, le code ne change plus.')),
          const SizedBox(height: 20),
          _Sources(view.sources),
        ],
      ],
    ));
  }

  Widget _card(CommercialView c, CommercialMonth view) {
    final text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AdminColors.wash, borderRadius: AdminRadii.tile, border: Border.all(color: AdminColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: double.infinity, child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: 8, runSpacing: 6, children: [
          Text(c.name, style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          switch (c.holder) {
            'PAUSED' => const UrgencyPill('En pause', Urgency.soon),
            'LEFT' => const UrgencyPill('N’est plus prospecteur', Urgency.normal),
            'NONE' => UrgencyPill(c.active ? 'Sans compte' : 'Arrêté', Urgency.normal),
            _ => const SizedBox.shrink(),
          },
        ])),
        const SizedBox(height: 2),
        Text('${commercialCities[c.city]} · code ${c.code}', style: text.bodyMedium?.copyWith(color: AdminColors.mute)),
        const SizedBox(height: 10),
        _side('Chauffeurs', Icons.local_taxi_outlined, [(c.registered, _word(c.registered, 'Inscrit')), (c.sent, _word(c.sent, 'Dossier envoyé', 'Dossiers envoyés')), (c.approved, _word(c.approved, 'Dossier validé', 'Dossiers validés'))],
            'Depuis le début : ${_many(c.allRegistered, 'inscrit')}, ${_many(c.allSent, 'dossier envoyé', 'dossiers envoyés')}, ${_many(c.allApproved, 'validé')}.'),
        if (c.toCheck > 0) _Doubt(c.toCheck == 1 ? '1 dossier validé à vérifier avant de payer' : '${c.toCheck} dossiers validés à vérifier avant de payer'),
        const Divider(height: 24),
        _side('Clients', Icons.person_outline, [(c.clients, _word(c.clients, 'Inscrit')), (c.clientsRidden, _word(c.clientsRidden, 'Première course', 'Premières courses'))],
            'Depuis le début : ${_many(c.allClients, 'inscrit')}, ${_many(c.allClientsRidden, 'première course', 'premières courses')}.'),
        const SizedBox(height: 12),
        AdminActions(children: [
          if (view.mayReadDrivers) FilledButton.icon(onPressed: () => openRegistered(context, s, c),
              icon: const Icon(Icons.people_outline), label: const Text('Voir ses inscrits')),
          if (c.withoutAccount && _post != null) FilledButton.tonalIcon(onPressed: _busy ? null : () => _name(linked: c),
              icon: const Icon(Icons.link), label: const Text('Relier à son compte')),
          if (c.active) FilledButton.tonalIcon(onPressed: () => showProspectorCode(context, c), icon: const Icon(Icons.qr_code_2), label: const Text('Son QR')),
          if (c.accountId != null && s.canManageTeam) FilledButton.tonalIcon(onPressed: _busy ? null : () => _openMember(c),
              icon: const Icon(Icons.badge_outlined), label: const Text('Sa fiche d’équipe')),
          if (view.mayManage && c.withoutAccount) OutlinedButton.icon(onPressed: _busy ? null : () => _change(c),
              icon: Icon(c.active ? Icons.stop_circle_outlined : Icons.play_arrow), label: Text(c.active ? 'Arrêter' : 'Reprendre')),
        ]),
      ]),
    );
  }

  static String _word(int count, String one, [String? many]) => count > 1 ? many ?? '${one}s' : one;
  static String _many(int count, String one, [String? many]) => '$count\u00a0${_word(count, one, many)}';

  /// Drivers and clients each have their own block, never one figure for both.
  Widget _side(String title, IconData icon, List<(int, String)> figures, String since) {
    final text = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [Icon(icon, size: 18, color: AdminColors.soft), const SizedBox(width: 8), Text(title, style: text.titleSmall)]),
      const SizedBox(height: 8),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final (i, (value, label)) in figures.indexed) Expanded(child: MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('$value', style: text.headlineSmall?.copyWith(fontWeight: i == 0 ? FontWeight.w800 : FontWeight.w500,
              color: i == 0 ? AdminColors.ink : AdminColors.soft, fontFeatures: const [FontFeature.tabularFigures()])),
          Text(label, style: text.bodySmall?.copyWith(color: AdminColors.mute)),
        ]))),
      ]),
      const SizedBox(height: 6),
      Text(since, style: text.bodySmall?.copyWith(color: AdminColors.mute)),
    ]);
  }
}

/// The month's answers to « Comment as-tu connu Ouimoon ? », the most given first; the question passed over comes last.
class _Sources extends StatelessWidget {
  const _Sources(this.counts);
  final Map<String, int> counts;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final answers = [for (final e in counts.entries) if (e.key != 'SKIPPED' && e.value > 0) e]..sort((a, b) => b.value.compareTo(a.value));
    final total = answers.fold<int>(0, (sum, e) => sum + e.value), skipped = counts['SKIPPED'] ?? 0;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const AdminHeading('Comment ils ont connu Ouimoon', icon: Icons.bar_chart,
          subtitle: 'Nouveaux passagers et chauffeurs du mois.'),
      const SizedBox(height: 12),
      if (total == 0) const Text('Aucune réponse ce mois-ci.'),
      for (final e in answers) Padding(padding: const EdgeInsets.only(bottom: 12), child: MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(welcomeSourceNames[e.key]!)),
          Text('${e.value}', style: text.titleSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
        const SizedBox(height: 4),
        ExcludeSemantics(child: ClipRRect(borderRadius: BorderRadius.circular(999), child: LinearProgressIndicator(
            value: e.value / total, minHeight: 6, color: AdminColors.ink, backgroundColor: AdminColors.chip))),
      ]))),
      if (skipped > 0) Text('$skipped ${skipped == 1 ? 'personne a' : 'personnes ont'} passé la question.', style: text.bodySmall?.copyWith(color: AdminColors.mute)),
    ]);
  }
}

/// His people, his QR: the same two ways from « Prospecteurs » and from his sheet in « Équipe ».
Future<void> openRegistered(BuildContext context, AgentSession s, CommercialView c) =>
    Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => CommercialDriversPage(session: s, commercial: c)));

Future<void> showProspectorCode(BuildContext context, CommercialView c) => showDialog<void>(context: context, builder: (context) => AlertDialog(
  title: Text(c.name),
  scrollable: true, insetPadding: const EdgeInsets.all(16),
  content: SizedBox(width: 300, child: ProspectorCode(code: c.code, name: c.name)),
  actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Fermer'))],
));

/// On the sheet of a prospector in « Équipe » (K119): his code, his town, how many people he brought, and the way to them.
class ProspectorPanel extends StatefulWidget {
  const ProspectorPanel({super.key, required this.session, required this.accountId, this.clock = DateTime.now});
  final AgentSession session;
  final String accountId;
  final DateTime Function() clock;
  @override
  State<ProspectorPanel> createState() => _ProspectorPanelState();
}

class _ProspectorPanelState extends State<ProspectorPanel> {
  CommercialView? _mine;
  bool _names = false, _busy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_busy) return;
    final s = widget.session, now = widget.clock().toUtc().add(const Duration(hours: 1));
    setState(() { _busy = true; _problem = null; });
    try {
      final month = await s.api.commercials(s.client!, s.clientRef, s.admin!, _monthKey(now.isBefore(_first) ? _first : now));
      final mine = month.commercials.where((c) => c.accountId == widget.accountId).firstOrNull;
      if (mounted) setState(() { _mine = mine; _names = month.mayReadDrivers; _problem = mine == null ? 'Son code n’a pas pu être lu.' : null; });
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _problem = messageFor(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _mine, text = Theme.of(context).textTheme;
    String many(int count, String one) => '$count\u00a0$one${count > 1 ? 's' : ''}';
    return AdminPanel(children: [
      AdminHeading('Son code de prospecteur', icon: Icons.qr_code_2, subtitle: c == null ? null : '${commercialCities[c.city]} · code ${c.code}'),
      if (_busy && c == null) LinearProgressIndicator(color: AdminColors.ink),
      if (_problem != null) Semantics(liveRegion: true, child: Text(_problem!)),
      if (_problem != null) AdminActions(children: [OutlinedButton.icon(onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh), label: const Text('Réessayer'))]),
      if (c != null) ...[
        Text('Inscrits depuis le début\u00a0: ${many(c.allRegistered, 'chauffeur')}, ${many(c.allClients, 'client')}.', style: text.bodyMedium),
        AdminActions(minWidth: 200, children: [
          if (_names) FilledButton.tonalIcon(onPressed: () => openRegistered(context, widget.session, c), icon: const Icon(Icons.people_outline), label: const Text('Voir ses inscrits')),
          if (c.active) OutlinedButton.icon(onPressed: () => showProspectorCode(context, c), icon: const Icon(Icons.qr_code_2), label: const Text('Son QR')),
        ]),
      ],
    ]);
  }
}

/// The people one prospector signed up, the newest first, drivers and clients apart. Each opening is in the journal.
class CommercialDriversPage extends StatefulWidget {
  const CommercialDriversPage({super.key, required this.session, required this.commercial});
  final AgentSession session;
  final CommercialView commercial;
  @override
  State<CommercialDriversPage> createState() => _CommercialDriversPageState();
}

class _CommercialDriversPageState extends State<CommercialDriversPage> {
  AgentSession get s => widget.session;
  List<CommercialDriver>? _drivers;
  bool _more = false, _busy = false, _clients = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      final (drivers, more) = await s.api.commercialDrivers(s.client!, s.clientRef, s.admin!, widget.commercial.id);
      if (mounted) setState(() { _drivers = drivers; _more = more; });
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _message = messageFor(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The whole sheet of somebody, for whoever reads « Personnes »; a closed account has none.
  bool _opens(CommercialDriver d) => (s.canAssist || s.canManageGrants) && d.account != 'closed';
  void _open(CommercialDriver d) => Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => Scaffold(
      appBar: AppBar(title: const Text('Fiche')), body: SafeArea(top: false, child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1120),
          child: PersonSheetView(session: s, accountId: d.accountId)))))));

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final everyone = _drivers, width = MediaQuery.sizeOf(context).width;
    final drivers = everyone == null ? null : [for (final d in everyone) if (d.client == _clients) d];
    final side = width > 900 ? (width - 840) / 2 : 16.0;
    return Scaffold(
      appBar: AppBar(title: Text('Inscrits · ${widget.commercial.name}')),
      body: ListView(padding: EdgeInsets.fromLTRB(side, 8, side, 32), children: [
        if (_busy) LinearProgressIndicator(color: AdminColors.ink),
        if (_message != null) Semantics(liveRegion: true, child: AdminNotice(_message!, urgent: true)),
        if (drivers == null && !_busy) OutlinedButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('Réessayer')),
        if (everyone != null) Padding(padding: const EdgeInsets.only(top: 4, bottom: 8), child: Align(alignment: Alignment.centerLeft, child: FittedBox(fit: BoxFit.scaleDown, child: SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: false, label: Text('Chauffeurs (${everyone.where((d) => !d.client).length})')),
            ButtonSegment(value: true, label: Text('Clients (${everyone.where((d) => d.client).length})')),
          ],
          selected: {_clients},
          onSelectionChanged: (value) => setState(() => _clients = value.first),
        )))),
        if (drivers != null && drivers.isEmpty) Padding(padding: const EdgeInsets.only(top: 16), child: Text(_clients ? 'Aucun client inscrit avec ce code.' : 'Aucun chauffeur inscrit avec ce code.')),
        if (drivers != null && drivers.any((d) => d.sameCar)) const Padding(padding: EdgeInsets.only(top: 8, bottom: 4),
            child: AdminNotice('Compare les dossiers avant de payer : deux chauffeurs peuvent partager un taxi.')),
        for (final d in drivers ?? const <CommercialDriver>[]) InkWell(onTap: _opens(d) ? () => _open(d) : null, child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AdminColors.line))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(alignment: WrapAlignment.spaceBetween, spacing: 12, runSpacing: 4, children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(child: Text(d.name ?? 'Sans nom', style: text.titleSmall)),
                if (_opens(d)) Icon(Icons.chevron_right, size: 20, color: AdminColors.mute),
              ]),
              Text(d.approvedAt == null ? d.standing : 'Validé le ${_day(d.approvedAt!)}',
                  style: text.bodyMedium?.copyWith(fontWeight: d.approvedAt == null && d.firstRideAt == null ? FontWeight.w400 : FontWeight.w700,
                      color: d.approvedAt == null && d.firstRideAt == null ? AdminColors.mute : AdminColors.green)),
            ]),
            const SizedBox(height: 4),
            Text([if (d.category != null) d.category == 'taxi' ? 'Taxi' : 'Particulier', '${d.category == null ? 'Inscrit' : 'inscrit'} le ${_day(d.linkedAt)}',
              if (d.sentAt != null) 'envoyé le ${_day(d.sentAt!)}', if (d.client && d.firstRideAt != null) 'première course le ${_day(d.firstRideAt!)}'].join(' · '), style: text.bodySmall?.copyWith(color: AdminColors.mute)),
            for (final doubt in d.doubts) _Doubt(doubt),
          ]),
        )),
        if (_more) const Padding(padding: EdgeInsets.only(top: 16), child: AdminNotice(
            'Seuls les 300 plus récents s’affichent. Les totaux incluent tous les inscrits.')),
      ]),
    );
  }
}

/// A reason to look before paying: it wraps and is never cut, even on a small phone with large letters.
class _Doubt extends StatelessWidget {
  const _Doubt(this.reason);
  final String reason;

  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(top: 8), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Icon(Icons.error_outline, size: 18, color: AdminColors.amber),
    const SizedBox(width: 6),
    Expanded(child: Text(reason, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AdminColors.amber, fontWeight: FontWeight.w700))),
  ]));
}
