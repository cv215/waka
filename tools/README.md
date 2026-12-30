# Outils du depot

Emplacement des futurs outils reproductibles de construction et controle. Aucun script du coffre, mot de passe, configuration de production ou export personnel ici. Les outils temporaires de preparation restent hors de ce depot.

## Essayer l'application complète sur ce poste (R14, 30 octobre 2026)

**Essai complet à deux, chacun chez soi** : suivre le guide pas à pas [docs/essais/README.md](../docs/essais/README.md).

**Dossier privé** de ce poste (base MySQL, outils, clés protégées par Windows, jamais dans Git) : `%USERPROFILE%\WAKA-local` s'il existe, sinon `%LOCALAPPDATA%\WAKA` (voir `tools\private-root.ps1`). Il est placé hors d'AppData : Windows range ce qu'une app empaquetée écrit sous AppData dans l'espace de cette app, et le supprime quand l'app est réinstallée.

Ce mode sert seulement aux essais sur ce poste (profil `dev`, adresse 127.0.0.1). Trois services payants y sont remplacés par des stand-ins :
- **SMS** : les codes de connexion sont écrits dans `<dossier privé>\backend-local\app\codes-connexion-local.txt` ;
- **Cartes** : les distances sont estimées en ligne droite, multipliées par 1,3 ;
- **Paiements** : ils sont simulés (tout réussit), sauf si des clés de bac à sable Fapshi ont été enregistrées.

1. Démarrer MySQL : `tools\mysql\start-mysql.ps1` sur un poste installé avec `tools\mysql\install-mysql.ps1` (voir le [guide de reprise](../docs/reprise/README.md)), ou `<dossier privé>\mysql-local\start-mysql.ps1` sur le poste du fondateur.
2. Compiler le serveur (`tools\build-backend.ps1`), puis lancer :
   `tools\start-dev-backend.ps1 -JavaHome "C:\Program Files\Eclipse Adoptium\jdk-21.0.12.101-hotspot" -LocalApp`
3. Installer l'APK de test sur l'émulateur Android. L'application appelle `http://10.0.2.2:8080`.
4. Se connecter avec un numéro de test : le code s'affiche dans le fichier des codes ci-dessus.

**Sur un iPhone (aperçu web, même Wi-Fi)** : sans Mac, l'application ne s'installe pas sur iPhone. On l'ouvre donc dans Safari.
1. Construire la version web dans `apps/mobile` : `flutter build web --debug --dart-define=WAKA_ENV=dev --dart-define=WAKA_API_BASE_URL=origin`.
2. Le serveur local étant démarré, lancer le relais `tools\serve-web-preview.py`. Il affiche l'adresse à ouvrir sur l'iPhone, par exemple `http://192.168.1.29:8090`. Windows peut demander d'autoriser Python sur le réseau privé.

Le serveur reste fermé au réseau : seul le relais est joignable. La session est gardée dans l'onglet de Safari et disparaît à sa fermeture. Données de test uniquement.

**Premier agent de la base locale** : pour approuver des chauffeurs avec l'administration web, ajouter `-FounderAccount <identifiant>` au démarrage. L'identifiant est l'`accountId` renvoyé par `/api/v1/me` pour votre compte. Cela ne marche qu'une fois par base : les agents suivants sont nommés depuis l'administration (gouvernance).

**Lien de test hors du Wi-Fi** : avec le serveur et l'aperçu web démarrés, lancez `tools\start-test-link.ps1`. Il crée une adresse temporaire `https://…trycloudflare.com`, gratuite et sans compte, vers l'aperçu web. Ne la donnez qu'à vos testeurs, et arrêtez-la avec Ctrl+C après l'essai. Il faut l'outil `cloudflared` 2026.10.1 de Cloudflare dans `<dossier privé>\tools\cloudflared-2026.10.1\cloudflared.exe` (empreinte SHA-256 vérifiée : `4d2490e7…dc891b6`). L'application accepte cette adresse seulement en https, sous trycloudflare.com, et seulement dans la version de test.

**Administration web sur ce poste** : construire `apps/admin` avec `flutter build web --release --dart-define=WAKA_API_BASE_URL=http://127.0.0.1:8091`, puis lancer `tools\serve-web-preview.py --admin`. Elle s'ouvre sur http://127.0.0.1:8091, sur ce poste seulement, jamais sur le Wi-Fi. Après le code SMS, la page affiche l'identifiant de compte à transmettre à un agent « Habilitations ».

**APK de test avec la carte** : `tools\build-android-preview.ps1` construit l'APK pour l'émulateur avec la clé « waka-carte » enregistrée sur ce poste.

**Essai sur un vrai téléphone Android** :
1. Sur le téléphone, ouvrir Paramètres, puis À propos du téléphone, et toucher 7 fois « Numéro de build ». Ensuite, dans Options pour les développeurs, activer « Débogage USB ».
2. Brancher le téléphone en USB, le déverrouiller et accepter « Autoriser le débogage USB ».
3. Lancer `tools\install-android-phone.ps1`. Le script construit l'APK, l'installe et relie le téléphone au serveur local par le câble (`adb reverse`), sans rien ouvrir sur Internet ni sur le Wi-Fi.
4. Lancer le serveur local, puis ouvrir Ouimoon sur le téléphone.

Le câble doit rester branché pendant l'essai ; après un rebranchement, relancer le script. Le GPS est le vrai : la position est celle du téléphone.

