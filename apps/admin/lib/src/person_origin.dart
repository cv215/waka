import 'package:flutter/material.dart';

import 'admin_api.dart' show ApiProblem;
import 'admin_theme.dart';
import 'agent_session.dart';
import 'governance_pages.dart' show shortDate;
import 'people.dart';
import 'statistics_page.dart' show grouped;
import 'team_posts.dart' show ofName;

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
      if (came != null) Text('Inscription avec le code ${ofName(o.prospector ?? 'un ancien prospecteur')}, le ${shortDate(came)}.', style: text.bodyMedium)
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

/// Two steps in one window: who it is, by a part of their name, their address or their sponsor's code; then the yes, for good.
class _GiveSponsorDialog extends StatefulWidget {
  const _GiveSponsorDialog({required this.session, required this.accountId, required this.who});
  final AgentSession session;
  final String accountId, who;
  @override
  State<_GiveSponsorDialog> createState() => _GiveSponsorDialogState();
}

class _GiveSponsorDialogState extends State<_GiveSponsorDialog> {
  final _field = TextEditingController();
  /// The open accounts that match; null before a search.
  List<PersonLine>? _people;
  bool _more = false, _busy = false;
  /// How many accounts a search by name read, when it could not read them all.
  int? _newest;
  SponsorName? _found;
  /// The code or the account the founder chose, sent again as it is with the yes.
  String _chosen = '';
  String? _email, _problem;
  AgentSession get s => widget.session;
  static final _code = RegExp(r'^[A-HJ-NP-Z2-9]{8}$');

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _problem = null; });
    try {
      await action();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _problem = messageFor(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _search() async {
    final words = _field.text.trim(), code = words.replaceAll(RegExp(r'\s'), '').toUpperCase();
    if (words.runes.length < 2) {
      setState(() => _problem = 'Écris au moins 2 lettres de son nom, son adresse e-mail entière ou son code de parrain.');
      return;
    }
    await _run(() async {
      if (_code.hasMatch(code)) {
        try {
          return await _look(code);
        } on ApiProblem catch (problem) {
          // « Bertrand » is written like a code: then it is a name.
          if (problem.code != 'SPONSOR_NOT_FOUND') rethrow;
        }
      }
      final page = await s.api.people(s.client!, s.clientRef, s.admin!, filter: 'all', search: words);
      if (mounted) setState(() { _people = [for (final p in page.people) if (p.accountId != widget.accountId && !p.suspended) p]; _more = page.next != null; _newest = page.capReached ? page.namesRead : null; });
    });
  }

  Future<void> _look(String chosen, [String? email]) async {
    final sponsor = await s.api.sponsor(s.client!, s.clientRef, s.admin!, widget.accountId, chosen, give: false);
    if (mounted) setState(() { _found = sponsor; _chosen = chosen; _email = email; });
  }

  Future<void> _give() => _run(() async {
    final sponsor = await s.api.sponsor(s.client!, s.clientRef, s.admin!, widget.accountId, _chosen, give: true);
    if (mounted) Navigator.pop(context, sponsor.name ?? 'Compte sans nom');
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, found = _found, people = _people;
    return AlertDialog(
      scrollable: true, insetPadding: const EdgeInsets.all(16),
      title: const Text('Lui donner un parrain'),
      content: SizedBox(width: 400, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (found == null) ...[
          Text('Qui doit parrainer ${widget.who}\u00a0?'),
          const SizedBox(height: 14),
          TextField(controller: _field, autofocus: true, enabled: !_busy, autocorrect: false, enableSuggestions: false, maxLength: 254, textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(), decoration: const InputDecoration(labelText: 'Nom, e-mail ou code de parrain', counterText: '')),
          if (people != null) ...[
            const SizedBox(height: 8),
            if (people.isEmpty) Semantics(liveRegion: true, child: const Text('Aucun compte ouvert ne correspond.')),
            for (final p in people) ListTile(
              key: ValueKey('sponsor-${p.accountId}'), contentPadding: EdgeInsets.zero, enabled: !_busy,
              title: Text(p.name ?? 'Sans nom'),
              subtitle: Text([p.email, p.team ? 'Équipe' : peopleKinds[p.kind]].nonNulls.join(' · ')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _run(() => _look(p.accountId, p.email)),
            ),
            if (_more) Text('D’autres comptes correspondent. Écris le nom entier ou l’adresse e-mail.', style: text.bodySmall),
            if (_newest case final count?) Text('Par nom, seuls les ${grouped(count)} comptes les plus récents sont cherchés. Pour un plus ancien, écris l’e-mail entier ou son code de parrain.', style: text.bodySmall),
          ],
        ] else ...[
          Text('${found.name ?? 'Un compte sans nom'} devient le parrain ${ofName(widget.who)}.', style: text.titleMedium),
          if (_email != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(_email!, style: text.bodySmall)),
          const SizedBox(height: 10),
          const AdminNotice('C’est définitif\u00a0: un parrain ne change plus.'),
          const SizedBox(height: 10),
          Text('Le parrain reçoit ses bonus sur les prochaines courses seulement, pas sur celles déjà faites. ${widget.who} n’a pas la réduction des filleuls\u00a0: '
              'elle va à ceux qui donnent le code eux-mêmes. C’est inscrit au journal.', style: text.bodyMedium),
        ],
        if (_problem != null) Padding(padding: const EdgeInsets.only(top: 14), child: Semantics(liveRegion: true, child: AdminNotice(_problem!, urgent: true))),
      ])),
      actions: [
        OutlinedButton(onPressed: _busy ? null : () => found == null ? Navigator.pop(context) : setState(() { _found = null; _problem = null; }),
            child: Text(found == null ? 'Annuler' : 'Choisir quelqu’un d’autre')),
        FilledButton(onPressed: _busy ? null : found == null ? _search : _give, child: Text(found == null ? 'Chercher' : 'Donner ce parrain')),
      ],
    );
  }
}
