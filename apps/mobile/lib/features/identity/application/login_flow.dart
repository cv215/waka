import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/driver_application_models.dart';
import '../data/examiner_client.dart';
import '../data/login_client.dart';
import '../data/login_models.dart';
import '../data/login_store.dart';
import '../data/profile_models.dart';
import '../../../core/presentation/app_lock.dart';
import '../../../core/presentation/language_choice.dart';

/// Serializes user commands and persists their identity before any network effect.
class LoginFlow extends ChangeNotifier {
  LoginFlow(
    this._server,
    this.store, {
    ProfileGateway? profileGateway,
    DriverApplicationGateway? applicationGateway,
    ExaminerClient Function()? examinerGateway,
  }) : profileGateway = profileGateway ?? (_server is ProfileGateway ? _server as ProfileGateway : null),
       _applications = applicationGateway ??
           (_server is DriverApplicationGateway ? _server as DriverApplicationGateway : null),
       _makeExaminer = examinerGateway ??
           (_server is LoginClient ? (() => ExaminerClient(_server.configuration)) : null);
  /// Who signs in, who the account is and signing out: always the server itself.
  final LoginGateway _server;
  final DriverApplicationGateway? _applications;
  final ExaminerClient Function()? _makeExaminer;
  /// The account the server last called an examiner's (founder, 25 December 2026), and its simulated rides. Kept while the
  /// session is being confirmed again: the screens never fall back on the real server in between.
  String? _examinerAccount;
  ExaminerClient? _examiner;
  bool get _examined => _examiner != null && _examinerAccount != null && session?.accountId == _examinerAccount;
  /// What the screens ask: the server, or the demonstration of an examiner's account.
  LoginGateway get gateway => _examined ? _examiner! : _server;
  DriverApplicationGateway? get applicationGateway => _examined ? _examiner : _applications;
  final ProfileGateway? profileGateway;

  void _knowExaminer(LoginAccount account) {
    final make = _makeExaminer;
    if (account.examiner && make != null) {
      if (_examinerAccount != account.accountId) {
        _examiner?.dispose();
        _examiner = make();
      }
      _examinerAccount = account.accountId;
    } else {
      _examinerAccount = null;
    }
  }

  bool _signedIn = false;

  /// Signed out, whatever the way: the simulated rides and the lock at the opening belonged to the person who left.
  void _leaveNothing() {
    _examinerAccount = null;
    _examiner?.dispose();
    _examiner = null;
    unawaited(appLock.forget());
  }

  void _sayExaminer() {
    if (!_examined || _closed) {
      if (_saysExaminer) examinerNotice.value = null;
      _saysExaminer = false;
    } else if (!_saysExaminer) {
      _saysExaminer = true;
      examinerNotice.value = const ExaminerNotice();
    }
  }
  bool _saysExaminer = false;
  final LoginStore store;
  ApplicationFailure? applicationFailure;
  DriverApplicationSnapshot? _application;
  bool _applicationRead = false;
  bool applicationNeedsReview = false;

