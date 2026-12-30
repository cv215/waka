import 'dart:async';

import 'package:flutter/material.dart';

import 'account_id.dart';
import 'admin_api.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'email_budget_page.dart' show doualaMoment;
import 'governance_pages.dart' show functionDetails, functionLabels, grantableFunctions, shortDate;
import 'models.dart';
import 'statistics_page.dart' show grouped;

/// What each post opens, in the words shown when choosing it (K42, founder, 4 December 2026).
const postDetails = {
  'SUPPLEANT': 'Remplace le fondateur au quotidien, avec tous les accès qui se donnent : argent, prix, interrupteurs, réglages et carnet compris. '
      'Donne et retire les accès des autres, jamais ceux du fondateur.',
  'EXAMINATEUR': 'Examine les dossiers des chauffeurs et décide qui peut conduire.',
  'SERVICE_CLIENT': 'Traite les signalements et les litiges des courses et des voyages.',
  'FINANCES': 'Suit les paiements, les remboursements et les versements aux chauffeurs.',
  'RH': 'Invite et gère les postes.',
  'MARKETING': 'Consulte les statistiques globales, sans donnée personnelle, et gère les offres de lancement.',
  'PUBLICITAIRE': 'Consulte les statistiques globales et gère les visuels.',
  'DESIGNER': 'Gère les visuels Ouimoon.',
  'GRAPHISTE': 'Gère les visuels Ouimoon.',
  'AUDITEUR': 'Consulte les actions sensibles en lecture seule.',
};

String postLabel(String post, String? level) {
  if (post == 'SUPER_ADMIN') return 'Super administrateur';
  return AssignablePost(post, level ?? 'MEMBRE').label;
}

