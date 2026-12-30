"""Réunit les lieux libres du Cameroun dans une seule liste pour la recherche d'adresse.

Entrée : un dossier avec les fichiers décrits dans README.md (jamais dans Git).
Sortie : backend/src/main/resources/geo/lieux-cameroun.tsv.gz, une ligne par lieu :
identifiant, nom, autres noms (|), précision, latitude, longitude, importance, source, genre (le dessin sur la carte).

    python construire.py <dossier des sources>
"""
import collections, gzip, json, math, os, re, sys, unicodedata
import duckdb

here = os.path.dirname(os.path.abspath(__file__))
src = sys.argv[1]
OUT = os.path.join(here, '..', '..', 'backend', 'src', 'main', 'resources', 'geo', 'lieux-cameroun.tsv.gz')

def plain(s):
    s = unicodedata.normalize('NFD', s.lower().replace('œ', 'oe').replace('æ', 'ae'))
    return ' '.join(re.findall(r'[a-z0-9]+', ''.join(c for c in s if not unicodedata.combining(c))))

LINKS = {'de', 'du', 'des', 'd', 'la', 'le', 'les', 'l', 'et', 'a', 'au', 'of', 'the', 'and', 'cameroun', 'cameroon', 'quartier', 'ville'}
SAME = {'hotel': 'hotel', 'hopital': 'hospital', 'saint': 'st', 'sainte': 'ste', 'market': 'marche', 'hospital': 'hospital', 'centrale': 'central',
        'douala': '', 'yaounde': ''}
def core(name):
    words = [SAME.get(w, w) for w in plain(name).split() if w not in LINKS]
    words = [w for w in words if w]
    return ' '.join(sorted(words)) or plain(name)

def metres(a, b):
    dy = (a[0] - b[0]) * 111_000
    dx = (a[1] - b[1]) * 111_000 * math.cos(math.radians(a[0]))
    return math.hypot(dx, dy)

BAD = re.compile(r'https?:|www\.|@|\d{7,}|(?:\d[ .-]?){8,}|[\x00-\x1f\x7f<>]')
# Le nom d'un particulier n'a rien à faire dans une liste de lieux.
PERSON = re.compile(r'^(maison|domicile|residence|concession|chez|villa|home|house|propriete|parcelle|famille) (de |du |des |d |of )?(m|mr|mme|monsieur|madame|papa|mama|maman|famille|docteur|dr)\b|^(domicile|chez les|famille) ')
def clean(name):
    if not name: return None
    name = ' '.join(unicodedata.normalize('NFC', str(name)).replace('’', "'").replace('\t', ' ').replace('|', ' ').split()).strip(' -,.;:')
    letters = sum(c.isalpha() for c in name)
    latin = sum('LATIN' in unicodedata.name(c, '') for c in name if c.isalpha())
    if not 2 <= len(name) <= 80 or letters < 2 or latin < letters or BAD.search(name) or PERSON.match(plain(name)): return None
    if name.isupper() and len(name) > 5: name = ' '.join(w if len(w) <= 3 else w.capitalize() for w in name.split())
    return name

Place = collections.namedtuple('Place', 'id name others kind lat lon weight source')
places = []
def add(ident, name, others, kind, lat, lon, weight, source):
    name = clean(name)
    if not name or not (1.6 <= lat <= 13.2 and 8.3 <= lon <= 16.3): return
    others = {o for o in (clean(x) for x in others) if o and plain(o) != plain(name)}
    if kind in ('ville', 'village', 'quartier') and re.match(r'(carrefour|rond point)\b', plain(name)): kind, weight = 'carrefour', min(weight, 64)
    places.append(Place(ident, name, others, kind, lat, lon, weight, source))

# ---------------------------------------------------------------- OpenStreetMap
PLACE = {'city': ('ville', 100), 'town': ('ville', 85), 'suburb': ('quartier', 78), 'quarter': ('quartier', 78), 'neighbourhood': ('quartier', 74),
         'village': ('village', 45), 'hamlet': ('village', 35), 'locality': ('lieu', 50), 'square': ('lieu', 58), 'island': ('lieu', 30)}
