"""À lancer dans le dossier overture/ : écrit lieux.parquet et divisions.parquet (accès public, gratuit)."""
import duckdb
c=duckdb.connect()
c.sql("INSTALL httpfs; LOAD httpfs; INSTALL spatial; LOAD spatial; SET s3_region='us-west-2';")
c.sql("""COPY (SELECT id, names.primary AS nom, names.common AS communs, basic_category AS genre, taxonomy.hierarchy AS familles, confidence, operating_status,
 addresses[1].freeform AS adresse, addresses[1].locality AS ville, addresses[1].country AS pays,
 list_transform(sources, lambda s: s.dataset) AS sources, list_transform(sources, lambda s: s.license) AS licences,
 bbox.ymin AS lat, bbox.xmin AS lon
 FROM read_parquet('s3://overturemaps-us-west-2/release/2026-11-18.0/theme=places/type=place/*.parquet')
 WHERE bbox.xmin BETWEEN 8.3 AND 16.3 AND bbox.ymin BETWEEN 1.6 AND 13.2) TO 'lieux.parquet' (FORMAT parquet)""")
c.sql("""COPY (SELECT id, names.primary AS nom, names.common AS communs, subtype, class, list_transform(sources, lambda s: s.dataset) AS sources,
 list_transform(sources, lambda s: s.license) AS licences, bbox.ymin AS lat, bbox.xmin AS lon
 FROM read_parquet('s3://overturemaps-us-west-2/release/2026-11-18.0/theme=divisions/type=division/*.parquet') WHERE country='CM') TO 'divisions.parquet' (FORMAT parquet)""")
