import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/app_variant.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/preference_store.dart';
import '../application/login_flow.dart';
import '../data/commercial_models.dart';
import '../data/login_client.dart';
import '../data/referral_models.dart';
import '../data/vehicle_photo_models.dart';
import '../../referrals/presentation/referral_advantage.dart';
import '../../referrals/presentation/sponsor_code.dart';
import 'account_fields.dart';
import 'invitation_code.dart';

const _waitingKey = 'ouimoon.welcomeWaits';

/// Somebody just signed in on this device: the question may wait for this account. The server knows whether it does.
Future<void> welcomeWaits(bool waits) => writePreference(_waitingKey, waits ? '1' : '');
Future<bool> doesWelcomeWait() async => await readPreference(_waitingKey) == '1';

/// Founder, 24 December 2026: « pendant la premiere ouverture après la création du compte [...] un onglet qui demande
/// comment ils ont entendu parlé de ouimoon et leur donnes un endroit ou mettre le code de son parrain ». Once, for a new
/// account, and never in the way: « Passer » always works, and without an answer from the server the app opens.
class WelcomeQuestion extends StatefulWidget {
  const WelcomeQuestion({super.key, required this.login, required this.waiting, required this.onDone});
  final LoginFlow login;
  /// Shown while the server says whether the question waits.
  final Widget waiting;
  final VoidCallback onDone;
  @override
  State<WelcomeQuestion> createState() => _WelcomeQuestionState();
}

class _WelcomeQuestionState extends State<WelcomeQuestion> {
  WelcomeGateway get _gateway => widget.login.gateway as WelcomeGateway;
  final _code = TextEditingController();
  bool _ready = false, _busy = false;
  /// Founder, 30 December 2026: how the person knows Ouimoon first, then the code, « directement au début ».
  bool _askCode = false;
  /// The sponsor's code may still be asked for here.
  bool _codeWanted = true;
  /// K117: what a sponsor's code brings; null while that offer is off.
  ReferralAdvantage? _advantage;
  String? _source, _error, _codeError;

