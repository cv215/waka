# Mettre Ouimoon en ligne pour le vrai test

Ce guide mène de zéro à Ouimoon en ligne, avec de vrais SMS, du vrai argent et de vrais utilisateurs. Choix du fondateur (2 décembre 2026) : **serveur OVH VPS-1**, **nom de domaine propre**, **paiements SasPay**, **application Android envoyée directement** aux testeurs (sans Play Store), **iPhone par la version web**.

Chaque étape dit qui la fait. « Toi » : le fondateur, ou la personne qui reprend le projet. Les clés ne passent **jamais** par un message : elles se tapent dans les scripts prévus.

---

## 0. Ce qu'il faut acheter (toi)

| Achat | Prix indicatif (à vérifier au moment de payer) | Où |
|---|---|---|
| Serveur OVH **VPS-1** (2 processeurs, 4 Go, IP fixe), **sans engagement** | ~5,40 € par mois | https://www.ovhcloud.com/fr/vps/ |

Constat du 11 décembre 2026 : le serveur réellement commandé est un **VPS-2** (4 processeurs, 8 Go, 75 Go), pas le VPS-1 décidé le 2 décembre. Ouimoon n'en utilise qu'environ 1,4 Go de mémoire et 4 Go de disque : un VPS-1 suffit. Le fondateur veut revenir à un VPS-1 (disponible en Allemagne) plus tard, par un déménagement : nouveau serveur commandé par lui, copie et essai complet, bascule des adresses avec son accord, puis résiliation de l'ancien.
| **Nom de domaine** `ouimoon.com` | Déjà acheté | Cloudflare Registrar |
| Crédit **SMS Cooms** | selon ta formule | console Cooms |
| Frais **SasPay** | un pourcentage par paiement, à demander à SasPay | compte SasPay |
| Clé **Google Maps** | gratuit jusqu'à un certain volume par mois ; carte bancaire demandée par Google | https://console.cloud.google.com |

Pas besoin du Play Store (25 $) pour le test : l'application Android s'envoie directement.

