import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'admin_api.dart' show ApiProblem;
import 'admin_theme.dart';
import 'agent_session.dart';
import 'governance_pages.dart' show shortDate;
import 'media_files.dart' show MediaSaver;
import 'media_files_none.dart' if (dart.library.js_interop) 'media_files_web.dart' as files;
import 'models.dart';
import 'reply_choices.dart';

/// Founder, 13 December 2026: « Boîte assistance ». The members he allows, or the chief of the customer service allows in
/// his service, read the e-mails received on assistance@ouimoon.com and answer them from the administration. The server
/// sends from that address with Ouimoon's own key (nobody receives it) and writes every e-mail to the journal with the
/// member's name. Received texts are shown as plain text only: no link, no picture and no page of the e-mail is ever
/// opened here. The founder keeps a copy of every received e-mail in his own mailbox.
const supportMailbox = 'assistance@ouimoon.com';
const mailMaxText = 10000, mailMaxSubject = 150;
final mailCursor = RegExp(r'^[0-9]{1,15}_[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');
final _reference = RegExp(r'^[A-HJ-NP-Z2-9]{8}$');
final _control = RegExp(r'[\u0000-\u001f\u007f]');
const _mailTypes = {'image/jpeg', 'image/png', 'image/webp', 'application/pdf'};

const _hello = ReplyOption('hello', 'Bonjour', 'Bonjour,');
const _safeMail = ReplyOption('security', 'Confidentialité',
    'Pour votre sécurité, n’envoyez aucun document personnel, mot de passe ou code de connexion par e-mail.');
const _signature = ReplyOption('signature', 'Signature', 'L’équipe d’assistance Ouimoon');

const _privateReplies = [
  _hello,
  _safeMail,
  ReplyOption('privacy', 'Mes données', 'Dans l’application Ouimoon, ouvrez « Compte », puis « Mes données ».'),
  _signature,
];

const _supportReplies = [
  _hello,
  ReplyOption('step', 'Étape bloquée', 'À quelle étape de l’application rencontrez-vous une difficulté ?'),
  ReplyOption('error', 'Message d’erreur',
      'Quel message d’erreur voyez-vous ? Merci de retirer toute information personnelle avant de répondre.'),
  _safeMail,
  // Each line can be sent on its own. Never ask for a document by e-mail.
  ReplyOption('identity', 'Pièce d’identité',
      'Déposez votre carte d’identité ou votre passeport uniquement dans l’application Ouimoon.'),
  ReplyOption('licence', 'Permis de conduire',
      'Déposez votre permis de conduire uniquement dans l’application Ouimoon.'),
  ReplyOption('registration', 'Carte grise',
      'Déposez la carte grise du véhicule uniquement dans l’application Ouimoon.'),
  ReplyOption('insurance', 'Assurance',
      'Déposez votre attestation d’assurance uniquement dans l’application Ouimoon.'),
  ReplyOption('inspection', 'Visite technique',
      'Déposez le justificatif de visite technique uniquement dans l’application Ouimoon.'),
  ReplyOption('owner', 'Autorisation du propriétaire',
      'Déposez l’autorisation du propriétaire du véhicule uniquement dans l’application Ouimoon.'),
  ReplyOption('transport', 'Licence de transport',
      'Déposez votre licence de transport uniquement dans l’application Ouimoon.'),
  ReplyOption('public-transport', 'Carte bleue de transport public',
      'Déposez votre carte bleue de transport public uniquement dans l’application Ouimoon.'),
  ReplyOption('paid-transport', 'Transport rémunéré',
      'Déposez votre autorisation de transport rémunéré uniquement dans l’application Ouimoon.'),
  ReplyOption('photos', 'Photos du véhicule',
      'Ajoutez les photos du véhicule uniquement dans l’application Ouimoon.'),
  _signature,
];

// A privacy conversation can be reopened in the inbox after the original request.
bool _privacySubject(String subject) {
  final title = subject.toLowerCase();
  return title.contains('données') || title.contains('suppression de compte');
}

bool mailTextAccepted(String text) => text.trim().isNotEmpty && text.length <= mailMaxText;
bool mailSubjectAccepted(String subject) =>
    subject.trim().isNotEmpty && subject.trim().length <= mailMaxSubject && !_control.hasMatch(subject) && !subject.contains('[#');
bool mailAddressAccepted(String address) {
  final a = address.trim().toLowerCase();
  return a.length <= 254 && RegExp(r'^[a-z0-9._%+-]{1,64}@[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,24}$').hasMatch(a) &&
      !a.endsWith('@ouimoon.com') && !a.endsWith('.ouimoon.com');
}

