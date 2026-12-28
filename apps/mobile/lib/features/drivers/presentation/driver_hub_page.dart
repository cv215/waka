import 'dart:async';

import 'package:flutter/material.dart';
import '../../../core/presentation/driving_tab.dart';
import '../../../core/presentation/ouimoon_photo.dart';
import '../../../core/presentation/waka_theme.dart';

import '../../identity/application/login_flow.dart';
import '../../identity/data/driver_access_models.dart';
import '../../identity/data/driver_document_models.dart';
import '../../identity/data/driver_pieces_models.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../application/driver_file.dart';
import 'driver_access_page.dart';
import 'application_refused.dart';
import 'authorization_withdrawn.dart';
import 'driver_application_page.dart';
import 'driver_file_parts.dart';
import 'driver_guide_page.dart';
import 'subscription_words.dart';
import 'driver_pieces_page.dart';
import 'vehicle_condition_page.dart';
import '../../../core/presentation/language_choice.dart';

/// Step 4 of the redesign, « Devenir chauffeur »: one driver profile at a time (R16). Without a file, two cards · Taxi
/// or Particulier; with one, where it stands; once approved, the driver mode and a change of situation, the approved
/// profile serving until the new file is decided.
class DriverHubPage extends StatefulWidget {
  const DriverHubPage({super.key, required this.login, this.openApplication});
  final LoginFlow login;
  /// Opens the guided file; tests replace it.
  final void Function(BuildContext context)? openApplication;
  @override
  State<DriverHubPage> createState() => _DriverHubPageState();
}

class _DriverHubPageState extends State<DriverHubPage> {
  LoginFlow get _login => widget.login;
  /// How many steps are left before the sending (K94), read exactly as the path itself reads them.
  late final DriverFile _file = DriverFile(widget.login);
  DriverAccessView? _access;
  /// The latest file, refused (K82, audit of 21 December 2026): the page tells the decision before any new choice.
  DriverRefusal? _refusal;
  /// False until the decision was looked for: the type of driver is never asked for before the refusal is known.
  bool _refusalRead = false, _refusalFailed = false;
  /// The pieces of the approved file (founder, 16 December 2026); null until read, or without the feature.
  DriverPieces? _pieces;
  /// « Me prévenir des courses près de moi » (founder, 4 and 5 December 2026): null until read, or without the feature.
  bool? _nearby;
  bool _savingNearby = false;
  /// « Me prévenir de chaque course commandée » (founder, 26 December 2026): the same.
  bool? _orders;
  bool _savingOrders = false;

