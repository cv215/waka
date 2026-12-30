import 'dart:async';

import 'package:flutter/foundation.dart';

import 'agent_session.dart';
import 'models.dart';
import 'staff_push.dart';

// Founder, 16 December 2026 (K61): « je veux etre notifié par mon compte admin et que les autres membre le soit aussi sur
// ce qui concerne leur travail ». What the server tells this person, the number on the bell, and this phone.

/// One thing the person was told about. The words come from the server: never a name, a number or an amount.
class StaffNotice {
  const StaffNotice({required this.id, required this.kind, required this.text, required this.many, required this.section,
      required this.urgent, required this.since, required this.read, required this.done});
  final String id, kind, text, many, section;
  final bool urgent, read, done;
  final DateTime since;

  factory StaffNotice.parse(Object? value) {
    final m = exact(value, {'id', 'kind', 'text', 'many', 'section', 'urgent', 'since', 'read', 'done'});
    String words(String field, int longest) {
      final text = m[field];
      if (text is! String || text.isEmpty || text.length > longest) throw const ResponseShapeError();
      return text;
    }
    if (m['urgent'] is! bool || m['read'] is! bool || m['done'] is! bool) throw const ResponseShapeError();
    return StaffNotice(id: uuid(m['id']), kind: words('kind', 40), text: words('text', 120), many: words('many', 120),
        section: words('section', 24), urgent: m['urgent'] as bool, since: instant(m['since']), read: m['read'] as bool,
        done: m['done'] as bool);
  }
}

class StaffNoticePage {
  const StaffNoticePage(this.notices, this.asOf);
  final List<StaffNotice> notices;
  /// Sent back as it came: it says exactly what was seen.
  final String asOf;

  factory StaffNoticePage.parse(Object? value) {
    final m = exact(value, {'notices', 'asOf'});
    final notices = m['notices'];
    if (notices is! List || notices.length > 100) throw const ResponseShapeError();
    instant(m['asOf']);
    return StaffNoticePage(List.unmodifiable(notices.map(StaffNotice.parse)), m['asOf'] as String);
  }
}

/// A subject of the person's own work. [always]: an urgent one, which nobody turns off.
class NoticeSubject {
  const NoticeSubject(this.code, this.label, {required this.on, required this.always});
  final String code, label;
  final bool on, always;
}

/// A browser of the person's own that receives them. [refusedSince]: it receives nothing any more since then.
class NoticeDevice {
  const NoticeDevice(this.id, this.label, this.since, this.refusedSince);
  final String id, label;
  final DateTime since;
  final DateTime? refusedSince;
}

class NoticeSettings {
  const NoticeSettings(this.subjects, this.devices, this.publicKey, this.maxDevices);
  final List<NoticeSubject> subjects;
  final List<NoticeDevice> devices;
  /// Null when this server cannot notify phones.
  final String? publicKey;
  final int maxDevices;

  factory NoticeSettings.parse(Object? value) {
    final m = exact(value, {'subjects', 'devices', 'publicKey', 'maxDevices'});
    final subjects = m['subjects'], devices = m['devices'], key = m['publicKey'], most = m['maxDevices'];
    if (subjects is! List || subjects.length > 40 || devices is! List || devices.length > 20 || most is! int || most < 1 ||
        key is! String? || (key != null && key.length > 200)) {
      throw const ResponseShapeError();
    }
    String words(Object? text, int longest) =>
        text is String && text.isNotEmpty && text.length <= longest ? text : throw const ResponseShapeError();
    bool yes(Object? flag) => flag is bool ? flag : throw const ResponseShapeError();
    return NoticeSettings(
      List.unmodifiable(subjects.map((one) {
        final s = exact(one, {'code', 'label', 'on', 'always'});
        return NoticeSubject(words(s['code'], 16), words(s['label'], 80), on: yes(s['on']), always: yes(s['always']));
      })),
      List.unmodifiable(devices.map((one) {
        final d = exact(one, {'id', 'label', 'since', 'refusedSince'});
        return NoticeDevice(uuid(d['id']), words(d['label'], 40), instant(d['since']), optionalInstant(d['refusedSince']));
      })),
      key, most);
  }
}

/// Several things of the same kind make one line: « 3 dossiers de chauffeur à examiner ».
class NoticeLine {
  NoticeLine(this._first);
  final StaffNotice _first;
  int count = 0;
  bool unread = false;

  String get section => _first.section;
  bool get urgent => _first.urgent && !done;
  bool get done => _first.done;
  /// The latest one: the server gives the latest first.
  DateTime get since => _first.since;
  String get text {
    final words = count == 1 ? _first.text : '$count ${_first.many}';
    return done ? words.replaceFirst(_waiting, '') : words;
  }
  /// What only suits a thing still waiting: « 2 signalements à traiter » under « Déjà traité » would contradict itself.
  static final _waiting = RegExp(r'( à (examiner|traiter|vérifier|décider|régler|regarder|accorder ou à refuser)| sans réponse| (attend|attendent) ton accord)$');
  String get key => '${_first.kind}-$done';

