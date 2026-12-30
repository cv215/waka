# Administration web Ouimoon

Application Flutter web distincte, réservée aux agents habilités. Fonctions réalisées : **l'examen des candidatures chauffeur** (`ADMISSION`), **la gestion des habilitations** (`HABILITATIONS`) et **la lecture du journal d'audit** (`AUDIT`). Un onglet s'affiche pour chaque fonction détenue.

## Ce qu'elle fait

1. **Connexion de l'agent** : numéro du compte Ouimoon, puis code reçu par SMS (session client), puis code à 6 chiffres de l'application d'authentification (session d'administration).
   - À la première connexion, la clé de l'application d'authentification est affichée une seule fois. Le premier code la confirme ; le code suivant ouvre l'administration.
   - Sans habilitation active, l'accès est refusé. Le premier accès du fondateur se crée par maintenance locale (voir `backend/.../identity/admin/README.md`).
2. **File d'attente** : dossiers envoyés à l'examen, jamais le dossier de l'agent lui-même.
3. **Examen d'un dossier** : véhicule déclaré, six photos et pièces applicables.
   - Chaque image ne s'affiche **qu'à la demande** (« Afficher ») : chaque lecture est inscrite au journal d'audit du serveur.
   - Chaque photo ou pièce peut être jugée « acceptable » ou « à corriger » (avec un code de motif).
   - **Décision** : demander une correction (seuls les éléments « à corriger » le seront), refuser avec motif, ou approuver. L'approbation est bloquée à l'écran et par le serveur tant qu'une exigence du dossier est « à confirmer par Ouimoon ».
   - Si la réponse se perd, la même décision est renvoyée avec la même clé : elle n'est jamais appliquée deux fois.
4. **Habilitations** : liste des habilitations actives (et retirées sur demande), attribution à un autre compte actif avec un motif, retrait motivé. Ton propre identifiant de compte est affiché pour qu'un collègue puisse te l'attribuer ; personne ne peut s'attribuer ni se retirer une habilitation. La page s'ouvre au fondateur et à son administrateur suppléant (K105), qui donne les accès qu'il a, retire ceux des autres et n'atteint jamais le fondateur. Depuis K106, les pages que le fondateur ouvrait seul (Interrupteurs et prix, Suivi des courses, Réglages, Cartes, Carnet, Décisions réservées) se donnent aussi, « Tout cocher » compris, et le poste d'administrateur suppléant les porte toutes. Le rôle de super administrateur ne se donne à personne.
5. **Journal d'audit** : actions sensibles de la plus récente à la plus ancienne, filtrables par objet. Seulement des références et des codes, jamais de contenu.
6. **Équipe** (`TEAM`, K42) : les membres visibles, les invitations en attente, un formulaire d'invitation par adresse e-mail limité aux postes que le serveur autorise, « Changer de poste » et « Retirer de l'équipe » avec confirmation. Chaque envoi demande une confirmation qui nomme le poste et ce qu'il ouvre. Une personne dont les outils ne sont pas encore prêts (statistiques, médiathèque) voit « Tes outils arrivent bientôt ».
7. **Documents classés** (`ADMISSION`, K101) : ouverts depuis Candidatures. Deux lots, Chauffeurs et Clients, puis la ville de première connexion, la personne et chacun de ses documents, examiné ou non, avec son résultat et ses dates. Un document se lit ou se télécharge seulement à l'appui (chaque lecture est au journal), sous un nom comme `Douala - Paul Etoa - Permis de conduire - 2026-12-26 - validé.jpg`. Une vidéo effacée garde sa ligne.
8. **Le joindre** (`ADMISSION`, K100) : dans un dossier de chauffeur et dans la fiche d'une personne, « Voir son numéro » lit le numéro donné à Ouimoon (lecture au journal, nombre limité par jour), puis ouvre WhatsApp avec un message proposé, ou l'appel. Rien n'est envoyé par l'administration elle-même.

## Sécurité

- **Rien n'est conservé dans le navigateur** : ni jeton, ni code, ni image. Recharger la page impose de se reconnecter, sauf si l'agent a coché « Rester connecté sur cet appareil ».
- Les preuves (session client, session d'administration) passent dans des en-têtes, jamais dans l'adresse ni dans des cookies.
- **Appareil de confiance** (fondateur, 4 décembre 2026), seulement après une connexion complète (mot de passe ou Google, puis code à 6 chiffres) :
  - un cookie `HttpOnly`, `Secure`, `SameSite=Strict`, limité aux routes `/api/v1/admin/trusted-devices`, que la page ne peut ni lire ni envoyer ailleurs ;
  - son jeton change à chaque usage ; un ancien jeton présenté plus de 30 secondes après termine l'appareil ;
  - 30 jours sans usage ou 90 jours au plus, 8 appareils par agent ;
  - la page retient seulement quel compte a fait confiance (pas un secret) et refuse un appareil d'un autre compte ;
  - l'appareil et ses sessions se terminent à « Se déconnecter », au retrait dans « Mes appareils de confiance », au changement de mot de passe, à la perte du second facteur, à la suspension du compte ou au retrait de tous les accès.
- L'adresse du serveur est fixée à la construction : `http` seulement pour `localhost`, `https` sinon.
- Toutes les autorisations sont décidées par le serveur ; l'écran ne fait qu'aider l'agent.
- Côté serveur, l'origine de cette application doit être autorisée explicitement par `WAKA_ADMIN_WEB_ORIGINS`. Aucune origine n'est autorisée par défaut ; le joker `*` est refusé, et les cookies ne sont acceptés que sur les routes des appareils de confiance, pour ces origines seulement.

## Lancer en local (développement)

Serveur : démarrer le JAR avec, en plus de la configuration habituelle, `WAKA_ADMIN_WEB_ORIGINS=http://localhost:7357`.

Application :

```bash
flutter run -d chrome --web-port 7357 --dart-define=WAKA_API_BASE_URL=http://localhost:8080
```

## Limites actuelles

- La connexion passe par le code SMS. Tant que l'envoi de SMS n'est pas activé (en attente, à la demande du fondateur), un agent ne peut pas se connecter en conditions réelles.
- Les services serveur (connexion, administration, dossiers) ne sont pas assemblés dans l'application ordinaire : elle répond « indisponible » sans configuration qualifiée.
- Fonctions assistance et finance : à construire.
- Pas d'hébergement HTTPS en ligne : à décider avec le fondateur (service payant).