  static List<(String, String)> get _sources => [
    if (appVariant == AppVariant.driver) ('COMMERCIAL', tr('Un prospecteur Ouimoon')),
    ('FRIEND', tr('Un proche')),
    ('DRIVER', tr('Un chauffeur Ouimoon')),
    ('FLYER', tr('Un flyer ou une affiche')),
    ('SOCIAL', tr('Les réseaux sociaux')),
    ('SEARCH', tr('Une recherche internet')),
    if (appVariant != AppVariant.driver) ('COMMERCIAL', tr('Un prospecteur Ouimoon')),
    ('OTHER', tr('Autre')),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      // Both questions leave together: nobody waits twice.
      final asked = sponsorCodeAtOpening(widget.login).catchError((Object _) => true);
      final brings = readAdvantage(widget.login);
      final (session, client) = openSession(widget.login);
      final view = await _gateway.welcome(session, client).timeout(const Duration(seconds: 5));
      if (!mounted) return;
      if (!view.ask) return _done();
      final scanned = view.openFor(codeSide) ? await scannedCode() : null;
      // « Je n’ai pas de code » is never asked again, even when this question comes back for want of a network.
      final code = scanned != null || await asked;
      // The link of a sponsor: his code is already in the box, « Enregistrer ce code » stays the person's own choice.
      final sponsor = scanned == null && code ? await sponsorCodeFromLink() : null;
      final advantage = code ? await brings : null;
      if (!mounted) return;
      setState(() {
        _ready = true;
        _advantage = advantage;
        _codeWanted = code;
        if (scanned != null) {
          _code.text = scanned;
          _source = 'COMMERCIAL';
        } else if (sponsor != null) {
          _code.text = sponsor;
          _source = 'FRIEND';
        }
      });
    } on Exception {
      // Asked again at the next opening.
      if (mounted) widget.onDone();
    }
  }

  void _done() {
    unawaited(welcomeWaits(false));
    widget.onDone();
  }

  void _next({required bool skipped}) {
    if (!skipped && _source == null) {
      setState(() => _error = tr('Choisis une réponse, ou touche « Passer ».'));
      return;
    }
    if (!_codeWanted) {
      unawaited(_finish(skipped ? 'SKIPPED' : _source!));
      return;
    }
    setState(() { if (skipped) _source = null; _error = null; _askCode = true; });
  }

  void _back() {
    FocusScope.of(context).unfocus();
    setState(() { _codeError = null; _askCode = false; });
  }

  Future<void> _keep() async {
    if (_busy) return;
    final code = cleanCode(_code.text);
    if (!isInvitationCode(code)) {
      setState(() => _codeError = tr('Un code compte 6 ou 8 caractères (lettres et chiffres, sans 0, O, 1 ni I).'));
      return;
    }
    final commercial = commercialCodePattern.hasMatch(code);
    FocusScope.of(context).unfocus();
    setState(() { _busy = true; _codeError = null; });
    try {
      if (commercial) {
        if (await keepCommercialCode(context, widget.login, code, codeSide, discount: _advantage != null) == null) return;
      } else {
        final (session, client) = openSession(widget.login);
        await (widget.login.gateway as ReferralGateway).attachReferrer(session, client, code);
      }
    } on PhotoProblem catch (problem) {
      if (problem.failure == PhotoFailure.codeNotRecognized) unawaited(forgetUnknown(code));
      if (mounted) setState(() => _codeError = commercial ? commercialCodeError(problem.failure, codeSide) : sponsorError(problem.failure));
      return;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!commercial) forgetSponsorCode();
    if (!commercial && mounted) sponsorKept(context, _advantage);
    await _finish(_source ?? (commercial ? 'COMMERCIAL' : 'FRIEND'));
  }

  /// « Je n’ai pas de code »: never asked again. « Plus tard » says nothing to the server: the first ride asks again.
  Future<void> _without({required bool later}) async {
    if (_busy) return;
    if (!later) {
      forgetSponsorCode();
      unawaited(sponsorAnswered(widget.login, 'NONE'));
    }
    await _finish(_source ?? 'SKIPPED');
  }

  /// The answer leaves by itself: a slow or absent network never keeps anybody here, and the question then comes back at
  /// the next opening.
  Future<void> _finish(String source) async {
    if (!mounted) return;
    try {
      final (session, client) = openSession(widget.login);
      unawaited(_gateway.answerWelcome(session, client, source).then<void>((_) => welcomeWaits(false), onError: (_) {}));
    } on PhotoProblem {
      // Nothing to tell the server without a session.
    }
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return widget.waiting;
    final theme = Theme.of(context);
    return PopScope(canPop: false, onPopInvokedWithResult: (_, _) { if (_askCode && !_busy) _back(); },
        child: Scaffold(body: SafeArea(child: LayoutBuilder(builder: (context, box) => SingleChildScrollView(
      key: ValueKey(_askCode),
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
      child: Align(alignment: Alignment.topCenter, child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 480, minHeight: (box.maxHeight - 56).clamp(0, double.infinity)),
        child: IntrinsicHeight(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _askCode ? _codeStep(theme) : _sourceStep(theme))),
      )),
    )))));
  }

  Widget _title(ThemeData theme, String text) => Semantics(header: true,
      child: Text(text, style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)));

  List<Widget> _sourceStep(ThemeData theme) => [
    _title(theme, tr('Comment as-tu connu Ouimoon ?')),
    const SizedBox(height: 20),
    Wrap(spacing: 8, runSpacing: 8, children: [
      for (final (value, label) in _sources) ChoiceChip(
        key: ValueKey('source-$value'),
        label: Text(label),
        selected: _source == value,
        onSelected: (on) => setState(() { _source = on ? value : null; _error = null; }),
      ),
    ]),
    const Spacer(),
    const SizedBox(height: 24),
    if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Semantics(liveRegion: true,
        child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)))),
    FilledButton(onPressed: () => _next(skipped: false), child: Text(tr('Continuer'))),
    const SizedBox(height: 8),
    TextButton(onPressed: () => _next(skipped: true), child: Text(tr('Passer'))),
  ];

  List<Widget> _codeStep(ThemeData theme) => [
    Align(alignment: AlignmentDirectional.centerStart, child: IconButton(tooltip: tr('Retour'), onPressed: _busy ? null : _back,
        icon: const Icon(Icons.arrow_back))),
    const SizedBox(height: 8),
    // Who comes from a prospector holds no sponsor's code (founder, 1 January 2027).
    _title(theme, appVariant == AppVariant.driver || _source == 'COMMERCIAL' ? tr('On t’a donné un code ?') : tr('Tu as un code de parrainage ?')),
    const SizedBox(height: 12),
    Text(_source == 'COMMERCIAL' ? tr('Mets-le avant ta première course ou ton premier voyage : après, il ne peut plus être ajouté.')
        : tr('Mets-le avant ta première course ou ton premier voyage : après, le code d’un parrain ne peut plus être ajouté.'), style: theme.textTheme.bodyLarge),
    // Nothing is promised to who comes from a prospector: that code brings no reduction.
    if (_advantage case final advantage? when _source != 'COMMERCIAL') ...[const SizedBox(height: 16), AdvantageNote.mine(advantage)],
    const SizedBox(height: 20),
    TextField(
      key: const Key('invitation-code'),
      controller: _code,
      readOnly: _busy,
      maxLength: 12,
      autocorrect: false,
      textCapitalization: TextCapitalization.characters,
      onChanged: (_) { if (_codeError != null) setState(() => _codeError = null); },
      onSubmitted: (_) => _keep(),
      decoration: InputDecoration(labelText: tr('Le code reçu'), counterText: '',
          helperText: _advantage != null && _source != 'COMMERCIAL'
              ? tr('Celui de ton parrain ou d’un prospecteur Ouimoon. Seul celui d’un parrain donne la réduction. Ce choix est définitif.')
              : tr('Celui de ton parrain ou d’un prospecteur Ouimoon. Ce choix est définitif.'), helperMaxLines: 6, errorText: _codeError, errorMaxLines: 4),
    ),
    const Spacer(),
    const SizedBox(height: 24),
    FilledButton(onPressed: _busy ? null : _keep, child: BusyLabel(tr('Enregistrer ce code'), busy: _busy)),
    const SizedBox(height: 8),
    SponsorChoices(busy: _busy, laterNote: tr('On te le redemande à ta première course.'),
        onLater: () => _without(later: true), onNone: () => _without(later: false)),
  ];
}