AMENITY = {'hospital': 68, 'university': 66, 'marketplace': 68, 'bus_station': 66, 'clinic': 52, 'college': 50, 'school': 46, 'place_of_worship': 44,
           'bank': 44, 'pharmacy': 46, 'fuel': 46, 'police': 48, 'townhall': 54, 'post_office': 50, 'embassy': 54, 'courthouse': 52, 'restaurant': 38, 'bar': 34,
           'nightclub': 38, 'cafe': 34, 'fast_food': 34, 'cinema': 44, 'theatre': 44, 'kindergarten': 34, 'doctors': 36, 'library': 40, 'ferry_terminal': 60,
           'community_centre': 42, 'social_facility': 34, 'car_rental': 34, 'taxi': 44, 'parking': 24, 'fire_station': 42, 'prison': 40, 'conference_centre': 48,
           'events_venue': 42, 'public_building': 42, 'stadium': 66}
NO_AMENITY = {'water_point', 'fountain', 'toilets', 'bench', 'waste_basket', 'waste_disposal', 'drinking_water', 'grave_yard', 'telephone', 'shelter', 'recycling'}
OTHER = [('aeroway', {'aerodrome': 80, 'terminal': 78}), ('railway', {'station': 64, 'halt': 44}), ('tourism', {'hotel': 50, 'museum': 52, 'attraction': 46,
          'guest_house': 40, 'hostel': 40, 'motel': 42, 'apartment': 32, 'zoo': 54, 'theme_park': 50, 'gallery': 40, 'viewpoint': 36}),
         ('leisure', {'stadium': 66, 'park': 48, 'sports_centre': 50, 'pitch': 34, 'resort': 46, 'golf_course': 46, 'nature_reserve': 36, 'swimming_pool': 36, 'fitness_centre': 34}),
         ('healthcare', {}), ('historic', {'monument': 50, 'memorial': 44, 'castle': 50}), ('office', {'government': 46, 'diplomatic': 54, 'company': 36, 'ngo': 34}),
         ('public_transport', {'station': 58, 'platform': 40, 'stop_position': 34})]
db = duckdb.connect(os.path.join(src, 'osm', 'osm.duckdb'), read_only=True)
rows = db.sql("""SELECT 'n'||id, tags, lat, lon, 0 FROM pts
                 UNION ALL SELECT 'w'||w.id, w.tags, p.mlat, p.mlon, 1 FROM ways w JOIN wpts p USING(id)""").fetchall()
streets = []
for ident, t, lat, lon, way in rows:
    name = t.get('name:fr') or t.get('name')
    others = [t.get(k) for k in ('name', 'name:en', 'alt_name', 'old_name', 'short_name', 'official_name', 'loc_name', 'operator:short') if t.get(k)]
    others = [o for x in others for o in x.split(';')]
    first = plain(name).split(' ')[0] if name else ''
    crossing = first in ('carrefour', 'rond', 'echangeur') or t.get('junction') in ('yes', 'roundabout', 'circular') or t.get('highway') == 'mini_roundabout'
    if t.get('place') in PLACE:
        kind, weight = PLACE[t['place']]
        if crossing: kind, weight = 'carrefour', 64
    elif crossing: kind, weight = 'carrefour', 64
    elif t.get('highway') and way:
        streets.append((ident, name, others, lat, lon, t['highway'])); continue
    elif t.get('amenity'):
        if t['amenity'] in NO_AMENITY: continue
        kind, weight = t['amenity'], AMENITY.get(t['amenity'], 30)
    else:
        found = next(((t[k], w.get(t[k], 32)) for k, w in OTHER if t.get(k)), None)
        if found: kind, weight = found
        elif t.get('shop'): kind, weight = 'shop', 46 if t['shop'] in ('supermarket', 'mall', 'department_store') else 32
        elif t.get('highway') in ('bus_stop',): kind, weight = 'bus', 44
        elif t.get('landuse') in ('residential', 'industrial', 'retail', 'commercial', 'military', 'cemetery', 'religious'):
            kind, weight = 'lieu', 60 if t['landuse'] == 'residential' else 46
        elif t.get('building') and t['building'] not in ('house', 'residential', 'detached', 'hut', 'garage', 'roof', 'shed'): kind, weight = 'batiment', 34
        elif t.get('natural') == 'beach' or t.get('man_made') in ('works', 'pier', 'lighthouse', 'bridge'): kind, weight = 'lieu', 34
        else: continue
    if t.get('wikidata') or t.get('wikipedia'): weight += 8
    add('osm' + ident, name, others, kind, lat, lon, weight, 'osm')
