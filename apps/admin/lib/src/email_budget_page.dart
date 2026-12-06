import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'admin_api.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'models.dart';
import 'statistics_page.dart' show dayLabel, grouped;

/// About 0,35 $ for 1 000 e-mails (founder, 6 December 2026), in cents.
const emailCentsPerThousand = 35;

/// The most a volume can cost: [perDay] e-mails every day for [days] days, in cents, rounded to the nearest cent.
int emailCostCents(int perDay, int days) => (perDay * days * emailCentsPerThousand + 500) ~/ 1000;

/// « 52,50 $ », « 105 $ »: dollars as French writes them, the sign kept with its figure.
String dollars(int cents) {
  final rest = cents % 100;
  return '${grouped(cents ~/ 100)}${rest == 0 ? '' : ',${rest.toString().padLeft(2, '0')}'}\u00a0\$';
}

const _weekdays = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];
String _two(int n) => n.toString().padLeft(2, '0');

/// « dimanche 13 décembre à 09:00 »: a moment at Douala's time (UTC+1 all year), whatever the browser's own zone.
String doualaMoment(DateTime value) {
  final d = value.toUtc().add(const Duration(hours: 1));
  return '${_weekdays[d.weekday - 1]} ${dayLabel(d)} à ${_two(d.hour)}:${_two(d.minute)}';
}

/// The alert banner's words (brief 6, 6 December 2026), in the present tense.
const emailBudgetNear = 'Le budget d’e-mails approche de sa limite (80\u202f%).';
const emailBudgetReached = 'Limite atteinte : les codes de connexion et d’inscription sont refusés. Monte le budget si besoin.';
/// Review 8 (L-3): the hard ceiling of the last 24 hours, which no raise lifts.
const emailBudgetCeiling = 'Plafond de 10\u202f000 e-mails sur 24 h atteint : les codes de connexion et d’inscription sont '
    'refusés, et une hausse n’y change rien. Il se libère au fil des heures.';

/// One short line for a work list: what the budget counts against its limits.
String emailUsageLine(EmailBudgetView b) =>
    'Heure : ${grouped(b.usedHour)} sur ${grouped(b.perHour)} · 24 h : ${grouped(b.usedDay)} sur ${grouped(b.perDay)}';

/// The budget's refusals, in the agent's words; anything else as everywhere in the administration.
String emailBudgetMessage(Object error, {bool raise = false, bool end = false}) {
  if (error is ApiProblem && error.uncertain) {
    if (raise) return 'Pas de réponse fiable du serveur. Touche « Réessayer la hausse » : elle ne sera pas appliquée deux fois.';
    if (end) return 'Pas de réponse fiable du serveur. Touche à nouveau « Revenir à la normale » : le refaire ne change rien.';
  }
  if (error is ApiProblem && !error.uncertain) {
    if (raise && (error.status == 429 || error.code == 'RATE_LIMITED')) {
      return 'Hausse refusée pour l’instant : 5 hausses par jour au plus par membre, et le fondateur doit pouvoir être prévenu. '
          '${_retryIn(error.retryAfter)}';
    }
    final text = switch (error.code) {
      AdminApi.budgetChanged => 'Le budget a changé entre-temps : vérifie la hausse en cours avant de recommencer.',
      'BUDGET_OUT_OF_RANGE' => 'Choisis un nombre entier d’e-mails par jour, de 1\u202f001 à 10\u202f000.',
      'ACTION_NOT_ALLOWED' => 'Ton compte n’a pas l’accès « Budget d’e-mails ». Seul le fondateur peut le donner.',
      'IDEMPOTENCY_KEY_REUSED' => 'Cette hausse ne correspond plus à la tentative précédente. Vérifie le nombre et la durée, '
          'puis confirme à nouveau.',
      _ => null,
    };
    if (text != null) return text;
    if (raise && error.status == 400) {
      return 'Demande refusée : choisis 24 heures, 7 jours ou 30 jours, et un nombre entier d’e-mails par jour.';
    }
  }
  return messageFor(error);
}

