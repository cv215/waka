# Ouimoon Deliver : projection (plus tard)

Le fondateur, 6 décembre 2026 : « après dans la projection faire une partie de livreur qui peuvent s'enregistrer via une app ouimoon deliver », puis « deliver c'est pour plus tard ». Rien n'est construit ; cette note dit seulement où la troisième application se brancherait.

- **Même code, même compte** : une saveur Android `deliver` (`com.ouimoon.deliver`, « Ouimoon Deliver ») dans `apps/mobile/android/app/build.gradle.kts`, une valeur `deliver` dans `AppVariant` (`apps/mobile/lib/core/app_variant.dart`), une ligne de plus dans `tools/build-release.ps1`, une icône sortie de `tools/generate_brand_assets.py`.
- **Inscription des livreurs** : un parcours de dossier comme celui des chauffeurs (pièces, vidéo d'identité K50, examen `ADMISSION`), avec ses propres pièces (véhicule à deux roues ou à pied, par exemple), à définir.
- **À décider avant de commencer** : ce qui est livré (repas, colis, courses), les zones, les prix et commissions, le paiement du livreur, les règles de sécurité et la responsabilité en cas de perte. Aucune règle de prix n'est supposée ici.
