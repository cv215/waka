import 'package:flutter/material.dart';

import 'account_id.dart';
import 'admin_theme.dart';
import 'agent_session.dart';
import 'models.dart';

const functionLabels = {
  'ADMISSION': 'Admissions des chauffeurs',
  'ASSISTANCE': 'Assistance',
  'FINANCE': 'Finances',
  'AUDIT': 'Journal',
  'HABILITATIONS': 'Super administrateur',
  'PRIVACY': 'Données personnelles',
  'TEAM': 'Équipe',
  'STATISTICS': 'Statistiques',
  'MEDIA': 'Médiathèque',
  'PROMOTIONS': 'Offres et codes promo',
  'EMAIL_BUDGET': 'Budget d’e-mails',
  'CONNECTION_ZONES': 'Connexions par ville',
  'STATISTICS_RESET': 'Remise à zéro des statistiques',
  'SUPPORT_MAIL': 'Boîte assistance',
  'PROMOTION_APPROVAL': 'Accord des offres',
  'CONTROLS': 'Interrupteurs et prix',
  'LIVE_RIDES': 'Suivi des courses',
  'SETTINGS': 'Réglages',
  'MAPS': 'Cartes',
  'FOUNDER_NOTES': 'Carnet du fondateur',
  'DIRECTION': 'Décisions réservées',
};

/// What each access opens, in the words shown when choosing it.
const functionDetails = {
  'ADMISSION': 'Examiner les dossiers et autoriser la conduite.',
  'ASSISTANCE': 'Signalements et litiges des courses et voyages.',
  'FINANCE': 'Paiements, remboursements et versements aux chauffeurs.',
  'PRIVACY': 'Demandes d’accès et de suppression des données clients.',
  'AUDIT': 'Actions sensibles en lecture seule.',
  'HABILITATIONS': 'Le rôle du fondateur : personne d’autre ne touche à ses accès, à son compte ni à son dossier.',
  'TEAM': 'Inviter des personnes et gérer les postes de l’équipe, dans les limites de son propre poste.',
  'STATISTICS': 'Consulter les statistiques globales, sans aucune donnée personnelle.',
  'MEDIA': 'Gérer les images et les visuels de Ouimoon.',
  'PROMOTIONS': 'Créer, suspendre et arrêter les offres de lancement, payées par Ouimoon dans leur budget.',
  'EMAIL_BUDGET': 'Suivi et hausse à 10\u202f000 e-mails/jour maximum pendant 24 h, 7 ou 30 jours. Le fondateur reçoit un e-mail à chaque hausse.',
  'CONNECTION_ZONES': 'Carte du Cameroun par ville, chauffeurs et passagers sans aucun nom. Chaque consultation est inscrite au journal.',
  'STATISTICS_RESET': 'Par catégorie, carte comprise si accessible. Retour aux totaux possible. Chaque remise à zéro est inscrite au journal, sans effacement.',
  'SUPPORT_MAIL': 'Lire et répondre sur assistance@ouimoon.com. Chaque envoi est inscrit au journal avec le nom de la personne.',
  'PROMOTION_APPROVAL': 'Accorder ou refuser une offre de lancement créée par quelqu’un d’autre, avant qu’elle commence. Jamais '
      'la sienne. Ouvre aussi la page Commerciaux, en lecture.',
  'CONTROLS': 'Mettre un service en pause, changer les prix et l’abonnement, écrire à tout le monde. Le fondateur est prévenu.',
  'LIVE_RIDES': 'Voir les voitures et les courses en cours sur la carte.',
  'SETTINGS': 'Délai de litige, minimum de retrait, notifications d’ouverture. Le fondateur est prévenu.',
  'MAPS': 'Choisir la carte des passagers et des chauffeurs, ouvrir les courses en France. Le fondateur est prévenu.',
  'FOUNDER_NOTES': 'Lire le carnet privé : frais, papiers à obtenir, décisions en attente.',
  'DIRECTION': 'Remise du mois, création des commerciaux, longueur du dossier chauffeur, recherche d’appareils, compte d’examen. '
      'S’ajoute aux pages déjà ouvertes par ses autres accès.',
};