/// The server's Retry-After in words; without it, « plus tard ».
String _retryIn(Duration? wait) {
  if (wait == null) return 'Réessaie plus tard.';
  final seconds = wait.inSeconds;
  if (seconds <= 60) return 'Réessaie dans une minute.';
  if (seconds < 3600) return 'Réessaie dans ${(seconds + 59) ~/ 60} minutes.';
  final hours = math.max(1, (seconds + 1800) ~/ 3600);
  return hours == 1 ? 'Réessaie dans environ une heure.' : 'Réessaie dans environ $hours heures.';
}

/// A raise asked, kept with its key while its answer is unknown: retried as it was confirmed, never applied twice.
class _Pending {
  const _Pending(this.key, this.perDay, this.duration);
  final String key, duration;
  final int perDay;
}

/// Founder, 6 December 2026, « Budget d'e-mails »: « Garder 1 000 par jour, permettre depuis l'admin de le passer
/// au-dessus en cas de besoin », « 10 000 par jour au plus », « Durée choisie à chaque fois ». For the super administrator
/// and whoever he gave the function to; every raise and every return to normal is audited and e-mailed to the founder.
class EmailBudgetPage extends StatefulWidget {
  const EmailBudgetPage({super.key, required this.session});
  final AgentSession session;
  @override
  State<EmailBudgetPage> createState() => _EmailBudgetPageState();
}

