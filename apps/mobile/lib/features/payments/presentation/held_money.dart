import 'package:flutter/material.dart';

import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../home/presentation/activity_detail_page.dart' show activityMoment;
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/payment_models.dart';
import '../../identity/data/vehicle_photo_models.dart';

/// Founder, 16 December 2026 (« je voulais que l'argent reste dans un espace visible par le client mais pas sur son
/// solde »): what he paid is shown apart until somebody receives it, so that a lower credit never looks like a loss.

/// Nothing to show from a server without this answer.
const noHeldMoney = HeldMoneyView(0, []);

/// [show] receives the balance and the money kept from one same reading: a sum given back is never in both. Nothing kept
/// on the screen, the balance does not wait. Null when the money kept could not be read, two seconds after the balance at
/// most; a balance that cannot be read changes nothing. [shown] is also said when the last reading of the money was lost: the
/// screen tells it, and goes on telling it until one comes.
Future<void> readWithHeldMoney<T>(LoginFlow login, Future<T> Function() balance, {required bool shown,
    required void Function(T balance, HeldMoneyView? held) show}) async {
  final reading = _readHeldMoney(login);
  final read = await balance();
  if (!shown) show(read, noHeldMoney);
  show(read, await reading.timeout(const Duration(seconds: 2), onTimeout: () => null));
}

Future<HeldMoneyView?> _readHeldMoney(LoginFlow login) async {
  final gateway = login.gateway, session = login.session, client = login.clientInstance;
  if (gateway is! HeldMoneyGateway || session == null || client == null) return noHeldMoney;
  try {
    return await (gateway as HeldMoneyGateway).heldMoney(session, client);
  } on PhotoProblem {
    return null;
  }
}

/// Whether the money of this ride is still kept: after the last second to answer, it leaves within the minute. Null: not read.
Future<bool?> rideMoneyKept(LoginFlow login, String rideId) async {
  final held = await _readHeldMoney(login);
  return held?.items.any((i) => i.kind == 'ride' && i.reservationId == rideId);
}

String _where(HeldMoneyItem item) => switch ((item.kind, item.state)) {
  ('voyage', 'paid') => tr('Une part va au chauffeur quand tu montes, le reste quand tu es arrivé.'),
  ('voyage', 'riding') => tr('Payé à ton chauffeur quand tu es arrivé.'),
  ('voyage', 'asked') => tr('Attend ta réponse, dans Voyages : es-tu bien arrivé ?'),
  ('voyage', 'leaving') => tr('Va être payé à ton chauffeur, sauf si tu signales un problème.'),
  ('return', 'disputed') => tr('L’assistance étudie ce retour, puis décide : remboursé ou payé au chauffeur.'),
  ('return', _) => tr('Payé à ton chauffeur quand tu as récupéré ton objet. Revient dans ton crédit s’il renonce avant de partir.'),
  (_, 'riding') => tr('Payé à ton chauffeur dès que tu confirmes ton arrivée.'),
  (_, 'asked') => tr('Attend ta réponse : es-tu bien arrivé ?'),
  (_, 'disputed') => tr('Bloqué par un signalement. L’assistance étudie, puis décide : remboursé ou payé au chauffeur.'),
  (_, 'leaving') => tr('Va être payé à ton chauffeur.'),
  _ => tr('Payé à ton chauffeur seulement à la fin. Revient dans ton crédit si la course ne se fait pas.'),
};

String _safe(int xaf) => tr('{xaf} F en sécurité chez Ouimoon', {'xaf': xaf});

/// Right after paying, in the payment window. Founder, 29 December 2026: « ca doit lui dire que son argent à été mis en
/// sécurité et c'est uniquement à la fin de la course qu'il sera débiter définitivement ou si il y'a un problème son argent
/// sera re crédité sur son compte ». Only what the server really does: refunds go to the Ouimoon credit, and after a
/// problem the assistance decides.
class MoneySafeNote extends StatelessWidget {
  const MoneySafeNote({super.key, required this.xaf, required this.purpose});
  final int xaf;
  /// 'ride', 'voyage' or 'return'.
  final String purpose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.lock_outline, size: 22, color: scheme.onSurface),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [
          Text(_safe(xaf), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          Text(purpose == 'return'
              ? tr('Ton chauffeur les reçoit seulement quand tu as récupéré ton objet. S’il renonce avant de partir, tout revient dans ton crédit Ouimoon.')
              : purpose == 'voyage'
              ? tr('Une part va à ton chauffeur quand tu montes, le reste quand tu es arrivé. S’il annule avant le départ, tout revient dans ton crédit Ouimoon.')
              : tr('Ton chauffeur les reçoit seulement à la fin de la course. Si elle ne se fait pas, tout revient dans ton crédit Ouimoon.'),
              style: theme.textTheme.bodyMedium),
          Text(tr('Un problème ? Signale-le : l’assistance peut te rembourser.'), style: theme.textTheme.bodyMedium),
        ])),
      ]),
    );
  }
}

