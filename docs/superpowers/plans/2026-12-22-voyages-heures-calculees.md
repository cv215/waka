# Voyages : heures calculées, escales par durée, arrêts réels (plan d'implémentation)

> **Pour les agents :** SOUS-COMPÉTENCE REQUISE : superpowers:executing-plans (exécution dans la session). Les étapes se cochent (`- [ ]`).

**But :** le chauffeur ne choisit que l'heure de départ ; Ouimoon calcule l'arrivée à chaque escale, la reprise de la route et l'arrivée finale, puis corrige les heures pendant le voyage d'après les boutons d'escale du chauffeur.

**Architecture :**
- Le serveur tient une liste de lieux de voyage (villes et villages de `lieux-cameroun.tsv.gz`) et calcule les heures avec notre moteur de routes.
- Le téléphone propose les lieux, affiche le calcul du serveur et envoie lieux, durées et départ, jamais d'heures.
- Les nouvelles informations ne vont qu'aux applications qui les demandent (`heures=1`). La vue en direct, lue sans rigidité, les porte toujours.

**Technique :** Spring Boot 21, MySQL 8.4 et Flyway (V101), Flutter (application unique, variantes client et chauffeur).

**Conception :** `docs/specifications/ouimoon_voyages_heures_calculees.md` (bc0d173b), avec les décisions de l'équipe après relecture.

## Contraintes générales

- Marge : 10 % du temps de route d'un tronçon, 10 minutes au moins. Tronçon = route + part des pauses + marge, arrondi aux 5 minutes supérieures.
- Durée d'escale : 15, 30, 45, 60, 90 ou 120 minutes, rien d'autre.
- Règles conservées : départ dans 1 h au moins et 60 jours au plus, 48 h au plus du départ à l'arrivée, 2 à 6 arrêts, prix de 1 à 10 000 F.
- Précision d'un arrêt : 40 caractères au plus. Texte enregistré de l'arrêt : « nom » ou « nom, précision », 60 caractères au plus.
- Les heures enregistrées viennent toujours de notre moteur (`MapsRouter.drawingFor(MapProvider.OUIMOON)`), sinon d'une ligne droite (`RoutePathProvider.STRAIGHT`) quand aucun moteur n'est configuré (développement et tests).
- `planned_at` garde son sens actuel : l'heure où la voiture quitte l'arrêt, ou l'arrivée pour le dernier arrêt. Les requêtes d'argent ne changent pas.
- Les applications pas encore mises à jour gardent les réponses d'aujourd'hui, au champ près.
- Chaque texte affiché passe par `tr('…')` et reçoit sa traduction dans `apps/mobile/lib/core/l10n/english.dart`.
- Messages de commit en français, qui citent le fondateur, sans tiret cadratin et sans trace d'IA.
- Prochaine migration libre : V101. Prochain numéro de contrat : K78, à ajouter dans `docs/specifications/ouimoon_contrats_api.md`.
- Banc d'essai du serveur : `powershell -ExecutionPolicy Bypass -File C:\Users\frang\WAKA-local\essai-voyages\tests\tests-voyages.ps1 -Filtre <Classe>`, avec sa propre base sur le port 3342.
- Tests Flutter : `flutter test <fichier>` dans `apps/mobile`, une seule exécution à la fois.

## Points de vigilance de la revue

1. Un arrêt dont le texte a été modifié après le choix d'une suggestion : le lieu retenu reste celui choisi, et la précision ne peut pas dépasser 40 caractères.
2. L'heure de départ change alors qu'un calcul est déjà en route : le dernier calcul demandé est le seul affiché. Test dans la tâche 8.
3. Notre moteur ne répond pas pendant la publication : refus 503 `ROUTE_UNAVAILABLE` affiché sous le bouton avec « Réessayer », et rien n'est enregistré. Tests dans les tâches 5 et 8.
4. Un chauffeur touche « Je repars » à une escale où un passager payé n'est pas monté : l'application le lui dit et demande de confirmer. Test dans la tâche 9.
5. Un voyage publié avant cette version, sans lieux ni durées : il s'affiche et se suit comme avant, sans planter ni montrer d'heure vide. Tests dans les tâches 5, 6 et 9.

---

### Tâche 1 : liste des lieux de voyage (serveur)