class _EmailBudgetPageState extends State<EmailBudgetPage> {
  final _perDay = TextEditingController();
  String _duration = '24h';
  EmailBudgetView? _view;
  String? _message, _fieldError;
  bool _loading = false, _busy = false;
  _Pending? _pending;
  int _generation = 0;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _perDay.dispose();
    super.dispose();
  }

  /// Only the last reading is shown, whatever order the answers come back in.
  Future<void> _load({bool keepMessage = false}) async {
    final generation = ++_generation;
    setState(() { _loading = true; if (!keepMessage) _message = null; });
    try {
      final view = await s.api.emailBudget(s.client!, s.clientRef, s.admin!);
      if (mounted && generation == _generation) setState(() => _view = view);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted && generation == _generation) setState(() => _message = emailBudgetMessage(problem));
    } finally {
      if (mounted && generation == _generation) setState(() => _loading = false);
    }
  }

  (int, int) _range(EmailBudgetView view) =>
      (math.max(minRaisePerDay, view.defaultPerDay + 1), math.min(maxRaisePerDay, view.maxPerDay));

  /// The number typed, when it is a whole number within the range; null otherwise.
  int? _typed(EmailBudgetView view) {
    final n = int.tryParse(_perDay.text.trim());
    final (low, high) = _range(view);
    return n != null && n >= low && n <= high ? n : null;
  }

  Future<void> _ask() async {
    final view = _view;
    if (view == null || _busy) return;
    final perDay = _typed(view);
    if (perDay == null) {
      final (low, high) = _range(view);
      setState(() => _fieldError = 'Un nombre entier de ${grouped(low)} à ${grouped(high)}.');
      return;
    }
    final duration = _duration, days = emailBudgetDurationDays[duration]!, label = emailBudgetDurations[duration]!;
    final current = view.raise;
    final ok = await _confirm(title: 'Monter le budget d’e-mails ?', action: 'Monter le budget', lines: [
      '${grouped(perDay)} e-mails par jour, soit ${grouped(hourlyLimitFor(perDay))} par heure au plus.',
      'Pendant $label, à partir de maintenant.',
      if (current != null)
        'Remplace la hausse en cours (${grouped(current.perDay)} par jour jusqu’au ${doualaMoment(current.until)}).',
      'Coût au pire : environ ${dollars(emailCostCents(perDay, days))} sur $label '
          '(${dollars(emailCostCents(perDay, 30))} par mois à ce rythme).',
      'Le fondateur reçoit un e-mail qui dit qui a monté le budget et à combien. C’est inscrit au journal.',
    ]);
    if (ok != true || !mounted) return;
    // The same key as long as the agent sends the same raise again: a lost answer is never applied twice.
    final pending = _pending;
    final key = pending != null && pending.perDay == perDay && pending.duration == duration ? pending.key : randomKey();
    await _send(_Pending(key, perDay, duration));
  }

  Future<void> _send(_Pending pending) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; _pending = pending; });
    try {
      final view = await s.api.raiseEmailBudget(s.client!, s.clientRef, s.admin!, pending.key, pending.perDay, pending.duration);
      if (mounted) {
        setState(() {
          _view = view;
          _pending = null;
          _perDay.clear();
          _message = 'Budget monté à ${grouped(view.perDay)} e-mails par jour (${grouped(view.perHour)} par heure) jusqu’au '
              '${doualaMoment(view.raise!.until)}, heure de Douala.';
        });
      }
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) {
        setState(() {
          _message = emailBudgetMessage(problem, raise: true);
          // A clear refusal ends this attempt; only an unknown outcome keeps its key for « Réessayer la hausse ».
          if (!(problem is ApiProblem && problem.uncertain)) _pending = null;
        });
      }
      // Review 5, L3: the answer shows another raise (or none). The key is dropped above and the page shows today's budget,
      // so the agent checks it before asking again, instead of retrying a key that will always give this answer.
      if (mounted && problem is ApiProblem && problem.code == AdminApi.budgetChanged) await _load(keepMessage: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _end() async {
    final view = _view;
    if (view == null || _busy) return;
    final over = view.usedDay >= view.defaultPerDay || view.usedHour >= view.defaultPerHour;
    final ok = await _confirm(title: 'Revenir à la normale ?', action: 'Revenir à la normale', lines: [
      'Le budget redevient ${grouped(view.defaultPerHour)} e-mails par heure et ${grouped(view.defaultPerDay)} par jour, tout de suite.',
      if (over) 'Plus d’e-mails que cela sont déjà partis : les suivants attendront que de la place se libère.',
      'Le fondateur en est prévenu par e-mail. C’est inscrit au journal.',
    ]);
    if (ok != true || !mounted) return;
    setState(() { _busy = true; _message = null; });
    try {
      await s.api.endEmailBudgetRaise(s.client!, s.clientRef, s.admin!);
      if (mounted) {
        setState(() => _message = 'Le budget est revenu à la normale : ${grouped(view.defaultPerHour)} e-mails par heure, '
            '${grouped(view.defaultPerDay)} par jour.');
      }
      await _load(keepMessage: true);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _message = emailBudgetMessage(problem, end: true));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool?> _confirm({required String title, required String action, required List<String> lines}) =>
      showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
            children: [for (final line in lines) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(line))])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Retour')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
        ],
      ));

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final side = narrow ? 16.0 : 24.0;
    final view = _view, pending = _pending;
    return RefreshIndicator(onRefresh: _load, color: AdminColors.ink, child: ListView(
      padding: EdgeInsets.fromLTRB(side, narrow ? 12 : 28, side, 32),
      children: [
        Row(children: [
          Expanded(child: Text('Budget d’e-mails', style: text.headlineSmall)),
          IconButton(tooltip: 'Actualiser', onPressed: _loading || _busy ? null : _load, icon: const Icon(Icons.refresh)),
        ]),
        const SizedBox(height: 2),
        Text('Les e-mails qu’Ouimoon envoie : codes de connexion et de mot de passe, invitations, suppressions de compte. '
            '${view == null ? '' : 'D’habitude ${grouped(view.defaultPerHour)} par heure et ${grouped(view.defaultPerDay)} par jour. '}'
            'Chaque hausse et chaque retour à la normale sont inscrits au journal et signalés au fondateur par e-mail.',
            style: text.bodyMedium?.copyWith(color: AdminColors.mute)),
        const SizedBox(height: 10),
        SizedBox(height: 2, child: _loading || _busy ? const LinearProgressIndicator(minHeight: 2) : null),
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 10),
            child: Semantics(liveRegion: true, child: Text(_message!))),
        if (pending != null && !_busy) Padding(padding: const EdgeInsets.only(top: 8), child: OutlinedButton(
            onPressed: () => _send(pending),
            child: Text('Réessayer la hausse : ${grouped(pending.perDay)} par jour, ${emailBudgetDurations[pending.duration]}'))),
        if (view == null && !_loading) Padding(padding: const EdgeInsets.only(top: 8),
            child: Align(alignment: Alignment.centerLeft, child: OutlinedButton(onPressed: _load, child: const Text('Réessayer')))),
        if (view != null) ...[
          if (view.alert != null) ...[const SizedBox(height: 14), _AlertBanner(view: view)],
          const SizedBox(height: 16),
          _Usage(view: view),
          const SizedBox(height: 16),
          _RaiseInForce(view: view, onEnd: _busy ? null : _end),
          const SizedBox(height: 16),
          _form(context, view),
        ],
      ],
    ));
  }

  Widget _form(BuildContext context, EmailBudgetView view) {
    final text = Theme.of(context).textTheme;
    final (low, high) = _range(view);
    final perDay = _typed(view);
    final days = emailBudgetDurationDays[_duration]!;
    return _Panel(children: [
      Text('Monter le budget', style: text.titleMedium),
      const SizedBox(height: 4),
      Text('Pour un pic prévu (lancement, campagne) ou quand la limite bloque des codes de connexion. Une nouvelle hausse '
          'remplace celle en cours.', style: text.bodySmall),
      const SizedBox(height: 14),
      TextField(
        controller: _perDay,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
        onChanged: (_) => setState(() => _fieldError = null),
        decoration: InputDecoration(labelText: 'E-mails par jour', hintText: 'Par exemple 3000', errorText: _fieldError,
            helperText: 'De ${grouped(low)} à ${grouped(high)}'),
      ),
      const SizedBox(height: 10),
      Semantics(liveRegion: true, child: Text(perDay == null
          ? 'La limite par heure sera le cinquième du jour.'
          : 'Soit ${grouped(hourlyLimitFor(perDay))} par heure au plus. Coût au pire : environ '
              '${dollars(emailCostCents(perDay, 30))} par mois à ce rythme (environ 0,35\u00a0\$ les 1\u202f000 e-mails).',
          style: text.bodyMedium)),
      const SizedBox(height: 14),
      Text('Durée', style: text.labelMedium?.copyWith(color: AdminColors.mute)),
      const SizedBox(height: 6),
      SegmentedButton<String>(
        showSelectedIcon: false,
        segments: [for (final d in emailBudgetDurations.entries) ButtonSegment(value: d.key, label: Text(d.value))],
        selected: {_duration},
        onSelectionChanged: _busy ? null : (chosen) => setState(() => _duration = chosen.first),
      ),
      if (perDay != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(
          'Sur ${emailBudgetDurations[_duration]} : environ ${dollars(emailCostCents(perDay, days))} au plus.', style: text.bodySmall)),
      const SizedBox(height: 16),
      FilledButton(onPressed: _busy ? null : _ask, child: const Text('Monter le budget')),
    ]);
  }
}

