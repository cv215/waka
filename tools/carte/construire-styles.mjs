// Builds the day and night styles of the Ouimoon map (MapLibre) into apps/mobile/assets/carte.
//
// Founder, 20 December 2026: the streets of his own map are far easier to read at night than OpenFreeMap's « dark », but
// the emoji of our places stay (« Garder les emoji »). So each style starts from OpenFreeMap's own (positron by day, dark
// at night) and takes from his map only the colours and drawing rules of the streets, the water and the buildings, with
// the colours of the street names that ride on them. Everything else stays OpenFreeMap's: ground, parks, borders, names
// of towns and districts, letters, shields, one-way arrows, sources and credits (OpenFreeMap, OpenMapTiles,
// OpenStreetMap). His pictograms, letters and name are not taken; his own raised buildings neither (the app raises ours,
// with his colours). The same evening (« qu'elle soit en 3D »): his light too, which shades the raised
// buildings, a little brighter at night.
//
//   node tools/carte/construire-styles.mjs <positron.json> <dark.json> <his day.json> <his night.json>
//
// positron.json and dark.json: https://tiles.openfreemap.org/styles/positron and /styles/dark, saved as they are.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const [positronFile, darkFile, dayFile, nightFile] = process.argv.slice(2);
if (!nightFile) {
  console.error('node tools/carte/construire-styles.mjs <positron.json> <dark.json> <day.json> <night.json>');
  process.exit(2);
}
const read = (file) => JSON.parse(fs.readFileSync(file, 'utf8'));
const out = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../apps/mobile/assets/carte');

/** His layers taken as they are (filters, widths, colours), in his order. */
const water = ['rives', 'eau', 'rivieres'];
const streets = ['service-bord', 'rues-bord', 'avenues-bord', 'secondaires-bord', 'boulevards-bord',
  'chemins', 'service', 'rues', 'avenues', 'secondaires', 'boulevards'];
const buildings = ['empreintes'];

/** OpenFreeMap's layers that his replace. */
const theirs = {
  positron: {
    water: ['water', 'waterway'],
    streets: ['tunnel_motorway_casing', 'tunnel_motorway_inner', 'highway_path', 'highway_minor', 'highway_major_casing',
      'highway_major_inner', 'highway_major_subtle', 'highway_motorway_casing', 'highway_motorway_inner',
      'highway_motorway_subtle', 'highway_motorway_bridge_casing', 'highway_motorway_bridge_inner'],
    buildings: ['building'],
    // Street names: the small streets' colours, or the main roads'.
    names: { 'highway-name-path': 'noms-rues', 'highway-name-minor': 'noms-rues', 'highway-name-major': 'noms-axes' },
  },
  dark: {
    water: ['water', 'waterway'],
    streets: ['highway_path', 'highway_minor', 'highway_major_casing', 'highway_major_inner', 'highway_major_subtle',
      'highway_motorway_casing', 'highway_motorway_inner', 'highway_motorway_subtle'],
    buildings: ['building'],
    names: { highway_name_other: 'noms-rues', highway_name_motorway: 'noms-axes' },
  },
};

const namePaint = ['text-color', 'text-halo-color', 'text-halo-width', 'text-halo-blur'];

/** His light, which only shades the raised buildings: nothing but its four settings. */
function lightOf(his, kind) {
  const light = his.light;
  const keys = ['anchor', 'color', 'intensity', 'position'];
  if (!light || Object.keys(light).some((k) => !keys.includes(k)) || keys.some((k) => light[k] === undefined)) {
    throw new Error(`the light of his ${kind === 'dark' ? 'night' : 'day'} style is not a plain light`);
  }
  return structuredClone(light);
}

function build(base, his, kind, name) {
  const replace = theirs[kind];
  const take = (ids) => ids.map((id) => {
    const layer = his.layers.find((l) => l.id === id);
    if (!layer) throw new Error(`${id} is missing from his ${kind === 'dark' ? 'night' : 'day'} style`);
    if (layer.source !== 'openmaptiles' || layer.type === 'symbol') throw new Error(`${id} is not a street, water or building drawing`);
    return structuredClone(layer);
  });
  const gone = new Set([...replace.water, ...replace.streets, ...replace.buildings]);
  for (const id of gone) {
    if (!base.layers.some((l) => l.id === id)) throw new Error(`${id} is missing from OpenFreeMap's ${kind}`);
  }
  // His water goes over the land (after OpenFreeMap's last ground layer, where their waterway stood); his streets where
  // OpenFreeMap's paths stood (over the airports), his building footprints just over them, as on his map.
  const waterAt = replace.water.at(-1), streetsAt = 'highway_path';
  const layers = [];
  for (const layer of base.layers) {
    if (layer.id === waterAt) layers.push(...take(water));
    if (layer.id === streetsAt) layers.push(...take(streets), ...take(buildings));
    if (gone.has(layer.id)) continue;
    const copy = structuredClone(layer);
    const names = replace.names[layer.id];
    if (names) {
      const from = his.layers.find((l) => l.id === names);
      for (const key of namePaint) if (from.paint[key] !== undefined) (copy.paint ??= {})[key] = from.paint[key];
    }
    layers.push(copy);
  }
  for (const id of [...water, ...streets, ...buildings]) {
    if (layers.filter((l) => l.id === id).length !== 1) throw new Error(`${id} placed ${layers.filter((l) => l.id === id).length} times`);
  }
  return { version: 8, name, sources: base.sources, sprite: base.sprite, glyphs: base.glyphs, light: lightOf(his, kind), layers };
}

fs.mkdirSync(out, { recursive: true });
for (const [file, style] of [
  ['ouimoon-jour.json', build(read(positronFile), read(dayFile), 'positron', 'Ouimoon jour')],
  ['ouimoon-nuit.json', build(read(darkFile), read(nightFile), 'dark', 'Ouimoon nuit')],
]) {
  fs.writeFileSync(path.join(out, file), `${JSON.stringify(style, null, 1)}\n`);
  console.log(`${file}: ${style.layers.length} layers`);
}
