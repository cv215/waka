import 'package:flutter/material.dart';

import 'admin_api.dart';
import 'agent_session.dart';
import 'email_budget_page.dart' show doualaMoment;
import 'governance_pages.dart' show functionDetails, functionLabels, shortDate;
import 'models.dart';
import 'statistics_page.dart' show grouped;

/// What each post opens, in the words shown when choosing it (K42, founder, 4 December 2026).
const postDetails = {
  'SUPPLEANT': 'Remplace le fondateur au quotidien : dossiers des chauffeurs, assistance, données personnelles, journal, '
      'équipe. Pas l’argent ni les accès du super administrateur.',
  'EXAMINATEUR': 'Examine les dossiers des chauffeurs et décide qui peut conduire.',
  'SERVICE_CLIENT': 'Traite les signalements et les litiges des courses et des voyages.',
  'FINANCES': 'Suit les paiements, les remboursements et les versements aux chauffeurs.',
  'RH': 'Invite les personnes et gère les postes de l’équipe.',
  'MARKETING': 'Consulte les statistiques globales, sans donnée personnelle, et gère les offres de lancement.',
  'PUBLICITAIRE': 'Consulte les statistiques globales et gère les visuels.',
  'DESIGNER': 'Gère les images et les visuels de Ouimoon.',
  'GRAPHISTE': 'Gère les images et les visuels de Ouimoon.',
  'AUDITEUR': 'Lit l’historique des actions sensibles, sans rien pouvoir modifier.',
};

String postLabel(String post, String? level) {
  if (post == 'SUPER_ADMIN') return 'Super administrateur';
  return AssignablePost(post, level ?? 'MEMBRE').label;
}

String postDetail(AssignablePost post) =>
    '${postDetails[post.post]}${post.level == 'CHEF' && post.post != 'SUPPLEANT' ? ' Peut aussi inviter des membres de son service.' : ''}';

/// K42, the team page: invite by e-mail address, change a post, remove a person, cancel an invitation. The server
/// decides who may do what; this page only offers what the server lists as possible.
class TeamPage extends StatefulWidget {
  const TeamPage({super.key, required this.session});
  final AgentSession session;
  @override
  State<TeamPage> createState() => _TeamPageState();
}

class _TeamPageState extends State<TeamPage> {
  final _email = TextEditingController();
  AssignablePost? _post;
  TeamView? _team;
  String? _message;
  bool _busy = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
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

  Future<void> _refresh() async {
    final team = await s.api.team(s.client!, s.clientRef, s.admin!);
    if (mounted) {
      setState(() {
        _team = team;
        if (_post != null && !team.assignable.contains(_post)) _post = null;
      });
    }
  }

  /// Founder, 6 December 2026: « Budget d'e-mails » is given and withdrawn by the super administrator alone, person by person.
  /// The team list says which grant is active (review 5, L7), so the switch never reads the grants list.
  static const _budget = 'EMAIL_BUDGET';
  String _who(TeamMember member) => member.email ?? 'Compte ${member.accountId.substring(0, 8)}…';

  Future<void> _giveBudget(TeamMember member) async {
    final ok = await _confirm(title: 'Donner « ${functionLabels[_budget]} » ?',
        lines: ['${_who(member)} · ${postLabel(member.post, member.level)}', functionDetails[_budget]!,
          'Motif : nouvelle mission. Tu pourras le retirer à tout moment. C’est inscrit au journal.'],
        action: 'Donner l’accès');
    if (ok != true) return;
    await _run(() async {
      await s.api.grant(s.client!, s.clientRef, s.admin!, member.accountId, _budget, 'NOUVELLE_MISSION');
      await _refresh();
      if (mounted) setState(() => _message = 'Accès « ${functionLabels[_budget]} » donné à ${_who(member)}.');
    });
  }