/// The accesses a super administrator can give: every one except his own. EMAIL_BUDGET (founder, 6 December 2026) is
/// given only here, by him: no post carries it and no chief can give it; so are CONNECTION_ZONES (7 December 2026) and
/// STATISTICS_RESET (13 December 2026). SUPPORT_MAIL (13 December 2026) is given here too, or by the chief of the customer
/// service to the members of his service from « Boîte assistance ». Founder, 28 December 2026 (« que je peux donner tout les
/// accès possible »): STATISTICS, MEDIA, PROMOTIONS and PROMOTION_APPROVAL too, without a post. TEAM alone opens nothing: what
/// it lets a person manage comes from the post, so it is given with the post, on « Équipe ». K105 (30 December 2026): his
/// deputy gives those he holds himself, and takes back anybody's but the founder's. K106 (30 December 2026, « vraiment tout
/// les acces »): the pages he alone opened too; the deputy's post carries every one of them.
const grantableFunctions = ['ADMISSION', 'ASSISTANCE', 'FINANCE', 'PRIVACY', 'AUDIT', 'EMAIL_BUDGET', 'CONNECTION_ZONES',
  'STATISTICS_RESET', 'SUPPORT_MAIL', 'STATISTICS', 'MEDIA', 'PROMOTIONS', 'PROMOTION_APPROVAL', 'CONTROLS', 'LIVE_RIDES',
  'SETTINGS', 'MAPS', 'DIRECTION', 'FOUNDER_NOTES'];

/// Reasons kept in the journal, as server codes with their words.
const grantReasons = {'NOUVEL_AGENT': 'Nouvel agent', 'NOUVELLE_MISSION': 'Nouvelle mission', 'REMPLACEMENT': 'Remplacement temporaire'};
const revokeReasons = {'FIN_DE_MISSION': 'Fin de mission', 'DEPART': 'Départ de l’équipe', 'ERREUR': 'Accès donné par erreur',
    'SECURITE': 'Raison de sécurité'};

/// Words for a reason kept by the server, including those written by the team page (K42).
String reasonLabel(String? code) {
  if (code == null) return '';
  if (code.startsWith('POST_') && staffPosts.containsKey(code.substring(5))) return 'Poste ${staffPosts[code.substring(5)]}';
  return grantReasons[code] ?? revokeReasons[code] ?? const {
    'SUPER_ADMIN_ALL': 'Super administrateur',
    'FOUNDER_BOOTSTRAP': 'Fondateur, à la création de l’administration',
    'TEAM_POST_CHANGE': 'Changement de poste',
    'TEAM_REMOVAL': 'Retrait de l’équipe',
  }[code] ?? code;
}

const _months = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];

/// « 29 déc. 2026 à 00:33 ».
String shortDate(DateTime value) {
  final d = value.toLocal();
  return '${d.day == 1 ? '1er' : d.day} ${_months[d.month - 1]} ${d.year} à ${'${d.hour}'.padLeft(2, '0')}:${'${d.minute}'.padLeft(2, '0')}';
}

/// A short form of an account id for reading, the full one stays selectable.
String shortAccount(String id) => id.substring(0, 8);

/// K19, the super administrator's page: give an agent the accesses he chooses, and remove them. The server refuses a
/// grant to oneself, never gives the super administrator's own access (SUPER_ADMIN_ONLY) and keeps one manager at least.
/// Founder, 30 December 2026: his deputy opens it too, for the accesses the deputy holds; the founder's own are not even
/// listed there, and neither the founder nor another deputy can be touched (the server refuses).
class GrantsPage extends StatefulWidget {
  const GrantsPage({super.key, required this.session});
  final AgentSession session;
  @override
  State<GrantsPage> createState() => _GrantsPageState();
}

