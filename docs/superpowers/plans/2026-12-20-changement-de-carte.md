# Changer de carte sans friction : plan d'implémentation

> **Pour les agents :** sous-compétence requise : superpowers:subagent-driven-development ou superpowers:executing-plans, tâche par tâche. Les étapes se cochent (`- [ ]`).

**But :** deux réglages réservés au fondateur choisissent Google ou la carte Ouimoon (MapLibre, rues OpenFreeMap, notre moteur Valhalla), séparément pour les passagers et les chauffeurs. Le serveur, le site et Android suivent sans nouvelle version.

**Architecture :** un réglage en base (V94) lu toutes les 30 s ; un aiguillage serveur choisit à chaque appel le service qui mesure (selon le réglage) et celui qui dessine (selon la carte annoncée par l'écran) ; l'application lit le choix, le garde pendant une course et affiche la carte qui va avec. La carte d'une course est tenue par le téléphone et annoncée par l'en-tête : le serveur dessine selon l'en-tête, sans colonne de plus en base (même effet que « la carte de la course est notée », plus simple).

**Technique :** Spring Boot (Java 21), MySQL 8.4, Flyway ; Flutter (`google_maps_flutter` 2.19.0, `maplibre_gl` 0.28.1) ; Valhalla 3.9.3 sur le serveur.

**Conception :** `docs/specifications/ouimoon_changement_de_carte.md` (commit 4564c1f). Les exécutants lisent les deux.

## Contraintes globales

- Valeurs de fil : `google`, `ouimoon` ; publics : `passengers`, `drivers`. Pas de ligne en base veut dire `google`.
- En-tête : `X-Ouimoon-Carte: google|ouimoon`. Absent veut dire `ouimoon`. Toute autre valeur : 400.
- Cache du réglage côté serveur : 30 s au plus. Cache côté application : 1 min.
- Changements : réservés au détenteur de `AdminFunction.HABILITATIONS` (le fondateur), clé d'idempotence, journal `MAPS_PROVIDER_CHANGED`, 20 par jour au plus.
- Moteur : `WAKA_ROUTE_ENGINE=http://127.0.0.1:8002` ; seuls `127.0.0.1` et `localhost` sont admis.
- Styles OpenFreeMap : `https://tiles.openfreemap.org/styles/positron` (jour) et `https://tiles.openfreemap.org/styles/dark` (nuit).
- Aucune clé dans une réponse publique. Avec Ouimoon : zéro appel Google pour les routes et les lieux.
- Une course garde sa carte jusqu'au bout. Le prix d'un devis ne change jamais.
- Messages de commit en français, avec les mots du fondateur, sans tiret cadratin, sans trace d'outil d'IA. Jamais le mot « test » dans les données saisies.
- Ne pas modifier ni committer `tools/serveur/Caddyfile.modele` : la CSP du serveur se change à la mise en ligne, avec l'accord du fondateur.
- Prochaine migration libre après ce travail : V95.

## Points à surveiller

1. **Notre moteur tombe pendant la journée, réglage sur Ouimoon.** Le devis répond `ROUTE_UNAVAILABLE` (l'application affiche « Prix indisponible, réessaie dans un instant ») et aucun appel Google n'est fait. Essai en tâche 3.
2. **Ancienne version de l'application, sans en-tête.** Elle reçoit nos tracés et nos lieux, jamais ceux de Google. Essai en tâche 4.
3. **Un devis mesuré par Google, redemandé par un écran qui annonce `ouimoon`.** Le tracé est redessiné par notre moteur, ou absent, jamais celui de Google. Essai en tâche 4.
4. **Bascule pendant une course.** Le téléphone garde la carte de la course et l'annonce ; le serveur dessine selon l'en-tête. Essai en tâche 8.
5. **Première ouverture sans réponse du serveur.** L'application montre Google ; ensuite, le dernier choix connu. Essai en tâche 8.

---

### Tâche 1 : le réglage en base

**Fichiers :**
- Créer : `backend/src/main/resources/db/migration/V94__maps_choice.sql`
- Créer : `backend/src/main/java/com/waka/geo/MapProvider.java`, `backend/src/main/java/com/waka/geo/MapsChoice.java`
- Essais : `backend/src/test/java/com/waka/geo/MapProviderTest.java`, `backend/src/test/java/com/waka/geo/MapsChoiceMySqlVerificationTest.java`

**Interfaces :**
- Produit : `enum MapProvider { GOOGLE, OUIMOON; String wire(); static MapProvider parse(String wire) /* IllegalArgumentException("MAP_PROVIDER") */; static MapProvider fromHeader(String value) /* null → OUIMOON */ }`
- Produit : `public final class MapsChoice { enum Audience { PASSENGERS, DRIVERS; String wire(); static Audience parse(String) } record Current(MapProvider provider, MapProvider previous, Instant changedAt) { } MapsChoice(JdbcTemplate jdbc, String gate, Clock clock); Current current(Audience a); MapProvider of(Audience a); void forget(); }`

Tables (style de V91 et V92, commentaires en français) :
- `maps_choice` : `gate_hash`, `audience` (`passengers|drivers`), `provider` (`google|ouimoon`), `previous_provider` (nul ou même liste), `changed_at DATETIME(6)`, `changed_by CHAR(36)` ; clé primaire `(gate_hash, audience)`.
- `maps_choice_change` : `seq` auto, `gate_hash`, `audience`, `provider`, `changed_at`, `changed_by`, `request_mac CHAR(64)`, `payload_mac CHAR(64)`, `UNIQUE (gate_hash, request_mac)`, index `(gate_hash, changed_at)`.
- La migration n'insère aucune ligne.

- [ ] **Étape 1 : écrire les essais**
  - `MapProviderTest` : `parse("google") == GOOGLE`, `parse("ouimoon") == OUIMOON`, `parse("mapbox")` lève, `fromHeader(null) == OUIMOON`, `fromHeader("google") == GOOGLE`, `fromHeader("Google")` lève.
  - `MapsChoiceMySqlVerificationTest.noRowMeansGoogle` : base vide, `of(PASSENGERS) == GOOGLE` et `of(DRIVERS) == GOOGLE`.
  - `aChangeIsSeenWithinThirtySeconds` : lire, insérer `ouimoon` pour `drivers`, avancer l'horloge de 29 s : `GOOGLE` ; de 31 s : `OUIMOON` ; `forget()` rend la nouvelle valeur aussitôt.
  - `aDatabaseErrorKeepsTheLastValue` : base coupée après une lecture `OUIMOON`, lecture suivante : `OUIMOON`, sans exception.
- [ ] **Étape 2 : les lancer, ils échouent** (`MAP_PROVIDER` et la table manquent).
  `powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:/Users/frang/WAKA-local/essai-retour/tests/tests-corrections.ps1 -Filtre "MapProviderTest,MapsChoiceMySqlVerificationTest"`
- [ ] **Étape 3 : écrire V94, `MapProvider` et `MapsChoice`** (cache par public, horodaté par `clock`).
- [ ] **Étape 4 : relancer, tout passe.**
- [ ] **Étape 5 : commit** « Carte : le choix des passagers et des chauffeurs en base (V94), Google tant que rien n'est choisi ».

### Tâche 2 : notre moteur comme service de routes

**Fichiers :**
- Créer : `backend/src/main/java/com/waka/geo/ValhallaRoads.java` (reprend le client HTTP de `ValhallaTurnByTurn`, branche `origin/guide-vocal-maplibre`)
- Essai : `backend/src/test/java/com/waka/geo/ValhallaRoadsTest.java` (serveur `com.sun.net.httpserver` local)

**Interfaces :**
- Produit : `public final class ValhallaRoads implements RoadProvider { public ValhallaRoads(String base); ValhallaRoads(String base, Duration wait); boolean answers(); }` ; `spare()` rend `true`.
- `answers()` : trajet témoin Akwa (4.05, 9.70) vers Bonapriso (4.03, 9.695), 3 s au plus.

Requête : POST `/route`, `{"locations":[{"lat","lon","type":"break"}…],"costing":"auto","directions_type":"none"}`. Mètres = `trip.summary.length` × 1000 ; secondes = `time` arrondi ; tracé = `shape` (polyline à 6 décimales de Valhalla, réencodée à 5 comme `Polylines`). Au plus 8 questions à la fois, réponse de 4 Mio au plus.

- [ ] **Étape 1 : écrire les essais**
  - `measuresARoad` : réponse `{"trip":{"summary":{"length":3.215,"time":267.487},"legs":[{"shape":…}]}}` donne `roadRoute(...)` = `RoadRoute(3215, <tracé>, 267)` et `roadDistanceMetres` = 3215 ; `pickupSeconds` = 267.
  - `noRoadIsNull` : 400 avec `"error_code":171` donne `roadRoute == null`.
  - `aBrokenEngineIsUnavailable` : 500 donne `RouteUnavailableException` ; délai dépassé aussi.
  - `onlyThisMachine` : `new ValhallaRoads("http://10.0.0.1:8002")` lève `IllegalArgumentException("ROUTE_ENGINE_CONFIGURATION")` ; `"http://127.0.0.1:8002/x"` aussi.
  - `answersWhenTheWitnessTripWorks` : `answers()` vrai sur 200, faux sur 500.
- [ ] **Étape 2 : les lancer, ils échouent.**
- [ ] **Étape 3 : écrire `ValhallaRoads`.**
- [ ] **Étape 4 : relancer, tout passe.**
- [ ] **Étape 5 : commit** « Carte : notre moteur mesure les routes (distance, temps, tracé), sans aucun appel extérieur ».

### Tâche 3 : l'aiguillage et son branchement

**Fichiers :**
- Créer : `backend/src/main/java/com/waka/geo/MapsRouter.java`
- Modifier : `backend/src/main/java/com/waka/operations/infrastructure/LocalAppAssembly.java` (`quotes`, `rides`, `voyageLive`, `routes`, `driverRoutes` :445-580), `backend/src/main/java/com/waka/mobility/ride/PersistentRideService.java` (:739-751), `backend/src/main/java/com/waka/mobility/ride/DriverChoice.java` (:73)
- Essais : `backend/src/test/java/com/waka/geo/MapsRouterTest.java`, `backend/src/test/java/com/waka/mobility/quote/QuoteMySqlVerificationTest.java` (ajout)

**Interfaces :**
- Consomme : `MapsChoice`, `MapProvider` (tâche 1), `ValhallaRoads` (tâche 2), `GoogleRoutesProvider`.
- Produit : `public final class MapsRouter { MapsRouter(MapsChoice choice, RoadProvider google, ValhallaRoads ours); RoadProvider measuring(MapsChoice.Audience a); RoutePathProvider drawingFor(MapProvider screen); MapProvider provider(MapsChoice.Audience a); boolean driverRoadsApart(); int maxPickupSeconds(); boolean googleConfigured(); boolean oursAnswers(); }`
  - `measuring(a)` rend une vue qui relit le réglage à chaque appel. Service choisi absent : l'autre. Les deux absents : `RouteUnavailableException`.
  - `drawingFor(GOOGLE)` : Google s'il est configuré, sinon notre moteur ; `drawingFor(OUIMOON)` : notre moteur, ou un dessinateur qui rend `null`.
  - `driverRoadsApart()` : `provider(PASSENGERS) != provider(DRIVERS)`.
  - `maxPickupSeconds()` : 600 avec Google, `MAX_PICKUP_SECONDS_OURS = 750` avec Ouimoon (à revoir après la mesure de la tâche 11).
- Modifie : `PersistentRideService.driverRoadsApart(BooleanSupplier apart)`, `PersistentRideService.pickupWithin(IntSupplier seconds)`, `DriverChoice.pickupWithin(IntSupplier seconds)` : relus à chaque appel.

Branchement : `quotes` reçoit `router.measuring(PASSENGERS)` ; `CachedPickupTimes` et `PersistentRideService` reçoivent `router.measuring(DRIVERS)` ; `voyageLive` reçoit `router.measuring(PASSENGERS)`. Le cache des routes de `PersistentQuoteService` (:193) prend le service dans sa clé : `provider.wire() + ";" + trip`. `PRODUCTION_MAPS_REQUIRED` reste : la production refuse de démarrer sans Google ni notre moteur. La branche Mapbox de `routes()` et `places()` est retirée du branchement (les classes restent).

- [ ] **Étape 1 : écrire les essais**
  - `MapsRouterTest.followsTheChoiceAtEachCall` : réglage passagers `GOOGLE` puis `OUIMOON` (faux `MapsChoice`) ; deux appels de `measuring(PASSENGERS).roadRoute` vont à Google puis à notre moteur.
  - `aMissingServiceFallsBackToTheOther` : Google absent, réglage `GOOGLE` : notre moteur répond.
  - `ourEngineDownMeansNoGoogleCall` : réglage `OUIMOON`, notre moteur lève : `RouteUnavailableException`, compteur Google inchangé (point 1).
  - `apartAndPickupFollowTheTwoChoices` : passagers `GOOGLE`, chauffeurs `OUIMOON` : `driverRoadsApart()` vrai, `maxPickupSeconds()` 750.
  - `QuoteMySqlVerificationTest.theRoadCacheKnowsItsService` : même trajet mesuré sous Google (2874 m), bascule, nouveau devis : mesure de notre moteur (faux moteur, 3215 m), pas la valeur gardée ; le premier devis garde 2874 m.
- [ ] **Étape 2 : les lancer, ils échouent.**
- [ ] **Étape 3 : écrire `MapsRouter`, changer les deux méthodes du service des courses et `LocalAppAssembly`.**
- [ ] **Étape 4 : relancer ces essais, puis `ParallelRequestsMySqlVerificationTest` et `RideMySqlVerificationTest` : tout passe.** Le budget de requêtes peut monter d'une lecture au plus ; l'écrire dans l'essai avec la raison.
- [ ] **Étape 5 : commit** « Carte : le serveur suit le choix des passagers pour les prix et celui des chauffeurs pour les approches, à chaque appel ».

### Tâche 4 : tracés et lieux selon la carte de l'écran

**Fichiers :**
- Modifier : `backend/src/main/java/com/waka/identity/api/MeRequestReader.java` (lecture de l'en-tête), `RideController.java` (:45, :55, :167, :175), `QuoteController.java` (:44), `PlaceController.java` (:55, :72), `PublicPreviewController.java`, `MapPlacesController.java` (:40-45), le contrôleur des voyages en direct
- Modifier : `PersistentRideService.java` (`presence` :313, `proposals` :707, `proposalPaths` :757, `driverWay` :1064, vue d'une course :1882), `PersistentQuoteService.java` (`route` :265, cache des tracés :77), `LocalAppAssembly.java` (beans de lieux :496-515)
- Essais : `backend/src/test/java/com/waka/identity/api/MapScreenHeaderTest.java`, `backend/src/test/java/com/waka/mobility/ride/DrawnForTheScreenMySqlVerificationTest.java`

**Interfaces :**
- Consomme : `MapsRouter.drawingFor(MapProvider)` (tâche 3).
- Produit : `static MapProvider MeRequestReader.mapScreen(HttpServletRequest request)` (en-tête unique ; plusieurs valeurs ou valeur inconnue : 400).
- Chaque méthode du service qui rend un tracé prend `MapProvider screen` en dernier paramètre et dessine avec `router.drawingFor(screen)`. `DriverRoads` devient une paire, une par service.
- `PersistentQuoteService.route(UUID quoteId, MapProvider screen)` : le tracé gardé est rendu tel quel s'il vient de notre moteur ou si `screen == GOOGLE` ; sinon, redessiné par notre moteur, ou `null`. Le cache des tracés garde le service qui a mesuré.
- Lieux : deux beans, `PlacesProvider googlePlaces` (Google puis nos lieux, IGN pour le Nord, comme aujourd'hui) et `PlacesProvider ownPlaces` (nos lieux, IGN pour le Nord). Les contrôleurs de lieux prennent `googlePlaces` seulement si `screen == GOOGLE` et Google est configuré. `MapPlacesController` sert toujours les tuiles de `ownPlaces`.

- [ ] **Étape 1 : écrire les essais**
  - `MapScreenHeaderTest` : sans en-tête `OUIMOON` ; `google` donne `GOOGLE` ; deux en-têtes ou `mapbox` donnent 400.
  - `DrawnForTheScreenMySqlVerificationTest.anOldAppGetsOurLinesOnly` (point 2) : réglage `GOOGLE`, appel de `driver-way` sans en-tête : le tracé vient du faux moteur, compteur `ROUTE_PATH` de Google inchangé.
  - `aGoogleQuoteIsRedrawnForOurMap` (point 3) : devis mesuré par Google, vue de la course avec `ouimoon` : tracé du faux moteur ; moteur absent : `route` nul ; avec `google` : le tracé gardé.
  - `placesFollowTheScreen` : suggestions avec `google` : Google appelé ; avec `ouimoon` : nos lieux seulement, Google pas appelé.
  - `mapPlacesAreServedWhateverTheChoice` : `/api/v1/public/map-places/14/8716/8014` rend 200 avec Google configuré.
- [ ] **Étape 2 : les lancer, ils échouent.**
- [ ] **Étape 3 : écrire la lecture de l'en-tête et passer `screen` jusqu'aux méthodes qui dessinent.**
- [ ] **Étape 4 : relancer ces essais et les essais existants des contrôleurs de course, de devis et de lieux : tout passe.**
- [ ] **Étape 5 : commit** « Carte : un tracé ou un lieu de Google ne va qu'à un écran qui montre Google ; les autres reçoivent ceux de notre moteur ».

### Tâche 5 : le bouton du fondateur, côté serveur

**Fichiers :**
- Créer : `backend/src/main/java/com/waka/identity/admin/MapsAdmin.java`, `backend/src/main/java/com/waka/identity/api/AdminMapsController.java`
- Modifier : `AdminException.java` (codes), `AdminAccessController.java` (:132, statuts), `LocalAppAssembly.java` (bean, modèle :626)
- Essai : `backend/src/test/java/com/waka/identity/admin/AdminMapsMySqlVerificationTest.java`

**Interfaces :**
- Consomme : `MapsChoice`, `MapsRouter.googleConfigured()`, `MapsRouter.oursAnswers()`, `OwnPlacesProvider`, `MapsUsage.usedToday`.
- Produit : `MapsAdmin(PersistentAdminService admin, MapsChoice choice, MapsRouter router, OwnPlacesProvider own, MapsUsage usage, int googleRoutesLimit, int googlePlacesLimit)` (les plafonds lus par `LocalAppAssembly.mapsLimit`) ; `MapsView view(char[] token, String client, char[] adminToken)` ; `ChangeOutcome change(char[] token, String client, char[] adminToken, UUID key, MapsChoice.Audience audience, MapProvider provider)`.
- `record MapsView(Choice passengers, Choice drivers, boolean engineAnswers, boolean googleConfigured, int googleRoutesUsed, int googleRoutesLimit, int googlePlacesUsed, int googlePlacesLimit, int changesLeftToday)` ; `record Choice(String provider, String previous, Instant changedAt, String refusedReason)` ; `record ChangeOutcome(MapsView maps, boolean idempotentReplay)`.
- Routes : `GET /api/v1/admin/maps` ; `PUT /api/v1/admin/maps/{audience}`, corps exactement `{"provider":"google|ouimoon"}`, 256 octets au plus, `Idempotency-Key` obligatoire.
- Codes : `MAPS_ENGINE_DOWN`, `MAPS_PLACES_MISSING`, `MAPS_GOOGLE_KEY_MISSING` (409) ; `RATE_LIMITED` (429) au-delà de 20 changements dans les 24 h.
- Modèle : `PlatformSettingsAdmin.changeDisputeWindow` (`withAdmin(..., AdminFunction.HABILITATIONS, ...)`, `requestHash("waka-maps-choice-v1", ...)`, `auditEvent(now, "MAPS_PROVIDER_CHANGED", actor, "HABILITATIONS", "maps_choice", audience.wire(), "GOOGLE_TO_OUIMOON", session)`). Après un changement, `choice.forget()`.

- [ ] **Étape 1 : écrire les essais**
  - `theFounderSwitchesThePassengers` : 200, `maps_choice` vaut `ouimoon` avec `previous_provider` `google`, une ligne `audit_event` `MAPS_PROVIDER_CHANGED`.
  - `theSameKeyIsAReplay` : même clé, même corps : même réponse, `idempotentReplay` vrai, une seule ligne d'historique ; même clé, autre corps : 409 `IDEMPOTENCY_KEY_REUSED`.
  - `anotherMemberIsRefused` : agent `ASSISTANCE` : 403, rien d'écrit.
  - `twentyChangesADay` : le 21e changement en 24 h : 429 avec `Retry-After`.
  - `badInputs` : public `riders` : 400 ; `{"provider":"mapbox"}` : 400 ; champ en plus : 400 ; 300 octets : 413 ; sans clé : 400.
  - `refusedWithTheReason` : moteur muet : 409 `MAPS_ENGINE_DOWN` ; nos lieux vides : 409 `MAPS_PLACES_MISSING` ; Google sans clé, vers `google` : 409 `MAPS_GOOGLE_KEY_MISSING`. La vue porte la même raison dans `refusedReason`.
  - `theViewShowsTheDay` : `googleRoutesUsed` et `changesLeftToday` exacts après deux changements.
- [ ] **Étape 2 : les lancer, ils échouent.**
- [ ] **Étape 3 : écrire `MapsAdmin`, le contrôleur, les codes et le bean.**
- [ ] **Étape 4 : relancer, tout passe.**
- [ ] **Étape 5 : commit** « Administration : le fondateur choisit la carte des passagers et celle des chauffeurs, avec la raison quand c'est impossible ».

### Tâche 6 : la réponse publique et l'alerte du moteur

**Fichiers :**
- Créer : `backend/src/main/java/com/waka/identity/api/PublicMapsController.java`
- Modifier : `tools/surveillance-worker/src/verifier.js` (et ses essais) : une adresse de plus à surveiller
- Essai : `backend/src/test/java/com/waka/identity/api/PublicMapsControllerTest.java`
- Modifier : `docs/specifications/ouimoon_contrats_api.md` (les trois routes de ce plan et l'en-tête)

**Interfaces :**
- `GET /api/v1/public/maps`, sans compte, corps exactement `{"passengers":"google|ouimoon","drivers":"google|ouimoon","streets":{"day":"…positron","night":"…dark"}}`, `Cache-Control: max-age=30`.
- Limite : `new AddressLimiter(60, Duration.ofMinutes(15), 1000, Duration.ofDays(1), clock)` et `new PublicPreviewController.Ceiling(20_000, 200_000, clock)` (modèle `PublicPreviewController.allow`).
- L'identifiant de style Google reste dans la construction du site (`OUIMOON_GOOGLE_MAP_ID`) : la réponse ne le porte pas.
- `GET /api/v1/health/maps`, sans compte : 200 `{"ok":true}` ; 503 `{"ok":false,"reason":"ROUTE_ENGINE_DOWN"}` quand un des deux publics est sur Ouimoon et que `MapsRouter.oursAnswers()` est faux (réponse gardée 60 s). La santé générale `/api/v1/health` ne change pas (les scripts de mise en ligne s'y fient). Le Worker de surveillance envoie son e-mail habituel sur un 503 de cette adresse.

- [ ] **Étape 1 : écrire les essais**
  - `googleWhenNothingIsChosen` : base vide : `passengers` et `drivers` valent `google`, les deux adresses de styles exactes.
  - `followsTheChoice` : après `drivers` = `ouimoon` et `forget()` : `drivers` vaut `ouimoon`.
  - `noKeyEverLeaves` : la réponse ne contient ni `key`, ni `token`, ni `AIza`, ni `pk.`.
  - `limitedPerAddress` : le 61e appel en 15 min d'une même adresse : 429.
  - `engineDownIsAnAlertOnlyWhenOuimoonIsChosen` : moteur muet et tout sur Google : 200 ; chauffeurs sur Ouimoon : 503 `ROUTE_ENGINE_DOWN`.
  - Essai du Worker : un 503 de `/api/v1/health/maps` produit une alerte « Notre moteur de routes ne répond pas ».
- [ ] **Étape 2 : les lancer, ils échouent.**
- [ ] **Étape 3 : écrire les deux contrôleurs, le contrôle du Worker et le contrat d'API.**
- [ ] **Étape 4 : relancer, tout passe.**
- [ ] **Étape 5 : commit** « Carte : les téléphones lisent le choix de la carte sans aucune clé, et la surveillance prévient si notre moteur tombe ».

### Tâche 7 : l'écran « Cartes » de l'administration

**Fichiers :**
- Créer : `apps/admin/lib/src/maps_page.dart`
- Modifier : `apps/admin/lib/src/admin_api.dart` (modèle `disputeWindow` :848, `setDisputeWindow` :853), `apps/admin/lib/src/models.dart`, `apps/admin/lib/src/shell.dart` (:48, :90, :305), `apps/admin/lib/src/tasks.dart` (:12)
- Essai : `apps/admin/test/maps_page_test.dart`

**Interfaces :**
- Consomme : les routes de la tâche 5.
- Produit : `Future<MapsSettings> maps(ClientSession, String clientRef, AdminSession)` ; `Future<MapsSettings> setMap(ClientSession, String clientRef, AdminSession, String key, String audience, String provider)` ; `class MapsPage extends StatefulWidget { const MapsPage({super.key, required this.session}); }` ; `AdminSection.maps`, visible seulement si `canManageGrants`.

Écran : deux cartes « Carte des passagers » et « Carte des chauffeurs », chacune avec deux choix « Google » et « Ouimoon » ; un choix impossible est grisé avec sa raison ; état du moteur ; appels Google du jour sur le plafond ; changements restants aujourd'hui. Confirmation avant d'envoyer : « Passer la carte des chauffeurs sur Ouimoon ? Les courses en cours gardent leur carte. » La même clé est gardée pour « Réessayer » (modèle `_Pending`).

Messages par code : `MAPS_ENGINE_DOWN` « Notre moteur ne répond pas : la carte Ouimoon n'est pas possible pour l'instant. » ; `MAPS_PLACES_MISSING` « La liste de nos lieux manque sur le serveur. » ; `MAPS_GOOGLE_KEY_MISSING` « La clé Google du serveur manque. » ; `RATE_LIMITED` « 20 changements par jour au plus. Réessaie demain. »

- [ ] **Étape 1 : écrire les essais**
  - `showsBothChoices` : réponse factice : les deux titres, « Google » coché pour les passagers, « Ouimoon » pour les chauffeurs.
  - `aRefusedChoiceIsGreyedWithItsReason` : `refusedReason` `MAPS_ENGINE_DOWN` : bouton désactivé et le message exact.
  - `confirmsThenSendsWithOneKey` : appui, confirmation, échec réseau, « Réessayer » : deux envois avec la même clé.
  - `onlyTheFounderSeesIt` : session sans `HABILITATIONS` : pas d'entrée « Cartes » dans le menu.
- [ ] **Étape 2 : les lancer, ils échouent.** `cd apps/admin && C:/src/flutter/flutter/bin/flutter.bat test test/maps_page_test.dart`
- [ ] **Étape 3 : écrire l'écran, l'appel d'API et l'entrée du menu.**
- [ ] **Étape 4 : relancer, puis toute la suite de l'administration : tout passe.**
- [ ] **Étape 5 : commit** « Administration : l'écran Cartes, Google ou Ouimoon pour les passagers et les chauffeurs ».

### Tâche 8 : l'application lit le choix et le garde pendant une course

**Fichiers :**
- Créer : `apps/mobile/lib/features/rides/application/maps_setting.dart`
- Modifier : `apps/mobile/lib/features/identity/data/login_client.dart` (`_photoSend` :876, `_send` :1266, appels :222, :229, :276, :288, :330, :371, :408, aperçus :314-323), `apps/mobile/lib/features/identity/data/login_gateways.dart`, `apps/mobile/lib/core/presentation/ouimoon_launch.dart` (:84), `apps/mobile/lib/features/home/presentation/home_shell.dart` (:135), `apps/mobile/lib/features/rides/presentation/driver_ride_page.dart` (:235), `apps/mobile/lib/features/rides/presentation/city_ride_page.dart` (`_prices` :520, `_order` :544)
- Essai : `apps/mobile/test/maps_setting_test.dart`

**Interfaces :**
- Produit : `enum MapChoice { google, ouimoon }` ; `class MapsSetting { MapsSetting(MapsGateway gateway, {DateTime Function()? now, KeptMapChoice? kept}); MapChoice get shown; Future<void> refresh({bool force = false}); void holdForRide(String rideId); void release(String rideId); }` ; `abstract class MapsGateway { Future<({MapChoice passengers, MapChoice drivers})> maps(); }` (implémenté par `LoginClient`, `GET /api/v1/public/maps`).
- `shown` : le choix du public de cette application (`appVariant.rides` : passagers, sinon chauffeurs). Il ne change pas tant qu'une course est tenue ; il change à `release`.
- `refresh` : au plus un appel par minute, sauf `force`. Sans réponse : le dernier choix gardé (`KeptMapChoice`, même stockage local que `recent_places.dart`), ou `google` la première fois.
- En-tête : `X-Ouimoon-Carte: shown.name` sur les appels qui rendent un tracé ou des lieux (liste des fichiers ci-dessus).
- Appels de `refresh` : à l'ouverture, au retour au premier plan, au début de `_prices` et de `_order`. `holdForRide` quand une course est acceptée ou retrouvée ; `release` quand elle se termine ou est annulée.

- [ ] **Étape 1 : écrire les essais**
  - `googleTheFirstTimeWithoutServer` (point 5) : passerelle en échec, rien de gardé : `shown == google`.
  - `keepsTheLastKnownChoice` : réponse `ouimoon`, puis passerelle en échec et nouvelle instance : `shown == ouimoon`.
  - `oneCallPerMinute` : deux `refresh()` à 30 s d'écart : un appel ; à 61 s : deux ; `force` : toujours.
  - `aRideKeepsItsMap` (point 4) : `holdForRide("r1")`, la réponse passe à `ouimoon`, `refresh()` : `shown == google` ; `release("r1")` : `shown == ouimoon`.
  - `theHeaderGoesWithPaths` : client HTTP factice : `driverWay` et `placeSuggestions` portent `X-Ouimoon-Carte: ouimoon` quand `shown == ouimoon`.
- [ ] **Étape 2 : les lancer, ils échouent.** `cd apps/mobile && C:/src/flutter/flutter/bin/flutter.bat test test/maps_setting_test.dart`
- [ ] **Étape 3 : écrire `MapsSetting`, la passerelle, l'en-tête et les appels.**
- [ ] **Étape 4 : relancer, tout passe.**
- [ ] **Étape 5 : commit** « Application : elle suit le choix de la carte et garde la carte d'une course jusqu'au bout ».

### Tâche 9 : la carte MapLibre revient, Mapbox sort

**Fichiers :**
- Reprendre de `origin/guide-vocal-maplibre` (carte seulement, pas les changements d'écran de cette branche) : `apps/mobile/lib/features/rides/presentation/maplibre_ride_map.dart`, `apps/mobile/lib/core/platform/map_sources.dart` (+ `_io.dart`, `_web.dart`), `apps/mobile/web/maplibre/` (4 fichiers, octet pour octet), `apps/mobile/test/maplibre_ride_map_test.dart`
- Modifier : `apps/mobile/pubspec.yaml` (`maplibre_gl: 0.28.1`, retrait de `mapbox_maps_flutter`), `city_ride_page.dart` (:11, :22, :56-58, :174), `driver_ride_page.dart` (:141), `home_shell.dart` (:41), `voyages_page.dart` (:100), `recent_places.dart` (:16), `apps/mobile/web/flutter_bootstrap.js` (:79-132), `apps/mobile/web/index.html`
- Supprimer : `mapbox_ride_map.dart`, `core/platform/mapbox_token*.dart`, `test/mapbox_ride_map_test.dart`
- Essai : `apps/mobile/test/chosen_ride_map_test.dart`

**Interfaces :**
- Consomme : `MapsSetting.shown` (tâche 8), `ouimoonRideMap(...)` (fichier repris), `googleRideMap(...)` (`ride_map.dart:65`).
- Produit : `Widget chosenRideMap(BuildContext context, RidePoint? origin, RidePoint? destination, void Function(RidePoint point) onTap, {RidePoint? driver, List<RidePath>? paths, List<RidePoint>? clients, bool follow = false, double? heading, String? carColour, List<RidePoint>? prospects, void Function(RidePoint centre)? onCentre})` : `ouimoonRideMap` si `shown == ouimoon` et `mapLibreAvailable`, sinon `googleRideMap`. C'est le `mapBuilder` par défaut des quatre écrans.
- `bool get mapLibreAvailable` : vrai sur Android ; sur le site, `window.OUIMOON_WEBGL` posé par `flutter_bootstrap.js` (`webgl2` ou `webgl` disponible).
- `recent_places.dart` : `_ownPlaces => ownPlacesForTest ?? mapsSetting.shown == MapChoice.ouimoon`.
- `flutter_bootstrap.js` : retirer le bloc Mapbox (`mapChosen`, appel de `/api/v1/public/map-places/...` et son 404) et les minuteries de 9 s et 12 s ; le script Google ne vient qu'à la demande de `googleRideMap`. `ouimoon_launch.dart:84` ne lance plus le script Google.
- `index.html` : préconnexion à `https://tiles.openfreemap.org` en plus de Google ; règles `flt-platform-view:has(.maplibregl-map)` et `.maplibregl-ctrl-bottom-*` de la branche.
- Les décisions d'après le 19 décembre restent telles qu'elles sont dans les écrans : ligne qui suit la voiture, voix du temps restant, boutons Waze et Google Maps, pas de « Publier mon trajet ».

- [ ] **Étape 1 : écrire les essais**
  - `ourMapWhenOuimoonIsChosen` : `shown == ouimoon`, `mapLibreAvailable` vrai : un `MapLibreMap`, aucun `GoogleMap`, pour le passager et pour le chauffeur en vue de conduite.
  - `googleWhenGoogleIsChosen` : `shown == google` : un `GoogleMap`, aucun `MapLibreMap`.
  - `googleWithOurLinesWithoutWebGl` : `shown == ouimoon`, `mapLibreAvailable` faux : `GoogleMap`, et l'en-tête reste `ouimoon`.
  - Les essais repris de `maplibre_ride_map_test.dart` passent sans changement, sauf l'appel d'entrée.
- [ ] **Étape 2 : les lancer, ils échouent.**
- [ ] **Étape 3 : reprendre la carte, brancher `chosenRideMap`, retirer Mapbox, changer `flutter_bootstrap.js` et `index.html`.**
- [ ] **Étape 4 : relancer, puis toute la suite de l'application ; construire Android une fois (`flutter build apk --debug --flavor driver`) : tout passe.**
- [ ] **Étape 5 : commit** « Application : la carte Ouimoon (MapLibre) pour les passagers et les chauffeurs quand le fondateur la choisit, Mapbox retiré ».

### Tâche 10 : la construction n'écrit plus de jeton Mapbox

**Fichiers :**
- Modifier : `tools/build-release.ps1` (:155-161)

- [ ] **Étape 1 : `maps-config.js` ne contient plus que `window.WAKA_MAPS_KEY = "…";`** ; la ligne `WAKA_MAPBOX_TOKEN` et la lecture de `WAKA_MAPBOX_WEB_TOKEN.dpapi` disparaissent ; le message devient « Carte : choisie dans l'administration ».
- [ ] **Étape 2 : vérifier** : `Select-String -Path tools/build-release.ps1 -Pattern 'MAPBOX'` ne trouve plus rien.
- [ ] **Étape 3 : commit** « Construction : plus de jeton Mapbox dans le site, la carte se choisit dans l'administration ».

### Tâche 11 : vérifications, relecture et démo

- [ ] **Étape 1 : suite complète du serveur** (`tests-corrections.ps1` sans filtre, base MySQL de test 3324) : 0 échec ; un essai de temps qui échoue sous charge est relancé seul et noté.
- [ ] **Étape 2 : suites complètes de l'application et de l'administration** : 0 échec.
- [ ] **Étape 3 : relecture des droits et des coûts par un second agent** (`backend-design:security-reviewer`) sur les tâches 4, 5 et 6 : routes du fondateur, en-tête, réponse publique, appels Google. Corriger chaque point critique ou élevé, avec son essai.
- [ ] **Étape 4 : mesure de l'écart sur 100 trajets**, script hors du dépôt (`C:/Users/frang/WAKA-local/livraisons/carte-calibrage/`) lancé sur le serveur : 100 paires au hasard entre 1 et 30 km dans les cercles de Douala et Yaoundé ; distance Google par l'aperçu de prix de la démo (une question toutes les 46 s, sous la limite de 20 par 15 min) ; distance de notre moteur par `127.0.0.1:8002`. Rendu : écart médian, écart au 90e centile, part des devis qui changent de tranche, et temps d'approche comparés (pour `MAX_PICKUP_SECONDS_OURS`).
- [ ] **Étape 5 : démo.** Construction avec `build-release.ps1 -Domain demo.ouimoon.com -SansAndroid`, installation avec sauvegarde de la base et script de retour, `WAKA_ROUTE_ENGINE` ajouté à `demo.env`, CSP en observation complétée d'OpenFreeMap. Puis, dans l'administration de la démo : passagers et chauffeurs sur Ouimoon, une course rejouée de bout en bout (passager et chauffeur), retour sur Google, une autre course. Chrome DevTools : 0 erreur de console, aucun appel `routes.googleapis.com` ni `places` pendant la course Ouimoon ; 14 formats.
- [ ] **Étape 6 : bilan au fondateur** : la mesure des 100 trajets, ce qui a été vérifié, et la proposition de mise en ligne (réglage sur Google au départ, Android en nouvelle version une fois).

## Pour la mise en ligne (hors plan, avec l'accord du fondateur)

- Comparer les empreintes en ligne avant d'installer ; sauvegarder la base avant V94.
- Ajouter `WAKA_ROUTE_ENGINE=http://127.0.0.1:8002` à `/etc/waka/waka.env` et OpenFreeMap à la CSP du serveur.
- Garder le `maps-config.js` du serveur tant que l'ancienne construction n'est pas remplacée.
