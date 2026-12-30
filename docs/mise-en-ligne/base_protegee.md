# La base protégée : fonctionnement et reprise après une panne

Fondateur, 16 décembre 2026 : « vérifie que tu as rendu impossible une trafication des chiffres sur le compte des personnes ». Cette page s'adresse à la personne qui a la main sur le serveur. Les règles elles-mêmes sont dans [le contrat de l'API](../specifications/ouimoon_contrats_api.md).

## La première mise en ligne

`proteger-base.sh` se lance avant la livraison : `installer-livraison.sh` refuse une livraison tant que la base n'est pas protégée, et ne change alors rien.

Au premier démarrage, le serveur scelle tout ce que la base contient déjà. Il écrit dans son journal ce qu'il tient pour vrai à partir de là. À lire une fois : `sudo journalctl -u waka --no-pager -o cat | grep 'SCEAUX DEPART'`. Chaque `GRANT` (droit), `POST` (poste) et `INVITATION` doit avoir été donné par le fondateur.

## Ce qui se passe à chaque démarrage

`proteger-base.sh`, lancé une seule fois, installe `/opt/waka/preparer-base.sh` et l'outil de reprise `/opt/waka/resceller-argent.sh`. Ce script passe avant chaque démarrage du service `waka` :

1. Si le programme ou la base a changé, la base est copiée dans `/var/backups/waka/waka_prod-avant-….sql.gz`, service arrêté. La copie est gardée 14 jours. Si elle est impossible (disque plein), rien n'est changé et le service ne démarre pas : faire de la place, puis `sudo systemctl start waka`.
2. Les migrations sont appliquées par un compte créé pour cette minute, puis supprimé.
3. Le compte du service garde le droit de lire et d'écrire des lignes, table par table. Pour l'argent (`ledger_entry`, `ledger_late_seal`, `ledger_checkpoint`, `ledger_alarm`, `money_seal`), les comparaisons avec SasPay (`provider_check`) et le journal des actions (`audit_event`), il peut seulement lire et ajouter, sans choisir le numéro de la ligne. Dans `provider_gap`, il peut seulement fermer un écart.
4. Les droits sont relus dans la base. S'ils sont trop larges, le service ne démarre pas.

Conséquence pour les migrations à venir : elles ne doivent jamais ajouter de ligne dans `admin_grant`, `admin_staff_post` ni dans les tables de l'argent. Une telle ligne n'aurait pas de sceau et serait tenue pour une fraude.

## Une migration s'arrête au milieu

MySQL ne sait pas annuler une migration commencée. Le service reste arrêté, et le journal dit `BASE migrations arretees`.

1. Lire la cause : `sudo journalctl -u waka -n 40 --no-pager`.
2. Arrêter les essais répétés : `sudo systemctl stop waka`.
3. Garder d'abord la base abîmée, pour comprendre : `sudo sh -c 'umask 077; mysqldump --routines --triggers waka_prod | gzip > /var/backups/waka/waka_prod-abimee.sql.gz'`.
4. Remettre la base copiée juste avant, la seule dont le nom n'a pas de date (`waka_prod-avant-<empreinte>.sql.gz`). Les autres viennent de mises à jour réussies : chacune garde la base d'avant sa mise à jour, et son nom finit par la date et le numéro de la migration atteinte ensuite.
   `sudo mysql -e "DROP DATABASE waka_prod; CREATE DATABASE waka_prod CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci"`, puis
   `sudo sh -c 'gunzip -c /var/backups/waka/waka_prod-avant-<empreinte>.sql.gz | mysql waka_prod'`.
5. Remettre le programme précédent : `sudo cp -p /opt/waka/waka-backend.jar.precedent /opt/waka/waka-backend.jar`. C'est toujours le dernier qui a démarré, même si la livraison ratée a été lancée plusieurs fois ou arrêtée au milieu.
6. Redémarrer : `sudo systemctl start waka`. Rien n'est perdu : le service était arrêté quand la copie a été faite.

## Revenir à un programme d'avant les sceaux (avant V84)

Le programme précédent démarre sur la base protégée. Il écrit ses lignes d'argent sans sceau, car il ne connaît pas les sceaux. Quand le programme récent revient, il tient donc ces lignes pour fausses : les retraits s'arrêtent et le fondateur reçoit une alerte. **Ne pas choisir « Retirer cet argent » dans l'administration** : cela retirerait de vrais dépôts et de vrais gains. Lancer plutôt, sur le serveur :

`sudo bash /opt/waka/resceller-argent.sh`

À lancer aussitôt : d'ici là, les personnes inscrites sous l'ancien programme, ou qui y ont changé de mot de passe, ne peuvent pas se connecter. Si un dépôt ou un retrait vient d'être demandé, attendre une ou deux minutes qu'il se termine : les derniers paiements de l'ancien programme peuvent aussi changer la lecture, et il faut alors relancer le script. Le service redémarre et relit tout sans rien changer. Le script montre ensuite ce qui n'a pas de sceau :

