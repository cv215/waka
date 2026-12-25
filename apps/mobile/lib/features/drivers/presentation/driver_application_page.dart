import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/presentation/ask_before.dart';
import '../../../core/presentation/waka_page.dart';
import '../../identity/application/identity_video_flow.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/identity_video_models.dart';
import '../../identity/data/driver_application_models.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../identity/data/driver_document_models.dart';
import '../../identity/presentation/invitation_code.dart';
import '../../identity/presentation/identity_camera.dart';
import '../../identity/presentation/identity_video_page.dart';
import '../application/driver_document_flow.dart';
import '../application/vehicle_photo_flow.dart';
import 'decision_reasons.dart';
import '../../../core/presentation/language_choice.dart';

/// Returns the chosen photo's bytes, or null when the person cancels.
typedef PhotoPicker = Future<List<int>?> Function({required bool camera});
/// Asks for the end date printed on a document; null when there is none (or the person skips it).
typedef ValidityPicker = Future<DateTime?> Function(BuildContext context);

Future<DateTime?> pickValidity(BuildContext context) {
  final today = DateTime.now();
  return showDatePicker(
    context: context,
    firstDate: today,
    lastDate: DateTime(today.year + 20),
    helpText: tr('Date de fin de validité (Annuler s’il n’y en a pas)'),
  );
}

/// Bounded on the phone to keep uploads small; the server still checks and re-encodes everything.
Future<List<int>?> pickWithDevice({required bool camera}) async {
  final file = await ImagePicker().pickImage(
    source: camera ? ImageSource.camera : ImageSource.gallery,
    maxWidth: 3000,
    maxHeight: 3000,
    imageQuality: 85,
  );
  return file?.readAsBytes();
}

/// The owner's candidature (step 4 of the redesign): while it can be edited, a guided path of four steps · vehicle,
/// six photos, documents, sending · with a progress bar; once sent, where it stands and the last decision. It shows no
/// admission, no driver role and no access by itself. No step ever blocks (founder's decision of 4 December 2026):
/// whatever is missing is listed on the last step, where the candidate says for each piece that he does not have it
/// or cannot provide it now; the team decides, and only then is he told he will be contacted.
class DriverApplicationPage extends StatefulWidget {
  const DriverApplicationPage({super.key, required this.flow, this.pickPhoto = pickWithDevice,
      this.pickDate = pickValidity, this.initialStep = 0, this.camera = deviceIdentityCamera});
  final LoginFlow flow;
  /// The front camera of the identity video (founder, 6 December 2026).
  final IdentityCameraFactory camera;
  /// The step shown first (0 vehicle, 1 photos, 2 documents, 3 sending).
  final int initialStep;
  final PhotoPicker pickPhoto;
  final ValidityPicker pickDate;

  @override
  State<DriverApplicationPage> createState() => _DriverApplicationPageState();
}

class _DriverApplicationPageState extends State<DriverApplicationPage> {
  LoginFlow get _flow => widget.flow;
  final _brand = TextEditingController(), _model = TextEditingController(), _year = TextEditingController();
  final _color = TextEditingController(), _plate = TextEditingController();
  final _total = TextEditingController(), _seats = TextEditingController();
  String? _usageRight;
  int? _shownVersion;
  /// The candidate's answer for each missing piece: 'absent' (he does not have it) or 'unable' (not now).
  final Map<String, String> _answers = {};
  /// Set when « Envoyer » was tapped with a missing piece left without an answer: those are shown in red.
  bool _askAnswers = false;
  /// The step shown while the file can be edited: 0 vehicle, 1 photos, 2 documents, 3 sending.
  late int _step = widget.initialStep.clamp(0, 3);
  final _commercial = GlobalKey<CommercialCodeCardState>();
  static List<String> get _steps => [tr('Ton véhicule'), tr('Photos du véhicule'), tr('Tes pièces'), tr('Envoi')];
  late final VehiclePhotoFlow? _photos =
      _flow.gateway is VehiclePhotoGateway ? VehiclePhotoFlow(_flow, _flow.gateway as VehiclePhotoGateway) : null;
  late final DriverDocumentFlow? _documents =
      _flow.gateway is DriverDocumentGateway ? DriverDocumentFlow(_flow, _flow.gateway as DriverDocumentGateway) : null;
  /// The identity video belongs to the file: missing while none is waiting for an examiner or accepted.
  late final IdentityVideoFlow? _video =
      _flow.gateway is IdentityVideoGateway ? IdentityVideoFlow(_flow, _flow.gateway as IdentityVideoGateway) : null;

  @override
  void initState() {
    super.initState();
    if (_flow.application == null && !_flow.noApplication) {
      _reload();
    } else if (_flow.application != null) {
      // Already read by the previous page (simulation of 5 December 2026): its vehicle fills the form at once, so
      // « Continuer » sends it back unchanged instead of an empty one.
      _copy();
      _refreshParts();
    }
  }

  @override
  void dispose() {
    for (final c in [_brand, _model, _year, _color, _plate, _total, _seats]) {
      c.dispose();
    }
    _photos?.dispose();
    _documents?.dispose();
    _video?.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    await _flow.refreshApplication();
    if (mounted) _fill();
    if (mounted && _flow.application != null) await _refreshParts();
  }

  /// Photos, applicable documents and decisions follow the file state (category, use right, version).
  Future<void> _refreshParts() async {
    await _photos?.refresh();
    if (mounted) await _documents?.refresh();
    if (mounted) await _video?.refresh();
  }