**Fichiers :**
- Créer : `backend/src/main/java/com/waka/mobility/voyage/VoyagePlaces.java`
- Test : `backend/src/test/java/com/waka/mobility/voyage/VoyagePlacesTest.java`

**Interfaces :**
- Produit : `public record Place(String id, String name, String region, String near, double latitude, double longitude, boolean town)`. `near` est la ville la plus proche, parmi les lieux de genre `ville`, pour un village ; null pour une ville.
- Produit : `public static VoyagePlaces load()`, qui lit `/geo/lieux-cameroun.tsv.gz` et ne garde que les genres `ville` et `village`.
- Produit : `VoyagePlaces(InputStream tsv)`, pour les tests.
- Produit : `List<Place> search(String query)`, 10 résultats au plus. Les villes passent avant les villages, puis le poids le plus fort. Le dernier mot tapé est cherché comme début de mot, sans tenir compte des accents ni des majuscules, dans le nom et dans les autres noms.
- Produit : `Optional<Place> byId(String id)`.
- Produit : `static final int SHOWN = 10`.

- [ ] **Étape 1 : écrire les tests qui échouent.** Ils portent sur un petit TSV écrit dans le test (9 colonnes, comme le vrai fichier) :
  - `searchFindsTownsBeforeVillages` : avec « Edea » (ville, Littoral) et un village « Edea Bas », `search("ede")` rend d'abord la ville ;
  - `searchIgnoresAccentsAndCase` : `search("ÉDÉ")` trouve « Edea » ;
  - `villageKnowsNearestTown` : le `near` du village vaut la ville la plus proche ;
  - `namesakesWithin2KmAreOne` : deux villages « Ndom », même région, à 1,5 km l'un de l'autre, ne donnent qu'un résultat ; à 5 km, ils en donnent deux ;
  - `shortOrLongQueryIsEmpty` : `search("e")` et une requête de 101 caractères rendent une liste vide ;
  - `byIdFindsOnlyListedPlaces` : `byId` d'un identifiant inconnu, d'un identifiant hors du motif `[A-Za-z0-9_-]{3,40}` ou d'un lieu de genre `ecole` rend `Optional.empty()` ;
  - `realListLoads` : `VoyagePlaces.load()` trouve « Yaoundé » et « Douala » comme villes, et au moins 20 000 lieux en tout.
- [ ] **Étape 2 :** lancer `tests-voyages.ps1 -Filtre VoyagePlacesTest`. Résultat attendu : échec à la compilation (classe absente).
- [ ] **Étape 3 :** écrire `VoyagePlaces`. Les mots vont dans un index trié (`TreeMap`, comme `OwnPlacesProvider.plain`), pour chercher par début de mot avec `subMap`. Pour la ville la plus proche, une grille de 0,5° suffit.
- [ ] **Étape 4 :** relancer les tests. Résultat attendu : tous passent.
- [ ] **Étape 5 :** commit « Voyages : la liste des lieux, villes et villages du Cameroun (fondateur, 22 décembre : « élargis juste la liste des villes ») ».

### Tâche 2 : le calcul des heures (serveur, sans base)

**Fichiers :**
- Créer : `backend/src/main/java/com/waka/mobility/voyage/VoyageTimes.java`
- Test : `backend/src/test/java/com/waka/mobility/voyage/VoyageTimesTest.java`

**Interfaces :**
- Produit : `public record StopTime(Instant arrivesAt, Instant leavesAt)`.
- Produit : `public static List<StopTime> plan(Instant departure, List<Integer> legSeconds, List<Integer> waitMinutes, int shortBreaks, int mealBreaks)`.
  - `legSeconds` a n-1 valeurs pour n arrêts ; `waitMinutes` en a n, avec 0 pour le premier et le dernier.
  - Le premier arrêt vaut (departure, departure) ; le dernier a `leavesAt == arrivesAt`.
- Produit : `public static final Set<Integer> STOPOVER_MINUTES = Set.of(15, 30, 45, 60, 90, 120)`, avec `MARGIN_PERCENT = 10`, `MIN_MARGIN = Duration.ofMinutes(10)` et `STEP = Duration.ofMinutes(5)`.
- Produit : `public static Duration leg(int routeSeconds, Duration breakShare)`.

