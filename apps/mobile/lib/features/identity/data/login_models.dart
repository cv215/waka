import 'dart:convert';
import 'dart:math';

import 'phone_format_client.dart';
import '../../../core/presentation/language_choice.dart';

enum LoginFailure {
  invalid,
  denied,
  conflict,
  limited,
  unavailable,
  uncertain,
  invalidResponse,
  storage,
  /// Linking (Google sign-in): this account already has its own Google account.
  alreadyLinked,
  /// 422 on an e-mail route: the password is refused (too short, too simple, the address itself, very common).
  passwordRefused,
  /// 503 on a route that sends a code by e-mail: the e-mail service is not open yet.
  emailUnavailable,
  /// Founder, 21 December 2026: the new accounts are on hold; signing in still works.
  paused,
}

class LoginProblem implements Exception {
  const LoginProblem(this.failure, {this.retryAfter, this.code});
  final LoginFailure failure;
  /// A 429 with a Retry-After header: how long the server asks to wait (null without the header).
  final Duration? retryAfter;
  /// The server's own code of a 422 or a 403 when it could be read (the price preview tells its refusals apart, a 403 a
  /// suspended account); null otherwise.
  final String? code;
  @override
  String toString() => 'LoginProblem(${failure.name})';
}

/// The Retry-After header of a 429, read in seconds only (the form Ouimoon's server sends; an HTTP date is not read).
/// Null when absent, unreadable or beyond a week: the screen then keeps its usual words.
Duration? parseRetryAfter(String? value) {
  if (value == null || !RegExp(r'^[0-9]{1,7}$').hasMatch(value.trim())) return null;
  final seconds = int.parse(value.trim());
  return seconds > 7 * 24 * 3600 ? null : Duration(seconds: seconds);
}

/// « Trop de demandes. Réessaie dans N minutes. », the wait rounded up (never sooner than the server allows), at least
/// one minute; hours beyond one hour. Without a wait from the server, [fallback] (the screen's usual words).
String tooManyRequestsText(Duration? retryAfter, String fallback) {
  if (retryAfter == null) return fallback;
  final minutes = max(1, (retryAfter.inSeconds / 60).ceil());
  if (minutes <= 60) {
    return minutes == 1 ? tr('Trop de demandes. Réessaie dans une minute.') : tr('Trop de demandes. Réessaie dans {minutes} minutes.', {'minutes': minutes});
  }
  final hours = (minutes / 60).ceil();
  return tr('Trop de demandes. Réessaie dans {hours} heures.', {'hours': hours});
}

bool isLoginUuid(Object? value) =>
    value is String &&
    RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
        .hasMatch(value) &&
    value.length == 36;

String randomLoginId() {
  final random = Random.secure();
  return _uuid(List.generate(16, (_) => random.nextInt(256)));
}

String _uuid(List<int> bytes) {
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

String normalizeLoginPhone(String input) {
  if (!isValidCameroonMobilePhoneFormat(input)) {
    throw const LoginProblem(LoginFailure.invalid);
  }
  final compact = input.replaceAll(RegExp(r'[ \u00a0\u202f\-()]'), '');
  return compact.startsWith('+237')
      ? compact
      : compact.startsWith('00237')
      ? '+237${compact.substring(5)}'
      : '+237$compact';
}

Map<String, dynamic> exactObject(Object? value, Set<String> fields) {
  if (value is! Map<String, dynamic> ||
      value.length != fields.length ||
      !value.keys.every(fields.contains)) {
    throw const LoginProblem(LoginFailure.invalidResponse);
  }
  return value;
}

DateTime utcDate(Object? value) {
  if (value is! String ||
      !value.endsWith('Z') ||
      !RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,9})?Z$')
          .hasMatch(value)) {
    throw const LoginProblem(LoginFailure.invalidResponse);
  }
  try {
    final parsed = DateTime.parse(value).toUtc();
    // DateTime.parse normalizes impossible dates (for example 31 February).
    if (parsed.toIso8601String().substring(0, 19) != value.substring(0, 19)) {
      throw const FormatException();
    }
    return parsed;
  } on FormatException {
    throw const LoginProblem(LoginFailure.invalidResponse);
  }
}

/// How an account opens (founder, 4 December 2026): its e-mail address with a password, its Google account, or both.
/// [phone] is the withdrawal number (Mobile Money payouts), no longer a way in. [googleAvailable] is false while Google
/// sign-in is not configured on the server.
class SignInMethods {
  const SignInMethods({required this.phone, required this.google, required this.googleAvailable, required this.email,
      required this.password});
  final bool phone, google, googleAvailable, email, password;
  factory SignInMethods.parse(Object? value) {
    final map = exactObject(value, {'phone', 'google', 'googleAvailable', 'email', 'password'});
    final values = [map['phone'], map['google'], map['googleAvailable'], map['email'], map['password']];
    if (values.any((v) => v is! bool) || (map['password'] == true && map['email'] != true)) {
      throw const LoginProblem(LoginFailure.invalidResponse);
    }
    return SignInMethods(phone: map['phone'] as bool, google: map['google'] as bool,
        googleAvailable: map['googleAvailable'] as bool, email: map['email'] as bool, password: map['password'] as bool);
  }
}

/// An e-mail address as typed, trimmed. Only its shape is checked here; the server decides the rest.
bool isEmailAddress(String value) {
  final text = value.trim();
  return text.length >= 6 && text.length <= 254 && RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$').hasMatch(text);
}

