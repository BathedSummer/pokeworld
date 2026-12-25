// Mapping data (data/usum/mapping/*.json) used by the sidecar.
// Paths are resolved from this file (import.meta.url), never from cwd.
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));

/** <repo>/data/usum/mapping, overridable with POKEWORLD_MAPPING_DIR (tests, fixtures). */
export const MAPPING_DIR = process.env.POKEWORLD_MAPPING_DIR
  ? path.resolve(process.env.POKEWORLD_MAPPING_DIR)
  : path.resolve(here, '..', '..', '..', 'data', 'usum', 'mapping');

const DEFAULT_CATCH_RATE = 45;

/** Built-in ball table (used when items.json is missing/unreadable). Keeps contract §2.5. */
const DEFAULT_BALLS = [
  { itemId: 'pokeball', nameZh: '精灵球', kind: 'ball', catchMultiplier: 1.0 },
  { itemId: 'greatball', nameZh: '超级球', kind: 'ball', catchMultiplier: 1.5 },
  { itemId: 'ultraball', nameZh: '高级球', kind: 'ball', catchMultiplier: 2.0 },
  { itemId: 'masterball', nameZh: '大师球', kind: 'ball', catchMultiplier: null },
];

function readMapping(fileName) {
  const file = path.join(MAPPING_DIR, fileName);
  try {
    return JSON.parse(readFileSync(file, 'utf8'));
  } catch (err) {
    const msg = err && err.code === 'ENOENT' ? 'not found' : `unreadable (${err && err.message})`;
    process.stderr.write(`[sidecar] mapping ${file} ${msg}; continuing with fallbacks\n`);
    return null;
  }
}

const speciesJson = readMapping('species.json');
const movesJson = readMapping('moves.json');
const abilitiesJson = readMapping('abilities.json');
const itemsJson = readMapping('items.json');

/** @type {Map<string, object>} */
export const speciesById = new Map();
for (const entry of Array.isArray(speciesJson?.species) ? speciesJson.species : []) {
  if (entry && typeof entry.speciesId === 'string') speciesById.set(entry.speciesId, entry);
}

/** @type {Map<string, object>} */
export const movesById = new Map();
for (const entry of Array.isArray(movesJson?.moves) ? movesJson.moves : []) {
  if (entry && typeof entry.moveId === 'string') movesById.set(entry.moveId, entry);
}

/** @type {Map<string, object>} */
export const abilitiesById = new Map();
for (const entry of Array.isArray(abilitiesJson?.abilities) ? abilitiesJson.abilities : []) {
  if (entry && typeof entry.abilityId === 'string') abilitiesById.set(entry.abilityId, entry);
}

/** Ball table in items.json order (pokeball, greatball, ultraball, masterball). */
export const balls = (() => {
  const fromFile = Array.isArray(itemsJson?.items) ? itemsJson.items.filter((it) => it && it.kind === 'ball') : [];
  return fromFile.length ? fromFile : DEFAULT_BALLS.slice();
})();

/** @type {Map<string, object>} */
export const ballsById = new Map(balls.map((b) => [b.itemId, b]));

/** USUM catch rate for a Showdown species id; species missing from species.json → 45. */
export function catchRateOf(speciesId) {
  const entry = speciesById.get(speciesId);
  const rate = entry && Number.isFinite(entry.catchRate) ? entry.catchRate : DEFAULT_CATCH_RATE;
  return rate;
}

export function nameZhOfSpecies(speciesId) {
  return speciesById.get(speciesId)?.nameZh ?? null;
}

export function nameZhOfMove(moveId) {
  return movesById.get(moveId)?.nameZh ?? null;
}

export function nameZhOfAbility(abilityId) {
  return abilitiesById.get(abilityId)?.nameZh ?? null;
}
