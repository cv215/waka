import 'package:flutter/material.dart';

import 'access_switches.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'commercials_models.dart' show commercialCities;
import 'models.dart';
import 'tasks.dart' show Urgency, UrgencyPill;

/// The work of each post, in the words shown when choosing it (K42, founder, 4 December 2026). What a post opens is not written
/// here: the founder may change it (K119), so it is read from the server.
const postDetails = {
  'SUPPLEANT': 'Remplace le fondateur au quotidien. Donne et retire les accès des autres, jamais ceux du fondateur.',
  'EXAMINATEUR': 'Examine les dossiers des chauffeurs et décide qui peut conduire.',
  'SERVICE_CLIENT': 'Traite les signalements et les litiges des courses et des voyages.',
  'FINANCES': 'Suit les paiements, les remboursements et les versements aux chauffeurs.',
  'RH': 'Invite et gère les postes.',
  'MARKETING': 'Consulte les statistiques globales, sans donnée personnelle, et gère les offres de lancement.',
  'PUBLICITAIRE': 'Consulte les statistiques globales et gère les visuels.',
  'DESIGNER': 'Gère les visuels Ouimoon.',
  'GRAPHISTE': 'Gère les visuels Ouimoon.',
  'AUDITEUR': 'Consulte les actions sensibles en lecture seule.',
  'PROSPECTEUR': 'Inscrit des chauffeurs et des clients avec son code. Ne voit que ses inscrits : leur nom en court, comme « Serge N. ».',
};

/// « de Serge », « d’Amina »: a name inside a sentence.
String ofName(String name) => RegExp('^[aeiouàâäéèêëîïôöùûüœ]', caseSensitive: false).hasMatch(name) ? 'd’$name' : 'de $name';

String postLabel(String post, String? level) => switch (post) {
  'SUPER_ADMIN' => 'Super administrateur',
  TeamMember.noPost => 'Sans poste, accès donnés un par un',
  _ => AssignablePost(post, level ?? 'MEMBRE').label,
};

String postDetail(AssignablePost post) =>
    '${postDetails[post.post]}${post.level == 'CHEF' && post.post != 'SUPPLEANT' ? ' Peut inviter dans son service.' : ''}';

String _people(int count) => count == 0 ? 'aucune personne' : count == 1 ? '1 personne' : '$count personnes';

/// A post, then « Membre » or « Responsable » when both may be given: two short choices instead of one list of twenty lines.
class PostPicker extends StatelessWidget {
  const PostPicker({super.key, required this.choices, required this.value, required this.onChanged, this.posts, this.label = 'Poste'});
  final List<AssignablePost> choices;
  final AssignablePost? value;
  final ValueChanged<AssignablePost>? onChanged;
  /// What each post opens, when the reader may see it.
  final List<PostView>? posts;
  final String label;

  @override
  Widget build(BuildContext context) {
    final names = [for (final post in staffPosts.keys) if (choices.any((c) => c.post == post)) post];
    final chosen = value, levels = [for (final c in choices) if (c.post == chosen?.post) c.level];
    final opens = posts?.where((p) => p.post == chosen).firstOrNull;
    final text = Theme.of(context).textTheme;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DropdownButtonFormField<String>(
        isExpanded: true,
        itemHeight: null,
        initialValue: chosen?.post,
        decoration: InputDecoration(labelText: label),
        items: [for (final post in names) DropdownMenuItem(value: post, child: Text(staffPosts[post]!))],
        onChanged: onChanged == null ? null : (post) {
          if (post == null) return;
          final all = choices.where((c) => c.post == post);
          onChanged!(all.where((c) => c.level == (chosen?.level ?? 'MEMBRE')).firstOrNull ?? all.where((c) => c.level == 'MEMBRE').firstOrNull ?? all.first);
        },
      ),
      if (chosen != null && !chosen.alone && levels.length > 1) ...[
        const SizedBox(height: 10),
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: const [ButtonSegment(value: 'MEMBRE', label: Text('Membre')), ButtonSegment(value: 'CHEF', label: Text('Responsable'))],
          selected: {chosen.level},
          onSelectionChanged: onChanged == null ? null : (level) => onChanged!(AssignablePost(chosen.post, level.first)),
        ),
      ],
      if (chosen != null) ...[
        const SizedBox(height: 10),
        Text('${levels.length == 1 && !chosen.alone ? '${chosen.level == 'CHEF' ? 'Responsable' : 'Membre'}. ' : ''}${postDetail(chosen)}', style: text.bodyMedium),
        if (opens != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('Ouvre : ${accessNames(opens.functions)}.', style: text.bodySmall)),
      ],
    ]);
  }
}