String postDetail(AssignablePost post) =>
    '${postDetails[post.post]}${post.level == 'CHEF' && post.post != 'SUPPLEANT' ? ' Peut inviter dans son service.' : ''}';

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
  /// The super administrator's view of every access (null for anyone else, or when it could not be read): the person's
  /// card shows which accesses come with the post and which were given in addition.
  List<GrantView>? _grants;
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
    if (!s.canGiveAccesses) unawaited(s.readGiveable());
    List<GrantView>? grants;
    if (s.canManageGrants) {
      try {
        grants = await s.api.grants(s.client!, s.clientRef, s.admin!);
      } on Object catch (problem) {
        // The team still shows; only the « accès en plus » switches wait for the next refresh.
        s.handleSessionLoss(problem);
      }
    }
    if (mounted) {
      setState(() {
        _team = team;
        _grants = grants;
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
        'E-mail sans lien, valable 7 jours. La personne crée son compte avec cette adresse, puis active son code à 6 chiffres '
            'sur admin.ouimoon.com.',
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
      if (mounted) {
        setState(() => _message = 'Nouveau poste : ${post.label}. Les accès de l’ancien poste qui ne servent plus sont retirés. '
            'Ceux donnés un par un restent : ils se retirent dans « Accès des agents ».');
      }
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
        scrollable: true,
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

  /// Founder, 12 December 2026: an access given in addition to the post, from the person's card (super administrator only).
  Future<void> _giveExtra(TeamMember member, String function) async {
    if (function == _budget) return _giveBudget(member);
    final ok = await _confirm(title: 'Donner « ${functionLabels[function]} » ?',
        lines: ['${_who(member)} · ${postLabel(member.post, member.level)}', functionDetails[function]!,
          'En plus de son poste. Motif : nouvelle mission. Tu pourras le retirer à tout moment. C’est inscrit au journal.'],
        action: 'Donner l’accès');
    if (ok != true) return;
    await _run(() async {
      await s.api.grant(s.client!, s.clientRef, s.admin!, member.accountId, function, 'NOUVELLE_MISSION');
      await _refresh();
      if (mounted) setState(() => _message = 'Accès « ${functionLabels[function]} » donné à ${_who(member)}.');
    });
  }

  Future<void> _withdrawExtra(TeamMember member, String function, String grantId) async {
    if (function == _budget) return _withdrawBudget(member, grantId);
    final ok = await _confirm(title: 'Retirer « ${functionLabels[function]} » ?',
        lines: ['${_who(member)} · ${postLabel(member.post, member.level)}',
          'La personne le perd tout de suite ; son poste ne change pas. Motif : fin de mission. C’est inscrit au journal.'],
        action: 'Retirer l’accès', destructive: true);
    if (ok != true) return;
    await _run(() async {
      await s.api.revoke(s.client!, s.clientRef, s.admin!, grantId, 'FIN_DE_MISSION');
      await _refresh();
      if (mounted) setState(() => _message = 'Accès « ${functionLabels[function]} » retiré à ${_who(member)}.');
    });
  }

  /// What the card offers as « accès en plus »: null when the reader may not give them (or they could not be read).
  List<ExtraAccess>? _extras(TeamMember member) {
    final grants = _grants;
    if (!s.canManageGrants || member.superAdmin || member.you) return null;
    // Review 5, L7: « Budget d'e-mails » is read from the team list, never from the 200 newest grants; the other
    // accesses wait for the grants list.
    if (grants == null) return [ExtraAccess(_budget, byPost: false, directGrantId: member.emailBudgetGrantId)];
    return [
      for (final function in grantableFunctions)
        () {
          final active = grants.where((g) => g.active && g.accountId == member.accountId && g.function == function);
          final byPost = active.any((g) => g.reasonCode.startsWith('POST_'));
          final direct = function == _budget ? member.emailBudgetGrantId
              : active.where((g) => !g.reasonCode.startsWith('POST_')).map((g) => g.grantId).firstOrNull;
          return ExtraAccess(function, byPost: byPost, directGrantId: direct);
        }(),
    ];
  }

  Future<void> _open(TeamMember member) async {
    final act = await showDialog<_Act>(context: context, builder: (_) => MemberCard(
        member: member, who: _who(member), extras: _extras(member), canChange: member.manageable && _canChangeSomething(member)));
    if (act == null || !mounted) return;
    switch (act.kind) {
      case _ActKind.change: await _change(member);
      case _ActKind.remove: await _remove(member);
      case _ActKind.give: await _giveExtra(member, act.function!);
      case _ActKind.withdraw: await _withdrawExtra(member, act.function!, act.grantId!);
    }
  }

  bool _canChangeSomething(TeamMember member) =>
      _team?.assignable.any((p) => !(p.post == member.post && p.level == member.level)) ?? false;

  @override
  Widget build(BuildContext context) {
    final team = _team;
    final text = Theme.of(context).textTheme;
    final assignable = team?.assignable ?? const <AssignablePost>[];
    final mine = s.client!.accountId;
    final side = MediaQuery.sizeOf(context).width < 600 ? 16.0 : 24.0;
    final inlineId = MediaQuery.sizeOf(context).width >= 712 || assignable.isEmpty;
    final identity = AdminPanel(children: [AccountIdLine(mine, label: 'Ton identifiant')]);
    return ListView(padding: EdgeInsets.all(side), children: [
      Row(children: [
        Expanded(child: Text('Équipe', style: text.headlineSmall)),
        IconButton(tooltip: 'Actualiser', onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh)),
      ]),
      const SizedBox(height: 8),
      AdminColumns(minWidth: 315, children: [
        if (assignable.isNotEmpty) AdminPanel(gap: 12, children: [
          const AdminHeading('Inviter', icon: Icons.person_add_alt_outlined),
          TextField(controller: _email, keyboardType: TextInputType.emailAddress, autocorrect: false,
              decoration: const InputDecoration(labelText: 'Son adresse e-mail', hintText: 'paul.etoa@gmail.com')),
          DropdownButtonFormField<AssignablePost>(
            isExpanded: true,
            itemHeight: null,
            initialValue: _post,
            decoration: const InputDecoration(labelText: 'Poste proposé'),
            items: [for (final p in assignable) DropdownMenuItem(value: p, child: Text(p.label))],
            onChanged: _busy ? null : (value) => setState(() => _post = value),
          ),
          if (_post != null) Text(postDetail(_post!), style: text.bodySmall),
          FilledButton(onPressed: _busy ? null : _invite, child: const Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.send_outlined, size: 18), SizedBox(width: 8), Flexible(child: Text('Envoyer l’invitation')),
          ])),
          const AdminHelp(title: 'Et après l’invitation ?', child: _Steps()),
        ]),
        if (inlineId) identity,
      ]),
      if (_message != null) Padding(padding: const EdgeInsets.symmetric(vertical: 12),
          child: Semantics(liveRegion: true, child: Text(_message!))),
      if (team != null && team.invitations.isNotEmpty) ...[
        const SizedBox(height: 16),
        AdminHeading('Invitations en attente', icon: Icons.mark_email_unread_outlined, count: '${team.invitations.length}'),
        const SizedBox(height: 4),
        for (final invitation in team.invitations) ...[
          Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Wrap(
            alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12, runSpacing: 4, children: [
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(invitation.email ?? 'Adresse illisible', style: text.titleSmall),
                Text('${postLabel(invitation.post, invitation.level)} · expire le '
                    '${shortDate(invitation.expiresAt)}', style: text.bodySmall),
              ]),
              if (invitation.cancellable)
                OutlinedButton.icon(onPressed: _busy ? null : () => _cancel(invitation),
                    icon: const Icon(Icons.cancel_outlined), label: const Text('Annuler')),
            ],
          )),
          const Divider(height: 1),
        ],
      ],
      const SizedBox(height: 20),
      AdminHeading('Membres${team == null ? '' : ' (${team.members.length})'}', icon: Icons.groups_outlined),
      const Divider(height: 16),
      if (team != null && team.members.isEmpty) const Text('Personne pour l’instant.'),
      for (final member in team?.members ?? const <TeamMember>[]) ...[
        MemberRow(member: member, who: _who(member), onOpen: _busy ? null : () => _open(member)),
        const Divider(height: 1),
      ],
      if (!inlineId) ...[const SizedBox(height: 12), identity],
    ]);
  }

}