  /// What waits first (the urgent before the rest), then what is done; the latest first in each.
  static List<NoticeLine> of(List<StaffNotice> notices) {
    final lines = <String, NoticeLine>{};
    for (final notice in notices) {
      final line = lines.putIfAbsent('${notice.kind}-${notice.done}', () => NoticeLine(notice));
      line.count++;
      line.unread |= !notice.read && !notice.done;
    }
    int rank(NoticeLine line) => line.done ? 2 : line.urgent ? 0 : 1;
    final all = lines.values.toList();
    final order = {for (final (i, line) in all.indexed) line: i};
    all.sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : order[a]! - order[b]!);
    return all;
  }
}

/// The bell of one opened administration, and this browser's place among the person's phones.
///
/// It asks the server once a minute, only while the page is in front and somebody touched it in the last two minutes: asking
/// renews the administrative session, and a bell must never keep open an administration nobody is using.
class NoticeBell extends ChangeNotifier {
  NoticeBell(this.session, {DateTime Function()? now}) : _now = now ?? DateTime.now, _touched = (now ?? DateTime.now)();
  final AgentSession session;
  final DateTime Function() _now;
  static const _every = Duration(minutes: 1), _inUse = Duration(minutes: 2);

  int _count = 0;
  bool _urgent = false, _news = false, _asking = false, _disposed = false, _front = true;
  DateTime _touched;
  Timer? _timer;

  int get count => _count;
  bool get urgent => _urgent;
  /// Something arrived while nobody was using the page: a dot, until the next touch asks how many.
  bool get news => _news && _count == 0;
  bool get used => _now().difference(_touched) < _inUse;

  void start() {
    refresh();
    _timer = Timer.periodic(_every, (_) { if (_front && used) refresh(); });
  }

  /// Somebody is using the page.
  void touch() {
    _touched = _now();
    if (_news) refresh();
  }

  /// The page comes back to the front, or leaves it.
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

  /// The list was seen.
  void seen() {
    _count = 0;
    _urgent = _news = false;
    _notify();
  }

  /// A refusal stays silent here, and never closes the page somebody is writing in: the number simply does not change, and
  /// the page of the notifications says what is wrong.
  Future<void> refresh() async {
    final client = session.client, admin = session.admin;
    if (client == null || admin == null || _asking || _disposed) return;
    _asking = true;
    _news = false;
    try {
      final (count, urgent) = await session.api.unreadNotices(client, session.clientRef, admin);
      _count = count;
      _urgent = urgent;
    } on Object catch (_) {
      // Said above.
    } finally {
      _asking = false;
      _notify();
    }
  }

  /// When the administration opens: the server keeps this browser's latest address, for the person who turned it on. A
  /// browser turned on by somebody else, or removed from another phone, receives nothing more. True when this person was
  /// told here before and no longer is (signed out, new password, removed elsewhere, refused by the browser): the page says so.
  Future<bool> keepPhone() async {
    final client = session.client, admin = session.admin, push = session.push;
    final owner = push.owner, device = push.device;
    if (client == null || admin == null) return false;
    if (owner == null) {
      if (push.stopped != client.accountId) return false;
      push.stopped = null;
      return true;
    }
    try {
      if (owner != client.accountId) {
        await push.unsubscribe();
        push.remember(null, null);
        return false;
      }
      final settings = await session.api.noticeSettings(client, session.clientRef, admin);
      if (!settings.devices.any((one) => one.id == device)) {
        await push.unsubscribe();
        push.remember(null, null);
        return true;
      }
      if (push.reach == PushReach.blocked) {
        push.remember(null, null);
        return true;
      }
      // A subscription the browser dropped is made again here, without a question.
      final key = settings.publicKey, token = key == null ? null : await push.token(key, ask: false);
      if (token == null) return false;
      if (push.owner == owner) {
        final kept = await session.api.addNoticeDevice(client, session.clientRef, admin, token, confirm: false);
        if (push.owner == owner) { push.remember(owner, kept.$1); return false; }
      }
      // Signed out meanwhile: this browser receives nothing more.
      await push.unsubscribe();
    } on Object catch (_) {
      // Tried again at the next opening; the page of the notifications says how this phone stands.
    }
    return false;
  }

  void _notify() { if (!_disposed) notifyListeners(); }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}

/// How this browser stands, for the person signed in.
enum PhoneState { off, on, refused, homeScreen, blocked, unable }

Future<PhoneState> phoneState(AgentSession session, NoticeSettings settings) async {
  final push = session.push;
  switch (push.reach) {
    case PushReach.homeScreen: return PhoneState.homeScreen;
    case PushReach.blocked: return PhoneState.blocked;
    case PushReach.none: return PhoneState.unable;
    case PushReach.ready: break;
  }
  if (settings.publicKey == null) return PhoneState.unable;
  if (push.owner != session.client?.accountId || !await push.subscribed()) return PhoneState.off;
  final mine = settings.devices.where((one) => one.id == push.device).firstOrNull;
  return mine == null ? PhoneState.off : mine.refusedSince == null ? PhoneState.on : PhoneState.refused;
}
