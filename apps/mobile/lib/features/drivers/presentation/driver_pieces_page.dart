import 'package:flutter/material.dart';

import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/waka_page.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/driver_pieces_models.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import 'decision_reasons.dart';
import 'driver_application_page.dart' show PhotoPicker, ValidityPicker, pickValidity, pickWithDevice;

/// « Mes pièces » (founder, 16 December 2026): the approved driver sends what is missing, to correct or expired; an
/// agent looks at it and he keeps driving meanwhile. Nothing is decided on the phone: the server says what may be sent.
/// An image is kept in memory only, to send the same one again after a lost answer.
class DriverPiecesPage extends StatefulWidget {
  const DriverPiecesPage({super.key, required this.login, required this.applicationId, this.pickPhoto = pickWithDevice,
      this.pickDate = pickValidity});
  final LoginFlow login;
  /// The approved file, as the server named it in the driver's access.
  final String applicationId;
  final PhotoPicker pickPhoto;
  final ValidityPicker pickDate;
  @override
  State<DriverPiecesPage> createState() => _DriverPiecesPageState();
}

typedef _Sending = ({DriverPiece piece, String key, List<int> bytes, String type, DateTime? validUntil});

class _DriverPiecesPageState extends State<DriverPiecesPage> {
  DriverPieces? _pieces;
  PhotoFailure? _failure;
  /// The piece being chosen or sent, and what happened with the last one.
  String? _busyCode, _toldCode, _told;
  bool _busy = false, _toldError = false;
  _Sending? _pending;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (_busy || !widget.login.confirmedNow || session == null || client == null) return;
    setState(() { _busy = true; _failure = null; });
    try {
      final pieces = await (widget.login.gateway as DriverPiecesGateway).driverPieces(session, client, widget.applicationId);
      if (mounted) setState(() => _pieces = pieces);
    } on PhotoProblem catch (problem) {
      if (mounted) setState(() => _failure = problem.failure);
      if (problem.failure == PhotoFailure.denied) await widget.login.checkAccount();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _choose(DriverPiece piece, {required bool camera}) async {
    if (_busyCode != null || _busy) return;
    setState(() { _busyCode = piece.code; _told = null; });
    try {
      final bytes = await widget.pickPhoto(camera: camera);
      if (bytes == null || !mounted) return;
      final type = photoContentType(bytes);
      if (type == null) return _tell(piece.code, tr('Format non accepté : seules les images JPEG ou PNG sont possibles.'), error: true);
      if (bytes.length > maxPhotoBytes) {
        return _tell(piece.code, tr('L’image dépasse 10 Mo. Choisis une image plus légère.'), error: true);
      }
      final validUntil = piece.photo ? null : await widget.pickDate(context);
      if (!mounted) return;
      _pending = (piece: piece, key: randomLoginId(), bytes: bytes, type: type, validUntil: validUntil);
      await _send();
    } finally {
      if (mounted) setState(() => _busyCode = null);
    }
  }

  Future<void> _retry() async {
    final pending = _pending;
    if (_busyCode != null || _busy || pending == null) return;
    setState(() { _busyCode = pending.piece.code; _told = null; });
    try {
      await _send();
    } finally {
      if (mounted) setState(() => _busyCode = null);
    }
  }

  /// The same key as long as the answer is unknown: the server then gives its first answer, never a second piece.
  Future<void> _send() async {
    final pending = _pending!, session = widget.login.session, client = widget.login.clientInstance;
    final code = pending.piece.code, gateway = widget.login.gateway;
    if (!widget.login.confirmedNow || session == null || client == null) {
      return _tell(code, tr('La session est refusée. Reconnecte-toi.'), error: true);
    }
    try {
      if (pending.piece.photo) {
        await (gateway as VehiclePhotoGateway).uploadPhoto(session, client, widget.applicationId, code, pending.key, pending.bytes, pending.type);
      } else {
        await (gateway as DriverDocumentGateway).uploadDocument(session, client, widget.applicationId, code, pending.key, pending.bytes,
            pending.type, pending.validUntil);
      }
      _pending = null;
      // His card leaves for « En cours d’examen », far below: the answer stays in front of him.
      if (mounted) {
        setState(() => _told = null);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('{piece} : c’est envoyé. Un agent de Ouimoon va regarder.', {'piece': pending.piece.name}))));
      }
    } on PhotoProblem catch (problem) {
      if (problem.failure != PhotoFailure.uncertain && problem.failure != PhotoFailure.unavailable) _pending = null;
      _tell(code, _problem(problem), error: true);
      if (problem.failure == PhotoFailure.denied) await widget.login.checkAccount();
      if (problem.failure == PhotoFailure.uncertain) return;
    }
    // Accepted or refused: the list as the server now sees it.
    if (mounted) await _load();
  }

  void _tell(String code, String text, {bool error = false}) {
    if (mounted) setState(() { _toldCode = code; _told = text; _toldError = error; });
  }

  String _problem(PhotoProblem problem) => switch ((problem.failure, problem.code)) {
    (_, 'PIECE_STILL_VALID') => tr('Cette pièce est déjà acceptée et encore valable : garde-la.'),
    (_, 'PIECE_UNDER_REVIEW') => tr('Un agent a déjà cette pièce. Attends sa réponse.'),
    (PhotoFailure.denied, _) => tr('La session est refusée. Reconnecte-toi.'),
    (PhotoFailure.rejectedFile, _) => tr('Cette image a été refusée : photographie la pièce en entier, nette et lisible (JPEG ou PNG).'),
    (PhotoFailure.tooLarge, _) => tr('L’image dépasse 10 Mo. Choisis une image plus légère.'),
    (PhotoFailure.unsupported, _) => tr('Format non accepté : seules les images JPEG ou PNG sont possibles.'),
    (PhotoFailure.expired, _) => tr('La date de fin de validité est déjà passée : il faut une pièce en cours de validité.'),
    (PhotoFailure.registrationRequired, _) => tr('Renseigne d’abord l’immatriculation du véhicule.'),
    (PhotoFailure.notApplicable, _) => tr('Cette pièce n’est pas demandée pour ta situation.'),
    (PhotoFailure.notEditable || PhotoFailure.notFound, _) => tr('Ce dossier ne reçoit plus de pièces. Actualise.'),
    (PhotoFailure.uncertain, _) => tr('La réponse n’est pas arrivée. Réessaie le même envoi pour connaître son résultat.'),
    (PhotoFailure.unavailable, _) => tr('Ce service est momentanément indisponible. Réessaie plus tard.'),
    _ => tr('La réponse n’a pas pu être vérifiée. Actualise.'),
  };

  static String _day(DateTime day) => '${day.day} ${monthName(day.month)} ${day.year}';

  /// Where everything stands, in one block: what to send, then what the team is reading.
  Widget _summary(ThemeData theme, DriverPieces pieces) {
    final scheme = theme.colorScheme, count = pieces.toSend.length, examined = pieces.examined.length;
    final title = count == 1 ? tr('1 pièce à envoyer') : count > 1 ? tr('{count} pièces à envoyer', {'count': count})
        : examined > 0 ? tr('Tout est envoyé') : tr('Dossier complet');
    // Blocked, to send, being read, or all accepted: seen before the words are read.
    final sign = pieces.blocked ? Icons.block : count > 0 ? Icons.upload_file_outlined : examined > 0 ? Icons.hourglass_top_rounded : Icons.check_circle;
    final detail = pieces.blocked
        ? tr('Une pièce obligatoire n’est plus valable : les nouvelles courses reprennent dès que la nouvelle est acceptée.')
        : count > 0 || examined > 0 ? tr('Tu continues de rouler pendant qu’un agent regarde tes pièces.')
            : tr('Toutes tes pièces sont acceptées. Rien à faire.');
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 3), child: Icon(sign, color: scheme.onPrimary, size: 26)),
          const SizedBox(width: 10),
          Expanded(child: Semantics(header: true, child: Text(title,
              style: theme.textTheme.headlineSmall?.copyWith(color: scheme.onPrimary, fontWeight: FontWeight.w700)))),
        ]),
        const SizedBox(height: 6),
        Text(detail, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onPrimary.withValues(alpha: 0.85))),
      ]),
    );
  }

  String _state(DriverPiece p) => switch (p.state) {
    'missing' => tr('À envoyer'),
    'expired' => p.waiting ? tr('Expirée pendant l’examen : envoies-en une autre') : tr('Expirée : envoie la nouvelle'),
    'to_correct' => p.reasonCode == null ? tr('À refaire') : tr('À refaire : {reason}', {'reason': decisionReasonLabel(p.reasonCode!)}),
    'accepted' => p.validUntil == null ? tr('Acceptée') : tr('Acceptée, valable jusqu’au {day}', {'day': _day(p.validUntil!)}),
    _ => p.waiting ? tr('Un agent la regarde. Rien à faire.') : tr('Reçue, mais aucun agent ne l’a en examen : envoie-la de nouveau.'),
  };

  Widget _card(ThemeData theme, DriverPiece p) {
    final scheme = theme.colorScheme, sending = _busyCode == p.code, idle = _busyCode == null && !_busy;
    final wrong = p.state == 'to_correct' || p.state == 'expired' || p.blocking;
    return Card(
      key: ValueKey('piece-${p.code}'),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(p.photo ? Icons.directions_car_outlined : Icons.badge_outlined, size: 22, color: scheme.onSurfaceVariant),
            const SizedBox(width: 10),
            Expanded(child: Text(p.name, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
          ]),
          const SizedBox(height: 4),
          Text(sending ? tr('Envoi en cours…') : _state(p),
              style: theme.textTheme.bodyMedium?.copyWith(color: wrong && !sending ? scheme.error : null)),
          if (p.needsRegistration)
            Text(tr('Renseigne d’abord l’immatriculation du véhicule.'), style: theme.textTheme.bodySmall)
          else if (p.sendable)
            Text(p.hint, style: theme.textTheme.bodySmall),
          if (p.sendable) Wrap(spacing: 4, children: [
            if (_pending?.piece.code == p.code)
              TextButton.icon(onPressed: idle ? _retry : null, icon: const Icon(Icons.refresh), label: Text(tr('Réessayer'))),
            TextButton.icon(onPressed: idle ? () => _choose(p, camera: true) : null, icon: const Icon(Icons.photo_camera_outlined),
                label: Text(tr('Photographier'))),
            TextButton.icon(onPressed: idle ? () => _choose(p, camera: false) : null, icon: const Icon(Icons.photo_library_outlined),
                label: Text(tr('Choisir une image'))),
          ]),
          if (_told != null && _toldCode == p.code) Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Semantics(liveRegion: true, child: Text(_told!,
                style: theme.textTheme.bodyMedium?.copyWith(color: _toldError ? scheme.error : null, fontWeight: FontWeight.w600))),
          ),
        ]),
      ),
    );
  }

  List<Widget> _section(ThemeData theme, String title, List<DriverPiece> pieces) => pieces.isEmpty ? const [] : [
    const SizedBox(height: 20),
    Semantics(header: true, child: Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
    const SizedBox(height: 8),
    for (final p in pieces) _card(theme, p),
  ];

  /// What is accepted needs no action: one quiet line each.
  List<Widget> _accepted(ThemeData theme, List<DriverPiece> pieces) => pieces.isEmpty ? const [] : [
    const SizedBox(height: 20),
    Semantics(header: true, child: Text(tr('Acceptées'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
    for (final p in pieces)
      ListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        leading: Icon(Icons.check_circle, color: theme.colorScheme.primary),
        title: Text(p.name),
        subtitle: p.validUntil == null ? null : Text(tr('Valable jusqu’au {day}', {'day': _day(p.validUntil!)})),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final pieces = _pieces, theme = Theme.of(context);
    return WakaPage(
      busy: _busy || _busyCode != null,
      title: tr('Mes pièces'),
      actions: [IconButton(tooltip: tr('Actualiser'), onPressed: _busy || _busyCode != null ? null : _load, icon: const Icon(Icons.refresh))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (pieces == null && _failure == null) const WakaLoading(),
        if (_failure != null) Padding(padding: const EdgeInsets.only(bottom: 12),
            child: Semantics(liveRegion: true, child: Text(_problem(PhotoProblem(_failure!))))),
        if (pieces != null) ...[
          _summary(theme, pieces),
          ..._section(theme, tr('À envoyer'), pieces.toSend),
          ..._section(theme, tr('En cours d’examen'), pieces.examined),
          ..._accepted(theme, pieces.accepted),
          const SizedBox(height: 16),
          Text(tr('Une pièce acceptée et encore valable ne se remplace pas. Seule l’équipe Ouimoon voit tes pièces.'),
              style: theme.textTheme.bodySmall),
        ],
      ]),
    );
  }
}