  /// The confirmed account's own draft; null while unread, absent or not confirmed.
  DriverApplicationSnapshot? get application => confirmedNow ? _application : null;
  /// True once a read established that the confirmed account has no open candidature.
  bool get noApplication => confirmedNow && _applicationRead && _application == null && !applicationNeedsReview;
  ApplicationCommand? get pendingApplication {
    final command = _snapshot?.applicationCommand;
    return command != null && command.accountId == session?.accountId ? command : null;
  }
  bool get canStartApplication =>
      noApplication && applicationGateway != null && pendingApplication == null;
  /// R16: an approved driver may change situation (taxi <-> private); his profile keeps serving until the decision.
  bool canChangeTo(String category) =>
      application?.state == 'approved' && application!.requestedCategory != category && applicationGateway != null &&
      !applicationNeedsReview && pendingApplication == null;
  /// Founder, 10 December 2026: a file never sent may still switch between taxi and private (not during examination,
  /// not an approved driver's change of situation, which keeps its own confirmation).
  bool canSwitchTo(String category) =>
      application?.state == 'draft' && application!.requestedCategory != category && applicationGateway != null &&
      !applicationNeedsReview && pendingApplication == null;
  bool get canEditVehicle =>
      application != null && application!.editable && applicationGateway != null && !applicationNeedsReview &&
      pendingApplication == null;
  /// Founder, 16 December 2026: approved although details of the car were missing. The driver fills in the empty ones
  /// (no request reaches him without his number of seats); what was declared stays as examined.
  bool get canCompleteVehicle => application?.state == 'approved' && _canFillVehicle;
  /// K94: the same while the team examines the file; what is only asked after the sending is added then.
  bool get canAddToVehicle => application?.state == 'submitted' && _canFillVehicle;
  bool get _canFillVehicle => application!.missing.isNotEmpty && applicationGateway != null &&
      !applicationNeedsReview && pendingApplication == null;
  LoginSnapshot? _snapshot;
  bool busy = false, ready = false, sessionSaved = true;
  bool _confirmedNow = false, _sessionRejected = false;
  LoginAccount? _account;
  Stopwatch? _serverElapsed;
  bool _closed = false;
  LoginFailure? failure;
  /// With [LoginFailure.limited]: the wait the server asked for (Retry-After), when it said one.
  Duration? failureRetryAfter;
  /// Founder, 19 December 2026: the last sign-in was refused because the account is suspended (said only after the right
  /// password, or Google's proof).
  bool accountSuspended = false;
  ProfileFailure? profileFailure;
  ProfileSnapshot? _profile;
  bool profileNeedsReview = false;
  String? notice;
  /// Identifier of this installation's context, sent with every authenticated request.
  String? get clientInstance => _snapshot?.client;
  LoginSession? get session => _snapshot?.session;

  /// An e-mail sign-up waiting for its code, or a forgotten password being replaced (K41). Memory only: the password is
  /// kept just long enough to send the code again, never written anywhere, and forgotten as soon as the code is used or
  /// the person goes back. After a restart, the person starts again.
  String? _signUpEmail, _signUpPassword, _signUpId, _resetEmail, _resetId;

  EmailSignInGateway? get _email => _server is EmailSignInGateway ? _server as EmailSignInGateway : null;
  bool get emailSupported => _email != null;
  /// The address the sign-up code was sent to, while that code waits.
  String? get signUpEmail => _signUpId == null ? null : _signUpEmail;
  /// Changes with each code sent, so a screen can restart its « send again » wait.
  String? get signUpCodeId => _signUpId;
  /// The address a password-reset code was sent to, while that code waits.
  String? get resetEmail => _resetId == null ? null : _resetEmail;
  String? get resetCodeId => _resetId;
  bool get logoutPending => _snapshot?.logoutKey != null;
  /// Only shown while the current session is confirmed; never carried to another account.
  ProfileSnapshot? get profile => confirmedNow ? _profile : null;
  ProfileCommand? get pendingProfile {
    final command = _snapshot?.profileCommand;
    return command != null && command.accountId == session?.accountId ? command : null;
  }
  bool get canEditProfile =>
      confirmedNow && profile != null && profileGateway != null && !profileNeedsReview && pendingProfile == null;
  bool get cleanupPending => _sessionRejected && session != null;
  bool get confirmedNow =>
      _confirmedNow &&
      sessionSaved &&
      !logoutPending &&
      !cleanupPending &&
      !locallyExpired;
  LoginAccount? get account => confirmedNow ? _account : null;
  DateTime get _sessionTime => _account != null && _serverElapsed != null
      ? _account!.serverTime.add(_serverElapsed!.elapsed)
      : DateTime.now().toUtc();
  bool get locallyExpired =>
      session != null &&
      (!_sessionTime.isBefore(session!.absoluteExpiresAt) ||
          !_sessionTime.isBefore(session!.idleExpiresAt));