/// The first bytes of an attachment, as the server checked them when it was received.
bool mailBytesMatch(String type, Uint8List b) => switch (type) {
  'image/jpeg' => b.length > 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF,
  'image/png' => b.length > 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47,
  'image/webp' => b.length > 12 && b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46 && b[8] == 0x57 && b[9] == 0x45 &&
      b[10] == 0x42 && b[11] == 0x50,
  'application/pdf' => b.length > 5 && b[0] == 0x25 && b[1] == 0x50 && b[2] == 0x44 && b[3] == 0x46 && b[4] == 0x2D,
  _ => false,
};

String _text(Object? value, int max, {bool empty = true}) {
  if (value is! String || value.length > max || (!empty && value.isEmpty)) throw const ResponseShapeError();
  return value;
}

/// One conversation of the list.
class MailThread {
  const MailThread(this.id, this.reference, this.correspondent, this.subject, this.lastMessageAt, this.lastDirection, this.count,
      [this.verified = true]);
  final String id, reference, correspondent, subject, lastDirection;
  final DateTime lastMessageAt;
  final int count;
  /// Cloudflare found the sender's address authentic (or a member wrote first): otherwise it may be someone else's.
  final bool verified;
  factory MailThread.parse(Object? value) {
    final m = exact(value, {'id', 'reference', 'correspondent', 'subject', 'lastMessageAt', 'lastDirection', 'messageCount', 'verified'});
    final reference = m['reference'], direction = m['lastDirection'], count = m['messageCount'], verified = m['verified'];
    if (reference is! String || !_reference.hasMatch(reference) || !{'in', 'out'}.contains(direction) || count is! int ||
        count < 0 || count > 1000000 || verified is! bool) {
      throw const ResponseShapeError();
    }
    return MailThread(uuid(m['id']), reference, _text(m['correspondent'], 254, empty: false), _text(m['subject'], 300),
        instant(m['lastMessageAt']), direction as String, count, verified);
  }
}

class MailInbox {
  const MailInbox(this.threads, this.next, this.canManageAccess);
  final List<MailThread> threads;
  final String? next;
  final bool canManageAccess;
  factory MailInbox.parse(Object? value) {
    final m = exact(value, {'threads', 'next', 'canManageAccess'});
    final list = m['threads'], next = m['next'];
    if (list is! List || list.length > 50 || m['canManageAccess'] is! bool || (next != null && (next is! String || !mailCursor.hasMatch(next)))) {
      throw const ResponseShapeError();
    }
    final threads = List<MailThread>.unmodifiable(list.map(MailThread.parse));
    if (threads.map((t) => t.id).toSet().length != threads.length) throw const ResponseShapeError();
    return MailInbox(threads, next as String?, m['canManageAccess'] as bool);
  }
}

class MailAttachment {
  const MailAttachment(this.id, this.name, this.type, this.size);
  final String id, name, type;
  final int size;
  bool get image => type.startsWith('image/');
  factory MailAttachment.parse(Object? value) {
    final m = exact(value, {'id', 'name', 'type', 'size'});
    final size = m['size'];
    if (!_mailTypes.contains(m['type']) || size is! int || size < 1 || size > 5 * 1024 * 1024) throw const ResponseShapeError();
    return MailAttachment(uuid(m['id']), _text(m['name'], 120, empty: false), m['type'] as String, size);
  }
}

class MailMessage {
  const MailMessage(this.id, this.incoming, this.subject, this.text, this.at, this.sentBy, this.state, this.attachments, this.refused,
      [this.verified]);
  final String id, subject, text;
  final bool incoming;
  final DateTime at;
  final String? sentBy, state;
  final List<MailAttachment> attachments;
  final int refused;
  /// Received: whether Cloudflare found the sender's address authentic; null for what a member sent.
  final bool? verified;
  factory MailMessage.parse(Object? value) {
    final m = exact(value, {'id', 'direction', 'subject', 'text', 'at', 'sentBy', 'state', 'attachments', 'refusedAttachments', 'verified'});
    final direction = m['direction'], state = m['state'], parts = m['attachments'], refused = m['refusedAttachments'];
    final incoming = direction == 'in';
    final verified = m['verified'];
    if (incoming ? verified is! bool : verified != null) throw const ResponseShapeError();
    if (!{'in', 'out'}.contains(direction) || parts is! List || parts.length > 5 || refused is! int || refused < 0 || refused > 100 ||
        (incoming && state != null) || (!incoming && !{'sending', 'sent', 'failed'}.contains(state)) ||
        (!incoming && (parts.isNotEmpty || refused != 0))) {
      throw const ResponseShapeError();
    }
    final sentBy = m['sentBy'] == null ? null : _text(m['sentBy'], 254, empty: false);
    if (incoming && sentBy != null) throw const ResponseShapeError();
    return MailMessage(uuid(m['id']), incoming, _text(m['subject'], 300), _text(m['text'], 100000), instant(m['at']), sentBy,
        state as String?, List.unmodifiable(parts.map(MailAttachment.parse)), refused, verified as bool?);
  }
}

