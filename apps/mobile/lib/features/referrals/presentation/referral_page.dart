import 'dart:async';

import 'package:flutter/material.dart';
import '../../../core/presentation/ouimoon_photo.dart';
import '../../../core/presentation/waka_theme.dart';
import 'package:flutter/services.dart';

import '../../../core/presentation/waka_page.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/referral_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../../core/presentation/language_choice.dart';
import '../../identity/data/examiner_client.dart' show refusedSession;
import 'referral_advantage.dart';
import 'sponsor_code.dart';

export 'referral_advantage.dart' show sponsorLink;

/// Digits grouped by three with a narrow no-break space, as in « 1 250 ».
String _grouped(int number) {
  final digits = '$number', out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write('\u202f');
    out.write(digits[i]);
  }
  return out.toString();
}

/// The bonuses received (R05/R03), in one line: totals only, never who was referred nor where they rode. Nothing before
/// the first bonus: the rule under the code already says how one is earned.
String? referralBonusText(ReferralView view) {
  if (view.bonusesXaf <= 0 || view.bonusCount <= 0) return null;
  final rides = view.bonusCount == 1 ? tr('une course') : tr('{count} courses', {'count': _grouped(view.bonusCount)});
  return tr('Tu as reçu {v1}\u00a0F de bonus sur {rides}.', {'v1': _grouped(view.bonusesXaf), 'rides': rides});
}

/// « dans 3 h 20 », « dans 3 h », « dans 45 min »: the time left before [at], rounded up to the minute (never
/// « 0 min »); null once [at] has passed.
String? payoutCountdownText(DateTime at, DateTime now) {
  final left = at.difference(now).inMicroseconds;
  if (left <= 0) return null;
  final minutes = (left + Duration.microsecondsPerMinute - 1) ~/ Duration.microsecondsPerMinute;
  final hours = minutes ~/ 60, rest = minutes % 60;
  if (hours == 0) return tr('dans {rest}\u202fmin', {'rest': rest});
  return rest == 0 ? tr('dans {hours}\u202fh', {'hours': hours}) : tr('dans {hours}\u202fh\u202f{rest}', {'hours': hours, 'rest': rest.toString().padLeft(2, '0')});
}

/// The bonuses waiting to be paid (founder, 6 December 2026): one total, from rides of earlier days only, never one line
/// per ride; with the time left before the next payout when the server gives it (« Tout le
/// jour versé à 4 h »: a day's bonuses are all paid together the next day at 04:00 Douala). Nothing when none waits.
String? referralPendingText(ReferralView view, DateTime now) {
  if (view.pendingXaf <= 0) return null;
  final at = view.nextPayoutAt, left = at == null ? null : payoutCountdownText(at, now);
  return left == null
      ? tr('En attente : {v1} F – versé à 4 h si tout est en ordre.', {'v1': _grouped(view.pendingXaf)})
      : tr('En attente : {v1} F – versé à 4 h ({left}) si tout est en ordre.', {'v1': _grouped(view.pendingXaf), 'left': left});
}

/// How a bonus becomes due, always under the totals; the hours are the server's window (4 from an older server).
String referralRuleText(ReferralView view) => tr('Les bonus d’une journée sont validés {validationHours}\u202fh après chaque course s’il n’y a pas de réclamation, puis versés tous ensemble le lendemain à 4\u202fh (heure de Douala). Après une réclamation suite à un incident, un bonus peut être annulé.', {'validationHours': view.validationHours});

/// « Parrainage » : one's own code to share, and the single referrer one may attach (R05).
class ReferralPage extends StatefulWidget {
  const ReferralPage({super.key, required this.login, this.openLink, this.clock = DateTime.now});
  final LoginFlow login;
  /// Opens the WhatsApp link; tests replace it.
  final Future<bool> Function(Uri link)? openLink;
  /// The time of the countdown to the next payout; tests replace it.
  final DateTime Function() clock;
  @override
  State<ReferralPage> createState() => _ReferralPageState();
}

class _ReferralPageState extends State<ReferralPage> {
  ReferralGateway get _gateway => widget.login.gateway as ReferralGateway;
  ReferralView? _view;
  /// K109: null when the server does not say.
  SponsorInvitation? _invitation;
  /// K117: what a code brings to who gives it; null while that offer is off.
  ReferralAdvantage? _advantage;
  /// K119: who signed this person up, « Emile M. »: no sponsor then.
  String? _prospector;
  PhotoFailure? _failure;
  String? _message;
  bool _busy = false;
  /// Moves the countdown to the next payout: one timer, armed only while a pending total and its payout time are shown, fired
  /// when the minute shown changes, cancelled on leaving.
  Timer? _countdown;

