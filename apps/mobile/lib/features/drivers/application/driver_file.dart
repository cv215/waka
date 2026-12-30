import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../../core/presentation/preference_store.dart';
import '../../identity/application/identity_video_flow.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/driver_application_models.dart';
import '../../identity/data/driver_file_steps.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/vehicle_photo_models.dart';
import 'driver_document_flow.dart';
import 'driver_file_plan.dart';
import 'vehicle_photo_flow.dart';

/// The confirmed account's own driver file, read as a whole: what is asked before the sending, the photos, the documents,
/// the video, and what the driver answered about the pieces he does not have (kept on this phone, so that stopping and
/// coming back never asks the same thing twice). The path, the driver page and the guide all read it from here.
class DriverFile extends ChangeNotifier {
  DriverFile(this.login) {
    login.addListener(_changed);
    for (final part in [photos, documents, video]) {
      part?.addListener(_changed);
    }
  }
  final LoginFlow login;
  late final VehiclePhotoFlow? photos =
      login.gateway is VehiclePhotoGateway ? VehiclePhotoFlow(login, login.gateway as VehiclePhotoGateway) : null;
  late final DriverDocumentFlow? documents =
      login.gateway is DriverDocumentGateway ? DriverDocumentFlow(login, login.gateway as DriverDocumentGateway) : null;
  late final IdentityVideoFlow? video =
      login.gateway is IdentityVideoGateway ? IdentityVideoFlow(login, login.gateway as IdentityVideoGateway) : null;

  static const _answersKey = 'waka.dossier-chauffeur.reponses';
  List<String> _before = defaultBeforeSending;
  final Map<String, String> _answers = {};
  /// The car typed again while an earlier description still waits for the network: it leaves right after that one.
  VehicleData? _held;
  /// Counts what is written on this phone, so that an older reading never replaces a newer answer.
  int _revision = 0, _writing = 0;
  String? _answersOf;
  DriverFilePlan? _plan;
  DriverApplicationSnapshot? _shown;
  bool _closed = false, _read = false;

  /// True once a first complete reading ended, whatever it found.
  bool get read => _read;

  /// The file, as last read while it is being read again: the screen never empties for that.
  DriverApplicationSnapshot? get application {
    final now = login.application;
    if (now != null) return _shown = now;
    return login.confirmedNow && login.busy ? _shown : null;
  }

  /// The car as the driver last gave it: a description sent without an answer yet is kept on this phone and leaves again.
  VehicleData? get vehicle {
    if (_held case final car? when application != null) return car;
    final waiting = login.pendingApplication;
    return waiting is VehicleApplicationCommand ? waiting.vehicle : application?.vehicle;
  }

  /// Null until the file, its photos and its documents were read.
  DriverFilePlan? get plan {
    final file = application;
    if (file == null) return null;
    // While the file is read again its photos and documents are hidden: the last plan stays.
    if (login.application == null) return _plan;
    return _plan = DriverFilePlan(before: _before, vehicle: vehicle!, views: photos?.views, requirements: documents?.requirements,
        video: video?.status, decisions: documents?.decisions, hasPhotos: photos != null, hasDocuments: documents != null, hasVideo: video != null);
  }

  /// 'absent' (he does not have it), 'unable' (he will send it later), or null.
  String? answerOf(String code) => _answers[code];

  /// Given, or answered: the step asks nothing more. What the team sent back always needs a new image.
  bool settled(FileTask task) {
    final now = plan;
    return now != null && !now.unread(task) && now.askedIn(task).every((i) => _answers.containsKey(i.code));
  }

  /// The first step still to do, null when the file can leave.
  FileTask? get next => plan?.tasks.where((t) => !settled(t) && !sendingIn(t)).firstOrNull;
  /// How many steps are left before the sending.
  int get left => plan?.tasks.where((t) => !settled(t) && !sendingIn(t)).length ?? 0;

  bool isSending(String code) => (photos?.isSending(code) ?? false) || (documents?.isSending(code) ?? false);
  bool get sending => (photos?.sending ?? false) || (documents?.sending ?? false);
  PhotoFailure? failureOf(String code) => photos?.failureOf(code) ?? documents?.failureOf(code);
  bool hasPending(String code) => (photos?.hasPending(code) ?? false) || (documents?.hasPending(code) ?? false);
  Future<void> retry(String code) async => vehiclePhotoViews.contains(code) ? photos?.retry(code) : documents?.retry(code);

  /// Everything this step still asks is on its way.
  bool sendingIn(FileTask task) {
    final items = plan?.askedIn(task).where((i) => !_answers.containsKey(i.code)) ?? const <FileItem>[];
    return items.isNotEmpty && items.every((i) => isSending(i.code));
  }

