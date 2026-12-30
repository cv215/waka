import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../application/login_flow.dart';
import '../application/sign_in_methods_flow.dart';
import '../data/login_models.dart';
import '../data/phone_format_client.dart';
import 'account_email_page.dart';
import 'account_fields.dart';
import 'google_button.dart';
import '../../../core/presentation/language_choice.dart';

/// Compte > Moyens de connexion: the e-mail address and the Google account that open this account, and the withdrawal
/// number, set with a code sent to the account's e-mail address (founder, 4 December 2026).
class SignInMethodsPage extends StatefulWidget {
  const SignInMethodsPage({super.key, required this.login, this.flow, this.payoutFirst = false, this.googleButton});
  final LoginFlow login;
  final SignInMethodsFlow? flow;

  /// Opened from a refused withdrawal: the number field is shown at once.
  final bool payoutFirst;

  /// The button that links a Google account; null: Google's own.
  final Widget Function(Future<void> Function(String idToken) onToken, bool enabled)? googleButton;
  @override
  State<SignInMethodsPage> createState() => _SignInMethodsPageState();
}

class _SignInMethodsPageState extends State<SignInMethodsPage> {
  late final SignInMethodsFlow _flow = widget.flow ?? SignInMethodsFlow(widget.login);
  final _phone = TextEditingController(), _code = TextEditingController(), _password = TextEditingController();
  String? _phoneError, _passwordError;
  late bool _editing = widget.payoutFirst;

  /// The last action was the Google link: its refusals read differently from the withdrawal number's.
  bool _viaGoogle = false;

  /// K81: an account that has a password gives it before Google opens; the server checks both together.
  bool _passwordTyped = false;