**Clés Google Maps** : lancer `tools\save-google-maps-keys.ps1`, puis coller la clé « waka-serveur » et la clé « waka-carte » avec Ctrl+V. Au démarrage suivant avec `-LocalApp`, les distances et les temps d'approche sont calculés par la route (Google Routes, sans trafic en direct) au lieu du vol d'oiseau.

**SMS des codes de connexion (Cooms, retenu le 23 novembre 2026)** : lancer `tools\save-cooms-key.ps1`, coller la clé d'API Cooms (jamais affichée), puis l'URL de la passerelle affichée dans la console Cooms (par exemple `https://gw-89.cooms.app`). Au démarrage suivant avec `-LocalApp`, de **vrais SMS** partent, pris sur le crédit Cooms. La fenêtre du serveur affiche le mode utilisé. Cooms passe avant SmsPro si les deux sont enregistrés.

**SMS des codes de connexion (SmsPro, en réserve : exige un NIU)** : lancer `tools\save-smspro-key.ps1`, coller la clé d'API SmsPro (jamais affichée), puis taper le nom d'expéditeur déclaré chez SmsPro (par exemple `Ouimoon`). Au démarrage suivant avec `-LocalApp` :
- avec une clé d'essai `smspro_test_…`, rien ne part et rien n'est facturé ; le code s'écrit aussi dans le fichier des codes ;
- avec une clé réelle, de **vrais SMS facturés** partent. La fenêtre du serveur affiche le mode utilisé.

**Paiements SasPay (retenu le 23 novembre 2026)** : créer un compte bac à sable sur SasPay (gratuit, sans papiers), créer une clé secrète `sk_test_...`, puis lancer `tools\save-saspay-keys.ps1` et coller la **clé**, le **secret de signature** des notifications (facultatif ici, ce poste n'en reçoit pas) et une **adresse e-mail de contact** (SasPay l'exige pour chaque paiement). Au démarrage suivant avec `-LocalApp`, les paiements passent par SasPay. En bac à sable, aucun vrai argent : le **dernier chiffre du numéro** décide du résultat (0 réussi, 1 échec, 2 solde insuffisant, 9 reste en attente). MTN reçoit une demande sur le téléphone ; pour Orange Money, l'application ouvre la page de paiement SasPay. Avec une clé `sk_live_...`, c'est du **vrai argent** : déclarer alors l'IP du serveur dans SasPay pour les retraits. SasPay passe avant MoneyFusion, CamPay et Fapshi.

**Paiements MoneyFusion (en réserve depuis le 23 novembre 2026, VRAI argent)** : MoneyFusion n'a **aucun mode d'essai**, chaque paiement prend du vrai argent. Sur https://moneyfusion.net, créer une application dans « API de paiement », y déclarer l'**adresse IP publique** de ce poste (sinon tout est refusé), puis lancer `tools\save-moneyfusion-keys.ps1` et coller le **lien API** de l'application et, pour les retraits, la **clé privée** (« Paramètre »). Sans clé privée, les retraits sont refusés sans rien envoyer. Le payeur ne reçoit pas de demande sur son téléphone : l'application ouvre la **page de paiement MoneyFusion**, où il choisit MTN ou Orange et confirme avec son code. Ce poste ne reçoit pas de notifications : Ouimoon revérifie les paiements en attente toutes les 30 secondes. MoneyFusion passe avant CamPay et Fapshi si plusieurs sont enregistrés. Frais affichés pour le Cameroun : 3 %.

**Paiements CamPay (démo, en réserve depuis le 23 novembre 2026 : le réel exige une entreprise)** : sur https://demo.campay.net, créer une application, puis lancer `tools\save-campay-keys.ps1` et coller le **jeton d'accès permanent** et la **clé de webhook** de l'application. Au démarrage suivant avec `-LocalApp`, les paiements passent par la démo CamPay (aucun vrai argent). Seuls ces numéros de test sont acceptés en démo : `237677777777` (MTN, réussit), `237677777770` (MTN, échoue), `237699999999` (Orange, réussit), `237699999990` (Orange, échoue). CamPay passe avant Fapshi si les deux sont enregistrés.

**Clés de bac à sable Fapshi** : lancer `tools\save-fapshi-keys.ps1` et coller chaque valeur quand elle est demandée. Les clés sont protégées par Windows pour votre compte, jamais affichées et jamais versées dans Git. Au démarrage suivant avec `-LocalApp`, les paiements passent par le bac à sable Fapshi.

La clé maîtresse locale est créée une seule fois dans `<dossier privé>\Secrets\local-app-master.dpapi`. Il ne faut pas la supprimer : les données chiffrées de la base locale en dépendent.

## Surveillance d'ouimoon.com depuis l'extérieur (19 décembre 2026)

Le fondateur, après l'audit d'ouverture : « Les 4 corrections ». Le Worker Cloudflare `tools\surveillance-worker` vérifie toutes les 5 minutes la base de données (`/api/v1/health/database`) et la page d'accueil d'ouimoon.com, avec un second essai 20 secondes plus tard. Après deux vérifications manquées de suite, il écrit au fondateur « Ouimoon ne répond plus » (ce qui ne marche pas, depuis quelle heure), puis un rappel toutes les 3 heures, puis « Ouimoon répond de nouveau » avec la durée de la panne. Chaque lundi matin, un bilan de la semaine prouve qu'il marche toujours. Il n'a aucune adresse web et n'accepte aucune demande ; il n'envoie que depuis surveillance@ouimoon.com. L'adresse du fondateur est son seul secret, mis par `tools\installer-surveillance.ps1` sans être affiché. Compris dans l'offre Workers payante déjà prise. Vérifications : `node --test test/` dans le dossier du Worker.
