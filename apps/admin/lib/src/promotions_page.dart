import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'admin_api.dart' show ApiProblem;
import 'admin_theme.dart';
import 'agent_session.dart';
import 'finance_page.dart' show francs;
import 'models.dart';
import 'monthly_offers_section.dart';
import 'tasks.dart' show Urgency, UrgencyPill;

/// The most one offer may cost (founder, 16 December 2026); the server refuses more.
const maxPromotionBudgetXaf = 500000;

/// K43, « Offres de lancement »: PROMOTIONS creates, pauses, resumes and ends the launch offers. Ouimoon pays every
/// discount from the offer's budget; the driver always earns his normal price. The server checks every bound again.
/// Founder, 16 December 2026: an offer created by anyone but him waits here until he, the chief of finances or the deputy
/// (PROMOTION_APPROVAL) accepts it; none costs more than 500 000 F.
/// K117 (founder, 31 December 2026: « c'est à activer manuellement dans l'admin »): the offer of those who gave their
/// sponsor's code has its own place, off until somebody starts it here.
class PromotionsPage extends StatefulWidget {
  const PromotionsPage({super.key, required this.session});
  final AgentSession session;
  @override
  State<PromotionsPage> createState() => _PromotionsPageState();
}

class _PromotionsPageState extends State<PromotionsPage> {
  final _monthly = GlobalKey<MonthlyOffersSectionState>();
  List<PromotionView>? _offers;
  String? _message;
  bool _busy = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _run(_load);
  }

  Future<void> _load() async {
    final offers = await s.api.promotions(s.client!, s.clientRef, s.admin!);
    if (mounted) setState(() => _offers = offers);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      await action();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) {
        setState(() => _message = problem is ApiProblem && problem.code == 'TOO_MANY_REQUESTS'
            ? 'Tu as déjà 5 offres qui attendent un accord. Attends une réponse, ou retires-en une.' : messageFor(problem));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _create({bool referred = false}) async {
    final draft = await showDialog<Map<String, String>>(context: context,
        builder: (_) => _NewOfferDialog(alone: s.canManageGrants, referred: referred));
    if (draft == null) return;
    await _run(() async {
      final created = await s.api.createPromotion(s.client!, s.clientRef, s.admin!, draft);
      _message = created.state == 'pending'
          ? '« ${created.label} » attend l’accord d’une deuxième personne. Elle ne donne aucune réduction d’ici là.'
          : '« ${created.label} » est en ligne et inscrite au journal.';
      await _load();
    });
  }

  Future<void> _decide(PromotionView offer, bool accept) async {
    final sure = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      scrollable: true, insetPadding: const EdgeInsets.all(16),
      title: Text(accept ? 'Accorder cette offre\u00a0?' : 'Refuser cette offre\u00a0?'),
      content: Text(accept
          ? '« ${offer.label} » commencera ${offer.startsAt.isAfter(DateTime.now()) ? 'le ${_date(offer.startsAt)}' : 'tout de suite'}. Ouimoon paiera les réductions, ${francs(offer.budgetXaf)} au plus.'
          : '« ${offer.label} » ne commencera pas. Pour changer d’avis, il faudra en créer une nouvelle.'),
      actions: [
        OutlinedButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
        FilledButton.icon(onPressed: () => Navigator.pop(context, true), icon: Icon(accept ? Icons.check : Icons.close),
            label: Text(accept ? 'Accorder l’offre' : 'Refuser l’offre')),
      ],
    ));
    if (sure != true) return;
    await _run(() async {
      await s.api.decidePromotion(s.client!, s.clientRef, s.admin!, offer.id, accept: accept);
      _message = accept ? 'Offre accordée.' : 'Offre refusée.';
      await _load();
    });
  }

  Future<void> _change(PromotionView offer, String action) async {
    if (action == 'end' && offer.state != 'pending') {
      final sure = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        scrollable: true, insetPadding: const EdgeInsets.all(16),
        title: const Text('Arrêter cette offre\u00a0?'),
        content: Text('Arrêt définitif de « ${offer.label} ». Seules les réductions déjà réservées sur les courses en cours restent valables.'),
        actions: [
          OutlinedButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
          FilledButton.icon(onPressed: () => Navigator.pop(context, true), icon: const Icon(Icons.stop_circle_outlined),
              label: const Text('Arrêter l’offre')),
        ],
      ));
      if (sure != true) return;
    }
    await _run(() async {
      await s.api.changePromotion(s.client!, s.clientRef, s.admin!, offer.id, action);
      _message = switch (action) { 'pause' => 'Offre suspendue.', 'resume' => 'Offre reprise.', _ => 'Offre arrêtée.' };
      await _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final side = narrow ? 16.0 : 24.0;
    final offers = _offers;
    final spent = (offers ?? const <PromotionView>[]).fold<int>(0, (sum, o) => sum + o.spentXaf);
    final now = DateTime.now().toUtc();
    bool referred(PromotionView o) => o.kind == 'referred' && const {'pending', 'active', 'paused'}.contains(o.state) && o.endsAt.isAfter(now);
    final others = offers?.where((o) => !referred(o)).toList();
    return RefreshIndicator(onRefresh: () => Future.wait([_run(_load), ?_monthly.currentState?.load()]), color: AdminColors.ink, child: ListView(
      padding: EdgeInsets.fromLTRB(side, narrow ? 12 : 28, side, 32),
      children: [
        Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.spaceBetween, children: [
          Text('Offres de lancement', style: text.headlineSmall),
          if (s.canManagePromotions) FilledButton.icon(onPressed: _busy ? null : _create, icon: const Icon(Icons.add),
              label: const Text('Nouvelle offre')),
        ]),
        if (offers != null && offers.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6),
            child: Text('Engagé à ce jour · ${francs(spent)}',
                style: text.titleMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]))),
        const Divider(height: 24),
        MonthlyOffersSection(key: _monthly, session: s),
        const Divider(height: 20),
        const AdminHeading('Offre des filleuls', icon: Icons.group_add_outlined,
            subtitle: 'Pour ceux qui donnent le code de leur parrain.'),
        const SizedBox(height: 8),
        if (offers != null) ...[
          if (!offers.any(referred)) _ReferredOff(onStart: _busy ? null : () => _create(referred: true), mayStart: s.canManagePromotions),
          for (final offer in offers.where(referred)) ...[_card(offer), const SizedBox(height: 12)],
        ],
        const AdminHelp(title: 'Comment marche cette offre ?', child: Text(
          'La réduction s’applique toute seule aux premières courses en ville de chaque filleul. Allumée, l’application en parle '
          'aux nouveaux clients et invite chacun à partager son lien après sa première course. Suspendue ou arrêtée, elle n’en parle plus. '
          'Les bonus des parrains ne changent pas.')),
        const Divider(height: 20),
        AdminHeading('Toutes les offres', icon: Icons.local_offer_outlined,
            count: others == null ? null : '${others.length}',
            subtitle: 'Offres de l’équipe soumises à un second accord.'),
        const AdminHelp(title: 'Qui paie et qui approuve ?', child: Text(
          'Ouimoon finance les réductions. Le chauffeur garde le prix normal. Les réductions annulées ou impayées '
          'reviennent au budget. Accord du fondateur, du responsable des Finances ou de l’administrateur suppléant.')),
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 12),
            child: Semantics(liveRegion: true, child: Text(_message!))),
        const SizedBox(height: 4),
        if (offers == null && _busy) LinearProgressIndicator(color: AdminColors.ink),
        if (offers == null && !_busy) OutlinedButton.icon(onPressed: () => _run(_load),
            icon: const Icon(Icons.refresh), label: const Text('Réessayer')),
        if (others != null && others.isEmpty) _Empty(onCreate: _busy ? null : _create, mayCreate: s.canManagePromotions, first: offers!.isEmpty),
        for (final offer in others ?? const <PromotionView>[]) ...[_card(offer), const SizedBox(height: 12)],
      ],
    ));
  }

  Widget _card(PromotionView o) {
    final text = Theme.of(context).textTheme;
    final now = DateTime.now().toUtc();
    final pending = o.state == 'pending', manages = s.canManagePromotions;
    final people = [
      if (o.createdBy != null) 'Créée par : ${o.createdBy}',
      if (o.decidedBy != null && o.decidedBy != o.createdBy) '${o.state == 'refused' ? 'refusée' : 'accordée'} par : ${o.decidedBy}',
    ].join(' · ');
    final (word, urgency) = switch (o.state) {
      'pending' when !o.endsAt.isAfter(now) => ('Trop tard', Urgency.normal),
      'pending' => ('En attente d’accord', Urgency.soon),
      'refused' => ('Refusée', Urgency.normal),
      'active' when !o.endsAt.isAfter(now) => ('Terminée', Urgency.normal),
      'active' when o.spentXaf >= o.budgetXaf => ('Budget épuisé', Urgency.soon),
      'active' when o.startsAt.isAfter(now) => ('Programmée', Urgency.normal),
      'active' => ('Active', Urgency.normal),
      'paused' => ('Suspendue', Urgency.soon),
      _ => ('Arrêtée', Urgency.normal),
    };
    final share = o.budgetXaf == 0 ? 0.0 : o.spentXaf / o.budgetXaf;
    final amount = o.discountKind == 'percent' ? '−${o.discountValue} % · max. ${francs(o.maxDiscountXaf)} par course'
        : '−${francs(o.discountValue)} par course';
    final who = switch (o.kind) { 'code' => 'Code ${o.code}', 'referred' => 'Filleuls · premières courses en ville', _ => 'Nouveaux clients · premières courses' };
    final rides = '${o.ridesPerClient} course${o.ridesPerClient == 1 ? '' : 's'} par client';
    final limit = o.maxUses == null ? null : '${o.uses} / ${o.maxUses} utilisations';
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AdminColors.wash, borderRadius: AdminRadii.tile, border: Border.all(color: AdminColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // The state goes under a long name, and the code has the whole width: on a small phone it was cut in two.
        SizedBox(width: double.infinity, child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: 8, runSpacing: 6, children: [
          Text(o.label, style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          UrgencyPill(word, urgency),
        ])),
        const SizedBox(height: 2),
        Wrap(spacing: 10, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(who, style: text.bodyMedium?.copyWith(color: AdminColors.mute)),
          if (o.code != null) Tooltip(message: 'Copier le code', child: FilledButton.tonalIcon(
            icon: const Icon(Icons.copy, size: 18), label: const Text('Copier'),
            style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10)),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: o.code!));
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Code copié.')));
            },
          )),
        ]),
        const SizedBox(height: 10),
        Text(amount, style: text.titleSmall),
        Text([rides, ?limit, _period(o)].join(' · '), style: text.bodySmall?.copyWith(color: AdminColors.mute)),
        if (people.isNotEmpty) Text(people, style: text.bodySmall?.copyWith(color: AdminColors.mute)),
        const SizedBox(height: 12),
        if (pending || o.state == 'refused') Text('Budget demandé : ${francs(o.budgetXaf)} au plus', style: text.titleSmall?.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()]))
        else Semantics(
          label: 'Budget utilisé : ${francs(o.spentXaf)} sur ${francs(o.budgetXaf)}',
          child: ExcludeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ClipRRect(borderRadius: BorderRadius.circular(999), child: LinearProgressIndicator(
                value: share.clamp(0.0, 1.0), minHeight: 6, color: AdminColors.ink, backgroundColor: AdminColors.chip)),
            const SizedBox(height: 6),
            Text('${francs(o.spentXaf)} engagés sur ${francs(o.budgetXaf)} · ${o.uses} réduction${o.uses == 1 ? '' : 's'}',
                style: text.bodySmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
          ])),
        ),
        if (pending && o.mayDecide) ...[
          const SizedBox(height: 12),
          AdminActions(children: [
            if (o.endsAt.isAfter(now)) FilledButton.icon(onPressed: _busy ? null : () => _decide(o, true),
                icon: const Icon(Icons.check), label: const Text('Accorder')),
            OutlinedButton.icon(onPressed: _busy ? null : () => _decide(o, false),
                icon: const Icon(Icons.close), label: const Text('Refuser')),
          ]),
        ] else if (pending && manages) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: _busy ? null : () => _change(o, 'end'),
              icon: const Icon(Icons.undo), label: const Text('Retirer')),
        ] else if (manages && !pending && !{'ended', 'refused'}.contains(o.state)) ...[
          const SizedBox(height: 8),
          AdminActions(children: [
            if (o.state == 'active') FilledButton.tonalIcon(onPressed: _busy ? null : () => _change(o, 'pause'),
                icon: const Icon(Icons.pause), label: const Text('Suspendre')),
            if (o.state == 'paused') FilledButton.icon(onPressed: _busy ? null : () => _change(o, 'resume'),
                icon: const Icon(Icons.play_arrow), label: const Text('Reprendre')),
            OutlinedButton.icon(onPressed: _busy ? null : () => _change(o, 'end'),
                icon: const Icon(Icons.stop_circle_outlined), label: const Text('Arrêter')),
          ]),
        ],
      ]),
    );
  }

  static String _period(PromotionView o) => 'du ${_date(o.startsAt)} au ${_date(o.endsAt)}';
  static String _date(DateTime at) {
    final l = at.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(l.day)}/${two(l.month)}/${l.year}';
  }
}

