import 'package:flutter/material.dart';

import 'account_id.dart';
import 'add_person.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'commercials_models.dart' show CommercialView;
import 'governance_pages.dart' show shortDate;
import 'member_page.dart';
import 'models.dart';
import 'tasks.dart' show Urgency, UrgencyPill;
import 'team_posts.dart';

export 'team_posts.dart' show postDetail, postDetails, postLabel;

/// K42, K119 (founder, 1 January 2027: « gérer chaque personne de l'admin et chaque poste à mon bon vouloir, de la plus facile
/// et intuitive des manières »): one page for the team. « Personnes »: who is here, and everything about one of them in a touch.
/// « Postes », for the founder: what each post opens. The server decides who may do what; this page offers what it lists.
class TeamPage extends StatefulWidget {
  const TeamPage({super.key, required this.session});
  final AgentSession session;
  @override
  State<TeamPage> createState() => _TeamPageState();
}

class _TeamPageState extends State<TeamPage> {
  final _search = TextEditingController();
  TeamView? _team;
  String? _message;
  bool _failed = false, _busy = false, _posts = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; _failed = false; });
    try {
      await action();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() { _message = messageFor(problem); _failed = true; });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() async {
    final team = await s.api.team(s.client!, s.clientRef, s.admin!);
    if (mounted) setState(() { _team = team; if (team.posts == null) _posts = false; });
  }
  Future<void> _load() => _run(_refresh);
  Future<void> _done(String message) => _run(() async {
    await _refresh();
    if (mounted) setState(() => _message = message);
  });

  Future<void> _add() async {
    var former = const <CommercialView>[];
    final team = _team!;
    // Those of before without an account are only for whoever may name a prospector; without the list, a new code is offered.
    if (s.canSeeCommercials && team.assignable.any((p) => p.post == 'PROSPECTEUR')) {
      await _run(() async {
        final now = DateTime.now().toUtc().add(const Duration(hours: 1));
        try {
          final month = await s.api.commercials(s.client!, s.clientRef, s.admin!, '${now.year}-${'${now.month}'.padLeft(2, '0')}');
          former = [for (final c in month.commercials) if (c.withoutAccount) c];
        } on Object catch (problem) {
          s.handleSessionLoss(problem);
        }
      });
    }
    if (!mounted) return;
    final sent = await showDialog<String>(context: context, builder: (_) => AddPersonDialog(session: s, choices: team.assignable, posts: team.posts, former: former));
    if (sent != null && mounted) await _done(sent);
  }

  Future<void> _cancel(TeamInvitation invitation) async {
    final sure = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      scrollable: true, insetPadding: const EdgeInsets.all(16),
      title: const Text('Annuler cette invitation ?'),
      content: Text('${invitation.email ?? 'Adresse illisible'} · ${postLabel(invitation.post, invitation.level)}\n\n'
          'La personne ne pourra plus l’accepter. Tu pourras l’inviter à nouveau.'),
      actions: [
        OutlinedButton(onPressed: () => Navigator.pop(context, false), child: const Text('Retour')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Annuler l’invitation')),
      ],
    ));
    if (sure != true) return;
    await _run(() async {
      await s.api.cancelInvitation(s.client!, s.clientRef, s.admin!, invitation.invitationId);
      await _refresh();
      if (mounted) setState(() => _message = 'Invitation annulée.');
    });
  }

  Future<void> _open(TeamMember member) async {
    final done = await Navigator.of(context).push<String>(MaterialPageRoute<String>(builder: (_) => MemberPage(session: s, member: member, team: _team!)));
    if (!mounted) return;
    await (done == null ? _load() : _done(done));
  }

  /// An access without any post, for an account known by its identifier.
  Future<void> _openAccount() async {
    final account = await showDialog<String>(context: context, builder: (_) => const _AccountDialog());
    if (account == null || !mounted) return;
    await _open(_team!.members.where((m) => m.accountId == account).firstOrNull ?? TeamMember.stranger(account));
  }

  Future<void> _openPost(PostView view) async {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => PostPage(session: s, view: view)));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final team = _team, text = Theme.of(context).textTheme;
    final side = MediaQuery.sizeOf(context).width < 600 ? 16.0 : 24.0;
    return ListView(padding: EdgeInsets.fromLTRB(side, side, side, 32), children: [
      Row(children: [
        Expanded(child: Text('Équipe', style: text.headlineSmall)),
        IconButton(tooltip: 'Actualiser', onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh)),
      ]),
      const SizedBox(height: 8),
      if (team?.posts != null) Padding(padding: const EdgeInsets.only(bottom: 14), child: Align(alignment: Alignment.centerLeft, child: FittedBox(fit: BoxFit.scaleDown, child: SegmentedButton<bool>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: false, label: Text('Personnes'), icon: Icon(Icons.groups_outlined)),
          ButtonSegment(value: true, label: Text('Postes'), icon: Icon(Icons.work_outline)),
        ],
        selected: {_posts},
        onSelectionChanged: (value) => setState(() { _posts = value.first; _message = null; }),
      )))),
      if (_busy) LinearProgressIndicator(color: AdminColors.ink),
      if (_message != null) Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Semantics(liveRegion: true,
          child: _failed ? AdminNotice(_message!, urgent: true) : Text(_message!, style: text.titleSmall?.copyWith(color: AdminColors.green)))),
      if (team == null && !_busy) AdminActions(children: [OutlinedButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('Réessayer'))]),
      if (team != null) ...(_posts ? [PostsTab(posts: team.posts!, onOpen: _busy ? null : _openPost)] : _people(team, text)),
    ]);
  }

  List<Widget> _people(TeamView team, TextTheme text) {
    final wanted = _search.text.trim().toLowerCase();
    bool found(TeamMember m) => wanted.isEmpty || [m.name, m.email, postLabel(m.post, m.level), m.accountId].any((v) => v != null && v.toLowerCase().contains(wanted));
    final shown = [for (final m in team.members) if (found(m)) m];
    final groups = [
      ('Équipe', Icons.groups_outlined, [for (final m in shown) if (!m.prospector) m]),
      ('Prospecteurs', Icons.handshake_outlined, [for (final m in shown) if (m.prospector) m]),
    ];
    return [
      if (team.assignable.isNotEmpty) AdminActions(children: [
        FilledButton.icon(onPressed: _busy ? null : _add, icon: const Icon(Icons.person_add_alt_outlined), label: const Text('Ajouter quelqu’un')),
      ]),
      if (team.invitations.isNotEmpty) ...[
        const SizedBox(height: 20),
        AdminHeading('Invitations en attente', icon: Icons.mark_email_unread_outlined, count: '${team.invitations.length}'),
        for (final invitation in team.invitations) Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AdminColors.line))),
          child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, runSpacing: 6, children: [
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(invitation.email ?? 'Adresse illisible', style: text.titleSmall),
              Text('${postLabel(invitation.post, invitation.level)} · expire le ${shortDate(invitation.expiresAt)}', style: text.bodySmall),
            ]),
            if (invitation.cancellable) OutlinedButton.icon(onPressed: _busy ? null : () => _cancel(invitation),
                icon: const Icon(Icons.cancel_outlined), label: const Text('Annuler')),
          ]),
        ),
      ],
      if (team.members.length >= 10) Padding(padding: const EdgeInsets.only(top: 18), child: TextField(
        controller: _search, onChanged: (_) => setState(() {}), autocorrect: false,
        decoration: const InputDecoration(labelText: 'Chercher un nom, une adresse, un poste', prefixIcon: Icon(Icons.search)),
      )),
      for (final (title, icon, members) in groups) if (members.isNotEmpty) ...[
        const SizedBox(height: 20),
        AdminHeading(title, icon: icon, count: '${members.length}'),
        const SizedBox(height: 4),
        for (final member in members) MemberRow(member: member, onOpen: _busy ? null : () => _open(member)),
      ],
      if (shown.isEmpty) Padding(padding: const EdgeInsets.only(top: 20), child: Text(wanted.isEmpty ? 'Personne pour l’instant.' : 'Personne ne correspond à cette recherche.')),
      const SizedBox(height: 20),
      if (team.giveable.isNotEmpty) ...[
        AdminActions(children: [TextButton.icon(onPressed: _busy ? null : _openAccount, icon: const Icon(Icons.key_outlined),
            label: const Text('Donner un accès sans poste'))]),
        const SizedBox(height: 12),
      ],
      AdminPanel(children: [AccountIdLine(s.client!.accountId, label: 'Ton identifiant')]),
    ];
  }
}

