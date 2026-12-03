import 'package:flutter/foundation.dart';

import '../data/login_client.dart';
import '../data/login_models.dart';
import 'login_flow.dart';

/// The ways into the signed-in account (founder, 3 December 2026): its number, its Google account, or both linked.
/// An account opened with Google adds its number, proved by an SMS code, before any Mobile Money withdrawal.
class SignInMethodsFlow extends ChangeNotifier {
  SignInMethodsFlow(this.login);
  final LoginFlow login;
  SignInMethods? methods;

  /// The number being added and its code request. Kept in memory only: after a restart, a new code is asked.
  LoginAttempt? phoneAttempt;
  LoginFailure? failure;
  String? notice;
  bool busy = false;
  bool _closed = false;

  GoogleSignInGateway? get _gateway => login.gateway is GoogleSignInGateway ? login.gateway as GoogleSignInGateway : null;
  bool get supported => _gateway != null;

  Future<void> read() => _run((session, client) async {
    methods = await _gateway!.signInMethods(session, client);
  });

  Future<void> linkGoogle(String idToken) => _run((session, client) async {
    await _gateway!.linkGoogle(session, client, idToken);
    notice = 'Ton compte Google est associé : il ouvre maintenant ce compte Ouimoon.';
    methods = await _gateway!.signInMethods(session, client);
  });

  Future<void> requestCode(String phone) => _run((session, client) async {
    final normalized = normalizeLoginPhone(phone);
    final attempt = phoneAttempt != null && phoneAttempt!.phone == normalized ? phoneAttempt! : LoginAttempt.start(normalized);
    phoneAttempt = attempt;
    phoneAttempt = attempt.withChallenge(await login.gateway.request(attempt, client));
  });

  Future<void> confirmCode(String code) => _run((session, client) async {
    final attempt = phoneAttempt;
    if (attempt?.challenge == null) throw const LoginProblem(LoginFailure.invalid);
    await _gateway!.linkPhone(session, client, attempt!, code);
    phoneAttempt = null;
    notice = 'Ton numéro est ajouté : il ouvre aussi ce compte, et tes retraits Mobile Money peuvent partir vers lui.';
    methods = await _gateway!.signInMethods(session, client);
  });

  /// Another number, or a new code: the previous request is forgotten.
  void restartCode() {
    if (busy) return;
    phoneAttempt = null;
    failure = null;
    _changed();
  }

  Future<void> _run(Future<void> Function(LoginSession session, String client) operation) async {
    final session = login.session, client = login.clientInstance;
    if (busy || _closed) return;
    if (!supported || session == null || client == null || !login.confirmedNow) {
      failure = LoginFailure.invalid;
      _changed();
      return;
    }
    busy = true;
    failure = null;
    notice = null;
    _changed();
    try {
      await operation(session, client);
    } on LoginProblem catch (problem) {
      failure = problem.failure;
      // A refusal is a wrong code, a refused Google sign-in, or a session that ended: reading the account tells which.
      if (problem.failure == LoginFailure.denied) {
        busy = false;
        await login.checkAccount();
      }
    } on Exception {
      failure = LoginFailure.uncertain;
    } finally {
      busy = false;
      _changed();
    }
  }

  void _changed() {
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
