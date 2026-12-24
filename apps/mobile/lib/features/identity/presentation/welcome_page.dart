import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/app_variant.dart';
import '../../../core/config/local_api_configuration.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/language_step.dart';
import '../../../core/presentation/ouimoon_launch.dart';
import '../../../core/presentation/ouimoon_photo.dart';
import '../../../core/presentation/waka_logo.dart';
import '../../drivers/presentation/authorization_withdrawn.dart' show supportAddress;
import '../../help/presentation/legal_links.dart';
import '../../home/presentation/home_shell.dart';
import '../application/login_flow.dart';
import '../data/login_client.dart';
import '../data/login_models.dart';
import '../data/platform_login_store.dart';
import '../data/profile_models.dart';
import 'account_fields.dart';
import 'address_help.dart';
import 'google_button.dart';
import 'invitation_code.dart' show keepCodeFromAddress;
import '../../rides/data/recent_places.dart';
import '../../rides/presentation/price_preview_page.dart';
import 'sign_in_page.dart';
import 'welcome_question.dart';

/// The password rules, said simply; also the answer to a refused password (422).
String get passwordRule => tr('Choisis un mot de passe d’au moins 10 caractères, différent de ton adresse et pas trop courant.');

/// The first screens (founder, 4 December 2026): a welcome with two clear choices (« Créer un compte » or « J'ai déjà un
/// compte »), then the e-mail address and a password, or Google. A new account opens at once, without a code (founder,
/// 4 December 2026), gives its full name, then goes straight to the map. « Mot de passe oublié » sends a code
/// to the address and sets a new password. A returning client goes to the map at once. Any unusual session state
/// (storage to retry, logout to finish, profile to read again…) is left to the full account page, which handles each case.
class WelcomePage extends StatefulWidget {
  const WelcomePage({super.key, this.flow, this.home, this.animateLaunch = false});
  final LoginFlow? flow;
  final bool animateLaunch;

  /// What a signed-in client with a name sees; by default the four tabs (the map first). Tests replace it.
  final Widget Function(BuildContext context, LoginFlow flow)? home;
  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  late final LoginFlow _flow = widget.flow ?? LoginFlow(LoginClient(LocalApiConfiguration.fromDefines()), platformLoginStore());
  final _email = TextEditingController(), _password = TextEditingController(), _code = TextEditingController(),
      _name = TextEditingController();
  String? _emailError, _passwordError, _codeError, _nameError;
  bool _hadSession = false;

  /// The choice made on the welcome screen; null while it is shown.
  _Path? _path;

  /// The last attempt was Google's: its failure is shown under its button, not under the address.
  bool _viaGoogle = false;
  late bool _showLaunch = widget.animateLaunch;

  /// Once the main screens are shown they stay, while the session is confirmed: a name being saved or the account being
  /// read again never sends the client back to the first tab.
  bool _homeShown = false;

  /// « Comment as-tu connu Ouimoon ? » may wait for this account: just signed in here, or left without an answer.
  bool _question = false;

