import 'package:flutter/material.dart';
import '../../../core/presentation/ouimoon_photo.dart';
import '../../../core/presentation/waka_theme.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/presentation/waka_page.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/referral_models.dart';
import '../../identity/data/vehicle_photo_models.dart';

/// « Parrainage » : one's own code to share, and the single referrer one may attach (R05).
class ReferralPage extends StatefulWidget {
  const ReferralPage({super.key, required this.login, this.openLink});
  final LoginFlow login;
  /// Opens the WhatsApp link; tests replace it.
  final Future<bool> Function(Uri link)? openLink;
  @override
  State<ReferralPage> createState() => _ReferralPageState();
}

class _ReferralPageState extends State<ReferralPage> {
  ReferralGateway get _gateway => widget.login.gateway as ReferralGateway;
  final _code = TextEditingController();
  ReferralView? _view;
  PhotoFailure? _failure;
  String? _message;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _run(_load);
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final (session, client) = _context();
    final view = await _gateway.referral(session, client);
    if (mounted) setState(() => _view = view);
  }

  Future<void> _attach() => _run(() async {
    final code = _code.text.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
    if (!referralCodePattern.hasMatch(code)) throw const PhotoProblem(PhotoFailure.invalid);
    final (session, client) = _context();
    final linkage = await _gateway.attachReferrer(session, client, code);
    _code.clear();
    _message = linkage.created ? 'Parrain enregistré.' : 'Ce parrain était déjà enregistré.';
    await _load();
  });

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
    PhotoFailure.selfReferral => 'C’est ton propre code : tu ne peux pas être ton propre parrain.',
    PhotoFailure.codeNotRecognized => 'Ce code n’est pas reconnu. Vérifie-le auprès de la personne qui te l’a donné.',
    PhotoFailure.referrerAlreadySet => 'Un parrain est déjà enregistré. Pour une erreur, contacte l’assistance Ouimoon.',
    PhotoFailure.mutualReferral => 'Cette personne est déjà ton filleul : vous ne pouvez pas vous parrainer l’un l’autre.',
    PhotoFailure.referralWindowClosed => 'Le parrain ne peut plus être ajouté : il se choisit avant ta première course.',
    PhotoFailure.tooManyAttempts => 'Trop de codes non reconnus. Réessaie dans 24 heures.',
    PhotoFailure.invalid => 'Le code compte 8 caractères (lettres et chiffres, sans 0, O, 1 ni I).',
    PhotoFailure.denied => 'La session est refusée. Reconnecte-toi.',
    PhotoFailure.unavailable => 'Le parrainage est momentanément indisponible. Réessaie plus tard.',
    PhotoFailure.uncertain => 'La réponse n’est pas arrivée. Réessaie : le même code ne crée pas de doublon.',
    _ => 'La réponse n’a pas pu être vérifiée. Réessaie.',
  };

  /// WhatsApp opens with the message ready; the person chooses to whom it goes.
  Future<void> _share(String code) async {
    final link = Uri.https('wa.me', '/', {'text': 'Rejoins Ouimoon avec mon code de parrainage : $code'});
    final opened = await (widget.openLink ?? ((Uri l) => launchUrl(l, mode: LaunchMode.externalApplication)))(link);
    if (!opened && mounted) setState(() => _message = 'WhatsApp n’a pas pu s’ouvrir : copie ton code.');
  }

  Future<void> _copy(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Code copié.')));
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    final theme = Theme.of(context);
    return WakaPage(
        busy: _busy,
      title: 'Parrainage',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const OuimoonPhoto('amies-parrainage.webp', height: 150, alignment: Alignment(0, -0.4), caption: 'Fais découvrir Ouimoon à tes proches'),
        const SizedBox(height: 16),
        if (view == null && _busy) const WakaLoading(),
        if (view == null && !_busy) ...[
          const Text('Ton code n’a pas pu être chargé. Vérifie ta connexion puis réessaie.'),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: () => _run(_load), child: const Text('Réessayer')),
          const SizedBox(height: 12),
        ],
        if (view != null) ...[
          // Step 7 of the redesign: the code first, then the two ways to pass it on.
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(OuimoonRadius.medium),
                border: Border.all(color: theme.colorScheme.primary, width: 1.5)),
            child: Column(children: [
              Text('Mon code', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              SelectableText(view.code, textAlign: TextAlign.center,
                  style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 3)),
            ]),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(onPressed: () => _share(view.code), icon: const Icon(Icons.share), label: const Text('Partager sur WhatsApp')),
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: () => _copy(view.code), icon: const Icon(Icons.copy), label: const Text('Copier mon code')),
          const SizedBox(height: 10),
        ],
        Text('Un bonus n’est dû qu’après une réservation payée et terminée par la personne parrainée, '
            'selon les règles de Ouimoon ; l’inscription seule ne donne rien.',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const Divider(height: 32),
        Text('Mon parrain', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        if (view != null && view.attached)
          const Text('Un parrain est enregistré pour ton compte. Il ne peut pas être changé librement.'),
        if (view != null && !view.attached) ...[
          const Text('Facultatif : si quelqu’un t’a recommandé Ouimoon, saisis son code. Ce choix est définitif.'),
          const SizedBox(height: 8),
          TextField(controller: _code, textCapitalization: TextCapitalization.characters, maxLength: 12,
              decoration: const InputDecoration(labelText: 'Code de mon parrain')),
          FilledButton(onPressed: _busy ? null : _attach, child: const Text('Enregistrer ce parrain')),
        ],
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 12),
            child: Semantics(liveRegion: true, child: Text(_message!))),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!)),
      ]),
    );
  }
}
