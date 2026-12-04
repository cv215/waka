import 'dart:math';

import 'package:flutter/foundation.dart';

import 'admin_api.dart';
import 'models.dart';

/// [signIn]: e-mail address and password, or Google. [reset]: « Mot de passe oublié », the address then the code with a
/// new password. Then the authenticator steps, unchanged.
enum AgentStep { signIn, reset, secondFactor, enrollment, ready }

String randomKey() {
  final random = Random.secure();
  String hex(int count) => List.generate(count, (_) => random.nextInt(16).toRadixString(16)).join();
  return '${hex(8)}-${hex(4)}-4${hex(3)}-${['8', '9', 'a', 'b'][random.nextInt(4)]}${hex(3)}-${hex(12)}';
}

/// Plain-language message for a refusal; never the server's internal detail.
String messageFor(Object error) {
  if (error is ResponseShapeError) return 'La réponse du serveur n’a pas pu être vérifiée. Réessaie.';
  if (error is! ApiProblem) return 'Action impossible. Réessaie.';
  if (error.uncertain) return 'Pas de réponse fiable du serveur. Réessaie la même action : elle ne sera pas appliquée deux fois.';
  return switch (error.code) {
    'INVALID_SECOND_FACTOR' => 'Code à 6 chiffres incorrect ou déjà utilisé. Attends le code suivant.',
    'RATE_LIMITED' => 'Trop d’essais. Patiente quelques minutes.',
    'ACTION_NOT_ALLOWED' => 'Ce compte n’a pas l’habilitation nécessaire.',
    'INVALID_ADMIN_SESSION' => 'La session d’administration a expiré. Reconnecte-toi.',
    'AUTHENTICATION_REQUIRED' => 'La connexion n’est plus valable. Reconnecte-toi.',
    'CONFLICT_OF_INTEREST' => 'Tu ne peux pas examiner ton propre dossier.',
    'APPROVAL_NOT_AVAILABLE' => 'Approbation impossible : une exigence du dossier est encore à confirmer par Ouimoon.',
    'INCOMPLETE' => 'Approbation impossible : toutes les photos et pièces doivent être jugées acceptables et valides.',
    'VERSION_CONFLICT' => 'Le dossier a changé depuis ta lecture. Relis-le avant de décider.',
    'IDEMPOTENCY_KEY_REUSED' => 'Cette décision ne correspond plus à la précédente tentative. Relis le dossier.',
    'RESOURCE_NOT_FOUND' => 'Élément introuvable dans ton périmètre (dossier, fichier, compte actif ou habilitation).',
    'SERVICE_UNAVAILABLE' => 'Service momentanément indisponible.',
    'GOOGLE_REFUSED' => 'Google n’a pas confirmé la connexion. Réessaie, ou utilise ton adresse e-mail.',
    'GOOGLE_UNAVAILABLE' => 'Connexion avec Google indisponible pour le moment. Utilise ton adresse e-mail.',
    'EMAIL_REFUSED' => 'Adresse ou mot de passe incorrect.',
    'CODE_REFUSED' => 'Code incorrect ou expiré.',
    'CODE_FORMAT' => 'Saisis les 6 chiffres affichés par l’application, par exemple 123456.',
    'ALREADY_ENROLLED' => 'Ton application d’authentification est déjà configurée : saisis le code qu’elle affiche.',
    'ENROLLMENT_REQUIRED' => 'Première connexion : touche « Afficher le QR code » pour configurer ton application.',
    'PASSWORD_REFUSED' => 'Choisis un mot de passe d’au moins 10 caractères, différent de ton adresse et pas trop courant.',
    'TOO_MANY_TRIES' => 'Trop d’essais. Réessaie dans 15 minutes.',
    'EMAIL_UNAVAILABLE' => 'L’envoi des e-mails n’est pas encore ouvert. Utilise Google pour l’instant.',
    'EMAIL_INVALID' => 'Vérifie ton adresse e-mail, par exemple paul.etoa@gmail.com.',
    'SELF_GRANT_FORBIDDEN' => 'Tu ne peux ni te donner ni te retirer un accès toi-même.',
    'LAST_HABILITATIONS_HOLDER' => 'Impossible : il doit toujours rester un super administrateur.',
    'ALREADY_IN_TEAM' => 'Cette adresse fait déjà partie de l’équipe. Pour changer son rôle, utilise « Changer de poste ».',
    'ALREADY_INVITED' => 'Une invitation attend déjà cette adresse. Annule-la d’abord pour en envoyer une autre.',
    'TOO_MANY_INVITATIONS' => 'Trop d’invitations pour aujourd’hui (20 par personne, 2 par adresse). Réessaie demain.',
    'POST_NOT_ALLOWED' => 'Ton poste ne te permet pas de donner ou de modifier ce rôle.',
    'SUPER_ADMIN_ONLY' => 'Le rôle de super administrateur ne se donne pas depuis l’administration : il reste au fondateur.',
    _ => error.status == 400 ? 'Demande refusée : vérifie les informations saisies.' : 'Action refusée (${error.status}).',
  };
}

