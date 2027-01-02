import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'admin_api.dart';
import 'device_memory_none.dart' if (dart.library.js_interop) 'device_memory_web.dart' as memory;
import 'models.dart';
import 'staff_push.dart';
import 'staff_push_none.dart' if (dart.library.js_interop) 'staff_push_web.dart' as push_of;
import 'team_chat.dart' show forgetChat;

/// [signIn]: e-mail address and password, or Google. [reset]: « Mot de passe oublié », the address then the code with a
/// new password. Then the authenticator steps, unchanged.
/// [starting]: a trusted browser is being recognised, before anything is asked.
enum AgentStep { starting, signIn, reset, secondFactor, enrollment, ready }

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
    'INCOMPLETE' => 'Approbation impossible : ce qui est demandé avant l’envoi doit être jugé acceptable, et rien ne doit rester « à corriger ».',
    'IDENTITY_VIDEO_REQUIRED' => 'Approbation impossible : la vidéo d’identité du candidat doit d’abord être acceptée.',
    'END_DATE_REQUIRED' => 'Écris la date de fin lue sur la pièce d’identité ou le permis. Si tu ne vois pas ce champ, recharge la page.',
    'PIECE_EXPIRED' => 'La date de fin de validité est passée : demande une correction avec le motif « Expirée ».',
    'VERSION_CONFLICT' => 'Le dossier a changé depuis ta lecture. Relis-le avant de décider.',
    'IDEMPOTENCY_KEY_REUSED' => 'Cette décision ne correspond plus à la précédente tentative. Relis le dossier.',
    'RESOURCE_NOT_FOUND' => 'Élément introuvable dans ton périmètre (dossier, fichier, compte actif ou habilitation).',
    'SERVICE_UNAVAILABLE' => 'Service momentanément indisponible.',
    'GOOGLE_REFUSED' => 'Google n’a pas confirmé la connexion. Réessaie, ou utilise ton adresse e-mail.',
    'GOOGLE_UNAVAILABLE' => 'Connexion avec Google indisponible pour le moment. Utilise ton adresse e-mail.',
    'EMAIL_REFUSED' => 'Adresse ou mot de passe incorrect. Pas encore de compte Ouimoon ? Crée-le d’abord sur ouimoon.com '
        'avec l’adresse qui a reçu l’invitation.',
    // Founder, 12 December 2026: an account opened in the app with an address and a password is not confirmed yet, and
    // an invitation only reaches a confirmed address.
    'EMAIL_NOT_VERIFIED' => 'Ton adresse e-mail n’est pas encore confirmée. Touche « Confirmer mon adresse » : un code à '
        '6 chiffres va t’y être envoyé.',
    'EMAIL_NOT_VERIFIED_GOOGLE' => 'Ton adresse e-mail n’est pas encore confirmée. Touche « Se déconnecter », puis '
        '« Mot de passe oublié ? » avec ton adresse : le code reçu la confirme.',
    'NO_ADMIN_ACCESS' => 'Ce compte n’a pas encore d’accès à l’administration. Si tu as reçu une invitation, connecte-toi '
        'avec l’adresse exacte qui l’a reçue (elle est valable 7 jours) ; sinon, demande à ton responsable de t’inviter.',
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
    'PROVIDER_DISAGREES' => 'Refusé : le prestataire de paiement dit le contraire. Relis l’opération dans son tableau de bord.',
    'PROVIDER_UNCONFIRMED' => 'Le prestataire ne confirme pas encore cette opération. Attends sa réponse, ou demande au '
        'super administrateur de décider.',
    'CODE_TAKEN' => 'Ce code promo existe déjà. Choisis-en un autre.',
    'ACCOUNT_BUSY' => 'Ce compte ne peut pas être fermé maintenant : une course, un voyage ou un paiement est en cours, '
        'il reste de l’argent (seule la personne peut y renoncer, depuis l’application) ou le compte est suspendu. '
        'Réponds-lui, puis réessaie plus tard ou clos la demande en « refusée » avec le motif.',
    // K119 (founder, 1 January 2027): a prospector already has an Ouimoon account, with a name.
    'ACCOUNT_REQUIRED' => 'Aucun compte Ouimoon ouvert à cette adresse. Un prospecteur crée d’abord son compte dans l’application, '
        'puis tu le nommes.',
    'ACCOUNT_NAME_MISSING' => 'Son compte Ouimoon n’a pas de nom. Il l’écrit dans l’application, dans Compte, puis tu le nommes.',
    'PROSPECTOR_CODE_TAKEN' => 'Ce code ne peut pas aller à ce compte : il est déjà promis à quelqu’un, ou ce compte a déjà le sien.',
    'MEMBER_PAUSED' => 'Cette personne est en pause. Touche « Reprendre » avant de changer son poste ou ses accès.',
    'ACCESS_PAUSED' => 'Ton accès à l’administration est en pause. Il reviendra dès que ton responsable y mettra fin.',
    'FOUNDER_ONLY' => 'Seul le fondateur peut faire ça.',
    'SPONSOR_NOT_FOUND' => 'Ce compte n’est plus ouvert, ou personne n’a ce code de parrain.',
    'SPONSOR_ALREADY_SET' => 'Cette personne a déjà un parrain. Il ne change plus.',
    'SPONSOR_NOT_POSSIBLE' => 'Impossible : c’est la même personne, ou quelqu’un qu’elle parraine déjà.',
    'SPONSOR_RIDE_UNDERWAY' => 'Une course ou un voyage n’est pas encore fini ou réglé pour cette personne. Réessaie un peu plus tard.',
    'SPONSOR_TOO_LATE' => 'Trop tard : un an est passé depuis sa première course.',
    'ALREADY_IN_TEAM' => 'Cette adresse fait déjà partie de l’équipe. Pour changer son rôle, utilise « Changer de poste ».',
    'ALREADY_INVITED' => 'Une invitation attend déjà cette adresse. Annule-la d’abord pour en envoyer une autre.',
    'TOO_MANY_INVITATIONS' => 'Trop d’invitations pour aujourd’hui (20 par personne, 2 par adresse). Réessaie demain.',
    'POST_NOT_ALLOWED' => 'Ton poste ne te permet pas de donner, de changer ou de retirer ce rôle ou cet accès.',
    'WRONG_CODE' => 'Code incorrect ou plus valable (3 jours, 5 essais). Vérifie les 6 chiffres envoyés par la personne, '
        'ou envoie-lui un nouveau code.',
    'TOO_MANY_REQUESTS' => 'Trop de codes envoyés aujourd’hui (3 par adresse, 20 par agent). Réessaie demain.',
    'NOT_APPROVED' => 'Ce dossier n’est plus celui d’un chauffeur approuvé (déjà retiré, ou remplacé par un nouveau dossier). '
        'Actualise la liste ; une demande restée en attente se refuse avec « Autre raison ».',
    'TOO_MANY_PENDING' => 'Tu as déjà 20 demandes de retrait de chauffeurs en attente. Attends qu’une décision soit prise avant d’en faire une autre.',
    'WITHDRAWAL_PENDING' => 'Son retrait est déjà demandé. La demande est dans « Demandes de retrait de chauffeurs ».',
    'ALREADY_DECIDED' => 'Cette demande a déjà été décidée par quelqu’un d’autre. Actualise la liste.',
    // Founder, 19 December 2026: an agent whose own account is suspended cannot sign in to the administration either.
    'ACCOUNT_SUSPENDED' => 'Ce compte est suspendu. Seul le fondateur peut lever la suspension.',
    'SUPER_ADMIN_ONLY' => 'Le compte et le rôle du fondateur ne se changent pas ici : ils restent à lui seul.',
    _ => error.status == 400 ? 'Demande refusée : vérifie les informations saisies.' : 'Action refusée (${error.status}).',
  };
}

