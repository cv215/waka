import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'admin_theme.dart';
import 'chat_pictures.dart';
import 'chat_pictures_none.dart' if (dart.library.js_interop) 'chat_pictures_web.dart' as device;
import 'tasks.dart' show LoadingRows;
import 'team_chat.dart';

/// « Messages » (K114): the groups and the people on one side, the open conversation on the other; on a phone, one then the
/// other. Texts are plain: an address or a link is never something to touch here.
class TeamChatPage extends StatelessWidget {
  const TeamChatPage({super.key, required this.chat, this.picker, this.now});
  final TeamChat chat;
  final PicturePicker? picker;
  final DateTime Function()? now;

  static bool sideBySide(double width) => width >= 860;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: chat, builder: (context, _) => LayoutBuilder(builder: (context, box) {
    final split = sideBySide(box.maxWidth), one = chat.conversation;
    final conversation = one == null ? null : _Conversation(key: ValueKey('chat-${one.id}'), chat: chat, conversation: one, picker: picker ?? device.pickPictures,
        now: now ?? DateTime.now, onBack: split ? null : () => chat.openConversation(null));
    // The phone's own « back » returns to the list, on every screen that shows one then the other.
    if (!split) {
      return PopScope(canPop: conversation == null || !chat.shown, onPopInvokedWithResult: (popped, _) { if (!popped) chat.openConversation(null); },
          child: conversation ?? _List(chat: chat, now: now ?? DateTime.now));
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(width: 380, child: _List(chat: chat, now: now ?? DateTime.now, side: 14)),
      const VerticalDivider(width: 1),
      Expanded(child: conversation ?? const _Quiet(icon: Icons.forum_outlined, title: 'Choisis une conversation', text: 'Le groupe, ou une personne en privé.')),
    ]);
  }));
}

const _months = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];
String _time(DateTime at) { final d = at.toLocal(); return '${'${d.hour}'.padLeft(2, '0')}:${'${d.minute}'.padLeft(2, '0')}'; }
bool _sameDay(DateTime a, DateTime b) { final x = a.toLocal(), y = b.toLocal(); return x.year == y.year && x.month == y.month && x.day == y.day; }
String _day(DateTime at, DateTime now) {
  final d = at.toLocal(), today = now.toLocal();
  if (_sameDay(at, now)) return 'Aujourd’hui';
  if (_sameDay(at, DateTime(today.year, today.month, today.day - 1))) return 'Hier';
  return '${d.day == 1 ? '1er' : d.day} ${_months[d.month - 1]}${d.year == today.year ? '' : ' ${d.year}'}';
}

// ---- The list ----

class _List extends StatelessWidget {
  const _List({required this.chat, required this.now, this.side = 8});
  final TeamChat chat;
  /// The room on both sides: under the logo of the bar on a computer.
  final double side;
  final DateTime Function() now;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, home = chat.home;
    final groups = home?.conversations.where((one) => !one.direct).toList() ?? const [];
    final people = home?.conversations.where((one) => one.direct).toList() ?? const [];
    // The latest first; those nobody wrote in yet keep the server's order.
    int latest(ChatConversation a, ChatConversation b) => a.last == null || b.last == null ? (a.last == null ? 1 : 0) - (b.last == null ? 1 : 0) : b.last!.at.compareTo(a.last!.at);
    final ordered = [...people.where((one) => one.last != null)]..sort(latest);
    ordered.addAll(people.where((one) => one.last == null));
    Widget heading(String title) => Padding(padding: const EdgeInsets.fromLTRB(10, 18, 10, 6), child: Semantics(header: true,
        child: Text(title, style: text.titleSmall?.copyWith(color: AdminColors.mute))));
    return ListView(key: const PageStorageKey('chat-list'), padding: EdgeInsets.fromLTRB(side, 12, side, 32), children: [
      Padding(padding: const EdgeInsets.only(left: 10), child: Row(children: [
        Expanded(child: Semantics(header: true, child: Text('Messages', style: text.titleLarge))),
        IconButton(tooltip: 'Actualiser', onPressed: chat.loading ? null : () { chat.changed(); chat.refresh(byPerson: true); }, icon: const Icon(Icons.refresh)),
      ])),
      if (home == null && chat.loading) const Padding(padding: EdgeInsets.only(top: 12), child: LoadingRows(count: 5)),
      if (chat.problem != null) _Problem(chat.problem!, onRetry: () => chat.refresh(byPerson: true)),
      if (home != null && home.conversations.isEmpty) const Padding(padding: EdgeInsets.only(top: 40), child: _Quiet(icon: Icons.forum_outlined,
          title: 'Personne à qui écrire pour l’instant', text: 'Dès qu’une personne rejoint l’équipe, le groupe et sa conversation privée apparaissent ici.')),
      if (groups.isNotEmpty) ...[heading('Groupes'), for (final one in groups) _Row(chat: chat, one: one, now: now())],
      if (ordered.isNotEmpty) ...[heading('En privé'), for (final one in ordered) _Row(chat: chat, one: one, now: now())],
      if (groups.isNotEmpty || ordered.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(10, 20, 10, 0),
          child: Text('Les messages sont effacés après un an. N’écris jamais un mot de passe ici.', style: text.bodySmall)),
    ]);
  }
}