/// Agent login: client session by e-mail address and password (or Google), then an active grant and a single-use
/// authenticator code. Tokens live in memory only; reloading the page means logging in again. No account is created
/// here: an administration account is opened in the Ouimoon app, then enrolled.
class AgentSession extends ChangeNotifier {
  AgentSession(this.api);
  final AdminApi api;
  final String clientRef = randomKey().replaceAll('-', '');
  AgentStep step = AgentStep.signIn;
  bool busy = false;
  String? error;
  String? _resetEmail, _resetId;
  ClientSession? _client;
  AdminSession? _admin;
  Enrollment? enrollment;
  /// The address a reset code was sent to, while that code waits.
  String? get resetEmail => _resetId == null ? null : _resetEmail;
  ClientSession? get client => _client;
  AdminSession? get admin => _admin;
  bool get canExamine => _admin?.functions.contains('ADMISSION') ?? false;
  bool get canManageGrants => _admin?.functions.contains('HABILITATIONS') ?? false;
  bool get canReadAudit => _admin?.functions.contains('AUDIT') ?? false;
  bool get canHandlePrivacy => _admin?.functions.contains('PRIVACY') ?? false;
  bool get canAssist => _admin?.functions.contains('ASSISTANCE') ?? false;
  bool get canFinance => _admin?.functions.contains('FINANCE') ?? false;
  bool get canManageTeam => _admin?.functions.contains('TEAM') ?? false;
  bool get canSeeStatistics => _admin?.functions.contains('STATISTICS') ?? false;
  bool get canManageMedia => _admin?.functions.contains('MEDIA') ?? false;

  static bool isEmail(String value) =>
      value.length >= 6 && value.length <= 254 && RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$').hasMatch(value);

  /// The server's password rules that can be checked before sending; very common passwords are refused by the server.
  static bool isAcceptablePassword(String password, String? email) =>
      password.length >= 10 && password.length <= 128 && password.split('').toSet().length >= 4 &&
      password.toLowerCase() != (email ?? '').toLowerCase();

  Future<void> signIn(String email, String password) => _run(() async {
    final address = email.trim();
    if (step != AgentStep.signIn) throw const ApiProblem(400, null);
    if (!isEmail(address)) throw const ApiProblem(400, 'EMAIL_INVALID');
    if (password.isEmpty || password.length > 128) throw const ApiProblem(400, null);
    _client = await _email(() => api.emailSession(address, password, clientRef), denied: 'EMAIL_REFUSED');
    step = AgentStep.secondFactor;
  });

  /// « Mot de passe oublié ? »: the address is asked first.
  void startReset() {
    if (busy || step != AgentStep.signIn) return;
    error = null;
    step = AgentStep.reset;
    notifyListeners();
  }

  Future<void> requestReset(String email) => _run(() async {
    final address = email.trim();
    if (step != AgentStep.reset) throw const ApiProblem(400, null);
    if (!isEmail(address)) throw const ApiProblem(400, 'EMAIL_INVALID');
    final id = await _email(() => api.passwordReset(address, clientRef), denied: 'CODE_REFUSED');
    _resetEmail = address;
    _resetId = id;
  });

  /// A refused password (422) keeps the code: another password can be typed.
  Future<void> confirmReset(String code, String password) => _run(() async {
    if (step != AgentStep.reset || _resetId == null || !RegExp(r'^[0-9]{6}$').hasMatch(code)) {
      throw const ApiProblem(400, null);
    }
    if (!isAcceptablePassword(password, _resetEmail)) throw const ApiProblem(422, 'PASSWORD_REFUSED');
    _client = await _email(() => api.confirmPasswordReset(_resetId!, code, password, clientRef), denied: 'CODE_REFUSED');
    _resetEmail = _resetId = null;
    step = AgentStep.secondFactor;
  });

  /// Back to the sign-in; a code waiting is abandoned.
  void backToSignIn() {
    if (busy || (step != AgentStep.reset)) return;
    _resetEmail = _resetId = null;
    error = null;
    step = AgentStep.signIn;
    notifyListeners();
  }

