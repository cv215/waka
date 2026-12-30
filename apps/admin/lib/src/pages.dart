import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'account_id.dart';
import 'admin_api.dart' show ApiProblem;
import 'admin_theme.dart';
import 'contact_number.dart' show ContactNumberCard;
import 'driver_file_steps_page.dart';
import 'driver_pieces_page.dart';
import 'expired_papers_page.dart';
import 'driver_withdrawals.dart';
import 'end_date.dart';
import 'filed_documents_page.dart';
import 'agent_session.dart';
import 'google_sign_in_box.dart';
import 'identity_videos_page.dart';
import 'key_file_pieces_page.dart';
import 'models.dart';
import 'qr_square.dart';
import 'reply_choices.dart';
import 'request_checklist.dart';
import 'review_reasons.dart';
import 'shell.dart';
import 'tasks.dart';
import 'vehicle_conditions_page.dart';
import 'voyage_seats_page.dart';

export 'shell.dart' show Workspace, Wordmark;

/// The sign-in steps, then the administration itself (see shell.dart).
class AdminHome extends StatelessWidget {
  const AdminHome({super.key, required this.session});
  final AgentSession session;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: session,
    builder: (context, _) => session.step == AgentStep.ready
        ? Workspace(session: session)
        : _signIn(context),
  );

  Widget _signIn(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 540;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: wide ? scheme.surface : scheme.surfaceContainerLow,
      body: SafeArea(child: Center(child: Container(
        constraints: const BoxConstraints(maxWidth: 484),
        margin: EdgeInsets.symmetric(vertical: wide ? 20 : 0),
        child: Material(
          color: scheme.surfaceContainerLow,
          shape: wide ? const RoundedRectangleBorder(borderRadius: AdminRadii.sheet) : null,
          clipBehavior: Clip.antiAlias,
          child: LoginPanel(session: session),
        ),
      ))),
    );
  }
}

class LoginPanel extends StatefulWidget {
  const LoginPanel({super.key, required this.session});
  final AgentSession session;
  @override
  State<LoginPanel> createState() => _LoginPanelState();
}

class _LoginPanelState extends State<LoginPanel> {
  final _input = TextEditingController(), _email = TextEditingController(), _password = TextEditingController();
  bool _showPassword = false;
  AgentSession get s => widget.session;

  @override
  void dispose() {
    _input.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  /// The client session is open: the typed password and code leave the page.
  void _forgetSecrets() {
    if (s.client != null) {
      _password.clear();
      _input.clear();
    }
  }

  // The logo scrolls with the form so every field stays reachable with a keyboard open.
  Widget _panel(String title, String help, List<Widget> fields) {
    final text = Theme.of(context).textTheme;
    return ListView(shrinkWrap: true, padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < 540 ? 20 : 32), children: [
      const Align(alignment: Alignment.centerLeft, child: FittedBox(fit: BoxFit.scaleDown, child: Wordmark())),
      const SizedBox(height: 28),
      Semantics(header: true, child: Text(title, style: text.headlineSmall)),
      if (help.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text(help, style: text.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      ],
      const SizedBox(height: 20),
      ...fields,
    ]);
  }

  // The session can also report a successful confirmation here.
  Widget _message() => Padding(padding: const EdgeInsets.only(top: 12), child: Semantics(liveRegion: true,
    child: DecoratedBox(
      decoration: BoxDecoration(color: AdminColors.chip, borderRadius: AdminRadii.control),
      child: Padding(padding: const EdgeInsets.all(12), child: Text(s.error!)),
    ),
  ));

  @override
  Widget build(BuildContext context) {
    if (s.step == AgentStep.starting) {
      return const SingleChildScrollView(padding: EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
        FittedBox(fit: BoxFit.scaleDown, child: Wordmark()),
        SizedBox(height: 24),
        CircularProgressIndicator(),
        SizedBox(height: 16),
        Text('Ouverture de l’administration…'),
      ]));
    }
    if (s.step == AgentStep.signIn || s.step == AgentStep.reset) return _credentials(context);
    final (title, help, label, action) = switch (s.step) {
      AgentStep.secondFactor => ('Second facteur', 'Saisis les 6 chiffres de ton application d’authentification. '
          'À la première connexion, affiche d’abord le QR code.',
          'Code de l’application', 'Ouvrir l’administration'),
      AgentStep.enrollment => ('Première configuration', 'Dans ton application d’authentification, touche « + », '
          'scanne ce QR code et saisis le premier code à 6 chiffres.',
          'Premier code de l’application', 'Confirmer'),
      _ => ('', '', '', ''),
    };
    Future<void> submit() async {
      final value = AgentSession.digitsOnly(_input.text);
      switch (s.step) {
        case AgentStep.secondFactor: await s.openWithAuthenticator(value);
        case AgentStep.enrollment: await s.confirmEnrollment(value);
        case AgentStep.starting || AgentStep.signIn || AgentStep.reset || AgentStep.ready: break;
      }
      _input.clear();
    }