/// The server's password rules that the phone can check before sending: 10 to 128 characters, at least 4 different
/// ones, not the address itself. Very common passwords are refused by the server only (422).
bool isAcceptablePassword(String password, {String? email}) =>
    password.runes.length >= 10 && // counted as the server does
    password.runes.length <= 128 &&
    password.split('').toSet().length >= 4 &&
    (email == null || password.toLowerCase() != email.trim().toLowerCase());

/// The 6 digits of a code sent by e-mail.
bool isEmailCode(String value) => RegExp(r'^[0-9]{6}$').hasMatch(value);

/// The single identifier of a started sign-up, reset or withdrawal-number code (`{signupId}`, `{resetId}`, `{codeId}`).
String parseStartedId(Object? value, String field) {
  final map = exactObject(value, {field});
  if (!isLoginUuid(map[field])) throw const LoginProblem(LoginFailure.invalidResponse);
  return map[field] as String;
}

/// A Google ID token as Google gives it: three base64url parts. Its content is checked by the server only.
bool isGoogleIdToken(Object? value) =>
    value is String && value.length <= 4096 && RegExp(r'^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$').hasMatch(value);

class LoginSession {
  const LoginSession(
    this.id,
    this.accountId,
    this.token,
    this.absoluteExpiresAt,
    this.idleExpiresAt,
  );
  final String id, accountId, token;
  final DateTime absoluteExpiresAt, idleExpiresAt;
  factory LoginSession.parse(Object? value) {
    final map = exactObject(value, {
      'sessionId',
      'accountId',
      'tokenType',
      'token',
      'absoluteExpiresAt',
      'idleExpiresAt',
    });
    if (!isLoginUuid(map['sessionId']) ||
        !isLoginUuid(map['accountId']) ||
        map['tokenType'] != 'Bearer' ||
        map['token'] is! String) {
      throw const LoginProblem(LoginFailure.invalidResponse);
    }
    final token = map['token'] as String;
    if (token.length != 43 || !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(token)) {
      throw const LoginProblem(LoginFailure.invalidResponse);
    }
    try {
      if (base64Url.encode(base64Url.decode('$token=')).replaceAll('=', '') !=
          token) {
        throw const FormatException();
      }
    } on FormatException {
      throw const LoginProblem(LoginFailure.invalidResponse);
    }
    final absolute = utcDate(map['absoluteExpiresAt']),
        idle = utcDate(map['idleExpiresAt']);
    if (idle.isAfter(absolute)) {
      throw const LoginProblem(LoginFailure.invalidResponse);
    }
    return LoginSession(
      map['sessionId'] as String,
      map['accountId'] as String,
      token,
      absolute,
      idle,
    );
  }
  Map<String, Object> toJson() => {
    'sessionId': id,
    'accountId': accountId,
    'tokenType': 'Bearer',
    'token': token,
    'absoluteExpiresAt': absoluteExpiresAt.toIso8601String(),
    'idleExpiresAt': idleExpiresAt.toIso8601String(),
  };
  @override
  String toString() => 'LoginSession[REDACTED]';
}

/// The only account projection currently supported; it grants no driver rights.
/// It is deliberately never persisted as proof of a current authorization.
class LoginAccount {
  const LoginAccount._(
    this.accountId,
    this.sessionId,
    this.absoluteExpiresAt,
    this.idleExpiresAt,
    this.serverTime,
    this.examiner,
  );

  final String accountId, sessionId;
  final DateTime absoluteExpiresAt, idleExpiresAt, serverTime;
  /// The account of Google Play's examiner (founder, 25 December 2026): the server then sends `true`, and nothing at all
  /// for everybody else.
  final bool examiner;

  factory LoginAccount.parse(Object? value, LoginSession sent) {
    final map = exactObject(value, {
      'accountId',
      'sessionId',
      'absoluteExpiresAt',
      'idleExpiresAt',
      'accountState',
      'roles',
      'serverTime',
      if (value is Map && value.containsKey('examiner')) 'examiner',
    });
    final roles = map['roles'];
    if (map['accountId'] != sent.accountId ||
        map['sessionId'] != sent.id ||
        map['accountState'] != 'ACTIVE' ||
        roles is! List ||
        roles.length != 1 ||
        roles.single != 'CLIENT' ||
        (map.containsKey('examiner') && map['examiner'] != true)) {
      throw const LoginProblem(LoginFailure.invalidResponse);
    }
    final absolute = utcDate(map['absoluteExpiresAt']);
    final idle = utcDate(map['idleExpiresAt']);
    final serverTime = utcDate(map['serverTime']);
    if (absolute != sent.absoluteExpiresAt ||
        !serverTime.isBefore(absolute) ||
        !serverTime.isBefore(idle) ||
        idle.isAfter(absolute)) {
      throw const LoginProblem(LoginFailure.invalidResponse);
    }
    return LoginAccount._(sent.accountId, sent.id, absolute, idle, serverTime, map['examiner'] == true);
  }

  LoginSession refresh(LoginSession sent) {
    if (accountId != sent.accountId ||
        sessionId != sent.id ||
        absoluteExpiresAt != sent.absoluteExpiresAt) {
      throw const LoginProblem(LoginFailure.invalidResponse);
    }
    return LoginSession(
      sent.id,
      sent.accountId,
      sent.token,
      absoluteExpiresAt,
      idleExpiresAt,
    );
  }

  @override
  String toString() => 'LoginAccount[REDACTED]';
}