  /// The e-mail routes' refusals, in the agent's words.
  static Future<T> _email<T>(Future<T> Function() call, {required String denied}) async {
    try {
      return await call();
    } on ApiProblem catch (problem) {
      throw switch (problem.status) {
        401 => ApiProblem(401, denied),
        422 => const ApiProblem(422, 'PASSWORD_REFUSED'),
        429 => const ApiProblem(429, 'TOO_MANY_TRIES'),
        503 => const ApiProblem(503, 'EMAIL_UNAVAILABLE'),
        _ => problem,
      };
    }
  }

  /// Google instead of the e-mail address; the authenticator code is still required to open the administration.
  Future<void> signInWithGoogle(String idToken) => _run(() async {
    if (step != AgentStep.signIn || !RegExp(r'^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$').hasMatch(idToken) ||
        idToken.length > 4096) {
      throw const ApiProblem(400, null);
    }
    try {
      _client = await api.googleSession(idToken, clientRef);
    } on ApiProblem catch (problem) {
      if (problem.status == 401) throw const ApiProblem(401, 'GOOGLE_REFUSED');
      if (problem.status == 503) throw const ApiProblem(503, 'GOOGLE_UNAVAILABLE');
      rethrow;
    }
    step = AgentStep.secondFactor;
  });

  /// First sign-in: the QR code is asked for directly, with no code to invent first. An authenticator already
  /// configured is kept: its code is then simply typed.
  Future<void> startEnrollment() => _run(() async {
    if (step != AgentStep.secondFactor || _client == null) throw const ApiProblem(400, null);
    try {
      enrollment = await api.enroll(_client!, clientRef);
      step = AgentStep.enrollment;
    } on ApiProblem catch (problem) {
      if (problem.code == 'ALREADY_ENROLLED') throw const ApiProblem(409, 'ALREADY_ENROLLED');
      rethrow;
    }
  });

  /// Back from the QR code to the code step, for instance when the authenticator was already configured elsewhere.
  void backToSecondFactor() {
    if (busy || step != AgentStep.enrollment) return;
    enrollment = null;
    error = null;
    step = AgentStep.secondFactor;
    notifyListeners();
  }

  Future<void> openWithAuthenticator(String code) => _run(() async {
    _requireCode(code);
    try {
      _admin = await api.openAdmin(_client!, clientRef, code);
      step = AgentStep.ready;
    } on ApiProblem catch (problem) {
      if (problem.code != 'ENROLLMENT_REQUIRED') rethrow;
      enrollment = await api.enroll(_client!, clientRef);
      step = AgentStep.enrollment;
    }
  });

  /// After the authenticator shows codes, the first one confirms it; the next one opens the session.
  Future<void> confirmEnrollment(String code) => _run(() async {
    _requireCode(code);
    await api.confirmFactor(_client!, clientRef, code);
    enrollment = null;
    step = AgentStep.secondFactor;
    error = 'Application d’authentification confirmée. Saisis maintenant le code suivant pour ouvrir l’administration.';
  });

  Future<void> logout() async {
    final client = _client, admin = _admin;
    _forget();
    notifyListeners();
    if (client != null && admin != null) {
      try {
        await api.closeAdmin(client, clientRef, admin);
      } on ApiProblem {
        // The administrative session also expires by itself; nothing is kept locally.
      }
    }
    if (client != null) {
      try {
        await api.closeClient(client, clientRef, randomKey());
      } on ApiProblem {
        // Nothing is kept locally either; the server ends the session at its own expiry.
      }
    }
  }

  /// A refused administrative proof sends the agent back to the right step without keeping it.
  void handleSessionLoss(Object problem) {
    if (problem is ApiProblem && (problem.code == 'INVALID_ADMIN_SESSION' || problem.code == 'AUTHENTICATION_REQUIRED')) {
      if (problem.code == 'AUTHENTICATION_REQUIRED') {
        _forget();
      } else {
        _admin = null;
        step = AgentStep.secondFactor;
      }
      error = messageFor(problem);
      notifyListeners();
    }
  }

  void _requireCode(String code) {
    if (_client == null) throw const ApiProblem(400, null);
    if (!RegExp(r'^[0-9]{6}$').hasMatch(code)) throw const ApiProblem(400, 'CODE_FORMAT');
  }

  /// What the agent types: spaces and dashes, as authenticators display them (« 123 456 »), are removed.
  static String digitsOnly(String typed) => typed.replaceAll(RegExp(r'[\s-]'), '');

  void _forget() {
    _resetEmail = null;
    _resetId = null;
    _client = null;
    _admin = null;
    enrollment = null;
    step = AgentStep.signIn;
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await action();
    } on Object catch (problem) {
      error = messageFor(problem);
      if (problem is ApiProblem && problem.code == 'AUTHENTICATION_REQUIRED') _forget();
    } finally {
      busy = false;
      notifyListeners();
    }
  }
}