# Une rue est faite de plusieurs morceaux : un seul lieu par nom et par quartier.
groups = collections.defaultdict(list)
for s in streets:
    if clean(s[1]): groups[plain(s[1])].append(s)
for name, parts in groups.items():
    while parts:
        seed = parts[0]
        near = [p for p in parts if metres((seed[3], seed[4]), (p[3], p[4])) < 3000]
        parts = [p for p in parts if p not in near]
        lat, lon = sum(p[3] for p in near) / len(near), sum(p[4] for p in near) / len(near)
        middle = min(near, key=lambda p: metres((lat, lon), (p[3], p[4])))
        big = any(p[5] in ('trunk', 'primary', 'secondary') for p in near)
        add('osm' + middle[0], middle[1], [o for p in near for o in p[2]], 'rue', middle[3], middle[4], 18 if re.match(r'^rue [0-9 ]+$', name) else 48 if big else 40, 'osm')
print('OpenStreetMap', len(places))

# ---------------------------------------------------------------- Wikidata
n = len(places)
WIKI = {'quartier': ('quartier', 74), 'lycée': ('lycee', 52), 'collège': ('college', 48), 'école': ('school', 42), 'école secondaire': ('school', 46), 'université': ('university', 66),
        'hôpital': ('hospital', 66), 'musée': ('museum', 52), 'cathédrale catholique': ('place_of_worship', 58), 'aéroport': ('aerodrome', 80), 'bien culturel': ('lieu', 48),
        'ministère du Cameroun': ('government', 56), 'agence publique': ('government', 46), 'stade': ('stadium', 64), 'ville': ('ville', 80), 'établissement scolaire': ('school', 42),
        'bâtiment scolaire': ('school', 40), 'chefferie traditionnelle au Cameroun': ('lieu', 42), 'parc national': ('lieu', 40), 'village du Cameroun': ('village', 40), 'village': ('village', 40),
        'localité': ('village', 40), 'marché': ('marketplace', 60), 'ambassade': ('embassy', 54), 'gare ferroviaire': ('station', 60), 'hôtel': ('hotel', 50), 'palais': ('lieu', 54),
        'stade de football': ('stadium', 64), 'monument': ('monument', 52), 'bâtiment': ('batiment', 40), 'église': ('place_of_worship', 46), 'centre commercial': ('shop', 56), 'port': ('lieu', 56)}
seen = {}
for x in json.load(open(os.path.join(src, 'wikidata', 'lieux.json'), encoding='utf8'))['results']['bindings']:
    kind = WIKI.get(x.get('typeLabel', {}).get('value'))
    m = re.match(r'Point\(([-0-9.]+) ([-0-9.]+)\)', x['coord']['value'])
    name = x.get('fr', x.get('en', {})).get('value')
    if kind and m and name:
        q = x['item']['value'].rsplit('/', 1)[1]
        if q not in seen or kind[1] > seen[q][3][1]: seen[q] = (name, [x.get('en', {}).get('value')], (float(m[2]), float(m[1])), kind)
for q, (name, others, (lat, lon), (kind, weight)) in seen.items():
    add('wd' + q, re.sub(r'\s*\([^)]*\)$', '', name), others, kind, lat, lon, weight, 'wikidata')
print('Wikidata', len(places) - n)

# ---------------------------------------------------------------- GeoNames
n = len(places)
GEO = {'PPLC': ('ville', 100), 'PPLA': ('ville', 90), 'PPLA2': ('ville', 80), 'PPL': ('village', 32), 'PPLX': ('quartier', 72), 'PPLL': ('village', 28), 'AIRP': ('aerodrome', 78),
       'HTL': ('hotel', 44), 'RSTN': ('station', 56), 'HSP': ('hospital', 60), 'UNIV': ('university', 60), 'MKT': ('marketplace', 60), 'STDM': ('stadium', 60), 'PRT': ('lieu', 54)}
