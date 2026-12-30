import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'admin_theme.dart';
import 'agent_session.dart';
import 'commercials_models.dart';
import 'qr_square.dart';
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

/// The driver's site with the commercial's code already in the box.
String commercialLink(String code) => 'https://chauffeur.ouimoon.com/?c=$code';

String _newId() {
  final random = Random.secure();
  final b = List.generate(16, (_) => random.nextInt(256));
  b[6] = b[6] & 0x0f | 0x40;
  b[8] = b[8] & 0x3f | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

/// K92 (founder, 24 December 2026): « Compter les chauffeurs de chaque commercial ». He, the deputy and the chief of finances
/// read the counts; he and the deputy the drivers' names; he alone creates, stops and resumes. The server decides each time.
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

  Future<void> _create() async {
    final id = _newId();
    final draft = await showDialog<(String, String)>(context: context, builder: (_) => const _NewCommercialDialog());
    if (draft == null) return;
    CommercialView? created;
    await _run(() async {
      created = await s.api.createCommercial(s.client!, s.clientRef, s.admin!, id, draft.$1, draft.$2);
      await _load();
    });
    if (created != null && mounted) await _showCode(created!);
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
      _message = c.active ? '${c.name} est arrêté : son code ne marche plus.' : '${c.name} reprend, avec le même code.';
    });
  }

  Future<void> _showCode(CommercialView c) => showDialog<void>(context: context, builder: (context) => AlertDialog(
    title: Text(c.name),
    scrollable: true, insetPadding: const EdgeInsets.all(16),
    content: SizedBox(width: 300, child: Column(mainAxisSize: MainAxisSize.min, children: [
      Semantics(label: 'QR code de ${c.name}', image: true, child: ClipRRect(borderRadius: AdminRadii.tile, child: QrSquare(data: commercialLink(c.code), size: 240))),
      const SizedBox(height: 16),
      SelectableText(c.code, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 4)),
      const SizedBox(height: 12),
      const Text('Le QR préremplit le code. Saisie possible à l’inscription ou à la dernière étape du dossier.'),
    ])),
    actions: [
      FilledButton.tonalIcon(icon: const Icon(Icons.copy), onPressed: () async {
        await Clipboard.setData(ClipboardData(text: commercialLink(c.code)));
        if (context.mounted) Navigator.pop(context);
        if (mounted) ScaffoldMessenger.of(this.context).showSnackBar(const SnackBar(content: Text('Lien copié.')));
      }, label: const Text('Copier le lien')),
      FilledButton.icon(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close), label: const Text('Fermer')),
    ],
  ));

  void _openDrivers(CommercialView c) =>
      Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => CommercialDriversPage(session: s, commercial: c)));

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final side = narrow ? 16.0 : 24.0;
    final view = _view;
    final approved = view?.commercials.fold<int>(0, (sum, c) => sum + c.approved) ?? 0;
    return RefreshIndicator(onRefresh: () => _run(_load), color: AdminColors.ink, child: ListView(
      padding: EdgeInsets.fromLTRB(side, narrow ? 12 : 28, side, 32),
      children: [
        Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.spaceBetween, children: [
          Text('Commerciaux', style: text.headlineSmall),
          if (view?.mayManage ?? false) FilledButton.icon(onPressed: _busy ? null : _create, icon: const Icon(Icons.add), label: const Text('Nouveau commercial')),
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
              child: AdminHeading('Aucun commercial pour l’instant.', icon: Icons.people_outline))
          else Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(
              approved == 0 ? 'Aucun chauffeur validé ce mois-ci.' : approved == 1 ? '1 chauffeur validé ce mois-ci.' : '$approved chauffeurs validés ce mois-ci.',
              style: text.titleMedium)),
          for (final c in view.commercials) ...[_card(c, view), const SizedBox(height: 12)],
          const AdminHelp(title: 'Attribution des chauffeurs', child: Text(
              'Le chauffeur indique le code avant l’envoi du dossier. Il ne peut plus le changer ensuite.')),
          const SizedBox(height: 8),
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
          if (!c.active) const UrgencyPill('Arrêté', Urgency.normal),
        ])),
        const SizedBox(height: 2),
        Text('${commercialCities[c.city]} · code ${c.code}', style: text.bodyMedium?.copyWith(color: AdminColors.mute)),
        const SizedBox(height: 10),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _figure(c.approved, 'Validés', strong: true),
          _figure(c.sent, 'Envoyés'),
          _figure(c.registered, 'Inscrits'),
        ]),
        if (c.toCheck > 0) _Doubt(c.toCheck == 1 ? '1 validé à vérifier avant de payer' : '${c.toCheck} validés à vérifier avant de payer'),
        const SizedBox(height: 10),
        Text('Depuis le début : ${c.allApproved} validé${c.allApproved > 1 ? 's' : ''}, ${c.allSent} envoyé${c.allSent > 1 ? 's' : ''}, '
            '${c.allRegistered} inscrit${c.allRegistered > 1 ? 's' : ''}.', style: text.bodySmall?.copyWith(color: AdminColors.mute)),
        const SizedBox(height: 12),
        AdminActions(children: [
          if (view.mayReadDrivers) FilledButton.icon(onPressed: () => _openDrivers(c),
              icon: const Icon(Icons.people_outline), label: const Text('Voir ses chauffeurs')),
          if (c.active) FilledButton.tonalIcon(onPressed: () => _showCode(c), icon: const Icon(Icons.qr_code_2), label: const Text('Son QR')),
          if (view.mayManage) OutlinedButton.icon(onPressed: _busy ? null : () => _change(c),
              icon: Icon(c.active ? Icons.stop_circle_outlined : Icons.play_arrow), label: Text(c.active ? 'Arrêter' : 'Reprendre')),
        ]),
      ]),
    );
  }

  Widget _figure(int value, String label, {bool strong = false}) {
    final text = Theme.of(context).textTheme;
    return Expanded(child: MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('$value', style: text.headlineSmall?.copyWith(fontWeight: strong ? FontWeight.w800 : FontWeight.w500,
          color: strong ? AdminColors.ink : AdminColors.soft, fontFeatures: const [FontFeature.tabularFigures()])),
      Text(label, style: text.bodySmall?.copyWith(color: AdminColors.mute)),
    ])));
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