class MailConversation {
  const MailConversation(this.thread, this.messages);
  final MailThread thread;
  final List<MailMessage> messages;
  factory MailConversation.parse(Object? value) {
    final m = exact(value, {'thread', 'messages'});
    final list = m['messages'];
    if (list is! List || list.length > 200) throw const ResponseShapeError();
    return MailConversation(MailThread.parse(m['thread']), List.unmodifiable(list.map(MailMessage.parse)));
  }
}

class MailSent {
  const MailSent(this.threadId, this.messageId, this.state, this.replay);
  final String threadId, messageId, state;
  final bool replay;
  factory MailSent.parse(Object? value) {
    final m = exact(value, {'threadId', 'messageId', 'state', 'replay'});
    if (!{'sending', 'sent', 'failed'}.contains(m['state']) || m['replay'] is! bool) throw const ResponseShapeError();
    return MailSent(uuid(m['threadId']), uuid(m['messageId']), m['state'] as String, m['replay'] as bool);
  }
}

class MailAccessMember {
  const MailAccessMember(this.accountId, this.email, this.post, this.level, this.grantId, this.grantedByYou, this.mayChange, {this.paused = false});
  final String accountId, post, level;
  final String? email, grantId;
  /// [paused]: on a break, nothing opens for them and nothing can be given (K119).
  final bool grantedByYou, mayChange, paused;
  bool get holds => grantId != null;
  factory MailAccessMember.parse(Object? value) {
    final m = exact(value, {'accountId', 'email', 'post', 'level', 'grantId', 'grantedByYou', 'mayChange',
      if (value is Map && value.containsKey('pausedAt')) 'pausedAt'});
    final post = m['post'], level = m['level'];
    if (post is! String || !reasonPattern.hasMatch(post) || !{'CHEF', 'MEMBRE'}.contains(level) || m['grantedByYou'] is! bool ||
        m['mayChange'] is! bool) {
      throw const ResponseShapeError();
    }
    return MailAccessMember(uuid(m['accountId']), m['email'] == null ? null : _text(m['email'], 254, empty: false), post,
        level as String, m['grantId'] == null ? null : uuid(m['grantId']), m['grantedByYou'] as bool, m['mayChange'] as bool,
        paused: optionalInstant(m['pausedAt']) != null);
  }
}

class MailAccess {
  const MailAccess(this.superAdmin, this.members);
  final bool superAdmin;
  final List<MailAccessMember> members;
  factory MailAccess.parse(Object? value) {
    final m = exact(value, {'superAdmin', 'members'});
    final list = m['members'];
    if (m['superAdmin'] is! bool || list is! List || list.length > 500) throw const ResponseShapeError();
    return MailAccess(m['superAdmin'] as bool, List.unmodifiable(list.map(MailAccessMember.parse)));
  }
}

String _wait(Duration? wait) {
  if (wait == null) return 'plus tard';
  if (wait.inMinutes < 1) return 'dans une minute';
  if (wait.inHours < 1) return 'dans ${wait.inMinutes} min';
  return 'dans ${wait.inHours} h ${(wait.inMinutes % 60).toString().padLeft(2, '0')}';
}

/// The words for a refusal of this page.
String mailMessage(Object problem, {bool sending = false}) {
  if (problem is ApiProblem) {
    if (problem.code == 'RATE_LIMITED') {
      return 'Limite atteinte : 40 e-mails par personne et 200 pour toute l’équipe sur 24 heures. Réessaie ${_wait(problem.retryAfter)}.';
    }
    if (sending && problem.status == 503) {
      return 'L’e-mail n’est pas parti. Réessaie avec le même texte : il ne partira qu’une fois.';
    }
    if (problem.code == 'IDEMPOTENCY_KEY_REUSED') return 'Le texte a changé depuis le premier envoi. Touche de nouveau « Envoyer ».';
    if (sending && problem.status == 400) {
      return 'Vérifie l’adresse (pas d’adresse en @ouimoon.com), l’objet ($mailMaxSubject caractères au plus) et le texte '
          '(${_thousands(mailMaxText)} caractères au plus).';
    }
    if (problem.code == 'POST_NOT_ALLOWED') {
      return 'Tu ne peux pas changer cet accès : le chef du service client le donne seulement aux membres de son service, '
          'et retire seulement ce qu’il a donné.';
    }
  }
  return messageFor(problem);
}

