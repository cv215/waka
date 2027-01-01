import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/app_build.dart';
import '../../../core/app_variant.dart';
import '../../../core/presentation/language_choice.dart';
import '../../drivers/presentation/authorization_withdrawn.dart' show supportAddress;
import '../../incidents/presentation/urgency_sheet.dart';
import '../../rides/presentation/navigation_links.dart';
import 'legal_links.dart';

/// « Aide » (founder, 21 December 2026): the questions people really ask, answered on the phone without a network, then the
/// assistance by e-mail, the emergency numbers and the two pages of rules.
class HelpPage extends StatelessWidget {
  const HelpPage({super.key, this.open = openExternally});
  final OpenLink open;

  /// Question, then answer. Each button named here is written exactly as on its own screen.
  static List<(String, String)> get _passenger => [
    (tr('Comment payer ma course ?'),
        tr('Avec MTN Mobile Money, Orange Money ou ton solde Ouimoon, une fois la course acceptée par un chauffeur. Jamais en espèces : ce qui est payé hors de l’application ne peut pas être remboursé.')),
    (tr('Où va mon argent quand je paie ?'),
        tr('Il est mis en sécurité chez Ouimoon : tu le vois dans « Mon argent », à part de ton crédit. En ville, ton chauffeur le reçoit seulement à la fin, quand tu dis que tu es bien arrivé. Si tu ne réponds pas, il est payé 10 minutes après quand ton téléphone est au point d’arrivée. Sinon, il est payé 1 h après, sauf si ton téléphone est loin de l’arrivée : l’assistance décide alors. Pour un voyage, il reçoit une part quand tu montes et le reste quand tu es arrivé. Si la course ne se fait pas, tout revient dans ton crédit Ouimoon.')),
    (tr('Mon paiement n’est pas passé'),
        tr('Attends une minute : la confirmation peut être lente. Toujours rien ? Touche « Payer autrement » et choisis un autre moyen. Si l’argent est parti deux fois, le surplus revient dans « Mon argent ».')),
    (tr('Aucun chauffeur ne répond'),
        tr('La recherche dure 2 minutes et ne coûte rien. Relance-la, ou avance ton point de départ vers une rue plus passante. Tôt le matin et tard le soir, il y a moins de chauffeurs.')),
    (tr('Annuler et être remboursé'),
        tr('En ville, tu annules sans frais tant que tu n’es pas à bord : l’argent revient dans « Mon argent ». Pour un voyage, tout est rendu jusqu’à 12 h avant le départ ; ensuite 15 % est retenu, puis 30 % à moins de 3 h.')),
    (tr('Signaler un problème ou contester un paiement'),
        tr('Ouvre « Activité » et touche la course ou le voyage. « Signaler un problème » prévient l’assistance. Pour que ton argent attende sa décision, touche « Contester le paiement » : au plus 4 h après la fin d’une course en ville, ou 48 h après ta montée pour un voyage.')),
    (tr('J’ai oublié un objet dans la voiture'),
        tr('Ouvre « Activité », touche la course, puis « Objet oublié ? ». Pendant 30 minutes, tu peux écrire à ton chauffeur, l’appeler ou faire sonner son téléphone. Ensuite, l’assistance le contacte pour toi : la recherche est gratuite, sans garantie, et le transport du retour est à ta charge.')),
    ..._account,
  ];

  static List<(String, String)> get _driver => [
    (tr('Je ne reçois pas de courses'),
        tr('Vérifie que tu es « En ligne », que la position est autorisée et que tes pièces sont valables. Rapproche-toi d’un quartier animé, et active les notifications dans Compte.')),
    (tr('Le client n’est pas là'),
        tr('Attends 5 minutes au point de départ, puis touche « Client absent ». La course est close et le client est remboursé.')),
    (tr('Quand suis-je payé ?'),
        tr('En ville, tu vois ta part dans « Mon argent » dès que ton client a payé : « Versement en attente ». Elle est à toi dès qu’il confirme son arrivée, ou 10 minutes après la fin s’il ne répond pas et que son téléphone est au point d’arrivée. Sinon, elle arrive 1 h après au plus, sauf si son téléphone est loin de l’arrivée : l’assistance décide alors. Termine toujours la course au moment où ton client descend, et rappelle-lui de valider son arrivée. Pour un voyage, tu reçois 30 % de ta part dès que le passager est à bord, son code validé, et le reste quand il confirme son arrivée, ou 4 h après s’il ne dit rien ni ne signale rien. Un paiement contesté attend la décision de l’assistance.')),
    (tr('Retirer mes gains'),
        tr('Dans « Mon argent », touche « Retirer vers mon numéro ». Les frais sont affichés avant que tu confirmes.')),
    (tr('Mon dossier attend ou a été refusé'),
        tr('« Mon profil chauffeur » montre où il en est et ce qu’il manque. Tu peux corriger une pièce et renvoyer le dossier.')),
    (tr('Un problème avec un client'),
        tr('Pendant la course, touche « Signaler un problème ». Après, ouvre la course dans « Activité ».')),
    ..._account,
  ];