class _GrantsPageState extends State<GrantsPage> {
  final _account = TextEditingController();
  final _chosen = <String>{};
  /// The person the boxes were ticked for (empty before one is picked): nobody receives what was ticked for somebody else.
  String _chosenFor = '';
  void _personChanged() => setState(() {
    if (_chosenFor.isNotEmpty && _target != _chosenFor) _chosen.clear();
    _chosenFor = _target.length == 36 ? _target : '';
  });
  String _reason = 'NOUVEL_AGENT';
  List<GrantView>? _grants;
  /// Founder, 12 December 2026: the team, to pick a person by name instead of pasting an identifier (null when the
  /// reader may not see the team, or it could not be read: pasting still works).
  List<TeamMember>? _members;
  String? _message;
  bool _busy = false, _showRevoked = false;
  AgentSession get s => widget.session;
  bool get _founder => s.canManageGrants;
  List<String> get _offered => [for (final f in grantableFunctions) if (_founder || s.giveable.contains(f)) f];
  /// The account written or picked, without the invisible marks a phone copies.
  String get _target => _account.text.replaceAll(RegExp(r'[\s\u200B]'), '').toLowerCase();
  /// What this person has already: shown as given, never sent again.
  Set<String> get _held => {for (final g in _grants ?? const <GrantView>[]) if (g.active && g.accountId == _target) g.function};
  TeamMember? _member(String account) => _members?.where((m) => m.accountId == account).firstOrNull;
  /// The deputy never touches another deputy; nobody touches themselves.
  bool _reachable(String account) => account != s.client!.accountId && (_founder || _member(account)?.post != 'SUPPLEANT');

  /// Two people give accesses now: each line says who did it.
  String _by(String? account, String owner) {
    if (account == null || account == owner || !uuidPattern.hasMatch(account)) return '';
    if (account == s.client!.accountId) return ' · par toi';
    final member = _member(account);
    if (member?.superAdmin ?? false) return ' · par le fondateur';
    return ' · par ${member?.email ?? 'le compte ${shortAccount(account)}…'}';
  }