  @override
  void initState() {
    super.initState();
    _flow.addListener(_changed);
    keepCodeFromAddress();
    doesWelcomeWait().then((waits) { if (waits && mounted && !_homeShown) setState(() => _question = true); });
    _flow.initialize();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) || MediaQuery.accessibleNavigationOf(context)) {
      _showLaunch = false;
    }
  }

  @override
  void dispose() {
    _flow.removeListener(_changed);
    _email.dispose();
    _password.dispose();
    _code.dispose();
    _name.dispose();
    if (widget.flow == null) _flow.dispose();
    super.dispose();
  }

  /// Signed out from the account page: back to the first screen, nothing left on top.
  void _changed() {
    final has = _flow.session != null;
    if (_hadSession && !has && mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
      forgetPlaces(); // the next person on this phone never sees the home or the last places
      _code.clear();
      _password.clear();
      _homeShown = false;
      _question = false;
      _path = null;
    }
    _hadSession = has;
  }

  /// Founder, 19 December 2026: what a suspended account reads when it signs in (with its right password, or Google).
  static String get suspendedText =>
      tr('Ton compte est suspendu. Pour en savoir plus, écris-nous à {address}.', {'address': supportAddress});

  /// The refusal of the last e-mail action, in plain words. [signIn]: a 401 is a wrong address or password, not a code.
  String? _failure({bool signIn = false}) => _viaGoogle ? null : _flow.accountSuspended ? suspendedText : switch (_flow.failure) {
    null => null,
    LoginFailure.denied => signIn ? tr('Adresse ou mot de passe incorrect.') : tr('Code incorrect ou expiré.'),
    LoginFailure.passwordRefused => passwordRule,
    LoginFailure.conflict => tr('Cette adresse a déjà un compte. Connecte-toi, ou choisis « Mot de passe oublié ».'),
    LoginFailure.limited => tooManyRequestsText(_flow.failureRetryAfter, tr('Trop d’essais. Réessaie dans 15 minutes.')),
    LoginFailure.emailUnavailable => tr('L’envoi des e-mails n’est pas encore ouvert. Utilise Google pour l’instant.'),
    LoginFailure.invalid => tr('Vérifie ce que tu as saisi.'),
    LoginFailure.unavailable => tr('Service indisponible. Réessaie plus tard.'),
    LoginFailure.uncertain => tr('Pas de réponse. Réessaie.'),
    LoginFailure.invalidResponse => tr('Réponse illisible. Réessaie.'),
    LoginFailure.storage => tr('Stockage du téléphone indisponible. Réessaie.'),
    LoginFailure.alreadyLinked => tr('Ce compte a déjà ce moyen de connexion.'),
    LoginFailure.paused => tr('Les nouveaux comptes sont en pause pour le moment. Réessaie plus tard. Si tu as déjà un compte, connecte-toi.'),
  };

  String? get _googleError => _flow.accountSuspended ? suspendedText : switch (_flow.failure) {
    null => null,
    LoginFailure.denied => tr('Google n’a pas confirmé la connexion. Réessaie.'),
    LoginFailure.unavailable => tr('Connexion avec Google indisponible pour le moment. Utilise ton adresse e-mail.'),
    LoginFailure.limited => tr('Trop d’essais. Réessaie dans 15 minutes.'),
    LoginFailure.uncertain => tr('Pas de réponse. Réessaie.'),
    LoginFailure.storage => tr('Stockage du téléphone indisponible. Réessaie.'),
    LoginFailure.paused => tr('Les nouveaux comptes sont en pause pour le moment. Réessaie plus tard. Si tu as déjà un compte, connecte-toi.'),
    _ => tr('Connexion avec Google impossible pour le moment. Réessaie.'),
  };

  Future<void> _google(String idToken) async {
    if (_flow.busy) return;
    setState(() => _viaGoogle = true);
    await _flow.signInWithGoogle(idToken);
    // Reads the account and the profile: the name screen or the map follows.
    if (_flow.session != null) await _justSignedIn();
  }

  /// A session is open: the typed password and code leave the screen, and the phone may offer to save the password.
  Future<void> _opened() async {
    _password.clear();
    _code.clear();
    TextInput.finishAutofillContext();
    // Reads the account and the profile: the name screen or the map follows.
    await _justSignedIn();
  }

  Future<void> _justSignedIn() async {
    if (_flow.gateway is WelcomeGateway) {
      _question = true;
      // Not waited for: the name screen or the map follows at once.
      welcomeWaits(true);
    }
    await _flow.checkAccount();
  }

  bool _checkAddress() {
    final ok = isEmailAddress(_email.text);
    setState(() => _emailError = ok ? null : tr('Vérifie ton adresse e-mail, par exemple paul.etoa@gmail.com.'));
    return ok;
  }

  Future<void> _signUp() async {
    if (_flow.busy) return;
    setState(() => _viaGoogle = false);
    final address = _checkAddress();
    final password = isAcceptablePassword(_password.text, email: _email.text);
    setState(() => _passwordError = password ? null : passwordRule);
    if (!address || !password) return;
    FocusScope.of(context).unfocus();
    // No code checks the address at sign-up: one that looks mistyped is asked about once, never refused.
    final chosen = await chooseAddress(context, _email.text);
    if (chosen == null || !mounted) return;
    useAddress(_email, chosen);
    await _flow.register(_email.text, _password.text);
    if (_flow.session != null) await _opened();
  }

  Future<void> _confirmSignUp(String code) async {
    if (code.length != 6 || _flow.busy) return;
    await _flow.confirmSignUp(code);
    if (_flow.session != null) {
      await _opened();
    } else if (_flow.failure == LoginFailure.denied || _flow.failure == LoginFailure.conflict) {
      _code.clear();
    }
  }

  Future<void> _resendSignUp() async {
    _code.clear();
    await _flow.resendSignUpCode();
  }

  Future<void> _signIn() async {
    if (_flow.busy) return;
    setState(() => _viaGoogle = false);
    final address = _checkAddress();
    setState(() => _passwordError = _password.text.isEmpty ? tr('Saisis ton mot de passe.') : null);
    if (!address || _password.text.isEmpty) return;
    FocusScope.of(context).unfocus();
    await _flow.signInWithEmail(_email.text, _password.text);
    if (_flow.session != null) await _opened();
  }

  Future<void> _requestReset() async {
    if (_flow.busy || !_checkAddress()) return;
    FocusScope.of(context).unfocus();
    await _flow.requestPasswordReset(_email.text);
    _code.clear();
    _password.clear();
  }

  Future<void> _confirmReset() async {
    if (_flow.busy) return;
    final code = _code.text.length == 6;
    final password = isAcceptablePassword(_password.text, email: _flow.resetEmail);
    setState(() {
      _codeError = code ? null : tr('Saisis les 6 chiffres du code.');
      _passwordError = password ? null : passwordRule;
    });
    if (!code || !password) return;
    FocusScope.of(context).unfocus();
    await _flow.confirmPasswordReset(_code.text, _password.text);
    if (_flow.session != null) {
      await _opened();
    } else if (_flow.failure == LoginFailure.denied) {
      _code.clear();
    }
  }

  Future<void> _saveName() async {
    final name = _name.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (name.split(' ').where((w) => w.isNotEmpty).length < 2) {
      setState(() => _nameError = tr('Ton prénom et ton nom.'));
      return;
    }
    if (!isAcceptableProfileName(name)) {
      setState(() => _nameError = tr('Ce nom ne peut pas être utilisé.'));
      return;
    }
    setState(() => _nameError = null);
    await _flow.saveDisplayName(name);
    if (mounted && _flow.profileFailure != null) setState(() => _nameError = tr('Le nom n’a pas été enregistré. Réessaie.'));
  }

  @override
  Widget build(BuildContext context) {
    if (_showLaunch) {
      return OuimoonLaunch(onFinished: () => setState(() => _showLaunch = false));
    }
    // The language first, when the app opens on a phone that never chose (founder, 7 December 2026).
    if (!languageChosen) {
      return LanguageStep(onChosen: (language) {
        // Shown at once; the choice is saved on the phone meanwhile.
        chooseLanguage(language);
        setState(() {});
      });
    }
    return AnimatedBuilder(animation: _flow, builder: _buildStep);
  }

  Widget _buildStep(BuildContext context, Widget? child) {
    final f = _flow;
    if (!f.ready) {
      return f.failure == null ? const _Splash() : _Step(
        title: tr('Démarrage impossible'),
        field: Text(_failure() ?? ''),
        action: FilledButton(onPressed: f.busy ? null : f.initialize, child: Text(tr('Réessayer'))),
      );
    }
    if (f.session != null) {
      final profile = f.profile;
      final named = profile != null && profile.displayName != null && f.pendingProfile == null;
      if (f.confirmedNow && named && !_homeShown && _question && f.gateway is WelcomeGateway) {
        return WelcomeQuestion(login: f, waiting: const _Splash(), onDone: () => setState(() => _question = false));
      }
      if ((f.confirmedNow && (named || _homeShown)) || (_homeShown && f.busy)) {
        _homeShown = true;
        return widget.home?.call(context, f) ?? HomeShell(login: f);
      }
      if (f.confirmedNow && profile != null && f.pendingProfile == null) return _nameStep(f);
      if (f.busy) return const _Splash();
      return SignInPage(flow: f);
    }
    if (f.signUpEmail != null) return _signUpCodeStep(f, f.signUpEmail!);
    if (f.resetEmail != null) return _resetCodeStep(f, f.resetEmail!);
    return switch (_path) {
      null => _choiceStep(f),
      _Path.signUp => _signUpStep(f),
      _Path.signIn => _signInStep(f),
      _Path.reset => _resetStep(f),
    };
  }

  /// The welcome: a real photo of Yaoundé's taxis (founder, 4 December 2026), what Ouimoon is, and one clear choice.
  /// « Créer un compte » is the main action; the price of a trip can be seen first, without an account.
  Widget _choiceStep(LoginFlow f) {
    final theme = Theme.of(context);
    final padding = MediaQuery.paddingOf(context);
    return Scaffold(body: LayoutBuilder(builder: (context, box) {
      // Low screens (small or older phones) keep everything visible without scrolling: a shorter photo.
      final photo = (box.maxHeight * (box.maxHeight < 680 ? 0.34 : 0.44)).clamp(170.0, 420.0);
      // A phone held sideways (390 px high or less): the same content, simply scrolled, so nothing is cut.
      final sideways = box.maxHeight < 480;
      Widget fill(Widget child) => sideways ? child : Expanded(child: child);
      final column = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Stack(children: [
            OuimoonPhoto('yaounde-taxis.webp', height: photo, radius: 0, alignment: const Alignment(0, 0.35)),
            // A shade at the top only, so the white logo reads on the sky.
            Positioned.fill(child: IgnorePointer(child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
              begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: const [0, 0.45],
              colors: [Colors.black.withValues(alpha: 0.5), Colors.black.withValues(alpha: 0)],
            ))))),
            Positioned(left: 24, top: padding.top + 18, child: Theme(
              data: theme.copyWith(colorScheme: theme.colorScheme.copyWith(onSurface: Colors.white)),
              child: const WakaLogo(height: 28),
            )),
          ]),
          fill(Align(alignment: Alignment.topCenter, child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: EdgeInsets.fromLTRB(24, 28, 24, 20 + padding.bottom),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Semantics(header: true, child: Text(tr('Bienvenue sur {app}', {'app': appVariant.title}),
                    style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700))),
                const SizedBox(height: 8),
                Text(appVariant == AppVariant.driver
                    ? tr('Conduis en ville et publie tes voyages, avec ton compte Ouimoon.')
                    : tr('Tes courses en ville et tes voyages au Cameroun.'), style: theme.textTheme.titleMedium),
                if (!sideways) const Spacer(),
                const SizedBox(height: 24),
                FilledButton(onPressed: () => _choose(_Path.signUp), child: Text(tr('Créer un compte'))),
                const SizedBox(height: 12),
                OutlinedButton(onPressed: () => _choose(_Path.signIn), child: Text(tr('J’ai déjà un compte'))),
                // K44: the price of a trip first, the account when ordering (founder, 4 December 2026).
                if (f.gateway is PreviewGateway && appVariant.rides) ...[
                  const SizedBox(height: 4),
                  TextButton.icon(onPressed: () => _preview(f.gateway as PreviewGateway), icon: const Icon(Icons.local_taxi_outlined),
                      label: Text(tr('Voir le prix d’une course'))),
                ],
              ]),
            ),
          ))),
        ]);
      return SingleChildScrollView(child: sideways ? column : ConstrainedBox(
        constraints: BoxConstraints(minHeight: box.maxHeight),
        child: IntrinsicHeight(child: column),
      ));
    }));
  }

  void _preview(PreviewGateway gateway) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (page) => PricePreviewPage(
      gateway: gateway,
      onAccount: ({required bool signUp}) {
        Navigator.of(page).pop();
        _choose(signUp ? _Path.signUp : _Path.signIn);
      },
    )));
  }

  void _choose(_Path? path) {
    _flow.clearFailure();
    setState(() {
      _path = path;
      _emailError = _passwordError = _codeError = null;
      _viaGoogle = false;
    });
  }

  /// The refusal under the fields, read aloud when it appears.
  Widget _problem(String? text) => text == null ? const SizedBox.shrink() : Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Semantics(liveRegion: true, child: Text(text, style: TextStyle(color: Theme.of(context).colorScheme.error))),
  );

  bool get _googleShown => googleSignInConfigured && _flow.gateway is GoogleSignInGateway;

  Widget _googleBlock(LoginFlow f, GoogleWording wording) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text(tr('ou'), textAlign: TextAlign.center)),
      GoogleContinueButton(
        // A new key per screen: the website redraws Google's button with the matching words.
        key: ValueKey(wording),
        wording: wording,
        enabled: !f.busy,
        onToken: _google,
      ),
      if (_viaGoogle && _googleError != null)
        Padding(padding: const EdgeInsets.only(top: 8),
            child: Semantics(liveRegion: true, child: Text(_googleError!, textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.error)))),
    ],
  );

  Widget _signUpStep(LoginFlow f) => _Step(
    back: f.busy ? null : () => _choose(null),
    title: tr('Crée ton compte'),
    intro: AddressInClear(controller: _email, label: tr('Ton adresse :'),
        before: tr('Avec ton adresse e-mail ou ton compte Google.')),
    field: AutofillGroup(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      EmailField(controller: _email, autofocus: true, readOnly: f.busy, errorText: _emailError),
      AddressSuggestion(controller: _email, enabled: !f.busy),
      PasswordField(controller: _password, newPassword: true, readOnly: f.busy, helperText: tr('10 caractères minimum'),
          errorText: _passwordError, onSubmitted: (_) => _signUp()),
      _problem(_failure()),
    ])),
    action: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      // Read once already when the address turns out to have an account: its place goes to the way out, seen without scrolling.
      if (f.failure != LoginFailure.conflict || _viaGoogle) ...[const AcceptedTerms(), const SizedBox(height: 4)],
      FilledButton(onPressed: f.busy ? null : _signUp, child: BusyLabel(tr('Créer mon compte'), busy: f.busy)),
      // The address already has an account: the way out is right here.
      if (f.failure == LoginFailure.conflict && !_viaGoogle) ...[
        const SizedBox(height: 8),
        OutlinedButton(onPressed: f.busy ? null : () => _choose(_Path.signIn), child: Text(tr('Me connecter avec cette adresse'))),
      ],
      if (_googleShown) _googleBlock(f, GoogleWording.signUp),
      const SizedBox(height: 8),
      TextButton(
        onPressed: f.busy ? null : () => _choose(_Path.signIn),
        child: Text(tr('Déjà un compte ? Se connecter')),
      ),
    ]),
  );

  Widget _signUpCodeStep(LoginFlow f, String address) => _Step(
    // Back to the address and the password, still typed, to correct them.
    back: f.busy ? null : () { _code.clear(); f.cancelSignUp(); },
    title: tr('Entre le code envoyé à {address}', {'address': address}),
    subtitle: tr('Il est valable 15 minutes. Pense à regarder dans les courriers indésirables.'),
    field: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      CodeField(controller: _code, readOnly: f.busy, onChanged: _confirmSignUp, errorText: _failure()),
      if (f.busy) const Padding(padding: EdgeInsets.only(top: 16), child: LinearProgressIndicator()),
    ]),
    action: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      if (f.failure == LoginFailure.conflict)
        OutlinedButton(
          onPressed: f.busy ? null : () { _code.clear(); f.cancelSignUp(); _choose(_Path.signIn); },
          child: Text(tr('Se connecter')),
        ),
      ResendCodeButton(codeKey: f.signUpCodeId, onResend: f.busy ? null : _resendSignUp),
    ]),
  );

  Widget _signInStep(LoginFlow f) => _Step(
    back: f.busy ? null : () => _choose(null),
    title: tr('Connecte-toi'),
    subtitle: tr('Avec l’adresse e-mail ou le compte Google de ton compte Ouimoon.'),
    field: AutofillGroup(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      EmailField(controller: _email, autofocus: true, readOnly: f.busy, errorText: _emailError),
      const SizedBox(height: 16),
      PasswordField(controller: _password, readOnly: f.busy, errorText: _passwordError, onSubmitted: (_) => _signIn()),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton(onPressed: f.busy ? null : () => _choose(_Path.reset), child: Text(tr('Mot de passe oublié ?'))),
      ),
      _problem(_failure(signIn: true)),
    ])),
    action: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      FilledButton(onPressed: f.busy ? null : _signIn, child: BusyLabel(tr('Se connecter'), busy: f.busy)),
      if (_googleShown) _googleBlock(f, GoogleWording.signIn),
      const SizedBox(height: 8),
      TextButton(
        onPressed: f.busy ? null : () => _choose(_Path.signUp),
        child: Text(tr('Pas encore de compte ? Créer un compte')),
      ),
    ]),
  );

  Widget _resetStep(LoginFlow f) => _Step(
    back: f.busy ? null : () => _choose(_Path.signIn),
    title: tr('Mot de passe oublié'),
    subtitle: tr('Entre l’adresse de ton compte : un code à 6 chiffres va t’y être envoyé.'),
    field: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      EmailField(controller: _email, autofocus: true, readOnly: f.busy, errorText: _emailError,
          onSubmitted: (_) => _requestReset()),
      _problem(_failure()),
    ]),
    action: FilledButton(onPressed: f.busy ? null : _requestReset, child: BusyLabel(tr('Recevoir un code'), busy: f.busy)),
  );

  Widget _resetCodeStep(LoginFlow f, String address) {
    final failure = _failure();
    final passwordProblem = f.failure == LoginFailure.passwordRefused;
    return _Step(
      back: f.busy ? null : () { _code.clear(); _password.clear(); f.cancelPasswordReset(); },
      title: tr('Entre le code envoyé à {address}', {'address': address}),
      subtitle: tr('Puis choisis ton nouveau mot de passe. Le code est valable 15 minutes.'),
      field: AutofillGroup(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        CodeField(controller: _code, readOnly: f.busy, label: tr('Code à 6 chiffres'),
            errorText: _codeError ?? (passwordProblem ? null : failure)),
        const SizedBox(height: 16),
        PasswordField(controller: _password, label: tr('Nouveau mot de passe'), newPassword: true, readOnly: f.busy,
            helperText: tr('10 caractères minimum'), errorText: _passwordError ?? (passwordProblem ? failure : null),
            onSubmitted: (_) => _confirmReset()),
      ])),
      action: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        FilledButton(onPressed: f.busy ? null : _confirmReset, child: BusyLabel(tr('Changer le mot de passe'), busy: f.busy)),
        const SizedBox(height: 8),
        ResendCodeButton(codeKey: f.resetCodeId, onResend: f.busy ? null : () { _code.clear(); f.resendResetCode(); }),
      ]),
    );
  }

  /// A new account: its name is the last step. Chosen « J'ai déjà un compte » with a new Google account, the account has
  /// just been created: the screen says so rather than failing.
  Widget _nameStep(LoginFlow f) => _Step(
    title: tr('Ton nom complet'),
    subtitle: _path == _Path.signIn
        ? tr('Ce compte est nouveau : il ne manque que ton nom pour entrer.')
        // The driver app has no driver of its own: there, it is his clients who read his first name.
        : appVariant == AppVariant.driver
        ? tr('Dernière étape : tes clients verront ton prénom.')
        : tr('Dernière étape : ton chauffeur verra ce nom.'),
    field: TextField(
      controller: _name,
      autofocus: true,
      readOnly: f.busy,
      maxLength: 80,
      textCapitalization: TextCapitalization.words,
      autofillHints: const [AutofillHints.name],
      style: const TextStyle(fontSize: 20),
      onSubmitted: (_) => _saveName(),
      decoration: InputDecoration(hintText: tr('Prénom Nom'), counterText: '', errorText: _nameError),
    ),
    action: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      // Only who came through « J'ai déjà un compte » with a new Google account has not read it yet.
      if (_path == _Path.signIn) ...[const AcceptedTerms(), const SizedBox(height: 4)],
      FilledButton(onPressed: f.busy ? null : _saveName, child: BusyLabel(tr('C’est parti'), busy: f.busy)),
    ]),
  );
}

