import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'account_id.dart';
import 'admin_api.dart' show ApiProblem;
import 'admin_theme.dart';
import 'driver_file_steps_page.dart';
import 'driver_pieces_page.dart';
import 'driver_withdrawals.dart';
import 'end_date.dart';
import 'agent_session.dart';
import 'google_sign_in_box.dart';
import 'identity_videos_page.dart';
import 'key_file_pieces_page.dart';
import 'models.dart';
import 'qr_square.dart';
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

  Widget _shortcuts({required bool rail}) => LayoutBuilder(builder: (context, box) {
    final text = Theme.of(context).textTheme;
    final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
    final columns = rail || box.maxWidth < 240 * scale ? 1 : box.maxWidth >= 540 * scale ? 4 : 2;
    Widget link(IconData icon, String title, WidgetBuilder page, {Key? key}) {
      final symbol = Icon(icon, size: 21, color: AdminColors.accent);
      return InkWell(
        key: key,
        borderRadius: AdminRadii.control,
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: page)),
        child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 50), child: Padding(
          padding: EdgeInsets.symmetric(vertical: 10, horizontal: columns == 1 ? 12 : 6),
          child: columns == 1 ? Row(children: [
            symbol,
            const SizedBox(width: 10),
            Expanded(child: Text(title, style: text.labelLarge)),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right, size: 17, color: AdminColors.mute),
          ]) : Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
            symbol,
            const SizedBox(height: 6),
            Text(title, textAlign: TextAlign.center, style: text.labelMedium),
          ]),
        )),
      );
    }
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
      link(Icons.person_off_outlined, 'Demandes de retrait', (_) => WithdrawalsList(session: s),
          key: const Key('open-withdrawals')),
    ];
    Widget group(String title, List<Widget> links) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.fromLTRB(12, 14, 12, 4), child: Semantics(header: true,
          child: Text(title, style: text.labelMedium?.copyWith(color: AdminColors.mute)))),
      ...links,
    ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(header: true, child: Text('Outils', style: text.titleLarge)),
      const SizedBox(height: 12),
      Material(color: AdminColors.wash, borderRadius: AdminRadii.tile, child: Padding(
        padding: const EdgeInsets.all(4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rail ? [
          group('Vérifications', tools.sublist(0, 3)),
          group('Dossier et véhicule', tools.sublist(3, 6)),
          group('Chauffeurs', tools.sublist(6)),
        ] : [
          for (var i = 0; i < tools.length; i += columns)
            IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final tool in tools.skip(i).take(columns)) Expanded(child: tool),
            ])),
        ]),
      )),
      const SizedBox(height: 4),
      const AdminHelp(title: 'Où vérifier les pièces ?', child: Text(
          'Ouvre le dossier pour examiner une candidature. Après approbation, les nouveaux documents et photos '
          'arrivent dans « Pièces à examiner ». Les vidéos d’identité ont leur propre liste.')),
    ]);
  });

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
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: _files(side: side, split: split)),
        if (split) SizedBox(width: 300.0 * scale.clamp(1.0, 1.4), child: ListView(
          primary: false, padding: EdgeInsets.fromLTRB(0, side + 8, side, 32), children: [_shortcuts(rail: true)],
        )),
      ]);
    });
  }

  Widget _files({required double side, required bool split}) {
    final items = _items, text = Theme.of(context).textTheme, now = DateTime.now();
    final ordered = [...?items]..sort((a, b) => a.submittedAt.compareTo(b.submittedAt));
    return ListView(padding: EdgeInsets.fromLTRB(side, side, side, 32), children: [
      Row(children: [
        Expanded(child: Semantics(header: true, child: Text('Candidatures à examiner', style: text.headlineSmall))),
        const SizedBox(width: 8),
        IconButton(tooltip: 'Actualiser', onPressed: _loading ? null : _load,
            style: IconButton.styleFrom(backgroundColor: AdminColors.accentWash, foregroundColor: AdminColors.accent),
            icon: const Icon(Icons.refresh)),
      ]),
      if (!s.canManageGrants && _own == null)
        Text('Ton propre dossier n’apparaît pas dans la file.', style: text.bodySmall),
      const SizedBox(height: 16),
      // Founder, 16 December 2026 (« fais moi voir mon propre dossier », « Voir et valider, moi seul »).
      if (_own case final own?) Card(key: const Key('own-application-waiting'), margin: const EdgeInsets.only(bottom: 16),
          child: s.canManageGrants ? ListTile(
        leading: const Icon(Icons.person_pin_outlined),
        title: const Text('Ton propre dossier'),
        subtitle: Text('${own.category == 'taxi' ? 'Taxi' : 'Voiture personnelle'} en attente. Toi seul peux valider ton dossier.'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _open(own.applicationId),
      ) : ListTile(
        leading: const Icon(Icons.hourglass_top_outlined),
        title: const Text('Ton dossier est en attente'),
        subtitle: Text('Dossier ${own.category == 'taxi' ? 'taxi' : 'voiture personnelle'} reçu. '
            'Seul un autre membre de l’équipe habilité peut l’examiner.'),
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
      if (items != null && items.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8),
          child: Text('Plus anciens en premier · 50 par page', style: text.bodySmall)),
      for (final (i, item) in ordered.indexed) ...[
        // On a phone the two oldest applications come first, even when fifty more are loaded.
        if (!split && i == 2) ...[
          const SizedBox(height: 20),
          _shortcuts(rail: false),
          const SizedBox(height: 16),
          Semantics(header: true, child: Text('Autres dossiers', style: text.titleMedium)),
        ] else if (i > 0) const Divider(indent: 66),
        TaskRow(
          icon: item.category == 'taxi' ? Icons.local_taxi_outlined : Icons.directions_car_outlined,
          title: '${item.applicationId == _own?.applicationId ? 'Ton dossier' : 'Dossier'} ${item.category == 'taxi' ? 'taxi' : 'voiture personnelle'}',
          detail: 'Version ${item.version}',
          pill: waitedShort(item.submittedAt, now),
          urgency: byAge(item.submittedAt, now),
          onTap: () => _open(item.applicationId),
        ),
      ],
      if (_next != null) Padding(padding: const EdgeInsets.only(top: 12), child: OutlinedButton(
          key: const Key('queue-next'), onPressed: _loading ? null : () => _load(more: true),
          child: const Text('Voir les 50 dossiers suivants'))),
      if (!split && ordered.length <= 2) ...[
        const SizedBox(height: 24),
        _shortcuts(rail: false),
      ],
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
          final open = {for (final r in _uncovered) r.code};
          _waivers.removeWhere((code, _) => !open.contains(code));
          _propose();
          _error = 'Le chauffeur vient de compléter son dossier. Il a été relu et tes avis sont gardés : regarde ce qui a changé, puis enregistre.';
          return;
        }
        _images.clear();
        _waivers.clear();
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
      for (final view in photoViews.where((v) => detail.photos[v] == null)) MissingItem(_photoName(view)),
      for (final r in detail.requirements)
        if (r.documentId == null && r.established && !(_action == 'approve' && _waivers.containsKey(r.code)))
          MissingItem(_documentName(r)),
      for (final field in detail.missingVehicleFields) MissingItem('Véhicule : ${_vehicleLabel(field)}', information: true),
    ];
  }

  /// Founder, 16 December 2026: he, the deputy and the chief examiner approve without giving a reason; the server
  /// records what was missing. He alone may do without the identity document or the licence.
  bool get _free => _action == 'approve' && _detail!.freeApproval;
  List<Requirement> get _uncovered => _detail!.requirements.where((r) => !_covered(r)).toList();
  bool get _everything => _uncovered.isEmpty && _detail!.missingVehicleFields.isEmpty && _detail!.identityVideo?.accepted == true &&
      photoViews.every((v) => _detail!.photos[v] != null) && !_reviews.any((r) => r.isPhoto && r.result != 'acceptable');

  /// Recomputes the proposals, then writes them where the examiner has not written anything of their own.
  void _propose() {
    if (_detail == null) return;
    final items = _judged(), missing = _missing();
    // K94: a file is sent with the essentials. Whoever may approve it so is not led to send it back for the rest.
    _proposedAction = _detail!.freeApproval && items.isNotEmpty && items.every((i) => i.fine) && _uncovered.every((r) => r.waivable) &&
            _detail!.identityVideo?.state != 'refused'
        ? 'approve' : proposeAction(items, missing);
    // Nothing to propose yet (something left to judge): back to the default rather than a stale approval or refusal.
    if (!_actionChosen) _action = _proposedAction ?? 'request_correction';
    _proposedReason = proposeReason(_action, items, missing, waivers: _waivers.isNotEmpty);
    if (!_customReason && _writtenReason != null && _reason.text.trim() == _writtenReason) {
      _reason.text = _proposedReason;
      _writtenReason = _proposedReason;
    }
    _proposedDetails = proposeDetails(_action, _reason.text.trim(), items, missing,
        waived: _free ? [for (final r in _uncovered) _documentName(r)]
            : [for (final r in _detail!.requirements) if (_action == 'approve' && _waivers.containsKey(r.code)) _documentName(r)]);
    if (_details.text == _writtenDetails) {
      _details.text = _proposedDetails;
      _writtenDetails = _proposedDetails;
    }
  }

  void _judge(Review review, String? result) => setState(() {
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
    // K94: not one of the essentials asked before the sending; he adds it while the team examines.
    _ => detail.state == 'submitted' ? ' · demandé après l’envoi, il peut l’ajouter pendant l’examen' : '',
  };

  bool _waivedDocument(Review review) => _action == 'approve' && !_free &&
      _detail!.requirements.any((q) => q.documentId == review.id && _waivers.containsKey(q.code));

  /// Present, still valid, and accepted earlier or judged acceptable now.
  bool _covered(Requirement r) => r.documentId != null && (!r.expired && r.reviewState == 'accepted' ||
      _reviews.any((v) => v.id == r.documentId && v.result == 'acceptable' && (!r.expired || v.readValid)));

  String? get _formProblem {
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
          ? Center(child: _error == null ? const CircularProgressIndicator() : Padding(padding: const EdgeInsets.all(24), child: Column(
              mainAxisSize: MainAxisSize.min, children: [
                Semantics(liveRegion: true, child: Text(_error!, textAlign: TextAlign.center)),
                const SizedBox(height: 16),
                OutlinedButton(onPressed: _busy ? null : _load, child: const Text('Réessayer')),
              ])))
          : ListView(padding: const EdgeInsets.all(24), children: [
              Text('Dossier ${detail.category == 'taxi' ? 'taxi' : 'voiture personnelle'} · version ${detail.version} · ${_fileStates[detail.state] ?? 'état inconnu'}',
                  style: Theme.of(context).textTheme.titleLarge),
              if (detail.state == 'draft')
                Card(color: Theme.of(context).colorScheme.secondaryContainer, child: const Padding(padding: EdgeInsets.all(12),
                    child: Text('Le chauffeur n’a pas fini : tu peux tout lire, mais la décision s’ouvre seulement quand il envoie son dossier.'))),
              if (detail.decisionCount > 0) Text('${detail.decisionCount} décision(s) précédente(s) sur ce dossier.'),
              if (detail.own) const Text('C’est ton propre dossier : toi seul peux décider du tien, et c’est écrit au journal.',
                  key: Key('own-file')),
              const SizedBox(height: 12),
              Text('Véhicule déclaré', style: Theme.of(context).textTheme.titleMedium),
              if (detail.declarations.isNotEmpty)
                Card(color: Theme.of(context).colorScheme.secondaryContainer, child: Padding(padding: const EdgeInsets.all(12),
                    child: Text(detail.declarations.length == 1
                        ? 'Le candidat a envoyé son dossier sans un élément, qu’il dit ne pas avoir ou ne pas pouvoir fournir pour '
                          'l’instant (indiqué ci-dessous). À toi de décider : demander une correction, refuser, ou approuver quand tout est réuni.'
                        : 'Le candidat a envoyé son dossier sans ${detail.declarations.length} éléments, qu’il dit ne pas avoir ou ne pas '
                          'pouvoir fournir pour l’instant (indiqués ci-dessous). À toi de décider : demander une correction, refuser, '
                          'ou approuver quand tout est réuni.'))),
              for (final entry in detail.vehicle.entries)
                Text('${_vehicleLabel(entry.key)} : ${entry.value ?? 'non renseigné'}${_declared(detail, entry.key)}'),
              const Text('Ces informations sont une déclaration : vérifie-les avec la carte grise et les photos.'),
              if (detail.hasRequirementToConfirm)
                Card(color: Theme.of(context).colorScheme.tertiaryContainer, child: const Padding(padding: EdgeInsets.all(12),
                    child: Text('Ce parcours comporte une exigence encore à confirmer par Ouimoon : l’approbation est impossible pour l’instant. '
                        'Tu peux demander une correction ou refuser, avec motif.'))),
              const Divider(height: 32),
              Text('Vidéo d’identité', style: Theme.of(context).textTheme.titleMedium),
              Text(_videoLine(detail.identityVideo, needed: !detail.freeApproval)),
              const Divider(height: 32),
              Text('Photos et pièces', style: Theme.of(context).textTheme.titleMedium),
              for (final view in photoViews.where((v) => detail.photos[v] == null))
                Text('• $view · ${photoLabels[view]} : non fournie${_declared(detail, view)}'),
              for (final r in detail.requirements.where((r) => r.documentId == null))
                Text('• ${r.document} : ${r.established ? 'non fournie' : 'non fournie · exigence à confirmer'}${_declared(detail, r.code)}'),
              for (final review in _reviews) _reviewCard(detail, review),
              if (_action == 'approve' && !_free && detail.requirements.any((r) => r.waivable && !_covered(r))) ...[
                const SizedBox(height: 12),
                Text('Dérogations', style: Theme.of(context).textTheme.titleSmall),
                const Text('Tu peux approuver sans une pièce du véhicule, avec un motif inscrit au journal. '
                    'La pièce reste « à fournir » pour le chauffeur. Jamais pour l’identité ni le permis.'),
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
              const Divider(height: 32),
              // Founder, 13 December 2026: an approved file is read, never decided again; its withdrawal is asked.
              if (detail.state == 'draft') const Text('Aucune décision tant que le dossier n’est pas envoyé.')
              else if (detail.state != 'submitted') ...[
                Text(switch (detail.state) {
                  'approved' => 'Ce chauffeur est approuvé. Pour le retirer, fais une demande avec un motif : le chef '
                      'examinateur ou un administrateur décide.',
                  'withdrawn' => 'Ce chauffeur a été retiré. Son dossier est gardé ; il peut en déposer un nouveau.',
                  _ => 'Ce dossier n’attend pas de décision.',
                }),
                if (detail.state == 'approved') Padding(padding: const EdgeInsets.only(top: 12), child: Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(key: const Key('review-ask-withdrawal'),
                      onPressed: () async {
                        final asked = await askWithdrawal(context, s, widget.applicationId);
                        if (asked != null && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Demande envoyée au chef examinateur et aux administrateurs.')));
                        }
                      },
                      icon: const Icon(Icons.person_off_outlined), label: const Text('Demander le retrait')),
                )),
              ] else ...[
              Text('Décision', style: Theme.of(context).textTheme.titleMedium),
              SegmentedButton<String>(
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
              ),
              if (_actionChosen && _proposedAction != null && _proposedAction != _action)
                Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text('D’après ton examen : « ${_actionName(_proposedAction!)} ».'),
                  TextButton(onPressed: () => setState(() { _action = _proposedAction!; _propose(); }), child: const Text('Appliquer')),
                ]),
              const SizedBox(height: 12),
              if (_free) _without(detail) else ..._decisionReason(),
              const SizedBox(height: 12),
              TextField(controller: _details, maxLength: maxDetails, maxLines: null, minLines: 3, onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'Explication pour le candidat (facultative)',
                      helperText: 'Préremplie d’après ton examen : relis-la, tu peux la modifier.')),
              if (_proposedDetails.isNotEmpty && _details.text != _proposedDetails)
                Align(alignment: Alignment.centerLeft, child: TextButton(
                    onPressed: () => setState(() { _details.text = _proposedDetails; _writtenDetails = _proposedDetails; }),
                    child: const Text('Reprendre l’explication proposée'))),
              if (_formProblem != null) Text(_formProblem!),
              if (!_actionChosen && _action == 'refuse')
                Card(color: Theme.of(context).colorScheme.errorContainer, child: const Padding(padding: EdgeInsets.all(12),
                    child: Text('Refus proposé : un élément porte un motif définitif « (refus) ». Pour une simple correction, '
                        'change le motif de cet élément ou choisis « Demander une correction ».'))),
              Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('Décision qui sera enregistrée : « ${_actionName(_action)} ».',
                  style: Theme.of(context).textTheme.titleSmall)),
              FilledButton(onPressed: _busy || _formProblem != null ? null : _decide, child: const Text('Enregistrer la décision')),
              ],
              if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Semantics(liveRegion: true, child: Text(_error!))),
            ]),
    );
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
    return Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(review.label, style: Theme.of(context).textTheme.titleSmall),
      if (requirement != null)
        Text([
          requirement.established ? 'Exigence établie' : 'Exigence à confirmer par Ouimoon',
          if (requirement.reviewState != null) _pieceStates[requirement.reviewState]!,
          if (requirement.validUntil != null) 'valable jusqu’au ${requirement.validUntil!.toIso8601String().substring(0, 10)}',
          if (requirement.expired) 'EXPIRÉE',
        ].join(' · ')),
      if (image == null)
        Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: () => _show(review),
            icon: const Icon(Icons.visibility_outlined), label: const Text('Afficher (lecture tracée)')))
      else
        ConstrainedBox(constraints: const BoxConstraints(maxHeight: 360), child: Image.memory(image, fit: BoxFit.contain)),
      if (detail.state != 'draft') Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        ChoiceChip(label: const Text('Acceptable'), selected: review.result == 'acceptable',
            onSelected: (_) => _judge(review, 'acceptable')),
        ChoiceChip(label: const Text('À corriger'), selected: review.result == 'to_correct',
            onSelected: (_) => _judge(review, 'to_correct')),
        if (review.result != null)
          TextButton(onPressed: () => _judge(review, null), child: const Text('Ne pas juger')),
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
              decoration: const InputDecoration(labelText: 'Motif de correction (code)', helperText: 'En majuscules, par exemple COVER_NOT_SHOWN.')),
      ],
    ])));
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
    final items = _judged(), missing = _missing();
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
            decoration: const InputDecoration(labelText: 'Motif (code)', helperText: 'En majuscules, par exemple DOCUMENT_UNREADABLE.')),
      if (_proposedReason.isNotEmpty && current != _proposedReason)
        Align(alignment: Alignment.centerLeft, child: TextButton(
            onPressed: () => setState(() {
              _reason.text = _proposedReason;
              _writtenReason = _proposedReason;
              _customReason = false;
              _propose();
            }),
            child: Text('Reprendre le motif proposé : ${reasonCatalog[_proposedReason]?.label ?? _proposedReason}'))),
    ];
  }

  /// An ordinary examiner's approval waits for an accepted identity video (the server refuses it otherwise).
  static String _videoLine(FileIdentityVideo? video, {required bool needed}) => switch (video?.state) {
    null => 'Pas encore envoyée${needed ? ' : l’approbation attend une vidéo acceptée' : ''}.',
    'received' => 'Envoyée, à examiner dans « Vidéos d’identité »${needed ? ' : l’approbation attend son acceptation' : ''}.',
    'accepted' => 'Acceptée${video!.contentAvailable ? '' : ' (vidéo effacée après 30 jours, la décision reste)'}.',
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