  Future<void> _openVideo() async {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(
        builder: (_) => IdentityVideoPage(login: _flow, camera: widget.camera, forDriver: true)));
    if (mounted) await _video?.refresh();
  }

  Future<void> _pickDocument(String code, {required bool camera}) async {
    final bytes = await widget.pickPhoto(camera: camera);
    if (bytes == null || !mounted) return;
    final validUntil = await widget.pickDate(context);
    if (!mounted) return;
    // Leaving the calendar is not a yes: the wrong photo may have been chosen.
    if (validUntil == null && !await askBefore(context, title: tr('Envoyer sans date de validité ?'),
        text: tr('Ta pièce porte une date de fin ? Touche « Ne pas envoyer », puis recommence et choisis cette date. Elle n’en porte pas ? Envoie-la ainsi.'),
        keep: tr('Ne pas envoyer'), act: tr('Envoyer sans date'))) { return; }
    if (mounted) await _documents?.upload(code, bytes, validUntil);
  }

  Future<void> _submit(Map<String, String> declarations) async {
    // A commercial's code typed and not yet kept: afterwards it would be too late (founder, 24 December 2026).
    if (await _commercial.currentState?.keepTyped() == false || !mounted) return;
    await _flow.submitApplication(declarations: declarations);
    // Sent: no code can follow any more from this phone.
    if (_flow.application != null && _flow.application!.state != 'draft') forgetScannedCode();
    if (mounted) {
      _fill();
      await _documents?.refresh();
    }
  }

  Future<void> _pick(String view, {required bool camera}) async {
    final bytes = await widget.pickPhoto(camera: camera);
    if (bytes != null && mounted) await _photos?.upload(view, bytes);
  }

  /// Beside the photo or the document concerned, in red: at the end of a long list, nobody saw it.
  Widget _refused(String reason) => Padding(padding: const EdgeInsets.only(top: 4), child: Semantics(liveRegion: true,
      child: Text(reason, style: TextStyle(color: Theme.of(context).colorScheme.error))));

  String? get _photoError => switch (_photos?.failure) {
    PhotoFailure.denied => tr('La session est refusée. Reconnecte-toi.'),
    PhotoFailure.notFound => tr('Ce dossier n’est pas accessible.'),
    PhotoFailure.rejectedFile => tr('Cette photo a été refusée : utilise une photo JPEG ou PNG nette, d’au moins 320 × 240 pixels.'),
    PhotoFailure.keyReused => tr('Cette demande ne correspond plus au serveur. Choisis la photo à nouveau.'),
    PhotoFailure.notEditable => tr('Le dossier ne peut plus être modifié.'),
    PhotoFailure.tooLarge => tr('La photo dépasse 10 Mo. Choisis une photo plus légère.'),
    PhotoFailure.unsupported => tr('Format non accepté : seules les photos JPEG ou PNG sont possibles.'),
    PhotoFailure.unavailable => tr('L’envoi des photos est momentanément indisponible. Réessaie plus tard.'),
    PhotoFailure.uncertain => tr('La réponse n’est pas arrivée. Réessaie le même envoi pour connaître son résultat.'),
    PhotoFailure.invalidResponse => tr('La réponse n’a pas pu être vérifiée. Réessaie ou relis l’état des photos.'),
    PhotoFailure.invalid => tr('Cette action n’est pas possible maintenant.'),
    PhotoFailure.notApplicable => tr('Cette pièce n’est pas demandée pour ta situation.'),
    PhotoFailure.registrationRequired => tr('Renseigne d’abord l’immatriculation du véhicule.'),
    PhotoFailure.expired => tr('La date de fin de validité est déjà passée : il faut une pièce en cours de validité.'),
    PhotoFailure.selfReferral || PhotoFailure.codeNotRecognized || PhotoFailure.referrerAlreadySet ||
    PhotoFailure.driverNotAllowed || PhotoFailure.notEnoughSeats || PhotoFailure.ownVoyage || PhotoFailure.departed ||
    PhotoFailure.tooManySeats || PhotoFailure.wrongCode || PhotoFailure.notPaid || PhotoFailure.boardingLocked ||
    PhotoFailure.mutualReferral || PhotoFailure.referralWindowClosed || PhotoFailure.tooManyAttempts || PhotoFailure.tooEarly ||
    PhotoFailure.notPayable || PhotoFailure.insufficientCredit || PhotoFailure.creditLimit || PhotoFailure.withdrawalsPaused || PhotoFailure.withdrawalsSoon || PhotoFailure.phoneNotAccount ||
    PhotoFailure.servicePaused || PhotoFailure.notOnSale || PhotoFailure.routeUnavailable || PhotoFailure.unknownPlace ||
    PhotoFailure.outsideServiceArea || PhotoFailure.noRoute || PhotoFailure.distanceOutOfRange || PhotoFailure.tooFar || PhotoFailure.tooFarFromReport =>
      tr('Cette action n’est pas possible maintenant.'),
    null => null,
  };

  List<Widget> _photoSection() {
    final photos = _photos;
    if (photos == null) return const [];
    return [
      Text(tr('Six vues du même véhicule : avant, arrière avec la plaque, les deux côtés, l’intérieur.')),
      const SizedBox(height: 8),
      AnimatedBuilder(
        animation: photos,
        builder: (context, _) {
          final views = photos.views;
          if (views == null) {
            return OutlinedButton(onPressed: photos.busy ? null : photos.refresh, child: Text(tr('Relire l’état des photos')));
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final status in views)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(status.received ? Icons.check_circle_outline : Icons.radio_button_unchecked),
                  title: Text('${status.view} – ${vehiclePhotoLabels[status.view]}'),
                  subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(photos.busyView == status.view
                        ? tr('Envoi en cours…')
                        : status.received ? tr('Reçue, non examinée') : tr('Manquante')),
                    if (photos.failedView == status.view && _photoError != null) _refused(_photoError!),
                  ]),
                  trailing: Wrap(spacing: 4, children: [
                    if (photos.hasPending(status.view))
                      IconButton(
                        tooltip: tr('Réessayer l’envoi'),
                        onPressed: photos.busy ? null : () => photos.retry(status.view),
                        icon: const Icon(Icons.refresh),
                      ),
                    if (_flow.application?.editable ?? false) ...[
                      IconButton(
                        tooltip: tr('Prendre une photo'),
                        onPressed: photos.busy ? null : () => _pick(status.view, camera: true),
                        icon: const Icon(Icons.photo_camera_outlined),
                      ),
                      IconButton(
                        tooltip: tr('Choisir dans la galerie'),
                        onPressed: photos.busy ? null : () => _pick(status.view, camera: false),
                        icon: const Icon(Icons.photo_library_outlined),
                      ),
                    ],
                  ]),
                ),
              if (_photoError != null && !views.any((v) => v.view == photos.failedView)) _refused(_photoError!),
            ],
          );
        },
      ),
    ];
  }

  /// Copies the server state into the form only when a new version is shown.
  void _fill() {
    if (!_copy()) return;
    setState(() {});
    if (_photos?.views == null) _photos?.refresh();
  }

  /// The vehicle of the version read, into the fields; false when that version is already shown.
  bool _copy() {
    final current = _flow.application;
    if (current == null || current.version == _shownVersion) return false;
    final v = current.vehicle;
    _brand.text = v.brand ?? '';
    _model.text = v.model ?? '';
    _year.text = v.year?.toString() ?? '';
    _color.text = v.color ?? '';
    _plate.text = v.registration ?? '';
    _total.text = v.authorizedTotalCapacity?.toString() ?? '';
    _seats.text = v.offeredPassengerSeats?.toString() ?? '';
    _usageRight = v.usageRight;
    _shownVersion = current.version;
    return true;
  }

  /// What is wrong in each vehicle field, checked on « Continuer » and again on every change once shown. Same limits
  /// as the server (VehicleFields): a refusal there would only say « invalid » for the whole form.
  Map<String, String> _fieldErrors = const {};

  Map<String, String> _check() {
    final errors = <String, String>{};
    final now = DateTime.now().year;
    int? value(TextEditingController c) => int.tryParse(c.text.trim());
    final year = value(_year), total = value(_total), seats = value(_seats);
    if (_year.text.trim().isNotEmpty && (year == null || year < 1900 || year > now + 1)) {
      errors['year'] = tr('L’année s’écrit en 4 chiffres, entre 1900 et {v1} (par exemple 2015).', {'v1': now + 1});
    }
    if (_total.text.trim().isNotEmpty && (total == null || total < 2 || total > 99)) {
      errors['total'] = tr('Nombre de personnes autorisées, chauffeur compris : entre 2 et 99 (souvent 5 pour une berline).');
    }
    if (_seats.text.trim().isNotEmpty) {
      if (seats == null || seats < 1 || seats > 5) {
        errors['seats'] = tr('Entre 1 et 5 places. En ville, une course prend 4 passagers au plus.');
      } else if (total != null && errors['total'] == null && seats > total - 1) {
        errors['seats'] = tr('Au plus {v1} : la capacité de {total} compte déjà le chauffeur.', {'v1': total - 1, 'total': total});
      }
    }
    final plate = _plate.text.trim().toUpperCase();
    if (plate.isNotEmpty && !RegExp(r'^[A-Z0-9][A-Z0-9 -]{0,14}[A-Z0-9]$').hasMatch(plate)) {
      errors['plate'] = tr('Lettres et chiffres, avec espaces ou tirets au milieu, au moins 2 caractères (par exemple CE 123 AB).');
    }
    return errors;
  }

  void _recheck() {
    if (_fieldErrors.isEmpty) return;
    // Keeps « À remplir » on fields still empty; a filled one loses it.
    final controllers = {'brand': _brand, 'model': _model, 'year': _year, 'color': _color, 'plate': _plate, 'total': _total, 'seats': _seats};
    setState(() => _fieldErrors = {
      for (final e in _fieldErrors.entries)
        if (e.value == tr('À remplir.') && (e.key == 'usage' ? _usageRight == null : controllers[e.key]!.text.trim().isEmpty)) e.key: e.value,
      ..._check(),
    });
  }

  String? _text(TextEditingController c) => c.text.trim().isEmpty ? null : c.text;
  int? _number(TextEditingController c) => c.text.trim().isEmpty ? null : int.tryParse(c.text.trim()) ?? -1;

  VehicleData get _typed => VehicleData(
    brand: _text(_brand),
    model: _text(_model),
    year: _number(_year),
    color: _text(_color),
    registration: _text(_plate),
    authorizedTotalCapacity: _number(_total),
    offeredPassengerSeats: _number(_seats),
    usageRight: _usageRight,
  );

  /// An empty form over a vehicle already declared, or an emptied registration, is refused by the flow (it would erase
  /// what was declared): its message shows and nothing is sent.
  Future<void> _save(VehicleData vehicle) async {
    await _flow.saveVehicle(vehicle);
    if (mounted) _fill();
  }

  String? get _error => applicationMessage(_flow.applicationFailure);

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    // The photos and documents are listened to as well: « Continuer » and « Envoyer » follow what was just received.
    animation: Listenable.merge([_flow, ?_photos, ?_documents, ?_video]),
    builder: (context, _) {
      final current = _flow.application;
      final busy = _flow.busy;
      return WakaPage(
        busy: busy,
        title: current == null ? tr('Candidature chauffeur')
            : 'Chauffeur ${current.requestedCategory == 'taxi' ? 'taxi' : 'particulier'}',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!_flow.confirmedNow)
              Text(tr('Ta connexion doit d’abord être confirmée sur la page de connexion.'))
            else ...[
              if (_flow.pendingApplication != null) ...[
                Text(tr('Une demande enregistrée attend une reprise. Son résultat doit être connu avant toute autre modification.')),
                FilledButton(
                  onPressed: busy ? null : () async { await _flow.resumeApplication(); if (mounted) _fill(); },
                  child: Text(tr('Reprendre la demande')),
                ),
              ],
              if (current == null && !_flow.noApplication)
                OutlinedButton(onPressed: busy ? null : _reload, child: Text(tr('Relire mon dossier'))),
              if (_flow.noApplication && _flow.pendingApplication == null) ...[
                Text(tr('Aucun dossier ouvert. Choisis la catégorie demandée :')),
                const SizedBox(height: 8),
                FilledButton(
                  onPressed: busy || !_flow.canStartApplication ? null : () async { await _flow.startApplication('taxi'); if (mounted) _fill(); },
                  child: Text(tr('Commencer un dossier taxi')),
                ),
                OutlinedButton(
                  onPressed: busy || !_flow.canStartApplication ? null : () async { await _flow.startApplication('private'); if (mounted) _fill(); },
                  child: Text(tr('Commencer un dossier particulier')),
                ),
              ],
              if (current != null && current.editable) ..._wizard(current, busy),
              if (current != null && !current.editable) ..._status(current, busy),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Semantics(liveRegion: true, child: Text(_error!)),
              ),
          ],
        ),
      );
    },
  );

  /// The step header: « Étape n sur 4 », a four-part bar, the step title.
  List<Widget> _header() {
    final theme = Theme.of(context);
    return [
      Text(tr('Étape {v1} sur 4', {'v1': _step + 1}), style: theme.textTheme.bodySmall),
      const SizedBox(height: 6),
      Row(children: [
        for (var i = 0; i < 4; i++) ...[
          if (i > 0) const SizedBox(width: 4),
          Expanded(child: Container(height: 5, decoration: BoxDecoration(borderRadius: BorderRadius.circular(3),
              color: i <= _step ? theme.colorScheme.primary : theme.colorScheme.outlineVariant))),
        ],
      ]),
      const SizedBox(height: 14),
      Semantics(header: true, child: Text(_steps[_step],
          style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700))),
      const SizedBox(height: 12),
    ];
  }

  Widget _nav({required VoidCallback? next, String? label}) => Padding(
    padding: const EdgeInsets.only(top: 20),
    child: Row(children: [
      if (_step > 0) ...[
        Expanded(child: OutlinedButton(onPressed: () => setState(() => _step--), child: Text(tr('Retour')))),
        const SizedBox(width: 10),
      ],
      Expanded(flex: 2, child: FilledButton(onPressed: next, child: Text(label ?? tr('Continuer')))),
    ]),
  );

  List<Widget> _wizard(DriverApplicationSnapshot current, bool busy) {
    final photosMissing = (_photos?.views ?? const []).where((v) => !v.received).length;
    final hint = Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    return [
      ..._header(),
      if (current.state == 'correction_requested') ...[
        Text(tr('Un agent demande une correction : {reason}', {'reason': _lastDecision() ?? tr('voir les pièces')}),
            style: TextStyle(color: Theme.of(context).colorScheme.error)),
        const SizedBox(height: 12),
      ],
      ...switch (_step) {
        0 => [..._vehicle(current, busy), _nav(next: busy || !_flow.canEditVehicle ? null : () async {
            // Only a wrong value stops here (its red message says how to write it); an empty field never does.
            final errors = _check();
            setState(() => _fieldErrors = errors);
            if (errors.isNotEmpty) return;
            final vehicle = _typed;
            // Nothing typed and nothing declared yet: nothing to send, the step never blocks.
            if (vehicle.isEmpty && current.vehicle.isEmpty) {
              setState(() => _step = 1);
              return;
            }
            await _save(vehicle);
            if (mounted && _flow.applicationFailure == null) setState(() => _step = 1);
          })],
        1 => [..._photoSection(),
            if (photosMissing > 0) Padding(padding: const EdgeInsets.only(top: 12), child: Text(
                tr('Tu n’as pas toutes les photos ? Continue : à la dernière étape, tu indiqueras celles qui manquent.'), style: hint)),
            _nav(next: () => setState(() => _step = 2))],
        2 => [..._documentSection(current), _nav(next: () => setState(() => _step = 3))],
        _ => [..._sending(current),
            if (_flow.gateway is WelcomeGateway) CommercialCodeCard(key: _commercial, login: _flow),
            _sendNav(current)],
      },
    ];
  }

  String? _lastDecision() {
    final decisions = _documents?.decisions ?? const <DecisionView>[];
    if (decisions.isEmpty) return null;
    return correctionSummary(decisions.last);
  }

  static Map<String, String> get _fieldLabels => {'brand': tr('Marque'), 'model': tr('Modèle'), 'year': tr('Année'), 'color': tr('Couleur'),
      'registration': tr('Immatriculation'), 'authorizedTotalCapacity': tr('Capacité totale autorisée'),
      'offeredPassengerSeats': tr('Places passagers proposées'), 'usageRight': tr('Droit d’utiliser le véhicule')};

  /// What is still missing, in the order of the steps: (code for the server, label, step where it is added). A document
  /// Ouimoon is still confirming is optional and never asked about.
  List<(String, String, int)> _missingItems(DriverApplicationSnapshot current) => [
    for (final name in current.missing) (name, _fieldLabels[name] ?? name, 0),
    for (final v in _photos?.views ?? const <PhotoViewStatus>[])
      if (!v.received) (v.view, '${v.view} – ${vehiclePhotoLabels[v.view]}', 1),
    for (final r in _documents?.requirements ?? const <RequirementView>[])
      if ((r.established || r.documentId != null) && (r.documentId == null || r.expired || r.reviewState == 'to_correct'))
        (r.code, r.document, 2),
    if (_video?.status case final video? when !video.provided) (identityVideoItem, tr('Vidéo avec ta carte d’identité'), 2),
  ];

  /// Sending: what is still missing, each with « Je ne l’ai pas » or « Je ne peux pas maintenant », then the button.
  List<Widget> _sending(DriverApplicationSnapshot current) {
    final theme = Theme.of(context);
    final items = _missingItems(current);
    final unanswered = items.where((i) => !_answers.containsKey(i.$1)).length;
    return [
      if ((_photos != null && _photos.views == null) || (_documents != null && _documents.requirements == null)) ...[
        Text(tr('L’état des photos ou des pièces n’a pas pu être lu.')),
        Align(alignment: Alignment.centerLeft,
            child: TextButton(onPressed: _flow.busy ? null : _refreshParts, child: Text(tr('Relire mon dossier')))),
      ],
      if (items.isEmpty)
        Text(tr('Ton dossier est complet. Il ne reste qu’à l’envoyer.'))
      else ...[
        Text(items.length == 1
            ? tr('Il manque un élément. Ce n’est pas grave : dis-nous si tu ne l’as pas ou si tu ne peux pas le fournir maintenant.')
            : tr('Il manque {length} éléments. Ce n’est pas grave : dis-nous pour chacun si tu ne l’as pas ou si tu ne peux pas le fournir maintenant.', {'length': items.length})),
        for (final (code, label, step) in items) _missingRow(code, label, step),
        if (_askAnswers && unanswered > 0)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Semantics(liveRegion: true, child: Text(
                unanswered == 1 ? tr('Choisis une réponse pour l’élément en rouge.') : tr('Choisis une réponse pour les {unanswered} éléments en rouge.', {'unanswered': unanswered}),
                style: TextStyle(color: theme.colorScheme.error))),
          ),
      ],
    ];
  }

  Widget _missingRow(String code, String label, int step) {
    final theme = Theme.of(context);
    final answer = _answers[code];
    final red = _askAnswers && answer == null;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(label, style: theme.textTheme.titleSmall?.copyWith(color: red ? theme.colorScheme.error : null))),
          TextButton(onPressed: _flow.busy ? null : () => setState(() => _step = step), child: Text(tr('Ajouter'))),
        ]),
        Wrap(spacing: 8, runSpacing: 6, children: [
          for (final (value, text) in [('absent', tr('Je ne l’ai pas')), ('unable', tr('Je ne peux pas maintenant'))])
            ChoiceChip(
              label: Text(text),
              selected: answer == value,
              onSelected: _flow.busy ? null : (on) => setState(() {
                if (on) {
                  _answers[code] = value;
                } else {
                  _answers.remove(code);
                }
              }),
            ),
        ]),
      ]),
    );
  }

  Widget _sendNav(DriverApplicationSnapshot current) => _nav(
    next: _flow.busy || !_flow.canEditVehicle ? null : () {
      final items = _missingItems(current);
      if (items.any((i) => !_answers.containsKey(i.$1))) {
        setState(() => _askAnswers = true);
        return;
      }
      _submit({for (final (code, _, _) in items) code: _answers[code]!});
    },
    label: tr('Envoyer mon dossier'),
  );

  /// Once sent: where the file stands and the last decision.
  List<Widget> _status(DriverApplicationSnapshot current, bool busy) {
    final theme = Theme.of(context);
    final decisions = _documents?.decisions ?? const <DecisionView>[];
    return [
      Text(switch (current.state) {
        'submitted' => tr('Dossier envoyé'),
        'approved' => tr('Dossier approuvé'),
        'refused' => tr('Dossier refusé'),
        'replaced' => tr('Dossier remplacé'),
        _ => _stateLabel(current.state),
      }, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      Text(switch (current.state) {
        'submitted' => tr('Merci, ton dossier est bien envoyé. L’équipe Ouimoon va l’étudier et te recontactera.'),
        'approved' => tr('Tu peux passer en mode chauffeur. L’accès dépend aussi de la validité de tes pièces et, pour un particulier, de l’abonnement.'),
        'refused' => tr('Ton dossier n’a pas été accepté. Tu peux en commencer un nouveau dans Compte, « Devenir chauffeur ».'),
        'replaced' => tr('Un dossier plus récent a pris sa place.'),
        _ => tr('Ce dossier est fermé. Compte, « Devenir chauffeur », montre la suite.'),
      }),
      if (decisions.isNotEmpty) ...[
        const SizedBox(height: 16),
        LastDecision(decisions.last),
      ],
      if (current.state == 'approved' && current.missing.isNotEmpty) ...[
        const SizedBox(height: 24),
        Text(tr('Complète ta voiture'), style: theme.textTheme.titleLarge),
        const SizedBox(height: 6),
        Text(current.missing.contains('offeredPassengerSeats')
            ? tr('Sans ton nombre de places, aucune demande ne peut t’arriver. Remplis ce qui manque ; ce qui est déjà enregistré ne change plus.')
            : tr('Remplis ce qui manque ; ce qui est déjà enregistré ne change plus.')),
        const SizedBox(height: 16),
        ..._vehicle(current, busy),
        const SizedBox(height: 20),
        FilledButton(
          key: const Key('complete-vehicle'),
          onPressed: busy || !_flow.canCompleteVehicle ? null : () async {
            final errors = _check(), vehicle = _typed;
            setState(() => _fieldErrors = errors);
            if (errors.isNotEmpty) return;
            // Nothing new typed: nothing to send.
            if (vehicle.normalized() == current.vehicle) {
              ScaffoldMessenger.of(context)..hideCurrentSnackBar()..showSnackBar(SnackBar(
                  content: Text(tr('Rien de nouveau à enregistrer : remplis d’abord un champ vide.'))));
              return;
            }
            await _save(vehicle);
          },
          child: Text(tr('Enregistrer ma voiture')),
        ),
      ],
    ];
  }

  List<Widget> _vehicle(DriverApplicationSnapshot current, bool busy) {
    final completing = !busy && _flow.canCompleteVehicle;
    // After the approval, only what is still empty opens.
    bool open(Object? known) => (!busy && _flow.canEditVehicle) || (completing && known == null);
    final v = current.vehicle;
    // Each field shows its rule underneath at all times (grey); a wrong value turns it into the red message.
    // The character counters are hidden: the length limits stay, the rule says what matters.
    InputDecoration label(String text, String field, String rule) => InputDecoration(labelText: text,
        helperText: rule, helperMaxLines: 3, errorText: _fieldErrors[field], errorMaxLines: 3, counterText: '');
    Widget gap() => const SizedBox(height: 14);
    final digits = [FilteringTextInputFormatter.digitsOnly];
    void changed(String _) => _recheck();
    final nextYear = DateTime.now().year + 1;
    return [
      TextField(controller: _brand, readOnly: !open(v.brand), maxLength: 40, onChanged: changed,
          decoration: label(tr('Marque'), 'brand', tr('Le fabricant, par exemple Toyota.'))),
      gap(),
      TextField(controller: _model, readOnly: !open(v.model), maxLength: 40, onChanged: changed,
          decoration: label(tr('Modèle'), 'model', tr('Par exemple Corolla.'))),
      gap(),
      TextField(controller: _year, readOnly: !open(v.year), keyboardType: TextInputType.number, inputFormatters: digits, maxLength: 4,
          onChanged: changed, decoration: label(tr('Année'), 'year', tr('4 chiffres, entre 1900 et {nextYear}.', {'nextYear': nextYear}))),
      gap(),
      TextField(controller: _color, readOnly: !open(v.color), maxLength: 40, onChanged: changed,
          decoration: label(tr('Couleur'), 'color', tr('Celle que le client verra, par exemple blanc.'))),
      gap(),
      TextField(controller: _plate, readOnly: !open(v.registration), maxLength: 16, textCapitalization: TextCapitalization.characters,
          onChanged: changed, decoration: label(tr('Immatriculation'), 'plate',
              tr('Lettres et chiffres, espaces ou tirets au milieu, 2 à 16 caractères (par exemple CE 123 AB).'))),
      gap(),
      TextField(controller: _total, readOnly: !open(v.authorizedTotalCapacity), keyboardType: TextInputType.number, inputFormatters: digits, maxLength: 2,
          onChanged: changed, decoration: label(tr('Capacité totale autorisée (chauffeur compris)'), 'total',
              tr('Nombre de personnes inscrit sur la carte grise, chauffeur compris : de 2 à 99.'))),
      gap(),
      TextField(controller: _seats, readOnly: !open(v.offeredPassengerSeats), keyboardType: TextInputType.number, inputFormatters: digits, maxLength: 1,
          onChanged: changed, decoration: label(tr('Places passagers proposées (5 au maximum)'), 'seats',
              tr('De 1 à 5, et pas plus que la capacité moins le chauffeur. En ville, une course prend 4 passagers au plus.'))),
      gap(),
      DropdownButtonFormField<String>(
        initialValue: _usageRight,
        isExpanded: true,
        decoration: label(tr('Droit d’utiliser le véhicule'), 'usage',
            tr('Titulaire : la carte grise est à ton nom. Sinon, le titulaire t’autorise à l’utiliser.')),
        items: [
          DropdownMenuItem(value: 'holder', child: Text(tr('Je suis titulaire'))),
          DropdownMenuItem(value: 'authorized_use', child: Text(tr('J’ai un droit d’utilisation'))),
        ],
        onChanged: open(v.usageRight) ? (value) { setState(() => _usageRight = value); _recheck(); } : null,
      ),
      gap(),
      Text(tr('Une déclaration : la capacité et le droit réels sont vérifiés avec les pièces.')),
      if (_fieldErrors.isNotEmpty) Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Semantics(liveRegion: true, child: Text(
            _fieldErrors.length == 1 ? tr('Un champ est à corriger : regarde les messages en rouge.')
                : tr('{count} champs sont à corriger : regarde les messages en rouge.', {'count': _fieldErrors.length}),
            style: TextStyle(color: Theme.of(context).colorScheme.error))),
      ),
    ];
  }

  static String _stateLabel(String state) => switch (state) {
    'draft' => tr('brouillon, non envoyé'),
    'submitted' => tr('envoyé, en attente d’examen'),
    'correction_requested' => tr('correction demandée'),
    'refused' => tr('refusé'),
    'approved' => tr('approuvé'),
    _ => state,
  };

  static String _reviewLabel(RequirementView r) {
    if (!r.established && r.documentId == null) return tr('En cours de confirmation par Ouimoon : facultatif pour l’instant');
    if (r.documentId == null) return tr('À fournir');
    if (r.expired) return tr('Expirée : à fournir de nouveau');
    final state = switch (r.reviewState) {
      'accepted' => tr('Acceptée'),
      'to_correct' => tr('À corriger : dépose une nouvelle pièce'),
      _ => tr('Reçue, en attente d’examen'),
    };
    final until = r.validUntil == null ? '' : tr(' (valable jusqu’au {day})', {'day': dayText(r.validUntil!)});
    return r.established ? '$state$until' : tr('{state}{until} – exigence en cours de confirmation par Ouimoon', {'state': state, 'until': until});
  }

  String? get _documentError {
    final failure = _documents?.failure;
    if (failure == null) return null;
    return switch (failure) {
      PhotoFailure.rejectedFile => tr('Cette image a été refusée : photographie le document en entier, net et lisible (JPEG ou PNG).'),
      PhotoFailure.uncertain => tr('La réponse n’est pas arrivée. Réessaie le même envoi pour connaître son résultat.'),
      _ => _photoErrorFor(failure),
    };
  }

  String? _photoErrorFor(PhotoFailure failure) => switch (failure) {
    PhotoFailure.notApplicable => tr('Cette pièce n’est pas demandée pour ta situation.'),
    PhotoFailure.registrationRequired => tr('Cette pièce se rattache à l’immatriculation : ajoute-la à l’étape 1, ou continue et indique à la dernière étape que tu ne peux pas la fournir.'),
    PhotoFailure.expired => tr('La date de fin de validité est déjà passée : il faut une pièce en cours de validité.'),
    PhotoFailure.selfReferral || PhotoFailure.codeNotRecognized || PhotoFailure.referrerAlreadySet ||
    PhotoFailure.driverNotAllowed || PhotoFailure.notEnoughSeats || PhotoFailure.ownVoyage || PhotoFailure.departed ||
    PhotoFailure.tooManySeats || PhotoFailure.wrongCode || PhotoFailure.notPaid || PhotoFailure.boardingLocked ||
    PhotoFailure.mutualReferral || PhotoFailure.referralWindowClosed || PhotoFailure.tooManyAttempts || PhotoFailure.tooEarly ||
    PhotoFailure.notPayable || PhotoFailure.insufficientCredit || PhotoFailure.creditLimit || PhotoFailure.withdrawalsPaused || PhotoFailure.withdrawalsSoon || PhotoFailure.phoneNotAccount ||
    PhotoFailure.servicePaused || PhotoFailure.notOnSale || PhotoFailure.routeUnavailable || PhotoFailure.unknownPlace ||
    PhotoFailure.outsideServiceArea || PhotoFailure.noRoute || PhotoFailure.distanceOutOfRange || PhotoFailure.tooFar || PhotoFailure.tooFarFromReport =>
      tr('Cette action n’est pas possible maintenant.'),
    PhotoFailure.tooLarge => tr('L’image dépasse 10 Mo. Choisis une image plus légère.'),
    PhotoFailure.unsupported => tr('Format non accepté : seules les images JPEG ou PNG sont possibles.'),
    PhotoFailure.notEditable => tr('Cette pièce ne peut pas être changée maintenant : elle est déjà acceptée et valable, un agent la regarde, ou le dossier est fermé.'),
    PhotoFailure.unavailable => tr('Les pièces sont momentanément indisponibles. Réessaie plus tard.'),
    _ => tr('Cette action n’a pas abouti. Relis l’état des pièces.'),
  };

  /// First piece of the file: the video where the candidate holds his identity card, filmed in the app.
  Widget _videoCard(IdentityVideoFlow video) => AnimatedBuilder(animation: video, builder: (context, _) {
    final theme = Theme.of(context);
    final status = video.status;
    final text = switch (status?.state) {
      null => video.busy ? tr('Lecture…') : tr('L’état de ta vidéo n’a pas pu être lu.'),
      'accepted' => tr('Vérifiée par l’équipe.'),
      'received' => tr('Envoyée. L’équipe va la regarder.'),
      'refused' => tr('À refaire : {reason}', {'reason': status!.reason ?? tr('l’équipe n’a pas pu vérifier ton identité.')}),
      _ => tr('Filme-toi en tenant ta carte nationale d’identité, bien lisible (4 à 20 secondes).'),
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr('Vidéo d’identité'), style: theme.textTheme.titleSmall),
          const SizedBox(height: 2),
          Text(text, style: status?.refused == true ? TextStyle(color: theme.colorScheme.error) : null),
          if (status == null && !video.busy)
            Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: video.refresh, child: Text(tr('Relire')))),
          if (status != null && !status.accepted)
            Align(alignment: Alignment.centerLeft, child: TextButton.icon(
              onPressed: _flow.busy ? null : _openVideo,
              icon: const Icon(Icons.videocam_outlined),
              label: Text(status.state == 'none' ? tr('Faire la vidéo') : status.refused ? tr('Refaire la vidéo') : tr('Voir ou refaire')),
            )),
        ]),
      ),
    );
  });

  List<Widget> _documentSection(DriverApplicationSnapshot current) {
    final documents = _documents;
    if (documents == null) return const [];
    return [
      if (_video != null) _videoCard(_video),
      Text(tr('Seules les pièces de ta situation sont demandées. Une pièce déjà acceptée et encore valide est réutilisée. Il te manque une pièce ? Continue : tu l’indiqueras à la dernière étape.')),
      const SizedBox(height: 8),
      AnimatedBuilder(
        animation: documents,
        builder: (context, _) {
          final requirements = documents.requirements;
          if (requirements == null) {
            return OutlinedButton(onPressed: documents.busy ? null : documents.refresh, child: Text(tr('Relire mes pièces')));
          }
          final editable = current.editable && !_flow.busy;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final r in requirements)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(r.document, style: Theme.of(context).textTheme.titleSmall),
                        Text(r.explanation),
                        const SizedBox(height: 4),
                        Text(documents.busyCode == r.code ? tr('Envoi en cours…') : _reviewLabel(r)),
                        if (documents.failedCode == r.code && _documentError != null) _refused(_documentError!),
                        if (editable && (r.needsUpload || r.reviewState == 'received'))
                          Wrap(spacing: 4, children: [
                            if (documents.hasPending(r.code))
                              TextButton.icon(
                                onPressed: documents.busy ? null : () => documents.retry(r.code),
                                icon: const Icon(Icons.refresh), label: Text(tr('Réessayer')),
                              ),
                            TextButton.icon(
                              onPressed: documents.busy ? null : () => _pickDocument(r.code, camera: true),
                              icon: const Icon(Icons.photo_camera_outlined), label: Text(tr('Photographier')),
                            ),
                            TextButton.icon(
                              onPressed: documents.busy ? null : () => _pickDocument(r.code, camera: false),
                              icon: const Icon(Icons.photo_library_outlined), label: Text(tr('Choisir une image')),
                            ),
                          ]),
                      ],
                    ),
                  ),
                ),
              if (_documentError != null && !requirements.any((r) => r.code == documents.failedCode)) _refused(_documentError!),
            ],
          );
        },
      ),
    ];
  }
}