  Future<void> initialize() async {
    if (busy || ready || _closed) return;
    busy = true;
    failure = null;
    _changed();
    try {
      final existing = await store.read();
      final snapshot = existing ?? LoginSnapshot(randomLoginId());
      if (existing == null) await store.write(snapshot);
      _snapshot = snapshot;
      ready = true;
      _forgetConfirmation();
      if (logoutPending) {
        await _revoke();
      } else if (session != null) {
        await _checkAccount();
      }
    } on LoginProblem catch (problem) {
      failure = problem.failure;
      failureRetryAfter = problem.retryAfter;
    } on Exception {
      failure = LoginFailure.storage;
    } finally {
      busy = false;
      _changed();
    }
  }

  /// Founder, 4 December 2026: opens the account at once with [email] and [password], no code to type.
  Future<void> register(String email, String password) => _run(() async {
    final address = email.trim();
    if (_email == null || session != null || !isEmailAddress(address) || !isAcceptablePassword(password, email: address)) {
      throw const LoginProblem(LoginFailure.invalid);
    }
    _forgetEmailSteps();
    await _open(await _email!.emailRegister(address, password, _snapshot!.client));
  });

  /// Sends the sign-up code to [email]. The account exists only once the code is confirmed (the earlier way, kept for
  /// the server route that still accepts it).
  Future<void> startSignUp(String email, String password) => _run(() async {
    final address = email.trim();
    if (_email == null || session != null || !isEmailAddress(address) || !isAcceptablePassword(password, email: address)) {
      throw const LoginProblem(LoginFailure.invalid);
    }
    _forgetEmailSteps();
    final id = await _email!.emailSignUp(address, password, _snapshot!.client);
    _signUpEmail = address;
    _signUpPassword = password;
    _signUpId = id;
  });

  /// A new code to the same address, with the same password kept in memory.
  Future<void> resendSignUpCode() => _run(() async {
    final address = _signUpEmail, password = _signUpPassword;
    if (_email == null || session != null || address == null || password == null) {
      throw const LoginProblem(LoginFailure.invalid);
    }
    _signUpId = await _email!.emailSignUp(address, password, _snapshot!.client);
  });

  Future<void> confirmSignUp(String code) => _run(() async {
    final id = _signUpId;
    if (_email == null || session != null || id == null || !isEmailCode(code)) throw const LoginProblem(LoginFailure.invalid);
    final granted = await _email!.confirmEmailSignUp(id, code, _snapshot!.client);
    _forgetEmailSteps();
    await _open(granted);
  });

  /// Back to the address: the code waiting is abandoned and the password forgotten.
  void cancelSignUp() {
    if (busy) return;
    _forgetEmailSteps();
    failure = null;
    _changed();
  }

  Future<void> signInWithEmail(String email, String password) => _run(() async {
    final address = email.trim();
    if (_email == null || session != null || !isEmailAddress(address) || password.isEmpty) {
      throw const LoginProblem(LoginFailure.invalid);
    }
    _forgetEmailSteps();
    await _open(await _email!.emailSession(address, password, _snapshot!.client));
  });

  /// « Mot de passe oublié » : a code to [email]. The answer is the same for an address without an account.
  Future<void> requestPasswordReset(String email) => _run(() async {
    final address = email.trim();
    if (_email == null || session != null || !isEmailAddress(address)) throw const LoginProblem(LoginFailure.invalid);
    _forgetEmailSteps();
    final id = await _email!.passwordReset(address, _snapshot!.client);
    _resetEmail = address;
    _resetId = id;
  });

  Future<void> resendResetCode() => _run(() async {
    final address = _resetEmail;
    if (_email == null || session != null || address == null) throw const LoginProblem(LoginFailure.invalid);
    _resetId = await _email!.passwordReset(address, _snapshot!.client);
  });

  /// The code and the new password together; on success the account opens and its other sessions end. A refused
  /// password (422) keeps the code: the person types another password.
  Future<void> confirmPasswordReset(String code, String password) => _run(() async {
    final id = _resetId, address = _resetEmail;
    if (_email == null || session != null || id == null || !isEmailCode(code) ||
        !isAcceptablePassword(password, email: address)) {
      throw const LoginProblem(LoginFailure.invalid);
    }
    final granted = await _email!.confirmPasswordReset(id, code, password, _snapshot!.client);
    _forgetEmailSteps();
    await _open(granted);
  });

