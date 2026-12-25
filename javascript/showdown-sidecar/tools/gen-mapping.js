// Generate data/usum/mapping/{species,moves,abilities,items}.json from
// Showdown's Gen 7 Dex (battle numbers) + tools/pokeapi-cache.json (Chinese
// names, capture rates, USUM Alola dex numbers).
//
// Usage:  node tools/gen-mapping.js      (offline, uses the committed cache)

import { writeFileSync, readFileSync, mkdirSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  SPECIES_CATALOG, d7, pokeapiSlug, basePokeapiSlug, abilityIdOf, movePokeapiSlug,
  moveUnion, abilityUnion, defaultMoves, BALL_ITEMS,
} from './catalog.js';

const here = path.dirname(fileURLToPath(import.meta.url));
const OUT_DIR = path.resolve(here, '..', '..', '..', 'data', 'usum', 'mapping');
const CACHE_PATH = path.join(here, 'pokeapi-cache.json');

const cache = JSON.parse(readFileSync(CACHE_PATH, 'utf8'));
const problems = [];

function needZh(kind, slug) {
  const entry = cache[kind][slug];
  if (!entry || !entry.nameZh) {
    problems.push(`${kind} zh name missing for ${slug}`);
    return null;
  }
  return entry.nameZh;
}

// ---------------------------------------------------------------- species
function buildSpecies() {
  const out = [];
  for (const id of SPECIES_CATALOG) {
    const sp = d7.species.get(id);
    if (!sp.exists) {
      problems.push('unknown species ' + id);
      continue;
    }
    const baseSlug = basePokeapiSlug(id);
    const base = cache.species[baseSlug];
    if (!base || !base.nameZh) {
      problems.push('species zh name missing for ' + id + ' (' + baseSlug + ')');
      continue;
    }
    let nameZh = base.nameZh;
    if (/-Alola$/.test(sp.name)) nameZh = base.nameZh + '（阿罗拉的样子）';
    const bs = sp.baseStats;
    out.push({
      speciesId: id,
      nationalDex: sp.num,
      alolaDex: cache.alolaDex[baseSlug] ?? null,
      nameZh,
      types: sp.types.map((t) => t.toLowerCase()),
      catchRate: typeof base.captureRate === 'number' ? base.captureRate : 45,
      baseStats: { hp: bs.hp, atk: bs.atk, def: bs.def, spa: bs.spa, spd: bs.spd, spe: bs.spe },
    });
  }
  return out;
}

// ---------------------------------------------------------------- moves
function buildMoves() {
  const out = [];
  for (const id of moveUnion()) {
    const mv = d7.moves.get(id);
    if (!mv.exists) {
      problems.push('unknown move ' + id);
      continue;
    }
    const slug = movePokeapiSlug(id);
    const nameZh = needZh('moves', slug);
    out.push({
      moveId: id,
      nameZh,
      type: mv.type.toLowerCase(),
      category: mv.category.toLowerCase(),
      power: mv.basePower > 0 ? mv.basePower : null,
      accuracy: typeof mv.accuracy === 'number' ? mv.accuracy : null,
      pp: mv.pp,
    });
  }
  return out;
}

// ---------------------------------------------------------------- abilities
function buildAbilities() {
  const out = [];
  for (const name of abilityUnion()) {
    const id = abilityIdOf(name);
    const ab = d7.abilities.get(id);
    if (!ab.exists) {
      problems.push('unknown ability ' + name + ' -> ' + id);
      continue;
    }
    const slug = pokeapiSlug(name);
    const nameZh = needZh('abilities', slug);
    out.push({ abilityId: id, nameZh });
  }
  return out;
}

// ---------------------------------------------------------------- items
function buildItems() {
  const out = [];
  for (const ball of BALL_ITEMS) {
    const nameZh = needZh('items', ball.apiSlug);
    out.push({
      itemId: ball.itemId,
      nameZh,
      kind: 'ball',
      catchMultiplier: ball.itemId === 'pokeball' ? 1.0 : ball.itemId === 'greatball' ? 1.5 : ball.itemId === 'ultraball' ? 2.0 : null,
    });
  }
  return out;
}

// ---------------------------------------------------------------- main
function main() {
  const species = buildSpecies();
  const moves = buildMoves();
  const abilities = buildAbilities();
  const items = buildItems();

  // Coverage self-check: every species' default moves at every level must be
  // in moves.json.
  const moveSet = new Set(moves.map((m) => m.moveId));
  for (const s of species) {
    for (let lv = 1; lv <= 100; lv++) {
      for (const mv of defaultMoves(s.speciesId, lv)) {
        if (!moveSet.has(mv)) problems.push(`default move ${mv} of ${s.speciesId} L${lv} not in moves.json`);
      }
    }
  }
  // Ability coverage: every ability of every catalog species must be mapped.
  const abSet = new Set(abilities.map((a) => a.abilityId));
  for (const id of SPECIES_CATALOG) {
    const sp = d7.species.get(id);
    for (const [slot, name] of Object.entries(sp.abilities || {})) {
      if (!name) continue;
      if (!abSet.has(abilityIdOf(name))) problems.push(`ability ${name} (${slot}) of ${id} not in abilities.json`);
    }
  }

  if (problems.length) {
    console.error('PROBLEMS (' + problems.length + '):');
    for (const p of problems.slice(0, 50)) console.error('  ' + p);
    if (problems.length > 50) console.error('  ...');
    process.exitCode = 1;
  }

  mkdirSync(OUT_DIR, { recursive: true });
  const write = (name, obj) => {
    const file = path.join(OUT_DIR, name);
    writeFileSync(file, JSON.stringify(obj, null, 2) + '\n', 'utf8');
    console.log('wrote ' + file);
  };
  write('species.json', { schema: 1, species });
  write('moves.json', { schema: 1, moves });
  write('abilities.json', { schema: 1, abilities });
  write('items.json', { schema: 1, items });

  const alolaCount = species.filter((s) => s.alolaDex != null).length;
  console.log(`species=${species.length} (alolaDex set: ${alolaCount}/${species.length}) moves=${moves.length} abilities=${abilities.length} items=${items.length}`);
}

main();

