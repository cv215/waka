import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/presentation/waka_page.dart';
import '../application/identity_video_flow.dart';
import '../application/login_flow.dart';
import '../data/identity_video_models.dart';
import '../data/login_client.dart';
import '../data/vehicle_photo_models.dart';
import '../../home/presentation/permission_help.dart';
import 'identity_camera.dart';
import '../../../core/presentation/language_choice.dart';

/// « Vérifier mon identité » (founder, 6 December 2026): the person films themself holding their national identity
/// card, easy to read. Required in a driver's file, optional for a client. Three moments: what to do and the consent,
/// the front camera with a frame for the face and one for the card (4 to 20 seconds, no sound), then sending. Once
/// sent, the screen says where it stands; a refusal gives its reason and lets the person film again.
class IdentityVideoPage extends StatefulWidget {
  const IdentityVideoPage({super.key, required this.login, this.camera = deviceIdentityCamera, this.forDriver = false});
  final LoginFlow login;
  final IdentityCameraFactory camera;
  /// Opened from the driver's file: the sentence says the video belongs to it.
  final bool forDriver;

  @override
  State<IdentityVideoPage> createState() => _IdentityVideoPageState();
}

enum _Stage { intro, camera, recorded }

class _IdentityVideoPageState extends State<IdentityVideoPage> with WidgetsBindingObserver {
  late final IdentityVideoFlow? _flow =
      widget.login.gateway is IdentityVideoGateway ? IdentityVideoFlow(widget.login, widget.login.gateway as IdentityVideoGateway) : null;
  _Stage _stage = _Stage.intro;
  bool _consent = false;
  IdentityCamera? _camera;
  bool _opening = false, _recording = false;
  int _seconds = 0;
  Timer? _ticker;
  List<int>? _recorded;
  int _recordedSeconds = 0;
  String? _notice;
  /// The camera is refused: the notice comes with the steps that allow it again.
  bool _cameraDenied = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _flow?.refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _camera?.close();
    _flow?.dispose();
    super.dispose();
  }

  /// Leaving the app closes the camera: nothing is filmed in the background.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _stage == _Stage.camera) {
      _closeCamera();
      setState(() {
        _stage = _Stage.intro;
        _notice = tr('La caméra s’est fermée quand tu as quitté l’application. Recommence quand tu es prêt.');
      });
    }
  }

  Future<void> _openCamera() async {
    if (_opening) return;
    setState(() { _opening = true; _notice = null; _cameraDenied = false; });
    final camera = widget.camera();
    try {
      await camera.open();
      if (!mounted) { await camera.close(); return; }
      setState(() { _camera = camera; _stage = _Stage.camera; _seconds = 0; _recording = false; });
    } on CameraUnavailable catch (problem) {
      await camera.close();
      if (mounted) {
        _cameraDenied = problem.trouble == CameraTrouble.denied;
        setState(() => _notice = switch (problem.trouble) {
          CameraTrouble.none => tr('Ce téléphone n’a pas de caméra utilisable. Fais la vidéo depuis un autre téléphone, avec ton compte.'),
          CameraTrouble.denied => tr('Ouimoon n’a pas accès à la caméra. Autorise-la dans les réglages du téléphone, puis réessaie.'),
          CameraTrouble.failed => tr('La caméra n’a pas pu s’ouvrir. Ferme les autres applications qui l’utilisent, puis réessaie.'),
        });
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _closeCamera() async {
    _ticker?.cancel();
    _ticker = null;
    _recording = false;
    final camera = _camera;
    _camera = null;
    await camera?.close();
  }

  Future<void> _start() async {
    final camera = _camera;
    if (camera == null || _recording) return;
    try {
      await camera.start();
    } on CameraUnavailable {
      if (mounted) setState(() => _notice = tr('L’enregistrement n’a pas pu commencer. Réessaie.'));
      return;
    }
    if (!mounted) return;
    setState(() { _recording = true; _seconds = 0; _notice = null; });
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _seconds++);
      if (_seconds >= maxIdentityVideoSeconds) _stop();
    });
  }

  Future<void> _stop() async {
    final camera = _camera;
    if (camera == null || !_recording) return;
    _ticker?.cancel();
    _ticker = null;
    final seconds = _seconds;
    setState(() => _recording = false);
    List<int> bytes;
    try {
      bytes = await camera.stop();
    } on CameraUnavailable {
      if (mounted) setState(() => _notice = tr('La vidéo n’a pas pu être enregistrée. Recommence.'));
      return;
    }
    await _closeCamera();
    if (!mounted) return;
    if (bytes.length > maxIdentityVideoBytes || videoContentType(bytes) == null) {
      setState(() {
        _stage = _Stage.intro;
        _notice = bytes.length > maxIdentityVideoBytes
            ? tr('La vidéo est trop lourde. Recommence en filmant moins longtemps (10 secondes suffisent).')
            : tr('Cette vidéo ne peut pas être lue. Recommence.');
      });
      return;
    }
    setState(() { _recorded = bytes; _recordedSeconds = seconds; _stage = _Stage.recorded; });
  }

  /// Sends the recording, or the same one again after a lost answer (same key); once sent, back to where it stands.
  Future<void> _send() async {
    final flow = _flow, bytes = _recorded;
    if (flow == null || bytes == null) return;
    await (flow.hasPending ? flow.retry() : flow.send(bytes));
    if (mounted && flow.failure == null) setState(() { _recorded = null; _stage = _Stage.intro; _consent = false; });
  }

  Future<void> _again() async {
    _flow?.forget();
    setState(() { _recorded = null; _stage = _Stage.intro; });
    await _openCamera();
  }

  @override
  Widget build(BuildContext context) {
    final flow = _flow;
    if (flow == null) {
      return WakaPage(title: tr('Vérifier mon identité'), child: InformationPanel(icon: Icons.system_update_outlined,
          title: tr('Mise à jour nécessaire'), description: tr('Cette version de l’application ne peut pas envoyer la vidéo. Mets-la à jour.')));
    }
    return AnimatedBuilder(animation: flow, builder: (context, _) => switch (_stage) {
      _Stage.camera => _cameraScreen(context),
      _Stage.recorded => WakaPage(title: tr('Ta vidéo'), busy: flow.busy, child: _recordedScreen(context, flow)),
      _Stage.intro => WakaPage(title: tr('Vérifier mon identité'), busy: flow.busy || _opening, child: _introScreen(context, flow)),
    });
  }

  // ---- Before filming: where it stands, what to do, the consent ----

  Widget _introScreen(BuildContext context, IdentityVideoFlow flow) {
    final theme = Theme.of(context);
    final status = flow.status;
    final hint = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final canFilm = status != null && !status.accepted && status.sendingsLeft > 0;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (status == null && flow.failure == null && flow.busy) const WakaLoading(),
      if (status == null && flow.failure != null) ...[
        Text(_message(flow.failure!)),
        Align(alignment: Alignment.centerLeft,
            child: TextButton(onPressed: flow.busy ? null : flow.refresh, child: Text(tr('Réessayer')))),
      ],
      if (status != null) _statusCard(context, status),
      if (status != null && flow.failure != null && _stage == _Stage.intro) Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Semantics(liveRegion: true, child: Text(_message(flow.failure!), style: TextStyle(color: theme.colorScheme.error))),
      ),
      if (_notice != null) Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Semantics(liveRegion: true, child: Text(_notice!, style: TextStyle(color: theme.colorScheme.error))),
      ),
      if (_notice != null && _cameraDenied) Align(alignment: AlignmentDirectional.centerStart, child: TextButton(
          onPressed: flow.busy || _opening ? null : () async { if (await openCameraHelp(context) && mounted) await _openCamera(); },
          child: Text(tr('Autoriser la caméra')))),
      if (canFilm) ...[
        const SizedBox(height: 20),
        Text(widget.forDriver
            ? tr('Demandée pour ton dossier chauffeur, avant ou après son envoi : l’équipe vérifie que tu es bien la personne de ta carte nationale d’identité.')
            : tr('Facultatif pour voyager. Une fois ta vidéo acceptée, ton chauffeur voit « Identité vérifiée » à côté de ton prénom pendant une course en ville, rien de plus.'),
            style: theme.textTheme.bodyLarge),
        const SizedBox(height: 16),
        for (final (icon, text) in [
          (Icons.wb_sunny_outlined, tr('Mets-toi dans un endroit bien éclairé, sans lumière derrière toi.')),
          (Icons.face_outlined, tr('Garde ton visage dans le cadre du haut, sans lunettes de soleil ni casquette.')),
          (Icons.badge_outlined, tr('Approche le recto de ta carte du cadre du bas, jusqu’à ce que ton nom et ta photo se lisent bien.')),
          (Icons.timer_outlined, tr('Entre 4 et 20 secondes. Le son n’est pas enregistré.')),
        ]) Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 22),
            const SizedBox(width: 12),
            Expanded(child: Text(text)),
          ]),
        ),
        const SizedBox(height: 6),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _consent,
          onChanged: flow.busy ? null : (value) => setState(() => _consent = value ?? false),
          title: Text(tr('J’accepte que l’équipe Ouimoon regarde cette vidéo pour vérifier mon identité.')),
          subtitle: Text(tr('Elle est gardée chiffrée et effacée 30 jours après la décision. Seule la décision est conservée.'), style: hint),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: !_consent || flow.busy || _opening ? null : _openCamera,
          icon: const Icon(Icons.videocam_outlined),
          label: Text(status.refused ? tr('Refaire la vidéo') : tr('Ouvrir la caméra')),
        ),
        if (!_consent && !flow.busy) Padding(padding: const EdgeInsets.only(top: 8),
            child: Text(tr('Coche d’abord la case ci-dessus.'), style: hint, textAlign: TextAlign.center)),
        if (status.sendingsLeft < 5) Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(status.sendingsLeft == 1 ? tr('Encore 1 envoi possible aujourd’hui.') : tr('Encore {sendingsLeft} envois possibles aujourd’hui.', {'sendingsLeft': status.sendingsLeft}),
              style: hint, textAlign: TextAlign.center),
        ),
      ],
      if (status != null && !status.accepted && status.sendingsLeft == 0) Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Text(tr('Tu as envoyé 5 vidéos en 24 heures. Tu pourras en envoyer une nouvelle demain.'), style: hint),
      ),
    ]);
  }

  Widget _statusCard(BuildContext context, IdentityVideoStatus status) {
    final theme = Theme.of(context);
    final (icon, title, text, color) = switch (status.state) {
      'accepted' => (Icons.verified_outlined, tr('Identité vérifiée'), widget.forDriver ? tr('L’équipe a vérifié ta vidéo. Tu n’as plus rien à faire.')
              : tr('L’équipe a vérifié ta vidéo. Pendant une course en ville, ton chauffeur voit « Identité vérifiée » à côté de ton prénom.'),
          theme.colorScheme.primary),
      'received' => (Icons.hourglass_top_outlined, tr('Vidéo envoyée'), tr('L’équipe Ouimoon va la regarder. Tu peux en envoyer une nouvelle si la première n’était pas nette : elle remplacera l’ancienne.'), theme.colorScheme.onSurface),
      'refused' => (Icons.error_outline, tr('Vidéo à refaire'), status.reason ?? tr('L’équipe n’a pas pu vérifier ton identité.'),
          theme.colorScheme.error),
      _ => (Icons.videocam_outlined, tr('Pas encore de vidéo'), tr('Tu n’as pas encore envoyé ta vidéo avec ta carte d’identité.'),
          theme.colorScheme.onSurface),
    };
    return Semantics(
      container: true,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: theme.colorScheme.outlineVariant)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color, size: 28),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: color)),
            const SizedBox(height: 4),
            Text(text),
          ])),
        ]),
      ),
    );
  }

  // ---- Filming ----

  Widget _cameraScreen(BuildContext context) {
    final camera = _camera;
    final left = minIdentityVideoSeconds - _seconds;
    final canStop = _recording && _seconds >= minIdentityVideoSeconds;
    final instruction = !_recording
        ? tr('Place ton visage en haut et ta carte en bas, puis appuie sur le bouton.')
        : _seconds < 3 ? tr('Regarde la caméra.') : tr('Approche ta carte jusqu’à ce qu’elle soit bien lisible.');
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 16, 4),
          child: Row(children: [
            IconButton(
              tooltip: tr('Fermer la caméra'),
              color: Colors.white,
              onPressed: () async {
                await _closeCamera();
                if (mounted) setState(() => _stage = _Stage.intro);
              },
              icon: const Icon(Icons.close),
            ),
            const Spacer(),
            Semantics(
              liveRegion: true,
              label: _recording ? tr('Enregistrement, {_seconds} secondes sur {maxIdentityVideoSeconds}', {'_seconds': _seconds, 'maxIdentityVideoSeconds': maxIdentityVideoSeconds}) : null,
              child: ExcludeSemantics(child: Text(
                _recording ? '● ${_clock(_seconds)} / ${_clock(maxIdentityVideoSeconds)}' : tr('Caméra prête'),
                style: TextStyle(color: _recording ? const Color(0xFFFF5A5F) : Colors.white, fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()]),
              )),
            ),
          ]),
        ),
        Expanded(child: Center(child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: camera == null ? const SizedBox.shrink() : camera.preview(const _Guides()),
          ),
        ))),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
          child: Semantics(liveRegion: true, child: Text(instruction, textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 16, height: 1.35))),
        ),
        if (_notice != null) Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
          child: Text(_notice!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFFF8A8E))),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
          child: Column(children: [
            _RecordButton(
              recording: _recording,
              enabled: !_recording || canStop,
              onPressed: _recording ? _stop : _start,
            ),
            const SizedBox(height: 8),
            Text(
              !_recording ? tr('Commencer') : canStop ? tr('Arrêter') : tr('Encore {left} s', {'left': left}),
              style: const TextStyle(color: Colors.white70),
            ),
          ]),
        ),
      ])),
    );
  }

  static String _clock(int seconds) => '0:${seconds.toString().padLeft(2, '0')}';

  // ---- After filming ----

  Widget _recordedScreen(BuildContext context, IdentityVideoFlow flow) {
    final theme = Theme.of(context);
    final size = (_recorded?.length ?? 0) / (1024 * 1024);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(tr('Ta vidéo est prête'), style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      Text(tr('{seconds} secondes · {size} Mo. Envoie-la si ton visage et ta carte étaient bien visibles ; sinon, refais-la.',
          {'seconds': _recordedSeconds, 'size': decimalText(size, 1)})),
      if (flow.failure != null) Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Semantics(liveRegion: true, child: Text(_message(flow.failure!), style: TextStyle(color: theme.colorScheme.error))),
      ),
      const SizedBox(height: 20),
      FilledButton.icon(
        onPressed: flow.busy ? null : _send,
        icon: const Icon(Icons.upload_outlined),
        label: Text(flow.hasPending ? tr('Réessayer l’envoi') : tr('Envoyer ma vidéo')),
      ),
      const SizedBox(height: 10),
      OutlinedButton(onPressed: flow.busy ? null : _again, child: Text(tr('Refaire la vidéo'))),
      if (flow.busy) Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Text(tr('Envoi en cours. Sur un réseau lent, cela peut prendre une minute.'), textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ),
    ]);
  }

  String _message(PhotoFailure failure) => switch (failure) {
    PhotoFailure.uncertain => tr('La réponse n’est pas arrivée. Réessaie : la même vidéo sera reprise, sans compter deux envois.'),
    PhotoFailure.unavailable => tr('Ouimoon ne répond pas pour le moment. Réessaie dans un instant.'),
    PhotoFailure.rejectedFile => tr('Cette vidéo n’a pas été acceptée (trop courte, trop longue ou illisible). Refais-la.'),
    PhotoFailure.tooLarge => tr('La vidéo est trop lourde. Refais-la en filmant moins longtemps.'),
    PhotoFailure.unsupported => tr('Ce format de vidéo n’est pas pris en charge. Refais-la avec la caméra de l’application.'),
    PhotoFailure.tooManyAttempts => tr('Tu as envoyé 5 vidéos en 24 heures. Tu pourras en envoyer une nouvelle demain.'),
    PhotoFailure.notEditable => tr('Ton identité est déjà vérifiée.'),
    PhotoFailure.denied => tr('Ta session a pris fin. Reconnecte-toi.'),
    _ => tr('Une erreur est survenue. Réessaie.'),
  };
}