  String _name(String account) {
    if (account == s.client!.accountId) return 'Toi · ${_founder ? 'super administrateur' : 'administrateur suppléant'}';
    final member = _member(account);
    if (member?.email != null) return member!.email!;
    return 'Compte ${shortAccount(account)}…';
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _account.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      await action();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _message = messageFor(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() => _run(() async {
    // The deputy's list follows the accesses he holds now, not those of the moment he signed in.
    await s.readGiveable();
    final grants = await s.api.grants(s.client!, s.clientRef, s.admin!);
    List<TeamMember>? members;
    if (s.canManageTeam) {
      try {
        members = (await s.api.team(s.client!, s.clientRef, s.admin!)).members;
      } on Object catch (problem) {
        s.handleSessionLoss(problem);
      }
    }
    if (mounted) setState(() { _grants = grants; _members = members; });
  });

  /// Checked before anything is sent, then confirmed in a dialog that names every access: nothing is given by one tap.
  Future<void> _grant() async {
    // An identifier selected by hand on a phone may carry the invisible line-break marks shown after each dash.
    final account = _target, held = _held;
    if (!uuidPattern.hasMatch(account)) {
      setState(() => _message = 'Colle l’identifiant complet du compte de l’agent (36 caractères avec des tirets).');
      return;
    }
    final functions = [for (final f in _offered) if (_chosen.contains(f) && !held.contains(f)) f];
    if (functions.isEmpty) {
      setState(() => _message = 'Coche au moins un accès à donner.');
      return;
    }
    final ok = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      scrollable: true,
      title: const Text('Donner ces accès ?'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('À : ${_name(account)}'),
        SelectableText(account, style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        const Text('Vérifie l’identifiant en entier avant de confirmer.'),
        const SizedBox(height: 12),
        for (final f in functions) Text('• ${functionLabels[f]}'),
        const SizedBox(height: 12),
        Text('Motif : ${grantReasons[_reason]}. L’agent devra aussi activer une application d’authentification '
            '(code à 6 chiffres) avant d’entrer. Tu pourras retirer chaque accès à tout moment.'),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Annuler')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Donner ces accès')),
      ],
    ));
    if (ok != true) return;
    await _run(() async {
      // One request per access: if one fails, say exactly which were given and refresh the list, never a vague error.
      final given = <String>[];
      try {
        for (final f in functions) {
          await s.api.grant(s.client!, s.clientRef, s.admin!, account, f, _reason);
          given.add(f);
        }
      } on Object catch (problem) {
        if (given.isEmpty) rethrow;
        s.handleSessionLoss(problem);
        final missing = [for (final f in functions) if (!given.contains(f)) functionLabels[f]];
        if (mounted) {
          setState(() {
            _chosen.removeAll(given);
            _message = '${given.length} accès sur ${functions.length} donnés : '
                '${given.map((f) => functionLabels[f]).join(', ')}. Pas encore donné : ${missing.join(', ')} '
                '(${messageFor(problem)}). Tu peux renvoyer les accès restants.';
          });
        }
        try {
          final grants = await s.api.grants(s.client!, s.clientRef, s.admin!);
          if (mounted) setState(() => _grants = grants);
        } on Object catch (_) {/* the message above already tells what was given */}
        return;
      }
      _account.clear();
      _chosen.clear();
      _chosenFor = '';
      final grants = await s.api.grants(s.client!, s.clientRef, s.admin!);
      if (mounted) {
        setState(() {
          _grants = grants;
          _message = 'Accès donnés au compte ${shortAccount(account)}… : ${functions.map((f) => functionLabels[f]).join(', ')}.';
        });
      }
    });
  }

  Future<void> _revoke(GrantView grant) async {
    final reason = await showDialog<String>(context: context, builder: (_) => _ReasonDialog(grant: grant, who: _name(grant.accountId)));
    if (reason == null) return;
    await _run(() async {
      await s.api.revoke(s.client!, s.clientRef, s.admin!, grant.grantId, reason);
      final grants = await s.api.grants(s.client!, s.clientRef, s.admin!);
      if (mounted) setState(() { _grants = grants; _message = 'Accès « ${functionLabels[grant.function]} » retiré.'; });
    });
  }

  @override
  Widget build(BuildContext context) {
    final own = s.client!.accountId;
    final grants = (_grants ?? const <GrantView>[]).where((g) => _showRevoked || g.active).toList();
    // One block per person: the super administrator first, then the agents.
    final people = <String, List<GrantView>>{};
    for (final g in grants) {
      people.putIfAbsent(g.accountId, () => []).add(g);
    }
    final order = people.keys.toList()..sort((a, b) => a == own ? -1 : b == own ? 1 : 0);
    final pickable = [for (final m in _members ?? const <TeamMember>[]) if (!m.superAdmin && _reachable(m.accountId)) m];
    final held = _held;
    final free = [for (final f in _offered) if (!held.contains(f)) f];
    final all = free.isNotEmpty && free.every(_chosen.contains);
    final side = MediaQuery.sizeOf(context).width < 600 ? 16.0 : 24.0;
    return ListView(padding: EdgeInsets.all(side), children: [
      Row(children: [
        Expanded(child: Text('Accès des agents', style: Theme.of(context).textTheme.headlineSmall)),
        IconButton(tooltip: 'Actualiser', onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh)),
      ]),
      Text(_founder ? 'Page ouverte à toi et à ton administrateur suppléant : son poste a tous les accès, il les donne et retire ceux des autres. '
              'Tu es prévenu à chaque fois, et tout est inscrit au journal.'
          : 'Tu donnes les accès que tu as toi-même, et tu retires ceux des autres. Le fondateur est prévenu, et tout est inscrit au journal.',
          style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: 12),
      AdminPanel(children: [AccountIdLine(own, label: 'Ton identifiant')]),
      const SizedBox(height: 16),
      AdminPanel(gap: 0, children: [
        const AdminHeading('Nouvel accès', icon: Icons.key_outlined),
        const Divider(height: 24),
        Text(pickable.isEmpty ? '1. Identifiant' : '1. Membre ou identifiant', style: Theme.of(context).textTheme.titleSmall),
        AdminHelp(title: 'Où trouver l’identifiant ?', child: Text(
            'Dans l’administration, ouvre « Mon identifiant » depuis le menu du compte. Dans l’application, '
            'ouvre Compte puis Mes données.', style: Theme.of(context).textTheme.bodySmall)),
        const SizedBox(height: 12),
        if (pickable.isNotEmpty) ...[
          DropdownButtonFormField<String>(
            key: ValueKey('grant-person-${_account.text}'),
            isExpanded: true,
            initialValue: pickable.any((m) => m.accountId == _account.text.trim()) ? _account.text.trim() : null,
            decoration: const InputDecoration(labelText: 'Personne de l’équipe'),
            items: [for (final m in pickable) DropdownMenuItem(value: m.accountId,
                child: Text('${m.email ?? 'Compte ${shortAccount(m.accountId)}…'} · ${staffPosts[m.post] ?? m.post}',
                    overflow: TextOverflow.ellipsis))],
            onChanged: _busy ? null : (value) { _account.text = value ?? ''; _personChanged(); },
          ),
          const SizedBox(height: 8),
        ],
        TextField(controller: _account, onChanged: (_) => _personChanged(), decoration: const InputDecoration(
            labelText: 'Identifiant du compte de l’agent')),
        const Divider(height: 24),
        Wrap(spacing: 12, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.spaceBetween, children: [
          Text('2. Accès à donner', style: Theme.of(context).textTheme.titleSmall),
          if (free.isNotEmpty) TextButton.icon(
            onPressed: _busy ? null : () => setState(() => all ? _chosen.clear() : _chosen.addAll(free)),
            icon: Icon(all ? Icons.remove_done : Icons.done_all, size: 18),
            label: Text(all ? 'Tout décocher' : 'Tout cocher')),
        ]),
        if (free.isEmpty && _offered.isNotEmpty) const Padding(padding: EdgeInsets.only(top: 4),
            child: Text('Cette personne a déjà tous ces accès.')),
        const SizedBox(height: 8),
        AdminColumns(minWidth: 322, gap: 8, children: [
          for (final f in _offered)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: held.contains(f) || _chosen.contains(f),
              onChanged: _busy || held.contains(f) ? null : (on) => setState(() => on == true ? _chosen.add(f) : _chosen.remove(f)),
              title: Text(functionLabels[f]!),
              subtitle: Text(held.contains(f) ? 'Déjà donné. Se retire plus bas, dans « Accès par personne ».' : functionDetails[f]!),
              tileColor: !held.contains(f) && _chosen.contains(f) ? AdminColors.chip : null,
            ),
        ]),
        const Divider(height: 24),
        DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: _reason,
          decoration: const InputDecoration(labelText: '3. Motif'),
          items: [for (final r in grantReasons.entries) DropdownMenuItem(value: r.key, child: Text(r.value))],
          onChanged: (value) => setState(() => _reason = value ?? _reason),
        ),
        const SizedBox(height: 12),
        Text('« Équipe » vient avec un poste : donne-le depuis la page Équipe. ${_founder
                ? 'Le rôle de super administrateur reste à toi seul : ton adjoint ne peut ni te donner ni te retirer un accès.'
                : 'Les accès du fondateur n’apparaissent pas ici : personne ne peut les changer.'}',
            style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 12),
        FilledButton(onPressed: _busy || free.isEmpty ? null : _grant, child: const Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.key_outlined, size: 18), SizedBox(width: 8), Flexible(child: Text('Donner ces accès')),
        ])),
      ]),
      if (_message != null) Padding(padding: const EdgeInsets.symmetric(vertical: 12),
          child: Semantics(liveRegion: true, child: Text(_message!))),
      const SizedBox(height: 18),
      const AdminHeading('Accès par personne', icon: Icons.manage_accounts_outlined),
      SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Afficher aussi les accès retirés'), value: _showRevoked,
          onChanged: (value) => setState(() => _showRevoked = value)),
      if (_grants != null && grants.isEmpty) const Text('Aucun accès à afficher.'),
      for (final person in order)
        Card(child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 4), child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_name(person), style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              AccountIdLine(person),
            ])),
            for (final grant in people[person]!)
              Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6), child: Wrap(
                spacing: 12, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(functionLabels[grant.function]!, style: Theme.of(context).textTheme.titleSmall),
                    Text(grant.active
                        ? 'Depuis le ${shortDate(grant.grantedAt)} · ${reasonLabel(grant.reasonCode)}${_by(grant.grantedBy, person)}'
                        : 'Retiré le ${shortDate(grant.revokedAt!)} · ${reasonLabel(grant.revokeReason)}${_by(grant.revokedBy, person)}',
                        style: Theme.of(context).textTheme.bodySmall),
                  ]),
                  if (grant.active && _reachable(grant.accountId))
                    OutlinedButton.icon(onPressed: _busy ? null : () => _revoke(grant),
                        icon: const Icon(Icons.remove_circle_outline), label: const Text('Retirer')),
                ],
              )),
          ],
        ))),
    ]);
  }
}