/// A group and a person never look alike: a square with several heads, a circle with the person's initial.
class _Face extends StatelessWidget {
  const _Face(this.one, {this.size = 44});
  final ChatConversation one;
  final double size;

  @override
  Widget build(BuildContext context) {
    final named = one.direct && one.post != null;
    return ExcludeSemantics(child: Container(width: size, height: size, alignment: Alignment.center,
      decoration: BoxDecoration(color: one.kind == 'team' ? AdminColors.ink : AdminColors.chip, shape: one.direct ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: one.direct ? null : AdminRadii.tile),
      child: named ? Text(String.fromCharCode(one.title.runes.first).toUpperCase(), textScaler: TextScaler.noScaling,
              style: TextStyle(fontSize: size * 0.42, fontWeight: FontWeight.w700, color: AdminColors.ink))
          : Icon(one.kind == 'team' ? Icons.groups : one.kind == 'service' ? Icons.workspaces_outlined : Icons.person_outline, size: size * 0.52,
              color: one.kind == 'team' ? AdminColors.paper : AdminColors.ink)));
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.chat, required this.one, required this.now});
  final TeamChat chat;
  final ChatConversation one;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, last = one.last, unread = one.unread > 0, selected = chat.open == one.id;
    final draft = chat.thread(one.id).draft.text.trim();
    final failed = chat.thread(one.id).outgoing.any((m) => m.failed), pictures = chat.thread(one.id).pictures.length;
    final begun = draft.isNotEmpty ? draft : pictures == 0 ? '' : pictures == 1 ? '1 image' : '$pictures images';
    final said = last == null ? null : switch (last.kind) { 'photo' => 'Photo', 'removed' => 'Message retiré', _ => last.text ?? '' };
    // Who took it back is written in the conversation: here a name would read as if that person had done it.
    final who = last == null || last.kind == 'removed' ? '' : last.mine ? 'Toi : ' : one.direct ? '' : '${last.by} : ';
    final (words, color) = failed ? ('Un message n’est pas parti', AdminColors.red) : begun.isNotEmpty && !selected ? ('Brouillon : $begun', AdminColors.amber)
        : said == null ? (one.direct ? one.post ?? 'Aucun message' : '${one.people.length} personnes', AdminColors.mute) : ('$who$said', unread ? AdminColors.ink : AdminColors.mute);
    return Padding(padding: const EdgeInsets.only(bottom: 2), child: Semantics(selected: selected, button: true, child: Material(
      color: selected ? AdminColors.chip : Colors.transparent, borderRadius: AdminRadii.tile,
      child: InkWell(key: ValueKey('chat-row-${one.id}'), borderRadius: AdminRadii.tile, onTap: () => chat.openConversation(one.id),
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10), child: Row(children: [
          _Face(one),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(one.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: text.titleSmall?.copyWith(fontWeight: unread ? FontWeight.w700 : FontWeight.w600))),
              if (last != null) Padding(padding: const EdgeInsets.only(left: 8), child: Text(_sameDay(last.at, now) ? _time(last.at) : _day(last.at, now),
                  style: text.bodySmall?.copyWith(color: unread ? AdminColors.ink : AdminColors.mute))),
            ]),
            if (one.direct && one.post != null && said != null) Text(one.post!, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodySmall),
            const SizedBox(height: 2),
            Row(children: [
              if (last?.kind == 'photo' && !failed && (begun.isEmpty || selected)) Padding(padding: const EdgeInsets.only(right: 4),
                  child: Icon(Icons.photo_outlined, size: 16, color: color)),
              Expanded(child: Text(words, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: text.bodyMedium?.copyWith(color: color, fontWeight: unread ? FontWeight.w600 : null))),
              if (unread) Padding(padding: const EdgeInsets.only(left: 8), child: Badge(backgroundColor: AdminColors.ink, textColor: AdminColors.paper,
                  label: Text(one.unread > 99 ? '99+' : '${one.unread}', semanticsLabel: '${one.unread} non lu${one.unread > 1 ? 's' : ''}'))),
            ]),
          ])),
        ]))),
    )));
  }
}