/// One screen of the sign-up: an optional logo or back arrow, a title, one field, one action at the bottom.
class _Step extends StatelessWidget {
  const _Step({required this.title, required this.field, required this.action, this.back, this.subtitle, this.intro});
  final String title;
  final String? subtitle;
  /// In the place of [subtitle], when what it says changes with what is typed.
  final Widget? intro;
  final Widget field, action;
  final VoidCallback? back;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(child: LayoutBuilder(builder: (context, box) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      // The action stays at the bottom of the screen; on a short screen everything scrolls.
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 480, minHeight: box.maxHeight - 40),
          child: IntrinsicHeight(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(height: 48, child: Align(alignment: Alignment.centerLeft, child: back != null
                ? IconButton(tooltip: tr('Retour'), onPressed: back, icon: const Icon(Icons.arrow_back))
                : const SizedBox.shrink())),
            const SizedBox(height: 48),
            Semantics(header: true, child: Text(title,
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700))),
            if (subtitle != null) ...[
              const SizedBox(height: 8),
              Text(subtitle!, style: Theme.of(context).textTheme.bodyLarge),
            ],
            if (intro != null) ...[const SizedBox(height: 8), intro!],
            const SizedBox(height: 24),
            field,
            const Spacer(),
            const SizedBox(height: 24),
            action,
          ])),
        ),
      ),
    ))),
  );
}

/// The two choices of the welcome screen, and the forgotten password reached from the sign-in.
enum _Path { signUp, signIn, reset }

class _Splash extends StatelessWidget {
  const _Splash();
  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: WakaInfinityMark()));
}
