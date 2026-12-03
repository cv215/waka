import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';

import 'google_button_none.dart' if (dart.library.js_interop) 'google_button_web.dart' as platform;

/// Ouimoon's web OAuth client id (Google Cloud), given at build time; not a secret. Without it, no Google button.
const googleWebClientId = String.fromEnvironment('WAKA_GOOGLE_WEB_CLIENT_ID');

bool get googleSignInConfigured =>
    RegExp(r'^[0-9]{6,20}-[a-z0-9]{10,64}\.apps\.googleusercontent\.com$').hasMatch(googleWebClientId);

Future<void>? _initialized;

/// Google's own button (« Se connecter avec Google »); [onToken] receives the ID token for the server. Nothing is kept:
/// the Google session of this page ends at once, and reloading the page means signing in again.
class GoogleSignInBox extends StatefulWidget {
  const GoogleSignInBox({super.key, required this.onToken, this.enabled = true});
  final Future<void> Function(String idToken) onToken;
  final bool enabled;
  @override
  State<GoogleSignInBox> createState() => _GoogleSignInBoxState();
}

class _GoogleSignInBoxState extends State<GoogleSignInBox> {
  StreamSubscription<GoogleSignInAuthenticationEvent>? _events;
  bool _ready = false, _failed = false;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  Future<void> _prepare() async {
    try {
      await (_initialized ??= GoogleSignIn.instance.initialize(clientId: googleWebClientId));
      _events = GoogleSignIn.instance.authenticationEvents.listen(_event, onError: (_) {});
      if (mounted) setState(() => _ready = true);
    } on Object {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _event(GoogleSignInAuthenticationEvent event) async {
    if (!mounted || event is! GoogleSignInAuthenticationEventSignIn) return;
    final token = event.user.authentication.idToken;
    unawaited(GoogleSignIn.instance.signOut().catchError((Object _) {}));
    if (token != null && widget.enabled) await widget.onToken(token);
  }

  @override
  void dispose() {
    _events?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return const Text('La connexion avec Google est indisponible pour le moment.', textAlign: TextAlign.center);
    if (!_ready || !widget.enabled) return const SizedBox(height: 48);
    return platform.googleButton();
  }
}