for line in open(os.path.join(src, 'geonames', 'CM.txt'), encoding='utf8'):
    f = line.rstrip('\n').split('\t')
    if f[7] in GEO and f[8] == 'CM':
        kind, weight = GEO[f[7]]
        add('gn' + f[0], f[1], [o for o in f[3].split(',') if len(o) > 3 and kind in ('ville', 'village', 'quartier')], kind, float(f[4]), float(f[5]), weight + (12 if int(f[14] or 0) > 20000 else 0), 'geonames')
print('GeoNames', len(places) - n)

# ---------------------------------------------------------------- Établissements de santé (OMS / KEMRI)
n = len(places)
for i, r in enumerate(json.load(open(os.path.join(src, 'sante', 'afrique-cm.json'), encoding='utf8'))):
    def mend(s):  # le fichier d'origine a perdu ses accents en route
        try: return s.encode('cp437').decode('utf8')
        except UnicodeError: return s
    lat, lon = float(r['Lat']), float(r['Long'])
    name = mend(r['Facility_n'])
    if lat and lon: add(f'oms{i}', name, [], 'hospital' if 'opital' in plain(name) or 'ospital' in plain(name) else 'clinic', lat, lon, 48, 'oms')
print('Santé', len(places) - n)

# ---------------------------------------------------------------- Repères : villes, quartiers, régions
db.sql('LOAD spatial')
regions = os.path.join(src, 'wof', 'whosonfirst-data-admin-cm-region-polygon.shp').replace('\\', '/')
cols = [r[0] for r in db.sql(f"DESCRIBE SELECT * FROM ST_Read('{regions}')").fetchall()]
REGION = {'adamaoua': 'Adamaoua', 'adamawa': 'Adamaoua', 'centre': 'Centre', 'est': 'Est', 'east': 'Est', 'extreme nord': 'Extrême-Nord', 'far north': 'Extrême-Nord', 'littoral': 'Littoral',
          'nord': 'Nord', 'north': 'Nord', 'nord ouest': 'Nord-Ouest', 'north west': 'Nord-Ouest', 'northwest': 'Nord-Ouest', 'ouest': 'Ouest', 'west': 'Ouest', 'sud': 'Sud', 'south': 'Sud',
          'sud ouest': 'Sud-Ouest', 'south west': 'Sud-Ouest', 'southwest': 'Sud-Ouest'}
class Grid:
    def __init__(self, size): self.size, self.cells = size, collections.defaultdict(list)
    def key(self, lat, lon): return int(lat / self.size), int(lon / self.size)
    def put(self, lat, lon, item): self.cells[self.key(lat, lon)].append(item)
    def near(self, lat, lon):
        a, b = self.key(lat, lon)
        return [x for i in (-1, 0, 1) for j in (-1, 0, 1) for x in self.cells.get((a + i, b + j), ())]

# La portée d'une ville : au-delà, un lieu n'est plus « à Yaoundé ».
REACH = {'douala': 17000, 'yaounde': 15000}
towns = Grid(0.2); quarters = Grid(0.05); villages = Grid(0.1); cities = {}
for p in places:
    if p.source not in ('osm', 'geonames'): continue
    if p.kind == 'ville' and (p.source == 'osm' or p.weight >= 80):
        reach = REACH.get(plain(p.name), 8000 if p.weight >= 95 else 5000)
        towns.put(p.lat, p.lon, (p, reach))
        if p.weight >= 85 and p.source == 'osm': cities.setdefault(plain(p.name), (p.lat, p.lon, reach))
    elif p.kind == 'village' and p.source == 'osm': villages.put(p.lat, p.lon, p)
def town(lat, lon):
    near = [(metres((lat, lon), (p.lat, p.lon)) / reach, p.source != 'osm', p.name) for p, reach in towns.near(lat, lon)]
    near = [x for x in near if x[0] <= 1]
    return min(near)[2] if near else None

# ---------------------------------------------------------------- Overture (Meta, Microsoft, Foursquare, AllThePlaces…)
n = len(places)
BASIC = {'hotel': 48, 'hospital': 62, 'college_university': 58, 'gas_station': 44, 'bank_or_credit_union': 42, 'pharmacy': 44, 'airport': 70, 'shopping_mall': 54, 'sport_stadium': 60, 'museum': 50}
o = duckdb.connect()
over = o.sql(f"""SELECT id, nom, genre, confidence, ville, lat, lon FROM '{os.path.join(src, 'overture', 'lieux.parquet').replace(chr(92), '/')}'
  WHERE pays='CM' AND confidence >= 0.5 AND coalesce(operating_status, 'open') NOT LIKE '%closed%' ORDER BY confidence DESC, id""").fetchall()
