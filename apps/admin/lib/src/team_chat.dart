import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show TextEditingController;

import 'admin_api.dart' show ApiProblem;
import 'agent_session.dart';
import 'chat_pictures.dart';
import 'models.dart';

// Founder, 31 December 2026 (K114): « fais un chat dans la partie de ouimoon me permettant d'ecrire au groupe ou d'envoyer des
// images et d'ecrire aussi à chacun individuellement ». The messages of the team: what the server gives, and what this page
// keeps between two looks (texts being written, messages on their way, pictures already read).

const chatMaxText = 2000, chatMaxLines = 60, chatPicturesAtOnce = 10;

String _words(Object? value, int longest) =>
    value is String && value.isNotEmpty && value.length <= longest ? value : throw const ResponseShapeError();
String? _wordsOrNull(Object? value, int longest) => value == null ? null : _words(value, longest);
bool _yes(Object? value) => value is bool ? value : throw const ResponseShapeError();
int _count(Object? value) => value is int && value >= 0 ? value : throw const ResponseShapeError();

class ChatPerson {
  const ChatPerson(this.name, this.post, {required this.you});
  /// Null when the person gave no first name: the post says who it is.
  final String? name;
  final String post;
  final bool you;

  factory ChatPerson.parse(Object? value) {
    final m = exact(value, {'name', 'post', 'you'});
    return ChatPerson(_wordsOrNull(m['name'], 80), _words(m['post'], 80), you: _yes(m['you']));
  }
}

class ChatLast {
  const ChatLast({required this.kind, required this.text, required this.by, required this.mine, required this.at});
  final String kind, by;
  final String? text;
  final bool mine;
  final DateTime at;

  factory ChatLast.parse(Object? value) {
    final m = exact(value, {'kind', 'text', 'by', 'mine', 'at'});
    final text = m['text'];
    if (text is! String? || (text != null && text.length > 200) || !const {'text', 'photo', 'removed'}.contains(m['kind'])) throw const ResponseShapeError();
    return ChatLast(kind: m['kind'] as String, text: text, by: _words(m['by'], 80), mine: _yes(m['mine']), at: instant(m['at']));
  }
}

class ChatConversation {
  const ChatConversation({required this.id, required this.kind, required this.title, required this.post, required this.people,
      required this.unread, required this.last});
  final String id, kind, title;
  final String? post;
  final List<ChatPerson> people;
  final int unread;
  final ChatLast? last;
  bool get direct => kind == 'direct';

  factory ChatConversation.parse(Object? value) {
    final m = exact(value, {'id', 'kind', 'title', 'post', 'people', 'unread', 'last'});
    final people = m['people'];
    if (people is! List || people.length > 500 || !const {'team', 'service', 'direct'}.contains(m['kind'])) throw const ResponseShapeError();
    return ChatConversation(id: uuid(m['id']), kind: m['kind'] as String, title: _words(m['title'], 80), post: _wordsOrNull(m['post'], 80),
        people: List.unmodifiable(people.map(ChatPerson.parse)), unread: _count(m['unread']), last: m['last'] == null ? null : ChatLast.parse(m['last']));
  }

  ChatConversation read() => ChatConversation(id: id, kind: kind, title: title, post: post, people: people, unread: 0, last: last);
}

class ChatHome {
  const ChatHome(this.conversations, {required this.removesAny});
  final List<ChatConversation> conversations;
  final bool removesAny;

  factory ChatHome.parse(Object? value) {
    final m = exact(value, {'conversations', 'removesAny'});
    final all = m['conversations'];
    if (all is! List || all.length > 1000) throw const ResponseShapeError();
    return ChatHome(List.unmodifiable(all.map(ChatConversation.parse)), removesAny: _yes(m['removesAny']));
  }
}

class ChatMessage {
  const ChatMessage({required this.id, required this.seq, required this.by, required this.post, required this.mine, required this.kind,
      required this.text, required this.width, required this.height, required this.at, required this.removedBy, required this.removable});
  final String id, by, kind;
  final int seq;
  final String? post, text, removedBy;
  final bool mine, removable;
  final int? width, height;
  final DateTime at;
  bool get removed => kind == 'removed';
  bool get photo => kind == 'photo';

