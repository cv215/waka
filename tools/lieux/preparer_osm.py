"""À lancer dans le dossier des sources : lit osm/cameroun.osm.pbf et écrit osm/osm.duckdb."""
import duckdb
c=duckdb.connect('osm/osm.duckdb'); c.sql("INSTALL spatial; LOAD spatial; SET preserve_insertion_order=false; SET memory_limit='4GB'")
KEYS=['place','amenity','shop','tourism','leisure','office','healthcare','historic','aeroway','railway','public_transport','junction','landuse','building','man_made','highway','sport','craft','natural','emergency','military']
src="ST_ReadOSM('osm/cameroun.osm.pbf')"
named="(tags['name'] IS NOT NULL OR tags['name:fr'] IS NOT NULL)"
keys=' OR '.join(f"tags['{k}'] IS NOT NULL" for k in KEYS)
c.sql(f"CREATE OR REPLACE TABLE pts AS SELECT id, tags, lat, lon FROM {src} WHERE kind='node' AND {named} AND ({keys})")
c.sql(f"CREATE OR REPLACE TABLE ways AS SELECT id, tags, refs FROM {src} WHERE kind='way' AND {named}")
c.sql("CREATE OR REPLACE TABLE used AS SELECT DISTINCT unnest(refs) AS nid FROM ways")
c.sql(f"CREATE OR REPLACE TABLE nodes AS SELECT o.id, o.lat, o.lon FROM {src} o SEMI JOIN used u ON u.nid=o.id WHERE o.kind='node'")
c.sql("""CREATE OR REPLACE TABLE wpts AS WITH f AS (SELECT w.id, unnest(w.refs) AS nid, generate_subscripts(w.refs,1) AS i, len(w.refs) AS n FROM ways w)
 SELECT f.id, avg(n.lat) lat, avg(n.lon) lon, arg_min(n.lat, abs(f.i-f.n/2)) mlat, arg_min(n.lon, abs(f.i-f.n/2)) mlon FROM f JOIN nodes n ON n.id=f.nid GROUP BY f.id""")
for t in ('pts','ways','nodes','wpts'): print(t, c.sql(f"SELECT count(*) FROM {t}").fetchall())