  /// Review 5, L2: withdrawing the function does not end a raise already made. The founder holds the function, so the
  /// dialog reads the budget first and, while a raise runs, says until when and offers to end it in the same step.
  Future<void> _withdrawBudget(TeamMember member, String grantId) async {
    if (_busy) return;
    EmailBudgetRaise? read;
    String? note;
    if (s.canManageEmailBudget) {
      setState(() { _busy = true; _message = null; });
      try {
        read = (await s.api.emailBudget(s.client!, s.clientRef, s.admin!)).raise;
      } on Object catch (problem) {
        s.handleSessionLoss(problem);
        note = 'La hausse en cours n’a pas pu être lue : ${messageFor(problem)} Vérifie la page « Budget d’e-mails » après le '
            'retrait.';
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      if (!mounted) return;
    }
    final raise = read, unread = note;
    final until = raise == null ? null : '${doualaMoment(raise.until)}, heure de Douala';
    final choice = await showDialog<_Withdrawal>(context: context, builder: (context) => AlertDialog(
      title: Text('Retirer « ${functionLabels[_budget]} » ?'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
          children: [
        for (final line in [
          '${_who(member)} · ${postLabel(member.post, member.level)}',
          'La personne le perd tout de suite. Motif : fin de mission. C’est inscrit au journal.',
          if (raise != null)
            'Une hausse est en cours : ${grouped(raise.perDay)} e-mails par jour. Retirer l’accès ne l’arrête pas : elle reste '
                'jusqu’au $until.',
          ?unread,
        ]) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(line)),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Retour')),
        FilledButton(style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(context, _Withdrawal.access), child: const Text('Retirer l’accès')),
        if (raise != null)
          FilledButton(style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
              onPressed: () => Navigator.pop(context, _Withdrawal.accessAndRaise),
              child: const Text('Retirer l’accès et revenir à la normale')),
      ],
    ));
    if (choice == null || !mounted) return;
    await _run(() async {
      await s.api.revoke(s.client!, s.clientRef, s.admin!, grantId, 'FIN_DE_MISSION');
      var done = 'Accès « ${functionLabels[_budget]} » retiré à ${_who(member)}.';
      if (choice == _Withdrawal.accessAndRaise) {
        // The access is gone whatever happens next; a failed return to normal is said, never hidden behind it.
        try {
          await s.api.endEmailBudgetRaise(s.client!, s.clientRef, s.admin!);
          done += ' Le budget est revenu à la normale.';
        } on Object catch (problem) {
          s.handleSessionLoss(problem);
          done += ' Le budget n’est pas revenu à la normale : ${messageFor(problem)} Termine sur la page « Budget d’e-mails », '
              'bouton « Revenir à la normale ».';
        }
      } else if (until != null) {
        done += ' La hausse en cours reste jusqu’au $until.';
      }
      await _refresh();
      if (mounted) setState(() => _message = done);
    });
  }

  Future<void> _load() => _run(_refresh);

  Future<void> _invite() async {
    final email = _email.text.trim().toLowerCase();
    final post = _post;
    if (!AgentSession.isEmail(email)) {
      setState(() => _message = messageFor(const ApiProblem(400, 'EMAIL_INVALID')));
      return;
    }
    if (post == null) {
      setState(() => _message = 'Choisis le poste à proposer.');
      return;
    }
    final ok = await _confirm(
      title: 'Envoyer cette invitation ?',
      lines: [
        'À : $email',
        'Poste : ${post.label}',
        postDetail(post),
        'La personne reçoit un e-mail sans lien. Elle crée son compte Ouimoon avec cette adresse, puis se connecte sur '
            'admin.ouimoon.com et active son code à 6 chiffres. L’invitation vaut 7 jours.',
      ],
      action: 'Envoyer l’invitation',
    );
    if (ok != true) return;
    await _run(() async {
      await s.api.invite(s.client!, s.clientRef, s.admin!, email, post);
      _email.clear();
      await _refresh();
      if (mounted) setState(() => _message = 'Invitation envoyée à $email (${post.label}).');
    });
  }

  Future<void> _cancel(TeamInvitation invitation) async {
    final ok = await _confirm(title: 'Annuler cette invitation ?',
        lines: ['${invitation.email ?? 'Adresse illisible'} · ${postLabel(invitation.post, invitation.level)}',
          'La personne ne pourra plus l’accepter. Tu pourras l’inviter à nouveau.'],
        action: 'Annuler l’invitation');
    if (ok != true) return;
    await _run(() async {
      await s.api.cancelInvitation(s.client!, s.clientRef, s.admin!, invitation.invitationId);
      await _refresh();
      if (mounted) setState(() => _message = 'Invitation annulée.');
    });
  }

  Future<void> _change(TeamMember member) async {
    final choices = _team!.assignable.where((p) => !(p.post == member.post && p.level == member.level)).toList();
    if (choices.isEmpty) {
      setState(() => _message = 'Aucun autre poste ne peut être donné depuis ton poste.');
      return;
    }
    final post = await showDialog<AssignablePost>(context: context, builder: (_) => _PostDialog(member: member, choices: choices));
    if (post == null) return;
    await _run(() async {
      await s.api.changePost(s.client!, s.clientRef, s.admin!, member.accountId, post);
      await _refresh();
      if (mounted) setState(() => _message = 'Nouveau poste : ${post.label}. Les accès de l’ancien poste qui ne servent plus sont retirés.');
    });
  }

  Future<void> _remove(TeamMember member) async {
    final ok = await _confirm(title: 'Retirer cette personne de l’équipe ?',
        lines: ['${member.email ?? 'Compte ${member.accountId.substring(0, 8)}…'} · ${postLabel(member.post, member.level)}',
          'Elle perd tout de suite les accès de son poste et ses sessions d’administration sont fermées. Les invitations '
              'qu’elle a envoyées sont annulées. Son compte Ouimoon de client reste ouvert.'],
        action: 'Retirer de l’équipe', destructive: true);
    if (ok != true) return;
    await _run(() async {
      await s.api.removeMember(s.client!, s.clientRef, s.admin!, member.accountId);
      await _refresh();
      if (mounted) setState(() => _message = 'Personne retirée de l’équipe.');
    });
  }

  Future<bool?> _confirm({required String title, required List<String> lines, required String action, bool destructive = false}) =>
      showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: Text(title),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final line in lines) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(line)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Retour')),
          FilledButton(
            style: destructive ? FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error) : null,
            onPressed: () => Navigator.pop(context, true), child: Text(action)),
        ],
      ));

  @override
  Widget build(BuildContext context) {
    final team = _team;
    final text = Theme.of(context).textTheme;
    final assignable = team?.assignable ?? const <AssignablePost>[];
    return ListView(padding: const EdgeInsets.all(24), children: [
      Row(children: [
        Expanded(child: Text('Équipe', style: text.headlineSmall)),
        IconButton(tooltip: 'Actualiser', onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh)),
      ]),
      const Text('Chaque personne a un poste, et chaque poste ouvre seulement les parties utiles à son travail. '
          'Tout le monde active un code à 6 chiffres avant d’entrer. Chaque invitation, changement et retrait est inscrit au journal.'),
      const SizedBox(height: 16),
      if (assignable.isNotEmpty)
        Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Inviter une personne', style: text.titleMedium),
          const SizedBox(height: 12),
          TextField(controller: _email, keyboardType: TextInputType.emailAddress, autocorrect: false,
              decoration: const InputDecoration(labelText: 'Son adresse e-mail', hintText: 'paul.etoa@gmail.com')),
          const SizedBox(height: 12),
          DropdownButtonFormField<AssignablePost>(
            isExpanded: true,
            initialValue: _post,
            decoration: const InputDecoration(labelText: 'Poste proposé'),
            items: [for (final p in assignable) DropdownMenuItem(value: p, child: Text(p.label, overflow: TextOverflow.ellipsis))],
            onChanged: _busy ? null : (value) => setState(() => _post = value),
          ),
          if (_post != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(postDetail(_post!), style: text.bodySmall)),
          const SizedBox(height: 12),
          FilledButton(onPressed: _busy ? null : _invite, child: const Text('Envoyer l’invitation')),
        ]))),
      if (_message != null) Padding(padding: const EdgeInsets.symmetric(vertical: 12),
          child: Semantics(liveRegion: true, child: Text(_message!))),
      if (team != null && team.invitations.isNotEmpty) ...[
        const SizedBox(height: 16),
        Text('Invitations en attente', style: text.titleMedium),
        for (final invitation in team.invitations)
          Card(child: ListTile(
            title: Text(invitation.email ?? 'Adresse illisible'),
            subtitle: Text('${postLabel(invitation.post, invitation.level)} · expire le ${shortDate(invitation.expiresAt)}'),
            trailing: invitation.cancellable
                ? TextButton(onPressed: _busy ? null : () => _cancel(invitation), child: const Text('Annuler'))
                : null,
          )),
      ],
      const SizedBox(height: 16),
      Text('Membres', style: text.titleMedium),
      if (team != null && team.members.isEmpty) const Text('Personne pour l’instant.'),
      for (final member in team?.members ?? const <TeamMember>[])
        Card(child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            ListTile(
              title: Text(member.you ? 'Toi${member.email == null ? '' : ' · ${member.email}'}'
                  : member.email ?? (member.superAdmin ? 'Fondateur' : 'Compte ${member.accountId.substring(0, 8)}…')),
              subtitle: Text([
                postLabel(member.post, member.level),
                member.secondFactorActive ? 'code à 6 chiffres activé' : 'code à 6 chiffres pas encore activé',
                if (member.lastAdminSessionAt != null) 'dernière connexion le ${shortDate(member.lastAdminSessionAt!)}',
              ].join(' · ')),
            ),
            if (member.manageable)
              Padding(padding: const EdgeInsets.fromLTRB(8, 0, 8, 4), child: Wrap(spacing: 8, children: [
                TextButton(onPressed: _busy ? null : () => _change(member), child: const Text('Changer de poste')),
                TextButton(onPressed: _busy ? null : () => _remove(member), child: const Text('Retirer de l’équipe')),
              ])),
            // Only the super administrator sees it: chiefs and the deputy can neither give nor withdraw this access.
            if (s.canManageGrants && !member.superAdmin && !member.you) _budgetSwitch(member),
          ],
        ))),
    ]);
  }
}

