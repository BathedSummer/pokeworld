// Fetch the Chinese display names and capture rates used by the mapping
// generator from the PokeAPI CSV dataset (https://github.com/PokeAPI/pokeapi,
// data/v2/csv), and store them in a local cache file that gen-mapping.js reads
// (tools/pokeapi-cache.json) so mapping generation can run offline.
//
// Usage:  node tools/fetch-pokeapi.js
//
// Only names (zh-Hans), species capture_rate and the USUM Alola dex numbers
// come from PokeAPI; all battle numbers come from Showdown's Gen 7 Dex.
// PokeAPI is a community dataset, not ROM material.

import { writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  SPECIES_CATALOG, d7, pokeapiSlug, basePokeapiSlug, abilityIdOf, movePokeapiSlug,
  moveUnion, abilityUnion, BALL_ITEMS,
} from './catalog.js';

const here = path.dirname(fileURLToPath(import.meta.url));
const CACHE_PATH = path.join(here, 'pokeapi-cache.json');
const CSV_BASE = 'https://raw.githubusercontent.com/PokeAPI/pokeapi/master/data/v2/csv/';

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function fetchText(name, tries = 8) {
  let lastErr;
  for (let i = 0; i < tries; i++) {
    try {
      const res = await fetch(CSV_BASE + name, { signal: AbortSignal.timeout(30000) });
      if (res.ok) return await res.text();
      lastErr = new Error('HTTP ' + res.status);
    } catch (err) {
      lastErr = err;
    }
    await sleep(500 * (i + 1));
  }
  throw new Error('fetch failed: ' + name + ' (' + (lastErr && lastErr.message) + ')');
}

/** Minimal CSV parser: handles quoted fields, embedded commas and "" escapes. */
export function parseCsv(text) {
  const rows = [];
  let row = [];
  let field = '';
  let inQuotes = false;
  let i = 0;
  const pushRow = () => { row.push(field); field = ''; rows.push(row); row = []; };
  while (i < text.length) {
    const ch = text[i];
    if (inQuotes) {
      if (ch === '"') {
        if (text[i + 1] === '"') { field += '"'; i += 2; continue; }
        inQuotes = false; i++; continue;
      }
      field += ch; i++; continue;
    }
    if (ch === '"') { inQuotes = true; i++; continue; }
    if (ch === ',') { row.push(field); field = ''; i++; continue; }
    if (ch === '\r') { i++; continue; }
    if (ch === '\n') { row.push(field); field = ''; rows.push(row); row = []; i++; continue; }
    field += ch; i++;
  }
  if (field.length || row.length) { row.push(field); rows.push(row); }
  const [header, ...body] = rows;
  if (!header) return [];
  return body
    .filter((r) => r.length === header.length)
    .map((r) => Object.fromEntries(header.map((h, idx) => [h, r[idx]])));
}

const num = (s) => (s === '' || s == null ? null : Number(s));

