import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/app_variant.dart';
import '../../../core/config/local_api_configuration.dart';
import '../../../core/presentation/theme_choice.dart';
import '../../../core/presentation/waka_page.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../payments/presentation/wallet_page.dart';
import '../../drivers/presentation/driver_access_page.dart';
import '../../drivers/presentation/driver_application_page.dart';
import '../../privacy/presentation/my_data_page.dart';
import '../../referrals/presentation/referral_page.dart';
import '../../rides/presentation/city_ride_page.dart';
import '../../rides/presentation/driver_ride_page.dart';
import '../../voyages/presentation/voyages_page.dart';
import '../application/login_flow.dart';
import '../data/login_client.dart';
import '../data/login_models.dart';
import '../data/platform_login_store.dart';
import '../data/profile_models.dart';
import '../../../core/presentation/language_choice.dart';
import 'invitation_code.dart';

class SignInPage extends StatefulWidget {
  const SignInPage({super.key, this.flow});
  final LoginFlow? flow;
  @override
  State<SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends State<SignInPage> {
  final _profileName = TextEditingController();
  late final LoginFlow _flow =
      widget.flow ??
      LoginFlow(
        LoginClient(LocalApiConfiguration.fromDefines()),
        platformLoginStore(),
      );
  Timer? _clock;
  @override
  void initState() {
    super.initState();
    _flow.initialize().then((_) {
      if (mounted) {
        _profileName.text = _flow.profile?.displayName ?? '';
        setState(() {});
      }
    });
    _clock = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    _profileName.dispose();
    if (widget.flow == null) _flow.dispose();
    super.dispose();
  }

  String? get _error => switch (_flow.failure) {
    LoginFailure.invalid => tr('Vérifie les informations saisies.'),
    LoginFailure.denied => tr('La session n’est plus acceptée. Recommence la connexion.'),
    LoginFailure.conflict => tr('Cette demande ne correspond pas à l’état du compte. Recommence la connexion.'),
    LoginFailure.limited =>
      tr('Trop de tentatives rapprochées. Patiente avant de réessayer.'),
    LoginFailure.unavailable =>
      tr('Connexion momentanément indisponible. Réessaie plus tard.'),
    LoginFailure.uncertain => tr('La réponse n’est pas arrivée. Réessaie la même demande pour retrouver son résultat.'),
    LoginFailure.invalidResponse =>
      tr('La réponse n’a pas pu être vérifiée. Réessaie la même demande.'),
    LoginFailure.storage =>
      tr('Le stockage protégé est indisponible. Réessaie avant de poursuivre.'),
    LoginFailure.alreadyLinked => tr('Ce compte a déjà son propre moyen de connexion de ce type.'),
    LoginFailure.passwordRefused => tr('Ce mot de passe est refusé. Choisis-en un plus long et moins courant.'),
    LoginFailure.emailUnavailable => tr('L’envoi des e-mails n’est pas encore ouvert. Utilise Google pour l’instant.'),
    LoginFailure.paused => tr('Les nouveaux comptes sont en pause pour le moment. Réessaie plus tard. Si tu as déjà un compte, connecte-toi.'),
    null => null,
  };

  /// The session is good and only the profile was not read (a cut in the network): the page says it, and its button reads it
  /// again. Founder, 22 December 2026: no word here may promise or deny what the application does.
  bool get _profileUnread => _flow.account != null && _flow.confirmedNow && !_flow.locallyExpired && _flow.profileGateway != null &&
      _flow.profile == null && _flow.pendingProfile == null;

  String? get _profileError => _profileUnread ? null : switch (_flow.profileFailure) {
    ProfileFailure.denied => tr('La session est refusée. Les informations locales de connexion ont été effacées.'),
    ProfileFailure.versionConflict => tr('Le profil a changé depuis sa lecture. Relis-le avant de décider quoi faire.'),
    ProfileFailure.keyReused => tr('La demande enregistrée ne correspond plus à la réponse du serveur. Relis le profil avant de continuer.'),
    ProfileFailure.replayExpired => tr('La reprise de cette demande a expiré. Relis le profil et choisis ensuite une nouvelle modification.'),
    ProfileFailure.unavailable => tr('Le profil est momentanément indisponible. Réessaie plus tard.'),
    ProfileFailure.uncertain => tr('La réponse est incertaine. Réessaie la même demande pour retrouver son résultat.'),
    ProfileFailure.invalidResponse => tr('La réponse du profil n’a pas pu être vérifiée. Relis-le avant de continuer.'),
    ProfileFailure.storage => tr('Le stockage protégé n’a pas accepté la demande. Aucune modification n’a été envoyée.'),
    ProfileFailure.invalid => tr('Cette action sur le profil ne peut pas être effectuée maintenant.'),
    ProfileFailure.rejected => tr('Le serveur a refusé ce nom sans l’enregistrer. Le profil a été relu ; choisis un autre nom.'),
    null => null,
  };

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _flow,
    builder: (context, _) {
      return WakaPage(
        busy: _flow.busy,
        title: tr('Connexion'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_flow.session != null) ...[
              Text(
                _flow.logoutPending
                    ? tr('Déconnexion à terminer')
                    : _flow.cleanupPending
                    ? tr('Connexion refusée')
                    : !_flow.sessionSaved
                    ? tr('Enregistrement à terminer')
                    : _flow.locallyExpired
                    ? tr('Connexion expirée')
                    : _flow.confirmedNow
                    ? tr('Connexion confirmée')
                    : tr('Connexion enregistrée'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              Text(
                _flow.logoutPending
                    ? tr('La déconnexion du serveur attend une confirmation. Réessaie lorsque le réseau est disponible.')
                    : _flow.cleanupPending
                    ? tr('Le serveur refuse cette session. Son effacement du stockage protégé reste à terminer.')
                    : !_flow.sessionSaved
                    ? tr('La session n’a pas pu être enregistrée de façon protégée.')
                    : _profileUnread
                    ? tr('Ton profil n’a pas pu être lu. Vérifie ta connexion, puis réessaie.')
                    : _flow.account != null
                    ? tr('Ton compte est actif.')
                    : _flow.confirmedNow && !_flow.locallyExpired
                    ? tr('La connexion a été confirmée. Vérifie ton compte pour retrouver son état et ton accès client.')
                    : tr('La session est enregistrée, mais ton compte n’est pas encore confirmé. Vérifie-le avant toute utilisation.'),
              ),
              const SizedBox(height: 20),
              if (_flow.cleanupPending && !_flow.logoutPending)
                FilledButton(
                  onPressed: _flow.busy ? null : _flow.retrySessionCleanup,
                  child: Text(tr('Terminer l’effacement local')),
                ),
              if (!_flow.sessionSaved &&
                  !_flow.logoutPending &&
                  !_flow.cleanupPending)
                FilledButton(
                  onPressed: _flow.busy ? null : _flow.retrySessionStorage,
                  child: Text(tr('Réessayer l’enregistrement')),
                ),
              if (_flow.sessionSaved &&
                  !_flow.logoutPending &&
                  !_flow.cleanupPending)
                FilledButton(
                  onPressed: _flow.busy ? null : _flow.checkAccount,
                  child: Text(
                    _profileUnread
                        ? tr('Réessayer')
                        : _flow.account != null
                        ? tr('Actualiser mon compte')
                        : _flow.failure != null
                        ? tr('Réessayer la vérification du compte')
                        : tr('Vérifier mon compte'),
                  ),
                ),
              if (!_flow.cleanupPending || _flow.logoutPending)
                OutlinedButton.icon(
                  onPressed: _flow.busy ? null : () async {
                    forgetScannedCode();
                    await _flow.revoke();
                  },
                  icon: const Icon(Icons.logout),
                  label: Text(
                    _flow.logoutPending
                        ? tr('Réessayer la déconnexion')
                        : tr('Se déconnecter'),
                  ),
                ),
              if (_flow.confirmedNow && !_flow.logoutPending && !_flow.cleanupPending && appVariant.drives && _flow.applicationGateway != null)
                TextButton.icon(
                  onPressed: _flow.busy
                      ? null
                      : () => Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(builder: (_) => DriverApplicationPage(flow: _flow)),
                        ),
                  icon: const Icon(Icons.badge_outlined),
                  label: Text(tr('Mon dossier chauffeur')),
                ),
              if (_flow.confirmedNow && !_flow.logoutPending && !_flow.cleanupPending && _flow.gateway is VoyageGateway)
                TextButton.icon(
                  onPressed: _flow.busy
                      ? null
                      : () => Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(builder: (_) => VoyagesPage(login: _flow)),
                        ),
                  icon: const Icon(Icons.route_outlined),
                  label: Text(tr('Voyage entre villes')),
                ),
              if (_flow.confirmedNow && !_flow.logoutPending && !_flow.cleanupPending && appVariant.rides && _flow.gateway is RideGateway)
                TextButton.icon(
                  onPressed: _flow.busy
                      ? null
                      : () => Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(builder: (_) => CityRidePage(login: _flow)),
                        ),
                  icon: const Icon(Icons.local_taxi_outlined),
                  label: Text(tr('Course en ville')),
                ),
              if (_flow.confirmedNow && !_flow.logoutPending && !_flow.cleanupPending && appVariant.drives && _flow.gateway is DriverRideGateway)
                TextButton.icon(
                  onPressed: _flow.busy
                      ? null
                      : () => Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(builder: (_) => DriverRidePage(login: _flow)),
                        ),
                  icon: const Icon(Icons.drive_eta_outlined),
                  label: Text(tr('Conduire')),
                ),
              if (_flow.confirmedNow && !_flow.logoutPending && !_flow.cleanupPending && _flow.gateway is PaymentGateway)
                TextButton.icon(
                  onPressed: _flow.busy
                      ? null
                      : () => Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(builder: (_) => WalletPage(login: _flow)),
                        ),
                  icon: const Icon(Icons.account_balance_wallet_outlined),
                  label: Text(tr('Mon argent')),
                ),
              if (_flow.confirmedNow && !_flow.logoutPending && !_flow.cleanupPending && _flow.gateway is PrivacyGateway)
                TextButton.icon(
                  onPressed: _flow.busy
                      ? null
                      : () => Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(builder: (_) => MyDataPage(login: _flow)),
                        ),
                  icon: const Icon(Icons.privacy_tip_outlined),
                  label: Text(tr('Mes données')),
                ),
              if (_flow.confirmedNow && !_flow.logoutPending && !_flow.cleanupPending && _flow.gateway is ReferralGateway)
                TextButton.icon(
                  onPressed: _flow.busy
                      ? null
                      : () => Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(builder: (_) => ReferralPage(login: _flow)),
                        ),
                  icon: const Icon(Icons.card_giftcard_outlined),
                  label: Text(tr('Parrainage')),
                ),
              if (_flow.confirmedNow && !_flow.logoutPending && !_flow.cleanupPending && appVariant.drives && _flow.gateway is DriverAccessGateway)
                TextButton.icon(
                  onPressed: _flow.busy
                      ? null
                      : () => Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(builder: (_) => DriverAccessPage(login: _flow)),
                        ),
                  icon: const Icon(Icons.directions_car_outlined),
                  label: Text(tr('Mon accès chauffeur')),
                ),
              if (_flow.confirmedNow && !_flow.logoutPending && !_flow.cleanupPending && _flow.profileGateway != null && !_profileUnread) ...[
                const Divider(height: 32),
                Text(tr('Mon profil'), style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                if (_flow.profile == null)
                  Text(tr('Le profil n’est pas chargé. Relis-le avant de le modifier.')),
                if (_flow.profile != null) ...[
                  TextFormField(
                    controller: _profileName,
                    maxLength: 80,
                    maxLines: 1,
                    readOnly: _flow.busy || !_flow.canEditProfile || _flow.pendingProfile != null,
                    decoration: InputDecoration(labelText: tr('Nom complet')),
                  ),
                  Text(appVariant == AppVariant.driver
                      ? tr('Tes clients voient ton prénom. Il ne change ni ton adresse ni tes droits.')
                      : tr('Ton chauffeur voit seulement ton prénom ou ton surnom. Le changer ne modifie ni ton adresse ni tes droits.')),
                ],
                if (_flow.profileNeedsReview || _flow.profile == null)
                  OutlinedButton(onPressed: _flow.busy ? null : () async { await _flow.refreshProfile(); if (mounted) _profileName.text = _flow.profile?.displayName ?? ''; }, child: Text(tr('Relire mon profil'))),
                if (_flow.pendingProfile != null) ...[
                  // No abandon here: a read cannot prove that an uncertain change has finished.
                  Text(tr('Une demande enregistrée attend une reprise. Son résultat doit être connu avant toute nouvelle modification.')),
                  FilledButton(onPressed: _flow.busy ? null : () async { await _flow.resumeProfile(); if (mounted) _profileName.text = _flow.profile?.displayName ?? ''; }, child: Text(tr('Reprendre la demande'))),
                ],
                if (_flow.profile != null && _flow.pendingProfile == null)
                  Wrap(spacing: 8, children: [
                  FilledButton(onPressed: _flow.busy || !_flow.canEditProfile ? null : () async { await _flow.saveDisplayName(_profileName.text); if (mounted) _profileName.text = _flow.profile?.displayName ?? ''; }, child: Text(tr('Enregistrer le nom'))),
                  ]),
              ],
              if (_flow.confirmedNow && !_flow.logoutPending && !_flow.cleanupPending) ...[
                const Divider(height: 32),
                Text(tr('Apparence'), style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 12),
                ValueListenableBuilder<WakaThemeChoice>(
                  valueListenable: wakaThemeChoice,
                  builder: (context, choice, _) => SegmentedButton<WakaThemeChoice>(
                    segments: [for (final c in WakaThemeChoice.values) ButtonSegment(value: c, label: Text(c.label))],
                    selected: {choice},
                    showSelectedIcon: false,
                    onSelectionChanged: (s) => chooseTheme(s.first),
                  ),
                ),
              ],
            ] else ...[
              Text(
                tr('Connecte-toi à Ouimoon'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                tr('Reviens à l’accueil pour te connecter avec ton adresse e-mail et ton mot de passe, ou avec Google.'),
              ),
              if (!_flow.ready && !_flow.busy) ...[
                const SizedBox(height: 20),
                OutlinedButton(
                  onPressed: _flow.initialize,
                  child: Text(tr('Réessayer le stockage protégé')),
                ),
              ],
            ],
            if (_flow.busy)
              Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: LinearProgressIndicator(
                  semanticsLabel: tr('Demande en cours'),
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Semantics(liveRegion: true, child: Text(_error!)),
              ),
            if (_flow.notice != null)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Semantics(liveRegion: true, child: Text(_flow.notice!)),
              ),
            if (_profileError != null)
              Padding(padding: const EdgeInsets.only(top: 16), child: Semantics(liveRegion: true, child: Text(_profileError!))),
          ],
        ),
      );
    },
  );
}