    final text = Theme.of(context).textTheme;
    return _panel(title, help, [
      if (s.enrollment != null) ...[
        Center(child: Semantics(
          label: 'QR code de configuration de l’application d’authentification',
          image: true,
          child: QrSquare(data: s.enrollment!.uri, size: 232),
        )),
        const SizedBox(height: 12),
        const Text('Sans QR code, choisis « Saisir une clé ». Elle ne s’affiche qu’une fois. Ne la note nulle part ailleurs.'),
        const SizedBox(height: 6),
        SelectableText(s.enrollment!.secret, style: const TextStyle(fontFamily: 'monospace', fontSize: 18)),
        Text('Basé sur le temps · 6 chiffres · 30 secondes', style: text.bodySmall),
        const SizedBox(height: 16),
      ],
      TextField(
        controller: _input,
        decoration: InputDecoration(labelText: label),
        keyboardType: TextInputType.number,
        obscureText: true,
        onSubmitted: (_) => submit(),
      ),
      if (s.step == AgentStep.secondFactor && s.api.remembersDevices)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: s.rememberDevice,
          onChanged: s.busy ? null : (value) => s.setRememberDevice(value ?? false),
          title: const Text('Rester connecté sur cet appareil'),
          subtitle: const Text('Jamais sur un appareil partagé. Accès sans mot de passe ni code '
              'jusqu’à 30 jours d’inactivité ou 90 jours au total.'),
        ),
      const SizedBox(height: 12),
      FilledButton(onPressed: s.busy ? null : submit, child: _busyLabel(action)),
      if (s.canConfirmAddress) ...[
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          onPressed: s.busy ? null : () { _input.clear(); s.confirmAddress(); },
          icon: const Icon(Icons.mark_email_read_outlined),
          label: const Text('Confirmer mon adresse'),
        ),
      ],
      if (s.step == AgentStep.secondFactor) ...[
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: s.busy ? null : () { _input.clear(); s.startEnrollment(); },
          icon: const Icon(Icons.qr_code_2),
          label: const Text('Première connexion : afficher le QR code'),
        ),
      ],
      if (s.step == AgentStep.enrollment) ...[
        const SizedBox(height: 8),
        TextButton(onPressed: s.busy ? null : () { _input.clear(); s.backToSecondFactor(); },
            child: const Text('Mon application est déjà configurée')),
      ],
      if (s.error != null) _message(),
      if (s.client != null) ...[
        const Divider(height: 36),
        AccountIdLine(s.client!.accountId, label: 'Ton identifiant de compte'),
        const SizedBox(height: 4),
        Text('Transmets-le au fondateur s’il te le demande. Ce n’est pas un mot de passe.', style: text.bodySmall),
      ],
      const SizedBox(height: 12),
      Text(s.api.remembersDevices
          ? 'Sans « Rester connecté », recharger la page te déconnecte.'
          : 'Session non enregistrée. Recharger la page te déconnecte.', style: text.bodySmall),
    ]);
  }

  /// The label keeps its width while a request runs: the words stay in place, hidden, under the spinner.
  Widget _busyLabel(String text) => Stack(alignment: Alignment.center, children: [
    Opacity(opacity: s.busy ? 0 : 1, child: Text(text)),
    if (s.busy) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5)),
  ]);

  Widget _passwordField({required String label, required bool newPassword, required VoidCallback onSubmitted}) => TextField(
    key: ValueKey(label),
    controller: _password,
    obscureText: !_showPassword,
    autocorrect: false,
    enableSuggestions: false,
    maxLength: 128,
    autofillHints: [newPassword ? AutofillHints.newPassword : AutofillHints.password],
    onSubmitted: (_) => onSubmitted(),
    decoration: InputDecoration(
      labelText: label,
      helperText: newPassword ? '10 caractères minimum' : null,
      counterText: '',
      suffixIcon: IconButton(
        tooltip: _showPassword ? 'Masquer le mot de passe' : 'Afficher le mot de passe',
        onPressed: () => setState(() => _showPassword = !_showPassword),
        icon: Icon(_showPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined),
      ),
    ),
  );

  Widget _credentials(BuildContext context) {
    final reset = s.step == AgentStep.reset, codeSent = s.resetEmail != null;
    Future<void> submit() async {
      if (!reset) {
        await s.signIn(_email.text, _password.text);
      } else if (!codeSent) {
        await s.requestReset(_email.text);
        _input.clear();
        _password.clear();
      } else {
        await s.confirmReset(_input.text.trim(), _password.text);
        if (s.error == 'Code incorrect ou expiré.') _input.clear();
      }
      if (s.client != null) TextInput.finishAutofillContext();
      _forgetSecrets();
    }

    final (title, help, action) = !reset
        ? ('Connexion agent', '', 'Se connecter')
        : !codeSent
        ? ('Mot de passe oublié', 'Tu recevras un code à 6 chiffres à l’adresse de ton compte.', 'Recevoir un code')
        : s.confirmingAddress
        ? ('Confirmer ton adresse', 'Code envoyé à ${s.resetEmail}. Garde le même mot de passe ou choisis-en un nouveau.', 'Confirmer mon adresse')
        : ('Nouveau mot de passe', 'Code envoyé à ${s.resetEmail}.', 'Changer le mot de passe');
    final text = Theme.of(context).textTheme;
    return AutofillGroup(child: _panel(title, help, [
      if (!codeSent) ...[
        TextField(
          key: const ValueKey('email'),
          controller: _email,
          readOnly: s.busy,
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          autofillHints: const [AutofillHints.email],
          maxLength: 254,
          onSubmitted: (_) => reset ? submit() : null,
          decoration: const InputDecoration(labelText: 'Adresse e-mail', counterText: ''),
        ),
        const SizedBox(height: 16),
      ],
      if (reset && codeSent) ...[
        TextField(
          key: const ValueKey('code'),
          controller: _input,
          readOnly: s.busy,
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
          decoration: const InputDecoration(labelText: 'Code à 6 chiffres'),
        ),
        const SizedBox(height: 16),
      ],
      if (!reset) _passwordField(label: 'Mot de passe', newPassword: false, onSubmitted: submit),
      if (reset && codeSent)
        _passwordField(label: s.confirmingAddress ? 'Mot de passe' : 'Nouveau mot de passe', newPassword: true, onSubmitted: submit),
      const SizedBox(height: 20),
      FilledButton(onPressed: s.busy ? null : submit, child: _busyLabel(action)),
      if (!reset)
        Center(child: TextButton(
          onPressed: s.busy ? null : () { _password.clear(); s.startReset(); },
          child: const Text('Mot de passe oublié ?'),
        )),
      if (reset)
        Center(child: TextButton(
          onPressed: s.busy ? null : () { _input.clear(); _password.clear(); s.backToSignIn(); },
          child: const Text('Retour à la connexion'),
        )),
      if (!reset && googleSignInConfigured) ...[
        Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Row(children: [
          const Expanded(child: Divider()),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Text('ou', style: text.bodySmall)),
          const Expanded(child: Divider()),
        ])),
        GoogleSignInBox(enabled: !s.busy, onToken: s.signInWithGoogle),
      ],
      if (s.error != null) _message(),
      const Divider(height: 24),
      Text(s.api.remembersDevices
          ? 'À l’étape du code, tu pourras choisir de rester connecté.'
          : 'Session non enregistrée. Recharger la page te déconnecte.', style: text.bodySmall),
      const AdminHelp(title: 'Tu as reçu une invitation ?', child: Text(
          'Crée ton compte sur ouimoon.com ou dans l’application avec l’adresse invitée, puis connecte-toi ici.')),
    ]));
  }
}

class QueuePage extends StatefulWidget {
  const QueuePage({super.key, required this.session});
  final AgentSession session;
  @override
  State<QueuePage> createState() => _QueuePageState();
}

class _QueuePageState extends State<QueuePage> {
  List<WorkItem>? _items;
  /// The cursor of the next page (founder, 13 December 2026: more than a million files), or null at the end.
  String? _error, _next;
  bool _loading = false;
  /// His own driver file, when it waits for a decision.
  OwnApplication? _own;
  AgentSession get s => widget.session;
  final _filesScroll = ScrollController();
  final _toolsScroll = ScrollController();