/// How someone joins, in three short steps, under the invitation form.
class _Steps extends StatelessWidget {
  const _Steps();
  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final (n, line) in const [
        (1, 'Seule l’adresse e-mail est requise. La personne crée son compte avec cette adresse sur ouimoon.com ou dans l’application.'),
        (2, 'Elle rejoint admin.ouimoon.com et confirme son adresse si nécessaire.'),
        (3, 'Après activation du code à 6 chiffres, son identifiant apparaît dans Membres. Le poste détermine ses accès.'),
      ])
        Padding(padding: const EdgeInsets.only(bottom: 4), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 20, child: Text('$n.', style: style?.copyWith(fontWeight: FontWeight.w700))),
          Expanded(child: Text(line, style: style)),
        ])),
    ]);
  }
}

/// One person of the team: who, which post, whether the 6-digit code is active, and the whole identifier with « Copier ».
class MemberRow extends StatelessWidget {
  const MemberRow({super.key, required this.member, required this.who, required this.onOpen});
  final TeamMember member;
  final String who;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final title = member.you ? 'Toi' : who;
    final stacked = MediaQuery.sizeOf(context).width < 460 * MediaQuery.textScalerOf(context).scale(14) / 14;
    final open = OutlinedButton.icon(onPressed: onOpen, icon: const Icon(Icons.badge_outlined, size: 18),
        label: const Text('Voir la fiche'));
    return InkWell(
      key: ValueKey('member-${member.accountId}'),
      onTap: onOpen,
      child: Padding(padding: const EdgeInsets.symmetric(vertical: 14), child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            CircleAvatar(radius: 18, backgroundColor: AdminColors.chip,
                child: Text(_initial(member, who), style: TextStyle(color: AdminColors.ink, fontWeight: FontWeight.w700))),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(postLabel(member.post, member.level), style: text.bodyMedium),
            ])),
            if (!stacked) ...[const SizedBox(width: 6), open],
          ]),
          const SizedBox(height: 10),
          AdminColumns(minWidth: 300, gap: 10, children: [
            _FactorStatus(member: member),
            if (stacked) open,
            AccountIdLine(member.accountId),
          ]),
        ],
      )),
    );
  }

  static String _initial(TeamMember member, String who) {
    if (member.superAdmin) return 'F';
    final first = who.trim().isEmpty ? '?' : who.trim()[0];
    return first.toUpperCase();
  }
}

class _FactorStatus extends StatelessWidget {
  const _FactorStatus({required this.member});
  final TeamMember member;
  @override
  Widget build(BuildContext context) {
    final on = member.secondFactorActive;
    final style = Theme.of(context).textTheme.bodySmall;
    return Row(children: [
      Icon(on ? Icons.verified_user_outlined : Icons.hourglass_empty, size: 16, color: on ? AdminColors.green : AdminColors.amber),
      const SizedBox(width: 4),
      Flexible(child: Text([
        on ? 'Code à 6 chiffres actif' : 'Code à 6 chiffres à activer',
        if (member.lastAdminSessionAt != null) 'Dernière connexion le ${shortDate(member.lastAdminSessionAt!)}',
      ].join(' · '), style: style)),
    ]);
  }
}