String _thousands(int n) => n >= 1000 ? '${n ~/ 1000} ${(n % 1000).toString().padLeft(3, '0')}' : '$n';

String _size(int bytes) => bytes < 1024 * 1024 ? '${(bytes / 1024).ceil()} Ko' : '${(bytes / (1024 * 1024)).toStringAsFixed(1).replaceAll('.', ',')} Mo';

/// « Boîte assistance »: the list of conversations and, on a computer, the one open beside it.
class SupportMailPage extends StatefulWidget {
  const SupportMailPage({super.key, required this.session, this.saver});
  final AgentSession session;
  final MediaSaver? saver;
  @override
  State<SupportMailPage> createState() => _SupportMailPageState();
}

class _SupportMailPageState extends State<SupportMailPage> {
  final _threads = <MailThread>[];
  String? _next, _open, _message;
  bool _loading = false, _canManageAccess = false, _loaded = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool more = false, bool keep = false}) async {
    if (_loading) return;
    setState(() { _loading = true; if (!keep) _message = null; });
    try {
      final inbox = await s.api.supportThreads(s.client!, s.clientRef, s.admin!, before: more ? _next : null);
      if (!mounted) return;
      setState(() {
        if (!more) _threads.clear();
        _threads.addAll(inbox.threads.where((t) => !_threads.any((known) => known.id == t.id)));
        _next = inbox.next;
        _canManageAccess = inbox.canManageAccess;
        _loaded = true;
      });
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _message = mailMessage(problem));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _compose() async {
    final sent = await showDialog<MailSent>(context: context, builder: (_) => _ComposeDialog(session: s));
    if (sent == null || !mounted) return;
    setState(() { _open = sent.threadId; _message = 'E-mail envoyé depuis $supportMailbox.'; });
    await _load(keep: true);
  }

  Future<void> _access() => showDialog<void>(context: context, builder: (_) => _AccessDialog(session: s));

  void _changed() => _load(keep: true);

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, size) {
      final open = _open;
      final split = size.maxWidth >= 900 && open != null;
      // Keep the draft and the list in place during a change of width.
      return Stack(fit: StackFit.expand, children: [
        Offstage(offstage: !split && open != null, child: Align(
            alignment: split ? Alignment.topLeft : Alignment.topCenter,
            child: ConstrainedBox(constraints: BoxConstraints(maxWidth: split ? 380 : 880), child: _list(context)))),
        if (open != null) Positioned.fill(left: split ? 381 : 0, child: _ConversationView(
            key: ValueKey(open), session: s, threadId: open, saver: widget.saver, onChanged: _changed,
            onBack: split ? null : () => setState(() => _open = null))),
        if (split) const Positioned(top: 0, bottom: 0, left: 380, child: VerticalDivider(width: 1)),
      ]);
    });
  }

  Widget _list(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(padding: const EdgeInsets.fromLTRB(12, 16, 12, 48), children: [
      AdminHeading('Boîte assistance', subtitle: supportMailbox,
          trailing: IconButton(tooltip: _loading ? 'Chargement…' : 'Actualiser', icon: const Icon(Icons.refresh),
              onPressed: _loading ? null : _load)),
      const SizedBox(height: 10),
      AdminActions(children: [
        FilledButton.icon(key: const Key('mail-compose'), onPressed: _compose, icon: const Icon(Icons.edit_outlined, size: 18),
            label: const Text('Écrire')),
        if (_canManageAccess)
          OutlinedButton.icon(key: const Key('mail-access'), onPressed: _access, icon: const Icon(Icons.key_outlined, size: 18),
              label: const Text('Qui y a accès')),
      ]),
      Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text(
          'Réponses depuis cette adresse. Chaque envoi est journalisé à ton nom.',
          style: theme.textTheme.bodySmall)),
      if (_loading) const LinearProgressIndicator(),
      const Divider(height: 1),
      if (_message != null) Padding(padding: const EdgeInsets.only(bottom: 8),
          child: Semantics(liveRegion: true, child: Text(_message!))),
      if (_loaded && _threads.isEmpty)
        Padding(padding: const EdgeInsets.all(8), child: Text('Aucun e-mail pour l’instant.', style: TextStyle(color: AdminColors.mute))),
      for (final t in _threads) ...[
        _ThreadTile(thread: t, selected: t.id == _open, onTap: () => setState(() => _open = t.id)),
        const Divider(height: 1),
      ],
      if (_next != null)
        Padding(padding: const EdgeInsets.only(top: 8), child: AdminActions(children: [
          OutlinedButton.icon(onPressed: _loading ? null : () => _load(more: true),
              icon: const Icon(Icons.expand_more), label: const Text('Conversations plus anciennes')),
        ])),
    ]);
  }
}