class _Quiet extends StatelessWidget {
  const _Quiet({required this.icon, required this.title, required this.text});
  final IconData icon;
  final String title, text;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme;
    return Center(child: Padding(padding: const EdgeInsets.all(24), child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 360),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 36, color: AdminColors.mute),
          const SizedBox(height: 12),
          Text(title, textAlign: TextAlign.center, style: style.titleMedium),
          const SizedBox(height: 6),
          Text(text, textAlign: TextAlign.center, style: style.bodyMedium?.copyWith(color: AdminColors.mute)),
        ]))));
  }
}

class _Problem extends StatelessWidget {
  const _Problem(this.words, {required this.onRetry});
  final String words;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Semantics(liveRegion: true, child: Container(margin: const EdgeInsets.all(8), padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
    decoration: BoxDecoration(color: AdminColors.redWash, borderRadius: AdminRadii.tile),
    child: Row(children: [
      Icon(Icons.error_outline, size: 18, color: AdminColors.red),
      const SizedBox(width: 8),
      Expanded(child: Text(words, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AdminColors.red))),
      TextButton(onPressed: onRetry, child: const Text('Réessayer')),
    ])));
}

// ---- One conversation ----

class _Conversation extends StatefulWidget {
  const _Conversation({super.key, required this.chat, required this.conversation, required this.picker, required this.now, this.onBack});
  final TeamChat chat;
  final ChatConversation conversation;
  final PicturePicker picker;
  final DateTime Function() now;
  final VoidCallback? onBack;
  @override
  State<_Conversation> createState() => _ConversationState();
}

class _ConversationState extends State<_Conversation> {
  final _scroll = ScrollController();
  late final FocusNode _writing = FocusNode(onKeyEvent: _key);
  /// The message whose « Copier » and « Retirer » are shown.
  String? _chosen;
  bool _picking = false, _away = false;
  String? _said;
  /// The list grows on both sides of this place: older messages above it, new ones below. So nothing moves under somebody
  /// reading above when a message arrives. Everything up to [_anchor] is above; it follows the last message at the bottom.
  final _middle = GlobalKey();
  int _anchor = 0, _leavingBefore = 0;
  bool _low = true;
  ChatConversation get one => widget.conversation;
  TeamChat get chat => widget.chat;
  ChatThread get thread => chat.thread(one.id);