  void cancelPasswordReset() {
    if (busy) return;
    _forgetEmailSteps();
    failure = null;
    _changed();
  }

  /// A new screen starts without the previous screen's refusal.
  void clearFailure() {
    if (busy || failure == null) return;
    failure = null;
    _changed();
  }

  void _forgetEmailSteps() {
    _signUpEmail = _signUpPassword = _signUpId = _resetEmail = _resetId = null;
  }

  /// Google sign-in (founder, 3 December 2026): the ID token from Google's own sign-in opens the account linked to this
  /// Google account, or a new one. Each token opens one session only; after a lost answer, a new Google sign-in follows.
  Future<void> signInWithGoogle(String idToken) => _run(() async {
    final google = _server is GoogleSignInGateway ? _server as GoogleSignInGateway : null;
    if (google == null || session != null || !isGoogleIdToken(idToken)) {
      throw const LoginProblem(LoginFailure.invalid);
    }
    _forgetEmailSteps();
    await _open(await google.googleSession(idToken, _snapshot!.client));
  });

  /// A session received from the server: saved in protected storage before anything relies on it.
  Future<void> _open(LoginSession granted) async {
    _snapshot = LoginSnapshot(_snapshot!.client, session: granted);
    sessionSaved = false;
    _forgetConfirmation();
    await store.write(_snapshot!);
    sessionSaved = true;
    _confirmedNow = true;
  }

  Future<void> retrySessionStorage() => _run(() async {
    if (session == null || logoutPending || cleanupPending) {
      throw const LoginProblem(LoginFailure.invalid);
    }
    await store.write(_snapshot!);
    sessionSaved = true;
    _forgetConfirmation();
  });

  Future<void> checkAccount() => _run(_checkAccount);

  Future<void> _checkAccount() async {
    if (session == null || !sessionSaved || logoutPending || cleanupPending) {
      throw const LoginProblem(LoginFailure.invalid);
    }
    _forgetConfirmation();
    final sent = session!;
    // Starting before the request conservatively includes network transit time.
    // A changed device clock must not extend a server-confirmed session.
    final elapsed = Stopwatch()..start();
    try {
      final received = await _server.me(sent, _snapshot!.client);
      // A pending profile command must survive revalidation: its key alone can recover the outcome.
      final updated = _snapshot!.withSession(received.refresh(sent));
      _snapshot = updated;
      sessionSaved = false;
      await store.write(updated);
      sessionSaved = true;
      _account = received;
      _knowExaminer(received);
      _serverElapsed = elapsed;
      _confirmedNow = true;
      await _readProfile();
    } on LoginProblem catch (problem) {
      if (problem.failure != LoginFailure.denied) rethrow;
      _sessionRejected = true;
      await _clearRejectedSession();
    } finally {
      if (_serverElapsed != elapsed) elapsed.stop();
    }
  }

  Future<void> retrySessionCleanup() => _run(() async {
    if (!cleanupPending || logoutPending) {
      throw const LoginProblem(LoginFailure.invalid);
    }
    await _clearRejectedSession();
  });

  Future<void> _clearRejectedSession() async {
    _forgetConfirmation();
    final cleared = LoginSnapshot(_snapshot!.client);
    await store.write(cleared);
    _snapshot = cleared;
    sessionSaved = true;
    _sessionRejected = false;
    notice = tr('La session n’est plus acceptée. Les données de connexion locales ont été effacées. Reconnecte-toi pour continuer.');
  }

  /// The account was just closed from « Supprimer mon compte »: the server already ended every session, so only
  /// the local sign-in data go. [message] tells the person what happens next.
  Future<void> accountClosed(String message) => _run(() async {
    if (_snapshot == null) return;
    _forgetConfirmation();
    final cleared = LoginSnapshot(_snapshot!.client);
    await store.write(cleared);
    _snapshot = cleared;
    sessionSaved = true;
    _sessionRejected = false;
    notice = message;
  });

  Future<void> refreshProfile() => _run(_readProfile);

