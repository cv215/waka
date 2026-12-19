# Notre liste de lieux

`backend/src/main/resources/geo/lieux-cameroun.tsv.gz` sert à la recherche d'adresse quand les clients voient la carte
Mapbox : les adresses de Google ne peuvent pas être montrées sur une autre carte. Décision du fondateur, 15 décembre 2026 :
« Notre liste de lieux », puis « prends le max de sources ».

| Source | Ce qu'elle apporte | Licence |
|---|---|---|
| OpenStreetMap (Geofabrik, 14 décembre 2026) | quartiers, carrefours, rues, marchés, écoles | ODbL 1.0 |
| Overture Maps 2026-11-18.0 (Meta, Microsoft, Foursquare, AllThePlaces) | commerces, hôtels, stations | CDLA-Permissive 2.0, Apache 2.0, CC0 ; quartiers : ODbL |
| Foursquare Open Source Places (17 décembre 2026) | commerces, bars, restaurants, hôtels revus depuis 2016 | Apache 2.0 (Copyright Foursquare Labs, Inc.) |
| Wikidata | quartiers, lycées, monuments | CC0 |
| GeoNames | villages | CC BY 4.0 |
| Établissements de santé d'Afrique subsaharienne (OMS, KEMRI) | centres de santé | CC BY 4.0 |

La liste réunie est une base dérivée d'OpenStreetMap : elle est publiée sous la licence ODbL 1.0
(https://opendatacommons.org/licenses/odbl/1-0/). L'application cite les sources sous les résultats et dans le « i » de la
carte. La huitième colonne dit d'où vient chaque lieu, pour pouvoir retirer une source ; la neuvième, son genre (hôtel,
marché, carrefour…), qui choisit son icône quand la carte écrit les noms. Les rues et les quartiers restent écrits par
Mapbox.

Écartés : points posés au centre d'une ville faute de mieux, lieux loin de la ville qu'ils annoncent, maisons de
particuliers, téléphones et adresses e-mail. Les positions n'ont pas été vérifiées sur le terrain.

## Refaire la liste

Un dossier hors de Git contient `osm/osm.duckdb` (tables tirées de `cameroon-latest.osm.pbf`), `overture/`, `foursquare/lieux-cm.parquet` (lignes du Cameroun de
`foursquare/fsq-os-places` sur Hugging Face, accès gratuit avec un compte),
`wikidata/`, `geonames/`, `sante/` et `wof/` (régions, Who's On First). `preparer_osm.py` et `preparer_overture.py`
fabriquent les deux premiers. Puis :

    python -m pip install duckdb openpyxl
    python tools/lieux/construire.py <dossier>

`OwnPlacesProviderTest` vérifie ensuite une vingtaine de lieux connus de Yaoundé et Douala.