/// Why a request about the file did not go through; shown on every page that sends one.
String? applicationMessage(ApplicationFailure? failure) => switch (failure) {
  ApplicationFailure.denied => tr('La session est refusée. Les informations locales de connexion ont été effacées.'),
  ApplicationFailure.versionConflict => tr('Le dossier a changé depuis sa lecture. Il a été relu ; vérifie-le avant de modifier.'),
  ApplicationFailure.keyReused => tr('La demande enregistrée ne correspond plus au serveur. Le dossier a été relu.'),
  ApplicationFailure.replayExpired => tr('La reprise de cette demande a expiré. Le dossier a été relu ; vérifie son état.'),
  ApplicationFailure.alreadyOpen => tr('Un dossier est déjà ouvert pour ce compte. Il a été relu.'),
  ApplicationFailure.notFound => tr('Ce dossier n’est pas accessible. L’état actuel a été relu.'),
  ApplicationFailure.unavailable => tr('La candidature est momentanément indisponible. Réessaie plus tard.'),
  ApplicationFailure.uncertain => tr('La réponse est incertaine. Reprends la même demande pour retrouver son résultat.'),
  ApplicationFailure.invalidResponse => tr('La réponse n’a pas pu être vérifiée. Reprends la demande ou relis le dossier.'),
  ApplicationFailure.storage => tr('Le stockage protégé n’a pas accepté la demande. Rien n’a été envoyé.'),
  ApplicationFailure.invalid => tr('Vérifie les informations : années, capacité et places, immatriculation (lettres, chiffres, espace ou tiret).'),
  ApplicationFailure.rejected => tr('Le serveur a refusé ces informations sans les enregistrer. Le dossier a été relu.'),
  ApplicationFailure.incomplete => tr('Le dossier n’a pas pu partir. Relis-le puis appuie de nouveau sur « Envoyer mon dossier ».'),
  ApplicationFailure.notEditable => tr('Le dossier est en cours d’examen ou fermé : il ne peut pas être modifié maintenant.'),
  ApplicationFailure.vehicleEmpty =>
    tr('Tous les champs du véhicule sont vides : rien n’a été envoyé, ton véhicule déjà enregistré est gardé. Remplis-les pour le modifier.'),
  ApplicationFailure.registrationCleared =>
    tr('L’immatriculation déjà enregistrée ne peut pas être effacée, seulement corrigée. Ton véhicule n’a pas été modifié.'),
  null => null,
};

/// Says it at the bottom of the page when [login] has just refused something.
void tellApplicationFailure(BuildContext context, LoginFlow login) {
  final why = applicationMessage(login.applicationFailure);
  if (why == null || !context.mounted) return;
  ScaffoldMessenger.of(context)..hideCurrentSnackBar()..showSnackBar(SnackBar(content: Text(why), duration: const Duration(seconds: 8)));
}