  static bool get _keyboard => switch (defaultTargetPlatform) { TargetPlatform.windows || TargetPlatform.macOS || TargetPlatform.linux => true, _ => false };

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_moved);
    thread.atEnd = true;
    // Straight to writing on a computer; a phone keeps its keyboard down until one touches the field.
    if (_keyboard) WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _writing.requestFocus(); });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _writing.dispose();
    super.dispose();
  }

  void _moved() {
    final position = _scroll.position, up = position.pixels - position.minScrollExtent;
    if (position.pixels > position.maxScrollExtent - 300 && !thread.olderFailed) chat.older(one.id);
    final away = up > 400, low = up < 60;
    if (away == _away && low == _low) return;
    setState(() { _away = away; _low = low; });
    chat.atEnd(one.id, low);
  }

  /// On a computer, Enter sends and Shift + Enter goes to the next line.
  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (!_keyboard || event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.enter && event.logicalKey != LogicalKeyboardKey.numpadEnter
        || HardwareKeyboard.instance.isShiftPressed || thread.draft.value.composing.isValid) {
      return KeyEventResult.ignored;
    }
    _send();
    return KeyEventResult.handled;
  }

  bool get _ready {
    final text = chatClean(thread.draft.text).trim();
    return (text.isNotEmpty || thread.pictures.isNotEmpty) && (text.isEmpty || chatTextAccepted(text));
  }

  void _send() {
    if (!_ready) return;
    chat.send(one.id);
    setState(() { _said = null; _chosen = null; });
    _toLast();
  }

  void _toLast() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    // After the jump, which measures from where the new messages were.
    setState(() {
      _low = true;
      _away = false;
      _anchor = thread.lastSeq;
    });
    chat.atEnd(one.id, true);
  }

  Future<void> _pick() async {
    if (_picking) return;
    final room = chatPicturesAtOnce - thread.pictures.length;
    if (room <= 0) { setState(() => _said = '$chatPicturesAtOnce images au plus à la fois.'); return; }
    setState(() => _said = null);
    try {
      final chosen = await widget.picker(room, () { if (mounted) setState(() => _picking = true); });
      thread.pictures.addAll(chosen.pictures.take(room));
      final said = [
        if (chosen.tooMany > 0) '$chatPicturesAtOnce images au plus à la fois : ${chosen.tooMany == 1 ? 'la dernière n’a pas été prise' : 'les ${chosen.tooMany} dernières n’ont pas été prises'}.',
        if (chosen.unreadable > 0) chosen.unreadable == 1 ? 'Une image n’a pas pu être lue. Choisis une photo JPEG ou PNG.'
            : '${chosen.unreadable} images n’ont pas pu être lues. Choisis des photos JPEG ou PNG.',
      ];
      if (said.isNotEmpty) _said = said.join(' ');
    } on Object catch (_) {
      _said = 'L’image n’a pas pu être lue. Réessaie.';
    } finally {
      _picking = false;
      if (mounted) setState(() {});
      chat.changed();
    }
  }

  Future<void> _remove(ChatMessage message) async {
    final sure = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: Text(message.photo ? 'Retirer cette image ?' : 'Retirer ce message ?'),
      content: Text(message.mine ? 'Il disparaît pour tout le monde, pour toujours.'.replaceFirst('Il', message.photo ? 'Elle' : 'Il')
          : '${message.photo ? 'Elle disparaît' : 'Il disparaît'} pour tout le monde, pour toujours. Le journal gardera que tu l’as ${message.photo ? 'retirée' : 'retiré'}.'),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Garder')),
        FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Retirer')),
      ],
    ));
    if (sure != true || !mounted) return;
    setState(() => _chosen = null);
    final problem = await chat.remove(one.id, message);
    if (problem != null && mounted) setState(() => _said = problem);
  }

  void _people() => showDialog<void>(context: context, builder: (context) => AlertDialog(
    title: Text(one.title),
    content: SizedBox(width: 360, child: ListView(shrinkWrap: true, children: [
      for (final person in one.people) ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.person_outline, color: AdminColors.mute),
          title: Text('${person.name ?? person.post}${person.you ? ' (toi)' : ''}'), subtitle: person.name == null ? null : Text(person.post)),
    ])),
    actions: [FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Fermer'))],
  ));

  Future<void> _show(ChatMessage message, Uint8List bytes) => showDialog<void>(context: context, builder: (context) => Dialog.fullscreen(backgroundColor: Colors.black,
    child: SafeArea(child: Column(children: [
      Row(children: [
        IconButton(tooltip: 'Fermer', color: Colors.white, onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close)),
        Expanded(child: Text('${message.mine ? 'Toi' : message.by} · ${_day(message.at, widget.now())} ${_time(message.at)}', maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 14))),
        if (message.removable) IconButton(tooltip: 'Retirer', color: Colors.white, icon: const Icon(Icons.delete_outline),
            onPressed: () { Navigator.of(context).pop(); _remove(message); }),
      ]),
      Expanded(child: InteractiveViewer(maxScale: 6, child: Center(child: Image.memory(bytes, fit: BoxFit.contain, semanticLabel: 'Image envoyée par ${message.mine ? 'toi' : message.by}')))),
    ]))));

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, fresh = _low ? 0 : thread.messages.where((m) => !m.mine && m.seq > _anchor).length;
    // On a phone the list is not on the screen: what is wrong with it stops the conversation too, and is said here.
    final problem = thread.problem ?? (widget.onBack != null || !thread.loaded ? chat.problem : null);
    // A phone lying down with its keyboard up: only what is needed to write stays.
    return LayoutBuilder(builder: (context, box) { final tight = box.maxHeight < 230; return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (tight) const SizedBox.shrink() else Material(color: AdminColors.paper, child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 58), child: Row(children: [
        if (widget.onBack != null) IconButton(tooltip: 'Toutes les conversations', onPressed: widget.onBack, icon: const Icon(Icons.arrow_back))
        else const SizedBox(width: 16),
        Expanded(child: InkWell(onTap: one.direct ? null : _people, borderRadius: AdminRadii.control, child: Padding(padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            _Face(one, size: 38),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Semantics(header: true, child: Text(one.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.titleMedium)),
              Text(one.direct ? 'En privé${one.post == null ? '' : ' · ${one.post}'}' : '${one.people.length} personnes · voir qui', maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: text.bodySmall),
            ])),
          ])))),
        const SizedBox(width: 12),
      ]))),
      const Divider(height: 1),
      if (problem != null && !tight) _Problem(problem, onRetry: () => chat.refresh(byPerson: true)) else const SizedBox.shrink(),
      Expanded(child: Stack(children: [
        Positioned.fill(child: _messages(context, problem)),
        if (fresh > 0) Positioned(right: 14, bottom: 12, child: Semantics(liveRegion: true, child: FloatingActionButton.extended(key: const Key('chat-fresh'), heroTag: null, elevation: 2,
            extendedPadding: const EdgeInsets.symmetric(horizontal: 14), backgroundColor: AdminColors.ink, foregroundColor: AdminColors.paper, onPressed: _toLast,
            icon: const Icon(Icons.arrow_downward, size: 20), label: Text(fresh == 1 ? '1 nouveau message' : '$fresh nouveaux messages'))))
        else if (_away) Positioned(right: 14, bottom: 12, child: FloatingActionButton.small(heroTag: null, tooltip: 'Aller au dernier message', elevation: 2,
            backgroundColor: AdminColors.ink, foregroundColor: AdminColors.paper, onPressed: _toLast, child: const Icon(Icons.arrow_downward))),
      ])),
      _composer(context, tight),
    ]); });
  }

  Widget _messages(BuildContext context, String? problem) {
    final all = thread.messages, outgoing = thread.outgoing;
    if (!thread.loaded && all.isEmpty && outgoing.isEmpty) {
      return problem == null ? const Center(child: CircularProgressIndicator()) : const SizedBox.shrink();
    }
    if (all.isEmpty && outgoing.isEmpty) {
      return _Quiet(icon: one.direct ? Icons.lock_outline : Icons.forum_outlined, title: 'Aucun message pour l’instant',
          text: one.direct ? 'Vous êtes deux à lire ici : ${one.title} et toi.'
              : one.people.length == 2 ? 'Écris le premier : une autre personne le lira.' : 'Écris le premier : ${one.people.length - 1} autres personnes le liront.');
    }
    return LayoutBuilder(builder: (context, box) {
      final widest = (box.maxWidth * 0.8).clamp(180.0, 520.0);
      if (_low && !(_scroll.hasClients && _scroll.position.isScrollingNotifier.value)) {
        _anchor = all.lastOrNull?.seq ?? 0;
        if (_scroll.hasClients && _scroll.position.pixels < 0) _scroll.position.correctPixels(0);
      } else {
        // What the person sent before going up to read takes the place it had while leaving: nothing moves.
        for (var gone = _leavingBefore - outgoing.length; gone > 0; gone--) {
          final next = all.where((m) => m.seq > _anchor).firstOrNull;
          if (next == null || !next.mine) break;
          _anchor = next.seq;
        }
      }
      _leavingBefore = outgoing.length;
      final above = all.where((m) => m.seq <= _anchor).length, still = _anchor == (all.lastOrNull?.seq ?? 0);
      Widget row(int at) {
        final message = all[at], before = at == 0 ? null : all[at - 1];
        final newDay = before == null || !_sameDay(before.at, message.at);
        return Column(key: ValueKey(message.id), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (newDay) _dayLine(context, message.at),
          _bubble(context, message, widest, named: !message.mine && !one.direct && (newDay || before.mine || before.by != message.by || before.post != message.post),
              close: !newDay && before.by == message.by && before.post == message.post && before.mine == message.mine),
        ]);
      }
      // From the bottom up: what is leaving, the new ones, then those above.
      final leaving = [for (final message in outgoing) _leaving(context, message, widest)];
      return CustomScrollView(controller: _scroll, reverse: true, center: _middle, keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, slivers: [
        SliverPadding(padding: still ? EdgeInsets.zero : const EdgeInsets.fromLTRB(12, 0, 12, 14), sliver: SliverList.list(children: [
          for (var at = above; at < all.length; at++) row(at),
          if (!still) ...leaving,
        ])),
        SliverPadding(key: _middle, padding: const EdgeInsets.fromLTRB(12, 14, 12, 14), sliver: SliverList.builder(
          itemCount: (still ? leaving.length : 0) + above + 1,
          itemBuilder: (context, i) {
            final under = still ? leaving.length : 0;
            if (i < under) return leaving[under - 1 - i];
            final at = above - 1 - (i - under);
            return at < 0 ? _older(context) : row(at);
          })),
      ]);
    });
  }

  Widget _older(BuildContext context) {
    if (!thread.more) return const SizedBox(height: 4);
    return Center(child: Padding(padding: const EdgeInsets.all(8), child: thread.loadingOlder
        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
        : TextButton(onPressed: () => chat.older(one.id, byPerson: true), child: Text(thread.olderFailed ? 'Pas de réponse. Réessayer' : 'Messages plus anciens'))));
  }

  Widget _dayLine(BuildContext context, DateTime at) => Center(child: Container(margin: const EdgeInsets.symmetric(vertical: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4), decoration: BoxDecoration(color: AdminColors.wash, borderRadius: BorderRadius.circular(20)),
      child: Text(_day(at, widget.now()), style: Theme.of(context).textTheme.bodySmall)));

  static BorderRadius _shape(bool mine) => BorderRadius.only(topLeft: const Radius.circular(16), topRight: const Radius.circular(16),
      bottomLeft: Radius.circular(mine ? 16 : 4), bottomRight: Radius.circular(mine ? 4 : 16));

  Widget _bubble(BuildContext context, ChatMessage message, double widest, {required bool named, required bool close}) {
    final text = Theme.of(context).textTheme, mine = message.mine, chosen = _chosen == message.id;
    final ground = mine ? AdminColors.ink : AdminColors.chip, ink = mine ? AdminColors.paper : AdminColors.ink;
    void choose() => setState(() => _chosen = chosen ? null : message.id);
    final Widget content;
    if (message.removed) {
      content = Container(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8), decoration: BoxDecoration(border: Border.all(color: AdminColors.line), borderRadius: _shape(mine)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.block, size: 15, color: AdminColors.mute),
          const SizedBox(width: 6),
          Flexible(child: Text(message.removedBy == 'founder' && !mine ? 'Message retiré par le fondateur' : message.removedBy == 'founder' ? 'Ton message a été retiré par le fondateur' : mine ? 'Tu as retiré ce message' : 'Message retiré',
              style: text.bodyMedium?.copyWith(color: AdminColors.mute, fontStyle: FontStyle.italic))),
        ]));
    } else if (message.photo) {
      content = _Picture(chat: chat, conversation: one.id, message: message, widest: widest.clamp(0, 300), shape: _shape(mine), onOpen: (bytes) => _show(message, bytes), onHold: choose);
    } else {
      content = Material(color: ground, borderRadius: _shape(mine), child: InkWell(borderRadius: _shape(mine), onTap: choose, onLongPress: choose, onSecondaryTap: choose,
          child: Padding(padding: const EdgeInsets.fromLTRB(13, 9, 13, 9), child: Text(message.text!, style: text.bodyLarge?.copyWith(fontSize: 15, height: 1.35, color: ink)))));
    }
    return Padding(padding: EdgeInsets.only(top: close ? 3 : 10), child: Align(alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(constraints: BoxConstraints(maxWidth: widest), child: Column(crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start, children: [
        if (named) Padding(padding: const EdgeInsets.only(left: 4, bottom: 3), child: Text.rich(TextSpan(children: [
          TextSpan(text: message.by, style: TextStyle(fontWeight: FontWeight.w700, color: AdminColors.soft)),
          if (message.post != null) TextSpan(text: ' · ${message.post}'),
        ]), style: text.bodySmall)),
        Semantics(label: mine ? 'Toi, ${_time(message.at)}' : '${message.by}, ${_time(message.at)}', child: content),
        Padding(padding: const EdgeInsets.fromLTRB(4, 2, 4, 0), child: Text(_time(message.at), style: text.bodySmall?.copyWith(fontSize: 11.5))),
        if (chosen && !message.removed) Wrap(alignment: mine ? WrapAlignment.end : WrapAlignment.start, children: [
          if (message.text != null) TextButton.icon(onPressed: () {
            Clipboard.setData(ClipboardData(text: message.text!));
            setState(() { _chosen = null; _said = 'Message copié.'; });
          }, icon: const Icon(Icons.copy, size: 17), label: const Text('Copier')),
          if (message.removable) TextButton.icon(style: TextButton.styleFrom(foregroundColor: AdminColors.red), onPressed: () => _remove(message),
              icon: const Icon(Icons.delete_outline, size: 18), label: const Text('Retirer')),
        ]),
      ]))));
  }

  /// On its way, or not sent: it stays there with what to do.
  Widget _leaving(BuildContext context, ChatOutgoing message, double widest) {
    final text = Theme.of(context).textTheme, picture = message.picture;
    return Padding(padding: const EdgeInsets.only(top: 10), child: Align(alignment: Alignment.centerRight, child: ConstrainedBox(constraints: BoxConstraints(maxWidth: widest),
      child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Opacity(opacity: 0.6, child: picture != null
            ? ClipRRect(borderRadius: _shape(true), child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 220, maxHeight: 220),
                child: Image.memory(picture.bytes, cacheWidth: 440, fit: BoxFit.cover, excludeFromSemantics: true, errorBuilder: (_, _, _) => const SizedBox(width: 120, height: 80))))
            : Container(padding: const EdgeInsets.fromLTRB(13, 9, 13, 9), decoration: BoxDecoration(color: AdminColors.ink, borderRadius: _shape(true)),
                child: Text(message.text!, style: text.bodyLarge?.copyWith(fontSize: 15, height: 1.35, color: AdminColors.paper)))),
        const SizedBox(height: 2),
        if (!message.failed) Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.schedule, size: 13, color: AdminColors.mute), const SizedBox(width: 4), Text('Envoi…', style: text.bodySmall?.copyWith(fontSize: 11.5)),
        ]) else Semantics(liveRegion: true, child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(message.problem!, textAlign: TextAlign.end, style: text.bodySmall?.copyWith(color: AdminColors.red)),
          Wrap(alignment: WrapAlignment.end, children: [
            TextButton(onPressed: () => chat.giveUp(one.id, message), child: const Text('Effacer')),
            TextButton.icon(onPressed: () => chat.retry(one.id, message), icon: const Icon(Icons.refresh, size: 17), label: const Text('Réessayer')),
          ]),
        ])),
      ]))));
  }

  Widget _composer(BuildContext context, bool tight) {
    final text = Theme.of(context).textTheme, written = chatClean(thread.draft.text), length = written.trim().length, left = chatMaxText - length;
    return DecoratedBox(decoration: BoxDecoration(color: AdminColors.paper, border: Border(top: BorderSide(color: AdminColors.line))), child: SafeArea(top: false, child: Padding(
      padding: const EdgeInsets.fromLTRB(6, 8, 8, 8), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_said != null) Padding(padding: const EdgeInsets.fromLTRB(8, 0, 8, 6), child: Semantics(liveRegion: true, child: Text(_said!, style: text.bodySmall))),
        if (left < 200) Padding(padding: const EdgeInsets.fromLTRB(8, 0, 8, 6), child: Text(left < 0 ? 'Trop long : ${-left} caractère${left < -1 ? 's' : ''} de trop.'
            : left == 0 ? 'Plus aucun caractère possible.' : 'Encore $left caractère${left > 1 ? 's' : ''}.', style: text.bodySmall?.copyWith(color: left < 0 ? AdminColors.red : AdminColors.amber)))
        else if (chatTooManyLines(written)) Padding(padding: const EdgeInsets.fromLTRB(8, 0, 8, 6), child: Text('Trop de lignes : $chatMaxLines au plus dans un message.',
            style: text.bodySmall?.copyWith(color: AdminColors.red))),
        if (thread.pictures.isNotEmpty) SizedBox(height: 82, child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.fromLTRB(6, 0, 6, 8), children: [
          for (final (i, picture) in thread.pictures.indexed) Padding(padding: const EdgeInsets.only(right: 8), child: Stack(children: [
            ClipRRect(borderRadius: AdminRadii.control, child: Image.memory(picture.bytes, width: 74, height: 74, cacheWidth: 148, fit: BoxFit.cover, semanticLabel: 'Image ${i + 1} à envoyer',
                errorBuilder: (_, _, _) => Container(width: 74, height: 74, color: AdminColors.chip, child: const Icon(Icons.image_outlined)))),
            Positioned(right: 0, top: 0, child: IconButton(tooltip: 'Enlever l’image ${i + 1}', iconSize: 16, constraints: const BoxConstraints(minWidth: 32, minHeight: 32), padding: EdgeInsets.zero,
                style: IconButton.styleFrom(backgroundColor: Colors.black87, foregroundColor: Colors.white, minimumSize: const Size(30, 30), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                onPressed: () { thread.pictures.remove(picture); chat.changed(); }, icon: const Icon(Icons.close))),
          ])),
        ])),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          IconButton(key: const Key('chat-picture'), tooltip: 'Envoyer une image', constraints: const BoxConstraints(minWidth: 48, minHeight: 48), onPressed: _picking ? null : _pick,
              icon: _picking ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.add_photo_alternate_outlined)),
          Expanded(child: TextField(key: const Key('chat-text'), controller: thread.draft, focusNode: _writing, minLines: 1, maxLines: tight ? 2 : 5, textCapitalization: TextCapitalization.sentences,
            keyboardType: TextInputType.multiline, textInputAction: TextInputAction.newline, onChanged: (_) => setState(() => _said = null),
            decoration: InputDecoration(hintText: MediaQuery.sizeOf(context).width < 330 ? 'Message' : one.direct ? 'Écrire à ${one.title}' : 'Écrire au groupe', hintMaxLines: 1, isDense: true, filled: true, fillColor: AdminColors.wash,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide(color: AdminColors.line)),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide(color: AdminColors.ink))))),
          const SizedBox(width: 6),
          IconButton.filled(key: const Key('chat-send'), tooltip: 'Envoyer', constraints: const BoxConstraints(minWidth: 48, minHeight: 48), onPressed: _ready ? _send : null, icon: const Icon(Icons.send)),
        ]),
      ]))));
  }
}

