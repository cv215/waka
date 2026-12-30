import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'admin_theme.dart';
import 'agent_session.dart';

/// The identifier as shown: an invisible break mark after each dash, so that a line ends only between two groups.
String displayAccountId(String accountId) => accountId.replaceAll('-', '-\u200B');

/// Founder, 12 December 2026 (« que je puisse voir moi mais aussi eux de façon claire leur identifiant pour leur donner
/// des rôles ou en enlever »): an account identifier is always shown whole, in a fixed-width font, with « Copier »
/// beside it. It is not a secret: it opens nothing by itself, it only names the account.
class AccountIdLine extends StatefulWidget {
  const AccountIdLine(this.accountId, {super.key, this.label = 'Identifiant'});
  final String accountId;
  final String label;
  @override
  State<AccountIdLine> createState() => _AccountIdLineState();
}

class _AccountIdLineState extends State<AccountIdLine> {
  bool _copied = false;
  /// The browser refused the clipboard (an old browser, or a page without the right): say how to copy by hand.
  bool _refused = false;

  @override
  void didUpdateWidget(AccountIdLine old) {
    super.didUpdateWidget(old);
    if (old.accountId != widget.accountId) _copied = _refused = false;
  }

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.accountId));
      if (mounted) setState(() { _copied = true; _refused = false; });
    } on Object {
      if (mounted) setState(() { _copied = false; _refused = true; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Semantics(
      label: '${widget.label} : ${widget.accountId}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(widget.label, style: text.labelMedium?.copyWith(color: AdminColors.mute)),
        const SizedBox(height: 2),
        // On a phone the 36 characters do not fit on one line: it may break only after a dash, never inside a group,
        // and « Copier » goes below. What « Copier » puts on the clipboard is the identifier exactly as the server knows it.
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, children: [
          SelectableText(displayAccountId(widget.accountId),
              style: text.bodyMedium?.copyWith(fontFamily: 'monospace', fontWeight: FontWeight.w600, letterSpacing: 0.2)),
          TextButton.icon(
            onPressed: _copy,
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
            icon: Icon(_copied ? Icons.check : Icons.copy_outlined, size: 18),
            label: Text(_copied ? 'Copié' : 'Copier'),
          ),
        ]),
        if (_refused)
          Semantics(liveRegion: true, child: Text('Ce navigateur ne permet pas de copier ici. Sélectionne l’identifiant '
              '(appui long sur téléphone) puis copie-le.', style: text.bodySmall?.copyWith(color: AdminColors.amber))),
      ]),
    );
  }
}

/// « Mon identifiant », from the account menu of every agent: who they are, and what to send to the founder.
Future<void> showMyIdentity(BuildContext context, AgentSession session) {
  final client = session.client;
  if (client == null) return Future.value();
  return showDialog<void>(context: context, builder: (context) => AlertDialog(
    scrollable: true,
    title: const Text('Mon identifiant'),
    content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460), child: Column(
      mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        AccountIdLine(client.accountId, label: 'Identifiant de ton compte'),
        const SizedBox(height: 12),
        Text(session.canManageGrants
            ? 'Tu es le super administrateur. Les identifiants de tes membres sont dans Équipe, sur chaque personne.'
            : 'Si le fondateur ou son adjoint te le demande pour te donner un accès, copie-le et envoie-le-lui. Ce n’est pas un mot de passe : '
                'il ne permet pas d’entrer dans ton compte.'),
      ],
    )),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Fermer'))],
  ));
}
