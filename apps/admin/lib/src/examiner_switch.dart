import 'package:flutter/material.dart';

import 'agent_session.dart';
import 'admin_api.dart' show ApiProblem;
import 'email_budget_page.dart' show doualaMoment;
import 'models.dart';

/// Founder, 25 December 2026 (« Compte d'examen isolé »): on the sheet of an account, his switch for the account that Google
/// Play's examiner opens. The server decides: only an ordinary active account, with nothing under way nor money.
class ExaminerSwitch extends StatefulWidget {
  const ExaminerSwitch({super.key, required this.session, required this.accountId});
  final AgentSession session;
  final String accountId;
  @override
  State<ExaminerSwitch> createState() => _ExaminerSwitchState();
}

class _ExaminerSwitchState extends State<ExaminerSwitch> {
  ExaminerState? _state;
  String? _problem;
  bool _busy = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run(null));
  }

  /// [on]: null reads only.
  Future<void> _run(bool? on) async {
    if (_busy || !mounted) return;
    setState(() { _busy = true; _problem = null; });
    try {
      final read = await s.api.examiner(s.client!, s.clientRef, s.admin!, widget.accountId, on: on);
      if (mounted) setState(() => _state = read);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (!mounted) return;
      setState(() => _problem = problem is ApiProblem && problem.code == 'EXAMINER_NOT_POSSIBLE'
          ? 'Ce compte ne peut pas devenir un compte d’examen pour l’instant.' : messageFor(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _ask(bool on) async {
    final ok = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: Text(on ? 'En faire un compte d’examen ?' : 'Éteindre le compte d’examen ?'),
      content: Text(on
          ? 'Dans Ouimoon Chauffeur, cette personne verra les écrans du chauffeur avec une course simulée. Le serveur lui refusera '
              'toute vraie course, tout voyage et tout argent, dans les deux applications.'
          : 'Ce compte redevient un compte ordinaire tout de suite : la démonstration disparaît de son téléphone.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(on ? 'Allumer' : 'Éteindre')),
      ],
    ));
    if (ok == true) await _run(on);
  }

  static const _why = {
    'SELF': 'C’est ton propre compte.',
    'TEAM': 'C’est un membre de l’équipe.',
    'DRIVER': 'C’est un vrai chauffeur.',
    'NOT_ACTIVE': 'Ce compte n’est pas actif.',
    'BUSY': 'Une course, un voyage ou un paiement est en cours.',
    'MONEY': 'Ce compte a de l’argent dans Ouimoon.',
  };

  @override
  Widget build(BuildContext context) {
    final state = _state, blocked = state?.blockedBy;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SwitchListTile(
        key: const Key('compte-examen'),
        contentPadding: EdgeInsets.zero,
        title: const Text('Compte d’examen (Google Play)'),
        subtitle: Text([
          state?.examiner == true
              ? 'Allumé${state!.changedAt == null ? '' : ' le ${doualaMoment(state.changedAt!)}'} : course simulée, aucune vraie course ni argent.'
              : 'Pour l’examinateur de Google : il voit une course simulée, sans vraie course ni argent.',
          if (blocked != null) 'Impossible ici : ${_why[blocked]}',
        ].join(' ')),
        value: state?.examiner ?? false,
        onChanged: _busy || state == null || (blocked != null && !state.examiner) ? null : _ask,
      ),
      if (_problem != null) Semantics(liveRegion: true, child: Text(_problem!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
      if (_problem != null && state == null) Align(alignment: Alignment.centerLeft,
          child: TextButton(onPressed: _busy ? null : () => _run(null), child: const Text('Réessayer'))),
    ]);
  }
}
