import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../../core/presentation/driving_tab.dart';
import '../../../core/presentation/ouimoon_photo.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../../core/presentation/language_choice.dart';
import '../../home/data/connection_zone.dart' show LocationAccess, locationAccess;
import '../../identity/application/login_flow.dart';
import '../../identity/data/driver_access_models.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/payment_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../identity/presentation/identity_video_page.dart';
import '../../payments/presentation/wallet_page.dart';
import '../../voyages/presentation/voyages_page.dart';
import '../application/driver_file.dart';
import '../application/driver_file_plan.dart';
import 'driver_access_page.dart';
import 'driver_application_page.dart';
import 'driver_hub_page.dart' show canDriveCityRides;
import 'subscription_words.dart';

/// Whether the phone lets Ouimoon read its position (null: unknown). With [ask], the question is put to the person.
typedef PositionPermission = Future<bool?> Function({bool ask});

Future<bool?> devicePositionAllowed({bool ask = false}) async {
  if (kIsWeb) return await locationAccess(ask: ask) == LocationAccess.granted;
  try {
    var permission = await Geolocator.checkPermission();
    if (ask && permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
    if (ask && permission == LocationPermission.deniedForever) await Geolocator.openAppSettings();
    return permission == LocationPermission.always || permission == LocationPermission.whileInUse;
  } on Object {
    return null;
  }
}

/// « Guide du chauffeur » (founder, 7 December 2026: « un guide complet jusqu’à la réservation » inside Ouimoon
/// Chauffeur). Every figure comes from the adopted rules (R04, R06, R11, R13 to R15) and the screens' own words; a rule
/// change updates this page in the same change.
///
/// With the signed-in [login] (founder, 9 December 2026: « mettre les étapes déjà validées par le chauffeur et une barre
/// de progression », « qu'il puisse aussi faire les actions directement »): the steps the server already counts as done
/// are ticked, a bar says how far the driver is, the next step is open with its button, and every step that has a
/// screen opens it. The guide decides nothing: it reads the file, the photos, the documents, the video and the access
/// the server gives, and what a driver may do stays decided by the server. Without [login] it is the plain text.
class DriverGuidePage extends StatefulWidget {
  const DriverGuidePage({super.key, this.login, this.category, this.position = devicePositionAllowed, this.openApplication});
  final LoginFlow? login;
  /// The guide shown first, 'taxi' or 'private'; by default the driver's own, else the taxi guide.
  final String? category;
  final PositionPermission position;
  /// Opens the guided file at a step (0 vehicle, 1 photos, 2 documents, 3 sending); tests replace it.
  final void Function(BuildContext context, int step)? openApplication;

  @override
  State<DriverGuidePage> createState() => _DriverGuidePageState();
}

enum _State { done, next, todo, missing, unknown }

class _DriverGuidePageState extends State<DriverGuidePage> {
  LoginFlow? get _login => widget.login;
  DriverAccessView? _access;
  bool? _position;
  WithdrawalFees _fees = withdrawalPrice;
  bool _loaded = false;
  /// The guide the driver picked at the top, if he did.
  String? _chosen;

  /// The driver's own category: the file being prepared, else the profile in service.
  String? get _own => _login?.application?.requestedCategory ?? _access?.category;
  String get _shown => _chosen ?? widget.category ?? _own ?? 'taxi';
  /// The progress is shown on the driver's own guide (or on both while he has no file yet).
  bool get _tracking => _login != null && (_own == null || _own == _shown);
  /// The file as the path reads it (K94): the guide ticks what is asked before the sending, nothing else.
  late final DriverFile? _file = _login == null ? null : DriverFile(_login!);

  @override
  void initState() {
    super.initState();
    if (_login != null) WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _load(); });
  }

  @override
  void dispose() {
    _file?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final login = _login;
    if (login == null) return;
    await login.refreshApplication();
    final gateway = login.gateway, session = login.session, client = login.clientInstance;
    if (gateway is PaymentGateway && session != null && client != null) {
      // Beside the rest: without this answer the guide keeps the fees it knew.
      unawaited((gateway as PaymentGateway).withdrawalFees(session, client).then((fees) {
        if (mounted) setState(() => _fees = fees);
      }, onError: (Object _) {}));
    }
    if (gateway is DriverAccessGateway && session != null && client != null) {
      try {
        final access = await (gateway as DriverAccessGateway).driverAccess(session, client);
        if (mounted) setState(() => _access = access);
      } on PhotoProblem {
        // Unread, the access counts as not approved: nothing is ticked that the server did not say.
      }
    }
    if (mounted && login.application != null) await _file?.refresh();
    if (mounted) setState(() => _loaded = true);
    // The position comes last and never holds the page: a phone that does not answer leaves it unknown. It only
    // counts once the file is approved, so it is read only then.
    if (!_approved) return;
    final position = await widget.position();
    if (mounted) setState(() => _position = position);
  }

  void _open(Widget page) => Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => page)).then((_) {
    if (mounted) _load();
  });

  void _openFile(int step) {
    if (widget.openApplication != null) {
      widget.openApplication!(context, step);
      return;
    }
    _open(DriverApplicationPage(flow: _login!, initialStep: step));
  }

  Future<void> _start(String category) async {
    await _login!.startApplication(category);
    if (!mounted) return;
    if (_login!.applicationFailure != null) return tellApplicationFailure(context, _login!);
    if (_login!.application != null) _openFile(0);
  }

  Future<void> _askPosition() async {
    final allowed = await widget.position(ask: true);
    if (!mounted) return;
    setState(() => _position = allowed);
    if (allowed == false) {
      ScaffoldMessenger.of(context)..hideCurrentSnackBar()..showSnackBar(SnackBar(duration: const Duration(seconds: 8),
          content: Text(tr('Position toujours refusée. Ouvre l’onglet Conduire : la marche à suivre pour ton téléphone y est écrite.'))));
    }
  }

  /// The profile in service, as on « Mon profil chauffeur ».
  bool get _approved {
    final access = _access;
    return access != null && access.category != null && {'active', 'provisional', 'new_reservations_blocked',
        'subscription_required'}.contains(access.access);
  }

  bool get _canDrive => canDriveCityRides(_access);

  /// The steps the bar counts: the file, then the position. Driving, trips and money are explained, not ticked.
  static const _tracked = [GuideStepId.account, GuideStepId.file, GuideStepId.vehicle, GuideStepId.photos,
    GuideStepId.documents, GuideStepId.video, GuideStepId.send, GuideStepId.position];

  /// true done, false not done, null unknown (not read).
  bool? _done(GuideStepId id) {
    final file = _login?.application;
    final approved = _approved;
    switch (id) {
      case GuideStepId.account:
        return true;
      case GuideStepId.file:
        return file != null || approved;
      case GuideStepId.position:
        return approved ? _position : false;
      default:
        break;
    }
    if (approved) return true;
    if (file == null) return false;
    switch (id) {
      case GuideStepId.vehicle:
        return _given(id);
      case GuideStepId.photos:
        return _file?.photos?.views == null ? null : _given(id);
      case GuideStepId.documents:
        return _file?.documents?.requirements == null ? null : _given(id);
      case GuideStepId.video:
        return _file?.video?.status?.provided;
      case GuideStepId.send:
        return file.state == 'submitted' || file.state == 'approved';
      default:
        return null;
    }
  }

  static Set<FileTask> _parts(GuideStepId id) => switch (id) {
    GuideStepId.vehicle => {FileTask.car},
    GuideStepId.photos => {FileTask.photos},
    GuideStepId.documents => {FileTask.identity, FileTask.licence, FileTask.papers},
    GuideStepId.video => {FileTask.video},
    _ => const {},
  };

  /// Asked before the sending: all given. Asked only afterwards: nothing is missing any more.
  bool? _given(GuideStepId id) {
    final plan = _file?.plan, parts = _parts(id);
    if (plan == null) return null;
    final items = plan.tasks.any(parts.contains) ? plan.asked : plan.missing;
    return !items.any((i) => parts.contains(i.task));
  }

  /// Nothing of this step is asked before the sending.
  bool _after(GuideStepId id) => _parts(id).isNotEmpty && !(_file?.plan?.tasks.any(_parts(id).contains) ?? true);

  /// The first tracked step still to do, if the driver can do it now (not while an agent examines the file).
  GuideStepId? get _next {
    final file = _login?.application;
    final examined = !_approved && file != null && !file.editable;
    for (final id in _tracked) {
      if (_done(id) == true) continue;
      if (examined && id != GuideStepId.position) continue;
      if (_after(id)) continue;
      if (id == GuideStepId.position && !_canDrive) return null;
      return id;
    }
    return null;
  }

  _State _state(GuideStepId id) {
    if (!_tracked.contains(id)) return _State.todo;
    final done = _done(id);
    if (done == true) return _State.done;
    if (id == _next) return _State.next;
    final file = _login?.application;
    if (done == false && file != null && !file.editable && !_approved && id != GuideStepId.position) return _State.missing;
    return done == null ? _State.unknown : _State.todo;
  }

  String? _detail(GuideStepId id, _State state) {
    if (!_approved && (_file?.plan?.later.any((i) => _parts(id).contains(i.task)) ?? false) && (state == _State.done || _after(id))) {
      return state == _State.done ? tr('Fait. Le reste se donne après l’envoi.') : tr('Après l’envoi, quand tu veux');
    }
    if (id == GuideStepId.send) {
      final file = _login?.application;
      if (_approved) return tr('Dossier approuvé');
      if (file?.state == 'submitted') return tr('En cours d’examen');
      if (file?.state == 'correction_requested') return tr('Correction demandée');
    }
    return switch (state) {
      _State.done => tr('Fait'),
      _State.next => tr('À faire maintenant'),
      _State.missing => tr('Indiqué comme manquant à l’envoi'),
      _ => null,
    };
  }

  /// The button that does the step here, or a short line saying when it opens; null when there is nothing to do.
  Widget? _action(GuideStepId id) {
    final login = _login;
    if (login == null) return null;
    final gateway = login.gateway;
    final file = login.application;
    final approved = _approved;
    final done = _tracked.contains(id) && _done(id) == true;
    Widget button(String label, VoidCallback? onPressed, {bool main = true}) => main
        ? FilledButton(onPressed: login.busy ? null : onPressed, child: Text(label))
        : OutlinedButton(onPressed: login.busy ? null : onPressed, child: Text(label));
    Widget later() => Text(tr('Disponible une fois ton dossier approuvé.'),
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant));
    final editable = file != null && file.editable && !approved;
    switch (id) {
      case GuideStepId.file:
        // A request without an answer is taken up again: the button never stays grey for good.
        if (login.pendingApplication != null && file == null) {
          return button(tr('Reprendre ma demande'), () async { await login.resumeApplication(); if (mounted) await _load(); });
        }
        if (file != null || approved || !login.noApplication) return null;
        return button(_shown == 'private' ? tr('Ouvrir mon dossier particulier') : tr('Ouvrir mon dossier taxi'),
            login.canStartApplication ? () => _start(_shown) : null);
      case GuideStepId.vehicle:
        return editable && !done ? button(tr('Décrire mon véhicule'), () => _openFile(0)) : null;
      case GuideStepId.photos:
        return editable && !done ? button(tr('Prendre les photos'), () => _openFile(1)) : null;
      case GuideStepId.documents:
        return editable && !done ? button(tr('Ajouter mes pièces'), () => _openFile(2)) : null;
      case GuideStepId.video:
        return editable && !done && gateway is IdentityVideoGateway
            ? button(tr('Faire ma vidéo'), () => _open(IdentityVideoPage(login: login, forDriver: true))) : null;
      case GuideStepId.send:
        if (!editable) return null;
        return button(file.state == 'correction_requested' ? tr('Corriger mon dossier') : tr('Envoyer mon dossier'),
            () => _openFile(3));
      case GuideStepId.position:
        if (!approved) return later();
        if (!_canDrive || done) return null;
        return button(tr('Autoriser la position'), _askPosition);
      case GuideStepId.online:
        if (!approved) return later();
        return _canDrive && gateway is DriverRideGateway && showDrivingTab != null
            ? button(tr('Conduire'), () => openDrivingTab(context)) : null;
      case GuideStepId.publishVoyage:
        if (!approved) return later();
        return gateway is VoyageGateway ? button(tr('Ouvrir mes voyages'), () => _open(VoyagesPage(login: login))) : null;
      case GuideStepId.earnings:
      case GuideStepId.withdraw:
        if (!approved) return later();
        return gateway is PaymentGateway
            ? button(tr('Ouvrir Mon argent'), () => _open(WalletPage(login: login)), main: id == GuideStepId.withdraw) : null;
      case GuideStepId.privateAccess:
        if (!approved || _access?.category != 'private') return null;
        return button(tr('Mon accès chauffeur'), () => _open(DriverAccessPage(login: login)));
      default:
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final login = _login;
    if (login == null) return _page(context, null);
    return AnimatedBuilder(
      animation: _file!,
      builder: (context, _) => _page(context, login),
    );
  }

  Widget _page(BuildContext context, LoginFlow? login) {
    final theme = Theme.of(context);
    final tracking = login != null && _tracking;
    final next = tracking ? _next : null;
    final guide = driverGuideFor(_shown, _fees);
    var number = 0;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Guide du chauffeur'))),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 32), children: [
              _choice(theme),
              const SizedBox(height: 12),
              if (!tracking) ...[
                OuimoonPhoto('chauffeur.webp', height: 150, alignment: Alignment(0, -0.2),
                    caption: tr('De l’inscription à ta première course')),
                const SizedBox(height: 16),
                Text(tr('Toutes les étapes, dans l’ordre. Touche une étape pour la lire.'), style: theme.textTheme.bodyLarge),
              ] else
                _progress(theme, login, next, guide),
              for (final chapter in guide) ...[
                const SizedBox(height: 24),
                Semantics(header: true, child: Text(chapter.title, style: theme.textTheme.titleLarge)),
                const SizedBox(height: 8),
                for (final step in chapter.steps)
                  _StepTile(
                    key: ValueKey('$_shown-${step.id.name}-${tracking && _loaded}-${step.id == next}'),
                    number: ++number,
                    step: step,
                    state: tracking ? _state(step.id) : null,
                    detail: tracking ? _detail(step.id, _state(step.id)) : null,
                    action: tracking ? _action(step.id) : null,
                  ),
              ],
              const SizedBox(height: 24),
              Text(tr('Ouimoon roule dans toutes les villes du Cameroun. Les voyages relient les villes entre elles.'),
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ]),
          ),
        ),
      ),
    );
  }

  /// « Ta progression »: how many steps are done, a bar of one part per step, and the next step with its button.
  /// The two guides, taxi and private driver: the driver's own is chosen for him; the other stays readable.
  Widget _choice(ThemeData theme) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: SizedBox(width: double.infinity, child: SegmentedButton<String>(
      showSelectedIcon: false,
      segments: [
        ButtonSegment(value: 'taxi', icon: const Icon(Icons.local_taxi_outlined), label: Text(tr('Taxi'))),
        ButtonSegment(value: 'private', icon: const Icon(Icons.directions_car_outlined), label: Text(tr('Particulier'))),
      ],
      selected: {_shown},
      onSelectionChanged: (choice) => setState(() => _chosen = choice.first),
    )),
  );

  Widget _progress(ThemeData theme, LoginFlow login, GuideStepId? next, List<GuideChapter> guide) {
    final scheme = theme.colorScheme;
    final done = _tracked.where((id) => _done(id) == true).length;
    final total = _tracked.length;
    final count = done <= 1 ? tr('{v1} étape faite sur {v2}', {'v1': done, 'v2': total})
        : tr('{v1} étapes faites sur {v2}', {'v1': done, 'v2': total});
    final file = login.application;
    final examined = !_approved && file != null && !file.editable;
    final failed = _loaded && file == null && !login.noApplication && !login.busy && !_approved;
    final nextStep = next == null ? null : guide.expand((c) => c.steps).firstWhere((s) => s.id == next);
    final action = next == null ? null : _action(next);
    final String message;
    var add = false;
    if (failed) {
      message = tr('Ta progression n’a pas pu être lue. Vérifie ta connexion puis réessaie.');
    } else if (nextStep != null) {
      message = tr('Prochaine étape : {v1}', {'v1': nextStep.title});
    } else if (examined) {
      message = tr('Ton dossier est en cours d’examen. Tu seras prévenu de la décision.');
      add = file.state == 'submitted' && _loaded && (_file?.plan?.missing.isNotEmpty ?? false);
    } else if (_approved && done == total) {
      message = tr('Tout est prêt : tu peux passer en ligne.');
    } else {
      message = tr('Ton dossier est approuvé.');
    }
    final allDone = _approved && done == total;
    final drive = allDone ? _action(GuideStepId.online) : null;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(OuimoonRadius.medium),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(header: true, child: Text(tr('Ta progression'), style: theme.textTheme.titleMedium)),
        const SizedBox(height: 4),
        Text(count, style: theme.textTheme.bodyMedium),
        const SizedBox(height: 10),
        Semantics(
          label: count,
          child: ExcludeSemantics(child: Row(children: [
            for (var i = 0; i < total; i++) ...[
              if (i > 0) const SizedBox(width: 4),
              Expanded(child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                height: 6,
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(3),
                    color: _done(_tracked[i]) == true ? scheme.primary : scheme.outlineVariant),
              )),
            ],
          ])),
        ),
        if (!_loaded) ...[
          const SizedBox(height: 12),
          const LinearProgressIndicator(minHeight: 2),
        ] else ...[
          const SizedBox(height: 14),
          Semantics(liveRegion: true, child: Text(message, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600))),
          if (failed) ...[
            const SizedBox(height: 10),
            OutlinedButton(onPressed: login.busy ? null : _load, child: Text(tr('Réessayer'))),
          ] else if (action != null) ...[
            const SizedBox(height: 10),
            action,
          ] else if (add) ...[
            const SizedBox(height: 10),
            OutlinedButton(onPressed: login.busy ? null : () => _openFile(3), child: Text(tr('Ajouter les autres pièces'))),
          ] else if (allDone && drive != null) ...[
            const SizedBox(height: 10),
            drive,
          ],
        ],
      ]),
    );
  }
}

