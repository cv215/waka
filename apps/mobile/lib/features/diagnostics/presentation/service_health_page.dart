import 'package:flutter/material.dart';

import '../../../core/config/local_api_configuration.dart';
import '../../../core/presentation/waka_page.dart';
import '../data/service_health_client.dart';
import '../../../core/presentation/language_choice.dart';

class ServiceHealthPage extends StatefulWidget {
  const ServiceHealthPage({super.key});

  @override
  State<ServiceHealthPage> createState() => _ServiceHealthPageState();
}

class _ServiceHealthPageState extends State<ServiceHealthPage> {
  late final ServiceHealthClient _client = ServiceHealthClient(
    LocalApiConfiguration.fromDefines(),
  );
  HealthSnapshot? _snapshot;
  bool _loading = false;

  Future<void> _check() async {
    if (_loading) return;
    setState(() => _loading = true);
    final result = await _client.check();
    if (!mounted) return;
    setState(() {
      _snapshot = result;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _client.dispose();
    super.dispose();
  }

  String _label(HealthState state) => switch (state) {
    HealthState.notChecked => tr('Non vérifiée'),
    HealthState.up => tr('Réponse reçue'),
    HealthState.down => tr('Indisponible'),
    HealthState.unreachable =>
      tr('Connexion impossible. Vérifie le serveur et le réseau.'),
    HealthState.timedOut => tr('Délai dépassé. Tu peux réessayer.'),
    HealthState.invalid => tr('Réponse inattendue. Vérification impossible.'),
    HealthState.unconfigured =>
      tr('Connexion locale à configurer dans les outils de développement.'),
  };

  @override
  Widget build(BuildContext context) {
    return WakaPage(
      title: tr('Diagnostic'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InformationPanel(
            title: tr('Contrôle technique local'),
            description:
                tr('Ce diagnostic concerne uniquement la réponse technique du serveur. Il ne confirme pas la disponibilité des chauffeurs, des réservations ou des paiements.'),
            icon: Icons.info_outline,
          ),
          const SizedBox(height: 20),
          if (_snapshot == null) Text(tr('Vérification non effectuée')),
          if (_snapshot != null) ...[
            Text(tr('Serveur : {v1}', {'v1': _label(_snapshot!.process)})),
            const SizedBox(height: 12),
            Text(tr('Base de données : {v1}', {'v1': _label(_snapshot!.database)})),
          ],
          const SizedBox(height: 20),
          if (_loading) const LinearProgressIndicator(),
          FilledButton(
            onPressed: _loading ? null : _check,
            child: Text(
              _loading ? tr('Vérification en cours…') : tr('Vérifier la connexion'),
            ),
          ),
        ],
      ),
    );
  }
}