stack = collections.Counter((round(r[5], 4), round(r[6], 4)) for r in over)
lost = collections.Counter()
for ident, name, genre, confidence, city, lat, lon in over:
    if stack[(round(lat, 4), round(lon, 4))] >= 4: lost['point posé au centre de la ville'] += 1; continue
    home = cities.get(plain(city or ''))
    if home and metres((lat, lon), home) > home[2] * 1.6: lost['loin de la ville annoncée'] += 1; continue
    # « Hôpital Laquintinie de Douala » posé à 300 km de Douala : le nom dément le point.
    named = next((cities[c] for c in ('douala', 'yaounde', 'bafoussam', 'garoua', 'maroua', 'bamenda', 'kribi', 'limbe', 'buea', 'bertoua', 'ebolowa', 'ngaoundere')
                  if c in cities and c in plain(name or '').split()), None)
    if named and metres((lat, lon), named) > 40000 and not genre == 'travel_service': lost['loin de la ville de son nom'] += 1; continue
    add('ov' + ident.replace('-', ''), name, [], genre or 'lieu', lat, lon, BASIC.get(genre, 34) + (4 if confidence > 0.9 else 0), 'overture')
div = o.sql(f"SELECT id, nom, subtype, lat, lon FROM '{os.path.join(src, 'overture', 'divisions.parquet').replace(chr(92), '/')}' WHERE subtype IN ('microhood','neighborhood','macrohood')").fetchall()
for ident, name, subtype, lat, lon in div: add('ov' + ident.replace('-', ''), name, [], 'quartier', lat, lon, 74, 'overture')
print('Overture', len(places) - n, dict(lost))
# ---------------------------------------------------------------- Foursquare Open Source Places (Apache 2.0)
# Seulement le nom, la position, le genre et les dates : ni téléphone, ni e-mail, ni site web. Un lieu fermé, signalé
# (doublon, privé, inapproprié) ou vieux de plus de dix ans est écarté ; un lieu revu depuis 2022 passe devant les autres.
n = len(places)
FSQ = [('hospital', 'hospital'), ('medical center', 'clinic'), ('clinic', 'clinic'), ('doctor', 'doctors'), ('dentist', 'dentist'), ('pharmacy', 'pharmacy'),
       ('university', 'university'), ('college', 'college'), ('school', 'school'), ('library', 'library'), ('fuel station', 'fuel'), ('bank', 'bank'),
       ('atm', 'atm'), ('money transfer', 'money_transfer'), ('church', 'place_of_worship'), ('mosque', 'place_of_worship'), ('spiritual center', 'place_of_worship'),
       ('hotel', 'hotel'), ('lodging', 'hotel'), ('restaurant', 'restaurant'), ('bar', 'bar'), ('lounge', 'bar'), ('night club', 'nightclub'), ('café', 'cafe'),
       ('bakery', 'bakery'), ('fast food', 'fast_food'), ('market', 'marketplace'), ('shopping mall', 'shopping_mall'), ('bus station', 'bus_station'),
       ('bus stop', 'bus'), ('airport', 'airport'), ('train station', 'station'), ('embassy', 'embassy'), ('police', 'police'), ('post office', 'post_office'),
       ('government', 'government'), ('courthouse', 'courthouse'), ('stadium', 'stadium'), ('park', 'park'), ('museum', 'museum'), ('movie theater', 'cinema'),
       ('gym', 'fitness_centre'), ('retail', 'shop'), ('store', 'shop'), ('shop', 'shop')]
SKIP = ('residential building', 'apartment or condo', 'housing development', 'home (private)', 'residence', 'office', 'structure', 'building')
lost = collections.Counter()
fsq_rows = o.sql(f"""SELECT fsq_place_id, name, latitude, longitude, fsq_category_labels, substr(date_refreshed, 1, 4)::INT
  FROM '{os.path.join(src, 'foursquare', 'lieux-cm.parquet').replace(chr(92), '/')}'
  WHERE date_closed IS NULL AND name IS NOT NULL AND (unresolved_flags IS NULL OR len(unresolved_flags) = 0) ORDER BY fsq_place_id""").fetchall()
