import 'package:flutter/material.dart';

import 'account_id.dart';
import 'admin_api.dart' show ApiProblem;
import 'admin_theme.dart';
import 'agent_session.dart';
import 'email_budget_page.dart' show doualaMoment;
import 'examiner_switch.dart';
import 'models.dart';

/// Founder, 19 December 2026 (« Les 4 corrections »): the sheet of one account, found by its identifier (the person reads
/// it in Ouimoon, Compte, Mes données), with « Suspendre le compte » and « Lever la suspension ». Each needs a reason and
/// a confirmation; the server decides who may (never oneself nor the founder; the team is the founder's) and writes every
/// decision and every reading to the journal. With [known], the sheet of « Personnes » already read it: no identifier to
/// type, and [onChanged] says what a decision made of the account.
class AccountSheetCard extends StatefulWidget {
  const AccountSheetCard({super.key, required this.session, this.known, this.onChanged});
  final AgentSession session;
  final AccountSheet? known;
  final ValueChanged<AccountSheet>? onChanged;
  @override
  State<AccountSheetCard> createState() => _AccountSheetCardState();
}

/// One decision sent: kept while its outcome is unknown, so that trying again with the same reason sends the same key.
typedef _Pending = ({String account, bool lift, String reason, String key});

class _AccountSheetCardState extends State<AccountSheetCard> {
  final _id = TextEditingController();
  late AccountSheet? _sheet = widget.known;
  String? _problem, _done;
  bool _busy = false;
  _Pending? _pending;
  AgentSession get s => widget.session;

  @override
  void dispose() {
    _id.dispose();
    super.dispose();
  }