/// Off: nobody has it and the app says nothing of it, until it is started here.
class _ReferredOff extends StatelessWidget {
  const _ReferredOff({required this.onStart, required this.mayStart});
  final VoidCallback? onStart;
  final bool mayStart;
  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AdminColors.wash, borderRadius: AdminRadii.tile, border: Border.all(color: AdminColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const UrgencyPill('Éteinte', Urgency.normal),
        const SizedBox(height: 8),
        Text('Personne n’a cette réduction et l’application n’en parle pas.', style: text.bodyMedium),
        if (mayStart) ...[
          const SizedBox(height: 12),
          FilledButton.icon(onPressed: onStart, icon: const Icon(Icons.power_settings_new), label: const Text('Activer')),
        ],
      ]),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.onCreate, required this.mayCreate, required this.first});
  final VoidCallback? onCreate;
  final bool mayCreate, first;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(color: AdminColors.wash, borderRadius: AdminRadii.tile),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(first ? 'Aucune offre pour l’instant' : 'Aucune autre offre', style: Theme.of(context).textTheme.titleMedium),
      if (mayCreate) ...[
        const SizedBox(height: 12),
        FilledButton.icon(onPressed: onCreate, icon: const Icon(Icons.add), label: Text(first ? 'Créer la première offre' : 'Créer une offre')),
      ],
    ]),
  );
}