  factory ChatMessage.parse(Object? value) {
    final m = exact(value, {'id', 'seq', 'by', 'post', 'mine', 'kind', 'text', 'width', 'height', 'at', 'removedBy', 'removable', 'idempotentReplay'});
    final kind = m['kind'], text = m['text'], width = m['width'], height = m['height'], by = m['removedBy'];
    if (!const {'text', 'photo', 'removed'}.contains(kind) || text is! String? || (text != null) != (kind == 'text') || (text != null && text.length > chatMaxText)
        || width is! int? || height is! int? || (kind == 'photo') != (width != null && width > 0 && height != null && height > 0)
        || !const {null, 'author', 'founder'}.contains(by) || (by != null) != (kind == 'removed')) {
      throw const ResponseShapeError();
    }
    return ChatMessage(id: uuid(m['id']), seq: _count(m['seq']), by: _words(m['by'], 80), post: _wordsOrNull(m['post'], 80), mine: _yes(m['mine']),
        kind: kind as String, text: text, width: width, height: height, at: instant(m['at']), removedBy: by as String?, removable: _yes(m['removable']));
  }
}

class ChatPage {
  const ChatPage(this.stamp, this.messages, {required this.more});
  final String stamp;
  final List<ChatMessage> messages;
  final bool more;

  factory ChatPage.parse(Object? value) {
    final m = exact(value, {'stamp', 'messages', 'more'});
    final all = m['messages'], stamp = m['stamp'];
    if (all is! List || all.length > 200 || stamp is! String || !RegExp(r'^[0-9]{1,18}-[0-9]{1,18}$').hasMatch(stamp)) throw const ResponseShapeError();
    return ChatPage(stamp, List.unmodifiable(all.map(ChatMessage.parse)), more: _yes(m['more']));
  }
}

/// A text the server takes: something to read, and nothing that hides or turns the words around.
bool chatTextAccepted(String text) {
  final clean = text.trim();
  return clean.isNotEmpty && clean.length <= chatMaxText && !chatTooManyLines(clean);
}
bool chatTooManyLines(String text) => '\n'.allMatches(text.trim()).length >= chatMaxLines;
/// What a keyboard or a copied text may bring that the server refuses.
String chatClean(String text) => text.replaceAll('\r\n', '\n').replaceAll('\t', ' ')
    .replaceAll(RegExp('[\u0000-\u0009\u000B-\u001F\u007F-\u009F\u202A-\u202E\u2066-\u2069]'), '');

/// Why it was not sent, said to the person.
String chatProblem(Object problem, {bool picture = false}) {
  if (problem is! ApiProblem) return 'Pas envoyé. Réessaie.';
  if (problem.uncertain) return 'Pas de réponse du serveur. Réessaie : rien ne partira en double.';
  return switch (problem.status) {
    429 => picture ? 'Trop d’envois d’un coup. Attends une minute, puis réessaie. Au plus 60 images par jour.'
        : 'Trop de messages d’un coup. Attends une minute, puis réessaie.',
    404 => 'Tu n’as plus accès à cette conversation.',
    400 => 'Ce message n’a pas pu être accepté.',
    _ => messageFor(problem),
  };
}

/// A message on its way. The same [key] at each try: it never arrives twice.
class ChatOutgoing {
  ChatOutgoing({this.text, this.picture}) : key = randomKey(), at = DateTime.now();
  final String key;
  final String? text;
  final ChatPicture? picture;
  final DateTime at;
  String? problem;
  /// The administration closed before it left: it leaves by itself when it opens again a moment later.
  bool stranded = false;
  /// When no answer came: it may have arrived. Asked again a moment later, with the same key, once the server answers again.
  DateTime? _unanswered;
  int _tries = 0;
  bool get failed => problem != null;
}