  Future<void> _readProfile() async {
    if (!confirmedNow || profileGateway == null || session == null || logoutPending) return;
    final sent = session!;
    profileNeedsReview = true;
    _profile = null;
    _changed();
    try {
      final received = await profileGateway!.profile(sent, _snapshot!.client);
      // The session may have been replaced or forgotten while waiting.
      if (_closed || session?.id != sent.id || !confirmedNow) return;
      _profile = received;
      profileNeedsReview = false;
      profileFailure = null;
      _changed();
    } on ProfileProblem catch (problem) {
      if (_closed || session?.id != sent.id) return;
      profileFailure = problem.failure;
      _profile = null;
      _changed();
      if (problem.failure == ProfileFailure.denied) {
        _sessionRejected = true;
        await _clearRejectedSession();
      }
      return;
    }
    if (pendingProfile != null) {
      notice = tr('Une modification de profil reste à reprendre. Reprends-la pour connaître son résultat.');
    }
  }

  Future<void> saveDisplayName(String? value) => _run(() async {
    if (!canEditProfile) throw const ProfileProblem(ProfileFailure.invalid);
    final normalized = value?.trim();
    if (normalized != null && !isAcceptableProfileName(normalized)) {
      throw const ProfileProblem(ProfileFailure.invalid);
    }
    final command = ProfileCommand(key: randomLoginId(), expectedVersion: profile!.version, displayName: normalized, accountId: session!.accountId);
    final pending = _snapshot!.withProfileCommand(command);
    try {
      await store.write(pending);
    } on Exception {
      // Nothing was sent: no network effect without a persisted key.
      throw const ProfileProblem(ProfileFailure.storage);
    }
    _snapshot = pending;
    await _sendProfileCommand(command);
  });

  /// Resends the same key and body; a lost answer never gets a new key automatically.
  Future<void> resumeProfile() => _run(() async {
    final command = pendingProfile;
    if (command == null || !confirmedNow || profileGateway == null) {
      throw const ProfileProblem(ProfileFailure.invalid);
    }
    await _sendProfileCommand(command);
  });

  Future<void> _sendProfileCommand(ProfileCommand command) async {
    final sent = session!;
    try {
      await profileGateway!.updateProfile(sent, _snapshot!.client, command);
    } on ProfileProblem catch (problem) {
      if (_closed || session?.id != sent.id) rethrow;
      if (problem.failure == ProfileFailure.denied) {
        _sessionRejected = true;
        await _clearRejectedSession();
      } else if (_settles(problem.failure)) {
        // The server will never apply this command: forget it, then reread the current state.
        await _forgetProfileCommand();
        await _readProfile();
      }
      // Uncertain, unavailable or unverifiable answers keep the command for a resume.
      rethrow;
    }
    if (_closed || session?.id != sent.id) return;
    // The effect is established; a replay may contain an old profile, so only GET shows the current one.
    await _forgetProfileCommand();
    await _readProfile();
  }

  static bool _settles(ProfileFailure failure) => const {
    ProfileFailure.versionConflict,
    ProfileFailure.keyReused,
    ProfileFailure.replayExpired,
    ProfileFailure.rejected,
  }.contains(failure);

  Future<void> _forgetProfileCommand() async {
    profileNeedsReview = true;
    _profile = null;
    final cleared = _snapshot!.withProfileCommand(null);
    await store.write(cleared);
    _snapshot = cleared;
  }

  Future<void> refreshApplication() => _run(_readApplication);

  Future<void> _readApplication() async {
    if (!confirmedNow || applicationGateway == null || session == null || logoutPending) return;
    final sent = session!;
    applicationNeedsReview = true;
    _application = null;
    _applicationRead = false;
    _changed();
    try {
      final received = await applicationGateway!.currentApplication(sent, _snapshot!.client);
      if (_closed || session?.id != sent.id || !confirmedNow) return;
      _application = received;
      _applicationRead = true;
      applicationNeedsReview = false;
      applicationFailure = null;
      _changed();
    } on ApplicationProblem catch (problem) {
      if (_closed || session?.id != sent.id) return;
      applicationFailure = problem.failure;
      _changed();
      if (problem.failure == ApplicationFailure.denied) {
        _sessionRejected = true;
        await _clearRejectedSession();
      }
      return;
    }
    if (pendingApplication != null) {
      notice = tr('Un envoi de ton dossier chauffeur reste à reprendre. Reprends-le pour connaître son résultat.');
    }
  }