  @override
  void initState() {
    super.initState();
    _flow.read();
  }

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    _password.dispose();
    if (widget.flow == null) _flow.dispose();
    super.dispose();
  }

  String? get _error => switch (_flow.failure) {
    null => null,
    LoginFailure.conflict => _viaGoogle
        ? tr('Ce compte Google ouvre déjà un autre compte Ouimoon. Connecte-toi avec lui, ou choisis-en un autre.')
        : _flow.methods?.email == false
        ? tr('Ton compte n’a pas encore d’adresse e-mail : le code ne peut pas t’être envoyé.')
        : tr('Ce numéro est déjà utilisé par un autre compte.'),
    LoginFailure.alreadyLinked => _wrongPassword ? tr('Mot de passe incorrect.') : tr('Ce compte a déjà son propre compte Google : il ne peut pas être remplacé ici.'),
    LoginFailure.denied => _viaGoogle ? tr('Google n’a pas confirmé la connexion. Réessaie.') : tr('Code incorrect ou expiré.'),
    LoginFailure.limited => tooManyRequestsText(_flow.retryAfter, tr('Trop d’essais. Réessaie dans 15 minutes.')),
    LoginFailure.emailUnavailable => tr('L’envoi des e-mails n’est pas encore ouvert. Réessaie plus tard.'),
    LoginFailure.unavailable || LoginFailure.paused => tr('Service momentanément indisponible. Réessaie plus tard.'),
    LoginFailure.uncertain => tr('Pas de réponse. Réessaie.'),
    LoginFailure.invalidResponse => tr('Réponse illisible. Réessaie.'),
    LoginFailure.invalid || LoginFailure.passwordRefused => tr('Vérifie ce que tu as saisi.'),
    LoginFailure.storage => tr('Stockage du téléphone indisponible. Réessaie.'),
  };

  Future<void> _sendPhone() async {
    final full = '+237${_phone.text.trim()}';
    if (!isValidCameroonMobilePhoneFormat(full)) {
      setState(() => _phoneError = tr('Un numéro mobile à 9 chiffres, commençant par 6.'));
      return;
    }
    setState(() {
      _phoneError = null;
      _viaGoogle = false;
    });
    FocusScope.of(context).unfocus();
    await _flow.requestPayoutCode(full);
    _code.clear();
  }

  Future<void> _confirm(String code) async {
    if (code.length != 6 || _flow.busy) return;
    await _flow.confirmPayoutCode(code);
    if (!mounted) return;
    if (_flow.failure != null) {
      _code.clear();
    } else if (_flow.payoutCodeId == null) {
      _code.clear();
      _phone.clear();
      setState(() => _editing = false);
    }
  }

  bool get _wrongPassword => _flow.code == 'WRONG_PROOF';

  Future<void> _linkGoogle(String idToken) async {
    setState(() => _viaGoogle = true);
    await _flow.linkGoogle(idToken, password: _flow.methods?.password == true ? _password.text : null);
    // After another refusal the password stays: another Google account can be chosen at once.
    if (mounted && (_flow.failure == null || _wrongPassword)) _forgetPassword();
  }

  void _forgetPassword() => setState(() {
    _password.clear();
    _passwordTyped = false;
  });

  void _passwordDone() {
    final typed = _password.text.isNotEmpty;
    setState(() {
      _passwordError = typed ? null : tr('Saisis ton mot de passe.');
      _passwordTyped = typed;
    });
    if (typed) FocusScope.of(context).unfocus();
    _flow.clearFailure();
  }

  /// The password first when the account has one, then Google; a refusal is read where the person just acted.
  List<Widget> _google(SignInMethods methods) => [
    const SizedBox(height: 8),
    Text(tr('Tu pourras ensuite ouvrir ce compte avec Google, sans mot de passe.')),
    const SizedBox(height: 12),
    if (methods.password && !_passwordTyped) ...[
      Text(tr('Pour prouver que c’est toi, saisis d’abord le mot de passe de ce compte.')),
      const SizedBox(height: 12),
      PasswordField(controller: _password, label: tr('Ton mot de passe actuel'), hidden: true, readOnly: _flow.busy,
          errorText: _passwordError ?? (_wrongPassword ? _error : null), onSubmitted: (_) => _passwordDone()),
      const SizedBox(height: 12),
      FilledButton(onPressed: _flow.busy ? null : _passwordDone, child: Text(tr('Continuer'))),
    ] else ...[
      if (methods.password) ...[Text(tr('Choisis maintenant le compte Google à associer.')), const SizedBox(height: 12)],
      widget.googleButton?.call(_linkGoogle, !_flow.busy)
          ?? GoogleContinueButton(wording: GoogleWording.link, enabled: !_flow.busy, onToken: _linkGoogle),
      if (methods.password)
        TextButton(onPressed: _flow.busy ? null : () { _forgetPassword(); _flow.clearFailure(); }, child: Text(tr('Annuler'))),
    ],
    if (_viaGoogle && _error != null && !_wrongPassword) _refusal(_error!),
  ];

  Widget _refusal(String text) => Padding(padding: const EdgeInsets.only(top: 16),
      child: Semantics(liveRegion: true, child: Text(text, style: TextStyle(color: Theme.of(context).colorScheme.error))));

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _flow,
    builder: (context, _) {
      final theme = Theme.of(context);
      final methods = _flow.methods;
      final linking = methods != null && !methods.google && methods.googleAvailable && (widget.googleButton != null || googleSignInConfigured);
      return Scaffold(
        appBar: AppBar(title: Text(tr('Moyens de connexion'))),
        body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [
          if (_flow.busy) const Padding(padding: EdgeInsets.only(bottom: 12), child: LinearProgressIndicator()),
          if (methods == null && !_flow.busy)
            OutlinedButton(onPressed: _flow.read, child: Text(tr('Relire mes moyens de connexion'))),
          if (methods != null) ...[
            Text(tr('Pour te connecter'), style: theme.textTheme.titleMedium),
            _line(Icons.alternate_email, tr('Adresse e-mail'),
                !methods.email ? tr('Pas encore ajoutée') : methods.password ? tr('Avec mot de passe') : tr('Sans mot de passe')),
            if (_flow.account?.email != null) _ownAddress(_flow.account!.email!, confirmed: _flow.account!.confirmed),
            if (methods.email && !methods.password)
              Text(tr('Pour te connecter aussi avec ton adresse, choisis un mot de passe : « Mot de passe oublié ? » sur l’écran de connexion t’envoie un code.')),
            _line(Icons.account_circle_outlined, tr('Compte Google'), methods.google ? tr('Associé') : tr('Non associé')),
            if (linking) ..._google(methods),
            if (_flow.payoutSupported) ...[
              const Divider(height: 32),
              Text(tr('Numéro de retrait'), style: theme.textTheme.titleMedium),
              _line(Icons.phone_android_outlined, 'Mobile Money', methods.phone ? tr('Enregistré') : tr('Pas encore ajouté')),
              Text(methods.phone
                  ? tr('Tes retraits partent vers ce numéro. Pour le changer, un code est envoyé à ton adresse e-mail.')
                  : tr('Ajoute le numéro qui recevra tes retraits. Un code est envoyé à ton adresse e-mail pour le confirmer.')),
              const SizedBox(height: 16),
              // K81: after a change of address the server refuses it for two days; the reason and the date come first.
              if (_flow.account?.payoutNumberFrom != null) Text(payoutWaitText(_flow.account!.payoutNumberFrom!)) else ..._payout(methods),
            ],
          ],
          // During the code step the refusal is shown under the code itself.
          if (_error != null && _flow.payoutCodeId == null && !(_viaGoogle && linking)) _refusal(_error!),
          if (_flow.notice != null)
            Padding(padding: const EdgeInsets.only(top: 16), child: Semantics(liveRegion: true, child: Text(_flow.notice!))),
        ]),
      );
    },
  );

  List<Widget> _payout(SignInMethods methods) {
    if (_flow.payoutCodeId != null) {
      return [
        Text(tr('Entre le code envoyé à ton adresse e-mail pour le {payoutPhone}.', {'payoutPhone': _flow.payoutPhone})),
        const SizedBox(height: 12),
        CodeField(controller: _code, readOnly: _flow.busy, onChanged: _confirm, errorText: _error),
        ResendCodeButton(codeKey: _flow.payoutCodeId, onResend: _flow.busy ? null : () { _code.clear(); _flow.resendPayoutCode(); }),
        TextButton(
          onPressed: _flow.busy ? null : () { _code.clear(); _flow.restartPayout(); },
          child: Text(tr('Changer de numéro')),
        ),
      ];
    }
    if (!_editing) {
      return [
        methods.phone
            ? OutlinedButton(onPressed: _flow.busy ? null : () => setState(() => _editing = true),
                child: Text(tr('Changer de numéro')))
            : FilledButton(onPressed: _flow.busy ? null : () => setState(() => _editing = true),
                child: Text(tr('Ajouter mon numéro de retrait'))),
      ];
    }
    return [
      TextField(
        controller: _phone,
        autofocus: true,
        readOnly: _flow.busy,
        keyboardType: TextInputType.phone,
        autofillHints: const [AutofillHints.telephoneNumberNational],
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(9)],
        onSubmitted: (_) => _sendPhone(),
        decoration: InputDecoration(labelText: tr('Numéro Mobile Money'), prefixText: '+237  ', hintText: tr('6XX XX XX XX'),
            errorText: _phoneError),
      ),
      const SizedBox(height: 12),
      FilledButton(onPressed: _flow.busy ? null : _sendPhone, child: BusyLabel(tr('Recevoir un code par e-mail'), busy: _flow.busy)),
      TextButton(
        onPressed: _flow.busy ? null : () => setState(() { _editing = false; _phoneError = null; _flow.restartPayout(); }),
        child: Text(tr('Annuler')),
      ),
    ];
  }

  Widget _ownAddress(String address, {required bool confirmed}) => ListTile(
    contentPadding: const EdgeInsetsDirectional.only(start: 40), // under the words of the line above, not under its sign
    title: Text(address),
    subtitle: EmailState(confirmed: confirmed),
    trailing: const Icon(Icons.chevron_right),
    onTap: _flow.busy ? null : () => Navigator.of(context)
        .push<void>(MaterialPageRoute<void>(builder: (_) => AccountEmailPage(login: widget.login)))
        .then((_) { if (mounted) _flow.read(); }),
  );

  Widget _line(IconData icon, String label, String state) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon),
    title: Text(label),
    trailing: Text(state, style: Theme.of(context).textTheme.bodyMedium),
  );
}
