// Builds the simplified shapes of Cameroon's regions (Natural Earth, public domain) and of the towns' communes
// (geoBoundaries CMR ADM3, OpenStreetMap contributors, ODbL) for the admin's choropleth map
// (apps/admin/lib/src/cameroon_shapes.dart). Run once, by hand, when a town is added to CameroonCities.java:
//   npm install mapshaper@0.6   (in a scratch folder)
//   node formes-carte-admin.mjs ne_10m_admin_1_states_provinces.geojson geoBoundaries-CMR-ADM3.geojson cameroon_shapes.dart
// Sources: https://github.com/nvkelso/natural-earth-vector (geojson/) and https://www.geoboundaries.org/api/current/gbOpen/CMR/ADM3/
import fs from 'node:fs';
import mapshaper from 'mapshaper';

const [ne, adm3, out] = process.argv.slice(2);
const fix = (s) => { try { return decodeURIComponent(escape(s)); } catch { return s; } }; // mojibake "YaoundÃ©" -> "Yaoundé"
const plain = (s) => fix(s).normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replace(/[^a-z ]+/g, ' ').trim();

const REGIONS = { 'CM-AD': ['AD', 'Adamaoua'], 'CM-CE': ['CE', 'Centre'], 'CM-ES': ['ES', 'Est'], 'CM-EN': ['EN', 'Extrême-Nord'],
  'CM-LT': ['LT', 'Littoral'], 'CM-NO': ['NO', 'Nord'], 'CM-NW': ['NW', 'Nord-Ouest'], 'CM-OU': ['OU', 'Ouest'],
  'CM-SU': ['SU', 'Sud'], 'CM-SW': ['SW', 'Sud-Ouest'] };
// Town code -> its communes (plain names). Douala VI (Manoka, islands) and Garoua-Boulaï are left out.
const roman = (base, n) => Array.from({ length: n }, (_, i) => `${base} ${['i', 'ii', 'iii', 'iv', 'v', 'vi', 'vii'][i]}`);
const TOWNS = {
  YAOUNDE: roman('yaounde', 7), DOUALA: roman('douala', 5), BAFOUSSAM: roman('bafoussam', 3), BAMENDA: roman('bamenda', 3),
  GAROUA: roman('garoua', 3), MAROUA: roman('maroua', 3), NGAOUNDERE: roman('ngaoundere', 3), BERTOUA: roman('bertoua', 2),
  EBOLOWA: roman('ebolowa', 2), KRIBI: roman('kribi', 2), LIMBE: roman('limbe', 3), BUEA: ['buea'], KUMBA: roman('kumba', 3),
  EDEA: [...roman('edea', 2), 'edea'], NKONGSAMBA: roman('nkongsamba', 3), DSCHANG: ['dschang'], FOUMBAN: ['foumban'],
  MBALMAYO: ['mbalmayo'], SANGMELIMA: ['sangmelima'], KOUSSERI: ['kousseri', 'kousseri i', 'kousseri ii'], LOUM: ['loum'],
  OBALA: ['obala'], BAFANG: ['bafang'], MBOUDA: ['mbouda'], BATOURI: ['batouri'], MEIGANGA: ['meiganga'], KUMBO: ['kumbo'],
};

// Regions: only Cameroon's, tagged.
const neAll = JSON.parse(fs.readFileSync(ne, 'utf8'));
const regions = { type: 'FeatureCollection', features: neAll.features.filter((f) => f.properties.adm0_a3 === 'CMR').map((f) => ({
  type: 'Feature', geometry: f.geometry, properties: { code: REGIONS[f.properties.iso_3166_2][0] } })) };
if (regions.features.length !== 10) throw new Error('regions ' + regions.features.length);