  /// Creates a draft only: choosing a category gives no admission and no access. For an approved driver, the draft of
  /// the other category is a change of situation (R16).
  Future<void> startApplication(String category) => _run(() async {
    if (!(canStartApplication || canChangeTo(category)) || (category != 'taxi' && category != 'private')) {
      throw const ApplicationProblem(ApplicationFailure.invalid);
    }
    await _persistAndSend(CreateApplicationCommand(randomLoginId(), session!.accountId, category));
  });

  Future<void> switchApplication(String category) => _run(() async {
    if (!canSwitchTo(category) || (category != 'taxi' && category != 'private')) {
      throw const ApplicationProblem(ApplicationFailure.invalid);
    }
    await _persistAndSend(CategoryApplicationCommand(
      randomLoginId(), session!.accountId, application!.applicationId, application!.version, category));
  });

  Future<void> saveVehicle(VehicleData input) => _run(() async {
    final vehicle = input.normalized();
    if (!(canEditVehicle || canCompleteVehicle || canAddToVehicle) || !vehicle.acceptable) throw const ApplicationProblem(ApplicationFailure.invalid);
    // Simulation of 5 December 2026: an empty form must never erase the vehicle already declared.
    if (vehicle.isEmpty && !application!.vehicle.isEmpty) throw const ApplicationProblem(ApplicationFailure.vehicleEmpty);
    // A registration already declared is corrected, never emptied (the server refuses it: 422 REGISTRATION_CLEARED).
    if (vehicle.registration == null && application!.vehicle.registration != null) {
      throw const ApplicationProblem(ApplicationFailure.registrationCleared);
    }
    await _persistAndSend(VehicleApplicationCommand(
      randomLoginId(),
      session!.accountId,
      application!.applicationId,
      application!.version,
      vehicle,
    ));
  });

  /// Sends the exact version shown to examination, whatever is still missing: [declarations] says, for each missing
  /// piece, whether the candidate does not have it ('absent') or cannot provide it now ('unable'). The agent decides.
  Future<void> submitApplication({Map<String, String> declarations = const {}}) => _run(() async {
    if (!canEditVehicle) throw const ApplicationProblem(ApplicationFailure.invalid);
    await _persistAndSend(SubmitApplicationCommand(
      randomLoginId(),
      session!.accountId,
      application!.applicationId,
      application!.version,
      declarations: Map.unmodifiable(declarations),
    ));
  });

  /// Resends the same key and body; a lost answer never gets a new key automatically.
  Future<void> resumeApplication() => _run(() async {
    final command = pendingApplication;
    if (command == null || !confirmedNow || applicationGateway == null) {
      throw const ApplicationProblem(ApplicationFailure.invalid);
    }
    await _sendApplicationCommand(command);
  });

  Future<void> _persistAndSend(ApplicationCommand command) async {
    final pending = _snapshot!.withApplicationCommand(command);
    try {
      await store.write(pending);
    } on Exception {
      // Nothing was sent: no network effect without a persisted key.
      throw const ApplicationProblem(ApplicationFailure.storage);
    }
    _snapshot = pending;
    await _sendApplicationCommand(command);
  }

  Future<void> _sendApplicationCommand(ApplicationCommand command) async {
    final sent = session!;
    try {
      await applicationGateway!.sendApplication(sent, _snapshot!.client, command);
    } on ApplicationProblem catch (problem) {
      if (_closed || session?.id != sent.id) rethrow;
      if (problem.failure == ApplicationFailure.denied) {
        _sessionRejected = true;
        await _clearRejectedSession();
      } else if (_applicationSettles(problem.failure)) {
        // The server will never apply this command: forget it, then reread the current state.
        await _forgetApplicationCommand();
        await _readApplication();
      }
      rethrow;
    }
    if (_closed || session?.id != sent.id) return;
    // The effect is established; a replay may hold an old state, so only a read shows the current one.
    await _forgetApplicationCommand();
    await _readApplication();
  }