class _StepTile extends StatelessWidget {
  const _StepTile({super.key, required this.number, required this.step, this.state, this.detail, this.action});
  final int number;
  final GuideStep step;
  /// Null for the plain guide (not signed in): numbers only.
  final _State? state;
  final String? detail;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final done = state == _State.done, next = state == _State.next;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OuimoonRadius.medium),
          side: BorderSide(color: next ? scheme.primary : scheme.outlineVariant, width: next ? 2 : 1)),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: next,
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        leading: Semantics(
          label: done ? tr('Étape {v1}, faite', {'v1': number}) : tr('Étape {v1}', {'v1': number}),
          child: ExcludeSemantics(child: CircleAvatar(
            radius: 16,
            backgroundColor: done || next || state == null ? scheme.primary : scheme.surface,
            foregroundColor: done || next || state == null ? scheme.onPrimary : scheme.onSurface,
            child: done
                ? const Icon(Icons.check, size: 18)
                : Container(
                    alignment: Alignment.center,
                    decoration: state == null || next ? null
                        : BoxDecoration(shape: BoxShape.circle, border: Border.all(color: scheme.outline)),
                    child: Text('$number', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                  ),
          )),
        ),
        title: Row(children: [
          ExcludeSemantics(child: Icon(step.icon, size: 22, color: scheme.onSurfaceVariant)),
          const SizedBox(width: 10),
          Expanded(child: Text(step.title, style: theme.textTheme.titleMedium)),
        ]),
        subtitle: detail == null ? null : Padding(
          padding: const EdgeInsets.only(left: 32, top: 2),
          child: Text(detail!, style: theme.textTheme.bodySmall?.copyWith(
              color: next ? scheme.onSurface : scheme.onSurfaceVariant, fontWeight: next ? FontWeight.w600 : null)),
        ),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line in step.lines)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(
                  padding: const EdgeInsets.only(top: 9, right: 10),
                  child: ExcludeSemantics(child: Container(width: 5, height: 5,
                      decoration: BoxDecoration(color: scheme.onSurface, shape: BoxShape.circle))),
                ),
                Expanded(child: Text(line, style: theme.textTheme.bodyLarge)),
              ]),
            ),
          if (action != null) Padding(padding: const EdgeInsets.only(top: 14), child: action!),
        ],
      ),
    );
  }
}

