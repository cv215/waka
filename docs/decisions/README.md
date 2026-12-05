# Décisions Ouimoon

15 octobre 2026 : le dépôt de travail a été identifié sous le nom `cv215/waka`. Les travaux précédents sont conservés hors de ce dépôt. Le fondateur demande l'autonomie pour les travaux gratuits, un accord avant toute dépense et la conservation des explications et des bilans.

Cas ouverts avant fonctions dependantes : achat avant premiere prestation et coordination essai (12.04-12.05) ; premiere prestation interrompue et declencheurs essai/fenetre (12.02/15.02) ; prolongation/remboursement combines (12.07). Aucune nouvelle regle commerciale inventee.

Qualifications transport/assurances, prestataires, canal Android, conservation/hebergement et sauvegarde hors PC restent a etablir avant leurs usages reels. Le depot public ne contient ni secret ni dossier personnel reel.

Architecture : serveur Spring Boot modulaire, Flutter mobile et administration Flutter web, MySQL et fichiers prives ; garde au niveau vehicule, projection des engagements sur nouvelles versions et reprises sans double effet.

29 octobre 2026, décision du fondateur sur les pièces des chauffeurs, catalogue v2 (`specifications/ouimoon_pieces_chauffeur.md`) :
- **Lancement** : taxis et voitures personnelles ensemble.
- **Taxi** : visite technique, licence de transport de première catégorie et carte bleue exigées ; assurance couvrant le transport de passagers.
- **Voiture personnelle** : ni visite technique, ni autorisation de transport demandée au chauffeur ; assurance ordinaire du véhicule acceptée. L'autorisation applicable (licence S10 ou autre) est une **obligation d'Ouimoon en tant que plateforme**, à obtenir hors du dossier chauffeur.
- **Dérogation** : un agent peut approuver un dossier incomplet, pièce par pièce, avec un motif inscrit au journal. Jamais pour l'identité ni le permis.
- **Enregistrement communal** des taxis à Yaoundé : non demandé pour l'instant.
- **Sources** : celles déjà citées [S4][S5][S6][S8]. Aucun texte officiel n'a été consulté. Une confirmation écrite du ministère des Transports et d'un assureur reste recommandée avant le lancement réel.

29 octobre 2026, décisions du fondateur sur le lancement (règle R11 dans `specifications/ouimoon_regles_adoptees.md`) :
- **Lancement** : Yaoundé, dans un cercle de 20 km choisi à sa demande ; grille **launch-v1** en vente.
- **Voyages entre villes** :
  - publiés par tout chauffeur approuvé, sans abonnement ;
  - prix par paire d'arrêts fixé par le chauffeur, au plus 10 000 F la place ; commission Ouimoon de 10 % ;
  - argent versé au chauffeur à l'embarquement ;
  - annulation par le chauffeur : sans frais ;
  - annulation par le client : gratuite jusqu'à 12 h avant le départ, puis 15 % de frais, et 30 % à moins de 3 h ; les frais sont partagés moitié-moitié.
- **Porte-monnaie rechargeable** par Mobile Money, détenu par un partenaire agréé ; à traiter avec les paiements.

30 octobre 2026 : le fondateur délègue les décisions restantes (« prends les décisions toi-même »). L'équipe retient chaque fois l'option la plus prudente, consignée dans la règle R12 :
- parrainage : saisie du code avant toute course terminée et payée ; parrainage mutuel interdit ; 5 codes erronés au plus sur 24 h ; pas de bonus sur les voyages ;
- voyages : un passager absent est traité comme une annulation tardive (30 %) ;
- abonnement : pas d'achat avant la première prestation ; une prestation interrompue ne déclenche ni l'essai ni la fenêtre de parrainage ; une période payée non commencée est remboursable ;
- données : une habilitation `PRIVACY` traite les demandes. Les durées de conservation restent à qualifier juridiquement.

21-22 novembre 2026, décisions du fondateur sur les SMS :
- **Attente levée** : le SMS des codes de connexion est repris pour la mise en ligne.
- **Orange** : les pages développeur d'Orange annoncent l'arrêt de l'API SMS Cameroun au 1er décembre 2026. Le forfait d'essai acheté vers le 16 octobre est très probablement expiré.
- **Fournisseur retenu : SmsPro** (Mediasystem SARL, Yaoundé), un seul compte pour MTN et Orange. Prix affichés le 22 novembre : 13 F le SMS jusqu'à 1 000, puis de moins en moins cher ; achat minimum de 500 SMS (6 500 F). Camtel et Nexttel ne sont pas couverts.
- **Le SMS ne sert qu'au code de connexion.** Le reste passe par l'application.
- **Aucun achat sans accord** du fondateur sur le montant. L'adaptateur est prêt et testé sans envoi réel (`backend/src/main/java/com/waka/identity/sms/smspro`).

