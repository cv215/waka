import 'dart:convert';

import 'package:web/web.dart' as web;

import 'login_models.dart';
import 'login_store.dart';

LoginStore platformLoginStore() => BrowserLoginStore();

/// The website (iPhone and browsers): the sign-in stays in this browser, so a client who comes back, or opens Ouimoon
/// from the home screen, goes straight in without signing in again. « Se déconnecter » erases it, and the server ends
/// a session unused for a long time. A sign-in kept by an older version for its tab only is moved here once.
/// A plain http page on the home network has no WebCrypto, so the Android protected store cannot be used here.
class BrowserLoginStore implements LoginStore {
  static const _key = 'waka.identity.v1';

  @override
  Future<LoginSnapshot?> read() async {
    try {
      var raw = web.window.localStorage.getItem(_key);
      final older = web.window.sessionStorage.getItem(_key);
      if (raw == null && older != null) {
        web.window.localStorage.setItem(_key, older);
        raw = older;
      }
      if (older != null) web.window.sessionStorage.removeItem(_key);
      return raw == null ? null : LoginSnapshot.parse(raw);
    } on Exception {
      throw const LoginProblem(LoginFailure.storage);
    }
  }

  @override
  Future<void> write(LoginSnapshot snapshot) async {
    try {
      web.window.localStorage.setItem(_key, jsonEncode(snapshot.toJson()));
    } on Exception {
      throw const LoginProblem(LoginFailure.storage);
    }
  }
}