  /// The identifier as typed or pasted: spaces and the invisible break marks of a copied line removed, in lower case.
  static String? _identifier(String typed) {
    final value = typed.replaceAll(RegExp(r'[\s​]'), '').toLowerCase();
    return uuidPattern.hasMatch(value) ? value : null;
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _problem = null; _done = null; });
    try {
      await action();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _problem = _messageFor(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _messageFor(Object problem) {
    if (problem is ApiProblem) {
      switch (problem.code) {
        case 'RESOURCE_NOT_FOUND':
          return 'Aucun compte à ton niveau avec cet identifiant. Vérifie-le avec la personne ; un compte de l’équipe ne se '
              'consulte que par le fondateur.';
        case 'SELF_SUSPENSION_FORBIDDEN':
          return 'Tu ne peux pas suspendre ton propre compte.';
        case 'FOUNDER_PROTECTED':
          return 'Le compte du fondateur ne peut pas être suspendu.';
        case 'FOUNDER_ONLY':
          return 'Cette suspension a été décidée par le fondateur : lui seul peut la lever.';
        case 'ALREADY_SUSPENDED':
          return 'Ce compte est déjà suspendu. La fiche est à jour.';
        case 'NOT_SUSPENDED':
          return 'Ce compte n’est plus suspendu. La fiche est à jour.';
        case 'ACCOUNT_NOT_ACTIVE':
          return 'Ce compte est fermé et attend sa suppression : il n’ouvre déjà plus rien.';
        case 'TOO_MANY_REQUESTS':
          return 'Tu as déjà pris 30 décisions de ce type en 24 heures. Demande au fondateur s’il faut aller plus loin.';
        case 'REASON_INVALID':
        case 'INVALID_REQUEST':
          return 'Écris un motif de 1 à $accountReasonMax caractères, sans caractère invisible.';
      }
    }
    return messageFor(problem);
  }

  void _open() {
    final account = _identifier(_id.text);
    if (account == null) {
      setState(() => _problem = 'Identifiant incomplet : 36 caractères, chiffres, lettres de a à f et tirets, par exemple '
          '3f2a6b1c-8d4e-4f5a-9b7c-1d2e3f4a5b6c.');
      return;
    }
    // The sheet of the account asked for, or none: never the previous one under a new identifier.
    setState(() => _sheet = null);
    _run(() async {
      final sheet = await s.api.accountSheet(s.client!, s.clientRef, s.admin!, account);
      if (mounted) setState(() => _sheet = sheet);
    });
  }

  Future<void> _decide(AccountSheet sheet, {required bool lift}) async {
    final reason = await showDialog<String>(context: context, builder: (_) => _SuspensionDialog(lift: lift, sheet: sheet));
    if (reason == null || !mounted) return;
    final pending = _pending;
    final key = pending != null && pending.account == sheet.accountId && pending.lift == lift && pending.reason == reason
        ? pending.key : randomKey();
    _pending = (account: sheet.accountId, lift: lift, reason: reason, key: key);
    await _run(() async {
      try {
        final after = await s.api.decideSuspension(s.client!, s.clientRef, s.admin!, sheet.accountId, key, reason, lift: lift);
        _pending = null;
        if (mounted) {
          setState(() {
            _sheet = after;
            _done = lift ? 'Suspension levée. Le compte est actif ; la personne se reconnecte.' : 'Compte suspendu. Toutes ses '
                'connexions sont coupées.';
          });
          widget.onChanged?.call(after);
        }
      } on ApiProblem catch (problem) {
        // A definite answer: a new attempt is a new decision. Unknown (no reliable answer): the same key is kept.
        if (!problem.uncertain) _pending = null;
        // Already done by somebody else, or no longer possible: the sheet is read again so that it shows the truth.
        if ({'ALREADY_SUSPENDED', 'NOT_SUSPENDED', 'FOUNDER_ONLY', 'ACCOUNT_NOT_ACTIVE'}.contains(problem.code)) {
          try {
            final fresh = await s.api.accountSheet(s.client!, s.clientRef, s.admin!, sheet.accountId);
            if (mounted) {
              setState(() => _sheet = fresh);
              widget.onChanged?.call(fresh);
            }
          } on Object {
            // The refusal says enough; the sheet stays as it was read.
          }
        }
        rethrow;
      }
    });
  }

  static String _stateLabel(String state) => switch (state) {
    'suspended' => 'Suspendu',
    'closing' => 'Fermé, en attente de suppression',
    _ => 'Actif',
  };

  static String? _blockedText(String? blocked) => switch (blocked) {
    'SELF' => 'C’est ton propre compte : personne ne peut suspendre son propre compte.',
    'FOUNDER' => 'Compte du fondateur : il ne peut pas être suspendu.',
    'FOUNDER_DECISION' => 'Cette suspension a été décidée par le fondateur : lui seul peut la lever.',
    'CLOSING' => 'Ce compte est fermé et attend sa suppression : il n’ouvre déjà plus rien.',
    _ => null,
  };

  static String _decisionLine(AccountDecision d) =>
      '${d.suspends ? 'Suspendu' : 'Suspension levée'} le ${doualaMoment(d.at)} par ${d.by}'
      '${d.reason == null ? '' : ' : ${d.reason}'}';

  static String _engagements(AccountSheet sheet) {
    String plural(int n, String one, String many) => '$n ${n > 1 ? many : one}';
    return 'En cours : ${plural(sheet.rides, 'course', 'courses')}, ${plural(sheet.voyages, 'voyage', 'voyages')}, '
        '${plural(sheet.payments, 'paiement ou retrait', 'paiements ou retraits')}.';
  }

  @override
  Widget build(BuildContext context) {
    final sheet = _sheet;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final busyNow = sheet?.rides != 0 || sheet?.voyages != 0 || sheet?.payments != 0;
    return AdminPanel(gap: 6, children: [
      if (widget.known != null) Text('État du compte', style: theme.textTheme.titleMedium)
      else ...[
      Text('Fiche d’un compte', style: theme.textTheme.titleMedium),
      Text('Chaque lecture est inscrite au journal.', style: theme.textTheme.bodySmall),
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: TextField(
          controller: _id, enabled: !_busy, autocorrect: false, onChanged: (_) => setState(() {}), onSubmitted: (_) => _open(),
          decoration: const InputDecoration(labelText: 'Identifiant du compte', hintText: '3f2a6b1c-8d4e-4f5a-9b7c-1d2e3f4a5b6c'),
        )),
        FilledButton(onPressed: _busy || _id.text.trim().isEmpty ? null : _open, child: const Text('Afficher la fiche')),
      ]),
      const AdminHelp(title: 'Où trouver l’identifiant ?', child: Text('La personne le trouve dans Ouimoon, sous Compte puis Mes données.')),
      ],
      if (sheet != null) ...[
        if (widget.known == null) ...[AccountIdLine(sheet.accountId), const SizedBox(height: 8)],
        Wrap(spacing: 12, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(sheet.suspended ? Icons.block : sheet.state == 'closing' ? Icons.hourglass_bottom : Icons.check_circle_outline,
                size: 18, color: sheet.suspended ? AdminColors.red : AdminColors.ink),
            const SizedBox(width: 6),
            Flexible(child: Text(_stateLabel(sheet.state), style: theme.textTheme.titleSmall?.copyWith(
                color: sheet.suspended ? AdminColors.red : AdminColors.ink))),
          ]),
          if (sheet.driver) const Text('Chauffeur'),
          if (sheet.team) const Text('Membre de l’équipe'),
        ]),
        if (sheet.suspension != null) AdminNotice(_decisionLine(sheet.suspension!), urgent: true),
        Text(_engagements(sheet)),
        if (busyNow)
          const AdminNotice('Une suspension n’arrête pas une course ou un voyage déjà en route, et ne touche jamais à l’argent du compte. '
              'Suis-les jusqu’au bout avec les outils habituels.'),
        if (_blockedText(sheet.blockedBy) case final blocked?) AdminNotice(blocked),
        if (sheet.mayDecide) Padding(padding: const EdgeInsets.only(top: 8), child: Align(alignment: Alignment.centerLeft,
            child: sheet.suspended
                ? FilledButton(onPressed: _busy ? null : () => _decide(sheet, lift: true), child: const Text('Lever la suspension'))
                : FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: scheme.error, foregroundColor: scheme.onError),
                    onPressed: _busy ? null : () => _decide(sheet, lift: false), child: const Text('Suspendre le compte')))),
        // Founder, 25 December 2026: he alone, never shown to the assistance.
        if (s.canManageGrants) ExaminerSwitch(key: ValueKey('examen-${sheet.accountId}'), session: s, accountId: sheet.accountId),
        if (sheet.history.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('Historique', style: theme.textTheme.titleSmall),
          for (final d in sheet.history) Text(_decisionLine(d), style: theme.textTheme.bodySmall),
        ],
      ],
      if (_done != null) Padding(padding: const EdgeInsets.only(top: 8),
          child: Semantics(liveRegion: true, child: Text(_done!))),
      if (_problem != null) Padding(padding: const EdgeInsets.only(top: 8),
          child: Semantics(liveRegion: true, child: Text(_problem!, style: TextStyle(color: scheme.error)))),
    ]);
  }
}