23 novembre 2026, décision du fondateur sur la durée des connexions (`SessionPolicy.mobile()`) :
- Un code de connexion n'est demandé que sur un nouveau téléphone, après « Se déconnecter », après une réinstallation ou l'effacement des données de l'app, ou après **90 jours sans ouvrir Ouimoon**. Chaque utilisation repousse ces 90 jours.
- **Pas de reconnexion annuelle obligatoire** : le fondateur la juge inutile et gênante.
- Les agents de l'administration gardent leurs limites courtes (`AdminPolicy`) et leur application d'authentification.

23 novembre 2026, demande du fondateur : **messagerie interne** (à construire après le branchement des SMS Cooms).
- **Chauffeur et client d'une course ou d'un voyage** : fil ouvert de l'acceptation à la fin de la course, sans jamais montrer les numéros de téléphone.
- **Support Ouimoon** : un fil entre le chauffeur et les agents « Assistance » de l'administration.
- Choix prudents de l'équipe, à confirmer par le fondateur :
  - texte seulement au lancement, 500 caractères au plus, avec des réponses rapides (« J'arrive », « Je suis là ») ;
  - fil d'une course : on peut encore écrire 1 heure après la fin (objet oublié), puis lecture seule ;
  - messages lus par un agent seulement dans un incident ou une demande de support, et chaque lecture est tracée ;
  - durée de conservation à qualifier juridiquement, comme les autres données ;
  - pas de groupe entre chauffeurs (modération trop lourde).

23 novembre 2026 : **Cooms** remplace SmsPro pour les codes de connexion. SmsPro exige un NIU que le fondateur n'a pas ; Cooms demande seulement un e-mail et offre 100 SMS. Le site de Cooms n'indique ni la société ni l'adresse : c'est un risque connu, et SmsPro reste prêt dans le code. Recharges Cooms à partir de 3 000 F, seulement avec l'accord du fondateur sur le montant.

23 novembre 2026, décision du fondateur : **CamPay** devient le prestataire de paiement, car Fapshi n'a pas validé le compte réel (seule la démo reste ouverte). Fapshi et Notch Pay restent branchés en réserve.
- Contrat lu le 23 novembre dans la documentation Postman de CamPay : `collect`, `withdraw`, `transaction/{reference}`, jeton permanent, notifications signées (JWT HS256 avec la clé de webhook) et jamais renvoyées.
- CamPay évite les doublons grâce à `external_reference` : Ouimoon y met son propre identifiant et, si une réponse se perd, renvoie exactement la même demande, jamais une nouvelle.
- **À confirmer avant le passage en réel** : l'adresse de production (seule `demo.campay.net` est documentée), les frais, et les documents demandés à un particulier pour passer en réel. Un guide tiers cite le RCCM et des informations fiscales.
- **Essai de la démo CamPay du 23 novembre 2026** (numéro de test 237677777777, sans vrai argent) :
  - la démo accepte au plus **100 F** par paiement ; à 101 F et au-delà, elle répond 400 sans message. Une recharge Ouimoon commence à 500 F, donc la démo ne peut pas être essayée de bout en bout depuis l'application ;
  - un paiement de 25 F passe de `PENDING` à `SUCCESSFUL` en moins d'une minute, mais la démo renvoie `amount: "0.00"`. Ouimoon n'accepte un paiement que si CamPay confirme le montant exact : un paiement sans montant confirmé est mis en vérification, jamais crédité. **À demander à CamPay** : le vrai montant est-il renvoyé en production ?

3 décembre 2026, décision du fondateur : la marque devient **Ouimoon** (domaine `ouimoon.com`, acheté chez Cloudflare). Le nouveau nom s'applique aux écrans, au texte des SMS, aux libellés de paiement, à l'application, aux pages web et à l'administration. L'identifiant Android est `com.ouimoon.app`. Le nom choisi pour le dépôt GitHub est `cv215/ouimoon`. Les identifiants techniques existants, dont les paquets Java et les réglages `WAKA_...`, servent à la compatibilité.

3 décembre 2026, choix de l'identité mobile. La signature est le mot `ouimoon` dont les deux `o` de `moon` forment la boucle à l'infini (« ouim∞n »), sur l'écran de connexion comme à l'intro. Le croissant d'abord proposé est abandonné à la demande du fondateur. Au lancement, les deux `o` de `moon` forment une boucle à l'infini. Un zoom centre cette boucle, qui sert aussi d'icône de l'application.

3 décembre 2026, décisions du fondateur sur la **connexion avec Google** (« que tous aussi puissions se connecter par gmail ») :
- **Pour tous** : clients, chauffeurs et agents. Le numéro de téléphone reste possible.
- **Relier les deux** : un compte ouvert par numéro peut y associer son compte Google (Compte > Moyens de connexion).
- **Ajouter son numéro par SMS** : un compte ouvert par Google ajoute son numéro par code SMS avant tout retrait Mobile Money.
- Choix prudents de l'équipe : Ouimoon ne garde que l'identifiant Google du compte, ni e-mail, ni nom, ni photo ; un compte Google ou un numéro n'ouvre qu'un seul compte ; l'administration demande toujours le code de l'application d'authentification après Google. Contrat : K40 dans `specifications/ouimoon_contrats_api.md`.
- Réglages Google Cloud gratuits, faits par le fondateur : étape 10 de `mise-en-ligne/README.md`. Depuis avril 2026, Google Cloud exige la validation en deux étapes sur le compte du fondateur.
- **Pas de code par e-mail pour l'instant** (« Oui, garder Google ») : le bouton Google est plus rapide (pas de code à recopier), gratuit et sans service d'envoi d'e-mails. Une personne sans compte Google se connecte avec son numéro. À reconsidérer si des testeurs le demandent. *Remplacé le 4 décembre (K41, ci-dessous).*

4 décembre 2026, décisions du fondateur sur les **comptes par e-mail** (« je ne veux plus la création par numéro mais uniquement par adresse mail avec mot de passe ») :
- **Plus de création ni de connexion par numéro.** Un compte s'ouvre avec une adresse e-mail et un mot de passe, ou avec Google. Les routes SMS de connexion répondent 503 en production.
- **Codes par e-mail : à l'inscription et pour un mot de passe oublié** (« Inscription et oubli »). Pas de code à chaque connexion.
- **Service d'envoi : Cloudflare Email Service, payant** (formule Workers Paid, au moins 5 $ par mois, 3 000 e-mails compris, puis 0,35 $ les 1 000, prix lus le 4 décembre). L'abonnement est activé par le fondateur lui-même ; sans lui, les inscriptions par e-mail répondent 503 et Google fonctionne.
- **Numéro de retrait : jamais par SMS.** Il est enregistré avec un code envoyé à l'adresse du compte ; les retraits ne vont qu'à ce numéro, et un e-mail prévient à chaque changement.
- **Google** : une adresse Google vérifiée ouvre le compte de la même adresse ; un nouveau compte Google garde son adresse (pour recevoir les codes). Ouimoon garde l'adresse chiffrée, ni nom ni photo.
- **Administration** (« fais pareil pour le compte admin » ; « le compte admin ne puisse être créé qu'avec mon adresse mail ») : connexion par e-mail et mot de passe ou Google, puis toujours le code de l'application d'authentification. Les premiers droits ne sont donnés qu'au compte dont l'adresse vérifiée est celle du fondateur, une seule fois. Cette adresse est réglée sur le serveur (`WAKA_FOUNDER_EMAIL`), jamais écrite dans Git.
- Choix prudents de l'équipe : mot de passe d'au moins 10 caractères, refus des mots de passe courants et de l'adresse elle-même ; seule une empreinte lente est gardée ; 10 échecs en 15 minutes bloquent l'adresse pour le reste de la période ; un nouveau mot de passe ferme toutes les autres sessions ; les réponses ne disent jamais si une adresse a un compte. Contrat : K41 dans `specifications/ouimoon_contrats_api.md`.

4 décembre 2026, décisions du fondateur sur **l'équipe** (« Les postes d'équipe », « parmi les poste des admin supléant aussi », « vas'y code pour tous ») :
- **Des postes avec deux niveaux, responsable et membre** : administrateur suppléant, examinateur, service client, finances, ressources humaines, marketing, publicité, design, graphisme, audit. Chaque poste n'ouvre que les parties utiles à son travail.
- **Invitation par adresse e-mail.** La personne crée son compte Ouimoon avec cette adresse, se connecte à l'administration et reçoit son poste. **Le code à 6 chiffres est obligatoire pour tout le monde**, sans exception.
- **Le fondateur reste le seul super administrateur** et reçoit automatiquement toutes les fonctions, y compris les futures.
- **Le suppléant n'a pas accès à l'argent par défaut** (pas de réponse du fondateur sur ce point, choix prudent) ; il peut être ajouté plus tard. Le suppléant, les finances et l'audit ne se donnent que par le fondateur.
- Choix prudents de l'équipe : un responsable n'invite que des membres de son service ; les ressources humaines gèrent les autres postes sans pouvoir créer un autre responsable RH ; personne n'agit sur soi-même ni sur le fondateur ; e-mail sans lien ; 7 jours de validité ; 20 invitations par personne et par jour ; tout est inscrit au journal. Contrat : K42 dans `specifications/ouimoon_contrats_api.md`.
- **À venir (partie 2)** : médiathèque, statistiques globales, préparation des notifications (Firebase demande l'accord du fondateur).

5 décembre 2026, décisions du fondateur sur la **suppression du compte** (demandée par Google Play ; bloquant B2 de la simulation à 100 agents) :
- **Retirer d'abord** : un solde qui permet un retrait (2 000 F minimum, plus les frais) est retiré avant la suppression. Un solde plus petit peut être abandonné par écrit, au montant exact affiché ; il reste alors dans la comptabilité d'Ouimoon.
- **30 jours de délai** : le compte est fermé tout de suite (toutes les sessions se terminent), puis effacé 30 jours plus tard. Se reconnecter avant annule la suppression.
- **Demande par e-mail** (« Code envoyé au compte ») : l'agent saisit l'adresse ; Ouimoon envoie un code à 6 chiffres à cette adresse ; la personne le renvoie à l'équipe et l'agent le saisit. Le compte est alors fermé avec les mêmes règles que dans l'application. Sans le bon code, l'agent n'apprend pas si l'adresse a un compte. Après la revue de sécurité : s'il reste un petit solde, l'e-mail du code en donne le montant et renvoyer le code vaut renoncement écrit (l'agent ne saisit jamais de montant ; si le solde change, un nouveau code est envoyé) ; le code ne sert plus si le compte a changé d'adresse ; 10 codes faux au plus pour toutes les demandes en cours d'une même adresse.
- Choix prudents de l'équipe : une course, un voyage, un paiement ou un retrait en cours bloquent ; l'effacement attend si de l'argent arrive après la fermeture ou si un paiement est encore en attente chez l'opérateur ; un compte de l'équipe ne se supprime pas ; les lieux des courses, les messages des signalements, les numéros Mobile Money chiffrés et le dossier chauffeur restent sans nom ni adresse e-mail. **Leur durée de conservation reste à décider** (A04).

3 décembre 2026, décision du fondateur : **frais de retrait = prix réel de l'opérateur + 1 %**, sur les gains comme sur le crédit.
- Tarifs du compte SasPay, lus le 3 décembre (`GET /pricing/my-rates/`, tarif standard, non négocié) :
  - encaissement : 3,5 % (MTN et Orange) ;
  - versement : MTN 1,5 % + 100 F, Orange 3,2 % + 50 F.
- Avant cette décision, Ouimoon prenait 2 % sur les retraits des gains et 3 % sur ceux du crédit. Elle perdait donc de l'argent :
  - sur les petits retraits par MTN (moins de 20 000 F pour les gains, moins de 6 667 F pour le crédit) ;
  - sur tous les retraits par Orange.
- Retrait désormais, depuis les deux poches :
  - MTN : 2,5 % + 100 F ;
  - Orange : 4,2 % + 50 F ;
  - le montant est calculé exactement, puis arrondi une fois au franc supérieur.

  Un retrait ne coûte donc jamais d'argent à Ouimoon.
- **Mise à jour du même soir, pour le crédit** : un client qui dépose puis retire sans faire de course doit quand même laisser 1 % à Ouimoon, une fois payés les 3,5 % de l'encaissement. Retrait du crédit :
  - MTN : 6,5 % + 105 F ;
  - Orange : 8 % + 55 F.

  Un dépôt de 3 000 F retiré sans rouler par MTN : le client reçoit 2 718 F, Ouimoon garde 36 F. Un test vérifie chaque montant permis. Les gains gardent le prix de l'opérateur + 1 %.
- **Minimum de retrait relevé à 2 000 F** (au lieu de 500 F), sur décision du fondateur le même soir. La part fixe pèse ainsi au plus 7,5 % pour les gains. L'application explique qu'un gros retrait coûte moins cher en proportion, avec les vrais chiffres du réseau choisi.
- **Jauge du solde chez le prestataire**, demandée le même soir. L'administration montre le solde annoncé par l'API, comparé au solde de départ, et alerte sous 20 %. Chaque prestataire a sa propre jauge, et un agent FINANCE peut repartir du solde actuel après une recharge (avec un motif inscrit au journal). SasPay ne publie aucun plafond de transactions : la jauge suit donc le solde. Détails dans R14.
- Le coût prévu chez le prestataire est enregistré pour le rapprochement :
  - pour chaque paiement : 3,5 % ;
  - pour chaque retrait : son prix de versement.
- Si SasPay change ses tarifs, il faut les relire et les modifier dans `PaymentService`.

2 décembre 2026, décisions du fondateur pour le vrai test : serveur **OVH VPS-1** (environ 5,40 € par mois, sans engagement), **nom de domaine propre** (environ 10 à 15 € par an), **SasPay** pour l'argent réel, application Android **envoyée directement** aux testeurs (pas de Play Store pour le test), iPhone par la version web. Le fondateur paie ces services lui-même. Le serveur a désormais un mode production (profil `prod`) qui refuse tout substitut d'essai.

23 novembre 2026, décision du fondateur : **SasPay** devient le prestataire de paiement. MoneyFusion, CamPay, Fapshi et Notch Pay restent branchés en réserve.
- Contrat lu le 23 novembre sur docs.saspay.me : une clé secrète (`sk_test_` en bac à sable, `sk_live_` en réel), paiement `POST /payments/softpay/` (demande sur le téléphone, ou page SasPay quand `checkout_url` est rempli, par exemple Orange Money), statut `GET /payments/{id}/verify/`, retraits `POST /payouts/initialize/`, réseaux `mtn_cm` et `orange_cm`.
- **Mieux protégé que MoneyFusion** : clé contre les doublons (`Idempotency-Key`, Ouimoon y met son propre identifiant et renvoie exactement la même demande si la réponse se perd), notifications signées (HMAC-SHA256, refusées après 5 minutes), bac à sable gratuit sans papiers.
- **Choix prudents de l'équipe, à vérifier** :
  - Ouimoon demande que les frais SasPay soient pris de son côté (`DEDUCTED` pour les paiements, `ADD_ON` pour les retraits), pour que le client paie exactement le prix et que le chauffeur reçoive tout son retrait. Si le compte n'autorise pas ce choix et que le client paie plus, le paiement part en vérification, jamais crédité ;
  - SasPay exige un e-mail client qu'Ouimoon ne collecte pas : une adresse de contact fixe, choisie par le fondateur, est envoyée ;
  - **à vérifier avant le réel** : les frais pour le Cameroun (non publiés), si un particulier peut passer en réel (la documentation ne montre que des comptes d'entreprise, avec RCCM), et si MTN ou Orange Cameroun demandent un code à usage unique.

23 novembre 2026, décision du fondateur : **MoneyFusion** remplace CamPay, car CamPay exige une entreprise immatriculée (RCCM) pour passer en réel. CamPay, Fapshi et Notch Pay restent branchés en réserve.
- Lu le 23 novembre sur moneyfusion.net (FAQ) : un particulier peut utiliser MoneyFusion, sans entreprise. Cameroun : MTN et Orange, 3 % de frais affichés (page des tarifs). Codes de retrait lus dans `GET /api/v1/withdraw/methods` : pays `cm`, `mtn-cm`, `orange-cm`, monnaie XAF.
- Contrat lu dans docs.moneyfusion.net : le paiement renvoie une **page de paiement** que l'application ouvre ; le statut se lit avec `paiementNotif/{token}` (`pending`, `paid`, `failure`, `no paid`) ; les retraits utilisent la clé privée `moneyfusion-private-key`.
- **Pas de mode d'essai** : tout essai prend du vrai argent. **Pas d'adresse IP variable** : seules les adresses déclarées dans l'application MoneyFusion sont acceptées. Le serveur de production devra avoir une IP fixe.
- **Choix prudents d'Ouimoon, à vérifier au premier vrai paiement** :
  - aucune signature sur les notifications : une notification n'est qu'une raison de revérifier chez MoneyFusion ;
  - pas de clé contre les doublons : si la réponse de création se perd, aucune page n'a été montrée, donc la recharge est notée échouée ; un retrait dont la réponse se perd reste en attente, jamais remboursé avant vérification par les finances ;
  - `no paid` reste en attente (la page n'est peut-être pas encore utilisée), seul `failure` vaut échec ;
  - MoneyFusion ne renvoie pas la monnaie : l'application étant camerounaise, le montant est compris en XAF. Le montant lu est `Montant` ; s'il ne correspond pas exactement au prix (par exemple s'il est donné après frais), le paiement part en vérification, jamais crédité. **À vérifier sur le premier paiement réel.**
