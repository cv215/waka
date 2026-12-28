import 'package:flutter/material.dart';

import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/waka_page.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/vehicle_condition_models.dart';
import '../../identity/data/vehicle_photo_models.dart';

/// « État de ma voiture » (founder, 11 December 2026): the approved driver classes his car on three levels; an agent
/// checks it on the car's photos; only the validated level is shown to his clients. Nothing here touches prices or
/// earnings, and nothing is decided on the phone: the page shows what the server answered.
class VehicleConditionPage extends StatefulWidget {
  const VehicleConditionPage({super.key, required this.login});
  final LoginFlow login;
  @override
  State<VehicleConditionPage> createState() => _VehicleConditionPageState();
}

class _VehicleConditionPageState extends State<VehicleConditionPage> {
  VehicleConditionView? _view;
  PhotoFailure? _failure;
  String? _message;
  int? _chosen;
  bool _busy = false;

  VehicleConditionGateway get _gateway => widget.login.gateway as VehicleConditionGateway;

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
      final view = await _gateway.vehicleCondition(session, client);
      if (mounted) setState(() { _view = view; _chosen ??= view.pendingLevel ?? view.validatedLevel; });
    } on PhotoProblem catch (problem) {
      if (mounted) setState(() => _failure = problem.failure);
      if (problem.failure == PhotoFailure.denied) await widget.login.checkAccount();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    final session = widget.login.session, client = widget.login.clientInstance, level = _chosen;
    if (_busy || level == null || !widget.login.confirmedNow || session == null || client == null) return;
    setState(() { _busy = true; _message = null; });
    try {
      final view = await _gateway.declareVehicleCondition(session, client, level);
      if (mounted) {
        setState(() {
          _view = view;
          _message = view.pendingLevel == level ? tr('Envoyé. Un agent de Ouimoon va vérifier ton choix.')
              : view.validatedLevel == level ? tr('C’est déjà le niveau validé de ta voiture.') : null;
        });
      }
    } on PhotoProblem catch (problem) {
      if (mounted) setState(() => _message = _problem(problem.failure));
      if (problem.failure == PhotoFailure.denied) await widget.login.checkAccount();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _problem(PhotoFailure failure) => switch (failure) {
        PhotoFailure.driverNotAllowed => tr('Seul un chauffeur approuvé peut classer sa voiture.'),
        PhotoFailure.tooManyAttempts => tr('Tu as déjà changé 5 fois en 24 h. Réessaie plus tard.'),
        PhotoFailure.denied => tr('La session est refusée. Reconnecte-toi.'),
        PhotoFailure.unavailable => tr('Ce service est momentanément indisponible. Réessaie plus tard.'),
        PhotoFailure.uncertain => tr('La réponse n’est pas arrivée. Actualise.'),
        _ => tr('La réponse n’a pas pu être vérifiée. Actualise.'),
      };

  /// Where the car stands, in one block: validated, waiting, refused or not classed yet.
  Widget _state(ThemeData theme, VehicleConditionView view) {
    final scheme = theme.colorScheme;
    final (String label, String detail) = view.pendingLevel != null
        ? (tr('En vérification : {level}', {'level': vehicleConditionName(view.pendingLevel!)}),
            view.validatedLevel != null
                ? tr('Tes clients voient « {level} » jusqu’à la décision.', {'level': vehicleConditionName(view.validatedLevel!)})
                : tr('Un agent la vérifie sur les photos de ta voiture.'))
        : view.refusedLevel != null
            ? (tr('Non validé : {level}', {'level': vehicleConditionName(view.refusedLevel!)}), vehicleConditionRefusal(view.refusalReasonCode!))
            : view.validatedLevel != null
                ? (tr('Validé : {level}', {'level': vehicleConditionName(view.validatedLevel!)}), tr('C’est ce que voient tes clients pendant la course.'))
                : (tr('Pas encore classée'), tr('Choisis le niveau qui décrit vraiment ta voiture.'));
    // Being read, refused, validated or not classed: seen before the words are read.
    final sign = view.pendingLevel != null ? Icons.hourglass_top_rounded : view.refusedLevel != null ? Icons.cancel
        : view.validatedLevel != null ? Icons.check_circle : Icons.directions_car_outlined;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('État de ma voiture'), style: theme.textTheme.bodySmall?.copyWith(color: scheme.onPrimary.withValues(alpha: 0.75))),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 3), child: Icon(sign, color: scheme.onPrimary, size: 26)),
          const SizedBox(width: 10),
          Expanded(child: Semantics(header: true, child: Text(label,
              style: theme.textTheme.headlineSmall?.copyWith(color: scheme.onPrimary, fontWeight: FontWeight.w700)))),
        ]),
        const SizedBox(height: 6),
        Text(detail, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onPrimary.withValues(alpha: 0.85))),
      ]),
    );
  }

  Widget _level(ThemeData theme, int level, {required bool enabled}) {
    final scheme = theme.colorScheme, selected = _chosen == level;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: selected ? scheme.primaryContainer : scheme.surfaceContainerHighest,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(OuimoonRadius.medium),
              side: BorderSide(color: selected ? scheme.primary : Colors.transparent, width: 2)),
          child: InkWell(
            key: ValueKey('vehicle-condition-$level'),
            borderRadius: BorderRadius.circular(OuimoonRadius.medium),
            onTap: enabled ? () => setState(() { _chosen = level; _message = null; }) : null,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(children: [
                Row(mainAxisSize: MainAxisSize.min, children: [
                  for (var i = 1; i <= 3; i++)
                    Icon(i <= level ? Icons.star_rounded : Icons.star_outline_rounded, size: 20,
                        color: i <= level ? scheme.primary : scheme.outline),
                ]),
                const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(vehicleConditionName(level), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  Text(vehicleConditionCriterion(level), style: theme.textTheme.bodyMedium),
                ])),
                if (selected) Icon(Icons.check_circle, color: scheme.primary),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final view = _view, theme = Theme.of(context);
    final canSend = view != null && !_busy && _chosen != null && view.declarationsLeft > 0
        && _chosen != (view.pendingLevel ?? view.validatedLevel);
    return WakaPage(
      busy: _busy,
      title: tr('État de ma voiture'),
      actions: [IconButton(tooltip: tr('Actualiser'), onPressed: _busy ? null : _load, icon: const Icon(Icons.refresh))],
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (view == null && _failure == null) const WakaLoading(),
        if (_failure != null) Text(_problem(_failure!)),
        if (view != null) ...[
          _state(theme, view),
          const SizedBox(height: 20),
          Text(tr('Comment est ta voiture ?'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(tr('Carrosserie, propreté, pneus et intérieur.'), style: theme.textTheme.bodyMedium),
          const SizedBox(height: 12),
          for (final level in vehicleConditionLevels) _level(theme, level, enabled: !_busy),
          const SizedBox(height: 6),
          FilledButton(onPressed: canSend ? _send : null, child: Text(tr('Envoyer pour vérification'))),
          if (view.declarationsLeft == 0)
            Padding(padding: const EdgeInsets.only(top: 8),
                child: Text(tr('Tu as déjà changé 5 fois en 24 h. Réessaie plus tard.'), style: theme.textTheme.bodySmall))
          // Why the button is grey, unless the answer to the last sending already says it.
          else if (!canSend && !_busy && _message == null)
            Padding(padding: const EdgeInsets.only(top: 8), child: Text(
                _chosen == null ? tr('Choisis d’abord un niveau.')
                    : view.pendingLevel != null ? tr('Ce niveau est déjà en vérification. Choisis-en un autre pour changer.')
                    : tr('C’est déjà le niveau validé de ta voiture. Choisis-en un autre pour changer.'), style: theme.textTheme.bodySmall)),
          const SizedBox(height: 16),
          Text(tr('Un agent de Ouimoon vérifie ton choix sur les photos de ta voiture. Seul le niveau validé est montré à tes clients.'),
              style: theme.textTheme.bodySmall),
          const SizedBox(height: 4),
          Text(tr('Cela ne change rien à ce que tu gagnes.'), style: theme.textTheme.bodySmall),
        ],
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 12),
            child: Semantics(liveRegion: true, child: Text(_message!))),
      ]),
    );
  }
}