class _ThreadTile extends StatelessWidget {
  const _ThreadTile({required this.thread, required this.selected, required this.onTap});
  final MailThread thread;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final waiting = thread.lastDirection == 'in';
    return Material(
      color: selected ? AdminColors.chip : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        key: ValueKey('mail-thread-${thread.id}'),
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(waiting ? Icons.mark_email_unread_outlined : Icons.reply, size: 20,
                color: waiting ? AdminColors.amber : AdminColors.mute,
                semanticLabel: waiting ? 'Reçu, en attente de réponse' : 'Répondu'),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(thread.subject.isEmpty ? '(sans objet)' : thread.subject, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall),
              const SizedBox(height: 3),
              Text(thread.correspondent, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 4),
              Wrap(spacing: 10, runSpacing: 3, children: [
                Text(waiting ? 'À répondre' : 'Répondu', style: theme.textTheme.bodySmall?.copyWith(
                    color: waiting ? AdminColors.amber : AdminColors.mute)),
                Text(shortDate(thread.lastMessageAt), style: theme.textTheme.bodySmall),
                Text('${thread.count} message${thread.count > 1 ? 's' : ''}', style: theme.textTheme.bodySmall),
              ]),
            ])),
            Icon(Icons.chevron_right, size: 20, color: AdminColors.mute),
          ]),
        ),
      ),
    );
  }
}

/// One conversation: every message in plain text, the attachments to download, and the answer box.
class _ConversationView extends StatefulWidget {
  const _ConversationView({super.key, required this.session, required this.threadId, required this.onChanged, this.onBack,
      this.saver});
  final AgentSession session;
  final String threadId;
  final VoidCallback onChanged;
  final VoidCallback? onBack;
  final MediaSaver? saver;
  @override
  State<_ConversationView> createState() => _ConversationViewState();
}

