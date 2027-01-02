import 'package:flutter/material.dart';

import 'access_switches.dart';
import 'account_id.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'commercials_page.dart' show ProspectorPanel;
import 'email_budget_page.dart' show doualaMoment;
import 'governance_pages.dart' show reasonLabel, shortDate;
import 'models.dart';
import 'statistics_page.dart' show grouped;
import 'team_posts.dart';

/// K119 (founder, 1 January 2027: « permet moi de facilement géré chaque personnes de l'admin et chaque poste à mon bon vouloir
/// de la plus facile et intuitive des manière »): everything about one person in one place. The post, every access as a switch,
/// a break, the end. It pops a sentence for the list when the person is no longer there. The server decides each time.
class MemberPage extends StatefulWidget {
  const MemberPage({super.key, required this.session, required this.member, required this.team});
  final AgentSession session;
  final TeamMember member;
  final TeamView team;
  @override
  State<MemberPage> createState() => _MemberPageState();
}

class _MemberPageState extends State<MemberPage> {
  late TeamMember _member = widget.member;
  late TeamView _team = widget.team;
  late Set<String> _on = _held;
  List<GrantView>? _history;
  /// The server answers every open access, and the last closed ones of the whole team up to 200 lines in all.
  bool _historyFull = false;
  bool _busy = false;
  String? _done, _problem;
  static const _budget = 'EMAIL_BUDGET';
  AgentSession get s => widget.session;
  Set<String> get _held => {for (final a in _member.accesses ?? const <TeamAccess>[]) a.function};
  /// The accesses are for whoever gives them (the founder, his deputy), never on a break: they come back as they were.
  bool get _mayGive => _member.accesses != null && _team.giveable.isNotEmpty;
  int get _changes => _on.difference(_held).length + _held.difference(_on).length;
  Set<String> get _postOpens => _team.posts?.where((p) => p.post == AssignablePost(_member.post, _member.level ?? '')).firstOrNull?.functions.toSet() ?? const {};