/// One conversation as this page knows it. It outlives the page: a text begun is still there on coming back.
class ChatThread {
  ChatThread(this.id) { draft.addListener(() => typed?.call()); }
  final String id;
  /// Writing is being here: a phone's keyboard touches nothing else on the page.
  VoidCallback? typed;
  final TextEditingController draft = TextEditingController();
  final List<ChatPicture> pictures = [];
  final List<ChatOutgoing> outgoing = [];
  List<ChatMessage> messages = const [];
  String? stamp, problem;
  bool more = false, loading = false, loadingOlder = false, olderFailed = false, sending = false;
  /// The last message of the last answer: everything is here up to it. And the last one said to be read.
  int upTo = 0, reported = 0;
  /// The last messages are under the eyes. Somebody reading above has not seen what arrives below.
  bool atEnd = true;
  bool get loaded => stamp != null;
  int get lastSeq => messages.isEmpty ? 0 : messages.last.seq;

  /// What was read goes; what was begun, and what did not leave, stays.
  void _forgetRead() {
    typed = null;
    messages = const [];
    stamp = problem = null;
    more = loading = loadingOlder = olderFailed = false;
    upTo = reported = 0;
    atEnd = true;
  }
}

/// The administration closes and opens again by itself (the hour is over, the pause was long): what was begun is still there,
/// for the same person only, and until « Se déconnecter ». Nothing that was read is kept.
class _Kept {
  _Kept(this.account);
  final String? account;
  final Map<String, ChatThread> threads = {};
  String? open;
  bool visible = false;
  DateTime? left;
}
final Expando<_Kept> _keptBy = Expando();
void forgetChat(AgentSession session) => _keptBy[session] = null;

/// The messages of one opened administration.
///
/// It asks the server only while the page is in front and somebody used it a moment ago, as the bell does: asking renews
/// the administrative session. A little longer when a conversation is open, because one waits there for an answer.
class TeamChat extends ChangeNotifier {
  TeamChat(this.session, {DateTime Function()? now}) : _now = now ?? DateTime.now, _touched = (now ?? DateTime.now)() {
    final account = session.client?.accountId, before = _keptBy[session];
    _kept = before != null && before.account == account ? before : _keptBy[session] = _Kept(account);
    final left = _kept.left;
    _returning = left != null && _now().difference(left) < _moment;
    if (_returning && _kept.visible) _open = _kept.open;
  }
  final AgentSession session;
  final DateTime Function() _now;
  static const _tick = Duration(seconds: 5), _inUse = Duration(minutes: 2), _waiting = Duration(minutes: 5), _elsewhere = Duration(minutes: 1), _list = Duration(seconds: 15),
      _listAlone = Duration(seconds: 10), _moment = Duration(minutes: 2), _patience = Duration(seconds: 20), _pause = Duration(seconds: 15);
  static const _keptPictures = 40;
  late final _Kept _kept;
  late final bool _returning;

  int _count = 0;
  bool _news = false, _asking = false, _again = false, _disposed = false, _front = true, _visible = false;
  DateTime _touched;
  DateTime? _asked, _listed;
  Timer? _timer;
  ChatHome? home;
  String? problem, _open;
  bool loading = false;
  final LinkedHashMap<String, Uint8List> _pictures = LinkedHashMap();
  final Map<String, Future<Uint8List>> _reading = {};

  int get count => _count;
  /// Something arrived while nobody was using the page.
  bool get news => _news;
  /// The conversation on the screen, or null: the list.
  String? get open => _open;
  bool get used => _now().difference(_touched) < (_visible && _open != null ? _waiting : _inUse);
  ChatConversation? get conversation => _open == null ? null : home?.conversations.where((one) => one.id == _open).firstOrNull;
  ChatThread thread(String id) => _kept.threads.putIfAbsent(id, () => ChatThread(id))..typed = touch;
  /// The administration just opened again by itself, and the messages were on the screen: that is where the person was.
  bool get returning => _returning && _kept.visible;
  /// The page is on the screen.
  bool get shown => _visible;

  void start() {
    for (final one in _kept.threads.values) {
      for (final message in one.outgoing) {
        if (message.stranded && _returning) { message.stranded = false; message.problem = null; }
      }
    }
    refresh();
    _timer = Timer.periodic(_tick, (_) => _round());
  }

  void _round() {
    if (!_front || !used) return;
    final asked = _asked;
    if (!_visible && asked != null && _now().difference(asked) < _elsewhere) return;
    refresh();
  }

  void touch() {
    _touched = _now();
    if (_news) refresh();
  }

  void front(bool front) {
    _front = front;
    if (front) { _touched = _now(); refresh(); }
  }

