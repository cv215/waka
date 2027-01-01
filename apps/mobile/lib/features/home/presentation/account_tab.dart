/// The Compte tab of [HomeShell], and the sheet that sends a client to the driver app.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/app_variant.dart';
import '../../../core/platform/ringtone.dart' as ringtone;
import '../../../core/presentation/app_lock.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/language_step.dart';
import '../../../core/presentation/theme_choice.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../drivers/presentation/driver_guide_page.dart';
import '../../drivers/presentation/driver_hub_page.dart';
import '../../help/presentation/help_page.dart';
import '../../identity/data/account_email_models.dart';
import '../../identity/data/contact_number_models.dart';
import '../../identity/data/driver_access_models.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/profile_models.dart';
import '../../identity/presentation/account_email_page.dart';
import '../../identity/presentation/contact_number_page.dart';
import '../../identity/presentation/identity_video_page.dart';
import '../../identity/presentation/invitation_code.dart';
import '../../identity/presentation/sign_in_methods_page.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../payments/presentation/held_money.dart';
import '../../payments/presentation/wallet_page.dart';
import '../../privacy/presentation/my_data_page.dart';
import '../../referrals/presentation/referral_page.dart';
import '../../notifications/presentation/notifications_page.dart';
import '../../offers/presentation/offers_page.dart';
import '../../referrals/presentation/sponsor_code.dart';
import '../../rides/presentation/driver_ride_page.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../rides/presentation/car_pictures.dart';

/// Compte: who you are, then each part of the account in one list; signing out returns to the first screen. Step 7: a
/// driver sees his profile in service under his name and « Mon profil chauffeur »; the balance stands beside « Mon argent ».
class AccountTab extends StatefulWidget {
  const AccountTab({super.key, required this.login, this.visit = 1, this.playRingtone = ringtone.playRingtone,
      this.ringtones = ringtone.ringtonesPlay});
  final LoginFlow login;
  /// A new value reads the driver state and the balance again; the rows stay as they are meanwhile. 0: built behind another
  /// tab, not opened yet.
  final int visit;
  /// Plays a ringtone of the list, given its index: heard when it is chosen.
  final void Function(int index) playRingtone;
  /// False where the five ringtones cannot play: no row offers a choice that would change nothing.
  final bool ringtones;
  @override
  State<AccountTab> createState() => _AccountTabState();
}

class _AccountTabState extends State<AccountTab> {
  LoginFlow get login => widget.login;
  DriverAccessView? _access;
  int? _balance;
  /// Paid as a client and not received by anybody yet: beside the balance, never in it.
  int _heldXaf = 0;
  NicknameView? _nickname;
  /// K81: the account's own address. Null (older server, no answer, no address): nothing is shown.
  AccountEmail? _email;
  /// K109: a sponsor's code can still be given. False without an answer: no row.
  bool _sponsorOpen = false;
  /// K100: the number the team can call this person back on. Null (older server, no answer): no row.
  ContactNumber? _number;

  @override
  void initState() {
    super.initState();
    unawaited(ringtone.loadRingtoneChoice());
    _load();
  }

  @override
  void didUpdateWidget(AccountTab old) {
    super.didUpdateWidget(old);
    if (old.visit != widget.visit) _load();
  }