  @override
  void initState() {
    super.initState();
    _run(_load);
  }

  @override
  void dispose() {
    _countdown?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final (session, client) = _context();
    final view = await _gateway.referral(session, client);
    final (invitation, advantage) = await (view.attached ? Future<SponsorInvitation?>.value() : sponsorInvitation(widget.login),
        readAdvantage(widget.login)).wait;
    final prospector = view.attached || invitation?.open != false ? null : await _signedUpWith(session, client);
    if (!mounted) return;
    setState(() { _view = view; _invitation = invitation; _advantage = advantage; _prospector = prospector; });
    _armCountdown();
  }

  Future<String?> _signedUpWith(LoginSession session, String client) async {
    final gateway = widget.login.gateway;
    if (gateway is! WelcomeGateway) return null;
    try {
      return (await (gateway as WelcomeGateway).welcome(session, client)).commercial;
    } on PhotoProblem {
      return null;
    }
  }

  void _armCountdown() {
    _countdown?.cancel();
    _countdown = null;
    final view = _view, at = view?.nextPayoutAt;
    if (view == null || view.pendingXaf <= 0 || at == null) return;
    final left = at.difference(widget.clock()).inMicroseconds;
    if (left <= 0) return;
    // The countdown is rounded up to the minute: it changes when the time left reaches a whole minute.
    final wait = left % Duration.microsecondsPerMinute;
    _countdown = Timer(Duration(microseconds: wait == 0 ? Duration.microsecondsPerMinute : wait), () {
      if (!mounted) return;
      setState(() {});
      _armCountdown();
    });
  }

