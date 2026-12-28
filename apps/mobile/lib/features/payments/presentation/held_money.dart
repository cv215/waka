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
/// most; a balance that cannot be read changes nothing.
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

String _where(HeldMoneyItem item) => switch ((item.kind, item.state)) {
  ('voyage', 'paid') => tr('Une part va au chauffeur quand tu montes, le reste quand tu es arrivé.'),
  ('voyage', 'riding') => tr('Payé à ton chauffeur quand tu es arrivé.'),
  ('voyage', 'asked') => tr('Attend ta réponse, dans Voyages : es-tu bien arrivé ?'),
  ('voyage', 'leaving') => tr('Va être payé à ton chauffeur, sauf si tu signales un problème.'),
  (_, 'riding') => tr('Payé à ton chauffeur à la fin de la course.'),
  (_, 'asked') => tr('Attend ta réponse : es-tu bien arrivé ?'),
  (_, 'disputed') => tr('Bloqué par un signalement. L’assistance étudie, puis décide : remboursé ou payé au chauffeur.'),
  (_, 'leaving') => tr('Va être payé à ton chauffeur.'),
  _ => tr('Revient dans ton crédit si tu ne montes pas.'),
};

/// The space of « Mon argent » beside the credit: the sum, then what each part waits for. [onAnswer] opens the question
/// of a ride that waits for the client.
class HeldMoneyCard extends StatelessWidget {
  const HeldMoneyCard({super.key, required this.held, required this.onAnswer});
  final HeldMoneyView held;
  final void Function(String rideId) onAnswer;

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
          Icon(Icons.lock_outline, size: 22, color: scheme.onSurface),
          const SizedBox(width: 10),
          Expanded(child: Text(tr('Argent gardé'), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
          Text(francs(held.totalXaf), style: sum?.copyWith(fontSize: 20)),
        ]),
        const SizedBox(height: 4),
        Text(tr('Ni dans ton crédit, ni chez ton chauffeur.'), style: muted),
        for (final item in held.items) ...[
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr(item.kind == 'voyage' ? 'Voyage réservé le {moment}' : 'Course du {moment}', {'moment': activityMoment(item.createdAt)}),
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
              Text(_where(item), style: muted),
            ])),
            // Alone, its sum is the one above.
            if (held.items.length > 1) ...[const SizedBox(width: 12), Text(francs(item.amountXaf), style: sum)],
          ]),
          if (item.state == 'asked' && item.kind == 'ride')
            Align(alignment: Alignment.centerLeft, child: Padding(padding: const EdgeInsets.only(top: 8),
                child: FilledButton(onPressed: () => onAnswer(item.reservationId), child: Text(tr('Répondre'))))),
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
        Flexible(child: Text(tr('{xaf} F gardés par Ouimoon', {'xaf': xaf}), style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
        Icon(Icons.chevron_right, size: 20, color: muted),
      ])),
    );
  }
}