class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({required this.grant, required this.who});
  final GrantView grant;
  final String who;
  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  String _reason = 'FIN_DE_MISSION';

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Retirer cet accès ?'),
    content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('« ${functionLabels[widget.grant.function]} »\n${widget.who}\nCet accès se ferme tout de suite.'),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        isExpanded: true,
        initialValue: _reason,
        decoration: const InputDecoration(labelText: 'Motif'),
        items: [for (final r in revokeReasons.entries) DropdownMenuItem(value: r.key, child: Text(r.value))],
        onChanged: (value) => setState(() => _reason = value ?? _reason),
      ),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
      FilledButton(onPressed: () => Navigator.pop(context, _reason), child: const Text('Retirer')),
    ],
  );
}

/// A41: newest first, optional filter on one object, older pages on request.
class AuditPage extends StatefulWidget {
  const AuditPage({super.key, required this.session});
  final AgentSession session;
  @override
  State<AuditPage> createState() => _AuditPageState();
}

class _AuditPageState extends State<AuditPage> {
  static const pageSize = 50;
  static const objectTypes = {'': 'Tous', 'admin_grant': 'Habilitations', 'vehicle_photo': 'Photos de véhicule',
    'driver_document': 'Pièces justificatives'};
  static const actions = {
    'VEHICLE_PHOTO_READ': 'Consultation d’une photo du véhicule',
    'DRIVER_DOCUMENT_READ': 'Consultation d’un justificatif',
    'ADMIN_GRANT': 'Attribution d’un accès',
    'ADMIN_REVOKE': 'Retrait d’un accès',
    'ADMIN_POST_COMPLETED': 'Accès de l’adjoint complétés avec son poste',
    // K106: the bell sends the founder here when somebody else changed one of these.
    'SERVICE_PAUSE_CHANGED': 'Service mis en pause ou rouvert',
    'SUBSCRIPTION_CHANGED': 'Abonnement des chauffeurs changé',
    'APP_BUILD_CHANGED': 'Version Android changée',
    'ANNOUNCEMENT_SENT': 'Message envoyé à tout le monde',
    'ANNOUNCEMENT_WITHDRAWN': 'Message retiré',
    'PRICES_CHANGED': 'Prix changés',
    'PRICES_RESTORED': 'Prix précédents remis',
    'PROVIDER_RATES_APPLIED': 'Nouveaux frais de paiement appliqués',
    'PROVIDER_RATES_KEPT': 'Frais de paiement gardés comme avant',
    'PLATFORM_SETTING_CHANGED': 'Réglage changé',
    'ACTIVITY_NOTIFICATIONS_CHANGED': 'Notifications d’ouverture changées',
    'MAPS_PROVIDER_CHANGED': 'Carte changée',
    'FRANCE_OPENING_CHANGED': 'Courses en France ouvertes ou fermées',
    'DRIVER_FILE_STEPS_CHANGED': 'Longueur du dossier chauffeur changée',
    'COMMERCIAL_CREATED': 'Commercial créé',
    'COMMERCIAL_STOPPED': 'Commercial arrêté',
    'COMMERCIAL_RESUMED': 'Commercial repris',
    'MONTHLY_OFFER_ACCEPTED': 'Remise du mois accordée',
    'MONTHLY_OFFER_REFUSED': 'Remise du mois refusée',
    'MONTHLY_OFFER_STOPPED': 'Remise du mois arrêtée',
    'EXAMINER_ACCOUNT_ON': 'Compte d’examen allumé',
    'EXAMINER_ACCOUNT_OFF': 'Compte d’examen éteint',
    'ACCOUNT_DEVICE_SEARCH': 'Recherche d’appareils',
    'FOUNDER_NOTES_READ': 'Carnet du fondateur ouvert',
  };
  /// What an action is about, for those without words of their own: never a technical name as a title (its code is under it).
  static const objects = {
    'account_device': 'Appareils utilisés', 'activity_notification_setting': 'Notifications d’ouverture', 'admin_grant': 'Accès d’un membre',
    'admin_invitation': 'Invitation dans l’équipe', 'admin_trusted_device': 'Appareil de confiance', 'announcement': 'Message à tout le monde',
    'app_build_floor': 'Version Android', 'commercial': 'Commercial', 'connection_city': 'Connexions par ville', 'driver_application': 'Dossier chauffeur',
    'driver_document': 'Pièce justificative', 'driver_file_step_setting': 'Longueur du dossier chauffeur', 'driver_piece_review': 'Pièce d’un chauffeur',
    'driver_withdrawal': 'Demande de retrait d’un chauffeur', 'email_budget': 'Budget d’e-mails', 'email_budget_raise': 'Budget d’e-mails',
    'fare_schedule': 'Prix', 'founder_notes': 'Carnet du fondateur', 'identity_account': 'Compte', 'identity_video': 'Vidéo d’identité',
    'incident': 'Signalement', 'key_file_piece_setting': 'Pièces importantes du dossier', 'ledger': 'Comptes d’argent', 'maps_choice': 'Carte',
    'payment': 'Paiement', 'payment_dispute': 'Contestation de paiement', 'platform_setting': 'Réglage', 'privacy_email_deletion': 'Suppression par e-mail',
    'privacy_request': 'Demande sur des données personnelles', 'promotion': 'Offre', 'provider_balance_gauge': 'Solde chez l’opérateur',
    'provider_gap': 'Écart avec l’opérateur', 'provider_rates': 'Frais de paiement', 'referral_bonus': 'Bonus de parrainage', 'region_opening': 'Courses en France', 'service_pause': 'Service',
    'staff_push_device': 'Notifications d’un membre', 'statistics_category': 'Statistiques', 'subscription_policy': 'Abonnement des chauffeurs',
    'support_mail': 'Boîte assistance', 'support_mail_attachment': 'Pièce jointe de la boîte assistance', 'support_mail_delivery': 'Boîte assistance',
    'support_mail_message': 'Message de la boîte assistance', 'support_mail_thread': 'Conversation de la boîte assistance',
    'vehicle_condition': 'État d’un véhicule', 'vehicle_photo': 'Photo d’un véhicule', 'voyage': 'Voyage', 'voyage_reservation': 'Place de voyage',
    'withdrawal': 'Retrait',
  };
  final _objectId = TextEditingController();
  String _objectType = '';
  final List<AuditEntry> _entries = [];
  bool _busy = false, _more = false;
  String? _message;
  /// The team, to say who did it in words; null when this reader does not see it, and the reference stays readable below.
  List<TeamMember>? _members;
  AgentSession get s => widget.session;

