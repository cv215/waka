import 'package:flutter/material.dart';

import '../../../core/presentation/ouimoon_photo.dart';
import '../../../core/presentation/waka_page.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/login_models.dart';
import '../../identity/data/offer_models.dart';
import '../../identity/data/vehicle_photo_models.dart';
import '../../../core/presentation/language_choice.dart';

/// « Offres et codes promo » (K43): the launch offers this account may use, and a code to type. The discount is applied
/// by the server when a driver accepts the ride; nothing is chosen or computed here.
class OffersPage extends StatefulWidget {
  const OffersPage({super.key, required this.login});
  final LoginFlow login;
  @override
  State<OffersPage> createState() => _OffersPageState();
}

class _OffersPageState extends State<OffersPage> {
  OfferGateway get _gateway => widget.login.gateway as OfferGateway;
  final _code = TextEditingController();
  List<OfferView>? _offers;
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
    final offers = await _gateway.offers(session, client);
    if (mounted) setState(() => _offers = offers);
  }

  Future<void> _claim() => _run(() async {
    final code = normalizeOfferCode(_code.text);
    if (!offerCodePattern.hasMatch(code)) throw const PhotoProblem(PhotoFailure.invalid);
    final (session, client) = _context();
    final offer = await _gateway.claimOfferCode(session, client, code);
    _code.clear();
    _message = tr('Code ajouté : {label}. La réduction s’appliquera toute seule à ta prochaine course.', {'label': offer.label});
    await _load();
  });

  (LoginSession, String) _context() {
    final session = widget.login.session, client = widget.login.clientInstance;
    if (!widget.login.confirmedNow || session == null || client == null) throw const PhotoProblem(PhotoFailure.denied);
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
    PhotoFailure.codeNotRecognized => tr('Ce code n’est pas valable : il n’existe pas, il est terminé ou tu l’as déjà utilisé.'),
    PhotoFailure.tooManyAttempts => tr('Trop de codes non valables. Réessaie dans 24 heures.'),
    PhotoFailure.invalid => tr('Un code compte 4 à 20 lettres ou chiffres.'),
    PhotoFailure.denied => tr('Ta connexion doit être confirmée. Reconnecte-toi.'),
    PhotoFailure.unavailable => tr('Les offres sont momentanément indisponibles. Réessaie plus tard.'),
    PhotoFailure.uncertain => tr('La réponse n’est pas arrivée. Réessaie : le même code ne compte qu’une fois.'),
    _ => tr('La réponse n’a pas pu être vérifiée. Réessaie.'),
  };

  static String _until(DateTime at) {
    final local = at.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return tr('Jusqu’au {v1}/{v2}/{year}', {'v1': two(local.day), 'v2': two(local.month), 'year': local.year});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final offers = _offers;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return WakaPage(
      busy: _busy,
      title: tr('Offres et codes promo'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        OuimoonPhoto('amies-offres.webp', height: 150, alignment: Alignment(0, -0.3), caption: tr('Les offres de lancement Ouimoon')),
        const SizedBox(height: 16),
        if (offers == null && _busy) const WakaLoading(),
        if (offers == null && !_busy) ...[
          Text(tr('Tes offres n’ont pas pu être chargées. Vérifie ta connexion puis réessaie.')),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: () => _run(_load), child: Text(tr('Réessayer'))),
          const SizedBox(height: 16),
        ],
        if (offers != null && offers.isEmpty) ...[
          Text(tr('Aucune offre pour le moment'), style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(tr('Si on t’a donné un code promo, ajoute-le ci-dessous.'), style: muted),
          const SizedBox(height: 20),
        ],
        if (offers != null)
          for (final offer in offers) ...[_card(theme, offer), const SizedBox(height: 12)],
        if (offers != null && offers.isNotEmpty) ...[
          Text(tr('La réduction s’applique toute seule quand tu paies ta course. Ton chauffeur reçoit son prix normal : c’est Ouimoon qui paie la différence.'), style: muted),
          const Divider(height: 32),
        ],
        Text(tr('Ajouter un code promo'), style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        TextField(
          controller: _code,
          textCapitalization: TextCapitalization.characters,
          maxLength: 24,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _busy ? null : _claim(),
          decoration: InputDecoration(labelText: tr('Code promo'), counterText: ''),
        ),
        const SizedBox(height: 12),
        FilledButton(onPressed: _busy ? null : _claim, child: Text(tr('Ajouter le code'))),
        if (_message != null) Padding(padding: const EdgeInsets.only(top: 12),
            child: Semantics(liveRegion: true, child: Text(_message!))),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 12),
            child: Semantics(liveRegion: true, child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)))),
      ]),
    );
  }

  /// One offer: the amount first, large, then what it covers and until when.
  Widget _card(ThemeData theme, OfferView offer) {
    final ink = theme.colorScheme.onInverseSurface;
    return Semantics(
      container: true,
      label: '${offer.label}. ${offer.amountText}. ${offer.ridesText}. ${_until(offer.endsAt)}.',
      child: ExcludeSemantics(child: Container(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        decoration: BoxDecoration(color: theme.colorScheme.inverseSurface, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(offer.label, style: theme.textTheme.titleMedium?.copyWith(color: ink, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Text(offer.amountText, style: theme.textTheme.headlineSmall?.copyWith(color: ink, fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()])),
            const SizedBox(height: 6),
            Text('${offer.ridesText} · ${_until(offer.endsAt)}',
                style: theme.textTheme.bodySmall?.copyWith(color: ink.withValues(alpha: 0.78))),
          ])),
          const SizedBox(width: 12),
          Icon(offer.kind == 'code' ? Icons.confirmation_number_outlined : Icons.celebration_outlined, color: ink, size: 30),
        ]),
      )),
    );
  }
}