class _NewCommercialDialog extends StatefulWidget {
  const _NewCommercialDialog();
  @override
  State<_NewCommercialDialog> createState() => _NewCommercialDialogState();
}

class _NewCommercialDialogState extends State<_NewCommercialDialog> {
  final _name = TextEditingController();
  String _city = 'YAOUNDE';
  String? _error;
  static final _valid = RegExp(r"^\p{L}[\p{L}'’.-]{0,38}( \p{L}[\p{L}'’.-]{0,38}){1,4}$", unicode: true);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done() {
    final name = _name.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (name.length > 80 || !_valid.hasMatch(name)) {
      setState(() => _error = 'Son prénom et son nom, sans chiffre.');
      return;
    }
    Navigator.pop(context, (name, _city));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Nouveau commercial'),
    scrollable: true, insetPadding: const EdgeInsets.all(16),
    content: SizedBox(width: 360, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      TextField(controller: _name, autofocus: true, maxLength: 80, textCapitalization: TextCapitalization.words, onSubmitted: (_) => _done(),
          decoration: InputDecoration(labelText: 'Prénom et nom', counterText: '', errorText: _error, errorMaxLines: 3)),
      const SizedBox(height: 16),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final e in commercialCities.entries)
          ChoiceChip(label: Text(e.value), selected: _city == e.key, onSelected: (_) => setState(() => _city = e.key)),
      ]),
      const SizedBox(height: 16),
      const AdminNotice('Nom définitif. Les chauffeurs voient le prénom et l’initiale du nom.'),
    ])),
    actions: [
      OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
      FilledButton.icon(onPressed: _done, icon: const Icon(Icons.qr_code_2), label: const Text('Créer son code')),
    ],
  );
}

/// The drivers one commercial signed up, the newest first. Each opening is in the journal.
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
  bool _more = false, _busy = false;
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

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final drivers = _drivers, width = MediaQuery.sizeOf(context).width;
    final side = width > 900 ? (width - 840) / 2 : 16.0;
    return Scaffold(
      appBar: AppBar(title: Text(widget.commercial.name)),
      body: ListView(padding: EdgeInsets.fromLTRB(side, 8, side, 32), children: [
        if (_busy) LinearProgressIndicator(color: AdminColors.ink),
        if (_message != null) Semantics(liveRegion: true, child: AdminNotice(_message!, urgent: true)),
        if (drivers == null && !_busy) OutlinedButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('Réessayer')),
        if (drivers != null && drivers.isEmpty) const Padding(padding: EdgeInsets.only(top: 16), child: Text('Aucun inscrit avec ce code.')),
        if (drivers != null && drivers.any((d) => d.sameCar)) const Padding(padding: EdgeInsets.only(top: 8, bottom: 4),
            child: AdminNotice('Compare les dossiers avant de payer : deux chauffeurs peuvent partager un taxi.')),
        for (final d in drivers ?? const <CommercialDriver>[]) Container(
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AdminColors.line))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(alignment: WrapAlignment.spaceBetween, spacing: 12, runSpacing: 4, children: [
              Text(d.name ?? 'Sans nom', style: text.titleSmall),
              Text(d.approvedAt == null ? d.standing : 'Validé le ${_day(d.approvedAt!)}',
                  style: text.bodyMedium?.copyWith(fontWeight: d.approvedAt == null ? FontWeight.w400 : FontWeight.w700,
                      color: d.approvedAt == null ? AdminColors.mute : AdminColors.green)),
            ]),
            const SizedBox(height: 4),
            Text([if (d.category != null) d.category == 'taxi' ? 'Taxi' : 'Particulier', 'inscrit le ${_day(d.linkedAt)}',
              if (d.sentAt != null) 'envoyé le ${_day(d.sentAt!)}'].join(' · '), style: text.bodySmall?.copyWith(color: AdminColors.mute)),
            for (final doubt in d.doubts) _Doubt(doubt),
          ]),
        ),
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