async function main() {
  const files = [
    'languages.csv', 'pokemon_species.csv', 'pokemon_species_names.csv', 'pokemon_dex_numbers.csv',
    'pokedexes.csv', 'moves.csv', 'move_names.csv', 'abilities.csv', 'ability_names.csv',
    'items.csv', 'item_names.csv',
  ];
  const raw = {};
  for (const f of files) {
    raw[f] = await fetchText(f);
    console.log('downloaded ' + f + ' (' + raw[f].length + ' bytes)');
  }

  const langRow = parseCsv(raw['languages.csv']).find((l) => l.identifier.toLowerCase() === 'zh-hans');
  if (!langRow) throw new Error('zh-hans language row not found');
  const langId = langRow.id;
  console.log('zh-Hans language id: ' + langId);

  const cache = {
    source: 'https://github.com/PokeAPI/pokeapi data/v2/csv',
    fetchedAt: new Date().toISOString(),
    species: {},
    moves: {},
    abilities: {},
    items: {},
    alolaDex: {},
  };
  const missing = [];

  // species: identifier -> {nameZh, captureRate}
  const speciesRows = parseCsv(raw['pokemon_species.csv']);
  const speciesName = new Map();
  for (const r of parseCsv(raw['pokemon_species_names.csv'])) {
    if (r.local_language_id === langId) speciesName.set(r.pokemon_species_id, r.name);
  }
  const speciesById = new Map(speciesRows.map((r) => [r.id, r]));
  for (const r of speciesRows) {
    const nameZh = speciesName.get(r.id) || null;
    cache.species[r.identifier] = { nameZh, captureRate: num(r.capture_rate) };
  }

  // USUM Alola dex: pokedexes identifier updated-alola -> number
  const dex = parseCsv(raw['pokedexes.csv']).find((p) => p.identifier === 'updated-alola');
  if (!dex) {
    missing.push('pokedex updated-alola');
  } else {
    for (const r of parseCsv(raw['pokemon_dex_numbers.csv'])) {
      if (r.pokedex_id !== dex.id) continue;
      const sp = speciesById.get(r.species_id);
      if (sp) cache.alolaDex[sp.identifier] = num(r.pokedex_number);
    }
    console.log('updated-alola pokedex id ' + dex.id + ', entries ' + Object.keys(cache.alolaDex).length);
  }

  // moves: identifier -> nameZh
  const moveName = new Map();
  for (const r of parseCsv(raw['move_names.csv'])) {
    if (r.local_language_id === langId) moveName.set(r.move_id, r.name);
  }
  for (const r of parseCsv(raw['moves.csv'])) {
    const nameZh = moveName.get(r.id) || null;
    cache.moves[r.identifier] = { nameZh };
  }

  // abilities: identifier -> nameZh
  const abilityName = new Map();
  for (const r of parseCsv(raw['ability_names.csv'])) {
    if (r.local_language_id === langId) abilityName.set(r.ability_id, r.name);
  }
  for (const r of parseCsv(raw['abilities.csv'])) {
    const nameZh = abilityName.get(r.id) || null;
    cache.abilities[r.identifier] = { nameZh };
  }

  // items: identifier -> nameZh
  const itemName = new Map();
  for (const r of parseCsv(raw['item_names.csv'])) {
    if (r.local_language_id === langId) itemName.set(r.item_id, r.name);
  }
  for (const r of parseCsv(raw['items.csv'])) {
    const nameZh = itemName.get(r.id) || null;
    cache.items[r.identifier] = { nameZh };
  }

  // ---- coverage report against the catalog (slugs are PokeAPI identifiers) ----
  for (const slug of new Set(SPECIES_CATALOG.map(basePokeapiSlug))) {
    if (!cache.species[slug] || !cache.species[slug].nameZh) missing.push('species ' + slug);
  }
  for (const id of moveUnion()) {
    const slug = movePokeapiSlug(id);
    const hit = cache.moves[slug];
    if (!hit || !hit.nameZh) cache.moves[slug] = { nameZh: null, moveId: id };
    if (!hit || !hit.nameZh) missing.push('move ' + id + ' (' + slug + ')');
    else hit.moveId = id;
  }
  for (const name of abilityUnion()) {
    const slug = pokeapiSlug(name);
    const hit = cache.abilities[slug];
    if (!hit || !hit.nameZh) cache.abilities[slug] = { nameZh: null, abilityId: abilityIdOf(name) };
    if (!hit || !hit.nameZh) missing.push('ability ' + name + ' (' + slug + ')');
    else hit.abilityId = abilityIdOf(name);
  }
  for (const ball of BALL_ITEMS) {
    const hit = cache.items[ball.apiSlug];
    if (!hit || !hit.nameZh) missing.push('item ' + ball.apiSlug);
    else hit.itemId = ball.itemId;
  }

  // keep only the entries we need in the cache (smaller, self-documenting file)
  const keep = (obj, keys) => Object.fromEntries(keys.filter((k) => obj[k]).map((k) => [k, obj[k]]));
  cache.species = keep(cache.species, [...new Set(SPECIES_CATALOG.map(basePokeapiSlug))]);
  cache.moves = keep(cache.moves, moveUnion().map((id) => movePokeapiSlug(id)));
  cache.abilities = keep(cache.abilities, abilityUnion().map((n) => pokeapiSlug(n)));
  cache.items = keep(cache.items, BALL_ITEMS.map((b) => b.apiSlug));
  cache.alolaDex = keep(cache.alolaDex, [...new Set(SPECIES_CATALOG.map(basePokeapiSlug))]);

  writeFileSync(CACHE_PATH, JSON.stringify(cache, null, 2) + '\n', 'utf8');
  console.log('cache written: ' + CACHE_PATH);
  console.log(`species=${Object.keys(cache.species).length} moves=${Object.keys(cache.moves).length} abilities=${Object.keys(cache.abilities).length} items=${Object.keys(cache.items).length} alolaDex=${Object.keys(cache.alolaDex).length}`);
  if (missing.length) {
    console.log('MISSING (' + missing.length + '):');
    for (const m of missing) console.log('  ' + m);
  } else {
    console.log('MISSING: none');
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  main().catch((err) => {
    console.error(err);
    process.exit(1);
  });
}