/// The big round button: white to start, red square to stop (a stop is allowed after 4 seconds).
class _RecordButton extends StatelessWidget {
  const _RecordButton({required this.recording, required this.enabled, required this.onPressed});
  final bool recording, enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: enabled,
    label: recording ? tr('Arrêter l’enregistrement') : tr('Commencer l’enregistrement'),
    child: GestureDetector(
      onTap: enabled ? onPressed : null,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 150),
        opacity: enabled ? 1 : 0.45,
        child: Container(
          width: 76, height: 76,
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 4)),
          alignment: Alignment.center,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            width: recording ? 30 : 58, height: recording ? 30 : 58,
            decoration: BoxDecoration(
              color: recording ? const Color(0xFFFF3B30) : Colors.white,
              borderRadius: BorderRadius.circular(recording ? 6 : 29),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Two frames over the picture: an oval for the face, a card-shaped rectangle (85.6 × 54 mm) for the identity card.
class _Guides extends StatelessWidget {
  const _Guides();

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, size) {
    final width = size.maxWidth, height = size.maxHeight;
    final face = Rect.fromCenter(center: Offset(width / 2, height * 0.30), width: width * 0.46, height: height * 0.34);
    final cardWidth = width * 0.70;
    final card = Rect.fromCenter(center: Offset(width / 2, height * 0.74), width: cardWidth, height: cardWidth / 1.585);
    return Stack(children: [
      Positioned.fill(child: CustomPaint(painter: _GuidePainter(face, card))),
      Positioned(left: 0, right: 0, top: face.bottom + 6, child: _GuideLabel(tr('Ton visage'))),
      Positioned(left: 0, right: 0, top: card.bottom + 6, child: _GuideLabel(tr('Ta carte d’identité'))),
    ]);
  });
}

class _GuideLabel extends StatelessWidget {
  const _GuideLabel(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(child: Text(text, textAlign: TextAlign.center,
      style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600,
          shadows: [Shadow(blurRadius: 4, color: Colors.black54)])));
}

class _GuidePainter extends CustomPainter {
  _GuidePainter(this.face, this.card);
  final Rect face, card;

  @override
  void paint(Canvas canvas, Size size) {
    final holes = Path()
      ..addOval(face)
      ..addRRect(RRect.fromRectAndRadius(card, const Radius.circular(12)));
    final scrim = Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), holes);
    canvas.drawPath(scrim, Paint()..color = const Color(0x8C000000));
    canvas.drawPath(holes, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = Colors.white);
  }

  @override
  bool shouldRepaint(_GuidePainter old) => old.face != face || old.card != card;
}