class _ConversationViewState extends State<_ConversationView> {
  final _answer = TextEditingController();
  MailConversation? _conversation;
  String? _message, _error;
  bool _loading = false, _sending = false;
  /// One key per text: a second click, or a retry after a failure, sends the same e-mail once.
  String? _key, _keyText;
  final _downloading = <String>{};
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _answer.dispose();
    super.dispose();
  }

  /// [keep]: the message just shown (an answer sent) stays while the conversation is read again.
  Future<void> _load({bool keep = false}) async {
    if (_loading) return;
    setState(() { _loading = true; if (!keep) _message = null; });
    try {
      final conversation = await s.api.supportConversation(s.client!, s.clientRef, s.admin!, widget.threadId);
      if (mounted) setState(() => _conversation = conversation);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _message = mailMessage(problem));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _send() async {
    final text = _answer.text;
    if (_sending || !mailTextAccepted(text)) return;
    if (_keyText != text) { _key = randomKey(); _keyText = text; }
    setState(() { _sending = true; _error = null; });
    try {
      final sent = await s.api.supportReply(s.client!, s.clientRef, s.admin!, widget.threadId, _key!, text);
      if (!mounted) return;
      _answer.clear();
      _key = null; _keyText = null;
      setState(() => _message = sent.replay ? 'Cette réponse était déjà partie : rien n’a été envoyé une deuxième fois.'
          : 'Réponse envoyée à ${_conversation?.thread.correspondent ?? 'ton correspondant'}.');
      widget.onChanged();
      await _load(keep: true);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _error = mailMessage(problem, sending: true));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _download(MailAttachment a, {bool show = false}) async {
    if (_downloading.contains(a.id)) return;
    setState(() { _downloading.add(a.id); _message = null; });
    try {
      final bytes = await s.api.supportAttachment(s.client!, s.clientRef, s.admin!, a);
      if (!mounted) return;
      if (show && a.image) {
        await showDialog<void>(context: context, builder: (context) {
          final screen = MediaQuery.sizeOf(context);
          return AlertDialog(
            constraints: const BoxConstraints(minWidth: 280, maxWidth: 948),
            title: Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            content: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: (screen.width - 96).clamp(200, 900), maxHeight: (screen.height - 240).clamp(160, 900)),
              child: ClipRRect(borderRadius: BorderRadius.circular(8), child: InteractiveViewer(child: Image.memory(bytes,
                  fit: BoxFit.contain, semanticLabel: a.name,
                  errorBuilder: (_, _, _) => const Padding(padding: EdgeInsets.all(24), child: Text('Image illisible.'))))),
            ),
            actions: [
              OutlinedButton.icon(onPressed: () => (widget.saver ?? files.saveMedia)(a.name, bytes),
                  icon: const Icon(Icons.download_outlined), label: const Text('Télécharger')),
              FilledButton.icon(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close), label: const Text('Fermer')),
            ],
          );
        });
      } else {
        (widget.saver ?? files.saveMedia)(a.name, bytes);
        setState(() => _message = 'Téléchargement lancé : ${a.name}');
      }
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _message = mailMessage(problem));
    } finally {
      if (mounted) setState(() => _downloading.remove(a.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = _conversation;
    final ready = mailTextAccepted(_answer.text) && !_sending;
    final generic = c == null || !c.thread.verified || _privacySubject(c.thread.subject) ||
        c.messages.any((m) => m.incoming && m.verified != true);
    return ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 48), children: [
      Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            if (widget.onBack != null) IconButton(tooltip: 'Retour aux conversations', onPressed: widget.onBack,
                icon: const Icon(Icons.arrow_back)),
            Expanded(child: Text(c == null ? 'Conversation' : (c.thread.subject.isEmpty ? '(sans objet)' : c.thread.subject),
                style: theme.textTheme.titleLarge)),
            IconButton(tooltip: 'Recharger', onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh)),
          ]),
          if (c != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: SelectableText(
              'Avec ${c.thread.correspondent} · référence #${c.thread.reference}', style: theme.textTheme.bodySmall)),
          if (c != null && !c.thread.verified) Padding(key: const Key('mail-unverified'), padding: const EdgeInsets.only(bottom: 12),
              child: const AdminNotice('Adresse non vérifiée. Ne donne aucune information personnelle. '
                  'La réponse remplace l’objet par « Assistance Ouimoon » avec la référence.')),
          if (_message != null) Padding(padding: const EdgeInsets.only(bottom: 8),
              child: Semantics(liveRegion: true, child: Text(_message!))),
          if (c != null) for (final m in c.messages) _bubble(context, m),
          if (c != null) ...[
            const SizedBox(height: 16),
            ReplyChoices(id: 'mail-answer', title: generic ? 'Choisir des phrases' : 'Phrases et pièces',
                controller: _answer, maxLength: mailMaxText, enabled: !_sending, onChanged: () => setState(() {}),
                options: generic ? _privateReplies : _supportReplies),
            const SizedBox(height: 8),
            TextField(
              key: const Key('mail-answer'),
              controller: _answer,
              enabled: !_sending,
              minLines: 4,
              maxLines: 12,
              maxLength: mailMaxText,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Ta réponse', alignLabelWithHint: true,
                  hintText: 'Bonjour, merci pour votre message…'),
            ),
            Text('$supportMailbox → ${c.thread.correspondent} · Référence incluse. Envoi journalisé à ton nom.',
                style: theme.textTheme.bodySmall),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 8),
                child: Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: AdminColors.red)))),
            const SizedBox(height: 8),
            AdminActions(children: [
              FilledButton.icon(key: const Key('mail-send'), onPressed: ready ? _send : null,
                  icon: const Icon(Icons.send_outlined), label: Text(_sending ? 'Envoi…' : 'Envoyer la réponse')),
            ]),
          ],
        ],
      ))),
    ]);
  }

  Widget _bubble(BuildContext context, MailMessage m) {
    final theme = Theme.of(context);
    final inset = MediaQuery.sizeOf(context).width < 660 ? 8.0 : 32.0;
    final who = m.incoming ? (_conversation?.thread.correspondent ?? '') : 'Ouimoon · ${m.sentBy ?? 'un membre de l’équipe'}';
    final state = switch (m.state) {
      'failed' => ' · non envoyé',
      'sending' => ' · envoi en cours',
      _ => '',
    };
    return Padding(
      padding: EdgeInsets.only(bottom: 12, left: m.incoming ? 0 : inset, right: m.incoming ? inset : 0),
      child: DecoratedBox(
        decoration: BoxDecoration(color: m.incoming ? AdminColors.wash : AdminColors.chip, borderRadius: BorderRadius.circular(12),
            border: Border.all(color: m.state == 'failed' ? AdminColors.red : AdminColors.line)),
        child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('$who · ${shortDate(m.at)}$state${m.verified == false ? ' · adresse non vérifiée' : ''}', style: theme.textTheme.bodySmall?.copyWith(
              color: m.state == 'failed' ? AdminColors.red : AdminColors.mute)),
          const SizedBox(height: 6),
          // Plain text only: an address or a link in an e-mail is never something to click here.
          SelectableText(m.text.isEmpty ? '(message vide)' : m.text, style: theme.textTheme.bodyMedium),
          if (m.attachments.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final a in m.attachments) ActionChip(
              key: ValueKey('mail-attachment-${a.id}'),
              avatar: Icon(a.image ? Icons.image_outlined : Icons.picture_as_pdf_outlined, size: 18),
              label: Text('${a.name} · ${_size(a.size)}'),
              onPressed: _downloading.contains(a.id) ? null : () => _download(a, show: a.image),
            ),
          ])),
          if (m.refused > 0) Padding(padding: const EdgeInsets.only(top: 8), child: Text(
              m.refused == 1
                  ? '1 pièce jointe n’a pas été gardée (seules les images et les PDF de 5 Mo au plus le sont). Elle reste dans la '
                      'copie envoyée au fondateur.'
                  : '${m.refused} pièces jointes n’ont pas été gardées (seules les images et les PDF de 5 Mo au plus le sont). '
                      'Elles restent dans la copie envoyée au fondateur.',
              style: theme.textTheme.bodySmall?.copyWith(color: AdminColors.amber))),
        ])),
      ),
    );
  }
}

