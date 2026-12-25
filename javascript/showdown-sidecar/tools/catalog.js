// Shared catalog for the mapping-data generators (not used at runtime).
//
// SPECIES_CATALOG is the mapping validation set: ~84 species covering the
// early USUM Alola dex (starters and their evolutions, early birds/bugs/rats,
// Alolan forms and a few common later-game species used by battle rules and
// test vectors).
//
// The move/ability unions are derived from Showdown's Gen 7 Dex:
//   - moves: every default learnset move (contract §2.2) of every species in
//     the catalog for level 1..100, plus a few vector-only extras;
//   - abilities: every ability reachable through those species' first regular
//     ability slot (plus any other non-hidden slot, for safety).

import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const { Dex } = require('pokemon-showdown');

export const DEX = Dex;
export const d7 = Dex.mod('gen7');

export const SPECIES_CATALOG = [
  // USUM Alola dex, early routes + starter lines
  'rowlet', 'dartrix', 'decidueye', 'litten', 'torracat', 'incineroar', 'popplio', 'brionne', 'primarina',
  'pikipek', 'trumbeak', 'toucannon', 'yungoos', 'gumshoos', 'grubbin', 'charjabug', 'vikavolt',
  'crabrawler', 'crabominable', 'oricorio', 'cutiefly', 'ribombee', 'rockruff', 'lycanroc', 'wishiwashi',
  'mareanie', 'toxapex', 'mudbray', 'mudsdale', 'dewpider', 'araquanid', 'fomantis', 'lurantis',
  'morelull', 'shiinotic', 'salandit', 'salazzle',
  // Classic lines (Kanto/Johto) and Alolan forms
  'caterpie', 'metapod', 'butterfree', 'weedle', 'kakuna', 'beedrill', 'pidgey', 'pidgeotto', 'pidgeot',
  'rattata', 'raticate', 'rattataalola', 'raticatealola', 'pichu', 'pikachu', 'raichu', 'raichualola',
  'zubat', 'golbat', 'spearow', 'fearow', 'magikarp', 'gyarados', 'eevee', 'snorlax', 'lapras',
  'smeargle', 'diglett', 'diglettalola', 'meowth', 'meowthalola', 'psyduck', 'abra', 'machop', 'geodude',
  'grimer', 'gastly', 'vulpix', 'vulpixalola', 'sandshrew', 'sandshrewalola', 'marowak', 'exeggutor',
  'muk', 'persian', 'golem', 'dugtrio',
  // Rule/vector species (weather setters, status moves, resistance/immunity, heal/boost traces)
  'bulbasaur', 'charmander', 'squirtle', 'poliwag', 'paras', 'dunsparce', 'castform',
  'ninetales', 'wingull', 'groudon', 'kyogre', 'mewtwo',
];

/** Normalize a Showdown display name into a PokeAPI resource slug. */
export function pokeapiSlug(name) {
  return String(name)
    .toLowerCase()
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/['.:]/g, '')
    .replace(/[^a-z0-9-]+/g, '-')
    .replace(/-+/g, '-')
    .replace(/^-|-$/g, '');
}

export function speciesPokeapiSlug(speciesId) {
  const sp = d7.species.get(speciesId);
  if (!sp.exists) throw new Error('unknown species ' + speciesId);
  return pokeapiSlug(sp.name);
}

/** Showdown move id -> PokeAPI identifier aliases (spelling differences). */
export const POKEAPI_MOVE_ALIASES = { visegrip: 'vice-grip' };

export function movePokeapiSlug(moveId) {
  return POKEAPI_MOVE_ALIASES[moveId] || pokeapiSlug(d7.moves.get(moveId).name);
}

/** PokeAPI species slug for a (possibly Alolan) form: forms reuse the base species. */
export function basePokeapiSlug(speciesId) {
  const sp = d7.species.get(speciesId);
  if (!sp.exists) throw new Error('unknown species ' + speciesId);
  return pokeapiSlug(sp.baseSpecies);
}

/**
 * Contract §2.2 default move derivation:
 *   for each learnset entry matching /^7L(\d+)$/ with level <= wanted level,
 *   keep the highest level per move; sort by level desc, then moveId asc;
 *   take the first 4; if none, ['tackle'].
 */
export function defaultMoves(speciesId, level) {
  const ls = d7.data.Learnsets[speciesId];
  if (!ls) return ['tackle'];
  const best = new Map();
  for (const mv of Object.keys(ls.learnset)) {
    for (const src of ls.learnset[mv]) {
      const m = /^7L(\d+)$/.exec(src);
      if (!m) continue;
      const lv = parseInt(m[1], 10);
      if (lv > level) continue;
      if (!best.has(mv) || best.get(mv) < lv) best.set(mv, lv);
    }
  }
  const arr = [...best.entries()].map(([mv, lv]) => ({ mv, lv }));
  arr.sort((a, b) => b.lv - a.lv || (a.mv < b.mv ? -1 : a.mv > b.mv ? 1 : 0));
  const out = arr.slice(0, 4).map((e) => e.mv);
  return out.length ? out : ['tackle'];
}

/** Moves needed by the mapping (default learnset union over level 1..100 + extras). */
export function moveUnion() {
  const set = new Set();
  for (const id of SPECIES_CATALOG) {
    const ls = d7.data.Learnsets[id];
    if (!ls) continue;
    for (const mv of Object.keys(ls.learnset)) {
      for (const src of ls.learnset[mv]) {
        const m = /^7L(\d+)$/.exec(src);
        if (m && parseInt(m[1], 10) >= 1) set.add(mv);
      }
    }
  }
  // Vector-only extras (hidden filler + status moves used in rule vectors).
  // `glare` is used by the par-glare test vector (dunsparce is not in the catalog).
  for (const extra of ['splash', 'celebrate', 'holdhands', 'protect', 'surf', 'waterfall', 'thunderbolt', 'flamethrower', 'glare']) {
    if (d7.moves.get(extra).exists) set.add(extra);
  }
  return [...set].sort();
}

/** Abilities: every non-hidden and hidden ability slot reachable from the catalog. */
export function abilityUnion() {
  const set = new Set();
  for (const id of SPECIES_CATALOG) {
    const sp = d7.species.get(id);
    if (!sp.exists) continue;
    for (const name of Object.values(sp.abilities || {})) {
      if (name) set.add(name);
    }
  }
  return [...set].sort();
}

export function abilityIdOf(name) {
  return String(name).toLowerCase().replace(/[^a-z0-9]/g, '');
}

/** The four ball items (contract §6 items.json). */
export const BALL_ITEMS = [
  { itemId: 'pokeball', apiSlug: 'poke-ball' },
  { itemId: 'greatball', apiSlug: 'great-ball' },
  { itemId: 'ultraball', apiSlug: 'ultra-ball' },
  { itemId: 'masterball', apiSlug: 'master-ball' },
];
