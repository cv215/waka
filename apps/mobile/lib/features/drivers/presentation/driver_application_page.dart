import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/presentation/ask_before.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/preference_store.dart';
import '../../../core/presentation/waka_page.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/driver_application_models.dart';
import '../../identity/data/driver_document_models.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/profile_models.dart' show isAcceptableProfileName;
import '../../identity/data/vehicle_photo_models.dart';
import '../../identity/presentation/contact_number_page.dart';
import '../../identity/presentation/identity_camera.dart';
import '../../identity/presentation/identity_video_page.dart';
import '../../identity/presentation/invitation_code.dart';
import '../application/driver_file.dart';
import '../application/driver_file_plan.dart';
import 'decision_reasons.dart';
import 'driver_file_parts.dart';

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

/// Bounded on the phone to keep uploads small; the server keeps 2 000 pixels at most, so more would only cost the driver
/// time and data (K94). It still checks and re-encodes everything.
Future<List<int>?> pickWithDevice({required bool camera}) async {
  final file = await ImagePicker().pickImage(
    source: camera ? ImageSource.camera : ImageSource.gallery,
    maxWidth: 2000,
    maxHeight: 2000,
    imageQuality: 85,
  );
  return file?.readAsBytes();
}

/// Android may close the app while its camera is open, on phones with little memory: the photo taken is still there at
/// the next opening. Null anywhere else, or when there is none.
Future<List<int>?> recoverLostPhoto() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
  try {
    return await (await ImagePicker().retrieveLostData()).file?.readAsBytes();
  } on Exception {
    return null;
  }
}

/// The owner's candidature. K94 (founder, 25 December 2026: « diminue la longueur des document à remplir […] que ca ne
/// donnes pas l'impression d'etre interminable »): a few short steps, one thing per screen, only what is asked before the
/// sending; everything is kept as it goes and the path opens again where the driver stopped. Once sent, where the file
/// stands, the last decision, and what may still be added while the team examines it. No step ever blocks (founder's
/// decision of 4 December 2026): a piece he does not have gets an answer instead, and the team decides. The page grants
/// nothing: no admission, no driver role and no access.
class DriverApplicationPage extends StatefulWidget {
  const DriverApplicationPage({super.key, required this.flow, this.pickPhoto = pickWithDevice,
      this.pickDate = pickValidity, this.initialStep, this.camera = deviceIdentityCamera, this.lostPhoto = recoverLostPhoto});
  final LoginFlow flow;
  /// The front camera of the identity video (founder, 6 December 2026).
  final IdentityCameraFactory camera;
  /// The step shown first (0 vehicle, 1 photos, 2 documents, 3 sending); null: where the driver stopped.
  final int? initialStep;
  final PhotoPicker pickPhoto;
  final ValidityPicker pickDate;
  final Future<List<int>?> Function() lostPhoto;

  @override
  State<DriverApplicationPage> createState() => _DriverApplicationPageState();
}

/// Which piece the camera was opened for, in case the phone closes the app meanwhile.
const _shootingKey = 'waka.dossier-chauffeur.photo';
/// How long the phone's own store may take before the page goes on without it.
const _storePatience = Duration(seconds: 2);

class _DriverApplicationPageState extends State<DriverApplicationPage> with WidgetsBindingObserver {
  LoginFlow get _flow => widget.flow;
  late final DriverFile _file = DriverFile(widget.flow);
  final _brand = TextEditingController(), _model = TextEditingController(), _year = TextEditingController();
  final _color = TextEditingController(), _plate = TextEditingController();
  final _total = TextEditingController(), _seats = TextEditingController();
  late final _controllers = {'brand': _brand, 'model': _model, 'year': _year, 'color': _color, 'registration': _plate,
      'authorizedTotalCapacity': _total, 'offeredPassengerSeats': _seats};
  String? _usageRight;
  int? _shownVersion;
  final _scroll = ScrollController();
  final _commercial = GlobalKey<CommercialCodeCardState>();