/// The new offer, with its bounds checked here for the agent's comfort and again on the server.
class _NewOfferDialog extends StatefulWidget {
  const _NewOfferDialog({required this.alone, this.referred = false});
  /// The super administrator's offer starts at once; anyone else's asks for a second person.
  final bool alone;
  /// Opened from « Offre des filleuls », with what the founder chose on 1 January 2027: 50 F, 5 rides, 50 000 F.
  final bool referred;
  @override
  State<_NewOfferDialog> createState() => _NewOfferDialogState();
}

class _NewOfferDialogState extends State<_NewOfferDialog> {
  /// Chosen once: a retry after a lost answer creates nothing more.
  final _id = randomKey();
  String _kind = 'first_rides', _discount = 'percent';
  final _label = TextEditingController(text: 'Bienvenue sur Ouimoon');
  final _code = TextEditingController();
  final _value = TextEditingController(text: '50');
  final _cap = TextEditingController(text: '1000');
  final _rides = TextEditingController(text: '1');
  final _uses = TextEditingController();
  final _budget = TextEditingController(text: '200000');
  DateTime _end = DateTime.now().add(const Duration(days: 30));
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.referred) _choose('referred');
  }

  void _choose(String kind) {
    final referred = kind == 'referred';
    if (referred != (_kind == 'referred')) {
      _label.text = referred ? 'Offre des filleuls' : 'Bienvenue sur Ouimoon';
      _discount = referred ? 'amount' : 'percent';
      _value.text = '50';
      _cap.text = '1000';
      _rides.text = referred ? '5' : '1';
      _uses.clear();
      _budget.text = referred ? '50000' : '200000';
      _end = DateTime.now().add(Duration(days: referred ? 90 : 30));
    }
    _kind = kind;
    _error = null;
  }

  @override
  void dispose() {
    for (final c in [_label, _code, _value, _cap, _rides, _uses, _budget]) {
      c.dispose();
    }
    super.dispose();
  }

  int? _int(TextEditingController c) => int.tryParse(c.text.replaceAll(RegExp(r'[\s\u202f.]'), ''));

  void _submit() {
    final value = _int(_value), cap = _discount == 'percent' ? _int(_cap) : value, rides = _int(_rides), budget = _int(_budget);
    final uses = _uses.text.trim().isEmpty ? null : _int(_uses);
    final code = _code.text.replaceAll(RegExp(r'[\s-]'), '').toUpperCase(), label = _label.text.trim();
    final error = label.length < 3 || label.length > 80 ? 'Le nom affiché compte 3 à 80 caractères.'
        : _kind == 'code' && !RegExp(r'^[A-Z0-9]{4,20}$').hasMatch(code) ? 'Le code compte 4 à 20 lettres ou chiffres.'
        : value == null || (_discount == 'percent' ? value < 1 || value > 100 : value < 50 || value > 50000)
            ? (_discount == 'percent' ? 'Le pourcentage va de 1 à 100.' : 'Le montant va de 50 à 50 000\u00a0F.')
        : cap == null || cap < 50 || cap > 50000 ? 'Le plafond par course va de 50 à 50 000\u00a0F.'
        : rides == null || rides < 1 || rides > 10 ? 'De 1 à 10 courses par client.'
        : _kind == 'referred' && budget != null && budget <= maxPromotionBudgetXaf && budget < value * rides
            ? 'Le budget doit couvrir au moins un filleul\u00a0: ${francs(value * rides)}.'
        : _uses.text.trim().isNotEmpty && (uses == null || uses < 1) ? 'Le nombre d’utilisations est un nombre entier, ou vide.'
        : budget == null || budget < 1000 || budget > maxPromotionBudgetXaf ? 'Le budget va de 1 000 à 500 000\u00a0F.'
        : null;
    if (error != null) { setState(() => _error = error); return; }
    final end = DateTime(_end.year, _end.month, _end.day, 23, 59).toUtc();
    Navigator.pop(context, {
      'promotionId': _id, 'kind': _kind, 'code': _kind == 'code' ? code : '', 'label': label, 'discountKind': _discount,
      'discountValue': '$value', 'maxDiscountXaf': '$cap', 'ridesPerClient': '$rides', 'maxUses': uses == null ? '' : '$uses',
      'budgetXaf': '$budget', 'startsAt': '', 'endsAt': end.toIso8601String(),
    });
  }

  Future<void> _pickEnd() async {
    final now = DateTime.now();
    final picked = await showDatePicker(context: context, initialDate: _end, firstDate: now, lastDate: now.add(const Duration(days: 365)),
        helpText: 'Dernier jour de l’offre');
    if (picked != null) setState(() => _end = picked);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final vertical = MediaQuery.sizeOf(context).width < 400 * MediaQuery.textScalerOf(context).scale(14) / 14;
    Widget field(TextEditingController c, String label, {String? suffix, bool digits = true, String? helper}) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TextField(controller: c, keyboardType: digits ? TextInputType.number : TextInputType.text,
          inputFormatters: digits ? [FilteringTextInputFormatter.digitsOnly] : null,
          decoration: InputDecoration(labelText: label, suffixText: suffix, helperText: helper, helperMaxLines: 5)),
    );
    return AlertDialog(
      insetPadding: const EdgeInsets.all(16),
      title: Text(widget.referred ? 'Activer l’offre des filleuls' : 'Nouvelle offre'),
      content: SizedBox(width: 440, child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!widget.referred) ...[
          SegmentedButton<String>(direction: vertical ? Axis.vertical : Axis.horizontal,
            segments: const [
              ButtonSegment(value: 'first_rides', label: Text('Premières courses')),
              ButtonSegment(value: 'code', label: Text('Code promo')),
              ButtonSegment(value: 'referred', label: Text('Filleuls')),
            ],
            selected: {_kind}, showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _choose(v.first)),
          ),
          const SizedBox(height: 6),
        ],
        Text(switch (_kind) {
          'code' => 'Saisie dans « Offres et codes promo ».',
          'referred' => 'Automatique sur les premières courses en ville de ceux qui ont donné le code de leur parrain.',
          _ => 'Automatique sur les premières courses des nouveaux clients.',
        },
            style: text.bodySmall?.copyWith(color: AdminColors.mute)),
        if (_kind == 'code') Padding(padding: const EdgeInsets.only(top: 12), child: TextField(controller: _code,
            textCapitalization: TextCapitalization.characters, maxLength: 20,
            decoration: const InputDecoration(labelText: 'Code (ex. LANCEMENT)', counterText: ''))),
        field(_label, 'Nom affiché aux clients', digits: false),
        if (_kind != 'referred') const SizedBox(height: 16),
        if (_kind != 'referred') SegmentedButton<String>(direction: vertical ? Axis.vertical : Axis.horizontal,
          segments: const [
            ButtonSegment(value: 'percent', label: Text('Pourcentage')),
            ButtonSegment(value: 'amount', label: Text('Montant fixe')),
          ],
          selected: {_discount}, showSelectedIcon: false,
          onSelectionChanged: (v) => setState(() => _discount = v.first),
        ),
        field(_value, _discount == 'percent' ? 'Réduction' : 'Réduction par course', suffix: _discount == 'percent' ? '%' : 'F',
            helper: _kind == 'referred' ? 'Reste à 50\u00a0F : à ce montant, de faux comptes ne rapportent presque rien. Au-delà, un tricheur y gagne.' : null),
        if (_discount == 'percent') field(_cap, 'Plafond par course', suffix: 'F'),
        field(_rides, 'Courses par client', helper: 'De 1 à 10'),
        if (_kind != 'referred') field(_uses, 'Nombre total d’utilisations (facultatif)', helper: 'Vide : seul le budget limite l’offre.'),
        field(_budget, 'Budget total payé par Ouimoon', suffix: 'F', helper: '500 000\u00a0F maximum. Arrêt automatique au plafond.'),
        const SizedBox(height: 12),
        OutlinedButton.icon(onPressed: _pickEnd, icon: const Icon(Icons.event_outlined),
            label: Text('Jusqu’au ${_end.day.toString().padLeft(2, '0')}/${_end.month.toString().padLeft(2, '0')}/${_end.year}')),
        if (!widget.alone) const Padding(padding: EdgeInsets.only(top: 12),
            child: AdminNotice('L’offre attendra l’accord d’une deuxième personne.')),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 12),
            child: Semantics(liveRegion: true, child: AdminNotice(_error!, urgent: true))),
      ]))),
      actions: [
        OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton.icon(onPressed: _submit, icon: Icon(widget.alone ? Icons.publish : Icons.send_outlined),
            label: Text(!widget.alone ? 'Demander l’accord' : widget.referred ? 'Activer l’offre' : 'Mettre en ligne')),
      ],
    );
  }
}