/// The space of « Mon argent » beside the credit: the sum, then what each part waits for. [onAnswer] opens the question
/// of a ride that waits for the client.
class HeldMoneyCard extends StatelessWidget {
  const HeldMoneyCard({super.key, required this.held, required this.onAnswer});
  final HeldMoneyView held;
  final void Function(String rideId) onAnswer;

  @override
  Widget build(BuildContext context) => _WaitingMoney(icon: Icons.lock_outline, title: tr('Argent en sécurité'), totalXaf: held.totalXaf,
      note: tr('Ni dans ton crédit, ni chez ton chauffeur.'), lines: [
        for (final item in held.items) (
          title: switch (item.kind) {
            'voyage' => tr('Voyage réservé le {moment}', {'moment': activityMoment(item.createdAt)}),
            'return' => tr('Retour d’un objet, {moment}', {'moment': activityMoment(item.createdAt)}),
            _ => tr('Course du {moment}', {'moment': activityMoment(item.createdAt)}),
          },
          detail: _where(item), xaf: item.amountXaf,
          onAnswer: item.state == 'asked' && item.kind == 'ride' ? () => onAnswer(item.reservationId) : null),
      ]);
}

/// The driver's side of the same money (founder, 29 December 2026: « le chauffeur vois la meme chose »): his share only, and
/// another sign, as an account that rides and drives may show both.
class PendingSharesCard extends StatelessWidget {
  const PendingSharesCard({super.key, required this.shares});
  final List<({String title, String detail, int xaf})> shares;

  @override
  Widget build(BuildContext context) => _WaitingMoney(icon: Icons.hourglass_empty, title: tr('Versement en attente'),
      totalXaf: shares.fold(0, (sum, s) => sum + s.xaf), note: tr('Payé par tes clients, pas encore dans tes gains.'),
      lines: [for (final s in shares) (title: s.title, detail: s.detail, xaf: s.xaf, onAnswer: null)]);
}

class _WaitingMoney extends StatelessWidget {
  const _WaitingMoney({required this.icon, required this.title, required this.totalXaf, required this.note, required this.lines});
  final IconData icon;
  final String title, note;
  final int totalXaf;
  final List<({String title, String detail, int xaf, VoidCallback? onAnswer})> lines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final muted = theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant);
    final sum = theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, fontFeatures: const [FontFeature.tabularFigures()]);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(icon, size: 22, color: scheme.onSurface),
          const SizedBox(width: 10),
          Expanded(child: Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
          Text(francs(totalXaf), style: sum?.copyWith(fontSize: 20)),
        ]),
        const SizedBox(height: 4),
        Text(note, style: muted),
        for (final line in lines) ...[
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(line.title, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
              Text(line.detail, style: muted),
            ])),
            // Alone, its sum is the one above.
            if (lines.length > 1) ...[const SizedBox(width: 12), Text(francs(line.xaf), style: sum)],
          ]),
          if (line.onAnswer case final answer?)
            Align(alignment: Alignment.centerLeft, child: Padding(padding: const EdgeInsets.only(top: 8),
                child: FilledButton(onPressed: answer, child: Text(tr('Répondre'))))),
        ],
      ]),
    );
  }
}

/// On the screen of a paid ride: where the money is, in one line. A touch opens « Mon argent ».
class HeldForRide extends StatelessWidget {
  const HeldForRide({super.key, required this.xaf, required this.onOpen});
  final int xaf;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), muted = theme.colorScheme.onSurfaceVariant;
    return InkWell(
      onTap: onOpen,
      borderRadius: BorderRadius.circular(OuimoonRadius.medium),
      child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 40), child: Row(children: [
        Icon(Icons.lock_outline, size: 18, color: theme.colorScheme.onSurface),
        const SizedBox(width: 8),
        Flexible(child: Text(_safe(xaf), style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
        Icon(Icons.chevron_right, size: 20, color: muted),
      ])),
    );
  }
}
