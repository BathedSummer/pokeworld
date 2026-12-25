// Incremental cache filler: fetches zh-Hans names / capture rates / USUM Alola dex numbers
// for catalog entries that tools/pokeapi-cache.json is missing, via the public pokeapi.co API
// (raw.githubusercontent.com is unreachable from this machine, pokeapi.co is).
//
// Usage:  node tools/fill-cache-pokeapi.mjs
//
// It only ADDS cache entries for slugs the catalog needs; existing entries are kept as-is.
// After it runs, `node tools/gen-mapping.js` regenerates data/usum/mapping/*.json from the cache.

import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  SPECIES_CATALOG, pokeapiSlug, basePokeapiSlug, abilityIdOf, movePokeapiSlug,
  moveUnion, abilityUnion,
} from './catalog.js';

const here = path.dirname(fileURLToPath(import.meta.url));
const CACHE_PATH = path.join(here, 'pokeapi-cache.json');
const API = 'https://pokeapi.co/api/v2/';
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function getJson(url, tries = 4) {
  let lastErr;
  for (let i = 0; i < tries; i++) {
    try {
      const res = await fetch(url, { signal: AbortSignal.timeout(20000), headers: { 'user-agent': 'pokeworld-mapping-cache/1.0' } });
      if (res.ok) return await res.json();
      lastErr = new Error('HTTP ' + res.status);
      if (res.status === 404) return null;
    } catch (err) {
      lastErr = err;
    }
    await sleep(400 * (i + 1));
  }
  throw new Error(`fetch failed ${url}: ${lastErr && lastErr.message}`);
}

const zhHans = (names) => {
  const hit = (names || []).find((n) => n.language && /^zh-hans/i.test(n.language.name));
  return hit ? hit.name : null;
};

async function main() {
  const cache = JSON.parse(readFileSync(CACHE_PATH, 'utf8'));
  cache.species ||= {};
  cache.moves ||= {};
  cache.abilities ||= {};
  cache.alolaDex ||= {};
  const added = { species: 0, moves: 0, abilities: 0 };
  const missing = [];

  // species (base forms; Alolan forms reuse the base species)
  for (const slug of new Set(SPECIES_CATALOG.map(basePokeapiSlug))) {
    if (cache.species[slug] && cache.species[slug].nameZh) continue;
    const data = await getJson(API + 'pokemon-species/' + slug);
    if (!data) {
      missing.push('species ' + slug);
      continue;
    }
    cache.species[slug] = { nameZh: zhHans(data.names), captureRate: typeof data.capture_rate === 'number' ? data.capture_rate : null };
    const alola = (data.pokedex_numbers || []).find((p) => p.pokedex && p.pokedex.name === 'updated-alola');
    if (alola) cache.alolaDex[slug] = alola.entry_number;
    if (!cache.species[slug].nameZh) missing.push('species zh ' + slug);
    added.species++;
    await sleep(80);
  }

  // moves
  for (const id of moveUnion()) {
    const slug = movePokeapiSlug(id);
    if (cache.moves[slug] && cache.moves[slug].nameZh) continue;
    const data = await getJson(API + 'move/' + slug);
    if (!data) {
      missing.push(`move ${id} (${slug})`);
      continue;
    }
    cache.moves[slug] = { nameZh: zhHans(data.names), moveId: id };
    if (!cache.moves[slug].nameZh) missing.push(`move zh ${id} (${slug})`);
    added.moves++;
    await sleep(60);
  }

  // abilities
  for (const name of abilityUnion()) {
    const slug = pokeapiSlug(name);
    if (cache.abilities[slug] && cache.abilities[slug].nameZh) continue;
    const data = await getJson(API + 'ability/' + slug);
    if (!data) {
      missing.push(`ability ${name} (${slug})`);
      continue;
    }
    cache.abilities[slug] = { nameZh: zhHans(data.names), abilityId: abilityIdOf(name) };
    if (!cache.abilities[slug].nameZh) missing.push(`ability zh ${name} (${slug})`);
    added.abilities++;
    await sleep(60);
  }

  cache.fetchedAt = new Date().toISOString();
  cache.source = 'https://github.com/PokeAPI/pokeapi data/v2/csv + pokeapi.co API (incremental fill)';
  writeFileSync(CACHE_PATH, JSON.stringify(cache, null, 2) + '\n', 'utf8');
  console.log(`cache updated: +${added.species} species, +${added.moves} moves, +${added.abilities} abilities`);
  console.log(`totals: species=${Object.keys(cache.species).length} moves=${Object.keys(cache.moves).length} abilities=${Object.keys(cache.abilities).length}`);
  if (missing.length) {
    console.log('MISSING (' + missing.length + '):');
    for (const m of missing) console.log('  ' + m);
  } else {
    console.log('MISSING: none');
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
