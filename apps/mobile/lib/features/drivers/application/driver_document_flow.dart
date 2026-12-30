import 'package:flutter/foundation.dart';

import '../../identity/application/login_flow.dart';
import '../../identity/data/driver_document_models.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/vehicle_photo_models.dart';

/// Documents that apply to the confirmed account's own file, and the decisions about it. Like the
/// photos, an image is kept in memory only: a lost answer is retried with the same key while the app
/// is open; after a restart the person chooses it again and the server keeps the history.
class DriverDocumentFlow extends ChangeNotifier {
  DriverDocumentFlow(this.login, this.gateway) : _sessionId = login.confirmedNow ? login.session?.id : null {
    login.addListener(_loginChanged);
  }
  final LoginFlow login;
  final DriverDocumentGateway gateway;
  String? _sessionId;
  List<RequirementView>? _requirements;
  List<DecisionView>? _decisions;
  final Map<String, ({String key, List<int> bytes, String type, DateTime? validUntil, String applicationId})> _pending = {};
  String? busyCode;
  bool _closed = false;
  PhotoFailure? failure;
  /// The document the last failure is about, null for a read of the list.
  String? failedCode;

  List<RequirementView>? get requirements => _visible ? _requirements : null;
  List<DecisionView>? get decisions => _visible ? _decisions : null;
  bool get _visible => login.confirmedNow && login.application != null;
  bool get busy => busyCode != null;
  bool hasPending(String code) => _pending.containsKey(code);
  /// What blocks sending: identity or licence missing or expired, or any document the agent asked to correct.
  List<RequirementView> get missingForSubmission => (requirements ?? const [])
      .where((r) => (r.requiredForSubmission && (r.documentId == null || r.expired)) || r.reviewState == 'to_correct')
      .toList();

  Future<void> refresh() => _run('', () async {
    final (session, client, applicationId) = _context();
    final requirements = await gateway.requirements(session, client, applicationId);
    final decisions = await gateway.decisions(session, client, applicationId);
    if (!_stillFor(session, applicationId)) return;
    // An answer lost on the way: the paper had arrived all the same, there is nothing to send again.
    for (final now in requirements) {
      if (now.documentId != null && hasPending(now.code) && (_requirements?.any((r) => r.code == now.code && r.documentId == null) ?? false)) {
        _pending.remove(now.code);
        _failures.remove(now.code);
      }
    }
    _requirements = requirements;
    _decisions = decisions;
  });

  /// A new choice always gets a new key; [validUntil] is the end date printed on the document, if any.
  Future<void> upload(String code, List<int> bytes, DateTime? validUntil) => _run(code, () async {
    final type = photoContentType(bytes);
    if (type == null) throw const PhotoProblem(PhotoFailure.unsupported);
    if (bytes.length > maxPhotoBytes) throw const PhotoProblem(PhotoFailure.tooLarge);
    final (_, _, applicationId) = _context();
    if (!(_requirements ?? const []).any((r) => r.code == code)) throw const PhotoProblem(PhotoFailure.notApplicable);
    _pending[code] = (key: randomLoginId(), bytes: List.unmodifiable(bytes), type: type, validUntil: validUntil,
        applicationId: applicationId);
    await _send(code);
  });

  Future<void> retry(String code) => isSending(code) ? Future.value() : _run(code, () async {
    if (!_pending.containsKey(code)) throw const PhotoProblem(PhotoFailure.invalid);
    await _send(code);
  });