  /// Both only decorate the list: without them, the rows stay as they are.
  Future<void> _load() async {
    final gateway = login.gateway, session = login.session, client = login.clientInstance;
    if (session == null || client == null) return;
    Future<void> access() async {
      if (gateway is! DriverAccessGateway) return;
      try {
        final access = await (gateway as DriverAccessGateway).driverAccess(session, client);
        if (mounted) setState(() => _access = access);
      } on PhotoProblem {
        // Unknown access: « Devenir chauffeur » stays.
      }
    }
    Future<void> nickname() async {
      if (gateway is! NicknameGateway || !appVariant.rides) return;
      try {
        final nickname = await (gateway as NicknameGateway).nickname(session, client);
        if (mounted) setState(() => _nickname = nickname);
      } on PhotoProblem {
        // The row stays, without the name.
      }
    }
    Future<void> balance() async {
      if (gateway is! PaymentGateway) return;
      try {
        await readWithHeldMoney(login, () => (gateway as PaymentGateway).wallet(session, client), shown: _heldXaf > 0, show: (wallet, held) {
          if (mounted) setState(() { _balance = wallet.creditXaf + wallet.earningsXaf; _heldXaf = held?.totalXaf ?? 0; });
        });
      } on PhotoProblem {
        // No balance shown.
      }
    }
    Future<void> email() async {
      if (gateway is! AccountEmailGateway) return;
      try {
        final email = await (gateway as AccountEmailGateway).accountEmail(session, client);
        if (mounted) setState(() => _email = email);
      } on LoginProblem {
        // What was shown stays.
      }
    }
    Future<void> number() async {
      // Read when somebody comes to see it, not at each opening of the app.
      if (gateway is! ContactNumberGateway || widget.visit == 0) return;
      try {
        final number = await (gateway as ContactNumberGateway).contactNumber(session, client);
        if (mounted) setState(() => _number = number);
      } on PhotoProblem {
        // What was shown stays.
      }
    }
    Future<void> sponsor() async {
      final invitation = await sponsorInvitation(login);
      if (invitation != null && mounted) setState(() => _sponsorOpen = invitation.open);
    }
    // All at once (one wait on a slow network); each row is decorated as soon as its own answer comes.
    await Future.wait([access(), nickname(), balance(), email(), number(), sponsor()]);
  }

  /// « Chauffeur taxi · actif » for an approved driver, null otherwise.
  String? get _driverLine {
    final access = _access;
    if (access == null || access.category == null || access.access == 'none') return null;
    final state = switch (access.access) {
      'active' => tr('actif'),
      'provisional' => tr('accès provisoire'),
      'subscription_required' => tr('abonnement nécessaire'),
      _ => tr('réservations bloquées'),
    };
    return access.category == 'taxi' ? tr('Chauffeur taxi · {state}', {'state': state})
        : tr('Chauffeur particulier · {state}', {'state': state});
  }

  /// « +237 6 50 00 00 00 », and whether the team can write to it on WhatsApp.
  static String _numberLine(ContactNumber kept) => switch (kept.number) {
    null => tr('Pas encore donné'),
    final number when kept.whatsapp == false => tr('{number} (sans WhatsApp)', {'number': shownContactNumber(number)}),
    final number => shownContactNumber(number),
  };

  Future<void> _changeNumber(BuildContext context) async {
    final saved = await askContactNumber(context, login, current: _number);
    if (saved != null && mounted) setState(() => _number = saved);
  }

