import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/app_variant.dart';
import '../../../core/presentation/language_choice.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../identity/application/login_flow.dart';
import '../../identity/data/login_client.dart';
import '../../identity/data/referral_models.dart';
import '../../identity/presentation/invitation_code.dart' show openSession;

/// K117 (founder, 31 December 2026: « il leur faut aussi un avantage »): less to pay on the first rides in town of whoever
/// gives their sponsor's code. Said only while the team runs that offer, which it starts by hand in the administration.

/// What the server announces now; null when the offer is off, in the driver app, or when the server does not say.
Future<ReferralAdvantage?> readAdvantage(LoginFlow login) async {
  final gateway = login.gateway;
  if (gateway is! ReferralAdvantageGateway || !appVariant.rides) return null;
  try {
    final (session, client) = openSession(login);
    final view = await (gateway as ReferralAdvantageGateway).referralAdvantage(session, client).timeout(const Duration(seconds: 3));
    return view.running ? view : null;
  } on Exception {
    return null;
  }
}

/// « 50 F de moins sur tes 5 premières courses en ville », to who gives a code.
String advantageForMe(ReferralAdvantage a) => a.rides == 1
    ? tr('{amount} de moins sur ta première course en ville', {'amount': francs(a.discountXaf!)})
    : tr('{amount} de moins sur tes {rides} premières courses en ville', {'amount': francs(a.discountXaf!), 'rides': a.rides});

/// The same, said to the sponsor about those who sign up with his code.
String advantageForThem(ReferralAdvantage a) => a.rides == 1
    ? tr('En ce moment, qui s’inscrit avec ton code paie {amount} de moins sur sa première course en ville.', {'amount': francs(a.discountXaf!)})
    : tr('En ce moment, qui s’inscrit avec ton code paie {amount} de moins sur ses {rides} premières courses en ville.',
        {'amount': francs(a.discountXaf!), 'rides': a.rides});

/// « Offre limitée, jusqu’au 01/04/2027 au plus tard »: its budget may end it before.
String advantageUntil(ReferralAdvantage a) => limitedUntil(a.endsAt!);
String limitedUntil(DateTime endsAt) => tr('Offre limitée, jusqu’au {day} au plus tard.', {'day': _day(endsAt)});

/// The same on « À ton tour », which also speaks of the sponsor's own bonus: the limit is not about that one.
String theirAdvantageUntil(ReferralAdvantage a) => tr('Leur réduction est limitée : jusqu’au {day} au plus tard.', {'day': _day(a.endsAt!)});

String _day(DateTime at) {
  final day = at.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(day.day)}/${two(day.month)}/${day.year}';
}

/// The link a sponsor gives (founder, 31 December 2026: « un lien qui renvoie directement sur la page d'inscription »): it
/// opens the sign-up, and his code is already in the box when it is asked.
Uri sponsorLink(String code) => Uri.https('ouimoon.com', '/inscription', {'c': code});

/// WhatsApp with the message ready; the person chooses to whom it goes. It ends with the link: who receives it may not know
/// Ouimoon yet.
Uri sponsorMessage(String code, ReferralAdvantage? advantage) => Uri.https('wa.me', '/', {'text': [
  tr('Rejoins Ouimoon avec mon code de parrainage : {code}. Mets-le avant ta première course ou ton premier voyage, après ce n’est plus possible.', {'code': code}),
  if (advantage != null) '${tr('Tu paies {advantage}.', {'advantage': advantageForMe(advantage)})} ${advantageUntil(advantage)}',
  '${sponsorLink(code)}',
].join(' ')});

Future<bool> openWhatsApp(Uri link) => launchUrl(link, mode: LaunchMode.externalApplication);

/// Where the code is asked for: what it brings to who gives it. Nothing at all while the offer is off.
class AdvantageNote extends StatelessWidget {
  const AdvantageNote({super.key, required this.text, required this.until});
  /// To who gives a code: « Avec un code : 50 F de moins… ».
  AdvantageNote.mine(ReferralAdvantage a, {super.key})
      : text = tr('Avec un code de parrain : {advantage}.', {'advantage': advantageForMe(a)}), until = advantageUntil(a);
  AdvantageNote.theirs(ReferralAdvantage a, {super.key}) : text = advantageForThem(a), until = advantageUntil(a);
  final String text, until;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return MergeSemantics(child: Container(
      key: const Key('avantage-filleul'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.card_giftcard_outlined, size: 22, color: theme.colorScheme.onSurface),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(text, style: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(until, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ])),
      ]),
    ));
  }
}
