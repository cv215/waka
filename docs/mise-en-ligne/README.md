# Mettre WAKA en ligne pour le vrai test

Ce guide mène de zéro à WAKA en ligne, avec de vrais SMS, du vrai argent et de vrais utilisateurs. Choix du fondateur (2 décembre 2026) : **serveur OVH VPS-1**, **nom de domaine propre**, **paiements SasPay**, **application Android envoyée directement** aux testeurs (sans Play Store), **iPhone par la version web**.

Chaque étape dit qui la fait. « Toi » : le fondateur, ou la personne qui reprend le projet. Les clés ne passent **jamais** par un message : elles se tapent dans les scripts prévus.

---

## 0. Ce qu'il faut acheter (toi)

| Achat | Prix indicatif (à vérifier au moment de payer) | Où |
|---|---|---|
| Serveur OVH **VPS-1** (2 processeurs, 4 Go, IP fixe), **sans engagement** | ~5,40 € par mois | https://www.ovhcloud.com/fr/vps/ |
| **Nom de domaine** (par exemple `waka-cm.com`) | ~10 à 15 € par an | Cloudflare Registrar (prix coûtant) ou OVH |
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

Depuis le dossier du dépôt sur ton PC, dans PowerShell (remplace l'adresse et le domaine) :

```powershell
powershell -ExecutionPolicy Bypass -File tools\preparer-serveur.ps1 -Server ubuntu@51.68.10.20 -Domain waka-cm.com
```

Le script envoie les fichiers de `tools/serveur/` et installe tout :
- mises à jour de sécurité automatiques et pare-feu (seulement SSH, HTTP et HTTPS) ;
- Java 21, MySQL (fermé à l'extérieur, connexions chiffrées), Caddy (cadenas HTTPS automatique) ;
- la base `waka_prod`, avec un compte limité et un mot de passe aléatoire ;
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
| **SasPay (réel)** | Terminer la vérification du compte (KYC) et obtenir le passage en réel. Créer une clé **`sk_live_...`**. Créer un **webhook** vers `https://<domaine>/api/v1/payment-notifications` et garder son **secret de signature** (montré une seule fois). Déclarer l'**IP du serveur** (obligatoire pour les retraits). Demander que WAKA puisse choisir qui paie les frais (« ALLOW_CLIENT_OVERRIDE »), pour que le client paie exactement le prix. |
| **Cooms** | Clé API et adresse de la passerelle, comme sur ton PC. Avoir du crédit SMS. |
| **Google Maps** | Une clé **serveur** limitée à l'IP du serveur, avec les API Routes et Places. Une clé **carte** pour l'application, limitée à l'application Android `com.waka.waka_mobile` (empreinte SHA-1 ci-dessous) et au site `https://<domaine>/*`. |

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

## 4. Construire et déposer WAKA (toi)

Sur ton PC, la base locale démarrée :

1. Compiler et vérifier le serveur :
   ```powershell
   powershell -ExecutionPolicy Bypass -File tools\build-backend.ps1 -JavaHome "C:\Program Files\Eclipse Adoptium\jdk-21.0.12.101-hotspot" -MavenHome "$env:USERPROFILE\WAKA-local\tools\apache-maven-3.10.0"
   ```
2. Construire l'application Android signée, la version web et l'administration pour ton domaine :
   ```powershell
   powershell -ExecutionPolicy Bypass -File tools\build-release.ps1 -Domain waka-cm.com -JavaHome "C:\Program Files\Eclipse Adoptium\jdk-21.0.12.101-hotspot"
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
3. Relance `configurer-services.sh` (étape 3). Laisse tout vide sauf la dernière question : colle ton identifiant. WAKA redémarre et te donne toutes les fonctions de l'administration, une seule fois.
4. Ouvre `https://admin.<domaine>`. Connexion : ton numéro, le code SMS, puis l'application d'authentification (Google Authenticator ou Microsoft Authenticator). La clé s'affiche une seule fois au premier accès.

Les agents suivants sont nommés depuis l'administration (onglet **Habilitations**).

---

## 6. Donner l'application aux testeurs

- **Android** : envoie `WAKA.apk` (dans `%USERPROFILE%\WAKA-local\livraisons\<date>\`) par WhatsApp ou par e-mail. Sur le téléphone : ouvrir le fichier, puis autoriser « installer des applications inconnues » pour WhatsApp ou le navigateur.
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
| Voir si WAKA tourne | `ssh ubuntu@IP "systemctl status waka --no-pager"` |
| Lire le journal | `ssh ubuntu@IP "sudo journalctl -u waka -n 50 --no-pager"` |
| Redémarrer | `ssh ubuntu@IP "sudo systemctl restart waka"` |
| Revenir à la version précédente du serveur | `ssh ubuntu@IP "sudo cp /opt/waka/waka-backend.jar.precedent /opt/waka/waka-backend.jar && sudo systemctl restart waka"` |
| Sauvegardes de la base | dans `/var/backups/waka/` sur le serveur, une par jour, 14 jours |
| Nouvelle version | refaire l'étape 4 |

Ne garde pas de copie des sauvegardes sur un PC partagé : elles contiennent des données personnelles, chiffrées par la clé maîtresse.

---

## 9. Publier sur le Play Store (après le vrai test)

État au 3 décembre 2026 : l'application se construit au format Play Store (`WAKA-playstore.aab`, signé de la même clé que l'APK), et vise Android 16 (API 36). Il reste :

| Étape | Qui | Coût |
|---|---|---|
| Compte développeur Google Play (https://play.google.com/console), vérification d'identité | toi | 25 $ une seule fois |
| **Compte personnel** : un test fermé avec **au moins 12 testeurs inscrits pendant 14 jours de suite** avant d'avoir droit à la publication publique. Un compte d'entreprise (numéro D-U-N-S, donc entreprise immatriculée) en est dispensé. Source : https://support.google.com/googleplay/android-developer/answer/14151465 | toi et tes testeurs | 0 |
| **Nom de paquet définitif** : aujourd'hui `com.waka.waka_mobile`. Il ne pourra **plus jamais changer** après le premier envoi au Play Store : à décider avant. | fondateur | 0 |
| Fiche : nom, description courte (80 caractères) et longue, icône 512 x 512, bannière 1024 x 500, au moins deux captures d'écran | à préparer | 0 |
| **Politique de confidentialité** publique (page du domaine) et **page de suppression de compte** (exigée pour une application avec comptes) | à écrire, avec l'e-mail de contact du fondateur | 0 |
| Questionnaires de la console : sécurité des données, classification du contenu, public visé, fonctions financières (portefeuille, Mobile Money), localisation au premier plan seulement (mode chauffeur) | toi, avec mes réponses préparées | 0 |

**iPhone** : la version web suffit pour le test et le lancement. L'App Store demande un compte Apple Developer (99 $ par an) et un Mac pour construire l'application : à décider plus tard.
