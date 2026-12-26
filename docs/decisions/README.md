# Décisions Ouimoon

15 octobre 2026 : le dépôt de travail a été identifié sous le nom `cv215/waka`. Les travaux précédents sont conservés hors de ce dépôt. Le fondateur demande l'autonomie pour les travaux gratuits, un accord avant toute dépense et la conservation des explications et des bilans.

Cas ouverts avant fonctions dependantes : achat avant premiere prestation et coordination essai (12.04-12.05) ; premiere prestation interrompue et declencheurs essai/fenetre (12.02/15.02) ; prolongation/remboursement combines (12.07). Aucune nouvelle regle commerciale inventee.

Qualifications transport/assurances, prestataires, canal Android, conservation/hebergement et sauvegarde hors PC restent a etablir avant leurs usages reels. Le depot public ne contient ni secret ni dossier personnel reel.

Architecture : serveur Spring Boot modulaire, Flutter mobile et administration Flutter web, MySQL et fichiers prives ; garde au niveau vehicule, projection des engagements sur nouvelles versions et reprises sans double effet.

29 octobre 2026, décision du fondateur sur les pièces des chauffeurs, catalogue v2 (`specifications/ouimoon_pieces_chauffeur.md`) :
- **Lancement** : taxis et voitures personnelles ensemble.
- **Taxi** : visite technique, licence de transport de première catégorie et carte bleue exigées ; assurance couvrant le transport de passagers.
- **Voiture personnelle** : ni visite technique, ni autorisation de transport demandée au chauffeur ; assurance ordinaire du véhicule acceptée. L'autorisation applicable (licence S10 ou autre) est une **obligation d'Ouimoon en tant que plateforme**, à obtenir hors du dossier chauffeur.
- **Dérogation** : un agent peut approuver un dossier incomplet, pièce par pièce, avec un motif inscrit au journal. Jamais pour l'identité ni le permis. Élargie le 16 décembre 2026 : voir K57.
- **Enregistrement communal** des taxis à Yaoundé : non demandé pour l'instant.
- **Sources** : celles déjà citées [S4][S5][S6][S8]. Aucun texte officiel n'a été consulté. Une confirmation écrite du ministère des Transports et d'un assureur reste recommandée avant le lancement réel.

29 octobre 2026, décisions du fondateur sur le lancement (règle R11 dans `specifications/ouimoon_regles_adoptees.md`) :
- **Lancement** : Yaoundé, dans un cercle de 20 km choisi à sa demande ; grille **launch-v1** en vente. **Depuis le 11 décembre 2026** : courses en ville dans **tout le Cameroun, et seulement au Cameroun** (frontière Natural Earth, tolérance de 1,2 km), voir R11.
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
- 5 décembre 2026, décision du fondateur sur **les examinateurs** (« Vous, puis le chef examinateur ») : seul le fondateur nomme, change ou retire le responsable examinateur ; les examinateurs membres le sont par le fondateur ou par un responsable examinateur, jamais par les RH ni par le suppléant ; les examinateurs déjà nommés restent en place. Contrat : K42.