- `ARGENT` : le nombre de lignes d'argent sans sceau, leur somme et le nombre de comptes. Elle doit correspondre aux dépôts, courses et retraits faits sous l'ancien programme ;
- `GRANT` (droit), `POST` (poste), `INVITATION`, `OFFER` (offre), `PAYMENT`, `REFUND`, `BONUS` (parrainage, avec leur somme) et `FACTOR` (authentificateur) : les 20 premiers de chaque sorte, un par ligne, avec le début de leur numéro. **Chaque droit et chaque poste montré doit avoir été donné par le fondateur** ;
- les autres sortes : seulement leur nombre. Aucune adresse ni aucun numéro de téléphone n'est affiché ;
- `laisses` : ce qui n'est jamais scellé à nouveau, car un voleur a pu l'écrire. Deux cas :
  - le mot de passe, le numéro de retrait, le compte Google ou l'adresse e-mail qui ont changé sans le serveur, sur un compte qu'il connaissait déjà. La personne refait son mot de passe ou confirme son numéro avec un code reçu par e-mail. Le bouton Google reste refusé pour ce compte : elle se connecte par e-mail. Une **adresse** changée, elle, ne reçoit aucun code : il faut remettre l'ancienne dans la base, ou la personne ouvre un nouveau compte ;
  - la référence donnée par SasPay (`PAYMENT_REFERENCE`, `WITHDRAWAL_REFERENCE`) pour un dépôt ou un retrait **encore en attente**. Il ne se termine plus tout seul : le super administrateur le règle dans « Argent », une heure après la demande au plus tôt, après l'avoir regardé chez SasPay. Les finances ne le peuvent pas, car le serveur n'a plus la réponse de SasPay. Un dépôt réglé ainsi comme « reçu » peut faire apparaître deux écarts une seule fois, « Argent reçu chez SasPay, inconnu d'Ouimoon » et « Compté dans Ouimoon, jamais reçu chez SasPay » : c'est le même dépôt, pas un vol.

Il faut alors écrire `SCELLER`. Ce qui vient d'être montré est scellé, une seule fois, et les retraits rouvrent. Si quelque chose a été ajouté ou changé depuis la lecture, rien n'est scellé : relancer le script et relire. Toute autre réponse ne scelle rien. Si un vol de l'accès à la base est possible, changer d'abord son mot de passe.

Les personnes qui se sont connectées sous l'ancien programme devront parfois se connecter à nouveau, une fois.

## Remettre une ancienne sauvegarde

Une sauvegarde ramène aussi les soldes d'avant. **Une personne qui a retiré de l'argent depuis le retrouverait dans son solde et pourrait le retirer une seconde fois.** Les sceaux de la sauvegarde sont bons : le serveur ne peut pas le deviner. Il faut donc fermer les retraits avant de redémarrer.

1. `sudo systemctl stop waka`, puis remettre la sauvegarde comme ci-dessus.
2. Refaire les migrations manquantes et les droits, service arrêté : `sudo /opt/waka/preparer-base.sh`
3. Fermer les retraits :
   `sudo mysql waka_prod -e "INSERT INTO ledger_alarm (gate_hash,reason,raised_at) SELECT DISTINCT gate_hash,'CHECKPOINT_MISSING',UTC_TIMESTAMP(6) FROM ledger_entry"`
4. `sudo systemctl start waka`. L'administration affiche « Retraits arrêtés » et « Un contrôle déjà enregistré a disparu » : c'est l'alerte posée à l'étape 3. Les courses et les paiements continuent.
5. Dans « Argent », toucher « Contrôler maintenant ». La comparaison avec SasPay remonte à 30 jours au plus :
   - « Argent sorti de SasPay, inconnu d'Ouimoon » : un retrait fait depuis la sauvegarde. Le solde de cette personne est trop élevé d'autant ;
   - « Argent reçu chez SasPay, inconnu d'Ouimoon » : un dépôt fait depuis la sauvegarde. Il manque au solde de cette personne.
6. Régler ces sommes avant de toucher « Rouvrir les retraits ». Aucun bouton ne corrige un solde à ce jour : la correction se prépare avec le programme, jamais à la main dans la base.

`resceller-argent.sh` rouvre les retraits. Si le serveur signale aussi autre chose, ne le lancer qu'après l'étape 6.

## L'authentificateur d'une personne est perdu

Pour un membre de l'équipe, le fondateur le retire de l'équipe puis l'invite à nouveau. Pour le fondateur lui-même :

`sudo bash /opt/waka/resceller-argent.sh --authentificateur`

Le service redémarre et accepte un nouvel authentificateur, une seule fois, pour le compte du fondateur (l'adresse `WAKA_FOUNDER_EMAIL`, confirmée). Il faut l'ajouter tout de suite : se connecter à l'administration avec son adresse et son mot de passe, puis « Afficher le QR code ». Rien d'autre ne change et rien n'est scellé.

Effacer la ligne dans la base ne sert à rien : le serveur refuse alors tout nouvel authentificateur. Quelqu'un qui n'aurait volé que l'accès à la base ne peut donc pas prendre la place du fondateur.

## Ce que cette protection n'arrête pas

- Une personne qui a la main sur le serveur entier (compte root) peut tout faire, y compris sceller de fausses lignes.
- Changer la clé maîtresse rend tous les sceaux illisibles : il faut alors sceller à nouveau.
- Un compte ouvert pendant qu'un ancien programme travaillait est inconnu du serveur récent. Son mot de passe, son numéro et son adresse sont scellés comme ils sont, même si un voleur les a changés entre-temps. Le script n'en montre que le nombre : ne pas laisser un ancien programme en ligne plus longtemps que nécessaire.
- Quelqu'un qui a volé l'accès à la base peut encore **bloquer** de l'argent, des courses ou des comptes, en abîmant des lignes. Il ne peut pas créer d'argent, envoyer un retrait sur un autre téléphone, ni se connecter à la place de quelqu'un. Il peut rouvrir une session terminée seulement s'il en a déjà le jeton. Il peut aussi marquer « approuvé » le dossier d'un chauffeur, ou « payé » son abonnement : ces deux informations n'ont pas de sceau. Le détail est dans [les décisions](../decisions/README.md), à la date du 16 décembre 2026.
