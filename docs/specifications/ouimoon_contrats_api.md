# Ouimoon - premiers contrats d'API

03.08 v1 - 11 octobre 2026. **Réalisé - à relire à la fin du lot autorisé le 10 octobre.** Ce document prépare les échanges du vrai projet. Les 42 contrats décrits ne sont pas des routes installées ; aucun serveur, SMS, fichier personnel, paiement ni compte prestataire n'est activé.

## K01 - But et références

Une API est l'ensemble des demandes que l'application peut adresser au serveur. Une route identifie une opération ; le serveur vérifie qui demande, sur quel objet, avec quelles conditions, puis répond. Le téléphone propose des données et des actions. Il ne s'attribue ni prix, capacité disponible, admission, statut financier, essai ou droit administratif.

Références : [règles R01–R10](ouimoon_regles_adoptees.md), [fiches E01–E29](ouimoon_fiches_ecrans.md), [objets D01–D42](ouimoon_modele_donnees.md), [transitions T01–T40 et règles S01–S08](ouimoon_etats_et_transitions.md), [partagé](ouimoon_parcours_partage.md), [VIP](ouimoon_parcours_vip.md) et [chauffeur](ouimoon_parcours_chauffeur.md). Les corrections du modèle concernant les bonus à la fin payée, le garde véhicule et la projection des engagements sur un nouvel itinéraire sont conservées.

Le préfixe stable retenu est **/api/v1**. Les noms de routes ci-dessous utilisent l'anglais pour le futur code ; les informations utilisateur restent expliquées en français. La version API ne remplace pas les versions des prix, règles, dossiers ou itinéraires. Un changement incompatible devra être présenté avant modification du contrat.

## K02 - Conventions communes

| Élément | Contrat |
|---|---|
| Transport et contenu | HTTPS avant échanges réels. JSON UTF-8 pour les données, application/problem+json pour les erreurs ; dépôt de fichier en multipart/form-data, au plus 10 Mio par fichier et 11 Mio par requête (6 décembre 2026 ; le frontal Caddy accepte 12 MB). Aucun secret dans l'URL. Pages d'une autre origine (administration et version web, seulement les origines listées dans `WAKA_ADMIN_WEB_ORIGINS`) : GET, POST et PATCH partout, DELETE et PUT sur les routes `/api/v1/admin/**` seulement ; elles peuvent lire `X-Request-Id` et `Retry-After`. Revue 7 (L5, 6 décembre 2026) : les routes `/api/v1/admin/**` ne répondent qu'aux origines de l'administration, jamais à celle de la version web de l'application : celles de `WAKA_ADMIN_ORIGINS`, ou à défaut celles de la liste qui commencent par `https://admin.` (comme l'installation du serveur nomme l'administration) et les adresses locales de développement. Les routes des appareils de confiance (`/api/v1/admin/trusted-devices…`, les seules avec cookie) n'acceptent que ces origines, quelle que soit la méthode, dans le CORS comme dans leur propre contrôle de l'origine (403 `ORIGIN_REFUSED`) ; sans aucune origine d'administration, elles n'en acceptent aucune. |
| Identifiant | Chaîne opaque attribuée par le serveur : personne, devis, recherche, proposition, réservation, paiement, tentative, décision, remboursement et versement ont des identifiants distincts. Connaître un ID ne donne aucun droit. |
| Montant | Entier JSON en francs XAF, champ nommé amountXaf ou nom métier terminé par Xaf ; currency vaut exactement XAF. Ni flottant monétaire ni conversion implicite. Les taux et calculs exacts restent serveur ; leur affichage ne permet pas de les modifier. |
| Quantité | Entier positif ; shared : places payées ; vip : occupants annoncés. Maximum 3 en partagé et 4 en VIP hors chauffeur (K107), limité par capacité autorisée du véhicule. VIP total = prix VIP de la tranche (R04 ; 12,5 × prix d'une place jusqu'à `launch-v2`), indépendant de ces occupants. |
| Position et distance | latitude/longitude numériques bornées à ±90/±180 degrés ; accuracyMeters en mètres, non négatif. Distances de devis/itinéraire en mètres, durées en secondes. Origine du point et correction manuelle conservées. |
| Temps | Chaîne date-heure UTC terminée par Z ; échéances et serverTime viennent du serveur. L'heure d'acquisition appareil est une déclaration, pas l'autorité. Intervalles actifs [début, fin[ selon 03.07. |
| Version | version et expectedVersion sont des entiers positifs. La version de l'objet commandé et itineraryVersion sont distinctes. Un nouveau dossier ou itinéraire ne remplace pas silencieusement la référence d'un engagement. |
| Autres entrées | phoneNumber/payerContact : chaînes normalisées selon territoire/canal qualifiés ; code : chaîne temporaire confidentielle ; clientInstanceRef/eventId/destinationRef : références opaques, sans identifiant matériel collecté par ce contrat. displayName/description/text/details : texte de taille bornée ; marketingChoice : booléen, refus sans perte de service. |
| Points et catégories | origin/destination : objet contenant un point documenté (référence serveur autorisée ou latitude/longitude corrigibles) et sa provenance ; jamais une distance ou un prix imposés. objectType/category/reasonCode/familyCode : codes de liste autorisée et versionnée. evidenceRefs/documentRefs/photoRefs : tableaux d'ID appartenant au périmètre, jamais URL libre d'un fichier tiers. |
| Absence de valeur | null n'a de sens que défini : échéance non applicable pour un accès provisoire, par exemple. Un résultat inconnu n'est ni zéro, ni échoué, ni confirmé. |
| Réponse | Objet métier autorisé, avec id, version si mutable, état métier, serverTime, updatedAt et liens de relecture utiles. Une date extérieure n'est pas une confirmation Ouimoon. Les listes sont paginées par curseur opaque, avec limite plafonnée côté serveur. |
| Création et attente | 201 pour un objet créé, avec Location ; 200 pour lecture ou commande terminée ; 202 pour un traitement reçu mais non achevé, avec objet/URI de suivi ; 204 pour une révocation terminée sans corps. |
| Vie privée | Réponses selon rôle et objet ; pas de sérialisation directe des tables. Cache-Control: no-store sur sessions, données privées et finances ; logs sans OTP, code d'embarquement, jeton, pièce, contact intégral ou coordonnées inutiles. |

Les champs mentionnés comme entrées sont obligatoires sauf « ? ». Les ID présents dans la route ne sont pas redemandés librement dans le corps. Toute commande sur un objet mutable indique expectedVersion, sauf événement prestataire authentifié, commande de création et reprise de sa propre révocation déjà réalisée. L'échéance est toujours revérifiée sous transaction : une version correcte ne suffit pas.

Les corps sont limités à des champs autorisés. Les tentatives d'envoyer status, approved, adminRole, availableCapacity, price, commission, trialStart ou paymentConfirmed pour les imposer sont rejetées. Un montant demandé de retrait ou une décision financière habilitée reste borné et contrôlé ; il ne remplace jamais le calcul serveur.

La lecture appartient au titulaire de l'objet ou à l'agent habilité dans son périmètre. Le chauffeur voit l'engagement et sa rémunération utile ; il ne voit pas le compte de paiement, les documents ou les autres réservations privées du client. Le client ne voit pas les autres passagers. L'administration utilise une session renforcée et une fonction explicite : admission, assistance, finance ou audit. Ces fonctions pourront être cumulées par le fondateur, mais sont contrôlées séparément. Leur moyen d'authentification et leurs habilitations seront précisés à 03.09 et construits ensuite ; un OTP client ne suffit pas à obtenir un accès administratif.

## K03 - Objets retournés et reprise

Les contrats utilisent les représentations suivantes. Leur contenu complet sera défini lors de chaque fonction, sans changer les responsabilités déjà fixées.

- **Session/Profile :** sessionId, expiration/révocation, profil utile, rôles réellement accordés et accès chauffeur calculé. Les preuves de session sont transmises uniquement par le mécanisme sécurisé retenu ; aucune valeur n'est reproduite ici.
- **Quote :** id, mode, passengerCount, points, distanceMeters, placePriceXaf, totalXaf, currency, règle/version et expiresAt. Aucun véhicule n'est encore réservé.
- **Search/Proposal :** ID, état, limites serveur, version et données minimales de mise en relation. Proposal expose son trajet et itineraryVersion au seul chauffeur ciblé ; Search peut renvoyer reservationId seulement après acceptation gagnante.
- **Reservation :** ID, état de prestation, mode, quantité, rendez-vous, référence d'itinéraire, prix/commission/net chauffeur figés et échéances ; état financier séparé, liens vers paiement/incident et résultat utile du remboursement. Chaque rôle reçoit uniquement ses montants. Le code d'embarquement n'est présenté qu'au payeur autorisé, sans log ni exemple.
- **Payment :** ID, objet payé, montant/devise attendus, canal, état, tentative en cours, date de dernière vérification et référence de suivi interne. Les références opérateur détaillées restent à finance lorsque nécessaires. L'état inconnu interdit un nouveau débit improvisé.
- **Application/File :** version examinable du dossier, catégorie demandée, huit champs véhicule, pièces et six vues, résultat des contrôles/validités, éléments à corriger et décisions autorisées. Un fichier reçu n'est pas approuvé ; aucune URL publique d'original n'est retournée.
- **Access/Purchase :** accès effectif et motif, admission, provisoire/essai/périodes payées, dates serveur, achats et paiements distincts. Une période active, programmée et un paiement confirmé sont des informations différentes.
- **Earnings/Transfer/Refund :** parts et dettes autorisées, disponibles/réservées/reprises, opération externe et état confirmé ou inconnu. Un solde chauffeur ne devient pas un retrait soumis au seuil parrain.
- **Incident/Decision :** objet concerné, déclarations, état d'examen, décisions/motifs autorisés et contestation ; pas de preuve privée d'un tiers divulguée. A06 utilise D36 avec une nature privée liée au compte, sans créer un nouvel objet de données ni la rendre visible comme incident de course.
- **WorkItem/Audit :** projection administrative filtrée par fonction et périmètre, références et anomalies utiles, dates et acteur autorisé ; pas d'export libre de toute la base.

**Après une coupure :** conserver localement l'ID obtenu, la clé de commande et son contenu nécessaire à la reprise, dans le stockage protégé à construire. Relire l'objet ; si la réponse initiale a été perdue, répéter la même commande avec la même clé. GET /me/activity fournit les références des engagements et opérations propres non résolus, sans nécessiter une nouvelle recherche ou un nouveau paiement. Les lectures ne donnent aucun ordre de débit, versement ou remboursement. L'écran affiche l'heure du dernier résultat fiable lorsqu'il ne peut pas rafraîchir.

## K04 - Idempotence et concurrence

**Idempotency-Key est un contrat Ouimoon**, requis pour les POST et PATCH des applications et de l'administration ci-dessous. La clé est opaque, liée côté serveur à l'acteur, à l'opération et à l'empreinte des entrées normalisées. Elle n'est ni une authentification ni un secret opérateur. Pour l'authentification initiale, le périmètre est la demande de vérification et son contexte contrôlé ; connaître la clé seule ne donne pas une session. La répétition autorisée ne crée pas deux sessions ou droits ; la délivrance sûre de la preuve de session après réponse perdue sera précisée à 05.03.

Même clé et mêmes entrées : retrouver le résultat enregistré ou l'opération en cours, sans répéter l'effet. La réponse rejouée conserve le sens du résultat initial et peut indiquer idempotentReplay=true ; il faut une lecture pour obtenir l'état actuel. Même clé avec contenu différent : 409 IDEMPOTENCY_KEY_REUSED. Une commande encore en traitement renvoie 202 et sa référence ; elle n'est pas exécutée une deuxième fois.

Le serveur retrouve une commande déjà reçue **avant** de refuser sa répétition pour une version ou une échéance désormais dépassée. Il contrôle toujours le titulaire et le droit de relecture. Une commande réellement nouvelle est soumise aux échéances présentes. Une clé neuve ne permet jamais de contourner les unicités métier : acceptation gagnante, encaissement attribué, bonus, essai, période et dette affectée.

Chaque reprise vérifie session, habilitation et périmètre **actuels**, puis refiltre la projection enregistrée selon ces droits. Si la relecture n'est plus autorisée, 403/404 selon K07 ; aucune ancienne clé ne restitue des champs de finance ou d'admission dont le droit a été retiré. L'effet historique reste conservé sans être réexécuté.

L'effet interne, l'enregistrement d'idempotence, l'audit et l'outbox sont inscrits dans la même transaction courte. Le garde véhicule précède trajets concernés et recherche dans l'ordre stable de 03.07. Capacité sur chaque segment, tous trajets du véhicule et VIP sont revérifiés ; une nouvelle version projette les engagements et retenues existants, ou est refusée. Un appel cartographique ou financier se fait hors transaction ; réessayer la transaction ne redéclenche pas l'appel externe.

PUT /driver/position porte un eventId unique et une date d'acquisition ; duplication ne crée pas une nouvelle mesure, mesure ancienne ne rajeunit pas la position. Les callbacks utilisent l'identifiant d'événement prestataire dans un périmètre fournisseur/compte marchand contrôlé, pas une clé fournie comme preuve par le téléphone.

**La conservation des clés reste à qualifier à 03.09 selon objet, délai de rapprochement et risques.** Aucune expiration arbitraire à 24 heures : une finance inconnue ou un remboursement non résolu ne doit pas redevenir exécutable par purge. Les unicités et références métier restent protégées même lorsqu'une politique de nettoyage est autorisée. La conservation des secrets et celle des preuves de commande sont distinctes.

## K05 - Catalogue des 42 contrats

Les routes sont toutes précédées de /api/v1. Les erreurs K07 s'appliquent partout ; chaque ligne ajoute les refus métier essentiels. Les familles de commandes à action fermée n'acceptent que les variantes décrites en K06, avec un schéma d'entrée propre à chacune.

### Compte et session - A01 à A07

| ID / méthode / route | Entrées | Droit et réponse | Refus ou reprise particulière |
|---|---|---|---|
| A01 POST /auth/phone-challenges | phoneNumber, purpose=login | Demandeur limité par contrôles anti-abus ; 202 : demande identifiée, destination masquée, expiration et état d'envoi | Format invalide ; canal indisponible/limité. Même clé retrouve la demande ; pas d'énumération des comptes ni OTP retourné. |
| A02 POST /auth/phone-challenges/{challengeId}/verifications | code, clientInstanceRef | Preuve de vérification valide dans contexte de la demande ; 200 : session et profil autorisés | Code incorrect, expiré, consommé hors reprise identifiée ; limites d'essais. Aucun code d'embarquement accepté ici. |
| A03 POST /auth/sessions/{sessionId}/revocations | - | Titulaire de cette session ; 204 après révocation serveur | La reprise de la révocation identifiée retrouve son résultat ; une autre session n'est pas accessible. |
| A04 GET /me | - | Session valide ; 200 Profile | Session expirée/révoquée ; changer de vue ne crée pas un rôle. |
| A05 PATCH /me | expectedVersion, displayName?, marketingChoice? | Titulaire ; 200 profil et choix daté | Champs non autorisés ; ni rôle administratif, ni statut chauffeur, ni contact de paiement modifié librement. Changement de téléphone sécurisé traité à la fonction correspondante. |
| A06 POST /me/privacy-requests | kind=access ou deletion, details? | Titulaire ; 201 demande privée identifiée | Répétition retrouve demande ; aucune suppression totale annoncée à réception. Conservation applicable à qualifier. |
| A07 GET /me/activity | cursor?, limit? | Titulaire ; 200 références et états propres : demandes, engagements, dossier, achats et opérations non résolues | Aucun objet d'autrui ; lecture pour reprise, sans nouvelle attribution ou ordre financier. |

### Devis, recherche et proposition - A08 à A13

| ID / méthode / route | Entrées | Droit et réponse | Refus ou reprise particulière |
|---|---|---|---|
| A08 POST /quotes | mode=shared/vip, passengerCount, origin, destination | Client ; 201 Quote calculé, validité cinq minutes | Quantité, territoire ou route non recevables ; grille non applicable. Aucun prix client accepté. |
| A09 POST /searches | quoteId | Payeur du devis ; 201 Search avec échéance de deux minutes | Devis expiré, recherche déjà engagée incompatible. Même commande retrouve recherche/réservation gagnante. |
| A10 GET /searches/{searchId} | - | Payeur ; 200 recherche et reservationId si gagnante | Aucun candidat annoncé réservé sans acceptation serveur ; données minimales. |
| A11 POST /searches/{searchId}/cancellations | expectedVersion, reasonCode | Payeur ; 200 recherche annulée si pas d'acceptation gagnante | Si aboutie, relire la réservation et demander A21 explicitement ; pas d'annulation ambiguë de l'engagement gagné. |
| A12 GET /driver/proposals | cursor?, limit? | Chauffeur ciblé ; 200 ses propositions et échéances | Accès/position/admission contrôlés ; lecture ne remet pas les délais à zéro. |
| A13 POST /proposals/{proposalId}/responses | expectedVersion, itineraryVersion, action=accept ou refuse | Chauffeur destinataire ; 201 Reservation + Retenue sur acceptation gagnante, 200 réponse refusée | Fin devis/recherche/réponse, version ou capacité changée, VIP occupé, accès inadmissible. Reprise ne prend ni deuxième chauffeur ni dernière place deux fois. |

### Trajet et position - A14 à A17

| ID / méthode / route | Entrées | Droit et réponse | Refus ou reprise particulière |
|---|---|---|---|
| A14 POST /trips | vehicleId, mode, origin, destination, availabilityWindow | Chauffeur titulaire du véhicule admis ; 201 trajet brouillon | Véhicule non approuvé ou incompatible ; capacité effective vient de l'approbation. Le brouillon ne crée aucun engagement. |
| A15 GET /trips/{tripId} | - | Chauffeur propriétaire ; 200 trajet, version et réservations utiles | Pas de dossiers/payements privés des clients ; engagements existants accessibles même si abonnement expiré. |
| A16 POST /trips/{tripId}/actions | expectedVersion, action, données propres à l'action K06 | Chauffeur propriétaire ; 200 trajet après publish/start/finish/cancel | Versions, admission, accès, engagements et sécurité ; terminer trajet ne termine pas chaque réservation. |
| A17 PUT /driver/position | eventId, acquiredAt, latitude, longitude, accuracyMeters | Chauffeur concerné dans contexte de service autorisé ; 200 mesure reçue et serverTime | Valeurs invalides, acquisition incohérente/ancienne ; localisation ne prouve ni embarquement ni service. Fraîcheur ≤60 s vérifiée pour proposition. |

### Réservation, paiement et assistance - A18 à A25

| ID / méthode / route | Entrées | Droit et réponse | Refus ou reprise particulière |
|---|---|---|---|
| A18 GET /reservations/{reservationId} | - | Payeur, chauffeur engagé ou agent habilité au dossier ; 200 projection Reservation adaptée | Documents/payments d'autrui non exposés ; code uniquement à son payeur. Une retenue expirée reste lisible selon droits. |
| A19 POST /reservations/{reservationId}/payments | expectedVersion, operator, payerContact | Payeur ; 201 paiement créé ou 202 instruction/tentative identifiée en cours | Retenue expirée, opérateur non qualifié, montant serveur. Nouveau débit seulement après échec terminal établi et retenue encore active ; inconnu n'autorise pas une nouvelle tentative. |
| A20 GET /payments/{paymentId} | - | Payeur de la réservation/achat, ou finance habilitée ; 200 Payment | Ne confirme pas une place ; confirmation tardive donne obligation de restitution et suivi distincts. |
| A21 POST /reservations/{reservationId}/cancellations | expectedVersion, reasonCode, details? | Payeur ou chauffeur engagé ; 200 réservation annulée et suivi financier existant | Avant embarquement seulement ; intégral si encaissé, pas de pénalité/bonus. Après embarquement : incident, sans prix conservé arbitraire. |
| A22 POST /reservations/{reservationId}/service-events | expectedVersion, action, données propres K06 | Chauffeur engagé, à l'arrêt ; 200 événement et état contrôlé | Paiement/identité/vehicle/code/pièces/échéance ; arrivée, embarquement et fin distincts. Exception motivée par assistance, pas par GPS seul. |
| A23 POST /incidents | objectType, objectId, affectedObjectVersion selon action, category, description, evidenceRefs? | Partie de cet objet ; 201 Incident | Objet hors droits, preuve privée d'un tiers non autorisée ; pas de promesse d'assistance permanente. Annulation de période programmée : réception recevable avant début bloque immédiatement son activation, voir K06. |
| A24 GET /incidents/{incidentId} | - | Déclarant/parties et agents dans leur périmètre ; 200 dossier et décisions autorisées | Filtrage des preuves et notes internes ; prix/état financier ne sont pas changés par lecture. |
| A25 POST /incidents/{incidentId}/messages | expectedVersion, kind=reply ou contest, text, evidenceRefs? | Partie autorisée au dossier ; 201 déclaration rattachée | Réponse perdue rejouable ; contestation rouvre l'examen, ne réembarque pas ni ne paie automatiquement. |

### Candidature, véhicule et fichiers - A26 à A31

| ID / méthode / route | Entrées | Droit et réponse | Refus ou reprise particulière |
|---|---|---|---|
| A26 POST /driver-applications | requestedCategory=taxi/private | Personne authentifiée ; 201 dossier brouillon | Dossier en cours déjà incompatible ; catégorie déclarée ne donne pas admission. |
| A27 GET /driver-applications/{applicationId} | - | Titulaire ou vérificateur habilité ; 200 Application | État d'examen, validités et accès séparés ; pas d'objet d'un autre candidat par ID connu. |
| A28 PATCH /driver-applications/{applicationId} | expectedVersion, vehicleFields?, documentRefs?, photoRefs? | Titulaire, brouillon/correction ou nouvelle version autorisée ; 200 version mise à jour | Huit champs, six vues liées ; aucun approved envoyé. Remplacement n'hérite pas automatiquement de l'examen ancien. |
| A29 POST /driver-applications/{applicationId}/submissions | expectedVersion | Titulaire ; 200 dossier soumis et références figées d'examen | Champs/pièces/vues nécessaires manquants ; exigences non qualifiées ; pas d'accès commercial par dépôt. |
| A30 POST /private-files | applicationId, vehicleId? selon usage, purpose, familyCode ou photoView, fichier | Titulaire du dossier ; 201 File privé reçu, contrôle distinct | Taille/type/contenu ou objet non autorisés ; originaux privés, pas d'URL publique. Reprise identifiée ne crée pas deux approbations. |
| A31 GET /private-files/{fileId}/content | - | Titulaire ou vérificateur au dossier dans portée nécessaire ; contenu contrôlé | Authentification et droit recontrôlés ; fichier rejeté/dangereux non servi. Ni URL Git ni téléchargement anonyme ; lecture tracée selon 03.09. |

### Accès et gains - A32 à A36

| ID / méthode / route | Entrées | Droit et réponse | Refus ou reprise particulière |
|---|---|---|---|
| A32 GET /driver/access | - | Titulaire chauffeur/candidat ; 200 accès effectif, périodes, historique et achats propres | Taxi sans abonnement ; particulier provisoire puis essai/payé selon règles ; pièce expirée non réparée par achat. |
| A33 POST /subscription-purchases | productId, qualifiedChannel, purchaseEvidence? selon canal | Particulier admis ; 201 achat identifié ou 202 vérification en cours | Produit serveur 3 000 XAF/30×24 h ; preuve canal vérifiée, pas de bonus/reconduction. Achat avant première prestation encore à décider ; voir K09, sans nouvelle interdiction métier. |
| A34 POST /me/referral-linkages | referralCode | Titulaire ; 201 rattachement facultatif ou 200 même rattachement retrouvé | Un niveau, auto-parrainage interdit, relation déjà établie incompatible ; correction exceptionnelle par assistance. |
| A35 GET /me/earnings | category=driver/referral, cursor?, limit? | Bénéficiaire ; 200 dettes, bonus et opérations propres, états/parts autorisés | Identités et parcours privés des filleuls non publiés ; chauffeur par réservation, seuil seulement referral. |
| A36 POST /me/referral-withdrawals | requestedAmountXaf, destinationRef | Parrain bénéficiaire ; 201 versement demandé/réservé ou 202 suivi externe | ≥1 000 XAF disponibles ; destination autorisée vérifiée, allocation atomique des dettes ; inconnu garde réservation des fonds, frais Ouimoon. |

### Administration et confirmations - A37 à A42

| ID / méthode / route | Entrées | Droit et réponse | Refus ou reprise particulière |
|---|---|---|---|
| A37 GET /admin/work-items | category=admission/assistance/finance, cursor?, limit? | Fonction correspondante et portée objet ; 200 tâches et références de détail utiles | Filtrage serveur ; pas d'export de base ni scope choisi librement par l'écran. |
| A38 POST /admin/driver-applications/{applicationId}/decisions | expectedVersion, action, reasonCode, details, documentDecisions?, photoDecisions? | Admission habilitée, version précise ; 201 décision append-only et résultat du dossier | approve/request_correction/refuse/suspend/review selon K06 ; conditions essentielles contrôlées, nouvelle pièce non automatiquement approuvée. |
| A39 POST /admin/incidents/{incidentId}/decisions | expectedVersion, decisionKind, reasonCode, facts, affectedObjectVersion | Assistance habilitée au dossier ; 201 décision motivée et suites identifiées | Absence/contact ≥5 min, service partiel par arrêts/itinéraire de référence, exception sécurisée ; décision n'est pas un remboursement confirmé. |
| A40 POST /admin/financial-orders | operation, sourceDecisionId ou références métier selon K06, expectedVersion | Finance habilitée et réauthentification applicable ; 201 ordre durable ou 202 opération en suivi | Encaissement/compensation/versement/remboursement séparés ; bounds/parts serveur, aucune écriture arbitraire ni double ordre externe. |
| A41 GET /admin/audit | objectType?, objectId?, cursor?, limit? | Fonction audit et périmètre habilité ; 200 actions nettoyées et références | Pas de secrets/contenu de pièces ; droit audit n'accorde pas finance ou admission. |
| A42 POST /provider-events/{providerCode} | Enveloppe fournisseur qualifiée et preuve d'authenticité | Adaptateur fournisseur/compte attendu ; 202 événement reçu pour traitement, 200 doublon identique retrouvé | 401 authentification invalide, 400 enveloppe illisible, 422 contenu incohérent vérifié, 409 même ID/contenu différent ; aucun rejet de callback ne signifie paiement échoué. |

## K06 - Commandes fermées et contrôles utiles

**Trajet A16 :** publish contrôle admission, pièces, accès, itinéraire, véhicule, capacité et engagements ; start contrôle prise en charge ; finish exige toutes prestations traitées ; cancel porte reasonCode et traite les engagements affectés avec assistance lorsque nécessaire. Une nouvelle version d'itinéraire doit conserver les points convenus et projeter toutes occupations actives. Un changement de véhicule engagé ne se fait pas par une simple modification de body. Les demandes de modification non couvertes ici seront complétées à leur fonction, sans bypass.

**Service A22 :** arrive porte le point convenu et les éléments de présence documentés ; le serveur fixe l'arrivée et début d'attente. board porte le code temporaire, quantité reconnue et concordance du véhicule ; le serveur exige paiement confirmé, réservation admissible et pièces essentielles valides. finish porte l'arrêt de descente établi et les éléments de fin recevables ; elle finit cette prestation, pas le trajet ni le versement. Les erreurs ne permettent pas un champ « forcer ». Absence, interruption et embarquement manuel passent par A23/A39 avec preuves, motif et fonction assistance ; leurs commandes concrètes seront précisées à 13/16, sans valider un embarquement hors ligne par le seul téléphone.

**Candidature A28–A30 :** vehicleFields contient marque, modèle, année, couleur, immatriculation, capacité totale déclarée, places passagers proposées et déclaration du droit d'utilisation ; l'autorisation réelle relève de l'examen. photoView appartient à PH01–PH06 : avant, arrière/plaque, gauche, droite, habitacle avant, habitacle arrière. familyCode vient des exigences réellement qualifiées, pas d'une liste légale inventée. Les fileId doivent appartenir au même dossier/véhicule et avoir passé les contrôles requis. Dépôt et téléchargement sont protégés avant données réelles ; tailles/types, analyse et durée de conservation seront arrêtés au point pertinent.

**Admission A38 :** approve, request_correction ou refuse examinent la version exacte et ses fichiers ; suspend/review sont réservés à la situation autorisée avec motif et traitement des engagements existants. Chaque examen de document/photo indique son ID, sa version, résultat et motif. Une simple reprise de l'ancien « approve » ne valide pas une pièce remplacée.

**Finance A40 :** variantes fermées refund, payout, reconcile ou access_adjustment. refund référence la décision et le paiement ; le serveur vérifie l'origine encaissée, les montants initiaux et le cumul confirmé + ordres non résolus. payout référence des dettes admissibles et une destination vérifiée ; un chauffeur est réglé par réservation rapprochée. reconcile demande la vérification d'une référence déjà connue auprès du prestataire, sans statut financier imposé par l'agent. access_adjustment référence la décision, période et durée/preuve vérifiées selon R06 ; ce n'est pas un ajout libre de jours. Chaque variante a ses champs propres, son autorisation et son contrôle de version ; les variantes/champs inconnus sont refusés. Aucun DELETE de journal, de dette ou d'encaissement.

**Annulation d'une période programmée :** A23, category=scheduled_access_cancellation, référence la période et sa version. Si la demande recevable est reçue avant son début selon l'heure serveur, la même transaction inscrit la demande et annulation_en_examen ; l'activation est bloquée sans attendre l'agent ou le prestataire. A39 puis A40 établissent la décision et la restitution intégrale ; annulée_remboursement_en_suivi n'est pas annulée_remboursée. L'accès antérieur reste inchangé. Une finance inconnue ne réactive pas la période et le retard de revue ne convertit pas la demande en refus pour achat déjà commencé.

**Bonus et accès :** A13 fige P0/C0/D0, tarif/paramètres et versions. Bclient0/Bchauffeur0/W0, bénéficiaires et éligibilité sont établis une seule fois à la fin payée selon R05 ; des parts affichées avant sont conditionnelles. T25 n'est pas une route client : le serveur combine paiement rapproché, fin de service établie et contrôles, même lorsque leurs événements arrivent dans l'ordre inverse. Au nominal terminé, il établit les parts initiales ; pour un service interrompu reconnu, il conserve l'état interrompue, exige décision humaine et remboursement confirmé, puis ouvre uniquement les parts retenues R09, sans crédit automatique intégral. Si ce service interrompu est la toute première prestation, le déclenchement essai/fenêtre reste ouvert comme expliqué en K10. Première fin chauffeur payée nominale : essai unique de 604 800 secondes ; première fin payée nominale dans tout rôle : fenêtre unique de douze mois calendaires. Un achat confirmé attribue une seule période de 2 592 000 secondes, après accès actif et périodes payées déjà programmées, ou depuis confirmation serveur lorsque applicable. A32 donne le provisoire après approbation avant première prestation ; l'inactivité n'utilise pas l'essai.

## K07 - Erreurs compréhensibles

Ces associations constituent les choix du contrat Ouimoon. La sémantique HTTP suit [RFC 9110](https://www.rfc-editor.org/rfc/rfc9110.html). Le corps d'erreur suit [RFC 9457](https://www.rfc-editor.org/rfc/rfc9457.html) : son champ status correspond au statut réellement envoyé. Un 202 indique réception pour traitement, sans promettre son succès.

| HTTP | code Ouimoon stable / cas | Réaction attendue |
|---|---|---|
| 400 | INVALID_REQUEST, UNSUPPORTED_FIELD, IDEMPOTENCY_KEY_REQUIRED | Corriger format/champs ; aucune mutation métier demandée par champ interdit. |
| 401 | AUTHENTICATION_REQUIRED, SESSION_INVALID, VERIFICATION_INVALID ; callback PROVIDER_AUTH_INVALID | Reconnexion/vérification selon contexte ; aucune donnée d'autrui. Réponses de connexion évitent d'indiquer l'existence d'un compte. |
| 403 | ACTION_NOT_ALLOWED, SCOPE_REQUIRED | Fonction/situation ne permet pas l'action ; pas d'attribution de droit par relecture. |
| 404 | RESOURCE_NOT_FOUND | Objet absent ou inaccessible lorsque cette réponse évite de divulguer son existence. |
| 409 | VERSION_CONFLICT, WINDOW_EXPIRED, CAPACITY_UNAVAILABLE, VEHICLE_EXCLUSIVE, STATE_CONFLICT, IDEMPOTENCY_KEY_REUSED, PAYMENT_UNRESOLVED | Relire l'objet ; ne pas relancer avec une clé neuve pour contourner l'effet. Expiration métier reste 409, pas 408 réseau. |
| 413 / 415 | FILE_TOO_LARGE / CONTENT_TYPE_UNSUPPORTED | Corriger fichier ; limites réellement qualifiées affichées, pas d'approbation après échec. |
| 422 | INVALID_QUANTITY, ROUTE_OUTSIDE_SERVICE, APPLICATION_INCOMPLETE, INSUFFICIENT_AVAILABLE_FUNDS, PROVIDER_CONTENT_MISMATCH | Syntaxe lisible mais données non recevables ; corriger ou assistance. Le callback incohérent est rejeté/quarantainé, pas transformé en paiement échoué. |
| 429 | RATE_LIMITED | Attendre selon indication serveur et limites ; pas de boucle SMS ou recherche. |
| 503 | SERVICE_UNAVAILABLE, CHANNEL_UNQUALIFIED, POLICY_NOT_READY | Disponibilité/qualification manquante ; relire toute opération déjà engagée avant reprise. Depuis le 15 décembre 2026, aussi `SERVICE_UNAVAILABLE` quand 150 personnes attendent déjà leur tour pour écrire, ou après 5 secondes d'attente : rien n'est enregistré, et la même demande se refait avec la même `Idempotency-Key`. Aucune nouvelle règle tarifaire ou de droit déduite. |

L'API ne renvoie pas 200 avec un corps déclarant un échec HTTP, ni 409 avec status=422. Les champs detail, fieldErrors éventuels et correlationRef ne révèlent pas secrets, contenu de pièces, données d'autrui ou traces internes. La description aide l'utilisateur ; code guide le logiciel et reste stable. Une erreur réseau ou 5xx ne prouve jamais qu'aucun effet n'a eu lieu.

Un callback est authentifié **avant** d'appliquer un encaissement, remboursement, versement ou achat. Fournisseur/compte, identifiant, référence, montant, devise et statut sont rapprochés. Doublon identique : même effet ; événement ancien : pas de rétrogradation. Rejet, incohérence ou enveloppe suspecte : audit/quarantaine protégée et état attendu inchangé. Le protocole exact de signature, contrôle de replay et accusé réseau est à qualifier par fournisseur : l'adaptateur pourra traduire l'accusé contractuel sans diminuer les contrôles internes. Aucun accès de session client à A42 et aucune clé privée dans les exemples.

## K08 - Exemples documentaires nettoyés

Les libellés EXEMPLE_* sont des emplacements de documentation, pas des identifiants acceptables sur un serveur. Aucun téléphone, token, OTP, code d'embarquement ou référence financière réelle, même fictivement ressemblante, n'est fourni. Aucun appel n'a été exécuté.

Commande d'acceptation par le chauffeur destinataire :

```http
POST /api/v1/proposals/EXEMPLE_PROPOSITION/responses
Content-Type: application/json
Idempotency-Key: EXEMPLE_CLE_DE_REPRISE
```

```json
{
  "expectedVersion": 7,
  "itineraryVersion": 3,
  "action": "accept"
}
```

Réponse documentaire 201, Location: /api/v1/reservations/EXEMPLE_RESERVATION :

```json
{
  "reservation": {
    "id": "EXEMPLE_RESERVATION",
    "version": 1,
    "state": "retenue",
    "mode": "shared",
    "passengerCount": 3,
    "totalXaf": 1800,
    "currency": "XAF",
    "holdExpiresAt": "2026-10-11T10:03:00Z"
  },
  "payment": null,
  "serverTime": "2026-10-11T10:00:00Z",
  "idempotentReplay": false
}
```

La répétition autorisée retrouve cette réservation ; son état actuel se lit avec A18. Les bonus ne sont pas acquis dans cette réponse. Une acceptation concurrente qui n'a jamais gagné renvoie, par exemple, HTTP 409 et Content-Type: application/problem+json :

```json
{
  "type": "about:blank",
  "title": "Conflict",
  "status": 409,
  "detail": "Les places demandées ne sont plus disponibles. Relis la recherche.",
  "code": "CAPACITY_UNAVAILABLE",
  "correlationRef": "EXEMPLE_REFERENCE_DIAGNOSTIC"
}
```

Cet exemple illustre le contrat ; il n'est ni une course démontrée ni une preuve de protection exécutée.

## K09 - Matrice de correspondance principale

Une ligne relie une famille de routes à ses écrans, objets et transitions ; elle ne prétend pas qu'une route unique exécute toutes ces transitions. Les échéances, notifications et confirmations internes n'ont pas besoin d'une commande arbitraire du client.

| Famille de contrats | Écrans concernés | Objets principaux | Transitions et contraintes |
|---|---|---|---|
| A01–A07 : compte, droits personnels et reprise | E01–E04, E25 | D01–D03, D36, D39–D41 | S07 sessions/idempotence ; droits objet et vie privée. Authentification administrative renforcée à compléter. |
| A08–A13 : devis, recherche et réponse | E05–E08, E16 | D10–D18, D19, D40, D42 | T05–T10 ; seule T07 valide une acceptation ; devis/recherche/réponse et retenue distincts. |
| A14–A17 : trajet et position | E15–E17 | D06, D10–D13, D17–D19, D41–D42 | T01–T04, contrôle capacité/exclusivité/version ; position datée selon S02. |
| A18–A22 : prestation et annulation | E08–E11, E17 | D17–D20, D21–D25, D36, D39–D41 | T10–T16, T20–T24/T26 ; confirmation financière authentifiée ; code/fin propre à réservation. |
| A23–A25/A39 : assistance et décisions | E04, E11–E12, E22, E24, E27 | D17, D20, D24, D33, D36, D41–D42 | T17–T19, T27, T30, T39 ; no-show, interruption, contestation et exception motivées. |
| A26–A31/A38 : dossier et fichiers | E18–E22, E26 | D04–D09, D02, D41 | T33–T34/T40 ; versions examinées, private files et validités. |
| A32–A33 : accès et achat | E23–E24 | D21–D25, D30–D33, D42 | T35–T39 ; essai et période uniques, accès effectif calculé. |
| A34–A36 : parrains, dettes et gains | E13–E14 | D26–D29, D34–D35, D40–D42 | T25/T30–T32 ; éligibilité fin payée, retrait réservé, versement chauffeur séparé. |
| A37/A40–A42 : administration et flux externes | E25–E29 | D02–D03, D05, D21–D29, D33, D36, D39–D42 | T21–T32, T35, T38–T40 selon objet ; preuve externe, journaux équilibrés et compensations. |

Les 29 fiches, 42 objets et 40 transitions sont des **sources vérifiées**, pas 42 fonctions construites. D37 Avis et D38 PartageSuivi n'ont pas de route dédiée dans ce minimum : leurs contrats seront complétés aux fonctions concernées, avec preuve de prestation ou accès temporaire révoqué. L'authentification administrative, les attributions de droits, l'arrêt des nouveaux engagements, les demandes de changement d'itinéraire, la diffusion des photos sélectionnées et le détail des traitements de confidentialité seront également complétés avant leur code ; les routes présentes ne donnent pas un accès indirect libre à ces actions. D39–D42 sont surtout internes et ne disposent pas d'une API publique de mutation.

## K10 - Limites et suite

Cette référence ne tranche pas la coordination d'un achat particulier **avant toute première prestation** avec le futur essai. A33/A32 doivent expliquer cette précision encore manquante ; aucune suppression, report ou prolongation d'essai n'est inventé. Le cas reste à arrêter avant activation de sa fonction : POLICY_NOT_READY décrit alors une configuration incomplète, pas une interdiction commerciale adoptée. De même, les combinaisons de remboursement/prolongation d'accès restent à préciser.

Le premier déclenchement essai et fenêtre de parrainage lorsqu'une **première prestation est interrompue** reste à qualifier avant 12.02/15.02. Ni essai ni fenêtre ne sont accordés ou supprimés automatiquement sur ce seul état. Les parts conservées R09 des bénéficiaires dont l'éligibilité est déjà établie restent traitables ; les cas où ce premier déclencheur conditionne un bonus nécessitent qualification humaine avant attribution. Cette limite ne modifie pas la répartition proportionnelle adoptée.

Pour le règlement d'une interruption reconnue, « remboursement confirmé » signifie confirmation des sommes effectivement dues. Si la décision motivée R09 établit qu'aucun remboursement n'est dû (0 F après arrondi), elle permet le règlement des parts conservées sans ordre externe fictif de 0 F. Les remboursements positifs réellement dus restent suivis jusqu'à confirmation.

Restent extérieurs : contrat Mobile Money et possibilités de redistribution/remboursement, frais/minimums/délais, canal Android autorisé, qualification transport/documents/assurances, SMS, cartes, disponibilité et obligations de conservation. Les preuves HTTP/JSON ou cette rédaction ne remplacent ni contrat, ni contrôle d'accès exécuté, ni test de concurrence et d'intégration.

**Coût observé : 0 F d'achat ou service facturable.** Lectures de sources et rédaction avec outils existants ; aucun SMS, géocodage, débit, hébergement ou abonnement activé. Les coûts futurs sont ceux à qualifier et provisionner, sans tarif logiciel supplémentaire inventé.

Depuis la racine du dépôt, ouvrir cette référence dans VS Code :

```powershell
code 'docs/specifications/ouimoon_contrats_api.md'
```

Ctrl+Maj+V affiche l'aperçu Markdown. Cette commande ouvre du texte ; elle ne démarre pas le serveur. Les contrôles réellement faits sont consignés dans 03.08_bilan.md (reference detaillee conservee hors du depot). Dans le lot autorisé, 03.09 précise les accès/conservation ; 03.10 devra être présenté avant réalisation, puis 04.01 préparera l'organisation documentaire du dépôt. La revue commune reste attendue à la fin du lot.

## K08 - Complément technique P01, réalisé au point 05.01

15 octobre 2026. Ce précontrôle est distinct des 42 contrats métier précédents ; A01/A02 ne sont pas installés par cette réalisation.

`POST /api/v1/identity/phone-format` reçoit un JSON UTF-8 avec une seule propriété chaîne `phoneNumber`, sans doublon, propriété supplémentaire, racine suivante ou valeur non chaîne. Le corps effectivement reçu est limité à 512 octets, même en transfert chunked. La chaîne est limitée à 40 caractères. La convention mobile camerounaise contrôlée est neuf chiffres ASCII commençant par 6, avec préfixe facultatif `+237` ou `00237` ; espaces ASCII/insécables/insécables fines, tirets ASCII et parenthèses sont retirés pour le contrôle. Les autres caractères et préfixes sont refusés. Il s’agit d’une convention syntaxique ; elle ne prouve ni attribution, opérateur, existence ni possession du numéro.

Réponse 200 exactement : `{"formatValid":true,"ownershipVerified":false,"country":"CM"}`. Le numéro normalisé reste en mémoire pour le contrôle et n’est ni renvoyé ni stocké. Aucun compte, challenge, session, accès base, SMS ou prestataire n’est appelé. Ce calcul sans état ni effet métier ne demande pas d’Idempotency-Key ; K04 continue de s’appliquer aux commandes métier qui créent un effet. Les erreurs génériques de 04.07 couvrent notamment 400, 413, 415 et 405 ; le contenu reçu n’est pas recopié. La référence est générée par le serveur, avec `no-store`.

Flutter aide d’abord à corriger la saisie, puis interroge le serveur avec la configuration locale autorisée de 04.05/04.06. La réponse exacte est contrôlée, limitée à 4 KiB, sans redirection ; délais de connexion/total de 3/8 secondes et fermeture à la fin de l’appel ou de l’écran. Le formulaire bloque le double clic pendant l’attente, signale les pannes sans ouvrir de session et explique la vérification par code encore nécessaire. L’écoute HTTP est limitée à la boucle locale ; aucun échange réel de production n’est autorisé par ce précontrôle.

Les sept tests serveur de format/contrôleur, les 14 tests Flutter de la suite courante, les 17 contrôles HTTP réels (dont deux en transfert chunked) et l’émulateur local sont consignés au bilan 05.01. Les tests de préparation et l’émulateur ne prouvent pas une réception de SMS. Le canal, les protections d’envoi et leurs coûts restent à qualifier en 02.11/05.02.

## K11 - Raccordement de connexion, sous-points 05.03.b–d

17 octobre 2026. Complément technique implémenté ; activation réelle et contrôle Android natif restent ouverts. Les preuves et limites figurent dans les bilans 05.03.b/c et 05.03.d ; ce paragraphe ne constitue pas un résultat de test. K11 évite toute confusion avec la matrice K09 déjà présente.

A01 précise le contexte : JSON avec exactement phoneNumber, purpose=login et clientInstanceRef, plus Idempotency-Key UUID canonique. La réponse 202 contient challengeId, submission, expiresAt et destinationHint (deux chiffres visibles seulement). ACCEPTED décrit une acceptation de demande par le transport, jamais une réception prouvée sur le téléphone.

A02 précise le téléphone lié : JSON avec exactement phoneNumber, code et clientInstanceRef, même défi dans l'URL et Idempotency-Key. Le téléphone normalisé est contrôlé contre le défi avant consommation ; la commande lie destination, contexte, défi et code. Une demande refusée avant validation peut être corrigée ; après enregistrement, mêmes entrées et clé pour la reprise, nouvelle clé pour un code modifié. Le serveur accepte les variantes de présentation qui normalisent vers la même destination.

La partie réalisée d'A02 délivre la session : sessionId, accountId, tokenType=Bearer, token, absoluteExpiresAt, idleExpiresAt. Le profil prévu dans le contrat complet est différé à 05.04 ; aucun rôle ni profil factice n'est renvoyé, A04 /me restait à réaliser à cette date ; sa réalisation du 18 octobre est décrite dans K12. Le secret doit aller dans le stockage protégé du mobile ; aucune valeur réelle dans les exemples ou le dossier.

Une reprise autorisée retrouve le même jeton/session, uniquement avant la plus courte des limites de reprise, preuve OTP, inactivité initiale et expiration absolue. Elle ne prolonge rien et revérifie le compte actif et la session non terminée. Le résultat temporaire est chiffré avec une clé dédiée injectée hors des sources. Expiration/déconnexion et entretien effacent le chiffré ; les marqueurs empêchent de recréer l'effet. Paramètres/gestion des clés et entretien restent à raccorder avant activation.

A03 utilise un corps vide, Authorization: Bearer, X-Waka-Client-Instance et Idempotency-Key. Le contrôle atomique relie jeton, contexte, session ciblée et clé persistante ; une autre cible ne peut être révoquée avec ce jeton. Une répétition exacte peut retrouver 204 même après la première déconnexion ; réutiliser la clé sur une autre cible donne 409. Une nouvelle clé sur une session déjà révoquée n'est pas présentée comme la reprise identifiée.

Les requêtes refusent doublons/champs inconnus et paramètres URL ; JSON UTF-8 limité à 1 024 octets réels pour A01/A02. Réponses et erreurs no-store. Codes utiles : 400,401,409 IDEMPOTENCY_KEY_REUSED,413,415,429,503. Une installation sans LoginService qualifié répond 503 aux commandes bien formées, sans transport SMS. L'environnement public HTTPS n'est pas activé par ces routes locales. Le parcours mobile indique les pannes et les reprises incertaines, sans annoncer une connexion ou une révocation serveur avant confirmation. Aucun test n'active un faux compte dans l'application.

Le fondateur autorise aussi le développement des intégrations nécessitant ensuite un service payant. Préférer une solution gratuite ou moins chère lorsque qualité/couverture/fiabilité conviennent ; une dépense concrète doit être présentée avant achat. Les accès et qualifications manquants bloquent l'activation réelle concernée, pas la préparation du code. Le SMS reste en attente jusqu'à demande explicite de reprise.

## K12 - Lecture du compte courant, sous-point 05.04.a

18 octobre 2026. A04 est précisé par `GET /api/v1/me`, sans corps ni paramètres d'URL, avec exactement un en-tête Authorization: Bearer et un X-Waka-Client-Instance. Aucun identifiant de compte fourni par le client ne permet de sélectionner une autre personne. Cette lecture authentifiée constitue une activité : elle renouvelle l'inactivité dans la limite de la vie absolue initiale.

Réponse 200 plate : accountId, sessionId, absoluteExpiresAt, idleExpiresAt, accountState=ACTIVE, roles=[CLIENT], serverTime. Les dates sont des instants UTC. Aucun téléphone, jeton, code ou empreinte privée. CLIENT est le droit de base d'un compte actif ; il ne représente ni une identité civile vérifiée ni une attribution D02 ou une admission chauffeur. A05 et les autres profils/droits restent à construire. Réponse et erreurs : no-store ; 401 pour preuve absente/invalide ou session refusée, 400 pour entrée ambiguë, 415 pour encodage interdit, 503 pour service absent ou validation indisponible. L'assemblage MeService reste désactivé par défaut.

La lecture et la révocation sont ordonnées par la garde serveur. Une prélecture indexée refuse un jeton inconnu sans prendre cette garde ; elle n'accorde jamais l'accès et ne remplace pas la limitation du trafic. Le contrôle complet du compte, du contexte et des échéances se fait sous verrou. Une ancienne session connue peut encore solliciter la garde : charge hostile, contention résiduelle et rétention restent à traiter avant exposition publique.

Le mobile contrôle l'appartenance de la réponse à la session envoyée et ne déduit aucun rôle du cache. Une session restaurée reste non confirmée jusqu'au retour valide ; une panne garde cet état. Un refus retire l'accès et déclenche l'effacement protégé local, dont l'échec reste visible. Une déconnexion en attente conserve la priorité. L'heure du téléphone ne remplace pas l'heure du serveur pour valider les échéances reçues. Les bilans datés indiquent les contrôles réellement exécutés, sans qualifier SMS, appareils physiques ou lancement public.

## K13 - Profil modifiable, sous-point 05.04.b

18 octobre 2026. Contrat précisé pour la réalisation en cours ; les résultats de vérification sont consignés séparément au bilan. A05 reste partiel : seul le nom d'affichage est traité ; marketingChoice est refusé jusqu'à 05.07, sans présumer un consentement ou un refus. Le nom reste facultatif et ne vérifie pas l'identité civile.

`GET /api/v1/me/profile` complète A04 sans modifier les sept champs de `/me`. Il reçoit uniquement les preuves Bearer et X-Waka-Client-Instance, sans corps ni paramètres. Réponse exacte à six champs : accountId, version, displayName, updatedAt, serverTime, idempotentReplay. Pour le profil initial non modifié : version 1, displayName et updatedAt null, idempotentReplay false ; la lecture ne crée aucune ligne de profil.

`PATCH /api/v1/me` reçoit exactement expectedVersion et displayName, avec les mêmes preuves et un Idempotency-Key UUID canonique. expectedVersion est un entier JSON positif au plus égal à 9 007 199 254 740 991. displayName null signifie effacer ; une chaîne est normalisée NFC, espaces de bord supprimés, bornée à 1–80 points de code et 320 octets UTF-8, sans contrôles, formats invisibles ou séquence Unicode malformée. Aucun changement de téléphone, rôle, paiement ou approbation n'est accepté. Corps UTF-8 limité à 2 048 octets réellement reçus, pas de doublons, champs supplémentaires, paramètres ni encodage de transport non pris en charge.

La validation de session, la vérification du titulaire, le contrôle de version, la mutation et son marqueur de reprise se font dans une même transaction sous la garde de session, avant libération de celle-ci. La première modification passe de version 1 à 2 ; les modifications suivantes incrémentent la version. Une commande fondée sur une version périmée donne 409 VERSION_CONFLICT et impose une relecture avant une nouvelle intention. Une révocation commise avant la commande interdit celle-ci.

L'identité de commande est liée au compte et à l'opération. Même clé et contenu normalisé : résultat original à six champs, avec idempotentReplay true ; serverTime est alors l'heure du résultat initial. Une relecture est nécessaire pour connaître le profil courant. Une clé réutilisée avec d'autres entrées donne 409 IDEMPOTENCY_KEY_REUSED. La réponse de reprise est chiffrée et temporaire, avec durée injectée explicitement ; après expiration, 410 REPLAY_EXPIRED signifie que le résultat enregistré ne peut plus être restitué, sans autoriser une nouvelle exécution de la commande. Le marqueur reste conservé. Ce délai technique ne définit aucune durée légale de conservation.

Le nom et les résultats enregistrés sont chiffrés avec une clé dédiée, et leur intégrité liée au compte et à la version ; aucune valeur claire dans les tables ou empreintes de commande non protégées. Rotation, conservation et qualification de la gestion des clés restent à compléter avant des données réelles. L'assemblage du service reste explicite et désactivé par défaut : requêtes valides sans service, 503. Réponses et erreurs no-store, sans secret ou nom dans les messages de diagnostic.

Flutter doit sauvegarder la commande dans son stockage protégé avant tout PATCH. Une réponse perdue conserve la même clé et les mêmes entrées. Déconnexion et session refusée retirent l'accès au profil ; aucune commande d'un ancien compte ne passe à un autre. Après succès/reprise, relire le profil avant une autre édition. Une erreur de stockage, un refus ou un conflit ne doit pas afficher une sauvegarde réussie.

### K14 - Candidature brouillon et véhicule déclaré (05.04.c.1)

Routes réalisées côté serveur, non assemblées par défaut (503 sans configuration qualifiée) : A26 `POST /api/v1/driver-applications` (corps exact `requestedCategory` = `taxi` ou `private`, Idempotency-Key, réponse 201), A27 `GET /api/v1/driver-applications/{applicationId}`, A28 `PATCH /api/v1/driver-applications/{applicationId}` limité à `expectedVersion` et à l'objet `vehicleFields`.

Précision technique : `GET /api/v1/me/driver-application` relit le dossier ouvert du titulaire sans connaître son identifiant (404 s'il n'existe pas). Un seul dossier ouvert par compte : 409 `APPLICATION_ALREADY_OPEN`.

Contenu de `vehicleFields` :
- exactement huit clés, chacune pouvant valoir `null` (inconnu en brouillon) : brand, model, year, color, registration, authorizedTotalCapacity, offeredPassengerSeats, usageRight (`holder` ou `authorized_use`) ;
- l'objet complet remplace le précédent ; un objet entièrement vide (les huit clés à `null`) ne peut pas effacer un véhicule déjà déclaré (voir 422 `VEHICLE_EMPTY`) ;
- les places proposées restent au plus min(5, capacité totale − 1), chauffeur compris dans le total ;
- les textes Unicode sont contrôlés comme le nom de profil (au plus 40 caractères) ;
- l'immatriculation est mise en majuscules (`A–Z 0–9 espace tiret`, de 2 à 16 caractères) ;
- l'année va de 1900 à l'année serveur + 1, la capacité totale de 2 à 99.

Ce sont des bornes de saisie, pas des règles légales.

Réponse à onze champs : applicationId, accountId, requestedCategory, state (`draft` seulement), version, vehicleFields, missingVehicleFields, createdAt, updatedAt, serverTime, idempotentReplay.

Comportement :
- le dossier d'un autre candidat répond 404 `RESOURCE_NOT_FOUND`, comme un identifiant inconnu ;
- les codes 409 `VERSION_CONFLICT` et `IDEMPOTENCY_KEY_REUSED`, et 410 `REPLAY_EXPIRED`, suivent le profil ;
- les champs véhicule et les résultats de reprise sont chiffrés avec des clés dédiées, liés au compte, au dossier et à la version ;
- 422 `VEHICLE_EMPTY` (simulation du 5 décembre 2026, E4) : le véhicule enregistré a au moins un champ déclaré et le nouvel objet n'en a aucun ; rien ne change, ni le véhicule ni la version. Un objet partiel (par exemple la couleur seule) reste accepté et remplace le précédent.
- 422 `REGISTRATION_CLEARED` (6 décembre 2026, suite de E4) : le véhicule enregistré a une immatriculation et le nouvel objet n'en a pas ; rien ne change, ni le véhicule ni la version. Les pièces du véhicule déjà déposées restent ainsi rattachées à une immatriculation (voir 409 `REGISTRATION_REQUIRED`, K18).

Refusés jusqu'à leur point : `documentRefs` et `photoRefs` (06.03), l'envoi A29, les décisions A38 et les habilitations D02 (05.05), et tout état ou approbation transmis par le client. Un brouillon ne donne ni admission, ni rôle chauffeur, ni accès commercial.
### K15 - Accès administrateur nominatif (05.05)

Routes réalisées côté serveur, non assemblées par défaut :

| Route | Corps | Réponse |
|---|---|---|
| `POST /api/v1/admin/second-factor/enrollments` | sans corps | 201 avec `secret` et `otpauthUri`, montrés une seule fois |
| `POST /api/v1/admin/second-factor/confirmations` | `{code}` | 204 |
| `POST /api/v1/admin/sessions` | `{code}` | 201 avec adminSessionToken, adminSessionId, functions, idleExpiresAt, absoluteExpiresAt, serverTime |
| `GET /api/v1/admin/me` | sans corps | 200 avec les fonctions actuelles |
| `POST /api/v1/admin/sessions/current/revocations` | sans corps | 204 |

Un code doit faire exactement six chiffres ; un code mal formé est refusé en 400 et ne compte pas comme un échec. La session administrative se présente dans l'en-tête `X-Waka-Admin-Session` (43 caractères base64url), en plus de la session client.

Codes d'erreur :
- 403 `ACTION_NOT_ALLOWED` : aucune habilitation active ;
- 409 `ENROLLMENT_REQUIRED` ou `ALREADY_ENROLLED` ;
- 401 `INVALID_SECOND_FACTOR` (code faux ou déjà utilisé) ou `INVALID_ADMIN_SESSION` ;
- 429 `RATE_LIMITED` après des échecs répétés.

**Exception explicite à l'Idempotency-Key :** l'ouverture de session administrative n'est pas rejouable. Un code TOTP ne sert qu'une fois, aucun jeton n'est conservé de façon récupérable, et une réponse perdue se résout avec un nouveau code ; la session orpheline expire par inactivité.

Aucune attribution d'habilitation par HTTP dans ce point. Le premier accès du fondateur est une opération de maintenance locale, unique et documentée (`identity/admin/README.md`). Les fonctions sont relues à chaque requête : un retrait d'habilitation prend effet immédiatement.
### K16 - Photos du véhicule et stockage privé (06.03/06.04)

Routes réalisées côté serveur, non assemblées par défaut :

| Route | Rôle |
|---|---|
| `POST /api/v1/driver-applications/{applicationId}/photos/{PH01..PH06}` | Corps brut `image/jpeg` ou `image/png` de 10 Mo au plus, avec Idempotency-Key ; réponse 201 (fileId, applicationId, view, state, width, height, byteSize, createdAt, idempotentReplay). |
| `GET /api/v1/driver-applications/{applicationId}/photos` | État des six vues, `missing` ou `received`. |
| `GET /api/v1/private-files/{fileId}/content` | A31, titulaire seulement. Réponse `image/jpeg` avec `no-store`, `nosniff` et une CSP fermée. |

Pour les photos, cette route remplace le multipart prévu par A30 : le corps est lu avec une limite stricte, et aucun analyseur générique n'est ouvert.

Contrôles appliqués :
- le format est reconnu par ses octets de signature, en accord avec le type annoncé ;
- les dimensions vont de 320 × 240 à 8 000 × 8 000 (40 mégapixels au plus) et sont contrôlées avant le décodage ;
- l'image est réencodée en JPEG sans métadonnées (le GPS est retiré), et seule cette version nettoyée est conservée ;
- le stockage est chiffré en AES-GCM avec une clé dédiée, sous un nom aléatoire, dans un dossier injecté hors de Git.

Refus :
- 400 `FILE_REJECTED` (fichier invalide), 415 (type non accepté), 413 (trop gros) ;
- 404 `RESOURCE_NOT_FOUND`, aussi bien pour un dossier ou un fichier d'un autre compte ;
- 409 `IDEMPOTENCY_KEY_REUSED` ou `NOT_EDITABLE`.

Un dépôt n'est jamais une approbation. Une nouvelle photo d'une vue remplace la précédente, qui reste dans l'historique comme `replaced`. Pas d'antivirus à ce stade : c'est une limite à lever avant les vraies données. Les justificatifs (familles de pièces à qualifier) ne passent pas par ces routes.
### K17 - Envoi du dossier et examen d'admission (06.08.a)

Routes réalisées côté serveur, non assemblées par défaut :

| Route | Rôle |
|---|---|
| A29 `POST /api/v1/driver-applications/{id}/submissions` | Corps exact `{expectedVersion}` avec Idempotency-Key. Exige les huit champs véhicule, les six photos courantes **et** des exigences de pièces déclarées qualifiées dans la configuration (par défaut : non). Réponses 409 `REQUIREMENTS_NOT_QUALIFIED`, `INCOMPLETE`, `NOT_EDITABLE` ou `VERSION_CONFLICT`. |
| `GET /api/v1/driver-applications/{id}/decisions` | Le candidat lit les décisions et motifs qui le concernent, sans le nom de l'agent. |
| A37 `GET /api/v1/admin/work-items?category=admission` | Seule catégorie existante ; les autres sont refusées en 400. |
| `GET /api/v1/admin/driver-applications/{id}` | Version envoyée, véhicule, photos courantes et historique des décisions. |
| A38 `POST /api/v1/admin/driver-applications/{id}/decisions` | `{expectedVersion, action, reasonCode, details?, photoDecisions?}`. |
| A31 côté agent : `GET /api/v1/admin/private-files/{fileId}/content` | Lecture d'une photo d'un dossier envoyé, tracée dans `audit_event`. |

Toutes les routes d'agent exigent la session client, la session administrative (`X-Waka-Admin-Session`) et la fonction ADMISSION, contrôlées **dans la même transaction** que l'effet.

Règles de décision :
- actions `request_correction` et `refuse` ; `approve` répond 409 `APPROVAL_NOT_AVAILABLE` tant que les pièces ne sont pas qualifiées ;
- `reasonCode` respecte `[A-Z][A-Z0-9_]{2,47}` ; `details` fait au plus 500 caractères et est chiffré ;
- `photoDecisions` est lié à l'identifiant exact de chaque photo courante ;
- une décision ne s'ajoute qu'une fois par version examinée ;
- 403 `CONFLICT_OF_INTEREST` si l'agent examine son propre dossier (sauf le super administrateur depuis le 16 décembre 2026, voir K57).

États : `draft` → `submitted` → `correction_requested` (modifiable, renvoi possible) ou `refused` (fermé, nouveau dossier possible). La réponse du dossier garde ses onze champs ; seule la liste des états grandit.
### K18 - Pièces justificatives et approbation (catalogue v1)

Le catalogue des pièces est décrit dans `ouimoon_pieces_chauffeur.md`. Chaque exigence est `established` (établie) ou `to_confirm` (à confirmer). Routes réalisées côté serveur, non assemblées par défaut :

| Route | Rôle |
|---|---|
| `GET /api/v1/driver-applications/{id}/requirements` | Pièces applicables à la catégorie et au droit d'utilisation déclarés, seulement celles-là. Champs : code, document, explanation, status, requiredForSubmission, documentId, reviewState (`received`/`accepted`/`to_correct`), validUntil, expired, satisfied. Une exigence `to_confirm` n'est jamais `satisfied`. |
| `POST /api/v1/driver-applications/{id}/documents/{code}` | Image brute JPEG ou PNG de la pièce, avec Idempotency-Key et en-tête facultatif `X-Waka-Valid-Until: yyyy-MM-dd`. Contrôlée et nettoyée comme les photos, puis chiffrée. Le PDF n'est pas accepté à ce stade. |
| `GET /api/v1/driver-documents/{documentId}/content` | Lecture par le titulaire. |
| `GET /api/v1/admin/driver-documents/{documentId}/content` | Lecture par un agent ADMISSION, uniquement pour un candidat ayant déjà envoyé un dossier ; tracée dans le journal d'audit. |

Refus au dépôt :
- 409 `DOCUMENT_NOT_APPLICABLE` : pièce étrangère à la situation (titre de taxi pour une voiture personnelle, autorisation d'utilisation pour le titulaire de la carte grise…) ;
- 409 `REGISTRATION_REQUIRED` : pièce du véhicule déposée avant l'immatriculation ;
- 400 `DOCUMENT_EXPIRED` : date de validité déjà dépassée.

Réutilisation :
- les pièces de la **personne** (identité, permis) servent d'un dossier à l'autre ;
- les pièces du **véhicule** servent tant que l'immatriculation est la même (clé opaque) ;
- une pièce acceptée et encore valide reste acceptée au renouvellement ;
- une pièce expirée redevient à fournir.

Envoi A29 : il exige, en plus des champs et des photos, une pièce présente, valide et non « à corriger » pour chaque exigence **établie**. Les pièces des exigences **à confirmer** sont facultatives.

Décision A38 : elle accepte `documentDecisions: [{documentId, result, reasonCode?, endDate?}]`. Le type de pièce est fixé par le serveur ; l'agent ne peut pas l'envoyer. `endDate` est obligatoire pour une identité ou un permis jugé `acceptable`, et refusé partout ailleurs (K59).
- `request_correction` ne fait corriger que les pièces marquées `to_correct` ; les autres restent acceptées.
- `approve` est refusé en 409 `APPROVAL_NOT_AVAILABLE` tant qu'une exigence applicable est **à confirmer**.
- `approve` est refusé en 409 `INCOMPLETE` si une pièce n'est pas acceptée et valide, si les six photos ne sont pas jugées acceptables dans la décision, ou s'il manque un champ du véhicule.
- La version du catalogue est enregistrée avec chaque décision.

Avec le catalogue v1, chaque parcours compte au moins une exigence à confirmer : aucune approbation n'est donc possible avant la décision datée du fondateur.
### K19 - Habilitations et journal d'audit (06.09)

K15 réservait l'attribution des habilitations à la maintenance locale. L'attribution initiale du fondateur y reste : elle n'est possible qu'une fois, tant qu'aucune habilitation n'existe. Toutes les suivantes passent par HTTP, entre agents déjà habilités. Ces routes sont réalisées côté serveur et ne sont pas assemblées par défaut (503).

| Route | Fonction exigée | Rôle |
|---|---|---|
| `GET /api/v1/admin/grants` | HABILITATIONS, ou le suppléant dans ses limites (K105) | Toutes les habilitations actives, puis les dernières retirées (200 lignes en tout, davantage seulement si les actives sont plus nombreuses). |
| `POST /api/v1/admin/grants` | HABILITATIONS, ou le suppléant dans ses limites (K105) | Corps `{accountId, function, reasonCode}`. Répond 201 pour une nouvelle habilitation. Si une habilitation identique est déjà active, la même est rendue en 200 : une commande répétée n'a qu'un seul effet. |
| `POST /api/v1/admin/grants/{grantId}/revocations` | HABILITATIONS, ou le suppléant dans ses limites (K105) | Corps `{reasonCode}`. Retrait daté et motivé. Une habilitation déjà retirée est rendue telle quelle, avec son premier motif. |
| `GET /api/v1/admin/audit` | AUDIT | A41. Paramètres facultatifs `objectType`, `objectId`, `cursor` (identifiant de la dernière entrée déjà lue) et `limit` (1 à 100, 50 par défaut). Entrées de la plus récente à la plus ancienne. |

Règles :
- `reasonCode` est un code en majuscules (`[A-Z][A-Z0-9_]{2,47}`), jamais un texte libre.
- Personne ne s'attribue ni ne se retire une habilitation : refus 403 `SELF_GRANT_FORBIDDEN`. Un agent ne peut donc pas élever ses propres droits.
- HABILITATIONS fait le **super administrateur** : il donne et retire tous les autres accès (le suppléant aussi depuis K105, dans ses limites et sans jamais toucher au super administrateur). Elle ne s'attribue jamais par l'administration (403 `SUPER_ADMIN_ONLY`, décision du fondateur du 3 décembre 2026) ; elle vient seulement de l'attribution initiale du fondateur, en maintenance locale. Un agent simple ou une session volée ne peut donc pas créer un second super administrateur.
- Le compte cible doit exister et être actif, sinon 404 `RESOURCE_NOT_FOUND`. La même réponse vaut pour une habilitation inconnue.
- Le dernier titulaire actif de HABILITATIONS ne peut pas perdre cette fonction : 409 `LAST_HABILITATIONS_HOLDER`. Cette garde est défensive : l'interdiction de se retirer sa propre habilitation l'empêche déjà en pratique.
- L'effet est immédiat : à l'appel suivant, `withAdmin` relit les habilitations dans la même transaction que l'opération.
- Chaque attribution (`ADMIN_GRANT`) et chaque retrait (`ADMIN_REVOKE`) sont inscrits dans `audit_event`, avec l'agent, la session d'administration et le motif.
- Le journal ne renvoie que des références opaques et des codes : jamais le contenu d'une pièce, un nom, un téléphone ou un secret.
- La fonction AUDIT n'accorde ni l'admission ni la finance, et inversement.
- Paramètres inconnus, répétés ou encodés : 400, sans appel au service.

### K20 - Devis A08 (préparé, non assemblé)

`POST /api/v1/quotes`, réservé au client connecté, exige `Idempotency-Key`. Corps exact : `{mode, passengerCount, origin:{latitude, longitude}, destination:{latitude, longitude}}`.

- `mode` vaut `shared` ou `vip`.
- `passengerCount` va de 1 à 3 en partagé et de 1 à 4 en VIP depuis le 30 décembre 2026 (K107) ; 1 à 4 dans les deux modes depuis le 25 décembre (K93), 1 à 5 avant. En partagé, c'est le nombre de places payées. En VIP, ce sont les occupants : ils ne changent jamais le prix, écrit dans la tranche depuis `launch-v3` (15 décembre 2026), égal à 25/2 fois une place jusqu'à `launch-v2`. Le prix VIP peut donc être inférieur au total partagé : à partir de trois places dans la plupart des tranches.
- Les coordonnées sont des nombres décimaux simples, avec six décimales au plus. Une notation exponentielle, une chaîne de caractères, une valeur hors bornes ou deux points identiques sont refusées (400).
- **Aucun prix, aucune distance, aucune version de grille ni aucune tranche n'est accepté du client** : un champ en plus est refusé (400).

Calcul côté serveur, dans cet ordre :
1. Vérification que les deux points sont dans le territoire servi.
2. Distance routière de référence fournie par le fournisseur d'itinéraire du serveur, demandée hors de la transaction de session.
3. Arrondi au mètre, moitié vers le haut (R04).
4. Prix tiré de la version de grille **configurée explicitement** (aucune version « active » implicite).
5. Arrondi au franc seulement à la fin.

Réponse 201 : `quoteId, mode, passengerCount, distanceMetres, fareVersion, bandCode, placePriceXaf, totalXaf, currency, createdAt, expiresAt (+300 s), idempotentReplay, route`. Les points ne sont jamais renvoyés ; ils sont stockés chiffrés. `route` est le trajet routier du client (polyligne encodé, forme simplifiée, tracé en bleu), obtenu dans le même appel Google que la distance, sans coût en plus. Il sert seulement à l'affichage et n'est gardé qu'en mémoire : il peut valoir `null` (fournisseur sans tracé, tracé illisible, ou réponse rejouée après un redémarrage). Le même trajet (mêmes points exacts) redemandé dans les 5 minutes, dans l'autre formule ou avec un autre nombre de personnes, réutilise la route déjà mesurée : afficher Partagé et VIP côte à côte coûte un seul appel Google.

Même clé, même demande : le même devis est rendu en 200, même s'il a expiré. Son prix et son échéance ne changent pas, et le fournisseur n'est pas rappelé. Même clé avec une autre demande : 409 `IDEMPOTENCY_KEY_REUSED`.

Refus :
- 422 `OUTSIDE_SERVICE_AREA` : départ ou arrivée hors du Cameroun (frontière à 1,2 km près, R11 depuis le 11 décembre 2026) et hors du Nord de la France (K67, depuis le 18 décembre 2026), ou l'un au Cameroun et l'autre en France ; sans appel au fournisseur ;
- 422 `NO_ROUTE` : aucun itinéraire entre les deux points ;
- 422 `DISTANCE_OUT_OF_RANGE` : plus de 60 000 m de route après arrondi, dans une ville comme d'une ville à l'autre (21 décembre 2026, fondateur : « la navigation d'une ville à l'autre doit rester possible tant qu'elle est sous la barre des 60km » ; la course reste dans une seule région). Avant : plus de 30 000 m après arrondi entre deux villes, ou plus de 60 000 m dans une même ville (19 décembre 2026, fondateur : « tant qu'on reste dans la ville le transport d'un point à un autre reste possible même si ça dépasse la limite de distance fixée », puis « La grille continue » et « Départ et arrivée dans le rayon » : la grille `launch-v5` reprend `launch-v4` jusqu'à 30 000 m inclus, puis +60 F la place et +150 F le VIP tous les 1 100 m jusqu'à 60 000 m ; au-delà de 30 000 m, le départ et l'arrivée doivent être dans le rayon d'une même ville, celui des villes du Cameroun connues du serveur ou celui des cercles du Nord ; du 6 au 19 décembre, 30 000 m partout avec `launch-v2` à `launch-v4` ; avant le 6 décembre, 17 900 m avec `launch-v1`) ;
- 429 `TOO_MANY_REQUESTS` : plus de 10 nouveaux trajets mesurés en 10 minutes, ou 30 en 24 heures, par compte ; un trajet déjà mesuré depuis moins de 5 minutes ne compte pas ;
- 503 `ROUTE_UNAVAILABLE` : fournisseur sans réponse fiable ;
- 503 : service non assemblé.

L'aperçu des prix sans compte (`POST /api/v1/public/quote-previews`, 4 décembre 2026) répond les mêmes 422. Depuis le 6 décembre 2026, un trajet au-delà de la grille répond `DISTANCE_OUT_OF_RANGE` et non plus `NO_ROUTE` : l'application peut dire que le trajet est trop long, au lieu de dire qu'aucune route n'existe. Le nombre d'aperçus sans compte dépend de la carte des passagers (K75).

**Non assemblé** tant que trois points restent ouverts : le fournisseur d'itinéraire (API cartographique externe, reportée à la fin par le fondateur), le territoire servi (R10) et la version de grille mise en vente (aucune date de vente adoptée). Le devis ne réserve rien. A09 et la suite restent à faire.

### K21 - Demandes sur ses données (A06) et activité du compte (A07)

Ces routes sont réalisées côté serveur et ne sont pas assemblées par défaut (503).

**`POST /api/v1/me/privacy-requests`** exige `Idempotency-Key`. Corps : `{kind, details?}`.
- `kind` vaut `access` ou `deletion`.
- `details` est un texte facultatif de 1 à 500 caractères (sauts de ligne admis, aucun caractère de contrôle caché). Il est stocké chiffré et n'est jamais renvoyé.
- Réponse 201 : `{requestId, kind, state:"received", receivedAt, created:true}`.

Une seule demande ouverte par type et par compte :
- même clé et même demande : la même réponse, en 200 ;
- même clé avec une autre demande : 409 `IDEMPOTENCY_KEY_REUSED` ;
- nouvelle demande d'un type déjà ouvert : la demande ouverte est rendue en 200, avec `created:false`. Le nouveau texte n'est pas conservé.

**Recevoir une demande de suppression ne supprime rien, ne ferme pas le compte et n'annonce aucune suppression totale.** Le traitement suit la procédure A05 de `ouimoon_acces_et_conservation.md`. Les durées de conservation, les exceptions et la fonction habilitée qui traitera les demandes restent à qualifier.

**`GET /api/v1/me/activity`**, paramètres facultatifs `cursor` et `limit` (1 à 50, 20 par défaut).
- Réponse : `{items:[{objectType, objectId, state, at}], nextCursor}`, les éléments les plus récents d'abord.
- Contenu : le dossier chauffeur, les demandes sur ses données et les devis (`valid`/`expired`) du seul titulaire. Réservations, paiements et achats s'ajouteront avec leurs points.
- La lecture ne modifie rien. Un paramètre inconnu ou répété est refusé (400).

### K22 - Code et rattachement de parrainage (A34)

Ces routes appliquent R05. Elles sont réalisées côté serveur et ne sont pas assemblées par défaut (503).

- **`GET /api/v1/me/referral`** renvoie `{referralCode, referrerAttached, attachedAt, bonusesXaf, bonusCount, pendingXaf, nextPayoutAt, validationHours}`.
  - Le code est attribué à la première lecture, puis ne change plus.
  - Il compte 8 caractères, sans 0, O, 1 ni I, pour pouvoir être dicté ou recopié sans erreur.
  - Il ne révèle aucune identité.
  - `bonusesXaf` est le total des bonus de parrainage reçus, `bonusCount` le nombre de courses qui en ont versé un. Seuls les bonus versés comptent : un bonus encore retenu non (décision M4 ci-dessous). Revue 7 (L6, 6 décembre 2026) : après un remboursement total, `bonusesXaf` retire seulement ce qui a été repris sur les gains du parrain ; un bonus repris en partie (ses gains ne le couvraient plus) reste compté dans `bonusCount` avec ce qu'il en garde, un bonus repris en entier n'est plus compté. Exemple : un bonus de 100 F dont 30 F sont repris compte pour 70 F et une course.
  - `pendingXaf` (entier, 0 ou plus ; 6 décembre 2026, M4) : le total des bonus encore retenus des courses terminées avant le minuit de Douala d'aujourd'hui. Une course d'aujourd'hui n'y entre qu'au minuit suivant, pour que le parrain ne reconnaisse jamais une course à son heure. De 0 h à 4 h, il contient tous les bonus de la veille ; après le versement de 4 h, seulement ceux qu'une contestation retient encore. Un total seulement, jamais une ligne par course.
  - `nextPayoutAt` (instant ISO en UTC, finissant par `Z`, jamais `null`) : le prochain 4 h de Douala (03:00 UTC), heure du prochain versement (« Tout le jour versé à 4 h », revue 7, M2) ; de 0 h à 4 h, celui du jour même.
  - `validationHours` (entier de 1 à 4) : le délai de contestation du paiement en vigueur pour les courses qui se terminent maintenant (K49). Une course peut verser les deux parts au même parrain s'il a parrainé le client et le chauffeur : elle compte une fois. Rien d'autre sur les filleuls : ni nom, ni trajet, ni date de course.
- **`POST /api/v1/me/referral-linkages`**, corps `{referralCode}`. Le premier rattachement répond 201. Le même code renvoyé répond 200 avec le même rattachement (idempotence naturelle, sans clé).

Refus :
- 422 `SELF_REFERRAL` : c'est son propre code ;
- 422 `CODE_NOT_RECOGNIZED` : code inconnu, ou titulaire du code désactivé. La réponse est la même dans les deux cas, pour ne pas confirmer l'existence d'un code à un inconnu ;
- 409 `REFERRER_ALREADY_SET` : un autre parrain est déjà rattaché. Il n'y a pas de réattribution libre : une correction passe par l'assistance, avec justification et journal.

Un seul niveau : le parrain est gardé tel quel, sans chaîne. Le rattachement ne crée aucun bonus ; les bonus naissent à la fin d'une course en ville payée (R03, R05).

**Bonus à la fin d'une course en ville payée** (depuis le 5 décembre 2026) :
- **Montants** : le moteur de prix R03 les calcule avec les vrais droits : Bclient = 10 × r pour le parrain du client, Bchauffeur = 5 × r pour celui du chauffeur, ou 5 × r et 2 × r en partagé depuis `launch-v4` (r = nombre de places en partagé ; en VIP, 2 depuis `launch-v3`, 10 pour une course faite sur une grille précédente). Ouimoon garde W = C − Bclient − Bchauffeur. Exemple VIP à 3 938 F (`launch-v2`) : chauffeur 3 425 F, bonus 100 F et 50 F, Ouimoon 363 F. Jusqu'au 6 décembre 2026, ils étaient versés dans le même journal que la part du chauffeur ; depuis la décision M4 ci-dessous, ils sont retenus à la fin de la course et versés le lendemain à 4 h.
- **Commission inchangée** : la commission C reste celle de la course, avec ou sans bonus, et avec une offre de lancement (le compte de promotion complète le paiement jusqu'au prix plein). Si le moteur ne retrouve pas le prix, la commission et la part enregistrés à l'acceptation, la fin de course est refusée (503) et rien ne bouge.
- **Parrain admissible pour un filleul X** : X a un parrain rattaché ; le compte du parrain est actif (en cours de suppression, supprimé ou désactivé, il ne reçoit rien) ; le parrain n'est ni le client ni le chauffeur de cette course ; la course se termine strictement avant la fin de la fenêtre de X.
- **Fenêtre de X** : elle commence à sa première prestation terminée et payée, dans n'importe quel rôle : une course en ville terminée (client ou chauffeur) ou un voyage embarqué (client ou chauffeur du voyage). La course qui se termine peut être cette première prestation. Elle dure 12 mois calendaires sur le calendrier de Douala ; un jour absent du mois d'arrivée devient le dernier jour valable (29 février 2028, puis 28 février 2029). Une course terminée exactement à l'échéance ne donne rien.
- **Sans bonus** : un voyage, une course annulée, une absence du client, un paiement échoué, et (6 décembre 2026, R05) une course entièrement gratuite pour le client, c'est-à-dire dont le prix moins l'offre de lancement vaut 0 ou moins. En pratique, une offre laisse toujours au moins 100 F à payer (`MIN_TO_PAY_XAF` et la contrainte de la base `discount_xaf < price_xaf`) : même une offre affichée à 100 % verse donc les bonus ; cette règle protège seulement contre un changement futur des offres. Une part sans parrain admissible reste à Ouimoon. Terminer deux fois ne verse rien de plus. Les deux montants sont gardés sur la course (`client_referrer_bonus_xaf`, `driver_referrer_bonus_xaf`, migration V50) : ce qui était dû à la fin de la course, jamais changé ensuite. Depuis M4 (migration V56), ce qu'il est devenu (retenu, versé, annulé, repris) est dans la table `referral_bonus`, une ligne par course et par parrain (les deux parts ensemble s'il a parrainé le client et le chauffeur).
- **Remboursement total** (décision du fondateur du 6 décembre 2026, « Reprendre si tout remboursé », complétée par M4) : quand la finance accorde un remboursement (K47) et qu'après lui tout ce que le client a payé pour la course lui est rendu, dans la même transaction :
  - un bonus encore **retenu** est annulé (`CANCELLED`, motif `FULL_REFUND`) : rien n'est écrit au grand livre, il ne sera jamais versé ;
  - un bonus déjà **versé** (filet de sécurité : après le versement, seule une nouvelle décision de l'assistance peut mener à un remboursement total, sur une décision contestée ou une contestation décidée de nouveau ; une décision déjà prise peut toujours être reprise, et tout remboursement passe ensuite par la finance) est repris, de ses gains vers le revenu d'Ouimoon d'où il venait, **mais jamais au-delà de ce que ses gains contiennent alors** : ses gains ne passent jamais sous zéro à cause d'une reprise. Ce qui ne peut pas être repris est une perte d'Ouimoon, gardée sur le bonus (`taken_back_xaf`, `unrecovered_xaf`) et inscrite au journal d'audit (`REFERRAL_TAKE_BACK_SHORT`, motif `UNRECOVERED_<n>_XAF`, résultat `LOSS`, auteur l'agent FINANCE) ; le parrain ne doit rien. Un seul journal par course (`referral-reversal:ride:<id>`), donc jamais deux fois, même si le total est atteint en deux remboursements.

  Un remboursement partiel ne change rien. Pour savoir ce qu'un parrain garde, un lecteur (statistique, export, écran) lit `referral_bonus` (état `PAID`, montant moins `taken_back_xaf`), plus les colonnes V50. Revue 7 (L1) : la reprise lit les gains du parrain tels qu'ils sont au moment même (lecture verrouillée), jamais une image plus ancienne prise par sa transaction. Les voyages ne versent pas de bonus (R12) : il n'y a rien à annuler ni à reprendre sur une place. Pas de rattrapage pour les courses remboursées avant cette décision.

**Bonus retenus, puis versés le lendemain à 4 h** (décisions du fondateur du 6 décembre 2026, M4 : « sans signalement sur une course, le solde de parrainage est validé après 4 h », « ses paiements en attente sont visibles tous ensemble à partir de 00 h » ; puis, après la revue 7 (M2), « Tout le jour versé à 4 h », qui remplace « Versé le mardi à 0 h ») :
- **À la fin de la course**, chaque bonus dû est **retenu** (`HELD`), avec la fin de la course et son délai de contestation (`dispute_until`, K47), recopiés et jamais changés. Rien n'est écrit pour le parrain : toute la commission va au revenu d'Ouimoon.
- **Versement de 4 h B** (4 h de Douala, 03:00 UTC ; c'est le délai de contestation le plus long, K49, après minuit). À B, la tâche verse ensemble tous les bonus retenus des courses terminées avant le minuit qui ouvre le jour de B, quand : le délai de contestation de la course est passé (`dispute_until` ≤ B, toujours vrai pour ces courses) ; aucune contestation de paiement de la course n'est ouverte ni contestée ; aucune n'a reçu de décision ni de message de remboursement après B (une décision après 4 h attend le 4 h suivant) ; aucun remboursement de la course n'attend la finance ; elle n'a pas été remboursée en entier (le bonus serait annulé). `pendingXaf` ne change pas ; le jour inscrit dans l'historique reste celui du versement.
- **Exemples** : une course finie lundi à 10:00 et une autre lundi à 23:30 sont en attente ensemble dès mardi 00:00 et versées ensemble mardi à 04:00, bien que la première soit hors délai depuis 14:00 : ni le total en attente ni le versement ne disent l'heure d'une course. Une contestation ouverte mardi à 04:00 et décidée sans remboursement mardi à 10:00 est versée mercredi à 04:00.
- **Rattrapage** : une tâche passe au démarrage puis chaque minute et verse ce qui est dû au dernier 4 h passé ; un 4 h manqué (serveur arrêté) est rattrapé au passage suivant, dans la journée du passage.
- **Une fois** : chaque bonus est versé dans sa propre transaction, sous le verrou de son parrain et le sien, dans **son propre journal** `referral-bonus:<id du bonus>` (du revenu d'Ouimoon vers les gains du parrain). Deux serveurs, une reprise ou un redémarrage ne le versent jamais deux fois. Choix de l'équipe : un journal par bonus plutôt que par course, puisque les deux bonus d'une course peuvent être versés des jours différents (le compte d'un des parrains n'étant pas actif, par exemple).
- **Écritures en cours sur la course** (revue 7, M1 et L2, 6 décembre 2026) : la tâche lit les données validées (READ COMMITTED) et prend, sans attendre, un verrou partagé sur la course puis sur ses contestations de paiement. Un signalement, une décision ou un remboursement en cours d'écriture sur la course fait attendre le bonus au passage suivant (une minute plus tard), sans compter comme un échec ; et aucun ne peut commencer sur la course avant la fin du versement. Un signalement relit l'heure une fois la course verrouillée : s'il a attendu le versement, il trouve son délai passé (422 `DISPUTE_WINDOW_CLOSED`).
- **Parrain dont le compte n'est pas actif au moment du versement** (choix de l'équipe, 6 décembre 2026) : en cours de suppression ou désactivé, son bonus reste retenu et sera versé au premier passage après le retour de son compte à l'état actif ; une fois le compte effacé, le bonus est annulé (motif `REFERRER_GONE`) et reste à Ouimoon, comme une part sans parrain admissible.
- **Courses terminées avant V56** : leurs bonus déjà versés à la fin de la course sont inscrits comme versés (`PAID`, jour du versement d'alors), et ceux déjà repris le restent ; leur délai de contestation reste de 48 heures après la fin.

**À décider avant activation :**
1. Jusqu'à quand un compte peut-il rattacher un parrain ? Par exemple, seulement avant sa première réservation payée et terminée. R05 ne fixe pas ce délai, et aucun délai n'est appliqué tant que la décision n'est pas prise ; aucune réservation n'existe encore.
2. Deux comptes peuvent-ils se parrainer mutuellement ? Ce n'est pas un auto-parrainage, et ce n'est pas interdit en l'état.
3. Faut-il limiter le nombre d'essais de codes par compte ? Il y a environ 850 milliards de codes possibles, mais aucune limite n'est encore appliquée.

### K23 - Accès effectif du chauffeur (A32, lecture seule)

`GET /api/v1/driver/access` renvoie `{access, basis, applicationId, category, admissionState, reasons, documentsToRenew, trial, serverTime}` pour le seul titulaire. Comme les routes précédentes, elle est réalisée côté serveur et n'est pas assemblée par défaut (503).

| Situation | `access` | `basis` / `reasons` |
|---|---|---|
| Aucun dossier | `none` | `NO_APPLICATION` |
| Dossier non approuvé (brouillon, envoyé, correction demandée, refusé) | `none` | `NOT_APPROVED` |
| Taxi approuvé, pièces essentielles valides | `active` | `taxi_no_subscription` : aucun abonnement pour un taxi (R02/R06) |
| Particulier approuvé, pièces valides | `provisional` | `provisional_before_first_service`, `trial: not_started` (R06, K06) |
| Approuvé, mais une pièce essentielle expirée | `new_reservations_blocked` | `DOCUMENT_EXPIRED` + `documentsToRenew` (R02) |
| Approuvé, mais une pièce non valide | `new_reservations_blocked` | `DOCUMENT_NOT_VALID` |
| Approuvé, mais une exigence redevenue à confirmer | `new_reservations_blocked` | `REQUIREMENTS_NOT_QUALIFIED` |

Lire cet accès ne l'accorde pas, ne le prolonge pas et ne consomme pas l'essai. Un blocage ne touche que les **nouvelles** réservations ; les engagements existants relèvent de l'assistance (R02).

**Hors de ce point**, parce que les objets correspondants n'existent pas encore : l'essai de sept périodes de 24 h, les périodes payées et les achats (R06, A33), ainsi que les cas ouverts listés dans `docs/decisions/README.md` (achat avant la première prestation, première prestation interrompue, prolongation et remboursement). Ils seront ajoutés avec les réservations et les paiements, sans changer les règles ci-dessus.

### K24 - Catalogue v2 et dérogations à l'approbation (A29, A38)

Les règles suivent la décision du fondateur du 29 octobre 2026, décrite dans `ouimoon_pieces_chauffeur.md`.

- **A29 (envoi du dossier)** : seules les pièces de la personne (identité, permis) sont `requiredForSubmission`. Elles doivent être présentes et valides. Les pièces du véhicule peuvent manquer au moment de l'envoi ; l'agent les juge ou y déroge. Une pièce marquée `to_correct` doit être remplacée avant le nouvel envoi.
- **A38 (approbation)** : le champ facultatif `waivers: [{code, reasonCode}]` n'est admis qu'avec `approve`.
  - Une dérogation porte sur une pièce du véhicule applicable au dossier, avec un motif codé obligatoire.
  - Si elle vise `IDENTITY` ou `DRIVING_LICENCE`, ou une pièce non applicable : 400 `INVALID_REQUEST`.
  - Une pièce du véhicule sans document acceptable et sans dérogation : 409 `INCOMPLETE`.
  - Les dérogations sont enregistrées avec la décision (`admission_waiver`) et renvoyées dans `waivers`, à l'agent comme au candidat.
  - Sans dérogation, l'empreinte de la décision reste celle d'avant : les décisions antérieures sont retrouvées à l'identique.
- **A32 (accès effectif)** : une pièce dérogée par la dernière approbation ne bloque pas l'accès. Elle reste « à fournir » dans la liste des pièces du chauffeur.
- La version du catalogue enregistrée avec chaque décision vaut désormais `v2`.

### K25 - Voyages entre villes : annonces (R11, première partie)

Ces routes sont réalisées côté serveur et ne sont pas assemblées par défaut (503). Réservations et paiements viendront avec le prestataire de paiement.

| Route | Rôle |
|---|---|
| `POST /api/v1/voyages` | Exige `Idempotency-Key`. Corps `{stops:[{place, plannedAt}], seats, prices:{"0-1": prix, ...}}`. 201 à la publication, 200 si la même annonce est renvoyée avec la même clé. |
| `GET /api/v1/voyages` | Voyages publiés à venir, les plus proches d'abord (50 au plus), pour tout client connecté. **L'identité du chauffeur n'est jamais montrée.** |
| `GET /api/v1/driver/voyages` | Les voyages du chauffeur connecté. |
| `POST /api/v1/voyages/{id}/cancellations` | Corps `{reasonCode}`. Annulation par son chauffeur ; la répéter ne change rien. Un autre chauffeur reçoit 404. |

Règles :
- **Arrêts** : 2 à 6, dont le départ, les escales et l'arrivée. Chaque nom de lieu fait 2 à 60 caractères. Les heures sont des instants UTC strictement croissants.
- **Bornes techniques**, modifiables : départ au moins 1 h et au plus 60 jours à l'avance, voyage d'au plus 48 h.
- **Prix** : une valeur par paire d'arrêts (départ avant arrivée), en francs entiers, de 1 à 10 000 F par place. Toute paire manquante ou en trop est refusée (400).
- **Places** : de 1 à 5, et jamais plus que les places passagers du véhicule approuvé. Au-delà : 422 `TOO_MANY_SEATS`.
- **Chauffeur** : son accès doit être `active` ou `provisional` (K23). **Aucun abonnement n'est exigé.** Sinon : 403 `DRIVER_NOT_ALLOWED`.
- **Calculs** (`VoyageRules`, testés) : commission de 10 % arrondie au franc ; versement au chauffeur à l'embarquement ; annulation par le client gratuite à 12 h ou plus du départ, puis 15 % de frais, et 30 % à moins de 3 h, partagés moitié chauffeur (arrondi au franc inférieur), moitié Ouimoon, mais sans frais une heure après l'heure prévue si le voyage n'a jamais été démarré ; annulation par le chauffeur sans frais. Ces calculs seront branchés sur les réservations.

### K26 - Voyages entre villes : réservation de places (R11, deuxième partie)

Ces routes sont réalisées côté serveur et ne sont pas assemblées par défaut (503). **Aucun paiement réel n'existe encore.**

| Route | Rôle |
|---|---|
| `POST /api/v1/voyages/{id}/reservations` | Exige `Idempotency-Key`. Corps exact `{fromIndex, toIndex, seats}`. **Le prix vient de la liste du chauffeur, jamais du client.** 201 à la création, 200 si la même demande est renvoyée avec la même clé. |
| `GET /api/v1/me/voyage-reservations` | Les réservations de la personne connectée, les plus récentes d'abord. Depuis le 29 décembre 2026, `refundXaf` compte aussi les remboursements accordés ensuite par l'assistance (à bord : 0 tant que rien n'est revenu). |
| `POST /api/v1/voyage-reservations/{id}/cancellations` | Corps vide. Annulation par le client ; la répéter ne change rien. Depuis le 15 décembre 2026, une heure après l'heure prévue à son arrêt, si le chauffeur n'a jamais démarré le voyage, tout lui est rendu. |

Règles :
- **Places par tronçon** : les places sont comptées tronçon par tronçon. Un passager Yaoundé → Edéa et un autre Edéa → Douala peuvent occuper le même siège. La demande est refusée si un tronçon serait dépassé : 409 `NOT_ENOUGH_SEATS`.
- **Refus** : réserver son propre voyage donne 422 `OWN_VOYAGE` ; réserver après l'heure prévue à l'arrêt de montée, ou quand la voiture l'a déjà quitté ou que le chauffeur a terminé le voyage, donne 422 `DEPARTED`.
- **Attente de paiement** : une réservation commence `awaiting_payment` et garde ses places pendant la fenêtre de paiement de 3 minutes (R10, reprise faute de paramètre propre aux voyages). Passé ce délai, elle s'affiche `expired` et libère ses places. Les états `confirmed` et `boarded` viendront avec le prestataire de paiement.
- **Annulation par le client** :
  - réservation non payée : elle se termine, sans montant ;
  - réservation payée : le règlement R11 (0, 15 ou 30 %, à l'heure prévue de l'arrêt de montée ; 0 % une heure après, si le voyage n'a jamais été démarré) est calculé et enregistré (`refundXaf`, `driverXaf`, `wakaXaf`, `feePercent`) ;
  - **voiture partie (fondateur, 15 décembre 2026)** : une réservation payée ne s'annule plus, 422 `DEPARTED`, et l'argent reste retenu. Le chauffeur saisit le code ou déclare l'absence ; le client peut signaler un problème. « Partie » veut dire : « Démarrer le voyage » touché, pour le premier arrêt ; pour un arrêt suivant, voiture entrée dans la ville (au plus tôt 3 h avant l'heure prévue) ou heure prévue passée, avancée de ce dont la voiture est partie en avance (30 minutes au plus). Un voyage terminé trop tôt ou une fausse position n'enlève donc jamais une annulation moins chère qu'une absence. Un paiement confirmé après le départ reste dans le crédit du client.
- **Place payée que personne n'a réglée (fondateur, 15 décembre 2026, « Payer le chauffeur après 24 h »)** : voyage démarré, ni code saisi ni absence déclarée. 24 h après l'arrivée prévue à l'arrêt du passager, la place compte comme un trajet fait (`boarded`, 90 % au chauffeur, 10 % à Ouimoon) ; le passager reçoit une notification sans son et a 48 h à partir de ce moment pour contester le paiement. Contrôle toutes les 10 minutes. Deux cas attendent une décision de l'assistance (`unsettled-voyage-seats`) : le passager a signalé un problème, déjà répondu ou non (« Payer, sauf si signalé »), ou le voyage n'a pas été démarré avant cette arrivée (« L'assistance décide »).
- `GET /api/v1/voyage-reservations/{id}/dispute-deadline` : `{disputeUntil}`, dernière heure pour contester le paiement de sa propre place, `null` quand il ne se conteste pas. La place de quelqu'un d'autre donne 404. Route à part, car les applications installées refusent tout champ nouveau dans une réservation.
- **Annulation du voyage par son chauffeur** : chaque réservation active est annulée ; une réservation payée est remboursée en entier.
- La liste des voyages indique, pour chaque paire d'arrêts, les places encore libres (`availableSeats`).
- **Aucune somme ne bouge** : les montants enregistrés serviront au prestataire de paiement.

### K27 - Voyages entre villes : passagers et embarquement (R11, troisième partie)

Ces routes sont réalisées côté serveur et ne sont pas assemblées par défaut (503).

| Route | Rôle |
|---|---|
| `GET /api/v1/voyages/{id}/passengers` | Pour le chauffeur de ce voyage seulement : réservations actives et embarquées, avec tronçon, places et état. `driverXaf` est ce qui reste au chauffeur, une fois retiré ce qu'un remboursement accordé lui a repris (29 décembre 2026). **Ni l'identité du client ni son code ne sont montrés.** Un autre compte reçoit 404. |
| `POST /api/v1/voyages/{id}/boardings` | Corps `{boardingCode}` (6 chiffres), saisi par le chauffeur. Une réservation payée passe à `boarded`. Depuis K87, 30 % de la part du chauffeur (90 % du prix) lui est versée, le reste à l'arrivée. Le même code renvoyé retrouve le même embarquement. |

Règles :
- **Code d'embarquement** : à la réservation, le serveur tire un code de 6 chiffres, unique dans le voyage. Il est conservé sous forme d'empreinte à clé (pour la recherche) et chiffré (pour l'affichage). Seul son client le voit (`boardingCode`), et seulement tant que la réservation peut encore embarquer.
- **Refus** : code inconnu, 422 `WRONG_CODE` (compté) ; réservation non payée, 409 `NOT_PAID` ; après 10 codes erronés sur un voyage, 429 `BOARDING_LOCKED`, et l'assistance doit intervenir. Cette protection empêche de deviner un code.
- **Argent** : le règlement est seulement calculé et enregistré ; le versement réel au chauffeur viendra avec le prestataire de paiement.

### K28 - Décisions déléguées R12 : parrainage et passager absent

**`POST /api/v1/me/referral-linkages`** (complète K22) ajoute trois refus :
- 422 `MUTUAL_REFERRAL` : la personne visée est déjà le filleul de ce compte ;
- 422 `WINDOW_CLOSED` : le compte a déjà une prestation terminée et payée, comme client ou comme chauffeur : une course en ville terminée (depuis le 5 décembre 2026) ou un voyage embarqué. C'est le début de sa fenêtre de bonus (K22). Depuis le 6 décembre 2026, même réponse pendant une prestation payée pas encore finie, dont la fin paierait le nouveau parrain : une course en ville confirmée, chauffeur arrivé ou à bord (comme client ou comme chauffeur), ou une place de voyage confirmée (comme client ou comme chauffeur du voyage). Le rattachement reste possible avant la première course payée et après une course annulée ;
- 429 `TOO_MANY_ATTEMPTS` : 5 codes non reconnus en 24 heures glissantes. Le verrou s'applique avant toute recherche, même pour un code valable. Seuls les échecs sont comptés, sans garder le code essayé.

**`POST /api/v1/voyages/{id}/no-shows`**, corps `{reservationId}`, réservé au chauffeur du voyage :
- une réservation payée passe à `no_show` et le règlement d'une annulation tardive est enregistré : 30 % retenus, moitié chauffeur, moitié Ouimoon ; 70 % remboursés ;
- refus avant l'heure prévue à l'arrêt de montée : 422 `TOO_EARLY` ; refus pour une réservation non payée : 409 `NOT_PAID` ;
- depuis le 15 décembre 2026, 409 `NOT_ON_ROAD` si le voyage n'a pas été démarré avant l'arrivée prévue du passager, ou si le passager a signalé un problème sur cette place : une seule réponse, car un signalement peut être réservé à l'assistance. Elle décide alors ;
- répéter l'opération rend le même résultat.

**Correction de capacité.** Un passager embarqué garde sa place sur son tronçon : elle n'est pas revendue pendant le trajet.

### K29 - Fonction PRIVACY et assistance aux voyages (R12)

Ces routes sont réalisées côté serveur et ne sont pas assemblées par défaut (503).

| Route | Fonction | Rôle |
|---|---|---|
| `GET /api/v1/admin/privacy-requests` | PRIVACY | Demandes sur les données, les ouvertes d'abord. Le texte du demandeur est déchiffré pour l'agent, et chaque lecture est inscrite au journal (`PRIVACY_REQUEST_READ`). L'agent ne voit jamais ses propres demandes. |
| `POST /api/v1/admin/privacy-requests/{id}/closures` | PRIVACY | Corps `{outcome: completed\|refused, reasonCode}`. La clôture est inscrite au journal ; la répéter ne change rien. **Clôturer ne supprime rien** : la suppression suit la procédure A05. Une demande clôturée permet d'en faire une nouvelle. |
| `GET /api/v1/admin/locked-voyages` | ASSISTANCE | Voyages bloqués après 10 codes d'embarquement faux, sauf ceux que l'agent conduit lui-même. |
| `POST /api/v1/admin/voyages/{id}/boarding-unlocks` | ASSISTANCE | Corps `{reasonCode}`. Remet le compteur à zéro ; l'action est inscrite au journal (`VOYAGE_BOARDING_UNLOCKED`). |
| `GET /api/v1/admin/unsettled-voyage-seats` | ASSISTANCE | Places payées à régler, 24 h après l'arrivée prévue (100 au plus, la plus ancienne d'abord) : `[{reservationId, voyageId, fromPlace, toPlace, arrivalAt, seats, totalXaf, startedAt, reported}]`. `startedAt` vaut `null` si le chauffeur n'a jamais démarré. Aucune identité ; jamais un voyage que l'agent a conduit ou payé. |
| `POST /api/v1/admin/voyage-reservations/{id}/settlements` | ASSISTANCE | Corps `{outcome, reasonCode}`. `driver` : 90 % au chauffeur, 10 % à Ouimoon, le passager est prévenu et a 48 h pour contester. `client` : tout revient au crédit du passager (`cancelled_by_driver`), 409 `ACCOUNT_NOT_ACTIVE` si son compte n'est plus actif. `absent` : règle de l'absence, 30 % retenus (`no_show`), même refus 409 ; 404 si le voyage n'a jamais été démarré. Une place déjà réglée, ou qui concerne l'agent, donne 404 : l'argent ne bouge qu'une fois. Inscrit au journal (`VOYAGE_SEAT_SETTLED`). |

`PRIVACY` est une nouvelle fonction d'habilitation, attribuée comme les autres (K19).

### K30 - Incidents (A23–A25, A39 ; règle R12)

Ces routes sont réalisées côté serveur et ne sont pas assemblées par défaut (503).

| Route | Qui | Rôle |
|---|---|---|
| `POST /api/v1/incidents` | Client ou chauffeur de la réservation | Exige `Idempotency-Key`. Corps `{reservationId, category, description, reservationKind?, acknowledged?}` ; `reservationKind` vaut `voyage` (par défaut, une place de voyage) ou `ride` (une course en ville), voir K47. Catégories : `no_show_dispute`, `safety`, `behaviour`, `payment`, `vehicle`, `lost_item`, `delay`, `cash_request` (espèces demandées, décision du fondateur du 9 décembre 2026), `other`. 201 à la création, 200 si l'incident existe déjà, avec `existing: true` : un seul incident par réservation, par déclarant et par classe (une contestation de paiement d'un côté, tout autre problème de l'autre ; depuis le 6 décembre 2026, migration V52). |
| `GET /api/v1/me/incidents` | Les deux parties | Leurs incidents avec tous les messages. Chaque partie ne voit que des rôles (`client`, `driver`, `assistance`), jamais l'identité de l'autre. |
| `POST /api/v1/incidents/{id}/messages` | Les deux parties | Exige `Idempotency-Key`. Corps `{kind: reply\|contest, text}`. Une contestation n'est possible qu'après une décision (sinon 409 `NOT_DECIDED`) ; elle passe l'incident à `contested` et rouvre l'examen. 6 décembre 2026 (seconde revue L-5) : chaque partie écrit au plus 20 messages dans un incident, sa déclaration comprise ; au-delà, 422 `MESSAGE_LIMIT_REACHED` (problem+json) ; une contestation reste toujours possible, même au-delà (elle demande chaque fois une décision) ; une requête répétée retrouve toujours son message ; l'assistance et la finance écrivent sans limite. |
| `GET /api/v1/admin/incidents` | ASSISTANCE | Incidents ouverts et contestés d'abord. L'agent ne voit jamais ceux où il est partie. Chaque incident ajoute `paidXaf` (ce que le client a payé) et `alreadyRefundedXaf` (ce qui lui a déjà été rendu par la finance), qui bornent un remboursement ; ces deux champs n'apparaissent jamais pour les parties. |
| `POST /api/v1/admin/incidents/{id}/decisions` | ASSISTANCE | Exige `Idempotency-Key`. Corps `{expectedVersion, decision, reasonCode, text?, refundXaf?, fault?}`. Décisions possibles : `no_action`, `refund_review`, `driver_warning`, `account_review`. Une version différente donne 409 `VERSION_CONFLICT` ; si l'agent est partie, 403 `CONFLICT_OF_INTEREST`. La décision est inscrite au journal. **Elle ne déplace aucun argent** : `refund_review` exige `refundXaf` et `fault` et crée une demande de remboursement en attente de la finance (K47). |
| `GET /api/v1/admin/incidents/{id}/ride-messages` | ASSISTANCE | « Écran de lecture » (fondateur, 9 décembre 2026) : les messages de la course en ville visée par ce signalement, du plus ancien au plus récent (200 au plus), sous la forme `{messageId, by, kind, text, at}` ; `by` vaut `client` ou `driver`, jamais une identité. 404 pour un signalement de voyage, un signalement inconnu, un signalement clos par une décision définitive, ou si l'agent est l'une des deux parties. **Chaque lecture est inscrite au journal** (`RIDE_CHAT_READ`, résultat `READ`, avec l'agent, l'incident et la session d'administration) avant toute réponse ; un essai refusé l'est aussi (résultat `DENIED`). |
| `GET /api/v1/admin/incidents/{id}/ride-messages/{messageId}/photo` | ASSISTANCE | Une photo de ces messages, aux mêmes conditions ; inscrite au journal (`RIDE_CHAT_PHOTO_READ`). Le JPEG, `no-store`, `nosniff`, `Content-Security-Policy: default-src 'none'; sandbox`. |

Les textes font de 1 à 1 000 caractères et sont stockés chiffrés ; depuis le 6 décembre 2026 (revue 7, H1), aussi 2 000 octets UTF-8 au plus, et un incident a ses limites de taille (K47). Aucune pièce jointe n'est acceptée pour l'instant. Les messages portent l'un des rôles `client`, `driver`, `assistance` ou `finance` (K47).

#### Suspendre un compte (T40, migration V92)

Fondateur, 19 décembre 2026 : « Les 4 corrections ». Fonction `ASSISTANCE` (T40 : « agent compétent et assistance » ; A02 : l'assistance traite engagements et incidents avec motif), avec la session client et la session d'administration. Sans la fonction : 403 `ACTION_NOT_ALLOWED`.

| Route | Corps | Réponse |
|---|---|---|
| `GET /api/v1/admin/accounts/{accountId}` | Sans corps. | 200 exactement `{accountId, state, driver, team, suspension, engagements, blockedBy, history}` : `state` vaut `active`, `suspended` ou `closing` ; `suspension` (la suspension en cours, sinon `null`) et chaque entrée de `history` (10 au plus, la plus récente d'abord) valent `{action: suspend\|lift, at, by, reason}`, où `by` est le libellé du poste (« Fondateur », « Service client »…), jamais une adresse ; `engagements` vaut `{rides, voyages, payments}` (courses en cours, voyages à venir, paiements ou retraits pas encore réglés) ; `blockedBy` dit pourquoi cet agent ne peut ni suspendre ni lever maintenant (`SELF`, `FOUNDER`, `FOUNDER_DECISION`, `CLOSING`), sinon `null`. |
| `POST /api/v1/admin/accounts/{accountId}/suspensions` | `Idempotency-Key` obligatoire. Exactement `{"reason": "..."}`, 1 à 300 caractères, stocké chiffré et jamais écrit dans les journaux du serveur. | 200 la fiche, suspendue. La même clé avec le même corps rend la même fiche, sans nouvelle ligne ; la même clé avec un autre corps : 409 `IDEMPOTENCY_KEY_REUSED`. |
| `POST /api/v1/admin/accounts/{accountId}/suspension-lifts` | Idem. | 200 la fiche, active. |

Refus : 403 `SELF_SUSPENSION_FORBIDDEN` (sur soi-même), 403 `FOUNDER_PROTECTED` (le fondateur), 403 `FOUNDER_ONLY` (lever une suspension décidée par le fondateur, ou posée avant le 19 décembre 2026, est réservé au fondateur), 409 `ALREADY_SUSPENDED`, 409 `NOT_SUSPENDED`, 409 `ACCOUNT_NOT_ACTIVE` (compte en cours de fermeture), 429 `TOO_MANY_REQUESTS` (30 décisions par jour pour un agent ; le fondateur n'a pas de limite). Un identifiant inconnu, ou un membre de l'équipe pour quelqu'un d'autre que le fondateur (suspendre l'équipe lui est réservé) : 404. Chaque décision est inscrite au journal d'audit (`ACCOUNT_SUSPENDED`, `ACCOUNT_SUSPENSION_LIFTED`, motif `SUSPENDED_BY_FOUNDER`, `SUSPENDED_BY_ASSISTANCE`, `LIFTED_BY_FOUNDER` ou `LIFTED_BY_ASSISTANCE`, jamais le texte). Un refus qui touche aux droits (soi-même, le fondateur, l'équipe) y laisse une ligne `DENIED` (`ACCOUNT_SUSPENSION_DENIED` ou `ACCOUNT_SHEET_DENIED`), une fois par minute au plus pour la même personne, le même compte et le même motif ; un identifiant inconnu n'écrit rien. Un motif illisible (altéré en base) est rendu `null`.

Effets d'une suspension, dans la même transaction : le compte passe à `DISABLED` ; toutes ses sessions (application et administration) et ses appareils de confiance s'arrêtent ; ses appareils de notification sont oubliés ; un chauffeur passe hors ligne, ses propositions sans réponse expirent, et ses voyages ne sont plus proposés ; ses recherches de course et ses demandes de voyage ouvertes sont annulées. Aucun argent ne bouge : ni ligne du registre, ni subvention. Une course ou un voyage déjà commencé continue (T40 : pas d'arrêt automatique dangereux) ; la fiche montre ce qui est en cours. Ensuite, la connexion par e-mail (après le bon mot de passe seulement) et par Google répond 403 `ACCOUNT_SUSPENDED` ; un mauvais mot de passe reste 401. Lever la suspension rend le compte actif ; les anciennes sessions ne reviennent pas.


### K31 - Courses en ville (R13)

Ces routes sont réalisées côté serveur et ne sont pas assemblées par défaut (503). Elles attendent le fournisseur de cartes (distance du devis, temps de route jusqu'au client) et le paiement.

| Route | Qui | Rôle |
|---|---|---|
| `PUT /api/v1/driver/presence` | Chauffeur avec accès effectif | Corps `{online, latitude?, longitude?}`. La position est chiffrée ; son heure est celle du serveur. Hors ligne, la position est effacée. |
| `POST /api/v1/searches` | Client | Exige `Idempotency-Key`. Corps `{quoteId}`. Recherche de 2 minutes dans la validité du devis ; une seule recherche par devis. |
| `GET /api/v1/searches/{id}` | Client | État de la recherche et, si elle a abouti, la course avec le code d'embarquement. Lire la recherche envoie la proposition suivante quand aucune n'est en cours. |
| `GET /api/v1/me/current-search` | Client | Simulation du 5 décembre 2026 (E10) : la recherche en cours du compte (état `searching`, non expirée), pour la retrouver après avoir fermé l'application. 200 avec exactement le même corps que `GET /api/v1/searches/{id}`, ou 204 sans corps s'il n'y en a pas, notamment après une annulation, une expiration ou l'acceptation d'un chauffeur (la course se relit alors par `GET /api/v1/me/active-ride`). La lire fait avancer la recherche comme `GET /api/v1/searches/{id}`. Jamais la recherche d'un autre compte. |
| `POST /api/v1/searches/{id}/cancellations` | Client | Annule une recherche qui n'a pas encore abouti. |
| `GET /api/v1/driver/proposals` | Chauffeur | Propositions en cours : montée, descente, places, prix, part du chauffeur, temps de route jusqu'au client, échéance. |
| `POST /api/v1/proposals/{id}/responses` | Chauffeur | Corps `{action: accept\|refuse}`. L'acceptation (201) crée la seule course active de la voiture, en attente de paiement pendant 3 minutes ; le refus répond 204. |
| `GET /api/v1/rides/{id}` | Ses deux parties | Course vue par le client (avec le code) ou par le chauffeur (sans le code). |
| `POST /api/v1/rides/{id}/driver-actions` | Chauffeur | Corps `{action: arrive\|board\|finish\|client_absent\|cancel, boardingCode?}`. Arrivée et embarquement seulement après paiement ; absence du client après 5 minutes d'attente, remboursée ; annulation par le chauffeur, remboursée. La fin (`finish`) d'une course payée verse en un seul journal la part du chauffeur, les bonus de parrainage dus (K22) et le reste de la commission à Ouimoon. Depuis le 15 décembre 2026, le client reçoit une alerte quand son chauffeur annule ou le déclare absent, et une course que personne ne ferme est terminée (client à bord) ou remboursée (client jamais monté) par le serveur au bout de 2 heures ; la réponse garde les états existants, `finished` et `cancelled_by_driver`. |
| `POST /api/v1/rides/{id}/cancellations` | Client | Avant l'embarquement : remboursement intégral, sans pénalité (R08). |
| `POST /api/v1/rides/{id}/meeting-point` | Ses deux parties | Décision du fondateur du 9 décembre 2026. Corps `{latitude, longitude}` : propose un autre point de rendez-vous, avant l'arrivée du chauffeur (`awaiting_payment` ou `confirmed`, sinon 409 `MEETING_CLOSED`), à 500 m au plus du départ commandé (sinon 422 `MEETING_TOO_FAR`). Une nouvelle proposition remplace celle en attente ; six au plus par course (429 `TOO_MANY_CHANGES`), la même proposition répétée ne compte pas. Le prix ne change pas. La course ajoute `meetingProposal` `{point, by: client\|driver, at}` ou `null` ; `pickup` reste le point convenu. Points chiffrés comme les positions. Un autre compte reçoit 404. |
| `POST /api/v1/rides/{id}/meeting-point/answer` | L'autre partie | Corps `{accept, latitude, longitude}` : le point est celui de la proposition vue (sinon 409 `PROPOSAL_CHANGED`) ; celui qui propose ne répond pas à sa propre proposition (409 `NO_PROPOSAL`). Acceptée, elle devient `pickup` pour les deux, et les arrêts du chauffeur suivent ; refusée, le point convenu reste. |
| `GET /api/v1/rides/{id}/driver-way` | Son client | Décision du fondateur du 17 décembre 2026 (tracé jaune entre le chauffeur et le passager). Réponse `{path}` : le chemin de la voiture au point de rendez-vous (polyligne encodée, affichage seul), `null` tant que la course n'est pas payée, une fois le chauffeur arrivé, sans position récente, ou quand la part de confort du quota de cartes est dépensée. 404 pour toute autre personne, chauffeur compris. Un appel de carte par course, un nouveau seulement si la voiture quitte le tracé de plus de 150 m ou si le rendez-vous change (6 en dix minutes au plus). Le téléphone efface lui-même la partie parcourue. Décision du fondateur du 19 décembre 2026 : une fois le client à bord (`boarded`), le même chemin va de la voiture à sa destination, avec les mêmes limites. |
| `GET /api/v1/rides/{id}/messages` | Le client et le chauffeur de la course | Messages de la course, du plus ancien au plus récent (200 au plus) : `{messageId, by, kind, text, at, mine, idempotentReplay}`, `kind` `text` ou `photo` (texte nul). Un autre compte reçoit 404. La vue de la course donne `messagesFromOther` (messages de l'autre partie). |
| `POST /api/v1/rides/{id}/messages` | Le client et le chauffeur, de l'acceptation à 30 minutes après la fin d'une course faite (K110) | Corps exact `{text}` (300 caractères, 2 Ko au plus), `Idempotency-Key` obligatoire, 201. Numéros de téléphone (même espacés, avec des lettres ou en chiffres larges), liens et adresses e-mail refusés : 422 `CONTACT_BLOCKED`. 12 messages par minute et par personne (429), 60 textes par personne et par course ; course annulée, ou terminée depuis plus de 30 minutes : 409 `NOT_EDITABLE`. Texte chiffré ; gardé 90 jours pour l'assistance. |
| `POST /api/v1/rides/{id}/photos` | Les mêmes | Corps : l'image (`image/jpeg` ou `image/png`, 10 Mo au plus), `Idempotency-Key` obligatoire, 201. Réencodée en JPEG sans métadonnées (ni position GPS ni appareil) ; 6 photos par personne et par course (429 au-delà). |
| `GET /api/v1/rides/{id}/messages/{messageId}/photo` | Les mêmes | Le JPEG, `no-store`, `nosniff`, `Content-Security-Policy: default-src 'none'; sandbox`. |
| `POST /api/v1/me/changes` | Tout compte connecté | Fondateur, 15 décembre 2026 (« Oui, après l'installation ») : une question gardée ouverte, à laquelle le serveur répond dès que quelque chose change pour ce compte. Corps exact `{since}` : vide la première fois, puis le `next` de la réponse précédente. Réponse 200 `{next, parts}`, `no-store` ; `parts` nomme seulement ce qu'il faut relire par les routes habituelles, `rides` (la course, la recherche, les messages, le point de rendez-vous, la voiture qui avance, la réponse du client à « Es-tu bien arrivé ? » et le paiement qui la suit) ou `proposals` (les propositions au chauffeur). **Aucune autre donnée ne passe par là** : ni identifiant, ni texte, ni position, ni montant. Sans changement, réponse au bout de 25 secondes avec `parts` vide. Repère inconnu (premier appel, serveur redémarré, plus de 2 minutes d'absence) : réponse immédiate avec toutes les parties. La session est contrôlée à l'ouverture puis avant chaque réponse : déconnecté, expiré ou suspendu entre-temps, 401 et rien d'autre. Trois questions ouvertes par compte et 4 000 en tout ; au-delà, 429 `TOO_MANY_LISTENING` avec `Retry-After: 30`. Les anciennes applications n'appellent pas cette route et gardent leurs relectures ; la nouvelle relit aussi tout toutes les 20 secondes, et toutes les 4 secondes quand cette route ne répond pas. |

Une proposition part au chauffeur recevable le plus proche **en temps de route** (au plus 10 minutes, ou 12 min 30 quand les temps viennent de Mapbox), un seul à la fois. Depuis le 15 décembre 2026, les temps de route ne sont demandés au fournisseur de cartes que s'ils peuvent changer ce choix : un chauffeur qui, même à 90 km/h en ligne droite, arriverait après le meilleur déjà connu n'est pas calculé, et le détour n'est calculé que pour le chauffeur sur le point d'être choisi. Le chauffeur choisi reste le même. Elle expire au plus tôt des trois échéances : 30 secondes, fin de la recherche, fin du devis. Le prix est celui du devis, recalculé par le moteur de prix R03 et contrôlé.

### K39 - Carte d'un voyage (R16, étape 6)

- **Voyages** (liste, détail, voyages du chauffeur) : chaque voyage ajoute `driverFirstName`, le prénom du chauffeur (premier mot de son nom), et `vehicle`, la marque et le modèle déclarés dans son dossier. Chacun peut valoir `null`. Jamais de téléphone, de nom complet ni de plaque.

### K38 - Changement de situation du chauffeur (R16)

- **`POST /api/v1/driver-applications`** avec l'autre catégorie, pour un compte dont le dossier ouvert est **approuvé** : crée le brouillon du changement au lieu de répondre 409 `APPLICATION_ALREADY_OPEN`. Le dossier approuvé reste en service (accès, places, carte du chauffeur) jusqu'à la décision. Même catégorie, dossier non approuvé ou changement déjà en cours : 409 `APPLICATION_ALREADY_OPEN`, comme avant.
- **Dossier courant** (`GET /api/v1/me/driver-application`) : le nouveau dossier pendant le changement.
- **Décision** : approuvé, le nouveau dossier remplace l'ancien, qui passe à l'état `replaced` ; refusé, l'ancien redevient le dossier courant. Un seul dossier approuvé par compte.

### K37 - Partagé par direction (R15)

- **`PUT /api/v1/driver/presence`** accepte aussi `destinationLatitude` et `destinationLongitude`, c'est-à-dire la direction du chauffeur. Elle exige la position et doit être redonnée à chaque mise à jour : l'omettre retire la direction. La réponse ajoute `destination`, qui vaut `null` sans direction, et `route`, le trajet routier du chauffeur jusqu'à sa direction (polyligne encodé, tracé en vert). Ce trajet est recalculé au plus toutes les 5 minutes, ou quand la direction change.
- **Tournée** (révision du 31 octobre 2026) : la réponse de présence ajoute `plan` et `stops`. `stops` est la liste ordonnée des arrêts des courses en cours (`{kind: pickup|dropoff, reservationId, point}`, 10 au plus ; pas de départ pour un client déjà à bord). `plan` est le trajet routier position → arrêts → direction (polyligne encodé, tracé en jaune), ou `null` sans course en cours. Il est recalculé quand les arrêts changent, sinon au plus toutes les 5 minutes.
- **Propositions** (`GET /api/v1/driver/proposals`) : chacune ajoute `detourSeconds` (le détour que ce client ajoute à la direction du chauffeur, de 0 à 7 200 secondes, affiché et non plafonné ; 0 sans direction) et `route` (le trajet du client repris du devis, tracé en bleu, ou `null`).
- **Avec une direction** : le chauffeur ne reçoit que des demandes partagées, de clients à 10 minutes au plus qui vont dans son sens (R15 révisée). Il peut en accepter plusieurs tant que les places le permettent. Une acceptation qui ne tient plus répond 409 `CAR_BUSY`.
- **Refus** (révision du 1er novembre 2026) : une proposition refusée ou expirée n'écarte ce chauffeur que pendant 60 secondes. Ensuite, si la recherche est toujours ouverte, le même client peut lui être proposé de nouveau ou apparaître dans `GET /api/v1/driver/nearby` (migration V31 : plusieurs propositions possibles par recherche et par chauffeur).
- **Une recherche à la fois** : une nouvelle recherche du client (`POST /api/v1/searches`) annule ses autres recherches encore ouvertes. Leurs propositions en attente ne peuvent plus être acceptées (409 `PROPOSAL_EXPIRED`) : deux chauffeurs ne peuvent jamais accepter la même personne.
- **`GET /api/v1/driver/rides`** : les courses que le chauffeur porte en ce moment, 10 au plus, les plus anciennes d'abord.
- **`GET /api/v1/driver/nearby`** : pour un chauffeur en ligne avec une direction, les clients proches (4 km au plus à vol d'oiseau) qui cherchent une voiture, ne lui sont pas proposés et tiennent dans sa voiture, 10 au plus : `{searchId, seats, pickup, dropoff}`, **points arrondis à 0,003° (environ 300 m)**, sans nom ni prix. Tracés en rouge léger. La liste des recherches ouvertes est lue une fois pour tous les chauffeurs et partagée 2 secondes ; la position du chauffeur et les places déjà prises dans sa voiture, 1 seconde. Pendant qu'un téléphone les relit, les autres gardent la lecture d'avant, 1 seconde de plus au maximum. Ses droits et le nombre de places de sa voiture sont gardés 30 secondes au plus, et seulement quand il a le droit de conduire : un refus est relu à chaque fois. Prendre un client, ou le lui proposer, revérifie tout.
- **`POST /api/v1/driver/nearby/{searchId}/takes`** (corps vide) : le chauffeur prend l'un d'eux. Refusé si la prise en charge dépasse 10 minutes de route (12 min 30 avec Mapbox) (409 `TOO_FAR`), si la demande n'est plus libre ou déjà proposée (409 `PROPOSAL_EXPIRED`) ou si la voiture est pleine (409 `CAR_BUSY`) ; après un tel échec, le client est aussitôt rendu aux autres chauffeurs. Sinon une proposition est enregistrée puis acceptée : 201 avec la course, comme une acceptation ordinaire (même prix, paiement, code).
- **`GET /api/v1/proposals/{id}/paths`** : les tracés d'une proposition, réservés au chauffeur qui l'a reçue, pour l'affichage seulement. Chacun est un polyligne encodé au format Google, en forme simplifiée (« overview ») :
  - `normal` : le trajet du chauffeur jusqu'à sa direction, ou `null` sans direction ;
  - `client` : le trajet du client ;
  - `combined` : le trajet du chauffeur avec ce client.

  Le serveur interroge Google au plus une fois par proposition (3 appels au plus, comptés dans le plafond journalier), puis réutilise les tracés. Le trajet du client reprend celui du devis quand il est encore en mémoire, ce qui économise un appel.
- **Navigation** : l'application ouvre Google Maps ou Waze avec le point à rejoindre déjà rempli. C'est gratuit, et Ouimoon ne fait aucun appel de navigation.

### K36 - Suivre le chauffeur et retrouver sa course (R13)

- **Course vue par le client** (`GET /api/v1/rides/{id}` et les autres réponses de course) : deux champs s'ajoutent, `driverPosition {latitude, longitude}` et `driverPositionAt`. Ils sont remplis seulement pour le client, de l'acceptation jusqu'à l'embarquement (`awaiting_payment`, `confirmed`, `driver_arrived`), et seulement si la position du chauffeur date de moins d'une minute. Sinon ils valent `null`, et toujours pour le chauffeur.
- **Carte du chauffeur** : pour le client seulement, une fois la course payée et jusqu'à la dépose (`confirmed`, `driver_arrived`, `boarded`), la course ajoute `driver {firstName, vehicle, color, plate}` : le prénom du chauffeur (premier mot de son nom), la marque et le modèle, la couleur et la plaque déclarés dans son dossier. Chaque champ peut valoir `null`. Jamais de téléphone ni de nom complet ; `driver` vaut `null` avant le paiement et toujours pour le chauffeur. Symétriquement, aux mêmes moments, le chauffeur reçoit `clientFirstName`, le prénom du client (premier mot de son nom), et rien d'autre ; `null` sinon et toujours pour le client.
- **Trajet en bleu** : chaque course ajoute aussi `route`, le trajet routier du devis (polyligne encodé, affichage seulement), pour les deux parties. Il ne coûte aucun appel Google : il vaut `null` si le serveur ne l'a plus en mémoire.
- **`GET /api/v1/me/rides`** : l'historique du client, ses 20 dernières courses en ville terminées ou annulées (comme client seulement), les plus récentes d'abord : `{reservationId, mode, seats, priceXaf, refundXaf, state, createdAt, dropoff, endedAt, disputeUntil}`. `endedAt` (5 décembre 2026, E1) est l'heure de fin de la course, d'après laquelle l'application propose de signaler un problème (30 jours) ; il peut valoir `null`. `disputeUntil` (6 décembre 2026, M4 ; instant ISO en UTC finissant par `Z`) est l'instant jusqu'auquel le paiement peut être contesté, inclus : la fin plus le délai en vigueur quand la course s'est terminée (K49), jamais déplacé ensuite. Il est rempli pour toute course terminée (48 heures après la fin pour une course terminée avant V56) et vaut `null` pour une course annulée ou à client absent. Le point d'arrivée sert à nommer la course sur son téléphone, à partir de ses lieux récents ; une course en cours n'y figure pas. `refundXaf` (29 décembre 2026) compte aussi ce que la finance a rendu depuis au client (demandes de remboursement accordées), ici et dans la vue de la course lue par le client ; le chauffeur, lui, lit dans `driverXaf` d'une course terminée ce qui lui reste, sans la part reprise, et jamais ce que le client a récupéré.
- **`GET /api/v1/me/active-ride`** : la course encore en cours du compte, comme client ou comme chauffeur (la plus récente), pour la retrouver après avoir fermé l'application. Répond 404 `RESOURCE_NOT_FOUND` s'il n'y en a pas.

### K35 - Recherche d'adresse pour une course en ville (R13)

Réalisées côté serveur, assemblées seulement quand la clé serveur Google est fournie par l'environnement (sinon 503). Réservées à une session valide. Ce qui est tapé passe dans le corps, jamais dans l'adresse.

| Route | Rôle |
|---|---|
| `POST /api/v1/places/suggestions` | Corps `{query, sessionToken, near?}` : 2 à 100 caractères, et un jeton de session choisi par le téléphone. `near`, facultatif, est le point que le téléphone connaît, sous la forme « latitude,longitude » (six décimales au plus) ; une forme invalide donne 400, un point hors du Cameroun est ignoré. Répond au plus 5 lieux `{placeId, mainText, secondaryText}`, au Cameroun, les plus proches de `near` d'abord (sinon de Yaoundé). La recherche sans compte (`/api/v1/public/places/suggestions`) accepte le même `near`. |
| `POST /api/v1/places/locations` | Corps `{placeId, sessionToken}`. Répond `{placeId, latitude, longitude}` à six décimales, ou 404 si Google ne connaît pas la position. |
| `GET /api/v1/public/map-places/{zoom}/{x}/{y}` | Sans connexion. Les noms de lieux de notre liste à écrire sur la carte des clients, pour un carré de carte (niveaux 11 à 16), au format « Mapbox Vector Tile » : couche `lieux`, champs `nom`, `genre`, `rang`. Les mêmes données libres pour tous, gardées un jour par le téléphone. 204 si le carré est vide, 404 pour un carré impossible ou quand le serveur utilise Google, 429 au-delà de 6 000 demandes en 15 minutes ou 100 000 par jour pour une adresse réseau. |

Le même jeton regroupe la saisie et le choix final en une seule session facturée ; le téléphone en prend un nouveau après chaque lieu choisi. La clé Google reste sur le serveur. Le serveur fait au plus 300 appels par jour à Google Places et 1 000 à Google Routes (300 jusqu'au 15 décembre 2026), puis répond 503. La distance du devis (K31) est celle de la route en voiture, sans trafic en direct.

### K32 - Essai et périodes d'abonnement (R06, R12)

- **Essai** : il démarre une seule fois, à la première prestation terminée et payée d'un chauffeur particulier (fin d'une course en ville, ou embarquement d'un voyage), et dure 7 × 24 h.
- **`POST /api/v1/subscription-purchases`** : corps vide, `Idempotency-Key`. L'achat est réservé au particulier approuvé dont l'essai a commencé ; sinon 409 `TRIAL_NOT_STARTED` ou 403 `NOT_PRIVATE_DRIVER`. La période coûte 3 000 F et reste `awaiting_payment` jusqu'à la confirmation du paiement.
- **Période payée** : elle commence au plus tard de trois dates (la confirmation du paiement, la fin de l'essai, la fin de la dernière période payée) et dure 30 × 24 h.
- **`GET /api/v1/driver/subscriptions`** : les périodes du chauffeur.
- **Accès (K23)**, dans l'ordre : `provisional` avant la première prestation, puis `active` avec `basis: trial`, puis `active` avec `basis: paid_period`, sinon `subscription_required`. Dans ce dernier cas, il n'y a plus de nouvelles courses en ville, mais **les voyages restent possibles** (R11).

### K33 - Paiements, crédit Ouimoon et retraits (R14)

Réalisées côté serveur, non assemblées par défaut (503). Le prestataire Fapshi (ou Notch Pay en remplacement) n'est branché qu'avec ses clés de bac à sable fournies par l'environnement.

| Route | Qui | Rôle |
|---|---|---|
| `POST /api/v1/payments` | Client | `Idempotency-Key`. Corps `{purpose: ride\|voyage\|subscription\|topup, targetId?, method: cm.mtn\|cm.orange\|credit\|earnings, phone?, amountXaf?}`. `targetId` pour une prestation, `amountXaf` pour un dépôt seulement ; le montant d'une prestation est celui du serveur. Aucun frais pour le client. Avec `credit` ou `earnings`, le paiement est immédiat ; avec Mobile Money, il reste `pending` jusqu'au statut du prestataire. 409 `NOT_PAYABLE`, `INSUFFICIENT_CREDIT` ou `CREDIT_LIMIT` ; 429 `TOO_MANY_PAYMENT_REQUESTS` avec `Retry-After` (K75). |
| `GET /api/v1/payments/{id}` | Le payeur | État : `pending`, `succeeded`, `failed` ou `review`. `applied` indique si la prestation a été confirmée. Un paiement `pending` est relu chez le prestataire avant la réponse. |
| `GET /api/v1/wallet` | Chacun | Soldes des deux poches (`creditXaf`, `earningsXaf`) et 50 derniers mouvements avec leur poche : dépôt, paiement de prestation, règlement, bonus de parrainage (`referral_bonus`, affiché « Bonus de parrainage » avec seulement le montant et la date, jamais la course ni le filleul ; depuis le 6 décembre 2026, la date est le jour seulement, à minuit heure de Douala, jamais l'heure, pour qu'un filleul ne soit pas reconnu à l'heure de sa course ; depuis M4, c'est le minuit du versement, K22), bonus repris (`referral_bonus_reversal`, depuis le 6 décembre 2026 : débit des gains d'un parrain après le remboursement total d'une course dont le bonus était déjà versé, jamais au-delà de ses gains, K22, daté du jour seulement de la même façon), retrait, retrait annulé. |
| `POST /api/v1/withdrawals` | Chacun | `Idempotency-Key`. Corps `{pocket: credit\|earnings, totalXaf, method, phone}` : `totalXaf` (du minimum réglé par le fondateur, K104, à 200 000 F) est la somme qui quitte la poche, **frais compris** ; la réponse donne `amountXaf` (reçu) et `feeXaf`, dont la somme vaut `totalXaf`. Les applications installées avant le 15 décembre 2026 envoient `amountXaf` (somme reçue, frais en plus) à la place ; les deux champs ensemble, ou aucun, sont refusés (400). Seulement vers le numéro vérifié du compte, sinon 422 `PHONE_NOT_ACCOUNT`. 409 `WITHDRAWALS_PAUSED` pendant un arrêt de sécurité (K34) : rien ne quitte la poche. 503 `WITHDRAWALS_SOON` tant que le prestataire n'a pas activé les retraits d'Ouimoon (K60, K64) : tout reste dans la poche. Un autre envoi refusé tout de suite par le prestataire répond `failed` : tout est déjà rendu. Frais, sur la somme reçue, les mêmes par MTN et par Orange depuis le 30 décembre 2026 : gains 3,7 % + 100 F, crédit 7 % + 210 F (arrondi une fois au franc supérieur) ; ils suivent les tarifs appliqués par le fondateur (K108). `feeXaf`, facultatif avec `totalXaf` : les frais lus à l'écran. S'ils ont augmenté depuis, 409 `WITHDRAWAL_FEE_CHANGED` et rien ne part ; s'ils ont baissé, le retrait part aux nouveaux. |
| `GET /api/v1/wallet/withdrawal-opening` | Chacun | `{state: open\|soon}` : les retraits sont-ils activés chez le prestataire (K60). À part de `/wallet`, dont les applications déjà installées refusent tout champ nouveau. |
| `GET /api/v1/withdrawals/{id}` | Son titulaire | État : `pending`, `succeeded` ou `failed`. Un retrait échoué est rendu entièrement. |
| `GET /api/v1/wallet/withdrawal-minimum` | Chacun | `{minimumXaf}` : le plus petit retrait du moment (K104). À part de `/wallet`, pour la même raison que `withdrawal-opening`. |
| `GET /api/v1/wallet/withdrawal-fees` | Chacun | `{pockets: {earnings, credit}}`, chacune `{"cm.mtn", "cm.orange"}` avec `{perMille, fixedXaf}` : ce que coûte un retrait en ce moment, sur la somme reçue (K108). |
| `POST /api/v1/payment-notifications` | Le prestataire | Sans session. Fapshi : secret exact dans `x-wh-secret` (Notch Pay : signature HMAC-SHA256 dans `x-notch-signature`), sinon 401. Répond 204 ; la notification déclenche seulement une relecture du statut. |

### K34 - Finance de l'administration (R14)

Les routes sont réservées à la fonction FINANCE, en session d'administration. Elles ne sont pas assemblées par défaut (503). Aucune identité ni aucun numéro n'est affiché.

| Route | Rôle |
|---|---|
| `GET /api/v1/admin/finance/overview` | Totaux du registre (crédits, gains, garde, retraits en route, recettes) et montant attendu chez le prestataire, qui en est la somme exacte ; nombre de cas à régler. |
| `GET /api/v1/admin/finance/cases` | Paiements dont le montant ne correspond pas, et paiements ou retraits sans statut final depuis une heure. |
| `GET /api/v1/admin/finance/provider-balance` | Jauge du solde chez le prestataire actif : `{provider, supported, fresh, availableXaf, pendingXaf, frozenXaf, frozen, referenceXaf, referenceAt, readAt, percent, low}`. Le prestataire est lu au plus une fois par minute, une lecture à la fois, et pas avant 30 s après un échec. `fresh` est faux quand il ne répond pas et que la dernière lecture est rendue. `percent` vaut le disponible divisé par le départ (plafonné à 999), ou `null` sans départ. `low` est vrai sous 20 % ou si le compte est bloqué. Une jauge par prestataire. |
| `POST /api/v1/admin/finance/provider-balance/resets` | Corps `{reasonCode}`. Le dernier solde lu devient le nouveau départ s'il est au-dessus de zéro et lu depuis moins d'une minute ; sinon 404. Inscrit au journal (`PROVIDER_GAUGE_RESET`, avec le prestataire et le montant retenu). Le redemander ne change rien et n'écrit rien de plus. |
| `POST /api/v1/admin/payments/{id}/resolutions` | Corps `{outcome: received\|not_received, receivedXaf, reasonCode}`. Après vérification dans le tableau de bord du prestataire, le montant réellement reçu (au plus le montant demandé) va au crédit du payeur. Une seule fois, inscrit au journal avec le montant ; jamais sur son propre argent. **Depuis le 15 décembre 2026**, le serveur relit aussi le statut chez le prestataire : 409 `PROVIDER_DISAGREES` si celui-ci dit que le paiement a échoué ou qu'il a reçu moins (même pour le super administrateur), ou si un paiement bien reçu est déclaré non reçu (sauf par le super administrateur) ; 409 `PROVIDER_UNCONFIRMED` si quelqu'un d'autre que le super administrateur règle un paiement dont le prestataire ne dit rien de final, ou déclare reçu un paiement dont il ne donne pas le montant. |
| `POST /api/v1/admin/withdrawals/{id}/resolutions` | Corps `{outcome: sent\|not_sent, reasonCode}`. « Envoyé » clôt le retrait ; « pas envoyé » rend tout, frais compris. Même relecture : 409 `PROVIDER_DISAGREES` si le prestataire dit le contraire (pour tous), 409 `PROVIDER_UNCONFIRMED` s'il ne dit rien de final (sauf pour le super administrateur). |
| `GET /api/v1/admin/finance/controls` | Depuis le 16 décembre 2026 : ce que les contrôles de l'argent ont trouvé. `{withdrawalsPaused, historyCheckedAt, historyLines, alarms, forgedXaf, forgedPockets, lastAlarm, comparable, comparedAt, comparedOperations, comparisonLate, gaps, openGaps, running, mayDecide}`. `alarms` (50 au plus, vide si rien n'est arrêté) : `{id, reason, raisedAt, entryId, amountXaf, pocket, entryAt}`, où `pocket` vaut `credit`, `earnings` ou `other`, jamais le compte de la personne. `forgedXaf` et `forgedPockets` : le total apporté par ces lignes et le nombre de comptes touchés (0 si rien n'est arrêté ; juste après un redémarrage, seulement celui des alertes déjà inscrites). `lastAlarm` : le numéro de la dernière alerte, en texte. `gaps` (les 100 plus récents) : `{id, kind, itemKind, itemId, reference, oursXaf, theirsXaf, occurredAt, foundAt}`. |
| `POST /api/v1/admin/finance/controls/runs` | Corps `{}`. Demande un contrôle tout de suite ; le serveur le commence dans les 30 secondes. Le demander deux fois ne le lance qu'une fois. |
| `POST /api/v1/admin/finance/controls/reopenings` | **Super administrateur seulement** (HABILITATIONS). Corps `{lines: undo\|keep, forgedXaf, lastAlarm, reasonCode}`, où `forgedXaf` et `lastAlarm` sont la somme et la dernière alerte lues à l'écran, en texte. Rouvre les retraits après une alerte : `undo` annule les lignes douteuses par une ligne contraire, `keep` les garde. Rien n'est effacé. L'administration ne propose aucun choix d'avance et montre le total avant de valider. Inscrit au journal (`WITHDRAWALS_REOPENED`), et un e-mail « Les retraits sont rouverts » part au super administrateur, quelle que soit la personne. 409 `AMOUNT_CHANGED` si une autre somme ou une autre alerte attend, ou si le passé a encore changé : rien n'est décidé, la page est à relire. 404 si rien n'était arrêté. |
| `POST /api/v1/admin/finance/gaps/{id}/closings` | **Super administrateur seulement.** Corps `{reasonCode}`. Retire de la liste un écart vérifié ; aucun solde ne change et l'écart ne revient pas. Inscrit au journal (`PROVIDER_GAP_CLOSED`). 404 s'il est déjà classé. |

**Contrôles de l'argent** (16 décembre 2026, « verifie que tu as rendu impossible une trafication des chiffres sur le comptes des personnes », puis « Alerte, blocage si fraude ») :
- chaque ligne du registre porte un sceau calculé par le serveur avec une clé qui n'est pas dans la base. Une ligne ajoutée ou modifiée sans passer par l'application n'a pas le bon sceau : elle ne compte dans aucun solde qu'on peut dépenser ou retirer ;
- le serveur écrit ses lignes d'argent à partir d'autres tables. Les chiffres et les droits qu'il y lit portent aussi un sceau, vérifié avant tout mouvement : paiement et référence du prestataire, prix et part d'une course, place et voyage, bonus et parrain, offre, demande de remboursement, numéro de retrait, adresse e-mail, droits, postes, invitations, comptes, mots de passe, connexions Google, sessions, appareils de l'administration, comparaisons et écarts classés. L'abonnement coûte toujours le prix des règles, et une offre ne paie jamais plus que les budgets décidés ni plus de courses par client que prévu, quoi que disent ses compteurs. Un remboursement déjà donné est relu dans le registre. Une ligne sans son sceau ne verse rien, n'ouvre rien et n'est jamais remboursée ;
- un code par e-mail ne vaut que pour le compte, l'adresse et le numéro pour lesquels il a été fait. Les essais faux sont aussi comptés par le serveur, en dehors de la base ;
- chaque heure, et à 3 h 30 (heure de Douala) avec un point de contrôle enregistré, tout le registre est relu. Une ligne douteuse, un passé modifié ou effacé **arrête tous les retraits** (409 `WITHDRAWALS_PAUSED`) jusqu'à la décision du super administrateur, prévenu par e-mail toutes les 3 heures. Si l'alerte ne peut pas être écrite, les retraits s'arrêtent quand même et elle est écrite dès que possible. Les courses et les paiements continuent. Un retrait est aussi refusé tout de suite si la poche concernée contient une ligne douteuse ;
- chaque nuit, les opérations de SasPay (3 jours, 30 la première fois, l'heure en cours exclue) sont comparées dans les deux sens avec les paiements, les retraits et le registre. Chaque écart est relu chez SasPay avant d'être noté, une seule fois, puis annoncé au super administrateur par e-mail. Un écart n'arrête rien et ne change aucun solde. Types : `UNKNOWN_IN`, `UNKNOWN_OUT`, `RECEIVED_NOT_CREDITED`, `CREDITED_NOT_RECEIVED`, `SENT_AND_GIVEN_BACK`, `MARKED_SENT_NOT_SENT`, `AMOUNT_DIFFERS`, `LEDGER_WITHOUT_OPERATION` ;
- si la comparaison échoue, elle est retentée toutes les 15 minutes ; après 49 heures sans réussite, le super administrateur est prévenu une fois par jour ;
- sur le serveur, le compte de la base utilisé par l'application peut seulement lire et ajouter dans le registre, ses sceaux, ses points de contrôle, les comparaisons et le journal des actions, jamais modifier ni effacer, ni choisir le numéro d'une ligne (`tools/serveur/preparer-base.sh`). Pannes et reprise : [la base protégée](../mise-en-ligne/base_protegee.md) ;
- **pour les migrations à venir** : ne jamais ajouter de ligne dans une table scellée ; elle n'aurait pas de sceau.

### K40 - Connexion avec Google et moyens de connexion (A01, A04)

3 décembre 2026, demande du fondateur : chacun peut se connecter avec son compte Google. Le serveur vérifie lui-même le jeton d'identité Google (signature RS256 avec les clés publiées par Google, émetteur `accounts.google.com`, audience égale à un identifiant client OAuth d'Ouimoon, jeton récent). Il ne garde que l'identifiant Google du compte (`sub`), haché : ni e-mail, ni nom, ni photo. Un jeton ne sert qu'une fois. Sans `WAKA_GOOGLE_OAUTH_CLIENT_IDS`, ces adresses répondent 503 et la connexion par numéro reste la seule.

| Adresse | Contrat |
|---|---|
| `POST /api/v1/auth/google-sessions` | Corps `{idToken, clientInstanceRef}`, sans clé de reprise. Ouvre la même session qu'un code SMS (même réponse). Le premier passage crée le compte. 401 si Google ne confirme pas le jeton. |
| `GET /api/v1/me/sign-in-methods` | `{phone, google, googleAvailable}` : les moyens de connexion du compte, et si la connexion Google est configurée. |
| `POST /api/v1/me/google-links` | Corps `{idToken}`. Associe le compte Google au compte connecté : 204. 409 si ce compte Google ouvre déjà un autre compte ; 422 si ce compte a déjà un compte Google. |
| `POST /api/v1/me/phone-links` | Corps `{challengeId, phoneNumber, code}` avec `Idempotency-Key`, après un code SMS demandé comme pour la connexion. Ajoute le numéro : 204. 409 si ce numéro ouvre déjà un autre compte ; 422 si ce compte a déjà un autre numéro. |

Un compte a toujours au moins un moyen de connexion (contrainte de la base). Un compte ouvert par Google n'a pas de numéro : un retrait Mobile Money y est refusé (`PHONE_NOT_ACCOUNT`) jusqu'à l'ajout du numéro. L'administration garde son second facteur : après Google, le code de l'application d'authentification est toujours demandé.

### K41 - Compte par e-mail et mot de passe, numéro de retrait par code e-mail (A01, A04)

4 décembre 2026, décisions du fondateur : « je ne veux plus la création par numéro mais uniquement par adresse mail avec mot de passe », la connexion Google reste, et un code par e-mail quand il le faut (inscription et mot de passe oublié). Le numéro de retrait ne passe plus par un SMS : il se confirme par un code envoyé à l'adresse du compte. Les e-mails partent par Cloudflare Email Service (offre Workers payante, au moins 5 $ par mois, 3 000 e-mails inclus). Sans `WAKA_CLOUDFLARE_EMAIL_TOKEN` et `WAKA_CLOUDFLARE_ACCOUNT_ID`, les adresses qui envoient un code répondent 503 ; la connexion Google marche quand même.

| Adresse | Contrat |
|---|---|
| `POST /api/v1/auth/email-signups` | Corps `{email, password, clientInstanceRef}`. 202 `{signupId}` : un code à 6 chiffres part à l'adresse. Si l'adresse a déjà un compte, la réponse est la même et l'e-mail dit « tu as déjà un compte ». 422 mot de passe refusé. |
| `POST /api/v1/auth/email-signups/{signupId}/verifications` | Corps `{code, clientInstanceRef}`. 200 : la même session qu'une connexion Google ; le compte est créé. 401 code faux, périmé ou déjà servi. 409 l'adresse a été prise entre-temps. |
| `POST /api/v1/auth/email-sessions` | Corps `{email, password, clientInstanceRef}`. 200 session. 401 adresse ou mot de passe faux, sans dire lequel. 429 après 10 échecs en 15 minutes pour cette adresse. |
| `POST /api/v1/auth/password-resets` | Corps `{email, clientInstanceRef}`. 202 `{resetId}`, la même réponse pour une adresse inconnue : elle reçoit un e-mail sans code qui dit qu'aucun compte n'utilise cette adresse ; les autres codes en attente pour l'adresse cessent de servir après le changement. |
| `POST /api/v1/auth/password-resets/{resetId}/verifications` | Corps `{code, password, clientInstanceRef}`. 200 session ; toutes les autres sessions du compte se ferment. 422 mot de passe refusé (le code reste valable). Un compte ouvert par Google s'en sert pour choisir un mot de passe. |
| `POST /api/v1/me/payout-number-codes` | Session et `X-Waka-Client-Instance`. Corps `{phoneNumber}`. 202 `{codeId}` : le code part à l'adresse du compte. 409 le numéro appartient à un autre compte, ou le compte n'a pas d'adresse. |
| `POST /api/v1/me/payout-number-codes/{codeId}/verifications` | Corps `{code}`. 204 : les retraits vont désormais à ce numéro. Un e-mail prévient du changement. |
| `GET /api/v1/me/sign-in-methods` | `{phone, google, googleAvailable, email, password}` : `phone` est le numéro de retrait. |

Règles : l'adresse est gardée chiffrée (pour envoyer les codes) avec une valeur de recherche à clé ; le mot de passe seulement sous forme d'empreinte lente salée (PBKDF2-HMAC-SHA256, 600 000 tours). Mot de passe : 10 à 128 caractères, au moins 4 caractères différents, ni l'adresse, ni un mot de passe très courant. Codes : 6 chiffres, 15 minutes, 5 essais, 5 codes par adresse, par heure et par type (inscription, mot de passe, numéro de retrait) ; au plus quelques empreintes lentes calculées à la fois ; codes et échecs anciens effacés au fil de l'eau. Les codes sont liés à l'appareil qui les a demandés. Limites en plus (simulation du 5 décembre 2026, E8 : beaucoup de téléphones partagent la même adresse IP de l'opérateur), pour chaque famille séparément (inscription, y compris `POST /api/v1/auth/email-accounts` ; mot de passe ; numéro de retrait ; suppression du compte, K46) : 10 demandes par appareil (`clientInstanceRef` ou `X-Waka-Client-Instance`, dont seule une empreinte à clé est gardée) par 15 minutes et 30 par jour, puis, en filet, 60 par adresse IP par 15 minutes et 600 par jour. Tout le service envoie au plus 200 e-mails de code ou de demande par heure et 1 000 par jour, valeurs prudentes en attendant l'accord du fondateur sur le coût d'envoi (les rappels gardent leur propre plafond). Revue du 6 décembre 2026 (M1) : une même adresse IP n'envoie au plus que 10 % de ce budget par heure (20 e-mails) ; 10 % du budget (20 par heure, 100 par jour) est gardé pour les codes de suppression du compte (K46), qui ne comptent pas dans la part d'une adresse IP, et les autres e-mails s'arrêtent à 180 par heure et 900 par jour. M2 : `payout-number-codes` et les codes de suppression vérifient la session avant de compter l'appareil ou l'adresse IP ; une session inventée ne consomme aucune limite. M3 : la vérification d'un code d'inscription, la connexion par mot de passe et la vérification d'un code de mot de passe ont aussi leurs limites, chacune séparément : 20 essais par appareil par 15 minutes et 60 par jour, 120 par adresse IP par 15 minutes et 1 200 par jour (429 `RATE_LIMITED` avec `Retry-After`). Seconde revue du 6 décembre 2026 : M-1, les codes de suppression d'une même adresse IP sont au plus 5 par heure, à part de ses 20 e-mails ordinaires, et seule une adresse vérifiée puise dans la réserve (sinon le code compte comme un e-mail ordinaire) ; L-4, une connexion ou une vérification de code réussie rend ce qu'elle avait compté par adresse IP, et la connexion par mot de passe compte par adresse IP et adresse e-mail (seule une empreinte à clé de l'adresse e-mail est gardée en mémoire), 120 par 15 minutes et 1 200 par jour, avec un plafond de 600 par 15 minutes pour une adresse IP toutes adresses e-mail confondues ; le proxy local est reconnu sous toutes ses écritures (`::ffff:127.0.0.1`, `0:0:0:0:0:0:0:1`). Chaque 429 de ces routes porte `Retry-After` en secondes (au moins 1) avec le même corps problem+json ; le filtre par adresse IP des connexions et des vérifications de code (30 par 15 minutes, 200 par jour) aussi. Les compteurs par appareil, par adresse IP et pour tout le service sont gardés en mémoire (au plus 50 000 clés par compteur ; au-delà, depuis le 6 décembre 2026, ce sont les clés les moins utilisées, puis les plus anciennes, qui sont oubliées, jamais toutes à la fois) : un redémarrage les remet à zéro, les 5 codes par adresse e-mail et par heure restent comptés en base. Les limites des codes SMS ne changent pas. Les routes de code SMS (`phone-challenges`, `phone-links`) répondent 503.

Google : une adresse que Google déclare vérifiée ouvre le compte de la même adresse (il est alors relié), et un nouveau compte Google garde son adresse. Administration : tant qu'aucune habilitation n'existe, seul le compte dont l'adresse vérifiée est celle du fondateur (`WAKA_FOUNDER_EMAIL`, configuration privée du serveur, jamais dans Git) reçoit toutes les fonctions au premier enrôlement ; le code de l'application d'authentification reste toujours demandé.

### K42 - Postes de l'équipe et invitations par e-mail (A01)

4 décembre 2026, décisions du fondateur : des postes avec un niveau responsable ou membre, dont un « Administrateur suppléant » ; des invitations par adresse e-mail ; une page Équipe ; le fondateur (super administrateur) garde toutes les fonctions, y compris celles ajoutées plus tard ; le code à 6 chiffres reste obligatoire pour tout le monde (« vas'y code pour tous »). Nouvelles fonctions : `TEAM` (gérer l'équipe), `STATISTICS` et `MEDIA` (outils à venir).

| Poste | Fonctions | Qui peut le donner |
|---|---|---|
| `SUPPLEANT` (responsable seulement) | toutes les fonctions sauf `HABILITATIONS`, depuis K106 (30 décembre 2026) ; avant : `ADMISSION`, `ASSISTANCE`, `PRIVACY`, `AUDIT`, `TEAM`, `STATISTICS`, `MEDIA` | le super administrateur seul |
| `FINANCES`, `AUDITEUR` | `FINANCE` ; `AUDIT` | le super administrateur seul |
| `RH` | `TEAM` | le super administrateur, le suppléant ; un responsable RH donne aussi un poste RH membre |
| `EXAMINATEUR` | `ADMISSION` | responsable : le super administrateur seul ; membre : le super administrateur ou un responsable examinateur. Ni les RH, ni le suppléant (décision du fondateur du 5 décembre 2026, « Vous, puis le chef examinateur ») |
| `SERVICE_CLIENT`, `MARKETING`, `PUBLICITAIRE`, `DESIGNER`, `GRAPHISTE` | `ASSISTANCE` ; `STATISTICS` ; `STATISTICS` et `MEDIA` ; `MEDIA` ; `MEDIA` | le super administrateur, le suppléant, un responsable RH ; un membre RH donne le niveau membre ; le responsable d'un service donne le niveau membre de son service |

Le niveau responsable ajoute `TEAM`. Personne n'agit sur soi-même ni sur le super administrateur ; un membre ne gère personne. Changer ou retirer un examinateur suit la même règle que le nommer, dans les deux sens (vers ou depuis le poste) : un responsable RH ou le suppléant voit les examinateurs mais ne les gère pas. Les examinateurs déjà nommés restent en place ; une invitation à un poste d'examinateur envoyée avant cette règle par les RH ou le suppléant est annulée à l'acceptation (`INVITER_RIGHTS`).

| Adresse | Contrat |
|---|---|
| `GET /api/v1/admin/team` | Session client, session d'administration et `TEAM`. `{members, invitations, assignable}` : les personnes visibles (le super administrateur et toute l'équipe pour le suppléant et les RH, son seul service pour un responsable), les invitations en attente, les postes que l'on peut donner. Revue 5 (6 décembre 2026, L7) : chaque membre porte `emailBudgetGrantId`, une chaîne (identifiant UUID en minuscules, le même type que `grantId` de `GET /api/v1/admin/grants`) ou `null` : l'habilitation directe active `EMAIL_BUDGET` du membre ; renseigné seulement quand le lecteur est le super administrateur (le seul qui donne et retire cette fonction), toujours `null` sur la ligne du super administrateur. |
| `POST /api/v1/admin/team/invitations` | Corps `{email, post, level}`. 201 l'invitation. 403 `POST_NOT_ALLOWED`, 409 `ALREADY_IN_TEAM` ou `ALREADY_INVITED`, 429 `TOO_MANY_INVITATIONS`, 503 si l'e-mail ne part pas (l'invitation est alors annulée). |
| `POST /api/v1/admin/team/invitations/{id}/cancellations` | 200 ; répéter ne change rien. 404 pour une invitation hors de son périmètre. |
| `POST /api/v1/admin/team/members/{accountId}/post-changes` | Corps `{post, level}`. 200 ; les fonctions de l'ancien poste qui ne servent plus sont retirées. 403 sur soi-même, sur le super administrateur ou hors de ses droits ; 404 hors de son périmètre. |
| `POST /api/v1/admin/team/members/{accountId}/removals` | 200 ; toutes les fonctions de la personne retirées dans la même transaction : celles du poste et (revue 5, 6 décembre 2026, M1) celles données directement par les habilitations, comme `EMAIL_BUDGET`, avec le motif `TEAM_REMOVAL` et une ligne `ADMIN_REVOKE` au journal pour chacune ; ses sessions d'administration toujours fermées et son application d'authentification effacée (une nouvelle invitation demandera un nouvel enrôlement) ; invitations envoyées par la personne annulées. |

Règles : l'invitation est liée à l'adresse (valeur de recherche à clé, adresse chiffrée), vaut 7 jours, une seule en attente par adresse, 2 au plus par adresse et par jour, 20 par personne et par jour, 30 en attente par personne, 100 en attente en tout. L'e-mail ne contient ni lien ni code. Au moment de l'acceptation, le serveur vérifie que la personne qui a invité peut encore donner ce poste ; sinon l'invitation est annulée (`INVITER_RIGHTS`). Les motifs `POST_…` et `SUPER_ADMIN_ALL` sont refusés sur la page des habilitations. La personne crée son compte Ouimoon avec cette adresse, se connecte à l'administration, et reçoit son poste au moment de l'enrôlement ou de la connexion si son adresse vérifiée correspond et qu'elle n'a encore aucune fonction ; le code de l'application d'authentification reste exigé avant toute session d'administration. Les fonctions données par un poste portent le motif `POST_<POSTE>` et le nom de la personne qui a invité ; chaque invitation, acceptation, annulation, changement et retrait est inscrit au journal. À chaque connexion, le super administrateur reçoit les fonctions qui lui manqueraient (motif `SUPER_ADMIN_ALL`).

6 décembre 2026 (E6, migration V53), les outils de `STATISTICS` et `MEDIA` ; sans la fonction, 403 `ACTION_NOT_ALLOWED` sur chaque route. `GET /api/v1/admin/statistics?days=7|30|90` (`STATISTICS`, exactement ce paramètre, sinon 400) : `{days, from, to, totals: {newAccounts, newDriverApplications, approvedDrivers, ridesFinished, voyageSeatsBoarded, activeClients, referralLinks, offersUsed}, series: [{day, newAccounts, ridesFinished, voyageSeatsBoarded, activeClients}]}`, en jours calendaires de Douala, aujourd'hui compris, `series` d'exactement `days` jours, des plus anciens aux plus récents, avec des zéros les jours vides ; la réponse de chaque période est gardée 60 secondes en mémoire, la même pour tous les titulaires, les droits restant vérifiés à chaque appel ; des nombres seulement, jamais un nom, un identifiant, un lieu ou un montant (un changement de catégorie d'un chauffeur déjà admis ne compte ni comme dossier ni comme chauffeur admis). Médiathèque (`MEDIA`, partagée entre tous ses titulaires) : `GET /api/v1/admin/media`, 500 fichiers au plus, les plus récents d'abord, `{id, name, contentType, sizeBytes, width, height, uploadedBy, uploadedAt, mine}` (`width` et `height` à `null` pour un PDF, `uploadedBy` : le poste de la personne qui a envoyé le fichier, nommé comme sur la page Équipe, par exemple « Publicité » ou « Design (responsable) », « Suppléant », « Fondateur » pour le super administrateur, « Ancien membre » une fois le poste quitté ; jamais une adresse ni un identifiant) ; `POST /api/v1/admin/media` en multipart/form-data avec exactement les parties `file` et `name` (1 à 80 caractères, espaces autour retirés, sans caractère de contrôle ni de sens d'écriture, sinon 400) et `Idempotency-Key` (même clé, même nom et mêmes octets : 200 et le même fichier ; sinon 409 `IDEMPOTENCY_KEY_REUSED`), 201 le fichier. PNG et JPEG sont reconnus à leurs premiers octets, jamais à l'extension ni au type annoncé : une seule image, au plus 8 000 pixels de côté, 17,5 millions de pixels (une page A3 à 300 dpi en compte 17,4) et 70 Mo une fois décodée (sinon 422 `IMAGE_TOO_BIG`), réécrits par le serveur sans aucune métadonnée (ni position ni appareil), le PNG avec sa transparence, le JPEG en qualité 0,9 ; un PDF commence par `%PDF-` et reste tel quel, sauf s'il nomme une action, un script, un fichier joint, un média riche, un formulaire ou un chiffrement (`/JavaScript`, `/JS`, `/Launch`, `/EmbeddedFile`, `/EmbeddedFiles`, `/RichMedia`, `/XFA`, `/AA`, `/Encrypt`, `/SubmitForm`, `/ImportData`, `/GoToE`, `/GoToR`, aussi écrits avec des `#xx` ; `/JS` et `/AA` ne comptent pas dans les données d'un flux, où le hasard les produit) : 415 `UNSUPPORTED_MEDIA` ; un nom caché dans un flux compressé reste invisible, c'est un renforcement et non une garantie. Tout autre fichier, ou un fichier qui en cache un autre : 415 `UNSUPPORTED_MEDIA` ; plus de 10 Mio d'octets reçus, ou réécrits : 413 `MEDIA_TOO_LARGE`, y compris quand Spring refuse la requête avant la route ; 50 envois par agent et par jour de Douala, fichiers supprimés compris : 429 `TOO_MANY_REQUESTS` avec `Retry-After` jusqu'à minuit à Douala ; 2 Gio pour toute la médiathèque : 507 `MEDIA_LIBRARY_FULL` (réglables par `waka.media.uploads-per-day` et `waka.media.total-bytes`, vérifiés à nouveau dans la transaction de l'enregistrement, sous verrou) ; une conversion d'image à la fois, 503 après 10 secondes d'attente ou si la mémoire manque pendant la conversion. `GET /api/v1/admin/media/{id}/content` : toujours un téléchargement, `Content-Disposition: attachment` avec un nom sûr en ASCII, `X-Content-Type-Options: nosniff`, `Content-Security-Policy: default-src 'none'; sandbox`, `Cache-Control: private, no-store` ; 404 `RESOURCE_NOT_FOUND` si inconnu, supprimé ou absent du stockage (une suppression passée entre-temps, par exemple). `DELETE /api/v1/admin/media/{id}` : la personne qui a envoyé le fichier, un responsable dont le poste a `MEDIA`, le suppléant et le super administrateur ; 403 `POST_NOT_ALLOWED` pour les autres titulaires de `MEDIA` ; 204, les octets quittent le stockage après l'enregistrement. Les fichiers sont chiffrés dans le stockage privé, comme les pièces des chauffeurs ; chaque envoi et chaque suppression est inscrit au journal, sans le nom du fichier. 6 décembre 2026 (seconde revue L2) : la médiathèque a son propre dossier (`medias`, dans le dossier des fichiers privés) et ses propres clés ; chaque heure, une tâche y efface, et seulement là, les fichiers qu'aucun enregistrement vivant ne nomme et les écritures interrompues (`.tmp`), une fois vieux d'une heure, et tout de suite les octets d'un fichier déjà supprimé ; les pièces des chauffeurs et les photos des véhicules ne sont jamais touchées.

### K46 - Suppression du compte (A05)

5 décembre 2026, décisions du fondateur : la suppression du compte se fait dans l'application (Google Play l'exige) ; le compte est d'abord fermé (« Retirer d'abord »), puis supprimé après 30 jours ; se reconnecter avant annule la suppression. Une demande reçue par e-mail se prouve par un code envoyé à l'adresse du compte (« Code envoyé au compte »). La page publique `supprimer-mon-compte.html` explique les deux chemins.

| Adresse | Contrat |
|---|---|
| `GET /api/v1/me/account-deletion` | Session et `X-Waka-Client-Instance`. 200 `{creditXaf, earningsXaf, blocker, renounceNeeded, delayDays, withdrawFirstXaf}` : `blocker` vaut `null` ou ce qu'il faut terminer d'abord. |
| `POST /api/v1/me/account-deletion-codes` | Corps `{}`. 202 `{codeId}` : un code à 6 chiffres part à l'adresse du compte. 409 `{code}` avec le blocage, ou `NO_EMAIL` ; 429 `TOO_MANY_ATTEMPTS` avec `Retry-After` en secondes (10 demandes par appareil par 15 minutes et 30 par jour, 60 et 600 par adresse IP, 5 codes par heure pour l'adresse du compte, budget d'e-mails du service : K41) ; depuis le 6 décembre 2026, la session est vérifiée avant ces limites (401 sans rien compter), et ces codes ont leur réserve dans le budget d'e-mails (K41) ; 6 décembre 2026 (seconde revue M-1) : cette réserve ne sert qu'à un compte dont l'adresse est vérifiée, au plus 5 codes de suppression par heure pour une même adresse IP (IPv6 comptée par /64), à part de sa part ordinaire ; pour une adresse jamais vérifiée, le code est un e-mail ordinaire (part de l'adresse IP et budget ordinaire) et la suppression reste possible ; 409 `PAYMENT_DISPUTE_OPEN` comme les autres blocages ; 503 sans service d'e-mail. |
| `POST /api/v1/me/account-deletion-codes/{codeId}/verifications` | Corps `{code, renounceXaf}` : `renounceXaf` est le solde affiché auquel la personne renonce, en chiffres, `"0"` sans solde. 200 `{dueAt}` : le compte est fermé et toutes ses sessions se terminent. 422 `WRONG_CODE` ; 409 `{code}` avec le blocage, ou `RENOUNCE_REQUIRED` quand le solde n'est plus celui auquel on renonce (le relire). |
| `POST /api/v1/admin/email-deletions` | Session client, session d'administration et `PRIVACY`. Corps `{email}`. 202 `{requestId, expiresAt}` : un code à 6 chiffres, valable 3 jours, part à cette adresse, avec le petit solde restant s'il y en a un (renvoyer le code vaut renoncement à ce montant exact) ; si aucun compte ne l'utilise, l'adresse reçoit un e-mail sans code qui le dit. La réponse est la même dans les deux cas. 400 adresse invalide ; 429 `TOO_MANY_REQUESTS` ; 503 si l'e-mail ne part pas. |
| `POST /api/v1/admin/email-deletions/{requestId}/verifications` | Corps `{code}` : l'agent ne saisit jamais de montant. 200 `{state, blocker, leftXaf, dueAt}` : `CLOSED` (compte fermé maintenant) ou `ALREADY_CLOSING`, avec la date de suppression ; `WAITING` avec ce qui passe d'abord, comme dans l'application, et le solde restant pour `RENOUNCE_REQUIRED` (le solde n'est plus celui écrit dans l'e-mail du code : envoyer un nouveau code) et `MONEY_TO_WITHDRAW` seulement ; le code reste valable pour l'essai suivant. 422 `WRONG_CODE`, aussi pour tout code donné sur une adresse sans compte (aucun code n'existe alors) et quand le compte n'utilise plus l'adresse où le code est parti ; 404 pour la demande d'un autre agent, pour son propre compte ou pour un compte déjà supprimé. |

Blocages : `STAFF` (membre de l'équipe : le fondateur retire d'abord ses fonctions), `RIDE_IN_PROGRESS`, `VOYAGE_AHEAD` (y compris un départ de moins de 2 jours, une place payée pas encore réglée ou des passagers à régler), `PAYMENT_IN_PROGRESS` (paiement en attente ou en examen, retrait en cours, remboursement en attente de la finance pour le client et pour le chauffeur mis en cause, K47), `PAYMENT_DISPUTE_OPEN` (6 décembre 2026, seconde revue M-2 : le compte est le chauffeur d'une course ou d'une place de voyage dont le paiement est contesté et encore examiné par l'assistance, incident `payment` ouvert ou contesté de nouveau ; il attend la décision ; le client, lui, n'est pas retenu ; renvoyé par `GET /api/v1/me/account-deletion`, en 409 par les routes des codes de suppression et, pour une demande par e-mail, en `WAITING`, exactement comme `DEBT_TO_SETTLE`), `DEBT_TO_SETTLE` (6 décembre 2026, seconde revue R2 : un solde négatif dans le crédit ou dans les gains, par exemple une somme reprise sur les gains d'un chauffeur pour un litige ; la dette se règle d'abord), `MONEY_TO_WITHDRAW` (un solde retirable : au moins 2 000 F plus les frais du plus petit retrait, dans le crédit ou dans les gains), `RENOUNCE_REQUIRED`, `SUSPENDED`. Un petit solde n'est abandonné que si la personne y renonce au montant exact ; il reste dans les comptes, sous son propre journal.

Règles : à la fermeture, sessions terminées, téléphone de notifications et zone d'alerte effacés, demandes de voyage annulées ; un e-mail donne la date de suppression. Après 30 jours, la tâche d'effacement retire l'adresse, l'empreinte du mot de passe, les liens de connexion, les codes et le nom ; elle attend (`MONEY_ADDED`, `PAYMENT_PENDING`, et depuis le 6 décembre 2026 `DEBT_TO_SETTLE` et `PAYMENT_DISPUTE_OPEN`) si de l'argent est arrivé, si un paiement est encore en attente chez l'opérateur ou si un solde est devenu négatif après la fermeture ; le compte reste alors en cours de suppression et ses soldes ne changent pas. Ce qui reste ensuite (sans nom ni adresse) et sa durée de conservation reste à décider (A04). Demande par e-mail : seules des empreintes à clé de l'adresse et du code sont gardées, jamais l'adresse ; 5 essais par code et 10 pour toutes les demandes en cours d'une même adresse ; 3 demandes par adresse et 20 par agent, par jour ; seul l'agent qui a envoyé le code peut finir la demande, et jamais pour son propre compte. La fermeture crée une demande sur les données clôturée « traitée » (motif `EMAIL_CODE`, reçue à la date de la demande) ; chaque envoi, code faux, attente et fermeture est inscrit au journal. Les demandes jamais terminées sont effacées un jour après leur fin de validité, les autres avec le compte.

### K47 - Incidents des courses en ville, contestations de paiement et remboursements (E1, E5)

5 décembre 2026, décisions du fondateur après la simulation à 100 agents : un problème se signale aussi sur une course en ville ; une contestation de paiement a ses propres règles ; un remboursement décidé par l'assistance n'est versé que par la finance. Migration V51. Ces routes ne sont pas assemblées par défaut (503), comme K30.

**Signaler un problème** (`POST /api/v1/incidents`, K30). `reservationKind` : `voyage` (par défaut, pour les applications d'avant E1) ou `ride`. Une réservation inconnue, d'un autre compte ou de l'autre sorte répond 404 `RESOURCE_NOT_FOUND`. Si le déclarant a déjà un incident de la même classe sur cette réservation : 200 avec cet incident et `existing: true` (sinon `existing: false`). Les deux classes sont la contestation de paiement (`payment`) et tout autre problème (les autres catégories) : depuis le 6 décembre 2026 (seconde revue, R1, migration V52), une personne qui a signalé un problème peut encore contester le paiement de la même réservation, et l'inverse ; un second signalement de la même classe retrouve le premier, quelle que soit sa catégorie.

| Catégorie | Règles, dans cet ordre |
|---|---|
| Toutes sauf `payment` | Seulement une réservation payée (course confirmée, chauffeur arrivé, à bord, terminée ou client absent ; place confirmée, embarquée ou passager absent ; ou annulée et remboursée), sinon 422 `NOT_REPORTABLE`. Jusqu'à 30 jours après la fin, sinon 422 `REPORT_WINDOW_CLOSED`. |
| `payment` (contestation) | 1. Seulement une course terminée ou une place embarquée, sinon 422 `NOT_DISPUTABLE`. 2. Une course en ville : jusqu'à son `disputeUntil` inclus (la fin plus le délai en vigueur quand elle s'est terminée, de 1 à 4 heures, 4 au départ, K49 ; 48 heures pour une course terminée avant V56) ; une place : dans les 48 heures après l'embarquement, inchangé (un délai plus court pourrait finir avant l'arrivée du car). Sinon 422 `DISPUTE_WINDOW_CLOSED`. 3. Au moins 30 caractères, espaces de début et de fin non comptés, sinon 422 `TEXT_TOO_SHORT`. 4. `acknowledged` vaut le booléen JSON `true`, sinon 422 `ACKNOWLEDGEMENT_REQUIRED`. 5. Au plus 3 contestations par compte sur 30 jours glissants, sinon 429 `TOO_MANY_DISPUTES`. |
| Toutes | Au plus 10 signalements par compte sur 24 heures glissantes, toutes catégories confondues, sinon 429 `TOO_MANY_REPORTS`. |

Les 429 portent `Retry-After` : le nombre entier de secondes avant qu'un signalement redevienne possible (au plus 30 jours). `acknowledged` d'un autre type qu'un booléen, ou une sorte inconnue, répond 400.

**Décision de remboursement** (`POST /api/v1/admin/incidents/{id}/decisions`, ASSISTANCE). Avec `decision: refund_review`, `refundXaf` (entier JSON d'au moins 1) et `fault` (`driver` si le chauffeur est en cause, sinon `none`) sont obligatoires ; ils sont refusés (400) avec une autre décision. Le montant ne dépasse jamais ce que le client a payé moins ce qui lui a déjà été rendu (422 `REFUND_TOO_HIGH`). Une réservation encore en cours répond 409 `RESERVATION_NOT_ENDED`. La décision crée une demande `pending` ; une nouvelle décision sur le même incident remplace la demande encore en attente (refusée avec le code `SUPERSEDED`). **Aucun argent ne bouge à cette étape.**

Seconde revue du 6 décembre 2026 (R1 à R4) :
- 422 `REFUND_NOT_ALLOWED` : `refund_review` n'est possible que sur une contestation de paiement (catégorie `payment`). Un autre problème se règle par `no_action`, `driver_warning` ou `account_review` ; l'argent passe par la contestation de paiement de la même réservation.
- 409 `ACCOUNT_NOT_ACTIVE` : le compte du client qui serait remboursé n'est plus actif (en cours de suppression, supprimé ou désactivé). 409 `DRIVER_NOT_ACTIVE` : avec `fault: driver`, le compte du chauffeur mis en cause n'est plus actif. Ces deux refus valent aussi au versement par la finance ; les autres décisions restent possibles.
- Le plafond retire aussi les autres demandes encore en attente sur la même réservation (un autre incident) : deux décisions ne peuvent pas promettre ensemble plus que ce qui reste à rendre.
- Ce que le client a payé (`paidXaf`, ici et dans les listes) est au plus ce que son paiement a réellement fait entrer dans la garde de la réservation au registre ; la part de l'offre de lancement payée par le compte de promotion n'en fait pas partie. Une réservation sans paiement au registre a donc `paidXaf` à 0 et ne peut pas être remboursée.
- Le code `SUPERSEDED` est réservé au serveur : saisi comme `reasonCode` d'une décision (assistance) ou d'un refus (finance), il répond 422 `INVALID_REQUEST`.

| Route | Qui | Rôle |
|---|---|---|
| `GET /api/v1/admin/refunds?state=pending\|approved\|rejected` | FINANCE | Exactement ce paramètre, sinon 400. Liste `{refundId, incidentId, reservationKind, reservationId, amountXaf, fault, state, decidedAt, decidedReasonCode, paidXaf, alreadyRefundedXaf, driverShareXaf, version, settledReasonCode, decisionDueAt}` : montants et codes, jamais de nom ni de téléphone. `decisionDueAt` (6 décembre 2026) : l'échéance de décision de la contestation de paiement qui a demandé ce remboursement, toujours rempli. `driverShareXaf` est ce qui peut encore être repris sur les gains du chauffeur pour cette réservation. `settledReasonCode` (6 décembre 2026) vaut `null` sauf pour une demande refusée : `SUPERSEDED` quand une nouvelle décision l'a remplacée (l'administration affiche « Remplacé par une nouvelle décision »), sinon le code donné par la finance. L'agent ne voit jamais les demandes où il est partie. |
| `POST /api/v1/admin/refunds/{id}/approvals` | FINANCE | Exige `Idempotency-Key`. Corps `{expectedVersion}`. 201 `{refundId, state, amountXaf, driverTakenXaf, revenueTakenXaf, version, idempotentReplay}`, 200 si la même clé est renvoyée. Un seul journal comptable, jamais écrit deux fois : le crédit Ouimoon du client reçoit le montant ; avec `fault: driver`, il est pris sur les gains du chauffeur jusqu'à sa part de cette réservation, le reste sur le revenu d'Ouimoon ; avec `fault: none`, tout sur le revenu d'Ouimoon. Le plafond est revérifié au moment du versement (422 `REFUND_TOO_HIGH`), ainsi que les comptes : 409 `ACCOUNT_NOT_ACTIVE` ou `DRIVER_NOT_ACTIVE` (la demande reste en attente, aucun argent ne bouge). |
| `POST /api/v1/admin/refunds/{id}/rejections` | FINANCE | Exige `Idempotency-Key`. Corps `{expectedVersion, reasonCode, text?}`. 201, ou 200 si la même clé est renvoyée. Aucun argent ne bouge. `reasonCode` ne peut pas valoir `SUPERSEDED` (422 `INVALID_REQUEST`). |

Refus communs : 403 `CONFLICT_OF_INTEREST` si l'agent a pris la décision de remboursement ou est partie ; 409 `ALREADY_DECIDED` pour une demande déjà accordée ou refusée ; 409 `VERSION_CONFLICT` pour une autre version. Les deux actions sont inscrites au journal d'audit (`REFUND_APPROVED` avec `FAULT_DRIVER` ou `FAULT_NONE`, `REFUND_REJECTED`).

Messages de la finance, rôle `finance` dans `GET /api/v1/me/incidents` :

- au client, quand le remboursement est accordé : « Remboursement accordé : X F ajoutés à ton crédit Ouimoon. » ;
- au chauffeur, seulement si une somme est reprise sur ses gains : « X F repris sur tes gains pour ce litige. » ;
- aux deux parties, quand il est refusé : « Remboursement refusé par la finance. » suivi du texte de la finance s'il y en a un.

Une demande en attente bloque la suppression du compte du client, et celle du chauffeur quand il est mis en cause (`PAYMENT_IN_PROGRESS`, K46).

**Taille des messages** (revue 7, H1, 6 décembre 2026 ; choix de l'équipe pour borner les réponses) :
- **Chaque texte** (signalement, réponse, contestation, texte d'une décision, motif d'un refus de la finance) : au plus 1 000 caractères et au plus 2 000 octets UTF-8, sinon 422 `TEXT_TOO_LONG` (au-delà de 1 000 caractères, la réponse était 400 `INVALID_REQUEST`).
- **Chaque incident** : au plus 32 000 octets UTF-8 de texte écrit, répartis par auteur (revue 8, L-1, 6 décembre 2026) : 12 000 pour le client (signalement et réponses), 12 000 pour le chauffeur, 8 000 pour l'équipe (textes des décisions et motifs des refus de la finance). Une part pleine ne fait taire personne d'autre. Un texte qui ferait dépasser la part de son auteur est refusé, 422 `MESSAGE_LIMIT_REACHED` : un signalement ou une réponse d'une partie, le texte d'une décision, le motif d'un refus de la finance. L'assistance peut toujours décider sans texte et la finance refuser sans motif. Ne sont jamais refusées : une contestation (chacune au plus 2 000 octets), et les phrases fixes de la finance.
- **Décisions** : au plus 20 par incident ; la 20e est définitive (voir ci-dessous). Chaque contestation en demande une, donc au plus 19 contestations et 20 demandes de remboursement par incident. Les parties gardent leurs 20 messages chacune, signalement compris ; une contestation n'est jamais refusée par cette limite, seulement par une décision définitive.
- **Pire cas des réponses**, en octets UTF-8, échappement JSON compris (mesuré par `IncidentJsonSizeTest`) : une vue d'incident de l'assistance (élément de liste ou réponse de décision) 136 110 ; la liste de l'assistance (100 éléments) 13 611 101 ; une vue d'une partie 132 492 ; `GET /api/v1/me/incidents` (50 éléments) 6 624 651. Ces bornes, mesurées avec 20 contestations, restent vraies avec la décision définitive : un incident clos par sa 20e décision n'a plus de 20e contestation et reste plus petit, `"decisionFinal":true` compris.

**Décision définitive** (revue 8, M-1, décision du fondateur du 6 décembre 2026, « 20e décision définitive » ; « la personne en charge peut clôturer définitivement aussi, même au bout d'une seule ou de 2 ») ; migration V57 :
- Le corps d'une décision accepte `final` : le booléen JSON `true` clôt l'incident avec cette décision, à n'importe laquelle, même la première ; absent, `null` ou `false`, il ne le clôt pas. Un autre type répond 400. Les droits sont ceux de toute décision : ASSISTANCE seulement, jamais sur un incident où l'agent est partie (403 `CONFLICT_OF_INTEREST`). La même clé envoyée avec et sans `final` n'est pas la même demande (409 `IDEMPOTENCY_KEY_REUSED`).
- La **20e décision est toujours définitive**, même sans `final`.
- Un incident clos reste `decided` et porte `decisionFinal: true` dans toutes ses vues (les deux parties et l'assistance) ; tant qu'il ne l'est pas, le champ est absent. Après lui, une contestation, une réponse et une nouvelle décision répondent **409 `DECISION_FINAL`** ; rien n'est écrit. La finance règle encore la demande de remboursement créée par la décision définitive (accordée ou refusée), et ses phrases s'ajoutent au suivi.
- Journal d'audit : la décision garde son événement `INCIDENT_DECIDED` ; la clôture ajoute `INCIDENT_CLOSED_FINAL` (auteur, motif de la décision, issue `BY_AGENT` si l'agent l'a choisie, `MAX_DECISIONS` pour la 20e).
- **Plus d'argent, le reste oui** (décision du fondateur du 6 décembre 2026, après la seconde relecture) : dès qu'une contestation de paiement d'une réservation est close par une décision définitive, le paiement de cette réservation ne se conteste plus, quelle que soit la partie. Une nouvelle contestation de paiement répond **409 `PAYMENT_DECISION_FINAL`** (rien n'est écrit) ; la personne qui a déjà la sienne la retrouve, close (`existing`). Les autres contestations de paiement de la même réservation se ferment avec elle : déjà décidées, elles sont closes tout de suite (`decisionFinal`, plus de contestation) ; encore ouvertes ou contestées, elles reçoivent une dernière décision, définitive même sans `final` et jamais un remboursement (`refund_review` y répond **409 `PAYMENT_DECISION_FINAL`**, rien n'est écrit ; les parties peuvent encore y répondre avant). Un incident clos répond `DECISION_FINAL` avant tout contrôle de version : le relire ne changerait pas la réponse. Chaque fermeture est inscrite au journal (`INCIDENT_CLOSED_FINAL`, issue `PAYMENT_FINAL`) ; la finance règle encore ce qu'elles ont demandé. Les autres signalements (objet oublié, comportement, sécurité, retard, véhicule, absence contestée, autre) restent possibles pour les deux parties, et une décision définitive sur l'un d'eux ne ferme jamais le paiement. L'application remplace alors « Contester le paiement » par « Le paiement de ce trajet a reçu une décision définitive : il ne peut plus être contesté. Tu peux encore signaler un autre problème. » ; l'administration dit à l'agent quand le serveur a clos la décision pour cette raison, et pourquoi un remboursement y est refusé.
- Ce que la clôture ne change pas (seconde relecture, 6 décembre 2026) : comme toute décision, une décision définitive remplace une demande de remboursement encore en attente d'une décision précédente (rejetée, `SUPERSEDED`), et cette fois personne ne peut plus la contester. La même clé envoyée deux fois au même instant n'écrit qu'une fois et rend la même réponse : chaque opération d'un compte connecté passe d'abord par le verrou des sessions.
- L'application cache « Répondre » et « Contester » d'un incident clos et écrit, après 20 décisions, les mots du fondateur : « Cette décision est définitive : l'assistance a déjà répondu 20 fois. Tu peux écrire au support par e-mail. » ; clos plus tôt par l'agent : « Cette décision est définitive : l'assistance a clos ce signalement. Tu peux écrire au support par e-mail. ». L'administration propose la case « Décision définitive », cochée d'office et bloquée pour la 20e.
- Migration V57 : colonne `incident.decision_final` ; un incident qui avait déjà 20 décisions est clos (et repasse à `decided` s'il était contesté) ; une contrainte garantit qu'un incident clos est `decided`.

**Décision sous 24 heures** (décision du fondateur du 6 décembre 2026, « Alertes, puis toi ») : toute contestation de paiement, course ou place, est décidée au plus tard 24 heures après sa création.
- `decisionDueAt` : instant ISO en UTC finissant par `Z`, égal à la création plus 24 heures pour une contestation de paiement, `null` pour toute autre catégorie. Il est toujours écrit (jamais absent) dans les incidents de `GET /api/v1/me/incidents` (les deux parties), de `GET /api/v1/admin/incidents`, dans les réponses de `POST /api/v1/incidents` et des décisions, et dans la liste des remboursements.
- Une contestation **attend une décision** tant qu'elle est ouverte ou contestée, ou que le remboursement qu'elle a demandé attend la finance. Quand une ou plusieurs attendent depuis 24 heures ou plus, chaque super administrateur (HABILITATIONS) reçoit **au plus un e-mail par heure**, aussi après un redémarrage et avec plusieurs serveurs (dernier envoi gardé en base, table `founder_notice`) : objet « Contestations de paiement en attente », texte « N contestations de paiement attendent une décision depuis plus de 24 h. » (« 1 contestation de paiement attend une décision depuis plus de 24 h. » au singulier), puis « Pour les traiter : administration Ouimoon, sections « Assistance » et « Finance ». ». Un nombre seulement : ni nom, ni montant, ni lieu, ni référence. Une tâche vérifie toutes les 5 minutes. Revue 7 (L4, 6 décembre 2026) : l'heure n'est comptée que si un résumé est parti ; un résumé que le service d'e-mails a refusé est inscrit `_NOT_TOLD` et retenté à la vérification suivante.
- Ces e-mails ont leur propre réserve (48 par jour), jamais comptée dans le budget d'e-mails (K48). Chaque résumé est inscrit au journal d'audit : `PAYMENT_DISPUTES_OVERDUE_TOLD` ou `_NOT_TOLD`, sans auteur, objet `payment_dispute`, motif `OVERDUE_<n>`.
- Aucun argent ne bouge de lui-même : la contestation reste ouverte jusqu'à la décision d'une personne. L'alerte de 12 heures pour l'équipe est calculée par l'administration à partir de `decisionDueAt`.

### K48 - Budget d'e-mails (décisions du fondateur du 6 décembre 2026)

Le fondateur : « Garder 1 000 par jour, permettre depuis l'admin de le passer au-dessus en cas de besoin et qu'une alerte soit générée le cas échéant, et un autre que l'admin peut le faire si l'admin a transmis les droits bien sûr », « 10 000 par jour au plus, et une alerte remonte à moi pour me dire qui l'a fait monter et à combien », « Durée choisie à chaque fois ».

- **Fonction `EMAIL_BUDGET`** (« Budget d'e-mails »). Le super administrateur l'a, comme toutes les fonctions. Il la donne et la retire à un membre ; depuis K105, le suppléant la retire aussi, et la donne seulement s'il l'a reçue lui-même ; par les habilitations (`POST /api/v1/admin/grants` avec `reasonCode` `NOUVELLE_MISSION`, `POST /api/v1/admin/grants/{id}/revocations` avec `FIN_DE_MISSION` ; tout code de la forme `[A-Z][A-Z0-9_]{2,47}` est accepté, sauf ceux qui commencent par `POST_` et `SUPER_ADMIN_ALL`). Seul le poste du suppléant la donne (K106), et aucun responsable ne peut la transmettre.
- **Par défaut** : 200 e-mails par heure et 1 000 par jour.
- **Hausse** : de 1 001 à 10 000 par jour ; l'heure vaut le jour divisé par 5, arrondi vers le bas (au plus 2 000). Durée choisie à chaque fois : `24h`, `7d` ou `30d`. Une nouvelle hausse remplace celle en cours ; la fin anticipée revient au défaut. La hausse est gardée en base et revient après un redémarrage. La réserve des codes de suppression (10 %) et les parts par adresse réseau (10 % de l'heure ; codes de suppression : 5 par heure au défaut, en proportion au-delà) suivent le budget en vigueur.
- **Fin d'une hausse et codes de suppression** (revue 5, 6 décembre 2026, M2). Les autres e-mails (codes de connexion, d'inscription, de nouveau mot de passe…) s'arrêtent à 90 % de l'heure ou du jour. Un code de suppression prend d'abord sa réserve (les 10 % restants), quel que soit le nombre des autres e-mails, puis la place qu'ils laissent ; en tout, jamais plus que la limite. À la fin d'une hausse, anticipée ou à son terme, et quand une hausse plus basse remplace la précédente, les compteurs de l'heure et du jour repartent de zéro : le défaut repart à neuf, sans attendre que les e-mails de la hausse sortent de leur fenêtre. Une hausse arrivée à son terme est fermée dans la minute (une tâche passe chaque minute ; aussi au démarrage et dès qu'une lecture, une hausse ou une fin la trouve), avec `end_reason` `EXPIRED`, et le fondateur en est prévenu.
- **Hausses répétées** (revue 7, M3, 6 décembre 2026) : deux compteurs ne repartent jamais de zéro, ni à la fin d'une hausse ni quand une hausse plus basse la remplace. Les e-mails ordinaires de 24 heures glissantes ne dépassent jamais 10 000, le plus haut budget d'un jour, quelles que soient les hausses et leurs fins (la réserve des codes de suppression à part) : cinq hausses à 10 000 utilisées puis arrêtées n'envoient pas plus de 10 000 e-mails ordinaires en 24 heures. Et chaque adresse réseau garde ses parts (e-mails ordinaires et codes de suppression) : une adresse qui a utilisé sa part d'une heure relevée attend que ces e-mails aient une heure, au défaut comme dans la hausse suivante. Plafond atteint : l'alerte « limite atteinte » le dit, et l'ajoute : il reste en place même après la fin d'une hausse. Ce compteur de 24 heures est gardé en mémoire (revue 8, L-2) : un redémarrage le remet à zéro, et chaque serveur a le sien. Avec un seul serveur qui redémarre rarement, c'est accepté ; s'il y a un jour plusieurs serveurs, il faudra le garder en base.
- **Limites** (revue 5, L1). Un membre fait au plus 5 hausses en 24 heures, comptées en base (un redémarrage n'en oublie aucune). Les e-mails au fondateur ne passent jamais par le budget : les avis de hausse, de fin anticipée et de fin à terme ont leur réserve de 20 par jour, les alertes de seuil une autre de 20 par jour, pour qu'une journée chargée ne fasse jamais taire une hausse. Une hausse dont l'avis ne peut pas être réservé est refusée : aucune hausse ne passe sans que le fondateur soit prévenu. Arrêter une hausse n'est jamais refusé.
- **Membre retiré de l'équipe** (revue 5, M1) : il perd aussi `EMAIL_BUDGET` donnée par les habilitations, ses sessions et son application d'authentification (K42).
- **Fonction retirée** (choix de l'équipe, 6 décembre 2026) : la hausse déjà faite reste jusqu'à sa fin ou jusqu'à ce qu'un titulaire de la fonction l'arrête ; le retrait empêche seulement d'en faire une nouvelle.

| Route | Réponse |
|---|---|
| `GET /api/v1/admin/email-budget` | 200 `{defaultPerHour, defaultPerDay, perHour, perDay, maxPerDay, usedHour, usedDay, alert, raise, ordinaryLeft24h}`. `ordinaryLeft24h` (revue 8, L-3) : ce que le plafond de 10 000 e-mails ordinaires sur 24 heures permet encore, jamais négatif ; à 0, `alert` vaut `reached` et aucune hausse n'y change rien (l'administration le dit). `usedHour` et `usedDay` : ce que le budget compte dans sa fenêtre d'une heure et de 24 heures. `alert` : `null`, `"near"` (80 % ou plus de la limite entière de l'heure ou du jour) ou `"reached"` (revue 5, M3 : la part ordinaire, 90 % de l'heure ou du jour, est atteinte ; les codes de connexion et d'inscription sont refusés, seuls partent encore les codes de suppression) ; `"reached"` l'emporte sur `"near"`. `raise` : `null` ou `{perHour, perDay, duration, until, by, at}`, `by` étant un libellé de poste (« Fondateur », « Suppléant », « Marketing (responsable) »…), jamais une adresse. |
| `POST /api/v1/admin/email-budget/raises` | `Idempotency-Key` obligatoire. Corps exactement `{"perDay": <entier>, "duration": "24h" \| "7d" \| "30d"}`. 201 avec la forme du GET ; la même demande renvoyée : 200, même réponse ; la même clé avec une autre demande : 409 `IDEMPOTENCY_KEY_REUSED`. 422 `BUDGET_OUT_OF_RANGE` si `perDay` n'est pas un entier de 1 001 à 10 000, vérifié après les droits (sans la fonction : 403 d'abord, quel que soit le nombre) ; 400 pour une autre durée, un champ en plus, manquant ou répété. 429 `RATE_LIMITED` avec `Retry-After` (en secondes) au-delà de 5 hausses du même membre en 24 heures (jusqu'à ce que la plus ancienne des cinq ait 24 heures) ou quand l'avis au fondateur ne peut pas être réservé ; rien n'est écrit. |
| `DELETE /api/v1/admin/email-budget/raises/current` | Sans `Idempotency-Key` ni corps. 204, retour au défaut, compteurs à zéro ; 204 aussi sans hausse en cours (rien n'est écrit) ; jamais 429. Une hausse déjà arrivée à son terme est fermée comme telle (`EXPIRED`). |

Sans la fonction : 403 `ACTION_NOT_ALLOWED`. Erreurs en problem+json, réponses jamais gardées en cache (`no-store`). Journal : `EMAIL_BUDGET_RAISED` (motif `PER_DAY_<n>_<24H|7D|30D>`), `EMAIL_BUDGET_ENDED` (motif `ENDED_EARLY`), `EMAIL_BUDGET_EXPIRED` (sans auteur, motif `EXPIRED`), `EMAIL_BUDGET_FOUNDER_TOLD` ou `_NOT_TOLD` (motif `RAISED`, `ENDED_EARLY` ou `EXPIRED`), `EMAIL_BUDGET_ALERT_SENT` ou `_NOT_SENT` ; `ADMIN_REVOKE` motif `TEAM_REMOVAL` pour une fonction retirée avec le membre.

**E-mails au fondateur** (à l'adresse vérifiée de chaque titulaire de HABILITATIONS) :
- à chaque hausse : « <poste> (<adresse du membre>) a monté le budget d'e-mails à N par jour (M par heure) pour <24 heures | 7 jours | 30 jours>, jusqu'au <date et heure de Douala>. » ;
- à chaque fin anticipée : « <poste> (<adresse>) a remis le budget d'e-mails à la normale : 1 000 par jour (200 par heure). La hausse arrêtée était de … » ;
- à la fin d'une hausse à son terme (revue 5, M2) : « Le budget d'e-mails est revenu à la normale : la hausse à N par jour faite par <poste> (<adresse>) est arrivée à son terme. » ;
- à 80 % de la limite entière de l'heure ou du jour : « Budget d'e-mails : 80 % atteint », avec l'usage et l'endroit où monter le budget ;
- quand la part ordinaire (90 %) de l'heure ou du jour est atteinte (revue 5, M3) : « Budget d'e-mails : limite atteinte », le texte commençant par « Limite atteinte : les codes de connexion et d'inscription sont refusés. », puis la fenêtre (« Dans la dernière heure » ou « Dans les dernières 24 heures », Ouimoon a envoyé X e-mails sur Y permis ; les derniers sont gardés pour les codes de suppression de compte), l'usage et l'endroit où monter le budget.

Au plus une alerte de chaque sorte par fenêtre (une par heure pour l'heure, une par jour pour le jour), y compris après un redémarrage. Les avis de hausse et de fin finissent par « Pour le changer : administration Ouimoon, section « Budget d'e-mails ». »

Ces e-mails ont leurs propres réserves (revue 5, L1 : 20 par jour pour les avis de hausse, de fin anticipée et de fin à terme, 20 autres pour les alertes de seuil ; la place de l'avis d'une hausse est prise avant d'écrire la hausse et rendue si la hausse échoue ou si l'e-mail ne part pas) : jamais comptés dans le budget, jamais arrêtés par lui. Ils partent après la transaction. Seul l'e-mail du fondateur nomme le membre par son adresse (le fondateur la voit déjà sur la page Équipe). Les compteurs du budget sont en mémoire : un redémarrage les remet à zéro ; la hausse et l'heure de la dernière alerte de chaque sorte restent en base.

### K49 - Délai pour contester le paiement d'une course (décision du fondateur du 6 décembre 2026)

Le fondateur : « on va passer à 1 h minimum et 4 h maximum », puis « Réglable de 1 à 4 h » dans le formulaire. Migration V56.

- **Réglage du super administrateur** (HABILITATIONS, ou l'accès `SETTINGS` depuis K106) : un nombre entier d'heures de 1 à 4, 4 au départ, gardé en base (`platform_setting`) ; chaque changement est gardé avec son auteur (`platform_setting_change`) et inscrit au journal d'audit (`PLATFORM_SETTING_CHANGED`, motif `PAYMENT_DISPUTE_WINDOW_<n>H`). Aucun autre poste que celui du suppléant n'y a accès.
- **Chaque course garde son délai** : quand une course en ville se termine, son échéance (`disputeUntil` = fin + délai en vigueur) est écrite sur elle et ne bouge plus ; un changement vaut pour les courses qui se terminent après lui. Les places de voyage gardent 48 heures après l'embarquement.
- **Versement des bonus à 4 h** (« Tout le jour versé à 4 h », revue 7, M2) : les bonus de parrainage d'une journée sont versés le lendemain à 4 h de Douala, le délai le plus long après minuit, quand plus aucune course de la journée n'est dans son délai (K22). Un maximum au-delà de 4 heures demanderait de déplacer ce versement : un test le vérifie.

| Route | Réponse |
|---|---|
| `GET /api/v1/admin/settings/payment-dispute-window` | 200 exactement `{hours, minHours, maxHours, updatedAt, updatedBy}` : entiers avec 1 ≤ `minHours` ≤ `hours` ≤ `maxHours` ≤ 4 (`minHours` 1, `maxHours` 4) ; `updatedAt` (ISO en UTC, `Z`) et `updatedBy` valent tous deux `null` tant que le réglage n'a jamais été changé, sinon tous deux remplis. `updatedBy` est un libellé de poste (« Fondateur », « Suppléant », « Ancien membre »…), jamais une adresse. |
| `PUT /api/v1/admin/settings/payment-dispute-window` | `Idempotency-Key` obligatoire. Corps exactement `{"hours": <entier>}` (256 octets au plus). 200 avec la forme du GET, que ce soit un nouveau changement ou la même demande renvoyée (même clé, même valeur : un seul changement) ; la même clé avec une autre valeur : 409 `IDEMPOTENCY_KEY_REUSED`. 422 `WINDOW_OUT_OF_RANGE` si `hours` n'est pas un entier JSON de 1 à 4 (0, 5, 2.5, `"2"`, `true`, `null`…), vérifié après les droits (sans la fonction : 403 d'abord, quelle que soit la valeur) ; 400 pour un champ en plus, manquant ou répété, un tableau ou un objet, ou sans clé. Jamais 429. |

Sans la fonction : 403 `ACTION_NOT_ALLOWED`. Erreurs en problem+json, réponses jamais gardées en cache (`no-store`). La route accepte `PUT` depuis l'origine de l'administration seulement (CORS, K02 ; revue 7, L5).

### K50 - Vidéo d'identité avec la carte nationale (décisions du fondateur du 6 décembre 2026)

Le fondateur : « Mettre une vérification par caméra utilisateur se filmer avec sa cni bien lisible ». Décisions : obligatoire dans le dossier d'un chauffeur, facultative pour un client ; examinée par les titulaires de `ADMISSION` ; vidéo effacée 30 jours après la décision, la décision, sa date, son motif et l'agent restant au journal (durée à faire valider par un juriste, A04). Migration V58.

- **Dans l'application** : Compte, « Vérifier mon identité », et la carte « Vidéo avec ta carte d'identité » en tête des pièces du dossier chauffeur. Case de consentement obligatoire avant d'ouvrir la caméra ; caméra frontale, 720p, sans son ; un ovale pour le visage et un cadre au format carte ; arrêt possible après 4 s, automatique à 20 s ; le fichier temporaire du téléphone est effacé une fois lu ; la caméra se ferme quand l'application passe en arrière-plan. Le manifeste Android déclare `CAMERA` seulement (`RECORD_AUDIO` et l'écriture du stockage, ajoutés par le module de caméra, sont retirés).
- **Envoi** : `POST /api/v1/identity-video`, corps brut `video/mp4`, `video/quicktime` ou `video/webm`, 10 Mio au plus (413 au-delà, y compris annoncé), `Idempotency-Key` et en-tête `X-Waka-Consent: identity-video-v1` (sinon 400 `CONSENT_REQUIRED`, inscrit au journal avec la version du consentement). Le serveur relit tout le fichier : MP4/QuickTime ou WebM seulement, une seule piste vidéo, 2 à 31 s, 240 à 8 000 pixels de côté, aucune partie inconnue (422 `FILE_REJECTED`). 201 nouvel envoi, 200 la même clé renvoyée ; 5 envois par compte sur 24 heures glissantes (429 `TOO_MANY_ATTEMPTS`) ; 409 `ALREADY_VERIFIED` quand une vidéo est déjà acceptée. Une nouvelle vidéo remplace la précédente ; une vidéo jamais examinée ainsi remplacée est effacée tout de suite. `GET /api/v1/identity-video` : exactement `{state, videoId, reasonCode, reason, sentAt, decidedAt, sendingsLeft, idempotentReplay}`, `state` parmi `none`, `received`, `accepted`, `refused` ; un refus porte toujours son motif et une phrase pour refaire la vidéo.
- **Examen** (`ADMISSION`, jamais sa propre vidéo) : `GET /api/v1/admin/identity-videos` (les vidéos reçues : `{videoId, person, applicationId, sentAt, durationMs, byteSize, width, height}`, `person` vaut `driver` quand un dossier chauffeur a été envoyé, sinon `client`) ; `GET /api/v1/admin/identity-videos/{id}/content` (`no-store`, `nosniff`, `Content-Security-Policy: default-src 'none'; sandbox`, chaque lecture inscrite au journal `PRIVATE_FILE_READ`) ; `POST /api/v1/admin/identity-videos/{id}/decisions` avec `Idempotency-Key` et exactement `{action, reasonCode}` : `accept` (motif vide) ou `refuse` avec un motif parmi `CARD_UNREADABLE`, `CARD_MISSING`, `FACE_NOT_VISIBLE`, `PERSON_MISMATCH`, `CARD_EXPIRED`, `NAME_MISMATCH`, `VIDEO_UNUSABLE` ; 409 `ALREADY_DECIDED` si elle est déjà décidée ou remplacée. Aucune de ces routes n'accepte de paramètre dans l'adresse (400).
- **Approbation d'un dossier chauffeur** : refusée (409 `IDENTITY_VIDEO_REQUIRED`) tant que la vidéo de la personne n'est pas acceptée ; le détail d'examen porte `identityVideo` (`{videoId, state, reasonCode, contentAvailable}` ou `null`). Les chauffeurs approuvés avant cette règle ne sont pas bloqués.
- **Stockage et effacement** : contenu chiffré dans son propre dossier privé (`fichiers-prives/videos-identite`) avec ses propres clés, jamais en base ni dans Git. Chaque heure, une tâche efface le contenu des vidéos dont l'échéance est passée (30 jours après la décision, ou tout de suite à la fermeture du compte) et les fichiers orphelins de plus d'une heure ; la ligne de la décision reste.
- **Revue de sécurité du 7 décembre 2026** (second agent) : aucune faille critique ; une faille élevée corrigée (un petit fichier MP4 fragmenté pouvait faire compter au serveur des milliards d'images : 10 000 échantillons au plus pour tout le fichier, et une durée calculée sans débordement) ; la session et le quota sont vérifiés avant que le serveur reçoive la vidéo, la longueur annoncée avant même la session ; à la fermeture du compte, la vidéo quitte la file des examinateurs et n'est plus montrée, son contenu partant au balayage suivant ; la file ne montre que des comptes ouverts et des contenus encore gardés ; un fichier effacé entre la vérification et la lecture répond 404. Chaque correction a son test, et celle de la faille élevée a été vérifiée en la retirant (le test dépasse alors son délai). Risques acceptés : un envoi refusé par le contrôle du fichier ne compte pas dans les 5 envois par jour (le contrôle est désormais borné) ; tout examinateur peut ouvrir une vidéo par son identifiant (chaque lecture est au journal) ; une capture d'écran reste possible.

### K51 - Clients actifs et utilisateurs connectés par ville (décision du fondateur du 6 décembre 2026)

Le fondateur : « Je veux qu'on puisse voir le client par ville actif », puis « avec en plus des utilisateurs connectés, la part de chauffeurs et la part de clients ». `GET /api/v1/admin/statistics/cities` (`STATISTICS`, sans paramètre, sinon 400) : exactement `{generatedAt, cities: [{city, label, active7, active30, active90, connected, connectedDrivers, connectedClients}], total}`, `total` ayant la même forme (`TOUTES`, « Toutes les villes »). Des nombres seulement, jamais un nom, un identifiant ni le texte d'un arrêt ; réponse gardée 60 secondes, droits vérifiés à chaque appel.

- **Client actif** : au moins un trajet (course en ville terminée, ou place de voyage embarquée) dans les 7, 30 ou 90 derniers jours, compté dans la ville de départ : la ville du devis pour une course (colonne `quote.city_code`, V58 ; jusqu'au 11 décembre 2026, tous les devis étaient à Yaoundé ; depuis, c'est la ville de `CameroonCities` où se trouve le départ, sinon `AUTRE`), la ville reconnue dans le nom de l'arrêt de départ pour un voyage, sinon « Autre ville ». Une personne active dans deux villes compte dans chacune, et une seule fois dans le total.
- **Connecté** : compte ouvert (actif ou en fermeture) dont une session a servi dans les 30 derniers jours, compté dans la ville de son dernier trajet des 90 derniers jours (comme client ou comme chauffeur), sinon « Ville non connue » ; chauffeur si son dossier est approuvé, client sinon.
- **Ordre** : les villes connues d'abord, la plus active sur 30 jours en tête (puis le plus de connectés, puis le nom), « Autre ville » et « Ville non connue » en dernier. La page Statistiques de l'administration écrit ces deux définitions au-dessus du tableau.

### K52 - Deux applications : Ouimoon et Ouimoon Chauffeur (décision du fondateur du 6 décembre 2026)

Le fondateur : « faire une app chauffeur propre et une app client... un peu comme Uber ». Un seul code Flutter et un seul compte pour les deux applications ; deux saveurs Android :

| Saveur | Identifiant Play Store | Nom | Contenu |
|---|---|---|---|
| `client` | `com.ouimoon.app` (la fiche actuelle) | Ouimoon | Course, Voyages (trouver, réserver), Activité, Compte ; « Conduire avec Ouimoon » mène à l'autre application |
| `driver` | `com.ouimoon.driver` (nouvelle fiche) | Ouimoon Chauffeur | Conduire (l'écran de conduite, ou le dossier tant qu'il n'est pas accepté), Voyages (publier), Activité, Compte ; icône en négatif, blanc sur noir |

La version web garde les deux côtés ensemble, avec la bascule Client | Chauffeur. `tools/build-release.ps1` construit `Ouimoon.apk`, `Ouimoon-playstore.aab`, `Ouimoon-Chauffeur.apk` et `Ouimoon-Chauffeur-playstore.aab`, signés de la même clé. Avant la première mise en ligne de Ouimoon Chauffeur, à faire par le fondateur (gratuit) : créer la fiche dans la Play Console ; ajouter `com.ouimoon.driver` à la clé Google Maps Android et un client OAuth Android pour la connexion avec Google ; ajouter l'application dans le projet Firebase, puis relancer `tools\save-firebase-keys.ps1` (sans cela, Ouimoon Chauffeur marche sans proposer les rappels). Une troisième application (Ouimoon Deliver, voir la [projection](../architecture/ouimoon_projection_deliver.md)) suivrait le même chemin.

### K53 - Connexions par ville (décisions du fondateur du 7 décembre 2026)

Le fondateur, sur « par client par ville » : « la capacité à visualiser déjà qui se connecte et où » ; « GPS à l'ouverture de l'app » ; « une fonction dédiée » ; si la position est refusée, « l'app marche quand même, mais ça identifie la zone à la première course » ; « le partage de position des chauffeurs est obligatoire ». Puis, à la place des carrés d'environ 1 km : « en faite je veux juste la localisation (la ville) en schéma sur une carte du cameroun de ceux qui se connecte et quels comptes ils ont créé vraiment un truc simple rien de compliqué c'est tout par exemple bleu pour les chauffeurs et vert pour les passagers c'est tout ». Sur la durée : « pour toujours c'est pas un tracking du compte de facon individuel c'est un tracking annonyme donc ca va ». Sur les chauffeurs sans position : « Ajouter un contrôle serveur ». Puis : « je veux les innactifs en rose [...] inactif c'est ceux qui ont creer des compte sans faire de courses chauffeurs comme clients et biensur juste le nombre par ville » ; « ne met pas la limite de temps enleve toute limite de temps et rose c'est sans course depuis 30 jours mais les infos du nombre de personnes inscrit et connecté ne doit pas disparaitre sauf si la personne se deplace et ou supprime son compte » ; la question de la position reste à l'ouverture (« Garder la question à l'ouverture »).

- **Les villes** : les 27 villes de `CameroonCities` (celles des voyages), chacune avec son centre (au centième de degré, environ 1 km) et un rayon (20 km pour Yaoundé et Douala, 8 à 12 km pour les autres). Un point est dans la ville dont le centre est le plus proche, s'il est dans son rayon ; ailleurs au Cameroun (latitude 1,5 à 13,2, longitude 8,3 à 16,3), c'est `AUTRE` ; hors du Cameroun, rien. L'application a la même liste (`connection_zone.dart`) et fait le même calcul ; `CameroonCitiesTest` vérifie que les deux listes sont identiques.
- **Le téléphone** : `PUT /api/v1/me/connection-zone`, session ordinaire, exactement `{city}` en texte : un code de la liste, ou `AUTRE`. Le point exact ne quitte jamais le téléphone. Un code inconnu, `INCONNUE`, des minuscules, un nombre, un champ en plus ou un paramètre dans l'adresse : 400, avant toute lecture de la session. Réponse 204 `no-store`, que la ville soit écrite ou non. L'application l'envoie à l'ouverture (la question du système est posée à ce moment), puis au retour au premier plan sans jamais reposer la question, au plus une fois toutes les 10 minutes ; le serveur n'écrit rien moins de 10 minutes après la dernière ville du téléphone, quelle qu'elle soit. Risque accepté : une personne peut envoyer une autre ville que la sienne (elle ne compte qu'elle-même).
- **Sans position** : le départ de la recherche de course donne la ville (source `ride`), sauf si le téléphone en a donné une dans les 30 derniers jours (source `gps`, jamais remplacée par une course pendant ce temps). Un point hors du Cameroun est ignoré ; un échec de cette écriture n'arrête jamais la course.
- **Chauffeur, dans l'application** : dans Ouimoon Chauffeur, et sur le côté Chauffeur de la version web, l'écran de conduite est remplacé tant que la localisation du téléphone est éteinte ou refusée : « Autoriser la position » (la question du système), « Activer la localisation » ou « Ouvrir les réglages » selon le cas, et « J'ai autorisé » ; le retour dans l'application relit l'état. Les onglets Voyages, Activité et Compte restent ouverts. Le dossier d'un candidat n'est pas bloqué.
- **Chauffeur, contrôle du serveur** : se mettre en ligne sans position est refusé (400) ; une recherche ne propose une course qu'aux chauffeurs en ligne dont la position a moins d'une minute ; et accepter une proposition, ou prendre un client proche, demande aussi une position de moins d'une minute, même si la proposition a été envoyée quand elle était récente (sinon 409 `PROPOSAL_EXPIRED`, « Cette proposition a expiré »). L'application envoie la position toutes les 20 secondes en ligne. Vérifié par `IncidentRefundMySqlVerificationTest.aDriverWithoutARecentPositionIsNeitherOnlineNorGivenARide`.
- **L'administration** : `GET /api/v1/admin/statistics/zones` (fonction `CONNECTION_ZONES`, « Connexions par ville », sans paramètre ni corps, sinon 400) : exactement `{generatedAt, days: 30, cities: [{code, label, lat, lng, drivers, passengers, inactive}], elsewhere, unknown, total}`, les trois derniers de la forme `{drivers, passengers, inactive}`. Chaque compte ouvert (actif, pas en fermeture) compte, quelle que soit sa dernière connexion ; il est dans sa dernière ville, sinon dans `unknown` (« Ville non connue », aucune ville jamais envoyée) ; `elsewhere` est « Ailleurs au Cameroun ». Bleu (`drivers`) : un compte dont le dossier chauffeur est accepté et qui a conduit, dans les 30 derniers jours, une course en ville terminée ou un voyage où un passager est monté. Vert (`passengers`) : un autre compte qui a fait, dans ces 30 jours, une course en ville terminée ou un voyage (place embarquée) comme client, un chauffeur qui n'a pas conduit compris. Rose (`inactive`) : tous les autres, chauffeurs comme clients, sans aucun trajet dans ces 30 jours. Les comptes de l'équipe comptent comme les autres (risque accepté, relecture du 7 décembre 2026 : ils grossissent un peu le rose). Les villes sans personne ne sont pas listées ; les plus peuplées d'abord ; `total` compte tout le monde. La page dessine un schéma du Cameroun sur place (contour simplifié, aucun service de cartes, rien n'est envoyé ailleurs) : pour chaque ville, un point bleu, un point vert et un point rose, toujours dans cet ordre, avec leur nombre, puis la liste des villes (sur un écran de moins de 440 px, chaque ville sur deux lignes : son nom, puis ses trois nombres). Chaque lecture écrit `CONNECTION_ZONES_READ` au journal (agent, session d'administration), dans la transaction du contrôle des droits, avant le calcul ; relue en moins de 5 secondes par la même session d'administration, la page reçoit les mêmes nombres, sans seconde ligne au journal et sans refus (fondateur, 26 décembre 2026 : « il faut que ca arrete de faire ca à la moindre recharge »). Les nombres sont comptés par la base et gardés 60 secondes, les mêmes pour chaque porteur.
- **Pas de seuil de 5** : les nombres sont exacts, même 1, comme les clients actifs par ville (K51). Une ville est bien plus grande que l'ancien carré d'1 km, la page ne montre ni nom ni lieu plus fin que la ville, et le fondateur veut voir aussi les petites villes. Risque accepté : dans une petite ville, « 1 chauffeur » peut désigner une personne que l'agent connaît déjà ; seuls le super administrateur et les personnes à qui il donne la fonction y ont accès, et chaque lecture est au journal.
- **Accès** : `CONNECTION_ZONES` n'est porté par aucun poste, sauf celui du suppléant (K106) ; le super administrateur l'a d'office et le donne personne par personne (page « Accès des agents » ; le suppléant dans les limites de K105). Contrainte de la base : migration V59 ; tables `connection_city` et `connection_city_day` : migration V60 (qui supprime `connection_zone`).
- **Conservation** : deux tables.
  - `connection_city`, rattachée au compte : sa dernière ville, sa source et sa date. Sans limite de durée (décision du fondateur du 7 décembre 2026) : une ville nouvelle la remplace quand la personne se déplace, et elle est effacée tout de suite à la fermeture du compte, et avec les autres données à l'effacement. Aucun passage ne l'efface avec le temps (`ConnectionZonesMySqlVerificationTest.aTownHasNoTimeLimitItChangesWhenThePersonMoves`).
  - `connection_city_day`, anonyme et gardée pour toujours : le jour (heure de Douala), la ville, le type de compte (chauffeur ou passager) et le nombre de personnes. Aucun compte, aucun identifiant : rien ne mène à une personne. Une personne y est comptée une fois par jour, dans sa première ville du jour (relecture de sécurité du 7 décembre 2026 : compter chaque nouvelle ville laisserait un compte qui alterne deux villes gonfler des chiffres gardés pour toujours). La ligne du compte garde le jour et la ville du dernier comptage, et ce comptage se fait après l'écriture verrouillée de la ville, pour que deux envois simultanés ne comptent qu'une fois. Risques acceptés : une personne qui change de ville dans la journée n'est comptée que dans la première ; si l'ajout au comptage échoue pendant une recherche de course (la course n'est jamais arrêtée), la personne n'est pas comptée ce jour-là.
  - Le fondateur juge que ces comptages anonymes peuvent être gardés pour toujours ; aucune validation par un juriste n'est plus demandée pour ce point. La politique de confidentialité le dit.

### K54 - Signalements routiers entre chauffeurs (décisions du fondateur du 10 décembre 2026)

Comme Waze : seuls les chauffeurs signalent, seuls les chauffeurs voient. Côté serveur uniquement (`PersistentRoadReportService`, `RoadReportController`), assemblé dans `LocalAppAssembly`.

- **Qui** : un compte connecté dont l'accès chauffeur est `active` ou `provisional` (le même contrôle que pour se mettre en ligne, `DriverAccessService`). Sans session : 401. Un compte sans dossier approuvé, ou dont l'accès est `new_reservations_blocked` ou `subscription_required` : 403 `DRIVER_NOT_ALLOWED`.
- **Types** (`kind`) : `traffic` (embouteillage, 30 min), `accident` (60 min), `check` (contrôle de police ou de gendarmerie, affiché « Contrôle routier », 60 min), `camera` (radar, 180 min). La durée part de la dernière confirmation.
- **Confirmation** : un signalement d'un seul chauffeur est « attention » (un petit « ? » sur son signe) ; il est confirmé (`confirmed: true`, le signe seul) dès que 2 chauffeurs distincts ont signalé le même type à 500 m au plus. Un nouveau signalement du même type à 500 m au plus d'un signalement actif (le plus proche) le confirme et relance sa durée ; sinon un nouveau signalement est créé. Un chauffeur ne compte qu'une fois par signalement : le même chauffeur qui signale de nouveau ne change rien (ni compte, ni durée) et reçoit la même réponse (200), ce qui sert aussi de reprise après une réponse perdue.
- **« Plus là »** : une fois par chauffeur et par signalement, l'auteur compris ; au 2e chauffeur distinct, le signalement prend fin.
- **Limites** : 12 signalements par chauffeur sur une heure glissante (nouveaux et confirmations ; une répétition sans effet ne compte pas), 30 « Plus là » par chauffeur et par heure. Au-delà : 429 `TOO_MANY_REQUESTS` avec `Retry-After` (secondes jusqu'à ce que le plus ancien sorte de l'heure).
- **Sur place** (relecture de sécurité du 10 décembre 2026) : le chauffeur doit être en ligne, avec une position envoyée par son application il y a moins de 2 minutes (`driver_presence`, lue avec verrou dans la transaction). Signaler, confirmer ou dire « Plus là » n'est accepté qu'à 1 km au plus de l'endroit ; la liste n'est donnée qu'autour d'un point à 2 km au plus de sa position. Sinon : 422 `TOO_FAR_FROM_REPORT`. Deux comptes complices ne peuvent donc ni inventer une alerte confirmée ni en effacer une à distance, et personne ne peut relever les contrôles routiers de tout le pays.
- **Position** : nombre décimal JSON, au plus 6 décimales, dans le Cameroun (latitude 1,5 à 13,2, longitude 8,3 à 16,3, comme `CameroonCities.inCameroon`) ; sinon 400. Les positions renvoyées sont arrondies à 4 décimales (environ 11 m).

| Route | Corps ou paramètres | Réponse |
|---|---|---|
| `POST /api/v1/driver/road-reports` | Exactement `{"kind": "traffic\|accident\|check\|camera", "latitude": n, "longitude": n}` ; tout champ en plus, en moins, répété, une chaîne à la place d'un nombre, `NaN`, une notation `1e1` ou un paramètre dans l'adresse : 400 avant toute lecture de la session. | 201 avec la vue d'un nouveau signalement ; 200 avec la vue du signalement existant confirmé (ou déjà signalé par ce chauffeur). |
| `POST /api/v1/driver/road-reports/{reportId}/gone` | Exactement `{}`. | 204 sans corps ; 404 `RESOURCE_NOT_FOUND` pour un signalement inconnu, terminé ou expiré ; 400 pour un identifiant mal formé. |
| `GET /api/v1/driver/road-reports?latitude=..&longitude=..` | Exactement ces deux paramètres (dans un ordre quelconque, une fois chacun), sans corps. | 200, liste des signalements actifs non expirés à 15 km au plus, du plus proche au plus loin, 100 au plus. |

Vue d'un signalement, exactement : `{"reportId": uuid, "kind": "...", "latitude": n, "longitude": n, "confirmed": bool, "confirmations": int, "expiresAt": "instant ISO-8601", "mine": bool}`. `mine` : le lecteur a déjà dit l'avoir vu (signalé ou confirmé), l'application cache alors « Confirmer ». Aucune réponse ne contient l'auteur, un identifiant de compte ni le détail des votes. Toutes les réponses sont `no-store` ; les refus ont la forme problem+json habituelle.

- **Alerte** : le serveur n'envoie aucune notification push pour un signalement confirmé ; l'application, qui relit la liste, alerte elle-même le chauffeur quand un signalement passe à `confirmed: true` près de lui.
- **Conservation** : tables `road_report` et `road_report_vote` (migration V65). Les votes relient un compte à un lieu et une heure : un passage horaire efface les signalements terminés ou expirés depuis plus d'une heure, avec leurs votes (le délai d'une heure garde le décompte des limites horaires exact). Un vote vit donc au plus la durée de son signalement plus une heure.
- **Vérifié par** : `RoadReportControllerTest` (champs exacts, 400, 401, 403, 404, 429 avec `Retry-After`, refus hors du Cameroun avant toute session, aucun champ de compte dans la vue, 422 `TOO_FAR_FROM_REPORT`), `RoadReportRulesTest` (types, durées, seuils, distances, arrondi) et `RoadReportMySqlVerificationTest` sur MySQL (seuls les chauffeurs approuvés, deux chauffeurs distincts pour confirmer, pas d'auto-confirmation, fin par la durée et par deux « Plus là », 12 par heure, effacement après une heure, refus hors ligne ou à plus d'1 km pour signaler, confirmer, dire « Plus là » et lire) ; `IncidentRefundMySqlVerificationTest.roadReportsReadTheDriversOwnFreshPosition` (lecture réelle de la position chiffrée : absente, trop ancienne, hors ligne, autre compte).

### K55 - Changer de type tant que le dossier n'est pas envoyé (décision du fondateur du 10 décembre 2026)

Demande : « faut que ça affiche aussi le chauffeur particulier ». Réponse retenue au formulaire : « Changer tant qu'il n'est pas envoyé ».

- `POST /api/v1/driver-applications/{id}/category`, corps exact `{"requestedCategory": "taxi"|"private", "expectedVersion": n}`, avec Idempotency-Key. Réponse 200 : le même dossier, version suivante, nouveau type.
- Seulement le dossier ouvert du titulaire, à l'état `draft` (jamais envoyé), et pas un changement de situation d'un chauffeur approuvé (`replaces_id` non nul). Sinon 409 `NOT_EDITABLE`. Le dossier d'un autre compte répond comme un dossier inconnu (404). Version ancienne : 409 `VERSION_CONFLICT`. Le même type redemandé ne change rien.
- La voiture, les photos et les pièces déjà données sont gardées. Les pièces demandées sont celles du nouveau type. L'essai et l'abonnement ne dépendent que du dossier approuvé : changer de type avant l'envoi ne donne aucun essai.
- Application : sur « Devenir chauffeur », sous un dossier « À compléter », la carte de l'autre type (« Tu t'es trompé de type ? ») avec une confirmation. Elle disparaît dès l'envoi.
- Tests : `DriverApplicationMySqlVerificationTest.aDraftNeverSentSwitchesBetweenTaxiAndPrivate`, `DriverApplicationControllerTest.aDraftChangesItsCategoryWithAStrictBody`, `driver_application_test.dart` et `driver_hub_test.dart`.


### K56 - État de la voiture classé par le chauffeur (décision du fondateur du 11 décembre 2026)

Demande : « ajoute un onglet qui fasse classer le véhicule par le chauffeur lui-même, un système à 3 niveaux simple et efficace, et nous le validons ou pas dans l'administration selon sa véracité ». Serveur : `VehicleConditionService`, `VehicleConditionController`, assemblés dans `LocalAppAssembly` ; table `vehicle_condition` (migration V66).

- **Niveaux** (état de la voiture : carrosserie, propreté, pneus, intérieur) : 1 Correct (« Propre, roule bien, quelques traces d'usure »), 2 Bon (« Carrosserie et intérieur soignés, pneus en bon état »), 3 Excellent (« Comme neuve, aucune trace, climatisation qui marche »). Les phrases sont écrites par l'application ; le serveur ne connaît que le chiffre.
- **Aucun effet sur l'argent ni les courses** : le niveau ne change ni les prix, ni les commissions, ni l'attribution des courses, ni l'accès chauffeur. Aucun autre service ne le lit ; seule la carte du chauffeur vue par le client le montre.
- **Qui déclare** : un compte connecté dont le profil chauffeur est approuvé, avec une voiture déclarée (immatriculation). Sinon 403 `DRIVER_NOT_ALLOWED`. Sans session : 401. La voiture est celle de la session : aucun identifiant dans l'adresse ni dans le corps.
- **Règles** : une déclaration attend un examinateur (`pending`) ; une nouvelle déclaration remplace celle qui attend (`replaced`). Le même niveau que celui qui attend, ou le niveau déjà validé quand rien n'attend, ne change rien et ne compte pas (reprise d'une réponse perdue). Revenir au niveau validé pendant qu'un autre attend retire celui qui attend. Au plus 5 déclarations par compte sur 24 heures glissantes (les remplacées comptent) ; au-delà : 429 `TOO_MANY_DECLARATIONS` avec `Retry-After` (secondes jusqu'à ce que la plus ancienne sorte des 24 heures).
- **Ce que voit le client** : `vehicleCondition` sur la carte du chauffeur d'une course payée (`DriverCard` : `firstName`, `vehicle`, `color`, `plate`, `vehicleCondition`, `taxi`). C'est le dernier niveau validé pour la voiture actuelle du chauffeur (clé opaque de l'immatriculation, comme pour les pièces de la voiture), sinon `null`. Jamais un niveau en attente ou refusé ; un changement de voiture efface l'affichage jusqu'à une nouvelle validation. L'application l'affiche discrètement : « État : Excellent ».
- **Voiture en 3D et panneau TAXI** (demande du fondateur du 11 décembre 2026) : `taxi` (booléen) vaut vrai quand le dossier avec lequel le chauffeur travaille est un dossier taxi. L'application montre alors la voiture avec un panneau TAXI sur le toit. Elle choisit l'image d'après la marque, le modèle et la couleur déclarés, parmi les 24 voitures les plus courantes au Cameroun (`/voitures/<modèle>/<couleur>[-taxi].webp`, servies par le site et chargées seulement quand il le faut). Toute autre voiture ou couleur garde le dessin, pour ne pas montrer au client une autre voiture que celle qu'il attend. Les images viennent de modèles 3D sous licence CC BY 4.0 ; leurs auteurs sont cités sur `/voitures-credits.html`, page ouverte depuis Compte > Crédits des images. Les images restent hors du dépôt (environ 17 Mo) : `tools/build-release.ps1` les copie depuis le dossier privé du poste. Un serveur plus ancien qui n'envoie pas `taxi` est toujours compris (pas de panneau).
- **Examen** : fonction `ADMISSION` (les examinateurs des dossiers chauffeurs), avec la session d'administration (`X-Waka-Admin-Session`). Sans la fonction : 403 `ACTION_NOT_ALLOWED`. La file ne montre jamais la déclaration de l'examinateur lui-même, ni un compte fermé, ni un chauffeur qui n'est plus approuvé ; décider l'une d'elles, ou une déclaration inconnue : 404 `RESOURCE_NOT_FOUND`. Les photos sont lues une à une par la route existante `GET /api/v1/admin/private-files/{fileId}/content`, chaque lecture tracée au journal.
- **Une seule décision** : la déclaration est verrouillée (dans l'ordre compte, dossier, déclaration, le même que pour la déclaration du chauffeur), puis vérifiée toujours en attente. Déjà décidée ou remplacée : 409 `ALREADY_DECIDED`. Le même agent qui renvoie la même décision avec la même `Idempotency-Key` reçoit la même réponse (`idempotentReplay: true`) ; la clé utilisée pour autre chose : 409 `IDEMPOTENCY_KEY_REUSED`. Chaque décision écrit `VEHICLE_CONDITION_DECISION` au journal d'audit (acteur, portée `ADMISSION`, déclaration, motif ou `VALIDATED`, résultat `VALIDATED` ou `REFUSED`, session d'administration).
- **Motifs de refus** (liste fermée, pas de texte libre) : `LEVEL_TOO_HIGH` (niveau plus haut que ce que montrent les photos), `PHOTOS_UNCLEAR` (photos insuffisantes pour juger), `VEHICLE_MISMATCH` (les photos ne montrent pas cette voiture). L'application du chauffeur écrit la phrase correspondante.

| Route | Corps ou paramètres | Réponse |
|---|---|---|
| `GET /api/v1/driver/vehicle-condition` | Aucun paramètre, aucun corps (sinon 400). | 200, état du chauffeur. |
| `POST /api/v1/driver/vehicle-condition` | Exactement `{"level": 1\|2\|3}`, entier JSON écrit 1, 2 ou 3 (pas `2.0`, `02`, `2e0` ni `"2"`) ; tout autre champ, champ répété, paramètre dans l'adresse : 400 avant toute lecture de la session ; plus de 64 octets : 413. POST et non PUT : les autres adresses de l'application peuvent faire POST sur `/api/v1/**`. | 200, état du chauffeur après la déclaration. |
| `GET /api/v1/admin/vehicle-conditions` | Aucun paramètre, aucun corps. | 200, les déclarations en attente, la plus ancienne en tête, 50 au plus. |
| `POST /api/v1/admin/vehicle-conditions/{declarationId}/decisions` | `Idempotency-Key` obligatoire ; exactement `{"action": "validate"\|"refuse", "reasonCode": ""\|motif}` (motif vide pour valider, obligatoire et de la liste pour refuser) ; sinon 400. | 200, `{"declarationId", "state": "validated"\|"refused", "level", "reasonCode", "decidedAt", "idempotentReplay"}`. |

État du chauffeur, exactement : `{"validatedLevel", "validatedAt", "pendingLevel", "pendingSince", "refusedLevel", "refusalReasonCode", "refusedAt", "declarationsLeft"}`. Un refus n'est donné que s'il est la décision la plus récente et que rien n'attend.

Ligne de la file, exactement : `{"declarationId", "level", "declaredAt", "firstName", "brand", "model", "color", "year", "validatedLevel", "applicationId", "photos": [{"view": "PH01".."PH06", "fileId"}]}`. Le prénom seul (premier mot du nom de profil, `null` sans nom) ; ni compte, ni plaque, ni téléphone. Toutes les réponses sont `no-store`.

- **Suppression du compte** : les déclarations et décisions du chauffeur sont effacées avec son compte (`AccountDeletions`).
- **Application chauffeur** : « État de ma voiture » sur « Devenir chauffeur » pour un chauffeur approuvé ; les trois niveaux avec leur phrase, l'état validé, en vérification ou refusé avec son motif, la mention qu'un agent vérifie sur les photos et que cela ne change rien à ce qu'il gagne. **Administration** : « États des voitures » depuis « Candidatures à examiner » ; photos sur demande, Valider ou Refuser avec un motif, même clé de requête quand l'agent réessaie.
- **Vérifié par** : `VehicleConditionControllerTest` (corps exacts, 400, 401, 403, 404, 409, 413, 429 avec `Retry-After`, 503 sans service, aucun compte dans les réponses, refus des valeurs avant toute session), `VehicleConditionMySqlVerificationTest` sur MySQL (non-chauffeur refusé, niveau hors de 1 à 3 refusé, remplacement de la déclaration en attente, 5 par 24 heures, seul le niveau validé de cette voiture visible, agent sans la fonction refusé, déclaration de l'agent lui-même ni listée ni décidable, double décision refusée, y compris deux examinateurs en même temps, journal d'audit), `AdmissionReviewMySqlVerificationTest` (carte du chauffeur vue par le client : rien, puis en attente invisible, autre voiture invisible, niveau validé visible, part du chauffeur inchangée), `AccountDeletionMySqlVerificationTest` (effacement avec le compte) ; `vehicle_condition_test.dart`, `city_ride_test.dart` (application) et `vehicle_conditions_test.dart` (administration).

### K57 - Approuver sans toutes les pièces (décision du fondateur du 16 décembre 2026)

« Ce niveau de dérogation, permets-le à moi seul ; le reste, il leur incombe au moins la pièce d'identité et le permis. » et « Voir et valider, moi seul ».

Le niveau est calculé par le serveur à chaque appel (habilitations et poste de l'équipe), jamais transmis par l'écran.

| `approvalLevel` | Qui | Approbation |
|---|---|---|
| `founder` | Porteur de `HABILITATIONS` (super administrateur) | Tout dossier, même vide, sans dérogation à motiver ; le chauffeur peut travailler aussitôt. Il lit et décide aussi **son propre dossier**. |
| `chief` | Suppléant, chef examinateur | Tout dossier dont l'identité **et** le permis sont présents, en cours de validité et jugés acceptables ; sinon 409 `INCOMPLETE`. Jamais son propre dossier. |
| `examiner` | Tout autre agent ADMISSION | Ce qui est demandé avant l'envoi (K94), jugé acceptable ; le reste vient après (K97, 26 décembre 2026). Avant : K24, six photos, huit champs, vidéo d'identité acceptée. |

- **A37 et détail** : `GET /api/v1/admin/driver-applications/{id}` renvoie en plus `approvalLevel` et `own` (dossier du lecteur). La file et la lecture des photos et des pièces ne montrent son propre dossier qu'au super administrateur.
- **Trace** : le serveur ajoute lui-même une ligne `admission_waiver` (motif `RESPONSIBLE_DECISION`) par pièce du véhicule manquante. Cette table refuse toujours l'identité et le permis : une approbation sans eux est portée par la décision, avec un motif réservé (`APPROVED_WITHOUT_IDENTITY`, `APPROVED_WITHOUT_LICENCE`, `APPROVED_WITHOUT_ID_AND_LICENCE`), refusé en 400 dans toute requête et rendu sous la forme `APPROVED_WITH_WAIVER` avec la liste `waivers`. Journal : `DRIVER_APPROVED_INCOMPLETE` et `DRIVER_OWN_FILE_DECIDED`.
- **A32** : ce que cette approbation a laissé de côté ne bloque pas l'accès ; une identité acceptée puis expirée le bloque toujours.
- **A28** : un dossier `approved` auquel il manque des informations de la voiture accepte encore `PATCH /api/v1/driver-applications/{id}`, seulement pour remplir les champs vides. Un champ déjà déclaré ne change plus (409 `NOT_EDITABLE`). Sans `offeredPassengerSeats`, aucune demande de course n'arrive et aucun voyage ne peut être publié.

Preuves : `AdmissionReviewMySqlVerificationTest` (dossier vide du fondateur, le sien compris ; permis seul manquant ; suppléant et chef avec et sans permis ; examinateur ordinaire ; propre dossier refusé au suppléant et au chef ; motif réservé refusé ; double envoi ; voiture complétée après coup), `admin_test.dart`, `own_application_test.dart` et `driver_hub_test.dart`.

### K58 - Pièces envoyées après l'approbation (décision du fondateur du 16 décembre 2026)

« Le chauffeur validé envoie les pièces manquantes depuis son dossier, un examinateur les regarde, et il continue de rouler pendant ce temps. » Pas de délai ni de blocage : les deux ont été proposés et écartés.

Serveur : `DriverPieces`, `PieceReviews`, `DriverPiecesController` ; table `driver_piece_review` (migration V85), une ligne par pièce à examiner, avec sa décision. Le fichier reste dans `driver_document` ou `vehicle_photo`. La décision du dossier n'est jamais modifiée.

- **Ce qu'un chauffeur approuvé peut envoyer** : une pièce ou une photo absente, à corriger, expirée, ou reçue sans avoir jamais été jugée. Les envois gardent leurs routes (A29, A30), leurs contrôles de fichier et leur `Idempotency-Key`. Nouveaux refus, vérifiés avant de lire l'image puis de nouveau au moment d'écrire :
  - 409 `PIECE_STILL_VALID` : pièce acceptée et encore valable. La remplacer couperait son accès.
  - 409 `PIECE_UNDER_REVIEW` : un examinateur l'a déjà, y compris depuis un changement de situation. Exception : une pièce dont la date passe pendant l'attente peut être remplacée.
- **Pendant l'examen il roule** : envoyer une pièce ne change pas son accès. Une pièce refusée ensuite ne le coupe pas non plus. Une identité ou un permis **accepté puis expiré** bloque les nouvelles courses, comme avant (A32), même quand le fondateur avait approuvé sans lui ; l'acceptation du nouveau rouvre l'accès. L'acceptation se lit dans les décisions : une pièce expirée jugée de nouveau dans un autre dossier ne rouvre rien. Les pièces du véhicule qu'une dérogation a laissées de côté ne bloquent toujours pas.
- **À l'approbation** : ce qui a été envoyé sans être jugé entre dans la file ; ce qui attendait d'un dossier précédent du même compte est refermé.
- **Pendant un changement de situation** : une pièce acceptée et valable, avec laquelle il roule, ne peut pas être remplacée depuis le nouveau dossier.
- **Examen** : fonction `ADMISSION` avec la session d'administration. Personne ne voit ni ne décide ses propres pièces (403 `CONFLICT_OF_INTEREST`), sauf le super administrateur. Seuls les comptes ouverts et encore approuvés apparaissent.
- **Une seule décision** : compte, dossier puis pièce sont verrouillés dans cet ordre. Déjà décidée ou remplacée : 409 `ALREADY_DECIDED`. Date passée : 409 `PIECE_EXPIRED`, seule une correction est possible ; pour une identité ou un permis, c'est la date lue par l'agent qui compte (K59). Même agent, même décision, même clé : même réponse (`idempotentReplay: true`).
- **Motifs d'une correction** (listes fermées, aucun texte libre), les mêmes que pour un dossier :
  - photo : `PLATE_UNREADABLE`, `PHOTO_UNUSABLE`, `PHOTO_FRAMING`, `PHOTO_VEHICLE_MISMATCH`, `VEHICLE_NOT_ELIGIBLE` ;
  - identité et permis : `DOCUMENT_UNREADABLE`, `DOCUMENT_INCOMPLETE`, `DOCUMENT_EXPIRED`, `DOCUMENT_WRONG_TYPE`, `NAME_MISMATCH`, `LICENCE_CATEGORY_WRONG`, `DOCUMENT_FALSIFIED` ;
  - pièce du véhicule : `DOCUMENT_UNREADABLE`, `DOCUMENT_INCOMPLETE`, `DOCUMENT_EXPIRED`, `DOCUMENT_WRONG_TYPE`, `VEHICLE_MISMATCH`, `INSURANCE_NOT_COVERING`, `VEHICLE_NOT_ELIGIBLE`, `DOCUMENT_FALSIFIED`.
- **Journal** : `PRIVATE_FILE_READ` à chaque lecture d'image (routes existantes), `DRIVER_PIECE_DECIDED` à chaque décision, `DRIVER_OWN_PIECE_DECIDED` quand le super administrateur décide la sienne, `DRIVER_PIECE_DECISION_DENIED` quand un agent tente de décider la sienne (une ligne par minute au plus) (objet `driver_piece_review`, motif ou `ACCEPTED`).
- **Arrêter un chauffeur** : une correction demandée ne l'arrête pas. Devant une pièce falsifiée, l'agent demande son retrait (« Demandes de retrait ») ; l'écran le propose.

| Route | Corps ou paramètres | Réponse |
|---|---|---|
| `GET /api/v1/driver-applications/{applicationId}/pieces` | Aucun paramètre, aucun corps. | 200, les pièces de ce dossier approuvé. Dossier d'un autre ou inconnu : 404 ; pas approuvé : 409 `NOT_APPROVED`. |
| `GET /api/v1/admin/driver-pieces` | Rien, ou `after` avec le curseur de la page précédente. | 200, `{"items", "next"}`, la plus ancienne en tête, 50 par page. |
| `POST /api/v1/admin/driver-pieces/{pieceId}/decisions` | `Idempotency-Key` ; exactement `{"action": "accept"\|"request_correction", "reasonCode": ""\|motif}`, et `"endDate": "AAAA-MM-JJ"\|"none"` pour accepter une identité ou un permis (K59). | 200, `{"pieceId", "state": "accepted"\|"to_correct", "reasonCode", "decidedAt", "idempotentReplay"}`. |

Réponse du chauffeur, exactement : `{"applicationId", "category", "pieces", "serverTime"}`. Chaque pièce, exactement : `{"kind": "document"\|"photo", "code", "document", "explanation", "state": "missing"\|"received"\|"to_correct"\|"expired"\|"accepted", "reasonCode", "validUntil", "sentAt", "waiting", "sendable", "blocking", "needsRegistration"}`. `sendable` dit si l'envoi est possible, `blocking` si les nouvelles courses attendent cette pièce, `needsRegistration` si l'immatriculation doit d'abord être déclarée.

Ligne de la file, exactement : `{"pieceId", "kind", "code", "document", "fileId", "validUntil", "expired", "sentAt", "applicationId", "category", "firstName", "brand", "model", "color", "year", "own"}`. Ni compte, ni plaque, ni téléphone. Toutes les réponses sont `no-store`.

- **Application chauffeur** : « Mes pièces » dans « Mon profil chauffeur » et, quand une pièce bloque, dans « Mon accès chauffeur » ; en français et en anglais. **Administration** : « Pièces à examiner » depuis « Candidatures à examiner », et une ligne dans « À traiter » ; l'écran exige d'afficher l'image avant d'accepter (le serveur, lui, ne le vérifie pas ; le journal dit qui l'a lue). Le message d'approbation invite à envoyer les pièces depuis « Mes pièces ».
- **Suppression du compte** : les lignes de cette table sont effacées avec le compte.
- **Limites connues** : une pièce encore valable ne se renouvelle pas à l'avance ; un mauvais fichier envoyé attend la décision d'un agent avant d'être refait ; le chauffeur lit la décision dans l'application, sans notification ; une identité ou un permis accepté sans date avant K59 garde cette absence de date.

Preuves : `DriverPiecesMySqlVerificationTest` sur MySQL (envoi et accès gardé, autre chauffeur, dossier non approuvé, pièce encore valable ou en examen, double envoi simultané, fichier ou date invalide, refus sans coupure, identité et permis expirés, file et pages, propres pièces, agent sans la fonction, deux examinateurs en même temps, changement de situation, pièce expirée jugée ailleurs, retour d'un ancien serveur), `DriverPiecesControllerTest`, `AccountDeletionMySqlVerificationTest`, `driver_pieces_test.dart` dans les deux applications, `review_reasons_test.dart`.

### K59 - Date de fin lue par l'agent (décision du fondateur du 16 décembre 2026)

« L'agent saisit la date lue. » Avant, une identité ou un permis envoyé sans date et accepté n'expirait jamais et ne pouvait plus être remplacé.

- **Quand** : chaque fois qu'un agent accepte une identité (`IDENTITY`) ou un permis (`DRIVING_LICENCE`), dans l'examen d'un dossier (A38) comme dans « Pièces à examiner » (K58), même si le chauffeur avait écrit une date.
- **Champ** : `endDate`, soit `"AAAA-MM-JJ"`, soit `"none"` quand aucune date n'est imprimée sur la pièce. Autre écriture : 400.
- **Refus** : 409 `END_DATE_REQUIRED` sans ce champ ; 409 `PIECE_EXPIRED` si la date est passée au Cameroun ; 400 `INVALID_REQUEST` à plus de 50 ans, ou avec une photo, une pièce du véhicule ou une demande de correction. Un refus n'écrit rien.
- **Effet** : la date lue remplace celle du chauffeur dans `driver_document.valid_until`. Elle décide de l'accès (A32) et du moment où la pièce peut être remplacée. Une pièce que le chauffeur avait datée par erreur d'un jour passé peut donc être acceptée avec la vraie date.
- **Journal** : `DRIVER_DOCUMENT_END_DATE` sur la pièce, avec l'agent et ce qu'il a changé, jamais la date elle-même : `DATE_CONFIRMED`, `DATE_ADDED`, `DATE_CHANGED`, `DATE_REMOVED`, `NO_DATE_CONFIRMED`.
- **Même clé, autre date** : 409 `IDEMPOTENCY_KEY_REUSED`.
- **Réponses** : inchangées. `endDate` n'apparaît dans aucune ; le chauffeur lit sa date dans `validUntil`.
- **Écran** : le champ est vide (dans « Pièces à examiner », il n'apparaît qu'une fois l'image affichée) ; la date du chauffeur est affichée pour comparer, jamais recopiée. Aucune migration : les pièces acceptées avant gardent leur date ou leur absence de date, et sont relues seulement si elles sont jugées de nouveau.

Preuves : `DriverPiecesMySqlVerificationTest`, `AdmissionReviewMySqlVerificationTest`, `DriverPiecesControllerTest`, `AdmissionReviewControllerTest`, `driver_pieces_test.dart` et `admin_test.dart` (administration).

### K60 - Retraits pas encore activés chez le prestataire (demande du fondateur du 16 décembre 2026, « oui affiche le »)

Le 16 décembre 2026, SasPay refuse encore tous les retraits d'Ouimoon avec le code `payout_not_enabled` : lui seul peut les activer. En attendant, l'application annonce « Retraits en maintenance » (K64 ; « bientôt ouverts » jusqu'au 17 décembre) au lieu de montrer un échec.

- Le serveur garde sur le retrait le code court donné par le prestataire quand il refuse tout de suite (`withdrawal.refusal_code`, migration V86) : jamais une phrase, un numéro ou un nom. Un code plus long que 64 caractères n'est pas gardé ; l'argent est rendu dans tous les cas.
- Les retraits sont « bientôt ouverts » (`soon`) quand le prestataire a refusé un retrait avec `payout_not_enabled` et n'en a accepté aucun depuis. Une autre raison de refus, ou une réponse qui n'arrive pas, n'y change rien. Aucun réglage à part : l'état se lit dans la base et survit à un redémarrage.
- Pendant ce temps, une demande reçoit 503 `WITHDRAWALS_SOON` (409 avant K64) sans aucune ligne au registre. Seule une demande faite dix minutes après la dernière va jusqu'au prestataire, pour savoir s'il a ouvert ; refusée, elle rend tout, frais compris, et reçoit la même réponse.
- Le premier retrait accepté par le prestataire rouvre pour tout le monde, sans bouton à toucher. Il faut donc que quelqu'un essaie : quand SasPay confirme l'activation, le fondateur fait un retrait de 2 000 F, dix minutes après le dernier essai.
- Les contrôles habituels passent avant : numéro de la personne, sceaux, solde, arrêt de sécurité (K34). Un autre motif de refus reste un échec de ce retrait, avec sa fenêtre « Retrait non envoyé ».
- La même demande répétée (`Idempotency-Key`) n'est jamais envoyée deux fois. Elle reçoit la même réponse, puis un retrait `failed` une fois les retraits ouverts. L'application prend une nouvelle clé à l'essai suivant.
- « Mon argent » affiche l'annonce avant tout essai. Si cette lecture échoue, la page s'affiche quand même, sans l'annonce.
- Le super administrateur reste prévenu par e-mail de chaque motif de refus (une fois par heure au plus).

### K61 - Notifications de l'équipe dans l'administration (demande du fondateur du 16 décembre 2026)

« Je veux être notifié par mon compte admin et que les autres membres le soient aussi sur ce qui concerne leur travail. » Choix du fondateur : il reçoit tout, réglable sujet par sujet ; téléphone et cloche ; urgences jour et nuit ; un son seulement pour les urgences.

| Route (`/api/v1/admin/notices`) | Contenu |
|---|---|
| `GET /unread` | `{count, urgent}` : le chiffre de la cloche |
| `GET` | `{notices, asOf}` : 100 lignes au plus, d'abord ce qui attend encore (les urgences en tête), puis ce qui est traité. Une ligne : `id, kind, text, many, section, urgent, since, read, done` |
| `POST /read` | exactement `{"asOf"}` : marque comme lues les lignes que la liste a montrées à ce moment, pas les autres. 204 |
| `GET /settings` | `{subjects: [{code, label, on, always}], devices: [{id, label, since, refusedSince}], publicKey, maxDevices}` |
| `PUT /subjects/{code}` | exactement `{"state": "on"\|"off"}`. 404 pour le sujet d'un autre poste, 400 pour un sujet urgent |
| `POST /devices` | exactement `{"token", "confirm": "yes"\|"no"}` : ce navigateur, pour la personne connectée ; avec `yes`, une notification tout de suite (10 par heure) |
| `DELETE /devices/{id}` | 204 ; 404 pour l'appareil d'un autre |

Session et code de l'administration exigés partout ; réponses jamais gardées en cache.

**Qui reçoit quoi.** La liste part des droits en vigueur, relus à chaque lecture et à chaque envoi :

- Examinateur : dossier de chauffeur, pièce, vidéo d'identité, état d'un véhicule ; au responsable seulement, un retrait de chauffeur à décider.
- Service client : danger signalé (urgent), signalement, litige de paiement, voyage bloqué ou place à régler, e-mail sans réponse si la boîte lui est ouverte.
- Finances : paiement ou retrait à régler, remboursement à accorder, écart avec SasPay, retraits arrêtés (urgent) ; au responsable, une offre à accorder.
- Marketing : son offre accordée ou refusée. Ressources humaines et responsables : une personne invitée est arrivée.
- Suppléant : dossiers, assistance, données personnelles, offres et équipe, jamais l'argent. Fondateur : tout.
- Jamais ce qui concerne la personne elle-même : son dossier, sa course, son argent, sa demande, son offre. Le fondateur examine seul son propre dossier.

**Règles.**

- Une notification par chose qui attend (`staff_notice`, une seule ligne ouverte par sujet) ; elle se ferme quand la chose est traitée, par qui que ce soit. Deux serveurs en même temps n'en font qu'une.
- Une personne qui arrive, change de poste ou rallume un sujet reçoit dans les cinq minutes ce qui attend déjà, en une seule notification. Une nouvelle (offre décidée, arrivée) n'est pas redite.
- De 7 h à 21 h à Douala, dix minutes au moins entre deux notifications ordinaires ; la nuit, tout est gardé pour une seule notification à 7 h. Ce qui est lu ou traité entre-temps ne part pas.
- Danger signalé et retraits arrêtés : à toute heure, avec un son court, une fois. Ces deux sujets ne se coupent pas. « Retraits arrêtés » n'est annoncé qu'après trois minutes, parce qu'un doute passager du contrôle d'argent se lève seul en deux à trois minutes.
- Cinq appareils au plus par personne. Un appareil en panne est réessayé seul, vite puis toutes les dix minutes, tant que la chose attend et n'est pas lue ; celui qui a déjà reçu ne sonne pas deux fois. Un appareil disparu est oublié ; un appareil qui refuse est signalé dans les réglages, avec « Réactiver ».
- Lignes gardées 30 jours après la fin.

**Vie privée et sécurité.** La notification dit le genre de travail et un nombre : jamais un nom, un montant, un numéro ni une référence. L'adresse d'un appareil est chiffrée et n'est acceptée que chez les services de notification connus. Elle est effacée à la déconnexion, au retrait de l'équipe, au remplacement du double code, au changement de mot de passe et à la suppression du compte. Les clients et les chauffeurs ne reçoivent rien de tout cela : la règle « seules les courses sonnent » ne change pas pour eux.

**Écran.** Cloche en haut de l'administration. Sur iPhone, l'administration doit d'abord être ajoutée à l'écran d'accueil. Toucher une notification ouvre la page relue ; si quelque chose est en cours (texte, fenêtre, examen), une question propose « Rester ici » ou « Ouvrir ». Quand un appareil ne reçoit plus rien (déconnexion, nouveau mot de passe, retrait depuis un autre appareil, refus du navigateur), l'administration le dit à l'ouverture suivante, avec « Réactiver ».

**Limites connues.** « Comparaison avec SasPay en retard » et « Budget d'e-mails atteint » restent dans « À traiter », sans notification. Un deuxième e-mail dans une conversation déjà sans réponse n'est pas annoncé de nouveau.

Preuves : `StaffNoticesMySqlVerificationTest`, `StaffNoticesControllerTest`, `AccountDeletionMySqlVerificationTest` ; `staff_notices_test.dart` et `web_test/push_sw.test.mjs` (administration).

### K62 - « Es-tu bien arrivé ? » (demande du fondateur du 16 décembre 2026, « Demander au client »)

**Depuis le 29 décembre 2026** (« c'est uniquement à l'arrivé validé par les deux parties que l'argent arrive instantanément sur le compte chauffeur », puis « Payé après 10 min (Recommandé) ») : **toute** course que son chauffeur termine garde son argent bloqué jusqu'à la réponse du client. Le délai pour répondre dépend de l'endroit (voir ci-dessous).

**Depuis le 31 décembre 2026** (« GPS du client s'il est au bon endroit et en plus on lui pose la question de s'il est bien arrivé après 10min ca valide automatiquement ») : c'est le téléphone **du client**, et plus celui du chauffeur, qui donne les **10 minutes**.

- **Client au point d'arrivée** (500 m ou moins à vol d'oiseau, jamais plus de la moitié du trajet), sans réponse : le chauffeur est payé 10 minutes après la fin, ou 10 minutes après la position du client si elle arrive ensuite (jamais plus que le délai de contestation).
- **Client ailleurs**, sans réponse (1er janvier 2027, K118) : jamais payé tout seul. **Une heure** après la fin, une contestation de paiement s'ouvre et l'assistance décide.
- **Position du client inconnue**, sans réponse (1er janvier 2027, K118) : le chauffeur est payé **une heure** après la fin, où qu'il ait terminé, y compris quand le serveur a fermé la course.
- Les deux délais ne dépassent jamais le délai de contestation de la course (1 à 4 heures).
- **Quand la position compte.** À bord, seulement pour dire « au point d'arrivée », et si elle a 2 minutes au plus à la fin. Sinon, la première reçue dans les 10 minutes après la fin, une seule fois : un client descendu trop tôt qui finit à pied ne fait pas payer le chauffeur. Une course fermée par le serveur n'en tient pas compte.

| Route | Contenu |
|---|---|
| `GET /api/v1/me/arrivals` | Les courses terminées du compte dont l'argent attend, 50 au plus, la plus récente d'abord. Une ligne : `{reservationId, createdAt, viewerRole: client\|driver, state: asked\|disputed, answerBefore, metres, driverXaf, incidentId}` |
| `POST /api/v1/rides/{rideId}/arrival-answer` | Corps exactement `{"arrived": true\|false}`. Répond la même ligne, avec `confirmed` après un oui et `disputed` après un non |
| `POST /api/v1/rides/{rideId}/arrival-position` | Corps exactement `{"latitude", "longitude"}` : où est le téléphone du client. 204, que la position compte ou non. Seul le client de la course (sinon 404) |

- `createdAt` est l'heure de la commande, celle qu'« Activité » affiche. `answerBefore` est la fin du délai pour répondre (10 minutes quand le client est au point d'arrivée, une heure sinon) ; il est vide après une contestation. Payé sans réponse, le client garde son délai de contestation entier. Entre la fin du délai et le passage qui paie, une minute au plus, la ligne disparaît pour le client et reste `asked` pour le chauffeur : sa part n'est jamais dite gagnée avant d'être versée. `metres` est vide quand la position n'était pas connue. `driverXaf` vaut 0 pour le client : il ne voit jamais la part du chauffeur.
- Seul le client de la course répond. Pour toute autre personne, chauffeur compris, la course n'existe pas (404).
- Une réponse, une seule fois : la même réponse répétée ne change rien, une autre reçoit 409 `ALREADY_ANSWERED`. 409 `ARRIVAL_NOT_ASKED` quand rien n'a été demandé, 409 `ANSWER_CLOSED` après le délai, pour un oui quand le client conteste déjà le paiement, ou pour un non quand l'assistance a déjà clos le paiement par une décision définitive.
- **Oui** : la course est partagée tout de suite, dans la même opération : l'argent quitte l'espace « en sécurité » du client et entre dans les gains du chauffeur, et les écrans ouverts des deux relisent leur course. **Sans réponse** : un passage chaque minute la partage une fois le délai passé, ou la donne à l'assistance (journal `ARRIVALS_SETTLED`, `referred`). Cette contestation ouverte par le serveur ne compte pas non plus dans les limites du client. Les bonus de parrainage suivent la date de fin de la course, pas celle du partage.
- **Non** : une contestation de paiement s'ouvre, avec la distance mesurée. Elle ne compte pas dans les trois contestations par mois. L'argent attend tant que cette contestation n'est pas décidée ou qu'un remboursement est demandé. Remboursement accordé : la course est partagée puis reprise dans la même opération. Décision sans remboursement, ou remboursement refusé : le chauffeur est payé au passage suivant.
- Seule la contestation de paiement du client retient l'argent. Un signalement d'un autre type (danger, espèces demandées, objet perdu…) ne change rien à la règle et ne se devine pas dans ce que lit le chauffeur (« Assistance seule », 12 décembre 2026).
- La notification envoyée au client reste en attente sur son téléphone éteint aussi longtemps qu'il peut répondre.
- Une course sans argent au registre ne pose aucune question. La fin automatique après deux heures (course jamais fermée par le chauffeur) pose la même question depuis le 29 décembre 2026 : la distance est inconnue, le client a donc une heure pour répondre (K118), et la notification `arrival_question` le lui demande.
- Un compte dont une course attend encore ne peut pas être supprimé (`RIDE_IN_PROGRESS`).
- Colonnes `arrival_asked_at`, `arrival_distance_m`, `arrival_answer`, `arrival_answered_at`, `arrival_held` de `ride_reservation` (migration V88) ; `arrival_client_near`, `arrival_client_distance_m`, `arrival_client_at`, `arrival_referred_at` et les colonnes de K118 (migration V134). La position du client n'est jamais gardée, seulement sa distance. Aucune ligne existante n'est modifiée.

**Écrans.** Client : la question s'ouvre quand la course suivie se termine (pour cette course seulement), à l'ouverture de l'application et à chaque retour, et dit de quelle course elle parle ; celle d'une course passée attend quand une autre course ou une recherche est en cours ; on peut la fermer, elle revient, et le détail de la course dans « Activité » garde un bouton pour répondre. L'écran de la course finie garde aussi l'argent en vue et un bouton « Dire si je suis bien arrivé » tant que la réponse manque ; touché trop tard, il le dit. L'état se relit seul à la fin du délai, après une réponse donnée ailleurs dans l'application, et quand une lecture s'est perdue ; « payés » ne s'écrit qu'une fois l'argent parti. Près de l'arrivée, la question ne parle pas de distance. Chauffeur : dès que le client a payé, sa part se lit sur la course, « en attente de versement », avec un sablier ; elle n'est annoncée gagnée qu'une fois versée. « Mon argent » a une carte « Versement en attente » (courses en cours, terminées, signalées, voyages), jamais comptée dans les gains. Loin de l'arrivée, une fenêtre le prévient avant de terminer (« Continuer la course » ou « Terminer quand même ») ; tant que le serveur n'a pas répondu, l'écran ne dit jamais que la part est dans les gains. Une application d'avant cette règle continue de marcher : sans réponse, le chauffeur est payé à la fin du délai.

**Limites connues.** Une application fermée n'envoie rien : la position du client est alors inconnue et l'attente dure une heure. Une application pas encore mise à jour non plus. Un client qui coupe sa position allonge l'attente, sans jamais être remboursé pour cela.

**Retour en arrière.** Un serveur d'avant cette règle ne partage pas les courses qui attendent : leur argent reste bloqué, sans être perdu, jusqu'au retour de la version qui la connaît. Un serveur du 16 au 28 décembre 2026 les partage aussi, au bout du délai de contestation au lieu de 10 minutes : le délai est calculé, rien de plus n'est écrit dans la base.

Preuves : `ArrivalQuestionMySqlVerificationTest`, `RideArrivalControllerTest`, `ArrivalDistanceTest`, `arrival_question_test.dart`.

### K63 - « Argent en sécurité », d'abord « Argent gardé » (demandes du fondateur du 16 et du 29 décembre 2026)

« Je voulais que l'argent reste dans un espace visible par le client mais pas sur son solde » : ce qu'un client a payé et que personne n'a encore reçu se lit à part, jamais dans son crédit.

| Route | Contenu |
|---|---|
| `GET /api/v1/wallet/held` | `{totalXaf, items}`. Une ligne : `{kind: ride\|voyage, reservationId, createdAt, amountXaf, state}`, la plus récente d'abord, 50 au plus ; `totalXaf` compte tout |

- `state` d'une course : `paid` (payée, pas encore à bord), `riding` (à bord), `asked` (attend la réponse à « Es-tu bien arrivé ? », K62), `disputed` (l'assistance décide), `leaving` (plus rien ne retient l'argent : délai de réponse passé, ou contestation décidée ; le chauffeur va être payé). Une contestation déjà décidée n'est jamais redemandée au client ; un remboursement qui attend la finance reste `disputed`.
- `state` d'une place de voyage : `paid` jusqu'à l'arrivée prévue, puis `leaving` (le chauffeur sera payé seul 24 h après, sauf signalement) ou `disputed` (voyage jamais démarré avant cette arrivée, ou problème signalé par le passager une fois l'heure du départ passée : l'assistance décide). Mêmes règles que le partage des places payées (15 décembre 2026).
- `amountXaf` est ce que le client a payé lui-même, lu dans le registre d'argent : jamais la part offerte par Ouimoon, jamais plus que le prix, même si une ligne de la base est changée à la main.
- Le compte est celui de la session. Personne d'autre, chauffeur compris, n'apprend ce qu'un client a payé.
- C'est une lecture : cet argent ne peut être ni dépensé ni retiré, et aucune règle de partage ou de remboursement ne change. Aucune migration.
- Une route à part, et non un champ de plus dans `GET /api/v1/wallet` : les applications déjà ouvertes refusent une réponse qui a un champ inconnu. Sans cette route (404), l'application n'affiche simplement pas l'espace : le serveur se met donc en ligne avant l'application.
- Le crédit et l'argent gardé affichés viennent de la même lecture : une somme rendue n'est jamais comptée deux fois. Une lecture perdue se dit à l'écran.

**Écrans** (mots du 29 décembre 2026 : « ca doit lui dire que son argent à été mis en sécurité »). « Mon argent » : une carte « Argent en sécurité » sous le crédit, avec ce que chaque somme attend et un bouton « Répondre » quand c'est le client qui est attendu ; la page se relit seule toutes les 15 secondes tant qu'une somme attend, et une lecture perdue ne change rien à l'écran. « Compte » : « + 280 F en sécurité » sous le solde. Pendant la course payée et sur une place de voyage confirmée : « 280 F en sécurité chez Ouimoon », qui ouvre « Mon argent ». Juste après le paiement, la fenêtre dit que l'argent est en sécurité, quand il part et quand il revient. Avant de payer, la phrase dit la même chose. Une somme rendue dit où elle est revenue : dans le crédit Ouimoon, pas sur le compte Mobile Money.

Preuves : `ArrivalQuestionMySqlVerificationTest`, `VoyageLiveMySqlVerificationTest`, `IncidentRefundMySqlVerificationTest`, `PaymentControllerTest`, `held_money_test.dart`, `server_answers_test.dart`.

### K64 - Retraits « en maintenance », dit aussi par les pages restées ouvertes (demande du fondateur du 17 décembre 2026)

« Dire que c'est en maintenance pour le moment. » Sa vidéo montrait une page ouverte avant le 16 décembre : elle ne connaissait pas `WITHDRAWALS_SOON` et affichait « La réponse n'a pas pu être vérifiée. Réessaie. »

- `POST /api/v1/withdrawals` répond **503** `WITHDRAWALS_SOON` au lieu de 409. Le corps, le code et toutes les règles de K60 ne changent pas : rien ne quitte la poche.
- Une page qui ne connaît pas ce code lit un 5xx comme « Le paiement est momentanément indisponible. Réessaie plus tard. », sans rien recharger.
- L'application à jour lit le code dans le 503, et encore dans l'ancien 409 : serveur et site se mettent en ligne dans n'importe quel ordre.
- Écrans : « Retraits en maintenance » dans « Mon argent » ; la touche « Retirer » le dit tout de suite, avant tout formulaire. « Essayer quand même » reste possible : le premier retrait accepté par le prestataire rouvre pour tout le monde (K60).

Preuves : `PaymentControllerTest`, `server_answers_test.dart`, `payments_test.dart`. Aucune migration.

- **Depuis le 18 décembre 2026** (choix du fondateur, « Oublier les anciens refus ») : seuls comptent les retraits créés depuis l'activation par SasPay (17 décembre 2026, 9 h 30 UTC). L'ancien refus ne fait donc plus afficher « Retraits en maintenance », et la demande suivante part chez SasPay sans attendre. Un nouveau refus `payout_not_enabled` ramène l'annonce. Preuve : `OnePaymentPerServiceMySqlVerificationTest.theRefusalsFromBeforeTheActivationAreForgotten`.

### K65 - « Nouvelle version d'Ouimoon · Mettre à jour » (accord du fondateur du 17 décembre 2026, « Oui, ajoute-la »)

Un onglet peut rester ouvert des jours : il garde alors l'ancienne version et ses anciens messages. Le site (et lui seul, pas les applications Android) propose désormais la nouvelle.

- **Savoir.** Trois secondes après l'ouverture, la page demande l'empreinte (`Etag`) de `main.dart.js` : `HEAD`, même origine, sans cache et sans cookie, sans rien dire de la personne. Quand la personne revient sur Ouimoon, elle la redemande, au plus une fois toutes les cinq minutes. Une empreinte différente annonce une autre version. Sans réponse claire (réseau, serveur qui redémarre), rien n'est proposé.
- **Serveur web.** Il doit donner un `Etag` à `main.dart.js` et servir le site en `no-cache` : c'est déjà le cas de Caddy. Aucune route de l'API, aucun changement de configuration, rien à ajouter à la construction.
- **Écrans.** Une barre au-dessus des onglets de l'accueil, et en haut de « Mon argent ». Elle ne prend aucune place le reste du temps.
- **Jamais au mauvais moment.** Cachée pendant une recherche ou une course du client, quand un chauffeur est en ligne ou transporte quelqu'un, et pendant un voyage dont le téléphone envoie la position : une page rouverte couperait la sonnerie jusqu'au premier toucher.
- **Jamais toute seule.** La page se rouvre seulement si la personne touche « Mettre à jour », et seulement si le site répond ; sinon la barre dit « Pas de connexion. Réessaie dans un instant. ».

Les pages ouvertes avant cette version ne connaissent pas la barre : il faut les fermer et rouvrir une dernière fois.

Preuves : `new_version_test.dart`, `voyage_live_test.dart`. Aucune migration.

### K67 - Courses dans le Nord de la France (fondateur, 18 décembre 2026 : « rends la utilisable ici », « en tout cas dans ma région du nord », « ouimoon.com pour tous »)

(K66 est gardé pour la carte Mapbox des clients.)

- **Zone.** Tout le Cameroun comme avant, plus le département du Nord, décrit par huit cercles : Lille 30 km, Dunkerque 25 km, Valenciennes 22 km, Hazebrouck, Douai, Cambrai, Maubeuge et Avesnes 20 km. Chaque cercle touche le suivant ; les bords débordent de quelques kilomètres sur le Pas-de-Calais et la Belgique.
- **Une seule région par course.** Départ et arrivée au Cameroun, ou départ et arrivée dans le Nord. Sinon 422 `OUTSIDE_SERVICE_AREA`, sans appel au fournisseur, pour le devis comme pour l'aperçu sans compte.
- **Ville du devis.** `city_code` vaut le cercle du départ (`LILLE`, `DUNKERQUE`...) ; au Cameroun, rien ne change.
- **Recherche d'adresses.** Un `near` dans le Nord est gardé et la recherche Google porte sur la France et la Belgique (`includedRegionCodes` `fr`, `be`). Un `near` au Cameroun, ailleurs ou absent : le Cameroun seul, comme avant.
  Avec la carte Mapbox des clients (K66), le Cameroun cherche dans notre liste de lieux et un `near` dans le Nord passe par les adresses ouvertes de l'État français (IGN Géoplateforme, Base Adresse Nationale et lieux nommés, licence ouverte ; fondateur, 18 décembre 2026 : « Adresses de l'État »), jamais par Google, dont les lieux ne peuvent pas être montrés sur une carte Mapbox, ni par la recherche temporaire de Mapbox, dont les résultats ne peuvent pas être gardés dans une course. Un lieu du Nord a l'identifiant `fr_<latitude×10⁶>_<longitude×10⁶>` : son point est relu sans nouvel appel et refusé hors du Nord servi. La source « IGN, Base Adresse Nationale » est citée sous les résultats (`IgnPlacesProviderTest`, `RegionPlacesProviderTest`).
- **Signalements de route.** Un point du Nord est accepté comme un point du Cameroun, pour signaler comme pour lire les signalements autour ; ailleurs, toujours `INVALID_REQUEST`.
- **Administration.** Les clients actifs par ville montrent les villes du Nord sous leur nom (« Lille »).
- **Inchangé.** Grille de prix, F CFA, paiements par MTN et Orange Money du Cameroun, voyages entre villes du Cameroun. Le message hors zone de l'application nomme les deux régions.

Preuves : `ServedAreasTest`, `GooglePlacesProviderTest`, `PublicPreviewControllerTest`, `QuoteMySqlVerificationTest.theNordInFranceIsServedAsCameroonIs`, `RoadReportRulesTest`, `server_answers_test.dart`, `city_ride_test.dart`. Aucune migration.

### K68 - Type d'appareil à l'ouverture (fondateur, 18 décembre 2026 : « Oui, le type seulement », « Totaux + recherche »)

- **Envoi.** `PUT /api/v1/me/device` avec la session du client et le corps `{"kind": "..."}`, rien d'autre (400 sinon, y compris un paramètre dans l'adresse). `kind` vaut `iphone_home`, `iphone_browser`, `android_store`, `android_home`, `android_browser` ou `computer`. Réponse 204 `no-store`, que la ligne soit écrite ou non : le même type n'est réécrit qu'après 10 minutes. 401 sans session valable. Le compte est celui de la session, jamais un identifiant envoyé.
- **Table.** `account_device` (migration V89) : un compte, un type, la dernière ouverture. La base refuse un autre type. La fermeture du compte efface ses lignes.
- **Totaux.** `GET /api/v1/admin/statistics/devices`, fonction `STATISTICS`, sans paramètre : `{"generatedAt", "days": 30, "kinds": [{"kind", "people"}] dans l'ordre ci-dessus, "people"}`. Comptes actifs seulement ; quelqu'un sur deux types compte dans chacun et une fois dans `people`. Relue en moins de 5 secondes par la même session d'administration : la même réponse, une seule ligne au journal, jamais de refus (26 décembre 2026) ; chaque lecture au journal (`ACCOUNT_DEVICES_READ`).
- **Recherche.** `POST /api/v1/admin/devices/search` avec `{"email": "..."}`, fonction `HABILITATIONS`, ou `DIRECTION` depuis K106 (403 pour les autres, statistiques comprises). Réponse `{"found": false, "devices": []}` ou `{"found": true, "devices": [{"kind", "lastOpenedAt"}]}`, du plus récent au plus ancien. 30 recherches par heure et par personne (429, `Retry-After: 3600`). Chaque recherche est au journal (`ACCOUNT_DEVICE_SEARCH`) avec le compte trouvé ou `NONE`, jamais l'adresse ; une adresse mal formée (400) n'y est pas.
- **CORS.** `PUT /api/v1/me/device` est permis depuis ouimoon.com ; les deux routes d'administration ne répondent qu'aux origines de l'administration.

Preuves : `AccountDevicesMySqlVerificationTest`, `AccountDeviceControllerTest`, `AccountDeletionMySqlVerificationTest`, `AdminWebCorsConfigurationTest`, `connection_zone_test.dart`, `device_kinds_test.dart`.

## Plafond des cartes : compté en base, réglable, alerte au fondateur (19 décembre 2026)

Le fondateur, après l'audit d'ouverture : « Les 4 corrections ».

- **Compté en base.** Chaque service de cartes (`mapbox_routes`, `google_routes`, `google_places`) écrit où en est son plafond du jour UTC dans la table `maps_allowance` (migration V91) : le plus grand nombre d'appels connu, le plafond et l'heure. Seuls des nombres y sont gardés : aucun point, recherche ou compte. Un redémarrage reprend le compte du jour au lieu de donner un nouveau plafond. Si la base ne répond pas, le compte repart de zéro et les prix continuent.
- **Réglable sur le serveur.** `WAKA_MAPBOX_DAILY_LIMIT` (3 000 par défaut), `WAKA_GOOGLE_ROUTES_DAILY_LIMIT` (1 000) et `WAKA_GOOGLE_PLACES_DAILY_LIMIT` (300) acceptent de 100 à 100 000 appels par jour, sans nouvelle version. Toute autre valeur arrête le démarrage, pour qu'une faute de frappe ne supprime jamais la limite. Au-delà des quotas gratuits, chaque appel est facturé : c'est au fondateur de relever la valeur.
- **Alerte.** Deux alertes de l'équipe, `MAPS_NEAR` (80 % du plafond du jour) et `MAPS_SPENT` (plafond atteint, plus de prix pour les clients), sujet « Plafond des cartes », page Statistiques. Elles vont au seul fondateur et se ferment d'elles-mêmes le lendemain.
- **Prix gardés par quartier.** La route d'un devis est gardée 12 heures pour les deux points arrondis à environ 110 m (trois décimales) : le client suivant du même quartier vers le même endroit ne coûte aucun appel. Le prix est recalculé chaque fois, et la limite par compte ne compte que les nouvelles mesures.

Preuves : `MapboxRoutesProviderTest`, `GoogleRoutesProviderTest`, `QuoteMySqlVerificationTest` (`theNextClientOfTheSameNeighbourhoodCostsNoMapsCall`), `StaffNoticesMySqlVerificationTest` (`theMapsAllowanceIsToldToTheFounderAloneAtEightyPercentThenSpent`), `MapsLimitSettingTest`.

## Changement de carte : Google ou la carte Ouimoon, pour les passagers et pour les chauffeurs (20 décembre 2026)

Le fondateur : « fais en sorte que quand je migrerai vers une autre carte qu'il n'y ait pas de friction dans le changement », « Bouton dans l'admin », « mais pas que le basculement sur le passager hein chauffeur compris aussi », « Notre moteur ».

- **Le choix.** Table `maps_choice` (migration V94) : une ligne par public (`passengers`, `drivers`), `google` ou `ouimoon`, la carte d'avant, l'heure et l'auteur. Pas de ligne veut dire Google. Chaque changement est gardé à part dans `maps_choice_change`, jamais modifié. Le serveur relit le choix toutes les 30 secondes au plus ; si la base ne répond pas, il garde le dernier choix connu.
- **Le bouton.** `GET /api/v1/admin/maps`, fonction `HABILITATIONS`, ou `MAPS` depuis K106 (403 `ACTION_NOT_ALLOWED` pour les autres) : `{"passengers", "drivers"}` chacun `{"provider", "previous", "changedAt", "refusedReason"}`, puis `engineAnswers`, `googleConfigured`, `googleRoutesUsed`, `googleRoutesLimit`, `googlePlacesUsed`, `googlePlacesLimit`, `changesLeftToday`. `refusedReason` dit pourquoi l'autre carte n'est pas possible maintenant, ou `null`. `PUT /api/v1/admin/maps/{passengers|drivers}` avec exactement `{"provider": "google" | "ouimoon"}` (256 octets au plus, 413 au-delà) et une `Idempotency-Key` ; réponse 200 avec la même vue, `no-store`. Refus 409 `MAPS_ENGINE_DOWN` (notre moteur ne répond pas), `MAPS_PLACES_MISSING` (notre liste de lieux manque), `MAPS_GOOGLE_KEY_MISSING` (pas de clé Google sur le serveur), toujours après les droits ; 409 `IDEMPOTENCY_KEY_REUSED` ; 429 `RATE_LIMITED` avec `Retry-After` au-delà de 20 changements en 24 heures ; 400 pour tout autre corps. Choisir la carte déjà choisie ne change rien et ne compte pas. Chaque changement est au journal (`MAPS_PROVIDER_CHANGED`, `GOOGLE_TO_OUIMOON` ou `OUIMOON_TO_GOOGLE`).
- **Lecture sans compte.** `GET /api/v1/public/maps` : exactement `{"passengers": "google|ouimoon", "drivers": "google|ouimoon", "streets": {"day": "/assets/assets/carte/ouimoon-jour.json", "night": "/assets/assets/carte/ouimoon-nuit.json"}}`, `Cache-Control: max-age=30`. `streets` : chemins, sur notre site, de nos styles jour et nuit (tuiles OpenFreeMap, avec les rues, l'eau et les bâtiments de la carte du fondateur, 20/12/2026) ; l'application garde sa propre copie. Jamais de clé, de jeton ni d'identifiant de style : celui de Google reste dans la construction du site. 60 lectures par 15 minutes et 1 000 par jour par adresse, 20 000 par heure et 200 000 par jour en tout (429 au-delà) ; un paramètre dans l'adresse : 400.
- **En-tête de l'écran.** Chaque requête des applications dit quelle carte son écran montre : `X-Ouimoon-Carte: google` ou `ouimoon`, une fois (deux en-têtes ou une autre valeur : 400 avant tout). Sans en-tête (une ancienne application), le serveur compte « ouimoon ». Un tracé ou un lieu venu de Google ne part que vers un écran qui montre Google (conditions de Google, 3.2.3) ; les autres écrans reçoivent les tracés de notre moteur, ou aucun, et la recherche de nos lieux. Le tracé d'un devis mesuré par Google est redessiné par notre moteur pour un écran Ouimoon, une fois par devis. Les noms écrits sur notre carte (`map-places`) sont servis quel que soit le choix. L'en-tête est permis depuis l'autre origine du site des chauffeurs (CORS).
- **Santé du moteur.** `GET /api/v1/health/maps`, sans compte : 200 `{"ok": true}` ; 503 `{"ok": false, "reason": "ROUTE_ENGINE_DOWN"}` seulement quand un des deux publics est sur la carte Ouimoon et que notre moteur ne répond pas (question posée une fois par minute au plus). `/api/v1/health` ne change pas. La surveillance extérieure lit cette adresse et écrit au fondateur « Notre moteur de routes ne répond pas », avec ce qu'il faut faire (remettre Google dans la section « Cartes »).
- **Notre moteur.** Sur cette machine seulement (`WAKA_ROUTE_ENGINE`, `http://127.0.0.1:<port>` ou `localhost`), 8 questions à la fois, 6 secondes au plus. Les prix d'un public mesurent avec le service de sa carte ; la route gardée par quartier est rangée par service.

Preuves : `MapProviderTest`, `MapsChoiceMySqlVerificationTest`, `ValhallaRoadsTest`, `MapsRouterTest`, `MapScreenTest`, `MapScreenHeaderTest`, `ScreenPlacesProviderTest`, `MapPlacesControllerTest`, `AdminWebCorsConfigurationTest`, `QuoteMySqlVerificationTest` (`theRoadCacheKnowsItsService`, `aGoogleQuoteIsRedrawnForOurMap`), `AdmissionReviewMySqlVerificationTest`, `VoyageRoadsTest`, `AdminMapsMySqlVerificationTest`, `PublicMapsControllerTest`, essais du Worker de surveillance.

### K71 - Toute la France, ouverte ou fermée par le fondateur (20 décembre 2026)

Le fondateur : « active aussi la possibilité de rouler à toute la france j'ai besoin de tester mais permet moi de fermer cette possibilité moi meme depuis mon poste admin ». Pour le moteur de la carte Ouimoon : « nord pas de calais ».

- **Zone.** Quand c'est ouvert, toute la France métropolitaine continentale (frontière Natural Earth 1:10m, domaine public, 1,2 km de tolérance ; sans la Corse ni les îles) est servie comme le Nord. Le Nord garde ses cercles et ses villes. Fermé (pas de ligne), le Cameroun et le Nord seulement, comme avant.
- **Une seule région par course.** Le Nord et le reste de la France ne font qu'une région quand c'est ouvert ; jamais entre la France et le Cameroun ni vers l'étranger : 422 `OUTSIDE_SERVICE_AREA`, sans appel au fournisseur.
- **Ville du devis.** `city_code` vaut `FRANCE` hors des cercles du Nord ; 60 km de route au plus, comme partout depuis le 21 décembre 2026.
- **Le bouton.** Sur la page Cartes : `PUT /api/v1/admin/maps/france` avec exactement `{"open": true | false}` (256 octets au plus, 413 au-delà) et une `Idempotency-Key`, fonction `HABILITATIONS`, ou `MAPS` depuis K106 (403 `ACTION_NOT_ALLOWED`). Réponse 200 avec la vue des cartes, qui porte désormais `franceOpen` et `franceChangedAt`, `no-store`. 409 `IDEMPOTENCY_KEY_REUSED` ; 429 `RATE_LIMITED` avec `Retry-After` au-delà de 20 changements en 24 heures, comptés à part de ceux des cartes ; 400 pour tout autre corps. Refaire ce qui est déjà fait ne change rien et ne compte pas. Chaque changement est au journal (`FRANCE_OPENING_CHANGED`, `CLOSED_TO_OPEN` ou `OPEN_TO_CLOSED`).
- **Lecture.** Table `region_opening` (migration V95), une ligne `france` ; chaque changement gardé à part dans `region_opening_change`. Les serveurs relisent la valeur toutes les 30 secondes (celui qui a reçu le changement, tout de suite) ; si la base ne répond pas, la dernière valeur lue reste, et avant toute lecture c'est fermé. Fermer n'annule rien : les courses commandées continuent, et un devis déjà donné (valable 5 minutes) peut encore être commandé jusqu'à sa fin ; la fenêtre de l'administration le dit.
- **Recherche d'adresses et signalements.** Un `near` en France est gardé, recherche Google sur la France et la Belgique ; les adresses de l'État français servent toute la France ouverte. Un signalement de route en France est accepté, ouvert ou non.
- **Moteur de la carte Ouimoon.** Il connaît le Cameroun et le Nord-Pas-de-Calais (choix du fondateur) : ailleurs en France, la carte Google donne les prix.

Preuves : `ServedAreasTest`, `QuoteMySqlVerificationTest.allOfFranceWhileTheFounderKeepsItOpen`, `AdminMapsMySqlVerificationTest` (`theFounderOpensAllOfFranceThenClosesIt`, `openingFranceTwiceWithOneKeyIsAReplay`, `franceTwentyChangesADay`, `franceBadInputs`, `anotherMemberIsRefused`), `PublicPreviewControllerTest`, `RoadReportRulesTest`, `maps_page_test.dart`. Deux fautes posées exprès (plafond retiré, France toujours ouverte) sont vues par ces tests.

Le même jour, côté chauffeur : « faut enlever l'option google map et l'option waze que ma map ». Les boutons Google Maps et Waze disparaissent ; « Démarrer le trajet » guide sur la carte Ouimoon (`driving_view_test.dart`, `driver_ride_test.dart`). Et pour les crédits de la carte : « je veux que l'ecriture soit invisible ou quasiment » : à l'ouverture, ils sont minuscules et pâles, puis repliés dans le « i » comme avant (les licences demandent qu'ils restent accessibles).

### K72 - Places partagées plus 20 %, VIP inchangé (21 décembre 2026)

Le fondateur : « faudrai que tu puisse aussi augmenter légèrement les prix des places partagé sans touché aux vip », puis par formulaire « 20% » et « Moitié-moitié (Recommandé) ».

- **Grille.** Les nouveaux devis prennent la version `launch-v6` (migration V96) : les 58 tranches de `launch-v5`, jusqu'à 60 000 m, chaque place à 1,2 fois son prix de `launch-v5` arrondi à 10 F près, moitié vers le haut (4,5 km : 380 F au lieu de 320 F ; 35 km : 2 330 F au lieu de 1 940 F). Le prix VIP de chaque tranche ne change pas (4,5 km : 950 F).
- **Base de la tranche.** La colonne `fare_band.base_unit_price_xaf` garde le prix de place de `launch-v5`. Vide pour les grilles d'avant, elle vaut alors le prix de la place. Contrôle dans le code et en base : positive, au plus égale au prix de la place, une hausse paire (elle se partage en deux au franc près), et seulement dans une tranche qui écrit son prix VIP. Le `placePriceXaf` d'un devis VIP vaut la nouvelle place (380 F) : il est seulement affiché, le VIP se calcule sur la base.
- **Commission partagée.** C = Arrondi(m × (2 × (b + 300) + 15 × (p − b)) / 30), b la base, p la place : la règle R03 sur la base, plus la moitié de la hausse, en un seul arrondi. À 4,5 km, une place : 380 F, Ouimoon 71 F au lieu de 41 F, le chauffeur 309 F au lieu de 279 F. Les bonus des parrains (5 F et 2 F par place) ne changent pas.
- **VIP.** Calculé sur la base : prix, commission, part du chauffeur et bonus identiques à `launch-v5`, au franc près, à toutes les distances.
- **Devis déjà donnés.** Un devis ou une course garde sa version ; un devis `launch-v5` commandé après la mise en ligne garde 320 F. Les versions `launch-v1` à `launch-v5` restent dans la base, inchangées. Retour à un serveur d'avant V96 : voir la consigne de `docs/mise-en-ligne/README.md`.

Preuves : `SharedSeatsPlusTwentyGridTest` (tranche par tranche, 0 à 60 000 m, 1 à 5 places : VIP identique, hausse partagée moitié-moitié, conservation), `PricingMySqlVerificationTest` (la grille lue en base est la table tapée du fondateur, les anciennes n'ont pas bougé ; la base refuse une hausse impaire, une base trop haute, nulle ou sans prix VIP, dans une transaction annulée), `QuoteMySqlVerificationTest.sharedSeatsRiseTwentyPercentAndTheVipStays`, deux fautes posées exprès (toute la hausse au chauffeur, VIP calculé sur la nouvelle place) attrapées. Le guide du chauffeur cite « une place à 380 F, ta part est de 309 F » (`driver_guide_test.dart`).

### K73 - Payer autrement quand un paiement Mobile Money reste en attente (21 décembre 2026)

Audit fonctionnel du 21 décembre 2026, point F2, dans la phase 1 acceptée par le fondateur (« Oui, dans l'ordre du plan ») : un client qui s'était trompé d'un chiffre dans son numéro MTN restait bloqué 15 minutes sur ce paiement, alors qu'une course ne l'attend que 3 minutes.

- **Champ.** `POST /api/v1/payments` accepte en plus `replacesPaymentId` (identifiant de paiement, texte). Il nomme le paiement de ce service encore en attente que le client abandonne en touchant « Payer autrement ». Autre type ou identifiant mal formé : 400. Interdit pour une recharge (400 `INVALID_REQUEST`). Les applications d'avant ne l'envoient pas : rien ne change pour elles.
- **Règle du 5 décembre gardée.** Sans ce champ, ou s'il nomme un paiement qui n'est pas le plus récent en attente pour ce service et ce compte, la réponse reste le paiement en attente le plus récent (200, `idempotentReplay` vrai), quels que soient la clé, l'opérateur, le numéro ou le moment.
- **Nouveau paiement.** S'il nomme le plus récent, le serveur relit d'abord ce paiement chez le prestataire : confirmé entre-temps, c'est lui qui revient ; refusé, le service est libre ; encore en attente, un nouveau paiement part (201) par l'opérateur, le numéro, le crédit ou les gains choisis.
- **Limite.** Au plus 3 paiements Mobile Money en attente en même temps pour un même service dans la fenêtre de 15 minutes : le quatrième numéro reçoit le paiement le plus récent, personne d'autre n'est sollicité. Un paiement refusé libère sa place, comme avant. Le crédit et les gains ne sollicitent personne et restent possibles.
- **Fenêtre de paiement.** « Payer autrement » n'apparaît qu'après 30 secondes d'attente (tout de suite pour un paiement déjà en cours retrouvé à la réouverture), pour laisser arriver la demande de l'opérateur. Si les deux paiements sont confirmés, un seul paie le service et la fenêtre le dit : l'argent de l'autre est dans le crédit Ouimoon.
- **Argent.** Le paiement abandonné n'est pas annulé ici : seul le prestataire connaît sa fin. Des deux, le premier confirmé paie le service ; l'autre, s'il est confirmé aussi, va au crédit Ouimoon du client (R07). Le service n'est payé qu'une fois. La fenêtre de paiement le dit avant le bouton. Coût à connaître : un petit montant resté au crédit ne se retire qu'à partir de 2 000 F, et Ouimoon paie deux fois les frais d'encaissement du prestataire.

Preuves : `OnePaymentPerServiceMySqlVerificationTest` (`aPayerWhoAbandonsAStuckPaymentPaysAnotherWayAndTheServiceIsPaidOnce`, `givingUpAsksThreeNumbersAtMostButTheCreditStaysOpen`, et la règle du 5 décembre inchangée), `PaymentControllerTest.aPaymentGivenUpIsNamedByTheWindowAndNothingElseIsRead`, `pay_dialog_test.dart`.

### K74 - VIP plus 10 %, places inchangées (21 décembre 2026)

Le fondateur, après la hausse des places (K72) : « reajuste encore que le prix du vip soit plus grand que 3,7 places je crois c'etait ca », puis par formulaire « VIP + 10% » et « Moitié-moitié (Recommandé) ».

- **Grille.** Les nouveaux devis prennent la version `launch-v7` (migration V97) : les 58 tranches et les places de `launch-v6`, chaque prix VIP à 1,1 fois son prix de `launch-v6` arrondi à 10 F près, moitié vers le haut (4,5 km : 1 050 F au lieu de 950 F). Aucun champ nouveau dans les réponses de l'API.
- **Base du VIP.** La colonne `fare_band.base_vip_price_xaf` garde le prix VIP de `launch-v6`. Vide pour les grilles d'avant, elle vaut alors le prix VIP. Contrôle dans le code et en base : positive, au plus égale au prix VIP, prix VIP écrit, hausse paire.
- **Commission VIP.** C = Arrondi(Vb × 2 × (b + 300) / (30 × b) + (V − Vb) / 2), b la base de place de la tranche : R03 sur l'ancien prix VIP, plus la moitié de la hausse, en un seul arrondi. À 4,5 km : Ouimoon 173 F au lieu de 123 F, le chauffeur 877 F au lieu de 827 F. Bonus VIP inchangés (20 F et 10 F).
- **Places.** Prix, commission, part du chauffeur et bonus identiques à `launch-v6`, au franc près, à toutes les distances.
- **Devis déjà donnés.** Un devis ou une course garde sa version ; un devis `launch-v6` commandé après la mise en ligne garde 950 F. Les versions `launch-v1` à `launch-v6` restent dans la base, inchangées. Retour à un serveur d'avant V97 : voir `docs/mise-en-ligne/README.md`.

Preuves : `VipPlusTenGridTest` (tranche par tranche, 0 à 60 000 m : places identiques, VIP +10 %, hausse partagée moitié-moitié, conservation, refus d'une base impaire), `PricingMySqlVerificationTest` (la grille lue en base est la grille de référence, la base refuse une hausse impaire et ne garde rien), `QuoteMySqlVerificationTest.theVipRisesTenPercentAndTheSeatsStay`, `driver_guide_test.dart` (exemple du guide : VIP à 1 050 F, part de 877 F).

### K75 - Limites des demandes Mobile Money, suivi des paiements bloqués et aperçu sans compte (audit du 21 décembre 2026)

Audit du 21 décembre 2026, constats 1, 6 et 10. Trois besoins : que personne ne puisse faire sonner un téléphone sans fin avec des demandes de paiement Mobile Money ; que cinquante paiements qui ne finissent jamais n'empêchent plus le suivi de lire les autres ; que l'aperçu sans compte ne soit plus limité comme s'il coûtait de l'argent quand la carte Ouimoon répond gratuitement.

**Demandes Mobile Money** (`POST /api/v1/payments`, méthodes `cm.mtn` et `cm.orange`, pour une course, un voyage, un abonnement ou une recharge).

- **Par compte**, quel que soit le sort des demandes : 6 en 10 minutes, 30 en 24 heures, et 3 recharges en attente en même temps. Une recharge que le prestataire n'a pas terminée en 24 heures ne compte plus parmi les trois : elle ne bloque pas le compte pour toujours, et le serveur ne la termine pas lui-même.
- **Par numéro à débiter**, tous comptes confondus : 5 en 10 minutes, 20 en 24 heures, quelle que soit l'écriture du numéro.
- **Par adresse réseau** : 120 en 10 minutes, 3 000 en 24 heures (les opérateurs mettent beaucoup de téléphones derrière une même adresse). Compté en mémoire, en dernier, seulement pour une demande qui allait partir.
- **Jamais comptés, jamais refusés** : la même `Idempotency-Key` renvoyée, le paiement déjà en attente qui revient (règle du 5 décembre, K73), un paiement par le crédit ou les gains. « Payer autrement » (3 paiements en attente par prestation) tient dans ces limites ; au-delà, le paiement déjà en attente reste en place.
- **Refus.** 429 `TOO_MANY_PAYMENT_REQUESTS`, avec `Retry-After` en secondes entières (au moins 1). Même code et même corps pour les trois limites : la réponse ne dit pas laquelle est atteinte, donc pas qu'un numéro sert à d'autres. Rien n'est écrit et aucune demande de paiement ne part chez le prestataire. Le délai est exact pour les demandes comptées par durée ; pour trois recharges en attente, il est indicatif : le temps habituel d'un paiement (15 minutes depuis la plus ancienne des trois), puis 60 secondes, car seul le prestataire sait quand elles finissent. Une recharge terminée libère sa place tout de suite.

```
HTTP/1.1 429
Content-Type: application/problem+json
Cache-Control: no-store
Retry-After: 420
X-Request-Id: <uuid>

{"type":"about:blank","title":"Demande refusee","status":429,"detail":"La demande ne peut pas etre traitee dans ce format ou ce contexte.","code":"TOO_MANY_PAYMENT_REQUESTS","requestId":"<uuid>","serverTime":"<date UTC>"}
```

- **Tables à part** (migration V98). Les paiements et les retraits sont scellés : leurs tables ne changent pas. `payment_prompt` garde une ligne par demande partie, écrite avec son paiement : le compte, l'heure et une empreinte à clé du numéro, jamais le numéro. Les paiements d'avant n'en ont pas et ne comptent pas, sauf les recharges encore en attente. Lignes effacées après 48 heures par la tâche de suivi, 1 000 au plus à chaque passage.
- **Deux demandes au même moment.** Le verrou de la file (`identity_session_gate`), tenu jusqu'à la fin de la transaction pour tous les comptes et tous les serveurs, fait compter les demandes l'une après l'autre : celles d'un compte comme celles de plusieurs comptes vers un même numéro.

**Suivi des paiements et des retraits en attente** (toutes les 30 secondes, 50 paiements et 50 retraits au plus). Ceux qui n'ont jamais été relus passent d'abord, puis les moins récemment relus ; avant, c'étaient toujours les 50 plus anciens. Au-delà de 24 heures d'attente, au plus une relecture par heure ; la relecture demandée par le payeur lui-même reste immédiate. L'heure de la dernière relecture est dans `payment_follow_up` (V98), effacée 48 heures après la dernière. Aucun paiement ni retrait n'est terminé pour avoir attendu, aucune somme ne bouge sans la réponse du prestataire.

**Aperçu sans compte** (`/api/v1/public/places/suggestions`, `/api/v1/public/places/locations`, `/api/v1/public/quote-previews`). Les limites suivent la carte des passagers, relue à chaque demande (un changement est pris en compte en 30 secondes au plus) ; chaque carte a ses propres compteurs.

| | Carte Google (inchangé) | Carte Ouimoon |
|---|---|---|
| Recherches, par adresse réseau | 40 en 15 minutes, 200 par jour | 600 en 15 minutes, 10 000 par jour |
| Lieux choisis et prix, par adresse réseau | 20 en 15 minutes, 100 par jour | 200 en 15 minutes, 3 000 par jour |
| Recherches, tout le site | 600 par heure, 3 000 par jour | 20 000 par heure, 200 000 par jour |
| Lieux choisis et prix, tout le site | 100 par heure, 500 par jour | 6 000 par heure, 60 000 par jour |

Les limites de Google restent chaque fois que Google pourrait répondre : une recherche depuis un écran qui montre la carte Google, ou des prix quand notre moteur n'est pas configuré. Au-delà : 429 `RATE_LIMITED`, sans `Retry-After`, comme avant. Un refus dû au plafond du site n'est plus compté contre l'adresse.

Preuves : `PaymentPromptsMySqlVerificationTest` (chaque limite et son délai exact, la même clé, le crédit, « Payer autrement », dix demandes d'un compte puis huit comptes vers un numéro au même moment sur deux serveurs, l'effacement, cinquante paiements puis cinquante retraits bloqués, une relecture par heure), `PaymentControllerTest` (corps et en-têtes du 429, 120 et 3 000 par adresse), `PublicPreviewControllerTest` (chaque nombre, le changement de carte en cours de route, l'écran Google, sans notre moteur), `QuoteMySqlVerificationTest.theServiceThatMeasuresIsSaidAtEachRequest`.

### K77 - Commandes du fondateur : pauses, abonnement, prix en pourcentage, message à tous (rubrique « Interrupteurs » depuis le 29 décembre 2026), versions Android (21 décembre 2026)

Le fondateur, le 21 décembre : « laisse moi la main pour decider depuis cet espace quand l'activer et à combien et met aussi d'autres fonctionnalité du style dans le mode admin pour que je puisse avoir une main mise total sur l'app ». Ses choix : abonnement éteint au départ, essai complet pour tous les chauffeurs particuliers à l'activation, et les trois blocs (pauses, prix, message). Tables et colonnes : migration V99.

**Lecture sans compte.** `GET /api/v1/public/app`, `Cache-Control: max-age=30`, exactement :

```json
{"android": {"client": {"minimum": 0, "latest": 0}, "driver": {"minimum": 0, "latest": 0}},
 "paused": ["rides", "vip", "voyages", "sign_ups", "top_ups", "withdrawals"],
 "announcements": [{"id": "uuid", "fr": "…", "en": "…", "audience": "everyone|passengers|drivers", "tone": "info|important"}],
 "subscription": {"active": false, "startsAt": null, "trialUntil": null, "priceXaf": 3000, "trialDays": 7}}
```

`paused` : les seuls services en pause. `announcements` : 4 au plus, le plus récent d'abord. `minimum` : une application Android plus ancienne demande sa mise à jour avant de continuer ; `latest` : elle la propose. Un paramètre dans l'adresse : 400. 3 000 lectures par 15 minutes et 300 000 par jour et par adresse, 600 000 par heure et 6 000 000 par jour en tout (429). Rien de personnel, rien sur qui a décidé.

**Administration.** Fonction `HABILITATIONS`, ou `CONTROLS` depuis K106 (403 `ACTION_NOT_ALLOWED` pour les autres), sur `/api/v1/admin/controls`. Chaque changement demande une `Idempotency-Key` et entre dans l'historique, qui ne se modifie pas.

| Route | Corps |
|---|---|
| `GET /` | vue : services, abonnement (`privateDrivers`, `paidPeriods`), Android, 20 messages, 20 changements, `changesLeftToday`, `pushesLeftToday`, `pushConfigured` |
| `PUT /services/{service}` | `{"paused": bool}` |
| `PUT /subscription` | `{"active", "priceXaf", "trialDays", "startsAt": instant ou null}` |
| `PUT /android/{client\|driver}` | `{"minimum", "latest"}` |
| `POST /messages` | `{"fr", "en" ou null, "audience", "tone", "shown", "push", "days"}` |
| `PUT /messages/{id}` | `{"withdrawn": true}` |
| `GET /prices` | vue : version, version précédente, prix à 1,5, 4,5, 8, 15, 30 et 60 km |
| `POST /prices/preview` | `{"from", "seatPercent", "vipPercent"}` (sans clé, rien n'est enregistré) |
| `PUT /prices` | même corps |
| `PUT /prices/previous` | `{"from"}` : les prix d'avant le dernier changement |
| `PUT /prices/first` | `{"from"}` : les premiers prix (`launch-v9` depuis le 26 décembre 2026, `launch-v8` le 25, `launch-v7` avant), quel que soit le nombre de changements |

Limites : 40 changements par 24 h en tout (429 `RATE_LIMITED` avec `Retry-After`) ; 3 messages par notification par 24 h ; prix de l'abonnement de 500 à 20 000 F ; pourcentages de −30 à +50, chaque prix restant entre la moitié et le double du premier prix (`launch-v9`), et une place jamais sous la moins chère de cette grille (300 F), un VIP jamais sous le moins cher (1 000 F) ; message de 3 à 240 caractères, 30 jours au plus. Refus : 409 `PRICES_CHANGED` (les prix ont changé depuis la lecture), 422 `SETTING_OUT_OF_RANGE`, 422 `PRICES_OUT_OF_RANGE`, 409 `IDEMPOTENCY_KEY_REUSED`, 404 message inconnu, 413 corps trop long.

**Pauses, côté clients.** 409 `SERVICE_PAUSED` sur : prix et recherche d'une course (`rides`, ou `vip` pour le VIP seul), publication et réservation d'un voyage (`voyages`), nouveau compte par e-mail, Google ou téléphone (`sign_ups`), nouvelle recharge (`top_ups`), nouveau retrait (`withdrawals`). Ce qui est commencé continue : une course acceptée, une place réservée, la connexion d'un compte connu, le paiement d'une course, d'une place ou de l'abonnement. L'aperçu des prix sans compte continue aussi.

**Abonnement.** Éteint, un chauffeur particulier roule sans payer et `POST /api/v1/subscription-purchases` répond 409 `NOT_ON_SALE`, comme avant le premier jour choisi. Allumé, chacun reçoit l'essai entier à partir de ce jour ; un chauffeur dont la première course vient plus tard a l'essai entier après elle. Après le premier jour, la date ne change plus ; un essai plus long allonge l'essai de tous et celui des chauffeurs encore en essai, sans rouvrir un essai fini, et un plus court n'enlève rien ; une demande non payée d'avant un nouveau prix n'est plus payable (`NOT_PAYABLE`). Un taxi ne paie jamais.

Les jours payés ne se perdent pas : une période garde son prix et ses 30 jours, et les jours qui restent viennent toujours après l'essai. Éteint, ils s'arrêtent de compter (`frozen_at`) et reprennent après l'essai si l'abonnement est rallumé ; un essai allongé ou un premier jour déplacé les déplace d'autant. `paidPeriods` compte les chauffeurs à qui il reste des jours payés, commencés ou non. Rien n'est remboursé automatiquement.

Les chauffeurs particuliers sont prévenus par notification du premier jour, d'un nouveau prix, d'une fin d'essai repoussée (la vraie date) et de l'arrêt, jamais quand rien ne change pour eux. Un avis qui n'a pas encore atteint tout le monde est remplacé par le nouveau, qui dit tout.

Quand les droits d'un chauffeur s'arrêtent pendant une course (essai fini, pièce expirée), `PUT /api/v1/driver/presence` accepte encore sa position jusqu'à la fin de cette course, pour que son client voie la voiture ; aucune nouvelle course ne lui est proposée.

**Prix.** Un changement crée une nouvelle version de grille, contrôlée comme les autres (parts du chauffeur et d'Ouimoon, bonus, arrondis). Au-dessus des prix de base (`launch-v7`, `launch-v8` et `launch-v9` ont les mêmes), la hausse ou la baisse se partage moitié-moitié entre le chauffeur et Ouimoon ; en dessous, chacun garde sa part habituelle du prix (règle R03). Depuis `launch-v9` (K95), Ouimoon ne garde jamais plus de 15 % du prix : le chauffeur reçoit donc toujours au moins 85 % du nouveau prix, au franc près. Les parts ne dépendent que du prix : baisser puis revenir au même prix rend au chauffeur la même part. Un prix déjà donné, une course acceptée ou en route gardent leur version.

**Message à tous.** En haut de l'application (`shown`), par notification silencieuse (`push`, genre `announcement`), ou les deux, dans la langue de chacun. Un message retiré ne part plus à ceux qui restent. « Important » part avant un envoi « information » en cours, à toute heure et vers tous les téléphones inscrits.

Preuves : `FounderControlsMySqlVerificationTest` (23 scénarios), `PricesInPercentTest`, `PublicAppControllerTest`, `EmailAccountsMySqlVerificationTest.theSignUpsOnHoldOpenNoNewAccountByAnyWay`, `controls_page_test.dart` (administration), `app_controls_test.dart` et `founder_settings_test.dart` (application).

### K76 - Personnes : la liste et la fiche des clients et des chauffeurs (21 décembre 2026)

Le fondateur : « il nous faut garder les infos des utilisateurs dans l'admin et meme de ceux des chauffeurs ». L'administration n'ouvrait une fiche que par son identifiant technique, sans nom ni e-mail. Rien de nouveau n'est recueilli : ces deux routes lisent ce que le serveur garde déjà.

- **Qui.** Le super administrateur (`HABILITATIONS`) et l'assistance (`ASSISTANCE`), avec les deux preuves de l'administration ; toute autre fonction : 403 `ACTION_NOT_ALLOWED`. Réponses `no-store`. Aucun export.
- **La liste et la recherche.** `POST /api/v1/admin/people` avec `{"filter": "all" | "clients" | "drivers" | "suspended", "search": "…", "cursor": "…"}`, les deux derniers facultatifs. C'est un POST pour que le nom ou l'adresse cherchés ne passent jamais dans une adresse web. 30 personnes par page, les plus récentes d'abord. Une recherche est une adresse e-mail entière, un identifiant, ou une partie du nom (2 à 80 caractères, sans tenir compte des accents, des majuscules ni de l'ordre des mots). Réponse 200 :

```json
{"people": [{"accountId": "…", "name": "Marie Ngo", "email": "ma…@gmail.com", "kind": "client", "team": false, "registeredAt": "…", "lastOpenedAt": "…", "state": "active"}],
 "next": "1766223000000000_…", "capReached": false, "namesRead": 20000,
 "totals": {"accounts": 1254, "clients": 1200, "drivers": 54, "suspended": 3}, "remaining": 119}
```

  `kind` : `client`, `application` (dossier de chauffeur en cours), `taxi` ou `private` (dossier validé). `state` : `active` ou `suspended`. `name`, `email`, `lastOpenedAt` et `next` peuvent être `null`. `totals` : avec la première page sans recherche seulement ; `accounts` compte aussi les comptes suspendus, `clients` tous ceux dont aucun dossier n'est validé. `remaining` : les pages ou recherches encore possibles, `null` pour le super administrateur. Les noms sont chiffrés en base : une recherche par nom les lit par blocs de 1 000, sur les 20 000 comptes les plus récents (`namesRead`), et le dit quand elle s'arrête là (`capReached`).
- **La fiche.** `GET /api/v1/admin/people/{accountId}`, réponse 200 :

```json
{"accountId": "…", "name": "Samuel Ondoa", "shownToDrivers": "Sam", "email": "samuel.ondoa@gmail.com", "emailVerified": true, "signIn": ["email", "google"],
 "kind": "private", "registeredAt": "…", "lastOpenedAt": "…", "devices": [{"kind": "android_store", "lastOpenedAt": "…"}],
 "account": {"…": "la fiche de suspension de GET /api/v1/admin/accounts/{accountId}, à l'identique"},
 "client": {"ridesFinished": 17, "ridesCancelled": 4, "voyageSeats": 3, "spentXaf": 45600, "heldXaf": 1250, "creditXaf": 2750, "earningsXaf": 0},
 "driver": {"category": "private", "applicationId": null, "fileState": "approved", "submittedAt": "…", "updatedAt": "…",
            "vehicle": {"brand": "Kia", "model": "Rio", "year": 2018, "color": "Grise", "registration": "LT 455-CD", "seats": 3},
            "subscriptionOn": false, "trialStartedAt": "…", "trialEndsAt": null, "paidUntil": null, "paidDaysLeft": 0, "ridesDriven": 41, "voyagesDriven": 2,
            "earningsXaf": 9000, "earnedXaf": 112000, "withdrawnXaf": 103000},
 "withdrawalNumber": {"registered": true, "lastDigits": "31"}, "incidents": {"reported": 1, "against": 2},
 "latest": [{"kind": "ride", "role": "client", "at": "…", "from": "Yaoundé", "to": null, "seats": 1, "priceXaf": 380, "state": "finished"}],
 "remaining": 59}
```

  `driver` vaut `null` sans dossier. `subscriptionOn` : l'abonnement est demandé (contrat K77) ; éteint, aucun essai ni jour payé ne court, `trialEndsAt` et `paidUntil` valent `null`, et `paidDaysLeft` compte les jours payés gardés. `applicationId` : seulement pour qui examine aussi les dossiers (`ADMISSION`, ou le super administrateur). `signIn` vaut `["phone"]` pour un compte d'avant le 4 décembre 2026. Le numéro de retrait vérifié n'est gardé que par son empreinte : `lastDigits` (deux chiffres, jamais plus) vient d'un retrait ou d'un dépôt déjà fait avec ce numéro, sinon `null`. Une course en ville ne garde pas de ville d'arrivée lisible : `to` vaut `null`. `latest` : 20 trajets au plus. L'argent vient du registre par les classes de paiement existantes ; la fiche n'écrit aucune ligne d'argent.
- **L'assistance.** Dans la liste, l'adresse est masquée (« pa…@gmail.com ») ; dans la fiche, elle est entière. Les comptes de l'équipe et celui du fondateur n'existent pas pour elle : absents de la liste, des totaux et des recherches, 404 en fiche. Par agent et sur 24 heures glissantes : 120 pages ou recherches et 60 fiches différentes (la même fiche rouverte ne compte pas), puis 429 `RATE_LIMITED` avec `Retry-After`. Le compte se fait sur la ligne de l'agent verrouillée : des demandes envoyées ensemble ne passent pas la limite. Le super administrateur n'a pas de limite.
- **404 et comptes fermés.** Un identifiant inconnu, un compte fermé ou effacé, un compte de l'équipe pour l'assistance : le même 404 `RESOURCE_NOT_FOUND`. Un compte fermé ou effacé n'apparaît nulle part, même pour le super administrateur ; l'effacement à 30 jours ne change pas.
- **400.** Filtre, curseur ou recherche invalides, champ en plus, paramètre dans l'adresse. Aucune réponse d'erreur ne répète ce qui a été demandé.
- **Journal.** `PEOPLE_LIST_READ` (motif `LIST_ALL`, `LIST_CLIENTS`, `LIST_DRIVERS`, `LIST_SUSPENDED`, `SEARCH_NAME`, `SEARCH_EMAIL` ou `SEARCH_ACCOUNT`), `PERSON_SHEET_READ` (`FULL_SHEET`), et le refus `PERSON_SHEET_DENIED` d'un compte de l'équipe. Jamais le texte cherché, un nom ni une adresse.
- **Base.** Migration V100 : table `people_lookup` (le compte du jour de chaque agent, effacé au-delà de 24 heures à sa lecture suivante) et les index de la liste et de la fiche.
- **Écran.** Rubrique « Personnes » dans « Opérations » : liste puis fiche dans une nouvelle page sur téléphone, côte à côte à partir de 1 180 px. La suspension y est le bloc de « Assistance », avec ses règles et ses limites (`POST /api/v1/admin/accounts/{accountId}/suspensions` et `/suspension-lifts`).

Preuves : `PeopleDirectoryMySqlVerificationTest` (droits, totaux, pages, recherche, plafond, équipe invisible, limites sous demandes simultanées, comptes fermés, argent et trajets de la fiche, journal sans donnée personnelle, aucune autre écriture), `AdminPeopleControllerTest` (les deux preuves, corps strict, refus sans écho), `people_page_test.dart` (lecture stricte, recherche dans le corps, nom contenant du script affiché en texte, refus à l'endroit du geste, 280 à 1 920 px en clair et en sombre).

### K78 - Voyages : lieux de la liste et heures calculées par le serveur (22 décembre 2026)

Fondateur, 22 décembre 2026 : « l'heure d'arrivée devrait être calculée par l'app directement (la map) ». Conception : `ouimoon_voyages_heures_calculees.md`.

- **Chercher un lieu.** `POST /api/v1/voyage-places/search`, compte connecté, corps exactement `{"query": "ede"}` (2 à 100 caractères ; rien dans l'adresse). Réponse 200, jamais gardée en cache :

```json
{"places": [{"id": "osmn331133522", "name": "Edéa", "region": "Littoral"},
            {"id": "osmn…", "name": "Nkolbisson", "region": "Centre", "near": "Yaoundé"}]}
```

  Dix lieux au plus, villes d'abord, tirés de notre liste (genres `ville` et `village`). `near` : pour un village, la ville la plus proche ; pour une ville qui partage son nom avec une autre de sa région, la ville la plus proche d'un autre nom ; absent sinon. Deux lieux de même nom et de même région à moins de 2 km n'en font qu'un. 60 recherches par minute et 3 000 par jour pour un compte, puis 429 `RATE_LIMITED`.
- **Calculer les heures.** `POST /api/v1/voyage-times`, compte connecté, corps :

```json
{"departureAt": "2026-12-23T07:00:00Z",
 "stops": [{"placeId": "osmn331136682", "waitMinutes": 0},
           {"placeId": "osmn331133522", "detail": "gare routière", "waitMinutes": 30},
           {"placeId": "osmn732125487", "waitMinutes": 0}],
 "shortBreaks": 1, "mealBreaks": 0}
```

  Réponse 200, rien n'est gardé :

```json
{"stops": [{"place": "Yaoundé", "arrivesAt": "2026-12-23T07:00:00Z", "leavesAt": "2026-12-23T07:00:00Z", "waitMinutes": 0},
           {"place": "Edéa, gare routière", "arrivesAt": "2026-12-23T09:25:00Z", "leavesAt": "2026-12-23T09:55:00Z", "waitMinutes": 30},
           {"place": "Douala", "arrivesAt": "2026-12-23T11:20:00Z", "leavesAt": "2026-12-23T11:20:00Z", "waitMinutes": 0}]}
```

  2 à 6 arrêts. `waitMinutes` vaut 0 au départ et à l'arrivée, et 15, 30, 45, 60, 90 ou 120 à chaque escale. `detail` (facultatif) : 40 caractères au plus, sur une ligne ; le nom affiché (« lieu, précision ») fait 60 caractères au plus. Deux arrêts qui se suivent ne sont pas le même lieu. `shortBreaks` (0 à 6) et `mealBreaks` (0 à 3) sont facultatifs. Aucune heure n'est lue sauf `departureAt`.
- **Le calcul.** Chaque tronçon vaut le temps de route de notre moteur (jamais celui de Google, quelle que soit la carte de l'écran), plus sa part des pauses annoncées (10 min la courte, 30 min le repas, au prorata du temps de route), plus une marge de 10 % de la route et de 10 minutes au moins ; le tout est arrondi aux 5 minutes supérieures. Une escale ajoute sa durée avant la reprise.
- **Refus.** 400 `INVALID_REQUEST` (corps, durée, nombre d'arrêts, précision) ou `UNKNOWN_PLACE` (lieu hors de la liste) ; 422 `NO_ROAD` (aucune route ne relie deux arrêts) ; 503 `ROUTE_UNAVAILABLE` (moteur muet, ou trop de routes nouvelles du jour pour ce compte : réessayer plus tard) ; 429 `RATE_LIMITED` au-delà de 20 calculs par minute ou 600 par jour.

Preuves : `VoyagePlacesTest`, `VoyageTimesTest`, `VoyageRoadsTest`, `VoyageScheduleTest`, `VoyageTimesControllerTest`.

- **Publier avec les heures calculées.** `POST /api/v1/voyages` accepte aussi le corps du calcul, avec les places et les prix : `{"departureAt", "stops": [{"placeId", "detail"?, "waitMinutes"}], "seats", "prices", "shortBreaks"?, "mealBreaks"?}`. Le serveur refait le calcul avec notre moteur, hors transaction, et garde pour chaque arrêt le lieu, son point, l'heure d'arrivée et la durée de l'escale. `plannedAt` garde son sens (l'heure où la voiture quitte l'arrêt, l'arrivée pour le dernier) : les règles d'argent lisent la même heure qu'avant. La réponse porte `times: [{arrivesAt, waitMinutes}]`, un par arrêt. Les deux formes à la fois, ou un `plannedAt` dans la nouvelle : 400. Moteur muet : 503 `ROUTE_UNAVAILABLE`, rien n'est gardé. Même clé d'idempotence et mêmes choix : le même voyage, même si la route a changé depuis ; mêmes clé, autres choix : `IDEMPOTENCY_KEY_REUSED`.
- **Lire les heures.** `GET /api/v1/voyages?heures=1` et `GET /api/v1/driver/voyages?heures=1` ajoutent `times` à chaque voyage ; sans `heures=1`, la réponse est celle d'avant (une application plus ancienne refuse un champ en plus). Toute autre requête : 400. Un voyage publié avant le 22 décembre 2026 donne ses heures saisies et `waitMinutes` 0.
- **Les escales en route.** `POST /api/v1/voyages/{voyageId}/stops/{index}/arrival` et `.../departure`, corps vide, par le chauffeur du voyage seulement (sinon 404), une fois parti et avant la fin (sinon 409 `NOT_ON_ROAD`), pour une escale (`0 < index < dernier`, sinon 400). Le premier appui est gardé ; un départ sans arrivée déclarée compte aussi comme arrivée. Cela informe seulement : aucune règle d'argent ne lit ces heures. Les passagers payés qui montent à cette escale sont prévenus à l'arrivée (« Ton chauffeur est arrivé à {lieu}, reprise de la route vers {heure}. ») ; parti avec 15 minutes de retard ou plus, ceux qui doivent encore arriver le sont une fois par escale (« Retard d'environ {n} min : arrivée à {lieu} vers {heure}. »). Seul un nom de notre liste paraît dans ces notifications, jamais un lieu saisi par le chauffeur ; aucune ne sonne.
- **Les heures en route.** La vue du voyage en route (`/live`, `/departures`, `/arrivals`, `/stops/...`) porte toujours `timings`, un par arrêt : `{arrivesAt, leavesAt, waitMinutes, arrivedAt, leftAt, expectedArrival, expectedLeave}`. Le retard vaut le dernier fait réel (le départ, puis une escale atteinte ou quittée) moins son heure prévue, jamais moins de zéro ; les heures attendues qui suivent sont les heures prévues plus ce retard. Un passager ne voit rien de ce qui se passe après son propre arrêt. Une voiture arrive à un arrêt de la liste dans un rayon de 3 km d'une ville ou de 1,5 km d'un village ; un lieu saisi garde la règle des 27 villes.

Preuves : `VoyageControllerTest`, `VoyageLiveControllerTest`, `VoyageLiveMySqlVerificationTest`, `DriverAlertsTest`.

### K80 - Voyages : places sans payer, absence prouvée, recherche complète et voiture du passager (22 décembre 2026)

Audit du 21 décembre 2026, quatre faiblesses des voyages entre villes. Les heures calculées et les escales (K78), les prix, les commissions et les règles d'annulation ne changent pas.

- **Une réservation à payer à la fois.** `POST /api/v1/voyages/{voyageId}/reservations` : tant qu'une place du compte attend son paiement (3 minutes), tout autre voyage ou place est refusé, 429 `UNPAID_WAITING`. Après 5 réservations jamais payées sur 24 heures glissantes, 429 `UNPAID_PAUSE` jusqu'à ce que la plus ancienne des cinq ait un jour. `Retry-After` porte dans les deux cas les secondes à attendre. Ne comptent pas : une réservation que le chauffeur a annulée, un paiement réussi ou arrivé trop tard (en vérification), un paiement Mobile Money encore en route depuis moins de 30 minutes. La même clé d'idempotence rend toujours la même réservation. Une application plus ancienne lit « trop de tentatives ».
- **Absence prouvée.** `POST /api/v1/voyages/{voyageId}/no-shows` demande maintenant, dans cet ordre :
  1. 10 minutes après l'heure prévue à l'arrêt du passager, sinon 422 `TOO_EARLY` ;
  2. un voyage démarré avant l'arrivée prévue du passager, sinon 409 `NOT_ON_ROAD` ;
  3. la preuve que la voiture a attendu à cet arrêt, sinon 409 `ABSENCE_NOT_PROVEN` ;
  4. aucun signalement du passager sur cette place, sinon 409 `NOT_ON_ROAD` (la même réponse qu'en 2 : le signalement peut être réservé à l'assistance).
- **La preuve.** Les positions du téléphone du chauffeur pendant le voyage démarré : vu dans la zone de l'arrêt (celle des escales, K78) jusqu'à 10 minutes au moins après l'heure prévue, ou après sa propre arrivée s'il est en retard de 30 minutes au plus, sans avoir été vu ailleurs entre-temps ni être resté muet plus de 30 minutes. Une preuve faite reste valable après le départ. Le serveur garde deux heures par arrêt (`waited_from`, `waited_until`), jamais une position. Un bouton « Je suis arrivé » ne suffit pas.
- **Refus sans preuve.** Rien ne bouge. La demande laisse une trace (`absence_claimed_at`) : cette place n'est plus payée toute seule au chauffeur 24 heures après l'arrivée prévue, elle rejoint « Voyages à régler » de l'assistance (K29). Le passager peut encore embarquer avec son code.
- **Absence acceptée.** Le règlement est celui d'avant : 30 % retenus, dont la moitié au chauffeur tout de suite, 70 % rendus au passager. Le passager est prévenu aussitôt (« Tu es déclaré absent à ton voyage », montant rendu, 48 heures pour contester ; ni lieu, ni nom). Même message quand l'assistance décide « absent ».
- **Contester.** `POST /api/v1/incidents` accepte la catégorie `payment` pour une place `no_show`, 48 heures après la déclaration (`GET /api/v1/voyage-reservations/{id}/dispute-deadline` dit l'heure). Le reste est la contestation de paiement existante : réponse de l'assistance en 24 heures, remboursement au plus égal à ce que le passager a vraiment payé (ici les 30 % retenus), repris au chauffeur en faute et à Ouimoon, crédité après l'accord d'un second agent. Aucun nouveau mouvement d'argent. La catégorie `no_show_dispute` reste un signalement sans argent.
- **Chercher un voyage.** `POST /api/v1/voyages/search`, compte connecté, corps `{"from"?, "to"?, "day"?, "cursor"?}`, tous des textes (rien dans l'adresse) :

```json
{"from": "Yaoundé", "to": "Douala", "day": "2026-12-23"}
```

  Réponse 200, jamais gardée en cache, 20 voyages au plus, le premier départ d'abord :

```json
{"voyages": [{"fromIndex": 0, "toIndex": 2, "voyage": {"voyageId": "…", "times": [], "…": "…"}}], "next": "1766473200000000_…"}
```

  `voyage` est celui de `GET /api/v1/voyages?heures=1`. Un lieu correspond quand le texte est une partie du nom de l'arrêt, sans accents ni majuscules, ou quand les deux nomment la même ville ; `fromIndex` et `toIndex` donnent le trajet trouvé. `day` : le jour de la montée, au Cameroun. `next` se renvoie dans `cursor` pour la suite ; une page peut être vide avec une suite (2 000 voyages lus au plus par demande) ; `null` : tout a été lu. 400 `INVALID_REQUEST` (champ en plus, lieu de moins de 2 ou de plus de 60 caractères, jour ou curseur invalide) ; 429 `RATE_LIMITED` au-delà de 60 recherches par minute ou 3 000 par jour. `GET /api/v1/voyages` garde ses 50 premiers départs pour les applications déjà installées.
- **La voiture du passager.** `GET /api/v1/voyage-reservations/{reservationId}/car` :

```json
{"driver": {"firstName": "Paul", "vehicle": "Toyota Hiace", "color": "Blanc", "plate": "CE 482 AK", "vehicleCondition": null, "taxi": false},
 "meetingPlace": "Yaoundé, gare routière", "meetingAt": "2026-12-23T07:00:00Z"}
```

  Pour le passager de cette place seulement, payée (`confirmed` ou `boarded`), jusqu'à 24 heures après son arrivée prévue. Non payée, annulée, absente, d'un autre compte ou inconnue : le même 404. `driver` est la fiche des courses en ville. `meetingPlace` est l'arrêt tel que le chauffeur l'a publié. La liste publique ne donne toujours ni couleur ni plaque.
- **Base.** Migration V103 : `voyage_stop.waited_from` et `waited_until`, `voyage_reservation.absence_claimed_at`, vides pour l'existant.

Preuves : `VoyageLiveMySqlVerificationTest`, `IncidentRefundMySqlVerificationTest`, `VoyageControllerTest`, `VoyagePresenceTest`, `VoyageSearchTest`, `DriverAlertsTest`, `voyage_search_test.dart`, `unsettled_seats_test.dart`.

### K81 - L'adresse e-mail du compte : vue, confirmée et changée par la personne (22 décembre 2026)

Depuis le 4 décembre 2026, l'inscription par adresse et mot de passe ouvre le compte sans code : une adresse mal tapée ne se voyait pas et ne se changeait pas. Ces routes concernent le seul compte de la session ; aucun paramètre ne désigne un compte, et l'équipe n'a aucune route pour changer l'adresse de quelqu'un d'autre. Toutes les réponses portent `Cache-Control: no-store`. Un 401 veut dire que la session n'est plus valable, jamais que la preuve ou le code est faux.

- **Lire.** `GET /api/v1/me/email` : 200 `{"email": "paul.etoa@gmial.com", "confirmed": false, "changeable": true, "proof": "password", "payoutNumberFrom": null}`. `email` vaut `null` pour un compte Google sans adresse. `changeable` est faux pour l'équipe. `proof` dit la preuve à donner avant un changement : `password` dès que le compte a un mot de passe, sinon `google`, ou `null`. `payoutNumberFrom` : le moment où le numéro de retrait pourra de nouveau être ajouté ou changé, ou `null`. Une application plus ancienne n'appelle pas cette route ; `GET /api/v1/me/sign-in-methods` ne change pas.
- **Confirmer.** `POST /api/v1/me/email-confirmations` `{}` : 202 `{"codeId"}`, un code à 6 chiffres part à l'adresse du compte. `POST /api/v1/me/email-confirmations/{codeId}/verifications` `{"code"}` : 204. 409 `NO_EMAIL` ou `EMAIL_ALREADY_CONFIRMED`.
- **Changer, première étape.** `POST /api/v1/me/email-changes` avec `{"email", "password"}` ou `{"email", "idToken"}` (une seule preuve, sinon 400) : 202 `{"codeId"}`, un code part à la nouvelle adresse. Un compte qui a un mot de passe le donne toujours : jusqu'au 22 décembre 2026, une session ouverte suffisait pour associer un compte Google, qui ne prouve donc rien. Sans mot de passe, le jeton Google doit être celui du compte associé et n'avoir jamais servi. 422 `WRONG_PROOF` ou `EMAIL_UNCHANGED` ; 409 `PROOF_NEEDED`, `NO_EMAIL` ou `TEAM_ACCOUNT`.
- **Adresse déjà prise.** Même 202 qu'une adresse libre. L'adresse visée reçoit un e-mail sans code qui dit qu'elle ne peut pas passer sur un autre compte ; aucun code ne marche. De même pour l'adresse du fondateur et celles qui ont une invitation en attente dans l'équipe.
- **Changer, seconde étape.** `POST /api/v1/me/email-changes/{codeId}/verifications` `{"code"}` : 204. L'adresse est changée et confirmée. Cette session reste ouverte, toutes les autres sont fermées, les codes en attente du compte (retrait, suppression, mot de passe) ne marchent plus. L'ancienne adresse est prévenue si elle était confirmée, sans lien, sans code et sans la nouvelle adresse ; jamais confirmée, elle peut être celle d'un inconnu et ne reçoit rien. Dans tous les cas, les téléphones du compte reçoivent une notification silencieuse (`account_address`), sans aucune adresse. 409 `EMAIL_ALREADY_USED` ou `TEAM_ACCOUNT` si c'est arrivé depuis l'envoi du code.
- **Associer un compte Google (complète K40).** `POST /api/v1/me/google-links` accepte `{"idToken"}` ou `{"idToken", "password"}`. Un compte qui a un mot de passe le donne : sinon, qui tient une session ouverte associait son propre compte Google et gardait l'accès même après un nouveau mot de passe. 422 `WRONG_PROOF` pour un mot de passe faux, compté avec les connexions ratées de l'adresse ; au-delà, 429 `RATE_LIMITED` avec `Retry-After`. 503 `PROOF_NEEDED` s'il manque, sans compter d'essai : seule une application déjà installée l'oublie, et elle lit un 503 comme « Service momentanément indisponible. Réessaie plus tard. » (un 401, 409, 422 ou 429 lui ferait dire quelque chose de faux). Un compte sans mot de passe s'associe comme avant, avec le seul jeton. Les autres réponses ne changent pas. Sens inverse : aucune route n'ajoute ni ne change un mot de passe avec une session ; il faut le code envoyé à l'adresse (`POST /api/v1/auth/password-resets`), et toutes les sessions se ferment. Le serveur se met en ligne avant l'application : un serveur plus ancien refuse le champ `password` (400).
- **L'équipe.** Un compte qui a une habilitation active ou un poste, ou dont l'adresse confirmée est celle du fondateur ou d'une invitation en attente, ne change pas d'adresse ici (`TEAM_ACCOUNT`). Aucun droit ne se gagne ni ne se perd. Une adresse jamais confirmée n'apprend pas qu'elle est invitée.
- **L'argent.** Pendant 48 heures après un changement, `POST /api/v1/me/payout-number-codes` et sa vérification répondent 429 `PAYOUT_NUMBER_WAIT` avec `Retry-After` : une application plus ancienne affiche « réessaie dans N heures ». Les retraits vers le numéro déjà enregistré continuent.
- **Codes et limites.** 422 `WRONG_CODE` pour un code faux, expiré ou déjà servi. 15 minutes, 5 essais, un seul usage, gardé sous forme d'empreinte liée au compte, à la nouvelle adresse et à celle qu'elle remplace. Par heure : 5 confirmations par adresse, 5 changements par nouvelle adresse et 5 par compte. Un mot de passe faux compte avec les connexions ratées de l'adresse (10 par 15 minutes). S'ajoutent les limites par appareil et par réseau, et le budget d'e-mails du service. Au-delà : 429 `RATE_LIMITED` avec `Retry-After`. Sans service d'e-mail : 503.
- **Journal.** `ACCOUNT_EMAIL_CHANGED` (motif `WAS_CONFIRMED` ou `WAS_NOT_CONFIRMED`), sans aucune adresse.
- **Base.** Migration V104 : les codes `CONFIRM` et `CHANGE`, un index par compte, et `identity_account.email_changed_at`. Le sceau de l'adresse garde sa forme tant qu'elle n'a pas changé ; ensuite il porte le numéro du changement : une ancienne adresse remise à la main dans la base n'ouvre rien. La nouvelle garde aussi un sceau sans numéro, que ce serveur ignore : il sert seulement à la version précédente, si on doit y revenir.
- **Écrans.** Compte : l'adresse et son état ; non confirmée, un encadré avec « Confirmer par un code » et « Changer d'adresse », sans rien bloquer. À l'inscription, l'adresse est montrée en clair sur l'écran du bouton ; un domaine qui ressemble à une faute (gmial.com, gmail.con, hotmial.com…) donne une proposition, puis une question posée une fois. Garder son adresse reste toujours possible. Moyens de connexion : le mot de passe du compte est demandé avant d'ouvrir Google ; faux, il se retape.

Preuves : `AccountEmailMySqlVerificationTest`, `AccountEmailControllerTest`, `GoogleLinkControllerTest`, `account_email_test.dart`, `google_sign_in_test.dart`.

### K82 - Urgence : l'équipe prévenue, le bon compte à l'écran, la décision dite au candidat (22 décembre 2026)

Trois manques de l'audit du 21 décembre 2026.

- **Prévenir l'équipe.** `POST /api/v1/emergency-alerts`, compte connecté, `Idempotency-Key`, corps de 512 octets au plus :

```json
{"reservationKind": "ride", "reservationId": "…", "called": "117", "latitude": 3.893412, "longitude": 11.5}
```

  `called` : `117`, `113` ou `118`, le numéro composé au même moment ; absent ou `null` pour « Prévenir l'équipe Ouimoon ». La position est facultative, les deux degrés ensemble, 6 décimales au plus. Tout autre champ : 400. Réponse 201 au premier appui, 200 aux suivants :

```json
{"alertId": "…", "firstAt": "…", "lastAt": "…", "presses": 1, "positionKept": false, "idempotentReplay": false}
```

- **La position arrivée après.** `PUT /api/v1/emergency-alerts/{alertId}/position`, corps `{"latitude", "longitude"}`, par l'auteur de l'alerte, dans l'heure qui suit son dernier appui. Elle remplace la précédente et ne prévient personne de plus.
- **Règles.** Le client et le chauffeur de la réservation seulement, sinon 404. Un trajet payé (sinon 422 `NOT_REPORTABLE`), jusqu'à 24 heures après sa fin (ensuite 422 `REPORT_WINDOW_CLOSED`) ; un voyage encore sur la route n'est pas fini. Une alerte par personne et par réservation, une seule par voyage pour le chauffeur : un appui de plus est compté, il ne crée rien. Un appui après une décision, même définitive, rouvre l'alerte et sonne à nouveau ; au bout de 20 décisions, 409 `DECISION_FINAL`. Limites par compte : 30 appuis et 60 positions par 10 minutes, 5 trajets différents par 24 heures, puis 429 `TOO_MANY_REPORTS` avec `Retry-After`. Même clé et autre demande : 409 `IDEMPOTENCY_KEY_REUSED`.
- **Qui le sait.** L'alerte est un signalement de catégorie `safety` : l'équipe est prévenue par la notification `DANGER`, urgente jour et nuit, au passage suivant (30 secondes au plus). L'autre partie ne la voit pas et ne reçoit rien. Un signalement ordinaire reste possible à côté, et l'alerte ne compte pas dans ses 10 par jour. Jusqu'à la première réponse de l'assistance, elle retient la fermeture automatique d'une course et le paiement automatique d'une place de voyage. Après cette réponse, elle ne retient plus rien, même rouverte par un nouvel appui ; un signalement ordinaire, lui, retient toujours l'argent comme avant.
- **La position gardée.** Chiffrée, jamais dans un journal, effacée après 30 jours ou à la fermeture du compte.
- **Écran.** L'appel part d'abord et n'attend rien. « L'équipe Ouimoon est prévenue » n'est écrit qu'après la réponse 200 ou 201 ; sans réponse, l'application réessaie seule pendant une minute environ avec la même clé. Pendant un appel, le téléphone ne pose aucune question sur la position. Le texte renvoie toujours aux numéros d'urgence.
- **Base.** Migration V105 : `incident.emergency` et la table `emergency_alert`.

Preuves : `EmergencyAlertMySqlVerificationTest`, `EmergencyAlertControllerTest`, `team_alert_test.dart`.

- **Les alertes, côté équipe.** `GET /api/v1/admin/emergency-alerts`, droit ASSISTANCE : `[{"incidentId", "firstAt", "lastAt", "presses"}]`, le dernier appui d'abord, 100 au plus, sans les alertes closes par une décision définitive ni celles des trajets de l'agent lui-même. La file des signalements garde sa réponse d'avant.
- **Le contexte d'un signalement.** `GET /api/v1/admin/incidents/{incidentId}/context`, droit ASSISTANCE, `no-store` :

```json
{"incidentId": "…", "reservationId": "…", "reservationKind": "ride", "reportedBy": "client",
 "trip": {"state": "…", "underWay": true, "seats": 1, "from": "…", "to": "…", "plannedAt": null, "startedAt": "…", "endedAt": null},
 "client": {"accountId": "…", "name": "…", "state": "active"}, "driver": {"accountId": "…", "name": "…", "state": "active"},
 "others": [{"person": {"accountId": "…", "name": "…", "state": "active"}, "state": "…", "seats": 1}],
 "alert": {"firstAt": "…", "lastAt": "…", "presses": 2, "called": "117", "latitude": 3.893412, "longitude": 11.5,
           "positionAt": "…", "positionErased": false}}
```

  `state` d'une personne : `active`, `suspended` ou `restricted` (compte fermé, ou membre de l'équipe que l'assistance ne peut pas ouvrir), et alors `accountId` et `name` valent `null`. `others` : les autres passagers payés de la voiture au moment de l'alerte, 30 au plus, liste vide pour un signalement ordinaire. `alert` vaut `null` pour un signalement ordinaire. 404 si l'agent est partie à la réservation, si le signalement n'existe pas ou s'il est clos par une décision définitive. Chaque lecture est écrite au journal (`INCIDENT_CONTEXT_READ`, motif `EMERGENCY_POSITION` quand une position est lue), sans la position.
- **Suspendre depuis là.** L'écran ouvre la fiche existante : mêmes droits, mêmes 60 fiches par jour, mêmes motifs, même journal qu'avant. Aucune route de suspension nouvelle.

Preuves : `IncidentContextMySqlVerificationTest`, `AdminIncidentContextControllerTest`, `incident_context_test.dart`.

- **La décision dite au candidat.** À l'acceptation, au refus et à une demande de correction, une notification silencieuse (`driver_file`, 24 heures) part au candidat après l'enregistrement, une seule fois même si la demande de l'agent est rejouée ; un téléphone injoignable n'annule jamais la décision. Le texte est fixe, sans motif ni explication : un écran verrouillé se lit par n'importe qui. De même pour une pièce à renvoyer après l'approbation et pour une vidéo d'identité refusée.
- **Le dossier refusé.** `GET /api/v1/me/driver-application/refusal`, compte connecté, corps vide :

```json
{"refusal": {"applicationId": "…", "requestedCategory": "private", "reasonCode": "VEHICLE_NOT_ELIGIBLE", "details": null, "decidedAt": "…"}}
```

  `refusal` vaut `null` sans refus, ou dès qu'un autre dossier a été ouvert depuis. Un chauffeur qui garde un profil approuvé (changement de situation refusé) le lit pendant 30 jours ; un candidat sans autre dossier, sans limite. `GET /api/v1/me/driver-application` répond toujours 404 après un refus.
- **Les décisions lues par le candidat.** `GET /api/v1/driver-applications/{id}/decisions` ne porte plus `waivers` (ajouté le 29 octobre 2026) : les applications installées refusent un champ en plus et ne lisaient donc plus aucune décision. L'agent le reçoit toujours. L'application lit désormais les deux formes.
- **Écran.** « Devenir chauffeur » montre le refus avant tout nouveau choix : le motif en mots, l'explication de l'agent, quoi faire ensuite, l'adresse de l'assistance. Un code hors de la liste fixe se lit « Autre motif ». Si la décision n'a pas pu être lue, la page le dit et propose de réessayer.

Preuves : `AdmissionReviewMySqlVerificationTest`, `DriverPiecesMySqlVerificationTest`, `IdentityVideoMySqlVerificationTest`, `DriverApplicationControllerTest`, `DriverAlertsTest`, `driver_hub_test.dart`, `driver_document_test.dart`.

### K83 - La recherche d'un chauffeur continue sans le téléphone du client (22 décembre 2026)

Audit du 21 décembre 2026, premier blocage ; le fondateur : « Oui, corrige les blocages qui restent dans le code ». Jusque-là, seule la lecture de la recherche par le téléphone du client proposait la course au chauffeur suivant : écran verrouillé, plus rien n'avançait, et rien n'annonçait qu'un chauffeur avait accepté. Aucune route ni forme nouvelle, aucune migration.

- **Le serveur prend le relais.** Toutes les 3 secondes, il fait avancer les recherches encore ouvertes que le téléphone du client n'a pas lues depuis 8 secondes, avec les mêmes règles : un seul chauffeur à la fois, 30 secondes pour répondre, relu dans la file avant d'être proposé. Un téléphone qui lit sa recherche garde la main : les cartes ne sont jamais interrogées deux fois plus. Au plus 200 recherches par passage, quatre en même temps ; une recherche en échec attend le passage suivant et n'arrête pas les autres (`SEARCHES_LEFT_FOR_NEXT_ROUND` au journal, un nombre seulement).
- **Pour qui.** Seulement un compte actif avec une session ouverte : une personne déconnectée ou suspendue n'envoie plus de chauffeur nulle part.
- **« Chauffeur trouvé ».** À l'acceptation, une notification qui sonne (`driver_found`, 3 minutes de vie, le temps de payer) : « Paie dans les 3 minutes pour garder ta course. » Une seule fois, même si le téléphone du chauffeur renvoie sa réponse.
- **Personne.** À la fin des 2 minutes, si l'écran ne le montre pas déjà : `no_driver`, sans son, une seule fois.
- **Dans l'application**, sous la recherche : « Tu peux verrouiller ton téléphone » seulement quand ce téléphone est autorisé et inscrit ; sinon « Me prévenir » ; et quand l'appareil ne peut rien recevoir, « Garde Ouimoon ouvert ».

### K84 - Courses conduites, identité vérifiée du client, villes d'une réservation (22 décembre 2026)

Fondateur, 22 décembre 2026 : « Qu'il n'y ait pas de fonctionnalité inutile sur l'application, que tout ce qui est sur l'application ait de vrais rôles. » Aucune migration.

- **Les courses conduites.** `GET /api/v1/driver/past-rides`, compte connecté, sans paramètre (400 sinon), sans session 401. Les 30 dernières courses en ville que ce compte a conduites, terminées ou annulées, la plus récente en premier ; jamais celles en cours (`/driver/rides`), jamais une course expirée sans paiement, jamais celles d'un autre. Un compte qui n'a rien conduit reçoit `[]`.

```json
[{"reservationId": "…", "mode": "shared", "seats": 1, "driverXaf": 279, "state": "finished",
  "createdAt": "2026-12-22T08:00:00Z", "endedAt": "2026-12-22T08:25:00Z", "clientFirstName": "Marie", "paid": true, "shareHeld": false}]
```

  `driverXaf` : sa part, moins ce qu'un remboursement accepté lui a repris ; 0 si la course n'est pas allée au bout. Jamais le prix du client, son remboursement, ses points de départ et d'arrivée ni son compte. `clientFirstName` : le prénom ou le surnom choisi, comme pendant la course ; `null` sans nom, ou si le compte est fermé, et 30 minutes après la course (K113). `paid` : le client avait payé, donc un problème se signale (`POST /api/v1/incidents`, règles inchangées : 404 pour la course d'un autre, 30 jours après la fin). `shareHeld` : la part attend la réponse du client (« Es-tu bien arrivé ? ») ou l'assistance.
- **L'identité vérifiée du client.** `GET /api/v1/driver/rides?identite=1` ajoute `"clientIdentityVerified": true` aux courses payées et en cours dont le client a une vidéo d'identité acceptée. Le champ est absent dans tous les autres cas (pas de vidéo, en attente, refusée, course non payée) : l'application n'affiche jamais « non vérifiée ». Sans `identite=1`, la réponse est celle d'avant ; toute autre requête : 400. Rien de la vidéo ni de la carte n'est transmis.
- **Les villes d'une réservation.** `GET /api/v1/me/voyage-reservations?villes=1` ajoute `fromPlace` et `toPlace` (les deux arrêts du tronçon réservé). Sans `villes=1`, la réponse est celle d'avant ; toute autre requête : 400.
- **Ordre de mise en ligne.** Le serveur d'abord : une application qui demande `identite=1` ou `villes=1` à un serveur plus ancien reçoit 400.
- **Écrans.** « Activité » du chauffeur : ses courses, sa part, « Signaler un problème » après la course. « Activité » du client : « À venir » avec les villes, vers « Mes réservations ». « Signaler » ne paraît que pour une course ou une place payée (`NOT_REPORTABLE` sinon).

Preuves : `DrivenRidesMySqlVerificationTest`, `RideHistoryControllerTest`, `VoyageControllerTest`, `fonctions_utiles_test.dart`, `driver_ride_test.dart`.

### K85 - Répondre à une demande sur ses données ; accueil de l'administration complet (22 décembre 2026)

Le fondateur : « que tout ce qui est sur l'application ait de vrais rôles ». L'application promettait « Ouimoon te répondra après examen », mais l'agent ne voyait ni la personne ni une adresse, et la clôture n'envoyait rien. Aucune migration.

- `GET /api/v1/admin/privacy-requests/{requestId}/contact` (`PRIVACY`, sans paramètre) : exactement `{requestId, email}`, `email` nul quand le compte n'en a plus de lisible. Seulement pour une demande encore ouverte, une à la fois, jamais la sienne : 404 sinon. Chaque lecture est au journal (`PRIVACY_CONTACT_READ`), réponse `no-store`. La liste des demandes ne change pas et ne porte toujours aucune adresse.
- **La réponse** part de la boîte assistance (« Écrire », pour qui a `SUPPORT_MAIL`), à l'adresse déjà remplie.
- **À la clôture** d'une demande d'accès, ou au refus d'une suppression, la personne reçoit un e-mail, une seule fois, en mots simples et sans le code de motif de l'équipe ; seulement à une adresse confirmée. Un compte fermé à sa demande garde son propre e-mail.
- **« À traiter »** montre aussi ce que seule la cloche connaissait : vidéos d'identité (sauf celle d'un dossier déjà dans la liste), états de voiture, retraits de chauffeur à décider par la personne connectée, e-mails sans réponse, offres à accorder. Une liste illisible est dite, jamais « tout est à jour ».
- **« Rappels par e-mail »** n'est plus dans l'application : aucun ne part tant que `WAKA_REMINDER_EMAILS` n'est pas `on`. Les routes restent pour les applications déjà installées.

### K86 - La réponse de l'assistance est annoncée à la personne (22 décembre 2026)

L'application promettait « L'assistance te répond sous 24 h, dans Activité » : rien ne disait que la réponse était arrivée. Aucune migration : des notifications silencieuses (`report_answer`, gardées un jour), envoyées après l'enregistrement, jamais deux fois pour la même demande renvoyée. Une notification impossible n'annule pas la décision.

- **Une décision** : l'auteur du signalement (« L'assistance t'a répondu ») ; l'autre personne du trajet aussi, sauf pour une demande d'espèces ou une question de sécurité, qu'elle ne doit pas apprendre.
- **Un remboursement réglé par la finance** : le client, avec le montant revenu sur son crédit, ou que la réponse est arrivée s'il est refusé ; le chauffeur en faute, avec le montant repris sur ses gains.
- Le texte ne dit jamais de quoi parlait le signalement : un téléphone verrouillé se lit par n'importe qui.
- **Le chauffeur d'un voyage bloqué.** `GET /api/v1/admin/locked-voyages/{voyageId}/driver`, droit ASSISTANCE, `no-store` : `{"voyageId", "accountId"}`, pour ouvrir sa fiche et le joindre avant de débloquer. Seulement tant que l'embarquement est bloqué ; sinon, comme pour le voyage de l'agent lui-même, 404. Chaque lecture est au journal (`LOCKED_VOYAGE_DRIVER_READ`).

Preuves : `IncidentRefundMySqlVerificationTest`, `DriverAlertsTest`, `AssistanceMySqlVerificationTest`, `AdminAssistanceControllerTest`.

### K87 - Voyages : 30 % à la montée, le reste à l'arrivée confirmée (22 décembre 2026)

Fondateur : « le passager, lui, il est débité, mais le chauffeur, lui, n'est pas encore crédité », « Le passager doit aussi confirmer l'arrivée. Tout comme le chauffeur. » Migration V106, sans écriture d'argent : les places déjà réglées ne changent pas.

- **À la montée** (code saisi) : 30 % de la part du chauffeur, arrondis, dans ses gains. Le reste attend dans la garde.
- **À l'arrivée** : `POST /api/v1/voyage-reservations/{id}/arrival`, sans corps, par le passager de la place seulement (404 pour tout autre). Le reste et la commission sont réglés aussitôt, une seule fois.
- **Montée** : au plus tôt 3 h avant l'heure prévue à l'arrêt du passager, sinon 422 `TOO_EARLY` : un code obtenu des jours avant ne paie rien.
- **Sans réponse** : réglé 4 h après l'arrivée déclarée par le chauffeur (fin du voyage, ou arrêt atteint). Ces 4 h ne commencent jamais avant l'heure prévue, sauf si la voiture a été vue à cet arrêt après au moins la moitié de la durée prévue. Le téléphone du passager sonne une seule fois, à ce moment-là. Un « Je suis arrivé » oublié, voiture vue à l'arrêt : la fin automatique du voyage pose la question et lance les 4 h. Voyage démarré après l'arrivée prévue : jamais payé tout seul, l'assistance décide.
- **Annulation par le chauffeur, passagers à bord** : avant le départ, tout leur revient, avance comprise. En route, rien ne part tout seul : ils sont prévenus et l'assistance décide, même si l'arrivée venait d'être déclarée. **Signalement** : rien ne part, l'assistance décide (`boardedAt` dans les places à régler).
- **Remboursement après la montée** : tout revient au passager ; l'avance est reprise sur les gains du chauffeur, qui peuvent passer sous zéro. Ouimoon couvre en attendant ses prochains gains.
- **Lecture** : `?arrivee=1` (seul ou avec `villes=1`, K84, dans n'importe quel ordre) sur `/api/v1/me/voyage-reservations`, et seul sur `/api/v1/voyages/{id}/passengers` ajoute `arrival {state: riding|asked|paid, declaredAt, dueAt, confirmable (passager), advanceXaf (chauffeur)}`. Sans lui, la réponse ne change pas : les applications installées continuent de lire. `GET /api/v1/driver/voyage-money` : `{totalXaf, seats}`, l'argent bloqué du chauffeur.
- **Rendez-vous de tous** : `GET /api/v1/driver/voyages/{id}/meetings` et `PUT .../meetings/{arrêt}` `{place}`, 3 à 160 caractères, 10 changements au plus.
- **Prise à domicile** : `GET /api/v1/voyage-reservations/{id}/meeting`, `POST .../pickup` `{place}`, `POST .../pickup/withdrawal` ; réponse du chauffeur : `POST /api/v1/driver/voyages/{id}/pickups/{réservation}` `{answer: accept, pickupAt}` ou `{answer: refuse}`, au plus 3 h avant l'heure prévue, jamais après. Place payée seulement. Le code reste exigé à la montée. Un passager à qui une prise à domicile est promise ne peut pas être déclaré absent au point de rendez-vous.
- **Vie privée** : les lieux sont chiffrés, lus par le chauffeur du voyage et le passager concerné seulement ; l'adresse est effacée après la montée, le retrait ou le refus ; le rendez-vous de tous, 3 jours après l'heure de l'arrêt. Un numéro, un lien ou un e-mail est refusé (422 `CONTACT_BLOCKED`).

Preuves : `VoyageArrivalMySqlVerificationTest`, `VoyageArrivalControllerTest`, `VoyageRulesTest`, `voyage_arrival_test.dart`, `unsettled_seats_test.dart`.

### K88 - Mes offres sur mesure : le bilan du mois et la remise du mois (22 décembre 2026)

Fondateur, 22 décembre 2026 : « garder une trace de l'activité de chaque passager. Et en fonction de leur bilan d'activité sur le mois, leur proposer une offre sur mesure qui est adaptée à leur utilisation de la plateforme », puis « Bilan et offre, avec accord ». Migration `V107`.

**Rien de nouveau n'est collecté.** Le bilan est lu dans les courses et les places que le compte garde déjà. Aucune adresse, aucun trajet, aucune heure n'entre dans le calcul.

**L'accord d'abord.** Éteint pour tout le monde au départ. Sans accord : ni bilan, ni calcul, ni remise. L'arrêter retire la remise en attente ; une remise déjà appliquée à une course en cours reste honorée.

- `GET /api/v1/me/monthly-offer`, compte connecté, sans paramètre (400 sinon), sans session 401, `no-store` :

```json
{"active": true, "since": "2026-12-22T19:00:00Z",
 "months": [{"month": "2027-01", "rides": 3, "voyages": 0, "spentXaf": 1140, "savedXaf": 100, "favorite": "shared"},
            {"month": "2026-12", "rides": 20, "voyages": 1, "spentXaf": 12600, "savedXaf": 0, "favorite": "shared"}],
 "offer": {"discountXaf": 100, "rides": 2, "ridesLeft": 1, "endsAt": "2027-01-31T23:00:00Z"},
 "nextAt": "2027-02-01T05:00:00Z"}
```

  Sans accord : `active` faux, `since` et `offer` nuls, `months` vide. Toujours ses propres courses : aucun identifiant n'est accepté. `months` : le mois en cours puis le précédent, à l'heure de Douala, courses terminées et places où la personne est montée. `spentXaf` : ce que la personne a payé, remises et remboursements déduits. `favorite` : `shared`, `vip` ou `null`. `offer` : seulement validée, valable aujourd'hui et pas encore épuisée.
- `PUT /api/v1/me/monthly-offer`, corps exact `{"consent": "on"}` ou `{"consent": "off"}` : la même réponse. Le redemander ne change rien.
- `GET /api/v1/me/offers` ne montre jamais la remise du mois : les applications installées refusent un type inconnu.

**Le calcul**, une fois par mois, à partir de 6 h (Douala) le premier jour, sur le mois qui vient de finir :

1. Ce que la personne a rapporté : pour chaque course terminée et payée, la commission reçue par Ouimoon, moins les bonus de parrainage, moins la remise déjà payée par Ouimoon, moins ce que SasPay prend sur le prix (3 % jusqu'à 2 000 F, 3 % + 100 F au-dessus depuis le 30 décembre 2026 ; 3,5 % avant). Une course remboursée, en cours de remboursement ou avec un signalement encore ouvert ne compte pas. Les voyages entre villes ne comptent pas : la remise porte sur les courses en ville.
2. La valeur de la remise : 20 % de ce total au plus, arrondi vers le bas.
3. Sa forme suit l'usage : par course, le quart du prix habituel de ses courses, avant remise, arrondi à 50 F (50 F au moins) ; sur autant de courses que la valeur le permet, dix au plus. Si la valeur ne couvre pas une telle remise, une seule course avec la valeur arrondie aux 50 F du dessous. Sous 50 F, pas de remise, et l'application le dit.
4. Le total de toutes les remises ne dépasse jamais 500 000 F : au-delà, la part baisse pour tout le monde (19 %, 18 %…).
5. À l'accord du fondateur, le calcul est refait pour chacun : si une course a été remboursée ou signalée entre-temps et que la remise dépasse alors 20 % de ce qui reste, cette personne n'en a pas. Après l'accord, une course remboursée ne reprend pas une remise déjà annoncée : c'est une limite acceptée.

**Le fondateur valide le budget.** Rien n'arrive aux passagers avant. Les remises s'arrêtent à la fin du mois. Une seule remise par course, la plus forte ; le chauffeur reçoit son prix normal ; le client paie toujours au moins 100 F. Le montant de chacun, son nombre de courses et le budget sont scellés : une ligne ajoutée ou changée à la main ne donne rien.

- `GET /api/v1/admin/monthly-offers`, droit `PROMOTIONS` ou `PROMOTION_APPROVAL`, `no-store` : `{"agreed", "nextAt", "months": [{"month", "basedOn", "id", "state", "people", "offers", "rides", "earnedXaf", "sharePercent", "offeredXaf", "largestXaf", "spentXaf", "uses", "endsAt", "computedAt", "decidedAt", "mayDecide"}]}`, les 12 derniers mois, le plus récent d'abord. `state` : `none` (personne n'a de remise), `pending`, `active`, `refused`, `ended` (arrêtée, ou restée sans réponse jusqu'à la fin du mois : `decidedAt` est alors nul). `people` : ceux qui ont donné leur accord et dont les courses ont rapporté quelque chose ; `earnedXaf` est leur total. Des totaux seulement, jamais une personne.
- `POST /api/v1/admin/monthly-offers/{id}/decisions`, corps `{"decision": "accept" | "refuse" | "stop"}` : le fondateur, ou l'accès `DIRECTION` depuis K106 (`SUPER_ADMIN_ONLY` sinon). La même réponse deux fois ne change rien ; une autre après coup : `ALREADY_DECIDED`.
- La remise du mois n'est ni listée ni modifiable par les routes des offres de lancement (K43).
- **L'équipe** : une ligne « Remise du mois à accorder » dans la cloche et dans « À traiter », pour le fondateur seul.

**Prévenir le passager** : une notification, une fois, seulement si la personne a aussi activé « Activité et bons plans » (`monthly_offer`).

**Durées.** L'accord reste tant que le compte existe (date de l'accord et date de l'arrêt). Une remise jamais utilisée est effacée après la fin du mois ou l'arrêt ; une remise utilisée reste avec l'histoire de l'argent. La fermeture du compte efface l'accord et retire la remise ; l'effacement définitif efface le reste.

**Ordre de mise en ligne.** Le serveur d'abord, puis l'administration et l'application. Avant la première remise, la page de confidentialité doit le dire (accord du fondateur). `V107` part après `V106` (voyages payés à l'arrivée) ou `V106` doit être renumérotée : en production, Flyway refuse une migration plus ancienne que la dernière appliquée.

**Retour en arrière.** La version d'avant ne connaît pas le type `monthly` : elle le lirait comme une offre de bienvenue ouverte à tous. `max_uses` vaut donc toujours 0 pour ce type (contrainte de la base) : cette version-là ne la donne à personne. Dès qu'un mois a eu une remise, la page « Offres » de l'administration d'avant ne s'ouvre plus (type inconnu) : revenir aussi à une administration qui connaît K88, ou s'en passer. Un compte fermé puis rouvert pendant le retour garde son accord : au retour de K88, effacer les accords des comptes qui ne sont pas actifs.

### K89 - Lire un dossier commencé, pas encore envoyé (24 décembre 2026)

Fondateur : « je n'arrive pas à avoir la main sur certains fichiers, c'est pas normal ». Aucune migration.

- `GET /api/v1/admin/driver-applications/{id}` : pour le super administrateur seul, un dossier `draft` répond 200 avec `submittedAt` à `null`. Pour tout autre examinateur : 404, comme avant.
- Lecture des photos et des pièces d'un dossier `draft` : super administrateur seul, chaque lecture au journal (`PRIVATE_FILE_READ`).
- Aucune décision avant l'envoi, pour personne : A38 répond toujours 404. Un dossier `draft` n'entre pas dans la file.
- La fiche d'une personne ne propose plus d'ouvrir un dossier `draft` à qui ne peut pas le lire : elle le dit.

Preuves : `AdmissionReviewMySqlVerificationTest`, `people_page_test.dart`, `admin_test.dart`.

### K90 - Relance quotidienne des dossiers chauffeurs pas finis (24 décembre 2026)

Fondateur : « met aussi une relance à ceux qui commence sans finir leur dossier de revenir le finaliser tout les jours », puis « Tous les jours sans fin » et « Les deux chaque jour ». Migrations `V108` (`driver_file_reminder` : le dernier jour de relance par personne et par moyen, rien du dossier) et `V109` (`key_file_piece_setting` : les pièces importantes, et chaque changement).

- **Qui** : un compte actif dont le dossier est commencé et pas envoyé (`draft`), ou renvoyé à corriger (`correction_requested`). L'envoi, l'abandon, un refus, une suspension ou la fermeture du compte arrêtent la relance.
- **Quand** : chaque soir entre 18 h et 21 h (Douala), dès le lendemain du début du dossier ou de la demande de correction, sans fin.
- **Comment** : une notification silencieuse sur les téléphones inscrits (`driver_file`), même sans « Activité et bons plans », et un e-mail à une adresse vérifiée. Chacun une fois par jour au plus : le jour est noté avant l'envoi, donc un redémarrage ou un second serveur n'envoie pas deux fois. Un envoi manqué est repris le lendemain.
- **Arrêter les e-mails** : le lien en un clic de chaque e-mail, ou l'interrupteur des e-mails dans Compte. Les notifications s'arrêtent dans les réglages du téléphone.
- **Limites** : 100 e-mails de relance par jour, 10 par passage de dix minutes, comptés dans la limite générale des e-mails ordinaires ; quand elle est atteinte, rien ne part et personne ne perd son tour. Ceux qui attendent depuis le plus longtemps passent d'abord.
- Cette relance ne dépend pas de `WAKA_REMINDER_EMAILS`, qui reste l'interrupteur des rappels généraux.
- **Pièces importantes** (fondateur, le même jour : « la relance doit comporter les pieces les plus importante dans l'imediat et permet aux admin de definir les pieces les plus importante de facon libre dans l'admin ») : la relance cite d'abord les pièces choisies par l'équipe que la personne doit encore envoyer, dans l'ordre choisi : trois au plus dans la notification, toutes dans l'e-mail. Une pièce reçue ou acceptée n'est jamais citée ; une pièce absente, expirée ou à reprendre l'est ; une pièce que sa situation ne demande pas (taxi ou voiture personnelle, propriétaire ou non) ne l'est jamais. Sans pièce à citer, ou si le dossier ne peut pas être lu, le texte général part.
- Les textes, en français ou en anglais, ne disent jamais pourquoi une pièce est refusée. Le jour de relance est effacé à la fermeture du compte.

`GET /api/v1/admin/settings/key-file-pieces` (fonction `ADMISSION`) : `200 {pieces, known, mayChange, updatedAt, updatedBy}`. `pieces` : la liste choisie, dans l'ordre ; au départ `IDENTITY`, `DRIVING_LICENCE`, `IDENTITY_VIDEO`. `known` : tout ce qui peut être choisi (les documents en vigueur, `IDENTITY_VIDEO`, `VEHICLE_PHOTOS` pour les six photos). `updatedBy` : un poste, jamais une adresse ; nul avec `updatedAt` avant le premier changement.

`PUT` sur la même adresse, avec `Idempotency-Key` et exactement `{"pieces": [...]}` : le fondateur, le suppléant et le chef examinateur seulement (`403 ACTION_NOT_ALLOWED` sinon, vérifié avant la liste). Une liste vide est permise. Code inconnu, répété ou autre champ : `400` ; même clé avec une autre liste : `409 IDEMPOTENCY_KEY_REUSED`. Chaque changement est gardé avec son auteur et inscrit au journal (`KEY_FILE_PIECES_CHANGED`). Ce choix change seulement les mots de la relance, jamais ce qu'il faut pour envoyer ou valider un dossier.

Preuves : `KeyFilePiecesMySqlVerificationTest`, `apps/admin/test/key_file_pieces_test.dart`, `DriverFileRemindersMySqlVerificationTest`, `AccountDeletionMySqlVerificationTest`.

### K92 - Les commerciaux et « Comment as-tu connu Ouimoon ? » (24 décembre 2026)

> Depuis le 1er janvier 2027 (K119), les commerciaux sont des **prospecteurs** : un poste de l'équipe, avec un compte Ouimoon. Les codes restent les mêmes. Créer un commercial sans compte n'est plus possible : on invite la personne dans « Équipe ».

Fondateur : à la première ouverture après la création du compte, demander comment la personne a connu Ouimoon, avec une case pour le code. Le code se donne avant l'envoi du dossier, sans correction ensuite. Les comptes sont lus par lui, le suppléant et le responsable des Finances. Aucun montant, aucun paiement automatique.

**Deux codes, une seule case.** Un parrain a 8 caractères (K37, inchangé), un commercial 6, dans le même alphabet. Un commercial n'est pas un parrain : il ne reçoit aucun bonus de parrainage.

**La personne** (sa session, jamais un identifiant dans la requête, `no-store`) :

- `GET /api/v1/me/welcome` : `{"ask", "source", "commercial", "codeOpen"}`. `ask` : compte de moins de 7 jours, sans réponse. `commercial` : « Emile M. » ou `null`. `codeOpen` : aucun commercial gardé et aucun dossier jamais envoyé.
- `POST /api/v1/me/welcome`, corps `{"source"}` parmi `COMMERCIAL`, `FRIEND`, `DRIVER`, `FLYER`, `SOCIAL`, `SEARCH`, `OTHER`, `SKIPPED`. La première réponse reste.
- `POST /api/v1/me/commercial/lookups`, corps `{"code"}` : `{"name", "city"}`, pour montrer à qui est le code avant de le garder. Un code inconnu et un commercial arrêté répondent pareil (`CODE_NOT_RECOGNIZED`).
- `POST /api/v1/me/commercial`, corps `{"code"}` : `{"name", "attachedAt", "created"}`. Le même code renvoyé retrouve le même rattachement ; un autre : `REFERRER_ALREADY_SET` ; après le premier envoi d'un dossier : `WINDOW_CLOSED`. Cinq codes faux en 24 heures au plus, codes de parrain et de commercial comptés ensemble (`TOO_MANY_ATTEMPTS`).

**L'administration** (`no-store`) :

- `GET /api/v1/admin/commercials/months/{AAAA-MM}`, droit `PROMOTION_APPROVAL` (porté par le fondateur, le suppléant et le responsable des Finances) : `{"month", "commercials": [{"id", "name", "city", "code", "active", "createdAt", "registered", "sent", "approved", "toCheck", "allRegistered", "allSent", "allApproved"}], "sources": [{"source", "count"}], "mayManage", "mayReadDrivers"}`. Mois à l'heure de Douala, à partir de décembre 2026. Un chauffeur compte comme validé le mois de la première validation de l'un de ses dossiers. `toCheck` : parmi les validés du mois, ceux à regarder avant de payer (compte suspendu ou fermé, ou même voiture envoyée par un autre compte). Rien n'est retiré d'office : deux chauffeurs peuvent partager un taxi.
- `GET /api/v1/admin/commercials/{id}/drivers`, droits `PROMOTION_APPROVAL` et `ADMISSION` (fondateur et suppléant) : `{"drivers": [{"accountId", "name", "category", "fileState", "account", "sameCar", "linkedAt", "sentAt", "approvedAt"}], "more"}`, 300 au plus. `account` : `open`, `suspended` ou `closed`. `sameCar` : un autre compte a envoyé un dossier pour la même plaque, sans dire lequel. Chaque lecture au journal.
- `POST /api/v1/admin/commercials`, corps `{"commercialId", "name", "city"}`, et `POST /api/v1/admin/commercials/{id}/changes`, corps `{"action": "stop" | "resume"}` : le fondateur (`HABILITATIONS`), ou l'accès `DIRECTION` depuis K106. Le code est tiré par le serveur. Aucune route ne change le commercial d'un chauffeur.

**Données.** `V110` : `commercial` (nom chiffré), `commercial_link` (un seul commercial par compte), `account_welcome`. La réponse à la question est effacée à la fermeture du compte ; le rattachement reste, sans nom, pour que les comptes déjà réglés ne changent pas.

**Ordre de mise en ligne.** `V110` après `V108` et `V109` : en production, Flyway refuse une migration plus ancienne que la dernière appliquée. Le serveur d'abord, puis l'administration et l'application.

Preuves : `CommercialsMySqlVerificationTest`, `CommercialControllerTest`, `AccountDeletionMySqlVerificationTest`, `welcome_question_test.dart`, `commercials_test.dart`.

### K93 - Places partagées plus 25 %, 250 F au moins, quatre passagers en ville (25 décembre 2026)

Fondateur : « il faut encore augmenter les prix du transport en commun et aussi restreindre le nombre de place à 4 places de ce fait 3 places derriere et une devant donc le prix minimal devra monter à 250 meme pour une courte distance », puis par formulaire « +25 % (Recommandé) » et « En ville (Recommandé) ».

- **Grille.** Les nouveaux devis prennent la version `launch-v8` (migration V111) : les 58 tranches, les VIP et les bases de `launch-v7` ; chaque place à 1,25 fois son prix de `launch-v7` arrondi à 10 F près, 250 F au moins, et la moitié du VIP au plus (4,5 km : 480 F au lieu de 380 F). Aucun champ nouveau dans les réponses de l'API.
- **Parts.** Les bases ne bougent pas : la moitié de la hausse va au chauffeur, l'autre à Ouimoon. À 4,5 km, une place : le chauffeur 359 F au lieu de 309 F, Ouimoon 121 F au lieu de 71 F. Bonus inchangés (5 F et 2 F par place). Le VIP garde son prix, sa commission et ses bonus.
- **Quatre personnes.** `passengerCount` de 1 à 4, en partagé comme en VIP, sur `POST /quotes` et `POST /public/quote-previews` ; cinq : 400. Un chauffeur qui suit une direction et prend plusieurs groupes sur son chemin ne dépasse pas quatre personnes en tout, même si son dossier offre cinq places. Les voyages entre villes ne changent pas (K25 et R11), ni les places écrites sur un dossier (cinq au plus).
- **Déjà donné.** Un devis ou une course garde sa version et son nombre de personnes : une course à cinq commandée avant finit et paie son chauffeur.
- **Administration.** « Prix du 25 décembre » remet `launch-v8` (remplacé par « Prix du 26 décembre » et `launch-v9` depuis K95). Une baisse en pourcentage s'arrête à 250 F la place (300 F depuis K95) : après une baisse arrêtée par ce minimum, remonter du même pourcentage donne un prix plus haut qu'au départ sur les courtes distances ; « Revenir aux prix d'avant » rend les prix exacts. Si des prix avaient été choisis depuis l'administration, V111 met `launch-v8` en vente et les garde comme prix d'avant.

**Ordre de mise en ligne.** Le serveur et l'administration ensemble (`firstPricesVersion` doit être la version de départ du serveur), puis l'application. Une ancienne application ouverte peut encore proposer cinq personnes : le serveur refuse.

Preuves : `SharedSeatsPlusTwentyFiveGridTest`, `PricesInPercentTest.noSeatGoesUnderTheFoundersMinimum`, `PricingMySqlVerificationTest`, `QuoteMySqlVerificationTest.sharedSeatsRiseTwentyFivePercentAndACarTakesFourPeople`, `ReferralBonusMySqlVerificationTest` (`fourSeatsPlusTwentyFivePercentSettleHalfTheRiseToEachWhileARideOfFiveStillEnds`, `aCarInTownNeverCarriesMoreThanFourPeople`), `FounderControlsMySqlVerificationTest`, `price_preview_test.dart`, `city_ride_test.dart`, `controls_page_test.dart`.

### K94 - Ce que le chauffeur donne avant d'envoyer son dossier (25 décembre 2026)

Fondateur : « diminue la longueur des document à remplir pour le chauffeur ou donnes moi juste la main mise dessus ». Migration `V112` (`driver_file_step_setting` : la liste en cours ; `driver_file_step_setting_change` : chaque changement). La migration n'insère aucune ligne : sans choix, la liste de départ sert.

- **Avant l'envoi, au départ** : `brand`, `model`, `color`, `registration`, `offeredPassengerSeats`, `PH01`, `IDENTITY`, `DRIVING_LICENCE`. Tout le reste (année, capacité totale, droit d'utilisation, cinq autres photos, papiers de la voiture, vidéo d'identité) vient après.
- **Toujours avant** : `IDENTITY` et `DRIVING_LICENCE`. Personne ne peut les déplacer ; le serveur les remet quoi que dise la base. Un papier de la voiture demande la plaque, et l'autorisation du propriétaire demande le droit d'utilisation : le serveur les ajoute à la liste.
- **Ce que la règle change** : A34 (envoi) n'attend une réponse que pour ce qui est demandé avant et manque encore, plus tout ce qu'un agent a renvoyé à corriger. Une réponse donnée quand même pour un élément demandé après, comme le fait une ancienne application, est acceptée et gardée. **Ce que la règle ne change pas** : qui peut valider un dossier (K57). Depuis K97, la même liste dit aussi ce qu'il faut à un examinateur pour le valider.
- **Pendant l'examen** (`submitted`) : le chauffeur peut ajouter une photo, une pièce ou une information qui manque encore. Il ne remplace rien de ce qui est déjà reçu.
- Le changement vaut tout de suite pour tous les dossiers en cours, sans nouvelle version de l'application. Une ancienne application continue d'envoyer comme avant.

`GET /api/v1/me/driver-application/steps` (session de la personne) : `200 {"beforeSending": [...]}`, la même liste pour tout le monde, rien sur un dossier.

`GET /api/v1/admin/settings/driver-file-steps` (fonction `ADMISSION`) : `200 {before, known, locked, mayChange, updatedAt, updatedBy}`. `known` : tout ce qui se place, dans l'ordre du parcours. `updatedBy` : un poste, jamais une adresse ; nul avec `updatedAt` avant le premier changement.

`PUT` sur la même adresse, avec `Idempotency-Key` et exactement `{"before": [...]}` : **le fondateur seul** (`403 ACTION_NOT_ALLOWED` sinon, vérifié avant la liste). Code inconnu, répété, identité ou permis absent, autre champ : `400` ; même clé avec une autre liste : `409 IDEMPOTENCY_KEY_REUSED`. Chaque changement est gardé avec son auteur et inscrit au journal (`DRIVER_FILE_STEPS_CHANGED`).

**Ordre de mise en ligne.** Le serveur d'abord, puis l'administration et l'application. `V112` part après `V111` (places partagées à 250 F, K93) : en production, Flyway refuse une migration plus ancienne que la dernière appliquée.

Preuves : `DriverFileStepsMySqlVerificationTest`, `AdmissionReviewMySqlVerificationTest`, `DriverPiecesMySqlVerificationTest`, `apps/admin/test/driver_file_steps_test.dart`, `apps/mobile/test/driver_file_test.dart`.

### K95 - Prix du 26 décembre et 85 % au chauffeur en ville (26 décembre 2026)

Fondateur : « modifie les parts aussi le chauffeur doit prendre plus de pourcentage encore », puis « 420 francs même » pour 3 km, « on va rester 85% » et « Mets le VIP en question à 1000 francs ». Par formulaire : « 420 F et 85 % (Recommandé) » et « 1 000 F au minimum ».

- **Grille.** Les nouveaux devis prennent la version `launch-v9` (migration V113) : les 58 tranches de `launch-v8`, chaque place plus 20 % arrondie à 10 F, chaque VIP plus 20 % arrondi à 10 F, jamais sous 1 000 F ni sous le prix de deux places. Une place : 300 F jusqu'à 1,9 km, 420 F à 3 km, 580 F à 4,5 km, 910 F à 8 km, 5 740 F à 60 km. Le VIP : 1 000 F jusqu'à 3,6 km, 1 260 F à 4,5 km, 1 980 F à 8 km, 11 480 F à 60 km. Aucun champ nouveau dans les réponses de l'API.
- **Parts.** `fare_schedule.commission_ceiling_percent` vaut 15 : la commission est la plus petite entre celle de la règle d'avant et `Arrondi(prix × 15 / 100)` ; à ces prix, c'est 15 % partout. À 3 km, une place : le chauffeur 357 F, Ouimoon 63 F ; un VIP : 850 F et 150 F. À 4,5 km : 493 F et 87 F, puis 1 071 F et 189 F. À chaque distance, le chauffeur reçoit plus qu'avec `launch-v8`. Bonus des parrains inchangés, pris sur la part d'Ouimoon.
- **Déjà donné.** Les grilles d'avant n'ont pas de plafond (`NULL`) : un devis ou une course garde ses parts jusqu'au versement.
- **Administration.** Un changement de prix en pourcentage garde le plafond de la grille de départ : le chauffeur reçoit toujours au moins 85 %, au franc près. « Prix du 26 décembre » remet `launch-v9`. Une baisse en pourcentage s'arrête à 300 F la place et à 1 000 F le VIP. Si des prix avaient été choisis depuis l'administration, V113 met `launch-v9` en vente pour tous, et « Revenir aux prix d'avant » ne mène jamais à une grille aux anciennes parts.
- **Offres sur mesure (K88).** Elles se calculent sur ce que la personne a rapporté à Ouimoon : avec une part plus petite, elles baissent aussi (sur une place à 580 F avec deux parrains, il reste 59 F à Ouimoon après SasPay, contre 97 F sur une place à 480 F avec `launch-v8`) et restent couvertes.
- **Voyages entre villes.** Rien ne change : le chauffeur reçoit déjà 90 %.

**Ordre de mise en ligne.** Le serveur et l'administration ensemble (`firstPricesVersion` doit être la version de départ du serveur), puis l'application, dont le guide du chauffeur donne les nouveaux prix et les nouvelles parts. Une migration d'un numéro plus petit que V113 (V112, étapes du dossier du chauffeur, K94) doit partir avant V113 ou en même temps ; sinon elle prend un numéro plus grand, car Flyway refuse de revenir en arrière et le serveur ne démarrerait pas.

Preuves : `DriverEightyFivePercentTest` (0 à 60 000 m, 1 à 4 places et VIP : chaque prix de la grille, 15 % à Ouimoon, toujours plus pour le chauffeur qu'avec `launch-v8`, reste positif après SasPay et les parrains), `PricingMySqlVerificationTest` (la grille lue en base, un plafond hors de 1 à 100 refusé par la base, la fin de V113 jouée sur des prix déjà choisis), `ReferralBonusMySqlVerificationTest.fourSeatsPlusTwentyFivePercentSettleHalfTheRiseToEachWhileARideOfFiveStillEnds` (courses payées de bout en bout, un devis de `launch-v8` accepté et réglé à ses parts après l'installation), `QuoteMySqlVerificationTest`, `PricesInPercentTest.noVipGoesUnderTheFoundersMinimum`, `FounderControlsMySqlVerificationTest`, `driver_guide_test.dart`, `controls_page_test.dart`.

### K96 - Compte d'examen de Google Play (26 décembre 2026)

Fondateur, par formulaire le 25 décembre : « Compte d'examen isolé (Recommandé) ». L'examinateur de Google doit voir les écrans du chauffeur sans vrais papiers, sans vraie course et sans argent. Migration `V114` (`examiner_account` : le compte, allumé ou non, quand et par qui ; aucune ligne insérée).

- **Le serveur refuse.** Toute demande signée d'un compte d'examen passe par `ExaminerWall`, une fois la session reconnue et avant toute écriture. Les lectures (`GET`, hors administration) restent ouvertes. Parmi les écritures, seules les suivantes le sont : déconnexion, profil, surnom, appareil, langue et notifications de son propre téléphone, suppression de son compte, recherche de lieux, recherche de voyages et calcul des heures d'un voyage. Tout le reste, et toute route ajoutée plus tard, répond 403 `EXAMINER_ACCOUNT`.
- **`GET /api/v1/me`** porte `examiner: true` pour ce compte. Le champ est absent pour tous les autres : une application déjà installée refuse un champ qu'elle ne connaît pas.
- **`GET /api/v1/admin/accounts/{accountId}/examiner`** (`HABILITATIONS`, ou `DIRECTION` depuis K106) : `{accountId, examiner, blockedBy, changedAt}`. `blockedBy` dit pourquoi le compte ne peut pas le devenir : `SELF`, `TEAM`, `DRIVER`, `NOT_ACTIVE`, `BUSY` (course, voyage ou paiement en cours) ou `MONEY`.
- **`PUT` à la même adresse**, corps `{"examiner": true | false}`. 409 `EXAMINER_NOT_POSSIBLE` quand `blockedBy` n'est pas vide. Éteindre est toujours possible. Demander deux fois la même chose ne change rien de plus. Chaque changement est au journal (`EXAMINER_ACCOUNT_ON`, `EXAMINER_ACCOUNT_OFF`). Il vaut tout de suite sur le serveur ; l'application le lit à sa prochaine vérification de connexion.
- **Dans l'application**, la course, le client, ses messages, l'argent, les signalements, l'urgence et les voyages sont simulés dans le téléphone (`ExaminerClient`) et oubliés à la fermeture. Un bandeau le dit en haut de chaque écran, avec le code du client simulé. L'équipe n'est jamais prévenue d'une urgence de ce compte.

Preuves : `ExaminerWallTest` (chaque route du serveur, une par une), `AccountSuspensionMySqlVerificationTest.anExaminersAccountIsTurnedOnByTheFounderOnlyAndTouchesNoRideNorMoney`, `apps/admin/test/examiner_switch_test.dart`, `apps/mobile/test/examiner_test.dart`.

### K97 - Le strict minimum pour valider un chauffeur (26 décembre 2026)

Fondateur : « il faut retravailler les papiers demandé pour valider un compte chauffeur […] reduit le au stricte minimum ». Ouimoon n'a pas de moto : la demande vaut pour les comptes chauffeur (taxi et particulier). Aucune migration, aucun champ nouveau.

- **Une seule liste.** Ce qui est demandé avant l'envoi (K94, réglé par le fondateur seul) est aussi ce qu'il faut à un examinateur ordinaire pour valider. Au départ : la carte d'identité, le permis, la photo de l'avant avec la plaque et cinq informations de la voiture. Remettre une pièce dans « Avant » la rend de nouveau obligatoire pour valider, tout de suite, même pour un dossier déjà envoyé.
- **Le serveur vérifie, dans la même transaction** : chaque information demandée avant est remplie ; chaque photo et chaque pièce demandée avant est jugée acceptable (ou acceptée plus tôt et encore valable) ; aucune dérogation ne contourne une pièce demandée avant ; aucune photo ni pièce jugée « à corriger », maintenant ou lors d'un examen précédent, ne passe sans avoir été rejugée acceptable, même demandée après ; la vidéo d'identité est attendue si le fondateur l'a mise dans « Avant », ou si celle reçue a été refusée. Sinon `409 INCOMPLETE` ou `IDENTITY_VIDEO_REQUIRED`. Un papier périmé jugé acceptable : `409 PIECE_EXPIRED`. Rien n'est écrit.
- **Toujours obligatoires** : l'identité et le permis, sauf pour le fondateur (K57). Personne d'autre que lui ne valide son propre dossier.
- **Ce qui manquait est tracé** comme pour le chef examinateur : une dérogation `RESPONSIBLE_DECISION` par papier de la voiture, et `DRIVER_APPROVED_INCOMPLETE` au journal. Le chauffeur roule et envoie le reste depuis « Mes pièces » (K58).
- **A37** : `approvalLevel` vaut `chief` pour un examinateur ordinaire quand le dossier contient ce minimum : son écran ne demande alors aucun motif pour le reste. Ce n'est qu'un affichage ; le serveur refait tout le contrôle à la décision, d'après le vrai niveau de la personne.
- **Risque dit au fondateur** : un chauffeur peut transporter des passagers avant que son assurance ait été vue. Il peut remettre « assurance » dans « Avant ».

**Ordre de mise en ligne.** Le serveur et l'administration ensemble, puis l'application.

Après l'envoi, la fiche du véhicule se complète sans se modifier, à une exception près : quand la capacité (demandée après) permet moins de places que celles déclarées avant, les places descendent exactement à la capacité moins le chauffeur (`VehicleFieldsTest`). Preuves : `AdmissionReviewMySqlVerificationTest.anyExaminerApprovesWithOnlyWhatIsAskedBeforeTheSending`, `aRefusedVideoOrAPieceSentBackStopsAnOrdinaryExaminerEvenWhenAskedAfterwards`, `approvalWaitsForAnAcceptedIdentityVideo`, `theDeputyAndTheChiefExaminerApproveWithoutAReasonButNeverWithoutIdentityAndLicence`.

### K98 - Le tableau du fondateur pour le partagé (26 décembre 2026)

Fondateur : « on refais le calcul sur cette base pour le partagé », avec son tableau. Par formulaire, après 35 km : « Continuer ton rythme (Recommandé) ».

| Distance de route | Une place | Part du chauffeur (85 %) |
|---|---|---|
| moins de 7 km | inchangé (300 à 760 F) | inchangé |
| 7 à 9 km | 800 F | 680 F |
| 10 à 14 km | 900 F | 765 F |
| 15 à 20 km | 998 F | 848 F |
| 21 à 24 km | 1 100 F | 935 F |
| 25 à 29 km | 1 180 F | 1 003 F |
| 30 à 35 km | 1 250 F | 1 062 F |
| 36 à 40 km | 1 320 F | 1 122 F |
| 41 à 45 km | 1 390 F | 1 181 F |
| 46 à 50 km | 1 460 F | 1 241 F |
| 51 à 55 km | 1 530 F | 1 300 F |
| 56 à 60 km | 1 600 F | 1 360 F |

- **Grille.** Les nouveaux devis prennent `launch-v10` (migration V115). « 7 à 9 km » va jusqu'à 9,999 km : il n'y a aucun trou entre deux lignes. 25 km est écrit deux fois dans le tableau : 1 180 F dès 25 km.
- **VIP inchangé**, prix et parts, à chaque distance : les 58 tranches d'avant sont coupées aux bornes du tableau (67 tranches) et `vip_rule_unit_price_xaf` garde la base d'avant.
- **Parts.** 15 % à Ouimoon à toute distance. Au-delà de 7 km, la base de la place est la moitié de son prix, si bien que le plafond de 15 % s'applique toujours. Bonus des parrains inchangés.
- **Déjà donné.** Un devis ou une course garde sa grille et ses parts.
- **Administration.** « Prix du 26 décembre » remet `launch-v10`. Si des prix avaient été choisis depuis l'administration, V115 met `launch-v10` en vente pour tous.
- **À savoir** : sur les longues routes, un seul passager ne couvre pas le carburant du chauffeur (33 km : 1 062 F reçus pour environ 2 200 F de carburant à 840 F le litre et 8 litres aux 100 km, une estimation). Dit au fondateur dans le formulaire.

**Ordre de mise en ligne.** Le serveur et l'administration ensemble (`firstPricesVersion`), puis l'application.

Preuves : `FoundersSharedTableTest` (chaque ligne du tableau, tous les 50 m ; le VIP et les places sous 7 km au franc près comme `launch-v9` ; 85 % au chauffeur ; reste positif après SasPay et les parrains), `PricingMySqlVerificationTest` (la grille lue en base, la fin de V115 jouée sur des prix déjà choisis), `QuoteMySqlVerificationTest`, `FounderControlsMySqlVerificationTest`, `controls_page_test.dart`.

### K99 - Papier de voiture expiré : prévenir sans bloquer (26 décembre 2026)

Fondateur, par formulaire : « Prévenir sans bloquer (Recommandé) », un rappel au chauffeur et à l'équipe. Migration V116 (table `car_paper_reminder`, aucune ligne insérée).

- **A32, règle d'accès.** Dossier approuvé : seuls l'identité et le permis bloquent les nouvelles courses quand ils expirent ou sont refusés. Un papier de la voiture (assurance, visite technique, carte grise, titres du taxi, autorisation du propriétaire) expiré, renouvelé et en cours d'examen, ou renvoyé à corriger, ne bloque plus, même jugé acceptable lors de la validation. Il bloque encore s'il n'a jamais été envoyé ni mis de côté. `documentsToRenew` reste vide quand l'accès est ouvert : les applications déjà installées refusent le contraire. Dans « Mes pièces », le papier est `expired`, `sendable`, et `blocking` vaut `false`.
- **Rappel au chauffeur** : quinze jours avant la fin, le lendemain de la date de fin, puis tous les sept jours jusqu'à l'envoi du nouveau ; de 18 h à 21 h à Douala ; un seul message pour tous les papiers du jour, sur le téléphone sans sonnerie et par e-mail (adresse vérifiée, réglage des rappels, lien de désinscription, 50 personnes par jour, budget commun). Le jour est écrit avant l'envoi : ni redémarrage ni second serveur ne le répète. Le message ne dit jamais que le chauffeur peut continuer à rouler : la loi demande une assurance valable.
- **Un papier refusé ne renouvelle rien.** Pendant l'examen du nouveau papier, le rappel et la ligne de l'équipe attendent ; s'il est refusé, ils reprennent d'après le dernier papier accepté. Envoyer une image quelconque n'éteint donc pas le rappel.
- **Papier falsifié** : comme depuis K58, une correction demandée n'arrête pas le chauffeur. L'examinateur demande son retrait (« Demandes de retrait »), que le fondateur, le suppléant ou le chef examinateur décide.
- **Seulement la voiture déclarée** avec laquelle il roule, et seulement un papier accepté qui porte une date de fin. Sans date donnée par le chauffeur, aucun rappel n'est possible.
- **Équipe** : alerte `CAR_PAPER_EXPIRED` (« Pièces, vidéos et voitures à examiner », jamais urgente), qui se termine à l'envoi du nouveau papier ; une ligne dans « À traiter » ; la liste « Papiers expirés » dans « Candidatures ».

| Route | Corps ou paramètres | Réponse |
|---|---|---|
| `GET /api/v1/admin/expired-car-papers` | Aucun paramètre, aucun corps. ADMISSION et session administrative. | 200, une liste, la plus ancienne expiration en tête, 100 au plus. |

Chaque ligne, exactement : `{"documentId", "applicationId", "category", "firstName", "brand", "model", "color", "year", "code", "document", "validUntil", "own"}`. Ni compte, ni plaque, ni téléphone. `no-store`.

**Ordre de mise en ligne.** Le serveur et l'administration ensemble. L'application ne change pas.

Preuves : `DriverAccessServiceTest.aPaperOfTheCarExpiredOrBeingRenewedNeverBlocksWhileOneNeverSentStillDoes`, `DriverPiecesMySqlVerificationTest` (de la validation à l'expiration, au renouvellement et au refus ; qui lit la liste), `CarPaperRemindersMySqlVerificationTest` (les jours, les heures, un seul envoi, la panne, la désinscription), `StaffNoticesMySqlVerificationTest.anExpiredCarPaperIsToldToTheExaminersUntilANewOneIsSent`, `AccountDeletionMySqlVerificationTest`, et côté administration `expired_papers_test.dart`.

### K100 - Le numéro WhatsApp de chaque personne (26 décembre 2026)

Fondateur : « demande le numero actuel de préférence le numero whatsapp actif pour une eventuel relance ». Migration V117 (`contact_number`, `contact_number_rule`, et la sorte `number` dans `people_lookup`).

- **Qui le donne.** Tout le monde à la création du compte. `required` vaut vrai seulement pour un compte créé depuis la mise en ligne de V117 et sans numéro ; les autres sont invités. Un premier dossier chauffeur sans numéro est refusé à l'envoi (`CONTACT_NUMBER_REQUIRED`) ; celui qui a déjà envoyé un dossier n'est jamais arrêté.
- **Forme gardée** : internationale, `+237` suivi d'un mobile (6 et huit chiffres), ou un numéro étranger de 8 à 15 chiffres. Aucune preuve de possession n'est demandée : le numéro n'ouvre aucun compte et ne reçoit aucun argent. Dix changements par jour.
- **Qui le lit.** ADMISSION et session administrative, un à la fois, chaque lecture au journal (`CONTACT_NUMBER_READ`). Un examinateur : les personnes dont un dossier a été envoyé, 60 personnes par jour. Le suppléant et le chef examinateur : tout le monde sauf l'équipe, même plafond. Le fondateur : tout le monde, sans plafond. Assistance, finances et marketing : jamais.
- **Où.** Chiffré (clé `contact-number`), jamais dans un journal technique, jamais montré à un client ou à un chauffeur. Effacé dès la fermeture du compte.

| Route | Corps ou paramètres | Réponse |
|---|---|---|
| `GET /api/v1/me/contact-number` | Aucun. | `{"number", "whatsapp", "required"}` ; `number` et `whatsapp` nuls sans numéro. |
| `PUT /api/v1/me/contact-number` | Exactement `{"number", "whatsapp": "yes" ou "no"}`. | La même réponse ; 400 numéro invalide, 429 au-delà de dix changements. |
| `GET /api/v1/admin/driver-applications/{applicationId}/contact-number` | Aucun. | `{"number", "whatsapp", "givenAt"}` ; 404 hors de portée, 429 plafond du jour. |
| `GET /api/v1/admin/people/{accountId}/contact-number` | Aucun. | La même réponse. |

### K101 - Les documents classés par lot, ville et nom (26 décembre 2026)

Fondateur : « ranger et classer et daté et nommé par le nom du chauffeur dans un lot chauffeur + nom de sa ville pareil pour les clients », la ville « prise avec le lieu de connexion et ca reste fixe ». Migration V118 (`filing_city`).

- **Lots.** « Chauffeurs » : un dossier a été envoyé. « Clients » : les autres, qui ont filmé leur vidéo d'identité. Chaque personne est dans un seul lot. Un dossier encore en préparation n'est classé nulle part, ni les photos d'un changement de voiture pas encore envoyé.
- **Ville.** La première ville de la liste d'où la personne se connecte après la mise en ligne, donnée par la position de son téléphone et écrite une fois. Le départ d'une course ne compte pas : il peut être celui d'un proche. Un lieu hors des villes connues attend la première vraie ville : « Ville inconnue » d'ici là. Les villes de K53, données pour compter sans nom, ne sont pas reprises.
- **États** : `accepted`, `refused` (refusé ou à corriger), `waiting`, `replaced` (remplacé par la personne avant tout examen). `available` devient faux quand le contenu n'est plus gardé (vidéo, 30 jours après la décision).
- **Droits** : ADMISSION et session administrative ; jamais ses propres documents, sauf le fondateur ; 100 personnes par jour au plus pour les autres (429). Comptes fermés ou supprimés exclus. Chaque ouverture va au journal (`FILED_DOCUMENTS_READ`), avec le lot et la ville, ou la personne, chaque contenu aussi (`PRIVATE_FILE_READ`, routes existantes).
- **Nom du fichier**, donné par l'administration au téléchargement : « Douala - Paul Etoa - Permis recto - 2026-12-26 - validé.jpg ».

| Route | Réponse |
|---|---|
| `GET /api/v1/admin/filed-documents` | `{"folders": [{"lot", "city", "label", "people", "documents"}]}` |
| `GET /api/v1/admin/filed-documents/{lot}/{city}` | `{"people": [{"accountId", "name", "documents", "waiting", "refused", "lastSentAt"}], "more"}`, 500 au plus, par nom. |
| `GET /api/v1/admin/people/{accountId}/filed-documents` | `{"accountId", "name", "lot", "city", "cityLabel", "documents": [{"id", "kind", "code", "label", "state", "sentAt", "decidedAt", "validUntil", "current", "available", "extension"}]}`, le plus récent en tête. |

### K102 - Une course vient d'être commandée (26 décembre 2026)

Fondateur : « met une notification qui signale à tout les chauffeur qu'une course + lieu(ville) a été commandé ». Migration V119 (`driver_order_notice`, colonne `order_alerts`, index des recherches par date).

- **À qui** : chaque chauffeur validé (dossier ouvert ou en service), compte actif, avec un téléphone ou un navigateur inscrit et l'interrupteur allumé (allumé au départ), en ligne ou non.
- **Quoi** : « Une course vient d’être commandée à Douala », ou le nombre et les villes quand il y en a plusieurs. Ni client, ni lieu, ni prix, ni identifiant. Sorte `ride_ordered`, canal sans sonnerie, gardée 10 minutes au plus par le service de notifications.
- **Quand** : une ronde par minute ; dix minutes au moins entre deux messages au même chauffeur. L'heure est écrite avant l'envoi : ni redémarrage ni second serveur ne répète.
- **Anti-abus** : une seule course comptée par client et par demi-heure ; ni une course déjà annulée (celle recommandée dans les 5 minutes compte, pour qui change de destination) ; ni la sienne pour un chauffeur ; ni celles du compte d'examen.
- **À savoir** : la ronde envoie les messages un par un pendant 45 secondes, puis continue à la ronde suivante. Au-delà de quelques milliers de chauffeurs, il faudra envoyer à plusieurs en même temps.

| Route | Corps | Réponse |
|---|---|---|
| `GET /api/v1/driver/order-alert-settings` | Aucun. | `{"orderAlerts": true}` |
| `PUT /api/v1/driver/order-alert-settings` | Exactement `{"orderAlerts": "on" ou "off"}`. | La même réponse. |

**Ordre de mise en ligne (K100 à K102).** Le serveur, l'administration et le site ensemble ; la page de confidentialité part avec le site. L'ancienne application continue de marcher, sauf pour un premier dossier chauffeur : elle ne sait pas demander le numéro.

Preuves : `NumbersAndLotsMySqlVerificationTest`, `OrderedRideNoticesMySqlVerificationTest`, `NumbersAndLotsControllerTest`, `ExaminerWallTest`, `AccountDeletionMySqlVerificationTest`.

### K103 - L'accueil de l'administration commence par les statistiques (26 décembre 2026)

Fondateur : « quand on ouvre la page, la première des choses que l'administrateur doit tomber, c'est les statistiques de la plateforme », avec le nombre de personnes, de clients et de chauffeurs, le solde, les nouveaux inscrits, les personnes parties, les transactions, « sur une année, sur 7 jours, sur un mois ». Aucune migration.

| Route | Paramètre | Réponse |
|---|---|---|
| `GET /api/v1/admin/overview` | Exactement `?period=7d`, `?period=30d` ou `?period=1y`, sinon 400 ; aucun corps. Session administrative. | 200, `no-store`. Ni `STATISTICS` ni `FINANCE` : 403 `ACTION_NOT_ALLOWED`. |

- **Droits, contrôlés à chaque appel.** `people` (personnes et courses) demande `STATISTICS`, `money` demande `FINANCE`. Une partie interdite vaut `null`, et la page ne la montre pas. Le fondateur voit tout ; suppléant, marketing et publicité voient les personnes et les courses sans l'argent ; les finances voient l'argent seul ; les autres gardent leur page de travail.
- **Forme** : `{"period", "from", "to", "beforeFrom", "beforeTo", "openedOn", "people", "money"}`. Que des nombres et des dates : ni nom, ni identifiant, ni lieu.
- **`people`** : `accounts` (comptes qui existent), `drivers` (dossier accepté, en service), `clients` (tous les autres) ; `openedApp` (ont utilisé Ouimoon pendant la période) ; `away` (pas revenus depuis 30 jours, à ce jour) ; `newAccounts`, `closedAccounts` (suppressions demandées et non annulées), `ridesFinished`, `ridesFailed` (annulées par le client ou le chauffeur, client absent), `voyageSeatsBoarded` ; `series`, une barre par jour, ou par mois sur un an ; `baselines`, les remises à zéro qui touchent ces chiffres.
- **`money`** : `ownXaf`, ce qui appartient à Ouimoon (commissions et frais, moins les offres et les bonus), avant les frais que SasPay garde, absents du grand livre ; `keptForPeopleXaf`, l'argent des clients et des chauffeurs ; `expectedAtProviderXaf`, leur somme, attendue chez SasPay d'après le grand livre ; `earnedXaf` sur la période ; `received` et `sent`, le Mobile Money vraiment arrivé et les retraits vraiment partis (nombre et montant) ; `series`.
- **Comparaison** : `before` donne la même durée juste avant, arrêtée à la même heure. Il vaut `null`, jamais zéro, si Ouimoon n'était pas encore ouvert ou si le compteur a été remis à zéro depuis ; la page écrit alors « Pas encore de comparaison ».
- **Charge** : lecture seule, après le contrôle des droits, hors des verrous. Un seul calcul à la fois ; le résultat est gardé 60 secondes en mémoire, les deux parties séparément. Le grand livre est lu deux fois par calcul, d'une traite, quel que soit le nombre de chiffres. Mesuré sur un poste chargé, avec 64 Mo de mémoire pour MySQL : environ 0,3 s pour 30 000 lignes et 2 à 3 s pour 307 000 ; une requête est coupée à 3 s. Vers 200 000 lignes (environ 50 000 courses), ajouter les index `(gate_hash, debit_account, created_at, amount_xaf, journal)` et `(gate_hash, credit_account, created_at, amount_xaf, journal)` : 30 à 80 ms par lecture sur 307 000 lignes.

**La page.** « Accueil » remplace « Aujourd'hui » et ouvre l'administration de toute personne qui a `STATISTICS` ou `FINANCE`. En haut, sans défiler : inscrits, clients, chauffeurs et solde ; puis 7 jours, 1 mois ou 1 an, avec les nouveaux inscrits, l'argent reçu et les courses, leur graphique et leur comparaison. Chaque chiffre a sa définition sous « Que compte chaque chiffre ? » et sa valeur exacte dans le tableau. Dessous, rien n'est retiré : « À traiter », les accès directs et l'activité du jour. Une urgence reste annoncée en haut, à côté du titre, et dans l'onglet « À traiter ».

**Ordre de mise en ligne.** Le serveur et l'administration ensemble : une page sans la nouvelle route dirait que les chiffres n'ont pas pu être lus.

Preuves : `AdminOverviewMySqlVerificationTest` (chaque chiffre, les droits, la mémoire, les périodes, avant l'ouverture), `AdminOverviewPeriodTest` (chaque jour de deux années), `AdminOverviewControllerTest`, et côté administration `overview_test.dart`, `workspace_test.dart`, `admin_layout_test.dart`.

### K104 - Tous les accès du fondateur, et le minimum de retrait (28 décembre 2026)

Fondateur : « je n'ai pas boite d'assistance vérifie que j'ai tout les accès et que je peux donner tout les accès possible d'attribuer de ma boite et mettre le minimum de retrait ».

**Ses accès.** `POST /api/v1/admin/trusted-devices/resumptions` (appareil de confiance) complète désormais les fonctions du super administrateur, comme la connexion avec le code : une fonction ajoutée depuis sa dernière connexion lui arrive à la réouverture de la page. Le journal l'écrit une fois (`ADMIN_SUPER_ADMIN_FUNCTIONS`). Seul un compte qui a déjà `HABILITATIONS` est concerné ; tous les autres gardent exactement ce qui leur a été donné.

**Ceux qu'il donne.** Les routes ne changent pas. L'administration propose aussi `STATISTICS`, `MEDIA`, `PROMOTIONS` et `PROMOTION_APPROVAL`. `TEAM` seul n'ouvre rien : il vient avec un poste. `HABILITATIONS` ne se donne jamais. Une offre demande toujours une seconde personne.

**Le minimum de retrait.**

| Route | Corps | Réponse |
|---|---|---|
| `GET /api/v1/admin/settings/withdrawal-minimum` | Aucun. | `{minimumXaf, lowestXaf, highestXaf: 10000, stepXaf: 100, updatedAt, updatedBy}` ; `lowestXaf` vaut 500, ou plus quand les frais du prestataire ne laisseraient presque rien d'un plus petit retrait (K108) ; les deux derniers valent `null` jusqu'au premier changement, puis la date et le poste, jamais une adresse. |
| `PUT /api/v1/admin/settings/withdrawal-minimum` | `Idempotency-Key`. Exactement `{"minimumXaf": <entier>}`. | La même réponse. 422 `SETTING_OUT_OF_RANGE` hors de 500 à 10 000 F ou hors des centaines ; 409 `IDEMPOTENCY_KEY_REUSED`. |
| `GET /api/v1/wallet/withdrawal-minimum` | Aucun. Session du compte. | `{minimumXaf}`. |

- **Droit** : `HABILITATIONS`, ou `SETTINGS` depuis K106, vérifié avant la valeur. Le changement est inscrit au journal (`PLATFORM_SETTING_CHANGED`, objet `withdrawal_minimum_xaf`).
- **Valeur de départ** : 2 000 F, sans aucune ligne en base. V121 autorise le nouveau réglage et refuse en base toute autre valeur.
- **Effet** : immédiat, pour tous. `POST /api/v1/withdrawals` sous le minimum répond 422 `WITHDRAWAL_TOO_SMALL` et rien ne quitte la poche. Une demande déjà acceptée, renvoyée avec sa clé, garde sa réponse même si le minimum a monté depuis.
- **Suppression du compte** : `withdrawFirstXaf` vaut le réglage, et jamais moins de 2 000 F. En dessous, la personne peut renoncer au petit solde, même si le minimum a baissé : une application qui demande encore 2 000 F ne bloque personne. Un solde abandonné par écrit le reste si le minimum baisse avant l'effacement ; de l'argent arrivé depuis attend toujours.
- **Marge** : pour toute somme possible à partir de 500 F, les frais couvrent le prix de SasPay et laissent au moins 1 % à Ouimoon (`WithdrawalFeeTest`). SasPay ne documente aucun minimum de versement pour le Cameroun : si un petit retrait est refusé, l'argent revient et le fondateur est prévenu.
- **Anciennes applications** : elles gardent leur propre limite de 2 000 F et affichent un message général si le minimum monte. Les paquets Android version 5 sont dans ce cas ; à partir de la version 6, l'application lit le minimum réglé par le fondateur.

**Dans la même version, sans changement de route : un coup d'œil doit suffire.** Fondateur, le même jour : « sur la carte […] met en signe distinct les différents type d'alerte avec des couleur distincte […] que ils sachent la nature du problème en un regard », puis « verifie tout les petits détails comme ca partout sur l'app ».

- **Alertes de la route** : un signe et une couleur par type, les mêmes sur les deux cartes, dans « Signaler ici » et dans l'alerte ouverte. Embouteillage : carré ambre, trois voitures. Accident : éclat rouge, voiture penchée. Contrôle : écusson bleu, étoile. Radar : disque violet, appareil photo. Un petit « ? » veut dire « un seul chauffeur l'a dit ».
- **Clients sur la carte du chauffeur** : bleu, ses clients ; orange, un client qui attend sa réponse ; blanc bordé d'orange, un client hors de son chemin.
- **Sommes** : toujours « 1 600 F », dans une phrase comme seules, en français comme en anglais (`francs`, et `tr` pour toute valeur suivie de « F »).
- **Délai de paiement** : les 3 minutes (`holdExpiresAt`) se comptent à l'écran, pour une course et pour un voyage.
- **Réussi, en attente, refusé** : un signe différent (`OutcomeLine`), dans les paiements, les fins de course, les voyages et les états du chauffeur.
- **Messages** : une conversation pas encore lue le dit ; elle ne paraît plus vide.
- **Administration** : une vidéo d'identité ou l'état d'une voiture ne se décide pas sans avoir regardé. Un « retrait » dit toujours s'il s'agit d'argent ou d'un chauffeur. Sur la carte en direct, chaque type de trajet a son signe.

**Ordre de mise en ligne.** Le serveur, l'administration et le site ensemble.

Preuves : `AdminAccessMySqlVerificationTest` (appareil de confiance, chaque accès un par un), `WithdrawalMinimumMySqlVerificationTest`, `OnePaymentPerServiceMySqlVerificationTest`, `AccountDeletionMySqlVerificationTest`, `WithdrawalFeeTest`, `PaymentControllerTest` ; `withdrawal_minimum_test.dart` (administration), `payments_test.dart`, `server_answers_test.dart`, `road_signs_test.dart`, `small_details_test.dart` et `untranslated_words_test.dart` (application).

### K105 - L'adjoint donne et retire des accès, sans toucher au fondateur (30 décembre 2026)

Fondateur, à propos de son administrateur suppléant : « il peut donner des acces à d'autres et en retirer aussi juste qu'il peut pas me toucher ». Aucune migration.

| Route | Droit | Réponse |
|---|---|---|
| `GET /api/v1/admin/grants/giveable` | Toute session d'administration. | `{"functions": [...]}` : ce que cette session peut donner. Liste vide pour qui ne gère pas les accès : la page n'est alors pas proposée. |

`GET /api/v1/admin/grants`, `POST /api/v1/admin/grants` et `POST /api/v1/admin/grants/{grantId}/revocations` gardent leur forme. Elles s'ouvrent aussi au suppléant.

| Qui | Donne | Retire | Voit |
|---|---|---|---|
| Fondateur (`HABILITATIONS`) | Tout, sauf `HABILITATIONS`. | Tout accès d'une autre personne. | Tout. |
| Suppléant | Les accès qu'il a lui-même, sauf `TEAM`, qui vient avec un poste. | Tout accès d'une autre personne, donné à la main ou venu d'un poste. | Tout, sauf les accès du fondateur. |
| Les autres, responsables compris | Rien : 403 `ACTION_NOT_ALLOWED`. | Rien. | Rien. |

- **Hors d'atteinte du suppléant** : le fondateur (403 `SUPER_ADMIN_ONLY`, pour donner comme pour retirer), un autre suppléant (403 `POST_NOT_ALLOWED`), lui-même (403 `SELF_GRANT_FORBIDDEN`). Un accès qu'il n'a pas : 403 `POST_NOT_ALLOWED`.
- **Qui est le suppléant** : le poste `SUPPLEANT` scellé par le serveur, avec la fonction `TEAM`, relus à chaque demande. Un poste écrit à la main dans la base n'ouvre rien. Le fondateur met fin à ce droit en retirant « Équipe » ou en changeant le poste.
- **Les postes** gardent leurs règles (K42) : le suppléant ne nomme toujours ni un suppléant, ni les Finances, ni l'Audit, ni un examinateur.
- **Journal** : `ADMIN_GRANT` et `ADMIN_REVOKE`, avec la portée `TEAM` pour le suppléant et `HABILITATIONS` pour le fondateur. La page « Accès des agents » dit aussi qui a donné ou retiré chaque accès.
- **Ce que le suppléant a donné reste** quand il change de poste ou s'en va ; le fondateur le voit sur la page et le retire. Un accès ouvert ne sort jamais de la liste, même après des centaines d'autres mouvements.
- **Le fondateur est prévenu** (K61) : le genre `ACCESS_CHANGED`, « Un accès ou un poste a été changé par quelqu'un d'autre que toi », pour lui seul, pendant 7 jours. Une ligne par don, par retrait, par changement de poste (`ADMIN_POST_CHANGED`) et par départ de l'équipe (`ADMIN_TEAM_REMOVAL`), que l'auteur soit le suppléant, un responsable ou les ressources humaines. Pas pour ses propres décisions, ni pour les accès d'une invitation acceptée (déjà annoncés par `TEAM_JOINED`). Ce sujet a son propre réglage dans la cloche, « Accès et postes changés par d'autres » (`access`) : couper les arrivées ne le coupe pas.
- **Motifs réservés** : `TEAM_…`, `POST_…` et `SUPER_ADMIN_ALL` sont écrits par le serveur. Envoyés à la main pour un retrait : 400.
- **Le fondateur comme chauffeur** : son dossier, ses pièces, ses photos, sa vidéo, l'état de sa voiture, ses places de voyage et ses papiers expirés ne sont lus et décidés que par lui. Pour toute autre personne ils n'existent pas (404 `NOT_FOUND`), et personne ne demande ni n'accepte son retrait comme chauffeur. Il décide désormais lui-même de sa vidéo, de l'état de sa voiture et de ses places, comme il le faisait déjà de son dossier et de ses pièces. Une ligne `HABILITATIONS` protège le compte même sans sceau.
- **Ce qui ne change pas** : un signalement ou une place de voyage qui oppose le fondateur chauffeur à un client est réglé par l'assistance, et sa demande sur ses données personnelles par la personne qui en a la charge. Personne ne juge sa propre affaire, lui non plus.

**Ordre de mise en ligne.** Le serveur, puis l'administration.

Preuves : `AdminTeamMySqlVerificationTest` (chaque accès du fondateur un par un, autre suppléant, responsable qui a presque tout, ressources humaines, poste écrit à la main, changement de poste, liste de plus de 200 lignes), `EmailBudgetMySqlVerificationTest`, `AdminGovernanceControllerTest`, `StaffNoticesMySqlVerificationTest` ; pour le fondateur chauffeur : `AdmissionReview`, `DriverPieces`, `DriverWithdrawal`, `IdentityVideo`, `VehicleCondition` et `VoyageSeatsMySqlVerificationTest` ; `governance_test.dart` (administration).

### K106 - Tous les accès se donnent, et l'adjoint les a déjà (30 décembre 2026)

Fondateur, devant le menu de son administrateur suppléant : « il n'a toujours pas tout les acces permet moi de pouvoir donner vraiment tout les acces mais donnes lui les acces deja ». Migration V122 (six valeurs de plus dans `ck_admin_grant_function`, aucun droit donné).

Ce que le fondateur seul ouvrait devient six fonctions, données et retirées une par une comme les autres (`POST /api/v1/admin/grants` et ses révocations).

| Fonction | Nom affiché | Ouvre |
|---|---|---|
| `CONTROLS` | Interrupteurs et prix | `/api/v1/admin/controls`, prix compris |
| `LIVE_RIDES` | Suivi des courses | `GET /api/v1/admin/live-rides` |
| `SETTINGS` | Réglages | délai de litige, minimum de retrait, notifications d'ouverture |
| `MAPS` | Cartes | `/api/v1/admin/maps`, ouverture de la France comprise |
| `FOUNDER_NOTES` | Carnet du fondateur | lecture du carnet privé |
| `DIRECTION` | Décisions réservées | remise du mois, création et arrêt des commerciaux, longueur du dossier chauffeur, recherche d'appareils, compte d'examen |

- **`DIRECTION` s'ajoute** aux pages déjà ouvertes : la remise du mois demande aussi `PROMOTIONS` ou `PROMOTION_APPROVAL`, les commerciaux `PROMOTION_APPROVAL`, la longueur du dossier `ADMISSION`.
- **Le fondateur les garde toujours**, même dans une session ouverte avant la mise à jour : `HABILITATIONS` vaut pour les six.
- **Le poste du suppléant** porte toutes les fonctions sauf `HABILITATIONS`. Les autres postes ne changent pas.
- **Un suppléant déjà nommé** reçoit ce qui manque à son poste à sa prochaine ouverture de l'administration, à la connexion comme avec un appareil de confiance, au nom de celui qui l'a nommé (`POST_SUPPLEANT`). Au journal : `ADMIN_POST_COMPLETED`, portée `TEAM`, sans auteur. Trois limites : le poste doit être scellé par le serveur, la personne doit tenir `TEAM`, et une fonction qu'on lui a retirée depuis sa nomination n'est jamais rendue. Ce que le changement de poste a lui-même terminé ne compte pas ; une ligne rouverte à la main dans la base ne vaut rien et n'est jamais remplacée. Le fondateur rend une fonction lui-même s'il le veut.
- **Le fondateur reste hors d'atteinte** : `HABILITATIONS` ne se donne pas (403 `SUPER_ADMIN_ONLY`) ; la recherche d'appareils ne trouve pas son compte (`{"found": false}`, et `NONE` au journal, que d'autres lisent) ; le compte d'examen répond 404 pour lui et pour l'équipe.
- **Journal** : la portée est `HABILITATIONS` quand le fondateur agit, le nom de la fonction pour toute autre personne. La page dit en mots ce qui a changé, et par qui quand le lecteur voit l'équipe.
- **Le fondateur est prévenu** (K61) : le genre `CONTROL_CHANGED`, « Un réglage ou un prix a été changé par quelqu'un d'autre que toi », pour lui seul, pendant 7 jours, avec son propre réglage dans la cloche (`controls`). Il mène au journal. Une recherche d'appareils n'est pas un changement.
- **Les limites du jour** (40 changements pour les interrupteurs et les prix, 20 pour les cartes, 20 pour la France) se comptent par personne : personne ne peut épuiser la journée du fondateur. Les 3 notifications par jour à tout le monde restent communes.
- **Le carnet** ouvert par quelqu'un d'autre que le fondateur laisse une ligne au journal (`FOUNDER_NOTES_READ`).
- **La remise du mois** (`MONTHLY_OFFER_WAITING`) est aussi annoncée à qui peut la décider.

**Ce qui reste au fondateur seul** : le rôle de super administrateur ; ses accès, son compte et son dossier ; nommer un suppléant, les Finances, l'Audit et les examinateurs ; rouvrir les retraits après une alarme et clore un écart avec SasPay ; trancher un paiement sans la preuve de l'opérateur ; lancer une offre sans second accord ; suspendre un membre de l'équipe ; valider un chauffeur sans pièce d'identité ni permis, ou lire un dossier pas encore envoyé.

**Ordre de mise en ligne.** Le serveur et l'administration ensemble : une administration plus ancienne refuse une fonction qu'elle ne connaît pas.

Preuves : `StaffPostTest`, `AdminTeamMySqlVerificationTest` (suppléant nommé avant, fonction retirée jamais rendue, appareil de confiance, poste écrit à la main), `FounderControls`, `AdminMaps`, `DrivenRides`, `AccountDevices`, `AccountSuspension`, `MonthlyOffers`, `Commercials`, `DriverFileSteps`, `DisputeWindow`, `WithdrawalMinimum`, `ActivityNotificationsAdmin`, `EmailBudget` et `StaffNoticesMySqlVerificationTest`, `AdminFounderNotesControllerTest` ; `governance_test.dart` (administration).

### K107 - VIP à Yango plus 50 F, trois places partagées, VIP pour un groupe de quatre (30 décembre 2026)

Demande du fondateur : « il faut ramener le VIP au prix de yango et il faut baisser le nombre de place de partagé à 3 places et les VIP il faut mettre en petit qu'il peuvent etre un groupe de 4 ». Par formulaire : « yango + 50f », « 700 F au minimum », « Garder les places (Recommandé) ».

| Distance | VIP | Part du chauffeur (85 %) |
|---|---|---|
| jusqu'à 3,6 km | 700 F | 595 F |
| 4,5 km | 900 F | 765 F |
| 7 km | 1 250 F | 1 062 F |
| 10 km | 1 700 F | 1 445 F |
| 30 km | 4 400 F | 3 740 F |

- **Grille.** Les nouveaux devis prennent `launch-v11` (migration V123) : les tranches et les places de `launch-v10`, un nouveau prix VIP dans chaque tranche.
- **Référence Yango.** Tarif Éco lu le 30 décembre 2026 sur ses pages officielles (valable jusqu'au 5 janvier 2027, hors majoration). Yaoundé : 450 F jusqu'à 1,3 km et 4 min, puis 88 F/km et 25 F/min. Douala : 430 F jusqu'à 1,8 km et 5 min, puis 90 F/km et 25 F/min. La moins chère des deux, au début de la tranche, arrondie aux 50 F supérieurs, à 25 km/h jusqu'à 10,3 km puis à 30 km/h, jamais moins que la tranche d'avant. On ajoute 50 F ; 700 F au moins.
- **Écart réel.** Dans une tranche, le prix de Yango monte avec la distance : au-dessus de 700 F, le VIP d'Ouimoon va de 100 F de moins à 100 F de plus que ce calcul, en moyenne 14 F de moins. C'est un calcul, pas un prix relevé dans l'application Yango.
- **Parts.** 15 % à Ouimoon à toute distance, bonus des parrains inchangés (20 F et 10 F). `base_vip_price_xaf` est NULL et `vip_rule_unit_price_xaf` vaut 240, la valeur pour laquelle R03 donne exactement 15 %.
- **Personnes.** `POST /api/v1/quotes` : 3 au plus avec `shared`, 4 au plus avec `vip`, sinon 400 `INVALID_REQUEST`. Les réservations partagées d'une même voiture font 3 places au plus ensemble, même si son dossier en propose 5. Une course de 4 ou 5 places commandée avant se termine normalement. Les voyages entre villes gardent 5 places par réservation.
- **`POST /api/v1/public/quote-previews`.** `sharedXaf` vaut `null` pour 4 personnes : seul le VIP se vend.
- **Application.** À 4 personnes, la ligne « Partagé » dit « 3 places au plus » et ne se choisit pas ; le VIP est choisi. Avec un groupe plus petit, le choix d'avant revient. Sous le VIP, en petit : « groupe de 4 au plus ».
- **Administration.** « Prix du 30 décembre » remet `launch-v11` ; un VIP ne descend jamais sous 700 F.
- **Déjà donné.** Un devis ou une course garde sa grille, son prix et ses parts.

**Ordre de mise en ligne.** Le serveur et l'administration ensemble (`firstPricesVersion`), puis l'application. Une application d'avant reçoit une erreur si elle demande 4 places partagées.

Preuves : `VipNearYangoGridTest` (le prix recalculé depuis les tarifs publiés, les places au franc près comme `launch-v10`, 85 %, reste positif après SasPay et les parrains, pourcentages choisis dans l'administration), `PricingMySqlVerificationTest`, `QuoteMySqlVerificationTest`, `FounderControlsMySqlVerificationTest`, `ReferralBonusMySqlVerificationTest`, `ParallelRequestsMySqlVerificationTest` (six clients à la fois, trois places prises), `city_ride_test.dart`, `price_preview_test.dart`, `controls_page_test.dart`.

### K108 - Les frais du prestataire de paiement : l'alerte, et les retraits recalculés (30 décembre 2026)

Demande du fondateur : « il faut aussi faire une alerte sur les frais saspay ou d'un autre agrégateur de paiement dans le cas où ça change et le mettre dans l'app pour recalculer au cas où ». Par formulaire : « Prévenir, je valide (Recommandé) », « Les retraits seulement (Recommandé) ».

**Rien ne change tout seul.** Le serveur surveille et prévient. Les frais des retraits suivent seulement quand une personne autorisée appuie sur « Appliquer ». Les prix des courses ne bougent jamais ; la page montre ce qui reste à Ouimoon par course, et le dit en rouge quand une course perd de l'argent.

- **Les tarifs comptés.** Table `provider_rates` (migration V124), par prestataire ; la dernière ligne au sceau intact compte (`money_seal`, genre `PROVIDER_RATES`). Une ligne écrite ou modifiée à la main dans la base ne vaut rien. Sans ligne, ce sont ceux du 30 décembre 2026. Écriture : `3000+100>2000 3000+100>2000 2700+100 2700+100`, soit paiement MTN, paiement Orange, retrait MTN, retrait Orange ; millièmes de pour cent, francs fixes, et somme au-dessus de laquelle ils s'ajoutent.
- **Deux surveillances**, une fois par heure (un quart d'heure après un échec) :
  - la liste de prix du prestataire (`GET pricing/my-rates/` chez SasPay). Une nouvelle liste est lue deux fois avant d'être annoncée. Une liste illisible, incomplète ou dans une autre monnaie n'est jamais prise pour un changement ;
  - les frais réellement pris (`client_fee` de la liste des opérations), comparés à ceux attendus, à 2 F près, sur les opérations d'Ouimoon de moins de deux heures. C'est ce qui protège avec un prestataire qui ne publie pas ses prix. Quand la liste a plusieurs paliers pour une même somme, le plus cher est compté : un montant pris en dessous n'est pas une alerte. Avec un seul prix par somme, une baisse en est une aussi.
- **Le silence se dit aussi.** Une liste ou des opérations qui ne se lisent pas, ou des opérations qui n'ont plus leurs frais (une seule n'est pas un silence ; des retraits muets se disent même si les paiements parlent encore) : la page dit depuis quand, et un e-mail part au fondateur après 24 h, puis chaque semaine tant que ça dure. Pour les frais des opérations, il faut en avoir vu sans leurs frais à 24 h d'écart ; le silence finit quand les mêmes opérations disent de nouveau leurs frais, ou après sept jours sans autre opération muette. Un redémarrage n'y change rien. Un prestataire qui ne publie ni ses prix ni ce qu'il prend (`compared: false`) ne peut donner aucune alerte : la page le dit en toutes lettres.
- **L'alerte.** Une question à la fois. Elle part par e-mail au fondateur, une fois, avec l'ancien tarif, le nouveau et ce qu'il perd ou gagne sur une somme d'exemple (les deux, si de petites sommes ou un opérateur gagnent pendant que les autres perdent ; les pertes d'abord) ; elle s'affiche dans la cloche et sur les téléphones de ceux qui ont l'accès `CONTROLS` (genre `PROVIDER_RATES`, réglage `fees`), à l'accueil, et en haut d'« Interrupteurs ». L'alerte sur la liste se ferme seule si le prestataire revient en arrière. Celle d'une opération attend une réponse ; une perte plus de deux fois plus grande, sur n'importe quelle opération, la remplace et prévient de nouveau. Entre plusieurs écarts, celui qui coûte le plus est annoncé. Sur le téléphone, le texte s'arrête à 240 signes, en fin de phrase : ce qu'il perd ou gagne vient d'abord.
- **`GET /api/v1/admin/controls/provider-rates`** : `{providerName, listed, compared, readAt, listSilentSince, feesSilentSince, version, appliedAt, inForce, notice, rides, changesLeft}`. `inForce` et `notice.rates` portent les tarifs et, déjà calculés, les prix des retraits qui en découlent ; `usable: false` quand l'application ne peut pas les appliquer maintenant ; `leastXaf` est alors le minimum de retrait à régler d'abord, ou `null` s'ils sont hors de toutes les bornes.
- **`POST …/preview`**, corps `{rates}` : ce que donneraient d'autres tarifs, sans rien garder.
- **`PUT …`**, corps `{from, rates}`, avec `Idempotency-Key` : les applique dès le prochain retrait. `from` est la version regardée (les tarifs comptés, et l'alerte ouverte s'il y en a une) ; 409 `PRICES_CHANGED` si d'autres tarifs ont été appliqués ou si une autre alerte est arrivée entre-temps.
- **`PUT …/kept`**, corps `{notice}` : garde les frais actuels. La même différence n'est plus redemandée tant que le prestataire ne bouge pas de nouveau. Pour un écart relevé sur une opération, « la même » veut dire le même sens, le même opérateur, et un écart qui n'est pas plus grand en francs (sur une somme plus grande, jusqu'au double) : tout le reste est redemandé.
- **Des tarifs écrits à la main** répondent aussi à la liste déjà connue : elle n'est pas réannoncée tant qu'elle ne change pas. Une liste lue une seule fois n'a pas encore été montrée : elle ne compte pas comme connue, sauf si elle dit ce qui était déjà compté.
- **Droit** : `CONTROLS` (donc `HABILITATIONS`), vérifié avant la valeur. 40 changements par jour et par personne avec les autres interrupteurs. Journal : `PROVIDER_RATES_APPLIED` ou `PROVIDER_RATES_KEPT`, objet `provider_rates`.
- **Limites** (422 `SETTING_OUT_OF_RANGE`) : 15 % au plus, 1 000 F fixes au plus, et le plus petit retrait permis doit encore laisser 100 F à la personne. Une somme fixe plus haute demande donc de relever d'abord le minimum de retrait (« Réglages »), qui ne peut plus redescendre sous ce que les frais du moment laissent possible.
- **La règle des frais** est inchangée : sur les gains, le prix de versement plus 1 % ; sur le crédit, le prix de versement, l'encaissement déjà payé par le réseau le plus cher, et 1 %. Arrondie au dixième de pour cent et aux 10 F supérieurs.
- **Les remises du mois** (K88) comptent elles aussi avec les tarifs appliqués : elles ne rendent jamais plus que ce qu'Ouimoon gagne vraiment.
- **Déjà demandé.** Un retrait garde ses frais. L'application envoie les frais qu'elle a affichés : personne ne paie plus que ce qu'il a lu. Une application installée avant K108 n'envoie rien : le serveur suppose qu'elle a montré les frais du 30 décembre 2026, et refuse le retrait (409 `WITHDRAWAL_FEE_CHANGED`) s'ils ont augmenté depuis. Avant K107 (paquets Android jusqu'à la version 6), elle montrait des frais plus bas (2,5 % + 100 F par MTN) : ces versions sont à fermer dans « Interrupteurs » (version obligatoire).

**Ordre de mise en ligne.** Le serveur d'abord (ou en même temps), puis l'administration et l'application. Une application plus ancienne continue de retirer aux frais du 30 décembre 2026. Avant d'appliquer une hausse, publier une version Android qui contient K108 et la rendre obligatoire (« Interrupteurs »), sinon les retraits des anciennes versions sont refusés.

Limites connues : la lecture chez SasPay n'a été vérifiée que sur sa documentation et sur les réponses déjà vues d'un autre compte ; la première vraie lecture se fait en ligne. Le compte de la base utilisé par l'application pourrait effacer la dernière ligne de `provider_rates` (la lecture protégée demande plus que « ajouter seulement ») : on retomberait sur des tarifs plus anciens mais authentiques, jamais sur des tarifs inventés. Les frais d'un dépôt ne se voient pas dans l'application, qui n'en prend pas.

Preuves : `ProviderRatesTest` (4 000 tarifs tirés au hasard : un retrait laisse toujours au moins 1 %), `SasPayProviderTest`, `ProviderRatesMySqlVerificationTest` (deux lectures espacées, une seule alerte, silence, droits, bornes, minimum à relever, ligne écrite à la main, deux réponses en même temps), `OnePaymentPerServiceMySqlVerificationTest`, `PaymentControllerTest`, `StaffNoticesMySqlVerificationTest` ; `controls_page_test.dart` (administration) ; `payments_test.dart`, `server_answers_test.dart`, `driver_guide_test.dart` (application).

### K109 - Le code du parrain : au début, à la première course, puis un onglet (30 décembre 2026)

Demande du fondateur : à l'inscription, demander comment la personne a connu Ouimoon, puis « voulez-vous mettre le code promo de parrainage de la personne ? » ; « s'il a refusé de le faire, on ne lui pose pas la question » ; remis à plus tard, « la question est reposée au moment de prendre sa première course » ; sinon « il y a un onglet dédié », et « une fois qu'il a rempli ce code de parrainage-là, l'onglet se ferme définitivement ». Par formulaire, sur la limite : « Dès la première course même, c'est mieux », avec la consigne de le dire dans les publicités.

- **La limite ne change pas** (R12) : aucun parrain une fois un service payé commencé ou terminé, client comme chauffeur. Un seul parrain, jamais changé.
- **`GET /api/v1/me/referral-invitation`** (titulaire, `no-store`) : `{open, ask}`. `open` : un code serait encore accepté par A34. `ask` : `open`, et la personne n'a jamais répondu.
- **`POST /api/v1/me/referral-invitation`**, corps `{answer}` parmi `NONE` (« Je n'ai pas de code ») et `LATER` (« Plus tard », dit à la première course). La première réponse reste. Les deux arrêtent la question ; l'onglet, lui, suit `open`. « Plus tard » à l'inscription n'est pas envoyé : la question revient d'elle-même à la première course.
- **Dans l'application** : la question d'ouverture (K92) en deux temps, la raison puis le code ; une fenêtre avant « Commander », « Réserver » (voyage), « Passer en ligne » et « Publier un voyage » (chauffeur), pour la première fois seulement ; « Code de mon parrain » dans Compte. Sans réponse du serveur en trois secondes, la course part. Fermer la fenêtre ne commande rien. L'étape du code est sautée à l'ouverture dès que `ask` est faux ou que ce téléphone a déjà une réponse. Une réponse que le serveur n'a pas reçue lui est redite à la course suivante. « Plus tard » et « Je n'ai pas de code » ont chacun leur dessin et disent ce qu'ils font.
- **Les mots** : un voyage payé ferme aussi le code (R12) ; les textes disent donc « avant ta première course ou ton premier voyage ».
- **Partage** : le message WhatsApp du parrain dit de mettre le code avant la première course.

**Données.** `V125` : `sponsor_question` (une réponse par compte), effacée à la fermeture du compte.

**Ordre de mise en ligne.** Le serveur d'abord. Une application plus ancienne garde l'ancienne question en une page ; la nouvelle application avec un ancien serveur ne pose rien à la première course et ne montre pas l'onglet.

Preuves : `ReferralMySqlVerificationTest.theSponsorIsAskedForUntilAnAnswerAndTheTabStaysOpenUntilACode`, `ReferralBonusMySqlVerificationTest.noReferrerIsAttachedDuringAPaidServiceNotYetOver`, `ReferralControllerTest`, `ExaminerWallTest`, `AccountDeletionMySqlVerificationTest`, `sponsor_code_test.dart`, `welcome_question_test.dart`, `referral_page_test.dart`, `city_ride_test.dart`, `voyages_page_test.dart`, `driver_ride_test.dart`.

### K110 - Objet oublié : se joindre encore 30 minutes après la course (30 décembre 2026)

Fondateur, 30 décembre 2026 : « si un client se rend compte qu'il a oublié un truc, il peut contacter le chauffeur depuis le chat ou bien faire sonner le téléphone du chauffeur. Sans forcément l'appeler. » Durée choisie par lui : 30 minutes, pour les deux. Ensuite plus aucun contact direct : la demande passe par l'assistance, « recherche gratuite, sans garantie », le transport du retour à la charge du client.

- **Le chat** (K31) reste ouvert au client et au chauffeur jusqu'à 30 minutes après la fin d'une course faite (`finished`), avec les mêmes règles : aucun numéro, 60 textes et 6 photos par personne pour toute la course. Une course annulée, expirée ou sans client ferme le chat tout de suite, comme avant. Un danger signalé sur la course (« Urgence », ou le motif `safety`) ferme aussi le contact d'après course, pour les deux : l'assistance seule répond.
- **`POST /api/v1/rides/{rideId}/rings`**, sans corps, `Idempotency-Key` obligatoire, 201 : le téléphone du chauffeur sonne. Le client seulement (403 pour le chauffeur, 404 pour toute autre personne). 3 sonneries par course, à 2 minutes d'écart : au-delà, 429 `TOO_MANY_ATTEMPTS`. Avant la fin de la course, ou après 30 minutes, 409 `NOT_EDITABLE`. La même clé ne sonne qu'une fois. Réponse `{at, left, next, phoneReady, idempotentReplay}` : `next` est l'heure à partir de laquelle il peut recommencer, `null` s'il ne le peut plus ; `phoneReady` vaut `false` quand aucun téléphone ni navigateur du chauffeur n'accepte les notifications. L'application le dit au client au lieu de le laisser attendre.
- **`GET /api/v1/me/after-rides`** : les courses de la personne finies depuis moins de 30 minutes, la dernière d'abord (10 au plus) : `{reservationId, viewerRole, otherFirstName, endedAt, openUntil, waitingMessages, ringsLeft, nextRingAt, lastRingAt}`. `otherFirstName` est le prénom déjà montré pendant la course. `waitingMessages` compte ce que l'autre a écrit depuis la fin, ou depuis le dernier message de cette personne : qui a répondu n'est plus rappelé. `ringsLeft` et `nextRingAt` sont ceux du client (0 et `null` pour le chauffeur) ; `lastRingAt` est `null` tant que personne n'a sonné, et pour le chauffeur dès qu'il a répondu. Une liste vide veut dire que le contact est fermé : c'est le serveur qui le dit, jamais l'horloge du téléphone.
- **Les notifications.** `client_ring` (« Ton client a oublié quelque chose ») sonne comme une course, sur le canal Android `ouimoon_course` et sur le site. `ride_message` (« Message de ton client », « Message de ton chauffeur ») est silencieuse, une par minute et par personne au plus, comptée depuis la dernière envoyée ; pendant la course il n'y en a pas, les écrans sont ouverts. Aucune ne porte le texte du message, un nom ou un lieu.
- **Garde.** Table `ride_ring` (migration V126) : la course et l'heure, effacées après 90 jours comme les messages. Aucune donnée d'argent.
- **Dans l'application.** « Objet oublié ? » à la fin de la course, en haut d'Activité et dans le détail d'une course ; « Objet trouvé ? » aux mêmes endroits pour le chauffeur. Un appel se voit au-dessus des onglets, sur tous les écrans, et dans la barre de conduite. Application ouverte, l'appel sonne dans l'application, après la course proposée s'il y en a une ; derrière ou fermée, c'est la notification du téléphone. La voix et l'écran verrouillé disent « Ton client », jamais le surnom tapé par la personne. Une lecture qui échoue après la fin de la course recommence seule. Après 30 minutes, le même bouton ouvre la demande à l'assistance (motif `lost_item`, qui existe depuis E1). Les voyages entre villes n'ont pas de chat : le bouton y ouvre tout de suite la demande à l'assistance.

**Ordre de mise en ligne.** Le serveur d'abord. Une application plus ancienne ne montre pas les boutons, mais le téléphone de son chauffeur sonne déjà : c'est le serveur qui choisit la sonnerie. Une application plus récente qu'un serveur sans K110 ne montre rien non plus (404 lu comme une liste vide).

Preuves : `AfterRideContactMySqlVerificationTest` (durée, droits, limites, même clé, deux demandes en même temps, téléphone sans notification, effacement), `RideChatControllerTest`, `DriverAlertsTest`, et dans l'application `after_ride_test.dart`. Non vérifié : la sonnerie sur un vrai téléphone verrouillé.

### K111 - Les « Non » d'un client, montrés à l'assistance (31 décembre 2026)

Fondateur, 30 décembre 2026 (« Montrer le compte ») : le chauffeur n'est payé que si les deux confirment l'arrivée. Un client qui répond toujours « Non » doit donc se voir. Aucun client n'est bloqué automatiquement.

- **`GET /api/v1/admin/incidents/{incidentId}/arrival-answers`**, fonction ASSISTANCE, avec les règles de `/context` (K82) : 404 pour un signalement dont l'agent est l'une des deux personnes, ou clos par une décision définitive. Réponse `{incidentId, days, denied, dismissed}` : sur `days` (30) jours, combien de fois le client de ce signalement a répondu « Non » à « Es-tu bien arrivé ? », et combien de ces signalements ont fini sans suite (`no_action`, la dernière décision compte). Les deux valent `null` quand le compte est hors de portée de l'agent (fermé, ou de l'équipe). Chaque lecture est écrite au journal (`ARRIVAL_ANSWERS`).
- **Dans l'administration.** « Comptes et trajet » montre ce nombre pour une course en ville, jamais devant une urgence ni pour un voyage, avec la phrase « Ce nombre aide à décider, il ne prouve rien ». Une route à part : une page déjà ouverte garde le contexte qu'elle connaît, et un serveur sans K111 n'empêche pas de lire le signalement.

Preuves : `IncidentContextMySqlVerificationTest.theAgentSeesHowOftenThisClientSaidNo`, `AdminIncidentContextControllerTest`, `incident_context_test.dart`.

### K112 - L'appel vocal gratuit entre le client et son chauffeur (31 décembre 2026)

Fondateur, 30 décembre 2026 : « est-ce qu'on peut mettre l'appel dans le chat […] sans avoir à payer quoi que ce soit? », « Elle pourra aussi appeler le chauffeur pour lui donner sa position exacte. » Accord du 31 décembre : « Oui, construis-le », sur la démo d'abord.

- **Qui, quand.** Le client d'une course en ville et son chauffeur, dans les deux sens, dès que la course est payée et jusqu'à 30 minutes après (`confirmed`, `driver_arrived`, `boarded`, puis `finished`). Avant le paiement, non : une voix ne se relit pas, et deux personnes qui n'ont pas encore payé s'arrangeraient hors d'Ouimoon. Un danger signalé sur la course (ou la course annulée) coupe l'appel en cours en trois secondes au plus ; dans l'application, « Urgence » raccroche tout de suite. Ensuite, la personne qui a signalé reçoit 409 `CALL_CLOSED`. L'autre, tant que la course dure, ne doit pas l'apprendre : son appel sonne dans le vide 45 secondes puis finit « sans réponse », sans rien faire sonner ni afficher en face, ni dans les messages de la personne qui a signalé ; si le danger est signalé pendant que ça sonne, le téléphone appelé se tait tout de suite et la sonnerie de l'autre va jusqu'au bout ; un appel engagé qui est coupé se termine pour elle comme un appel raccroché. L'assistance lit alors `unheard` au lieu de `missed`. Un voyage entre villes n'en a pas.
- **Limites** : 6 appels par personne et par course, 1 minute d'attente après un appel sans réponse (aucune, une fois de suite au plus, quand c'est le réseau de l'appelant qui a coupé pendant la sonnerie), 45 secondes de sonnerie, 5 minutes par appel, un seul appel à la fois par personne.
- **`POST /api/v1/rides/{rideId}/calls`**, sans corps, `Idempotency-Key` obligatoire, 201 : l'autre téléphone sonne. **`GET`** au même endroit : les appels finis de cette course, `{at, by, outcome, seconds}` ; `outcome` parmi `missed`, `declined`, `cancelled`, `hung_up`, `time_over`, `lost`.
- **`GET /api/v1/me/call`** : `{ready, call}` ; `ready` vaut `false` quand ce serveur n'a pas de relais, et l'application ne montre alors aucun bouton. **`GET /api/v1/calls/{callId}`** : l'appel, et la preuve que ce téléphone est toujours là (25 secondes sans demande : l'appel finit ; lire `/me/call` n'y compte pas).
- **`POST /api/v1/calls/{callId}/answers`** : décrocher. Le premier téléphone qui répond garde l'appel. **`…/descriptions`**, corps `{description}` (12 000 caractères au plus) : ce que chaque téléphone dit à l'autre pour se joindre ; le serveur ne garde que la voix, l'empreinte du chiffrement et l'adresse du relais, et retire toute adresse d'un téléphone. **`…/ends`** : refuser, annuler ou raccrocher.
- **L'appel** : `{callId, reservationId, mine, otherRole, otherFirstName, state, reason, until, description, relay}`. `state` : `ringing`, `joining`, `talking`, `over`. `relay` (adresses, nom, mot de passe à durée courte) n'est donné qu'à celui qui appelle et à celui qui décroche, dans cette réponse seulement. Un redémarrage du serveur finit les appels en cours (`lost`) ; leur durée est alors perdue (0).
- **Refus** : 404 pour toute autre personne ; 409 `CALL_CLOSED`, `CALL_BUSY`, `CALLS_USED_UP` ; 429 `CALL_TOO_SOON` ; 503 `CALLS_OFF`.
- **Notifications** : `ride_call` sonne pendant 45 secondes. Sur le site, le navigateur répète la sonnerie, sauf sur iPhone, où elle ne se joue qu'une fois. Sur Android, application ouverte derrière une autre, elle sonne sans s'arrêter ; application fermée, Android ne joue le son qu'une fois, le serveur renvoie donc la notification toutes les 12 secondes tant que l'appel sonne (canal `ouimoon_course`) ; `missed_call` la remplace, en silence. Aucun nom, aucun lieu. L'état est aussi annoncé par la partie `calls` des changements d'écran.
- **La voix** passe toujours par le relais du serveur (coturn, port 3478), chiffrée d'un téléphone à l'autre (DTLS-SRTP) : aucun des deux ne voit l'adresse de l'autre, et rien n'est enregistré. Environ 20 kbit/s dans chaque sens. Le relais n'accepte que les accès signés par ce serveur, ne parle à aucune autre adresse que la sienne, et ne tient aucun journal.
- **Réglages du serveur** : `WAKA_CALL_RELAY_URLS`, `WAKA_CALL_RELAY_ADDRESS`, `WAKA_CALL_RELAY_SECRET`. Les trois absents : pas d'appel. Un réglage incomplet : le serveur refuse de démarrer. L'en-tête `Permissions-Policy` du site doit laisser le micro à lui-même (`microphone=(self)`).
- **Garde.** Table `ride_call` (`V127`) : qui a appelé, l'heure, la durée, la fin ; effacée après 90 jours comme les messages. Jamais la voix, jamais ce que les téléphones se disent pour se joindre, jamais une adresse.
- **`GET /api/v1/admin/incidents/{incidentId}/ride-calls`**, fonction ASSISTANCE, avec les règles de `/ride-messages` : les appels de la course signalée, sous la même forme. Chaque lecture est au journal (`RIDE_CALLS_READ`, `READ` ou `DENIED`). « Messages et appels de la course » les montre à leur heure, parmi les messages ; si cette route ne répond pas, les messages se lisent quand même et l'écran le dit.
- **Android** : l'autorisation du micro revient (elle avait été retirée avec la vidéo d'identité). Elle est demandée au premier appel.

**Ordre de mise en ligne.** Le relais, puis le serveur, puis le site et l'administration. Une application plus ancienne ne montre aucun bouton ; appelée, elle reçoit la notification mais ne peut pas décrocher, et l'appel finit « sans réponse ».

Preuves : `CallRelayTest`, `RideCallMySqlVerificationTest` (droits, limites, danger, deux téléphones, silence, effacement), `RideCallControllerTest`, `DriverAlertsTest`, `AdminRideChatControllerTest`, `AdmissionReviewMySqlVerificationTest` (lecture par l'assistance, journal), `push_sw.test.mjs` ; `voice_call_test.dart` (application), `assistance_test.dart` (administration).

### K113 - Contact fermé pour de bon 30 minutes après la course (31 décembre 2026)

Fondateur : « les deux parties ne peuvent plus se contacter […] 30 minutes après la course », « Faut pas garder les contacts des gens ou bien garder les pseudos des gens », « elle peut juste contacter le service client qui va contacter le chauffeur », sans frais (« elle ne paye même pas les frais »), « il n'y ait pas de garantie », « elle va devoir payer le transport ». Les appels, les messages et les sonneries s'arrêtaient déjà à 30 minutes (K110, K112). Ce contrat retire ce qui restait.

- **Les noms.** `GET /api/v1/driver/past-rides` (K84) ne donne `clientFirstName` que pour une course faite (`finished`) finie depuis moins de 30 minutes ; ensuite `null`, comme pour une course annulée ou sans client. Le client, lui, ne voyait déjà plus son chauffeur une fois la course finie.
- **Les messages et les appels passés.** `GET /api/v1/rides/{id}/messages` et `GET /api/v1/rides/{id}/calls` répondent une liste vide aux deux personnes 30 minutes après la fin de la course, quelle que soit cette fin ; la photo d'un message répond 404. L'assistance lit toujours tout pendant 90 jours, par un signalement seulement. Un appel commencé avant l'heure va jusqu'à son terme (5 minutes au plus).
- **Un danger signalé.** La personne qui l'a signalé est fermée tout de suite : plus d'envoi, plus de liste, plus rien à lire. L'autre garde exactement les mêmes 30 minutes, avec la même heure affichée, sinon elle devinerait le signalement : ce qu'elle envoie est gardé pour l'assistance, sa sonnerie et son appel partent, mais rien n'arrive et aucune notification n'est envoyée.
- **Le suivi d'un signalement.** Chacun écrit à l'assistance seule. Les mots de l'autre sont remplacés par `[texte réservé à l’assistance]` : on sait qu'il a écrit et quand, jamais quoi. Les deux lisent ce que l'équipe écrit, et la phrase que Ouimoon rédige lui-même quand le client répond qu'il n'est pas arrivé (reconnue à son empreinte, qu'aucun texte tapé ne peut imiter). L'assistance lit tout et transmet ce qui est utile.
- **Un objet oublié ou trouvé.** Dès l'envoi d'un signalement `lost_item`, l'autre personne reçoit une notification (`report_answer`), une seule fois, sans le détail de l'objet. Aucun autre signalement ne prévient l'autre personne à son envoi.
- **Quatre signalements par personne et par trajet** (migration `V128`, colonne calculée) : `payment`, un danger (`safety`), un objet oublié ou trouvé (`lost_item`), et tout autre problème. L'un ne prend plus la place de l'autre : un danger signalé après un objet oublié arrive bien à l'assistance. L'alerte d'urgence garde la sienne.
- **Un danger, puis un objet.** À la personne qui a signalé un danger, rien de l'autre n'arrive plus sur un objet : ni le signalement `lost_item` dans son suivi, ni notification, ni réponse de l'équipe à ce sujet. L'assistance le sait : `unseenByOther: true` sur ce signalement, champ absent sinon. L'auteur du signalement n'en sait rien.
- **Écrire après une réponse.** Sur tout signalement autre qu'un paiement, une réponse écrite après une décision rouvre le signalement (`decided` devient `open`) et l'équipe est de nouveau prévenue. Une suite à un danger déjà traité est un travail ordinaire, plus une alarme ; « Urgence » touchée de nouveau sonne comme la première fois, même si le signalement était déjà rouvert par une réponse.
- **Les compteurs.** `messagesFromOther` vaut 0 une fois le contact fermé, et tout de suite après la course pour la personne qui a signalé un danger ; ses appels passés disparaissent aussi.
- **Les lieux.** `GET /api/v1/rides/{id}` lu par le chauffeur donne le départ et l'arrivée arrondis à deux décimales (un kilomètre environ) et sans tracé 30 minutes après la course, et tout de suite si elle a été annulée ou si personne n'est monté. Le client garde ses propres lieux.
- **Dans l'application.** La page des messages se vide, sans nom, et propose « Demander à l'assistance », même si elle a été ouverte pendant la course puis reprise bien plus tard. Sans réseau, le nom disparaît à l'heure annoncée, et une page ouverte pendant la course se vide après 30 minutes sans aucune réponse du serveur. « Activité » met un signe sur la course où l'on attend une réponse (« Objet oublié : réponds à l'assistance », « L'assistance t'a répondu » jusqu'à ce qu'elle soit lue, deux jours au plus) ; une course sortie de la liste garde sa ligne en haut, avec son suivi. « Aide » explique les 30 minutes, puis l'assistance.

**Ordre de mise en ligne.** Le serveur et le site ensemble ; une application plus ancienne lit une liste vide et un prénom absent sans rien changer. L'administration avec le serveur : une plus ancienne refuse le champ `unseenByOther`. Migration `V128`, sans écriture de données ; un serveur plus ancien l'ignore, mais refuserait alors un second signalement de danger ou d'objet de la même personne sur la même course (retour en arrière seulement).

Preuves : `ContactFilterTest`, `AfterRideContactMySqlVerificationTest`, `RideCallMySqlVerificationTest`, `DrivenRidesMySqlVerificationTest`, `AssistanceMySqlVerificationTest`, `IncidentRefundMySqlVerificationTest`, `StaffNoticesMySqlVerificationTest`, dans l'application `after_ride_test.dart`, `incidents_test.dart` et `fonctions_utiles_test.dart`, dans l'administration `assistance_test.dart`.

### K114 - Les messages de l'équipe dans l'administration (31 décembre 2026)

Fondateur, 31 décembre 2026 : « fais un chat dans la partie de ouimoon me permettant d'ecrire au groupe ou d'envoyer des images et d'ecrire aussi à chacun individuellement ». Ses choix : son équipe seulement ; dans le groupe, tout le monde écrit et envoie des images ; en privé, lui et le suppléant, et « pour les autres chaque chef a son groupe d'equipe à qui il peut ecrire aussi ».

- **Les conversations**, recalculées à chaque appel d'après les postes scellés, jamais demandées par le navigateur : `team` (toutes les personnes qui ont un poste), `service` (un service qui a un responsable et une autre personne : ses membres, le fondateur et le suppléant), `direct` (le fondateur avec chacun, le suppléant avec chacun). Une conversation qui n'est pas à soi, ou qui ne l'est plus, répond 404 comme si elle n'existait pas. Le fondateur ne voit pas les conversations privées du suppléant.
- **`GET /api/v1/admin/team-chat`** : `{conversations, removesAny}` ; chaque conversation : `{id, kind, title, post, people, unread, last}`, `people` : `{name, post, you}`, `last` : `{kind, text, by, mine, at}`. Le nom est le premier mot du nom du compte Ouimoon, jamais le surnom choisi pour les courses ni l'adresse e-mail ; sans nom, le poste seul. Deux personnes qui se ressembleraient (même nom, même poste) sont numérotées. **`GET …/unread`** : `{count}`, pour la bulle à côté de la cloche.
- **`GET …/{conversationId}/messages`** : les 50 derniers, `{stamp, messages, more}`, `stamp` : le dernier message et le dernier retrait ; `?before=<seq>` pour les plus anciens, `?known=<stamp>` répond 204 quand rien n'a changé. Un message : `{id, seq, by, post, mine, kind, text, width, height, at, removedBy, removable, idempotentReplay}`, `kind` parmi `text`, `photo`, `removed`.
- **`POST …/{conversationId}/messages`**, corps `{text}`, `Idempotency-Key` obligatoire, 201. 2 000 caractères et 60 lignes au plus ; les caractères de commande et ceux qui retournent le sens de lecture sont refusés. Le texte s'affiche tel quel, une adresse n'est jamais un lien.
- **`POST …/{conversationId}/pictures`**, l'image seule (JPEG ou PNG, 10 Mo au plus), `Idempotency-Key` obligatoire, 201. Le serveur redessine l'image : ni position GPS, ni autre donnée cachée ne reste. **`GET …/{conversationId}/messages/{messageId}/picture`** la rend, sans mise en cache.
- **`POST …/{conversationId}/messages/{messageId}/removals`**, sans corps : chacun ses messages, le fondateur ceux de tout le monde (journal, `TEAM_MESSAGE_REMOVED`). Le texte et l'image sont effacés, il reste « Message retiré ».
- **`POST …/{conversationId}/reads`**, corps `{upTo}`, 204 : lu jusqu'à ce message.
- **Limites par personne** : 20 envois par minute, 1 000 textes et 60 images par jour ; au-delà, 429 `TOO_MANY_REQUESTS`. La même clé ne fait qu'un message.
- **Notifications** (K61) : le genre `MESSAGES`, « Messages de l'équipe », pour chaque membre, réglable dans la cloche, jamais une ligne de la cloche. Silencieuse, de 7 h à 21 h à Douala, une par minute au plus, seulement si rien n'a été lu : elle ne dit ni qui écrit, ni quoi. Elle ouvre « Messages ».
- **Garde.** Migration `V129` : `team_message` (texte chiffré, image chiffrée dans `fichiers-prives/messages-equipe`), effacés après 365 jours ; `team_message_reader` et `team_message_told`, jusqu'où chacun a lu et a été prévenu, effacés avec le compte.
- **Dans l'administration.** « Messages » dans le menu de chaque membre, jamais en première page. Un message qui n'est pas parti reste à l'écran avec « Réessayer » ; un texte commencé est gardé tant que la page est ouverte, même si la session se ferme et se rouvre, jusqu'à « Se déconnecter ». Sans réponse, le même envoi repart seul deux fois avec la même clé. L'écran demande les nouveautés toutes les 5 secondes, seulement devant quelqu'un qui s'en sert.

**Ordre de mise en ligne.** Le serveur, puis l'administration. Une administration plus ancienne ne montre rien de plus ; le genre `MESSAGES` y paraît dans les réglages de la cloche.

Preuves : `TeamChatMySqlVerificationTest` (qui écrit à qui, droit retiré, poste non scellé, conversation d'un autre, clés, limites, textes hostiles, images, retrait, téléphones, nuit, effacement), `TeamChatControllerTest`, `StaffNoticesMySqlVerificationTest` ; `team_chat_test.dart`. Non vérifié : la notification sur un vrai téléphone.

### K116 - Le retour payé d'un objet oublié (31 décembre 2026)

Fondateur, 31 décembre 2026 : « si le délai des 30 minutes est passé, ils peuvent contacter le service client. Le service client se charge […] de contacter le chauffeur. Mais tout le trajet pour revenir déposer son colis est aux frais du client […] c'est l'application qui va se charger de calculer. » Ses choix : prix VIP, aller simple ; la position du chauffeur « seulement pendant le retour », une fois payé ; le départ « juste après sa course en cours » ; chauffeur loin, « calculer le prix quand même ». Ce contrat est la partie du serveur ; il s'accroche au signalement `lost_item` du client (K110, K113), il n'en crée pas un second.

- **Les états.** `asked` (le chauffeur regarde) → `found` ou `not_found` → `priced` (prix valable 10 minutes) → `paid` → `on_way` → `arrived` → `delivered` (le chauffeur a tapé le code du client). `refunded` : tout est rendu. `cancelled` : fini avant tout paiement. `disputed` : payé, l'argent reste gardé et l'assistance décide. Un seul retour par trajet ; un second n'est possible qu'après `refunded` ou `cancelled`, demandé par l'assistance.
- **L'ouverture.** Le client signale un objet oublié (`POST /api/v1/incidents`, `lost_item`) sur une course en ville terminée : le retour s'ouvre avec le signalement, même pendant les 30 minutes de contact direct. Le signalement accepte `object` (avec `lost_item` seulement) : `phone`, `bag`, `wallet`, `keys`, `papers`, `clothes` ou `other`. C'est tout ce que le chauffeur lit de l'objet ; les mots du client restent à l'assistance (K113). Pour un voyage, un signalement plus ancien, l'objet signalé par le chauffeur ou un nouvel essai, l'assistance l'ouvre.
- **`GET /api/v1/me/returns`** (en cours, et finis depuis moins de 7 jours) et **`GET /api/v1/returns/{id}`** rendent, pour le client comme pour le chauffeur : `{returnId, incidentId, reservationKind, reservationId, viewerRole, state, askedAt, changedAt}`, `object` si le client l'a dit, et seulement ce qui est à la personne et déjà permis ; le reste est absent, jamais `null` :
  - client : `placesLeft` (lieux encore possibles), et une fois le prix calculé `place`, `distanceKm` (arrondie au kilomètre, 1 au moins), `minutes` (de cinq en cinq, sans circulation), `priceXaf`, `priceExpiresAt`, `afterCurrentRide` (le chauffeur finit d'abord une course) ; une fois payé `code` (six chiffres) ; en `on_way` et `arrived`, `driverPosition` si elle a moins d'une minute ;
  - chauffeur, une fois payé : `place`, `driverXaf`, `codeTriesLeft` ;
  - les deux : `waitUntil` en `arrived`, puis `endedBy` (`code`, `client`, `driver`, `assistance`, `time`) et `endedAt`.
- **`POST /api/v1/returns/{id}/driver-answers`**, corps `{found, latitude?, longitude?}`, chauffeur seul. Trouvé : le trajet part de l'arrivée de sa course en cours, sinon de la position envoyée, sinon de sa position en ligne ; sans rien, 422 `POSITION_NEEDED`. La même réponse envoyée deux fois ne change rien. Il peut changer d'avis jusqu'au paiement.
- **`POST /api/v1/returns/{id}/prices`**, corps `{latitude, longitude}`, client seul : le lieu de remise. Un prix, une distance ou tout autre champ envoyé par le téléphone est refusé (400). Le prix est celui du VIP dans la grille en vigueur, aller simple, sans réduction : 700 F au moins, 900 F à 4,5 km, 85 % au chauffeur. Au-delà de 60 km, il continue au rythme des dernières tranches (150 F de plus tous les 1 100 m aujourd'hui). Le même lieu redonne le même prix jusqu'à son terme. Trois lieux au plus (de 110 m environ) et six calculs par réponse du chauffeur : 429 `TOO_MANY_PLACES`, `TOO_MANY_PRICES`. Les refus des cartes gardent leurs codes (`OUTSIDE_SERVICE_AREA`, `NO_ROUTE`, `DISTANCE_OUT_OF_RANGE`, `ROUTE_UNAVAILABLE`, `TOO_MANY_REQUESTS`). Compte du chauffeur suspendu ou fermé : 409 `DRIVER_UNAVAILABLE` ; il rapporte déjà un autre objet : 409 `DRIVER_RETURNING`, et le paiement est refusé aussi ; un paiement Mobile Money de ce retour attend encore sur le téléphone (15 minutes au plus) : 409 `PAYMENT_PENDING`, sauf pour le même lieu au même prix. Plus d'un jour après la réponse du chauffeur, sa position est effacée : la demande de prix le réinterroge et répond l'état `asked`.
- **Le paiement** est celui des courses : `POST /api/v1/payments`, `{purpose: "return", targetId: returnId, method, …}`, `Idempotency-Key`. L'argent est gardé (`hold:return:<id>`) et paraît dans `GET /api/v1/wallet/held` avec `kind: "return"`, `state` `paid` ou `disputed`. Un paiement Mobile Money confirmé après un nouveau prix, ou après la fin du retour, va dans le crédit du client en entier.
- **`POST /api/v1/returns/{id}/driver-actions`**, corps `{action, code?}`, chauffeur seul : `leave` (409 `RIDE_IN_PROGRESS` avec une course en cours, `RETURN_IN_PROGRESS` avec un autre retour en route), `arrive`, `hand_over` avec `code` (422 `WRONG_CODE` ; au dixième, 409 `CODE_LOCKED` et l'assistance décide), `give_up` avant de partir seulement (tout est rendu), `client_absent` dix minutes après `arrive` (409 `TOO_EARLY` avant), `problem`. **`POST /api/v1/returns/{id}/client-actions`**, corps `{action}`, client seul : `cancel` avant le départ (tout est rendu ; 409 `PAYMENT_PENDING` tant qu'un paiement Mobile Money de ce retour attend sur son téléphone, 15 minutes au plus ; le chauffeur qui a dit avoir l'objet est prévenu), `problem` ensuite. Une action répétée ne compte qu'une fois ; un état qui ne la permet plus répond 409 `RETURN_CHANGED`. Après `client_absent` ou un `problem` du chauffeur, le code du client termine encore le retour.
- **`GET /api/v1/returns/{id}/driver-way`** : `{path}`, le tracé de la voiture vers le client, pour lui seul et en `on_way` ; `null` sinon.
- **Pas d'autre course.** Du paiement à la remise, aucune course n'est proposée au chauffeur ; il finit celle qu'il a. Il est libre dès que l'assistance décide.
- **Un danger** signalé ou une urgence entre ces deux personnes, par l'une ou l'autre, sur ce trajet ou un autre : rien ne s'ouvre ; ce qui n'est pas payé est `cancelled`, ce qui est payé `disputed`. Personne n'est prévenu, et l'autre lit une fin ordinaire.
- **L'assistance** (droit `ASSISTANCE`, jamais sur son propre trajet) : `GET /api/v1/admin/returns`, ceux qui l'attendent d'abord, avec la distance exacte, les montants, les heures, les motifs, `dangerReported`, `waitsForAssistance`, `decidable`, `placesUsedUp` (le client n'a plus de lieu ou de prix possible), `arrivedMetres` (distance entre son téléphone et le lieu quand il a dit « Je suis arrivé », absent si elle n'est pas connue), `endReason` (`code`, `client`, `driver`, `assistance`, `time`, `danger`, `account_closed`), sans aucun lieu, ni code, ni identité ; `POST /api/v1/admin/incidents/{incidentId}/returns` `{reasonCode}` ; `POST /api/v1/admin/returns/{id}/answers` `{found, latitude?, longitude?, reasonCode}`, à la place du chauffeur appelé, et `found` de nouveau quand `placesUsedUp` : trois lieux et six prix de plus, depuis le même départ ; `POST /api/v1/admin/returns/{id}/decisions` `{outcome: "driver" | "client", reasonCode}`, quand c'est `disputed` ou deux heures après le paiement, le temps de la route en plus. Refus propres : 409 `DANGER_REPORTED`, `TRIP_NOT_OVER`, `ACCOUNT_NOT_ACTIVE` (jamais de crédit à un compte fermé ou suspendu). Chaque geste est au journal (`LOST_ITEM_RETURN_OPENED`, `…_ANSWERED`, `…_DECIDED`). La cloche a le genre `RETURN_WAITING` : 15 minutes sans réponse du chauffeur, un litige, ou deux heures (plus le temps de la route) sans remise.
- **Notifications** : genres `lost_item_return`, `return_paid` et `return_coming` (urgents, sans sonnerie), sans lieu ni prénom.
- **Garde** (migration `V133`, table `lost_item_return`, sans écriture de données). Départ, lieu et code chiffrés, effacés dès la fin ; la position du chauffeur, un jour après sa réponse si rien n'est payé ; un retour jamais payé se ferme après 30 jours. Prix et parts scellés (`MoneySeals`). Un compte ne se ferme pas tant que l'argent d'un retour est gardé.

**Ordre de mise en ligne.** Le serveur, puis l'application et l'administration. Une application plus ancienne ne montre rien de plus ; seule exception, un compte qui a payé un retour depuis une application à jour ne lit plus son argent gardé (`GET /api/v1/wallet/held`) sur un téléphone resté à l'ancienne version, qui refuse le genre `return`. Un serveur plus ancien ignore la table, mais ne rendrait pas l'argent d'un retour déjà payé (retour en arrière seulement s'il n'y en a aucun).

Preuves : `LostItemReturnMySqlVerificationTest` (droits de chacun, position et code absents avant le paiement, trois lieux, prix du serveur gelé puis au-delà de 60 km, course en cours, demandes en même temps, codes faux, montants du livre, Mobile Money confirmé trop tard, danger, voyage, litige, compte fermé ou suspendu, effacement, prix changé dans la base), `ReturnControllerTest`, `VipAnyDistanceTest`. Application : `object_return_test.dart` ; administration : `lost_item_returns_test.dart`. Non vérifié : un vrai téléphone, un vrai paiement Mobile Money.

### K117 - Un avantage pour les filleuls, et « À ton tour » (1er janvier 2027)

Fondateur, 31 décembre 2026 : « quelle offre peut-on faire pour encourager les gens qui s'inscrivent avec le code de parrainage, parce qu'il leur faut aussi un avantage ». Ses choix par formulaire, le 1er janvier 2027 : 50 F sur 5 courses, 50 000 F de budget, son propre code montré après sa première course. Puis : « c'est à activer manuellement dans l'admin ».

- **Éteinte à la livraison.** `V132` ajoute le genre `referred` aux offres et n'en crée aucune. Tant que personne ne l'active, personne n'a de réduction et l'application n'en parle nulle part.
- **L'offre** suit les règles de K43 : même budget, même sceau, même réservation par course, même second accord quand elle n'est pas créée par le fondateur, 500 000 F au plus. En plus : un montant fixe seulement (`discountKind` = `amount`), jamais de nombre d'utilisations (`maxUses` vide), un budget qui couvre au moins une personne entière (vérifié par le serveur). `max_uses` vaut 0 en base : une version plus ancienne du serveur n'en donnerait à personne.
- **Qui l'a** : un client qui a un parrain enregistré par l'application (lien scellé de K22), sur ses premières courses en ville, dans la limite de `ridesPerClient`. Une ligne de parrainage ou d'offre écrite à la main ne donne rien. Une seule remise par course, la plus forte. Le chauffeur reçoit son prix normal, les bonus du parrain ne changent pas.
- **`GET /api/v1/me/referral-advantage`** (titulaire, `no-store`) : `{discountXaf, rides, endsAt, invite}`. Les trois premiers sont vides quand aucune offre n'est en cours, ou quand son budget ne couvre plus une personne entière. `invite` : l'offre est en cours, cette personne a terminé comme cliente au moins une course sans problème (arrivée confirmée ou réglée, rien de signalé) et personne n'a encore donné son code.
- **`GET /api/v1/me/offers`** ne montre ce genre qu'avec `?filleuls`, sans valeur : les applications installées refusent un genre inconnu. Tout autre paramètre est refusé. Devant un serveur revenu à une version plus ancienne, qui refuse tout paramètre, l'application redemande sans lui.
- **Dans l'application.** Pendant l'offre seulement : l'avantage est écrit à l'étape du code (inscription, première course, « Code de mon parrain »), dans « Parrainage » et dans le message WhatsApp, toujours avec « Offre limitée » et sa date de fin : le budget compte les remises réservées et utilisées, pas les filleuls qui n'ont pas encore roulé. Rien n'est promis à l'étape du code à qui vient d'un commercial : son code ne donne pas cette remise. « À ton tour » se montre une fois par compte et par téléphone, après la première course, seulement sur l'accueil « Où vas-tu ? » quand rien n'est en cours : jamais pendant une course ni sur son écran de fin, ni avec la question d'arrivée, le message d'un chauffeur pour un objet oublié, celui de l'équipe ou une nouvelle version. Elle ne couvre jamais « Où vas-tu ? » : sans assez de place (téléphone couché), elle attend. La limite, le bouton et « Fermer » restent toujours entiers. Une offre arrêtée pendant qu'elle attendait depuis plus de dix minutes ne se montre pas. Partagée ou fermée, elle ne revient plus. Rien dans l'application chauffeur. Sans réponse du serveur en trois secondes, rien n'est promis et la course part.
- **Lien d'inscription** : `https://ouimoon.com/inscription?c=CODE` ouvre l'inscription, avec le code déjà dans la case ; l'enregistrer reste le choix de la personne.
- **Dans l'administration.** « Offres de lancement » a une section « Offre des filleuls » : « Éteinte » et « Activer » (50 F, 5 courses, 50 000 F, 90 jours déjà remplis), puis « Suspendre », « Reprendre » et « Arrêter ».

**Le coût pour Ouimoon**, remise, bonus des parrains (5 F et 2 F) et frais de paiement (3 %) compris : environ 5 F par course à 420 F, environ 20 F sur la plus courte, à 300 F. À 50 F, de faux comptes ne rapportent presque rien : rien à 420 F, une douzaine de francs par course à 300 F avant les frais de retrait. Au-delà, un tricheur y gagne : l'administration le rappelle sous le montant.

Limite connue : la remise se décide quand un chauffeur accepte. Un code mis entre cet instant et le paiement ne change pas cette course-là, qui compte pourtant parmi les premières.

**Ordre de mise en ligne.** Le serveur et l'administration ensemble, avant d'activer l'offre : une administration plus ancienne refuse le genre `referred`. Le site ensuite. Une application Android déjà installée garde la réduction sur ses courses, sans en voir l'annonce. `V130` et `V131` sont prises par deux travaux en cours : livrés après `V132`, ils prennent un numéro plus grand, sinon le serveur ne démarre pas.

Preuves : `PromotionApprovalMySqlVerificationTest`, `ReferralBonusMySqlVerificationTest`, `PromotionControllerTest`, `ReferralControllerTest` ; `promotions_test.dart` (administration) ; `referral_advantage_test.dart` (application).

### K118 - Le client ne répond pas après sa course (1er janvier 2027)

Fondateur, 1er janvier 2027 : « une alerte insistante est envoyée au client pour savoir s'il est bien arrivé, et s'il ne répond toujours pas une analyse se lance, avec un message au chauffeur pour lui dire ce qui se passe et que son argent arrive sous 1 h au plus ; un message sur le WhatsApp du client est lancé, et s'il ne répond toujours pas l'argent va au chauffeur ». Et : « toujours avertir le chauffeur de terminer la course au moment T où il dépose le client, et le client de valider la fin de la course ». Ses choix par formulaire : « Payé en 1 h au plus », « L'assistance décide » quand le client est ailleurs, « À la main, puis automatique » pour WhatsApp. La règle du paiement est dans K62.

| Quand | Ce qui se passe |
|---|---|
| Voiture à 150 m ou moins de l'arrivée (jamais plus de la moitié du trajet) | Chauffeur, notification qui sonne `ride_end` : terminer dès que le client descend. Client, notification `arrival_soon` : valider son arrivée en descendant. Une fois chacune |
| Voiture repartie à plus de 500 m, course encore ouverte | Chauffeur, `ride_end` de nouveau : « As-tu oublié de terminer la course ? ». Une fois |
| Fin de la course | Client, notification qui sonne `arrival_question`, avec l'heure limite |
| 5 puis 10 minutes, sans réponse | La même sonne encore, la précédente est remplacée. Trois fois au plus : rien ne sonne après l'heure limite, qui vient plus tôt quand le client est au point d'arrivée |
| 15 minutes, sans réponse | Chauffeur, `ride_waiting` : « Tes … F arrivent dans 1 h au plus, sauf s’il répond non », ou « l'assistance décide » quand le client est ailleurs. L'assistance est prévenue (`SILENT_ARRIVAL`) si le client a donné un numéro. WhatsApp automatique s'il est branché |
| 60 minutes, sans réponse | Chauffeur payé (`ride_settled`, « Ta course est validée »), ou contestation ouverte quand le client est ailleurs |

**« Ailleurs » se dit vite.** Après la fin, « au point d’arrivée » est cru pendant 10 minutes. « Ailleurs » l’est 3 minutes seulement quand le chauffeur a terminé au point d’arrivée : la sonnerie des 5 minutes fait ouvrir Ouimoon depuis l’endroit où le client est allé ensuite. Quand le chauffeur a terminé loin, ou que sa position est inconnue, « ailleurs » est cru 10 minutes aussi. Une position connue à plus de 200 mètres près (« position approximative », ordinateur) n'est pas envoyée : elle ne dit ni « au point d'arrivée », ni « ailleurs ».

**Une course que Ouimoon a fermée** n'écoute pas la position : personne ne sait quand le client est descendu. La question ne dit alors pas que l'assistance décide s'il est loin, mais « Ensuite, il peut être payé sans ta réponse ».

**Ce que le chauffeur lit.** Jamais où était le téléphone du client : dans le signalement ouvert après un silence, la distance n'est montrée qu'au client et à l'assistance.

Une réponse arrête tout. Un passage chaque minute fait ce qui est dû, une seule fois même avec deux serveurs, et après un arrêt ne rattrape pas les sonneries manquées une par une. Les rappels ne partent pas sur la file des nouvelles courses : ils ne prennent jamais leur place. Journal : `ARRIVALS_CHASED rung checked` et `ARRIVALS_WRITTEN written`, des nombres seulement.

**`GET /api/v1/admin/silent-arrivals`** (ASSISTANCE, `no-store`) : les courses de plus de 15 minutes dont le client ne répond pas, 100 au plus, la plus pressée d'abord. Une ligne : `{rideId, endedAt, answerBefore, elsewhere, clientMetres, driverMetres, closedBySystem, contact, contactedAt, contactedBy}`. `elsewhere` : le téléphone du client était loin de l'arrivée, l'assistance décidera. `contact` : `whatsapp`, `phone` ou `none`, jamais le numéro. `contactedBy` : `auto` ou `team`. Ni nom, ni montant, ni lieu. Une personne de l'équipe ne voit pas les courses où elle est cliente ou chauffeur ; celles d'un collègue ne sont montrées qu'au fondateur, seul à pouvoir lire son numéro.

**`GET /api/v1/admin/silent-arrivals/{rideId}/contact`** (ASSISTANCE, `no-store`) : `{number, whatsapp, givenAt}`, tant que la course attend une réponse. 404 ensuite, ou pour sa propre course ; 429 au-delà de la limite de lectures du jour. Chaque lecture est au journal (`CONTACT_NUMBER_READ`, motif `SILENT_ARRIVAL`) ; la première marque la course « prise en charge » et retire l'alerte des autres.

**WhatsApp automatique, éteint à la livraison.** Il ne part que si `WAKA_WHATSAPP_TOKEN` et `WAKA_WHATSAPP_PHONE_ID` sont posés sur le serveur : chaque message est payant. `WAKA_WHATSAPP_TEMPLATE` (par défaut `course_bien_arrive`, en français, catégorie « utility », sans variable) et `WAKA_WHATSAPP_PER_DAY` (100 par défaut) sont facultatifs. Un seul message par course, marqué avant l'envoi ; refusé par WhatsApp, la marque est retirée et l'équipe est prévenue. Les envois ont leur propre fil, 8 secondes au plus chacun, et s'arrêtent après deux échecs de suite : ils ne retardent jamais un paiement. Rien sur la course ni sur la personne ne part, sauf son numéro. Texte du modèle à faire accepter par Meta, le même que celui de l'équipe : « Bonjour, ici l'équipe Ouimoon. Ta course est terminée : es-tu bien arrivé ? Ouvre Ouimoon et réponds « Oui » ou « Non » : seule cette réponse compte. Un problème ? Écris-nous ici. https://ouimoon.com ».

**Écrans.** Client : près de l'arrivée, une ligne sur la course dit de valider en descendant ; la question laissée à l'écran sonne encore après 5 et 10 minutes, puis dit d'elle-même qu'elle est passée ; fermée sans réponse elle revient avec le son, deux fois au plus (un rappel tombé pendant une autre course, ou sans réseau, ne compte pas). Sur Android, l'application ouverte sonne par le téléphone dès la fin de la course. Chauffeur : la carte de la course dit de terminer dès que le client descend ; reparti sans le faire, la voix et le son le demandent une fois, et « As-tu oublié de terminer la course ? » reste écrit dans la barre de conduite jusqu'à ce qu'il termine, tant que l'application reste ouverte ; rouverte ensuite, seule la carte de la course le dit. Administration : « Clients sans réponse » en haut d'« Assistance » (après une urgence, s'il y en a une d'ouverte) et dans « À traiter », avec le message WhatsApp déjà écrit ; la page ne se relit seule, chaque minute, que si quelqu'un est devant. Un dossier ouvert par un silence se lit « Ouimoon », jamais « le client a signalé ».

**Colonnes** (V134) de `ride_reservation` : `arrival_rings`, `arrival_checked_at`, `arrival_contacted_at`, `arrival_contacted_by`, et les rappels de fin. Aucune ligne existante n'est modifiée.

**Mise en ligne.** Flyway refuse une migration ajoutée sous un numéro déjà dépassé : tout travail encore en attente avec un numéro inférieur à V134 doit être renuméroté après elle, ou passer avant. Publier quand aucune course n'attend la réponse de son client (`arrival_held=1`) : une course terminée avant la mise à jour suivrait la nouvelle heure, alors que son client a lu un autre délai.

**Retour en arrière.** L'ancienne version laisse les colonnes de V134 de côté. Avant d'y revenir, régler les courses en attente dont le client est ailleurs (`arrival_held=1 AND arrival_client_near=0`) : elle les paierait sans demander à l'assistance.

**Limites connues.** Un téléphone en silencieux ne sonne pas. Un client qui a oublié son téléphone dans la voiture (K116) ne reçoit ni rappel ni message : il garde son délai pour contester. Sur un iPhone où le navigateur répond « refusé » alors que la position se lit quand même, elle n'est pas envoyée : la question compte comme sans position. Un chauffeur à qui l'on dit « l'assistance décide » après un silence peut deviner que le téléphone du client était loin : c'est la règle elle-même, sans distance ni lieu. Le message WhatsApp est en français seulement. Sur le site ouvert, la notification et l'application peuvent sonner l'une après l'autre. Un client sans numéro n'est relancé que par les notifications. Une application fermée, ou pas encore mise à jour, n'envoie pas la position du client : le chauffeur est alors payé une heure après. Le client garde son délai de contestation entier dans tous les cas.

Preuves : `ArrivalQuestionMySqlVerificationTest`, `ForgottenRidesMySqlVerificationTest`, `DriverAlertsTest`, `WhatsAppCloudSenderTest`, `AdminSilentArrivalsControllerTest`, `WhatsAppSettingTest` ; `arrival_question_test.dart` (application) ; `silent_arrivals_test.dart` (administration).

### K119 - Les prospecteurs, et chaque personne et chaque poste réglables (1er janvier 2027)

Fondateur, 1er janvier 2027 : « faut mettre dans l'admin le role de prospect qui doivent deja avoir un compte ouimoon et en plus de ca dans leur espace ils peuvent voir le nom des personnes qu'ils ont enregistré et leur nombre via leur code de prospect qui dans ce cas remplacera le code de parainage [...] les personnes en question n'auront pas de parrains si ils ont rejoins via le code de prospection sauf avis contraire de ma part et permet moi de facilement géré chaque personnes de l'admin et chaque poste à mon bon vouloir ». Par formulaire : clients comptés à part des chauffeurs, espace dans l'administration, parrain donné personne par personne, chaque poste réglable, « Prénom et initiale », et son propre code de parrainage qui ne prend plus personne tant qu'il est prospecteur.

**Le poste.** `PROSPECTEUR`, membre seulement, n'ouvre qu'une fonction, `PROSPECTION`, jamais donnée à part. Il faut un compte Ouimoon avec un nom (`ACCOUNT_REQUIRED`, `ACCOUNT_NAME_MISSING`). L'invitation porte une ville (`city`) ou l'ancien code à reprendre (`commercialId`). Le code a 6 caractères, tiré par le serveur. Il compte tant que la personne est au poste et pas en pause. Dans la messagerie de l'équipe, il n'a que le fondateur et le suppléant, jamais le groupe.

**La personne.**
- Le premier code gardé compte : prospecteur ou parrain, jamais les deux (`REFERRER_ALREADY_SET`). Un client le donne avant sa première course ou son premier voyage payé, un chauffeur avant d'envoyer son dossier (`WINDOW_CLOSED`).
- `POST /api/v1/me/commercial`, corps `{"code"[, "side": "DRIVER" | "CLIENT"][, "named": "true" | "false"]}`. `named` : l'application vient de dire ce que le prospecteur verra. Sans lui, la personne est comptée sans son nom ; c'est aussi le cas de tous ceux d'avant. Sans `side` (une application installée avant K119, celle des clients comme celle des chauffeurs), et pour tous ceux d'avant : avec les clients, tant qu'aucun dossier chauffeur n'est commencé.
- `GET /api/v1/me/welcome?prospecteurs` ajoute `clientOpen`, et `GET /api/v1/me/referral?prospecteurs` ajoute `replaced` (ce compte est au poste de prospecteur). Sans le paramètre, les deux répondent comme avant : une application installée refuse un champ inconnu. Devant un serveur plus ancien, l'application redemande sans lui.

**`GET /api/v1/admin/prospecting`** (`PROSPECTION`, `no-store`) : `{name, city, code, active, drivers, driversSent, driversApproved, clients, clientsRidden, monthDrivers, monthClients, people: [{name, nameKept, closed, side, step, linkedAt}], more}`. `closed` : ce compte est fermé, aucun nom ne viendra. Le nom est raccourci au premier mot et à une initiale. « NGONO Denis » s'écrit « Denis N. ». Sans capitales, rien ne dit quel mot est le prénom : « Ngono Denis » s'écrit « Ngono D. », et un nom d'un seul mot reste entier. L'application promet donc un nom raccourci, pas le prénom. Rien dans l'adresse ne dit de qui : toujours ses propres inscrits. Un client qui ouvre un dossier chauffeur passe chez les chauffeurs, sans être compté deux fois.

**« Avis contraire ».** Le fondateur seul : `POST /api/v1/admin/people/{id}/sponsor-lookups` puis `/sponsors`, corps `{"sponsor"}` (un code de parrain, ou le numéro d'un compte trouvé par son nom), réponse `{accountId, name}`. Refus : `SPONSOR_ALREADY_SET` (un parrain ne change jamais), `SPONSOR_RIDE_UNDERWAY` (une course ou un voyage payé en cours, ou une course finie dont l'arrivée n'est pas encore confirmée), `SPONSOR_NOT_FOUND`, `SPONSOR_NOT_POSSIBLE` (soi-même, ou l'un l'autre), `SPONSOR_TOO_LATE` (plus de douze mois après la première course). Le fondateur peut choisir n'importe quel compte, y compris celui d'un prospecteur. Le lien porte `source='founder'` et le sceau du serveur. Le parrain touche ses bonus sur les courses suivantes seulement ; l'offre des filleuls (K117) ne s'ouvre pas. La fiche d'une personne montre `origin` au fondateur seul.

**L'équipe.** `GET /api/v1/admin/team` : `{members, invitations, assignable, giveable, posts}`. Un membre porte `pausedAt`, `resumable` et, pour qui peut lui donner ou retirer des accès (fondateur, suppléant dans ses limites), `accesses: [{grantId, function, fromPost}]`. Dans la boîte de l'assistance, une personne en pause porte aussi `pausedAt` : rien ne peut lui être donné (`MEMBER_PAUSED`). `GET /api/v1/admin/commercials/months/{mois}` donne `accountId`, le compte du prospecteur au poste, à ceux qui lisent les noms.

| Route (sous `/api/v1/admin/team`) | Corps | Qui |
|---|---|---|
| `POST /invitations` | `{email, post, level[, city \| commercialId]}` | fondateur, et suppléant dans ses limites |
| `POST /members/{id}/post-changes` | `{post, level[, city]}` | pareil |
| `POST /members/{id}/pauses` | `{action: "pause" \| "resume"}` | pareil |
| `POST /posts` | `{post, level, functions: "A,B", save: "true" \| "false"}` | fondateur |

- **En pause**, la personne perd tout de suite ses accès et sa session ; rien ne lui est envoyé. « Reprendre » rend les mêmes accès, mais pas ceux que son poste n'ouvre plus. Celui que le fondateur a mis en pause, lui seul le reprend ou le retire de l'équipe (`FOUNDER_ONLY`).
- **Régler un poste** : `save: "false"` dit d'abord qui gagne et qui perd quoi (`effects`), `save: "true"` l'enregistre pour tous ceux qui ont ce poste. Un accès retiré à une personne reste retiré quand son poste change de réglage.
- **Quand ce n'est pas le fondateur qui donne un poste**, le poste n'apporte ni ce que le fondateur y a ajouté et que celui qui nomme n'a pas lui-même, ni ce que le fondateur a retiré à cette personne. Redonner le poste qu'elle a déjà ne change rien.
- Le rôle du fondateur et ses décisions réservées ne se donnent par aucun poste (`POST_NOT_ALLOWED`).
- Une ligne écrite à la main dans la base (poste, réglage, pause et son auteur, code donné à un compte, parrain) ne porte pas le sceau du serveur : elle n'ouvre rien. Une pause effacée à la main ne rend ni les accès ni le code. Le lien entre une personne et un code n'a pas de sceau : il compte des personnes, il n'ouvre et ne paie rien. Chaque geste est au journal.

**Données.** `V136` : `admin_post_setting`, la pause et le poste dans `admin_staff_post`, `commercial.account_id`, `commercial_link.side` et `named`, `referral_link.source='founder'`. Aucun droit, aucun code ni aucun lien n'est créé par la migration. À l'effacement d'un compte de prospecteur, son nom est vidé et son code arrêté ; ses inscrits restent comptés.

**Mise en ligne.** Serveur, administration et site ensemble : l'administration d'avant ne connaît ni le poste ni la fonction. Tout travail en attente sous un numéro inférieur à V136 doit être renuméroté ou passer avant. Une application Android déjà installée garde ses codes et ses pages ; ses textes disent « commercial » jusqu'à la version suivante.

**Retour en arrière.** L'ancienne version ne sait pas lire la fonction `PROSPECTION`, même retirée : sans précaution, les pages de l'équipe et des accès s'arrêtent. Service arrêté, lancer `tools/serveur/retour-avant-prospecteurs.sql`, qui met ces lignes de côté, puis remettre ensemble l'ancien programme, l'ancienne administration et l'ancien site. `tools/serveur/retour-des-prospecteurs.sql` les remet quand le nouveau programme revient, et donne la liste de ceux dont le poste a changé entre-temps, à nommer de nouveau. Un second retour en arrière sans avoir remis les lignes s'arrête avant de toucher à quoi que ce soit. Une personne en pause reste sans accès entre-temps. Essai : `ProspectorsMySqlVerificationTest.goingBackToTheFormerVersionAndReturningLosesNothing`.

Limites connues : un prospecteur peut inscrire des comptes vides, c'est pourquoi les clients sont comptés à part, avec la première course faite (un premier voyage compte aussi), et que rien n'est payé par l'application. Un code donné sur une application installée avant cette version compte la personne sans son nom.

Preuves : `ProspectorsMySqlVerificationTest`, `CommercialsMySqlVerificationTest`, `AdminTeamMySqlVerificationTest`, `TeamChatMySqlVerificationTest`, `StaffNoticesMySqlVerificationTest`, `AccountDeletionMySqlVerificationTest`, `ReferralBonusMySqlVerificationTest`, `PeopleDirectoryMySqlVerificationTest`, `AdminTeamControllerTest`, `AdminPeopleControllerTest`, `CommercialControllerTest`, `ReferralControllerTest`, `StaffPostTest` ; `team_test.dart`, `my_people_test.dart`, `commercials_test.dart`, `people_page_test.dart` (administration) ; `welcome_question_test.dart`, `sponsor_code_test.dart`, `referral_page_test.dart`, `referral_advantage_test.dart` (application).