5 décembre 2026, décisions du fondateur sur la **suppression du compte** (demandée par Google Play ; bloquant B2 de la simulation à 100 agents) :
- **Retirer d'abord** : un solde qui permet un retrait (2 000 F minimum, plus les frais) est retiré avant la suppression. Un solde plus petit peut être abandonné par écrit, au montant exact affiché ; il reste alors dans la comptabilité d'Ouimoon.
- **30 jours de délai** : le compte est fermé tout de suite (toutes les sessions se terminent), puis effacé 30 jours plus tard. Se reconnecter avant annule la suppression.
- **Demande par e-mail** (« Code envoyé au compte ») : l'agent saisit l'adresse ; Ouimoon envoie un code à 6 chiffres à cette adresse ; la personne le renvoie à l'équipe et l'agent le saisit. Le compte est alors fermé avec les mêmes règles que dans l'application. Sans le bon code, l'agent n'apprend pas si l'adresse a un compte. Après la revue de sécurité : s'il reste un petit solde, l'e-mail du code en donne le montant et renvoyer le code vaut renoncement écrit (l'agent ne saisit jamais de montant ; si le solde change, un nouveau code est envoyé) ; le code ne sert plus si le compte a changé d'adresse ; 10 codes faux au plus pour toutes les demandes en cours d'une même adresse.
- Choix prudents de l'équipe : une course, un voyage, un paiement ou un retrait en cours bloquent ; l'effacement attend si de l'argent arrive après la fermeture ou si un paiement est encore en attente chez l'opérateur ; un compte de l'équipe ne se supprime pas ; les lieux des courses, les messages des signalements, les numéros Mobile Money chiffrés et le dossier chauffeur restent sans nom ni adresse e-mail. **Leur durée de conservation reste à décider** (A04).

5 décembre 2026, choix prudents de l'équipe pour **les bonus de parrainage**, désormais versés à la fin d'une course en ville payée (défaut E2 de la simulation : ils ne l'étaient jamais) : un parrain dont le compte n'est pas actif (en cours de suppression, supprimé ou désactivé) ne reçoit rien, pas plus qu'un parrain qui est le client ou le chauffeur de la course, et sa part reste à Ouimoon ; les 12 mois de la fenêtre se comptent sur le calendrier de Douala, à partir de la première prestation terminée et payée du filleul dans n'importe quel rôle ; seuls les deux montants sont gardés sur la course, sans le nom du parrain, que le grand livre suffit à retrouver ; le parrain ne voit que le total reçu et le nombre de courses qui l'ont payé, avec la ligne « Bonus de parrainage » dans son historique (contrat : K22, K28, K31 et K33 dans `specifications/ouimoon_contrats_api.md`).

6 décembre 2026, choix prudents de l'équipe après la revue des bonus de parrainage : une course entièrement gratuite pour le client ne verse aucun bonus (R05 ; les offres actuelles laissant toujours au moins 100 F à payer, ce cas ne se produit pas aujourd'hui), un parrain ne peut plus être rattaché pendant une prestation payée pas encore finie, première course comprise, puisque sa fin le paierait aussitôt (`WINDOW_CLOSED`), et la ligne « Bonus de parrainage » de l'historique ne montre que le jour, jamais l'heure, pour que le parrain ne reconnaisse pas la course de son filleul (contrat : K22, K28 et K33).

5 décembre 2026, décisions du fondateur sur **les problèmes et les litiges de paiement** (défauts E1 et E5 de la simulation à 100 agents ; « C'est spécifiquement pour les litiges financiers concernant le paiement de la course que je veux limiter », « Du chauffeur s'il est en tort ») : un problème se signale aussi sur une course en ville, et seule la contestation du paiement est limitée (depuis Activité, dans les 48 heures, avec un récit détaillé, au moins 30 caractères selon le choix de l'équipe, et au plus 3 par mois) ; un remboursement, jamais plus que ce que le client a payé, est pris sur les gains du chauffeur s'il est en tort (sur ses prochaines courses s'il a déjà tout retiré), sinon payé par Ouimoon, et choix prudent de l'équipe, il n'est versé qu'après l'accord de la finance, jamais par l'agent qui l'a décidé ni par une partie (contrat : K30 et K47 dans `specifications/ouimoon_contrats_api.md`).

6 décembre 2026, décisions du fondateur (formulaire de questions) :
- **Prix des courses en ville au-delà de 17,9 km** (« Valider la grille ») : la grille va jusqu'à 30 km de route, par tranches de 1 100 m qui ajoutent chacune 65 F par place ; le VIP vaut 12,5 places, mêmes arrondis, commission calculée comme avant. Grille validée par le fondateur, version `launch-v2` (R04) : le serveur a recalculé les onze nouvelles tranches avec ses formules, sans écart avec le tableau. Au-delà de 30 000 m : 422 `DISTANCE_OUT_OF_RANGE`.
- **Budget d'e-mails** (« Garder 1 000 par jour, permettre depuis l'admin de le passer au-dessus en cas de besoin et qu'une alerte soit générée le cas échéant, et un autre que l'admin peut le faire si l'admin a transmis les droits bien sûr », « 10 000 par jour au plus, et une alerte remonte à moi pour me dire qui l'a fait monter et à combien », « Durée choisie à chaque fois ») : nouvelle fonction `EMAIL_BUDGET`, que seul le fondateur donne ; hausse de 1 001 à 10 000 par jour pour 24 heures, 7 jours ou 30 jours ; e-mail au fondateur à chaque hausse et fin anticipée, et à 80 % puis 100 % de la limite (K48). Choix de l'équipe : une hausse reste en vigueur quand la fonction est retirée à celui qui l'a faite, jusqu'à sa fin ou jusqu'à ce qu'un titulaire l'arrête.
- **Bonus de parrainage** : retirés avec les règles des gains (dès 2 000 F, frais en plus), sans changement ; pas de rattrapage des courses déjà finies ; « Reprendre si tout remboursé » : quand une course est remboursée en entier après un litige, les bonus versés sur elle sont repris, et un remboursement partiel ne change rien (K22, K33). Les voyages ne versant pas de bonus (R12), rien n'est repris sur une place.

6 décembre 2026, décisions du fondateur sur **les bonus de parrainage et le délai de contestation** (revue 5, M4 : un bonus repris après un retrait faisait passer les gains sous zéro et bloquait la suppression du compte ; formulaire de questions vers 10 h) :
- **Délai pour contester le paiement d'une course en ville** (« on va passer à 1 h minimum et 4 h maximum », « Réglable de 1 à 4 h ») : de 1 à 4 heures entières, 4 au départ, réglé par le super administrateur seulement ; chaque course garde le délai en vigueur à sa fin ; les courses déjà finies gardent 48 heures ; les places de voyage gardent 48 heures après l'embarquement (contrat : K36, K47, K49).
- **Décision sous 24 heures** (« Alertes, puis toi ») : alerte de l'équipe dans l'administration à 12 heures, e-mail récapitulatif au fondateur au-delà de 24 heures, au plus un par heure, sans nom ni montant, hors budget d'e-mails ; aucune contestation ne se ferme seule (K47).
- **Bonus validé puis versé** (« sans signalement sur une course, le solde de parrainage est validé après 4 h », « ses paiements en attente sont visibles tous ensemble à partir de 00 h », « Versé le mardi à 0 h ») : le bonus est retenu à la fin de la course, acquis une fois le délai passé sans contestation (ou la contestation décidée sans remboursement total), puis versé au premier minuit de Douala (remplacé le même jour par « Tout le jour versé à 4 h », plus haut) ; un remboursement total avant le versement l'annule ; le parrain voit seulement le total en attente des jours précédents et l'heure du prochain versement (K22).
- Choix de l'équipe : la reprise après un versement reste comme filet de sécurité, jamais au-delà des gains du parrain, le reste étant une perte d'Ouimoon inscrite au journal ; un journal par bonus versé (les deux bonus d'une course peuvent être versés à des nuits différentes) ; un parrain dont le compte est en cours de suppression ou désactivé garde son bonus retenu jusqu'au retour de son compte, et le bonus d'un compte effacé reste à Ouimoon ; la tâche de versement passe au démarrage puis chaque minute et rattrape un versement manqué (à 4 h depuis la revue 7).

16 décembre 2026, décisions du fondateur sur **le prix du VIP** :
- **VIP proche de Yango** (« je penses qu'il faudrai monter le prix des vip à 3,8 fois le prix d'une place », puis « fais en sorte d'etre très proche de yango quand meme », et par formulaire « yango plus 100 frs ou meme plus 300 frs max sur certaines courses ») : version `launch-v4`, migration V83. Le VIP vaut le prix calculé de Yango plus 100 F, jusqu'à 300 F de plus sur les longs trajets, et jamais plus de 3,8 places. À 4,5 km, 950 F au lieu de 800 F ; le chauffeur reçoit 827 F au lieu de 697 F. Cette décision remplace « 50 à 100 F sous Yango » du 15 décembre, plus bas.
- **Bonus des parrains en partagé** (« baisse les sommes pris par les parrains ouimoon doit le plus gagner », puis par formulaire « 5 F et 2 F (Recommandé) ») : 5 F par place pour le parrain du client et 2 F pour celui du chauffeur, au lieu de 10 F et 5 F, dans la même version `launch-v4`. En VIP, « Garder 20 F et 10 F ». Le client paie le même prix et le chauffeur reçoit la même part ; la différence reste à Ouimoon.
- Sans changement : le prix des places, le choix laissé au client et le conseil « Moins cher pour ton groupe », qui compare les deux prix.
- Choix de l'équipe : les paliers de 100, 150, 200, 250 et 300 F selon la distance, et l'arrondi à 50 F ; un devis ou une course déjà faits gardent leur prix.

15 décembre 2026, décisions du fondateur sur **les prix des courses en ville** (« il faut baisser les prix c'est trop aggressif et pour les courses vip faut baisser comme sur yango et fait meme moin que yango », puis formulaire de questions) :
- **Grille** (« Grille 1 : 320 F / 800 F (Recommandé) ») : version `launch-v3`, mêmes tranches et prix plus bas ; à 4,5 km, 320 F la place au lieu de 430 F et 800 F le VIP au lieu de 5 375 F (R04).
- **Prix VIP** (« montons à 3,5 si ca reste inferieur si non le max tant que c'est inférieur de 50frs ou 100frs en dessous de celui de yango ») : fin des 12,5 places. Le prix est écrit dans chaque tranche, 50 à 100 F sous le tarif Éco maximal calculé d'après les pages officielles de Yango à Yaoundé et Douala, lues le 15 décembre 2026. Le plafond de 3,5 places n'est jamais atteint.
- **Bonus de parrainage en VIP** (« 20 F et 10 F (Recommandé) ») : 20 F pour le parrain du client et 10 F pour celui du chauffeur, au lieu de 100 F et 50 F, car la commission du VIP est passée de 608 F à 103 F à 4,5 km. Rien ne change en partagé.
- **Groupes** (« Conseiller le VIP (Recommandé) ») : à partir de trois places, la voiture entière coûte moins que les places ; l'application le dit et laisse le client choisir.
- Choix de l'équipe : un devis ou une course faits sur `launch-v1` ou `launch-v2` gardent leur prix, leur commission et leurs bonus ; la migration V80 n'écrit dans aucune ancienne grille.

15 décembre 2026, décisions du fondateur sur **les courses que personne ne ferme** (« Oui, corrige », puis formulaire de questions) :
- **Client à bord, chauffeur qui oublie « Terminer »** (« Rappel, puis fin à 2 h (Recommandé) ») : 15 minutes après l'arrivée prévue, le chauffeur reçoit un rappel ; 2 heures après l'arrivée prévue, la course se termine seule. Le chauffeur reçoit sa part, le client est prévenu et son délai pour contester (4 heures aujourd'hui) commence à cette fermeture.
- **Course payée, client jamais monté, personne n'annule** (« Rembourser à 2 h (Recommandé) ») : 2 heures après le paiement, la course s'annule seule. Le client récupère tout ce qu'il a payé dans son crédit Ouimoon, le chauffeur ne reçoit rien, les deux sont prévenus. Le code du client reste la preuve de la montée : un chauffeur qui transporte quelqu'un sans entrer son code n'est pas payé.
- **Rappel du code** (« oui mais apres 5min ») : 5 minutes après le paiement, si le code n'est pas entré, le chauffeur reçoit un seul rappel. À ce moment-là il est parfois encore en route : le texte lui dit donc d'entrer le code dès que le client monte.
- **Signalement sans réponse** (« Attendre l'assistance (Recommandé) ») : si le client ou le chauffeur a signalé un problème sur la course et que l'assistance n'a pas répondu, rien ne se ferme ni ne se rembourse tout seul. Après la réponse, la course se ferme au passage suivant et le client garde ses 4 heures pour contester. Chacun peut toujours terminer ou annuler lui-même comme d'habitude.
- **Alertes** : le chauffeur est prévenu quand son client a payé ou annulé ; le client, quand son chauffeur annule ou le déclare absent. Même chose pour un voyage : réservation payée, voyage annulé par le chauffeur. Toutes sans sonnerie, seules les quatre alertes de course déjà choisies sonnent.
- **Voyages** : « Absent » et « Annuler » demandent une confirmation avant d'agir.
- **En ville aussi** (« Oui, ajoute ») : « Client absent » et « Annuler cette course », du côté du chauffeur, demandent la même confirmation, avec le prénom du client. Si la course s'est terminée pendant que la question était ouverte, rien n'est envoyé au serveur.
- **Gain affiché** (« Oui, corrige ») : sur une course annulée, non payée à temps ou sans son client, la carte du chauffeur écrit « aucun gain » au lieu de « tu gagnes … F ». Aucun versement ne change : le serveur rendait déjà tout au client.
- Choix de l'équipe : l'arrivée prévue est l'heure de montée plus le trajet à 25 km/h (la vitesse déjà montrée au client) ; les 2 heures après le paiement se comptent depuis la fin des 3 minutes données pour payer, donc 3 minutes plus tard au plus ; une course remboursée ainsi porte l'état « annulée par le chauffeur » avec la marque `closed_by_system` (migration V82), car les applications déjà installées ne connaissent pas d'autre état ; une course dont le partage ne peut pas être calculé ne bouge pas, et son numéro est écrit dans le journal du serveur avec la raison, une fois par heure, jusqu'à ce que quelqu'un la répare.

6 décembre 2026, décision du fondateur après la revue 7 **des versements** (formulaire de questions) :
- **Versement des bonus à 4 h** (« Tout le jour versé à 4 h ») : les bonus retenus d'une journée de Douala sont tous versés ensemble le lendemain à 4 h (03:00 UTC), quand plus aucune course de cette journée n'est dans son délai de contestation (4 heures au plus) ; seuls attendent le 4 h suivant ceux qu'une contestation retient encore (ouverte, contestée, décidée après 4 h, ou avec un remboursement en attente de la finance). Une course finie lundi à 10 h et une autre lundi à 23 h 30 sont en attente ensemble dès minuit et versées ensemble mardi à 4 h ; une contestation décidée mardi à 10 h est versée mercredi à 4 h. Ni le total en attente ni le versement ne disent donc l'heure d'une course. `nextPayoutAt` donne le prochain 4 h. Cette décision remplace « Versé le mardi à 0 h » (versement au premier minuit après le délai, plus bas) (R05, K22, K49).
- Choix de l'équipe après la même revue (0 critique, 1 élevée, 3 moyennes, 6 basses ; corrections du serveur) :
  - les messages d'un incident sont bornés : 1 000 caractères et 2 000 octets par texte (422 `TEXT_TOO_LONG`), 32 000 octets de texte par incident, 20 décisions au plus par incident (422 `MESSAGE_LIMIT_REACHED`) ; une contestation n'est jamais refusée (K47) ;
  - le versement ne paie jamais un bonus dont la course est en cours d'écriture (signalement, décision, remboursement) : il attend le passage suivant ; un signalement qui a attendu le versement relit l'heure et trouve son délai passé (K22) ;
  - budget d'e-mails : au plus 10 000 e-mails ordinaires sur 24 heures, quelles que soient les hausses et leurs fins, et la part d'une adresse réseau n'est jamais remise à zéro (K48) ;
  - un résumé des contestations en attente qui n'a pas pu partir est retenté 5 minutes plus tard (K47) ;
  - les routes de l'administration ne répondent qu'aux origines de l'administration (nouveau réglage `WAKA_ADMIN_ORIGINS`, à défaut `https://admin.…` et les adresses locales), jamais à la version web de l'application (K02) ;
  - l'écran de parrainage compte ce que le parrain garde d'un bonus repris en partie (K22).

6 décembre 2026, décision du fondateur après la revue 8 **des corrections** (formulaire de questions, M-1) :
- **Décision définitive** (« 20e décision définitive ») : « Après 20 décisions, une nouvelle contestation est refusée avec ce message : « Cette décision est définitive : l'assistance a déjà répondu 20 fois. Tu peux écrire au support par e-mail. » et aussi la personne en charge peut clôturer définitivement aussi, même au bout d'une seule ou de 2 ». La 20e décision clôt donc toujours l'incident, et l'agent peut le clore à n'importe quelle décision, avec les mêmes droits et le même journal que les autres décisions (jamais sur un incident où il est partie) ; après une décision définitive, ni contestation, ni réponse, ni nouvelle décision (409 `DECISION_FINAL`). Un incident ne reste donc plus contesté sans décision possible. Migration V57 (K47).
- Choix de l'équipe pour la même décision : la finance règle encore le remboursement demandé par une décision définitive ; un refus de la finance laisse alors l'incident clos, la personne pouvant écrire au support par e-mail.
- **Après une décision définitive sur le paiement** (formulaire de questions, exemple : Amina conteste, l'agent rend une décision définitive, puis Paul, le chauffeur de la même course, ouvre son propre signalement) : « Plus d'argent, le reste oui ». Choix vu par le fondateur : « Après une décision définitive, personne ne peut plus contester l'argent de cette course. Le client comme le chauffeur peuvent encore signaler autre chose, par exemple un objet oublié, un comportement ou un problème de sécurité, car ces signalements doivent toujours rester possibles. » Mise en œuvre (K47) : une nouvelle contestation de paiement de la réservation est refusée (`PAYMENT_DECISION_FINAL`), les autres contestations de paiement de la réservation se ferment avec la décision définitive sans plus aucun remboursement, et seule une décision définitive sur une contestation de paiement ferme le paiement.

6 décembre 2026, choix de l'équipe après la revue 8 **des corrections** (0 critique, 0 élevée, 2 moyennes, 4 basses) :
- les 32 000 octets de texte d'un incident sont répartis : 12 000 pour le client, 12 000 pour le chauffeur, 8 000 pour l'équipe, pour qu'une part pleine ne fasse taire personne d'autre ; les tailles maximales des réponses ne changent pas (K47) ;
- l'administration attend la liste des incidents jusqu'à 73 secondes (8 s plus son plafond lu à 256 Kio/s), les autres réponses gardant 10 s ;
- l'écran du budget d'e-mails reçoit `ordinaryLeft24h` et dit quand le plafond de 10 000 sur 24 heures est atteint, sans proposer de hausse inutile (K48) ;
- risque accepté : ce plafond de 24 heures est compté en mémoire, remis à zéro par un redémarrage et propre à chaque serveur ; à garder en base s'il y a un jour plusieurs serveurs (K48).

6 décembre 2026, choix de l'équipe après la revue 5 du **budget d'e-mails** (aucune faille critique ni élevée ; contrat : K42, K48) : un membre retiré de l'équipe perd aussi les fonctions données directement par les habilitations, comme `EMAIL_BUDGET`, ses sessions et son application d'authentification ; un code de suppression de compte prend d'abord sa réserve, et à la fin d'une hausse les compteurs repartent de zéro, pour que ni les codes de connexion ni ceux de suppression ne soient coupés ; le fondateur est aussi prévenu quand une hausse arrive à son terme ; l'alerte « limite atteinte » part dès que les codes de connexion et d'inscription sont refusés (90 %) ; 5 hausses au plus par membre en 24 heures, et une hausse est refusée si la place de l'e-mail au fondateur ne peut pas être réservée (réserves séparées de 20 par jour pour les avis et pour les alertes).

16 décembre 2026, décisions du fondateur pour que personne ne puisse trafiquer les soldes (formulaire de questions, après « Oui, corrige ») :
- **Offres à deux personnes** : une offre de lancement créée par le marketing attend l'accord d'une deuxième personne, « moi ou le chef des finance ou l'admin adjoint » (super administrateur, responsable des Finances, administrateur adjoint), jamais son auteur. Le super administrateur peut en créer une seul.
- **Plafond d'une offre** : « 500 000 F » de budget au plus, contrôlé par le serveur et par la base.
- **En cas de problème** : « Alerte, blocage si fraude ». Un e-mail pour chaque écart avec SasPay. Les retraits ne s'arrêtent que si l'historique de l'argent a été modifié sans passer par l'application, jusqu'à ce que le fondateur ait regardé ; les courses et les paiements continuent. Détails dans K34.
- Choix de l'équipe : contrôle de l'historique chaque heure et chaque nuit à 3 h 30 ; comparaison avec SasPay chaque nuit ; seul le super administrateur rouvre les retraits ou classe un écart. Le compte de la base utilisé par le serveur ne peut plus modifier ni effacer l'historique ; les changements de tables sont faits avant chaque démarrage par un compte de passage, supprimé aussitôt.
- Choix de l'équipe, après une relecture indépendante qui avait trouvé des chemins pour faire écrire de l'argent inventé par le serveur lui-même : les chiffres et les droits d'où partent les mouvements d'argent portent aussi un sceau (détails dans K34). Chaque chemin trouvé a un essai qui joue l'attaque.
- **Limites** : quelqu'un qui a tous les droits sur le serveur lui-même a aussi la clé des sceaux. Quelqu'un qui n'a que le mot de passe de la base ne peut plus créer d'argent, changer le numéro de retrait d'une personne, se connecter à sa place ni devenir administrateur. Une exception : un compte ouvert pendant qu'un programme d'avant les sceaux était remis en service, que le serveur récent ne connaît pas encore. Il pourrait encore bloquer de l'argent et des courses en abîmant des lignes, changer l'état ou l'heure d'une course ou d'une place (jamais au-delà de ce qui a été payé pour elle : un litige n'est remboursé qu'une fois l'argent de la réservation sorti de son attente), marquer « approuvé » le dossier d'un chauffeur ou « payé » son abonnement (sans sceau à ce jour), remettre en service une offre terminée sans dépasser son budget, ou décaler la période d'un parrainage (quelques francs par course).

15 décembre 2026, demandes du fondateur après deux retraits réels qui n'ont pas abouti :
- **Frais compris** (« il faut aussi que les frais soit compris dans la sommes à retiré et non ajouté »). La personne écrit la somme qui quitte sa poche ; elle reçoit le reste. Pour 2 000 F : 1 779 F du crédit et 1 853 F des gains par MTN, 1 800 F du crédit et 1 871 F des gains par Orange. Les taux ne changent pas, et une poche de 2 000 F peut être vidée. Les applications installées avant gardent leur ancien calcul.
- **Message impossible à manquer** (« aucun message ne s'est affiché meme pas un message d'erreur »). La raison était sous le clavier du téléphone. Elle s'affiche en rouge en haut de la fenêtre, et le bouton ferme le clavier. Un retrait refusé par le prestataire ouvre une fenêtre à fermer : argent rendu, équipe prévenue, quoi faire.
- **Raison d'un refus gardée** (« ca n'est pas passé donc il y'a vraiment un problème sur les retraits »). Le serveur jetait la raison donnée par SasPay. Il écrit maintenant dans son journal le code du prestataire et sa phrase, sans chiffre, adresse ni clé (`PROVIDER_REFUSED`). Le super administrateur reçoit un e-mail dans la minute, avec la raison et quoi faire, puis un résumé par heure au plus.
- **Régularisations contrôlées chez le prestataire** (« verifie que tu as rendu impossible une trafication des chiffres sur le comptes des personnes »). Un agent FINANCE pouvait, seul, déclarer reçu un paiement jamais arrivé, ou rendre un retrait déjà parti. Le serveur relit maintenant le prestataire et refuse ce qui le contredit ; ce qu'il ne confirme pas est réservé au super administrateur. Le montant est inscrit au journal. Détails dans K34.
- **Réglage SasPay** : la liste des adresses autorisées était vide. L'adresse du serveur y a été ajoutée par le fondateur le soir même ; le retrait suivant a encore été refusé, raison non connue à cette date.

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

15 décembre 2026, décision du fondateur sur **l'annulation d'un voyage après le départ** (« Oui, corrige ») : un passager conduit jusqu'à Douala sans avoir donné son code pouvait annuler à l'arrivée et reprendre 70 % du prix.
- Une fois la voiture partie de son arrêt, une place payée ne s'annule plus ; en cas de problème, le passager touche « Signaler ». Avant le départ, rien ne change (0, 15 ou 30 %).
- Au moment de partir, le chauffeur est prévenu des places payées sans code ; il reste libre de partir. Un passager qui n'est pas venu est déclaré absent, comme avant (30 %).
- Choix de l'équipe : pour un passager qui monte plus loin, la voiture est « partie » quand elle entre dans sa ville, au plus tôt 3 h avant l'heure prévue, ou à l'heure prévue ; une place n'est plus réservée ni payée dans une voiture déjà passée, et un paiement arrivé trop tard reste dans le crédit du client.
- **Décision du fondateur (« Payer le chauffeur après 24 h », puis « Payer, sauf si signalé »)** : voyage démarré, mais ni code saisi ni absence déclarée. 24 h après l'arrivée prévue, la place compte comme un trajet fait : 90 % au chauffeur, 10 % à Ouimoon. Le passager est prévenu et a ensuite 48 h pour contester ; l'assistance peut alors le rembourser. S'il a touché « Signaler » avant, l'argent attend que l'assistance choisisse qui le reçoit ; répondre au signalement ne suffit pas. Conséquence dite au fondateur et acceptée : un absent qui ne réagit pas perd toute sa place, au lieu de 30 %.
- Choix de l'équipe : l'heure comptée est l'arrivée prévue à l'arrêt du passager ; une place n'est plus vendue dans un voyage déjà terminé par son chauffeur.
- **Décision du fondateur (« L'assistance décide »)** : voyage jamais démarré et pas annulé. Rien d'automatique : une personne de l'assistance regarde chaque cas dans l'administration et paie le chauffeur (90 % et 10 %) ou rend tout au passager. L'argent attend sa décision. Si la voiture est bien partie, l'assistance peut aussi appliquer la règle existante du passager absent (30 % retenus) : ajout de l'équipe, gardé par le fondateur (« Oui, le garder »).
- **Décision du fondateur (« Tout lui rendre après 1 h »)** : une heure après l'heure prévue à son arrêt, si le chauffeur n'a jamais démarré le voyage, le passager qui annule lui-même retrouve tout son argent. Risque accepté : un chauffeur parti sans toucher « Démarrer » n'est pas payé pour ce passager.
- Choix de l'équipe : un voyage démarré seulement après l'arrivée prévue est traité comme jamais démarré, pour que personne ne soit payé en touchant « Démarrer » le lendemain. Un agent ne règle jamais un voyage qu'il a conduit ou payé. Pour la même raison, « Absent » est refusé tant que le voyage n'a pas été démarré, ou quand le passager a signalé un problème, avec la même réponse neutre dans les deux cas pour ne pas révéler un signalement confidentiel ; et le compte d'un passager reste ouvert tant que sa place payée n'est pas réglée.

16 décembre 2026, décision du fondateur sur **la validation d'un dossier incomplet** : lui seul valide sans aucune pièce, et le chauffeur roule aussitôt ; le suppléant et le chef examinateur valident sans motif, avec au moins la pièce d'identité et le permis ; lui seul voit et valide son propre dossier. Choix de l'équipe pour que cette validation serve vraiment : un chauffeur validé remplit ensuite les informations de sa voiture restées vides (sans son nombre de places, aucune demande ne peut lui arriver), sans pouvoir changer celles déjà déclarées. Détail : K57 des contrats d'API.

16 décembre 2026, décision du fondateur sur **les pièces après la validation** (« Oui, juste après ») : le chauffeur validé envoie les pièces manquantes depuis son dossier, un examinateur les regarde, et il continue de rouler pendant ce temps. Écartés : un délai de 30 jours, et le blocage tant que les pièces manquent. Choix de l'équipe :
- une pièce acceptée et encore valable ne se remplace pas, car cela couperait son accès ; une pièce en examen non plus ;
- une pièce refusée ne coupe pas un chauffeur validé sans elle ; une identité ou un permis accepté puis expiré bloque, même quand le fondateur l'avait validé sans ;
- personne ne décide ses propres pièces, sauf le fondateur ; l'écran exige d'afficher la pièce avant de l'accepter ;
- devant une pièce falsifiée, l'agent demande le retrait du chauffeur : demander une correction ne l'arrête pas.

Détail : K58 des contrats d'API.

16 décembre 2026, décision du fondateur sur **la date de fin des pièces** (« L'agent saisit la date lue ») : avant d'accepter une pièce d'identité ou un permis, l'agent écrit la date de fin qu'il lit sur la pièce, ou coche qu'il n'y en a pas (ancien permis). La pièce expire alors au bon moment. Choix de l'équipe : la date de l'agent remplace celle du chauffeur, et le journal dit qui l'a lue et si elle a changé ; la règle vaut aussi pour le premier examen du dossier ; les pièces du véhicule ne sont pas concernées. Détail : K59 des contrats d'API.

16 décembre 2026, demande du fondateur sur **les retraits que SasPay n'a pas encore activés** (« oui affiche le ») :

- l'application annonce « Retraits en maintenance » (mots du fondateur du 17 décembre, à la place de « bientôt ouverts », K64) et dit que l'argent reste sur le compte, au lieu de montrer un échec ;
- rien ne quitte la poche pendant ce temps ; une demande toutes les dix minutes au plus va jusqu'à SasPay pour savoir s'il a ouvert ;
- dès qu'un retrait est accepté, l'annonce disparaît pour tout le monde, sans rien à toucher ;
- toute autre raison de refus reste dite comme un échec, argent rendu.

Détail : K60 des contrats d'API.

17 décembre 2026, accord du fondateur sur **les pages restées ouvertes** (« Oui, ajoute-la ») : une barre « Nouvelle version d'Ouimoon · Mettre à jour » apparaît quand la personne revient sur une page devenue ancienne. La page se rouvre seulement d'un toucher. Choix de l'équipe : jamais pendant une recherche, une course ou un voyage, ni chez un chauffeur en ligne.

Détail : K65 des contrats d'API.

18 décembre 2026, demande du fondateur sur **le Nord de la France** (« rends la utilisable ici », « en tout cas dans ma région du nord », puis « ouimoon.com pour tous » dans le formulaire) : les courses sont possibles dans le département du Nord, pour tout le monde, en plus de tout le Cameroun. Choix de l'équipe :
- une course part et arrive dans la même région : jamais entre le Cameroun et la France ;
- le Nord est décrit par les cercles de ses villes (Lille, Dunkerque, Hazebrouck, Douai, Valenciennes, Cambrai, Maubeuge, Avesnes) ; les bords débordent de quelques kilomètres sur le Pas-de-Calais et la Belgique ;
- prix, monnaie (F CFA) et paiement (MTN et Orange Money du Cameroun) restent ceux du Cameroun ;
- un téléphone dans le Nord cherche ses adresses en France et en Belgique ; toute autre recherche reste au Cameroun.

À savoir : en France, transporter quelqu'un contre de l'argent est réservé aux chauffeurs VTC ou taxi qui ont leur carte, un particulier n'en a pas le droit. Ne valider en France que des chauffeurs qui l'ont.

Détail : K67 des contrats d'API.

18 décembre 2026, choix du fondateur sur **l'alerte des retraits** (« Oublier les anciens refus ») : SasPay a activé les retraits le 17 décembre vers 10 h 30. Les refus d'avant ne font plus afficher « Retraits en maintenance ». Seul un nouveau refus de SasPay pour retraits fermés la ferait revenir.

18 décembre 2026, demande du fondateur sur **sa position** (« je n'arrive même pas à activer ma loc », iPhone, Ouimoon ouvert depuis l'écran d'accueil, « rien ne se passe ») : dans un navigateur, quand la position exacte ne vient pas à temps, Ouimoon prend la position approximative du téléphone. L'écran affiche « Recherche de ta position… » pendant la recherche. Si le téléphone autorise Ouimoon mais ne donne toujours pas de point, un autre message le dit, au lieu de répéter « Position introuvable ».

18 décembre 2026, choix du fondateur sur **les appareils utilisés** (« tu arrives à reconnaître les téléphones sur lesquels chacun ouvre l'app ? », puis « Oui, le type seulement » et « Totaux + recherche ») : à chaque ouverture, au plus toutes les 10 minutes, l'application envoie un seul mot parmi six : iPhone par l'icône d'accueil, iPhone dans un navigateur, appli Android du Play Store, Android par l'icône d'accueil, Android dans un navigateur, ordinateur. Ni le modèle, ni le numéro, ni la position ne sont gardés. Statistiques montre combien de personnes ont ouvert Ouimoon sur chacun en 30 jours. Le fondateur seul peut chercher un compte par son adresse e-mail et voir ses types d'appareils avec la dernière ouverture ; chaque recherche est inscrite au journal, sans l'adresse, 30 par heure au plus. La fermeture d'un compte efface ses appareils (K68).

18 décembre 2026, demande du fondateur sur **le guide de la position** (« je veux aussi que le guide pour le partage de position s'adapte ») : quand la position est refusée dans un navigateur, les étapes sont écrites pour ce téléphone et ce navigateur : Safari, Chrome, Firefox et Edge sur iPhone ; Chrome, Samsung Internet, Firefox et Opera sur Android ; Chrome, Edge, Firefox et Safari sur ordinateur ; et le navigateur de Facebook ou d'Instagram, qui fait ouvrir la page dans Safari ou Chrome. Les mots entre guillemets sont ceux des pages d'aide d'Apple, Google, Samsung, Mozilla, Microsoft et Opera lues le 18 décembre ; quand aucune page ne les donne, l'étape dit quoi faire sans citer de mot. Restent à voir sur de vrais téléphones : le réglage par site de Safari sur iPhone, et les menus de Samsung Internet, Firefox et Opera sur Android.

16 décembre 2026, demande du fondateur sur **les notifications de l'équipe** (« je veux être notifié par mon compte admin et que les autres membres le soient aussi sur ce qui concerne leur travail ») :

- le fondateur reçoit tout ce qui attend quelqu'un ; chacun reçoit seulement ce que son poste lui permet de traiter, et règle ses sujets un par un ;
- sur le téléphone, même verrouillé, et dans une cloche de l'administration ; pas de nouvel e-mail ;
- un danger signalé ou des retraits arrêtés passent à toute heure avec un son court ; le reste est silencieux, de 7 h à 21 h, et ce qui tombe la nuit est regroupé le matin.

Choix de l'équipe : les deux sujets urgents ne se coupent pas ; la notification ne contient ni nom, ni montant, ni numéro. Détail : K61 des contrats d'API.

16 décembre 2026, réponses du fondateur après **la course réelle d'un testeur** :

- la destination reste montrée au chauffeur avant qu'il accepte (« Garder comme aujourd'hui ») ;
- « Le dire avant de payer » : une phrase au-dessus de « Payer » dit que le chauffeur est payé seulement à la fin et que tout est rendu si le client ne monte pas ; aucune règle d'argent ne change ;
- « Demander au client » : une course terminée à plus de 500 m de l'arrivée attend la réponse du client à « Es-tu bien arrivé ? ». Oui, ou aucune réponse dans le délai de contestation : le chauffeur est payé. Non : l'argent reste bloqué et l'assistance décide.

Choix de l'équipe : une position inconnue compte comme loin ; un non n'est pas compté dans les trois contestations par mois ; la fin automatique après deux heures ne pose pas la question ; la question d'une course passée ne couvre jamais une course ou une recherche en cours, et la proposition de notifications ne la couvre jamais ; « Payer » est juste sous le prix, pour rester visible sur un petit téléphone. Détail : K62 des contrats d'API.

16 décembre 2026, demande du fondateur sur **l'argent payé** : « je voulais que l'argent reste dans un espace visible par le client mais pas sur son solde là vu que ca reste visible ca fait moin de crainte pour le client aussi ». Un espace « Argent gardé » montre ce qui est payé et pas encore reçu, à part du crédit. Choix de l'équipe : seulement la somme payée par le client, sans la part offerte par Ouimoon ; rien n'est affiché quand rien n'est gardé. Détail : K63 des contrats d'API.

25 décembre 2026, demande du fondateur sur **les places partagées en ville** : « il faut encore augmenter les prix du transport en commun et aussi restreindre le nombre de place à 4 places de ce fait 3 places derriere et une devant donc le prix minimal devra monter à 250 meme pour une courte distance ». Par formulaire : « +25 % (Recommandé) » (moitié au chauffeur, moitié à Ouimoon, VIP inchangé, deux places jamais plus chères que le VIP) et « En ville (Recommandé) » (partagé et VIP ; les voyages entre villes gardent leurs places). Choix de l'équipe : le minimum de 250 F tient aussi quand les prix sont baissés depuis l'administration ; une course à cinq déjà commandée finit normalement. Détail : K93 des contrats d'API.

25 décembre 2026, demande du fondateur sur **le dossier chauffeur** : « diminue la longueur des document à remplir pour le chauffeur ou donnes moi juste la main mise dessus et disign le de tel sorte que ca ne donnes pas l'impression d'etre interminable ». Par formulaire : « L'essentiel : 8 » avant l'envoi (marque, modèle, couleur, plaque, places, photo de l'avant, carte d'identité, permis) ; carte d'identité et permis « Toujours demandés avant » ; un réglage « Avant ou après l'envoi » pour chaque autre élément, au fondateur seul ; validation « Comme aujourd'hui ». Voir K94 dans [les contrats](../specifications/ouimoon_contrats_api.md).

25 décembre 2026, demande du fondateur sur **les parts en ville** : « modifie les parts aussi le chauffeur doit prendre plus de pourcentage encore ». Par formulaire : « 85 % partout (Recommandé) » pour les places, et « Au moins comme les places (Recommandé) » pour le VIP. Un changement de prix depuis l'administration ne touche jamais aux 85 % ; une course déjà commandée garde ses parts. Détail : K95 des contrats d'API.

26 décembre 2026, demande du fondateur sur **les prix en ville**, avant la mise en ligne des 85 % : « Faut que, pour 3 kilomètres, des clients, payent, 400 francs », « 420 francs même », « il faut que le chauffeur touche environ 350 francs », « on va rester 85% », « Mets le VIP en question à 1000 francs ». Par formulaire : « 420 F et 85 % (Recommandé) » pour une place à 3 km, les autres distances dans la même proportion, et « 1 000 F au minimum » pour le VIP, puis la même hausse que les places. Choix de l'équipe : une seule grille `launch-v9` porte les prix et les 85 % ; le VIP ne coûte jamais moins que deux places. Les tarifs Yango relus ce jour sont valables jusqu'au 29 décembre 2026 : pour 3 km, la voiture entière revient à environ 600 F à Douala et 700 F à Yaoundé, hors heure de pointe (calcul, pas un devis).

25 décembre 2026, demande du fondateur sur **l'empreinte et le visage** : « est-ce que c'est possible d'ajouter, le déverrouillage par paramètres biométriques ». Par formulaire : « Retraits et ouverture (Recommandé) ». Avant chaque retrait, le téléphone demande le visage, l'empreinte ou son propre code. Un verrou à l'ouverture se choisit dans Compte ; il est éteint au départ. C'est le téléphone qui vérifie : Ouimoon ne reçoit ni visage ni empreinte. Un téléphone sans aucun verrou garde le retrait d'avant.

25 décembre 2026, décision du fondateur sur **l'examen de Google Play** : « Compte d'examen isolé (Recommandé) » et « Une fois, avec tout (Recommandé) » pour les fichiers Android. Lui seul peut allumer ce compte, qui ne touche ni une vraie course ni de l'argent. Détail : K96 des contrats d'API.

26 décembre 2026, demandes du fondateur sur **le dossier chauffeur et le mot de passe** : « il faut retravailler les papiers demandé pour valider un compte chauffeur moto reduit le au stricte minimum... et pour la page de connexion permet à celui qui ecrit de voir son mot de passe de savoir si ce qu'il ecrit est eronné ou pas et de savoir si le problème c'est une lettre minuscule ou majuscule mal placé et permet à celui qui le rempli de voir son mot de passe tout le long et spécifie le nombre de caractère maximum aussi », puis « je parlais de ouimoon ne touche pas toi à Lbabana ». Ce qui est demandé avant l'envoi suffit pour valider (K97). Le mot de passe se voit pendant toute la saisie, un œil le cache ; sous le champ, le nombre de caractères sur 128 et un repère : majuscules et leur place, espace au début ou à la fin. L'application décrit seulement ce qui est tapé : elle ne dit jamais ce qui manque pour trouver le bon mot de passe, car cela aiderait un voleur.

26 décembre 2026, demande du fondateur sur **les prix du partagé** : « on refais le calcul sur cette base pour le partagé », avec son tableau (7 à 9 km 800 F, 10 à 14 km 900 F, 15 à 20 km 998 F, 21 à 25 km 1 100 F, 25 à 29 km 1 180 F, 30 à 35 km 1 250 F). Par formulaire : « Continuer ton rythme (Recommandé) », 70 F de plus tous les 5 km jusqu'à 1 600 F à 60 km. Le VIP, les places sous 7 km et les 85 % du chauffeur ne changent pas. Détail : K98 des contrats d'API.

26 décembre 2026, décision du fondateur sur **les papiers de voiture expirés** : « Prévenir sans bloquer (Recommandé) ». Un rappel au chauffeur et à l'équipe, aucun blocage ; l'identité et le permis bloquent toujours. Avant, un papier jugé acceptable à la validation bloquait en expirant, et son renouvellement bloquait aussi pendant l'examen : celui qui avait envoyé son papier était moins bien traité que celui qui n'avait rien envoyé. Risque dit au fondateur : un chauffeur peut rouler avec une assurance expirée. Détail : K99 des contrats d'API.

26 décembre 2026, demande du fondateur sur **le numéro WhatsApp** : « demande le numero actuel de prférence le numero whatsapp actif pour une eventuel relance ». Par formulaire : « Tout le monde, à l'inscription », « Oui, pour les nouveaux (Recommandé) » (un nouveau chauffeur n'envoie pas son premier dossier sans numéro ; un chauffeur déjà validé est invité à le donner, jamais bloqué) et « Toi et les dossiers (Recommandé) » (le lisent : le fondateur, le suppléant et ceux qui examinent les dossiers). Choix de l'équipe : le numéro est chiffré, se lit un par un avec une trace au journal, 60 personnes par jour au plus pour un examinateur ; il ne sert ni à se connecter ni à payer. Détail : K100 des contrats d'API.

26 décembre 2026, demande du fondateur sur **les documents classés** : « fais en sorte que les doc envoyé une fois validé ou non soit ranger et classer et daté et nommé par le nom du chauffeur dans un lot chauffeur + nom de sa ville pareil pour les clients c'est important ». Par formulaire : « la ville est prise avec le lieu de connexion et ca reste fixe » et « Dans l'admin, un par un (Recommandé) ». Aucune copie n'est faite : chaque document s'ouvre par la route qui le contrôle et l'écrit au journal. La vidéo d'identité reste effacée 30 jours après la décision (décision du 6 décembre et promesse publique) ; sa ligne reste, avec sa date et son résultat. Détail : K101 des contrats d'API.

26 décembre 2026, demande du fondateur sur **l'annonce des courses** : « met une notification qui signale à tout les chauffeur qu'une course + lieu(ville) a été commandé ». Choix de l'équipe : une notification sans sonnerie (règle du 15 décembre : seules les courses proposées sonnent), une toutes les 10 minutes au plus par chauffeur, qui regroupe les courses commandées entre-temps, et un interrupteur. Elle donne la ville, jamais le client, le lieu ni le prix. Détail : K102 des contrats d'API.

26 décembre 2026, demande du fondateur sur **l'accueil de l'administration** : « la première des choses que l'administrateur doit tomber, c'est les statistiques de la plateforme », sur 7 jours, un mois et un an. Par formulaire : le solde en grand est « L'argent d'Ouimoon (Recommandé) », avec en petit l'argent gardé pour les clients et les chauffeurs et le total chez SasPay ; les personnes parties sont montrées « Les deux, séparés (Recommandé) », comptes supprimés d'un côté, pas revenus depuis 30 jours de l'autre ; chacun voit « Selon les droits de chacun (Recommandé) », donc l'argent seulement avec le droit Finances ; « Les chiffres avant le détail (Recommandé) », le travail à faire vient dessous et rien n'est retiré. Détail : K103 des contrats d'API.