/// Which step it is, so that the signed-in guide knows what to tick and which screen to open.
enum GuideStepId {
  account, file, vehicle, photos, documents, video, send,
  tour, position, online,
  accept, pickup, board, finish,
  publishVoyage, boardVoyage,
  earnings, withdraw, privateAccess,
}

class GuideChapter {
  const GuideChapter(this.title, this.steps);
  final String title;
  final List<GuideStep> steps;
}

class GuideStep {
  const GuideStep(this.id, this.icon, this.title, this.lines);
  final GuideStepId id;
  final IconData icon;
  final String title;
  final List<String> lines;
}

/// The taxi guide (default) or the private driver's guide (founder, 9 December 2026: « un guide pour les chauffeurs
/// particuliers et un guide pour les chauffeurs de taxi », short, every important step kept, with the first steps in
/// the app). Kept apart so that a test can read each one whole.
List<GuideChapter> get driverGuide => driverGuideFor('taxi');

/// The fee follows the payment provider (K108): the guide says the one in force.
String _withdrawalFeeLine(Map<String, ({int perMille, int fixed})> fees) {
  final mtn = fees['cm.mtn']!, orange = fees['cm.orange']!;
  const example = 10000;
  if (mtn == orange) {
    return tr('Frais sur les gains : {rate} % + {fixed} F, par MTN comme par Orange, affichés avant que tu confirmes. Exemple : retirer {total} F coûte {fee} F.',
        {'rate': feeRate(mtn.perMille), 'fixed': mtn.fixed, 'total': example, 'fee': example - withdrawalReceived('earnings', 'cm.mtn', example, {'earnings': fees})});
  }
  return tr('Frais sur les gains : {rate} % + {fixed} F par MTN, {rateOrange} % + {fixedOrange} F par Orange, affichés avant que tu confirmes.',
      {'rate': feeRate(mtn.perMille), 'fixed': mtn.fixed, 'rateOrange': feeRate(orange.perMille), 'fixedOrange': orange.fixed});
}

