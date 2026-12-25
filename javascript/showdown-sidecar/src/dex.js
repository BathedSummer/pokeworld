// Gen 7 Dex helpers on top of pokemon-showdown's Dex.
import { d7, toID } from './showdown.js';

/** @type {Map<string, import('pokemon-showdown').Species | null>} */
const speciesCache = new Map();

/** Look up a species by any Showdown id/name; null when it does not exist in Gen 7. */
export function findSpecies(speciesId) {
  const sid = toID(speciesId);
  if (!sid) return null;
  if (speciesCache.has(sid)) return speciesCache.get(sid);
  const sp = d7.species.get(sid);
  const found = sp && sp.exists ? sp : null;
  speciesCache.set(sid, found);
  return found;
}

export function typesOf(sp) {
  return sp.types.map((t) => String(t).toLowerCase());
}

/**
 * HP of a set built per contract §2.2: IV 31 / EV 0 / neutral nature.
 * Shedinja is always 1 HP in Showdown; keep that special case.
 */
export function maxHpOf(sp, level) {
  if (sp.id === 'shedinja') return 1;
  return Math.floor(((2 * sp.baseStats.hp + 31) * level) / 100) + level + 10;
}

/**
 * Contract §2.2 default moves: for every move take its highest gen-7 level-up level
 * (`7L<n>`) that is <= level, sort by that level descending then moveId ascending, take 4.
 * No qualifying move → ["tackle"].
 * @returns {string[]}
 */
export function defaultMoves(sp, level) {
  const learnset = d7.data.Learnsets?.[sp.id]?.learnset;
  if (!learnset) return ['tackle'];
  const best = new Map();
  for (const moveId of Object.keys(learnset)) {
    const sources = learnset[moveId] || [];
    let top = -1;
    for (const src of sources) {
      const m = /^7L(\d+)$/.exec(src);
      if (!m) continue;
      const lv = parseInt(m[1], 10);
      if (lv <= level && lv > top) top = lv;
    }
    if (top >= 0) best.set(moveId, top);
  }
  const rows = [...best.entries()].map(([moveId, lv]) => ({ moveId, lv }));
  rows.sort((a, b) => b.lv - a.lv || (a.moveId < b.moveId ? -1 : a.moveId > b.moveId ? 1 : 0));
  const picked = rows.slice(0, 4).map((r) => r.moveId);
  return picked.length ? picked : ['tackle'];
}

/**
 * Showdown's real PP for a move on a default (max PP Ups) set.
 * battle.ts calculatePP(move, ppUps=3) is hard-coded by pokemon.ts (`ppUps = 3`),
 * so a freshly built set always starts with this value.
 */
export function fullPpOf(move) {
  if (move.noPPBoosts) return move.pp;
  return Math.floor((move.pp * 8) / 5);
}

/** Synthetic entry for Showdown's "Recharge" pseudo-move (not a real Dex move). */
const RECHARGE_ENTRY = Object.freeze({
  id: 'recharge',
  name: 'Recharge',
  type: 'normal',
  category: 'status',
  power: null,
  accuracy: null,
  pp: 1,
  maxpp: 1,
});

/**
 * Move row for `state.moves` / `dex` (contract §2.3). pp === maxpp === full PP.
 * Returns null for unknown ids.
 */
export function moveEntry(moveId) {
  const id = toID(moveId);
  if (!id) return null;
  if (id === 'recharge') return { ...RECHARGE_ENTRY };
  const mv = d7.moves.get(id);
  if (!mv.exists) return null;
  const maxpp = fullPpOf(mv);
  return {
    id: mv.id,
    name: mv.name,
    type: String(mv.type).toLowerCase(),
    category: String(mv.category).toLowerCase(),
    power: mv.basePower > 0 ? mv.basePower : null,
    accuracy: typeof mv.accuracy === 'number' ? mv.accuracy : null,
    pp: maxpp,
    maxpp,
  };
}

/** First non-hidden regular ability of a species ('' when there is none). */
export function firstRegularAbility(sp) {
  const slots = sp.abilities || {};
  for (const key of ['0', '1']) {
    if (typeof slots[key] === 'string' && slots[key]) return slots[key];
  }
  return '';
}

/** Team set: IV 31 / EV 0 / Hardy / no item / first regular ability. */
export function buildSet(sp, level, moveIds) {
  const set = {
    species: sp.name,
    item: '',
    moves: moveIds.slice(),
    nature: 'Hardy',
    evs: { hp: 0, atk: 0, def: 0, spa: 0, spd: 0, spe: 0 },
    ivs: { hp: 31, atk: 31, def: 31, spa: 31, spd: 31, spe: 31 },
    level,
  };
  const ability = firstRegularAbility(sp);
  if (ability) set.ability = ability;
  return set;
}

/**
 * Hidden 5th move used to make the wild Pokémon act on a failed ball throw
 * (contract §2.5). Must be a move whose output produces no normalized events:
 * splash → `-nothing`, celebrate/happyhour → `-activate`, focusenergy/magnetrise/laserfocus → `-start`.
 */
const FILLER_CANDIDATES = ['splash', 'celebrate', 'happyhour', 'focusenergy', 'magnetrise', 'laserfocus'];

export function chooseFiller(realMoveIds) {
  const used = new Set(realMoveIds);
  for (const id of FILLER_CANDIDATES) {
    if (used.has(id)) continue;
    const mv = d7.moves.get(id);
    if (mv.exists) return id;
  }
  // Unreachable for a 4-move team (6 silent candidates); fall back to splash.
  return 'splash';
}

/**
 * Validate a user supplied `moves` array (1..4 real move ids, no duplicates).
 * @returns {{ ok: true, ids: string[] } | { ok: false, message: string }}
 */
export function validateMoveList(moves) {
  if (!Array.isArray(moves)) return { ok: false, message: 'moves must be an array of move ids' };
  if (moves.length < 1 || moves.length > 4) return { ok: false, message: 'moves must contain 1..4 entries' };
  const ids = [];
  const seen = new Set();
  for (const raw of moves) {
    if (typeof raw !== 'string') return { ok: false, message: 'moves entries must be strings' };
    const id = toID(raw);
    if (!id) return { ok: false, message: `invalid move id: ${JSON.stringify(raw)}` };
    if (id === 'recharge' || id === 'struggle') return { ok: false, message: `move ${id} cannot be assigned` };
    const mv = d7.moves.get(id);
    if (!mv.exists) return { ok: false, message: `unknown move: ${raw}` };
    if (seen.has(id)) return { ok: false, message: `duplicate move: ${id}` };
    seen.add(id);
    ids.push(id);
  }
  return { ok: true, ids };
}