  @override
  void dispose() {
    _filesScroll.dispose();
    _toolsScroll.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Founder, 16 December 2026: his own file seemed lost, since nobody examines his own. Only a help: without a file, or
  /// if it cannot be read, the queue shows as before.
  Future<void> _loadOwn() async {
    OwnApplication? own;
    try {
      own = await s.api.ownApplication(s.client!, s.clientRef);
    } on Object catch (_) {
      own = null;
    }
    if (mounted) setState(() => _own = own != null && own.waiting ? own : null);
  }

  Future<void> _load({bool more = false}) async {
    if (!s.canExamine) return;
    if (!more) _loadOwn();
    setState(() { _loading = true; _error = null; });
    try {
      final (items, next) = await s.api.workItemsPage(s.client!, s.clientRef, s.admin!, after: more ? _next : null);
      if (mounted) setState(() { _items = more ? [...?_items, ...items] : items; _next = next; });
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _error = messageFor(problem));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open(String applicationId) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ReviewPage(session: s, applicationId: applicationId)));
    if (mounted) await _load();
  }

  Widget _shortcuts({required bool rail}) {
    Widget link(IconData icon, String title, WidgetBuilder page, {Key? key}) =>
        FilledButton.tonalIcon(key: key, icon: Icon(icon, size: 19), label: Text(title),
            style: FilledButton.styleFrom(alignment: Alignment.centerLeft, backgroundColor: AdminColors.chip,
                foregroundColor: AdminColors.ink, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12)),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: page)));
    final tools = [
      // Founder, 6 December 2026: the identity videos (drivers' and clients') wait in a list of their own.
      link(Icons.video_camera_front_outlined, 'Vidéos d’identité', (_) => IdentityVideosPage(session: s)),
      // Founder, 11 December 2026: each approved driver classes his car on three levels; examiners check it on the photos.
      link(Icons.directions_car_outlined, 'États des voitures', (_) => VehicleConditionsPage(session: s)),
      // Founder, 16 December 2026: an approved driver sends the pieces he lacked; he keeps driving meanwhile.
      link(Icons.fact_check_outlined, 'Pièces à examiner', (_) => DriverPiecesQueuePage(session: s),
          key: const Key('open-driver-pieces')),
      // Founder, 25 December 2026: he alone chooses what a driver gives before sending his file.
      link(Icons.format_list_numbered_outlined, 'Longueur du dossier chauffeur', (_) => DriverFileStepsPage(session: s),
          key: const Key('open-file-steps')),
      // Founder, 24 December 2026: the team chooses the pieces the daily reminder names first.
      link(Icons.priority_high_outlined, 'Pièces importantes de la relance', (_) => KeyFilePiecesPage(session: s),
          key: const Key('open-key-pieces')),
      // Founder, 11 December 2026: the passenger seats of a minibus or a coach, for voyages only (up to 30).
      link(Icons.airport_shuttle_outlined, 'Places des voyages', (_) => VoyageSeatsPage(session: s)),
      // Founder, 13 December 2026: an approved driver is withdrawn on request, decided by the chief examiner or an admin.
      link(Icons.verified_user_outlined, 'Chauffeurs approuvés', (_) => ApprovedDriversList(session: s),
          key: const Key('open-approved-drivers')),
      link(Icons.person_off_outlined, 'Demandes de retrait de chauffeurs', (_) => WithdrawalsList(session: s),
          key: const Key('open-withdrawals')),
      // Founder, 26 December 2026: an expired paper of the car is reminded, never blocking; the team sees who has one.
      link(Icons.event_busy_outlined, 'Papiers expirés', (_) => ExpiredPapersPage(session: s),
          key: const Key('open-expired-papers')),
      // Founder, 26 December 2026: every document sent, by lot (drivers, clients), town and person, examined or not.
      link(Icons.folder_copy_outlined, 'Documents classés', (_) => FiledDocumentsPage(session: s),
          key: const Key('open-filed-documents')),
    ];
    Widget group(String title, List<Widget> links) => Column(crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6, children: [AdminHeading(title), ...links]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (!rail) const SizedBox(height: 8),
      group('Vérifications', tools.sublist(0, 3)),
      const SizedBox(height: 18),
      group('Dossier et véhicule', tools.sublist(3, 6)),
      const SizedBox(height: 18),
      group('Chauffeurs', tools.sublist(6, 9)),
      const SizedBox(height: 18),
      group('Chauffeurs et clients', tools.sublist(9)),
      const SizedBox(height: 6),
      const AdminHelp(title: 'Où vérifier les pièces ?', child: Text(
          'Avant approbation, ouvre le dossier. Après, utilise « Pièces à examiner ». Les vidéos ont leur propre liste. '
          'Pour retrouver un document déjà envoyé, ouvre « Documents classés ».')),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    if (!s.canExamine) {
      return const Padding(padding: EdgeInsets.all(24),
          child: Text('La fonction ADMISSION est nécessaire pour examiner les dossiers.'));
    }
    return LayoutBuilder(builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(15) / 15;
      final side = box.maxWidth < 600 ? 16.0 : 24.0;
      final split = box.maxWidth >= 740 * scale.clamp(1.0, double.infinity);
      if (!split) {
        // A short queue takes just the space it needs. Even with several pages of files, the tools
        // remain directly below it and scroll independently, never between applications.
        Widget pane(ScrollController controller, Widget child) => ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: Scrollbar(controller: controller, thumbVisibility: true, thickness: 4, child: child),
        );
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ConstrainedBox(constraints: BoxConstraints(maxHeight: box.maxHeight * 0.60),
              child: pane(_filesScroll, _files(side: side, compact: true))),
          const Divider(),
          Expanded(child: ColoredBox(color: AdminColors.wash, child: pane(_toolsScroll, ListView(
            controller: _toolsScroll, primary: false, padding: EdgeInsets.fromLTRB(side, 0, side, 24),
            children: [_shortcuts(rail: false)],
          )))),
        ]);
      }
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: _files(side: side, compact: false)),
        SizedBox(width: 300.0 * scale.clamp(1.0, 1.4), child: ListView(
          primary: false, padding: EdgeInsets.fromLTRB(0, side + 8, side, 32), children: [_shortcuts(rail: true)],
        )),
      ]);
    });
  }

  Widget _files({required double side, required bool compact}) {
    final items = _items, text = Theme.of(context).textTheme, now = DateTime.now();
    final ordered = [...?items]..sort((a, b) => a.submittedAt.compareTo(b.submittedAt));
    return ListView(controller: compact ? _filesScroll : null, shrinkWrap: compact,
        padding: EdgeInsets.fromLTRB(side, compact ? 6 : side, side, compact ? 12 : 32), children: [
      AdminHeading('Candidatures à examiner', count: items == null ? null : '${items.length}',
          subtitle: ordered.isEmpty ? null : _next == null ? 'Plus anciens d’abord' : 'Plus anciens d’abord · 50 par page',
          trailing: IconButton(tooltip: 'Actualiser', onPressed: _loading ? null : _load,
              style: IconButton.styleFrom(backgroundColor: AdminColors.accentWash, foregroundColor: AdminColors.accent),
              icon: const Icon(Icons.refresh))),
      if (!s.canManageGrants && _own == null)
        Text('Ton dossier est exclu de la file.', style: text.bodySmall),
      SizedBox(height: compact ? 6 : 16),
      // Founder, 16 December 2026 (« fais moi voir mon propre dossier », « Voir et valider, moi seul »).
      if (_own case final own?) Card(key: const Key('own-application-waiting'), margin: const EdgeInsets.only(bottom: 16),
          child: s.canManageGrants ? ListTile(
        leading: const Icon(Icons.person_pin_outlined),
        title: const Text('Ton propre dossier'),
        subtitle: Text('${own.category == 'taxi' ? 'Taxi' : 'Voiture personnelle'} en attente. Toi seul peux valider.'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _open(own.applicationId),
      ) : ListTile(
        leading: const Icon(Icons.hourglass_top_outlined),
        title: const Text('Ton dossier est en attente'),
        subtitle: Text('${own.category == 'taxi' ? 'Taxi' : 'Voiture personnelle'} · Seul un autre membre de l’équipe habilité peut l’examiner.'),
      )),
      if (_error != null) Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
      if (items != null && items.isEmpty) Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: AdminColors.accentWash, borderRadius: AdminRadii.tile),
        child: Row(children: [
          Icon(Icons.inbox_outlined, size: 26, color: AdminColors.accent),
          const SizedBox(width: 12),
          Expanded(child: Text(_own == null || s.canManageGrants ? 'Aucun dossier en attente.' : 'Aucun autre dossier en attente.',
              style: text.titleSmall)),
      ])),
      for (final (i, item) in ordered.indexed) ...[
        if (i > 0) const Divider(indent: 40),
        TaskRow(
          icon: item.category == 'taxi' ? Icons.local_taxi_outlined : Icons.directions_car_outlined,
          title: '${item.applicationId == _own?.applicationId ? 'Ton dossier' : 'Dossier'} ${item.category == 'taxi' ? 'taxi' : 'voiture personnelle'}',
          detail: compact && item.version == 1 ? '' : 'V${item.version}', actionLabel: 'Ouvrir',
          pill: waitedShort(item.submittedAt, now),
          urgency: byAge(item.submittedAt, now),
          onTap: () => _open(item.applicationId),
        ),
      ],
      if (_next != null) Padding(padding: const EdgeInsets.only(top: 12), child: OutlinedButton.icon(
          key: const Key('queue-next'), onPressed: _loading ? null : () => _load(more: true),
          icon: const Icon(Icons.expand_more), label: const Text('Voir les 50 dossiers suivants'))),
    ]);
  }
}

const _fileStates = {'draft': 'commencé, pas encore envoyé', 'submitted': 'à examiner', 'correction_requested': 'correction demandée', 'refused': 'refusé',
  'approved': 'approuvé', 'withdrawn': 'retiré'};
const _pieceStates = {'received': 'à examiner', 'accepted': 'acceptée', 'to_correct': 'à corriger'};

class ReviewPage extends StatefulWidget {
  const ReviewPage({super.key, required this.session, required this.applicationId, this.onDone});
  final AgentSession session;
  final String applicationId;
  /// Shown beside the work list: called once the decision is saved, instead of leaving the page.
  final VoidCallback? onDone;
  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage> {
  Detail? _detail;
  List<Review> _reviews = [];
  final Map<String, Uint8List> _images = {};
  final _reason = TextEditingController(), _details = TextEditingController();
  String _action = 'request_correction';
  /// Catalogue v2: requirement code -> reason code, for vehicle documents approved without being covered.
  final Map<String, String> _waivers = {};
  String? _error, _decisionKey, _decisionBody;
  bool _busy = false;
  /// Préremplissage (fondateur, 12 décembre 2026) : la décision suit l'examen tant que l'examinateur ne l'a pas
  /// choisie lui-même ; le motif et l'explication ne sont remplacés que s'ils sont encore ceux qu'on a écrits.
  bool _actionChosen = false, _customReason = false;
  String? _proposedAction;
  /// Null once the examiner chose a reason in the list: from then on it is theirs, never replaced.
  String? _writtenReason = '';
  String _writtenDetails = '', _proposedReason = '', _proposedDetails = '';
  final _omitted = <String>{}, _removedCorrections = <String>{};
  bool _reviewText = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _reason.dispose();
    _details.dispose();
    super.dispose();
  }

