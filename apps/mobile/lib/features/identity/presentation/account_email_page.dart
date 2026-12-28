import 'package:flutter/material.dart';

import '../../../core/presentation/language_choice.dart';
import '../../drivers/presentation/authorization_withdrawn.dart' show supportAddress;
import '../../incidents/presentation/incident_forms.dart' show doualaDayAndHour;
import '../application/account_email_flow.dart';
import '../application/login_flow.dart';
import '../data/account_email_models.dart';
import '../data/login_models.dart';
import 'account_fields.dart';
import 'address_help.dart';
import 'google_button.dart';

/// What the page does as soon as it opens, when a button of Compte already said it.
enum AccountEmailStart { nothing, confirm, change }

/// Compte > Adresse e-mail (K81): the account's address in clear, confirmed or not, confirmed by a code, or changed.
class AccountEmailPage extends StatefulWidget {
  const AccountEmailPage({super.key, required this.login, this.start = AccountEmailStart.nothing, this.googleButton});
  final LoginFlow login;
  final AccountEmailStart start;

  /// The button that gives Google's proof; null: Google's own.
  final Widget Function(Future<void> Function(String idToken) onToken, bool enabled)? googleButton;
  @override
  State<AccountEmailPage> createState() => _AccountEmailPageState();
}

class _AccountEmailPageState extends State<AccountEmailPage> {
  late final AccountEmailFlow _flow = AccountEmailFlow(widget.login);
  final _email = TextEditingController(), _password = TextEditingController(), _code = TextEditingController();
  late bool _changing = widget.start == AccountEmailStart.change;
  String? _emailError, _passwordError;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    await _flow.read();
    final account = _flow.account;
    if (!mounted || widget.start != AccountEmailStart.confirm || account?.email == null || account!.confirmed) return;
    await _flow.sendConfirmation();
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _code.dispose();
    _flow.dispose();
    super.dispose();
  }

  String? get _error => switch (_flow.code) {
    'WRONG_CODE' => tr('Code incorrect ou expiré.'),
    'WRONG_PROOF' => _flow.account?.proof == AccountEmailProof.google
        ? tr('Google n’a pas confirmé que c’est toi. Choisis le compte Google qui ouvre ce compte Ouimoon.')
        : tr('Mot de passe incorrect.'),
    'PROOF_NEEDED' => tr('La façon de prouver que c’est toi a changé. Recommence.'),
    'EMAIL_UNCHANGED' => tr('C’est déjà l’adresse de ton compte.'),
    'EMAIL_ALREADY_CONFIRMED' => tr('Ton adresse est déjà confirmée.'),
    'EMAIL_ALREADY_USED' => tr('Cette adresse ne peut pas être utilisée. Choisis-en une autre.'),
    'TEAM_ACCOUNT' => _teamText,
    'NO_EMAIL' => tr('Ton compte n’a pas encore d’adresse e-mail.'),
    _ => switch (_flow.failure) {
      null => null,
      LoginFailure.limited => tooManyRequestsText(_flow.retryAfter, tr('Trop d’essais. Réessaie dans 15 minutes.')),
      LoginFailure.emailUnavailable => tr('L’envoi des e-mails n’est pas encore ouvert. Réessaie plus tard.'),
      LoginFailure.unavailable || LoginFailure.paused => tr('Service momentanément indisponible. Réessaie plus tard.'),
      LoginFailure.uncertain => tr('Pas de réponse. Réessaie.'),
      LoginFailure.invalid => tr('Vérifie ce que tu as saisi.'),
      _ => tr('Réponse illisible. Réessaie.'),
    },
  };

  static String get _teamText => tr('Ce compte fait partie de l’équipe Ouimoon, ou y est invité : ses droits suivent son adresse, qui ne se change pas ici.');

  Future<void> _requestChange({String? idToken}) async {
    if (_flow.busy) return;
    final address = isEmailAddress(_email.text), password = idToken != null || _password.text.isNotEmpty;
    setState(() {
      _emailError = address ? null : tr('Vérifie ton adresse e-mail, par exemple paul.etoa@gmail.com.');
      _passwordError = password ? null : tr('Saisis ton mot de passe.');
    });
    if (!address || !password) return;
    FocusScope.of(context).unfocus();
    final chosen = await chooseAddress(context, _email.text);
    if (chosen == null || !mounted) return;
    useAddress(_email, chosen);
    await _flow.requestChange(chosen, password: idToken == null ? _password.text : null, idToken: idToken);
    if (!mounted) return;
    _code.clear();
    if (_flow.codeId != null || _flow.code == 'WRONG_PROOF') _password.clear();
  }

  Future<void> _confirm(String typed) async {
    if (typed.length != 6 || _flow.busy) return;
    await _flow.confirm(typed);
    if (!mounted) return;
    _code.clear();
    if (_flow.failure == null) {
      _email.clear();
      setState(() => _changing = false);
    }
  }

  void _startChange() {
    _flow.clearFailure();
    setState(() {
      _changing = true;
      _emailError = _passwordError = null;
    });
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: _flow, builder: (context, _) {
    final account = _flow.account;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Adresse e-mail'))),
      body: SafeArea(child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [
        if (_flow.busy) const Padding(padding: EdgeInsets.only(bottom: 12), child: LinearProgressIndicator()),
        // What has just succeeded is read first.
        if (_flow.notice != null)
          Padding(padding: const EdgeInsets.only(bottom: 16), child: Semantics(liveRegion: true, child: Text(_flow.notice!))),
        if (account == null && !_flow.busy) OutlinedButton(onPressed: _flow.read, child: Text(tr('Réessayer'))),
        if (_flow.codeId != null) ..._codeStep(account)
        else if (account != null && _changing && account.changeable) ..._changeStep(account)
        else if (account != null) ..._view(account),
        // During the code step the refusal is under the code itself.
        if (_error != null && _flow.codeId == null)
          Padding(padding: const EdgeInsets.only(top: 16),
              child: Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)))),
      ])),
    );
  });

  List<Widget> _view(AccountEmail account) {
    final theme = Theme.of(context);
    if (account.email == null) return [Text(tr('Ton compte n’a pas encore d’adresse e-mail.'))];
    return [
      Text(account.email!, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      EmailState(confirmed: account.confirmed),
      const SizedBox(height: 12),
      Text(account.confirmed
          ? tr('C’est l’adresse où tu reçois tes codes : mot de passe oublié, numéro de retrait.')
          : tr('Vérifie qu’elle est bien écrite. Si elle est fausse, tu ne pourras ni retrouver ton mot de passe ni enregistrer un numéro de retrait.')),
      const SizedBox(height: 20),
      if (!account.confirmed) ...[
        FilledButton(onPressed: _flow.busy ? null : () { _code.clear(); _flow.sendConfirmation(); }, child: Text(tr('Confirmer mon adresse par un code'))),
        const SizedBox(height: 12),
      ],
      if (account.changeable)
        OutlinedButton(onPressed: _flow.busy ? null : _startChange, child: Text(tr('Changer d’adresse')))
      else if (account.proof != null)
        Text(_teamText),
      if (account.payoutNumberFrom != null) ...[const SizedBox(height: 16), Text(payoutWaitText(account.payoutNumberFrom!))],
    ];
  }

  List<Widget> _changeStep(AccountEmail account) {
    final google = account.proof == AccountEmailProof.google;
    return [
      Text(tr('Adresse actuelle : {address}', {'address': account.email})),
      const SizedBox(height: 16),
      AutofillGroup(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        EmailField(controller: _email, autofocus: true, readOnly: _flow.busy, errorText: _emailError, label: tr('Nouvelle adresse e-mail')),
        AddressSuggestion(controller: _email, enabled: !_flow.busy, gap: google ? 0 : 16),
        if (!google)
          PasswordField(controller: _password, label: tr('Ton mot de passe actuel'), hidden: true, readOnly: _flow.busy, errorText: _passwordError,
              onSubmitted: (_) => _requestChange()),
      ])),
      const SizedBox(height: 16),
      Text(tr('Un code sera envoyé à la nouvelle adresse. Une fois changée, tes autres appareils seront déconnectés et, pour protéger ton argent, ton numéro de retrait ne pourra pas être ajouté ou changé pendant 48 heures.')),
      if (account.confirmed) ...[const SizedBox(height: 8), Text(tr('Ton adresse actuelle sera prévenue du changement.'))],
      const SizedBox(height: 16),
      if (google) ...[
        Text(tr('Pour prouver que c’est toi, choisis le compte Google qui ouvre ce compte Ouimoon.')),
        const SizedBox(height: 12),
        if (widget.googleButton != null)
          widget.googleButton!((token) => _requestChange(idToken: token), !_flow.busy)
        else if (googleSignInConfigured)
          GoogleContinueButton(enabled: !_flow.busy, onToken: (token) => _requestChange(idToken: token))
        else
          Text(tr('Google n’est pas disponible ici. Écris-nous à {address}.', {'address': supportAddress})),
      ] else
        FilledButton(onPressed: _flow.busy ? null : _requestChange, child: BusyLabel(tr('Recevoir un code'), busy: _flow.busy)),
      TextButton(onPressed: _flow.busy ? null : () { _password.clear(); _flow.clearFailure(); setState(() => _changing = false); },
          child: Text(tr('Annuler'))),
    ];
  }

  List<Widget> _codeStep(AccountEmail? account) => [
    Text(tr('Entre le code envoyé à {address}', {'address': _flow.newEmail ?? account?.email}), style: Theme.of(context).textTheme.titleMedium),
    const SizedBox(height: 8),
    Text(tr('Il est valable 15 minutes. Pense à regarder dans les courriers indésirables.')),
    // The server says the same for every address: the page tells what an e-mail without a code means.
    if (_flow.newEmail != null) ...[const SizedBox(height: 8), Text(tr('Si l’e-mail reçu dit que l’adresse n’est pas disponible, choisis-en une autre.'))],
    const SizedBox(height: 16),
    CodeField(controller: _code, readOnly: _flow.busy, onChanged: _confirm, errorText: _error),
    if (_flow.canResend) ResendCodeButton(codeKey: _flow.codeId, onResend: _flow.busy ? null : () { _code.clear(); _flow.resend(); }),
    TextButton(onPressed: _flow.busy ? null : () { _code.clear(); _flow.cancelCode(); },
        child: Text(_flow.newEmail == null ? tr('Plus tard') : tr('Corriger l’adresse ou demander un autre code'))),
  ];
}

