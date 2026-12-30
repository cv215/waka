# Voyages : heures calculées, escales et arrêts réels

Fondateur, 22 décembre 2026, sur l'écran « Publier un voyage » :
- « l'heure de depart du voyage je comprends mais l'heure d'arrivée devrait etre calculer par l'app directement (la map) » ;
- « si une escalle est prévu faudrai juste indiquer la durée de l'escalle et pareil ca mettra encore une fois les heures automatiquement ainsi que les heures de reprise de la route biensur avec une marge de sécurité » ;
- « je pensais meme à un système qui fait dire au chauffeur quand il quitte et quand il arrive effectivement à une escalle » ;
- formulaire, lieu hors des 27 villes connues : « elargie juste la liste des villes et fait leur calcul » ;
- formulaire, marge : « +10 %, 10 min au moins » ;
- formulaire, durée d'une escale : « Liste de 15 min à 2 h » ;
- formulaire, escales pendant le voyage : « Deux boutons, heures corrigées ».

## Intention

Le chauffeur ne choisit plus qu'une heure : celle du départ. Ouimoon calcule toutes les autres avec la route réelle, pour qu'elles soient justes et que le chauffeur ne se trompe pas. À une escale, il dit seulement combien de temps il s'arrête. Pendant le voyage, il dit quand il arrive à une escale et quand il en repart : les passagers qui attendent plus loin voient l'heure corrigée, et ceux qui montent à l'escale sont prévenus.

## Ce qui existe aujourd'hui (version en ligne e280a46f)

- Le chauffeur choisit la date et l'heure de chaque arrêt à la main (`publish_voyage_page.dart`). Chaque arrêt a une seule heure (`voyage_stop.planned_at`).
- Les lieux sont du texte libre. Le téléphone et le serveur y reconnaissent 27 villes (`CameroonCities`, `connection_zone.dart`).
- Le serveur sait déjà lire la route entre deux de ces villes : distance, temps, tracé (`VoyageRoads`, une lecture par jour et par paire, 100 lectures par jour au plus, 15 nouvelles par compte). Les passagers voient ce temps de route, et la voiture en direct pendant le voyage.
- Pendant le voyage, le chauffeur a « Je pars » et « Je suis arrivé » pour le voyage entier, rien aux escales (`VoyageLiveService`).
- Les règles d'argent des places s'appuient sur `planned_at` : remboursement si le voyage ne part pas, paiement du chauffeur 24 h après l'arrivée sauf signalement (`PersistentVoyageService`, `UNSETTLED_SEATS`, `BY_ITSELF`).

## Objectifs

1. Le chauffeur choisit l'heure de départ. Toutes les autres heures sont calculées : arrivée à chaque escale, reprise de la route, arrivée finale.
2. Une escale se règle par sa durée : 15 min, 30 min, 45 min, 1 h, 1 h 30 ou 2 h.
3. Chaque tronçon compte le temps de route, sa part des pauses prévues (10 min et 30 min, gardées), et une marge de sécurité de 10 % du temps de route, 10 minutes au moins. Le résultat est arrondi aux 5 minutes supérieures.
4. Tous les lieux du Cameroun de notre liste peuvent servir d'arrêt : 414 villes et près de 24 000 villages, chacun avec sa région et ses coordonnées.
5. Pendant le voyage, deux boutons à chaque escale : « Arrivé à Édéa », puis « Je repars d'Édéa ». Les heures des arrêts suivants se corrigent selon le retard réel. Ceux qui montent à cette escale reçoivent une notification à l'arrivée du chauffeur.

## Hors du champ

- L'heure choisie à la main pour un lieu inconnu : tout lieu vient désormais de la liste.
- La détection automatique des escales par la position.
- Les voyages hors du Cameroun.
- Les règles d'argent : elles ne changent pas (voir « Données »).

## Approches

