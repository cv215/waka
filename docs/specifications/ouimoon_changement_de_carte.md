# Changer de carte sans friction

Fondateur, 20 décembre 2026 :
- « fais en sorte que quand je migrerai vers une autre carte qu'il n'y ait pas de friction dans le changement » ;
- formulaire : « Bouton dans l'admin » ;
- « mais pas que le basculement sur le passager hein chauffeur compris aussi » ;
- « je ne parle pas de la map Mapbox, je parle de ma map MapLibre » ;
- formulaire sur les prix : « Accepter l'écart » ;
- formulaire sur la distance avec MapLibre : « Notre moteur ».

## Intention

Le fondateur veut passer de Google à sa propre carte : MapLibre (affichage libre et gratuit), les rues d'OpenFreeMap et notre moteur de routes installé sur le serveur. Les passagers et les chauffeurs passent, chacun de leur côté. Le passage doit tenir en un seul geste, dans les deux sens. Pas de nouvelle version à chaque fois, pas de fichier à recopier, pas de mélange interdit par Google.

## Ce qui gêne aujourd'hui

- La version en ligne (685a86a) ne connaît que Google et Mapbox.
- La carte MapLibre existe sur la branche `guide-vocal-maplibre` (136acbd, partie de 6efc566). Elle a été en ligne le 19 décembre de 16 h 36 à 19 h 05, puis retirée. Elle ne contient pas les décisions prises après : voix du temps restant, ligne qui suit la voiture, boutons Waze et Google Maps, passagers sur Google.
- Le serveur devine la carte d'après les clés : une clé Mapbox présente veut dire Mapbox (`LocalAppAssembly.routes()`, `places()`).
- `tools/build-release.ps1` réécrit `maps-config.js` avec le jeton Mapbox à chaque construction. Une construction peut donc changer de carte sans prévenir.
- Les chauffeurs sont fixés sur Google.
- Le 19 décembre, chaque aller-retour a demandé une nouvelle mise en ligne et un script de retour.

## Objectifs

1. Deux réglages dans l'administration, réservés au fondateur : « Carte des passagers » et « Carte des chauffeurs ». Chacun vaut Google ou Ouimoon (MapLibre).
2. Le serveur, le site et Android suivent seuls ces réglages, sans redémarrage. Une fois cette version installée, plus aucune nouvelle version n'est nécessaire pour basculer.
   - Le serveur suit en moins d'une minute.
   - Un téléphone suit à son prochain retour au premier plan, ou au début de sa prochaine commande.
   - Une course en cours garde sa carte jusqu'à la fin.
3. Jamais de contenu Google (route, lieu, temps) sur une carte MapLibre. Le contenu de notre moteur et de nos lieux peut aller sur n'importe quelle carte.
4. Avec Ouimoon, aucun appel à Google :
   - notre moteur mesure la distance du prix et les temps (« Notre moteur ») ;
   - la recherche d'adresses passe par nos lieux, et par la base de l'État (IGN) dans le Nord.
5. Les clés Google restent en place : basculer n'efface rien.

## Non-objectifs

- Pas de bascule automatique sur un quota (refusée plus tôt par le fondateur).
- Pas de nouveau fournisseur payant. Mapbox n'est plus proposé.
- Les prix des voyages entre villes ne changent pas.
- Pas de voix qui lit les virages (décision du 19 décembre).
- Pas de serveur de rues à nous pour l'instant : OpenFreeMap est public, gratuit et sans clé. On pourra l'installer chez nous plus tard sans changer le geste.

## Anti-objectifs (échec même si « ça marche »)

- Une carte vide, ou plus de prix, après une bascule.
- Un contenu Google sur une carte MapLibre : les conditions de Google l'interdisent, et Google peut couper la clé.
- Une clé secrète dans une page ou une application.
- Une bascule faite par quelqu'un d'autre que le fondateur, ou sans trace.
- Une course qui change de carte en route.

## Approches étudiées

| Approche | Avantages | Inconvénients |
|---|---|---|
| **Bouton dans l'administration (retenue)** | Le fondateur bascule seul, en une minute, avec une trace | Le plus de travail : réglage en base, droits, relecture par un second agent |
| Commande sur le PC | Moins de travail | Passe par une commande ou par l'assistant, avec un redémarrage de 15 s |
| Bascule automatique sur quota | Aucun geste | Les gens changeraient de carte en pleine journée ; refusée |