/// Why the withdrawal number waits after a change of address, and until when.
String payoutWaitText(DateTime from) => tr(
    'Ton adresse vient de changer. Pour protéger ton argent, ton numéro de retrait pourra être ajouté ou changé à partir du {when} (heure du Cameroun). Si tu en as déjà un, tes retraits vers lui continuent.',
    {'when': doualaDayAndHour(from)});

/// « Confirmée » or « Non confirmée », said by the words and the icon, not by the colour alone.
class EmailState extends StatelessWidget {
  const EmailState({super.key, required this.confirmed, this.words});
  final bool confirmed;

  /// Said instead, where nothing around tells what is confirmed.
  final String? words;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = confirmed ? theme.colorScheme.onSurface : theme.colorScheme.error;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(confirmed ? Icons.verified_outlined : Icons.error_outline, size: 20, color: color),
      const SizedBox(width: 6),
      Flexible(child: Text(words ?? (confirmed ? tr('Confirmée') : tr('Non confirmée')),
          style: theme.textTheme.bodyMedium?.copyWith(color: color, fontWeight: FontWeight.w600))),
    ]);
  }
}

/// In Compte, while the address is not confirmed: said clearly with its two ways out, and nothing is blocked.
class UnconfirmedEmailNotice extends StatelessWidget {
  const UnconfirmedEmailNotice({super.key, required this.account, required this.onOpen});
  final AccountEmail account;
  final void Function(AccountEmailStart start) onOpen;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(margin: const EdgeInsets.only(bottom: 12), child: Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 10), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        EmailState(confirmed: false, words: tr('Adresse e-mail non confirmée')),
        const SizedBox(height: 6),
        Text(account.email!, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text(tr('Est-ce bien ton adresse ? Si elle est fausse, tu ne pourras pas retrouver ton mot de passe.'), style: theme.textTheme.bodyMedium),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 4, children: [
          FilledButton(onPressed: () => onOpen(AccountEmailStart.confirm), child: Text(tr('Confirmer par un code'))),
          if (account.changeable)
            TextButton(style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)),
                onPressed: () => onOpen(AccountEmailStart.change), child: Text(tr('Changer d’adresse'))),
        ]),
      ],
    )));
  }
}
