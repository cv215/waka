import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/presentation/ask_before.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/outcome_line.dart';
import '../../../core/presentation/waka_page.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../home/presentation/permission_help.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/return_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../rides/presentation/boarding_code_sheet.dart';
import '../../rides/presentation/city_ride_page.dart' show ReadPosition, devicePosition;
import '../application/object_returns.dart';
import 'return_words.dart';

/// The driver's side of a return, whole: what to do now and the buttons for it. The same on its own page and among his rides.
class DriverReturn extends StatefulWidget {
  const DriverReturn({super.key, required this.login, required this.view, this.readPosition = devicePosition, this.onRoad});
  final LoginFlow login;
  final ReturnView view;
  final ReadPosition readPosition;
  /// Shows the map that guides him; null where it is already under these lines.
  final VoidCallback? onRoad;
  @override
  State<DriverReturn> createState() => _DriverReturnState();
}

class _DriverReturnState extends State<DriverReturn> {
  late final _returns = ObjectReturns.of(widget.login);
  /// The code is still taken: the window that asks it closes by itself after that.
  late final _waiting = ValueNotifier(_view.byCode);
  Timer? _waited;
  bool _busy = false;
  String? _message;
  /// « Je l'ai trouvé » was refused for want of his position: the button that repairs it stands under the message.
  bool _unplaced = false;

  ReturnView get _view => widget.view;

  @override
  void initState() {
    super.initState();
    _follow();
  }

  /// « Mon client est absent » comes by itself once the wait is over.
  void _follow() {
    _waited?.cancel();
    final left = _view.waitUntil?.difference(DateTime.now());
    if (left != null && left > Duration.zero) _waited = Timer(left + const Duration(seconds: 1), () { if (mounted) setState(() {}); });
  }

