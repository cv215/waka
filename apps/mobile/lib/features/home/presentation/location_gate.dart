import 'package:flutter/material.dart';

import '../../../core/platform/browser_location.dart';
import '../data/connection_zone.dart';
import '../../../core/presentation/language_choice.dart';

/// Founder, 7 December 2026: « le partage de position des chauffeurs est obligatoire ». While the phone's location is
/// off or refused, the driving screen is replaced by this one; the other tabs (Voyages, Activité, Compte) stay open.
/// It looks again each time the person comes back to the app (from the settings, say).
///
/// Founder, 16 December 2026: « je n'arrive pas à ouvrir les réglages en appuyant sur ouvrir les réglages ». No website may
/// open the phone's settings: in a browser the steps for this very phone are written instead of that button, and
/// « J'ai autorisé » really reads the position.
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
    if (state != AppLifecycleState.resumed || _access == LocationAccess.granted) return;
    // Back from the settings in a browser: only a real reading tells whether they changed.
    _look(ask: locationBrowser != null && _access == LocationAccess.deniedForever);
  }

  Future<void> _look({bool ask = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final access = await locationAccess(ask: ask);
    if (mounted) setState(() { _access = access; _busy = false; });
  }

  /// « J'ai autorisé »: says so when it is still refused, with what is left to try.
  Future<void> _tryAgain() async {
    if (_busy) return;
    setState(() => _notice = null);
    await _look(ask: locationBrowser != null);
    if (!mounted || _access == LocationAccess.granted) return;
    setState(() => _notice = locationBrowser == BrowserDevice.iphoneApp
        ? tr('Ta position est encore refusée. Relance Ouimoon ; si l’iPhone refuse toujours, ouvre {site} dans Safari.',
            {'site': Uri.base.host})
        : locationBrowser != null ? tr('Ta position est encore refusée. Relance Ouimoon après avoir changé le réglage.')
        : tr('Ta position est encore refusée.'));
  }

  Future<void> _allow() async {
    final access = _access;
    if (access == LocationAccess.denied) return _look(ask: true);
    final opened = await openLocationSettings(access ?? LocationAccess.denied);
    if (!opened && mounted) {
      setState(() => _notice = tr('Ouvre les réglages du téléphone, puis Applications, Ouimoon Chauffeur, Autorisations, Position.'));
    }
  }

  static List<String> _steps(BrowserDevice device) => switch (device) {
    BrowserDevice.iphoneApp => [
      tr('Ouvre l’app Réglages de ton iPhone, puis « Confidentialité et sécurité », puis « Service de localisation ». Active-le.'),
      tr('Plus bas dans cette liste, touche « Sites web Safari », puis « Lorsque l’app est active ».'),
      tr('Reviens ici et touche « J’ai autorisé ». Si l’iPhone pose la question, touche « Autoriser ».'),
    ],
    BrowserDevice.iphoneBrowser => [
      tr('Ouvre l’app Réglages de ton iPhone, puis « Confidentialité et sécurité », puis « Service de localisation ». Active-le.'),
      tr('Plus bas dans cette liste, touche le navigateur que tu utilises (pour Safari : « Sites web Safari »), puis « Lorsque l’app est active ».'),
      tr('Reviens ici et touche « J’ai autorisé ». Si l’iPhone pose la question, touche « Autoriser ».'),
    ],
    BrowserDevice.androidApp => [
      tr('Garde le doigt sur l’icône Ouimoon de ton écran d’accueil, puis touche « Infos sur l’appli ».'),
      tr('Touche « Autorisations », puis « Position », puis autorise.'),
      tr('Reviens ici et touche « J’ai autorisé ».'),
    ],
    BrowserDevice.androidBrowser || BrowserDevice.computer => [
      tr('Touche l’icône à gauche de l’adresse du site, en haut.'),
      tr('Ouvre « Autorisations », puis autorise « Position ».'),
      tr('Reviens ici et touche « J’ai autorisé ».'),
    ],
  };

  @override
  Widget build(BuildContext context) {
    final access = _access;
    if (access == LocationAccess.granted) return widget.child;
    if (access == null) return Center(child: Semantics(label: tr('Chargement'), child: const CircularProgressIndicator()));
    final theme = Theme.of(context);
    final serviceOff = access == LocationAccess.serviceOff;
    final browser = access == LocationAccess.deniedForever ? locationBrowser : null;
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
          if (browser != null) ...[
            for (final (i, step) in _steps(browser).indexed)
              Padding(padding: const EdgeInsets.only(bottom: 12), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 28, child: Text('${i + 1}.', style: theme.textTheme.titleMedium)),
                Expanded(child: Text(step, style: theme.textTheme.bodyLarge)),
              ])),
            const SizedBox(height: 8),
          ] else ...[
            FilledButton(onPressed: _busy ? null : _allow, child: Text(button)),
            const SizedBox(height: 8),
          ],
          if (_notice != null) ...[
            Semantics(liveRegion: true, child: Text(_notice!, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium)),
            const SizedBox(height: 12),
          ],
          if (browser == null) OutlinedButton(onPressed: _busy ? null : _tryAgain, child: Text(tr('J’ai autorisé')))
          else ...[
            FilledButton(onPressed: _busy ? null : _tryAgain, child: Text(_busy ? tr('Vérification…') : tr('J’ai autorisé'))),
            if (_notice != null) ...[
              const SizedBox(height: 8),
              OutlinedButton(onPressed: _busy ? null : restartPage, child: Text(tr('Relancer Ouimoon'))),
            ],
          ],
        ],
      )),
    )));
  }
}