  /// [keep]: the driver completed his file meanwhile (K94). What was already judged stays, the new pieces come in.
  Future<void> _load({bool keep = false}) async {
    setState(() { _busy = true; _error = null; });
    try {
      final detail = await s.api.detail(s.client!, s.clientRef, s.admin!, widget.applicationId);
      if (!mounted) return;
      setState(() {
        final judged = {if (keep) for (final r in _reviews) r.id: r};
        _detail = detail;
        _reviews = [
          for (final view in photoViews)
            if (detail.photos[view] != null) judged[detail.photos[view]] ?? Review(label: '$view · ${photoLabels[view]}', id: detail.photos[view]!, isPhoto: true, view: view),
          for (final r in detail.requirements)
            if (r.documentId != null) judged[r.documentId] ?? Review(label: r.document, id: r.documentId!, isPhoto: false, asksEndDate: endDateCodes.contains(r.code)),
        ];
        _decisionKey = null;
        _decisionBody = null;
        if (keep) {
          final ids = {for (final r in _reviews) r.id};
          _images.removeWhere((id, _) => !ids.contains(id));
          _omitted.retainAll(_missing().map((m) => m.id));
          _removedCorrections.retainAll(ids);
          final open = {for (final r in _uncovered) r.code};
          _waivers.removeWhere((code, _) => !open.contains(code));
          _propose(selectionChanged: true);
          _error = 'Le chauffeur vient de compléter son dossier. Il a été relu et tes avis sont gardés : regarde ce qui a changé, puis enregistre.';
          return;
        }
        _images.clear();
        _waivers.clear();
        _omitted.clear();
        _removedCorrections.clear();
        _reviewText = false;
        _action = 'request_correction';
        _actionChosen = false;
        _customReason = false;
        _reason.clear();
        _details.clear();
        _writtenReason = '';
        _writtenDetails = '';
        _propose();
      });
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _error = messageFor(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Loaded only on request: each read of a candidate's file is written to the audit journal.
  Future<void> _show(Review review) async {
    try {
      final bytes = await s.api.image(s.client!, s.clientRef, s.admin!, photo: review.isPhoto, id: review.id);
      if (mounted) setState(() => _images[review.id] = bytes);
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _error = messageFor(problem));
    }
  }

  Requirement? _requirementOf(Review review) =>
      review.isPhoto ? null : _detail!.requirements.where((r) => r.documentId == review.id).firstOrNull;

  ItemKind _kind(Review review) {
    final requirement = _requirementOf(review);
    if (requirement == null) return ItemKind.photo;
    return const {'IDENTITY', 'DRIVING_LICENCE'}.contains(requirement.code) ||
            (!documentNames.containsKey(requirement.code) && requirement.requiredForSubmission)
        ? ItemKind.personDocument
        : ItemKind.vehicleDocument;
  }

  String _key(Review review) => review.isPhoto ? review.view! : _requirementOf(review)?.code ?? review.id;

  static String _photoName(String view) => 'Photo « ${photoLabels[view]} »';
  static String _documentName(Requirement r) => documentNames[r.code] ?? r.document;

  List<JudgedItem> _judged() => [
    for (final r in _reviews)
      JudgedItem(
        key: _key(r),
        kind: _kind(r),
        name: r.isPhoto ? _photoName(r.view!) : _documentName(_requirementOf(r)!),
        result: r.result,
        reason: r.reason,
        expired: (_requirementOf(r)?.expired ?? false) && !r.readValid,
        acceptedBefore: _requirementOf(r)?.reviewState == 'accepted',
      ),
  ];

  /// What the candidate still has to send: photos, established pieces (unless waived at approval), vehicle details.
  List<MissingItem> _missing() {
    final detail = _detail!;
    return [
      for (final view in photoViews.where((v) => detail.photos[v] == null)) MissingItem(_photoName(view), id: 'photo-$view'),
      for (final r in detail.requirements)
        if (r.documentId == null && r.established && !(_action == 'approve' && _waivers.containsKey(r.code)))
          MissingItem(_documentName(r), id: 'doc-${r.code}'),
      for (final field in detail.missingVehicleFields) MissingItem('Véhicule : ${_vehicleLabel(field)}', id: 'field-$field', information: true),
    ];
  }

  // Selection only affects the request. Eligibility always uses the complete file.
  List<MissingItem> _requested() => [
    for (final m in _missing())
      if (_action != 'request_correction' || !_omitted.contains(m.id)) m,
  ];

  List<RequestLine> _requestLines() => [
    for (final m in _missing())
      RequestLine(m.id, m.name, m.information ? RequestKind.vehicle :
          m.id.startsWith('photo-') ? RequestKind.photo : RequestKind.document, !_omitted.contains(m.id)),
    for (final r in _reviews)
      if (r.result == 'to_correct' || _removedCorrections.contains(r.id))
        RequestLine('fix-${r.id}', r.isPhoto ? _photoName(r.view!) : _documentName(_requirementOf(r)!),
            RequestKind.correction, r.result == 'to_correct'),
  ];

  void _chooseRequests(List<RequestLine> lines, bool value) => setState(() {
    _actionChosen = true;
    for (final line in lines) {
      if (line.kind == RequestKind.correction) {
        final review = _reviews.firstWhere((r) => 'fix-${r.id}' == line.id);
        // Keep the reason for a possible recheck. Omission is never approval.
        review.result = value ? 'to_correct' : null;
        value ? _removedCorrections.remove(review.id) : _removedCorrections.add(review.id);
      } else {
        value ? _omitted.remove(line.id) : _omitted.add(line.id);
      }
    }
    _propose(selectionChanged: true);
  });

  /// Founder, 16 December 2026: he, the deputy and the chief examiner approve without giving a reason; the server
  /// records what was missing. He alone may do without the identity document or the licence.
  bool get _free => _action == 'approve' && _detail!.freeApproval;
  List<Requirement> get _uncovered => _detail!.requirements.where((r) => !_covered(r)).toList();
  bool get _everything => _uncovered.isEmpty && _detail!.missingVehicleFields.isEmpty && _detail!.identityVideo?.accepted == true &&
      photoViews.every((v) => _detail!.photos[v] != null) && !_reviews.any((r) => r.isPhoto && r.result != 'acceptable');

  /// Recomputes the proposals, then writes them where the examiner has not written anything of their own.
  void _propose({bool selectionChanged = false}) {
    if (_detail == null) return;
    final items = _judged(), missing = _missing();
    // K94: a file is sent with the essentials. Whoever may approve it so is not led to send it back for the rest.
    _proposedAction = _detail!.freeApproval && items.isNotEmpty && items.every((i) => i.fine) && _uncovered.every((r) => r.waivable) &&
            _detail!.identityVideo?.state != 'refused'
        ? 'approve' : proposeAction(items, missing);
    // Nothing to propose yet (something left to judge): back to the default rather than a stale approval or refusal.
    if (!_actionChosen) _action = _proposedAction ?? 'request_correction';
    final requested = _requested();
    _proposedReason = proposeReason(_action, items, requested, waivers: _waivers.isNotEmpty);
    if (!_customReason && _writtenReason != null && _reason.text.trim() == _writtenReason) {
      _reason.text = _proposedReason;
      _writtenReason = _proposedReason;
    }
    final previous = _proposedDetails;
    _proposedDetails = proposeDetails(_action, _reason.text.trim(), items, requested,
        waived: _free ? [for (final r in _uncovered) _documentName(r)]
            : [for (final r in _detail!.requirements) if (_action == 'approve' && _waivers.containsKey(r.code)) _documentName(r)]);
    final current = _details.text;
    if (current == _writtenDetails || current == _proposedDetails || (selectionChanged && current.trim().isEmpty)) {
      _details.text = _proposedDetails;
      _writtenDetails = _proposedDetails;
      _reviewText = false;
    } else if (previous != _proposedDetails) {
      // A note before or after an intact proposal can be preserved verbatim.
      if (previous.isNotEmpty && current.contains(previous) && !_reviewText) {
        _details.text = current.replaceFirst(previous, _proposedDetails);
        _writtenDetails = _proposedDetails;
      } else if (selectionChanged || _reviewText) {
        _reviewText = true;
      }
    }
  }

  void _judge(Review review, String? result) => setState(() {
    _removedCorrections.remove(review.id);
    review.result = result;
    if (result == 'to_correct' && review.reason.isEmpty) {
      review.reason = defaultItemReason(_kind(review), _key(review), expired: _requirementOf(review)?.expired ?? false);
      review.customReason = false;
    }
    _propose();
  });

  static String _actionName(String action) =>
      switch (action) { 'refuse' => 'Refuser', 'approve' => 'Approuver', _ => 'Demander une correction' };

  Map<String, Object?> _body() => {
    'expectedVersion': _detail!.version,
    'action': _action,
    'reasonCode': _free ? proposeReason('approve', const [], const [], waivers: !_everything) : _reason.text.trim(),
    if (_details.text.trim().isNotEmpty) 'details': _details.text.trim(),
    'photoDecisions': [for (final r in _reviews.where((r) => r.isPhoto && r.result != null)) r.toJson()],
    'documentDecisions': [for (final r in _reviews.where((r) => !r.isPhoto && r.result != null && !_waivedDocument(r))) r.toJson()],
    if (_action == 'approve' && !_free && _waivers.isNotEmpty)
      'waivers': [for (final e in _waivers.entries) {'code': e.key, 'reasonCode': e.value}],
  };

  /// The candidate's own words about a missing piece, after its line.
  static String _declared(Detail detail, String code) => switch (detail.declarations[code]) {
    'absent' => ' · le candidat dit ne pas l’avoir',
    'unable' => ' · le candidat dit ne pas pouvoir le fournir pour l’instant',
    // The general reminder about completing the file appears once in the summary.
    _ => '',
  };

  bool _waivedDocument(Review review) => _action == 'approve' && !_free &&
      _detail!.requirements.any((q) => q.documentId == review.id && _waivers.containsKey(q.code));

  /// Present, still valid, and accepted earlier or judged acceptable now.
  bool _covered(Requirement r) => r.documentId != null && (!r.expired && r.reviewState == 'accepted' ||
      _reviews.any((v) => v.id == r.documentId && v.result == 'acceptable' && (!r.expired || v.readValid)));

  String? get _formProblem {
    if (_reviewText) return 'La sélection a changé. Vérifie ton texte avant d’enregistrer.';
    if (_details.text.trim().runes.length > maxDetails) return 'Raccourcis la réponse à $maxDetails caractères.';
    if (_details.text == _proposedDetails && _proposedDetails.contains('…')) {
      return 'La liste est trop longue. Résume la demande ou retire des éléments.';
    }
    if (_action == 'request_correction' && _details.text.trim().isEmpty) {
      final lines = _requestLines();
      if (lines.isNotEmpty && !lines.any((l) => l.checked)) return 'Coche un élément ou écris une demande.';
    }
    if (!_free && !reasonPattern.hasMatch(_reason.text.trim())) return 'Motif : code en majuscules, par exemple DOCUMENT_UNREADABLE.';
    if (_reviews.any((r) => r.endDateMissing)) return 'Écris la date de fin lue sur chaque pièce d’identité ou permis acceptable, ou coche « Aucune date de fin ».';
    if (_reviews.any((r) => r.result != null && !r.valid)) return 'Chaque élément « à corriger » doit avoir un motif en majuscules.';
    if (_action == 'request_correction' && !_reviews.any((r) => r.result == 'to_correct') && _details.text.trim().isEmpty) {
      return 'Pour une correction, indique l’élément à corriger ou explique-le dans le détail.';
    }
    if (_action == 'approve' && _detail!.hasRequirementToConfirm) {
      return 'Approbation impossible : une exigence de ce dossier est encore à confirmer par Ouimoon.';
    }
    if (_free) {
      return _detail!.approvalLevel == 'founder' || !_uncovered.any((r) => !r.waivable) ? null
          : 'Il faut au moins la pièce d’identité et le permis, jugés « acceptables ». Seul le super administrateur valide sans eux.';
    }
    if (_action == 'approve' && _detail!.identityVideo?.accepted != true) {
      return 'Approbation impossible : la vidéo d’identité du candidat doit d’abord être acceptée (« Vidéos d’identité »).';
    }
    if (_action == 'approve') {
      if (_reviews.any((r) => r.isPhoto && r.result != 'acceptable') || _detail!.photos.length != photoViews.length) {
        return 'Pour approuver, juge les six photos « acceptables ».';
      }
      // A piece already accepted earlier and still valid needs no new judgement; "to correct" blocks.
      bool acceptedBefore(Review r) =>
          _detail!.requirements.any((q) => q.documentId == r.id && q.reviewState == 'accepted' && !q.expired);
      if (_reviews.any((r) => !r.isPhoto && !_waivedDocument(r) && r.result != 'acceptable' &&
          !(r.result == null && acceptedBefore(r)))) {
        return 'Pour approuver, juge chaque pièce fournie « acceptable », ou déroge pour une pièce du véhicule.';
      }
      final uncovered = _detail!.requirements.where((r) => !_covered(r) && !_waivers.containsKey(r.code)).toList();
      if (uncovered.any((r) => !r.waivable)) return 'Approbation impossible sans pièce d’identité et permis acceptés.';
      if (uncovered.isNotEmpty) return 'Pièce manquante ou non valable : déroge avec un motif, ou demande une correction.';
      if (_waivers.values.any((reason) => !reasonPattern.hasMatch(reason))) return 'Chaque dérogation doit avoir un motif en majuscules.';
    }
    return null;
  }

  Future<void> _decide() async {
    final body = _body();
    final encoded = jsonEncode(body);
    // Same content as the last attempt: same key, so a lost answer is never applied twice.
    if (encoded != _decisionBody) {
      _decisionBody = encoded;
      _decisionKey = randomKey();
    }
    setState(() { _busy = true; _error = null; });
    try {
      await s.api.decide(s.client!, s.clientRef, s.admin!, widget.applicationId, _decisionKey!, body);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Décision enregistrée.')));
      final done = widget.onDone;
      done == null ? Navigator.of(context).pop() : done();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (!mounted) return;
      setState(() => _error = messageFor(problem));
      if (problem is ApiProblem && problem.code == 'VERSION_CONFLICT') await _load(keep: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    return Scaffold(
      appBar: AppBar(title: const Text('Examen du dossier')),
      body: detail == null
          ? Center(child: _error == null ? const CircularProgressIndicator() : SingleChildScrollView(
              padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
                Semantics(liveRegion: true, child: Text(_error!, textAlign: TextAlign.center)),
                const SizedBox(height: 16),
                OutlinedButton(onPressed: _busy ? null : _load, child: const Text('Réessayer')),
              ])))
          : LayoutBuilder(builder: (context, box) {
              final scale = MediaQuery.textScalerOf(context).scale(15) / 15;
              final split = box.maxWidth >= 1060 * scale.clamp(1.0, 1.25);
              final side = box.maxWidth < 600 ? 14.0 : 24.0;
              final summary = _summary(detail, split: split);
              final decision = _decision(detail);
              if (!split) {
                return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 920), child: ListView(
                  padding: EdgeInsets.fromLTRB(side, 12, side, 32),
                  children: [...summary, const Divider(height: 36), ...decision],
                )));
              }
              return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1380), child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(24, 16, 24, 32), children: summary)),
                  const VerticalDivider(width: 1),
                  SizedBox(width: 416.0 * scale.clamp(1.0, 1.25), child: ColoredBox(color: AdminColors.wash, child: ListView(
                    primary: false, padding: const EdgeInsets.fromLTRB(20, 16, 20, 32), children: decision,
                  ))),
                ],
              )));
            }),
    );
  }

  String _vehicleValue(Detail detail, String key) {
    final value = detail.vehicle[key];
    if (value == null || value.toString().trim().isEmpty) return 'Non renseigné${_declared(detail, key)}';
    if (key == 'usageRight') {
      if (value == 'holder') return 'Titulaire de la carte grise';
      if (value == 'authorized_use') return 'Utilisation autorisée';
    }
    return value.toString();
  }

  List<Widget> _summary(Detail detail, {required bool split}) {
    final text = Theme.of(context).textTheme;
    final taxi = detail.category == 'taxi';
    final photos = _reviews.where((r) => r.isPhoto).toList();
    final papers = _reviews.where((r) => !r.isPhoto).toList();
    final missing = [
      for (final view in photoViews.where((v) => detail.photos[v] == null))
        '$view · ${photoLabels[view]}${_declared(detail, view)}',
      for (final r in detail.requirements.where((r) => r.documentId == null))
        '${r.document}${r.established ? '' : ' · exigence à confirmer'}${_declared(detail, r.code)}',
    ];
    final mobile = !split && MediaQuery.sizeOf(context).width < 600;
    final compact = mobile && detail.missingVehicleFields.isEmpty;
    Widget facts(List<String> fields) => AdminFacts([
      for (final key in fields) (mobile && key == 'registration' ? 'Plaque' : _vehicleLabel(key), _vehicleValue(detail, key)),
    ]);
    final vehicle = AdminColumns(minWidth: 275, gap: 12, children: [
      facts(['brand', 'model', 'year', 'color']),
      facts(['registration', 'authorizedTotalCapacity', 'offeredPassengerSeats', 'usageRight']),
    ]);
    return [
      AdminHeading(taxi ? 'Dossier taxi' : 'Dossier voiture personnelle',
          icon: taxi ? Icons.local_taxi_outlined : Icons.directions_car_outlined,
          subtitle: '${_fileStates[detail.state] ?? 'état inconnu'} · version ${detail.version}'),
      if (detail.state == 'draft')
        const AdminNotice('Lecture seule : la décision s’ouvre seulement quand il envoie son dossier.'),
      if (detail.decisionCount > 0) Text(detail.decisionCount == 1 ? 'Une décision précédente.' :
          '${detail.decisionCount} décisions précédentes.', style: text.bodySmall),
      if (detail.own) const AdminNotice('C’est ton propre dossier : toi seul peux décider du tien, et c’est écrit au journal.',
          key: Key('own-file')),
      if (detail.hasRequirementToConfirm)
        const AdminNotice('Exigence encore à confirmer par Ouimoon. Approbation bloquée. '
            'Correction ou refus avec motif possibles.', urgent: true),
      const SizedBox(height: 16),
      AdminPanel(children: [
        if (compact) ...[
          Text(['brand', 'model'].map((key) => _vehicleValue(detail, key)).join(' '), style: text.titleMedium),
          Text(['registration', 'color', 'year'].map((key) => _vehicleValue(detail, key)).join(' · '), style: text.bodyMedium),
          AdminHelp(title: 'Fiche du véhicule', child: vehicle),
        ] else ...[
          const AdminHeading('Véhicule déclaré', icon: Icons.directions_car_outlined),
          vehicle,
          const Divider(),
        ],
        Text('Compare avec la carte grise et les photos.', style: text.bodySmall),
      ]),
      const SizedBox(height: 16),
      AdminHeading('Vidéo d’identité', icon: Icons.video_camera_front_outlined,
          subtitle: _videoLine(detail.identityVideo, needed: !detail.freeApproval)),
      if (missing.isNotEmpty || detail.missingVehicleFields.isNotEmpty || detail.declarations.isNotEmpty) ...[
        const SizedBox(height: 14),
        AdminNotice([
          if (detail.declarations.isNotEmpty) 'Le candidat signale des éléments impossibles à fournir.',
          if (detail.missingVehicleFields.isNotEmpty)
            'Informations à compléter : ${detail.missingVehicleFields.map(_vehicleLabel).join(', ')}.',
          if (missing.isNotEmpty) 'Éléments non fournis',
          for (final line in missing) '• $line',
          if (detail.state == 'submitted') 'Dossier modifiable pendant l’examen.',
        ].join('\n')),
      ],
      // Founder, 26 December 2026: call the driver back; never for one's own file.
      if (!detail.own) ...[
        const SizedBox(height: 16),
        ContactNumberCard(key: ValueKey('contact-${widget.applicationId}'), session: s, applicationId: widget.applicationId, fileState: detail.state),
      ],
      if (photos.isNotEmpty) ...[
        const Divider(height: 36),
        AdminHeading('Photos du véhicule', icon: Icons.photo_library_outlined, count: '${photos.length} / ${photoViews.length}'),
        ..._reviewRows(detail, photos, split: split),
      ],
      if (papers.isNotEmpty) ...[
        const Divider(height: 36),
        AdminHeading('Pièces justificatives', icon: Icons.description_outlined, count: '${papers.length} / ${detail.requirements.length}'),
        ..._reviewRows(detail, papers, split: split),
      ],
    ];
  }

  List<Widget> _reviewRows(Detail detail, List<Review> reviews, {required bool split}) => [
    if (!split)
      for (final review in reviews)
        Padding(padding: const EdgeInsets.only(top: 12), child: _reviewCard(detail, review))
    else for (var i = 0; i < reviews.length; i += 2) ...[
      const SizedBox(height: 12),
      AdminColumns(minWidth: 302, children: [
        for (final review in reviews.skip(i).take(2)) _reviewCard(detail, review),
      ]),
    ],
  ];

  List<Widget> _decision(Detail detail) {
    final text = Theme.of(context).textTheme;
    final requests = detail.state == 'submitted' && _action == 'request_correction' ? _requestLines() : const <RequestLine>[];
    return [
      const AdminHeading('Décision', icon: Icons.fact_check_outlined),
      const SizedBox(height: 14),
      // Founder, 13 December 2026: an approved file is read, never decided again; its withdrawal is asked.
      if (detail.state == 'draft') const Text('En attente d’envoi.')
      else if (detail.state != 'submitted') ...[
        Text(switch (detail.state) {
          'approved' => 'Chauffeur approuvé. Le chef examinateur ou un administrateur décide du retrait du chauffeur, sur demande motivée.',
          'withdrawn' => 'Chauffeur retiré. Dossier conservé, nouveau dépôt possible.',
          _ => 'Ce dossier n’attend pas de décision.',
        }),
        if (detail.state == 'approved') Padding(padding: const EdgeInsets.only(top: 12), child: Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.tonalIcon(key: const Key('review-ask-withdrawal'),
              onPressed: () async {
                final asked = await askWithdrawal(context, s, widget.applicationId);
                if (asked != null && mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Demande envoyée au chef examinateur et aux administrateurs.')));
                }
              },
              icon: const Icon(Icons.person_off_outlined), label: const Text('Demander le retrait du chauffeur')),
        )),
      ] else ...[
        LayoutBuilder(builder: (context, box) => SegmentedButton<String>(
          direction: box.maxWidth < 535 * MediaQuery.textScalerOf(context).scale(14) / 14 ? Axis.vertical : Axis.horizontal,
          segments: const [
            ButtonSegment(value: 'request_correction', label: Text('Demander une correction')),
            ButtonSegment(value: 'refuse', label: Text('Refuser')),
            ButtonSegment(value: 'approve', label: Text('Approuver')),
          ],
          // The tick took the room of the words on a telephone.
          showSelectedIcon: false,
          selected: {_action},
          onSelectionChanged: (value) => setState(() {
            _action = value.first;
            _actionChosen = true;
            _propose();
          }),
        )),
        if (_actionChosen && _proposedAction != null && _proposedAction != _action)
          Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('D’après ton examen : « ${_actionName(_proposedAction!)} ».'),
            FilledButton.tonalIcon(onPressed: () => setState(() { _action = _proposedAction!; _propose(); }),
                icon: const Icon(Icons.done), label: const Text('Appliquer')),
          ]),
        const SizedBox(height: 12),
        if (_action == 'approve' && !_free && detail.requirements.any((r) => r.waivable && !_covered(r))) ...[
          const AdminHeading('Dérogations', icon: Icons.rule_outlined),
          const Text('Véhicule uniquement. Motif journalisé, pièce toujours à fournir. '
              'Aucune dérogation pour l’identité ou le permis.'),
          for (final r in detail.requirements.where((r) => r.waivable && !_covered(r)))
            Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SwitchListTile(contentPadding: EdgeInsets.zero, title: Text('Approuver sans : ${r.document}'),
                  value: _waivers.containsKey(r.code),
                  onChanged: (on) => setState(() {
                    on ? _waivers[r.code] = '' : _waivers.remove(r.code);
                    _propose();
                  })),
              if (_waivers.containsKey(r.code))
                TextField(onChanged: (value) => setState(() => _waivers[r.code] = value.trim()),
                    decoration: InputDecoration(labelText: 'Motif de dérogation · ${r.code}')),
            ]))),
        ],
        if (requests.isNotEmpty)
          RequestChecklist(key: ValueKey(widget.applicationId), lines: requests, onChanged: _chooseRequests, enabled: !_busy),
        if (_free) _without(detail) else ..._decisionReason(),
        const SizedBox(height: 12),
        if (requests.isEmpty)
          ReplyChoices(id: 'decision', title: 'Compléter la réponse', controller: _details, enabled: !_busy,
              maxLength: maxDetails, onChanged: () => setState(() {}), options: [
                if (_action == 'request_correction') ...const [
                  ReplyOption('readable', 'Lisibilité', 'Vérifie que toutes les informations sont lisibles sur chaque pièce.'),
                  ReplyOption('frame', 'Cadrage', 'Prends chaque document en entier, avec les quatre coins visibles.'),
                ],
                const ReplyOption('reference', 'Contact', 'Si tu nous écris, précise la référence de ton dossier.'),
                const ReplyOption('privacy', 'Confidentialité', 'Pour protéger tes données, envoie tes pièces uniquement dans l’application.'),
              ]),
        TextField(controller: _details, maxLength: maxDetails, maxLines: null, minLines: 3, onChanged: (_) => setState(() {
          if (_details.text == _proposedDetails) {
            _reviewText = false;
            _writtenDetails = _proposedDetails;
          }
        }),
            decoration: const InputDecoration(labelText: 'Explication pour le candidat (facultative)',
                helperMaxLines: 5, helperText: 'Relis et ajuste le texte proposé.')),
        if (_proposedDetails.isNotEmpty && _details.text != _proposedDetails)
          Align(alignment: Alignment.centerLeft, child: OutlinedButton.icon(
              onPressed: () => setState(() { _details.text = _proposedDetails; _writtenDetails = _proposedDetails; _reviewText = false; }),
              icon: const Icon(Icons.restore), label: const Text('Reprendre l’explication proposée'))),
        if (_formProblem != null) AdminNotice(_formProblem!, urgent: _reviewText),
        if (_reviewText) OutlinedButton(onPressed: () => setState(() => _reviewText = false), child: const Text('Garder mon texte')),
        if (!_actionChosen && _action == 'refuse')
          const AdminNotice('Refus proposé : un élément porte un motif définitif « (refus) ». Pour une simple correction, '
              'change le motif de cet élément ou choisis « Demander une correction ».', urgent: true),
        const Divider(height: 28),
        Padding(padding: const EdgeInsets.only(bottom: 12), child: Text('Décision qui sera enregistrée : « ${_actionName(_action)} ».',
            style: text.titleSmall)),
        FilledButton(onPressed: _busy || _formProblem != null ? null : _decide,
            child: const Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.check_circle_outline), SizedBox(width: 8), Flexible(child: Text('Enregistrer la décision')),
            ])),
      ],
      if (_error != null) Padding(padding: const EdgeInsets.only(top: 12),
          child: Semantics(liveRegion: true, child: AdminNotice(_error!, urgent: true))),
    ];
  }

  /// What this approval does without, in plain words; no reason is asked.
  Widget _without(Detail detail) {
    final absent = photoViews.where((v) => detail.photos[v] == null).length;
    final unseen = _reviews.where((r) => r.isPhoto && r.result != 'acceptable').length;
    final person = _uncovered.where((r) => !r.waivable).toList();
    final lines = [
      for (final r in _uncovered)
        '${_documentName(r)} : ${r.documentId == null ? 'non fournie' : r.expired ? 'expirée' : 'non jugée « acceptable »'}',
      if (absent > 0) absent == photoViews.length ? 'Les 6 photos de la voiture : non fournies' : 'Photos de la voiture : $absent non fournie${absent > 1 ? 's' : ''}',
      if (unseen > 0) 'Photos de la voiture : $unseen non jugée${unseen > 1 ? 's' : ''} « acceptable${unseen > 1 ? 's' : ''} »',
      if (detail.identityVideo?.accepted != true) 'Vidéo d’identité : pas encore acceptée',
      if (detail.missingVehicleFields.isNotEmpty)
        'Informations de la voiture : ${detail.missingVehicleFields.map((f) => _vehicleLabel(f).toLowerCase()).join(', ')}',
    ];
    final scheme = Theme.of(context).colorScheme, text = Theme.of(context).textTheme;
    if (lines.isEmpty) return const Text('Dossier complet et conforme : rien ne manque.', key: Key('free-approval'));
    return Card(key: const Key('free-approval'), margin: EdgeInsets.zero, child: Padding(padding: const EdgeInsets.all(16), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Tu valides sans :', style: text.titleSmall),
      const SizedBox(height: 4),
      for (final line in lines) Text('• $line'),
      const SizedBox(height: 8),
      const Text('Aucun motif à donner. Le journal garde ton nom et ce qui manquait.'),
      if (person.isNotEmpty && detail.approvalLevel == 'founder') Padding(padding: const EdgeInsets.only(top: 8), child: Text(
          'Attention : ce chauffeur prendra des clients sans ${person.map((r) => r.code == 'IDENTITY' ? 'pièce d’identité' : 'permis').join(' ni ')} '
          '${person.length > 1 ? 'vérifiés' : person.single.code == 'IDENTITY' ? 'vérifiée' : 'vérifié'}.',
          style: TextStyle(color: scheme.error, fontWeight: FontWeight.w600))),
      if (detail.missingVehicleFields.contains('offeredPassengerSeats')) const Padding(padding: EdgeInsets.only(top: 8), child: Text(
          'Aucune demande ne lui arrivera tant qu’il n’a pas indiqué son nombre de places : après ta validation, il le remplit '
          'dans son dossier chauffeur.')),
    ])));
  }

  Widget _reviewCard(Detail detail, Review review) {
    final requirement = review.isPhoto ? null : detail.requirements.firstWhere((r) => r.documentId == review.id);
    final image = _images[review.id];
    final text = Theme.of(context).textTheme;
    return AdminPanel(key: ValueKey(review.id), gap: 6, padding: 12, children: [
      Text(review.label, style: text.titleSmall),
      if (requirement != null)
        Text([
          if (!requirement.established) 'Exigence à confirmer par Ouimoon',
          if (requirement.reviewState != null) _pieceStates[requirement.reviewState]!,
          if (requirement.validUntil != null) 'valable jusqu’au ${frenchDay(requirement.validUntil!)}',
          if (requirement.expired) 'EXPIRÉE',
        ].join(' · '), style: text.bodySmall?.copyWith(color: requirement.expired ? AdminColors.red : AdminColors.mute)),
      if (image == null)
        FilledButton.tonalIcon(onPressed: () => _show(review),
            style: FilledButton.styleFrom(backgroundColor: AdminColors.chip, foregroundColor: AdminColors.ink,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10)),
            icon: const Icon(Icons.visibility_outlined), label: const Text('Afficher (lecture tracée)'))
      else
        ConstrainedBox(constraints: const BoxConstraints(maxHeight: 360),
            child: Image.memory(image, fit: BoxFit.contain, semanticLabel: review.label)),
      if (detail.state != 'draft') const Divider(),
      if (detail.state != 'draft') Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        ChoiceChip(label: const Text('Acceptable'), selected: review.result == 'acceptable',
            onSelected: (_) => _judge(review, 'acceptable')),
        ChoiceChip(label: const Text('À corriger'), selected: review.result == 'to_correct',
            onSelected: (_) => _judge(review, 'to_correct')),
        if (review.result != null)
          OutlinedButton.icon(onPressed: () => _judge(review, null), icon: const Icon(Icons.undo), label: const Text('Ne pas juger')),
      ]),
      if (review.result == 'acceptable' && review.asksEndDate)
        EndDateField(key: ValueKey('end-${review.id}'), entry: review.endDate, driver: requirement?.validUntil,
            onChanged: () => setState(_propose)),
      if (review.result == 'to_correct') ...[
        const SizedBox(height: 8),
        _reasonList(
          label: 'Motif de correction',
          options: itemOptions(_kind(review), _key(review), category: detail.category),
          value: review.customReason ? otherReason : review.reason,
          onChanged: (code) => setState(() {
            review.customReason = code == otherReason;
            review.reason = code == otherReason ? '' : code;
            _propose();
          }),
        ),
        if (review.customReason)
          TextFormField(key: ValueKey('reason-${review.id}'), initialValue: review.reason,
              onChanged: (value) => setState(() { review.reason = value.trim(); _propose(); }),
              decoration: const InputDecoration(labelText: 'Motif de correction (code)', helperMaxLines: 5,
                  helperText: 'En majuscules, par exemple COVER_NOT_SHOWN.')),
      ],
    ]);
  }

  /// A list of reasons, the proposal first, ending with « Autre code… » for a code of one's own.
  Widget _reasonList({required String label, required List<ReasonOption> options, required String value,
      required ValueChanged<String> onChanged}) {
    final selected = value == otherReason || options.any((o) => o.code == value) ? value : (value.isEmpty ? null : otherReason);
    return InputDecorator(
      decoration: InputDecoration(labelText: label, contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4)),
      child: DropdownButtonHideUnderline(child: DropdownButton<String>(
        isExpanded: true,
        value: selected,
        hint: const Text('Choisir un motif'),
        selectedItemBuilder: label == 'Motif' ? (_) => [
          for (final o in options)
            Align(alignment: Alignment.centerLeft, child: Text(o.label, overflow: TextOverflow.ellipsis)),
          const Align(alignment: Alignment.centerLeft, child: Text('Autre code…')),
        ] : null,
        items: [
          for (final o in options)
            DropdownMenuItem(value: o.code, child: Text('${o.label} · ${o.code}', overflow: TextOverflow.ellipsis)),
          const DropdownMenuItem(value: otherReason, child: Text('Autre code…')),
        ],
        onChanged: (code) { if (code != null) onChanged(code); },
      )),
    );
  }

  List<Widget> _decisionReason() {
    final items = _judged(), missing = _requested();
    final current = _reason.text.trim();
    return [
      _reasonList(
        label: 'Motif',
        options: decisionOptions(_action, items, missing, proposed: _proposedReason, waivers: _waivers.isNotEmpty),
        value: _customReason ? otherReason : current,
        onChanged: (code) => setState(() {
          _customReason = code == otherReason;
          _writtenReason = null;
          if (code == otherReason) {
            _reason.clear();
          } else {
            _reason.text = code;
          }
          _propose();
        }),
      ),
      if (_customReason || (current.isNotEmpty && !decisionOptions(_action, items, missing, proposed: _proposedReason,
          waivers: _waivers.isNotEmpty).any((o) => o.code == current)))
        TextField(controller: _reason, onChanged: (_) => setState(_propose),
            decoration: const InputDecoration(labelText: 'Motif (code)', helperMaxLines: 5, helperText: 'En majuscules, par exemple DOCUMENT_UNREADABLE.')),
      if (_proposedReason.isNotEmpty && current != _proposedReason)
        Align(alignment: Alignment.centerLeft, child: OutlinedButton.icon(
            onPressed: () => setState(() {
              _reason.text = _proposedReason;
              _writtenReason = _proposedReason;
              _customReason = false;
              _propose();
            }),
            icon: const Icon(Icons.restore),
            label: Text('Reprendre le motif proposé : ${reasonCatalog[_proposedReason]?.label ?? _proposedReason}'))),
    ];
  }

  /// An ordinary examiner's approval waits for an accepted identity video (the server refuses it otherwise).
  static String _videoLine(FileIdentityVideo? video, {required bool needed}) => switch (video?.state) {
    null => 'Non reçue.${needed ? ' Approbation bloquée jusqu’à validation.' : ''}',
    'received' => 'Envoyée, à examiner dans « Vidéos d’identité ».${needed ? ' Approbation bloquée jusqu’à validation.' : ''}',
    'accepted' => video!.contentAvailable ? 'Acceptée.' : 'Acceptée · vidéo effacée après 30 jours.',
    _ => 'Refusée (${identityVideoReasons[video!.reasonCode] ?? video.reasonCode}) : le candidat doit en envoyer une autre.',
  };

  static String _vehicleLabel(String key) => switch (key) {
    'brand' => 'Marque',
    'model' => 'Modèle',
    'year' => 'Année',
    'color' => 'Couleur',
    'registration' => 'Immatriculation',
    'authorizedTotalCapacity' => 'Capacité totale autorisée',
    'offeredPassengerSeats' => 'Places passagers proposées',
    'usageRight' => 'Droit d’utilisation',
    _ => key,
  };
}