- [ ] **Étape 1 : écrire les tests qui échouent.**
  - `longLegGetsTenPercent` : 12 600 s sans pause donnent 3 h 30 + 21 min, soit 3 h 55 une fois arrondi. Départ 07:00, arrivée 10:55.
  - `shortLegGetsTenMinutes` : 1 200 s donnent 20 + 10, soit 30 min.
  - `breaksSharedByDriving` : deux tronçons de 3 600 s et une pause repas donnent 15 min de pause chacun, donc 60 + 15 + 10 = 85 min par tronçon.
  - `stopoverWaitMovesTheRest` : départ 07:00, tronçons de 3 600 s et 3 600 s, escale de 30 min. L'escale arrive à 08:10 et repart à 08:40 ; l'arrivée est à 09:50.
  - `unknownWaitRefused` : une durée de 20 min lève `IllegalArgumentException`.
  - `lengthsMustMatch` : des tailles de listes incohérentes lèvent `IllegalArgumentException`.
- [ ] **Étape 2 :** lancer `-Filtre VoyageTimesTest`. Résultat attendu : échec de compilation.
- [ ] **Étape 3 :** écrire `VoyageTimes`. Les pauses annoncées valent courtes × 10 + repas × 30 minutes, réparties au prorata des secondes de route de chaque tronçon. La marge vaut max(10 % de la route, 10 min). La somme est arrondie au multiple de 5 minutes supérieur.
- [ ] **Étape 4 :** relancer les tests. Résultat attendu : tous passent.
- [ ] **Étape 5 :** commit « Voyages : le calcul des heures, marge de 10 % et 10 minutes au moins (formulaire du fondateur) ».

### Tâche 3 : la route entre deux lieux, avec notre moteur (serveur)

**Fichiers :**
- Modifier : `backend/src/main/java/com/waka/mobility/voyage/VoyageRoads.java`
- Test : `backend/src/test/java/com/waka/mobility/voyage/VoyageRoadsTest.java`

**Interfaces :**
- Utilise : `VoyagePlaces.Place` (tâche 1).
- Produit : un constructeur `VoyageRoads(RoutePathProvider roads, Clock clock, int perAccountADay, int maxReadsADay)`. Le constructeur actuel garde 15 et 100.
- Produit : `public Optional<Road> betweenPlaces(String account, VoyagePlaces.Place from, VoyagePlaces.Place to)`.
  - La clé du cache vaut `"lieux;" + from.id() + ">" + to.id()`, sans l'écran.
  - Mêmes règles de fraîcheur (1 jour) et de nouvel essai (10 min) qu'aujourd'hui.
  - Rend empty pour deux lieux identiques.
- Produit : une exception `RouteUnavailableException` quand le moteur ne répond pas ; empty seulement quand aucune route n'existe.

- [ ] **Étape 1 : écrire les tests qui échouent** dans `VoyageRoadsTest`, avec un faux moteur qui compte ses appels :
  - `placesRoadReadOncePerDay` ;
  - `placesRoadIgnoresTheScreen` : même résultat avec `MapScreen` sur GOOGLE et sur OUIMOON ;
  - `placesPerAccountCap` : avec un plafond de 3, la quatrième paire nouvelle du jour rend `Optional.empty()` sans appel au moteur ;
  - `placesEngineDownThrows`.
- [ ] **Étape 2 :** lancer `-Filtre VoyageRoadsTest`. Résultat attendu : les nouveaux tests échouent.
- [ ] **Étape 3 :** écrire `betweenPlaces`. Il réutilise les verrous, le cache, `failed` et `allowed(account)` existants, avec les plafonds de l'instance.
- [ ] **Étape 4 :** relancer les tests. Résultat attendu : tous passent, les 8 anciens compris.
- [ ] **Étape 5 :** commit.

### Tâche 4 : rechercher un lieu et calculer les heures (serveur, API K78)

**Fichiers :**
- Créer : `backend/src/main/java/com/waka/mobility/voyage/VoyageSchedule.java`
- Créer : `backend/src/main/java/com/waka/identity/api/VoyageTimesController.java`
- Modifier : `backend/src/main/java/com/waka/operations/infrastructure/LocalAppAssembly.java`
  - nouveau bean `VoyageSchedule`, alimenté par `new VoyageRoads(router == null ? STRAIGHT : router.drawingFor(MapProvider.OUIMOON), clock, 60, 2000)` ;
  - la même liste de lieux pour tous les beans ;
  - le contrôleur est déclaré comme les autres ;
  - les chemins sont ajoutés à la configuration CORS du site chauffeur si celle-ci liste les chemins (voir `AdminWebCorsConfiguration` et le filtre du site chauffeur).