| | Comment | Pour | Contre |
|---|---|---|---|
| A | Les 414 villes copiées dans l'application, reconnues dans le texte comme aujourd'hui | Rien à demander au serveur pendant la saisie | Les villages restent inconnus ; une liste de plus à tenir dans le téléphone |
| **B (choisie)** | Suggestions pendant la saisie, tirées de notre liste de lieux sur le serveur (villes d'abord, puis villages, avec la région) ; le lieu choisi garde ses coordonnées | Villes et villages ; homonymes séparés par la région ; aucune liste dans le téléphone | Une recherche de plus sur le serveur, à limiter |
| C | Texte libre, deviné par le serveur à la publication | Rien ne change à l'écran | Erreurs silencieuses sur les homonymes, aucune heure visible avant l'envoi |

Choix de l'équipe : B. Le fondateur a demandé le calcul pour tous les lieux, et seule B couvre les villages sans risque d'homonyme. La liste des 27 villes reste telle quelle pour les connexions par ville, les statistiques et les courses en ville : l'élargir aurait changé ces chiffres.

## Conception

### Écran « Publier un voyage »

```
Départ    [Yaoundé · Centre      ]  Précision : [Mvan, agence   ]
          lun. 23 déc. 7 h 00                     [Choisir]
Escale 1  [Édéa · Littoral       ]  Précision : [gare routière  ]
          arrêt de [30 min ▾]
          arrivée vers 9 h 25 · reprise de la route 9 h 55
Arrivée   [Douala · Littoral     ]  Précision : [Akwa           ]
          arrivée vers 11 h 20
Temps de trajet : 4 h 20, escale et marge comprises
```

- Le champ du lieu propose des suggestions dès 2 lettres. Un lieu doit être choisi dans la liste.
- La précision est facultative : 40 caractères au plus, comme « Mvan, agence ».
- Les heures se recalculent à chaque changement : lieu, durée d'escale, pauses, heure de départ.
- Si la route ne peut pas être lue, l'écran le dit et propose « Réessayer ». Le bouton « Publier » reste grisé, avec la raison sous le bouton.
- Les règles actuelles restent : départ dans 1 h au moins et 60 jours au plus, 48 h au plus du départ à l'arrivée, 6 arrêts au plus.

### Calcul

Pour le tronçon de l'arrêt i à l'arrêt i+1 :

- route = temps de la route entre les deux lieux ;
- pauses = part des pauses prévues, au prorata du temps de route (règle actuelle de `VoyagePlan`) ;
- marge = 10 % de la route, 10 minutes au moins ;
- tronçon = route + pauses + marge, arrondi aux 5 minutes supérieures.

Ensuite :

- arrivée(i+1) = départ(i) + tronçon ;
- départ(i+1) = arrivée(i+1) + durée de l'escale (0 pour l'arrivée finale).

Le serveur fait seul le calcul qui compte. Le téléphone n'envoie que :
- les lieux ;
- les précisions ;
- les durées d'escale ;
- l'heure de départ ;
- les pauses ;
- les places et les prix.

Le serveur ne reprend jamais une heure envoyée par le téléphone.

### Serveur