/// The reason, then a confirmation: what a suspension cuts is said before it is sent. Pops the reason, trimmed, or null.
class _SuspensionDialog extends StatefulWidget {
  const _SuspensionDialog({required this.lift, required this.sheet});
  final bool lift;
  final AccountSheet sheet;
  @override
  State<_SuspensionDialog> createState() => _SuspensionDialogState();
}

class _SuspensionDialogState extends State<_SuspensionDialog> {
  final _reason = TextEditingController();
  bool _confirmed = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  bool get _valid {
    final text = _reason.text.trim();
    return text.isNotEmpty && text.runes.length <= accountReasonMax;
  }

  @override
  Widget build(BuildContext context) {
    final lift = widget.lift;
    final scheme = Theme.of(context).colorScheme;
    final length = _reason.text.trim().runes.length;
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      title: Text(lift ? 'Lever la suspension' : 'Suspendre le compte'),
      content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 480), child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(lift
              ? 'Le compte redevient actif. Les anciennes connexions restent coupées : la personne se reconnecte.'
              : 'Toutes les connexions de ce compte sont coupées tout de suite, sur tous ses appareils. Il ne peut plus demander '
                  'de course, réserver, payer, retirer ni proposer un dossier de chauffeur, et ne reçoit plus de course. Une course '
                  'ou un voyage déjà en route continue ; l’argent du compte n’est jamais touché.'),
          const SizedBox(height: 12),
          TextField(
            controller: _reason, minLines: 2, maxLines: 5, onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: lift ? 'Motif de la levée' : 'Motif de la suspension',
              helperMaxLines: 8, errorMaxLines: 4,
              hintText: lift ? 'Vérifié avec la personne au téléphone' : 'Plaintes répétées de passagers, à vérifier avec lui',
              helperText: 'Visible par l’équipe seulement, jamais par la personne. $length / $accountReasonMax caractères.',
              errorText: length > accountReasonMax ? 'Au plus $accountReasonMax caractères.' : null,
            ),
          ),
          if (!lift)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero, controlAffinity: ListTileControlAffinity.leading, value: _confirmed,
              onChanged: (value) => setState(() => _confirmed = value ?? false),
              title: const Text('Je confirme la suspension de ce compte.'),
            ),
        ],
      ))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(
          style: lift ? null : FilledButton.styleFrom(backgroundColor: scheme.error, foregroundColor: scheme.onError),
          onPressed: _valid && (lift || _confirmed) ? () => Navigator.pop(context, _reason.text.trim()) : null,
          child: Text(lift ? 'Lever la suspension' : 'Suspendre'),
        ),
      ],
    );
  }
}