  /// A notification just arrived on this phone while the administration is open.
  void arrived() {
    if (_front && used) { refresh(); return; }
    _news = true;
    _notify();
  }

  /// The page « Messages » is on the screen, or another one.
  void visible(bool visible) {
    if (_visible == visible) return;
    _visible = visible;
    if (visible) { _touched = _now(); _listed = null; refresh(byPerson: true); }
  }

  void openConversation(String? id) {
    _open = id;
    _touched = _now();
    _listed = null;
    _notify();
    refresh(byPerson: true);
  }

  /// What waits to leave leaves, whatever stopped it before. [answered]: the server just answered, so what had no answer a
  /// moment ago is asked again: if it had arrived, nothing more is sent and the red line goes. For two minutes, not longer.
  void _leave({bool answered = false}) {
    for (final one in _kept.threads.values) {
      if (answered) {
        for (final message in one.outgoing) {
          final since = message._unanswered;
          if (since == null || _now().difference(since) < _pause || _now().difference(message.at) > _moment) continue;
          message
            .._unanswered = null
            ..problem = null;
        }
      }
      if (!one.sending && one.outgoing.any((m) => !m.failed)) unawaited(_deliver(one));
    }
  }

  /// What is on the screen is read again: the open conversation, the list, or only the number of the bubble. A session that
  /// ended closes the administration only when the person asked ([byPerson]): never under somebody who is writing.
  Future<void> refresh({bool byPerson = false}) async {
    final client = session.client, admin = session.admin;
    if (client == null || admin == null || _disposed) return;
    _leave();
    if (_asking) {
      // Something was opened or asked for meanwhile: right after this one.
      if (byPerson) _again = true;
      return;
    }
    _asking = true;
    _asked = _now();
    _news = false;
    final open = _visible ? _open : null;
    try {
      if (!_visible) {
        final count = await session.api.unreadChat(client, session.clientRef, admin);
        _count = count;
      } else {
        final listed = _listed;
        if (home == null || byPerson || listed == null || _now().difference(listed) >= (open == null ? _listAlone : _list)) await _readList(client, admin, byPerson);
        if (open != null) await _readLatest(client, admin, open, byPerson);
      }
      _leave(answered: true);
    } on Object catch (_) {
      // The number simply does not change; the page itself says what is wrong.
    } finally {
      _asking = false;
      _notify();
      if (_again && !_disposed) { _again = false; unawaited(refresh(byPerson: true)); }
    }
  }

  Future<void> _readList(ClientSession client, AdminSession admin, bool byPerson) async {
    loading = home == null;
    if (loading) _notify();
    try {
      final read = await session.api.chatHome(client, session.clientRef, admin);
      home = read;
      problem = null;
      _listed = _now();
      _count = read.conversations.fold(0, (sum, one) => sum + one.unread);
      if (_open != null && conversation == null) _open = null;
    } on Object catch (refused) {
      problem = messageFor(refused);
      if (byPerson) session.handleSessionLoss(refused);
      rethrow;
    } finally {
      loading = false;
    }
  }

  Future<void> _readLatest(ClientSession client, AdminSession admin, String id, bool byPerson) async {
    final one = thread(id);
    one.loading = !one.loaded;
    if (one.loading) _notify();
    try {
      final page = await session.api.chatMessages(client, session.clientRef, admin, id, known: one.stamp);
      one.problem = null;
      if (page != null) {
        final first = page.messages.firstOrNull, before = one.stamp;
        // What was read above stays, unless something is missing between the two.
        var older = first == null || page.more && one.upTo < first.seq ? const <ChatMessage>[] : one.messages.where((m) => m.seq < first.seq).toList();
        var more = older.isEmpty ? page.more : one.more;
        // Somebody took a message back: what was read above is read again, so that nothing of it stays here.
        if (older.isNotEmpty && before != null && before.split('-').last != page.stamp.split('-').last) {
          (older, more) = await _readAgain(client, admin, id, first!.seq, older.length);
        }
        one.more = more;
        // What was sent from here while this answer was on its way is not in it yet.
        final last = page.messages.lastOrNull?.seq ?? 0;
        one.messages = List.unmodifiable([...older, ...page.messages, ...one.messages.where((m) => m.mine && m.seq > last)]);
        one.upTo = last;
        one.stamp = page.stamp;
        for (final m in one.messages) { if (m.removed) _pictures.remove(m.id); }
      }
    } on Object catch (refused) {
      final closed = refused is ApiProblem && refused.status == 404;
      one.problem = closed ? chatProblem(refused) : messageFor(refused);
      if (closed) _listed = null; // no longer in this group: the list, read again at the next round, closes it
      if (byPerson) session.handleSessionLoss(refused);
      rethrow;
    } finally {
      one.loading = false;
    }
    if (_open == id && _visible && _front) await _seen(client, admin, one);
  }

