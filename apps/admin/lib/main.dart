import 'package:flutter/material.dart';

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
  // A trusted browser reopens the administration by itself (founder, 4 December 2026).
  runApp(WakaAdminApp(session: api == null ? null : (AgentSession(api)..resume())));
}

class WakaAdminApp extends StatelessWidget {
  const WakaAdminApp({super.key, required this.session});
  final AgentSession? session;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Administration Ouimoon',
    debugShowCheckedModeBanner: false,
    theme: buildAdminTheme(),
    home: session == null
        ? const Scaffold(body: Center(child: Text('Adresse du serveur non configurée ou refusée (http seulement en local, sinon https).')))
        : AdminHome(session: session!),
  );
}
