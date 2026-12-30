import 'package:flutter/foundation.dart';

import '../data/account_email_models.dart';
import '../data/login_client.dart';
import '../data/login_models.dart';
import 'login_flow.dart';
import '../../../core/presentation/language_choice.dart';

/// The ways into the signed-in account (e-mail address, Google) and its withdrawal number (founder, 4 December 2026).
/// The withdrawal number is confirmed by a code sent to the account's e-mail address, never by SMS.
class SignInMethodsFlow extends ChangeNotifier {
  SignInMethodsFlow(this.login);
  final LoginFlow login;
  SignInMethods? methods;

  /// K81: the account's address, when the server tells it. Null otherwise: the page stays as it was.
  AccountEmail? account;

  /// The number being set and its code. Kept in memory only: after a restart, a new code is asked.
  String? payoutPhone, payoutCodeId;
  LoginFailure? failure;
  /// The server's own word for a refusal: WRONG_PROOF, the password given to link Google is wrong.
  String? code;
  /// With [LoginFailure.limited]: the wait the server asked for (Retry-After), when it said one.
  Duration? retryAfter;
  String? notice;
  bool busy = false;
  bool _closed = false;

  GoogleSignInGateway? get _gateway => login.gateway is GoogleSignInGateway ? login.gateway as GoogleSignInGateway : null;
  PayoutNumberGateway? get _payout => login.gateway is PayoutNumberGateway ? login.gateway as PayoutNumberGateway : null;
  bool get supported => _gateway != null;
  bool get payoutSupported => _payout != null;

  Future<void> read() => _run((session, client) async {
    methods = await _gateway!.signInMethods(session, client);
    final gateway = login.gateway;
    if (gateway is! AccountEmailGateway) return;
    try {
      account = await (gateway as AccountEmailGateway).accountEmail(session, client);
    } on LoginProblem {
      // An older server, or no answer: the page keeps its usual lines.
    }
  });

  /// [password]: the account's own, when it has one. Google opens the account from then on: an open session is not enough.
  Future<void> linkGoogle(String idToken, {String? password}) => _run((session, client) async {
    await _gateway!.linkGoogle(session, client, idToken, password: password);
    notice = tr('Ton compte Google est associé : il ouvre maintenant ce compte Ouimoon.');
    methods = await _gateway!.signInMethods(session, client);
  });

  /// Sends a code to the account's e-mail address for this number.
  Future<void> requestPayoutCode(String phone) => _run((session, client) async {
    if (_payout == null) throw const LoginProblem(LoginFailure.invalid);
    final normalized = normalizeLoginPhone(phone);
    payoutCodeId = null;
    payoutCodeId = await _payout!.requestPayoutNumberCode(session, client, normalized);
    payoutPhone = normalized;
  });

  /// A new code for the same number.
  Future<void> resendPayoutCode() => _run((session, client) async {
    final phone = payoutPhone;
    if (_payout == null || phone == null) throw const LoginProblem(LoginFailure.invalid);
    payoutCodeId = await _payout!.requestPayoutNumberCode(session, client, phone);
  });

  Future<void> confirmPayoutCode(String code) => _run((session, client) async {
    final id = payoutCodeId;
    if (_payout == null || id == null || !isEmailCode(code)) throw const LoginProblem(LoginFailure.invalid);
    await _payout!.confirmPayoutNumber(session, client, id, code);
    payoutCodeId = null;
    payoutPhone = null;
    notice = tr('Tes retraits iront à ce numéro.');
    if (supported) methods = await _gateway!.signInMethods(session, client);
  });

  /// Another number: the code waiting is forgotten.
  void restartPayout() {
    if (busy) return;
    payoutCodeId = null;
    payoutPhone = null;
    failure = null;
    _changed();
  }

  void clearFailure() {
    if (busy) return;
    failure = null;
    code = null;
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
    code = null;
    retryAfter = null;
    notice = null;
    _changed();
    try {
      await operation(session, client);
    } on LoginProblem catch (problem) {
      failure = problem.failure;
      code = problem.code;
      retryAfter = problem.retryAfter;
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