List<GuideChapter> driverGuideFor(String category, [WithdrawalFees fees = withdrawalPrice]) {
  final taxi = category != 'private';
  return <GuideChapter>[
    GuideChapter(tr('Ton inscription'), [
      GuideStep(GuideStepId.account, Icons.person_add_alt_1_outlined, tr('Crée ton compte'), [
        tr('Touche « Créer un compte » : ton adresse e-mail et un mot de passe d’au moins 10 caractères, ou ton compte Google.'),
        tr('Avec ton adresse e-mail, ton compte s’ouvre tout de suite, sans code. Le même compte sert aussi pour commander dans Ouimoon.'),
      ]),
      if (taxi)
        GuideStep(GuideStepId.file, Icons.local_taxi_outlined, tr('Ouvre ton dossier taxi'), [
          tr('Taxi : aucun abonnement, ni pour les courses ni pour les voyages.'),
          tr('Peu de choses avant l’envoi : ta voiture, une photo, ta carte d’identité et ton permis. Tu peux t’arrêter et reprendre plus tard.'),
        ])
      else
        GuideStep(GuideStepId.file, Icons.directions_car_outlined, tr('Ouvre ton dossier particulier'), [
          privateDriverGuideLine,
          tr('Peu de choses avant l’envoi : ta voiture, une photo, ta carte d’identité et ton permis. Tu peux t’arrêter et reprendre plus tard.'),
        ]),
      GuideStep(GuideStepId.vehicle, Icons.directions_car_outlined, tr('Décris ton véhicule'), [
        tr('Marque, modèle, couleur et plaque.'),
        tr('Le nombre de places pour les clients, sans compter la tienne : 5 au maximum.'),
        tr('En ville, le partagé prend 3 passagers au plus. Un VIP prend un groupe de 4 au plus : 3 derrière, 1 devant. Une cinquième place, si ta voiture en a une, sert aux voyages.'),
      ]),
      GuideStep(GuideStepId.photos, Icons.photo_camera_outlined, tr('Photographie ta voiture'), [
        tr('Une seule photo pour envoyer ton dossier : l’avant, en entier, avec la plaque lisible, de préférence en plein jour.'),
        tr('Après l’envoi : l’arrière, les deux côtés, l’intérieur avant et l’intérieur arrière.'),
      ]),
      GuideStep(GuideStepId.documents, Icons.folder_outlined, tr('Ajoute tes pièces'), [
        tr('Avant l’envoi : ta carte nationale d’identité ou ton passeport, et ton permis de conduire.'),
        taxi ? tr('Après l’envoi : carte grise, assurance, visite technique, licence de transport de première catégorie et carte bleue du taxi.')
            : tr('Après l’envoi : carte grise et attestation d’assurance en cours de validité.'),
        tr('Si le véhicule n’est pas à ton nom : l’autorisation écrite et signée du propriétaire.'),
        tr('Une pièce déjà acceptée et encore valable est reprise : tu n’as pas à la renvoyer.'),
      ]),
      GuideStep(GuideStepId.video, Icons.videocam_outlined, tr('Fais ta vidéo d’identité'), [
        tr('Entre 4 et 20 secondes : ton visage dans le cadre du haut, le recto de ta carte d’identité dans le cadre du bas, dans un endroit bien éclairé.'),
        tr('Le son n’est pas enregistré. La vidéo est gardée chiffrée et effacée 30 jours après la décision.'),
      ]),
      GuideStep(GuideStepId.send, Icons.send_outlined, tr('Envoie ton dossier'), [
        tr('Touche « Envoyer mon dossier ». Une photo ou une pièce manque ? Touche « Pas maintenant » : ton dossier part quand même.'),
        tr('Ce que tu as envoyé suffit pour l’examen. Ajoute le reste quand tu veux depuis ton dossier.'),
        tr('Un agent l’examine. S’il demande une correction, le motif s’affiche : corrige, puis renvoie.'),
      ]),
    ]),
    GuideChapter(tr('Prise en main'), [
      GuideStep(GuideStepId.tour, Icons.touch_app_outlined, tr('Découvre l’application'), [
        tr('Quatre onglets : Conduire pour les courses en ville, Voyages pour les trajets entre villes, Activité pour ton historique, Compte pour ton argent et tes réglages.'),
        tr('Ce guide reste dans Compte, « Guide du chauffeur ».'),
      ]),
      GuideStep(GuideStepId.position, Icons.my_location_outlined, tr('Autorise ta position'), [
        tr('Obligatoire pour conduire : elle sert à te proposer les clients proches et à les guider jusqu’à toi.'),
        tr('Si la localisation du téléphone est éteinte, touche « Activer la localisation ».'),
      ]),
      GuideStep(GuideStepId.online, Icons.power_settings_new, tr('Passe en ligne'), [
        tr('Dans Conduire, touche le gros bouton « Passer en ligne ». Pour t’arrêter : « Passer hors ligne ».'),
        tr('« Où vas-tu ? » est facultatif. Avec une direction, tu reçois seulement des clients en partagé, proches de toi, qui vont dans ton sens.'),
        tr('Sans direction, tu fais une course à la fois, en partagé ou en VIP (la voiture entière pour un seul client).'),
        tr('Hors ligne, « Me prévenir des courses près de moi » t’avertit quand un client cherche près de l’endroit où tu t’es arrêté.'),
      ]),
    ]),
    GuideChapter(tr('Ta course, étape par étape'), [
      GuideStep(GuideStepId.accept, Icons.notifications_active_outlined, tr('Accepte une course'), [
        tr('Une alerte montre le mode (partagé ou VIP), les places, ta part, le temps jusqu’au client et le détour.'),
        tr('Tu as 30 secondes : « Accepter » ou glisse vers la droite ; « Refuser » ou glisse vers la gauche.'),
        tr('Une silhouette blanche bordée d’orange sur la carte : un client proche, hors de ton chemin. Tu peux le prendre si tu le veux.'),
      ]),
      GuideStep(GuideStepId.pickup, Icons.navigation_outlined, tr('Va chercher le client'), [
        tr('Le client a 3 minutes pour payer. Pars quand s’affiche « Course payée : rends-toi au point de départ ».'),
        tr('« Démarrer le trajet » te guide sur la carte Ouimoon. Tu vois le prénom du client, et « Identité vérifiée » si l’équipe l’a vérifiée.'),
        tr('Sur place, touche « Je suis arrivé au départ ».'),
      ]),
      GuideStep(GuideStepId.board, Icons.pin_outlined, tr('Fais monter le client'), [
        tr('Scanne le QR code affiché sur son téléphone, ou saisis son code à 6 chiffres : sans le bon code, la course ne commence pas.'),
        tr('Après 5 minutes d’attente au point de départ, tu peux déclarer « Client absent ». Le client est remboursé.'),
      ]),
      GuideStep(GuideStepId.finish, Icons.flag_outlined, tr('Termine la course'), [
        tr('À l’arrivée, touche « Terminer la course » au moment où ton client descend : ta part est versée dès que ton client confirme son arrivée.'),
        tr('Il ne répond pas ? Ta part arrive 10 minutes après si son téléphone est au point d’arrivée, 1 h après au plus sinon. Si son téléphone est loin de l’arrivée, l’assistance décide.'),
        tr('Un souci pendant la course : touche « Signaler un problème ».'),
      ]),
    ]),
    GuideChapter(tr('Voyages entre villes'), [
      GuideStep(GuideStepId.publishVoyage, Icons.route_outlined, tr('Publie un voyage'), [
        tr('Dans Voyages, touche « Publier un voyage » : départ, escales s’il y en a, arrivée, et l’heure du départ. Ouimoon calcule l’heure d’arrivée à chaque arrêt.'),
        tr('Un prix par place pour chaque trajet entre tes arrêts, de 1 à 10 000 F. Sans abonnement : Ouimoon garde 10 % du prix.'),
      ]),
      GuideStep(GuideStepId.boardVoyage, Icons.how_to_reg_outlined, tr('Embarque tes passagers'), [
        tr('Scanne le QR code de chaque passager, ou saisis son code à 6 chiffres : tu reçois 30 % de ta part tout de suite, le reste quand il est arrivé.'),
        tr('Au départ, touche « Démarrer le voyage ». Sinon, 1 h après l’heure prévue, un passager peut annuler et tout récupérer, et tu ne peux pas déclarer un absent.'),
        tr('Un passager absent se déclare 10 min après l’heure prévue à son arrêt, si ta voiture l’y a attendu : voyage démarré, Ouimoon ouvert, position allumée. 30 % du prix sont retenus, dont la moitié pour toi. Il peut contester pendant 48 h.'),
        tr('Si un passager annule moins de 12 h avant le départ, 15 % sont retenus (30 % à moins de 3 h), dont la moitié pour toi. Si tu annules, chacun est remboursé en entier.'),
      ]),
    ]),
    GuideChapter(taxi ? tr('Ton argent') : tr('Ton argent et ton accès'), [
      GuideStep(GuideStepId.earnings, Icons.payments_outlined, tr('Ce que tu gagnes'), [
        tr('Le client paie par MTN Mobile Money, Orange Money ou son crédit Ouimoon. Jamais d’espèces.'),
        tr('Demander des espèces à un client est interdit : un signalement vaut un avertissement, puis la suspension de ton compte.'),
        tr('Ta part est affichée avant que tu acceptes. Par exemple : pour une place à 580 F, ta part est de 493 F ; pour un VIP à 900 F, elle est de 765 F.'),
        tr('Taxi et particulier ont les mêmes prix et la même commission.'),
      ]),
      GuideStep(GuideStepId.withdraw, Icons.account_balance_wallet_outlined, tr('Retire ton argent'), [
        tr('Dans « Mon argent », touche « Retirer vers mon numéro » : jusqu’à 200 000 F par retrait, frais compris, vers ton numéro de retrait (Compte, « Moyens de connexion »). Le minimum y est affiché.'),
        _withdrawalFeeLine(fees['earnings']!),
      ]),
      if (!taxi)
        GuideStep(GuideStepId.privateAccess, Icons.event_available_outlined, tr('Ton accès de particulier'), [
          tr('Après l’approbation, un accès provisoire te permet de faire ta première course.'),
          ...privateDriverGuide,
        ]),
    ]),
  ];
}