/// One person of the team, a whole line to touch: who, which post, and what is not as usual.
class MemberRow extends StatelessWidget {
  const MemberRow({super.key, required this.member, required this.onOpen});
  final TeamMember member;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, m = member;
    final email = m.email != null && m.email != m.who ? m.email : null;
    return Semantics(button: true, child: InkWell(
      key: ValueKey('member-${m.accountId}'),
      onTap: onOpen, borderRadius: AdminRadii.control,
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.symmetric(vertical: 11),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AdminColors.line))),
        child: Row(children: [
          ExcludeSemantics(child: CircleAvatar(radius: 19, backgroundColor: AdminColors.chip,
              child: Text(m.superAdmin && m.name == null ? 'F' : m.who.characters.first.toUpperCase(), style: TextStyle(color: AdminColors.ink, fontWeight: FontWeight.w700)))),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(m.you ? 'Toi' : m.who, style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              if (m.paused) const UrgencyPill('En pause', Urgency.soon)
              else if (!m.secondFactorActive) const UrgencyPill('Code à activer', Urgency.normal),
            ]),
            const SizedBox(height: 2),
            Text(postLabel(m.post, m.level), style: text.bodyMedium),
            if (email != null) Text(email, style: text.bodySmall),
          ])),
          const SizedBox(width: 6),
          Icon(Icons.chevron_right_rounded, color: AdminColors.mute, size: 22),
        ]),
      ),
    ));
  }
}

class _AccountDialog extends StatefulWidget {
  const _AccountDialog();
  @override
  State<_AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends State<_AccountDialog> {
  final _account = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _account.dispose();
    super.dispose();
  }

  void _next() {
    // Copied from a page, an identifier may carry spaces and invisible break marks.
    final account = _account.text.replaceAll(RegExp('[\\s\u200B]'), '').toLowerCase();
    if (!uuidPattern.hasMatch(account)) {
      setState(() => _error = 'Copie l’identifiant en entier : 36 caractères, avec les tirets.');
      return;
    }
    Navigator.pop(context, account);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true, insetPadding: const EdgeInsets.all(16),
    title: const Text('Donner un accès sans poste'),
    content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Text('Pour un seul accès, sans poste dans l’équipe. La personne trouve son identifiant dans l’application : Compte, puis « Mes données », tout en bas.'),
      const SizedBox(height: 14),
      TextField(controller: _account, autofocus: true, autocorrect: false, onSubmitted: (_) => _next(),
          decoration: InputDecoration(labelText: 'Identifiant du compte', errorText: _error, errorMaxLines: 3)),
    ])),
    actions: [
      OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
      FilledButton(onPressed: _next, child: const Text('Continuer')),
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