fsq_stack = collections.Counter((round(r[2], 4), round(r[3], 4)) for r in fsq_rows)
for ident, name, lat, lon, labels, year in fsq_rows:
    if (year or 0) < 2016: lost['revu avant 2016'] += 1; continue
    if fsq_stack[(round(lat, 4), round(lon, 4))] >= 4: lost['point posé au centre de la ville'] += 1; continue
    label = (labels or [''])[0].split('>')[-1].strip().lower()
    if any(x in label for x in SKIP): lost['bureau, logement ou simple bâtiment'] += 1; continue
    kind = next((k for word, k in FSQ if word in label), 'shop' if label else 'lieu')
    add('fsq' + ident, name, [], kind, lat, lon, (AMENITY.get(kind, 34) if kind in AMENITY else 34) - 6 + (4 if year >= 2022 else 0) - (6 if year < 2019 else 0), 'foursquare')
print('Foursquare', len(places) - n, dict(lost))

# Le genre décide du dessin et de la couleur sur la carte ; le premier mot du nom aide quand la source ne dit rien.
GENRE = {'sante': {'hospital', 'clinic', 'doctors', 'healthcare', 'dentist', 'health_centre'}, 'pharmacie': {'pharmacy'},
         'ecole': {'school', 'university', 'college', 'lycee', 'kindergarten', 'library', 'college_university', 'place_of_learning', 'elementary_school', 'high_school', 'preschool', 'specialty_school'},
         'marche': {'marketplace', 'shopping_mall'}, 'station': {'fuel', 'gas_station'}, 'banque': {'bank', 'bank_or_credit_union', 'atm', 'bureau_de_change', 'money_transfer'},
         'culte': {'place_of_worship', 'religious', 'christian_place_of_worship', 'muslim_place_of_worship', 'church', 'mosque'}, 'hotel': {'hotel', 'guest_house', 'hostel', 'motel', 'apartment', 'resort', 'lodging'},
         'resto': {'restaurant', 'bar', 'cafe', 'fast_food', 'nightclub', 'pub', 'bakery', 'coffee_shop', 'casual_eatery'},
         'transport': {'bus_station', 'station', 'bus', 'taxi', 'platform', 'stop_position', 'halt', 'ferry_terminal', 'aerodrome', 'terminal', 'airport'},
         'carrefour': {'carrefour'}, 'etat': {'townhall', 'police', 'post_office', 'embassy', 'courthouse', 'government', 'diplomatic', 'fire_station', 'prison', 'public_building'},
         'loisir': {'stadium', 'park', 'sports_centre', 'museum', 'attraction', 'zoo', 'theme_park', 'cinema', 'theatre', 'monument', 'memorial', 'pitch', 'sport_stadium', 'fitness_centre', 'gym', 'swimming_pool'},
         'ville': {'ville'}, 'quartier': {'quartier'}, 'village': {'village'}, 'rue': {'rue'}, 'commerce': {'shop'}}
BY_KIND = {k: g for g, ks in GENRE.items() for k in ks}
FIRST = [(r'(hopital|centre medical|centre de sante|clinique|polyclinique|cma|dispensaire|hospital|clinic)\b', 'sante'), (r'(pharmacie|pharmacy)\b', 'pharmacie'),
         (r'(ecole|lycee|college|universite|institut|groupe scolaire|school|government school|ces|cetic|ceg)\b', 'ecole'), (r'(marche|market)\b', 'marche'),
         (r'(total|totalenergies|tradex|oilibya|ola energy|station service|mrs|bocom|neptune|green oil|petrolex)\b', 'station'),
         (r'(eglise|paroisse|mosquee|chapelle|cathedrale|temple|church|eec|epc)\b', 'culte'), (r'(hotel|auberge|motel|residence hoteliere)\b', 'hotel'),
         (r'(restaurant|snack|bar|boulangerie|cafe|bakery)\b', 'resto'), (r'(carrefour|rond point|echangeur)\b', 'carrefour'),
         (r'(ministere|mairie|prefecture|sous prefecture|commissariat|ambassade|tribunal|delegation|gendarmerie|palais de justice)\b', 'etat'),
         (r'(banque|ecobank|afriland|uba|bicec|express union|cca bank|credit)\b', 'banque'), (r'(agence|gare)\b', 'transport'), (r'stade\b', 'loisir')]