// Communes of the towns, tagged with their town.
const a3 = JSON.parse(fs.readFileSync(adm3, 'utf8'));
const byName = new Map();
for (const f of a3.features) byName.set(plain(f.properties.shapeName), f);
const towns = { type: 'FeatureCollection', features: [] };
const report = {};
for (const [code, names] of Object.entries(TOWNS)) {
  const found = names.filter((n) => byName.has(n));
  report[code] = found;
  for (const n of found) towns.features.push({ type: 'Feature', geometry: byName.get(n).geometry, properties: { code } });
}
const LABELS = { YAOUNDE: 'Yaoundé', DOUALA: 'Douala', BAFOUSSAM: 'Bafoussam', BAMENDA: 'Bamenda', GAROUA: 'Garoua', MAROUA: 'Maroua',
  NGAOUNDERE: 'Ngaoundéré', BERTOUA: 'Bertoua', EBOLOWA: 'Ebolowa', KRIBI: 'Kribi', LIMBE: 'Limbé', BUEA: 'Buea', KUMBA: 'Kumba',
  EDEA: 'Édéa', NKONGSAMBA: 'Nkongsamba', DSCHANG: 'Dschang', FOUMBAN: 'Foumban', MBALMAYO: 'Mbalmayo', SANGMELIMA: 'Sangmélima',
  KOUSSERI: 'Kousseri', LOUM: 'Loum', OBALA: 'Obala', BAFANG: 'Bafang', MBOUDA: 'Mbouda', BATOURI: 'Batouri', MEIGANGA: 'Meiganga',
  KUMBO: 'Kumbo' };
const missing = Object.entries(report).filter(([, v]) => v.length === 0).map(([k]) => k);

async function run(fc, cmd) {
  const res = await mapshaper.applyCommands(`-i in.json ${cmd} -o out.json format=geojson precision=0.001`, { 'in.json': JSON.stringify(fc) });
  return JSON.parse(res['out.json']);
}
const regionsOut = await run(regions, '-simplify interval=1500 keep-shapes -filter-islands min-area=30km2 remove-empty');
const townsOut = await run(towns, '-dissolve2 code -simplify interval=250 keep-shapes -filter-islands min-area=2km2 remove-empty');

// Flat rings [lat, lng, ...], outer rings only (no holes worth drawing at this scale), clockwise or not.
const rings = (g) => (g.type === 'Polygon' ? [g.coordinates] : g.coordinates).map((p) => p[0]).map((r) => r.slice(0, -1).flatMap(([x, y]) => [y, x]));
const dart = (nums) => '[' + nums.map((v) => Number(v.toFixed(3))).join(',') + ']';
let pts = 0;
const reg = regionsOut.features.map((f) => { const rs = rings(f.geometry); pts += rs.reduce((s, r) => s + r.length / 2, 0);
  const [code, label] = Object.values(REGIONS).find(([c]) => c === f.properties.code); return { code, label, rs }; })
  .sort((a, b) => a.label.localeCompare(b.label, 'fr'));
const tw = townsOut.features.map((f) => { const rs = rings(f.geometry); pts += rs.reduce((s, r) => s + r.length / 2, 0); return { code: f.properties.code, rs }; })
  .sort((a, b) => a.code.localeCompare(b.code));

let s = `// GENERATED by a one-off script from the two sources below; do not edit by hand.
//
// Regions: Natural Earth, Admin 1 – States, Provinces, 1:10m (https://www.naturalearthdata.com), public domain.
// Towns: the communes (arrondissements) that make up each town, from geoBoundaries CMR ADM3 (boundary CMR-ADM3-9386221,
// 2017, https://www.geoboundaries.org), drawn from OpenStreetMap: © OpenStreetMap contributors. This derived data (the
// \`cameroonTownShapes\` below) is made available under the Open Database License 1.0
// (https://opendatacommons.org/licenses/odbl/1-0/); the credit is shown under the map.
//
// Simplified (regions about 1.5 km, towns about 250 m) and rounded to 0.001 degree (about 100 m): a map for counts,
// not a survey. Each ring is flat: latitude, longitude, latitude, longitude...

/// A shape on the map: its code, its outer rings.
class CameroonShape {
  const CameroonShape(this.code, this.label, this.rings);
  final String code, label;
  final List<List<double>> rings;
}

/// The ten regions, in French alphabetical order.
const cameroonRegionShapes = <CameroonShape>[
`;
for (const r of reg) s += `  CameroonShape('${r.code}', '${r.label}', [${r.rs.map(dart).join(',\n      ')}]),\n`;
s += `];\n\n/// The towns of the server's list (CameroonCities.java), their communes merged, by code.\nconst cameroonTownShapes = <CameroonShape>[\n`;
for (const t of tw) s += `  CameroonShape('${t.code}', '${LABELS[t.code]}', [${t.rs.map(dart).join(',\n      ')}]),\n`;
s += `];\n`;
fs.writeFileSync(out, s);
console.log(JSON.stringify({ points: pts, bytes: s.length, missing, report }, null, 0));
