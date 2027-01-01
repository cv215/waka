# Ouimoon - référence des règles adoptées

Version de travail 03.01 v1 - 10 octobre 2026. Issue du dossier WAKA v2 du 8 octobre et des décisions du fondateur. **Référence acceptée pour la poursuite**, par « continuons » après sa livraison le 10 octobre. Elle prépare le futur code ; aucune fonction de l’application n’est créée par ce document.

Les messages du fondateur priment. Cette fiche rassemble les règles existantes ; le dossier reste leur référence détaillée. Un changement futur exige une décision datée et une version applicable aux nouveaux engagements. Les sommes sont en **XAF**, appelé F dans les exemples.

## R01 - Modes, capacité et exclusivité

- Partagé et VIP sont présents dès le premier lancement réel. Aucune gamme de confort ni majoration liée au confort.
- En ville, une réservation partagée achète de une à trois places, dans la capacité disponible (fondateur, 30 décembre 2026 : « baisser le nombre de place de partagé à 3 places » ; quatre avant).
- Le maximum en ville est **trois passagers en partagé et un groupe de quatre en VIP**, hors chauffeur (fondateur, 30 décembre 2026). Avant, quatre pour les deux (fondateur, 25 décembre 2026 : « restreindre le nombre de place à 4 places de ce fait 3 places derriere et une devant », puis « En ville » ; c'était cinq avant). Les voyages entre villes ne changent pas : cinq places au plus sur le dossier du véhicule, et voir R11, jusqu'à 30 places fixées par un examinateur. La capacité offerte en ville vaut le minimum entre quatre et les places passagers autorisées du véhicule. Un véhicule autorisé pour cinq occupants au total peut accueillir au maximum quatre passagers avec son chauffeur.
- Le VIP réserve le véhicule entier pour le parcours exclusif. Le nombre de passagers doit respecter sa capacité autorisée. Le prix est indépendant du nombre d’occupants effectivement présents.
- Au pilote, la disponibilité VIP exige l’absence de réservation partagée active et de retenue concurrente engageant le véhicule. Une demande VIP ne retire aucune réservation partagée engagée. Aucun passager supplémentaire issu d’une autre réservation n’est ajouté pendant le parcours exclusif ; les engagements successifs compatibles restent une évolution ultérieure.

Sources : dossier §1.1, §3.2, §4.3, §6.1 et §7.2 ; restriction du pilote conservée dans le plan §10.02.

## R02 - Taxi, particulier et véhicule admis

Taxi et particulier ont les mêmes prix clients, la même commission par réservation et le même montant chauffeur avant abonnement. Les deux peuvent assurer partagé et VIP après approbation. Le taxi présente les preuves de son statut professionnel ; le particulier présente également un dossier recevable. Payer un abonnement ne remplace pas une autorisation ou une approbation.

Informations véhicule obligatoires : marque, modèle, année, couleur, immatriculation, capacité totale autorisée, places passagers proposées et titulaire ou droit d’utilisation. Six photos représentent le véhicule inscrit : avant, arrière avec plaque lisible, côté gauche, côté droit, habitacle avant et habitacle arrière.

Les justificatifs nécessaires doivent être vérifiés et valides. Le dépôt seul n’active pas le chauffeur. Un changement de véhicule ou de catégorie nécessite une nouvelle approbation. L’expiration de la pièce d’identité ou du permis bloque les nouvelles réservations ; celle d’un papier de la voiture est rappelée au chauffeur et à l’équipe sans bloquer (K99, fondateur, 26 décembre 2026 : « Prévenir sans bloquer ») ; l’assistance traite les engagements existants. Les intitulés administratifs applicables restent à qualifier.

Sources : dossier §1.1 et §3.1–3.3. Le parcours détaillé d’admission sera traité à 03.04.

## R03 - Prix, commission et répartition

| Symbole | Sens |
|---|---|
| p | Prix d’une place partagé, choisi dans la grille R04 |
| n | Nombre de places payées dans une réservation partagée, de 1 à 3 dans la capacité disponible (1 à 4 avant le 30 décembre 2026, 1 à 5 avant le 25) |
| m | Coefficient de prix et de commission : n en partagé ; en VIP, prix VIP de la tranche divisé par p (12,5 jusqu’à launch-v2) |
| r | Coefficient des bonus : n en partagé ; en VIP, 2 (10 jusqu’à launch-v2) |
| b1 / b2 | Bonus d’une unité : en partagé, 5 F et 2 F depuis launch-v4 (10 F et 5 F avant) ; en VIP, toujours 10 F et 5 F |
| P | Prix total accepté par le client |
| C | Commission brute prélevée sur cette réservation, comprenant les bonus |
| D | Montant dû au chauffeur avant abonnement |
| Bclient / Bchauffeur | Parts dues aux parrains éligibles du compte payeur et du chauffeur |
| W | Reste Ouimoon avant les autres coûts ; ce montant n’est pas un bénéfice |

`Arrondi(x)` signifie : franc entier le plus proche, moitié exacte vers le haut. **Les calculs intermédiaires restent exacts ; chaque montant final est arrondi une seule fois.** Ainsi 2 562,50 F devient 2 563 F.

```text
P = Arrondi(m × p)
C = Arrondi(m × (p + 300) / 15)
D = P − C
Bclient = b1 × r si le parrain du payeur est éligible ; sinon 0
Bchauffeur = b2 × r si le parrain du chauffeur est éligible ; sinon 0
W = C − Bclient − Bchauffeur

P = D + Bclient + Bchauffeur + W
```

**Depuis le 15 décembre 2026 (launch-v3)**, le prix VIP V est écrit dans chaque tranche (R04) et m = V / p. Le client paie donc exactement V, et C = Arrondi(V × (p + 300) / (15 × p)). Les bonus VIP valent **20 F et 10 F**, selon l’éligibilité (choix du fondateur : « 20 F et 10 F (Recommandé) »). Jusqu’à launch-v2, le VIP appliquait **5 × 2,5 = 12,5** au prix d’une place, avec des bonus de **100 F et 50 F** ; un devis fait sur ces grilles garde ces règles. La commission finance déjà ces parts : aucun deuxième prélèvement sur le chauffeur ou ajout au prix client. Une part sans parrain éligible reste à Ouimoon.

La commission d’une réservation de plusieurs places se calcule sur l’ensemble avant l’arrondi. À p = 205 F, cinq places donnent C = 168 F ; multiplier la commission unitaire arrondie de 34 F donnerait une somme incorrecte de 170 F.

**Depuis le 16 décembre 2026 (launch-v4)**, deux choses changent. Le prix VIP suit Yango, 100 à 300 F au-dessus au plus, sans dépasser 3,8 places (R04). Les bonus en partagé passent de 10 F et 5 F à **5 F et 2 F par place** (« baisse les sommes pris par les parrains ouimoon doit le plus gagner », puis « 5 F et 2 F » par formulaire). La formule de la commission, la part du chauffeur et les bonus VIP de 20 F et 10 F (« Garder 20 F et 10 F ») restent ceux de launch-v3. Après SasPay et les appels Google, Ouimoon garde ainsi plus que les deux parrains réunis sur toutes les distances.

**Depuis le 21 décembre 2026 (launch-v6)**, chaque place partagée monte de 20 %, le VIP ne change pas (« augmenter légèrement les prix des places partagé sans touché aux vip », puis « 20% » et « Moitié-moitié (Recommandé) »). Chaque tranche garde la base b, son prix de place d'avant la hausse. La commission devient C = Arrondi(m × (2 × (b + 300) + 15 × (p − b)) / 30) : R03 sur la base, plus la moitié de la hausse, en un seul arrondi ; le chauffeur reçoit l'autre moitié. Le VIP se calcule sur b, donc ni son prix, ni sa commission, ni la part du chauffeur ne bougent. Sans base (grilles d'avant), b = p et la formule est celle d'origine.

| launch-v6, deux parrains éligibles | P client | C commission | D chauffeur | Bclient | Bchauffeur | W avant coûts |
|---|---:|---:|---:|---:|---:|---:|
| 4,5 km (p = 380 F, b = 320 F), partagé 1 place | 380 | 71 | 309 | 5 | 2 | 64 |
| 4,5 km, partagé 3 places | 1 140 | 214 | 926 | 15 | 6 | 193 |
| 4,5 km, VIP | **950** | **123** | **827** | **20** | **10** | **93** |

**Depuis le 21 décembre 2026, plus tard dans la journée (launch-v7)**, chaque prix VIP monte de 10 %, les places ne changent pas (« reajuste encore que le prix du vip soit plus grand », puis « VIP + 10% » et « Moitié-moitié (Recommandé) »). Chaque tranche garde Vb, son prix VIP d'avant la hausse. La commission VIP devient C = Arrondi(Vb × 2 × (b + 300) / (30 × b) + (V − Vb) / 2) : R03 sur l'ancien prix VIP, plus la moitié de la hausse, en un seul arrondi. La hausse, multiple de 10 F, se partage au franc près. Les bonus VIP (20 F et 10 F) ne changent pas.

| launch-v7, deux parrains éligibles | P client | C commission | D chauffeur | Bclient | Bchauffeur | W avant coûts |
|---|---:|---:|---:|---:|---:|---:|
| 4,5 km, partagé 1 place (inchangé) | 380 | 71 | 309 | 5 | 2 | 64 |
| 4,5 km, VIP (V = 1 050 F, Vb = 950 F) | **1 050** | **173** | **877** | **20** | **10** | **143** |

**Depuis le 25 décembre 2026 (launch-v8)**, chaque place partagée monte encore de 25 %, sans descendre sous 250 F, le VIP ne change pas (« il faut encore augmenter les prix du transport en commun […] le prix minimal devra monter à 250 meme pour une courte distance », puis « +25 % (Recommandé) »). La base b de chaque tranche reste celle de launch-v6 : la formule est la même, donc la hausse nouvelle se partage aussi moitié-moitié.

| launch-v8, deux parrains éligibles | P client | C commission | D chauffeur | Bclient | Bchauffeur | W avant coûts |
|---|---:|---:|---:|---:|---:|---:|
| 500 m (p = 250 F), partagé 1 place, sans parrain | 250 | 80 | 170 | 0 | 0 | 80 |
| 4,5 km (p = 480 F, b = 320 F), partagé 1 place | 480 | 121 | 359 | 5 | 2 | 114 |
| 4,5 km, partagé 4 places | 1 920 | 485 | 1 435 | 20 | 8 | 457 |
| 4,5 km, VIP (inchangé) | **1 050** | **173** | **877** | **20** | **10** | **143** |

**Depuis le 26 décembre 2026 (launch-v9)**, chaque place et chaque VIP montent de 20 %, le VIP coûte au moins 1 000 F, et le chauffeur reçoit 85 % du prix en ville (« modifie les parts aussi le chauffeur doit prendre plus de pourcentage encore », « 420 francs même » pour 3 km, « on va rester 85% », « Mets le VIP en question à 1000 francs »). La commission est la plus petite de deux sommes : celle de la règle d'avant, et `Arrondi(P × 15 / 100)` ; à ces prix, c'est toujours la seconde. À chaque distance, le chauffeur reçoit plus qu'avant. Les bonus des parrains ne changent pas et sortent de la part d'Ouimoon.

| launch-v9, deux parrains éligibles | P client | C commission | D chauffeur | Bclient | Bchauffeur | W avant coûts |
|---|---:|---:|---:|---:|---:|---:|
| 500 m (p = 300 F), partagé 1 place, sans parrain | 300 | 45 | 255 | 0 | 0 | 45 |
| 3 km (p = 420 F), partagé 1 place | 420 | 63 | 357 | 5 | 2 | 56 |
| 4,5 km (p = 580 F), partagé 1 place | 580 | 87 | 493 | 5 | 2 | 80 |
| 4,5 km, partagé 4 places | 2 320 | 348 | 1 972 | 20 | 8 | 320 |
| 3 km, VIP | 1 000 | 150 | 850 | 20 | 10 | 120 |
| 4,5 km, VIP | **1 260** | **189** | **1 071** | **20** | **10** | **159** |
| 60 km, VIP | 11 480 | 1 722 | 9 758 | 20 | 10 | 1 692 |

Exemples de la grille launch-v4, avec les deux parrains éligibles :

| Trajet et réservation | P client | C commission | D chauffeur | Bclient | Bchauffeur | W avant coûts |
|---|---:|---:|---:|---:|---:|---:|
| 4,5 km (p = 320 F), partagé 1 place | 320 | 41 | 279 | 5 | 2 | 34 |
| 4,5 km, partagé 3 places | 960 | 124 | 836 | 15 | 6 | 103 |
| 4,5 km, VIP | **950** | **123** | **827** | **20** | **10** | **93** |

Exemples de calcul documentaire des grilles précédentes, avec les deux parrains éligibles :

| p et réservation | P client | C commission | D chauffeur | Bclient | Bchauffeur | W avant coûts |
|---|---:|---:|---:|---:|---:|---:|
| 600 F, partagé 1 place | 600 | 60 | 540 | 10 | 5 | 45 |
| 600 F, partagé 5 places | 3 000 | 300 | 2 700 | 50 | 25 | 225 |
| 600 F, VIP | **7 500** | **750** | **6 750** | **100** | **50** | **600** |
| 205 F, partagé 5 places | 1 025 | 168 | 857 | 50 | 25 | 93 |
| 205 F, VIP | 2 563 | 421 | 2 142 | 100 | 50 | 271 |

Le VIP à 7 500 F correspond à la tranche p = 600 F des grilles précédentes. Chaque tranche donne son propre prix VIP. Le nombre réel d’occupants ne réduit pas ces prix. Dans une réservation de groupe, la part client rémunère le parrain du compte qui paie ; elle ne crée pas plusieurs comptes parrainés. Plusieurs réservations d’un même trajet gardent chacune leur répartition.

Sources : dossier §6.1–6.2. Les écritures applicatives et le moteur de calcul seront réalisés aux objectifs 07 et 14.

## R04 - Grille et distance de référence

Le devis utilise la distance routière de référence du passager, arrondie au mètre le plus proche avec une moitié vers le haut. Choisir ensuite la tranche, sans arrondi préalable au kilomètre. La borne basse est incluse, la borne haute exclue ; la dernière inclut **30 000 mètres**. Au-delà de 30 000 mètres après arrondi, aucun devis (422 `DISTANCE_OUT_OF_RANGE`).

15 décembre 2026, grille choisie par le fondateur (« Grille 1 : 320 F / 800 F (Recommandé) »), après sa demande de baisser les prix : c'est la version **launch-v3** (migration V80). Elle garde les trente tranches de launch-v2 et change leurs prix. La place coûte 150 F sous 1 000 m, puis environ un quart de moins qu'avant entre 3,6 et 9,4 km, et environ 15 % de moins à 30 km.

**Prix VIP de launch-v3.** Le fondateur abandonne les 12,5 places et demande 3,5 places si ce prix reste sous celui de Yango, sinon le prix le plus haut qui reste 50 à 100 F sous Yango. Chaque tranche porte donc son prix VIP, écrit dans la base :

- référence : tarif Éco maximal affiché par Yango, hors majoration, lu le 15 décembre 2026 sur les pages officielles de Yaoundé et de Douala. On retient la moins chère des deux villes, au début de la tranche, arrondie aux 50 F supérieurs, pour une voiture qui roule à 25 km/h jusqu'à 10 300 m, puis à 30 km/h ;
- le prix VIP est le plus petit de 3,5 places et de cette référence moins 50 F. La limite de 3,5 places n'est jamais atteinte : le VIP vaut de 2,1 à 2,7 places ;
- c'est un calcul, pas un devis relevé dans l'application Yango. Sur une route vide à Douala, Yango peut être au même prix ou un peu moins cher. Ses tarifs changent : il faut relire ses pages, et une nouvelle comparaison demande une nouvelle version de grille.

**Prix VIP de launch-v4, du 16 au 19 décembre 2026.** 16 décembre 2026 : le fondateur demande d'abord 3,8 places, puis « fais en sorte d'etre très proche de yango quand meme », et fixe l'écart par formulaire (« yango plus 100 frs ou meme plus 300 frs max sur certaines courses »). La migration V83 écrit ce prix dans chaque tranche ; les places ne changent pas :

- le prix part de la même référence Yango que launch-v3, au début de la tranche, et ajoute 100 F jusqu'à 7,8 km, 150 F jusqu'à 12,2 km, 200 F jusqu'à 15,6 km, 250 F jusqu'à 19 km, puis 300 F ;
- dans une tranche, le prix de Yango monte avec la distance : l'écart réel va de 50 F de moins à 300 F de plus ;
- 3,8 places reste le plafond (il est atteint seulement sous 1 000 m, où le VIP vaut 550 F). Le VIP vaut 2,7 à 3,7 places ;
- c'est un calcul d'après des tarifs lus le 15 décembre 2026, pas un relevé dans l'application Yango. Ne plus annoncer un VIP moins cher que Yango.

**Prix VIP de launch-v11, en vigueur pour les nouveaux devis.** 30 décembre 2026 (migration V123, K107) : la même référence Yango, relue ce jour, plus 50 F, et 700 F au moins. Exemples : 700 F jusqu'à 3,6 km, 900 F à 4,5 km, 1 250 F à 7 km, 1 700 F à 10 km, 4 400 F à 30 km. Le chauffeur reçoit 85 %. Les places de launch-v10 ne changent pas. Un VIP ne descend jamais sous 700 F depuis l'administration.

La voiture entière coûte moins que les places du groupe dès **deux** places entre 2,7 et 12 km environ, et pour **trois** places jusqu'à 22 km environ. L'application le dit (« Moins cher pour ton groupe ») et laisse le client choisir.

**Places de launch-v10 et launch-v11, en vigueur pour les nouveaux devis.** 26 décembre 2026 (migration V115, K98) : sous 7 km, celles de launch-v9 ; au-delà, le tableau du fondateur (« on refais le calcul sur cette base pour le partagé ») : 800 F de 7 à 9 km, 900 F de 10 à 14 km, 998 F de 15 à 20 km, 1 100 F de 21 à 24 km, 1 180 F de 25 à 29 km, 1 250 F de 30 à 35 km, puis 70 F de plus tous les 5 km jusqu'à 1 600 F. Dans launch-v10, le VIP gardait les prix et les parts de launch-v9 à chaque distance ; le chauffeur reçoit 85 %.

**Places et VIP de launch-v9.** 26 décembre 2026 (migration V113) : les tranches de launch-v8, chaque place à 1,2 fois son prix arrondi à 10 F près (350 F devient 420 F à 3 km), chaque VIP à 1,2 fois son prix arrondi à 10 F près, jamais sous 1 000 F ni sous le prix de deux places (cette dernière limite joue pour les tranches B44 et B47, de 10 F). Exemples de places : 300 F jusqu'à 1 900 m, 350 F à 2,5 km, 420 F à 3 km, 580 F à 4,5 km, 910 F à 8 km, 2 950 F à 30 km, 5 740 F à 60 km. Exemples de VIP : 1 000 F jusqu'à 3 600 m, 1 060 F à 4 km, 1 260 F à 4,5 km, 1 980 F à 8 km, 5 940 F à 30 km. Quand le fondateur baisse les prix depuis l'administration, une place ne descend jamais sous 300 F, ni un VIP sous 1 000 F. Le VIP est au-dessus de Yango à toute distance : ne pas le présenter comme proche de Yango.

**Places de launch-v8, du 25 au 26 décembre 2026.** 25 décembre 2026 (migration V111) : les tranches et les VIP de launch-v7, chaque place à 1,25 fois son prix de launch-v7 arrondi à 10 F près, moitié vers le haut (380 F devient 480 F à 4,5 km), avec deux limites : jamais moins de 250 F, et jamais plus de la moitié du VIP, pour que deux places ne coûtent pas plus que la voiture entière (la tranche de 11 100 m et toutes celles à partir de 32 200 m). Exemples : 250 F jusqu'à 1 900 m, 290 F à 2,5 km, 350 F à 3 km, 480 F à 4,5 km, 760 F à 8 km, 1 300 F à 15 km, 2 460 F à 30 km, 4 780 F à 60 km. Quand le fondateur baisse les prix depuis l'administration, une place ne descend jamais sous 250 F.

**Places de launch-v6 et launch-v7, du 21 au 25 décembre 2026.** 21 décembre 2026 (migration V96) : les tranches de launch-v5 (jusqu'à 60 km de route, d'une ville à l'autre aussi), chaque place à 1,2 fois son prix arrondi à 10 F près (320 F devient 380 F à 4,5 km), le prix VIP inchangé. Le tableau ci-dessous donne les places de launch-v4 ; pour launch-v6, multiplier par 1,2 puis arrondir à 10 F.

**VIP de launch-v7 et launch-v8, du 21 au 26 décembre 2026.** 21 décembre 2026 (migration V97) : les tranches et les places de launch-v6, chaque prix VIP à 1,1 fois son prix de launch-v6 arrondi à 10 F près, moitié vers le haut (950 F devient 1 050 F à 4,5 km ; 1 750 F devient 1 930 F à 10 km ; 3 150 F devient 3 470 F à 20 km). Le VIP vaut alors 2,4 à 3,4 places. Il est environ 200 F au-dessus du tarif Yango relevé le 15 décembre à 4,5 km, et l'écart grandit avec la distance : ne plus le présenter comme proche de Yango.

Un devis ou une course garde la version de son devis : prix, commission et bonus compris. Les versions launch-v1 à launch-v9 restent dans la base, inchangées.

C1 ci-dessous est la commission arrondie d’une place. Pour plusieurs places, recalculer C selon R03 ; multiplier C1 est incorrect lorsque son arrondi intervient.

| Distance routière en mètres | p : une place | C1 : commission une place | Prix VIP | Commission VIP |
|---|---:|---:|---:|---:|
| [0 ; 1 000[ | 150 | 30 | 550 | 110 |
| [1 000 ; 1 900[ | 170 | 31 | 550 | 101 |
| [1 900 ; 2 700[ | 190 | 33 | 550 | 95 |
| [2 700 ; 3 600[ | 230 | 35 | 650 | 100 |
| [3 600 ; 4 400[ | 280 | 39 | 800 | 110 |
| [4 400 ; 5 300[ | 320 | 41 | 950 | 123 |
| [5 300 ; 6 100[ | 370 | 45 | 1 050 | 127 |
| [6 100 ; 7 000[ | 420 | 48 | 1 200 | 137 |
| [7 000 ; 7 800[ | 460 | 51 | 1 300 | 143 |
| [7 800 ; 8 600[ | 510 | 54 | 1 500 | 159 |
| [8 600 ; 9 400[ | 550 | 57 | 1 600 | 165 |
| [9 400 ; 10 300[ | 590 | 59 | 1 750 | 176 |
| [10 300 ; 11 100[ | 640 | 63 | 1 750 | 171 |
| [11 100 ; 12 200[ | 680 | 65 | 1 850 | 178 |
| [12 200 ; 13 400[ | 740 | 69 | 2 100 | 197 |
| [13 400 ; 14 500[ | 810 | 74 | 2 250 | 206 |
| [14 500 ; 15 600[ | 870 | 78 | 2 400 | 215 |
| [15 600 ; 16 800[ | 930 | 82 | 2 600 | 229 |
| [16 800 ; 17 900[ | 990 | 86 | 2 750 | 239 |
| [17 900 ; 19 000[ | 1 050 | 90 | 2 900 | 249 |
| [19 000 ; 20 100[ | 1 110 | 94 | 3 150 | 267 |
| [20 100 ; 21 200[ | 1 170 | 98 | 3 300 | 276 |
| [21 200 ; 22 300[ | 1 230 | 102 | 3 450 | 286 |
| [22 300 ; 23 400[ | 1 290 | 106 | 3 600 | 296 |
| [23 400 ; 24 500[ | 1 350 | 110 | 3 750 | 306 |
| [24 500 ; 25 600[ | 1 410 | 114 | 3 900 | 315 |
| [25 600 ; 26 700[ | 1 460 | 117 | 4 050 | 325 |
| [26 700 ; 27 800[ | 1 520 | 121 | 4 200 | 335 |
| [27 800 ; 28 900[ | 1 580 | 125 | 4 350 | 345 |
| [28 900 ; 30 000] | 1 640 | 129 | 4 500 | 355 |

Le prix accepté reste figé. Un détour imposé par l’ajout d’un passager ne l’augmente pas. Un changement de destination demandé par le client exige un nouveau devis explicitement accepté et une trace ; aucun péage ou supplément n’est ajouté silencieusement. Cette grille est le choix Ouimoon du projet ; elle n’est pas présentée comme un barème réglementaire homologué.

### Ancienne grille : launch-v2 (du 6 au 15 décembre 2026)

6 décembre 2026, grille validée par le fondateur (« Valider la grille ») : la grille va jusqu'à 30 km de route, par tranches de 1 100 m qui ajoutent chacune 65 F par place ; le VIP vaut toujours 12,5 places, avec le même arrondi, et la commission se calcule comme pour les tranches précédentes (R03). Les onze tranches de 17 900 à 30 000 m ont été recalculées par le serveur avec ses propres formules : aucun écart avec le tableau du fondateur. Cette grille est la version **launch-v2** (migration V54) : les 18 premières tranches sont celles de launch-v1, la 19e s'arrête désormais avant 17 900 m, et 17 900 m exactement ouvre la tranche à 1 265 F. Un devis déjà fait garde sa version ; launch-v1 reste inchangée (jusqu'à 17 900 m inclus).

| Distance routière en mètres | p : une place | C1 : commission une place | Prix VIP | Commission VIP |
|---|---:|---:|---:|---:|
| [0 ; 1 000[ | 150 | 30 | 1 875 | 375 |
| [1 000 ; 1 900[ | 205 | 34 | 2 563 | 421 |
| [1 900 ; 2 700[ | 260 | 37 | 3 250 | 467 |
| [2 700 ; 3 600[ | 315 | 41 | 3 938 | 513 |
| [3 600 ; 4 400[ | 370 | 45 | 4 625 | 558 |
| [4 400 ; 5 300[ | 430 | 49 | 5 375 | 608 |
| [5 300 ; 6 100[ | 485 | 52 | 6 063 | 654 |
| [6 100 ; 7 000[ | 540 | 56 | 6 750 | 700 |
| [7 000 ; 7 800[ | 600 | 60 | 7 500 | 750 |
| [7 800 ; 8 600[ | 655 | 64 | 8 188 | 796 |
| [8 600 ; 9 400[ | 715 | 68 | 8 938 | 846 |
| [9 400 ; 10 300[ | 770 | 71 | 9 625 | 892 |
| [10 300 ; 11 100[ | 830 | 75 | 10 375 | 942 |
| [11 100 ; 12 200[ | 890 | 79 | 11 125 | 992 |
| [12 200 ; 13 400[ | 950 | 83 | 11 875 | 1 042 |
| [13 400 ; 14 500[ | 1 010 | 87 | 12 625 | 1 092 |
| [14 500 ; 15 600[ | 1 070 | 91 | 13 375 | 1 142 |
| [15 600 ; 16 800[ | 1 130 | 95 | 14 125 | 1 192 |
| [16 800 ; 17 900[ | 1 200 | 100 | 15 000 | 1 250 |
| [17 900 ; 19 000[ | 1 265 | 104 | 15 813 | 1 304 |
| [19 000 ; 20 100[ | 1 330 | 109 | 16 625 | 1 358 |
| [20 100 ; 21 200[ | 1 395 | 113 | 17 438 | 1 413 |
| [21 200 ; 22 300[ | 1 460 | 117 | 18 250 | 1 467 |
| [22 300 ; 23 400[ | 1 525 | 122 | 19 063 | 1 521 |
| [23 400 ; 24 500[ | 1 590 | 126 | 19 875 | 1 575 |
| [24 500 ; 25 600[ | 1 655 | 130 | 20 688 | 1 629 |
| [25 600 ; 26 700[ | 1 720 | 135 | 21 500 | 1 683 |
| [26 700 ; 27 800[ | 1 785 | 139 | 22 313 | 1 738 |
| [27 800 ; 28 900[ | 1 850 | 143 | 23 125 | 1 792 |
| [28 900 ; 30 000] | 1 915 | 148 | 23 938 | 1 846 |

Sources : dossier §4.2 et §6.3.

## R05 - Parrainage et disponibilité des gains

- Un compte personne a au plus un parrain facultatif, sur un niveau. Une correction exceptionnelle après gains nécessite assistance, justification et journal ; aucune réattribution libre.
- La période dure **douze mois calendaires** depuis la première réservation du filleul payée et terminée, comme client ou chauffeur. Changer de rôle ne redémarre pas la période. Si le jour n’existe pas dans le mois d’arrivée, prendre le dernier jour valide ; une réservation terminée exactement à l’expiration ne produit plus de bonus.
- L’éligibilité du parrain est contrôlée à la fin de chaque réservation payée. Les bonus deviennent disponibles après paiement confirmé, prestation effectivement terminée et contrôles applicables. Un bonus en attente n’est pas encore retirable.
- **Bonus retenus, puis versés le lendemain à 4 h** (décisions du fondateur du 6 décembre 2026 : « sans signalement sur une course, le solde de parrainage est validé après 4 h », « ses paiements en attente sont visibles tous ensemble à partir de 00 h », puis, après la revue 7, « Tout le jour versé à 4 h », qui remplace « Versé le mardi à 0 h ») : à la fin d’une course en ville, le bonus est retenu. Les bonus d’une journée de Douala sont tous versés ensemble le lendemain à 4 h, heure où plus aucune course de cette journée n’est dans son délai de contestation (4 h au plus), sauf ceux qu’une contestation de paiement retient encore : ouverte, contestée de nouveau, décidée après ce 4 h, ou avec un remboursement en attente de la finance. Ceux-là attendent le 4 h suivant. Exemple : une course finie lundi à 10 h et une autre lundi à 23 h 30 sont en attente ensemble dès mardi 0 h et versées ensemble mardi à 4 h ; une contestation décidée sans remboursement mardi à 10 h est versée mercredi à 4 h. Un remboursement total avant le versement annule le bonus ; un remboursement partiel ne change rien. Le parrain voit le total en attente des courses des jours précédents, jamais une course d’aujourd’hui ni une ligne par course. Si un remboursement total arrive après le versement, le bonus est repris sans jamais faire passer les gains du parrain sous zéro ; le reste est une perte d’Ouimoon, inscrite au journal (contrat K22).
- Aucun bonus acquis pour une simple inscription, un achat d’abonnement, une réservation entièrement annulée, un paiement échoué ou une course totalement gratuite. Toute promotion modifiant l’encaissement exige sa règle et son financement avant activation.
- Une même personne peut recevoir les deux parts si elle a parrainé indépendamment le payeur et le chauffeur. Auto-parrainage, comptes multiples d’une même personne et courses fabriquées sont interdits. Une adresse ou un téléphone partagé ne prouve pas automatiquement une fraude ; examen humain et motif traçable.
- Retrait des gains de parrainage à partir de **1 000 F disponibles**, sans nombre minimal de courses personnelles. Ce seuil concerne les parrains ; le versement chauffeur se fait par réservation terminée et rapprochée.
- Aucune commission Ouimoon de 1 % sur les retraits de parrainage au pilote. Les frais réels de versement chauffeur et parrains sont des coûts Ouimoon. L’épuisement d’un budget marketing n’efface pas les bonus acquis ; attente, disponibilité, retrait et reprise après remboursement restent distincts.

Sources : dossier §6.2, §6.5 et §7.4.

## R06 - Abonnement particulier et essai

Le **taxi approuvé n’a pas d’abonnement Ouimoon**. Le particulier paie **3 000 F pour une période glissante de 30 jours**, en plus des commissions. Aucun volume de clients ou revenu garanti n’est attaché à ce forfait.

L’essai unique de **sept périodes de vingt-quatre heures par personne vérifiée** commence à sa première réservation effectuée comme chauffeur, réellement terminée et payée. Les commissions et règles de parrainage s’appliquent aussi pendant l’essai.

L’accès provisoire initial après approbation permet au particulier d’atteindre ce premier engagement, conformément au point 12.01 du plan. L’inactivité préalable ne consomme pas l’essai. Le déclenchement reste lié à la prestation terminée et payée ; il n’est pas déplacé à l’inscription et un changement de téléphone ou de véhicule ne recrée pas un essai.

Les trente jours payés sont **trente périodes de vingt-quatre heures**. Un achat anticipé commence à la fin de l’essai ou de l’abonnement encore actif ; sinon il commence à la confirmation serveur du paiement. La durée payée n’est pas consommée avant sa date de début.

Afficher début et fin de l’accès. Le renouvellement est volontaire, sans reconduction automatique au lancement. Sans accès valide, aucune nouvelle réservation ; les engagements existants sont terminés ou traités par l’assistance. Les gains acquis et l’accès à l’historique restent conservés.

Conditions déjà adoptées :

| Situation | Traitement |
|---|---|
| Achat programmé, non encore activé | Remboursement intégral sur demande avant le début |
| Indisponibilité complète imputable à Ouimoon d’au moins 24 h sur le périmètre vendu | Prolongation de la durée vérifiée |
| Fermeture définitive ou passage validé au statut taxi | Remboursement de la portion inutilisée : Arrondi(montant payé × secondes restantes / durée payée), borné entre 0 et le montant payé |
| Faible demande | Aucun revenu garanti ; ce n’est pas une indisponibilité technique |
| Autre motif, discipline ou droit impératif applicable | Décision humaine avec motif ; aucune confiscation automatique |

Ouimoon supporte les frais de remboursement non récupérés. L’achat de l’abonnement ne produit aucun bonus supplémentaire. Ses recettes et frais sont suivis séparément des commissions. **Le canal de vente Android de cet accès reste à qualifier** ; le paiement Mobile Money des courses ne le détermine pas à lui seul.

Sources : dossier §5.2, §6.4 et §7.2 ; plan §12.01–12.02 pour l’accès provisoire.

## R07 - Paiement, confirmation et sommes dues

Les courses sont payées par Mobile Money, sans espèces. La confirmation du prestataire **côté serveur** doit établir opérateur, référence, devise XAF, montant et statut. Le retour à un écran ne prouve pas le paiement. Une notification répétée ne crée aucune deuxième écriture.

Un paiement réussi après expiration de la réservation déclenche le traitement et le remboursement suivi prévus ; il ne recrée pas une place vendue. Les gains chauffeur sont ouverts après la prestation selon les contrôles, puis versés par réservation terminée et rapprochée selon le contrat applicable.

L’argent encaissé, les sommes dues aux chauffeurs et parrains, les remboursements et les recettes Ouimoon restent séparés et rapprochés. Les fonds dus à des bénéficiaires ne deviennent pas une trésorerie libre. Aucun portefeuille client rechargeable et retirable n’est prévu au lancement sans étude dédiée. Les contrats prestataires et leurs frais restent à obtenir.

Sources : dossier §4.1, §4.3, §5.1, §6.7 et §7.4.

## R08 - Annulation avant embarquement

Remboursement intégral du prix client, sans pénalité client et sans bonus acquis. Les frais prestataires non récupérés sont supportés par Ouimoon. Annulations répétées et absences donnent lieu à examen humain et possibilité de contestation ; aucune amende automatique fondée sur le GPS.

Sources : dossier §4.4 et §6.6.

## R09 - Interruption et remboursements partiels cumulés

Après embarquement, l’assistance établit le service réellement fourni, fixe le remboursement et enregistre son motif. Le GPS seul ne suffit pas. Le montant conservé ne dépasse pas le prix initial accepté.

Pour un service partiel accepté, la part servie repose sur l’itinéraire routier de référence entre les arrêts documentés, bornée entre zéro et un, plutôt que sur les seuls kilomètres GPS ou la durée. Le prix conservé est cette part du prix accepté, arrondie au franc ; le remboursement est la différence. Une part contestée suspend seulement le versement concerné jusqu’à revue humaine.

Garder les montants initiaux `P0, C0, D0, Bclient0, Bchauffeur0, W0` et leur version. Additionner seulement les remboursements confirmés en `Rtotal`, entre zéro et P0. Pour une réservation payée de prix initial positif :

```text
T = P0 − Rtotal
Cret = Arrondi(C0 × T / P0)
Bclient_ret = Arrondi(Bclient0 × T / P0)
Bchauffeur_ret = Arrondi(Bchauffeur0 × T / P0)
Dret = T − Cret
Wret = Cret − Bclient_ret − Bchauffeur_ret
```

Chaque reprise vaut la part initiale moins sa part conservée. Recalculer depuis le **remboursement cumulé et les montants initiaux**, sans répartir et arrondir séparément chaque remboursement successif. Le chauffeur et Ouimoon sont les différences d’équilibrage.

Contrôles obligatoires : chaque part conservée reste dans sa part initiale ; `Cret ≥ Bclient_ret + Bchauffeur_ret` ; et `P0 = Rtotal + Dret + Bclient_ret + Bchauffeur_ret + Wret`. Les reprises réunies valent exactement Rtotal. Si un futur barème viole le budget des bonus, le mécanisme de limitation et de plus grands restes du §6.6, avec départage documenté, reste applicable avant écriture.

Exemple documentaire (grilles précédentes) : VIP p = 600 F, P0 = 7 500 F et Rtotal = 2 500 F. Restent T = 5 000 F, Cret = 500 F, Dret = 4 500 F, bonus 67/33 F, Wret = 400 F. Les reprises sont 2 250 F chauffeur, 33/17 F parrains et 200 F Ouimoon : total 2 500 F.

Un retrait antérieur n’efface pas une reprise justifiée. Les gains futurs portent sa trace et le litige est traité humainement ; Ouimoon finance néanmoins le remboursement client selon ses engagements. Une écriture interne ne remplace pas la confirmation prestataire du remboursement.

Sources : dossier §6.6 et §7.4.

## R10 - Versions, paramètres et preuves encore attendues

Chaque réservation conserve son p, sa distance de devis, ses places, m et r, ses montants, ses parrains et leur éligibilité, le statut chauffeur et les versions des règles. Les remboursements utilisent cet instantané. Chaque abonnement conserve montant, confirmation, durée, début, fin et conditions. Changer de grille ou de statut ne réécrit pas les engagements historiques.

Les paramètres initiaux de devis, recherche, réponse et paiement sont ceux du §4.1 : cinq minutes de validité du devis, recherche de deux minutes et réponse chauffeur de trente secondes. L’acceptation doit être reçue **avant expiration du devis et dans les deux minutes de recherche**. Cette acceptation valide fige le prix et ouvre une retenue de places avec un délai distinct de paiement de trois minutes ; celui-ci ne consomme pas le reste du délai de devis. Leur évolution sera versionnée après observation ; ce ne sont pas des garanties d’un prestataire. Les paramètres de prise en charge, détour et fraîcheur GPS restent ceux du §4.2 ; leur parcours sera détaillé à 03.02.

| Élément extérieur | Preuve à obtenir ; état de cette fiche |
|---|---|
| Transport, particuliers, véhicules et assurances | Qualification du montage et des titres applicables avant activation ; aucune autorisation obtenue par cette rédaction |
| Encaissement, redistribution et remboursement | Contrat, capacités d’essai, frais, minimums, plafonds et délais ; aucun accord prestataire annoncé |
| Abonnement Android | Canal autorisé et coûts propres à qualifier avant vente |
| Cartes, communication, données privées et territoire | Conditions, disponibilité, droits, protection et observations réelles à établir dans les points correspondants |

Les frais illustratifs et provisions du budget restent des hypothèses. Ni un taux prestataire de 1 %, ni un coût de boutique, ni une rentabilité ne deviennent des faits confirmés dans cette référence. La rédaction coûte **0 F** ; elle n’achète ni service ni abonnement.

Sources : dossier §1.2, §3.1–3.4, §5.1–5.3, §6.4, §6.11 et plan objectif 02. La récupération indépendante du coffre et l’édition de documents réels restent au point 01.10.d.

## R11 - Lancement, zone et voyages entre villes (décisions du fondateur du 29 octobre 2026)

**Zone et grille.**
- Lancement à **Yaoundé** seulement ; d'autres villes suivront rapidement.
- La zone desservie est un cercle de 20 km autour du centre de Yaoundé (3,848° N ; 11,502° E). C'est un choix technique fait à la demande du fondateur (« le plus pratique pour les utilisateurs ») : large pour ne refuser personne en ville, gratuit, sans service de cartes. Ajouter une ville revient à ajouter un centre et un rayon.
- **Depuis le 11 décembre 2026**, ce cercle est remplacé. Le fondateur a écrit : « rends le disponible dans toutes les villes du pays […] mais restreint au pays quand même ». Les courses en ville sont donc ouvertes **partout au Cameroun, et seulement au Cameroun** : le départ et l'arrivée doivent être dans le pays.
  - La frontière vient de Natural Earth (échelle 1:10 000 000, domaine public), dans `backend/src/main/resources/geo/cameroun-frontiere.txt`.
  - Ce tracé est précis à 1 ou 2 km. Un point à **1,2 km au plus** de la ligne est donc accepté : une ville frontalière comme Kousseri ou Kyé-Ossi n'est jamais refusée, alors que le centre de N'Djamena (environ 1,5 km au-delà du Chari) reste refusé.
  - La grille de prix est la même dans toutes les villes, avec la même limite de 30 km de route par course.
- La grille **launch-v1** (R04) est celle mise en vente. Depuis le 6 décembre 2026 (grille validée par le fondateur), c'est **launch-v2**, jusqu'à 30 km de route. Le 15 décembre 2026, le fondateur a choisi **launch-v3** : mêmes tranches, prix plus bas (R04). Le 16 décembre 2026, **launch-v4** : mêmes places, VIP proche de Yango, 100 à 300 F de plus au maximum (R04). Les grilles suivantes, jusqu'à **launch-v9** du 26 décembre 2026, sont décrites plus haut.

**Voyages entre villes (« Voyage »), dès le lancement.**
- **Annonce** : un chauffeur approuvé, taxi ou particulier, publie un voyage avec le lieu et la date de départ, ses escales éventuelles et l'arrivée. **Aucun abonnement n'est exigé pour les voyages**, même d'un particulier.
- **Places** : au plus les places passagers proposées du véhicule approuvé, et jamais plus de cinq (R01).
- **Minibus et cars (décision du fondateur du 11 décembre 2026)** : « permet aux services d'ajouter le nombre de place d'un véhicule mais c'est éligible que pour les transport transville ». Un examinateur (fonction ADMISSION : examinateur, administrateur suppléant ou fondateur) fixe, dans la page « Places des voyages », les places qu'une voiture approuvée propose **en voyage** : de 6 à sa capacité totale autorisée moins le chauffeur (carte grise vérifiée à l'approbation), **30 au plus**. Seules les voitures de 7 occupants ou plus y apparaissent. Le nombre suit la voiture : un chauffeur qui change de voiture revient aux places de son dossier. Retirer le nombre ramène aux places du dossier. Chaque changement est inscrit au journal. **Un client réserve toujours 5 places au plus à la fois**, et **les courses en ville restent à cinq passagers au plus** (R01).
- **Prix** : le chauffeur fixe un prix par place pour **chaque paire départ–arrivée** possible entre ses arrêts. Un passager peut monter et descendre à une escale. Chaque prix est un nombre entier de francs, d'au moins 1 F et d'au plus **10 000 F par place**.
- **Commission Ouimoon : 10 %** du prix payé, arrondie au franc (moitié vers le haut) ; le chauffeur reçoit le reste. Pas de bonus de parrainage sur un voyage tant que le fondateur ne l'a pas décidé (R05 ne s'y applique pas automatiquement).
- **Paiement** : le client est débité à la réservation. L'argent n'est versé au chauffeur **qu'à l'embarquement** ; jusque-là, il reste dû au client.
- **Annulation par le chauffeur** : possible à tout moment avant l'embarquement ; chaque client est remboursé intégralement, sans frais.
- **Annulation par le client** : possible à tout moment avant l'embarquement. Il est remboursé intégralement si elle a lieu **12 h ou plus avant le départ**. Sinon, des frais sont retenus sur le prix : **15 %** entre 12 h et 3 h avant le départ, **30 %** à moins de 3 h. Ces frais sont partagés **moitié chauffeur, moitié Ouimoon**. Le reste est remboursé. Depuis le 15 décembre 2026, une heure après l'heure prévue à son arrêt, si le chauffeur n'a jamais démarré le voyage, tout lui est rendu.
- **Arrondis** : les frais sont arrondis au franc (moitié vers le haut). Le chauffeur reçoit la moitié arrondie au franc inférieur, et Ouimoon le reste. Ainsi la somme rembourse exactement le prix.
- **Heures** : elles sont celles du serveur, à l'heure de Douala (UTC+1). La limite exacte de 12 h ou de 3 h compte dans le palier le plus favorable au client.

**Porte-monnaie dans l'application.**
- Le fondateur veut des comptes rechargeables par Mobile Money : les transferts dans l'application sont gratuits, les frais ne s'appliquent qu'aux dépôts et aux retraits.
- Ce choix **remplace l'exclusion du portefeuille énoncée en R07**, à une condition : l'argent est détenu **par un partenaire agréé** (opérateur Mobile Money ou banque), et Ouimoon tient le registre.
- Cette fonction sera traitée avec les paiements, à la fin. Elle exige un contrat avec ce partenaire et sa qualification réglementaire (monnaie électronique, COBAC/BEAC). Aucune somme réelle n'est manipulée avant.
## R12 - Décisions prises sur délégation du fondateur (30 octobre 2026)

Le fondateur a écrit : « prends les décisions toi-même ». Chaque choix ci-dessous est **le plus prudent** des options présentées. C'est un choix de l'équipe, que le fondateur peut changer à tout moment par une nouvelle version de règle.

**Parrainage (complète R05).**
- **Délai** : on ne peut saisir le code d'un parrain que tant que son compte n'a participé à **aucune course terminée et payée**, comme client ou comme chauffeur. Aujourd'hui, cela couvre l'embarquement d'un voyage payé, client ou chauffeur.
- **Parrainage mutuel interdit** : si A est le filleul de B, A ne peut pas devenir le parrain de B.
- **Essais de codes** : au plus **5 codes erronés par compte sur 24 heures glissantes**. Au-delà, il faut attendre.
- **Voyages entre villes** : aucun bonus de parrainage pour l'instant.

**Voyages (complète R11).**
- **Passager absent** : un passager payé qui ne se présente pas est traité **comme une annulation tardive**. 30 % sont retenus (moitié chauffeur, moitié Ouimoon) et 70 % sont remboursés. Le chauffeur le déclare, seulement après l'heure prévue à l'arrêt de montée et, depuis le 15 décembre 2026, dans un voyage démarré avant l'arrivée prévue du passager. Sinon, l'assistance règle la place.

**Abonnement particulier (cas ouverts de R06).**
- **Achat avant la première prestation** : refusé. L'accès provisoire suffit avant la première course, et l'essai doit pouvoir commencer sans être consommé par un achat.
- **Première prestation interrompue** : elle ne déclenche **ni l'essai** ni la **fenêtre de douze mois** du parrainage. Seule une prestation menée à son terme et payée les déclenche.
- **Remboursement d'une période** : une période payée **pas encore commencée** est remboursable en entier. Une période commencée n'est pas remboursée, sauf décision motivée de l'assistance (K06).

**Contestation du paiement et décision** (décisions du fondateur du 6 décembre 2026, qui complètent ce bloc et le 5 décembre) :
- Le paiement d'une **course en ville** se conteste pendant un délai réglable de **1 à 4 heures** après sa fin (« on va passer à 1 h minimum et 4 h maximum », « Réglable de 1 à 4 h »), 4 heures au départ ; seul le super administrateur le règle, et chaque course garde le délai en vigueur quand elle s'est terminée. Une **place de voyage** garde 48 heures après l'embarquement (contrat K47, K49).
- Toute contestation de paiement est décidée **dans les 24 heures** (« Alertes, puis toi ») : l'équipe est alertée dans l'administration à 12 heures, et le fondateur reçoit un e-mail récapitulatif, au plus un par heure, quand une contestation attend depuis plus de 24 heures. Rien ne bouge de soi-même : une personne décide.

**Arrivée validée par les deux** (décision du fondateur du 29 décembre 2026, « Payé après 10 min (Recommandé) » ; elle remplace celle du 16 décembre, « Demander au client », qui ne valait que loin de l'arrivée) :
- Quand le chauffeur termine une course, l'argent reste bloqué et le client reçoit la question « Es-tu bien arrivé ? ».
- **Oui** : le chauffeur est payé tout de suite. **Non** : l'argent reste bloqué et l'assistance décide.
- **Aucune réponse** (révisé le 31 décembre 2026, « GPS du client s'il est au bon endroit […] après 10min ca valide automatiquement ») : le chauffeur est payé **10 minutes** après que le **téléphone du client** a été vu à **500 m ou moins** de l'arrivée, au plus tôt 10 minutes après la fin. Sinon (révisé le 1er janvier 2027, « son argent arrive sous 1 h max »), **une heure** après la fin : l'assistance décide si le téléphone du client est ailleurs ; dans tous les autres cas, le chauffeur est payé.
- **Avant cette heure** : le client reçoit jusqu'à trois sonneries (à la fin, à 5 et à 10 minutes), puis à 15 minutes un message WhatsApp, écrit par l'équipe tant que l'envoi automatique n'est pas branché, et le chauffeur apprend quand son argent arrive.
- **Pour éviter l'oubli** : près de l'arrivée, le chauffeur est averti de terminer la course dès que son client descend, et le client de valider son arrivée.
- Payé avec ou sans réponse, le client garde son délai de contestation entier.
- Une course fermée par le serveur après deux heures pose la même question (29 décembre 2026) : le client a alors une heure, jamais dix minutes. Sans réponse, le chauffeur est payé (1er janvier 2027).

**Dire avant de payer** (même jour, « Le dire avant de payer ») : au-dessus de « Payer », le client lit que son chauffeur est payé seulement à la fin et que tout revient dans son crédit s'il ne monte pas. Aucune règle d'argent ne change.

**Argent en sécurité** (même jour ; appelé « Argent gardé » jusqu'au 29 décembre 2026, « je voulais que l'argent reste dans un espace visible par le client mais pas sur son solde ») : ce que le client a payé reste affiché à part dans « Mon argent », jamais compté dans son crédit, jusqu'à ce que son chauffeur le reçoive ou qu'il lui soit rendu. C'est un affichage : aucune règle d'argent ne change.

**Incidents (A23–A25, A39), décidés sur délégation.**
- **Qui signale** : un incident se rattache aujourd'hui à une **réservation de voyage**. Seules ses deux parties, le client et le chauffeur du voyage, peuvent le déclarer, le lire et y répondre.
- **Catégories** : absence contestée, sécurité, comportement, paiement, véhicule, autre.
- **Texte** : de 1 à 1 000 caractères, chiffré. Pas de pièce jointe pour l'instant. Une partie ne voit jamais l'identité de l'autre.
- **États** :
  - `open` à la déclaration ;
  - `decided` après la décision motivée de l'assistance ;
  - `contested` si une partie conteste, ce qui rouvre l'examen ;
  - une nouvelle décision le ramène à `decided`.
- **Décisions de l'assistance** : sans suite, remboursement à étudier par la finance, avertissement au chauffeur, revue du compte. Chacune porte un motif codé et un texte facultatif lu par les deux parties.
- **Une décision ne déplace aucun argent**. Un remboursement passera par la fonction finance et le prestataire de paiement (A40).
- **Une seule réclamation par réservation et par déclarant** : un nouveau signalement retrouve la première, et une contestation la rouvre.
**Données personnelles (A06).**
- Les demandes sont traitées par une **habilitation dédiée** `PRIVACY`, distincte de l'assistance aux courses.
- Les **durées de conservation** relèvent du droit applicable et ne peuvent pas être fixées par l'équipe. Elles restent **à qualifier** avant toute collecte réelle, comme prévu par les règles d'accès et de conservation.
## R13 - Courses en ville au lancement (décisions par délégation, 30 octobre 2026)

**Paramètres déjà adoptés et repris tels quels** (parcours partagé et VIP) :
- devis valable 5 minutes ; recherche de 2 minutes ; réponse du chauffeur en 30 secondes ;
- position du chauffeur fraîche de 60 secondes au plus ;
- prise en charge visée en 10 minutes de route au plus ;
- paiement en 3 minutes distinctes ;
- 5 minutes de contact et d'attente au point de rendez-vous ;
- remboursement intégral en cas d'annulation avant l'embarquement (R08).

**Choix retenus**, chaque fois le plus prudent :
- **Pas de regroupement de clients différents dans une même voiture au lancement.** Une voiture n'a qu'une seule réservation en ville active à la fois. En partagé, cette réservation porte de 1 à 4 places pour un groupe ; en VIP, elle porte sur la voiture entière. Le regroupement viendra avec le calcul des détours, qui dépend du fournisseur de cartes.
- **Choix du chauffeur** : par **temps de route** jusqu'au point de départ, fourni par le fournisseur de cartes (`PickupTimeProvider`), jamais par la distance à vol d'oiseau. Les propositions partent une par une, au chauffeur le plus proche en temps, parmi les chauffeurs recevables : approuvés et avec un accès effectif, position fraîche, assez de places, aucune course en cours, à 10 minutes ou moins (12 min 30 quand les temps viennent de Mapbox, qui les annonce environ 25 % plus longs : fondateur, 16 décembre 2026), jamais le client lui-même. Un chauffeur déjà sollicité pour cette recherche ne l'est pas une seconde fois.
- **Absence du client** : le chauffeur ne peut la déclarer qu'après 5 minutes d'attente au point convenu. Aucune pénalité automatique : le client est remboursé, et un examen humain reste possible par un incident (R08).
- **Course que personne ne ferme** (15 décembre 2026) : client à bord, rappel au chauffeur 15 minutes après l'arrivée prévue, puis fin automatique 2 heures après cette arrivée ; le client est alors interrogé comme après une fin normale, et le chauffeur payé à sa réponse ou, sans réponse, une heure après cette fin (1er janvier 2027) ; payée sans montée, annulation automatique et remboursement intégral 2 heures après le paiement, avec un rappel du code au chauffeur 5 minutes après le paiement. Tant qu'un signalement sur la course attend l'assistance, rien ne se ferme tout seul.
- **Absence du chauffeur ou véhicule non conforme** : le client annule sans frais (R08).
- **Embarquement** : par un code à 6 chiffres, comme pour les voyages. **Fin de course** : le règlement prévu par R03 est enregistré (prix, commission, part du chauffeur). Les bonus de parrainage seront établis avec le paiement réel.
## Retrouver les passages du dossier

- Décisions de référence §1.1 (reference detaillee conservee hors du depot).
- Catégories, capacité et véhicule §3 (reference detaillee conservee hors du depot).
- Paramètres et service §4 (reference detaillee conservee hors du depot).
- Conditions externes §5 (reference detaillee conservee hors du depot).
- Formules et grille §6.1–6.3 (reference detaillee conservee hors du depot).
- Abonnement, parrains et remboursements §6.4–6.7 (reference detaillee conservee hors du depot).
- Versions et contrôles §6.11 (reference detaillee conservee hors du depot).
- Accès provisoire, durée et début des périodes §7.2 (reference detaillee conservee hors du depot).
- Versements et incidents §7.4 (reference detaillee conservee hors du depot).

Pour la revue, lire d’abord R01, les exemples R03, R05, R06 et R09. La définition des écrans, données, états, API et fonctions reste dans les prochaines étapes ; le contrôle présent porte sur la fidélité du document et les calculs, sans transaction réelle.

## R14 - Argent : paiements, crédit Ouimoon et retraits (30 octobre 2026)

Décisions du fondateur :
- **Prestataire Fapshi**, ouvert avec un compte de particulier en attendant l'entreprise. Notch Pay reste branché comme solution de remplacement.
- **Mise à jour du 23 novembre 2026** : Fapshi n'a pas validé le compte réel. Le prestataire retenu est désormais **CamPay** (démo branchée). Fapshi et Notch Pay restent en réserve. Les frais de CamPay sont à confirmer : les 3 % cités plus bas sont ceux de Fapshi.
- **Mise à jour du 23 novembre 2026 (suite)** : CamPay exige une entreprise pour le réel. Le prestataire retenu est **MoneyFusion**, ouvert aux particuliers (3 % affichés pour MTN et Orange au Cameroun). Le payeur confirme sur la page de paiement MoneyFusion. CamPay, Fapshi et Notch Pay restent en réserve.
- **Mise à jour du 23 novembre 2026 (fin de journée)** : le prestataire retenu est **SasPay** (bac à sable branché, frais pour le Cameroun à confirmer). MoneyFusion, CamPay, Fapshi et Notch Pay restent en réserve.
- **Mobile Money MTN et Orange.** Orange Money sort de l'attente ; seuls les SMS y restent.
- **Argent conservé dans l'application**, sans passer par une banque.
- **Frais** : Ouimoon supporte les frais d'encaissement, et les frais apparaissent au retrait (voir plus bas).

Le reste est décidé par l'équipe, en retenant le choix le plus prudent.

**Où est l'argent.**
- L'argent encaissé reste chez Fapshi, sur le service d'encaissement d'Ouimoon. Les retraits partent d'un service de versement séparé : Fapshi interdit d'encaisser sur un service dont les versements sont activés. Le fondateur approvisionne ce service depuis le tableau de bord Fapshi, car l'interface de Fapshi ne permet pas de le faire automatiquement.
- **Registre** : Ouimoon tient un registre (« grand livre »). Chaque mouvement est inscrit une fois, au débit d'un compte et au crédit d'un autre, pour le même montant. Aucun franc n'apparaît ni ne disparaît.
- **Rapprochement** : le total que le registre attribue au prestataire doit égaler la somme des soldes réels de ses deux services.
- **Deux poches par personne** :
  - le **crédit**, qui reçoit les dépôts, les remboursements et les paiements arrivés en retard ;
  - les **gains**, qui reçoivent la part du chauffeur et, plus tard, les bonus de parrainage.

  Les deux poches peuvent payer une prestation.
- **Aucun transfert entre utilisateurs** au lancement. Cela remplace « transferts internes gratuits » (R11) tant qu'aucun avis juridique ne l'autorise.

**Payer une prestation.**
- **Moyens** : une course, des places de voyage ou une période d'abonnement se paient par MTN, Orange, le crédit ou les gains.
- **Montant** : c'est toujours celui du serveur.
- **Frais** : le client ne paie **aucun frais**, ni au paiement ni au dépôt. Ouimoon supporte les frais d'encaissement du prestataire (chez SasPay au 30 décembre 2026 : 3 % jusqu'à 2 000 F, 3 % + 100 F au-dessus), et le crédit du client reçoit exactement ce qu'il a payé.
- **Garde** : l'argent d'une prestation payée attend dans sa garde jusqu'au règlement :
  - **course** : à la fin, la part du chauffeur (dans ses gains) et la commission (R03) ;
  - **voyage** : 90 % au chauffeur et 10 % à Ouimoon (R11). Depuis le 22 décembre 2026 (K87), 30 % de la part du chauffeur à l'embarquement, le reste quand le passager confirme son arrivée, ou 4 h après s'il ne dit rien et n'a rien signalé ;
  - **annulation ou absence** : le règlement de R08, R11 et R12. Le remboursement arrive **immédiatement dans le crédit** du client.
- **Confirmation (R07)** : un paiement n'est confirmé que par le statut relu chez le prestataire.
  - Ni l'écran du téléphone ni le contenu d'une notification ne suffisent. Une notification authentifiée sert seulement à déclencher cette relecture.
  - Fapshi ne renvoie jamais une notification perdue. Les paiements et retraits encore ouverts après une minute sont donc relus régulièrement.
  - Le montant doit correspondre exactement. Sinon, rien n'est crédité et le paiement passe en examen.
- **Paiement tardif** : un paiement arrivé après le délai de 3 minutes ne confirme pas la prestation ; il reste dans le crédit du client.

**Déposer et retirer.**
- **Dépôt** : de 500 à 200 000 F, sans frais. Le crédit ne peut pas dépasser 300 000 F, dépôts en attente compris.
- **Minimum de retrait** : 2 000 F au départ (fondateur, 3 décembre 2026). Depuis le 28 décembre 2026, le super administrateur le règle dans « Réglages », de 500 à 10 000 F par centaines (K104).
- **Retrait** : du minimum à 200 000 F, et **seulement vers le numéro vérifié du compte**. Les frais sont prélevés en plus sur la même poche :
  - **gains** (chauffeurs, parrains) : le prix réel de versement de l'opérateur plus 1 %, soit **3,7 % + 100 F**, par MTN comme par Orange ;
  - **crédit** (client qui regrette un dépôt ou veut sortir un remboursement) : **7 % + 210 F**, par MTN comme par Orange. Ces frais remboursent aussi ce que SasPay a pris à l'encaissement, et laissent au moins 1 % à Ouimoon ;
  - c'est la règle du fondateur du 3 décembre 2026 (prix de l'opérateur plus 1 %), aux tarifs relus le 30 décembre. Un retrait de gains ne coûte ainsi jamais d'argent à Ouimoon, ni celui d'un crédit venu d'un seul dépôt. Limite connue : SasPay prend 100 F fixes à chaque dépôt de plus de 2 000 F, et un retrait n'en rembourse qu'un ; deux dépôts de 2 001 F retirés ensemble, sans aucune course, coûtent 59 F à Ouimoon. L'application affiche les frais avant la confirmation. Elle montre aussi, avec les frais réels de la poche et du réseau choisis, qu'un gros retrait coûte moins cher en proportion (par exemple, pour les gains : 2 000 F coûtent 174 F, soit 8,7 % ; 10 000 F coûtent 454 F, soit 4,5 %).
- Les frais sont calculés exactement, puis arrondis une seule fois au franc supérieur.
- **Si SasPay change ses tarifs** (fondateur, 30 décembre 2026, K108) : il est prévenu, et les frais des retraits suivent quand il valide, avec la même règle. Les prix des courses ne changent pas.
- **Échec d'un retrait** : tout revient dans la poche, frais compris.
- **Issue inconnue** : Fapshi ne protège pas contre une demande envoyée deux fois. Si l'issue d'une demande est inconnue, elle n'est **jamais renvoyée** : on la retrouve par l'identifiant Ouimoon, et rien n'est rendu avant le statut final.

**Prudence.**
- Un enregistrement introuvable chez le prestataire n'est jamais traité comme un échec : la finance le rapproche à la main.
- **Agrégateurs** : Fapshi indique ne pas accepter les « agrégateurs de paiement », et active le paiement direct en production selon l'usage. Ouimoon doit être présentée honnêtement comme un service de transport qui encaisse le prix de ses propres courses. Fapshi peut refuser ; Notch Pay reste alors prêt.
- **Avis juridique** à obtenir avant d'ouvrir les dépôts au public : un crédit rechargeable et retirable peut relever de la monnaie électronique (CEMAC/COBAC).
- **Bac à sable d'abord** : la forme réelle des réponses de Fapshi est à confirmer en bac à sable avant toute clé réelle. Les clés ne vont jamais dans Git.

**Jauge du solde chez le prestataire** (décision du fondateur du 3 décembre 2026).
- L'administration (fonction FINANCE) montre le solde que l'API du prestataire annonce : disponible, en attente et bloqué. Pour SasPay, c'est la ligne Cameroun en XAF de `GET /merchant-balances/`. Les centimes sont retirés, jamais arrondis vers le haut.
- Le solde est comparé au **solde de départ**, qui est la première lecture au-dessus de zéro. Une **alerte** s'affiche sous 20 % de ce départ, et aussi quand le prestataire bloque le compte.
- **Chaque prestataire a sa propre jauge** : en changeant de prestataire, la jauge repart de son premier solde.
- Après une recharge, un agent FINANCE peut **repartir du solde actuel**. Il faut un motif, et l'action est inscrite au journal avec le montant retenu. Elle est impossible sur une lecture de plus d'une minute, et la redemander ne change rien.
- Le serveur lit le prestataire au plus une fois par minute. S'il ne répond pas, il montre la dernière lecture en le disant, puis attend 30 secondes avant de le redemander. Un prestataire qui ne donne pas son solde est signalé comme tel.
- SasPay ne publie aucun plafond de transactions : la jauge suit donc le solde, pas un plafond.

## R15 - Partagé par direction : plusieurs clients dans une voiture (31 octobre 2026)

Cette règle remplace, pour le partagé, le choix « pas de regroupement » de R13.

**Décisions du fondateur.**
- **Partagé** : le chauffeur indique sa **direction**, c'est-à-dire le lieu où il va. Ouimoon lui propose des clients dont le départ et l'arrivée sont **sur son chemin**. Plusieurs clients qui ne se connaissent pas partagent la voiture, dans la limite des places offertes.
- **Détour** : ~~5 minutes au plus~~ - remplacé le 31 octobre 2026 (voir « Révision » ci-dessous). Le prix des clients déjà engagés ne change pas (R03 : un détour imposé par l'ajout d'un passager ne l'augmente pas).
- **VIP inchangé** : la voiture entière, le chauffeur libre le plus proche, aucun autre client.

**Précisions retenues**, chaque fois la plus prudente :
- **Sans direction**, le chauffeur reste disponible comme dans R13 : une seule réservation à la fois, en partagé (un groupe) ou en VIP.
- **Avec une direction**, il ne reçoit que des demandes **partagées**, jamais de VIP. Il peut porter plusieurs réservations partagées en même temps, tant que leurs places additionnées ne dépassent pas ses places offertes, ni quatre personnes en tout (25 décembre 2026).
- **Calcul du détour**, sur le trajet routier du chauffeur, sans trafic en direct : détour = durée (position → départ du client → arrivée du client → direction) − durée (position → direction). Depuis la révision, il est **affiché** au chauffeur, plus plafonné.
- Les autres conditions de R13 restent : prise en charge à 10 minutes de route au plus, position fraîche, accès effectif, une proposition à la fois, paiement en 3 minutes, code d'embarquement par client.
- **Navigation du chauffeur (décision du fondateur, 31 octobre 2026)** : Ouimoon ouvre Google Maps ou Waze en mode navigation, avec le point à rejoindre déjà rempli. C'est gratuit. Le Navigation SDK de Google, qui intégrerait le guidage dans Ouimoon, est écarté au lancement : il est gratuit pour les 1 000 premières destinations du mois, puis coûte 25 $ pour 1 000, soit environ 30 F par course, l'équivalent de la commission d'une course courte. Il sera réexaminé avec le volume.
- **Limite connue** : le détour est mesuré pour l'ordre « prendre le nouveau client, le déposer, puis continuer ». La tournée affichée suit un ordre simple (voir ci-dessous) ; la tournée optimale sera une évolution ultérieure.

**Révision du fondateur (31 octobre 2026).** Le test réel a montré qu'un client qui n'est pas exactement sur l'itinéraire du chauffeur ne lui était jamais proposé. Décision : « il faut que ça fonctionne pour un chauffeur situé à moins de 10 minutes du départ du client », pour tous les clients dont l'itinéraire correspond, même approximativement ; le chauffeur voit le client et son trajet en bleu, qui passe en jaune une fois la course acceptée ; il peut démarrer un suivi de route.

**Précisions retenues pour cette révision :**
- **Client « dans son sens »** : départ à 10 minutes de route au plus de la position du chauffeur (inchangé), **et** l'arrivée du client ne laisse pas le chauffeur plus loin de sa direction que le départ du client, à 2 minutes près (durée arrivée → direction ≤ durée départ → direction + 120 s). Un client qui part dans l'autre sens n'est pas proposé.
- **Plus de plafond de 5 minutes**, ni par client ni cumulé : le détour est affiché sur la proposition, et le chauffeur accepte ou refuse. **Conséquence à surveiller** : un client déjà à bord peut voir son trajet allongé par l'ajout d'un autre client ; son prix ne change pas (R03).
- **Tournée affichée** (jaune) : position → arrêts → direction. Les arrêts vont chaque fois au plus proche (à vol d'oiseau), une arrivée toujours après le départ du même client. Elle est recalculée quand un client est accepté, monte, descend ou annule, et au plus toutes les 5 minutes sinon (un appel Google par recalcul, dans le plafond journalier).
- **Démarrer** : la carte suit la voiture et la position est envoyée toutes les 5 secondes. « Tout le trajet · Google Maps » ouvre Google Maps avec tous les arrêts dans l'ordre ; Waze, qui ne prend qu'une destination, ouvre l'arrêt suivant. Toujours gratuit.
- **Coût** : les durées de route sont gardées 5 minutes (points arrondis à environ 100 m), pour que les rafraîchissements de l'écran du client ne consomment pas d'appels Google.

**Couleurs et gestes (fondateur, 31 octobre 2026)** :
- **Bleu** : un client pas encore validé dont le trajet suit l'itinéraire du chauffeur (proposition). Une fois accepté, son trajet **fusionne dans le jaune** : il ne reste qu'une ligne.
- **Jaune** : la tournée à travers **tous** les clients acceptés, puis la direction.
- **Rouge, presque transparent** : un client proche dont le parcours **dévie** de l'itinéraire du chauffeur. Il n'est pas proposé, mais **le chauffeur peut le prendre**. Choix du fondateur pour la vie privée : départ et arrivée **arrondis à environ 300 m**, ni nom ni prix ; le détail exact n'arrive qu'une fois la course acceptée. Seuls les clients à 4 km au plus (à vol d'oiseau) sont montrés ; la prise exige 10 minutes de route au plus, des places libres et une demande que personne d'autre n'a en proposition.
- **Glisser** : à droite, accepter (ou prendre un client rouge) ; à gauche, refuser (ou ignorer). Les boutons restent pour qui préfère toucher.
- **Un refus n'est pas définitif (fondateur, 1er novembre 2026)** : un client refusé, ou laissé sans réponse pendant les 30 secondes, revient chez ce chauffeur **une minute après**, s'il cherche encore (proposé de nouveau, ou montré en rouge). Le chauffeur a pu se rapprocher ou changer d'avis. Une recherche dure 2 minutes ; une nouvelle recherche du client repart de zéro.
- **Navigation** : dès qu'un client est accepté, la carte passe d'elle-même en vue de navigation sur la carte d'Ouimoon : rapprochée, inclinée, tournée dans le sens de la marche, la voiture dessinée par une flèche qui indique sa position et sa direction (calculée à partir de ses déplacements, actualisée toutes les 2 secondes).

## R16 - Refonte de l'application : marque, thèmes, inscription, double profil chauffeur (31 octobre 2026)

**Décisions du fondateur.**
- **Refonte par étapes**, chacune montrée en maquette puis validée avant d'être codée : 1 inscription, 2 carte pour commander, 3 navigation en bas (Course, Voyages, Activité, Compte), 4 devenir chauffeur et bascule, 5 écran chauffeur, 6 style commun.
- **Logo** : le W dessiné comme une route, avec les pointillés du milieu de la chaussée, un point plein au départ et un rond à l'arrivée. Fichiers : `docs/marque/`, générés par `tools/generate_brand_assets.py`.
- **Trois thèmes** : **clair noir et blanc (par défaut)**, sombre, et Cameroun (vert, rouge, jaune). Le choix se fait dans le compte, rubrique Apparence, et reste enregistré sur l'appareil.
- **Inscription** (étape 1, épurée) : numéro, puis code (vérifié dès le 6e chiffre, sans bouton), puis **nom complet obligatoire** (prénom et nom), puis directement la carte. Un client déjà inscrit arrive tout de suite sur la carte.
- ~~Chauffeur taxi et particulier : deux dossiers approuvés au plus~~ - remplacé le 31 octobre 2026 : **un seul profil chauffeur à la fois** (taxi ou particulier). Le chauffeur peut **changer de situation** dans l'application, sans nouveau compte (voir étape 4).

**Étape 4, décisions du fondateur (31 octobre 2026)** : un seul profil chauffeur à la fois ; on peut changer de situation (taxi ↔ particulier) sans créer de nouveau compte.

**Changement de situation (validé par le fondateur, réalisé le 31 octobre 2026)** : « Changer de situation » ouvre une nouvelle candidature pour l'autre type ; le profil actuel **reste actif** pendant l'examen ; à l'approbation, le nouveau dossier **remplace** l'ancien (fermé, état « remplacé ») ; en cas de refus, rien ne change ; les courses en cours se terminent normalement. Les pièces du conducteur (identité, permis) et celles du véhicule (même plaque) déjà valides sont reprises ; les six photos sont à refaire. Passage de particulier à taxi : l'abonnement cesse pour la suite, **sans remboursement des jours déjà payés** (choix 1 du fondateur).

**Étape 7, validée par le fondateur (1er novembre 2026)** : finitions du compte. Sous le nom, un chauffeur approuvé voit sa situation (« Chauffeur particulier · actif ») et la ligne devient « Mon profil chauffeur » ; le solde (crédit et gains) s'affiche à côté de « Mon argent ». « Mon accès chauffeur » montre l'état dans un bloc, puis, pour un particulier, les étapes : dossier approuvé, première course payée et terminée, essai, abonnement. « Parrainage » met le code en avant avec « Partager sur WhatsApp » (message prêt, la personne choisit le destinataire) et « Copier mon code ». Les écrans en chargement montrent une petite roue ; « Mes données » parle en mots simples (« Prix demandé · plus valable »). Rien ne change côté serveur.

**Étape 6, validée par le fondateur (1er novembre 2026)** : même style partout. Voyages : deux champs Départ et Arrivée, des pastilles par jour, puis des cartes simples (heure de départ et d'arrivée, prix, prénom du chauffeur, voiture, places libres) ; une carte ouvre la page du voyage, où l'on choisit où monter, où descendre et le nombre de places, avec un seul bouton « Réserver ». Mon argent : un bloc avec les deux soldes (Crédit Ouimoon, Mes gains), deux boutons Recharger et Retirer, puis les mouvements récents.

**Étape 5, validée par le fondateur (31 octobre 2026)** : écran chauffeur sur le modèle du client - carte plein écran, gros bouton rond « En ligne », « Où vas-tu ? » dans le panneau (« Où es-tu ? » seulement sans position du téléphone) ; une proposition avec **compte à rebours de 30 secondes**, prix, part, distance, détour, Refuser / Accepter ; chaque course en carte avec l'étape suivante et un seul bouton principal ; « Démarrer » et Waze / Google Maps à portée. Une fois la course payée, le chauffeur voit **le prénom du client seulement**, comme le client voit celui du chauffeur.

**Étape 4 réalisée** : « Devenir chauffeur » montre deux cartes (Taxi, Particulier) sans dossier, sinon le profil et son état ; la candidature se fait en quatre étapes (véhicule, photos, pièces, envoi) avec une barre de progression ; un chauffeur dont l'accès permet les courses bascule l'onglet Course entre **Client** et **Chauffeur** en haut de la carte.

**Étape 2, validée par le fondateur (31 octobre 2026)** : carte plein écran et un seul panneau en bas. Le départ est la position du téléphone (modifiable) ; une destination donne **Partagé et VIP côte à côte** avec leurs prix et un seul bouton « Commander » ; la recherche, le paiement et l'arrivée du chauffeur suivent dans le même panneau. Les trois dernières destinations sont gardées sur l'appareil seulement. Une fois la course payée, le client voit **le prénom du chauffeur, la voiture, sa couleur et sa plaque**, rien d'autre.

**Étape 3, validée par le fondateur (31 octobre 2026)** : une barre en bas à quatre onglets, **Course** (la carte, écran d'ouverture), **Voyages**, **Activité** (la course en cours, puis l'historique des courses et des voyages) et **Compte** (nom, mon argent, devenir chauffeur, parrainage, apparence, mes données, se déconnecter). Les écrans chauffeur existants sont regroupés sous « Devenir chauffeur » jusqu'à l'étape 4.

**Voyages (fondateur, 31 octobre 2026)** : publier un voyage exige un **compte chauffeur approuvé et actif**. Sans lui, l'onglet Voyages ne montre que Trouver, Mes réservations et Incidents ; « Mes voyages » et « Publier un voyage » n'apparaissent pas. Le serveur refusait déjà la publication (accès actif, provisoire, ou abonnement à renouveler pour un particulier, R12 : pas d'abonnement pour les voyages).