/// Opens « Écrire » already addressed: the answer to a request about personal data (22 December 2026). True once sent.
Future<bool> writeFromSupport(BuildContext context, AgentSession session, {required String to, required String subject}) async =>
    await showDialog<MailSent>(context: context,
        builder: (_) => _ComposeDialog(session: session, to: to, subject: subject, privacy: true)) != null;

/// « Écrire »: a first e-mail to an address, from assistance@ouimoon.com.
class _ComposeDialog extends StatefulWidget {
  const _ComposeDialog({required this.session, this.to = '', this.subject = '', this.privacy = false});
  final AgentSession session;
  final String to, subject;
  final bool privacy;
  @override
  State<_ComposeDialog> createState() => _ComposeDialogState();
}

class _ComposeDialogState extends State<_ComposeDialog> {
  late final _to = TextEditingController(text: widget.to), _subject = TextEditingController(text: widget.subject);
  final _text = TextEditingController();
  String? _key, _keyed, _error;
  bool _busy = false;
  AgentSession get s => widget.session;

  @override
  void dispose() {
    _to.dispose();
    _subject.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final signature = '${_to.text}\u0000${_subject.text}\u0000${_text.text}';
    if (_keyed != signature) { _key = randomKey(); _keyed = signature; }
    setState(() { _busy = true; _error = null; });
    try {
      final sent = await s.api.supportCompose(s.client!, s.clientRef, s.admin!, _key!, _to.text, _subject.text, _text.text);
      if (mounted) Navigator.pop(context, sent);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() { _busy = false; _error = mailMessage(problem, sending: true); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final address = _to.text.trim();
    final ready = mailAddressAccepted(address) && mailSubjectAccepted(_subject.text) && mailTextAccepted(_text.text) && !_busy;
    final ownDomain = address.toLowerCase().endsWith('ouimoon.com');
    final generic = widget.privacy || _privacySubject(_subject.text);
    return AlertDialog(
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 568),
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      title: const Text('Nouvel e-mail'),
      content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(key: const Key('mail-to'), controller: _to, enabled: !_busy, keyboardType: TextInputType.emailAddress,
              autocorrect: false, onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: 'À', hintText: 'herve.manga@gmail.com',
                  errorText: ownDomain ? 'Pas d’e-mail vers une adresse Ouimoon depuis la boîte assistance.' : null)),
          const SizedBox(height: 12),
          TextField(key: const Key('mail-subject'), controller: _subject, enabled: !_busy, maxLength: mailMaxSubject,
              onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Objet', hintText: 'Votre course du 12 décembre')),
          const SizedBox(height: 4),
          ReplyChoices(id: 'mail-text', title: generic ? 'Choisir des phrases' : 'Phrases et pièces',
              controller: _text, maxLength: mailMaxText, enabled: !_busy, onChanged: () => setState(() {}),
              options: generic ? _privateReplies : _supportReplies),
          const SizedBox(height: 8),
          TextField(key: const Key('mail-text'), controller: _text, enabled: !_busy, minLines: 5, maxLines: 12, maxLength: mailMaxText,
              onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Message', alignLabelWithHint: true)),
          Text('Depuis $supportMailbox · Nom, heure et adresse journalisés.',
              style: Theme.of(context).textTheme.bodySmall),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 12),
              child: Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: AdminColors.red)))),
        ],
      ))),
      actions: [
        OutlinedButton.icon(onPressed: _busy ? null : () => Navigator.pop(context),
            icon: const Icon(Icons.close), label: const Text('Annuler')),
        FilledButton.icon(key: const Key('mail-compose-send'), onPressed: ready ? _send : null,
            icon: const Icon(Icons.send_outlined), label: Text(_busy ? 'Envoi…' : 'Envoyer')),
      ],
    );
  }
}