  Future<bool> _run(Future<void> Function() action) async {
    if (_busy) return false;
    setState(() { _busy = true; _done = _problem = null; });
    try {
      await action();
      return true;
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _problem = messageFor(problem));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The person as the server sees them now; the page closes when they are no longer in the team.
  Future<void> _read(String done) async {
    final team = await s.api.team(s.client!, s.clientRef, s.admin!);
    if (!mounted) return;
    final member = team.members.where((m) => m.accountId == _member.accountId).firstOrNull;
    if (member == null) {
      Navigator.of(context).pop(done);
      return;
    }
    setState(() { _team = team; _member = member; _on = _held; _history = null; _done = done; });
  }

  Future<bool?> _confirm({required String title, required List<String> lines, required String action, bool destructive = false}) => showDialog<bool>(
    context: context, builder: (context) => AlertDialog(
      scrollable: true, insetPadding: const EdgeInsets.all(16),
      title: Text(title),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final line in lines) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(line)),
      ]),
      actions: [
        OutlinedButton(onPressed: () => Navigator.pop(context, false), child: const Text('Retour')),
        FilledButton(style: destructive ? FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error) : null,
            onPressed: () => Navigator.pop(context, true), child: Text(action)),
      ],
    ));

  // ---- The accesses ----

  /// One question for everything that changed, then one request per access: if one fails, the page says exactly what was done.
  /// Review 5, L2 (6 December 2026): taking « Budget d'e-mails » back does not end a raise already made, so the question says
  /// until when it runs and offers to end it in the same step.
  Future<void> _save() async {
    if (_busy) return;
    final gained = _on.difference(_held), lost = _held.difference(_on);
    EmailBudgetRaise? raise;
    String? unread;
    if (lost.contains(_budget) && s.canManageEmailBudget) {
      setState(() { _busy = true; _done = _problem = null; });
      try {
        raise = (await s.api.emailBudget(s.client!, s.clientRef, s.admin!)).raise;
      } on Object catch (problem) {
        s.handleSessionLoss(problem);
        unread = 'La hausse en cours n’a pas pu être lue : ${messageFor(problem)} Vérifie la page « Budget d’e-mails » après.';
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      if (!mounted) return;
    }
    final until = raise == null ? null : '${doualaMoment(raise.until)}, heure de Douala';
    final choice = await showDialog<_Save>(context: context, builder: (context) => AlertDialog(
      scrollable: true, insetPadding: const EdgeInsets.all(16),
      title: Text('Changer les accès ${ofName(_member.who)} ?'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (functions, opens) in [(gained, true), (lost, false)])
          if (functions.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 10), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(opens ? Icons.add_circle_outline : Icons.remove_circle_outline, size: 20, color: opens ? AdminColors.green : AdminColors.red),
            const SizedBox(width: 8),
            Expanded(child: Text('${opens ? 'Gagne' : 'Perd tout de suite'} : ${accessNames(functions)}.')),
          ])),
        if (raise != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: AdminNotice(
            'Une hausse est en cours : ${grouped(raise.perDay)} e-mails par jour. Retirer l’accès ne l’arrête pas : elle reste jusqu’au $until.')),
        if (unread != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: AdminNotice(unread)),
        Text('C’est inscrit au journal. Tu peux revenir en arrière à tout moment.', style: Theme.of(context).textTheme.bodySmall),
      ]),
      actions: [
        OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Retour')),
        if (raise != null) FilledButton.tonal(onPressed: () => Navigator.pop(context, _Save.andEndRaise), child: const Text('Enregistrer et revenir à la normale')),
        FilledButton(onPressed: () => Navigator.pop(context, _Save.only), child: const Text('Enregistrer')),
      ],
    ));
    if (choice == null || !mounted) return;
    await _run(() async {
      final applied = <String>[];
      Object? failure;
      try {
        for (final function in lost) {
          for (final access in _member.accesses!.where((a) => a.function == function)) {
            await s.api.revoke(s.client!, s.clientRef, s.admin!, access.grantId, 'FIN_DE_MISSION');
          }
          applied.add(function);
        }
        for (final function in gained) {
          await s.api.grant(s.client!, s.clientRef, s.admin!, _member.accountId, function, 'NOUVELLE_MISSION');
          applied.add(function);
        }
      } on Object catch (problem) {
        if (applied.isEmpty) rethrow;
        s.handleSessionLoss(problem);
        failure = problem;
      }
      var done = failure == null ? 'Accès ${ofName(_member.who)} enregistrés.'
          : 'Enregistré : ${accessNames(applied)}. Pas encore : ${accessNames({...gained, ...lost}.difference(applied.toSet()))} (${messageFor(failure)})';
      if (choice == _Save.andEndRaise && applied.contains(_budget)) {
        // The access is gone whatever happens next; a failed return to normal is said, never hidden behind it.
        try {
          await s.api.endEmailBudgetRaise(s.client!, s.clientRef, s.admin!);
          done += ' Le budget d’e-mails est revenu à la normale.';
        } on Object catch (problem) {
          s.handleSessionLoss(problem);
          done += ' Le budget d’e-mails n’est pas revenu à la normale : ${messageFor(problem)} Termine sur la page « Budget d’e-mails », '
              'bouton « Revenir à la normale ».';
        }
      } else if (until != null && applied.contains(_budget)) {
        done += ' La hausse en cours reste jusqu’au $until.';
      }
      await _read(done);
    });
  }

  // ---- The person ----

  Future<void> _change() async {
    final choices = [for (final p in _team.assignable) if (!(p.post == _member.post && p.level == _member.level)) p];
    final chosen = await showDialog<(AssignablePost, String?)>(context: context,
        builder: (_) => _ChangePostDialog(member: _member, choices: choices, posts: _team.posts));
    if (chosen == null || !mounted) return;
    await _run(() async {
      await s.api.changePost(s.client!, s.clientRef, s.admin!, _member.accountId, chosen.$1, city: chosen.$2);
      await _read('Nouveau poste : ${chosen.$1.label}.');
    });
  }

  Future<void> _pause() async {
    final pause = !_member.paused;
    final sure = await _confirm(
      title: pause ? 'Mettre ${_member.who} en pause ?' : 'Fin de la pause pour ${_member.who} ?',
      lines: pause ? [
        'Ses accès et sa session d’administration se ferment tout de suite.',
        if (_member.prospector) 'Son code et ses QR ne comptent plus personne pendant la pause. Ses inscrits restent comptés.',
        'Son poste est gardé. « Reprendre » lui rend les mêmes accès. Son compte Ouimoon de client reste ouvert.',
      ] : ['Ses accès d’avant la pause reviennent tout de suite.', if (_member.prospector) 'Son code et ses QR comptent de nouveau.'],
      action: pause ? 'Mettre en pause' : 'Reprendre'); // never red: a break ends with one button, a removal does not
    if (sure != true || !mounted) return;
    await _run(() async {
      await s.api.pauseMember(s.client!, s.clientRef, s.admin!, _member.accountId, pause: pause);
      await _read(pause ? 'En pause. Ses accès sont fermés.' : 'De retour, avec ses accès.');
    });
  }

  Future<void> _remove() async {
    final sure = await _confirm(title: 'Retirer ${_member.who} de l’équipe ?', lines: [
      'Tous ses accès et ses sessions d’administration se ferment tout de suite. Les invitations en attente qui viennent de ce compte sont annulées.',
      if (_member.prospector) 'Son code et ses QR ne comptent plus personne. Ses inscrits restent comptés, et son code de parrain refonctionne.',
      'Son compte Ouimoon de client reste ouvert. Pour une absence, choisis plutôt la pause.',
    ], action: 'Retirer de l’équipe', destructive: true);
    if (sure != true || !mounted) return;
    await _run(() async {
      await s.api.removeMember(s.client!, s.clientRef, s.admin!, _member.accountId);
      if (mounted) Navigator.of(context).pop('${_member.who} n’est plus dans l’équipe.');
    });
  }

  Future<void> _readHistory() => _run(() async {
    final grants = await s.api.grants(s.client!, s.clientRef, s.admin!);
    if (mounted) setState(() { _history = [for (final g in grants) if (g.accountId == _member.accountId) g]; _historyFull = grants.length >= 200; });
  });

  /// Two people give accesses: each line says who did it.
  String _by(String account) {
    if (account == _member.accountId || !uuidPattern.hasMatch(account)) return '';
    if (account == s.client!.accountId) return ' · par toi';
    final member = _team.members.where((m) => m.accountId == account).firstOrNull;
    return member == null ? '' : member.superAdmin ? ' · par le fondateur' : ' · par ${member.who}';
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, m = _member;
    final width = MediaQuery.sizeOf(context).width, side = width > 900 ? (width - 840) / 2 : 16.0;
    final mayChange = m.manageable && !m.withoutPost && !m.paused && _team.assignable.any((p) => !(p.post == m.post && p.level == m.level));
    final acts = [
      if (mayChange) OutlinedButton.icon(onPressed: _busy ? null : _change, icon: const Icon(Icons.swap_horiz), label: const Text('Changer de poste')),
      if (m.manageable && !m.withoutPost && !m.paused)
        OutlinedButton.icon(onPressed: _busy ? null : _pause, icon: const Icon(Icons.pause_circle_outline), label: const Text('Mettre en pause')),
      // Whom the founder paused, he alone removes: a button that can only be refused is not shown.
      if (m.manageable && (!m.paused || m.resumable)) OutlinedButton.icon(style: OutlinedButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
          onPressed: _busy ? null : _remove, icon: const Icon(Icons.person_remove_outlined), label: const Text('Retirer de l’équipe')),
    ];
    return UnsavedGuard(unsaved: _changes > 0, child: Scaffold(
      appBar: AppBar(title: Text(m.you ? 'Toi' : m.who)),
      bottomNavigationBar: SaveBar(changes: _changes, busy: _busy, done: _done, problem: _problem,
          onCancel: () => setState(() { _on = _held; _problem = null; }), onSave: _save),
      body: ListView(padding: EdgeInsets.fromLTRB(side, 8, side, 32), children: [
        if (_busy) LinearProgressIndicator(color: AdminColors.ink),
        if (m.paused) Padding(padding: const EdgeInsets.only(bottom: 12), child: AdminPanel(children: [
          AdminNotice('En pause depuis le ${shortDate(m.pausedAt!)}. Aucun accès ne marche.', icon: Icons.pause_circle_outline),
          if (m.resumable) AdminActions(children: [FilledButton.icon(onPressed: _busy ? null : _pause, icon: const Icon(Icons.play_arrow), label: const Text('Reprendre'))])
          else if (m.manageable) Text('Cette pause vient du fondateur : lui seul peut y mettre fin, ou retirer cette personne de l’équipe.', style: text.bodyMedium),
        ])),
        AdminPanel(children: [
          AdminHeading(postLabel(m.post, m.level)),
          if (m.superAdmin) Text('Tous les accès. Ce rôle ne se donne ni ne se retire ici.', style: text.bodyMedium)
          else if (!m.withoutPost) Text(postDetail(AssignablePost(m.post, m.level!)), style: text.bodyMedium)
          else Text('Aucun poste : seulement les accès allumés ci-dessous, sans pause possible : éteins-les pour arrêter. Pour un poste, envoie une invitation à son adresse.', style: text.bodyMedium),
          if (m.email != null) SelectableText(m.email!, style: text.titleSmall),
          FactorStatus(member: m),
          if (acts.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: AdminActions(minWidth: 200, children: acts)),
        ]),
        // His code is told apart from the others only to somebody who reads the files: without that, nothing could be shown here.
        if (m.prospector && s.canSeeCommercials && s.canExamine) Padding(padding: const EdgeInsets.only(top: 20), child: ProspectorPanel(key: ValueKey(m.paused), session: s, accountId: m.accountId)),
        if (_mayGive) ...[
          const SizedBox(height: 20),
          AdminHeading(m.paused ? 'Ses accès au retour' : 'Ses accès', icon: Icons.key_outlined, count: '${_on.length}',
              subtitle: m.paused ? 'Ils reviennent tels quels avec « Reprendre ».' : 'Allume ou éteins, puis touche « Enregistrer ». Rien ne change avant.'),
          AccessSwitches(
            offered: {..._team.giveable.where((f) => f != 'TEAM' || _postOpens.contains(f)), ..._held},
            on: _on, before: _held,
            locked: const {'PROSPECTION'},
            notes: {
              for (final a in m.accesses!) a.function: a.function == 'PROSPECTION' ? 'Vient avec le poste de prospecteur.' : a.fromPost ? 'Avec son poste.' : 'Donné à part.',
              for (final f in _postOpens) if (!_held.contains(f)) f: 'Son poste l’ouvre, mais il lui a été retiré.',
            },
            onChanged: _busy || m.paused ? null : (function, on) => setState(() { _done = _problem = null; on ? _on.add(function) : _on.remove(function); }),
          ),
          const SizedBox(height: 16),
          if (_history == null) AdminActions(children: [
            TextButton.icon(onPressed: _busy ? null : _readHistory, icon: const Icon(Icons.history), label: const Text('Voir l’historique de ses accès')),
          ]) else AdminPanel(gap: 0, children: [
            const AdminHeading('Historique de ses accès', icon: Icons.history),
            const SizedBox(height: 8),
            if (_history!.isEmpty) const Text('Aucun accès donné ou retiré.'),
            if (_historyFull) Text('Les retraits plus anciens sont dans la page «\u00a0Journal\u00a0».', style: text.bodySmall),
            for (final g in _history!) Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(functionLabels[g.function] ?? g.function, style: text.titleSmall),
              Text('Donné le ${shortDate(g.grantedAt)} · ${reasonLabel(g.reasonCode)}${_by(g.grantedBy)}', style: text.bodySmall),
              if (!g.active) Text('Retiré le ${shortDate(g.revokedAt!)} · ${reasonLabel(g.revokeReason)}${_by(g.revokedBy!)}', style: text.bodySmall),
            ])),
          ]),
        ],
        const SizedBox(height: 20),
        AdminPanel(children: [AccountIdLine(m.accountId)]),
      ]),
    ));
  }
}

