import 'package:flutter/material.dart';

import '../../../core/presentation/ouimoon_photo.dart';
import '../../../core/presentation/waka_theme.dart';
import '../../../core/presentation/language_choice.dart';

/// « Guide du chauffeur » (founder, 7 December 2026: « un guide complet jusqu’à la réservation » inside Ouimoon
/// Chauffeur). Static and offline: it reads nothing and creates nothing. Every figure comes from the adopted rules
/// (R04, R06, R11, R13 to R15) and the screens' own words; a rule change updates this page in the same change.
class DriverGuidePage extends StatelessWidget {
  const DriverGuidePage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    var number = 0;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Guide du chauffeur'))),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 32), children: [
              OuimoonPhoto('chauffeur.webp', height: 170, alignment: Alignment(0, -0.2),
                  caption: tr('De l’inscription à ta première course')),
              const SizedBox(height: 16),
              Text(tr('Toutes les étapes, dans l’ordre. Touche une étape pour la lire.'), style: theme.textTheme.bodyLarge),
              for (final chapter in driverGuide) ...[
                const SizedBox(height: 24),
                Semantics(header: true, child: Text(chapter.title, style: theme.textTheme.titleLarge)),
                const SizedBox(height: 8),
                for (final step in chapter.steps) _StepTile(number: ++number, step: step),
              ],
              const SizedBox(height: 24),
              Text(tr('Ouimoon roule pour l’instant à Yaoundé. Les voyages relient les villes du Cameroun.'),
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _StepTile extends StatelessWidget {
  const _StepTile({required this.number, required this.step});
  final int number;
  final GuideStep step;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OuimoonRadius.medium),
          side: BorderSide(color: scheme.outlineVariant)),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        leading: ExcludeSemantics(child: CircleAvatar(
          radius: 16,
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          child: Text('$number', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
        )),
        title: Row(children: [
          ExcludeSemantics(child: Icon(step.icon, size: 22, color: scheme.onSurfaceVariant)),
          const SizedBox(width: 10),
          Expanded(child: Text(step.title, style: theme.textTheme.titleMedium)),
        ]),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line in step.lines)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(
                  padding: const EdgeInsets.only(top: 9, right: 10),
                  child: ExcludeSemantics(child: Container(width: 5, height: 5,
                      decoration: BoxDecoration(color: scheme.onSurface, shape: BoxShape.circle))),
                ),
                Expanded(child: Text(line, style: theme.textTheme.bodyLarge)),
              ]),
            ),
        ],
      ),
    );
  }
}

class GuideChapter {
  const GuideChapter(this.title, this.steps);
  final String title;
  final List<GuideStep> steps;
}

class GuideStep {
  const GuideStep(this.icon, this.title, this.lines);
  final IconData icon;
  final String title;
  final List<String> lines;
}

