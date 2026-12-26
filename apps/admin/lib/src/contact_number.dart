import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'admin_api.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'end_date.dart' show frenchDay;
import 'filed_documents.dart' show inDouala;
import 'link_opener_none.dart' if (dart.library.js_interop) 'link_opener_web.dart' as links;
import 'models.dart';

typedef LinkOpener = void Function(String url, {required bool newTab});

/// The number a person gave to be called back (K100). [number]: null when none was given.
class ContactNumber {
  const ContactNumber(this.number, this.whatsapp, this.givenAt);
  final String? number;
  final bool whatsapp;
  final DateTime? givenAt;
  static final _international = RegExp(r'^\+[1-9][0-9]{7,14}$');

  factory ContactNumber.parse(Object? value) {
    final m = exact(value, {'number', 'whatsapp', 'givenAt'}), number = m['number'], whatsapp = m['whatsapp'];
    if (number == null) return const ContactNumber(null, false, null);
    if (number is! String || !_international.hasMatch(number) || whatsapp is! bool) throw const ResponseShapeError();
    return ContactNumber(number, whatsapp, instant(m['givenAt']));
  }
}

/// « +237 6 50 00 00 00 »; a number of another country stays as it is.
String spacedNumber(String number) {
  final known = RegExp(r'^(\+237|\+33)([0-9])([0-9]{2})([0-9]{2})([0-9]{2})([0-9]{2})$').firstMatch(number);
  return known == null ? number : [for (var i = 1; i <= 6; i++) known.group(i)].join(' ');
}

String whatsappLink(String number, String text) =>
    'https://wa.me/${number.replaceAll(RegExp('[^0-9]'), '')}?text=${Uri.encodeComponent(text)}';
String callLink(String number) => 'tel:$number';

/// What WhatsApp is opened with, for the agent to change or send: never a name, a paper or a reason, only what to do next.
String contactMessage(String? fileState) => 'Bonjour, ici l’équipe Ouimoon.${switch (fileState) {
  'draft' => ' Il te reste quelques éléments à envoyer pour terminer ton dossier chauffeur. As-tu besoin d’aide ?',
  'correction_requested' => ' Un élément de ton dossier chauffeur est à reprendre : ouvre Ouimoon pour voir lequel. As-tu besoin d’aide ?',
  _ => '',
}}';

String _refusal(Object problem) => switch (problem) {
  // A client's number, or a file not sent yet, is for the chief examiner, the deputy and the founder; a colleague's, for him alone.
  ApiProblem(code: 'RESOURCE_NOT_FOUND') => 'Ce numéro n’est pas accessible avec ton compte. Demande au chef examinateur ou au fondateur.',
  ApiProblem(code: 'TOO_MANY_REQUESTS') => 'Tu as lu trop de numéros aujourd’hui. Réessaie demain.',
  _ => messageFor(problem),
};

/// « Le joindre » (founder, 26 December 2026: « demande le numero actuel de préférence le numero whatsapp actif pour une
/// eventuel relance »), in a driver's file ([applicationId]) and in a person's sheet ([accountId]). The number is read on a
/// press only: each reading is written to the journal. Without ADMISSION there is no card.
class ContactNumberCard extends StatefulWidget {
  const ContactNumberCard({super.key, required this.session, this.applicationId, this.accountId, this.fileState, this.opener});
  final AgentSession session;
  final String? applicationId, accountId, fileState;
  final LinkOpener? opener;
  @override
  State<ContactNumberCard> createState() => _ContactNumberCardState();
}

class _ContactNumberCardState extends State<ContactNumberCard> {
  ContactNumber? _read;
  String? _error;
  bool _busy = false, _copied = false, _copyRefused = false;
  AgentSession get s => widget.session;

  Future<void> _load() async {
    setState(() { _busy = true; _error = null; });
    try {
      final read = await s.api.contactNumber(s.client!, s.clientRef, s.admin!, applicationId: widget.applicationId, accountId: widget.accountId);
      if (mounted) setState(() => _read = read);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _error = _refusal(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy(String number) async {
    try {
      await Clipboard.setData(ClipboardData(text: number));
      if (mounted) setState(() { _copied = true; _copyRefused = false; });
    } on Object {
      if (mounted) setState(() { _copied = false; _copyRefused = true; });
    }
  }

  void _open(String url, {required bool newTab}) => (widget.opener ?? links.openLink)(url, newTab: newTab);

  @override
  Widget build(BuildContext context) {
    if (!s.canExamine) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme, read = _read, number = read?.number;
    final message = contactMessage(widget.fileState);
    return AdminPanel(children: [
      AdminHeading('Le joindre', icon: Icons.perm_phone_msg_outlined,
          subtitle: read == null ? 'Chaque lecture d’un numéro est inscrite au journal.' : null),
      if (_error != null) Semantics(liveRegion: true, child: AdminNotice(_error!, urgent: true)),
      if (read == null)
        FilledButton.tonalIcon(onPressed: _busy ? null : _load, icon: Icon(_error == null ? Icons.visibility_outlined : Icons.refresh),
            label: Text(_busy ? 'Lecture…' : _error == null ? 'Voir son numéro' : 'Réessayer'))
      else if (number == null)
        Semantics(liveRegion: true, child: Text('Pas encore donné : cette personne le verra demandé à sa prochaine ouverture.', style: text.bodyMedium))
      else ...[
        Semantics(liveRegion: true, child: SelectableText(spacedNumber(number),
            style: text.titleLarge?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]))),
        Text('${read.whatsapp ? 'Sur WhatsApp' : 'Sans WhatsApp'} · donné le ${frenchDay(inDouala(read.givenAt!))}', style: text.bodySmall),
        AdminActions(children: [
          if (read.whatsapp)
            FilledButton.icon(onPressed: () => _open(whatsappLink(number, message), newTab: true),
                icon: const Icon(Icons.chat_outlined), label: const Text('Écrire sur WhatsApp'))
          else
            FilledButton.icon(onPressed: () => _open(callLink(number), newTab: false),
                icon: const Icon(Icons.call_outlined), label: const Text('Appeler')),
          OutlinedButton.icon(onPressed: () => _copy(number), icon: Icon(_copied ? Icons.check : Icons.copy_outlined),
              label: Text(_copied ? 'Copié' : 'Copier')),
        ]),
        if (_copyRefused)
          Semantics(liveRegion: true, child: Text('Ce navigateur ne permet pas de copier ici. Sélectionne le numéro '
              '(appui long sur téléphone) puis copie-le.', style: text.bodySmall?.copyWith(color: AdminColors.amber))),
        if (read.whatsapp) ...[
          Text('Message proposé : « $message »', style: text.bodySmall),
          Text('Tu peux le modifier dans WhatsApp avant de l’envoyer.', style: text.bodySmall),
        ],
      ],
    ]);
  }
}
