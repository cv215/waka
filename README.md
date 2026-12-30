# Ouimoon

Application de transport au Cameroun pour les courses en ville et les voyages entre villes. [ouimoon.com](https://ouimoon.com)

Ouimoon est le nom public du projet depuis le 3 décembre 2026. Les identifiants historiques, comme `com.waka` et les variables `WAKA_*`, assurent la compatibilité des installations.

## Récupérer le code

La branche principale `main` du dépôt [cv215/waka](https://github.com/cv215/waka) contient les applications, le serveur et la documentation.

```powershell
git clone https://github.com/cv215/waka.git ouimoon
Set-Location ouimoon
```

Git ouvre directement `main`. Pour installer les outils et lancer le projet sur un nouveau PC, suis le [guide de reprise](docs/reprise/README.md).

## Organisation du projet

- `apps/mobile/` contient le code Flutter d’Ouimoon et d’Ouimoon Chauffeur.
- `apps/admin/` contient l’administration web en Flutter.
- `backend/` contient le [serveur Spring Boot](backend/README.md) et les migrations MySQL.
- `docs/` rassemble les [règles et spécifications](docs/README.md) et le [guide de mise en ligne](docs/mise-en-ligne/README.md).
- `tests/` et `tools/` regroupent les contrôles et les [scripts du projet](tools/README.md).

Le dépôt est public. Garde les clés, les mots de passe et les données personnelles hors de Git.
