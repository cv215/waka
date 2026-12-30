import 'package:flutter/material.dart';

import 'admin_api.dart' show ApiProblem;
import 'admin_theme.dart';
import 'agent_session.dart';
import 'controls_forms.dart';
import 'controls_models.dart';
import 'controls_words.dart';
import 'email_budget_page.dart' show doualaMoment;
import 'provider_rates.dart';
import 'statistics_page.dart' show grouped;

/// Founder, 21 December 2026: « laisse moi la main pour decider depuis cet espace quand l'activer et à combien et met aussi
/// d'autres fonctionnalité du style dans le mode admin pour que je puisse avoir une main mise total sur l'app ». The state of
/// the whole app first, each part with its own button; nothing leaves without a confirmation that says what it changes.
class ControlsPage extends StatefulWidget {
  const ControlsPage({super.key, required this.session, this.now});
  final AgentSession session;
  final DateTime Function()? now;
  @override
  State<ControlsPage> createState() => _ControlsPageState();
}

class _ControlsPageState extends State<ControlsPage> {
  ControlsView? _view;
  PricesView? _prices;
  RatesView? _rates;
  /// Why the payment fees could not be read: the rest of the page works without them.
  String? _ratesProblem;
  String? _problem;
  /// What happened, said in the part where the button is: the page is long and its top may be out of sight.
  (String, String)? _said;
  ControlChange? _pending;
  String? _pendingPart, _form;
  bool _loading = false, _busy = false, _all = false;
  int _generation = 0;
  AgentSession get s => widget.session;
  DateTime get _now => (widget.now ?? DateTime.now)().toUtc();

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Only the last reading is shown, whatever order the answers come back in. [quiet]: after a change, whose words stay.
  Future<void> _load({bool quiet = false}) async {
    final generation = ++_generation;
    setState(() { _loading = true; if (!quiet) { _problem = null; _said = null; } });
    try {
      final rates = _readRates();
      final read = await Future.wait<Object>([
        s.api.controls(s.client!, s.clientRef, s.admin!), s.api.prices(s.client!, s.clientRef, s.admin!), rates]);
      final (fees, unread) = await rates;
      if (mounted && generation == _generation) {
        setState(() {
          _view = read[0] as ControlsView; _prices = read[1] as PricesView; _rates = fees; _ratesProblem = unread; _problem = null;
        });
      }
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted && generation == _generation) setState(() => _problem = readingMessage(problem));
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  /// A provider that answers nonsense never takes the pause buttons away.
  Future<(RatesView?, String?)> _readRates() async {
    try {
      return (await s.api.providerRates(s.client!, s.clientRef, s.admin!), null);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      return (null, readingMessage(problem));
    }
  }

  Future<bool> _confirm(String title, List<String> lines, String action) async => await showDialog<bool>(context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440), child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final line in [...lines, 'C’est inscrit au journal.'])
            Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(line)),
        ]))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Retour')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
        ],
      )) == true;

  /// The same key as long as he sends the same change again: a lost answer is never applied twice.
  Future<void> _change(String part, ControlChange change) => _send(part, change.after(_pending));

  Future<void> _send(String part, ControlChange change) async {
    if (_busy) return;
    // A reading under way must not put the former state back.
    _generation++;
    setState(() { _busy = true; _loading = false; _said = null; _pending = change; _pendingPart = part; });
    try {
      final (view, prices, rates) = await s.api.change(s.client!, s.clientRef, s.admin!, change);
      if (mounted) {
        setState(() {
          _view = view ?? _view;
          _prices = prices ?? _prices;
          _rates = rates ?? _rates;
          _pending = null;
          _form = null;
          _said = (part, change.done);
        });
        // Neither the price list nor the rates carry the history; new prices change what is left of a ride.
        if (change.prices || change.rates) await _load(quiet: true);
      }
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      final uncertain = problem is ApiProblem && problem.uncertain;
      if (mounted) {
        setState(() {
          _said = (part, controlsMessage(problem, rates: change.rates));
          // A clear refusal ends this attempt; only an unknown outcome keeps its key for « Réessayer ».
          if (!uncertain) _pending = null;
        });
        if (!uncertain) await _load(quiet: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _open(String? form) => setState(() { _form = form; _said = null; });

  // ---- The services ----

  Future<void> _service(String code, bool open) async {
    final words = serviceWords[code]!;
    final ok = await _confirm(open ? 'Rouvrir : ${words.name} ?' : 'Mettre en pause : ${words.name} ?', [
      open ? 'C’est de nouveau possible pour tout le monde, dans les secondes qui suivent.' : words.held,
      if (!open) 'L’application dit que c’est en pause, sans donner de date. Écris un message si ça doit durer.',
    ], open ? 'Rouvrir' : 'Mettre en pause');
    if (!ok || !mounted) return;
    await _change('services', ControlChange.service(randomKey(), code, paused: !open,
        done: '${words.name} : ${open ? 'ouvert à nouveau' : 'en pause'}.',
        what: '${words.name}, ${open ? 'rouvrir' : 'mettre en pause'}'));
  }

  // ---- The subscription ----

  Future<void> _subscribe(SubscriptionChoice choice) async {
    final now = _view!.subscription, started = now.started(_now);
    final price = francs(choice.priceXaf), trial = daysLabel(choice.trialDays);
    final List<String> lines;
    if (started) {
      final until = now.startsAt!.add(Duration(days: choice.trialDays));
      final longer = until.isAfter(now.trialUntil!) && until.isAfter(_now);
      lines = [
        if (choice.priceXaf != now.priceXaf) 'Le prix passe de ${francs(now.priceXaf)} à $price pour les prochains paiements. Une '
            'période déjà payée ne change pas.',
        if (longer) 'L’essai gratuit de tous va jusqu’au ${doualaDay(until)}. Les jours déjà payés viennent après.'
        else if (choice.trialDays > now.trialDays) '$trial d’essai pour les prochains chauffeurs et ceux encore en essai.'
        else if (choice.trialDays < now.trialDays) '$trial d’essai pour les prochains chauffeurs. L’essai déjà promis reste : personne ne '
            'perd de jours${now.trialUntil!.isAfter(_now) ? ' (jusqu’au ${doualaDay(now.trialUntil!)})' : ''}.',
        if (choice.priceXaf != now.priceXaf || longer) 'Les chauffeurs particuliers sont prévenus par notification.',
      ];
    } else {
      final start = choice.startsAt ?? _now;
      lines = [
        'L’abonnement commence ${choice.startsAt == null ? 'tout de suite' : 'le ${doualaDay(start)}'} : $price pour 30 jours.',
        'Chaque chauffeur particulier a d’abord $trial d’essai gratuit, jusqu’au '
            '${doualaDay(start.add(Duration(days: choice.trialDays)))}.',
        'Ensuite, sans abonnement payé, il ne reçoit plus de nouvelle course. Une course en cours va jusqu’à sa fin.',
        'Les taxis ne paient jamais. Les particuliers sont prévenus par notification.',
      ];
    }
    final ok = await _confirm(now.active ? 'Changer l’abonnement ?' : 'Allumer l’abonnement ?', lines, now.active ? 'Changer' : 'Allumer');
    if (!ok || !mounted) return;
    await _change('subscription', ControlChange.subscription(randomKey(), active: true, priceXaf: choice.priceXaf,
        trialDays: choice.trialDays, startsAt: started ? null : choice.startsAt,
        done: now.active ? 'Abonnement changé : $price, $trial d’essai.' : 'Abonnement allumé : $price pour 30 jours.',
        what: 'abonnement à $price'));
  }

  Future<void> _stopSubscription() async {
    final now = _view!.subscription;
    final ok = await _confirm('Éteindre l’abonnement ?', [
      now.started(_now) ? 'Les chauffeurs particuliers conduisent à nouveau sans payer, tout de suite. Ils sont prévenus par notification.'
          : 'Il ne commencera pas le ${doualaDay(now.startsAt!)}. Les chauffeurs particuliers continuent sans payer et sont prévenus.',
      'Si tu le rallumes plus tard, tout le monde repart avec un essai entier.',
      if (now.paidPeriods > 0) 'Les jours déjà payés sont gardés (${now.paidPeriods == 1 ? '1 chauffeur' : '${grouped(now.paidPeriods)} chauffeurs'}) : '
          'ils reprennent après cet essai. Rien n’est remboursé automatiquement.',
    ], 'Éteindre');
    if (!ok || !mounted) return;
    await _change('subscription', ControlChange.subscription(randomKey(), active: false, priceXaf: now.priceXaf, trialDays: now.trialDays,
        done: 'Abonnement éteint : personne ne paie.', what: 'éteindre l’abonnement'));
  }

  // ---- The prices ----

  Future<void> _sell(PricesPreview preview) async {
    final trip = preview.after.length > 1 ? 1 : 0, before = preview.before[trip], after = preview.after[trip];
    final ok = await _confirm('Mettre ces prix en vente ?', [
      'Places partagées ${percentLabel(preview.seatPercent)}, VIP ${percentLabel(preview.vipPercent)}.',
      'Pour ${after.label} : la place passe de ${francs(before.seat)} à ${francs(after.seat)}, le VIP de ${francs(before.vip)} à '
          '${francs(after.vip)}.',
      'Un prix déjà affiché ou une course en cours ne change pas.',
    ], 'Mettre en vente');
    if (!ok || !mounted) return;
    await _change('prices', ControlChange.sell(randomKey(), preview.from, preview.seatPercent, preview.vipPercent,
        done: 'Nouveaux prix en vente.', what: 'places ${percentLabel(preview.seatPercent)}, VIP ${percentLabel(preview.vipPercent)}'));
  }

  Future<void> _restorePrices() async {
    final ok = await _confirm('Revenir aux prix d’avant ?', const [
      'Les prix vendus avant le dernier changement reviennent pour les prochaines courses.',
      'Un prix déjà affiché ou une course en cours ne change pas.',
    ], 'Revenir');
    if (!ok || !mounted) return;
    await _change('prices', ControlChange.restorePrices(randomKey(), _prices!.version,
        done: 'Les prix d’avant sont de nouveau en vente.', what: 'revenir aux prix d’avant'));
  }

  /// Those of [firstPricesVersion], however many changes came after.
  Future<void> _firstPrices() async {
    final ok = await _confirm('Revenir aux prix du 30 décembre ?', const [
      'Les prix du 30 décembre 2026 reviennent pour les prochaines courses : 580\u00a0F la place et 900\u00a0F le VIP pour 4,5 km.',
      'Un prix déjà affiché ou une course en cours ne change pas.',
    ], 'Revenir');
    if (!ok || !mounted) return;
    await _change('prices', ControlChange.firstPrices(randomKey(), _prices!.version,
        done: 'Les prix du 30 décembre sont de nouveau en vente.', what: 'revenir aux prix du 30 décembre'));
  }

  // ---- The messages and the Android versions ----

  Future<void> _write(MessageDraft draft) async {
    final ok = await _confirm('Envoyer ce message ?', [
      '« ${draft.fr} »',
      if (draft.en != null) '« ${draft.en} »',
      'Pour : ${audienceWords(draft.audience).toLowerCase()}.',
      if (draft.shown) 'En haut de l’application pendant ${daysLabel(draft.days)}.',
      if (draft.push) draft.tone == 'important'
          ? 'Une notification part tout de suite vers tous les téléphones inscrits, même la nuit.'
          : 'Une notification part vers les personnes qui les acceptent, entre 8 h et 21 h.',
      'Un message envoyé ne se corrige pas : il se retire.',
    ], 'Envoyer');
    if (!ok || !mounted) return;
    await _change('message', ControlChange.message(randomKey(), fr: draft.fr, en: draft.en, audience: draft.audience, tone: draft.tone,
        shown: draft.shown, push: draft.push, days: draft.days, done: 'Message envoyé.', what: 'envoyer le message'));
  }

  Future<void> _withdraw(ControlMessage message) async {
    final ok = await _confirm('Retirer ce message ?', [
      '« ${message.fr} »',
      'Il disparaît de l’application dans la minute. Les notifications déjà reçues restent sur les téléphones.',
    ], 'Retirer');
    if (!ok || !mounted) return;
    await _change('message', ControlChange.withdraw(randomKey(), message.id, done: 'Message retiré.', what: 'retirer le message'));
  }

  Future<void> _versions(String app, int minimum, int latest) async {
    final now = _view!.build(app);
    final ok = await _confirm('Changer les versions de ${appName(app)} ?', [
      if (minimum > now.minimum) 'Les téléphones Android sous la version $minimum ne peuvent plus utiliser ${appName(app)} avant de l’avoir '
          'mise à jour. Vérifie que la version $latest est bien publiée sur le Play Store.'
      else if (minimum > 0) 'Les téléphones Android sous la version $minimum doivent se mettre à jour pour continuer.',
      if (latest > minimum) 'Sous la version $latest, l’application propose la mise à jour sans l’imposer.',
      'Le site et l’iPhone ne sont pas concernés.',
    ], 'Changer');
    if (!ok || !mounted) return;
    await _change('android', ControlChange.android(randomKey(), app, minimum, latest, done: 'Versions de ${appName(app)} enregistrées.',
        what: 'versions de ${appName(app)}'));
  }

  // ---- The payment provider ----

  Future<void> _applyRates(ProviderRates rates) async {
    final view = _rates!;
    // Written by hand, and the same as today: it is « Garder », and it says so.
    if (rates.code == view.inForce.code) return _keepRates();
    String both(WithdrawalPrice mtn, WithdrawalPrice orange) =>
        mtn.words == orange.words ? mtn.words : '${mtn.words} par MTN et ${orange.words} par Orange';
    final ok = await _confirm('Appliquer ces frais ?', [
      'Retirer ses gains coûtera ${both(rates.earningsMtn!, rates.earningsOrange!)}, dès le prochain retrait.',
      'Retirer son crédit coûtera ${both(rates.creditMtn!, rates.creditOrange!)}.',
      'Les retraits déjà demandés et les prix des courses ne changent pas.',
    ], 'Appliquer');
    if (!ok || !mounted) return;
    await _change('rates', ControlChange.applyRates(randomKey(), view.version, rates.code,
        done: 'Nouveaux frais appliqués, dès le prochain retrait.', what: 'nouveaux frais'));
  }

  Future<void> _keepRates() async {
    final view = _rates!, notice = view.notice!, next = notice.rates;
    final ok = await _confirm('Garder les frais actuels ?', [
      'Les retraits coûtent la même chose qu’avant. Si ${view.provider} prend plus, c’est Ouimoon qui paie la différence.',
      if (next != null) ...rateEffects(view.provider, view.inForce, next),
      next != null ? 'Une alerte reviendra si ${view.provider} change encore ses frais.' : 'Une alerte reviendra si l’écart grandit, ou s’il touche autre chose.',
    ], 'Garder');
    if (!ok || !mounted) return;
    await _change('rates', ControlChange.keepRates(randomKey(), notice.id, done: 'Frais gardés comme avant.', what: 'garder les frais'));
  }

  // ---- The page ----

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final side = narrow ? 16.0 : 24.0;
    final view = _view, prices = _prices, rates = _rates;
    final held = [for (final service in view?.services ?? const <ServiceControl>[]) if (service.paused) serviceWords[service.service]!.name];
    return RefreshIndicator(onRefresh: _load, color: AdminColors.ink, child: SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(side, narrow ? 12 : 28, side, 32),
      // Not a lazy list: a form half written must not be lost when it leaves the screen.
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('Interrupteurs', style: text.headlineSmall)),
          IconButton(tooltip: 'Actualiser', onPressed: _loading || _busy ? null : _load, icon: const Icon(Icons.refresh)),
        ]),
        const SizedBox(height: 2),
        Text('Les courses en cours et les prix déjà acceptés restent inchangés.',
            style: text.bodyMedium?.copyWith(color: AdminColors.mute)),
        const SizedBox(height: 10),
        SizedBox(height: 2, child: _loading || _busy ? const LinearProgressIndicator(minHeight: 2) : null),
        if (_problem != null) Padding(padding: const EdgeInsets.only(top: 10),
            child: Semantics(liveRegion: true, child: Text(_problem!))),
        if (view == null && !_loading) Padding(padding: const EdgeInsets.only(top: 8),
            child: Align(alignment: Alignment.centerLeft, child: OutlinedButton(onPressed: _load, child: const Text('Réessayer')))),
        if (view != null && prices != null) ...[
          if (held.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: _Banner('En pause : ${held.join(', ')}')),
          // A change to decide comes before everything else.
          if (rates?.notice != null) Padding(padding: const EdgeInsets.only(top: 14), child: _providerRates(rates!)),
          const SizedBox(height: 14),
          AdminColumns(minWidth: 322, children: [
            _services(view),
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _subscription(view),
              const SizedBox(height: 12),
              _android(view),
            ]),
          ]),
          const SizedBox(height: 12),
          _priceList(prices),
          const SizedBox(height: 12),
          if (rates == null) ...[_tile('rates', 'Frais de paiement', [
            Text(_ratesProblem ?? 'Lecture en cours.', style: text.bodyMedium),
            Text('Les autres réglages de cette page fonctionnent.', style: text.bodySmall),
            _buttons([OutlinedButton(onPressed: _loading || _busy ? null : _load, child: _label(Icons.refresh, 'Relire les frais'))]),
          ]), const SizedBox(height: 12)]
          else if (rates.notice == null) ...[_providerRates(rates), const SizedBox(height: 12)],
          AdminColumns(minWidth: 322, children: [
            _messages(view),
            _history(view),
          ]),
        ],
      ]),
    ));
  }

  Widget _tile(String part, String title, List<Widget> children) => AdminPanel(
    key: ValueKey('controls-$part'), gap: 0, children: [
      AdminHeading(title, icon: switch (part) {
          'subscription' => Icons.event_repeat_outlined,
          'services' => Icons.tune_rounded,
          'prices' => Icons.sell_outlined,
          'rates' => Icons.percent_rounded,
          'message' => Icons.campaign_outlined,
          _ => Icons.phone_android_outlined,
        }),
      const Divider(height: 24),
      ...children,
      if (_said?.$1 == part) Padding(padding: const EdgeInsets.only(top: 12),
          child: Semantics(liveRegion: true, child: Text(_said!.$2, style: Theme.of(context).textTheme.titleSmall))),
      if (_pending != null && _pendingPart == part && !_busy) Padding(padding: const EdgeInsets.only(top: 8), child: Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(onPressed: () => _send(part, _pending!), child: Text('Réessayer : ${_pending!.what}')))),
    ],
  );

  Widget _buttons(List<Widget> buttons) => Padding(padding: const EdgeInsets.only(top: 12),
      child: AdminActions(children: buttons));

  Widget _label(IconData icon, String label) => Row(mainAxisSize: MainAxisSize.min, children: [
    Icon(icon, size: 18), const SizedBox(width: 8), Flexible(child: Text(label)),
  ]);

  Widget _subscription(ControlsView view) {
    final text = Theme.of(context).textTheme;
    final now = view.subscription, started = now.started(_now), price = francs(now.priceXaf);
    final drivers = now.privateDrivers;
    return _tile('subscription', 'Abonnement des chauffeurs particuliers', [
      Row(children: [
        Icon(now.active ? started ? Icons.check_circle_outline : Icons.schedule : Icons.power_settings_new_rounded,
            size: 20, color: now.active && started ? AdminColors.green : AdminColors.mute),
        const SizedBox(width: 8),
        Expanded(child: Text(!now.active ? 'Éteint' : started ? 'Allumé : $price pour 30 jours' : 'Commence le ${doualaDay(now.startsAt!)}',
            style: text.titleLarge)),
      ]),
      const SizedBox(height: 4),
      Text(!now.active ? 'Les particuliers peuvent conduire gratuitement.'
          : !started ? '$price pour 30 jours, après ${daysLabel(now.trialDays)} d’essai gratuit pour tous.'
          : _now.isBefore(now.trialUntil!) ? 'Essai gratuit pour tous jusqu’au ${doualaDay(now.trialUntil!)}, puis abonnement obligatoire.'
          : 'Sans abonnement payé, un particulier ne reçoit plus de course.', style: text.bodyMedium),
      const SizedBox(height: 4),
      Text('${drivers == 0 ? 'Aucun chauffeur particulier validé' : drivers == 1 ? '1 chauffeur particulier validé'
          : '${grouped(drivers)} chauffeurs particuliers validés'}'
          '${now.active ? ', ${grouped(now.paidPeriods)} à jour de paiement' : ''}. Les taxis ne paient jamais.', style: text.bodySmall),
      if (_form == 'subscription') SubscriptionForm(current: now, started: started, now: _now, busy: _busy, onSubmit: _subscribe,
          onClose: () => _open(null))
      else _buttons([
        FilledButton(onPressed: _busy ? null : () => _open('subscription'),
            child: _label(now.active ? Icons.edit_outlined : Icons.power_settings_new, now.active ? 'Changer' : 'Allumer l’abonnement')),
        if (now.active) OutlinedButton(onPressed: _busy ? null : _stopSubscription, child: _label(Icons.power_settings_new, 'Éteindre')),
      ]),
    ]);
  }

  Widget _services(ControlsView view) {
    final text = Theme.of(context).textTheme;
    Widget row(String code) {
      final service = view.service(code), words = serviceWords[code]!;
      return SwitchListTile(
        key: ValueKey('service-$code'),
        contentPadding: EdgeInsets.zero,
        value: !service.paused,
        onChanged: _busy ? null : (open) => _service(code, open),
        title: Text(words.name),
        subtitle: Text(service.paused ? 'En pause depuis le ${doualaMoment(service.changedAt!)}, heure de Douala' : words.use,
            style: service.paused ? text.bodySmall?.copyWith(color: AdminColors.amber, fontWeight: FontWeight.w600) : text.bodySmall),
      );
    }
    return _tile('services', 'Services', [
      for (final (i, code) in controlServices.indexed) ...[
        if (i > 0) const Divider(),
        row(code),
      ],
    ]);
  }

  Widget _priceList(PricesView prices) {
    final text = Theme.of(context).textTheme, at = prices.changedAt;
    return _tile('prices', 'Prix des courses en ville', [
      Text(at == null ? 'Tarifs initiaux du 30 décembre 2026.' : 'Changés le ${doualaMoment(at)}, heure de Douala.',
          style: text.bodySmall),
      const SizedBox(height: 10),
      PriceTable(trips: prices.trips),
      if (_form == 'prices') PricesForm(key: ValueKey('prices-form-${prices.version}'), session: s, version: prices.version, busy: _busy,
          onSell: _sell, onClose: () => _open(null))
      else _buttons([
        FilledButton(onPressed: _busy ? null : () => _open('prices'), child: _label(Icons.edit_outlined, 'Changer les prix')),
        if (prices.previousVersion != null && prices.previousVersion != prices.version) OutlinedButton(onPressed: _busy ? null : _restorePrices,
            child: _label(Icons.undo, 'Revenir aux prix d’avant')),
        if (prices.version != firstPricesVersion && prices.previousVersion != firstPricesVersion) OutlinedButton(
            onPressed: _busy ? null : _firstPrices, child: _label(Icons.history, 'Prix du 30 décembre')),
      ]),
    ]);
  }

  /// Founder, 30 December 2026: « Prévenir, je valide ». The difference first, with what it costs him, then his two answers.
  Widget _providerRates(RatesView rates) {
    final text = Theme.of(context).textTheme, small = text.bodySmall;
    final notice = rates.notice, next = notice?.rates, name = rates.provider, form = _form == 'rates';
    const patience = Duration(hours: 6);
    final read = rates.readAt, mute = rates.listSilentSince, fees = rates.feesSilentSince;
    // Nothing read must never look like good news.
    final silent = rates.listed && (mute != null && _now.difference(mute) > patience || read != null && _now.difference(read) > patience);
    final unsaid = rates.compared && fees != null && _now.difference(fees) > patience;
    final watched = !rates.listed ? (rates.compared ? '$name ne publie pas ses frais : ils sont comparés sur chaque paiement.'
            : '$name ne publie pas ses frais et ne dit pas ce qu’il prend : aucune alerte n’est possible. Regarde-les dans ton compte $name, '
                'et écris-les ici s’ils changent.')
        : silent ? (read == null ? 'Ouimoon n’arrive pas à lire les frais de $name depuis le ${doualaMoment(mute!)}, heure de Douala. Regarde-les dans ton compte $name.'
            : '$name ne donne plus ses frais depuis le ${doualaMoment(read)}, heure de Douala.')
        : read == null ? 'Premier relevé dans l’heure.' : 'Relevés chez $name le ${doualaMoment(read)}, heure de Douala.';
    return _tile('rates', 'Frais de $name', [
      if (notice != null) ...[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(color: AdminColors.amberWash, borderRadius: AdminRadii.tile),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.warning_amber_rounded, color: AdminColors.amber),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(next != null ? '$name a changé ses frais' : '$name a pris un montant inattendu',
                  style: text.titleSmall?.copyWith(color: AdminColors.amber)),
              const SizedBox(height: 4),
              for (final line in next != null ? rateEffects(name, rates.inForce, next) : [
                '${francs(notice.taken)} pris sur un ${notice.incoming ? 'paiement' : 'retrait'} de ${francs(notice.amount)} par '
                    '${notice.method == 'cm.mtn' ? 'MTN' : 'Orange'}, au lieu de ${francs(notice.expected)}.',
                rates.listed && read != null && !silent ? 'Sa liste de frais ne l’annonce pas : demande-lui pourquoi, ou écris ses nouveaux frais.'
                    : 'Regarde ses frais dans ton compte $name : s’ils ont changé, écris-les ici.',
              ]) Text(line, style: text.bodyMedium),
              const SizedBox(height: 4),
              Text('Repéré le ${doualaMoment(notice.foundAt)}, heure de Douala. Rien ne change sans ta réponse.', style: small),
            ])),
          ]),
        ),
        if (next != null && !next.usable) Padding(padding: const EdgeInsets.only(top: 12), child: Text(
            tooHighWords(name, next),
            style: text.titleSmall?.copyWith(color: AdminColors.red))),
        if (silent) Padding(padding: const EdgeInsets.only(top: 12), child: Text(watched, style: text.titleSmall?.copyWith(color: AdminColors.amber))),
      ] else Text(watched, style: silent || !rates.listed && !rates.compared ? text.titleSmall?.copyWith(color: AdminColors.amber) : small),
      if (unsaid) Padding(padding: const EdgeInsets.only(top: 6), child: Text(
          '$name ne dit plus ce qu’il prend sur chaque opération, depuis le ${doualaMoment(fees)}, heure de Douala.',
          style: text.titleSmall?.copyWith(color: AdminColors.amber))),
      if (!form) ...[
        RatesTable(provider: name, now: rates.inForce, next: next),
        RidesLeft(rides: rates.rides, provider: name),
        _buttons([
          if (next != null && next.usable) FilledButton(onPressed: _busy ? null : () => _applyRates(next),
              child: _label(Icons.check_rounded, 'Appliquer ces frais')),
          if (notice != null) OutlinedButton(onPressed: _busy ? null : _keepRates, child: _label(Icons.block_rounded, 'Garder les frais actuels')),
          OutlinedButton(onPressed: _busy ? null : () => _open('rates'), child: _label(Icons.edit_outlined, 'Écrire d’autres frais')),
        ]),
      ] else RatesForm(key: ValueKey('rates-form-${rates.version}'), session: s, view: rates, busy: _busy, onApply: _applyRates, onClose: () => _open(null)),
    ]);
  }

  Widget _messages(ControlsView view) {
    final text = Theme.of(context).textTheme;
    return _tile('message', 'Message à tout le monde', [
      Text('Bandeau, notification ou les deux.', style: text.bodySmall),
      if (_form == 'message') MessageForm(pushesLeft: view.pushesLeftToday, pushConfigured: view.pushConfigured, busy: _busy,
          onSubmit: _write, onClose: () => _open(null))
      else _buttons([FilledButton(onPressed: _busy ? null : () => _open('message'), child: _label(Icons.edit_outlined, 'Écrire un message'))]),
      for (final message in _all ? view.messages : view.messages.take(3))
        Padding(padding: const EdgeInsets.only(top: 14), child: _message(message)),
      if (!_all && view.messages.length > 3) OutlinedButton(
          onPressed: () => setState(() => _all = true), child: _label(Icons.expand_more, 'Voir les ${view.messages.length} messages')),
    ]);
  }

  Widget _message(ControlMessage message) {
    final text = Theme.of(context).textTheme;
    final reached = message.push == 'none' ? null : message.push == 'waiting' ? 'notifications en cours'
        : '${grouped(message.pushSent)} notification${message.pushSent > 1 ? 's' : ''} sur ${grouped(message.pushPeople)}';
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(message.fr, style: text.titleSmall),
        Text([
          audienceWords(message.audience),
          if (message.state == 'withdrawn') 'retiré'
          else if (message.shown) message.state == 'shown' ? 'affiché jusqu’au ${doualaDay(message.endsAt)}' : 'plus affiché',
          ?reached,
          doualaMoment(message.createdAt),
        ].join(' · '), style: text.bodySmall),
      ])),
      if (message.live) TextButton(
          style: TextButton.styleFrom(backgroundColor: AdminColors.chip),
          onPressed: _busy ? null : () => _withdraw(message), child: _label(Icons.remove_circle_outline, 'Retirer')),
    ]);
  }

  Widget _android(ControlsView view) {
    final text = Theme.of(context).textTheme;
    Widget row(String app) {
      final build = view.build(app), form = 'android-$app';
      return Padding(padding: const EdgeInsets.only(top: 12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(appName(app), style: text.titleSmall),
            Text(build.latest == 0 ? 'Pas encore réglé : aucune mise à jour demandée.'
                : build.minimum == 0 ? 'Dernière version : ${build.latest}. Aucune mise à jour obligatoire.'
                : 'Dernière version : ${build.latest}. Obligatoire sous la ${build.minimum}.', style: text.bodySmall),
          ])),
          if (_form != form) OutlinedButton(onPressed: _busy ? null : () => _open(form), child: _label(Icons.tune, 'Régler')),
        ]),
        if (_form == form) VersionsForm(key: ValueKey(form), current: build, busy: _busy,
            onSubmit: (minimum, latest) => _versions(app, minimum, latest), onClose: () => _open(null)),
      ]));
    }
    return _tile('android', 'Versions Android', [
      Text('À chaque publication, saisis le code de version Play Console.', style: text.bodySmall),
      for (final app in controlApps) row(app),
    ]);
  }

  Widget _history(ControlsView view) {
    final text = Theme.of(context).textTheme;
    return AdminPanel(children: [
      const AdminHeading('Derniers changements', icon: Icons.history),
      Text('Encore ${view.changesLeftToday} changement${view.changesLeftToday > 1 ? 's' : ''} possible${view.changesLeftToday > 1 ? 's' : ''} aujourd’hui.', style: text.bodySmall),
      if (view.changes.isEmpty) Text('Aucun changement pour l’instant.', style: text.bodyMedium),
      for (final line in view.changes) ...[
        const Divider(),
        Text(changeWords(line), style: text.bodyMedium),
        Text(doualaMoment(line.changedAt), style: text.bodySmall),
      ],
    ]);
  }
}

class _Banner extends StatelessWidget {
  const _Banner(this.words);
  final String words;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    decoration: BoxDecoration(color: AdminColors.amberWash, borderRadius: AdminRadii.tile),
    child: Row(children: [
      Icon(Icons.pause_circle_outline, color: AdminColors.amber),
      const SizedBox(width: 10),
      Expanded(child: Text(words, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: AdminColors.amber))),
    ]),
  );
}