- Modifier : `docs/specifications/ouimoon_contrats_api.md` (K78)
- Test : `backend/src/test/java/com/waka/identity/api/VoyageTimesControllerTest.java`, sur le modèle de `VoyageLiveControllerTest`
- Test : `backend/src/test/java/com/waka/mobility/voyage/VoyageScheduleTest.java`

**Interfaces :**
- Utilise : les tâches 1 à 3.
- Produit : `VoyageSchedule.Planned plan(String account, Instant departure, List<StopInput> stops, int shortBreaks, int mealBreaks)`.
  - `record StopInput(String placeId, String detail, int waitMinutes)`.
  - `record PlannedStop(VoyagePlaces.Place place, String text, Instant arrivesAt, Instant leavesAt, int waitMinutes)`.
  - `record Planned(List<PlannedStop> stops)`.
  - Le texte de l'arrêt vaut « nom » ou « nom, précision » (60 caractères au plus).
  - En cas d'échec, lève `VoyageException` avec un nouveau code : `UNKNOWN_PLACE` (400), `ROUTE_UNAVAILABLE` (503) ou `NO_ROAD` (422), ou `invalid()` pour une durée, un nombre d'arrêts ou une précision hors règle.
- Produit : `List<VoyagePlaces.Place> places(String account, String query)`, limité à 60 appels par minute et par compte (`RATE_LIMITED`, 429 avec Retry-After, comme les autres limites).
- Produit : `GET /api/v1/voyage-places?q=…`, pour un compte connecté.
  - Réponse : `{"places":[{"id","name","region","near"}]}`, où `near` est absent pour une ville.
- Produit : `POST /api/v1/voyage-times`, pour un compte connecté, 20 appels par minute.
  - Corps : `{"departureAt","stops":[{"placeId","detail","waitMinutes"}],"shortBreaks","mealBreaks"}`.
  - Réponse : `{"stops":[{"place","arrivesAt","leavesAt","waitMinutes"}]}`.
  - Le corps fait au plus 4 096 octets, et les champs inconnus sont refusés.

- [ ] **Étape 1 : écrire les tests qui échouent.**
  - Contrôleur :
    - `placesNeedsSession` → 401 ;
    - `placesBadQuery` (1 caractère, 101 caractères) → 400 ;
    - `timesUnknownField` → 400 ;
    - `timesWaitNotInList` → 400 ;
    - `timesSevenStops` → 400 ;
    - `timesEngineDown` → 503 avec le code `ROUTE_UNAVAILABLE` ;
    - `timesHappyPath` : le JSON attendu, heures en ISO-8601 UTC.
  - Service :
    - `planUsesOurEngineOnly` ;
    - `detailTrimmedAnd40Max` ;
    - `textIs60Max` ;
    - `firstAndLastWaitMustBeZero` ;
    - `placesRateLimited` : le 61e appel de la minute est refusé.
- [ ] **Étape 2 :** lancer `-Filtre "VoyageTimesControllerTest,VoyageScheduleTest"`. Résultat attendu : échec.
- [ ] **Étape 3 :** écrire le service, le contrôleur et l'assemblage. Le lecteur JSON suit le style strict de `VoyageController.read`.
- [ ] **Étape 4 :** relancer les tests. Résultat attendu : tous passent.
- [ ] **Étape 5 :** compléter K78 dans le document des contrats, puis commit.

### Tâche 5 : publier avec les heures calculées (serveur, V101)

**Fichiers :**
- Créer : `backend/src/main/resources/db/migration/V101__voyage_stop_times.sql`.
  - Il ajoute à `voyage_stop` :
    - `place_id VARCHAR(40) NULL` ;
    - `latitude DECIMAL(9,6) NULL` et `longitude DECIMAL(9,6) NULL` ;
    - `arrives_at DATETIME(6) NULL` ;
    - `wait_minutes SMALLINT NULL`, avec le contrôle `wait_minutes IN (0,15,30,45,60,90,120)` ;
    - `arrived_at DATETIME(6) NULL` et `left_at DATETIME(6) NULL`.
  - Il ajoute `voyage_late_notice (gate_hash, voyage_id, stop_index, PRIMARY KEY (...))`, pour n'envoyer qu'une notification de retard par escale.
