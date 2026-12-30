import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../data/login_models.dart';
import 'google_button_android.dart' if (dart.library.js_interop) 'google_button_web.dart' as platform;
import 'google_wording.dart';
import '../../../core/presentation/language_choice.dart';

export 'google_wording.dart';

/// Ouimoon's web OAuth client id (Google Cloud), given at build time; not a secret. Without it, no Google button.
const googleWebClientId = String.fromEnvironment('WAKA_GOOGLE_WEB_CLIENT_ID');

bool get googleSignInConfigured =>
    RegExp(r'^[0-9]{6,20}-[a-z0-9]{10,64}\.apps\.googleusercontent\.com$').hasMatch(googleWebClientId);

Future<void>? _initialized;

/// Google's sign-in on this device, set up once. Android asks for a token meant for Ouimoon's server (the web client id);
/// the website uses the same id directly.
Future<void> _initializeGoogle() => _initialized ??= GoogleSignIn.instance.initialize(
  clientId: kIsWeb ? googleWebClientId : null,
  serverClientId: kIsWeb ? null : googleWebClientId,
);

/// The Google button (« S'inscrire avec Google », « Se connecter avec Google »…): Google shows its own account choice, then [onToken] receives the ID token for the server.
/// On the website the button is Google's own; on Android it opens Google's account choice. Only the most recently shown
/// button acts, so a page beneath never receives another page's sign-in.
class GoogleContinueButton extends StatefulWidget {
  const GoogleContinueButton({super.key, required this.onToken, this.enabled = true, this.wording = GoogleWording.signIn});
  final Future<void> Function(String idToken) onToken;
  final bool enabled;

  /// Its words: sign up, sign in or link to the signed-in account. Only the words change, never what Google does.
  final GoogleWording wording;
  @override
  State<GoogleContinueButton> createState() => _GoogleContinueButtonState();
}

class _GoogleContinueButtonState extends State<GoogleContinueButton> {
  static _GoogleContinueButtonState? _active;
  StreamSubscription<GoogleSignInAuthenticationEvent>? _events;
  bool _ready = false, _failed = false;

  @override
  void initState() {
    super.initState();
    _active = this;
    _prepare();
  }

  Future<void> _prepare() async {
    try {
      await _initializeGoogle();
      _events = GoogleSignIn.instance.authenticationEvents.listen(_event, onError: (_) {});
      if (mounted) setState(() => _ready = true);
    } on Object {
      if (mounted) setState(() => _failed = true);
    }
  }

  /// The website's button reports through Google's events; Android's choice returns directly (and also reports here).
  Future<void> _event(GoogleSignInAuthenticationEvent event) async {
    if (!kIsWeb || !identical(_active, this) || !mounted || event is! GoogleSignInAuthenticationEventSignIn) return;
    await _use(event.user);
  }

  Future<void> _use(GoogleSignInAccount account) async {
    final token = account.authentication.idToken;
    // Ouimoon keeps no Google session on the device: the next sign-in shows Google's account choice again.
    unawaited(GoogleSignIn.instance.signOut().catchError((Object _) {}));
    if (token != null && isGoogleIdToken(token) && mounted && widget.enabled) await widget.onToken(token);
  }

  Future<void> _choose() async {
    try {
      await _use(await GoogleSignIn.instance.authenticate());
    } on GoogleSignInException catch (problem) {
      if (problem.code == GoogleSignInExceptionCode.canceled || problem.code == GoogleSignInExceptionCode.interrupted) return;
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _events?.cancel();
    if (identical(_active, this)) _active = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!googleSignInConfigured) return const SizedBox.shrink();
    if (_failed) {
      return Text(tr('La connexion avec Google est indisponible sur cet appareil pour le moment.'),
          style: Theme.of(context).textTheme.bodySmall, textAlign: TextAlign.center);
    }
    if (!_ready) return const SizedBox(height: 48);
    // The website's own Google button must be pressed by the person: it is shown only when usable.
    if (kIsWeb) return widget.enabled ? platform.googleButton(context, wording: widget.wording) : const SizedBox(height: 48);
    return OutlinedButton.icon(
      onPressed: widget.enabled ? _choose : null,
      icon: const _GoogleInitial(),
      label: Text(widget.wording.label),
    );
  }
}

/// A plain « G » beside the text; the website shows Google's own button instead.
class _GoogleInitial extends StatelessWidget {
  const _GoogleInitial();
  @override
  Widget build(BuildContext context) =>
      Text('G', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18, color: Color(0xFF4285F4)));
}
