import 'package:flutter/material.dart';

import '../../../core/platform/browser_location.dart';
import '../../../core/presentation/language_choice.dart';
import '../data/connection_zone.dart';
import 'location_gate.dart';

/// Founder, 16 December 2026 (« c'est bien beau de dire ce qui bloque mais faut permettre à la personne de le réparer »):
/// the pages that repair a refused permission. No website may open the phone's settings, so a browser gets the steps
/// written for this very phone; the Android app opens the settings itself.

/// The steps, numbered.
class PermissionSteps extends StatelessWidget {
  const PermissionSteps(this.steps, {super.key});
  final List<String> steps;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    for (final (i, step) in steps.indexed)
      Padding(padding: const EdgeInsets.only(bottom: 12), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 28, child: Text('${i + 1}.', style: Theme.of(context).textTheme.titleMedium)),
        Expanded(child: Text(step, style: Theme.of(context).textTheme.bodyLarge)),
      ])),
  ]);
}

List<String> notificationSteps(BrowserDevice device) => switch (device) {
  BrowserDevice.iphoneApp || BrowserDevice.iphoneBrowser => [
    tr('Ouvre l’app Réglages de ton iPhone, puis « Notifications », puis « Ouimoon ».'),
    tr('Active « Autoriser les notifications ».'),
    tr('Reviens ici et touche « J’ai autorisé ».'),
  ],
  BrowserDevice.androidApp => [
    tr('Garde le doigt sur l’icône Ouimoon de ton écran d’accueil, puis touche « Infos sur l’appli ».'),
    tr('Touche « Notifications », puis autorise.'),
    tr('Reviens ici et touche « J’ai autorisé ».'),
  ],
  BrowserDevice.androidBrowser || BrowserDevice.computer => [
    tr('Touche l’icône à gauche de l’adresse du site, en haut.'),
    tr('Ouvre « Autorisations », puis autorise « Notifications ».'),
    tr('Reviens ici et touche « J’ai autorisé ».'),
  ],
};

List<String> cameraSteps(BrowserDevice device) => switch (device) {
  BrowserDevice.iphoneApp || BrowserDevice.iphoneBrowser => [
    tr('Ouvre l’app Réglages de ton iPhone, puis « Apps », puis « Safari » (ou le navigateur que tu utilises).'),
    tr('Touche « Appareil photo », puis « Autoriser ».'),
    tr('Reviens ici et touche « J’ai autorisé ».'),
  ],
  BrowserDevice.androidApp => [
    tr('Garde le doigt sur l’icône Ouimoon de ton écran d’accueil, puis touche « Infos sur l’appli ».'),
    tr('Touche « Autorisations », puis « Appareil photo », puis autorise.'),
    tr('Reviens ici et touche « J’ai autorisé ».'),
  ],
  BrowserDevice.androidBrowser || BrowserDevice.computer => [
    tr('Touche l’icône à gauche de l’adresse du site, en haut.'),
    tr('Ouvre « Autorisations », puis autorise « Appareil photo ».'),
    tr('Reviens ici et touche « J’ai autorisé ».'),
  ],
};

/// Where the notifications are allowed again. [check] really tries them; true closes the page.
Future<bool> openNotificationHelp(BuildContext context, Future<bool> Function() check) =>
    _open(context, PermissionHelpPage(title: tr('Autoriser les notifications'), steps: notificationSteps, check: check,
        path: tr('Ouvre les réglages du téléphone, puis Applications, Ouimoon, Notifications.')));

/// Where the camera is allowed again; true once the person says so: the caller opens the camera, the only real proof.
Future<bool> openCameraHelp(BuildContext context) =>
    _open(context, PermissionHelpPage(title: tr('Autoriser la caméra'), steps: cameraSteps, check: () async => true,
        path: tr('Ouvre les réglages du téléphone, puis Applications, Ouimoon, Autorisations, Appareil photo.')));

Future<bool> _open(BuildContext context, PermissionHelpPage page) async =>
    await Navigator.of(context).push<bool>(MaterialPageRoute<bool>(builder: (_) => page)) ?? false;

class PermissionHelpPage extends StatefulWidget {
  const PermissionHelpPage({super.key, required this.title, required this.steps, required this.path, required this.check});
  final String title;
  final List<String> Function(BrowserDevice device) steps;
  /// Where it is in the phone's settings, when the app could not open them itself.
  final String path;
  final Future<bool> Function() check;
  @override
  State<PermissionHelpPage> createState() => _PermissionHelpPageState();
}

class _PermissionHelpPageState extends State<PermissionHelpPage> {
  bool _busy = false;
  String? _notice;

  Future<void> _tryAgain() async {
    if (_busy) return;
    setState(() { _busy = true; _notice = null; });
    final allowed = await widget.check();
    if (!mounted) return;
    if (allowed) return Navigator.of(context).pop(true);
    setState(() {
      _busy = false;
      _notice = locationBrowser != null
          ? tr('Les notifications sont encore bloquées. Relance Ouimoon après avoir changé le réglage.')
          : tr('Les notifications sont encore bloquées.');
    });
  }

  Future<void> _settings() async {
    // The app's own page in the phone's settings: every permission is there.
    final opened = await openLocationSettings(LocationAccess.deniedForever);
    if (!opened && mounted) {
      setState(() => _notice = widget.path);
    }
  }

  @override
  Widget build(BuildContext context) {
    final browser = locationBrowser, theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: SafeArea(child: Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24),
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440), child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (browser != null) ...[
              PermissionSteps(widget.steps(browser)),
              const SizedBox(height: 8),
              FilledButton(onPressed: _busy ? null : _tryAgain, child: Text(_busy ? tr('Vérification…') : tr('J’ai autorisé'))),
            ] else ...[
              FilledButton(onPressed: _busy ? null : _settings, child: Text(tr('Ouvrir les réglages'))),
              const SizedBox(height: 8),
              OutlinedButton(onPressed: _busy ? null : _tryAgain, child: Text(tr('J’ai autorisé'))),
            ],
            if (_notice != null) ...[
              const SizedBox(height: 12),
              Semantics(liveRegion: true, child: Text(_notice!, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium)),
              if (browser != null) ...[
                const SizedBox(height: 8),
                OutlinedButton(onPressed: restartPage, child: Text(tr('Relancer Ouimoon'))),
              ],
            ],
          ],
        )),
      ))),
    );
  }
}

/// Where the position is allowed again; true once the phone gives it. [driving]: said to a driver.
Future<bool> openLocationHelp(BuildContext context, {bool driving = false}) async =>
    await Navigator.of(context).push<bool>(MaterialPageRoute<bool>(builder: (_) => Scaffold(
        appBar: AppBar(title: Text(tr('Autoriser ma position'))),
        body: LocationGate(driving: driving, child: const _Allowed())))) ?? false;

class _Allowed extends StatefulWidget {
  const _Allowed();
  @override
  State<_Allowed> createState() => _AllowedState();
}

class _AllowedState extends State<_Allowed> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) Navigator.of(context).pop(true); });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
