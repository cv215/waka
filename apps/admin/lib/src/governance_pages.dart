import 'package:flutter/material.dart';

import 'admin_theme.dart';
import 'agent_session.dart';
import 'models.dart';

export 'access_switches.dart' show functionDetails, functionLabels;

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
    // K119: a break, and what the founder changed in a post.
    'TEAM_PAUSE': 'Mise en pause',
    'TEAM_POST_SETTING': 'Poste changé par le fondateur',
  }[code] ?? code;
}

const _months = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];

/// « 29 déc. 2026 à 00:33 ».
String shortDate(DateTime value) {
  final d = value.toLocal();
  return '${d.day == 1 ? '1er' : d.day} ${_months[d.month - 1]} ${d.year} à ${'${d.hour}'.padLeft(2, '0')}:${'${d.minute}'.padLeft(2, '0')}';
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
    'COMMERCIAL_CREATED': 'Code de prospecteur créé',
    'COMMERCIAL_STOPPED': 'Code de prospecteur arrêté',
    'COMMERCIAL_RESUMED': 'Code de prospecteur repris',
    'COMMERCIAL_LINKED': 'Code de prospecteur relié à un compte',
    'PROSPECTING_READ': '« Mes inscrits » ouvert par un prospecteur',
    'ADMIN_INVITATION_CREATED': 'Invitation dans l’équipe envoyée',
    'ADMIN_INVITATION_ACCEPTED': 'Invitation dans l’équipe acceptée',
    'ADMIN_INVITATION_CANCELLED': 'Invitation dans l’équipe annulée',
    'ADMIN_POST_CHANGED': 'Poste d’un membre changé',
    'ADMIN_POST_SETTING': 'Accès ouvert ou fermé à un poste',
    'ADMIN_TEAM_PAUSED': 'Membre mis en pause',
    'ADMIN_TEAM_RESUMED': 'Membre revenu de pause',
    'ADMIN_TEAM_REMOVAL': 'Membre retiré de l’équipe',
    'SPONSOR_GIVEN': 'Parrain donné à une personne',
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
    'app_build_floor': 'Version Android', 'commercial': 'Prospecteur', 'admin_post_setting': 'Accès d’un poste', 'connection_city': 'Connexions par ville', 'driver_application': 'Dossier chauffeur',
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
    return member.superAdmin ? ' · par le fondateur' : ' · par ${member.name ?? member.email ?? staffPosts[member.post] ?? 'l’équipe'}';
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
