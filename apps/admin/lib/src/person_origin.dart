import 'package:flutter/material.dart';

import 'admin_theme.dart';
import 'agent_session.dart';
import 'governance_pages.dart' show shortDate;
import 'people.dart';

/// K119 (founder, 1 January 2027: those who came with a prospector's code « n'auront pas de parrains […] sauf avis contraire de
/// ma part », person by person): where somebody comes from, and the button that gives them a sponsor. The founder's alone.
class PersonOriginCard extends StatelessWidget {
  const PersonOriginCard({super.key, required this.session, required this.accountId, required this.who, required this.origin, required this.onGiven});
  final AgentSession session;
  final String accountId, who;
  final PersonOrigin origin;
  final ValueChanged<String> onGiven;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, o = origin;
    final came = o.prospectedAt;
    return AdminPanel(children: [
      const AdminHeading('D’où vient cette personne', icon: Icons.signpost_outlined),
      if (came != null) Text('Inscription avec le code de ${o.prospector ?? 'un ancien prospecteur'}, le ${shortDate(came)}.', style: text.bodyMedium)
      else Text('Aucun code de prospecteur.', style: text.bodyMedium),
      if (o.sponsor != null) Text('Parrain : ${o.sponsor}, depuis le ${shortDate(o.sponsoredAt!)}${o.given ? ', donné par toi' : ''}.', style: text.bodyMedium)
      else Text('Aucun parrain.', style: text.bodyMedium),
      if (o.mayGive) AdminActions(children: [
        OutlinedButton.icon(
          onPressed: () async {
            final sponsor = await showDialog<String>(context: context, builder: (_) => _GiveSponsorDialog(session: session, accountId: accountId, who: who));
            if (sponsor != null) onGiven(sponsor);
          },
          icon: const Icon(Icons.person_add_alt_outlined), label: const Text('Lui donner un parrain')),
      ]),
    ]);
  }
}

/// Two steps in one window: the code, then the name it belongs to, before giving it for good.
class _GiveSponsorDialog extends StatefulWidget {
  const _GiveSponsorDialog({required this.session, required this.accountId, required this.who});
  final AgentSession session;
  final String accountId, who;
  @override
  State<_GiveSponsorDialog> createState() => _GiveSponsorDialogState();
}

class _GiveSponsorDialogState extends State<_GiveSponsorDialog> {
  final _code = TextEditingController();
  SponsorName? _found;
  String? _problem;
  bool _busy = false;
  AgentSession get s => widget.session;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _send({required bool give}) async {
    final code = _code.text.replaceAll(RegExp(r'\s'), '').toUpperCase();
    if (!RegExp(r'^[A-HJ-NP-Z2-9]{8}$').hasMatch(code)) {
      setState(() => _problem = 'Un code de parrain a 8 lettres et chiffres. À 6 caractères, c’est un code de prospecteur.');
      return;
    }
    setState(() { _busy = true; _problem = null; });
    try {
      final sponsor = await s.api.sponsor(s.client!, s.clientRef, s.admin!, widget.accountId, code, give: give);
      if (!mounted) return;
      if (give) {
        Navigator.pop(context, sponsor.name ?? 'Compte sans nom');
      } else {
        setState(() => _found = sponsor);
      }
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _problem = messageFor(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, found = _found;
    return AlertDialog(
      scrollable: true, insetPadding: const EdgeInsets.all(16),
      title: const Text('Lui donner un parrain'),
      content: SizedBox(width: 400, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (found == null) ...[
          Text('Écris le code de parrain de la personne qui doit parrainer ${widget.who}.'),
          const SizedBox(height: 14),
          TextField(controller: _code, autofocus: true, enabled: !_busy, autocorrect: false, textCapitalization: TextCapitalization.characters,
              onSubmitted: (_) => _busy ? null : _send(give: false), decoration: const InputDecoration(labelText: 'Code de parrain')),
        ] else ...[
          Text('${found.name ?? 'Un compte sans nom'} devient le parrain de ${widget.who}.', style: text.titleMedium),
          const SizedBox(height: 10),
          const AdminNotice('C’est définitif : un parrain ne change plus.'),
          const SizedBox(height: 10),
          Text('Le parrain reçoit ses bonus sur les prochaines courses seulement, pas sur celles déjà faites. C’est inscrit au journal.', style: text.bodyMedium),
        ],
        if (_problem != null) Padding(padding: const EdgeInsets.only(top: 14), child: Semantics(liveRegion: true, child: AdminNotice(_problem!, urgent: true))),
      ])),
      actions: [
        OutlinedButton(onPressed: _busy ? null : () => found == null ? Navigator.pop(context) : setState(() { _found = null; _problem = null; }),
            child: Text(found == null ? 'Annuler' : 'Changer le code')),
        FilledButton(onPressed: _busy ? null : () => _send(give: found != null), child: Text(found == null ? 'Voir à qui il est' : 'Donner ce parrain')),
      ],
    );
  }
}