  @override
  void didUpdateWidget(DriverReturn old) {
    super.didUpdateWidget(old);
    if (old.view.returnId != _view.returnId || old.view.state != _view.state) _message = null;
    _follow();
    final byCode = _view.byCode;
    if (_waiting.value != byCode) WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _waiting.value = byCode; });
  }

  @override
  void dispose() {
    _waited?.cancel();
    _waiting.dispose();
    super.dispose();
  }

  Future<bool> _run(Future<void> Function() action) async {
    if (_busy) return false;
    setState(() { _busy = true; _message = null; _unplaced = false; });
    try {
      await action();
      return true;
    } on PhotoProblem catch (problem) {
      if (problem.code == 'RETURN_CHANGED' || problem.failure == PhotoFailure.notFound) await _returns.read();
      if (mounted) setState(() { _message = returnMessage(problem); _unplaced = problem.code == 'POSITION_NEEDED'; });
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Where he is starts the way back, and its price, unless a ride is under way: the server then counts from its end.
  Future<void> _answer(bool found) => _run(() async => _returns.answer(_view.returnId, found: found, at: found ? await widget.readPosition() : null));

  Future<void> _leave() async {
    if (await _run(() => _returns.drive(_view.returnId, 'leave'))) widget.onRoad?.call();
  }

  Future<void> _giveUp() async {
    final sure = await askBefore(context, title: tr('Tu ne peux pas y aller ?'),
        text: tr('Ton client est remboursé en entier, et tu n’es pas payé. Garde son objet : l’assistance s’en occupe avec vous.'),
        keep: tr('Non, j’y vais'), act: tr('Renoncer'));
    if (sure && mounted) await _run(() => _returns.drive(_view.returnId, 'give_up'));
  }

  Future<void> _absent() async {
    final sure = await askBefore(context, title: tr('Ton client n’est pas là ?'),
        text: tr('L’assistance vérifie, puis décide si ton trajet est payé. Garde l’objet. Si ton client arrive, son code termine encore le retour.'),
        keep: tr('J’attends encore'), act: tr('Il est absent'));
    if (sure && mounted) await _run(() => _returns.drive(_view.returnId, 'client_absent'));
  }

  Future<void> _problem() async {
    final sure = await askBefore(context, title: tr('Un problème avec ce retour ?'),
        text: tr('L’assistance prend la suite et décide. L’argent reste gardé, et le code de ton client termine encore le retour.'),
        keep: tr('Non'), act: tr('Prévenir l’assistance'));
    if (sure && mounted) await _run(() => _returns.drive(_view.returnId, 'problem'));
  }

  Future<void> _code() => askBoardingCode(context, who: null, waiting: _waiting, send: (code) async {
    final id = _view.returnId;
    try {
      await _returns.drive(id, 'hand_over', code);
      return null;
    } on PhotoProblem catch (problem) {
      // The tries left, and the end of them, are the server's to say.
      try { await _returns.readOne(id); } on PhotoProblem { /* the refusal is enough */ }
      final left = _returns.byId(id)?.codeTriesLeft;
      return [returnMessage(problem), if (problem.code == 'WRONG_CODE' && left != null && left <= 3)
        left == 1 ? tr('Encore 1 essai.') : tr('Encore {n} essais.', {'n': left})].join(' ');
    }
  });

  Widget _keep(TextStyle? style) => Text(tr('Si tu as l’objet de ton client, garde-le à l’abri : l’assistance peut t’appeler.'), style: style);

  List<Widget> _paid(ThemeData theme) => [
    Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
      child: OutcomeLine(tr('Tu es payé pour ce trajet : {money}, dès que ton client te donne son code.', {'money': francs(_view.driverXaf ?? 0)}), Outcome.good,
          style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
    ),
    const SizedBox(height: 12),
  ];

  List<Widget> _steps(ThemeData theme) {
    final body = theme.textTheme.bodyLarge;
    Widget main(String text, IconData icon, VoidCallback action, {Key? key}) =>
        FilledButton.icon(key: key, onPressed: _busy ? null : action, icon: Icon(icon), label: Text(text));
    Widget second(String text, IconData icon, VoidCallback? action) => Padding(padding: const EdgeInsets.only(top: 8),
        child: OutlinedButton.icon(onPressed: _busy ? null : action, icon: Icon(icon), label: Text(text)));
    Widget quiet(String text, VoidCallback action) => Align(alignment: Alignment.center, child: TextButton(onPressed: _busy ? null : action, child: Text(text)));
    final object = theObject(_view.object);
    return switch (_view.state) {
      'asked' => [
        Text(tr('Regarde sur les sièges, sous les sièges et dans le coffre.'), style: body),
        const SizedBox(height: 4),
        Text(tr('Si tu le rapportes, ton client paie ton trajet.'), style: body),
        const SizedBox(height: 12),
        main(tr('Je l’ai trouvé'), Icons.check, () => _answer(true), key: const Key('objet-trouve')),
        second(tr('Je ne l’ai pas trouvé'), Icons.close, () => _answer(false)),
      ],
      'found' || 'priced' => [
        Text(tr('Garde {object} à l’abri. Ton client choisit où te retrouver et paie ton trajet : tu es prévenu.', {'object': object}), style: body),
        quiet(tr('Finalement, je ne l’ai pas'), () => _answer(false)),
      ],
      'not_found' => [
        Text(tr('Ton client est prévenu. Si tu le retrouves, dis-le ici.'), style: body),
        second(tr('Je l’ai retrouvé'), Icons.check, () => _answer(true)),
      ],
      'paid' => [
        ..._paid(theme),
        Text(tr('Termine ta course en cours si tu en as une, puis pars tout de suite. Tu ne reçois pas d’autre course avant la remise.'), style: body),
        const SizedBox(height: 12),
        main(tr('Je pars'), Icons.navigation, _leave, key: const Key('retour-je-pars')),
        quiet(tr('Je ne peux pas y aller'), _giveUp),
      ],
      'on_way' => [
        ..._paid(theme),
        if (widget.onRoad case final road?) main(tr('Voir la route'), Icons.navigation, road),
        if (widget.onRoad == null) main(tr('Je suis arrivé'), Icons.place, () => _run(() => _returns.drive(_view.returnId, 'arrive')), key: const Key('retour-arrive'))
        else second(tr('Je suis arrivé'), Icons.place, () => _run(() => _returns.drive(_view.returnId, 'arrive'))),
        quiet(tr('Un problème'), _problem),
      ],
      'arrived' => [
        ..._paid(theme),
        if (_view.waitUntil case final until?) ...[
          Text(DateTime.now().isBefore(until) ? tr('Attends ton client jusqu’à {time}.', {'time': clockTime(until.toLocal())})
              : tr('Ton client n’est pas venu ? L’assistance décide.'), style: body),
          const SizedBox(height: 12),
        ],
        main(tr('Entrer le code du client'), Icons.pin_outlined, _code, key: const Key('retour-code')),
        if (_view.waitUntil case final until? when !DateTime.now().isBefore(until)) second(tr('Mon client est absent'), Icons.person_off_outlined, _absent),
        quiet(tr('Un problème'), _problem),
      ],
      'disputed' => [
        Text(tr('L’assistance étudie ce retour, puis décide. Garde {object} en attendant.', {'object': object}), style: body),
        if (_view.byCode) second(tr('Entrer le code du client'), Icons.pin_outlined, _code),
      ],
      'delivered' => [
        Text(tr('{money} sont dans tes gains.', {'money': francs(_view.driverXaf ?? 0)}), style: body),
        if (!handedOver(_view)) ...[const SizedBox(height: 8), _keep(body)],
      ],
      _ => [_keep(body)],
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      ..._steps(theme),
      if (_message != null) Padding(padding: const EdgeInsets.only(top: 8), child: Semantics(liveRegion: true,
          child: Text(_message!, style: TextStyle(color: theme.colorScheme.error, fontWeight: FontWeight.w600)))),
      if (_message != null && _unplaced) Padding(padding: const EdgeInsets.only(top: 8), child: OutlinedButton.icon(
          onPressed: _busy ? null : () async { if (await openLocationHelp(context, driving: true) && mounted) await _answer(true); },
          icon: const Icon(Icons.my_location), label: Text(tr('Autoriser ma position')))),
      BusyNotice(busy: _busy),
    ]);
  }
}