- Modifier : `backend/src/main/java/com/waka/mobility/voyage/PersistentVoyageService.java`
- Modifier : `backend/src/main/java/com/waka/identity/api/VoyageController.java`
- Test : `backend/src/test/java/com/waka/identity/api/VoyagePlannedMySqlVerificationTest.java`. Il est nouveau, sur le modèle de `VoyageSeatsMySqlVerificationTest`.
- Test : `VoyageControllerTest`, pour le choix du format et le paramètre `heures`.

**Interfaces :**
- Utilise : `VoyageSchedule.plan` (tâche 4).
- Produit : `PersistentVoyageService.publishPlanned(char[] token, String client, UUID key, Instant departure, List<VoyageSchedule.StopInput> stops, int seats, Map<String,Integer> prices, int shortBreaks, int mealBreaks)`.
  - Il calcule avec `VoyageSchedule` en dehors de la transaction, puis enregistre `planned_at = leavesAt`, `arrives_at`, `wait_minutes`, `place_id` et les coordonnées.
  - Toutes les règles actuelles s'appliquent aux heures calculées.
  - L'idempotence garde la clé actuelle. L'empreinte canonique inclut lieux, durées et départ.
- Produit : un composant `List<StopTimes> times` de `VoyageView` (`record StopTimes(Instant arrivesAt, int waitMinutes)`), annoté `@JsonInclude(NON_NULL)`.
  - Il n'est rempli que si la requête porte `heures=1`. Sinon il reste null et le JSON reste celui d'aujourd'hui.
  - Pour un voyage ancien, `arrivesAt` vaut `planned_at` et `waitMinutes` 0.
- Produit : le contrôleur choisit le nouveau format quand le corps contient `departureAt`, l'ancien sinon. Les deux à la fois → 400.

- [ ] **Étape 1 : écrire les tests qui échouent.** Ils utilisent un faux moteur à temps fixe :
  - `publishComputesTimes` : Yaoundé, Édéa (30 min), Douala, départ J+1 07:00. Les heures enregistrées valent celles de `VoyageTimes.plan`, et `planned_at` de l'escale vaut la reprise ;
  - `phoneTimesNeverRead` : un corps du nouveau format qui contient aussi `stops[].plannedAt` → 400 ;
  - `oldFormatStillWorks` ;
  - `listWithoutHeuresHasNoTimesKey` / `listWithHeuresHasTimes` ;
  - `oldVoyageTimesFallBack` ;
  - `engineDownNothingStored` → 503, et aucune ligne dans `voyage` ;
  - `rulesStillApply` : un départ dans 30 min est refusé, et une durée totale de plus de 48 h aussi ;
  - `idempotentReplay`.
- [ ] **Étape 2 :** lancer `-Filtre "VoyagePlannedMySqlVerificationTest,VoyageControllerTest"`. Résultat attendu : échec.
- [ ] **Étape 3 :** écrire la migration, le service et le contrôleur. Les requêtes d'argent (`UNSETTLED_SEATS`, `BY_ITSELF`, `KEPT_FOR_CLIENT`, `FOR_NOTICES`) ne sont pas touchées.
- [ ] **Étape 4 :** relancer ces tests, puis `-Filtre "VoyageSeatsMySqlVerificationTest,VoyageLiveMySqlVerificationTest"`, pour vérifier que rien n'a bougé sur l'argent. Résultat attendu : tous passent.
- [ ] **Étape 5 :** commit.

### Tâche 6 : les escales pendant le voyage (serveur)

**Fichiers :**
- Modifier : `backend/src/main/java/com/waka/mobility/voyage/VoyageLiveService.java`
- Modifier : `backend/src/main/java/com/waka/identity/api/VoyageLiveController.java`
- Modifier : `backend/src/main/java/com/waka/notifications/ClientAlerts.java`, et son implémentation : chercher `implements ClientAlerts`
- Test : `VoyageLiveMySqlVerificationTest` et `VoyageLiveControllerTest`

**Interfaces :**
- Produit : `LiveView stopArrived(char[] token, String client, UUID voyageId, int index)` et `LiveView stopLeft(...)`, par `owned(...)`.
  - Le voyage doit être parti et pas fini (sinon `NOT_ON_ROAD`), avec `0 < index < dernier` (sinon `invalid()`).
  - Le premier appui est gardé (`UPDATE … WHERE arrived_at IS NULL`). `stopLeft` remplit aussi `arrived_at` s'il était vide.