def genre(q):
    known = BY_KIND.get(q['kind'])
    if known and known != 'commerce': return known
    words = plain(q['name'])
    return next((g for rule, g in FIRST if re.match(rule, words)), known or ('commerce' if q['sources'] & {'overture', 'foursquare'} else 'lieu'))
# ---------------------------------------------------------------- Doublons
RANK = {'osm': 0, 'wikidata': 1, 'overture': 2, 'foursquare': 3, 'geonames': 4, 'oms': 5}
# Un grand lieu (marché, hôpital, université, stade) est un point au milieu d'une grande surface : son double est plus loin.
WIDE = {'ville': 6000, 'village': 2500, 'quartier': 1500, 'aerodrome': 3000, 'rue': 0, 'marketplace': 800, 'hospital': 800, 'university': 1500,
        'stadium': 800, 'sport_stadium': 800}
AREA = {'ville', 'village', 'quartier'}
places.sort(key=lambda p: (RANK[p.source], -p.weight, p.id))
kept, where = [], collections.defaultdict(list)
for p in places:
    keys = {core(p.name)} | {core(x) for x in p.others if len(x) > 4}
    twin = None
    for k in keys:
        for i in where[k]:
            q = kept[i]
            if (p.kind in AREA) != (q['kind'] in AREA) and not (p.kind == 'lieu' or q['kind'] == 'lieu'): continue
            if (p.kind == 'rue') != (q['kind'] == 'rue'): continue
            if metres((p.lat, p.lon), (q['lat'], q['lon'])) <= max(WIDE.get(p.kind, 500), WIDE.get(q['kind'], 500), 500): twin = q; break
        if twin: break
    if twin:
        twin['others'] |= {x for x in {p.name} | p.others if plain(x) != plain(twin['name'])}
        twin['sources'].add(p.source)
        # La ville garde son rang de ville même si une autre source la dit « village ».
        if twin['kind'] in AREA and p.kind in AREA and p.weight > twin['weight']: twin['kind'], twin['weight'] = p.kind, p.weight
        else: twin['weight'] = max(twin['weight'], min(p.weight, twin['weight'] + 6))
        continue
    kept.append(dict(id=p.id, name=p.name, others=set(p.others), kind=p.kind, lat=p.lat, lon=p.lon, weight=p.weight, sources={p.source}))
    for k in keys: where[k].append(len(kept) - 1)
# « La Falaise » et « La Falaise Hotel » à quelques pas l'un de l'autre : le même endroit.
KINDS = {'hotel', 'restaurant', 'snack', 'bar', 'hospital', 'clinique', 'pharmacie', 'ecole', 'lycee', 'college', 'marche', 'boulangerie', 'supermarche', 'station', 'service', 'banque', 'bank', 'cameroun', 'cameroon', 'sa', 'sarl', 'agence'}
def bare(name): return frozenset(w for w in core(name).split() if w not in KINDS and len(w) > 1)
close, single = collections.defaultdict(list), []
for q in kept:
    mark = bare(q['name'])
    cell = (int(q['lat'] / 0.0015), int(q['lon'] / 0.0015))
    twin = None
    if mark and q['kind'] not in AREA | {'rue'}:
        for a in (-1, 0, 1):
            for b in (-1, 0, 1):
                for x in close.get((cell[0] + a, cell[1] + b, mark), ()):
                    if metres((q['lat'], q['lon']), (x['lat'], x['lon'])) < 120 and (genre(x) == genre(q) or 'lieu' in (genre(x), genre(q)) or 'commerce' in (genre(x), genre(q))): twin = x
        if twin:
            twin['others'] |= {x for x in {q['name']} | q['others'] if plain(x) != plain(twin['name'])}
            twin['sources'] |= q['sources']; twin['weight'] = max(twin['weight'], q['weight'])
            continue
        close[(*cell, mark)].append(q)
    single.append(q)
print('Réunis', len(places), '->', len(kept), '->', len(single))
kept = single