  void _open(BuildContext context, Widget page) =>
      Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => page)).then((_) { if (mounted) _load(); });

  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: login, builder: (context, _) {
    final theme = Theme.of(context);
    final name = login.profile?.displayName ?? '';
    final initials = name.split(' ').where((w) => w.isNotEmpty).take(2).map((w) => w[0].toUpperCase()).join();
    final gateway = login.gateway;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Compte'))),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 24), children: [
        Row(children: [
          CircleAvatar(radius: 28, backgroundColor: theme.colorScheme.primary, foregroundColor: theme.colorScheme.onPrimary,
              child: Text(initials, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: theme.textTheme.titleLarge),
            if (_driverLine != null)
              Text(_driverLine!, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ])),
          IconButton(tooltip: tr('Changer mon nom'), onPressed: login.busy ? null : () => _rename(context), icon: const Icon(Icons.edit_outlined)),
        ]),
        const SizedBox(height: 16),
        if (_email?.email != null && !_email!.confirmed)
          UnconfirmedEmailNotice(account: _email!, onOpen: (start) => _open(context, AccountEmailPage(login: login, start: start))),
        // Founder, 12 December 2026: the driver sees this first name or nickname, never the full name.
        if (gateway is NicknameGateway && appVariant.rides)
          _row(Icons.record_voice_over_outlined, tr('Comment le chauffeur t’appelle'), () => _editNickname(context), detail: _nickname?.shown),
        if (gateway is PaymentGateway)
          _row(Icons.account_balance_wallet_outlined, tr('Mon argent'), () => _open(context, WalletPage(login: login)),
              detail: _balance == null ? null : francs(_balance!), beside: _heldXaf == 0 ? null : tr('+ {xaf} F en sécurité', {'xaf': _heldXaf})),
        // The client app sends drivers to their own app, with the same account (Uber's « Conduire avec Uber »).
        // On ouimoon.com the client side says nothing of drivers (founder, 7 December 2026: « Plus rien côté client »).
        if (appVariant == AppVariant.client && !inviteDrivers)
          const SizedBox.shrink()
        else if (appVariant == AppVariant.client)
          _row(Icons.directions_car_outlined, tr('Conduire avec Ouimoon'), () => showDriverAppSheet(context))
        else
          _row(Icons.directions_car_outlined, _driverLine == null ? tr('Devenir chauffeur') : tr('Mon profil chauffeur'),
              () => _open(context, DriverHubPage(login: login))),
        // The driver's guide, offline, from sign-up to the first ride (founder, 7 December 2026).
        if (appVariant.drives)
          _row(Icons.menu_book_outlined, tr('Guide du chauffeur'), () => _open(context, DriverGuidePage(login: login))),
        if (gateway is IdentityVideoGateway)
          _row(Icons.badge_outlined, tr('Vérifier mon identité'), () => _open(context,
              // In the driver app the video belongs to the file: it is asked for, never « facultatif ».
              IdentityVideoPage(login: login, forDriver: appVariant == AppVariant.driver))),
        if (gateway is OfferGateway && appVariant.rides)
          _row(Icons.local_offer_outlined, tr('Offres et codes promo'), () => _open(context, OffersPage(login: login))),
        // Founder, 30 December 2026: a tab of its own, gone for good once the code is given or the first ride is paid.
        if (_sponsorOpen)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.person_add_alt_1_outlined),
            title: Text(tr('Code de mon parrain')),
            subtitle: Text(tr('À mettre avant ta première course ou ton premier voyage')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _open(context, SponsorCodePage(login: login)),
          ),
        if (gateway is ReferralGateway)
          _row(Icons.card_giftcard_outlined, tr('Parrainage'), () => _open(context, ReferralPage(login: login))),
        if (_email?.email != null && _email!.confirmed)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.alternate_email),
            title: Text(tr('Adresse e-mail')),
            subtitle: Text(_email!.email!),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(tr('Confirmée'), style: theme.textTheme.bodyMedium), const Icon(Icons.chevron_right),
            ]),
            onTap: () => _open(context, AccountEmailPage(login: login)),
          ),
        if (_number case final kept?)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.chat_outlined),
            title: Text(tr('Numéro WhatsApp')),
            subtitle: Text(_numberLine(kept)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _changeNumber(context),
          ),
        if (gateway is GoogleSignInGateway)
          _row(Icons.key_outlined, tr('Moyens de connexion'), () => _open(context, SignInMethodsPage(login: login))),
        if (gateway is NotificationGateway)
          _row(Icons.notifications_none_outlined, tr('Notifications'), () => _open(context, NotificationsPage(login: login))),
        // Founder, 15 December 2026: the ringtone of the taxi two minutes away, then there, chosen by the passenger.
        if (appVariant.rides && widget.ringtones)
          ValueListenableBuilder<int>(valueListenable: ringtone.ringtoneChoice, builder: (context, choice, _) =>
              _row(Icons.music_note_outlined, tr('Sonnerie d’arrivée du taxi'), () => _ringtone(context),
                  detail: ringtone.ringtoneLabel(choice))),
        const AppLockSwitch(),
        _row(Icons.palette_outlined, tr('Apparence'), () => _appearance(context)),
        _row(Icons.translate, tr('Langue'), () => _language(context), detail: appLanguage.value.label),
        _row(Icons.help_outline, tr('Aide'), () => _open(context, const HelpPage())),
        if (gateway is PrivacyGateway)
          _row(Icons.privacy_tip_outlined, tr('Mes données'), () => _open(context, MyDataPage(login: login))),
        // The authors of the 3D car models (their CC BY licence asks to name them).
        if (carPicturesBase() != null)
          _row(Icons.directions_car_outlined, tr('Crédits des images'), () => launchUrl(carPicturesBase()!.resolve('/voitures-credits.html'),
              mode: LaunchMode.externalApplication)),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.logout, color: theme.colorScheme.error),
          title: Text(tr('Se déconnecter'), style: TextStyle(color: theme.colorScheme.error)),
          onTap: login.busy ? null : () async {
            await forgetThisPhone(login);
            // A shared phone: the scanned code of one person is not the next one's.
            forgetScannedCode();
            await login.revoke();
          },
        ),
      ]),
    );
  });

  Widget _row(IconData icon, String label, VoidCallback onTap, {String? detail, String? beside}) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon),
    title: Text(label),
    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
      if (detail != null)
        Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(detail, style: Theme.of(context).textTheme.bodyMedium),
          if (beside != null) Text(beside, style: Theme.of(context).textTheme.bodySmall),
        ]),
      const Icon(Icons.chevron_right),
    ]),
    onTap: onTap,
  );

  void _appearance(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (context) => ValueListenableBuilder<WakaThemeChoice>(
      valueListenable: wakaThemeChoice,
      builder: (context, choice, _) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(tr('Apparence'), style: Theme.of(context).textTheme.titleLarge)),
        for (final c in WakaThemeChoice.values)
          ListTile(
            leading: Icon(choice == c ? Icons.radio_button_checked : Icons.radio_button_off),
            title: Text(switch (c) {
              WakaThemeChoice.light => tr('Clair (noir et blanc)'),
              WakaThemeChoice.dark => tr('Sombre'),
              WakaThemeChoice.cameroon => tr('Cameroun (vert, rouge, jaune)'),
            }),
            onTap: () => chooseTheme(c),
          ),
        const SizedBox(height: 12),
      ])),
    ),
  );

  /// The five arrival ringtones: a touch plays one and keeps it on this device.
  void _ringtone(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => ValueListenableBuilder<int>(
      valueListenable: ringtone.ringtoneChoice,
      builder: (context, choice, _) => SafeArea(child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 4), child: Semantics(header: true,
              child: Text(tr('Sonnerie d’arrivée du taxi'), style: Theme.of(context).textTheme.titleLarge))),
          Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Text(
              tr('Elle sonne deux minutes avant ton chauffeur, puis quand il est là, et à la fin tant que tu ne dis pas si tu es bien arrivé, si l’application est ouverte. Touche une sonnerie pour l’écouter et la choisir.'),
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant))),
          for (var i = 0; i < ringtone.ringtoneNames.length; i++)
            Semantics(inMutuallyExclusiveGroup: true, checked: choice == i, child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              leading: Icon(choice == i ? Icons.radio_button_checked : Icons.radio_button_off),
              title: Text(ringtone.ringtoneLabel(i)),
              onTap: () {
                widget.playRingtone(i);
                ringtone.chooseRingtone(i);
              },
            )),
          const SizedBox(height: 12),
        ],
      ))),
    ),
  );

  /// French or English, the choice of the first screen, changed here at any time.
  void _language(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    // Scrolls on a phone held sideways, where two large tiles do not fit under the handle.
    isScrollControlled: true,
    builder: (sheet) => SafeArea(child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('Langue'), style: Theme.of(sheet).textTheme.titleLarge),
        const SizedBox(height: 16),
        for (final language in AppLanguage.values) ...[
          LanguageTile(language: language, selected: language == appLanguage.value, onTap: () {
            Navigator.of(sheet).pop();
            chooseLanguage(language);
          }),
          const SizedBox(height: 12),
        ],
      ]),
    )),
  );

  Future<void> _editNickname(BuildContext context) async {
    final gateway = login.gateway, session = login.session, client = login.clientInstance;
    if (gateway is! NicknameGateway || session == null || client == null) return;
    String? problem;
    final saved = await showDialog<NicknameView>(context: context, builder: (context) => _WithField(text: _nickname?.shown ?? '',
        builder: (context, field) => StatefulBuilder(builder: (context, update) => AlertDialog(
      title: Text(tr('Comment le chauffeur t’appelle')),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('Ton prénom ou un surnom. Le chauffeur ne voit que ce nom, jamais ton nom complet.'),
            style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 12),
        TextField(controller: field, autofocus: true, maxLength: nicknameMaxLength, textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(hintText: tr('Prénom ou surnom'), errorText: problem)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
        FilledButton(onPressed: () async {
          final value = normalizeNickname(field.text);
          if (value == null) { update(() => problem = tr('Ce surnom n’est pas accepté : pas de gros mots, de numéro, d’e-mail ni de lien.')); return; }
          try {
            final view = await (gateway as NicknameGateway).setNickname(session, client, value);
            if (context.mounted) Navigator.pop(context, view);
          } on PhotoProblem catch (error) {
            update(() => problem = error.failure == PhotoFailure.tooManyAttempts
                ? tr('Trop de changements aujourd’hui. Réessaie demain.')
                : error.failure == PhotoFailure.invalid ? tr('Ce surnom n’est pas accepté : pas de gros mots, de numéro, d’e-mail ni de lien.')
                : tr('Pas de réponse. Réessaie.'));
          }
        }, child: Text(tr('Enregistrer'))),
      ],
    ))));
    if (saved != null && mounted) setState(() => _nickname = saved);
  }

  Future<void> _rename(BuildContext context) async {
    // The window stays open with the reason until the name is saved: a refusal is never silent.
    String? problem;
    var saving = false;
    await showDialog<void>(context: context, builder: (context) => _WithField(text: login.profile?.displayName ?? '',
        builder: (context, field) => StatefulBuilder(builder: (context, update) => AlertDialog(
      title: Text(tr('Ton nom complet')),
      content: TextField(controller: field, autofocus: true, maxLength: 80, textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(errorText: problem, errorMaxLines: 3)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
        FilledButton(onPressed: saving ? null : () async {
          final name = field.text.trim().replaceAll(RegExp(r'\s+'), ' ');
          if (name.split(' ').length < 2) { update(() => problem = tr('Ton prénom et ton nom.')); return; }
          if (!isAcceptableProfileName(name)) { update(() => problem = tr('Ce nom ne peut pas être utilisé.')); return; }
          if (name == login.profile?.displayName) { Navigator.pop(context); return; }
          update(() { saving = true; problem = null; });
          // An answer lost before is fetched first, or nothing new could ever be saved.
          if (login.pendingProfile != null) await login.resumeProfile();
          if (login.profile == null) await login.refreshProfile();
          if (login.profile?.displayName != name) await login.saveDisplayName(name);
          if (!context.mounted) return;
          if (login.profile?.displayName == name) { Navigator.pop(context); return; }
          update(() { saving = false; problem = tr('Le nom n’a pas été enregistré. Réessaie.'); });
        }, child: Text(tr('Enregistrer'))),
      ],
    ))));
  }
}