/// An access the super administrator may add on a person's card: with the post already, given in addition, or not held.
class ExtraAccess {
  const ExtraAccess(this.function, {required this.byPost, required this.directGrantId});
  final String function;
  final bool byPost;
  final String? directGrantId;
  bool get held => byPost || directGrantId != null;
}

enum _ActKind { change, remove, give, withdraw }

class _Act {
  const _Act(this.kind, {this.function, this.grantId});
  final _ActKind kind;
  final String? function, grantId;
}

/// A person's card: identity and identifier, post, accesses in addition (super administrator), removal. Every action
/// closes the card and asks for confirmation on the page; the server decides in the end.
class MemberCard extends StatelessWidget {
  const MemberCard({super.key, required this.member, required this.who, required this.extras, required this.canChange});
  final TeamMember member;
  final String who;
  final List<ExtraAccess>? extras;
  final bool canChange;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final extras = this.extras;
    void act(_Act value) => Navigator.pop(context, value);
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      contentPadding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
      content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Semantics(header: true, child: Text(member.you ? 'Toi' : who, style: text.titleLarge)),
          const SizedBox(height: 8),
          Text(postLabel(member.post, member.level), style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          if (member.superAdmin)
            Text('Tous les accès. Ce rôle ne se donne ni ne se retire ici.', style: text.bodySmall)
          else if (staffPosts.containsKey(member.post))
            Text(postDetail(AssignablePost(member.post, member.level ?? 'MEMBRE')), style: text.bodySmall),
          const SizedBox(height: 4),
          _FactorStatus(member: member),
          const Divider(height: 20),
          AccountIdLine(member.accountId),
          if (canChange) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(onPressed: () => act(const _Act(_ActKind.change)),
                icon: const Icon(Icons.swap_horiz), label: const Text('Changer de poste')),
          ],
          if (extras != null) ...[
            const SizedBox(height: 16),
            Text('Accès supplémentaires', style: text.titleSmall),
            if (extras.length == 1)
              const AdminNotice('Accès illisibles. Seul le budget d’e-mails est modifiable. Actualise la page ou ouvre « Accès des agents ».')
            else
              Text('Tu les donnes, et ton administrateur suppléant aussi. Confirmation et journal obligatoires.', style: text.bodySmall),
            for (final extra in extras)
              SwitchListTile(
                key: ValueKey('extra-${extra.function}'),
                contentPadding: EdgeInsets.zero,
                title: Text(functionLabels[extra.function]!),
                subtitle: Text(extra.byPost ? 'Inclus dans son poste. Se retire dans « Accès des agents ».' : functionDetails[extra.function]!),
                value: extra.held,
                onChanged: extra.byPost ? null : (on) => act(on
                    ? _Act(_ActKind.give, function: extra.function)
                    : _Act(_ActKind.withdraw, function: extra.function, grantId: extra.directGrantId)),
              ),
          ],
        ],
      ))),
      actions: [
        if (member.manageable)
          OutlinedButton.icon(style: OutlinedButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
              onPressed: () => act(const _Act(_ActKind.remove)), icon: const Icon(Icons.person_remove_outlined),
              label: const Text('Retirer de l’équipe')),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Fermer')),
      ],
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
    scrollable: true,
    title: const Text('Changer de poste'),
    content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${widget.member.email ?? 'Cette personne'} · aujourd’hui ${postLabel(widget.member.post, widget.member.level)}.'),
      const SizedBox(height: 12),
      DropdownButtonFormField<AssignablePost>(
        isExpanded: true,
        itemHeight: null,
        initialValue: _post,
        decoration: const InputDecoration(labelText: 'Nouveau poste'),
        items: [for (final p in widget.choices) DropdownMenuItem(value: p, child: Text(p.label))],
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
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(16), children: const [
    AdminPanel(children: [
      AdminHeading('Aucun accès pour le moment', icon: Icons.lock_outline),
      Text('Demande un accès au fondateur ou à ton responsable, puis reconnecte-toi.'),
    ]),
  ]);
}