# ---------------------------------------------------------------- Précision : « Bastos, Yaoundé »
for q in kept:
    # Un quartier connu d'une seule petite source peut être mal posé : il se cherche, mais ne sert pas de repère aux autres.
    if q['kind'] == 'quartier' and ('osm' in q['sources'] or len(q['sources']) > 1): quarters.put(q['lat'], q['lon'], q)
db.sql("CREATE TEMP TABLE spots(i INTEGER, lat DOUBLE, lon DOUBLE)")
import tempfile
with tempfile.TemporaryDirectory() as tmp:
    f = os.path.join(tmp, 'p.csv').replace('\\', '/')
    with open(f, 'w') as h: h.writelines(f"{i},{q['lat']},{q['lon']}\n" for i, q in enumerate(kept))
    db.sql(f"INSERT INTO spots SELECT * FROM read_csv('{f}', header=false, columns={{'i':'INTEGER','lat':'DOUBLE','lon':'DOUBLE'}})")
field = 'name' if 'name' in cols else next(c for c in cols if 'name' in c)
region = {i: REGION.get(plain(r), None) for i, r in db.sql(f"SELECT s.i, r.{field} FROM spots s JOIN ST_Read('{regions}') r ON ST_Contains(r.geom, ST_Point(s.lon, s.lat))").fetchall()}
# Beaucoup de bâtiments portent seulement le nom de leur propriétaire : on garde ceux dont le nom dit ce que c'est.
BUILDING = re.compile(r'\b(immeuble|building|tour|palais|siege|centre|center|bloc|batiment|salle|galerie|maison d|maison de|complexe|residence|cite|foyer|bureau|bureaux|direction|office|usine|depot|agence|garage|laboratoire|bibliotheque|amphi|campus|pavillon|hall|foundation|fondation|service|services|societe|sarl|chefferie|camp|porte|entree|base|poste|parking|supermarche|boutique|magasin|shop|store)\b')
def private(q): return q['kind'] == 'batiment' and genre(q) == 'lieu' and len(q['sources']) == 1 and not BUILDING.search(plain(q['name']))
out, outside, owners = [], 0, []
for i, q in enumerate(kept):
    here_town, parts = town(q['lat'], q['lon']), []
    if q['kind'] == 'ville' or (q['kind'] == 'village' and not here_town): here_town = None
    else:
        if q['kind'] not in AREA:
            near = [(metres((q['lat'], q['lon']), (x['lat'], x['lon'])), x['name']) for x in quarters.near(q['lat'], q['lon'])]
            near = [x for x in near if x[0] < 1500 and plain(x[1]) != plain(q['name'])]
            if near: parts.append(min(near)[1])
        if here_town and plain(here_town) != plain(q['name']): parts.append(here_town)
        elif not here_town:
            near = [(metres((q['lat'], q['lon']), (x.lat, x.lon)), x.name) for x in villages.near(q['lat'], q['lon'])]
            near = [x for x in near if x[0] < 4000 and plain(x[1]) != plain(q['name'])]
            if near and not parts: parts.append(min(near)[1])
    if i not in region: outside += 1; continue  # de l'autre côté de la frontière
    if not here_town and region[i]: parts.append(region[i])
    if private(q): owners.append(q['name']); continue
    weight = min(100, q['weight'] + 3 * (len(q['sources']) - 1))
    others = sorted(q['others'], key=lambda x: (len(x), x))[:6]
    out.append((q['id'], q['name'], '|'.join(others), ', '.join(dict.fromkeys(parts)), f"{q['lat']:.6f}", f"{q['lon']:.6f}", str(weight), '+'.join(sorted(q['sources'])), genre(q)))
out.sort(key=lambda r: (-int(r[6]), r[0]))
os.makedirs(os.path.dirname(OUT), exist_ok=True)
with open(OUT, 'wb') as raw, gzip.GzipFile(fileobj=raw, mode='wb', compresslevel=9, mtime=0) as z:
    z.write(('\n'.join('\t'.join(r) for r in out) + '\n').encode('utf8'))
print('Écrits', len(out), 'hors du pays', outside, 'bâtiments au nom de leur propriétaire', len(owners), 'octets', os.path.getsize(OUT))
print(collections.Counter(s for r in out for s in r[7].split('+')))
print(collections.Counter(r[8] for r in out).most_common())
if len(sys.argv) > 2: print(owners[::max(1, len(owners) // 40)])
