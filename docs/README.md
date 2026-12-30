# Documentation Ouimoon

Le code et la documentation se trouvent sur la branche `main` du dépôt [cv215/waka](https://github.com/cv215/waka).

**Nouvelle personne sur le projet** : commencer par le [guide de reprise](reprise/README.md).

Sécurité (décision du fondateur du 3 décembre 2026) : chaque fonction et chaque mise en ligne passent le contrôle en 14 points (administration, accès aux données d'un autre utilisateur par changement d'identifiant, secrets côté client, prix côté client, quantités et données invalides, paiements falsifiés, requêtes répétées et doublons, droits d'administrateur, mots de passe, sessions et force brute, injection de consignes IA, XSS et SQL, fichiers envoyés, `.env` et historique Git, accès aux bases de données). Chaque protection est prouvée par un test ; une faille critique ou élevée ouverte bloque la mise en ligne ; rien n'est publié sans l'accord explicite du fondateur. Les résultats détaillés des audits restent hors de ce dépôt public.

Lire les [regles](specifications/ouimoon_regles_adoptees.md), les trois parcours, [ecrans](specifications/ouimoon_fiches_ecrans.md), [donnees](specifications/ouimoon_modele_donnees.md), [etats](specifications/ouimoon_etats_et_transitions.md), [API](specifications/ouimoon_contrats_api.md), [droits](specifications/ouimoon_acces_et_conservation.md), puis [architecture](architecture/ouimoon_architecture_minimale.md). Deux applications depuis le même code (Ouimoon et Ouimoon Chauffeur, K52) ; la [projection Ouimoon Deliver](architecture/ouimoon_projection_deliver.md) est pour plus tard.

Les sources documentaires completes, bilans, budget et Word restent hors de ce depot public. Les copies relatives conservent les regles et limites. Pendant leur revue, corriger les originaux puis reporter ici pour eviter deux references divergentes. Aucun original confidentiel ou export de production ici.

Le fondateur autorise les travaux gratuits sans pause obligatoire entre etapes ; les bilans et explications restent fournis. Toute depense nouvelle exige accord sur le cout concret. Une verification technique ne prouve ni validation humaine ni autorisation externe.

État du 18 octobre : serveur Spring Boot/MySQL, migrations V1–V5, moteur de tarifs et application Flutter Android préparés localement. Le lot 05.03.b–d ajoute reprise des sessions, contrats HTTP de connexion/déconnexion et stockage protégé sur Android. Le point 05.04.a ajoute la lecture du compte courant et la revalidation serveur des sessions restaurées ; profil modifiable et habilitations restent à construire. Les essais natifs Android de ce lot ne sont pas exécutés. Voir [serveur](../backend/README.md) et [mobile](../apps/mobile/README.md). SMS : Cooms retenu le 23 novembre 2026 pour les codes de connexion, SmsPro en réserve (voir les [décisions](decisions/README.md)) ; sans clé enregistrée, les commandes de connexion valides répondent 503. Profils, rôles et autres fonctions commerciales restent ouverts. [Décisions ouvertes](decisions/README.md). Les états « à relire » sont des statuts de livraison, sans pause obligatoire entre travaux gratuits autorisés.



Dans le terminal du depot : git status --short ; git diff --check ; ouvrir chaque nouveau fichier dans VS Code. Les fichiers non suivis ne figurent pas dans git diff. Aucun commit ou push effectue.