/// The town of a prospector's code.
class CityPicker extends StatelessWidget {
  const CityPicker({super.key, required this.value, required this.onChanged});
  /// Null until somebody chooses: the town goes on his code for good, so none is chosen for them.
  final String? value;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
    Text('Sa ville', style: Theme.of(context).textTheme.labelMedium?.copyWith(color: AdminColors.mute)),
    const SizedBox(height: 6),
    Wrap(spacing: 8, runSpacing: 8, children: [
      for (final city in commercialCities.entries)
        ChoiceChip(label: Text(city.value), selected: value == city.key, onSelected: onChanged == null ? null : (_) => onChanged!(city.key)),
    ]),
  ]);
}

/// « Postes » (K119, the founder only): every post, what it opens today and how many people have it.
class PostsTab extends StatelessWidget {
  const PostsTab({super.key, required this.posts, required this.onOpen});
  final List<PostView> posts;
  final ValueChanged<PostView>? onOpen;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Choisis ce que chaque poste ouvre. Un changement vaut aussitôt pour tous ceux qui ont ce poste.', style: text.bodyMedium),
      const SizedBox(height: 12),
      AdminColumns(minWidth: 330, children: [
        for (final post in staffPosts.keys)
          if (posts.any((p) => p.post.post == post)) AdminPanel(key: ValueKey('post-$post'), gap: 2, padding: 10, children: [
            Padding(padding: const EdgeInsets.fromLTRB(10, 4, 10, 4), child: AdminHeading(staffPosts[post]!)),
            for (final view in [for (final level in const ['MEMBRE', 'CHEF']) ...posts.where((p) => p.post.post == post && p.post.level == level)])
              _Line(view: view, onTap: onOpen == null ? null : () => onOpen!(view)),
          ]),
      ]),
    ]);
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.view, required this.onTap});
  final PostView view;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final name = view.post.alone ? null : view.post.level == 'CHEF' ? 'Responsable' : 'Membre';
    final count = view.functions.length;
    return Semantics(button: true, child: InkWell(
      key: ValueKey('post-${view.post.post}-${view.post.level}'),
      onTap: onTap, borderRadius: AdminRadii.control,
      child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 52), child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(name == null ? (view.people == 0 ? 'Aucune personne' : _people(view.people)) : '$name · ${_people(view.people)}', style: text.titleSmall),
              if (view.changed) const UrgencyPill('Modifié', Urgency.normal),
            ]),
            const SizedBox(height: 3),
            Text(count > 4 ? '$count accès ouverts' : accessNames(view.functions), style: text.bodySmall),
          ])),
          const SizedBox(width: 4),
          Icon(Icons.chevron_right_rounded, color: AdminColors.mute, size: 20),
        ]),
      )),
    ));
  }
}

/// One post: what it opens, as switches. « Enregistrer » first asks the server who gains and who loses, says it, then applies.
class PostPage extends StatefulWidget {
  const PostPage({super.key, required this.session, required this.view});
  final AgentSession session;
  final PostView view;
  @override
  State<PostPage> createState() => _PostPageState();
}

class _PostPageState extends State<PostPage> {
  late PostView _view = widget.view;
  late Set<String> _on = {..._view.functions};
  bool _busy = false;
  String? _done, _problem;
  AgentSession get s => widget.session;
  Set<String> get _before => _view.functions.toSet();
  int get _changes => _on.difference(_before).length + _before.difference(_on).length;
  bool get _asAtStart => _on.length == _view.start.length && _view.start.every(_on.contains);