  @override
  void initState() {
    super.initState();
    // After the first frame: reading the file notifies the page that is being built.
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _load(); });
  }

  @override
  void dispose() {
    _file.dispose();
    super.dispose();
  }

  /// Set once the first read ended, so that its failure (and only then) offers « Réessayer ».
  bool _loaded = false;

  Future<void> _load() async {
    await _login.refreshApplication();
    if (mounted && !_loaded) setState(() => _loaded = true);
    if (mounted && ((_login.application?.editable ?? false) || _login.application?.state == 'submitted')) unawaited(_file.refresh());
    final gateway = _login.gateway, session = _login.session, client = _login.clientInstance;
    if (gateway is DriverAccessGateway && session != null && client != null) {
      try {
        final access = await (gateway as DriverAccessGateway).driverAccess(session, client);
        if (mounted) setState(() => _access = access);
      } on PhotoProblem {
        // Without the access, the page still shows the file; the driver mode stays hidden.
      }
    }
    if (gateway is DriverRefusalGateway && session != null && client != null) {
      DriverRefusal? refusal;
      var failed = false;
      try {
        refusal = await (gateway as DriverRefusalGateway).driverRefusal(session, client);
      } on PhotoProblem catch (problem) {
        // A server of before K82 has no such route: the page stays as it was.
        failed = problem.failure != PhotoFailure.notFound;
      }
      if (mounted) setState(() { _refusal = failed ? _refusal : refusal; _refusalFailed = failed; _refusalRead = true; });
    }
    final approved = _access?.applicationId;
    if (gateway is DriverPiecesGateway && session != null && client != null && approved != null && _hasProfile(_access)) {
      try {
        final pieces = await (gateway as DriverPiecesGateway).driverPieces(session, client, approved);
        if (mounted) setState(() => _pieces = pieces);
      } on PhotoProblem {
        // Unread, the entry stays without its count: the page reads it again and says what went wrong.
      }
    }
    if (gateway is DriverAlertGateway && session != null && client != null && canDriveCityRides(_access)) {
      try {
        final on = await (gateway as DriverAlertGateway).nearbyAlerts(session, client);
        if (mounted) setState(() => _nearby = on);
      } on PhotoProblem {
        // Unread, the switch is not shown rather than shown wrong.
      }
    }
    if (gateway is OrderAlertGateway && session != null && client != null && canDriveCityRides(_access)) {
      try {
        final on = await (gateway as OrderAlertGateway).orderAlerts(session, client);
        if (mounted) setState(() => _orders = on);
      } on PhotoProblem {
        // The same.
      }
    }
  }

  Future<void> _changeNearby(bool on) async {
    final gateway = _login.gateway, session = _login.session, client = _login.clientInstance;
    if (gateway is! DriverAlertGateway || session == null || client == null || _savingNearby) return;
    setState(() { _savingNearby = true; _nearby = on; });
    try {
      final saved = await (gateway as DriverAlertGateway).changeNearbyAlerts(session, client, on);
      if (mounted) setState(() => _nearby = saved);
    } on PhotoProblem {
      if (!mounted) return;
      setState(() => _nearby = !on);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Le réglage n’a pas pu être enregistré. Réessaie.'))));
    } finally {
      if (mounted) setState(() => _savingNearby = false);
    }
  }

  Future<void> _changeOrders(bool on) async {
    final gateway = _login.gateway, session = _login.session, client = _login.clientInstance;
    if (gateway is! OrderAlertGateway || session == null || client == null || _savingOrders) return;
    setState(() { _savingOrders = true; _orders = on; });
    try {
      final saved = await (gateway as OrderAlertGateway).changeOrderAlerts(session, client, on);
      if (mounted) setState(() => _orders = saved);
    } on PhotoProblem {
      if (!mounted) return;
      setState(() => _orders = !on);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Le réglage n’a pas pu être enregistré. Réessaie.'))));
    } finally {
      if (mounted) setState(() => _savingOrders = false);
    }
  }

  void _open(Widget page) => Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => page)).then((_) => _load());

  void _openFile() => widget.openApplication != null ? widget.openApplication!(context) : _open(DriverApplicationPage(flow: _login));

  Future<void> _start(String category) async {
    await _login.startApplication(category);
    if (!mounted) return;
    if (_login.applicationFailure != null) return tellApplicationFailure(context, _login);
    if (_login.application != null) _openFile();
  }

  Future<void> _change(String category) async {
    final toTaxi = category == 'taxi';
    final ok = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: Text(toTaxi ? tr('Passer chauffeur taxi ?') : tr('Passer chauffeur particulier ?')),
      content: Text([
        toTaxi ? tr('Un nouveau dossier taxi est examiné par un agent. Ton profil actuel reste actif pendant ce temps.')
            : tr('Un nouveau dossier particulier est examiné par un agent. Ton profil actuel reste actif pendant ce temps.'),
        tr('Une fois approuvé, il remplace l’ancien. S’il est refusé, rien ne change.'),
        if (toTaxi) tr('Ton abonnement de particulier s’arrête ; les jours déjà payés ne sont pas remboursés.'),
      ].join('\n\n')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Annuler'))),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Changer'))),
      ],
    ));
    if (ok == true) await _start(category);
  }

  /// Founder, 10 December 2026: « faut que ça affiche aussi le chauffeur particulier ». A file not yet sent changes
  /// type in place: the car, photos and documents already given are kept.
  Future<void> _switch(String category) async {
    final toTaxi = category == 'taxi';
    final ok = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: Text(toTaxi ? tr('Plutôt chauffeur taxi ?') : tr('Plutôt chauffeur particulier ?')),
      content: Text(tr('Ton dossier n’est pas encore envoyé : il change de type. Ta voiture, tes photos et tes papiers déjà donnés sont gardés ; seules les pièces du nouveau type te seront demandées.')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Annuler'))),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(toTaxi ? tr('Devenir taxi') : tr('Devenir particulier'))),
      ],
    ));
    if (ok != true) return;
    await _login.switchApplication(category);
    if (mounted && _login.applicationFailure != null) tellApplicationFailure(context, _login);
  }

  /// What the driver reads before opening « Mes pièces ».
  String _piecesText() {
    final pieces = _pieces;
    if (pieces == null) return tr('Voir où en sont tes pièces.');
    if (pieces.blocked) return tr('Une pièce est à renouveler pour recevoir de nouvelles courses.');
    final count = pieces.toSend.length;
    if (count > 0) {
      return count == 1 ? tr('1 pièce à envoyer. Tu continues de rouler.')
          : tr('{count} pièces à envoyer. Tu continues de rouler.', {'count': count});
    }
    return pieces.examined.isNotEmpty ? tr('Tout est envoyé. Un agent regarde tes pièces.') : tr('Toutes acceptées.');
  }

  static String _name(String category) => category == 'taxi' ? tr('Taxi') : tr('Particulier');

  /// Everything given and not sent yet: « À compléter » above « Tout est prêt » said two opposite things.
  String _fileState(String state) => state == 'draft' && _file.read && (_file.plan?.known ?? false) && _file.left == 0
      ? tr('À envoyer') : _state(state);

  static String _state(String state) => switch (state) {
    'draft' => tr('À compléter'),
    'submitted' => tr('En cours d’examen'),
    'correction_requested' => tr('Correction demandée'),
    'approved' => tr('Approuvé'),
    'refused' => tr('Refusé'),
    _ => state,
  };

  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: _file, builder: (context, _) {
    final theme = Theme.of(context);
    final file = _login.application, access = _access;
    // The profile in service: the approved file, or the one still serving while a change is examined.
    final approved = _hasProfile(access);
    final changing = approved && file != null && file.requestedCategory != access!.category && file.state != 'approved';
    // The latest decision only: a refusal older than a withdrawal was already told, and followed by another file.
    final withdrawal = access?.withdrawal;
    final refusal = _refusal != null && _login.pendingApplication == null && (approved ? !changing : file == null) &&
        (withdrawal == null || !_refusal!.decidedAt.isBefore(withdrawal.withdrawnAt)) ? _refusal : null;
    final looking = _login.gateway is DriverRefusalGateway && !_refusalRead;
    return Scaffold(
      appBar: AppBar(title: Text(approved ? tr('Mon profil chauffeur') : tr('Devenir chauffeur'))),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 24), children: [
        if (_login.busy && file == null) const LinearProgressIndicator(),
        // Never a page without an action: a request left waiting is resumed, a failed read is tried again.
        if (_login.pendingApplication != null && !_login.busy) ...[
          Text(tr('Ta dernière demande n’a pas reçu de réponse. Reprends-la pour continuer.'), style: theme.textTheme.bodyLarge),
          const SizedBox(height: 12),
          FilledButton(onPressed: () async { await _login.resumeApplication(); if (mounted) await _load(); },
              child: Text(tr('Reprendre ma demande'))),
        ] else if (_loaded && file == null && !_login.noApplication && !_login.busy) ...[
          Text(_login.confirmedNow ? tr('Ton dossier n’a pas pu être lu. Vérifie ta connexion puis réessaie.')
              : tr('Ta connexion doit d’abord être confirmée. Reconnecte-toi puis reviens ici.'), style: theme.textTheme.bodyLarge),
          const SizedBox(height: 12),
          if (_login.confirmedNow) FilledButton(onPressed: _load, child: Text(tr('Réessayer'))),
        ],
        // Founder, 13 December 2026: a driver whose authorization was withdrawn reads why, before any new choice.
        if (withdrawal != null && file == null && _login.pendingApplication == null && refusal == null) ...[
          AuthorizationWithdrawn(withdrawal, onNewFile: _login.canStartApplication && !_login.busy
              ? () => _start(withdrawal.category) : null),
          const SizedBox(height: 20),
        ],
        if (refusal != null) ...[
          ApplicationRefused(refusal, change: approved, onNewFile: !approved && _login.canStartApplication && !_login.busy
              ? () => _start(refusal.category) : null),
          const SizedBox(height: 20),
        ],
        if (_refusalFailed && _refusal == null && _login.noApplication && _login.pendingApplication == null) ...[
          Text(tr('Si tu as déjà envoyé un dossier, sa décision n’a pas pu être lue. Vérifie ta connexion puis réessaie.'), style: theme.textTheme.bodyLarge),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: _login.busy ? null : _load, child: Text(tr('Réessayer'))),
          const SizedBox(height: 20),
        ],
        if (looking && _login.noApplication && _login.pendingApplication == null) const LinearProgressIndicator(),
        if (!looking && _login.noApplication && _login.pendingApplication == null) ...[
          if (withdrawal == null && refusal == null) ...[
            OuimoonPhoto('chauffeur.webp', height: 190, alignment: Alignment(0, -0.2), caption: tr('Conduis avec Ouimoon')),
            const SizedBox(height: 16),
          ],
          Text(withdrawal != null || refusal != null ? tr('Ou choisis un autre type de chauffeur pour ton nouveau dossier.')
              : tr('Choisis ton type de chauffeur. Un seul profil à la fois.'), style: theme.textTheme.bodyLarge),
          if (withdrawal == null && refusal == null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(
              tr('Quelques minutes suffisent : prépare ta carte d’identité et ton permis.'),
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant))),
          const SizedBox(height: 16),
          _choice(Icons.local_taxi_outlined, tr('Taxi'), tr('Sans abonnement'), () => _start('taxi')),
          _choice(Icons.directions_car_outlined, tr('Particulier'), privateDriverText, () => _start('private')),
        ],
        if (approved) ...[
          _profileCard(theme, _name(access!.category!), changing ? tr('Actif pendant le changement') : tr('Approuvé'), selected: true),
          const SizedBox(height: 8),
          // Founder, 16 December 2026: approved before the car was described, he completes it here.
          if (!changing && _login.canCompleteVehicle) ...[
            Card(key: const Key('complete-car'), margin: EdgeInsets.zero, child: ListTile(
              leading: const Icon(Icons.edit_note_outlined),
              title: Text(tr('Complète ta voiture')),
              subtitle: Text(file!.missing.contains('offeredPassengerSeats')
                  ? tr('Sans ton nombre de places, aucune demande ne peut t’arriver.')
                  : tr('Quelques informations manquent encore.')),
              trailing: const Icon(Icons.chevron_right),
              onTap: _login.busy ? null : _openFile,
            )),
            const SizedBox(height: 8),
          ],
          // Founder, 16 December 2026: what is missing, to correct or expired is sent from here; he keeps driving.
          if (_login.gateway is DriverPiecesGateway && access.applicationId != null) ...[
            Card(key: const Key('my-pieces'), margin: EdgeInsets.zero, child: ListTile(
              leading: Icon(Icons.folder_open_outlined, color: _pieces?.blocked == true ? theme.colorScheme.error : null),
              title: Text(tr('Mes pièces')),
              subtitle: Text(_piecesText()),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _open(DriverPiecesPage(login: _login, applicationId: access.applicationId!)),
            )),
            const SizedBox(height: 8),
          ],
          if (_login.gateway is DriverRideGateway && canDriveCityRides(access) && showDrivingTab != null) ...[
            FilledButton.icon(onPressed: () => openDrivingTab(context), icon: const Icon(Icons.drive_eta_outlined),
                label: Text(tr('Conduire'))),
            const SizedBox(height: 8),
          ],
          OutlinedButton(onPressed: () => _open(DriverAccessPage(login: _login)), child: Text(tr('Mon accès chauffeur'))),
          // Founder, 11 December 2026: the driver classes his car on three levels; Ouimoon checks it on the photos.
          if (_login.gateway is VehicleConditionGateway) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(onPressed: () => _open(VehicleConditionPage(login: _login)), icon: const Icon(Icons.star_outline_rounded),
                label: Text(tr('État de ma voiture'))),
          ],
          if (_nearby != null) ...[
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _nearby!,
              onChanged: _savingNearby ? null : _changeNearby,
              title: Text(tr('Me prévenir des courses près de moi')),
              subtitle: Text(tr('Hors ligne, une notification quand un client cherche près de l’endroit où tu t’es arrêté, pendant 12 h. Seul le quartier est gardé, jamais ta position exacte.')),
            ),
          ],
          if (_orders != null)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _orders!,
              onChanged: _savingOrders ? null : _changeOrders,
              title: Text(tr('Me prévenir de chaque course commandée')),
              subtitle: Text(tr('Une notification avec la ville, toutes les 10 minutes au plus.')),
            ),
        ],
        if (changing) ...[
          const SizedBox(height: 20),
          Text(tr('Changement de situation'), style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          _profileCard(theme, _name(file.requestedCategory), _fileState(file.state), onTap: _openFile),
        ] else if (file != null && !approved) ...[
          _profileCard(theme, _name(file.requestedCategory), _fileState(file.state), selected: true, onTap: _openFile),
          const SizedBox(height: 8),
          // K82: a correction asked reads as such, with what to do next; the reason leads the file itself.
          if (file.state != 'draft') Text(file.state == 'correction_requested'
              ? tr('Un agent a lu ton dossier et demande une correction. Ouvre-le pour voir quoi reprendre, puis renvoie-le.')
              // K97: what was asked before the sending is enough to be approved.
              : (_file.plan?.known ?? false) && _file.plan!.asked.isEmpty
                  ? tr('Un agent examine ton dossier. Il a ce qu’il faut pour le valider : le reste peut attendre.')
                  : tr('Un agent examine ton dossier.'), style: theme.textTheme.bodyMedium)
          else ..._goOn(),
          // The rest can be given while the team examines: said here, or most would never know it.
          if (file.state == 'submitted' && _file.read && (_file.plan?.known ?? false) && _file.plan!.missing.isNotEmpty) ...[
            const SizedBox(height: 14),
            OutlinedButton(key: const Key('add-the-rest'), onPressed: _login.busy ? null : _openFile, child: Text(tr('Ajouter les autres pièces'))),
          ],
          if (file.state == 'correction_requested') ...[
            const SizedBox(height: 12),
            FilledButton(onPressed: _login.busy ? null : _openFile, child: Text(tr('Corriger mon dossier'))),
          ],
          if (_login.canSwitchTo(file.requestedCategory == 'taxi' ? 'private' : 'taxi')) ...[
            const SizedBox(height: 20),
            Text(tr('Tu t’es trompé de type ?'), style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            if (file.requestedCategory == 'taxi')
              _choice(Icons.directions_car_outlined, tr('Particulier'), privateDriverText,
                  () => _switch('private'), enabled: true)
            else
              _choice(Icons.local_taxi_outlined, tr('Taxi'), tr('Sans abonnement'), () => _switch('taxi'), enabled: true),
          ],
        ],
        if (approved && !changing && file != null && file.state == 'approved') ...[
          const SizedBox(height: 20),
          TextButton.icon(
            onPressed: _login.busy ? null : () => _change(file.requestedCategory == 'taxi' ? 'private' : 'taxi'),
            icon: const Icon(Icons.swap_horiz),
            label: Text(file.requestedCategory == 'taxi' ? tr('Changer de situation : devenir particulier')
                : tr('Changer de situation : devenir taxi')),
          ),
        ],
        const SizedBox(height: 12),
        TextButton.icon(onPressed: () => _open(DriverGuidePage(login: _login)), icon: const Icon(Icons.menu_book_outlined),
            label: Text(tr('Guide du chauffeur : toutes les étapes'))),
      ]),
    );
  });

  /// A file not sent yet (K94): how little is left, and one button that opens it where he stopped.
  List<Widget> _goOn() {
    final plan = _file.plan, known = _file.read && (plan?.known ?? false), left = _file.left;
    return [
      if (known) ...[
        const SizedBox(height: 4),
        FileProgress(count: plan!.tasks.length, done: plan.tasks.length - left, text: left == 0 ? tr('Tout est prêt : il reste à l’envoyer.')
            : left == 1 ? tr('Encore 1 étape') : tr('Encore {v1} étapes', {'v1': left})),
        const SizedBox(height: 14),
      ],
      FilledButton(key: const Key('continue-file'), onPressed: _login.busy ? null : _openFile,
          child: Text(known && left == 0 ? tr('Envoyer mon dossier') : tr('Continuer mon dossier'))),
    ];
  }

  Widget _choice(IconData icon, String title, String detail, VoidCallback onTap, {bool? enabled}) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    child: ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      leading: Icon(icon, size: 30),
      title: Text(title, style: Theme.of(context).textTheme.titleMedium),
      subtitle: Text(detail),
      trailing: const Icon(Icons.chevron_right),
      onTap: _login.busy || !(enabled ?? _login.canStartApplication) ? null : onTap,
    ),
  );

  Widget _profileCard(ThemeData theme, String title, String state, {bool selected = false, VoidCallback? onTap}) => Card(
    margin: const EdgeInsets.only(bottom: 8),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OuimoonRadius.medium),
        side: BorderSide(color: selected ? theme.colorScheme.primary : theme.colorScheme.outlineVariant, width: selected ? 2 : 1)),
    child: ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      leading: Icon(title == tr('Taxi') ? Icons.local_taxi_outlined : Icons.directions_car_outlined, size: 30),
      title: Text(tr('Chauffeur {v1}', {'v1': title.toLowerCase()}), style: theme.textTheme.titleMedium),
      subtitle: Text(state),
      trailing: onTap == null ? null : const Icon(Icons.chevron_right),
      onTap: onTap,
    ),
  );
}

/// Approved, whatever his access is today: the profile in service.
bool _hasProfile(DriverAccessView? access) => access != null && access.category != null && {'active', 'provisional',
    'new_reservations_blocked', 'subscription_required'}.contains(access.access);

/// The driver access states in which the driver mode can be used (city rides need an active or provisional access).
bool canDriveCityRides(DriverAccessView? access) => access != null && {'active', 'provisional'}.contains(access.access);