/// « Mes appareils de confiance »: the browsers that reopen the administration without password or code. Ending one
/// takes effect at its next use; this browser ends with « Se déconnecter ».
class DevicesDialog extends StatefulWidget {
  const DevicesDialog({super.key, required this.session});
  final AgentSession session;
  @override
  State<DevicesDialog> createState() => _DevicesDialogState();
}

class _DevicesDialogState extends State<DevicesDialog> {
  List<TrustedDevice>? _devices;
  String? _error;
  bool _busy = false;
  AgentSession get s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final client = s.client, admin = s.admin;
    if (client == null || admin == null) return;
    try {
      final devices = await s.api.devices(client, s.clientRef, admin);
      if (mounted) setState(() { _devices = devices; _error = null; });
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _error = messageFor(problem));
    }
  }

  Future<void> _end(TrustedDevice device) async {
    final client = s.client, admin = s.admin;
    if (client == null || admin == null || _busy) return;
    setState(() => _busy = true);
    try {
      await s.api.untrustDevice(client, s.clientRef, admin, device.deviceId);
      await _load();
    } on Object catch (problem) {
      s.handleSessionLoss(problem);
      if (mounted) setState(() => _error = messageFor(problem));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _date(DateTime value) {
    final local = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(local.day)}/${two(local.month)}/${local.year}';
  }

  @override
  Widget build(BuildContext context) {
    final devices = _devices;
    return AlertDialog(
      title: const Text('Mes appareils de confiance'),
      content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Ces navigateurs rouvrent l’administration sans mot de passe ni code. Les notifications se retirent à part : '
            'la cloche, puis ses réglages.'),
        const SizedBox(height: 12),
        if (devices == null && _error == null) const Center(child: CircularProgressIndicator()),
        if (devices != null && devices.isEmpty) const Text('Aucun appareil de confiance.'),
        if (devices != null)
          for (final device in devices)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.laptop_outlined),
              title: Text(device.current ? '${device.label} (cet appareil)' : device.label),
              subtitle: Text('Dernière utilisation le ${_date(device.lastUsedAt)} · jusqu’au ${_date(device.expiresAt)} au plus tard'),
              trailing: device.current
                  ? null
                  : TextButton(onPressed: _busy ? null : () => _end(device), child: const Text('Retirer')),
            ),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!)),
        if (s.trustFailed)
          const Padding(padding: EdgeInsets.only(top: 8),
              child: Text('Cet appareil n’a pas pu être enregistré : la prochaine visite demandera le mot de passe et le code.')),
      ])),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Fermer'))],
    );
  }
}