  Future<PostSetting?> _ask(Set<String> functions, {required bool save}) async {
    setState(() { _busy = true; _problem = _done = null; });
    try {
      return await s.api.setPost(s.client!, s.clientRef, s.admin!, _view.post, functions.toList()..sort(), save: save);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _problem = messageFor(problem));
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    final wanted = {..._on};
    final what = await _ask(wanted, save: false);
    if (what == null || !mounted) return;
    final sure = await showDialog<bool>(context: context, builder: (_) => _EffectsDialog(post: _view.post, effects: what.effects));
    if (sure != true || !mounted) return;
    final saved = await _ask(wanted, save: true);
    if (saved == null || !mounted) return;
    setState(() {
      _view = saved.post;
      _on = {...saved.post.functions};
      _done = 'Poste enregistré. ${saved.effects.any((e) => e.people > 0) ? 'Les accès ont changé tout de suite.' : 'Personne n’a gagné ni perdu d’accès aujourd’hui.'}';
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final width = MediaQuery.sizeOf(context).width, side = width > 900 ? (width - 840) / 2 : 16.0;
    final post = _view.post;
    return UnsavedGuard(unsaved: _changes > 0, child: Scaffold(
      appBar: AppBar(title: Text(post.label)),
      bottomNavigationBar: SaveBar(changes: _changes, busy: _busy, done: _done, problem: _problem,
          impossible: _on.isEmpty ? 'Un poste ouvre au moins un accès. Pour tout fermer à une personne, ouvre sa fiche et mets-la en pause.' : null,
          onCancel: () => setState(() { _on = _before; _problem = null; }), onSave: _save),
      body: ListView(padding: EdgeInsets.fromLTRB(side, 8, side, 32), children: [
        if (_busy) LinearProgressIndicator(color: AdminColors.ink),
        Text(postDetail(post), style: text.bodyMedium),
        const SizedBox(height: 4),
        Text(_view.people == 0 ? 'Personne n’a ce poste aujourd’hui.' : '${_people(_view.people)} ${_view.people > 1 ? 'ont' : 'a'} ce poste aujourd’hui.', style: text.titleSmall),
        AccessSwitches(
          offered: {for (final f in functionLabels.keys) if (f != 'HABILITATIONS' && (f != 'PROSPECTION' || post.post == 'PROSPECTEUR')) f},
          on: _on, before: _before,
          locked: const {'PROSPECTION'},
          notes: {'PROSPECTION': 'Toujours ouvert pour ce poste.',
            if (post.level == 'CHEF' && !post.alone) 'TEAM': 'Sans lui, un responsable n’invite plus personne.'},
          onChanged: _busy ? null : (function, on) => setState(() { _done = _problem = null; on ? _on.add(function) : _on.remove(function); }),
        ),
        if (!_asAtStart) Padding(padding: const EdgeInsets.only(top: 16), child: AdminActions(children: [
          OutlinedButton.icon(onPressed: _busy ? null : () => setState(() { _done = _problem = null; _on = {..._view.start}; }), icon: const Icon(Icons.restart_alt),
              label: const Text('Remettre comme au départ')),
        ])),
        const SizedBox(height: 16),
        const AdminHelp(title: 'Ce que ce réglage ne change pas', child: Text(
            'Un accès que tu as retiré à une personne sur sa fiche reste retiré. Un accès donné à part reste donné. Ton rôle de fondateur ne se donne par aucun poste.')),
        const SizedBox(height: 8),
        const AdminHelp(title: 'Quand quelqu’un d’autre donne ce poste', child: Text(
            'Ton suppléant ou un responsable donne le poste comme au départ. Ce que tu as ajouté ne suit que s’il a lui-même cet accès. Sinon, c’est toi qui l’allumes sur la fiche de la personne.')),
      ]),
    ));
  }
}

/// Who gains and who loses, before anything is applied.
class _EffectsDialog extends StatelessWidget {
  const _EffectsDialog({required this.post, required this.effects});
  final AssignablePost post;
  final List<PostEffect> effects;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true, insetPadding: const EdgeInsets.all(16),
      title: Text('Changer le poste « ${post.label} » ?'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final e in effects) Padding(padding: const EdgeInsets.only(bottom: 10), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(e.opens ? Icons.add_circle_outline : Icons.remove_circle_outline, size: 20, color: e.opens ? AdminColors.green : AdminColors.red),
          const SizedBox(width: 8),
          Expanded(child: Text('« ${functionLabels[e.function]} » ${e.opens ? 'ouvert' : 'fermé'} : ${switch ((e.people, e.opens)) {
            (0, true) => 'personne ne le reçoit aujourd’hui.', (0, false) => 'personne ne le perd aujourd’hui.',
            (1, true) => '1 personne le reçoit.', (1, false) => '1 personne le perd.',
            (final n, true) => '$n personnes le reçoivent.', (final n, false) => '$n personnes le perdent.',
          }}')),
        ])),
        Text('Ceux qui auront ce poste plus tard suivront ce réglage. C’est inscrit au journal.', style: Theme.of(context).textTheme.bodySmall),
      ]),
      actions: [
        OutlinedButton(onPressed: () => Navigator.pop(context, false), child: const Text('Retour')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Enregistrer')),
      ],
    );
  }
}

/// Leaving with changes that were not saved asks first.
class UnsavedGuard extends StatelessWidget {
  const UnsavedGuard({super.key, required this.unsaved, required this.child});
  final bool unsaved;
  final Widget child;

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop: !unsaved,
    onPopInvokedWithResult: (left, _) async {
      if (left) return;
      final leaves = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
        title: const Text('Partir sans enregistrer ?'),
        content: const Text('Tes changements ne sont pas encore appliqués. Ils seront perdus.'),
        actions: [
          OutlinedButton(onPressed: () => Navigator.pop(context, true), child: const Text('Partir')),
          FilledButton(onPressed: () => Navigator.pop(context, false), child: const Text('Rester')),
        ],
      ));
      if (leaves == true && context.mounted) Navigator.of(context).pop();
    },
    child: child,
  );
}
