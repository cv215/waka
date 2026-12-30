# Calcul des prix Ouimoon - 07.01 a 07.05

Ce module traduit R03/R04 de `docs/specifications/ouimoon_regles_adoptees.md`.
La migration V2 prepare les 19 tranches `launch-v1` en XAF (jusqu'a 17 900 m). La migration V54
(6 decembre 2026, grille validee par le fondateur) ajoute `launch-v2`, 30 tranches jusqu'a 30 000 m :
les 18 premieres comme `launch-v1`, puis des tranches de 1 100 m a +65 F la place. La migration V80
(15 decembre 2026, grille choisie par le fondateur) ajoute `launch-v3` : memes tranches, prix plus bas,
et un prix VIP ecrit dans chaque tranche (`fare_band.vip_price_xaf`) au lieu de 12,5 places. Le nombre
d'unites des bonus VIP vient de la grille (`fare_schedule.vip_referral_units` : 2 pour `launch-v3`,
10 avant). La migration V83 (16 decembre 2026, decisions du fondateur) ajoute `launch-v4` : memes places
que `launch-v3`, bonus de 5 F et 2 F par place partagee (`fare_schedule.seat_payer_referral_xaf` et
`seat_driver_referral_xaf` : 10 F et 5 F avant), memes bonus VIP de 20 F et 10 F, VIP a Yango plus 100 F (300 F au plus sur les longs
trajets), jamais plus de 3,8 places. La migration V96 (21 decembre 2026) ajoute `launch-v6` : chaque place
partagee plus 20 %, la base `base_unit_price_xaf` garde l'ancien prix de place, moitie de la hausse a Ouimoon. La
migration V97 (21 decembre 2026) ajoute `launch-v7` : chaque VIP plus 10 %, la base `base_vip_price_xaf` garde
l'ancien prix VIP, moitie de la hausse a Ouimoon. La migration V111 (25 decembre 2026) ajoute `launch-v8` : chaque place
partagee plus 25 %, 250 F au moins, et jamais deux places plus cheres que le VIP ; memes bases, donc moitie de la hausse a
Ouimoon et VIP inchange. La migration V113 (26 decembre 2026) ajoute `launch-v9` : chaque place et chaque VIP
plus 20 %, le VIP a 1 000 F au moins et jamais sous deux places, et
`fare_schedule.commission_ceiling_percent` a 15, la part du prix qu'Ouimoon ne depasse jamais, places et VIP (le chauffeur
recoit donc au moins 85 %, au franc pres) ; NULL dans les grilles d'avant : aucun plafond. La migration V115
(26 decembre 2026) ajoute `launch-v10` : le tableau du fondateur pour les places au-dela de 7 km, VIP et parts
inchanges. La version en vente est `launch-v11` (`AppControls.DEFAULT_FARES` ; migration V123, 30 decembre 2026 :
le VIP a Yango plus 50 F, 700 F au moins, places et 85 % inchanges) ; les
precedentes restent inchangees pour les devis deja faits.
La migration V2 ne modifie pas V1,
ne fixe aucune date de vente et ne cree aucun compte, course, paiement ou bonus acquis.
Chaque version doit rester immuable ; une evolution demande une nouvelle version
et une migration additive. Il n'existe aucune methode d'ecriture dans ce module.
Le compte applicatif et les controles d'administration futurs devront aussi proteger
les anciennes versions ; le schema seul n'interdit pas une modification SQL administrative.

## Lire une grille et calculer

`JdbcFareScheduleRepository.findByVersion` demande une version explicite. Le depot
JDBC n'est pas une classe `final` : Spring doit pouvoir creer sa sous-classe proxy
pour traduire les exceptions de persistance de `@Repository`. Un test de contexte
reproduit cette configuration sans connexion a une base et sans simulation.
Une seule
requete SQL avec parametre lie lit les bornes et les prix. Aucune version inconnue
n'est remplacee silencieusement par une autre. `FareSchedule` copie la liste et refuse
les trous, chevauchements, prix non positifs ou derniere borne incorrecte.
`FareBand` represente une tranche : borne basse incluse, borne haute exclue, sauf
la derniere qui inclut 17 900 m (`launch-v1`) ou 30 000 m (depuis `launch-v2`), seules fins admises. Une grille
ecrit le prix VIP de toutes ses tranches ou d'aucune. Le schema applique les contraintes locales ; le
constructeur controle la coherence de toute la grille a chaque lecture.