/// The text field of a dialog, kept until the dialog has finished closing (review of 12 December 2026: freeing it as
/// soon as the dialog answered broke its closing animation, which still draws the field).
class _WithField extends StatefulWidget {
  const _WithField({required this.text, required this.builder});
  final String text;
  final Widget Function(BuildContext context, TextEditingController field) builder;

  @override
  State<_WithField> createState() => _WithFieldState();
}

class _WithFieldState extends State<_WithField> {
  late final field = TextEditingController(text: widget.text);

  @override
  void dispose() {
    field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, field);
}

/// From the client app: driving happens in « Ouimoon Chauffeur », opened with this same account.
Future<void> showDriverAppSheet(BuildContext context, {Future<bool> Function(Uri link) open = openExternally}) =>
    showModalBottomSheet<void>(context: context, showDragHandle: true, isScrollControlled: true, builder: (context) {
  final theme = Theme.of(context);
  // Scrolls on a low or landscape screen, or with larger system text: nothing is ever cut.
  return SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(24, 0, 24, 20), child: Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Semantics(header: true, child: Text(tr('Conduire avec Ouimoon'), style: theme.textTheme.titleLarge)),
      const SizedBox(height: 8),
      Text(tr('Les courses et les voyages se conduisent dans l’application Ouimoon Chauffeur. Installe-la, puis connecte-toi avec ce même compte : ton dossier, tes gains et ton identité t’y attendent.'), style: theme.textTheme.bodyLarge),
      const SizedBox(height: 20),
      FilledButton.icon(
        onPressed: () async {
          Navigator.of(context).pop();
          await open(Uri.parse(driverAppStoreLink));
        },
        icon: const Icon(Icons.open_in_new),
        label: Text(tr('Installer Ouimoon Chauffeur')),
      ),
    ],
  )));
});