/// « Qui y a accès »: the founder sees the whole team; the chief of the customer service sees the members of his service.
class _AccessDialog extends StatefulWidget {
  const _AccessDialog({required this.session});
  final AgentSession session;
  @override
  State<_AccessDialog> createState() => _AccessDialogState();
}

class _AccessDialogState extends State<_AccessDialog> {
  MailAccess? _access;
  String? _message;
  String? _busy;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final access = await s.api.supportAccess(s.client!, s.clientRef, s.admin!);
      if (mounted) setState(() => _access = access);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _message = mailMessage(problem));
    }
  }

  Future<void> _change(MailAccessMember member) async {
    setState(() { _busy = member.accountId; _message = null; });
    try {
      if (member.holds) {
        await s.api.supportRevoke(s.client!, s.clientRef, s.admin!, member.grantId!);
      } else {
        await s.api.supportGrant(s.client!, s.clientRef, s.admin!, member.accountId);
      }
      final name = member.email ?? 'ce membre';
      if (mounted) setState(() => _message = member.holds ? 'Accès retiré à $name, tout de suite.' : 'Accès donné à $name.');
      await _load();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _message = mailMessage(problem));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final access = _access;
    return AlertDialog(
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 608),
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      title: const Text('Accès à la boîte'),
      content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(access == null ? 'Chargement…' : access.superAdmin
              ? 'Tu gères tous les accès. Ton adjoint et le chef du service client autorisé peuvent aussi en donner.'
              : 'Tu peux donner l’accès aux membres du service client et retirer tes propres attributions. '
                  'Ils ne peuvent pas le transmettre. Le fondateur peut tout retirer.', style: theme.textTheme.bodySmall),
          const SizedBox(height: 12),
          if (_message != null) Padding(padding: const EdgeInsets.only(bottom: 8),
              child: Semantics(liveRegion: true, child: Text(_message!))),
          if (access != null && access.members.isEmpty)
            Text(access.superAdmin ? 'Personne dans l’équipe pour l’instant.' : 'Aucun membre dans le service client pour l’instant.'),
          if (access != null) for (final m in access.members)
            Column(key: ValueKey('mail-member-${m.accountId}'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Divider(height: 16),
              Text(m.email ?? '${m.accountId.substring(0, 8)}…', style: theme.textTheme.titleSmall),
              Text('${staffPosts[m.post] ?? m.post}${m.level == 'CHEF' ? ' · chef' : ''} · '
                  '${m.paused ? 'en pause, aucun accès ne marche' : m.holds ? (m.grantedByYou ? 'a l’accès (donné par toi)' : 'a l’accès') : 'n’a pas l’accès'}',
                  style: theme.textTheme.bodySmall),
              if (m.mayChange) ...[
                const SizedBox(height: 6),
                m.holds
                    ? OutlinedButton.icon(onPressed: _busy == null ? () => _change(m) : null,
                        icon: const Icon(Icons.remove_circle_outline), label: Text(_busy == m.accountId ? '…' : 'Retirer'))
                    : FilledButton.icon(onPressed: _busy == null ? () => _change(m) : null,
                        icon: const Icon(Icons.add), label: Text(_busy == m.accountId ? '…' : 'Donner')),
              ],
            ]),
        ],
      ))),
      actions: [OutlinedButton.icon(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close), label: const Text('Fermer'))],
    );
  }
}