- Produit : `POST /api/v1/voyages/{voyageId}/stops/{index}/arrival` et `.../departure`, avec un corps vide.
- Produit : un composant de `LiveView`, `List<StopTiming> timings`, toujours envoyé.
  - `record StopTiming(Instant arrivesAt, Instant leavesAt, int waitMinutes, Instant arrivedAt, Instant leftAt, Instant expectedArrival, Instant expectedLeave)`.
  - Le retard vaut le dernier événement réel moins son heure prévue, jamais négatif. Les heures attendues des arrêts suivants valent l'heure prévue plus le retard.
- Produit : `reached()` se sert des coordonnées de l'arrêt quand elles existent, avec un rayon de 3 km pour une ville et 1,5 km pour un village. Sinon, il garde la règle actuelle des 27 villes.
- Produit : `ClientAlerts.voyageAtStop(UUID client, String place, Instant leavesAt)` et `ClientAlerts.voyageLate(UUID client, String place, int minutes, Instant expectedAt)`, sans son, en méthodes par défaut.
  - `voyageAtStop` part à l'arrivée à l'escale, pour les passagers payés qui y montent (`from_index = index`, `state = 'confirmed'`).
  - `voyageLate` part au départ de l'escale quand le retard atteint 15 min, pour les passagers `confirmed` ou `boarded` dont `to_index > index`. Une seule fois par escale (`voyage_late_notice`).
  - Les deux sont appelées hors transaction.

- [ ] **Étape 1 : écrire les tests qui échouent.**
  - Refus :
    - `otherDriverCannotMarkStop` → 404 ;
    - `passengerCannotMarkStop` → 404 ;
    - `firstAndLastIndexRefused` → 400 ;
    - `beforeDepartureRefused` → 409 `NOT_ON_ROAD`.
  - Comportement :
    - `secondTapChangesNothing` ;
    - `delayMovesLaterStops` : 20 min de retard à l'escale font que l'arrivée attendue est l'arrivée prévue + 20 ;
    - `earlyNeverMovesTimesEarlier` ;
    - `arrivalAlertsBoardersOnly` : un faux `ClientAlerts` ne prévient que le passager qui monte à cette escale ;
    - `lateAlertOncePerStop` ;
    - `oldVoyageTimingsFallBack` ;
    - `villageReachedByCoordinates`.
- [ ] **Étape 2 :** lancer `-Filtre "VoyageLiveMySqlVerificationTest,VoyageLiveControllerTest"`. Résultat attendu : les nouveaux tests échouent.
- [ ] **Étape 3 :** écrire le service, le contrôleur et les notifications. Les textes des notifications sont ceux de la conception :
  - « Ton chauffeur est arrivé à {lieu}, reprise de la route vers {heure}. » ;
  - « Retard d'environ {n} min : arrivée à {lieu} vers {heure}. »
- [ ] **Étape 4 :** relancer les tests. Résultat attendu : tous passent.
- [ ] **Étape 5 :** commit.

### Tâche 7 : modèles et appels de l'application

**Fichiers :**
- Modifier : `apps/mobile/lib/features/identity/data/voyage_models.dart`
  - `VoyageView.times` est facultatif : le champ `times` est accepté en plus de l'ensemble exact actuel.
  - Nouveau `VoyagePlace(id, name, region, near)`.
- Modifier : `apps/mobile/lib/features/identity/data/voyage_live_models.dart`, pour lire `timings` s'il est présent.
- Modifier : `apps/mobile/lib/features/identity/data/login_gateways.dart`, avec la nouvelle interface `VoyageTimesGateway`.
- Modifier : `apps/mobile/lib/features/identity/data/login_client.dart`
  - Il implémente l'interface.
  - Les lectures de voyages ajoutent `heures=1`.
- Test : `apps/mobile/test/voyage_times_models_test.dart`

**Interfaces :**
- Produit : `VoyageTimesGateway`, qui déclare :
  - `Future<List<VoyagePlace>> voyagePlaces(LoginSession s, String client, String query)` ;
  - `Future<List<PlannedStop>> voyageTimes(LoginSession s, String client, DateTime departure, List<StopChoice> stops, int shortBreaks, int mealBreaks)` ;
  - `Future<VoyageView> publishPlannedVoyage(LoginSession s, String client, String key, DateTime departure, List<StopChoice> stops, int seats, Map<String,int> prices, int shortBreaks, int mealBreaks)` ;
  - `Future<VoyageLive> voyageStopArrived(LoginSession s, String client, String voyageId, int index)` ;
  - `Future<VoyageLive> voyageStopLeft(LoginSession s, String client, String voyageId, int index)`.
