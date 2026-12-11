import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'src/admin_api.dart';
import 'src/admin_theme.dart';
import 'src/agent_session.dart';
import 'src/pages.dart';

/// The API address is fixed at build time: http only for a local development host, https otherwise.
const apiBase = String.fromEnvironment('WAKA_API_BASE_URL');

void main() {
  final uri = Uri.tryParse(apiBase);
  AdminApi? api;
  try {
    api = uri == null || apiBase.isEmpty ? null : AdminApi(uri);
  } on ArgumentError {
    api = null;
  }
  loadAdminTheme();
  // A trusted browser reopens the administration by itself (founder, 4 December 2026).
  runApp(WakaAdminApp(session: api == null ? null : (AgentSession(api)..resume())));
}

class WakaAdminApp extends StatefulWidget {
  const WakaAdminApp({super.key, required this.session});
  final AgentSession? session;

  @override
  State<WakaAdminApp> createState() => _WakaAdminAppState();
}

class _WakaAdminAppState extends State<WakaAdminApp> {
  @override
  void initState() {
    super.initState();
    adminDarkMode.addListener(_changed);
  }

  @override
  void dispose() {
    adminDarkMode.removeListener(_changed);
    super.dispose();
  }

  /// Many screens read [AdminColors] directly: every one is built again, the page in use and its content stay.
  void _changed() {
    AdminColors.dark = adminDarkMode.value;
    setState(() {});
    void rebuild(Element element) {
      element.markNeedsBuild();
      element.visitChildren(rebuild);
    }
    (context as Element).visitChildren(rebuild);
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    return MaterialApp(
    title: 'Administration Ouimoon',
    debugShowCheckedModeBanner: false,
    // French for Flutter's own texts (character counters, back buttons, pickers), like the app.
    locale: const Locale('fr'),
    supportedLocales: const [Locale('fr')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: buildAdminTheme(dark: adminDarkMode.value),
    home: session == null
        ? const Scaffold(body: Center(child: Text('Adresse du serveur non configurée ou refusée (http seulement en local, sinon https).')))
        : AdminHome(session: session),
  );
  }
}
