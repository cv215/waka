import 'package:flutter/material.dart';

import '../../../core/platform/browser_location.dart';
import '../data/connection_zone.dart';
import '../../../core/presentation/language_choice.dart';
import 'permission_help.dart';

/// Founder, 7 December 2026: « le partage de position des chauffeurs est obligatoire ». While the phone's location is
/// off or refused, the driving screen is replaced by this one; the other tabs (Voyages, Activité, Compte) stay open.
/// It looks again each time the person comes back to the app (from the settings, say).
///
/// Founder, 16 December 2026: « je n'arrive pas à ouvrir les réglages en appuyant sur ouvrir les réglages ». No website may
/// open the phone's settings: in a browser the steps for this very phone are written instead of that button, and
/// « J'ai autorisé » really reads the position.
class LocationGate extends StatefulWidget {
  const LocationGate({super.key, required this.child, this.driving = true, this.onClosed});
  final Widget child;
  /// False for a client who repairs his position: nothing is said of driving.
  final bool driving;
  /// True when this page takes the place of [child]: what the driving screen alone would say is said elsewhere.
  final ValueChanged<bool>? onClosed;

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
    if (!mounted) return;
    setState(() { _access = access; _busy = false; });
    widget.onClosed?.call(access != LocationAccess.granted);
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
      _ => (widget.driving ? tr('Autorise ta position pour conduire') : tr('Autorise ta position'), tr('Autoriser la position')),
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
          Text(!widget.driving ? tr('Elle sert à trouver ton point de départ, à te montrer la voiture qui arrive et, à la fin, à confirmer que tu es bien arrivé.')
              : tr('Pour conduire avec Ouimoon, ta position est obligatoire : elle sert à te proposer les clients près de toi et à les guider jusqu’à toi. Sans elle, tu gardes tes voyages, ton activité et ton compte.'),
              textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 24),
          if (browser != null) ...[
            PermissionSteps(locationSteps(browser, locationWebBrowser, Uri.base.host)),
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

/// The browser's own name, as its icon shows it.
String _browserName(WebBrowser browser) => switch (browser) {
  WebBrowser.safari => 'Safari',
  WebBrowser.chrome => 'Chrome',
  WebBrowser.firefox => 'Firefox',
  WebBrowser.edge => 'Edge',
  WebBrowser.samsung => 'Samsung Internet',
  WebBrowser.opera => 'Opera',
  WebBrowser.inApp || WebBrowser.other => tr('ton navigateur'),
};

/// Founder, 16 December 2026, then 18 December (« je veux aussi que le guide pour le partage de position s'adapte »):
/// the steps that allow the position again, written for this phone and this browser. A website cannot open the
/// settings: the steps name the menus. The words between « » are the ones the makers' own help pages give (checked on
/// 18 December 2026); where they give none, the step says what to do without quoting a word nobody has seen.
List<String> locationSteps(BrowserDevice device, WebBrowser browser, String site) {
  final name = _browserName(browser);
  final iphoneService = tr('Ouvre l’app Réglages de ton iPhone, puis « Confidentialité et sécurité », puis « Service de localisation ». Active-le.');
  final iphoneBack = tr('Reviens ici et touche « J’ai autorisé ». Si l’iPhone pose la question, touche « Autoriser ».');
  final androidService = tr('Vérifie que la localisation du téléphone est activée : fais glisser le haut de l’écran vers le bas deux fois et touche « Position » (ou « Localisation »).');
  final androidApp = tr('Si {browser} n’a pas le droit lui-même : ouvre les Paramètres du téléphone, puis « Applications », « {browser} », « Autorisations », « Position » (ou « Localisation »), et autorise-la quand l’appli est utilisée.',
      {'browser': name});
  final back = tr('Reviens ici et touche « J’ai autorisé ».');
  return switch ((device, browser)) {
    // The browser of Facebook or Instagram follows that app: the page is opened in a real browser instead.
    (BrowserDevice.iphoneBrowser, WebBrowser.inApp) => [
      tr('Tu es dans le navigateur d’une autre app (Facebook, Instagram…). Touche les trois points ou le bouton de partage, puis choisis d’ouvrir la page dans Safari.'),
      tr('Dans Safari, touche « Autoriser » quand la question de la position s’affiche.'),
    ],
    (BrowserDevice.androidBrowser, WebBrowser.inApp) => [
      tr('Tu es dans le navigateur d’une autre app (Facebook, Instagram…). Touche les trois points en haut, puis choisis d’ouvrir la page dans Chrome.'),
      tr('Dans Chrome, touche « Autoriser » quand la question de la position s’affiche.'),
    ],
    // The site on the iPhone's home screen, and Safari: the system's « Sites web Safari ».
    (BrowserDevice.iphoneApp, _) => [
      iphoneService,
      tr('Plus bas dans cette liste, touche « Sites web Safari », choisis « Lorsque l’app est active » et active « Position exacte ».'),
      iphoneBack,
    ],
    (BrowserDevice.iphoneBrowser, WebBrowser.safari) => [
      iphoneService,
      tr('Plus bas dans cette liste, touche « Sites web Safari », choisis « Lorsque l’app est active » et active « Position exacte ».'),
      tr('Toujours refusé ? Dans Safari, touche le bouton à gauche de l’adresse du site, ouvre les réglages du site web et autorise la position.'),
      iphoneBack,
    ],
    (BrowserDevice.iphoneBrowser, WebBrowser.chrome || WebBrowser.firefox || WebBrowser.edge || WebBrowser.opera) => [
      iphoneService,
      tr('Plus bas dans cette liste, touche « {browser} », choisis « Lorsque l’app est active » et active « Position exacte ».', {'browser': name}),
      iphoneBack,
    ],
    (BrowserDevice.iphoneBrowser, _) => [
      iphoneService,
      tr('Plus bas dans cette liste, touche le navigateur que tu utilises (pour Safari : « Sites web Safari »), puis « Lorsque l’app est active ».'),
      iphoneBack,
    ],
    // The site installed on Android's home screen: its own page in the settings, else the browser that installed it.
    (BrowserDevice.androidApp, _) => [
      androidService,
      tr('Garde le doigt sur l’icône Ouimoon de ton écran d’accueil, puis touche « Infos sur l’appli ».'),
      tr('Touche « Autorisations », puis « Position », puis autorise.'),
      tr('Si « Position » n’y est pas : ouvre {site} dans {browser}, touche l’icône à gauche de l’adresse, puis autorise la position.',
          {'site': site, 'browser': name}),
      back,
    ],
    (BrowserDevice.androidBrowser, WebBrowser.chrome) => [
      androidService,
      tr('Dans Chrome, touche l’icône à gauche de l’adresse du site (ou ⋮ puis « Commandes du site »), puis « Autorisations », et autorise « Position ».'),
      androidApp,
      back,
    ],
    (BrowserDevice.androidBrowser, WebBrowser.samsung) => [
      androidService,
      tr('Dans Samsung Internet, touche le cadenas à gauche de l’adresse du site et autorise la localisation.'),
      androidApp,
      back,
    ],
    (BrowserDevice.androidBrowser, WebBrowser.firefox) => [
      androidService,
      tr('Dans Firefox, touche ⋮, puis « Paramètres », puis « Paramètres des sites », et autorise la position pour {site}.', {'site': site}),
      androidApp,
      back,
    ],
    (BrowserDevice.androidBrowser, WebBrowser.opera) => [
      androidService,
      tr('Dans Opera, ouvre le menu, puis « Paramètres », « Confidentialité » et « Paramètres du site », et autorise la position. Si la position reste fausse, désactive « Économies de données ».'),
      androidApp,
      back,
    ],
    (BrowserDevice.androidBrowser, _) => [
      androidService,
      tr('Touche l’icône à gauche de l’adresse du site, puis ouvre les autorisations et autorise la position.'),
      androidApp,
      back,
    ],
    (BrowserDevice.computer, WebBrowser.edge) => [
      tr('Clique sur le cadenas à gauche de l’adresse du site, puis « Autorisations pour ce site », et mets « Emplacement » sur « Autoriser ».'),
      tr('Si l’ordinateur ne donne toujours pas de position, active sa localisation dans ses réglages de confidentialité.'),
      tr('Reviens ici et clique sur « J’ai autorisé ».'),
    ],
    (BrowserDevice.computer, WebBrowser.firefox) => [
      tr('Clique sur l’icône des autorisations à gauche de l’adresse du site, puis retire le blocage de « Accéder à votre position ».'),
      tr('Si l’ordinateur ne donne toujours pas de position, active sa localisation dans ses réglages de confidentialité.'),
      tr('Reviens ici et clique sur « J’ai autorisé ».'),
    ],
    (BrowserDevice.computer, WebBrowser.safari) => [
      tr('Dans le menu « Safari », ouvre « Réglages », puis « Sites web », puis « Emplacement », et mets {site} sur « Autoriser ».', {'site': site}),
      tr('Si l’ordinateur ne donne toujours pas de position, active sa localisation dans ses réglages de confidentialité.'),
      tr('Reviens ici et clique sur « J’ai autorisé ».'),
    ],
    (BrowserDevice.computer, _) => [
      tr('Clique sur l’icône à gauche de l’adresse du site, puis « Paramètres des sites », et mets « Position » sur « Autoriser ».'),
      tr('Si l’ordinateur ne donne toujours pas de position, active sa localisation dans ses réglages de confidentialité.'),
      tr('Reviens ici et clique sur « J’ai autorisé ».'),
    ],
  };
}