  /// Every image already chosen has its answer.
  Future<void> imagesSettled() async {
    while (!_closed && sending) {
      await Future.wait([?photos?.settled(), ?documents?.settled()]);
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// The phone's own store never holds a page: what it kept shows as soon as it answers (see [readAnswers]).
  Future<void> refresh() async {
    unawaited(readAnswers().then((_) => _changed()));
    await Future.wait([_readSteps(), ?photos?.refresh(), ?documents?.refresh(), ?video?.refresh()]);
    _read = true;
    _changed();
  }

  /// Only what is asked: after a refused sending, the founder may just have changed it.
  Future<void> _readSteps() async {
    final gateway = login.gateway, session = login.session, client = login.clientInstance;
    if (gateway is! DriverFileStepsGateway || session == null || client == null) return;
    try {
      final before = await (gateway as DriverFileStepsGateway).beforeSending(session, client);
      if (!_closed) _before = before;
    } on PhotoProblem {
      // Unread (no network, or a server of before K94): the essentials. The server checks the sending whatever is shown.
    }
  }

  /// What the driver answered on this phone about the pieces of this file.
  Future<void> readAnswers() async {
    final file = login.application;
    if (file == null || _writing > 0) return;
    final revision = _revision;
    final kept = await readPreference(_answersKey);
    // Answered meanwhile: this page knows better.
    if (_closed || revision != _revision) return;
    _answersOf = file.applicationId;
    _answers.clear();
    _held = null;
    try {
      final m = kept == null || kept.isEmpty ? null : jsonDecode(kept);
      if (m is! Map || m['file'] != file.applicationId || m['answers'] is! Map) return;
      for (final e in (m['answers'] as Map).entries) {
        if (e.key is String && (e.value == 'absent' || e.value == 'unable')) _answers[e.key as String] = e.value as String;
      }
      _held = m['car'] == null ? null : VehicleData.parse(m['car']);
    } on FormatException {
      // Unreadable: the questions are simply asked again.
    }
  }

  /// [value] null: the piece comes after all, the answer is forgotten.
  Future<void> answer(Iterable<String> codes, String? value) async {
    final file = application;
    if (file == null) return;
    if (_answersOf != file.applicationId) _answers.clear();
    _answersOf = file.applicationId;
    for (final code in codes) {
      value == null ? _answers.remove(code) : _answers[code] = value;
    }
    _changed();
    await _write(file.applicationId);
  }

  Future<void> _write(String file) async {
    _revision++;
    _writing++;
    try {
      await writePreference(_answersKey, _answers.isEmpty && _held == null ? ''
          : jsonEncode({'file': file, 'answers': _answers, 'car': ?_held?.toJson()}));
    } finally {
      _writing--;
      _revision++;
    }
  }

  /// Typed since, and not yet given to the server.
  bool get holdsCar => _held != null;

  /// Keeps [car] on this phone until the request already on its way has its answer; null once it left.
  Future<void> hold(VehicleData? car) async {
    final file = application;
    if (file == null || car == _held) return;
    if (_answersOf != file.applicationId) _answers.clear();
    _answersOf = file.applicationId;
    _held = car;
    _changed();
    await _write(file.applicationId);
  }

  /// The car typed since, once nothing else waits: a new request with its own key.
  Future<void> sendHeld() async {
    final car = _held;
    if (car == null || _closed || login.pendingApplication != null || !login.canEditVehicle) return;
    if (car != login.application!.vehicle.normalized()) {
      await login.saveVehicle(car);
      // Nothing left this phone: it still waits here.
      if (_closed || login.applicationFailure == ApplicationFailure.storage) return;
    }
    await hold(null);
  }

  Future<void> uploadPhoto(String view, List<int> bytes) async {
    if (_answers.containsKey(view)) unawaited(answer([view], null));
    await photos?.upload(view, bytes);
  }

  Future<void> uploadDocument(String code, List<int> bytes, DateTime? validUntil) async {
    if (_answers.containsKey(code)) unawaited(answer([code], null));
    await documents?.upload(code, bytes, validUntil);
  }

  void _changed() {
    if (_closed) return;
    // Once sent, what he answered has been said: if the team sends the file back, the questions are asked again.
    final file = login.application;
    if (file != null && !file.editable && (_answers.isNotEmpty || _held != null)) {
      _answers.clear();
      _held = null;
      unawaited(_write(file.applicationId));
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    login.removeListener(_changed);
    photos?.dispose();
    documents?.dispose();
    video?.dispose();
    super.dispose();
  }
}