  Future<(List<ChatMessage>, bool)> _readAgain(ClientSession client, AdminSession admin, String id, int from, int count) async {
    final read = <ChatMessage>[];
    var more = true;
    while (more && read.length < count) {
      final page = await session.api.chatMessages(client, session.clientRef, admin, id, before: read.isEmpty ? from : read.first.seq);
      if (page == null || page.messages.isEmpty) break;
      read.insertAll(0, page.messages);
      more = page.more;
    }
    return (read, more);
  }

  /// The last message came under the eyes, or left them: the person went up to read older ones.
  void atEnd(String id, bool atEnd) {
    final one = thread(id), client = session.client, admin = session.admin;
    if (one.atEnd == atEnd) return;
    one.atEnd = atEnd;
    if (!atEnd || client == null || admin == null || _open != id || !_visible || !_front) return;
    unawaited(_seen(client, admin, one).then((_) => _notify(), onError: (_) { /* said again at the next round */ }));
  }

  /// The person has it in front of them: said at once, before a phone is told of it, and the bubble goes down. Only up to what
  /// the server answered: a message sent from here may follow another one that is not here yet.
  Future<void> _seen(ClientSession client, AdminSession admin, ChatThread one) async {
    final last = one.upTo, waiting = conversation?.unread ?? 0;
    if (!one.atEnd || last <= one.reported) return;
    if (waiting > 0 || one.messages.any((m) => !m.mine && m.seq > one.reported)) await session.api.readChat(client, session.clientRef, admin, one.id, last);
    one.reported = last;
    final now = home;
    if (now == null) return;
    home = ChatHome(List.unmodifiable([for (final c in now.conversations) c.id == one.id ? c.read() : c]), removesAny: now.removesAny);
    _count = home!.conversations.fold(0, (sum, c) => sum + c.unread);
  }

  /// The end of the list was reached, or [byPerson]: « Messages plus anciens » was touched.
  Future<void> older(String id, {bool byPerson = false}) async {
    final client = session.client, admin = session.admin, one = thread(id);
    if (client == null || admin == null || one.loadingOlder || !one.more || one.messages.isEmpty) return;
    one.loadingOlder = true;
    one.olderFailed = false;
    _notify();
    final from = one.messages.first.seq;
    try {
      final page = await session.api.chatMessages(client, session.clientRef, admin, id, before: from);
      // The page was read again meanwhile, from further down: these would leave a hole. They are asked for again from there.
      if (one.messages.firstOrNull?.seq != from) return;
      one.messages = List.unmodifiable([...page!.messages, ...one.messages]);
      one.more = page.more;
    } on Object catch (refused) {
      one.olderFailed = true;
      if (byPerson) session.handleSessionLoss(refused);
    } finally {
      one.loadingOlder = false;
      _notify();
    }
  }

  // ---- Sending ----

  /// The text and the pictures ready under it leave together, in that order: the pictures first.
  void send(String id) {
    final one = thread(id), text = chatClean(one.draft.text).trim();
    if (one.pictures.isEmpty && !chatTextAccepted(text) || text.isNotEmpty && !chatTextAccepted(text)) return;
    one.outgoing.addAll([for (final picture in one.pictures) ChatOutgoing(picture: picture), if (text.isNotEmpty) ChatOutgoing(text: text)]);
    one.pictures.clear();
    one.draft.clear();
    _notify();
    unawaited(_deliver(one));
  }

  void retry(String id, ChatOutgoing message) {
    message
      ..problem = null
      ..stranded = false
      .._unanswered = null
      .._tries = 0;
    _notify();
    unawaited(_deliver(thread(id)));
  }