- `GET /api/v1/voyage-places?q=` : compte connecté, 10 lieux au plus (villes puis villages, chacun avec son identifiant, son nom et sa région), à partir de 2 caractères. Les appels sont limités par compte et par minute. Les lieux viennent de `lieux-cameroun.tsv.gz`, de genre `ville` ou `village`.
- `POST /api/v1/voyage-times` : le même calcul qu'à la publication, sans rien enregistrer. L'écran s'en sert pour afficher les heures. Les appels sont limités par compte.
- `POST /api/v1/voyages` accepte le nouveau format (identifiants de lieux, précisions, durées d'escale). L'ancien format, avec une heure par arrêt, reste accepté pour les applications pas encore mises à jour, jusqu'à ce que la version minimale Android soit relevée.
- La route entre deux lieux : `VoyageRoads` est étendu aux coordonnées de deux lieux de la liste, avec le même cache d'un jour par paire et les mêmes plafonds. Avec notre moteur, la lecture ne coûte rien ; avec Google, le plafond de 100 lectures par jour reste.

### Données (migration V101)

`voyage_stop` reçoit des colonnes facultatives : `place_id`, `latitude`, `longitude`, `arrives_at`, `wait_minutes` (contrôle : 0, 15, 30, 45, 60, 90 ou 120). Elle reçoit aussi `arrived_at` et `left_at`, les heures réelles annoncées par le chauffeur.

`planned_at` garde son sens actuel : l'heure où la voiture quitte l'arrêt, ou l'heure d'arrivée pour le dernier arrêt. Les règles d'argent restent donc identiques.

À une escale, `planned_at` vaut l'heure de reprise. Un passager qui descend à une escale voit donc son paiement et son délai de signalement partir de la reprise, jusqu'à 2 h plus tard que l'arrivée. C'est en faveur du passager. Une revue par un second agent le confirme, puisque l'argent dépend de ces heures.

Les voyages déjà publiés gardent leurs colonnes vides et s'affichent comme avant.

### Pendant le voyage

- `POST /api/v1/voyages/{id}/stops/{index}/arrival` et `.../departure` : seul le chauffeur du voyage peut s'en servir, une fois le voyage parti. L'index désigne une escale. Le premier appui compte, un second ne change rien. Annoncer une escale plus loin vaut passage des escales précédentes.
- La vue en direct (`LiveView`) donne pour chaque arrêt l'heure prévue d'arrivée, l'heure prévue de départ et les heures réelles. Le retard vaut le dernier événement réel moins son heure prévue, jamais négatif. Les arrêts suivants affichent l'heure prévue plus le retard, avec « prévu à » quand elles diffèrent.
- Écran du chauffeur : quand le prochain arrêt est une escale, le bouton « Arrivé à Édéa » apparaît, puis « Je repars d'Édéa ». Le dernier arrêt garde « Je suis arrivé ».
- Notification à l'arrivée à une escale, envoyée aux passagers payés qui y montent : « Ton chauffeur est arrivé à Édéa, reprise de la route vers 9 h 55. » Au départ d'une escale avec 15 minutes de retard ou plus, une notification part aux passagers des arrêts suivants : « Retard d'environ 20 min : arrivée à Douala vers 11 h 40. » Il n'y en a qu'une par escale.

### Écrans des passagers

- Une escale montre l'arrivée et la reprise : « Édéa : arrivée 9 h 25, reprise 9 h 55 ».
- Pour un passager, l'heure de montée est la reprise de l'arrêt où il monte, et l'heure d'arrivée celle de l'arrêt où il descend.

## Décisions de l'équipe après relecture (22 décembre 2026)

Questions soulevées par une relecture indépendante, tranchées sans changer ce que le fondateur a demandé :

1. **Moteur des heures enregistrées : toujours notre moteur de routes** (celui de la carte Ouimoon, sur le serveur), quel que soit l'écran du téléphone. Raisons : l'heure fixe des délais d'argent, elle ne doit pas dépendre d'un en-tête envoyé par le téléphone ; notre moteur ne coûte rien et n'a pas le plafond de 100 lectures de Google ; aucune heure tirée de Google n'est montrée sur notre carte (règle du 20 décembre). Ses temps sont un peu plus longs que ceux de Google entre deux villes : c'est prudent. Si notre moteur ne répond pas, la publication est refusée avec « Réessayer ». Le tracé dessiné pour les passagers reste celui d'aujourd'hui.
2. **Les boutons d'escale informent, ils ne changent pas les règles d'argent.** L'annulation, la vente des places et le paiement suivent toujours les heures prévues, comme aujourd'hui. « Je repars » reste possible même si un passager attendu à cette escale n'est pas monté : l'application le dit d'abord au chauffeur et lui demande de confirmer. Un passager laissé à quai garde le recours actuel (signalement, assistance).
3. **Les applications pas encore mises à jour continuent de marcher.** Elles lisent les réponses du serveur de façon stricte : un champ nouveau les ferait échouer. Les nouvelles informations (arrivée, reprise, durée d'escale, heures réelles, retard) ne sont envoyées qu'aux applications qui les demandent par un paramètre de requête. Le fondateur peut ensuite relever la version minimale Android depuis l'administration (lot 1).
4. **Lieux hors des 27 villes pendant le voyage.** Un arrêt choisi dans la liste garde ses coordonnées : le suivi en direct (arrêt atteint, descente) s'en sert, avec un rayon de 3 km pour une ville et 1,5 km pour un village, au lieu de la règle des 3 heures. La recherche des passagers continue de chercher dans le texte de l'arrêt, qui contient le nom du lieu. Les alertes de trajet restent sur les 27 villes : les étendre est une suite possible, hors de ce travail.
5. **Une seule heure d'arrivée pour le passager.** Avec une position récente, l'estimation par la position ajoute maintenant les escales restantes. Sans position, c'est l'heure prévue plus le retard annoncé. La notification de retard part du même calcul.
6. **Homonymes.** Une suggestion de village affiche aussi la ville la plus proche : « Nkolbisson · Centre · près de Yaoundé ». Deux lieux de même nom à moins de 2 km l'un de l'autre n'en font qu'un.

## Sécurité (protocole en 14 points)

- Le serveur calcule les heures lui-même ; les durées d'escale sont prises dans la liste fixe ; chaque lieu est vérifié dans notre liste (points 4 et 5).
- Les recherches et les calculs ne servent qu'aux comptes connectés et sont limités par compte. Les événements d'escale ne comptent qu'une fois (point 7).
- Seul le chauffeur du voyage annonce ses escales. Des tests vérifient qu'un autre compte, un passager ou un index hors limites sont refusés (points 1, 2 et 8).
- Les noms de lieux viennent de notre liste et s'affichent comme du texte. La précision est limitée à 40 caractères (point 11).
- Aucune clé nouvelle, aucun nouveau chemin d'argent.

## Tests attendus

- Le calcul seul : marge minimum, 10 %, arrondi aux 5 minutes, pauses au prorata, durées d'escale.
- La publication : heures recalculées par le serveur, refus d'une durée hors liste, d'un lieu inconnu, d'une route introuvable, et respect des règles actuelles (1 h, 60 jours, 48 h).
- L'ancien format, toujours accepté.
- Les événements d'escale : réservés au chauffeur, enregistrés une seule fois, dans l'ordre, refusés avant le départ.
- La vue en direct : retard propagé aux arrêts suivants, jamais d'heure plus tôt que prévue.
- Les écrans : suggestions, heures affichées, boutons d'escale, refus visibles sur l'écran du bouton.
- Une course entière sur la démo, avec deux téléphones Android virtuels (carte graphique du PC).