- Produit : `StopChoice(VoyagePlace place, String detail, int waitMinutes)`, `PlannedStop(String place, DateTime arrivesAt, DateTime leavesAt, int waitMinutes)` et `StopTiming`, qui reprend les champs de la tâche 6.
- Produit : les erreurs nouvelles se lisent en `PhotoFailure.routeUnavailable` (503) et `PhotoFailure.unknownPlace` (400 `UNKNOWN_PLACE`), et `voyageMessage` sait les dire.

- [ ] **Étape 1 : écrire les tests qui échouent.**
  - `viewWithoutTimesParses` ;
  - `viewWithTimesParses` ;
  - `viewWithUnknownFieldStillFails` : la rigueur reste ;
  - `liveTimingsParse` ;
  - `liveWithoutTimingsParses` ;
  - `placeParse` : sans `near` pour une ville.
- [ ] **Étape 2 :** `flutter test test/voyage_times_models_test.dart`. Résultat attendu : échec.
- [ ] **Étape 3 :** écrire les modèles, l'interface et le client. Les tailles maximales suivent celles des appels voisins : 16 Kio pour une liste de lieux, 16 Kio pour un calcul.
- [ ] **Étape 4 :** relancer le test, puis `flutter analyze`. Résultat attendu : tout passe, aucun avertissement.
- [ ] **Étape 5 :** commit.

### Tâche 8 : l'écran « Publier un voyage »

**Fichiers :**
- Modifier : `apps/mobile/lib/features/voyages/presentation/publish_voyage_page.dart`
- Modifier : `apps/mobile/lib/features/voyages/presentation/voyages_page.dart`, pour passer la passerelle d'heures quand `_gateway is VoyageTimesGateway`
- Modifier : `apps/mobile/lib/core/l10n/english.dart`
- Test : `apps/mobile/test/publish_voyage_times_test.dart`

**Interfaces :**
- Utilise : `VoyageTimesGateway` (tâche 7). `PublishVoyagePage` reçoit trois paramètres nouveaux :
  - `Future<List<VoyagePlace>> Function(String query)? searchPlaces` ;
  - `Future<List<PlannedStop>> Function(DateTime departure, List<StopChoice> stops, int shortBreaks, int mealBreaks)? computeTimes` ;
  - `Future<String?> Function(DateTime departure, List<StopChoice> stops, int seats, Map<String,int> prices, int shortBreaks, int mealBreaks)? onPublishPlanned`.
  Quand ils sont présents, la page prend le nouveau mode. Sinon, l'ancien formulaire reste tel quel.

- [ ] **Étape 1 : écrire les tests de widgets qui échouent.** Ils utilisent de fausses fonctions.
  - Saisie et calcul :
    - `placeMustBeChosenFromSuggestions` : le bouton reste grisé avec « Choisis chaque lieu dans la liste. » tant qu'un lieu est tapé sans être choisi ;
    - `onlyDepartureHasTimePicker` ;
    - `stopoverOffersSixDurations` : 15 min, 30 min, 45 min, 1 h, 1 h 30, 2 h ;
    - `timesShownFromServer` : « arrivée vers 9 h 25 · reprise de la route 9 h 55 » et « arrivée vers 11 h 20 » ;
    - `latestComputationWins` : une première réponse lente arrive après la seconde et n'est pas affichée.
  - Refus :
    - `routeUnavailableShowsRetry` : le message sous le bouton, puis « Réessayer » relance le calcul ;
    - `publishSendsNoTimes` : l'appel reçoit départ, lieux, durées et précisions.
  - `oldModeUnchanged` : sans les nouveaux paramètres, les tests actuels de `voyages_page_test.dart` passent encore.