/// The guide's text, kept apart so that a test can read it whole.
List<GuideChapter> get driverGuide => <GuideChapter>[
  GuideChapter(tr('Avant de conduire'), [
    GuideStep(Icons.person_add_alt_1_outlined, tr('Crée ton compte'), [
      tr('Ouvre Ouimoon Chauffeur et touche « Créer un compte », avec ton adresse e-mail ou ton compte Google.'),
      tr('Avec ton adresse e-mail, ton compte s’ouvre tout de suite, sans code. Mot de passe oublié : « Mot de passe oublié ? » t’envoie un code par e-mail.'),
      tr('Choisis un mot de passe d’au moins 10 caractères, puis écris ton prénom et ton nom. Tes clients ne voient que ton prénom.'),
      tr('Le même compte marche aussi dans l’application Ouimoon, pour commander une course.'),
    ]),
    GuideStep(Icons.local_taxi_outlined, tr('Choisis Taxi ou Particulier'), [
      tr('Va dans Compte, puis « Devenir chauffeur ». Un seul profil à la fois.'),
      tr('Taxi : sans abonnement.'),
      tr('Particulier : un essai gratuit, puis 3 000 F pour 30 jours (voir l’étape « Ton accès de particulier »).'),
      tr('Plus tard, tu peux changer de situation sans nouveau compte. Ton profil actuel reste actif pendant l’examen du nouveau dossier.'),
    ]),
    GuideStep(Icons.directions_car_outlined, tr('Décris ton véhicule'), [
      tr('Le dossier se fait en 4 étapes : véhicule, photos, pièces, envoi. Tu peux t’arrêter et reprendre plus tard.'),
      tr('Indique la marque, le modèle, l’année, la couleur et l’immatriculation.'),
      tr('Indique la capacité totale autorisée (chauffeur compris) et les places passagers proposées : 5 au maximum.'),
      tr('Dis si tu es titulaire du véhicule ou si tu as un droit de l’utiliser.'),
    ]),
    GuideStep(Icons.photo_camera_outlined, tr('Prends les six photos'), [
      tr('Avant, arrière avec la plaque lisible, côté gauche, côté droit, intérieur avant et intérieur arrière.'),
      tr('Le même véhicule sur les six photos, en entier, de préférence en plein jour.'),
    ]),
    GuideStep(Icons.folder_outlined, tr('Ajoute tes pièces'), [
      tr('Pour tous : carte nationale d’identité ou passeport, permis de conduire de la catégorie du véhicule, carte grise et attestation d’assurance en cours de validité.'),
      tr('Pour un taxi, en plus : certificat de visite technique, licence de transport de première catégorie et carte bleue du taxi.'),
      tr('Si le véhicule n’est pas à ton nom : l’autorisation écrite et signée du propriétaire.'),
      tr('Touche « Photographier » ou « Choisir une image », puis indique la date de fin de validité si la pièce en a une.'),
      tr('Une pièce déjà acceptée et encore valable est reprise : tu n’as pas à la renvoyer.'),
    ]),
    GuideStep(Icons.videocam_outlined, tr('Fais ta vidéo d’identité'), [
      tr('Entre 4 et 20 secondes : ton visage dans le cadre du haut, le recto de ta carte d’identité dans le cadre du bas.'),
      tr('Mets-toi dans un endroit bien éclairé, sans lunettes de soleil ni casquette. Le son n’est pas enregistré.'),
      tr('La vidéo est gardée chiffrée et effacée 30 jours après la décision.'),
    ]),
    GuideStep(Icons.send_outlined, tr('Envoie ton dossier'), [
      tr('À la dernière étape, touche « Envoyer mon dossier ».'),
      tr('Il te manque une photo ou une pièce ? Ce n’est pas grave : pour chacune, choisis « Je ne l’ai pas » ou « Je ne peux pas maintenant ». L’agent le verra en examinant ton dossier.'),
      tr('Un agent l’examine. S’il demande une correction, le motif s’affiche : corrige, puis renvoie.'),
      tr('Une fois ton dossier approuvé, Compte affiche « Mon profil chauffeur ».'),
    ]),
  ]),
  GuideChapter(tr('Conduire en ville'), [
    GuideStep(Icons.my_location_outlined, tr('Autorise ta position'), [
      tr('Ta position est obligatoire pour conduire : elle sert à te proposer les clients proches et à les guider jusqu’à toi.'),
      tr('Touche « Autoriser la position ». Si la localisation du téléphone est éteinte, touche « Activer la localisation ».'),
      tr('Sans ta position, Voyages, Activité et Compte restent ouverts.'),
    ]),
    GuideStep(Icons.power_settings_new, tr('Passe en ligne'), [
      tr('Touche le gros bouton « En ligne ». Pour t’arrêter, touche « Passer hors ligne ».'),
      tr('« Où vas-tu ? » est facultatif. Avec une direction, tu reçois seulement des clients en partagé, à 10 minutes au plus, qui vont dans ton sens.'),
      tr('Sans direction, tu fais une course à la fois, en partagé ou en VIP (la voiture entière pour un seul client).'),
      tr('Hors ligne, « Me prévenir des courses près de moi » t’envoie une notification quand un client cherche près de l’endroit où tu t’es arrêté.'),
    ]),
    GuideStep(Icons.notifications_active_outlined, tr('Accepte une course'), [
      tr('Une proposition montre le mode (partagé ou VIP), les places, le prix, ta part, le temps de route jusqu’au client et le détour.'),
      tr('Tu as 30 secondes : « Accepter » ou glisse vers la droite ; « Refuser » ou glisse vers la gauche.'),
      tr('Un client refusé peut te revenir une minute plus tard s’il cherche encore.'),
      tr('En rouge sur la carte : un client proche, hors de ton chemin. Tu peux le prendre si tu le veux.'),
    ]),
    GuideStep(Icons.navigation_outlined, tr('Va chercher le client'), [
      tr('Après ton accord, le client a 3 minutes pour payer. Attends le message « Course payée : rends-toi au point de départ ».'),
      tr('« Google Maps » ou « Waze » ouvre le guidage, gratuit, avec le point de départ déjà rempli.'),
      tr('Tu vois le prénom du client, rien d’autre.'),
      tr('Une fois sur place, touche « Je suis arrivé au départ ».'),
    ]),
    GuideStep(Icons.pin_outlined, tr('Fais monter le client'), [
      tr('Demande au client son code à 6 chiffres, affiché sur son téléphone, et saisis-le. Sans le bon code, la course ne commence pas.'),
      tr('Après 5 minutes d’attente au point de départ, tu peux déclarer « Client absent ». Le client est remboursé.'),
      tr('Trop de codes faux bloquent l’embarquement : contacte alors l’assistance Ouimoon.'),
    ]),
    GuideStep(Icons.flag_outlined, tr('Termine la course'), [
      tr('Conduis le client jusqu’à l’arrivée, puis touche « Terminer la course ».'),
      tr('Ta part arrive tout de suite dans tes gains : Compte, puis « Mon argent ».'),
      tr('Un souci pendant la course : touche « Signaler un problème ».'),
    ]),
  ]),
  GuideChapter(tr('Voyages entre villes'), [
    GuideStep(Icons.route_outlined, tr('Publie un voyage'), [
      tr('Dans l’onglet Voyages, touche « Publier un voyage » : départ, escales s’il y en a, arrivée, avec la date et l’heure de chaque arrêt.'),
      tr('Fixe un prix par place pour chaque trajet possible entre tes arrêts, de 1 à 10 000 F.'),
      tr('Aucun abonnement n’est demandé pour les voyages. Ouimoon garde 10 % du prix.'),
    ]),
    GuideStep(Icons.how_to_reg_outlined, tr('Embarque tes passagers'), [
      tr('Au départ, demande à chaque passager son code à 6 chiffres. Seul un passager qui a payé peut embarquer.'),
      tr('Tu es payé à l’embarquement de chaque passager.'),
      tr('Un passager absent se déclare après l’heure prévue à son arrêt : 30 % du prix sont retenus, dont la moitié pour toi.'),
      tr('Si un passager annule moins de 12 h avant le départ, 15 % sont retenus (30 % à moins de 3 h), dont la moitié pour toi.'),
      tr('Si tu annules ton voyage, chaque passager est remboursé en entier.'),
    ]),
  ]),
  GuideChapter(tr('Ton argent et ton accès'), [
    GuideStep(Icons.payments_outlined, tr('Ce que tu gagnes'), [
      tr('Le client paie par MTN Mobile Money, Orange Money ou son crédit Ouimoon. Jamais d’espèces.'),
      tr('Ta part est affichée avant que tu acceptes. Par exemple : pour une place à 600 F, ta part est de 540 F ; pour un VIP à 7 500 F, elle est de 6 750 F.'),
      tr('Taxi et particulier ont les mêmes prix et la même commission.'),
    ]),
    GuideStep(Icons.account_balance_wallet_outlined, tr('Retire ton argent'), [
      tr('Dans « Mon argent », touche « Retirer vers mon numéro » : de 2 000 à 200 000 F, seulement vers ton numéro de retrait.'),
      tr('Ce numéro s’ajoute dans Compte, puis « Moyens de connexion ».'),
      tr('Frais sur les gains : MTN 2,5 % + 100 F, Orange 4,2 % + 50 F. Ils s’affichent avant que tu confirmes.'),
      tr('Un gros retrait coûte moins cher en proportion : retirer 10 000 F par MTN coûte 350 F.'),
    ]),
    GuideStep(Icons.event_available_outlined, tr('Ton accès de particulier'), [
      tr('Après l’approbation, un accès provisoire te permet de faire ta première course.'),
      tr('Ta première course terminée et payée lance ton essai gratuit : 7 jours.'),
      tr('Ensuite, 3 000 F pour 30 jours, depuis « Mon accès chauffeur ». Rien n’est renouvelé sans toi.'),
      tr('Le taxi n’a pas d’abonnement, et les voyages n’en demandent jamais.'),
    ]),
  ]),
];
