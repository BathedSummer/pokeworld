'use strict';

// Validation + packing of a 1v1 Gen7 custom-game team from the sidecar protocol request.
// The protocol sends lowercase Showdown IDs; missing ability / IVs / EVs / nature get defaults
// (first Dex ability, IV 31, EV 0, Serious = neutral).

const { Dex, Teams, toID } = require('pokemon-showdown');

const GEN7 = Dex.mod('gen7');
const STAT_KEYS = ['hp', 'atk', 'def', 'spa', 'spd', 'spe'];
const DEFAULT_IVS = { hp: 31, atk: 31, def: 31, spa: 31, spd: 31, spe: 31 };
const DEFAULT_EVS = { hp: 0, atk: 0, def: 0, spa: 0, spd: 0, spe: 0 };
const ID_RE = /^[a-z0-9]{1,40}$/;

function badRequest(message) {
  const err = new Error(message);
  err.code = 'BAD_REQUEST';
  return err;
}

function isPlainObject(v) {
  return v !== null && typeof v === 'object' && !Array.isArray(v);
}

function parseStatMap(label, raw, defaults, min, max) {
  const out = { ...defaults };
  if (raw === undefined || raw === null) return out;
  if (!isPlainObject(raw)) throw badRequest(`${label} must be an object`);
  for (const key of Object.keys(raw)) {
    if (!STAT_KEYS.includes(key)) throw badRequest(`${label}: unknown stat '${key}'`);
    const val = raw[key];
    if (!Number.isInteger(val) || val < min || val > max) {
      throw badRequest(`${label}.${key} must be an integer in [${min}, ${max}]`);
    }
    out[key] = val;
  }
  return out;
}

function parseMon(label, mon) {
  if (!isPlainObject(mon)) throw badRequest(`${label} must be an object`);

  // --- species ---
  const species = mon.species;
  if (typeof species !== 'string' || !ID_RE.test(species)) {
    throw badRequest(`${label}.species must be a lowercase Showdown id (e.g. "pikachu")`);
  }
  const speciesData = GEN7.species.get(species);
  if (!speciesData || !speciesData.exists) {
    throw badRequest(`${label}.species: unknown Gen7 species '${species}'`);
  }

  // --- moves ---
  if (!Array.isArray(mon.moves) || mon.moves.length < 1 || mon.moves.length > 4) {
    throw badRequest(`${label}.moves must be an array of 1..4 move ids`);
  }
  const moves = [];
  for (const rawMove of mon.moves) {
    if (typeof rawMove !== 'string' || !ID_RE.test(rawMove)) {
      throw badRequest(`${label}.moves entries must be lowercase Showdown move ids`);
    }
    const moveData = GEN7.moves.get(rawMove);
    if (!moveData || !moveData.exists || moveData.isNonstandard === 'CAP') {
      throw badRequest(`${label}.moves: unknown Gen7 move '${rawMove}'`);
    }
    if (moves.includes(rawMove)) throw badRequest(`${label}.moves: duplicate move '${rawMove}'`);
    moves.push(rawMove);
  }

  // --- ability (optional: first Dex ability of the species) ---
  let ability;
  if (mon.ability === undefined || mon.ability === null || mon.ability === '') {
    const first = speciesData.abilities && speciesData.abilities['0'];
    if (!first) throw badRequest(`${label}.ability: species '${species}' has no default ability`);
    ability = toID(first);
  } else {
    if (typeof mon.ability !== 'string' || !ID_RE.test(mon.ability)) {
      throw badRequest(`${label}.ability must be a lowercase Showdown id when given`);
    }
    const abilityData = GEN7.abilities.get(mon.ability);
    if (!abilityData || !abilityData.exists) {
      throw badRequest(`${label}.ability: unknown Gen7 ability '${mon.ability}'`);
    }
    ability = mon.ability;
  }

  // --- level ---
  const level = mon.level === undefined || mon.level === null ? 100 : mon.level;
  if (!Number.isInteger(level) || level < 1 || level > 100) {
    throw badRequest(`${label}.level must be an integer in [1, 100]`);
  }

  // --- nature ---
  let nature = 'serious';
  if (mon.nature !== undefined && mon.nature !== null && mon.nature !== '') {
    if (typeof mon.nature !== 'string' || !ID_RE.test(mon.nature)) {
      throw badRequest(`${label}.nature must be a lowercase Showdown id when given`);
    }
    const natureData = GEN7.natures.get(mon.nature);
    if (!natureData || !natureData.exists) throw badRequest(`${label}.nature: unknown nature '${mon.nature}'`);
    nature = mon.nature;
  }

  // --- IVs / EVs ---
  const ivs = parseStatMap(`${label}.ivs`, mon.ivs, DEFAULT_IVS, 0, 31);
  const evs = parseStatMap(`${label}.evs`, mon.evs, DEFAULT_EVS, 0, 252);
  const evTotal = STAT_KEYS.reduce((sum, key) => sum + evs[key], 0);
  if (evTotal > 510) throw badRequest(`${label}.evs: total EV (${evTotal}) exceeds 510`);

  const set = {
    name: label,
    species,
    item: '',
    ability,
    moves,
    nature,
    evs,
    ivs,
    level,
  };
  return set;
}

/**
 * @param {'p1'|'p2'} label
 * @param {object} raw {name, team:[mon]}
 * @returns {{name: string, packed: string, set: object}}
 */
function buildSide(label, raw) {
  if (!isPlainObject(raw)) throw badRequest(`${label} must be an object with name and team`);
  const name = raw.name;
  if (typeof name !== 'string' || !name.trim()) throw badRequest(`${label}.name must be a non-empty string`);
  if (name.length > 40) throw badRequest(`${label}.name must be at most 40 characters`);
  if (!Array.isArray(raw.team) || raw.team.length !== 1) {
    throw badRequest(`${label}.team must contain exactly 1 pokemon (1v1 wild battle)`);
  }
  const set = parseMon(`${label}.team[0]`, raw.team[0]);
  let packed;
  try {
    packed = Teams.pack([set]);
  } catch (err) {
    throw badRequest(`${label}: cannot pack team (${err.message})`);
  }
  return { name: name.trim(), packed, set };
}

module.exports = { buildSide, parseMon, badRequest, GEN7, DEFAULT_IVS, DEFAULT_EVS, STAT_KEYS };