  static List<(String, String)> get _account => [
    (tr('Où mettre le code de mon parrain ?'),
        tr('Dans Compte, touche « Code de mon parrain », avant ta première course ou ton premier voyage. Une fois le code enregistré, ou la première course ou le premier voyage payé, cette ligne disparaît : le parrain ne peut plus être ajouté ni changé.')),
    (tr('J’ai oublié mon mot de passe'),
        tr('À la connexion, touche « Mot de passe oublié ? » : un code arrive par e-mail. Regarde aussi dans les courriers indésirables.')),
    (tr('Supprimer mon compte'), tr('Dans Compte, touche « Mes données », puis « Supprimer mon compte ».')),
  ];

  Future<void> _write(BuildContext context) async {
    // The app and its version help the assistance; nothing about the person is added.
    final body = tr('Explique ton problème ici, avec la date et le trajet s’il s’agit d’une course.\n\n\n{app}, version {build}',
        {'app': appVariant.title, 'build': appBuild});
    final opened = await open(Uri(scheme: 'mailto', path: supportAddress,
        query: 'subject=${Uri.encodeComponent(tr('Aide Ouimoon'))}&body=${Uri.encodeComponent(body)}'));
    // A browser never says whether a mail app answered: the other way is written each time.
    if ((opened && !kIsWeb) || !context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(duration: const Duration(seconds: 8), persist: false, content: Text(opened
        ? tr('Si ton application d’e-mail ne s’ouvre pas, écris-nous à {address}.', {'address': supportAddress})
        : tr('Aucune application d’e-mail ne s’est ouverte. Écris-nous à {address}.', {'address': supportAddress})),
        action: SnackBarAction(label: tr('Copier l’adresse'),
            onPressed: () => Clipboard.setData(const ClipboardData(text: supportAddress)))));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget title(String text) => Padding(padding: const EdgeInsets.only(top: 28, bottom: 4),
        child: Semantics(header: true, child: Text(text, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))));
    Widget questions(List<(String, String)> list) => Column(children: [
      for (final (question, answer) in list)
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 16),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          shape: const Border(),
          title: Text(question),
          children: [Text(answer, style: theme.textTheme.bodyMedium?.copyWith(height: 1.45))],
        ),
    ]);
    Widget row(IconData icon, String label, VoidCallback onTap) => ListTile(contentPadding: EdgeInsets.zero, leading: Icon(icon), title: Text(label),
        trailing: const Icon(Icons.chevron_right), onTap: onTap);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Aide'))),
      body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
        children: [
          row(Icons.play_circle_outline, tr('Comment ça marche, en vidéo'), () => showLegalPage(context, LegalPage.videos)),
          const SizedBox(height: 4),
          questions(appVariant == AppVariant.driver ? _driver : _passenger),
          title(tr('Tu n’as pas trouvé ?')),
          Text(tr('Écris-nous : l’assistance lit chaque message.'), style: theme.textTheme.bodyMedium),
          const SizedBox(height: 12),
          FilledButton.icon(onPressed: () => _write(context), icon: const Icon(Icons.mail_outline), label: Text(tr('Écrire à l’assistance'))),
          const SizedBox(height: 4),
          Text(supportAddress, textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
          title(tr('En danger ?')),
          row(Icons.sos, tr('Appeler la police, la gendarmerie ou les pompiers'), () => showUrgencySheet(context)),
          title(tr('Les règles')),
          row(Icons.description_outlined, tr('Conditions d’utilisation'), () => showLegalPage(context, LegalPage.terms)),
          row(Icons.privacy_tip_outlined, tr('Confidentialité'), () => showLegalPage(context, LegalPage.privacy)),
        ],
      )))),
    );
  }
}