**Au moment de commander le VPS :**
- système **Ubuntu 26.04 LTS** (ou 24.04 LTS si 26.04 n'est pas proposé) ;
- centre de données en France ;
- ajoute ta **clé SSH** si OVH le propose, sinon OVH t'envoie un mot de passe par e-mail.

OVH t'envoie l'**adresse IP** du serveur et le nom du compte, souvent `ubuntu`.

---

## 1. Faire pointer le domaine vers le serveur (toi)

Dans la gestion DNS du domaine (Cloudflare ou OVH), crée trois enregistrements **A** vers l'IP du serveur :

| Nom | Type | Valeur |
|---|---|---|
| `@` (le domaine lui-même) | A | IP du serveur |
| `www` | A | IP du serveur |
| `admin` | A | IP du serveur |

Sur Cloudflare, mets-les d'abord en **« DNS only »** (nuage gris), pour que le cadenas HTTPS se crée sans problème. Attends 5 à 30 minutes que ce soit pris en compte.

---

## 2. Installer le serveur (toi, une commande ; une seule fois)

Depuis le dossier du dépôt sur ton PC, dans PowerShell (remplace l'adresse IP d'exemple par celle de ton serveur) :

```powershell
powershell -ExecutionPolicy Bypass -File tools\preparer-serveur.ps1 -Server ubuntu@51.68.10.20 -Domain ouimoon.com
```

Le script envoie les fichiers de `tools/serveur/` et installe tout :
- mises à jour de sécurité automatiques et pare-feu (seulement SSH, HTTP et HTTPS) ;
- Java 21, MySQL (fermé à l'extérieur, connexions chiffrées), Caddy (cadenas HTTPS automatique) ;
- la base `waka_prod`, avec un compte limité et un mot de passe aléatoire, et la protection de l'historique de l'argent (pannes et reprise : [la base protégée](base_protegee.md)) ;
- le service `waka`, qui redémarre tout seul, et une sauvegarde quotidienne de la base (14 jours gardés).

Puis il te demande les clés des services (étape 3).

**À faire tout de suite après :** sauvegarder la **clé maîtresse**. Sans elle, les données personnelles de la base sont illisibles, même avec les sauvegardes.

```powershell
ssh ubuntu@51.68.10.20 "sudo grep WAKA_LOCAL_MASTER_KEY /etc/waka/waka.env"
```

Recopie la ligne dans un coffre (KeePassXC, par exemple), jamais dans une conversation.

---

## 3. Les services réels (toi)

`configurer-services.sh` te demande ces valeurs. Tu peux le relancer à tout moment pour en changer une :

```powershell
ssh -t ubuntu@51.68.10.20 "sudo bash ~/waka-installation/configurer-services.sh"
```

| Service | Ce qu'il faut faire dans son tableau de bord |
|---|---|
| **SasPay (réel)** | Terminer la vérification du compte (KYC) et obtenir le passage en réel. Créer une clé **`sk_live_...`**. Créer un **webhook** vers `https://<domaine>/api/v1/payment-notifications` et garder son **secret de signature** (montré une seule fois). Déclarer l'**IP du serveur** (obligatoire pour les retraits). Demander qu'Ouimoon puisse choisir qui paie les frais (« ALLOW_CLIENT_OVERRIDE »), pour que le client paie exactement le prix. |
| **Cooms** | Clé API et adresse de la passerelle, comme sur ton PC. Avoir du crédit SMS. |
| **Google Maps** | Une clé **serveur** limitée à l'IP du serveur, avec les API Routes et Places. Une clé **carte** pour l'application, limitée à l'application Android `com.ouimoon.app` (empreinte SHA-1 ci-dessous) et au site `https://ouimoon.com/*`. |

**Le serveur refuse de démarrer s'il manque un service réel :** une clé SasPay d'essai, pas de Cooms ou pas de clé Google. Le journal dit lequel :

```powershell
ssh ubuntu@51.68.10.20 "sudo journalctl -u waka -n 20 --no-pager"
```

| Message | Ce qui manque |
|---|---|
| `PRODUCTION_PAYMENTS_REQUIRED` | La clé SasPay réelle (`sk_live_`), le secret du webhook ou l'e-mail de contact |
| `PRODUCTION_SMS_REQUIRED` | La clé ou la passerelle Cooms |
| `PRODUCTION_MAPS_REQUIRED` | La clé serveur Google |

---

## 4. Construire et déposer Ouimoon (toi)

Sur ton PC, la base locale démarrée :

1. Compiler et vérifier le serveur :
   ```powershell
   powershell -ExecutionPolicy Bypass -File tools\build-backend.ps1 -JavaHome "C:\Program Files\Eclipse Adoptium\jdk-21.0.12.101-hotspot" -MavenHome "$env:USERPROFILE\WAKA-local\tools\apache-maven-3.10.0"
   ```
2. Construire l'application Android signée, la version web et l'administration pour ton domaine :
   ```powershell
   powershell -ExecutionPolicy Bypass -File tools\build-release.ps1 -Domain ouimoon.com -JavaHome "C:\Program Files\Eclipse Adoptium\jdk-21.0.12.101-hotspot"
   ```
   Au premier lancement, le script crée la **clé de signature Android** dans `%USERPROFILE%\WAKA-local\Secrets\android\`. **Sauvegarde ce dossier** sur une clé USB ou dans ton coffre : sans lui, aucune mise à jour de l'application ne sera possible.
3. Déposer le tout sur le serveur :
   ```powershell
   powershell -ExecutionPolicy Bypass -File tools\deployer.ps1 -Server ubuntu@51.68.10.20
   ```
   À la fin : « WAKA est en ligne. » La version précédente du serveur est gardée, pour revenir en arrière.

**L'empreinte SHA-1 de l'application** (pour limiter la clé Google « carte ») :

```powershell
& "C:\Program Files\Eclipse Adoptium\jdk-21.0.12.101-hotspot\bin\keytool.exe" -list -v -keystore "$env:USERPROFILE\WAKA-local\Secrets\android\waka-release.p12" -storetype PKCS12
```

Le mot de passe demandé est dans `WAKA_ANDROID_KEYSTORE_PASSWORD.dpapi`. Pour le lire sans l'afficher ailleurs que dans ta propre fenêtre :

```powershell
[Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR((Get-Content "$env:USERPROFILE\WAKA-local\Secrets\android\WAKA_ANDROID_KEYSTORE_PASSWORD.dpapi" | ConvertTo-SecureString)))
```

---

## 5. Devenir le premier agent (toi, une seule fois)

1. Installe l'application, connecte-toi avec ton numéro (vrai SMS).
2. Ouvre **Mes données** : en bas, **Identifiant de ton compte**. Copie-le.
3. Relance `configurer-services.sh` (étape 3). Laisse tout vide sauf la dernière question : colle ton identifiant. Ouimoon redémarre et te donne toutes les fonctions de l'administration, une seule fois.
4. Ouvre `https://admin.<domaine>`. Connexion : ton numéro, le code SMS, puis l'application d'authentification (Google Authenticator ou Microsoft Authenticator). La clé s'affiche une seule fois au premier accès.

Les agents suivants sont nommés depuis l'administration (onglet **Habilitations**).

---

## 6. Donner l'application aux testeurs

- **Android** : envoie `Ouimoon.apk` aux clients et `Ouimoon-Chauffeur.apk` aux chauffeurs (dans `%USERPROFILE%\WAKA-local\livraisons\<date>\`) par WhatsApp ou par e-mail ; les deux s'installent côte à côte et s'ouvrent avec le même compte (K52). Sur le téléphone : ouvrir le fichier, puis autoriser « installer des applications inconnues » pour WhatsApp ou le navigateur.
- **iPhone** : ouvrir `https://<domaine>` dans Safari, puis Partager, puis « Sur l'écran d'accueil ».
- Les testeurs utilisent leur **vrai numéro** et leur **vrai Mobile Money**.

---

## 7. Le vrai test, dans l'ordre

1. **Connexion** : un vrai SMS arrive, le code marche.
2. **Recharge de 500 F** par MTN, puis par Orange Money (page SasPay). Vérifier dans le portefeuille que le crédit est bien de 500 F. Si la recharge reste « en vérification », c'est que SasPay a pris des frais en plus du prix : activer le choix des frais chez SasPay (étape 3).
3. **Candidature chauffeur** de ton ami, puis **approbation** dans l'administration (onglet Candidatures).
4. **Course en ville** : toi en client, ton ami en chauffeur, paiement Mobile Money ou crédit.
5. **Retrait** des gains du chauffeur vers son numéro.
6. **Assistance** : signaler un incident, le traiter dans l'administration.

Noter chaque anomalie avec l'heure, pour que l'équipe retrouve la trace dans le journal.

---

## 8. Entretien

| Besoin | Commande |
|---|---|
| Voir si Ouimoon tourne | `ssh ubuntu@IP "systemctl status waka --no-pager"` |
| Lire le journal | `ssh ubuntu@IP "sudo journalctl -u waka -n 50 --no-pager"` |
| Redémarrer | `ssh ubuntu@IP "sudo systemctl restart waka"` |
| Revenir à la version précédente du serveur | `ssh ubuntu@IP "sudo cp /opt/waka/waka-backend.jar.precedent /opt/waka/waka-backend.jar && sudo systemctl restart waka"` (**lire d'abord la note sur les prix, sous ce tableau**) |
| Sauvegardes de la base | dans `/var/backups/waka/` sur le serveur : une par jour, 14 jours ; et toutes les 15 minutes dans `quart-heure/`, 48 heures (`sauvegarder-base.sh`, à installer une fois : `sudo bash sauvegarder-base.sh --installer`) |
| Savoir si les sauvegardes se font | `ssh ubuntu@IP "systemctl status ouimoon-sauvegarde --no-pager; sudo ls /var/backups/waka/quart-heure \| tail -3"` |
| Nouvelle version | refaire l'étape 4 |

**Revenir en arrière après le passage à la grille `launch-v3` (migration V80).** Un serveur d'avant cette grille lit mal ses prix VIP : il compte 12,5 places (4 000 F au lieu de 800 F à 4,5 km). Il refuse alors de terminer une course VIP déjà payée, et le chauffeur n'est pas payé tant que le nouveau serveur n'est pas revenu. Aucun argent n'est perdu, et le partagé n'est pas touché. Donc :

- pour revenir seulement aux anciens prix, garder le nouveau serveur et remettre la version de grille voulue dans `LocalAppAssembly` (`launch-v3` pour la grille du 15 décembre, `launch-v2` pour celle du 6), puis livrer cette version ;
- pour remettre l'ancien serveur, vérifier d'abord qu'aucun devis VIP `launch-v3` ou `launch-v4` n'est encore valable (5 minutes) et qu'aucune course VIP de ces grilles n'est en cours.

**Revenir en arrière après le VIP à Yango plus 50 F (`launch-v11`, migration V123, 30 décembre 2026).** Un serveur depuis V113 termine une course `launch-v11` au même prix et avec les mêmes parts. Sans prix choisi depuis l'administration, il remet en vente `launch-v10` ; sinon, la ligne de `fare_choice` garde `launch-v11`. Il accepte de nouveau quatre places partagées et reprend les frais de retrait d'avant, qui font perdre de l'argent sur les retraits par MTN. L'administration et l'application reviennent avec lui : l'application d'avant ne sait pas lire un prix partagé absent.

**Revenir en arrière après les papiers de voiture expirés (migration V116, 26 décembre 2026).** Le serveur d'avant ignore la table `car_paper_reminder` : il redémarre sans rien changer à la base. Il bloque de nouveau les nouvelles courses d'un chauffeur dont un papier de voiture vérifié a expiré, et il refuse de fermer définitivement un compte qui a une ligne dans cette table : vider la table `car_paper_reminder` avant de le remettre (elle ne garde que la date des rappels). L'administration revient avec lui.

**Revenir en arrière après le tableau du partagé (`launch-v10`, migration V115, 26 décembre 2026).** Un serveur depuis V113 lit le plafond et toutes les bases : il termine une course `launch-v10` au même prix et avec les mêmes parts. Sans prix choisi depuis l'administration, il remet en vente `launch-v9` ; sinon, la ligne de `fare_choice` garde `launch-v10` : les prix restent bons, mais ce serveur refuse un changement en pourcentage (tranches B59 à B67 inconnues) jusqu'au retour aux premiers prix. L'administration revient avec lui.

**Revenir en arrière après les prix du 26 décembre et les 85 % du chauffeur (`launch-v9`, migration V113, 26 décembre 2026).** Un serveur d'avant V113 ne lit pas le plafond de commission : il donnerait au chauffeur moins que ses 85 %. Il refuse donc de terminer une course acceptée par le nouveau serveur sur une grille avec un plafond (`launch-v9`, et toute grille `prix-…` choisie ensuite depuis l'administration) ; son chauffeur n'est pas payé tant que le nouveau serveur n'est pas revenu. Aucun argent n'est perdu. Avant de remettre un serveur d'avant V113 : (1) attendre qu'aucun devis d'une telle grille ne soit encore valable (5 minutes), ni aucune course en cours ou dont l'argent attend encore (« Es-tu bien arrivé ? », délai de réclamation, remboursement demandé) ; (2) si `fare_choice` a une ligne, la remettre sur une grille sans plafond, sinon l'ancien serveur vendrait cette grille avec les anciennes parts et le nouveau refuserait ensuite ces courses. Le script de retour de la livraison fait ces deux contrôles et s'arrête s'il reste une course. Pour revenir seulement aux anciens prix et aux anciennes parts, garder le nouveau serveur et remettre `launch-v8` dans `AppControls.DEFAULT_FARES` et dans `firstPricesVersion` ; si `fare_choice` a une ligne, elle passe avant : toucher ensuite le bouton des premiers prix dans l'administration.

**Revenir en arrière après les places à plus 25 % (`launch-v8`, migration V111, 25 décembre 2026).** Un serveur depuis V97 lit les bases des places et du VIP : il termine donc une course `launch-v8` au même prix et avec les mêmes parts. Aucune attente à cause des prix. Il remet en vente `launch-v7` (s'il n'y a pas de prix choisis depuis l'administration) et accepte de nouveau cinq personnes. Remettre l'administration d'avant en même temps, sinon son bouton des premiers prix parle du mauvais jour.

**Revenir en arrière après le dossier chauffeur court (migration V112, 25 décembre 2026).** V112 crée seulement deux tables que l'ancien serveur ne lit pas : remettre l'ancien serveur, l'ancienne administration et l'ancienne application ne demande rien à la base. L'ancien serveur redemande alors une réponse pour chaque élément avant l'envoi ; un dossier déjà envoyé avec l'essentiel reste envoyé et se valide avec les mêmes conditions. Remettre l'application avant le serveur. V112 ne part jamais avant V111.

**Revenir en arrière après la hausse du VIP (`launch-v7`, migration V97, 21 décembre 2026).** Un serveur d'avant V97 ne lit pas le prix VIP d'avant la hausse (`base_vip_price_xaf`) : il calcule la commission VIP sur le nouveau prix (à 4,5 km : 136 F au lieu de 173 F). Comme après V96, il refuse de terminer une course VIP `launch-v7` acceptée par le nouveau serveur, et le chauffeur n'est pas payé tant que le nouveau serveur n'est pas revenu. Aucun argent n'est perdu. Pour revenir seulement aux anciens prix, garder le nouveau serveur et remettre `launch-v6` dans `LocalAppAssembly` ; pour revenir à un serveur d'avant V97, attendre qu'aucun devis `launch-v7` ne soit encore valable, ni aucune course `launch-v7` en cours ou dont l'argent attend encore (« Es-tu bien arrivé ? », délai de réclamation, remboursement demandé).

**Revenir en arrière après la hausse des places partagées (`launch-v6`, migration V96, 21 décembre 2026).** Un serveur d'avant V96 ne lit pas la base de chaque tranche (`base_unit_price_xaf`) : il calcule la commission sur le nouveau prix de place (à 4,5 km, une place : 45 F au lieu de 71 F ; VIP : 113 F au lieu de 123 F). Il refuse alors de terminer une course `launch-v6` acceptée par le nouveau serveur, et le chauffeur n'est pas payé tant que le nouveau serveur n'est pas revenu. Aucun argent n'est perdu. Donc :

- pour revenir seulement aux anciens prix, garder le nouveau serveur et remettre `launch-v5` dans `LocalAppAssembly`, puis livrer cette version ;
- pour remettre l'ancien serveur, vérifier d'abord qu'aucun devis `launch-v6` n'est encore valable (5 minutes) et qu'aucune course `launch-v6` n'est en cours ni n'attend encore son argent (« Es-tu bien arrivé ? », délai de réclamation, remboursement demandé).

**Pièces après l'approbation (migration V85, K58).** Le serveur d'abord, puis le site et l'administration : les deux lisent des routes nouvelles. La migration crée une table vide et ne touche à aucune donnée ; un retour à la version précédente la laisse sans effet, et les pièces envoyées entre-temps restent enregistrées. Au retour de la nouvelle version, ce que l'ancienne a remplacé ou jugé ne compte plus dans la file. V85 s'installe après V84 (soldes protégés) : elle n'ajoute aucune ligne dans les tables scellées, et `preparer-base.sh` donne au service les droits ordinaires sur sa table.

**Date de fin lue par l'agent (K59, sans migration).** Serveur et administration dans la même livraison : le nouveau serveur refuse d'accepter une identité ou un permis sans date (409 `END_DATE_REQUIRED`), donc un onglet d'administration ouvert avant doit être rechargé ; l'ancien serveur refuse le nouveau champ (400).

**Changer le secret du webhook SasPay.** Dans SasPay, « Webhooks », « Changer le secret » : le nouveau secret n'est montré qu'une fois, le copier. Puis `tools\changer-secret-webhook-saspay.ps1` : il prend le secret dans le presse-papiers, le garde sur le poste protégé par Windows, l'envoie seul au serveur et redémarre Ouimoon (une dizaine de secondes). Ensuite seulement, réactiver le webhook et envoyer l'événement de contrôle `webhook.test`. Connexion coupée : la même commande avec `-DepuisCePoste`.

**Retraits bientôt ouverts (migration V86, K60).** Le serveur d'abord, puis le site. La migration ajoute une colonne vide à la table des retraits et ne change aucune donnée ; un retour à la version précédente la laisse sans effet. Juste après la mise en ligne, l'annonce n'apparaît pas encore : le serveur l'apprend au premier retrait refusé par SasPay.

**Retraits en maintenance (K64, sans migration).** Serveur et site, dans n'importe quel ordre. Le serveur seul suffit pour que les pages restées ouvertes disent « momentanément indisponible » ; le nouveau texte demande le nouveau site.

**« Nouvelle version d'Ouimoon » (K65, sans migration).** Le site seul. Après chaque livraison du site, les pages ouvertes depuis K65 proposent de se mettre à jour : `main.dart.js` doit garder un `Etag` qui change avec le fichier (Caddy le fait) et rester en `no-cache`. Une livraison du serveur seul ne doit pas réécrire le site : sa date changerait, et la barre proposerait une version identique.

**Notifications de l'équipe (migration V87, K61).** Le serveur d'abord, puis l'administration ; le site ne change pas. La migration crée quatre tables vides et ne touche à aucune donnée ; un retour à la version précédente les laisse sans effet. Elles ne sont pas scellées : `preparer-base.sh` donne au service les droits ordinaires. Au premier passage, ce qui attend déjà entre dans la cloche, et les téléphones n'étant pas encore activés, rien ne sonne. Chacun touche ensuite « Activer les notifications » une fois par téléphone. Le programme `push-sw.js` doit être servi à la racine de l'administration, sans cache.

**Le serveur prévient les téléphones (sans migration).** Le serveur d'abord, puis le site. Une application déjà installée continue comme avant avec le nouveau serveur ; la nouvelle application, avec un ancien serveur, relit toutes les 4 secondes. Livrer à une heure calme : un serveur tout juste démarré est plus lent pendant ses deux premières minutes, et avec une foule les téléphones réessaient 2 à 3 minutes. Un redémarrage coupe les lignes ouvertes, les téléphones les rouvrent seuls. Réglage conseillé, gratuit et sans arrêt : `innodb_redo_log_capacity` de MySQL à 512 Mo. Un retour à la version précédente ne demande rien.

**Grille `launch-v4` (migration V83, VIP proche de Yango).** Les prix sont dans le serveur ; le site se livre avec lui pour l'exemple du guide du chauffeur (VIP à 950 F, part de 827 F). Un serveur qui connaît `launch-v3` lit aussi les prix de `launch-v4` et termine ses courses : le retour en arrière remet le VIP à son prix d'avant pour les nouveaux devis. Il ne connaît pas les bonus de 5 F et 2 F : une course partagée finie par lui donne 10 F et 5 F par place aux parrains, pris sur la part d'Ouimoon. Le client et le chauffeur ne voient aucune différence.

Pour `launch-v3`, le serveur et le site se livrent ensemble : une page restée ouverte avec l'ancienne application refuse l'aperçu des prix sans compte à partir de 3 personnes, jusqu'à son rechargement.

Ne garde pas de copie des sauvegardes sur un PC partagé : elles contiennent des données personnelles, chiffrées par la clé maîtresse.

---

## 9. Publier sur le Play Store (après le vrai test)

État au 3 décembre 2026 : l'application se construit au format Play Store (`Ouimoon-playstore.aab`, signé de la même clé que l'APK), et vise Android 16 (API 36). Il reste :

| Étape | Qui | Coût |
|---|---|---|
| Compte développeur Google Play (https://play.google.com/console), vérification d'identité | toi | 25 $ une seule fois |
| **Compte personnel** : un test fermé avec **au moins 12 testeurs inscrits pendant 14 jours de suite** avant d'avoir droit à la publication publique. Un compte d'entreprise (numéro D-U-N-S, donc entreprise immatriculée) en est dispensé. Source : https://support.google.com/googleplay/android-developer/answer/14151465 | toi et tes testeurs | 0 |
| **Identifiant Android** : utiliser `com.ouimoon.app` dès le premier envoi au Play Store. | fondateur | 0 |
| Fiche : nom, description courte (80 caractères) et longue, icône 512 x 512, bannière 1024 x 500, au moins deux captures d'écran | à préparer | 0 |
| **Politique de confidentialité** publique (page du domaine) et **page de suppression de compte** (exigée pour une application avec comptes) | à écrire, avec l'e-mail de contact du fondateur | 0 |
| Questionnaires de la console : sécurité des données, classification du contenu, public visé, fonctions financières (portefeuille, Mobile Money), localisation au premier plan seulement (mode chauffeur) | toi, avec mes réponses préparées | 0 |

**iPhone** : la version web suffit pour le test et le lancement. L'App Store demande un compte Apple Developer (99 $ par an) et un Mac pour construire l'application : à décider plus tard.

---

## 10. Connexion avec Google (toi, une seule fois, gratuit)

Ce que ça ajoute : un bouton « Continuer avec Google » sur l'écran de connexion de l'application (Android et web) et de l'administration. Le numéro reste possible.

- Un compte créé avec Google ajoute son numéro par code SMS (**Compte > Moyens de connexion**) avant tout retrait Mobile Money.
- Un compte existant (numéro) peut y associer son compte Google.
- L'administration demande toujours le code de l'application d'authentification après Google.
- Ouimoon ne garde que l'identifiant Google du compte : ni e-mail, ni nom, ni photo.

Google ne facture pas la connexion avec Google. Sans les réglages ci-dessous, le bouton n'apparaît pas et tout marche comme avant.

### A. Le projet Google Cloud

1. Ouvre https://console.cloud.google.com avec le compte Google qui a créé les clés de carte.
2. En haut à gauche, choisis le **même projet** que pour les clés Google Maps.

### B. Le nom affiché aux utilisateurs

1. Ouvre https://console.cloud.google.com/auth/overview. Si Google dit que la plateforme n'est pas encore configurée, clique sur **Commencer**.
2. Nom de l'application : `Ouimoon`. Adresse e-mail d'assistance : la tienne. Audience : **Externe**. Coordonnées : ta même adresse. Accepte le règlement, puis **Créer**.
3. Ouvre https://console.cloud.google.com/auth/branding :
   - **Pas de logo pour l'instant** : un logo n'est affiché qu'après une vérification par Google.
   - Page d'accueil : `https://ouimoon.com`. Domaines autorisés : `ouimoon.com`.
   - Règles de confidentialité : laisse vide si Google l'accepte. S'il l'exige, dis-le-moi : la page de confidentialité est de toute façon à écrire pour le Play Store (étape 9).
   - **Enregistrer**.

### C. Ouvrir la connexion à tous

1. Ouvre https://console.cloud.google.com/auth/audience.
2. État de publication : **En test**. Clique sur **Publier l'application**, puis confirme. L'état devient **En production**.

En test, seuls 100 comptes listés à la main pourraient se connecter. Ouimoon ne demande que l'identité de base (openid, e-mail, profil) : Google n'exige alors aucune vérification. Sur https://console.cloud.google.com/auth/scopes, **n'ajoute rien**.

### D. Le client « Application Web » (site et administration)

1. Ouvre https://console.cloud.google.com/auth/clients, puis **Créer un client**.
2. Type d'application : **Application Web**. Nom : `Ouimoon web`.
3. **Origines JavaScript autorisées** : **Ajouter un URI**, `https://ouimoon.com`, puis encore **Ajouter un URI**, `https://admin.ouimoon.com`. Sans barre `/` à la fin.
4. **URI de redirection autorisés** : rien.
5. **Créer**. Google affiche l'**ID client** (il finit par `.apps.googleusercontent.com`) et un **code secret**. Garde seulement l'ID client. Le code secret ne sert pas à Ouimoon : ne le colle nulle part.

Google prévient que les origines peuvent mettre de 5 minutes à quelques heures à fonctionner.

### E. Le client « Android » (l'application installée)

1. Même page, **Créer un client**. Type : **Android**. Nom : `Ouimoon Android`.
2. Nom du package : `com.ouimoon.app`.
3. Empreinte SHA-1 : celle de la clé de signature de l'application, la même que pour la clé « carte » (commande `keytool` de l'étape 4).
4. **Créer**. Rien à copier : Google reconnaît l'application par son nom et son empreinte.

Plus tard, sur le Play Store : Google re-signe l'application avec sa propre clé. Il faudra alors un second client Android avec l'empreinte SHA-1 affichée dans la Play Console (Intégrité de l'application).

### F. Sur ton PC

Dans PowerShell, dans le dossier `WAKA-cv215` :

1. Enregistrer l'ID client (il s'affiche pendant la saisie : ce n'est pas un secret) :
   ```powershell
   powershell -ExecutionPolicy Bypass -File tools\save-google-oauth-client-id.ps1
   ```
2. L'envoyer au serveur, avec les autres clés déjà enregistrées. Le serveur redémarre :
   ```powershell
   powershell -ExecutionPolicy Bypass -File tools\envoyer-cles-serveur.ps1 -Server ubuntu@<IP du serveur>
   ```
   Attendu : `WAKA_GOOGLE_OAUTH_CLIENT_IDS : recu`, puis « Ouimoon est demarre. »
3. Reconstruire et déposer (étape 4). `build-release.ps1` met l'ID client dans l'application et l'administration, et `deployer.ps1` met aussi à jour les en-têtes de sécurité du site pour le bouton Google.

### G. Vérifier

- Sur https://ouimoon.com : le bouton « Continuer avec Google » est sous « Continuer ».
- Sur Android : installer le nouvel APK, puis toucher **Continuer avec Google**. Le téléphone doit avoir un compte Google.
- Sur https://admin.ouimoon.com : « Se connecter avec Google », puis le code de l'application d'authentification.

### Compte d'examen et empreinte (V114, 26 décembre 2026)

- **Ordre.** Le serveur et l'administration ensemble, puis l'application. V114 ajoute une table vide : l'ancien serveur l'ignore, le retour au paquet d'avant est donc possible tant que le compte d'examen est éteint. S'il est allumé, l'éteindre avant de revenir en arrière : l'ancien serveur ne sait pas l'isoler.
- **Android.** Numéro de version 2 (`pubspec.yaml` et `app_build.dart`) : Google refuse un numéro déjà importé.
- **Allumer le compte.** Le fondateur crée un compte ordinaire, ouvre sa fiche dans l'administration et allume « Compte d'examen (Google Play) ».

### Numéro WhatsApp, documents classés et annonce des courses (V117 à V119, 26 décembre 2026)

- **Ordre.** Serveur, administration et site ensemble : la page de confidentialité annonce le numéro et la ville de classement, elle ne doit donc jamais arriver après eux.
- **Retour en arrière.** Les trois migrations ajoutent des tables et une colonne avec une valeur par défaut : le paquet d'avant les ignore.
- **Play Store.** Le formulaire « Sécurité des données » doit déclarer le numéro de téléphone (collecté, chiffré, non partagé, obligatoire à la création du compte). Les fichiers Android passent à la version 3.
