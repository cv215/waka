# La base protégée : fonctionnement et reprise après une panne

Fondateur, 16 décembre 2026 : « vérifie que tu as rendu impossible une trafication des chiffres sur le compte des personnes ». Cette page s'adresse à la personne qui a la main sur le serveur. Les règles elles-mêmes sont dans [le contrat de l'API](../specifications/ouimoon_contrats_api.md).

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
4. Remettre la base copiée juste avant, la seule dont le nom n'a pas de date (`waka_prod-avant-<empreinte>.sql.gz`). Les autres sont d'anciennes mises à jour réussies : leur nom finit par la date et le numéro de la dernière migration.
   `sudo mysql -e "DROP DATABASE waka_prod; CREATE DATABASE waka_prod CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci"`, puis
   `sudo sh -c 'gunzip -c /var/backups/waka/waka_prod-avant-<empreinte>.sql.gz | mysql waka_prod'`.
5. Remettre le programme précédent : `sudo cp -p /opt/waka/waka-backend.jar.precedent /opt/waka/waka-backend.jar`. C'est toujours le dernier qui a démarré, même si la livraison ratée a été lancée plusieurs fois.
6. Redémarrer : `sudo systemctl start waka`. Rien n'est perdu : le service était arrêté quand la copie a été faite.

## Revenir à un programme d'avant les sceaux (avant V84)

Le programme précédent démarre sur la base protégée. Il écrit ses lignes d'argent sans sceau, car il ne connaît pas les sceaux. Quand le programme récent revient, il tient donc ces lignes pour fausses : les retraits s'arrêtent et le fondateur reçoit une alerte. **Ne pas choisir « Retirer cet argent » dans l'administration** : cela retirerait de vrais dépôts et de vrais gains. Lancer plutôt, sur le serveur :

`sudo bash /opt/waka/resceller-argent.sh`

Le service redémarre et relit tout sans rien changer. Le script montre ensuite ce qui n'a pas de sceau :

- `ARGENT` : le nombre de lignes d'argent sans sceau, leur somme et le nombre de comptes. Elle doit correspondre aux dépôts, courses et retraits faits sous l'ancien programme ;
- `GRANT` (droit), `POST` (poste), `INVITATION`, `OFFER` (offre), `PAYMENT` et `REFUND` : les 20 premiers de chaque sorte, un par ligne, avec le début de leur numéro. **Chaque droit et chaque poste montré doit avoir été donné par le fondateur** ;
- les autres sortes : seulement leur nombre. Aucune adresse ni aucun numéro de téléphone n'est affiché.

Il faut alors écrire `SCELLER`. La base est scellée telle qu'elle est, une seule fois, et les retraits rouvrent. Toute autre réponse ne scelle rien. Si un vol de l'accès à la base est possible, changer d'abord son mot de passe.

Les personnes qui se sont connectées sous l'ancien programme devront parfois se connecter à nouveau, une fois.

## Remettre une ancienne sauvegarde

1. `sudo systemctl stop waka`, puis remettre la sauvegarde comme ci-dessus.
2. `sudo systemctl start waka` : les migrations manquantes et les droits sont refaits tout seuls, car la base a changé.
3. Si les retraits sont arrêtés ensuite, lancer `resceller-argent.sh`.

Les paiements faits depuis la sauvegarde ne sont plus dans la base. La comparaison avec SasPay les signale comme « reçus, jamais crédités », sur 30 jours au plus.

## L'authentificateur d'une personne est perdu

Pour un membre de l'équipe, le fondateur le retire de l'équipe puis l'invite à nouveau. Pour le fondateur lui-même :

`sudo bash /opt/waka/resceller-argent.sh --authentificateur`

Le service redémarre et accepte un nouvel authentificateur, une seule fois, pour le compte du fondateur (l'adresse `WAKA_FOUNDER_EMAIL`, confirmée). Il faut l'ajouter tout de suite : se connecter à l'administration avec son adresse et son mot de passe, puis « Afficher le QR code ». Rien d'autre ne change et rien n'est scellé.

Effacer la ligne dans la base ne sert à rien : le serveur refuse alors tout nouvel authentificateur. Quelqu'un qui n'aurait volé que l'accès à la base ne peut donc pas prendre la place du fondateur.

## Ce que cette protection n'arrête pas

- Une personne qui a la main sur le serveur entier (compte root) peut tout faire, y compris sceller de fausses lignes.
- Changer la clé maîtresse rend tous les sceaux illisibles : il faut alors sceller à nouveau.
- Quelqu'un qui a volé l'accès à la base peut encore **bloquer** de l'argent, des courses ou des comptes, en abîmant des lignes. Il ne peut pas créer d'argent, envoyer un retrait sur un autre téléphone, ni se connecter à la place de quelqu'un. Le détail est dans [les décisions](../decisions/README.md), à la date du 16 décembre 2026.