/// A picture of a message, read when it comes on the screen. Its place is kept from the start: nothing jumps.
class _Picture extends StatefulWidget {
  const _Picture({required this.chat, required this.conversation, required this.message, required this.widest, required this.shape, required this.onOpen, required this.onHold});
  final TeamChat chat;
  final String conversation;
  final ChatMessage message;
  final double widest;
  final BorderRadius shape;
  final ValueChanged<Uint8List> onOpen;
  final VoidCallback onHold;
  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> {
  Uint8List? _bytes;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _bytes = widget.chat.kept(widget.message.id);
    if (_bytes == null) unawaited(_read());
  }

  Future<void> _read({bool byPerson = false}) async {
    try {
      final bytes = await widget.chat.picture(widget.conversation, widget.message.id, byPerson: byPerson);
      if (mounted) setState(() { _bytes = bytes; _failed = false; });
    } on Object catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.message, bytes = _bytes, ratio = (m.width! / m.height!).clamp(0.55, 2.6);
    final width = ratio >= 1 ? widget.widest : (320.0 * ratio).clamp(120.0, widget.widest);
    return ClipRRect(borderRadius: widget.shape, child: SizedBox(width: width, height: width / ratio, child: Material(color: AdminColors.chip, child: InkWell(
      onTap: bytes != null ? () => widget.onOpen(bytes) : _failed ? () { setState(() => _failed = false); _read(byPerson: true); } : null,
      onLongPress: widget.onHold, onSecondaryTap: widget.onHold,
      child: bytes != null ? Ink.image(image: ResizeImage(MemoryImage(bytes), width: (width * 2).round()), fit: BoxFit.cover, child: Semantics(image: true, label: 'Image, toucher pour agrandir'))
          : Center(child: _failed ? Padding(padding: const EdgeInsets.all(8), child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.refresh, color: AdminColors.mute),
              Text('Toucher pour réessayer', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
            ])) : Icon(Icons.photo_outlined, color: AdminColors.mute, semanticLabel: 'Image en cours de lecture')),
    ))));
  }
}