extension on _TeamPageState {
  Widget _budgetSwitch(TeamMember member) {
    final grantId = member.emailBudgetGrantId;
    return SwitchListTile(
      key: ValueKey('email-budget-${member.accountId}'),
      title: Text(functionLabels[_TeamPageState._budget]!),
      subtitle: Text(grantId == null ? 'Peut voir et monter la limite des e-mails d’Ouimoon. Toi seul le donnes.'
          : 'Accès donné. Tu es prévenu à chaque hausse.'),
      value: grantId != null,
      onChanged: _busy ? null : (on) => on ? _giveBudget(member) : _withdrawBudget(member, grantId!),
    );
  }
}

/// The two ways to confirm a withdrawal of « Budget d'e-mails »; the second also ends the raise in force.
enum _Withdrawal { access, accessAndRaise }

class _PostDialog extends StatefulWidget {
  const _PostDialog({required this.member, required this.choices});
  final TeamMember member;
  final List<AssignablePost> choices;
  @override
  State<_PostDialog> createState() => _PostDialogState();
}

class _PostDialogState extends State<_PostDialog> {
  late AssignablePost _post = widget.choices.first;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Changer de poste'),
    content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${widget.member.email ?? 'Cette personne'} · aujourd’hui ${postLabel(widget.member.post, widget.member.level)}.'),
      const SizedBox(height: 12),
      DropdownButtonFormField<AssignablePost>(
        isExpanded: true,
        initialValue: _post,
        decoration: const InputDecoration(labelText: 'Nouveau poste'),
        items: [for (final p in widget.choices) DropdownMenuItem(value: p, child: Text(p.label, overflow: TextOverflow.ellipsis))],
        onChanged: (value) => setState(() => _post = value ?? _post),
      ),
      const SizedBox(height: 8),
      Text(postDetail(_post), style: Theme.of(context).textTheme.bodySmall),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Retour')),
      FilledButton(onPressed: () => Navigator.pop(context, _post), child: const Text('Changer de poste')),
    ],
  );
}

/// For a session holding no working function at all: said plainly instead of an empty page. Since E6 (5 December 2026)
/// every post has its tools, so this page is only a safety net.
class ComingSoonPage extends StatelessWidget {
  const ComingSoonPage({super.key, required this.session});
  final AgentSession session;
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(24), children: [
    Text('Tes outils arrivent bientôt', style: Theme.of(context).textTheme.headlineSmall),
    const SizedBox(height: 8),
    const Text('Les outils de ton poste ne sont pas encore dans l’administration. Ils apparaîtront ici dès qu’ils seront prêts : '
        'tu n’auras rien à refaire.'),
  ]);
}
