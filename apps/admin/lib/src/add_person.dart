import 'package:flutter/material.dart';

import 'admin_api.dart' show ApiProblem;
import 'admin_theme.dart';
import 'agent_session.dart';
import 'commercials_models.dart';
import 'models.dart';
import 'team_posts.dart';

/// « Ajouter quelqu'un »: an address and a post, in one window that stays open on a refusal, with the reason in it. K119
/// (founder, 1 January 2027): a prospector already has an Ouimoon account, and gets a code for a town, or the code of somebody
/// who had one without an account ([former]). It closes with the sentence to show, or null.
class AddPersonDialog extends StatefulWidget {
  const AddPersonDialog({super.key, required this.session, required this.choices, this.posts, this.post, this.former = const [], this.linked});
  final AgentSession session;
  final List<AssignablePost> choices;
  final List<PostView>? posts;
  /// The post already chosen, when the window opens from « Prospecteurs ».
  final AssignablePost? post;
  final List<CommercialView> former;
  /// The one of before to link, when the window opens from his card.
  final CommercialView? linked;
  @override
  State<AddPersonDialog> createState() => _AddPersonDialogState();
}

class _AddPersonDialogState extends State<AddPersonDialog> {
  final _email = TextEditingController();
  late AssignablePost? _post = widget.post;
  late CommercialView? _linked = widget.linked;
  String? _city;
  bool _busy = false;
  String? _problem;
  AgentSession get s => widget.session;
  bool get _prospector => _post?.post == 'PROSPECTEUR';

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final email = _email.text.trim().toLowerCase(), post = _post;
    if (!AgentSession.isEmail(email)) {
      setState(() => _problem = messageFor(const ApiProblem(400, 'EMAIL_INVALID')));
      return;
    }
    if (post == null) {
      setState(() => _problem = 'Choisis le poste à proposer.');
      return;
    }
    if (_prospector && _linked == null && _city == null) {
      setState(() => _problem = 'Choisis sa ville.');
      return;
    }
    setState(() { _busy = true; _problem = null; });
    try {
      await s.api.invite(s.client!, s.clientRef, s.admin!, email, post,
          city: _prospector && _linked == null ? _city : null, commercialId: _prospector ? _linked?.id : null);
      if (mounted) Navigator.pop(context, 'Invitation envoyée à $email (${post.label}).');
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() { _busy = false; _problem = messageFor(problem); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final linked = widget.linked;
    return AlertDialog(
      scrollable: true, insetPadding: const EdgeInsets.all(16),
      title: Text(linked != null ? 'Relier ${linked.name} à son compte' : widget.post?.post == 'PROSPECTEUR' ? 'Nommer un prospecteur' : 'Ajouter quelqu’un'),
      content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(controller: _email, autofocus: true, enabled: !_busy, keyboardType: TextInputType.emailAddress, autocorrect: false,
            decoration: InputDecoration(labelText: _prospector ? 'L’adresse de son compte Ouimoon' : 'Son adresse e-mail', hintText: 'paul.etoa@gmail.com')),
        if (widget.post == null) ...[
          const SizedBox(height: 14),
          PostPicker(choices: widget.choices, value: _post, posts: widget.posts, label: 'Poste proposé',
              onChanged: _busy ? null : (post) => setState(() { _post = post; _problem = null; })),
        ],
        if (_prospector) ...[
          const SizedBox(height: 14),
          if (linked == null && widget.former.isNotEmpty) ...[
            DropdownButtonFormField<CommercialView?>(
              isExpanded: true, itemHeight: null, initialValue: _linked,
              decoration: const InputDecoration(labelText: 'Son code'),
              items: [
                const DropdownMenuItem(value: null, child: Text('Un nouveau code')),
                for (final c in widget.former) DropdownMenuItem(value: c, child: Text('Le code ${ofName(c.name)} (${c.code})')),
              ],
              onChanged: _busy ? null : (value) => setState(() => _linked = value),
            ),
            const SizedBox(height: 14),
          ],
          if (_linked == null) CityPicker(value: _city, onChanged: _busy ? null : (city) => setState(() { _city = city; _problem = null; }))
          else Text('Il garde son code ${_linked!.code}, ses affiches et ses inscrits.', style: text.bodyMedium),
          const SizedBox(height: 14),
          const AdminNotice('Cette personne doit déjà avoir un compte Ouimoon à cette adresse, avec son prénom et son nom.'),
          const SizedBox(height: 10),
          Text('Son code de prospecteur remplace son code de parrain. Ceux qu’il inscrit n’ont pas de parrain.', style: text.bodySmall),
        ],
        if (_problem != null) Padding(padding: const EdgeInsets.only(top: 14), child: Semantics(liveRegion: true, child: AdminNotice(_problem!, urgent: true))),
        const SizedBox(height: 14),
        AdminHelp(title: 'Et après l’invitation ?', child: Text(_prospector
            ? 'Il reçoit un e-mail sans lien, valable 7 jours. Il ouvre admin.ouimoon.com avec son compte Ouimoon et active son code à 6 chiffres. '
                'Il y trouve « Mes inscrits ».'
            : 'La personne reçoit un e-mail sans lien, valable 7 jours. Elle crée son compte Ouimoon avec cette adresse si elle n’en a pas, '
                'puis ouvre admin.ouimoon.com et active son code à 6 chiffres.')),
      ])),
      actions: [
        OutlinedButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton.icon(onPressed: _busy ? null : _send, icon: const Icon(Icons.send_outlined, size: 18), label: Text(_busy ? 'Envoi…' : 'Envoyer l’invitation')),
      ],
    );
  }
}