  /// The step shown; null: the last screen before the sending, or where the sent file stands.
  FileTask? _task;
  /// The screens behind this one, for the way back.
  final List<FileTask?> _trail = [];
  /// The first screen was chosen; it waits for the whole reading.
  bool _ready = false, _placed = false, _reading = false;
  /// The file was still his to send, the last time it was read.
  bool _open = false;
  bool _submitting = false;
  /// Founder, 26 December 2026: a first sending waits for the number the team can call the driver back on. [_numberMissing]:
  /// read as missing, asked for before the sending. [_numberRefused]: the server said so, and he has not given it yet.
  bool _numberMissing = false, _numberRefused = false;
  /// What a step holds when it is opened after the sending: only what was missing then.
  List<String> _added = const [];
  /// The photos taken on this screen, to be seen; the server alone keeps them.
  final Map<String, Uint8List> _shots = {};
  /// What is wrong or empty in the car's fields, shown after « Continuer » and followed on every change.
  Map<String, String> _fieldErrors = const {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _file.addListener(_place);
    unawaited(_start());
    unawaited(_readNumber());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _file.removeListener(_place);
    _file.dispose();
    for (final c in _controllers.values) {
      c.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  /// What the driver typed is kept as soon as he leaves the app, and a request left without an answer leaves again by
  /// itself when he comes back.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) unawaited(_keepTyped());
    if (state == AppLifecycleState.resumed && (_flow.pendingApplication is VehicleApplicationCommand || _file.holdsCar)) unawaited(_comeBack());
  }

  Future<void> _comeBack() async {
    await _resume();
    // Opened without a network, the page had read nothing yet.
    if (mounted && !_ready && !_reading) await _readFile();
  }

  Future<void> _start() async {
    // Already read by the previous page (simulation of 5 December 2026): shown at once.
    if (_flow.application == null && !_flow.noApplication) await _flow.refreshApplication();
    if (!mounted) return;
    if (_flow.pendingApplication != null) await _resume();
    if (!mounted) return;
    await _readFile();
    if (mounted) await _recover();
  }

  Future<void> _readFile() async {
    _copy();
    if (_flow.application == null) return;
    _reading = true;
    await Future.wait([_file.refresh(), _file.readAnswers().timeout(_storePatience, onTimeout: () {})]);
    _reading = false;
    if (!mounted) return;
    if (_file.holdsCar) {
      _copy();
      unawaited(_resume());
    }
    _ready = true;
    _place();
  }

  Future<void> _reload() async {
    await _flow.refreshApplication();
    if (mounted) await _readFile();
  }

  /// The same request again, never a second one: the server then gives its first answer.
  Future<void> _resume() async {
    if (_flow.pendingApplication != null) {
      await _flow.resumeApplication();
      if (_refusedForNumber) _numberRefused = true;
    }
    await _file.sendHeld();
    if (mounted) setState(_adopt);
  }

  /// The first screen, once the file is known: where the driver stopped, or the step asked for. A file sent back opens on
  /// the reason and the list of what to do again.
  void _place() {
    final file = _file.application, plan = _file.plan;
    if (file != null && mounted) {
      final sent = _open && !file.editable;
      _open = file.editable;
      // Sent: the steps behind are over, the arrow leaves the page.
      if (sent) {
        _trail.clear();
        _turnTo(null);
      }
    }
    if (_placed || !mounted || !_ready || file == null || !file.editable || plan == null) return;
    _placed = true;
    final documents = [for (final t in plan.tasks) if (t == FileTask.identity || t == FileTask.licence || t == FileTask.papers) t];
    final first = switch (widget.initialStep) {
      0 => FileTask.car,
      1 => FileTask.photos,
      2 => documents.where((t) => !_file.settled(t)).firstOrNull ?? documents.firstOrNull,
      null when file.state == 'draft' => _file.next,
      _ => null,
    };
    setState(() {
      _task = first != null && plan.tasks.contains(first) ? first : null;
      _trail.clear();
      // The arrow goes back through the steps already done, as if he had never left.
      if (_task != null && widget.initialStep == null) _trail.addAll(plan.tasks.takeWhile((t) => t != _task));
    });
  }

  /// A photo taken just before the phone closed the app goes to the piece it was taken for.
  Future<void> _recover() async {
    final file = _flow.application;
    if (file == null) return;
    final kept = await readPreference(_shootingKey);
    if (kept == null || kept.isEmpty || !mounted) return;
    unawaited(writePreference(_shootingKey, ''));
    final [id, ...rest] = kept.split('|');
    if (id != file.applicationId || rest.length != 1) return;
    final bytes = await widget.lostPhoto(), code = rest.single;
    // A dated paper needs its date: it is photographed again.
    if (bytes == null || !mounted || FileTask.of(code) == FileTask.papers) return;
    if (file.editable && (_file.plan?.tasks.contains(FileTask.of(code)) ?? false)) _show(FileTask.of(code));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Ta photo a été retrouvée : elle part maintenant.'))));
    await _upload(code, bytes, null);
  }

  // The way through the screens.

  void _show(FileTask? task) {
    if (task == _task) return;
    _trail.add(_task);
    _turnTo(task);
  }

  void _turnTo(FileTask? task) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _task = task;
      _fieldErrors = const {};
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _back() {
    unawaited(_keepTyped());
    _turnTo(_trail.removeLast());
  }

  /// The next thing to do after this step, or the last screen.
  void _onward() {
    final plan = _file.plan, here = _task;
    if (plan == null || here == null) return;
    if (!(_file.application?.editable ?? false)) {
      _trail.clear();
      return _turnTo(null);
    }
    bool toDo(FileTask t) => t != here && !_file.settled(t) && !_file.sendingIn(t);
    final after = plan.tasks.skip(plan.tasks.indexOf(here) + 1).where(toDo).firstOrNull;
    _show(after ?? plan.tasks.where(toDo).firstOrNull);
  }

  /// « Plus tard », or the way out of the first screen.
  Future<void> _leave() async {
    if (_file.sending && !await askBefore(context, title: tr('Une photo est encore en cours d’envoi'),
        text: tr('Si tu quittes maintenant, il faudra peut-être la reprendre. Quelques secondes suffisent.'),
        keep: tr('Attendre'), act: tr('Quitter quand même'))) { return; }
    if (mounted) Navigator.of(context).pop();
  }

  // The car.

  /// The car of the version read, into the fields.
  void _copy() {
    final v = _file.vehicle;
    if (v == null) return;
    _brand.text = v.brand ?? '';
    _model.text = v.model ?? '';
    _year.text = v.year?.toString() ?? '';
    _color.text = v.color ?? '';
    _plate.text = v.registration ?? '';
    _total.text = v.authorizedTotalCapacity?.toString() ?? '';
    _seats.text = v.offeredPassengerSeats?.toString() ?? '';
    _usageRight = v.usageRight;
    _shownVersion = _flow.application?.version;
  }

  /// After a request: what the driver is typing stays, unless the file had changed elsewhere (another phone).
  void _adopt() {
    final now = _flow.application;
    if (now == null || now.version == _shownVersion) return;
    if (_flow.applicationFailure == ApplicationFailure.versionConflict || _shownVersion == null) return _copy();
    _shownVersion = now.version;
  }

  /// Without the invisible characters that a pasted text can bring.
  String? _text(TextEditingController c) {
    final text = c.text.replaceAll(RegExp(r'[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]', unicode: true), '').trim();
    return text.isEmpty ? null : text;
  }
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

  /// Once the file is sent, its seats no longer change, except when the capacity written at last allows fewer: how many
  /// they become then, or null (founder, 26 December 2026: the seats are asked before, the capacity afterwards).
  int? get _lowered {
    final car = _file.vehicle, total = int.tryParse(_total.text.trim());
    final kept = car?.offeredPassengerSeats;
    if ((_file.application?.editable ?? true) || kept == null || car!.authorizedTotalCapacity != null) return null;
    return total != null && total >= 2 && total <= 99 && kept > total - 1 ? total - 1 : null;
  }

  /// What was typed and can be kept: a field left empty or half written keeps what the file already holds.
  VehicleData? _keepable() {
    final stored = _file.vehicle;
    if (stored == null) return null;
    final wrong = _check(), typed = _typed;
    T? pick<T>(String field, T? now, T? before) => now == null || wrong.containsKey(field) ? before : now;
    final kept = VehicleData(
      brand: pick('brand', typed.brand, stored.brand),
      model: pick('model', typed.model, stored.model),
      year: pick('year', typed.year, stored.year),
      color: pick('color', typed.color, stored.color),
      registration: pick('registration', typed.registration, stored.registration),
      authorizedTotalCapacity: pick('authorizedTotalCapacity', typed.authorizedTotalCapacity, stored.authorizedTotalCapacity),
      offeredPassengerSeats: _lowered ?? pick('offeredPassengerSeats', typed.offeredPassengerSeats, stored.offeredPassengerSeats),
      usageRight: typed.usageRight ?? stored.usageRight,
    ).normalized();
    return kept.acceptable ? kept : null;
  }

  /// Kept without a word when the driver leaves the step, the page or the app. Never on a file already sent: there, a
  /// field once filled can no longer be changed, and half a plate must not be kept.
  Future<void> _keepTyped() async {
    if (_task != FileTask.car || !(_file.application?.editable ?? false)) return;
    final kept = _keepable();
    if (kept == null || kept == _file.vehicle?.normalized()) return;
    if (_flow.busy) await _flow.whenIdle();
    if (_flow.pendingApplication is VehicleApplicationCommand) return _file.hold(kept);
    if (_flow.pendingApplication != null || !_flow.canEditVehicle) return;
    await _flow.saveVehicle(kept);
    if (mounted) setState(_adopt);
  }

  /// True when the car is kept: by the server, or on this phone until the network is back.
  Future<bool> _save(VehicleData input) async {
    final vehicle = input.normalized();
    if (_flow.pendingApplication != null) await _flow.resumeApplication();
    if (!mounted) return false;
    // Still no network: what he has just typed waits behind the request already on its way.
    if (_flow.pendingApplication case final VehicleApplicationCommand waiting) {
      await _file.hold(waiting.vehicle == vehicle ? null : vehicle);
      return mounted;
    }
    if (_flow.pendingApplication == null) {
      if (vehicle != _flow.application?.vehicle) {
        await _flow.saveVehicle(vehicle);
        if (!mounted) return false;
      } else {
        await _file.hold(null);
        if (!mounted) return false;
        setState(_adopt);
        return true;
      }
      if (_flow.applicationFailure != ApplicationFailure.storage) await _file.hold(null);
      if (!mounted) return false;
    }
    setState(_adopt);
    final waiting = _flow.pendingApplication;
    return waiting is VehicleApplicationCommand ? waiting.vehicle == vehicle : _flow.applicationFailure == null;
  }

  /// What is wrong in each field typed. Same limits as the server (VehicleFields): a refusal there would only say
  /// « invalid » for the whole form.
  Map<String, String> _check() {
    final errors = <String, String>{};
    final now = DateTime.now().year;
    int? value(TextEditingController c) => int.tryParse(c.text.trim());
    final year = value(_year), total = value(_total), seats = value(_seats);
    if (_year.text.trim().isNotEmpty && (year == null || year < 1900 || year > now + 1)) {
      errors['year'] = tr('L’année s’écrit en 4 chiffres, entre 1900 et {v1} (par exemple 2015).', {'v1': now + 1});
    }
    if (_total.text.trim().isNotEmpty && (total == null || total < 2 || total > 99)) {
      errors['authorizedTotalCapacity'] = tr('Nombre de personnes autorisées, chauffeur compris : entre 2 et 99 (souvent 5 pour une berline).');
    }
    if (seats != null && total != null && !errors.containsKey('authorizedTotalCapacity') && seats > total - 1 && _lowered == null) {
      errors['offeredPassengerSeats'] = tr('Au plus {v1} : la capacité de {total} compte déjà le chauffeur.', {'v1': total - 1, 'total': total});
    }
    for (final (field, c) in [('brand', _brand), ('model', _model), ('color', _color)]) {
      final text = _text(c);
      if (text != null && (!isAcceptableProfileName(text) || text.runes.length > 40)) {
        errors[field] = tr('Écris-le avec des lettres et des chiffres, 40 caractères au plus.');
      }
    }
    final plate = _plate.text.trim().toUpperCase();
    if (plate.isNotEmpty && !RegExp(r'^[A-Z0-9][A-Z0-9 -]{0,14}[A-Z0-9]$').hasMatch(plate)) {
      errors['registration'] = tr('Lettres et chiffres, avec espaces ou tirets au milieu, au moins 2 caractères (par exemple CE 123 AB).');
    }
    return errors;
  }

  bool _empty(String field) => field == 'usageRight' ? _usageRight == null : _controllers[field]!.text.trim().isEmpty;

  void _changed() => setState(() {
    if (_fieldErrors.isEmpty) return;
    // « À remplir » goes as soon as the field holds something; a wrong value keeps its message until it is right.
    _fieldErrors = {
      for (final e in _fieldErrors.entries) if (e.value == tr('À remplir.') && _empty(e.key)) e.key: e.value,
      ..._check(),
    };
  });

  /// The fields this screen asks for.
  List<String> _fieldNames(DriverApplicationSnapshot current) {
    final names = current.state == 'approved' ? current.missing
        : !current.editable ? _added
        : [for (final f in vehicleFieldNames) if (_file.plan?.before.contains(f) ?? false) f];
    // An older file may hold a capacity too small for the seats chosen: it is shown, to be put right.
    final clash = _fieldErrors.containsKey('offeredPassengerSeats') && _total.text.isNotEmpty && current.editable;
    return clash && !names.contains('authorizedTotalCapacity') ? [...names, 'authorizedTotalCapacity'] : names;
  }

  /// « Continuer »: an empty field is shown, with the way to go on without it; a wrong value says how to write it.
  Future<void> _continueCar(DriverApplicationSnapshot current, {bool without = false}) async {
    final empty = [for (final f in _fieldNames(current)) if (_empty(f)) f], wrong = _check();
    setState(() => _fieldErrors = {if (!without) for (final f in empty) f: tr('À remplir.'), ...wrong});
    if (_fieldErrors.isNotEmpty) return;
    final vehicle = _keepable();
    if (vehicle == null) return _tellInvalid();
    if (!vehicle.isEmpty && !await _save(vehicle)) return;
    final missing = _file.vehicle?.missing ?? const [];
    if (without) await _file.answer([for (final f in empty) if (missing.contains(f)) f], 'unable');
    if (mounted) _onward();
  }

  /// Details added once the file is sent or approved: only what is still empty, and nothing already declared changes.
  Future<void> _completeCar(DriverApplicationSnapshot current) async {
    final errors = _check();
    setState(() => _fieldErrors = errors);
    if (errors.isNotEmpty) return;
    final vehicle = _keepable();
    if (vehicle == null) return _tellInvalid();
    if (vehicle == current.vehicle.normalized()) {
      ScaffoldMessenger.of(context)..hideCurrentSnackBar()..showSnackBar(SnackBar(
          content: Text(tr('Rien de nouveau à enregistrer : remplis d’abord un champ vide.'))));
      return;
    }
    if (await _save(vehicle) && mounted && !current.editable && current.state != 'approved') _onward();
  }

  void _tellInvalid() => ScaffoldMessenger.of(context)..hideCurrentSnackBar()..showSnackBar(SnackBar(
      content: Text(applicationMessage(ApplicationFailure.invalid)!)));

  List<Widget> _carFields(List<String> names) {
    final digits = [FilteringTextInputFormatter.digitsOnly];
    InputDecoration label(String field, {String? text, String? rule}) => InputDecoration(labelText: text ?? vehicleFieldLabels[field],
        helperText: rule, helperMaxLines: 3, errorText: _fieldErrors[field], errorMaxLines: 3, counterText: '');
    void changed(String _) => _changed();
    final brand = names.contains('brand') ? SuggestedField(controller: _brand, options: () => carMakes.keys.toList(),
        onChanged: _changed, decoration: label('brand')) : null;
    final model = names.contains('model') ? SuggestedField(controller: _model,
        options: () => carMakes.entries.where((e) => e.key.toLowerCase() == _brand.text.trim().toLowerCase()).firstOrNull?.value ?? const [],
        onChanged: _changed, decoration: label('model')) : null;
    // Side by side where both words stay readable.
    final wide = MediaQuery.sizeOf(context).width >= 340 && MediaQuery.textScalerOf(context).scale(16) <= 19;
    final parts = <Widget>[
      if (brand != null && model != null && wide)
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: brand), const SizedBox(width: 10), Expanded(child: model),
        ])
      else ...[?brand, ?model],
      if (names.contains('color')) ColorChoice(controller: _color, onChanged: _changed, error: _fieldErrors['color']),
      if (names.contains('registration')) TextField(controller: _plate, maxLength: 16, autocorrect: false, enableSuggestions: false,
          textCapitalization: TextCapitalization.characters, onChanged: changed,
          decoration: label('registration', rule: tr('Comme sur la plaque, par exemple CE 123 AB.'))),
      if (names.contains('offeredPassengerSeats'))
        SeatsChoice(controller: _seats, onChanged: _changed, error: _fieldErrors['offeredPassengerSeats']),
      if (names.contains('year')) TextField(controller: _year, keyboardType: TextInputType.number, inputFormatters: digits, maxLength: 4,
          onChanged: changed, decoration: label('year', rule: tr('4 chiffres, par exemple 2015.'))),
      if (names.contains('authorizedTotalCapacity')) TextField(controller: _total, keyboardType: TextInputType.number, inputFormatters: digits,
          maxLength: 2, onChanged: changed, decoration: label('authorizedTotalCapacity', text: tr('Capacité totale autorisée'),
              rule: _lowered == null ? tr('Nombre de personnes inscrit sur la carte grise, chauffeur compris : de 2 à 99.')
                  : tr('Tes places pour les passagers passent de {seats} à {v1} : la capacité compte le chauffeur.',
                      {'seats': _file.vehicle!.offeredPassengerSeats!, 'v1': _lowered!}))),
      if (names.contains('usageRight')) DropdownButtonFormField<String>(
        initialValue: _usageRight,
        isExpanded: true,
        decoration: label('usageRight', rule: tr('Titulaire : la carte grise est à ton nom. Sinon, le titulaire t’autorise à l’utiliser.')),
        items: [
          DropdownMenuItem(value: 'holder', child: Text(tr('Je suis titulaire'))),
          DropdownMenuItem(value: 'authorized_use', child: Text(tr('J’ai un droit d’utilisation'))),
        ],
        onChanged: (value) { _usageRight = value; _changed(); },
      ),
    ];
    return [for (final (i, part) in parts.indexed) ...[if (i > 0) const SizedBox(height: 16), part]];
  }

  // The photos and the papers.

  /// The pieces of this step: those asked before the sending, or, afterwards, those that were missing when it was opened.
  List<String> _pieces(FileTask task) {
    final plan = _file.plan;
    if (plan == null) return const [];
    if (!(_file.application?.editable ?? false)) return _added;
    return switch (task) {
      FileTask.photos => plan.viewsBefore,
      FileTask.papers => [for (final r in plan.papersBefore) r.code],
      FileTask.identity => const ['IDENTITY'],
      FileTask.licence => const ['DRIVING_LICENCE'],
      _ => const [],
    };
  }

  PieceState _state(String code) {
    if (_file.isSending(code)) return PieceState.sending;
    if (_file.failureOf(code) != null) return PieceState.failed;
    final item = _file.plan?.missing.where((i) => i.code == code).firstOrNull;
    return item == null ? PieceState.received : item.toCorrect ? PieceState.toCorrect : PieceState.missing;
  }

  bool _todo(String code) => switch (_state(code)) {
    PieceState.received || PieceState.sending => false,
    _ => true,
  };

  RequirementView? _requirement(String code) => _file.documents?.requirements?.where((r) => r.code == code).firstOrNull;

  /// An accepted paper still valid, or anything on a file already sent, is not replaced.
  bool _mayRedo(String code) => (_file.application?.editable ?? false) && !_file.isSending(code) &&
      !(_requirement(code)?.reviewState == 'accepted' && !_requirement(code)!.needsUpload);

  Future<void> _shoot(String code, {required bool camera}) async {
    final file = _file.application;
    if (file == null) return;
    // Only Android closes an app behind its camera; elsewhere the camera must open at once, on the touch itself.
    final noted = camera && !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    if (noted) await writePreference(_shootingKey, '${file.applicationId}|$code').timeout(_storePatience, onTimeout: () {});
    List<int>? bytes;
    try {
      bytes = await widget.pickPhoto(camera: camera);
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context)..hideCurrentSnackBar()..showSnackBar(SnackBar(content: Text(camera
            ? tr('L’appareil photo ne s’ouvre pas. Autorise-le dans les réglages du téléphone, ou choisis une photo dans la galerie.')
            : tr('La galerie ne s’ouvre pas. Autorise-la dans les réglages du téléphone, ou prends la photo.'))));
      }
    }
    if (noted) unawaited(writePreference(_shootingKey, ''));
    if (bytes == null || !mounted) return;
    DateTime? validUntil;
    // The agent reads the end date of the identity card and the licence himself (K59): no calendar there.
    if (FileTask.of(code) == FileTask.papers) {
      validUntil = await widget.pickDate(context);
      if (!mounted) return;
      // Leaving the calendar is not a yes: the wrong photo may have been chosen.
      if (validUntil == null && !await askBefore(context, title: tr('Envoyer sans date de validité ?'),
          text: tr('Ta pièce porte une date de fin ? Touche « Ne pas envoyer », puis recommence et choisis cette date. Elle n’en porte pas ? Envoie-la ainsi.'),
          keep: tr('Ne pas envoyer'), act: tr('Envoyer sans date'))) { return; }
    }
    if (mounted) await _upload(code, bytes, validUntil);
  }

  Future<void> _upload(String code, List<int> bytes, DateTime? validUntil) {
    setState(() => _shots[code] = Uint8List.fromList(bytes));
    return vehiclePhotoViews.contains(code) ? _file.uploadPhoto(code, bytes) : _file.uploadDocument(code, bytes, validUntil);
  }

  Future<void> _source(String code) => showModalBottomSheet<void>(context: context, showDragHandle: true, isScrollControlled: true,
      builder: (sheet) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.photo_camera_outlined), title: Text(tr('Prendre une photo')),
            onTap: () { Navigator.pop(sheet); unawaited(_shoot(code, camera: true)); }),
        ListTile(leading: const Icon(Icons.photo_library_outlined), title: Text(tr('Choisir dans la galerie')),
            onTap: () { Navigator.pop(sheet); unawaited(_shoot(code, camera: false)); }),
        const SizedBox(height: 8),
      ])));

  /// « Pas maintenant »: for a paper, whether he has it at all; the file can leave either way.
  Future<void> _notNow(FileTask task, List<String> codes) async {
    final paper = task != FileTask.photos && task != FileTask.video;
    final answer = !paper ? 'unable' : await showModalBottomSheet<String>(context: context, showDragHandle: true, isScrollControlled: true,
        builder: (sheet) => SafeArea(child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: FileTitle(tr('Pas de souci'),
              text: tr('Ton dossier peut partir quand même. L’équipe décidera si elle peut attendre cette pièce.'))),
          ListTile(leading: const Icon(Icons.schedule), title: Text(tr('Je l’enverrai plus tard')), onTap: () => Navigator.pop(sheet, 'unable')),
          ListTile(leading: const Icon(Icons.block), title: Text(tr('Je n’en ai pas')), onTap: () => Navigator.pop(sheet, 'absent')),
          const SizedBox(height: 8),
        ]))));
    if (answer == null || !mounted) return;
    await _file.answer(codes, answer);
    if (mounted) _onward();
  }

  Future<void> _openVideo() async {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(
        builder: (_) => IdentityVideoPage(login: _flow, camera: widget.camera, forDriver: true)));
    if (mounted) await _file.video?.refresh();
  }

  static String _hint(String code) => switch (code) {
    'PH01' => tr('L’avant, avec la plaque'),
    'PH02' => tr('L’arrière, avec la plaque'),
    'IDENTITY' => tr('Le côté avec ta photo'),
    'DRIVING_LICENCE' => tr('Le côté avec ta photo'),
    _ => vehiclePhotoLabels[code] ?? code,
  };

  static IconData _icon(String code) => switch (code) {
    'IDENTITY' => Icons.badge_outlined,
    'DRIVING_LICENCE' => Icons.contact_page_outlined,
    'PH05' || 'PH06' => Icons.airline_seat_recline_normal_outlined,
    _ => Icons.directions_car_outlined,
  };

  String? _why(String code) {
    final failure = _file.failureOf(code);
    if (failure != null) return pieceRefusal(failure, document: !vehiclePhotoViews.contains(code));
    final item = _file.plan?.missing.where((i) => i.code == code && i.toCorrect).firstOrNull;
    if (item == null) return null;
    return item.reasonCode == null ? tr('À refaire') : tr('À refaire : {reason}', {'reason': decisionReasonLabel(item.reasonCode!)});
  }

  List<Widget> _pieceBody(FileTask task, List<String> codes) {
    final theme = Theme.of(context);
    if (task == FileTask.papers) {
      return [for (final code in codes) if (_requirement(code) case final r?) Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Card(margin: EdgeInsets.zero, child: Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 8), child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(r.document, style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(switch (_state(code)) {
              PieceState.received => tr('Reçue'),
              PieceState.sending => tr('Envoi en cours…'),
              _ => r.explanation,
            }, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            if (_why(code) case final why?) FieldError(why),
            Wrap(spacing: 4, children: [
              if (_file.hasPending(code) && !_file.isSending(code))
                TextButton.icon(onPressed: () => _file.retry(code), icon: const Icon(Icons.refresh), label: Text(tr('Réessayer'))),
              if (_todo(code) || _mayRedo(code)) ...[
                TextButton.icon(onPressed: () => _shoot(code, camera: true), icon: const Icon(Icons.photo_camera_outlined),
                    label: Text(tr('Photographier'))),
                TextButton.icon(onPressed: () => _shoot(code, camera: false), icon: const Icon(Icons.photo_library_outlined),
                    label: Text(tr('Galerie'))),
              ],
            ]),
          ],
        ))),
      )];
    }
    VoidCallback? touch(String code, void Function() act) => _todo(code) || _mayRedo(code) ? act : null;
    if (codes.length == 1) {
      final code = codes.single;
      return [
        PieceFrame(key: ValueKey('piece-$code'), icon: _icon(code), hint: _hint(code), state: _state(code), shot: _shots[code],
            onTap: touch(code, () => _shoot(code, camera: true))),
        if (_why(code) case final why?) ...[
          const SizedBox(height: 12),
          // The button at the bottom already sends it again; here only when that button does something else.
          FileAlert(why, action: _file.hasPending(code) && !_todo(code) ? tr('Réessayer l’envoi') : null, onAction: () => _file.retry(code)),
        ],
      ];
    }
    return [LayoutBuilder(builder: (context, box) {
      final width = (box.maxWidth - 10) / 2;
      return Wrap(spacing: 10, runSpacing: 10, children: [
        for (final code in codes) SizedBox(width: width, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PieceFrame(key: ValueKey('piece-$code'), small: true, icon: _icon(code), hint: _hint(code), state: _state(code), shot: _shots[code],
              onTap: touch(code, () => _file.hasPending(code) && !_file.isSending(code) ? _file.retry(code) : _source(code))),
          if (_why(code) case final why?) FieldError(why),
        ])),
      ]);
    })];
  }

  // The sending.

  /// In the background: unread, the server says it at the sending.
  Future<void> _readNumber() async {
    final gateway = _flow.gateway, session = _flow.session, client = _flow.clientInstance;
    if (gateway is! ContactNumberGateway || session == null || client == null) return;
    try {
      _numberMissing = (await (gateway as ContactNumberGateway).contactNumber(session, client)).number == null;
    } on PhotoProblem {
      // An older server never asks for it.
    }
  }

  Future<bool> _giveNumber() async {
    if (_flow.gateway is! ContactNumberGateway || await askContactNumber(context, _flow) == null) return false;
    if (mounted) setState(() => _numberMissing = _numberRefused = false);
    return mounted;
  }

  bool get _refusedForNumber => _flow.applicationFailure == ApplicationFailure.contactNumberRequired;

  /// Sends the file. The number is asked for once per press: before, when it is known to be missing, or on the server's
  /// refusal, and the file then leaves by itself. The server alone decides whether it can do without.
  Future<void> _sendFile(Map<String, String> declarations) async {
    // Refused already: sent again only with the number.
    if (_numberRefused && !await _giveNumber()) return;
    final asked = _numberMissing && _flow.application?.state == 'draft';
    if (asked) await _giveNumber();
    if (!mounted) return;
    await _flow.submitApplication(declarations: declarations);
    if (!mounted || !_refusedForNumber) return;
    if (!asked && await _giveNumber()) await _flow.submitApplication(declarations: declarations);
    if (mounted && _refusedForNumber) setState(() => _numberRefused = true);
  }

  /// The same request again; refused for the number, it becomes a new sending once the number is given.
  Future<void> _resendFile() async {
    await _resume();
    if (mounted) await _file.refresh();
    if (mounted && _numberRefused) await _submit();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      // A commercial's code typed and not yet kept: afterwards it would be too late (founder, 24 December 2026).
      if (await _commercial.currentState?.keepTyped() == false || !mounted) return;
      await _file.imagesSettled();
      if (!mounted) return;
      if (_flow.pendingApplication != null || _file.holdsCar) await _resume();
      if (!mounted || _file.holdsCar || _flow.pendingApplication != null || !_flow.canEditVehicle) return;
      final plan = _file.plan;
      // An image that did not go through is told on this screen, on its own line.
      if (plan == null || _file.next != null) return;
      await _sendFile({for (final i in plan.asked) i.code: ?_file.answerOf(i.code)});
      if (!mounted) return;
      _adopt();
      // The founder changed what is asked meanwhile: the new list shows at once.
      if (_flow.applicationFailure == ApplicationFailure.incomplete || !(_flow.application?.editable ?? true)) await _file.refresh();
    } finally {
      // Sent: no code can follow any more from this phone.
      if (_flow.application != null && _flow.application!.state != 'draft') forgetScannedCode();
      if (mounted) setState(() => _submitting = false);
    }
  }

  /// One line of the last screen: what the step holds, or what is missing and what he answered.
  Widget _row(FileTask task, {bool open = true}) {
    final plan = _file.plan!, vehicle = _file.vehicle!;
    final asked = plan.askedIn(task), wrong = asked.any((i) => i.toCorrect || _file.failureOf(i.code) != null);
    final sending = _file.sendingIn(task), done = plan.done(task);
    final answers = {for (final i in asked) _file.answerOf(i.code)};
    final String text;
    if (plan.unread(task)) {
      text = tr('Pas encore lu');
    } else if (sending) {
      text = tr('Envoi en cours…');
    } else if (wrong) {
      final first = asked.firstWhere((i) => i.toCorrect || _file.failureOf(i.code) != null);
      text = _why(first.code) ?? (first.reasonCode == null ? tr('À refaire')
          : tr('À refaire : {reason}', {'reason': decisionReasonLabel(first.reasonCode!)}));
    } else if (task == FileTask.car && (done || !vehicle.isEmpty)) {
      final seats = vehicle.offeredPassengerSeats;
      final known = [
        [vehicle.brand, vehicle.model].nonNulls.join(' '),
        vehicle.color ?? '',
        vehicle.registration ?? '',
        if (seats != null) seats == 1 ? tr('1 place') : tr('{v1} places', {'v1': seats}),
      ].where((s) => s.isNotEmpty).join(' · ');
      text = done ? known : '$known\n${tr('Il manque : {v1}', {'v1': asked.map((i) => i.label.toLowerCase()).join(', ')})}';
    } else if (done) {
      text = tr('Reçu');
    } else if (answers.length == 1 && answers.single == 'absent') {
      text = tr('Tu as dit que tu n’en as pas');
    } else if (!answers.contains(null)) {
      text = tr('Tu l’enverras plus tard');
    } else {
      text = tr('À faire');
    }
    return FileRow(key: ValueKey('etape-${task.name}'), title: task.title, text: text, done: done, wrong: wrong, busy: sending,
        onTap: open && !_submitting ? () => _show(task) : null);
  }

  // The screens.

  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: _file, builder: (context, _) {
    final current = _file.application;
    final (body, bar) = _screen(current);
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    // Said beside the button that repairs it, on the last screen, until the number is given.
    final failure = _numberRefused && _task == null ? applicationMessage(ApplicationFailure.contactNumberRequired)
        : _refusedForNumber ? null : applicationMessage(_flow.applicationFailure);
    // A request kept on this phone is not a failure: the driver goes on.
    final waiting = _flow.pendingApplication is VehicleApplicationCommand && !_flow.busy;
    final notice = waiting ? null : failure;
    final onStep = current != null && current.editable && _task != null;
    return PopScope(
      canPop: _trail.isEmpty && !_file.sending,
      onPopInvokedWithResult: (left, _) {
        if (left) {
          unawaited(_keepTyped());
        } else if (_trail.isNotEmpty) {
          _back();
        } else {
          unawaited(_leave());
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(current == null ? tr('Candidature chauffeur')
              : tr('Chauffeur {v1}', {'v1': current.requestedCategory == 'taxi' ? tr('taxi') : tr('particulier')})),
          actions: [
            if (onStep) TextButton(onPressed: _leave, child: Text(tr('Plus tard'))),
            const SizedBox(width: 8),
          ],
          bottom: _flow.busy || _submitting
              ? const PreferredSize(preferredSize: Size.fromHeight(3), child: LinearProgressIndicator(minHeight: 3)) : null,
        ),
        body: SafeArea(child: Align(alignment: Alignment.topCenter, child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: SingleChildScrollView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                BusyNotice(busy: _flow.busy, bar: false),
                ...body,
              ]),
            )),
            if (bar.isNotEmpty || notice != null || waiting) Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                if (notice != null) Padding(padding: const EdgeInsets.only(bottom: 10),
                    child: Semantics(liveRegion: true, child: Text(notice, style: TextStyle(color: Theme.of(context).colorScheme.error)))),
                if (waiting && !typing) Padding(padding: const EdgeInsets.only(bottom: 10), child: Semantics(liveRegion: true, child: Text(
                    tr('Pas de réseau : ta voiture est gardée sur ce téléphone et partira toute seule. Continue.'),
                    style: Theme.of(context).textTheme.bodyMedium))),
                // While he types, only the main button stays above the keyboard.
                ...typing ? bar.take(1) : bar,
              ]),
            ),
          ]),
        ))),
      ),
    );
  });

  /// What the screen shows, and the buttons kept at the bottom, the main one first.
  (List<Widget>, List<Widget>) _screen(DriverApplicationSnapshot? current) {
    final busy = _flow.busy || _submitting;
    if (!_flow.confirmedNow) return ([Text(tr('Ta connexion doit d’abord être confirmée sur la page de connexion.'))], const []);
    if (current == null) {
      if (_flow.pendingApplication != null) {
        return ([Text(tr('Ta dernière demande n’a pas reçu de réponse. Reprends-la pour continuer.'))],
            [FilledButton(onPressed: busy ? null : () async { await _resume(); if (mounted) await _reload(); }, child: Text(tr('Reprendre ma demande')))]);
      }
      if (!_flow.noApplication) {
        return ([if (_flow.busy) const WakaLoading()],
            [OutlinedButton(onPressed: busy ? null : _reload, child: Text(tr('Relire mon dossier')))]);
      }
      Future<void> start(String category) async {
        await _flow.startApplication(category);
        if (mounted) await _readFile();
      }
      return ([FileTitle(tr('Quel chauffeur es-tu ?'), text: tr('Aucun dossier ouvert. Choisis la catégorie demandée :'))], [
        FilledButton(onPressed: busy || !_flow.canStartApplication ? null : () => start('taxi'), child: Text(tr('Commencer un dossier taxi'))),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: busy || !_flow.canStartApplication ? null : () => start('private'),
            child: Text(tr('Commencer un dossier particulier'))),
      ]);
    }
    if (current.editable && !_placed) {
      return _reading || busy ? (const [WakaLoading()], const [])
          : (const [], [OutlinedButton(onPressed: _reload, child: Text(tr('Relire mon dossier')))]);
    }
    final task = _task;
    if (task != null && (current.editable || current.state == 'submitted')) return _step(current, task, busy);
    return current.editable ? _summary(current, busy) : _status(current, busy);
  }

  /// The photos or the papers could not be read: said where they are asked, with the button that reads them again.
  List<Widget> _unread() => (_file.plan?.known ?? true) || !_file.read ||
          (_file.photos?.busy ?? false) || (_file.documents?.busy ?? false) || (_file.video?.busy ?? false) ? const [] : [
    FileAlert(tr('L’état des photos ou des pièces n’a pas pu être lu.')),
    const SizedBox(height: 16),
  ];

  (List<Widget>, List<Widget>) _step(DriverApplicationSnapshot current, FileTask task, bool busy) {
    final plan = _file.plan;
    final before = current.editable;
    final codes = _pieces(task);
    final several = codes.length > 1;
    final head = <Widget>[
      if (before && current.state == 'draft' && plan != null) ...[
        FileProgress(count: plan.tasks.length, step: plan.tasks.indexOf(task)),
        const SizedBox(height: 18),
      ],
      ..._unread(),
      FileTitle(task == FileTask.photos && several ? tr('Photos de ta voiture') : task.title, text: switch (task) {
        FileTask.car => before ? tr('Ce que tes clients verront.') : tr('Remplis ce que tu sais. Ce qui est enregistré ne change plus.'),
        FileTask.photos => several ? tr('Touche une photo pour la prendre ou la choisir.')
            : tr('La voiture en entier, de jour. La plaque doit se lire.'),
        FileTask.identity => tr('En entier et bien lisible. Un passeport convient aussi.'),
        FileTask.licence => tr('En entier et bien lisible.'),
        FileTask.papers => tr('Seuls ceux de ta situation sont demandés.'),
        FileTask.video => tr('Filme-toi en tenant ta carte nationale d’identité, bien lisible (4 à 20 secondes).'),
      }),
      const SizedBox(height: 18),
    ];
    if (task == FileTask.car) {
      final names = _fieldNames(current);
      final empties = _fieldErrors.values.any((e) => e == tr('À remplir.'));
      return ([...head, ..._carFields(names)], before ? [
        FilledButton(onPressed: busy ? null : () => _continueCar(current), child: Text(tr('Continuer'))),
        if (empties) TextButton(onPressed: busy ? null : () => _continueCar(current, without: true),
            child: Text(tr('Continuer sans tout remplir'), textAlign: TextAlign.center)),
      ] : [FilledButton(onPressed: busy ? null : () => _completeCar(current), child: Text(tr('Enregistrer')))]);
    }
    final next = FilledButton(onPressed: _onward, child: Text(before ? tr('Continuer') : tr('Terminé')));
    if (plan?.unread(task) ?? true) {
      return (head, [OutlinedButton(onPressed: busy ? null : _file.refresh, child: Text(tr('Relire mon dossier')))]);
    }
    if (task == FileTask.video) {
      final video = _file.video, status = video?.status;
      final given = status?.provided ?? false;
      return ([
        ...head,
        if (status?.refused ?? false) FileAlert(tr('À refaire : {reason}', {'reason': status!.reason ?? tr('l’équipe n’a pas pu vérifier ton identité.')}))
        else if (given) FileRow(title: task.title, text: status!.accepted ? tr('Vérifiée par l’équipe.') : tr('Envoyée. L’équipe va la regarder.'), done: true),
      ], given ? [next] : [
        FilledButton(onPressed: busy ? null : _openVideo, child: Text(status?.refused ?? false ? tr('Refaire la vidéo') : tr('Faire la vidéo'))),
        if (before) TextButton(onPressed: () => _notNow(task, [for (final i in plan!.askedIn(task)) i.code]), child: Text(tr('Pas maintenant'))),
      ]);
    }
    final left = [for (final c in codes) if (_todo(c)) c];
    final body = [...head, ..._pieceBody(task, codes)];
    if (left.isEmpty) {
      final only = several ? null : codes.firstOrNull;
      return (body, [next, if (only != null && _mayRedo(only))
        TextButton(onPressed: () => _source(only), child: Text(tr('Reprendre la photo')))]);
    }
    final code = left.first;
    final retry = !several && _file.hasPending(code);
    return (body, [
      // Several papers: each has its own buttons, « the next one » would not say which.
      if (task != FileTask.papers || !several) FilledButton.icon(
        onPressed: retry ? () => _file.retry(code) : () => _shoot(code, camera: true),
        icon: Icon(retry ? Icons.refresh : Icons.photo_camera_outlined),
        label: Text(retry ? tr('Réessayer l’envoi') : several ? tr('Photo suivante') : tr('Prendre la photo')),
      ),
      if (!several) TextButton(onPressed: () => _shoot(code, camera: false), child: Text(tr('Choisir dans la galerie'))),
      if (before && left.any((c) => _file.answerOf(c) == null))
        TextButton(onPressed: () => _notNow(task, [for (final c in left) if (_file.answerOf(c) == null) c]), child: Text(tr('Pas maintenant')))
      else
        TextButton(onPressed: _onward, child: Text(before ? tr('Continuer') : tr('Plus tard'))),
    ]);
  }

  (List<Widget>, List<Widget>) _summary(DriverApplicationSnapshot current, bool busy) {
    final plan = _file.plan;
    final reread = OutlinedButton(onPressed: busy ? null : _file.refresh, child: Text(tr('Relire mon dossier')));
    if (plan == null) return (_unread(), [reread]);
    final theme = Theme.of(context);
    final next = _file.next, left = _file.left;
    final back = current.state == 'correction_requested';
    final reason = back && (_file.documents?.decisions?.isNotEmpty ?? false) ? correctionSummary(_file.documents!.decisions!.last) : null;
    final resend = _flow.pendingApplication is SubmitApplicationCommand;
    return ([
      if (!back) ...[FileProgress(count: plan.tasks.length), const SizedBox(height: 18)],
      ..._unread(),
      if (back) ...[
        FileTitle(tr('Une correction est demandée')),
        const SizedBox(height: 12),
        FileAlert(tr('Un agent demande une correction : {reason}', {'reason': reason ?? tr('voir les pièces')})),
      ] else if (next == null)
        FileTitle(tr('Tout est prêt'), text: tr('Un dernier coup d’œil, puis envoie ton dossier.'))
      else
        FileTitle(tr('Presque fini'), text: left == 1 ? tr('Il reste une étape.') : tr('Il reste {v1} étapes.', {'v1': left})),
      const SizedBox(height: 10),
      for (final task in plan.tasks) _row(task),
      // Before the last sentence: on a small phone its title must show, the code is lost once the file has left.
      if (_flow.gateway is WelcomeGateway) Padding(padding: const EdgeInsets.only(top: 16),
          child: CommercialCodeCard(key: _commercial, login: _flow)),
      if (plan.later.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 16), child: Text(
          tr('Les autres photos et papiers se donnent après l’envoi, quand tu veux.'),
          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant))),
    ], [
      if (resend) FilledButton(onPressed: busy ? null : _resendFile, child: Text(tr('Réessayer l’envoi')))
      else if (!plan.known) reread
      else if (next != null) FilledButton(onPressed: busy ? null : () => _show(next),
          child: Text(back ? tr('Commencer la correction') : tr('Ajouter ce qui manque')))
      else FilledButton(onPressed: busy ? null : _submit,
          child: Text(_submitting && _file.sending ? tr('Tes photos partent…')
              : _numberRefused ? tr('Donner mon numéro et envoyer') : tr('Envoyer mon dossier'))),
    ]);
  }

  /// Once sent: where the file stands, the last decision, and what may still be added while the team examines it.
  (List<Widget>, List<Widget>) _status(DriverApplicationSnapshot current, bool busy) {
    final theme = Theme.of(context);
    final decisions = _file.documents?.decisions ?? const <DecisionView>[];
    final missing = current.state == 'submitted' ? _file.plan?.missing ?? const <FileItem>[] : const <FileItem>[];
    final completing = current.state == 'approved' && current.missing.isNotEmpty;
    return ([
      if (current.state == 'submitted') Align(alignment: Alignment.centerLeft, child: Padding(padding: const EdgeInsets.only(top: 8, bottom: 12),
          child: Icon(Icons.check_circle, size: 48, color: successColor(theme.colorScheme)))),
      FileTitle(switch (current.state) {
        'submitted' => tr('Dossier envoyé'),
        'approved' => tr('Dossier approuvé'),
        'refused' => tr('Dossier refusé'),
        'replaced' => tr('Dossier remplacé'),
        _ => current.state,
      }, text: switch (current.state) {
        'submitted' => tr('Merci, ton dossier est bien envoyé. L’équipe Ouimoon va l’étudier et te recontactera.'),
        'approved' => tr('Tu peux passer en mode chauffeur. L’accès dépend aussi de la validité de tes pièces et, pour un particulier, de l’abonnement.'),
        'refused' => tr('Ton dossier n’a pas été accepté. Tu peux en commencer un nouveau dans Compte, « Devenir chauffeur ».'),
        'replaced' => tr('Un dossier plus récent a pris sa place.'),
        _ => tr('Ce dossier est fermé. Compte, « Devenir chauffeur », montre la suite.'),
      }),
      if (decisions.isNotEmpty && current.state != 'submitted') ...[
        const SizedBox(height: 16),
        LastDecision(decisions.last),
      ],
      if (missing.isNotEmpty) ...[
        const SizedBox(height: 28),
        Semantics(header: true, child: Text(tr('Prends de l’avance'), style: theme.textTheme.titleLarge)),
        const SizedBox(height: 4),
        Text(tr('Quand tu veux : l’équipe regarde ce que tu ajoutes avec ton dossier.'),
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 6),
        for (final task in FileTask.values)
          if ([for (final i in missing) if (i.task == task) i] case final items when items.isNotEmpty)
            FileRow(key: ValueKey('suite-${task.name}'), done: false,
                title: task == FileTask.car ? tr('Détails de la voiture') : task == FileTask.photos && items.length > 1 ? tr('Photos de ta voiture') : task.title,
                text: items.length == 1 ? items.single.label : task == FileTask.photos ? tr('{v1} photos', {'v1': items.length})
                    : task == FileTask.papers ? tr('{v1} papiers', {'v1': items.length}) : items.map((i) => i.label).join(', '),
                onTap: busy ? null : () { _added = [for (final i in items) i.code]; _show(task); }),
      ],
      if (completing) ...[
        const SizedBox(height: 24),
        Text(tr('Complète ta voiture'), style: theme.textTheme.titleLarge),
        const SizedBox(height: 6),
        Text(current.missing.contains('offeredPassengerSeats')
            ? tr('Sans ton nombre de places, aucune demande ne peut t’arriver. Remplis ce qui manque ; ce qui est déjà enregistré ne change plus.')
            : tr('Remplis ce qui manque ; ce qui est déjà enregistré ne change plus.')),
        const SizedBox(height: 16),
        ..._carFields(current.missing),
      ],
    ], [
      if (completing) FilledButton(key: const Key('complete-vehicle'), onPressed: busy ? null : () => _completeCar(current),
          child: Text(tr('Enregistrer ma voiture')))
      else if (current.state == 'submitted') OutlinedButton(onPressed: () => Navigator.of(context).maybePop(), child: Text(tr('Fermer'))),
    ]);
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
  ApplicationFailure.unavailable => tr('Le dossier chauffeur est momentanément indisponible. Réessaie plus tard.'),
  ApplicationFailure.uncertain => tr('La réponse est incertaine. Reprends la même demande pour retrouver son résultat.'),
  ApplicationFailure.invalidResponse => tr('La réponse n’a pas pu être vérifiée. Reprends la demande ou relis le dossier.'),
  ApplicationFailure.storage => tr('Le stockage protégé n’a pas accepté la demande. Rien n’a été envoyé.'),
  ApplicationFailure.invalid => tr('Vérifie les informations : années, capacité et places, immatriculation (lettres, chiffres, espace ou tiret).'),
  ApplicationFailure.rejected => tr('Le serveur a refusé ces informations sans les enregistrer. Le dossier a été relu.'),
  ApplicationFailure.incomplete => tr('Le dossier n’a pas pu partir. Relis-le puis appuie de nouveau sur « Envoyer mon dossier ».'),
  ApplicationFailure.contactNumberRequired => tr('Il manque ton numéro : l’équipe en a besoin pour te joindre au sujet de ton dossier. Rien n’est perdu.'),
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