  static bool _applicationSettles(ApplicationFailure failure) => const {
    ApplicationFailure.versionConflict,
    ApplicationFailure.keyReused,
    ApplicationFailure.replayExpired,
    ApplicationFailure.alreadyOpen,
    ApplicationFailure.notFound,
    ApplicationFailure.rejected,
    ApplicationFailure.incomplete,
    ApplicationFailure.contactNumberRequired,
    ApplicationFailure.notEditable,
    ApplicationFailure.vehicleEmpty,
    ApplicationFailure.registrationCleared,
  }.contains(failure);

  Future<void> _forgetApplicationCommand() async {
    applicationNeedsReview = true;
    _application = null;
    _applicationRead = false;
    final cleared = _snapshot!.withApplicationCommand(null);
    await store.write(cleared);
    _snapshot = cleared;
  }

  Future<void> revoke() => _run(_revoke);

  Future<void> _revoke() async {
    if (session == null) throw const LoginProblem(LoginFailure.invalid);
    final pending = LoginSnapshot(
      _snapshot!.client,
      session: session,
      logoutKey: _snapshot!.logoutKey ?? randomLoginId(),
    );
    _snapshot = pending;
    _forgetConfirmation();
    _changed();
    await store.write(pending);
    bool alreadyInvalid = false;
    try {
      await _server.revoke(
        pending.session!,
        pending.client,
        pending.logoutKey!,
      );
    } on LoginProblem catch (problem) {
      if (problem.failure != LoginFailure.denied) rethrow;
      alreadyInvalid = true;
    }
    final cleared = LoginSnapshot(pending.client);
    await store.write(cleared);
    _snapshot = cleared;
    sessionSaved = true;
    _sessionRejected = false;
    notice = alreadyInvalid
        ? tr('La session est refusée par le serveur. Les données de connexion locales ont été effacées.')
        : tr('Déconnexion confirmée.');
  }

  /// Once nothing is being read or sent: while the file is read again it is absent for a moment, and what depends on it
  /// (an image just taken) waits instead of being refused.
  Future<void> whenIdle() {
    if (!busy || _closed) return Future.value();
    final done = Completer<void>();
    void look() {
      if (busy && !_closed) return;
      removeListener(look);
      done.complete();
    }
    addListener(look);
    return done.future;
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (busy || !ready || _closed) return;
    busy = true;
    failure = null;
    failureRetryAfter = null;
    accountSuspended = false;
    profileFailure = null;
    applicationFailure = null;
    notice = null;
    _changed();
    try {
      await operation();
    } on LoginProblem catch (problem) {
      failure = problem.failure;
      failureRetryAfter = problem.retryAfter;
      accountSuspended = problem.failure == LoginFailure.denied && problem.code == 'ACCOUNT_SUSPENDED';
    } on ProfileProblem catch (problem) {
      profileFailure = problem.failure;
    } on ApplicationProblem catch (problem) {
      applicationFailure = problem.failure;
    } on Exception {
      failure = LoginFailure.storage;
    } finally {
      busy = false;
      _changed();
    }
  }

  void _changed() {
    if (_closed) return;
    if (session != null) {
      _signedIn = true;
    } else if (_signedIn) {
      _signedIn = false;
      _leaveNothing();
    }
    _sayExaminer();
    notifyListeners();
  }

  void _forgetConfirmation() {
    _confirmedNow = false;
    _account = null;
    _profile = null;
    profileNeedsReview = false;
    _application = null;
    _applicationRead = false;
    applicationNeedsReview = false;
    _serverElapsed?.stop();
    _serverElapsed = null;
  }

  @override
  void dispose() {
    _closed = true;
    _forgetEmailSteps();
    _forgetConfirmation();
    // Not while the screens are being taken down: the strip over them listens.
    scheduleMicrotask(_sayExaminer);
    _examiner?.dispose();
    _server.dispose();
    if (!identical(profileGateway, _server)) profileGateway?.dispose();
    if (!identical(_applications, _server) && !identical(_applications, profileGateway)) {
      _applications?.dispose();
    }
    super.dispose();
  }
}