/// A light tile holding one block of the page.
class _Panel extends StatelessWidget {
  const _Panel({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
    decoration: const BoxDecoration(color: AdminColors.wash, borderRadius: AdminRadii.tile),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
  );
}

/// 80 % or the limit reached: said in words, the colour only adds to them. Review 5, M3: « reached » is the ordinary limit
/// (90 % of the whole), where sign-in and sign-up codes are already refused; both sentences say what is true now.
class _AlertBanner extends StatelessWidget {
  const _AlertBanner({required this.view});
  final EmailBudgetView view;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final reached = view.alert == 'reached';
    final (fg, bg) = reached ? (AdminColors.red, AdminColors.redWash) : (AdminColors.amber, AdminColors.amberWash);
    return Semantics(liveRegion: true, container: true, child: Container(
      key: const ValueKey('email-budget-alert'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: bg, borderRadius: AdminRadii.tile),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(reached ? Icons.error_outline : Icons.warning_amber_rounded, color: fg),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(view.ceilingReached ? emailBudgetCeiling : reached ? emailBudgetReached : emailBudgetNear,
              style: text.titleSmall?.copyWith(color: fg, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(emailUsageLine(view), style: text.bodySmall?.copyWith(color: AdminColors.ink,
              fontFeatures: const [FontFeature.tabularFigures()])),
        ])),
      ]),
    ));
  }
}