  /// « par toi », « par le fondateur », « par carine.fouda@gmail.com »; empty for the server itself.
  String _by(String? account) {
    if (account == null || !uuidPattern.hasMatch(account)) return '';
    if (account == s.client?.accountId) return ' · par toi';
    final member = _members?.where((m) => m.accountId == account).firstOrNull;
    if (member == null) return '';
    return member.superAdmin ? ' · par le fondateur' : ' · par ${member.email ?? staffPosts[member.post] ?? 'l’équipe'}';
  }

  Future<void> _readTeam() async {
    if (!s.canManageTeam) return;
    try {
      final members = (await s.api.team(s.client!, s.clientRef, s.admin!)).members;
      if (mounted) setState(() => _members = members);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
    }
  }

  @override
  void initState() {
    super.initState();
    _load(reset: true);
    _readTeam();
  }

  @override
  void dispose() {
    _objectId.dispose();
    super.dispose();
  }

  Future<void> _load({required bool reset}) async {
    if (_busy) return;
    setState(() { _busy = true; _message = null; });
    try {
      final id = _objectId.text.replaceAll(RegExp(r'[\s\u200B]'), '');
      final page = await s.api.audit(s.client!, s.clientRef, s.admin!,
          objectType: _objectType.isEmpty ? null : _objectType, objectId: id.isEmpty ? null : id,
          cursor: reset || _entries.isEmpty ? null : _entries.last.id, limit: pageSize);
      if (mounted) {
        setState(() {
          if (reset) _entries.clear();
          _entries.addAll(page);
          _more = page.length == pageSize;
        });
      }
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _message = messageFor(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListView(padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < 600 ? 16 : 24), children: [
    Text('Journal d’audit', style: Theme.of(context).textTheme.headlineSmall),
    const SizedBox(height: 6),
    Text('Uniquement des références et des codes. Le journal ne contient ni pièce, ni nom, ni secret.',
        style: Theme.of(context).textTheme.bodySmall),
    const SizedBox(height: 12),
    AdminPanel(gap: 12, children: [
      AdminColumns(minWidth: 264, children: [
        DropdownButtonFormField<String>(
        isExpanded: true,
        initialValue: _objectType,
        decoration: const InputDecoration(labelText: 'Objet'),
        items: [for (final e in objectTypes.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
        onChanged: (value) => setState(() => _objectType = value ?? ''),
        ),
        TextField(controller: _objectId, decoration: const InputDecoration(labelText: 'Référence de l’objet (facultatif)')),
      ]),
      Align(alignment: Alignment.centerLeft,
          child: FilledButton(onPressed: _busy ? null : () => _load(reset: true), child: const Text('Filtrer'))),
    ]),
    if (_message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_message!)),
    const SizedBox(height: 18),
    const AdminHeading('Actions sensibles', icon: Icons.history, subtitle: 'De la plus récente à la plus ancienne'),
    const SizedBox(height: 8),
    if (!_busy && _entries.isEmpty && _message == null) const Text('Aucune entrée.'),
    for (final e in _entries) ...[
      AdminPanel(key: ValueKey(e.id), gap: 5, children: [
        Text(actions[e.eventType] ?? objects[e.objectType] ?? 'Autre action',
            style: Theme.of(context).textTheme.titleMedium),
        Wrap(spacing: 10, runSpacing: 4, children: [
          Text('${shortDate(e.occurredAt)}${_by(e.actorRef)}', style: Theme.of(context).textTheme.bodySmall),
          Text(e.outcome == 'APPLIED' ? 'Effectué' : e.outcome, style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: e.outcome == 'APPLIED' ? AdminColors.soft : AdminColors.amber)),
        ]),
        Text('${e.eventType} · ${e.outcome}', style: Theme.of(context).textTheme.bodySmall),
        AdminHelp(title: 'Références et motif', child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SelectableText('Agent · ${e.actorScope}\n${e.actorRef ?? '-'}'),
            const SizedBox(height: 8),
            SelectableText('Objet · ${e.objectType}\n${e.objectRef ?? '-'}'),
            const SizedBox(height: 8),
            SelectableText('Motif · ${e.reasonCode}'),
          ],
        )),
      ]),
      const SizedBox(height: 8),
    ],
      if (_more) OutlinedButton.icon(onPressed: _busy ? null : () => _load(reset: false),
          icon: const Icon(Icons.expand_more), label: const Text('Entrées plus anciennes')),
  ]);
}