## Faits relevés le 20 décembre

- Notre moteur (Valhalla 3.9.3) tourne sur le serveur.
  - Il n'écoute que la machine elle-même (port 8002) et utilise 1 Go de mémoire au plus.
  - Il couvre le Cameroun et le Nord : il a répondu pour Douala, Yaoundé et Lille-Roubaix.
- Il trouve des routes plus longues que Google sur deux trajets à Douala :
  - Akwa vers Bonapriso : 3,2 km contre 2,9 km (+12 %) ;
  - ouest vers est : 54,1 km contre 47,1 km (+15 %).
  - Les prix mesurés par notre moteur seraient donc plus hauts d'une à trois tranches sur ces trajets.
  - Une course en ville mesurée 55 km par Google peut dépasser 60 km et être refusée.
  - Le fondateur a accepté l'écart. Une mesure sur 100 trajets lui sera montrée avant la première bascule.
- La carte MapLibre du 19 décembre marche sur le site (MapLibre GL JS gardé dans le dépôt) et sur Android (`maplibre_gl` 0.28.1). Elle sait faire :
  - la vue de conduite, inclinée et tournée ;
  - les repères des clients et des clients possibles ;
  - les lieux adaptés au moment ;
  - les styles de jour et de nuit d'OpenFreeMap.

## Conception

### Le réglage (serveur)

- Migration V94, table `maps_choice` : une ligne par public (`passengers`, `drivers`), avec `provider` (`google` ou `ouimoon`), `previous_provider`, `changed_at` et `changed_by`.
- Pas de ligne veut dire Google, c'est-à-dire l'état en ligne aujourd'hui. La migration n'insère rien.
- Lecture avec un cache de 30 secondes au plus.

### Le bouton (administration)

- `GET /api/v1/admin/maps` et `PUT /api/v1/admin/maps/{audience}`, réservés au compte du fondateur, avec la même vérification que ses autres actions réservées.
- Chaque changement :
  - demande une clé d'idempotence ;
  - va au journal d'audit (`MAPS_PROVIDER_CHANGED`, avec l'ancien et le nouveau choix) ;
  - est limité à 20 par jour.
- Le serveur refuse une bascule impossible, avec la raison écrite. Le bouton est alors grisé avec cette raison :
  - vers Ouimoon : notre moteur ne répond pas à un trajet témoin à Douala, ou notre liste de lieux est vide ;
  - vers Google : la clé Google du serveur manque.
- L'écran montre l'état de notre moteur, et les appels Google du jour sur le plafond du jour (compteurs V91).

### Les services de carte (serveur)

- **Google** : les services actuels, sans changement.
- **Ouimoon** :
  - un nouveau service de routes sur notre moteur (distance, temps, tracé), qui reprend le client HTTP de `ValhallaTurnByTurn` (branche `guide-vocal-maplibre`) ;
  - la recherche d'adresses dans nos lieux, et à l'IGN pour le Nord.
- Un aiguillage remplace les instances fixes de `LocalAppAssembly` et délègue à chaque appel :
  - les prix des passagers suivent la « Carte des passagers » ;
  - les temps d'approche, les propositions et les routes du chauffeur suivent la « Carte des chauffeurs ».
- `driverRoadsApart`, `clientsSeeRoadsOf` et `pickupWithin` sont recalculés à chaque appel, au lieu d'être fixés au démarrage.
- Le cache des routes par quartier (12 h) prend le service dans sa clé. La distance d'un devis déjà fait ne change jamais.
- La production refuse toujours de démarrer sans aucun service de carte (`PRODUCTION_MAPS_REQUIRED`).

### Jamais de contenu Google sur MapLibre

- Chaque écran envoie la carte qu'il affiche (`X-Ouimoon-Carte: google|ouimoon`) avec les demandes qui rendent un tracé ou des lieux.
- Le serveur ne rend un tracé ou un lieu de Google qu'à un écran qui annonce `google`.
- Un écran qui annonce `ouimoon`, ou rien (ancienne version), reçoit les tracés de notre moteur et nos lieux. Ils sont gratuits et permis sur toutes les cartes.
- La recherche d'adresses suit donc la carte de l'écran qui demande, passager ou chauffeur.
- La distance et le prix ne dépendent jamais de cet en-tête. Un écran qui ment ne change ni le prix ni le service payé, et les plafonds V91 limitent les appels Google.

### Une course garde sa carte

