import 'login_models.dart';

/// What the server asks before a change of address: the current password, or the Google account that opens this account.
enum AccountEmailProof { password, google }

/// K81: the address of the signed-in account, told to this account only.
class AccountEmail {
  const AccountEmail({required this.email, required this.confirmed, required this.changeable, required this.proof, this.payoutNumberFrom});

  /// Null: an account opened by a Google account that gave no address.
  final String? email;
  final bool confirmed;

  /// False for a member of the team (their rights follow their address) and for an account without an address.
  final bool changeable;
  final AccountEmailProof? proof;

  /// After a change: the moment from which the withdrawal number may be added or changed again. Null: now.
  final DateTime? payoutNumberFrom;

  /// A field this version does not know is ignored: the server may say more later without breaking the phones installed.
  factory AccountEmail.parse(Object? value) {
    if (value is! Map) throw const LoginProblem(LoginFailure.invalidResponse);
    final email = value['email'], confirmed = value['confirmed'], changeable = value['changeable'], proof = value['proof'];
    if ((email != null && (email is! String || email.isEmpty || email.length > 320)) || confirmed is! bool || changeable is! bool ||
        (proof != null && proof is! String) || (email == null && (confirmed || changeable))) {
      throw const LoginProblem(LoginFailure.invalidResponse);
    }
    final asked = AccountEmailProof.values.where((p) => p.name == proof).firstOrNull;
    return AccountEmail(
      email: email as String?,
      confirmed: confirmed,
      // A proof this version cannot give: no button that would fail.
      changeable: changeable && asked != null,
      proof: asked,
      payoutNumberFrom: value['payoutNumberFrom'] == null ? null : utcDate(value['payoutNumberFrom']),
    );
  }
}

/// The addresses people really have here, most common first: what a mistyped domain is compared with.
const _providers = ['gmail.com', 'yahoo.fr', 'yahoo.com', 'hotmail.com', 'hotmail.fr', 'outlook.com', 'outlook.fr', 'icloud.com'];

/// Real domains that look like one above: nothing is proposed for them.
const _real = {'ymail.com', 'mail.com', 'email.com', 'gmx.com', 'gmx.fr', 'mail.fr', 'cloud.com', 'googlemail.com', 'hotmail.it', 'hotmail.es',
    'hotmail.de', 'hotmail.be', 'hotmail.ca', 'yahoo.ca', 'yahoo.it', 'yahoo.es', 'yahoo.de', 'yahoo.be', 'outlook.be', 'outlook.de', 'outlook.es',
    'outlook.it'};

/// The address probably meant when the domain looks mistyped (gmial.com, gmail.con, hotmial.com…), or null. Only a
/// proposal: any address may be kept as typed, and the part before the @ is never touched.
String? suggestedAddress(String typed) {
  final text = typed.trim(), at = text.lastIndexOf('@');
  if (at < 1 || at == text.length - 1 || text.indexOf('@') != at || text.contains(RegExp(r'\s'))) return null;
  final domain = text.substring(at + 1).toLowerCase();
  if (_providers.contains(domain) || _real.contains(domain)) return null;
  String? closest;
  // Gmail exists under one name only: gmail.fr, gmail.cm and « gmail » alone are all gmail.com.
  if (domain == 'gmail' || domain.startsWith('gmail.')) {
    closest = 'gmail.com';
  } else {
    var least = 3;
    for (final provider in _providers) {
      final distance = _typos(domain, provider);
      if (distance >= least) continue;
      // Two mistakes only when there is one on each side of the dot (gmial.con): two in the name is another domain.
      if (distance == 2 && (_typos(_name(domain), _name(provider)) != 1 || _typos(_end(domain), _end(provider)) != 1)) continue;
      least = distance;
      closest = provider;
    }
  }
  return closest == null ? null : '${text.substring(0, at)}@$closest';
}

String _name(String domain) => domain.split('.').first;
String _end(String domain) => domain.contains('.') ? domain.substring(domain.indexOf('.') + 1) : '';

/// Letters missing, added, replaced or swapped with their neighbour between [a] and [b].
int _typos(String a, String b) {
  if ((a.length - b.length).abs() > 2) return 3;
  final rows = List.generate(a.length + 1, (i) => List.generate(b.length + 1, (j) => i == 0 ? j : j == 0 ? i : 0));
  for (var i = 1; i <= a.length; i++) {
    for (var j = 1; j <= b.length; j++) {
      final same = a[i - 1] == b[j - 1] ? 0 : 1;
      var best = rows[i - 1][j - 1] + same;
      if (rows[i - 1][j] + 1 < best) best = rows[i - 1][j] + 1;
      if (rows[i][j - 1] + 1 < best) best = rows[i][j - 1] + 1;
      if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] && rows[i - 2][j - 2] + 1 < best) best = rows[i - 2][j - 2] + 1;
      rows[i][j] = best;
    }
  }
  return rows[a.length][b.length];
}
