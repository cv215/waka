import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/connection_zone.dart';
import '../../../core/presentation/language_choice.dart';

/// Founder, 7 December 2026: « le partage de position des chauffeurs est obligatoire ». While the phone's location is
/// off or refused, the driving screen is replaced by this one; the other tabs (Voyages, Activité, Compte) stay open.
/// It looks again each time the person comes back to the app (from the settings, say).
class LocationGate extends StatefulWidget {
  const LocationGate({super.key, required this.child});
  final Widget child;

  @override
  State<LocationGate> createState() => _LocationGateState();
}

class _LocationGateState extends State<LocationGate> with WidgetsBindingObserver {
  LocationAccess? _access;
  bool _busy = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // The first look asks the system's question: opening the driver side is when the position is needed.
    _look(ask: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _access != LocationAccess.granted) _look();
  }

  Future<void> _look({bool ask = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final access = await locationAccess(ask: ask);
    if (mounted) setState(() { _access = access; _busy = false; });
  }

  Future<void> _allow() async {
    final access = _access;
    if (access == LocationAccess.denied) return _look(ask: true);
    final opened = await openLocationSettings(access ?? LocationAccess.denied);
    if (!opened && mounted) {
      setState(() => _notice = kIsWeb
          ? tr('Autorise la position pour ce site dans les réglages du navigateur (le cadenas à gauche de l’adresse), puis touche « J’ai autorisé ».')
          : tr('Ouvre les réglages du téléphone, puis Applications, Ouimoon Chauffeur, Autorisations, Position.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final access = _access;
    if (access == LocationAccess.granted) return widget.child;
    if (access == null) return Center(child: Semantics(label: tr('Chargement'), child: const CircularProgressIndicator()));
    final theme = Theme.of(context);
    final serviceOff = access == LocationAccess.serviceOff;
    final (title, button) = switch (access) {
      LocationAccess.serviceOff => (tr('Active la localisation du téléphone'), tr('Activer la localisation')),
      LocationAccess.deniedForever => (tr('Autorise la position dans les réglages'), tr('Ouvrir les réglages')),
      _ => (tr('Autorise ta position pour conduire'), tr('Autoriser la position')),
    };
    return SafeArea(child: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 120),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440), child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExcludeSemantics(child: Icon(serviceOff ? Icons.location_disabled : Icons.location_off_outlined, size: 48,
              color: theme.colorScheme.primary)),
          const SizedBox(height: 16),
          Semantics(header: true, child: Text(title, textAlign: TextAlign.center, style: theme.textTheme.titleLarge)),
          const SizedBox(height: 12),
          Text(tr('Pour conduire avec Ouimoon, ta position est obligatoire : elle sert à te proposer les clients près de toi et à les guider jusqu’à toi. Sans elle, tu gardes tes voyages, ton activité et ton compte.'),
              textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 24),
          FilledButton(onPressed: _busy ? null : _allow, child: Text(button)),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: _busy ? null : () => _look(ask: false), child: Text(tr('J’ai autorisé'))),
          if (_notice != null) ...[
            const SizedBox(height: 12),
            Text(_notice!, textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
          ],
        ],
      )),
    )));
  }
}
