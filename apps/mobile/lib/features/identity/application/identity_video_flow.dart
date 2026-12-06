import 'package:flutter/foundation.dart';

import '../data/identity_video_models.dart';
import '../data/login_client.dart';
import '../data/login_models.dart';
import '../data/vehicle_photo_models.dart';
import 'login_flow.dart';

/// The confirmed account's own identity video (founder, 6 December 2026). A recording (up to 10 MB) is never kept in
/// the protected record: a lost answer is retried with the same key and bytes while the screen is open; after a restart
/// the person films again. Another session never inherits a state or a retry.
class IdentityVideoFlow extends ChangeNotifier {
  IdentityVideoFlow(this.login, this.gateway) : _sessionId = login.confirmedNow ? login.session?.id : null {
    login.addListener(_loginChanged);
  }
  final LoginFlow login;
  final IdentityVideoGateway gateway;
  String? _sessionId;
  IdentityVideoStatus? _status;
  ({String key, List<int> bytes, String type})? _pending;
  bool busy = false;
  bool _closed = false;
  PhotoFailure? failure;

  IdentityVideoStatus? get status => login.confirmedNow ? _status : null;
  bool get hasPending => _pending != null;

  Future<void> refresh() => _run(() async {
    final (session, client) = _context();
    final read = await gateway.identityVideo(session, client);
    if (_stillFor(session)) _status = read;
  });

  /// A new recording always gets a new key; only a retry of the same bytes reuses one.
  Future<void> send(List<int> bytes) => _run(() async {
    final type = videoContentType(bytes);
    if (type == null) throw const PhotoProblem(PhotoFailure.unsupported);
    if (bytes.length > maxIdentityVideoBytes) throw const PhotoProblem(PhotoFailure.tooLarge);
    _context();
    _pending = (key: randomLoginId(), bytes: List.unmodifiable(bytes), type: type);
    await _send();
  });

  Future<void> retry() => _run(() async {
    if (_pending == null) throw const PhotoProblem(PhotoFailure.invalid);
    await _send();
  });

  /// The recording is dropped (the person films again).
  void forget() {
    _pending = null;
    failure = null;
    _changed();
  }

  Future<void> _send() async {
    final (session, client) = _context();
    final pending = _pending!;
    IdentityVideoStatus sent;
    try {
      sent = await gateway.sendIdentityVideo(session, client, pending.key, pending.bytes, pending.type);
    } on PhotoProblem catch (problem) {
      // Unknown outcomes keep the same key and bytes for a retry; every other answer is final.
      if (problem.failure != PhotoFailure.uncertain && problem.failure != PhotoFailure.unavailable) _pending = null;
      // Already accepted, or the day's sendings used: the state the server knows is read again.
      if (problem.failure == PhotoFailure.notEditable || problem.failure == PhotoFailure.tooManyAttempts) {
        try {
          final read = await gateway.identityVideo(session, client);
          if (_stillFor(session)) _status = read;
        } on PhotoProblem {
          // The refusal itself is what the screen shows.
        }
      }
      rethrow;
    }
    _pending = null;
    if (_stillFor(session)) _status = sent;
  }

  (LoginSession, String) _context() {
    final session = login.session, client = login.clientInstance;
    if (!login.confirmedNow || session == null || client == null) throw const PhotoProblem(PhotoFailure.invalid);
    return (session, client);
  }

  bool _stillFor(LoginSession session) => !_closed && login.confirmedNow && login.session?.id == session.id;

  Future<void> _run(Future<void> Function() operation) async {
    if (busy || _closed) return;
    busy = true;
    failure = null;
    _changed();
    try {
      await operation();
    } on PhotoProblem catch (problem) {
      failure = problem.failure;
      if (problem.failure == PhotoFailure.denied) await login.checkAccount();
    } finally {
      busy = false;
      _changed();
    }
  }

  void _loginChanged() {
    final current = login.confirmedNow ? login.session?.id : null;
    if (current == _sessionId) return;
    _sessionId = current;
    _status = null;
    _pending = null;
    _changed();
  }

  void _changed() {
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    login.removeListener(_loginChanged);
    super.dispose();
  }
}