- [ ] **Étape 2 :** `flutter test test/publish_voyage_times_test.dart`. Résultat attendu : échec.
- [ ] **Étape 3 :** écrire l'écran.
  - `Autocomplete` sur le nom, ou un champ et sa liste, comme la recherche d'adresse existante si elle s'y prête. Le calcul attend 400 ms après le dernier changement, et un compteur de requêtes écarte les réponses périmées.
  - Les durées s'affichent par `tr` : « 15 min », « 1 h », « 1 h 30 ».
  - Les heures suivent le format `_when` existant.
  - Toutes les nouvelles chaînes vont dans `english.dart`.
- [ ] **Étape 4 :** relancer ce test et `test/voyages_page_test.dart`. Résultat attendu : tout passe.
- [ ] **Étape 5 :** commit.

### Tâche 9 : boutons d'escale du chauffeur et heures des passagers

**Fichiers :**
- Modifier : `apps/mobile/lib/features/voyages/presentation/voyage_live_page.dart`
- Modifier : `apps/mobile/lib/features/voyages/presentation/voyage_detail_page.dart`
- Modifier : `apps/mobile/lib/features/voyages/data/voyage_eta.dart`, pour ajouter les escales restantes à l'estimation par la position
- Modifier : `apps/mobile/lib/core/l10n/english.dart`
- Test : `apps/mobile/test/voyage_live_test.dart` et `apps/mobile/test/voyages_page_test.dart`

**Interfaces :**
- Utilise : `StopTiming` et les deux appels d'escale (tâche 7).

- [ ] **Étape 1 : écrire les tests qui échouent.**
  - Chauffeur :
    - `driverSeesArrivedAtStopover` : « Arrivé à Édéa », puis « Je repars d'Édéa », et « Je suis arrivé » seulement au dernier arrêt ;
    - `leavingWithMissingPassengerAsks` : avec un passager payé de cette escale ni monté ni absent, une boîte « 1 passager n'est pas encore monté. Partir quand même ? » apparaît ;
    - `stopButtonsHiddenForOldVoyage` : sans `timings` ni durée, comportement d'aujourd'hui.
  - Passager :
    - `passengerSeesCorrectedTime` : « vers 11 h 40 (prévu 11 h 20) » ;
    - `detailShowsArrivalAndRestart` : « Édéa : arrivée 9 h 25, reprise 9 h 55 » ;
    - `gpsEstimateAddsRemainingWaits` (dans `voyage_eta.dart`).
- [ ] **Étape 2 :** lancer les deux fichiers de test. Résultat attendu : les nouveaux tests échouent.
- [ ] **Étape 3 :** écrire les écrans et l'estimation.
- [ ] **Étape 4 :** relancer ces deux fichiers, puis toute la suite de l'application (`flutter test`), une seule fois et sans autre exécution en parallèle. Résultat attendu : tout passe.
- [ ] **Étape 5 :** commit.

### Tâche 10 : vérifications complètes, démo et essai réel

- [ ] **Étape 1 :** toute la suite du serveur, `tests-voyages.ps1` sans filtre, en arrière-plan (environ 50 minutes). Résultat attendu : 0 échec.
- [ ] **Étape 2 :** revue de toute la branche par un second agent sur le modèle le plus capable, centrée sur :
  - l'argent (les délais restent sur `planned_at`) ;
  - les droits (IDOR des escales) ;
  - les entrées hors règles ;
  - les 14 points de sécurité.

  Corriger les points critiques et importants, chacun avec un test qui échoue d'abord.
- [ ] **Étape 3 :** construire pour la démo (jar, web, admin, APK de démo), installer sur demo.ouimoon.com avec le script de la démo et une sauvegarde, puis vérifier :
  - `/api/v1/voyage-places?q=ede` ;
  - la migration V101 ;
  - le journal sans erreur.
- [ ] **Étape 4 :** essai sur deux téléphones Android virtuels avec `-gpu host`.
  - Le chauffeur publie Yaoundé, Édéa (30 min), Douala, et voit les heures calculées.
  - Un passager réserve Édéa–Douala.
  - Le chauffeur part, touche « Arrivé à Édéa » ; le passager reçoit la notification.
  - Le chauffeur touche « Je repars » avec 20 minutes de retard simulé ; l'heure corrigée s'affiche.
  - Les captures sont gardées.
- [ ] **Étape 5 :** `verif-securite.mjs` et `verif-mobiles.mjs --rapide` sur la démo.
- [ ] **Étape 6 :** mettre à jour la mémoire, les journaux de l'équipe et le guide d'une course, puis proposer la mise en ligne au fondateur par formulaire.