/// What the budget counts over the last hour and the last 24 hours, against the limits in force.
class _Usage extends StatelessWidget {
  const _Usage({required this.view});
  final EmailBudgetView view;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return _Panel(children: [
      Text('Utilisation', style: text.titleMedium),
      const SizedBox(height: 2),
      Text(view.raise == null
          ? 'Limites habituelles : ${grouped(view.perHour)} par heure, ${grouped(view.perDay)} par jour.'
          : 'Limites relevées : ${grouped(view.perHour)} par heure, ${grouped(view.perDay)} par jour.', style: text.bodySmall),
      const SizedBox(height: 12),
      _UsageBar(label: 'Dernière heure', used: view.usedHour, limit: view.perHour),
      const SizedBox(height: 14),
      _UsageBar(label: 'Dernières 24 heures', used: view.usedDay, limit: view.perDay),
    ]);
  }
}

class _UsageBar extends StatelessWidget {
  const _UsageBar({required this.label, required this.used, required this.limit});
  final String label;
  final int used, limit;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final share = used / limit, percent = used * 100 ~/ limit;
    final color = share >= 1 ? AdminColors.red : share >= 0.8 ? AdminColors.amber : AdminColors.ink;
    const figures = [FontFeature.tabularFigures()];
    return MergeSemantics(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(child: Text(label, style: text.titleSmall)),
        Text('$percent\u202f%', style: text.titleSmall?.copyWith(color: share >= 0.8 ? color : null, fontFeatures: figures)),
      ]),
      const SizedBox(height: 6),
      ExcludeSemantics(child: ClipRRect(borderRadius: BorderRadius.circular(5), child: LinearProgressIndicator(
          value: share.clamp(0.0, 1.0), minHeight: 10, color: color, backgroundColor: AdminColors.chip))),
      const SizedBox(height: 4),
      Text('${grouped(used)} envoyés sur ${grouped(limit)} permis', style: text.bodySmall?.copyWith(fontFeatures: figures)),
    ]));
  }
}

/// The raise in force, with who decided it (a post, never an address) and until when, at Douala's time.
class _RaiseInForce extends StatelessWidget {
  const _RaiseInForce({required this.view, required this.onEnd});
  final EmailBudgetView view;
  final VoidCallback? onEnd;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final raise = view.raise;
    if (raise == null) {
      return _Panel(children: [
        Text('Aucune hausse en cours', style: text.titleMedium),
        const SizedBox(height: 2),
        Text('Les limites habituelles s’appliquent.', style: text.bodySmall),
      ]);
    }
    return _Panel(children: [
      Text('Hausse en cours', style: text.titleMedium),
      const SizedBox(height: 6),
      Text('${grouped(raise.perDay)} par jour · ${grouped(raise.perHour)} par heure', style: text.titleLarge),
      const SizedBox(height: 4),
      Text('Jusqu’au ${doualaMoment(raise.until)}, heure de Douala.', style: text.bodyMedium),
      const SizedBox(height: 2),
      Text('Décidée par : ${raise.by}, le ${doualaMoment(raise.at)}, pour ${emailBudgetDurations[raise.duration]}.',
          style: text.bodySmall),
      const SizedBox(height: 12),
      Align(alignment: Alignment.centerLeft, child: OutlinedButton(onPressed: onEnd, child: const Text('Revenir à la normale'))),
    ]);
  }
}
