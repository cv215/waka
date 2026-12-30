import 'package:flutter/foundation.dart';

import '../../../core/presentation/language_choice.dart';
import '../data/account_email_models.dart';
import '../data/login_client.dart';
import '../data/login_models.dart';
import 'login_flow.dart';

/// K81: the account's own address, confirmed by a code, or changed: the proof that it is really the person, then a code sent
/// to the new address. The code's identifier and the password stay in memory only: after a restart, everything is asked again.
class AccountEmailFlow extends ChangeNotifier {
  AccountEmailFlow(this.login);
  final LoginFlow login;
  AccountEmail? account;

  /// The code waiting to be typed, and the address it was sent to ([newEmail] for a change, the account's own otherwise).
  String? codeId, newEmail;
  LoginFailure? failure;

  /// The server's own word for a refusal (WRONG_PROOF, TEAM_ACCOUNT…), when it gave one.
  String? code;
  Duration? retryAfter;
  String? notice;
  bool busy = false;
  String? _password;
  bool _closed = false;

  AccountEmailGateway? get _gateway => login.gateway is AccountEmailGateway ? login.gateway as AccountEmailGateway : null;
  bool get supported => _gateway != null;

  /// A Google proof works once: only a change asked for with the password can send its code again by itself.
  bool get canResend => newEmail == null || _password != null;

  Future<void> read() => _run((gateway, session, client) async => account = await gateway.accountEmail(session, client));

  Future<void> sendConfirmation() => _run((gateway, session, client) async {
    codeId = await gateway.requestEmailConfirmation(session, client);
    newEmail = null;
  });

  Future<void> requestChange(String email, {String? password, String? idToken}) => _run((gateway, session, client) async {
    final address = email.trim();
    codeId = await gateway.requestEmailChange(session, client, address, password: password, idToken: idToken);
    newEmail = address;
    _password = password;
  });

  Future<void> resend() async {
    final address = newEmail, password = _password;
    if (address == null) return sendConfirmation();
    if (password != null) return requestChange(address, password: password);
  }

  Future<void> confirm(String typed) => _run((gateway, session, client) async {
    final id = codeId, address = newEmail;
    if (id == null) throw const LoginProblem(LoginFailure.invalid);
    if (address == null) {
      await gateway.confirmEmail(session, client, id, typed);
    } else {
      await gateway.confirmEmailChange(session, client, id, typed);
    }
    _forgetCode();
    notice = address == null ? tr('Ton adresse est confirmée.')
        : tr('Ton adresse est changée et confirmée. Utilise-la maintenant pour te connecter.');
    account = await gateway.accountEmail(session, client);
  });

  /// Back from the code: another address, or later.
  void cancelCode() {
    if (busy) return;
    _forgetCode();
    clearFailure();
  }

  void clearFailure() {
    failure = code = retryAfter = notice = null;
    _changed();
  }

  void _forgetCode() => codeId = newEmail = _password = null;

  Future<void> _run(Future<void> Function(AccountEmailGateway gateway, LoginSession session, String client) operation) async {
    final gateway = _gateway, session = login.session, client = login.clientInstance;
    if (busy || _closed) return;
    if (gateway == null || session == null || client == null) {
      failure = LoginFailure.invalid;
      _changed();
      return;
    }
    busy = true;
    failure = code = retryAfter = notice = null;
    _changed();
    try {
      await operation(gateway, session, client);
    } on LoginProblem catch (problem) {
      failure = problem.failure;
      code = problem.code;
      retryAfter = problem.retryAfter;
      // On these routes a 401 is only a session that ended: reading the account leaves the page if so.
      if (problem.failure == LoginFailure.denied) await login.checkAccount();
      // What the page showed is no longer true (confirmed elsewhere, joined the team, a password was set): read it again.
      if (const {'EMAIL_ALREADY_CONFIRMED', 'TEAM_ACCOUNT', 'PROOF_NEEDED', 'NO_EMAIL'}.contains(code)) {
        _forgetCode();
        try {
          account = await gateway.accountEmail(session, client);
        } on LoginProblem {
          // The refusal already said is enough.
        }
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
    _password = null;
    super.dispose();
  }
}