`PricingEngine.shared` prend de une a cinq places payees (une course a cinq commandee avant le 25 decembre 2026 doit
pouvoir finir ; le devis n'en accepte plus que trois depuis le 30 decembre) ; verifier la capacite
legale et disponible reste une obligation du futur parcours de reservation.
`vip` ne prend aucun nombre d'occupants. Avec un prix VIP ecrit V, le coefficient exact est V/p :
le client paie V et la commission vaut V x (p + 300) / (15 x p). Sans prix ecrit, il vaut 25/2.
Les bonus utilisent les unites de la grille. Il n'existe aucun parametre taxi/particulier puisque ces
categories ont les memes prix. Les deux booleens d'eligibilite sont des entrees
de calcul ; ils ne prouvent ni parrain, ni periode, ni droit. Le futur serveur devra
etablir ces faits pour la reservation payee et terminee avant de creer des gains.

La distance est un `BigDecimal` en metres, donc un decimal exact. Elle est arrondie
au metre avec moitie vers le haut AVANT le choix de tranche. 999,50 devient 1 000 ;
17 900,49 reste admis ; 17 900,50 est refuse (`launch-v1`) ; avec `launch-v2`,
30 000,49 reste admis et 30 000,50 est refuse. Les valeurs negatives, absentes et
hors zone sont refusees avant toute conversion susceptible de deborder.
Les prix utilisent des fractions d'entiers : seule la division finale arrondit au
franc. Exemples de `launch-v2` : a 205 F, cinq places ont une commission de 168 F ; un VIP coute 2 563 F avec
421 F de commission. A 600 F, le VIP coute 7 500 F, commission 750 F, chauffeur
6 750 F et bonus 100/50 F si eligibles ; il reste 600 F avant les autres couts.

`FareCalculation` conserve version, devise, distance arrondie, tranche/prix unitaire,
mode, coefficients, eligibilites de calcul et les six montants. La conservation
exacte des francs et l'absence de montant negatif sont controlees. C'est un resultat
immuable pour preparer un futur devis ; aucun engagement, delai d'acceptation,
historique persistant ou paiement n'est cree. Il n'y a aucune API publique qui
prendrait la distance envoyee par le telephone comme autorite. La qualification
du fournisseur routier reste necessaire. Aucun appel payant n'est effectue.

## Controles reproductibles

Dans le dossier `backend`, avec le JDK et Maven deja retenus :

```text
mvn -o -Dtest=PricingEngineTest,FareScheduleTest test
mvn -o test
```

Les CSV de `src/test/resources/pricing` viennent des oracles independants prepares
avant ce code : 456 repartitions (114 prix/commissions avec quatre eligibilites)
et 176 distances. Les attentes sont lues telles quelles, jamais regenerees par le
moteur teste. `07_oracles_bands.csv` est la projection sans recalcul des bornes et
prix du JSON d'oracle original. `07_oracles_verification.json` conserve les empreintes
et le contexte de cette preparation ; il ne prouve pas l'execution de l'application.
Ces tests unitaires ne prouvent aucune execution MySQL.

Le test `PricingMySqlVerificationTest` est saute sauf si `WAKA_VERIFY_MYSQL=true`.
Le coordinateur doit d'abord appliquer les migrations sur une vraie base locale.
Il fournit `WAKA_DB_URL`, `WAKA_DB_USER` et `WAKA_DB_PASSWORD` en memoire depuis le
coffre, sans valeur dans un fichier ou une commande archivee. Puis, depuis `backend` :

```text
mvn -o -Dtest=PricingMySqlVerificationTest test
```

Ce test utilise JDBC directement, sans demarrage Spring, sans migrations automatiques,
sans simulation et sans DDL/DML. Il compare les 19 tranches aux oracles et execute
leurs 456 repartitions avec la grille reellement lue. La CI le saute explicitement
tant qu'elle n'a pas cette base qualifiee ; un saut n'est pas une reussite MySQL.

Les tests couvrent les calculs et leurs limites (partie preparatoire de 07.07).
07.06 (figer le prix dans le vrai parcours) et 07.07 integre (acceptation, detours,
historique et droits reels) restent a construire avec leurs dependances. Aucun
remboursement, abonnement, versement ou transaction financiere n'est gere ici.