/// Agent login: client session by e-mail address and password (or Google), then an active grant and a single-use
/// authenticator code. Tokens live in memory only; reloading the page means logging in again, unless the agent asked
/// this browser to be trusted (an HttpOnly cookie the page cannot read, 30 days unused or 90 days at most). No account is created
/// here: an administration account is opened in the Ouimoon app, then enrolled.
class AgentSession extends ChangeNotifier {
  /// [readTrustedAccount] and [writeTrustedAccount]: where this page remembers which account trusted the browser
  /// (tests give their own).
  AgentSession(this.api, {String? Function()? readTrustedAccount, void Function(String?)? writeTrustedAccount, StaffPush? push})
      : _readAccount = readTrustedAccount ?? memory.readTrustedAccount,
        _writeAccount = writeTrustedAccount ?? memory.writeTrustedAccount,
        push = push ?? push_of.staffPush();
  final AdminApi api;
  /// This browser's notifications (K61).
  final StaffPush push;
  final String? Function() _readAccount;
  final void Function(String?) _writeAccount;
  final String clientRef = randomKey().replaceAll('-', '');
  AgentStep step = AgentStep.signIn;
  bool busy = false;
  String? error;
  String? _resetEmail, _resetId;
  /// The address typed at the sign-in, kept for « Confirmer mon adresse » only (null after Google or a reload).
  String? _signedInEmail;
  bool _addressToConfirm = false, _confirmingAddress = false;
  /// The server said the address is not confirmed yet and the page knows it: « Confirmer mon adresse » is offered.
  bool get canConfirmAddress => _addressToConfirm && _signedInEmail != null && step == AgentStep.secondFactor;
  /// The reset step is used to confirm the address (the same password may be typed again).
  bool get confirmingAddress => _confirmingAddress;
  ClientSession? _client;
  AdminSession? _admin;
  Enrollment? enrollment;
  /// « Rester connecté sur cet appareil », ticked on the code step: asked, never assumed (a shared computer).
  bool rememberDevice = false;
  /// This browser is trusted (just now, or recognised when the page opened).
  bool get trusted => _trusted;
  bool _trusted = false, _resuming = false;
  /// A trusted device could not be set up: the session works, but the next visit will ask everything again.
  bool trustFailed = false;
  /// The address a reset code was sent to, while that code waits.
  String? get resetEmail => _resetId == null ? null : _resetEmail;
  ClientSession? get client => _client;
  AdminSession? get admin => _admin;
  bool get canExamine => _admin?.functions.contains('ADMISSION') ?? false;
  bool get canManageGrants => _admin?.functions.contains('HABILITATIONS') ?? false;
  /// Founder, 30 December 2026 (K106, « permet moi de pouvoir donner vraiment tout les acces »): what he alone opened is an
  /// access he may give; it stays his at every moment, as on the server.
  bool _founders(String function) => canManageGrants || (_admin?.functions.contains(function) ?? false);
  bool get canSwitch => _founders('CONTROLS');
  bool get canFollowRides => _founders('LIVE_RIDES');
  bool get canChangeSettings => _founders('SETTINGS');
  bool get canChangeMaps => _founders('MAPS');
  bool get canReadNotes => _founders('FOUNDER_NOTES');
  bool get canDirect => _founders('DIRECTION');
  bool get canReadAudit => _admin?.functions.contains('AUDIT') ?? false;
  bool get canHandlePrivacy => _admin?.functions.contains('PRIVACY') ?? false;
  bool get canAssist => _admin?.functions.contains('ASSISTANCE') ?? false;
  bool get canFinance => _admin?.functions.contains('FINANCE') ?? false;
  bool get canManageTeam => _admin?.functions.contains('TEAM') ?? false;
  bool get canSeeStatistics => _admin?.functions.contains('STATISTICS') ?? false;
  bool get canManageMedia => _admin?.functions.contains('MEDIA') ?? false;
  bool get canManagePromotions => _admin?.functions.contains('PROMOTIONS') ?? false;
  /// Founder, 16 December 2026: accepts or refuses an offer created by someone else (him, the deputy, the chief of finances).
  bool get canApprovePromotions => _admin?.functions.contains('PROMOTION_APPROVAL') ?? false;
  /// Founder, 24 December 2026: « Prospecteurs », for him, the deputy and the chief of finances, whose posts carry this function.
  bool get canSeeCommercials => canApprovePromotions;
  /// K119: « Mes inscrits », the prospector's own page. It comes with that post only: the founder himself has none.
  bool get canProspect => _admin?.functions.contains('PROSPECTION') ?? false;
  bool get canSeePromotions => canManagePromotions || canApprovePromotions;
  /// Founder, 6 December 2026: the super administrator, and whoever he gave « Budget d'e-mails » to.
  bool get canManageEmailBudget => _admin?.functions.contains('EMAIL_BUDGET') ?? false;
  /// Founder, 7 December 2026: « Connexions par ville », the super administrator and whoever was given it.
  bool get canSeeConnectionZones => _admin?.functions.contains('CONNECTION_ZONES') ?? false;
  /// Founder, 13 December 2026: « Remise à zéro des statistiques », the super administrator and whoever he gave it to.
  /// The server checks it again on every reset.
  bool get canResetStatistics => _admin?.functions.contains('STATISTICS_RESET') ?? false;
  /// Founder, 13 December 2026: « Boîte assistance » (assistance@ouimoon.com), given by him or by the chief of the customer
  /// service. The server checks it again on every reading and every e-mail sent.
  bool get canUseSupportMail => _admin?.functions.contains('SUPPORT_MAIL') ?? false;
  /// E6: anyone's file may be deleted by a chief of a media post, the deputy (both hold MEDIA with TEAM) and the super
  /// administrator; others only their own. The server decides in the end (POST_NOT_ALLOWED).
  bool get canDeleteAnyMedia => canManageMedia && (canManageTeam || canManageGrants);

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
    _signedInEmail = address;
    _addressToConfirm = false;
    step = AgentStep.secondFactor;
  });

  /// « Confirmer mon adresse »: the code of « Mot de passe oublié » is sent to the address typed at the sign-in; once
  /// typed (with the same password or a new one), the address is confirmed and the invitation can give its post.
  Future<void> confirmAddress() => _run(() async {
    final address = _signedInEmail;
    if (!canConfirmAddress || address == null) throw const ApiProblem(400, null);
    final id = await _email(() => api.passwordReset(address, clientRef), denied: 'CODE_REFUSED');
    final previous = _client;
    _client = null;
    _addressToConfirm = false;
    _confirmingAddress = true;
    _resetEmail = address;
    _resetId = id;
    step = AgentStep.reset;
    if (previous != null) {
      try {
        await api.closeClient(previous, clientRef, randomKey());
      } on ApiProblem {
        // The server ends it at its own expiry anyway; nothing is kept here.
      }
    }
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
    _signedInEmail = _resetEmail;
    _resetEmail = _resetId = null;
    step = AgentStep.secondFactor;
    if (_confirmingAddress) {
      _confirmingAddress = false;
      _infoAfterRun = 'Adresse confirmée. Touche maintenant « Première connexion : afficher le QR code ».';
    }
  });

  /// Back to the sign-in; a code waiting is abandoned.
  void backToSignIn() {
    if (busy || (step != AgentStep.reset)) return;
    _resetEmail = _resetId = null;
    _confirmingAddress = false;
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
      _signedInEmail = null;
      _addressToConfirm = false;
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
      throw _noAccess(problem);
    }
  });

  /// Without any right yet: an address to confirm (the button is offered), or plainly no access yet.
  ApiProblem _noAccess(ApiProblem problem) {
    if (problem.code == 'EMAIL_NOT_VERIFIED') {
      _addressToConfirm = true;
      return ApiProblem(problem.status, _signedInEmail == null ? 'EMAIL_NOT_VERIFIED_GOOGLE' : 'EMAIL_NOT_VERIFIED');
    }
    if (problem.code == 'ACTION_NOT_ALLOWED') return ApiProblem(problem.status, 'NO_ADMIN_ACCESS');
    return problem;
  }

  /// Back from the QR code to the code step, for instance when the authenticator was already configured elsewhere.
  void backToSecondFactor() {
    if (busy || step != AgentStep.enrollment) return;
    enrollment = null;
    error = null;
    step = AgentStep.secondFactor;
    notifyListeners();
  }

  void setRememberDevice(bool value) {
    if (busy || !api.remembersDevices) return;
    rememberDevice = value;
    notifyListeners();
  }

  /// When the page opens (and when a session ends by itself): a trusted browser reopens the administration without
  /// password or code. Anything else shows the usual sign-in, with no message.
  Future<void> resume() async {
    if (!api.remembersDevices || _resuming) return;
    _resuming = true;
    busy = true;
    step = AgentStep.starting;
    notifyListeners();
    try {
      final (client, admin) = await api.resumeDevice(clientRef);
      if (_readAccount() != client.accountId) {
        // A device this page never trusted for this account (a cookie planted from another Ouimoon subdomain, or
        // storage cleared): refused, ended, and its sessions closed.
        await _refuse(client, admin);
        throw const ApiProblem(401, 'INVALID_ADMIN_SESSION');
      }
      _client = client;
      _admin = admin;
      _trusted = true;
      error = null;
      step = AgentStep.ready;
    } on Object {
      // 401: no trusted device (the server has erased the cookie). Network failure: the cookie stays for next time.
      _client = null;
      _admin = null;
      _trusted = false;
      step = AgentStep.signIn;
    } finally {
      _resuming = false;
      busy = false;
      notifyListeners();
    }
  }

  Future<void> openWithAuthenticator(String code) => _run(() async {
    _requireCode(code);
    try {
      _admin = await api.openAdmin(_client!, clientRef, code);
      step = AgentStep.ready;
      if (rememberDevice && api.remembersDevices) {
        try {
          await api.trustDevice(_client!, clientRef, _admin!);
          _writeAccount(_client!.accountId);
          _trusted = true;
          trustFailed = false;
        } on Object {
          trustFailed = true;
        }
      }
    } on ApiProblem catch (problem) {
      if (problem.code != 'ENROLLMENT_REQUIRED') throw _noAccess(problem);
      try {
        enrollment = await api.enroll(_client!, clientRef);
      } on ApiProblem catch (refused) {
        throw _noAccess(refused);
      }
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
    forgetChat(this);
    _forget();
    notifyListeners();
    // « Se déconnecter » also means « ne plus me reconnaître ici »: the cookie is erased even when this page did not use it.
    if (api.remembersDevices) {
      _writeAccount(null);
      try {
        await api.forgetDevice();
      } on ApiProblem {
        // Unreachable server: the device still ends after 30 days unused; « Mes appareils » ends it from elsewhere.
      }
    }
    // K61: nothing more about the work reaches a browser somebody signed out of, even when the server cannot be told.
    // Always: the browser's memory may have been emptied while its subscription lives on.
    final owner = push.owner, phone = push.device;
    push.remember(null, null);
    if (owner != null) push.stopped = owner;
    await push.unsubscribe();
    if (client != null && admin != null) {
      if (owner == client.accountId && phone != null) {
        try {
          await api.removeNoticeDevice(client, clientRef, admin, phone);
        } on ApiProblem {
          // This browser no longer takes them: the server forgets it at its next notification.
        }
      }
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

  Future<void> _refuse(ClientSession client, AdminSession admin) async {
    for (final close in <Future<void> Function()>[
      () => api.closeAdmin(client, clientRef, admin),
      () => api.closeClient(client, clientRef, randomKey()),
      api.forgetDevice,
    ]) {
      try {
        await close();
      } on ApiProblem {
        // The server ends them by itself anyway; nothing is kept here.
      }
    }
  }

  /// A refused administrative proof sends the agent back to the right step without keeping it.
  void handleSessionLoss(Object problem) {
    if (_resuming) return;
    if (problem is ApiProblem && (problem.code == 'INVALID_ADMIN_SESSION' || problem.code == 'AUTHENTICATION_REQUIRED')) {
      // A trusted browser: the 15-minute pause or the hour reached, the administration reopens by itself.
      if (_trusted) {
        _trusted = false;
        _client = null;
        _admin = null;
        resume();
        return;
      }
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
    _signedInEmail = null;
    _addressToConfirm = false;
    _confirmingAddress = false;
    _client = null;
    _admin = null;
    enrollment = null;
    rememberDevice = false;
    trustFailed = false;
    _trusted = false;
    step = AgentStep.signIn;
  }

  /// A sentence shown once the action succeeded (in the same place as a refusal).
  String? _infoAfterRun;

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    busy = true;
    error = null;
    _infoAfterRun = null;
    notifyListeners();
    try {
      await action();
      if (_infoAfterRun != null) error = _infoAfterRun;
    } on Object catch (problem) {
      error = messageFor(problem);
      if (problem is ApiProblem && problem.code == 'AUTHENTICATION_REQUIRED') _forget();
    } finally {
      busy = false;
      notifyListeners();
    }
  }
}