  Future<void> _giveCode() async {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => SponsorCodePage(login: widget.login)));
    if (mounted) await _run(_load);
  }

  (LoginSession, String) _context() {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (!widget.login.confirmedNow || session == null || client == null) throw const PhotoProblem(PhotoFailure.invalid);
    return (session, client);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _failure = null; _message = null; });
    try {
      await action();
    } on PhotoProblem catch (problem) {
      if (mounted) setState(() => _failure = problem.failure);
      if (problem.failure == PhotoFailure.denied) await widget.login.checkAccount();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? get _error => switch (_failure) {
    null => null,
    PhotoFailure.denied => refusedSession(),
    PhotoFailure.unavailable => tr('Le parrainage est momentanément indisponible. Réessaie plus tard.'),
    PhotoFailure.uncertain => tr('La réponse n’est pas arrivée. Réessaie : le même code ne crée pas de doublon.'),
    _ => tr('La réponse n’a pas pu être vérifiée. Réessaie.'),
  };

  Future<void> _share(String code) async {
    final opened = await (widget.openLink ?? openWhatsApp)(sponsorMessage(code, _advantage));
    if (!opened && mounted) setState(() => _message = tr('WhatsApp n’a pas pu s’ouvrir : copie ton code.'));
  }

  Future<void> _copy(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Code copié.'))));
  }

  Future<void> _copyLink(String code) async {
    await Clipboard.setData(ClipboardData(text: '${sponsorLink(code)}'));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Lien copié.'))));
  }

  /// This code already brought somebody who rode: their bonuses go on.
  static bool _former(ReferralView view) => view.bonusCount > 0 || view.pendingXaf > 0;

  List<Widget> _bonuses(ReferralView view, ThemeData theme) => [
    if (referralBonusText(view) case final bonus?) ...[
      Text(bonus, key: const Key('bonus-parrainage'), style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
      const SizedBox(height: 6),
    ],
    if (referralPendingText(view, widget.clock()) case final pending?) ...[
      Text(pending, key: const Key('bonus-en-attente'), style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
      const SizedBox(height: 6),
    ],
    Text(referralRuleText(view), key: const Key('regle-bonus'),
        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
    const SizedBox(height: 6),
  ];

  @override
  Widget build(BuildContext context) {
    final view = _view;
    final theme = Theme.of(context);
    return WakaPage(
        busy: _busy,
      title: tr('Parrainage'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        OuimoonPhoto('amies-parrainage.webp', height: 150, alignment: Alignment(0, -0.4), caption: tr('Fais découvrir Ouimoon à tes proches')),
        const SizedBox(height: 16),
        if (view == null && _busy) const WakaLoading(),
        if (view == null && !_busy) ...[
          Text(tr('Ton code n’a pas pu être chargé. Vérifie ta connexion puis réessaie.')),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: () => _run(_load), child: Text(tr('Réessayer'))),
          const SizedBox(height: 12),
        ],
        if (view != null && view.replaced) ...[
          // K119 (founder, 1 January 2027): « le code de prospect qui dans ce cas remplacera le code de parrainage ».
          _Replaced(former: _former(view)),
          const SizedBox(height: 16),
          if (_former(view)) ..._bonuses(view, theme),
        ],
        if (view != null && !view.replaced) ...[
          // Step 7 of the redesign: the code first, then the two ways to pass it on.
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(OuimoonRadius.medium),
                border: Border.all(color: theme.colorScheme.primary, width: 1.5)),
            child: Column(children: [
              Text(tr('Mon code'), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              SelectableText(view.code, textAlign: TextAlign.center,
                  style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 3)),
            ]),
          ),
          const SizedBox(height: 12),
          if (_advantage case final advantage?) ...[AdvantageNote.theirs(advantage), const SizedBox(height: 12)],
          FilledButton.icon(onPressed: () => _share(view.code), icon: const Icon(Icons.share), label: Text(tr('Partager sur WhatsApp'))),
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: () => _copy(view.code), icon: const Icon(Icons.copy), label: Text(tr('Copier mon code'))),
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: () => _copyLink(view.code), icon: const Icon(Icons.link), label: Text(tr('Copier mon lien d’inscription'))),
          const SizedBox(height: 6),
          Text(tr('Ton lien ouvre directement l’inscription, avec ton code déjà rempli.'),
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 10),
          // Founder, 30 December 2026: « il faut absolument mettre le code de parrainage avant votre première course ».
          Text(tr('Dis-le à tes proches : ton code se met avant leur première course ou leur premier voyage. Après, il est trop tard.'),
              style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          ..._bonuses(view, theme),
        ],
        // The rules of a bonus nobody can bring him any more would only mislead him.
        if (view == null || !view.replaced || _former(view)) Text(tr('Chaque course en ville payée et terminée par la personne parrainée te donne un bonus, pendant 12 mois. Ses voyages entre villes n’en donnent pas, et l’inscription seule ne donne rien.'),
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const Divider(height: 32),
        Text(tr('Mon parrain'), style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        if (view != null && view.attached)
          Text(tr('Un parrain est enregistré pour ton compte. Il ne peut pas être changé librement.')),
        if (view != null && !view.attached && _invitation?.open == false && _prospector != null)
          Text(tr('Tu t’es inscrit avec {name}, prospecteur Ouimoon : tu n’as pas de parrain.', {'name': _prospector!})),
        if (view != null && !view.attached && _invitation?.open == false && _prospector == null)
          Text(tr('Le parrain se choisit avant ta première course ou ton premier voyage : il ne peut plus être ajouté.')),
        if (view != null && !view.attached && _invitation?.open != false) ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.person_add_alt_1_outlined),
          title: Text(tr('Mettre le code de mon parrain')),
          subtitle: Text(tr('À mettre avant ta première course ou ton premier voyage')),
          trailing: const Icon(Icons.chevron_right),
          onTap: _busy ? null : _giveCode,
        ),
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 12),
            child: Semantics(liveRegion: true, child: Text(_message!))),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!)),
      ]),
    );
  }
}

/// The prospector's own page: nothing to share here any more, and where the code that counts now is.
class _Replaced extends StatelessWidget {
  const _Replaced({required this.former});
  /// This code already brought somebody: their bonuses go on.
  final bool former;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(OuimoonRadius.medium), border: Border.all(color: theme.colorScheme.outlineVariant)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.badge_outlined, color: theme.colorScheme.primary),
        const SizedBox(width: 14),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Ton code de prospecteur remplace ton code de parrainage'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(tr('Tant que tu es prospecteur, ton code de parrainage ne prend plus personne. Ton code de prospecteur et tes inscrits sont dans l’administration Ouimoon, page « Mes inscrits ».')),
          const SizedBox(height: 6),
          Text(tr('Pendant une pause, cette page est fermée : elle se rouvre à ton retour, avec tes inscrits.')),
          const SizedBox(height: 6),
          Text(former ? tr('Tes anciens filleuls restent, avec leurs bonus.') : tr('Si tu avais déjà des filleuls, ils restent, avec leurs bonus.')),
        ])),
      ]),
    );
  }
}