- La carte de la course est notée quand elle est acceptée.
- Jusqu'à la fin de la course :
  - le serveur dessine ses tracés avec cette carte ;
  - le téléphone garde cette carte sur les écrans de la course, y compris la vue de conduite.
- Le changement arrive à la course suivante.

### Ce que demandent les téléphones et le site

- `GET /api/v1/public/maps` (sans compte, limité en débit) rend :
  - le choix des passagers et celui des chauffeurs ;
  - l'identifiant de style de carte Google ;
  - les adresses fixes des styles OpenFreeMap.
  - Aucun secret.
- L'application (site et Android) demande cette réponse à l'ouverture, au retour au premier plan et au début de chaque commande, avec un cache d'une minute.
- Sans réponse du serveur, elle garde le dernier choix connu, ou Google la première fois.
- Les deux cartes sont dans l'application (`google_maps_flutter`, `maplibre_gl`).
  - La carte Mapbox sort de l'application, comme sur la branche du 19 décembre.
  - Le code Mapbox du serveur reste, endormi et non proposé.
- Un appareil qui ne sait pas afficher MapLibre (navigateur sans WebGL) montre Google avec nos tracés et nos lieux, sans appel Google.
- `maps-config.js` ne garde que la clé Google du navigateur. `tools/build-release.ps1` n'y écrit plus de jeton Mapbox : le piège disparaît.
- Le site sert MapLibre GL JS lui-même (`./maplibre/`). La CSP en observation ajoute `tiles.openfreemap.org`.

### Chauffeurs

- Seule la carte MapLibre du 19 décembre revient (`maplibre_ride_map.dart`), branchée dans les écrans d'aujourd'hui. Les changements d'écran de cette branche ne reviennent pas.
- Les décisions prises depuis restent :
  - la ligne suit la voiture (2f72648) ;
  - la voix ne donne que le temps restant ;
  - les boutons Waze et Google Maps restent ;
  - pas de « Publier mon trajet ».
- Avec Ouimoon, toutes les lignes du chauffeur viennent de notre moteur.

## Sécurité (protocole en 14 points)

- **Administration (1, 8)** : routes réservées au fondateur. L'essai d'un autre membre de l'équipe est refusé (403). Journal d'audit.
- **Secrets côté client (3)** : la réponse publique ne contient aucune clé, ce qui est vérifié par un essai.
- **Données invalides (5)** : un public, un choix ou un en-tête hors liste est refusé (400). Un corps trop gros est refusé.
- **Répétitions (7)** : idempotence, 20 changements par jour au plus.
- **Bases et services (14)** : notre moteur n'est joignable que depuis le serveur. Les adresses des styles sont fixées côté serveur ; aucune adresse ne vient du téléphone.
- **Coûts** : avec Ouimoon, zéro appel Google ; les plafonds V91 restent.
- Relecture des droits par un second agent avant la démo.

## Mise en ligne

1. Démo d'abord. La bascule est faite dans les deux sens avec une course rejouée, côté passager et côté chauffeur.
2. Mesure de l'écart de distance sur 100 trajets, montrée au fondateur.
3. Sur ouimoon.com, le réglage vaut Google au départ : rien ne change pour personne.
4. Android : une nouvelle version, une seule fois (`maplibre_gl`). Ensuite, plus besoin de nouvelle version pour basculer.
5. Une construction ne réécrit plus `maps-config.js` avec un jeton.

## Mes choix (à vérifier en lisant)

- Le bouton propose Google et Ouimoon. Mapbox n'est plus proposé et sort de l'application.
- Une course garde jusqu'au bout la carte de son début.
- Pas de retour automatique sur Google si notre moteur tombe. Dans ce cas :
  - la surveillance envoie un e-mail et l'administration le montre ;
  - l'application affiche « Prix indisponible, réessaie dans un instant » ;
  - le fondateur rebascule d'un geste.
- Un appareil qui ne sait pas afficher MapLibre montre Google avec nos tracés et nos lieux.
- La recherche d'adresses suit la carte de l'écran qui demande.

## Laissé au constructeur

- Le découpage des classes Java de l'aiguillage.
- La forme des réponses JSON, dans le contrat d'API.
- La présentation de l'écran de l'administration, en suivant les écrans existants.
- La manière de recharger la carte du site quand le choix change pendant que la page est ouverte.
- Les réglages de notre moteur, et la mesure des 100 trajets.