enum _Save { only, andEndRaise }

/// Whether the 6-digit code is active, and the last time in the administration.
class FactorStatus extends StatelessWidget {
  const FactorStatus({super.key, required this.member});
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

class _ChangePostDialog extends StatefulWidget {
  const _ChangePostDialog({required this.member, required this.choices, required this.posts});
  final TeamMember member;
  final List<AssignablePost> choices;
  final List<PostView>? posts;
  @override
  State<_ChangePostDialog> createState() => _ChangePostDialogState();
}

class _ChangePostDialogState extends State<_ChangePostDialog> {
  AssignablePost? _post;
  String? _city;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, post = _post, prospector = post?.post == 'PROSPECTEUR';
    return AlertDialog(
      scrollable: true, insetPadding: const EdgeInsets.all(16),
      title: const Text('Changer de poste'),
      content: SizedBox(width: 400, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${widget.member.who} · poste actuel : ${postLabel(widget.member.post, widget.member.level)}.'),
        const SizedBox(height: 14),
        PostPicker(choices: widget.choices, value: post, posts: widget.posts, label: 'Nouveau poste', onChanged: (value) => setState(() => _post = value)),
        if (prospector) ...[const SizedBox(height: 14), CityPicker(value: _city, onChanged: (city) => setState(() => _city = city))],
        if (post != null) ...[
          const SizedBox(height: 12),
          Text('Les accès de l’ancien poste qui ne servent plus se ferment. Ceux donnés à part restent.'
              '${widget.member.prospector ? ' Son code de prospecteur ne compte plus personne ; ses inscrits restent comptés, et son code de parrain refonctionne.' : ''}'
              '${prospector ? ' Son code de prospecteur remplace son code de parrain, qui ne prend plus personne.' : ''}', style: text.bodySmall),
        ],
      ])),
      actions: [
        OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Retour')),
        FilledButton(onPressed: post == null || prospector && _city == null ? null : () => Navigator.pop(context, (post, prospector ? _city : null)), child: const Text('Changer de poste')),
      ],
    );
  }
}