  Future<void> _send(String code) async {
    final (session, client, applicationId) = _context();
    final pending = _pending[code]!;
    if (pending.applicationId != applicationId) {
      _pending.remove(code);
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    final DocumentUpload arrived;
    try {
      arrived = await gateway.uploadDocument(session, client, applicationId, code, pending.key, pending.bytes, pending.type,
          pending.validUntil);
    } on PhotoProblem catch (problem) {
      if (problem.failure != PhotoFailure.uncertain && problem.failure != PhotoFailure.unavailable) _pending.remove(code);
      rethrow;
    }
    _pending.remove(code);
    // The file may be read again at this very moment (the car just saved): its answer is waited for.
    await login.whenIdle();
    if (!_stillFor(session, applicationId)) return;
    // Received: known at once, even when the list cannot be read again.
    _requirements = _requirements?.map((r) => r.code != code ? r : RequirementView(code: r.code, document: r.document,
        explanation: r.explanation, established: r.established, documentId: arrived.documentId, reviewState: 'received',
        validUntil: pending.validUntil, expired: false, satisfied: false, requiredForSubmission: r.requiredForSubmission)).toList();
    try {
      final requirements = await gateway.requirements(session, client, applicationId);
      if (_stillFor(session, applicationId)) _requirements = requirements;
    } on PhotoProblem catch (problem) {
      if (problem.failure == PhotoFailure.denied) rethrow;
    }
  }

  (LoginSession, String, String) _context() {
    final session = login.session, client = login.clientInstance, application = login.application;
    if (!login.confirmedNow || session == null || client == null || application == null) {
      throw const PhotoProblem(PhotoFailure.invalid);
    }
    return (session, client, application.applicationId);
  }

  bool _stillFor(LoginSession session, String applicationId) =>
      !_closed && login.confirmedNow && login.session?.id == session.id && login.application?.applicationId == applicationId;

  /// One image at a time leaves the phone; those chosen meanwhile wait their turn (K94: a second one was lost in silence).
  final List<String> _waiting = [];
  Future<void> _turn = Future.value();
  final Map<String, PhotoFailure> _failures = {};

  /// Being sent, or waiting for its turn.
  bool isSending(String code) => busyCode == code || _waiting.contains(code);
  /// At least one image has not arrived yet.
  bool get sending => (busyCode ?? '').isNotEmpty || _waiting.isNotEmpty;
  /// Why this one did not go through, until it is tried again.
  PhotoFailure? failureOf(String code) => _failures[code];
  /// Every image chosen so far has its answer.
  Future<void> settled() => _turn;

  Future<void> _run(String code, Future<void> Function() operation) {
    if (_closed) return Future.value();
    final read = code.isEmpty;
    final free = busyCode == null && _waiting.isEmpty;
    // A list already being read, or being read again after an image, is not read twice.
    if (read && !free) return Future.value();
    if (free) return _turn = _perform(code, operation);
    _waiting.add(code);
    _failures.remove(code);
    _changed();
    // An image never leaves for another account or another file than those it was chosen for.
    final session = _sessionId, file = login.application?.applicationId;
    Future<void> mine() async {
      await login.whenIdle();
      _waiting.remove(code);
      if (_closed || session != _sessionId || (file != null && file != login.application?.applicationId)) return _changed();
      await _perform(code, operation);
    }
    return _turn = _turn.then((_) => mine(), onError: (_) => mine());
  }

  Future<void> _perform(String code, Future<void> Function() operation) async {
    busyCode = code;
    failure = null;
    failedCode = null;
    _failures.remove(code);
    _changed();
    try {
      await login.whenIdle();
      if (_closed) return;
      await operation();
    } on PhotoProblem catch (problem) {
      failure = problem.failure;
      failedCode = code.isEmpty ? null : code;
      if (code.isNotEmpty) _failures[code] = problem.failure;
      if (problem.failure == PhotoFailure.denied) await login.checkAccount();
    } finally {
      busyCode = null;
      _changed();
    }
  }

  void _loginChanged() {
    final current = login.confirmedNow ? login.session?.id : null;
    if (current == _sessionId) return;
    _sessionId = current;
    _requirements = null;
    _decisions = null;
    _pending.clear();
    _failures.clear();
    _changed();
  }

  void _changed() {
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    login.removeListener(_loginChanged);
    _pending.clear();
    super.dispose();
  }
}
