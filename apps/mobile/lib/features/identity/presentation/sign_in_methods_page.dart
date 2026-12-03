import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../application/login_flow.dart';
import '../application/sign_in_methods_flow.dart';
import '../data/login_models.dart';
import '../data/phone_format_client.dart';
import 'google_button.dart';

/// Compte > Moyens de connexion: the number and the Google account that open this account, and adding the missing one.
class SignInMethodsPage extends StatefulWidget {
  const SignInMethodsPage({super.key, required this.login, this.flow});
  final LoginFlow login;
  final SignInMethodsFlow? flow;
  @override
  State<SignInMethodsPage> createState() => _SignInMethodsPageState();
}

class _SignInMethodsPageState extends State<SignInMethodsPage> {
  late final SignInMethodsFlow _flow = widget.flow ?? SignInMethodsFlow(widget.login);
  final _phone = TextEditingController(), _code = TextEditingController();
  String? _phoneError;

  @override
  void initState() {
    super.initState();
    _flow.read();
  }

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    if (widget.flow == null) _flow.dispose();
    super.dispose();
  }

  String? get _error => switch (_flow.failure) {
    LoginFailure.conflict => 'Ce numéro ou ce compte Google ouvre déjà un autre compte Ouimoon. Connecte-toi avec lui, ou choisis-en un autre.',
    LoginFailure.alreadyLinked => 'Ce compte a déjà son propre numéro ou son propre compte Google : il ne peut pas être remplacé ici.',
    LoginFailure.denied => 'Code incorrect ou expiré, ou connexion Google refusée. Réessaie.',
    LoginFailure.limited => 'Trop d’essais. Patiente un peu avant de réessayer.',
    LoginFailure.unavailable => 'Service momentanément indisponible. Réessaie plus tard.',
    LoginFailure.uncertain => 'Pas de réponse. Réessaie.',
    LoginFailure.invalidResponse => 'Réponse illisible. Réessaie.',
    LoginFailure.invalid => 'Vérifie ce que tu as saisi.',
    LoginFailure.storage => 'Stockage du téléphone indisponible. Réessaie.',
    null => null,
  };

  Future<void> _sendPhone() async {
    final full = '+237${_phone.text.trim()}';
    if (!isValidCameroonMobilePhoneFormat(full)) {
      setState(() => _phoneError = 'Un numéro mobile à 9 chiffres.');
      return;
    }
    setState(() => _phoneError = null);
    await _flow.requestCode(full);
  }

  Future<void> _confirm(String code) async {
    if (code.length != 6 || _flow.busy) return;
    await _flow.confirmCode(code);
    if (mounted && _flow.failure != null) _code.clear();
    if (mounted && _flow.phoneAttempt == null) {
      _code.clear();
      _phone.clear();
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _flow,
    builder: (context, _) {
      final theme = Theme.of(context);
      final methods = _flow.methods;
      final challenge = _flow.phoneAttempt?.challenge;
      return Scaffold(
        appBar: AppBar(title: const Text('Moyens de connexion')),
        body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [
          if (_flow.busy) const Padding(padding: EdgeInsets.only(bottom: 12), child: LinearProgressIndicator()),
          if (methods == null && !_flow.busy)
            OutlinedButton(onPressed: _flow.read, child: const Text('Relire mes moyens de connexion')),
          if (methods != null) ...[
            _line(Icons.phone_android_outlined, 'Numéro mobile', methods.phone ? 'Ajouté' : 'Pas encore ajouté'),
            _line(Icons.account_circle_outlined, 'Compte Google', methods.google ? 'Associé' : 'Non associé'),
            if (!methods.phone) ...[
              const Divider(height: 32),
              Text('Ajouter mon numéro', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              const Text('Il ouvre aussi ce compte, et tes retraits Mobile Money partent vers lui. Un code te sera envoyé par SMS.'),
              const SizedBox(height: 16),
              if (challenge == null) ...[
                TextField(
                  controller: _phone,
                  readOnly: _flow.busy,
                  keyboardType: TextInputType.phone,
                  autofillHints: const [AutofillHints.telephoneNumberNational],
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(9)],
                  onSubmitted: (_) => _sendPhone(),
                  decoration: InputDecoration(prefixText: '+237  ', hintText: '6XX XX XX XX', errorText: _phoneError,
                      border: const OutlineInputBorder()),
                ),
                const SizedBox(height: 12),
                FilledButton(onPressed: _flow.busy ? null : _sendPhone, child: const Text('Recevoir un code')),
              ] else ...[
                Text('Code envoyé au numéro se terminant par ${challenge.destinationHint.substring(7)}.'),
                const SizedBox(height: 12),
                TextField(
                  controller: _code,
                  autofocus: true,
                  readOnly: _flow.busy,
                  keyboardType: TextInputType.number,
                  autofillHints: const [AutofillHints.oneTimeCode],
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                  style: const TextStyle(fontSize: 26, letterSpacing: 12, fontWeight: FontWeight.w600),
                  onChanged: _confirm,
                  decoration: const InputDecoration(hintText: '······', border: OutlineInputBorder()),
                ),
                TextButton(
                  onPressed: _flow.busy ? null : () { _code.clear(); _flow.restartCode(); },
                  child: const Text('Changer de numéro ou renvoyer un code'),
                ),
              ],
            ],
            if (!methods.google && methods.googleAvailable && googleSignInConfigured) ...[
              const Divider(height: 32),
              Text('Associer mon compte Google', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              const Text('Tu pourras ensuite ouvrir ce compte avec Google, sans code SMS.'),
              const SizedBox(height: 16),
              GoogleContinueButton(wording: GoogleWording.link, enabled: !_flow.busy, onToken: _flow.linkGoogle),
            ],
          ],
          if (_error != null)
            Padding(padding: const EdgeInsets.only(top: 16),
                child: Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)))),
          if (_flow.notice != null)
            Padding(padding: const EdgeInsets.only(top: 16), child: Semantics(liveRegion: true, child: Text(_flow.notice!))),
        ]),
      );
    },
  );

  Widget _line(IconData icon, String label, String state) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon),
    title: Text(label),
    trailing: Text(state, style: Theme.of(context).textTheme.bodyMedium),
  );
}