  void giveUp(String id, ChatOutgoing message) {
    thread(id).outgoing.remove(message);
    _notify();
  }

  /// One after the other, in the order they were written; one that is refused does not hold back the next ones.
  Future<void> _deliver(ChatThread one) async {
    if (one.sending) return;
    one.sending = true;
    try {
      while (true) {
        final client = session.client, admin = session.admin, next = one.outgoing.where((m) => !m.failed).firstOrNull;
        if (next == null || client == null || admin == null || _disposed) return;
        final started = _now();
        try {
          final picture = next.picture;
          final sent = picture == null ? await session.api.sendChat(client, session.clientRef, admin, one.id, next.key, next.text!)
              : await session.api.sendChatPicture(client, session.clientRef, admin, one.id, next.key, picture);
          if (picture != null) _keep(sent.id, picture.bytes);
          one.outgoing.remove(next);
          // Read again from the server right after: here only so that it does not blink.
          if (!one.messages.any((m) => m.id == sent.id)) one.messages = List.unmodifiable([...one.messages, sent]..sort((a, b) => a.seq - b.seq));
          _listed = null;
        } on Object catch (refused) {
          // No answer: it may well have arrived. The same key asks again, twice, before saying anything. Not after a long wait: the
          // person would look at « Envoi… » for minutes, and what they wrote after it waits behind.
          final unsure = refused is ApiProblem && refused.uncertain;
          if (unsure && next._tries++ < 2 && _now().difference(started) < _patience) {
            await Future<void>.delayed(const Duration(seconds: 2));
            continue;
          }
          next.problem = chatProblem(refused, picture: next.picture != null);
          next._unanswered = unsure ? _now() : null;
          if (refused is ApiProblem && const {'INVALID_ADMIN_SESSION', 'AUTHENTICATION_REQUIRED'}.contains(refused.code)) {
            for (final waiting in one.outgoing) {
              if (waiting.failed && waiting != next) continue;
              waiting.problem = 'La session s’est fermée avant l’envoi.';
              waiting.stranded = true;
            }
            session.handleSessionLoss(refused);
          }
        }
        _notify();
      }
    } finally {
      one.sending = false;
      unawaited(refresh());
    }
  }

  /// Null when it is done, otherwise what to say.
  Future<String?> remove(String id, ChatMessage message) async {
    final client = session.client, admin = session.admin, one = thread(id);
    if (client == null || admin == null) return 'La session a expiré. Reconnecte-toi.';
    try {
      final removed = await session.api.removeChat(client, session.clientRef, admin, id, message.id);
      _pictures.remove(message.id);
      one.messages = List.unmodifiable([for (final m in one.messages) m.id == removed.id ? removed : m]);
      _listed = null;
      _notify();
      unawaited(refresh());
      return null;
    } on Object catch (refused) {
      session.handleSessionLoss(refused);
      return refused is ApiProblem && refused.status == 404 ? chatProblem(refused) : messageFor(refused);
    }
  }

  // ---- Pictures ----

  Uint8List? kept(String message) => _pictures[message];
  Future<Uint8List> picture(String conversation, String message, {bool byPerson = false}) => _reading.putIfAbsent(message, () async {
    try {
      final bytes = await session.api.chatPicture(session.client!, session.clientRef, session.admin!, conversation, message);
      _keep(message, bytes);
      return bytes;
    } on Object catch (refused) {
      if (byPerson) session.handleSessionLoss(refused);
      rethrow;
    } finally {
      unawaited(_reading.remove(message));
    }
  });
  void _keep(String message, Uint8List bytes) {
    _pictures[message] = bytes;
    while (_pictures.length > _keptPictures) { _pictures.remove(_pictures.keys.first); }
  }

  void changed() => _notify();
  void _notify() { if (!_disposed) notifyListeners(); }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _kept
      ..open = _open
      ..visible = _visible
      ..left = _now();
    _kept.threads.removeWhere((_, one) => one.outgoing.isEmpty && one.pictures.isEmpty && one.draft.text.trim().isEmpty);
    for (final one in _kept.threads.values) { one._forgetRead(); }
    super.dispose();
  }
}
