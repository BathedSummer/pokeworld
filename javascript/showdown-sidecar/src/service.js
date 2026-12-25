// Request routing for the sidecar protocol (contract §2.1).
// One service instance per process; requests are serialized by main.js.
import { SHOWDOWN_VERSION, toID } from './showdown.js';
import { defaultMoves, findSpecies, maxHpOf, moveEntry, typesOf, validateMoveList } from './dex.js';
import { Battle } from './battle.js';
import { CODES, SidecarError } from './errors.js';

const MAX_SEED_WORD = 0xffffffff;

function bad(message) {
  return new SidecarError(CODES.BAD_REQUEST, message);
}

/**
 * Validate `{speciesId, level, moves?}` into a resolved team spec.
 * @returns {{speciesId:string, level:number, moves:string[], species:object}}
 */
function resolveSide(input, label) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) throw bad(`${label} must be an object`);
  if (typeof input.speciesId !== 'string' || !toID(input.speciesId)) {
    throw bad(`${label}.speciesId must be a non-empty string`);
  }
  const sp = findSpecies(input.speciesId);
  if (!sp) throw bad(`unknown species: ${input.speciesId}`);
  const level = input.level;
  if (!Number.isInteger(level) || level < 1 || level > 100) throw bad(`${label}.level must be an integer 1..100`);
  let moves;
  if (input.moves == null) {
    moves = defaultMoves(sp, level);
  } else {
    const v = validateMoveList(input.moves);
    if (!v.ok) throw bad(`${label}.moves: ${v.message}`);
    moves = v.ids;
  }
  return { speciesId: sp.id, level, moves, species: sp };
}

export class Service {
  constructor() {
    /** @type {Map<string, Battle>} */
    this.battles = new Map();
  }

  /**
   * Handle one parsed request object.
   * @returns {Promise<object|null>} response body without `id`/`ok` (null for ping-less internals)
   */
  async handle(req) {
    if (!req || typeof req !== 'object' || Array.isArray(req)) throw bad('request must be a JSON object');
    const op = req.op;
    if (typeof op !== 'string' || !op) throw bad('op must be a non-empty string');
    switch (op) {
      case 'ping':
        return { pong: true, engine: 'pokemon-showdown', version: SHOWDOWN_VERSION };
      case 'dex':
        return this.dex(req);
      case 'start':
        return this.start(req);
      case 'action':
        return this.action(req);
      case 'stop':
        return this.stop(req);
      case 'shutdown':
        return { shutdown: true };
      default:
        throw bad(`unknown op: ${op}`);
    }
  }

  dex(req) {
    if (typeof req.speciesId !== 'string' || !toID(req.speciesId)) throw bad('speciesId must be a non-empty string');
    const sp = findSpecies(req.speciesId);
    if (!sp) throw bad(`unknown species: ${req.speciesId}`);
    const level = req.level;
    if (!Number.isInteger(level) || level < 1 || level > 100) throw bad('level must be an integer 1..100');
    const moves = defaultMoves(sp, level).map((id) => moveEntry(id)).filter(Boolean);
    return { speciesId: sp.id, level, maxHp: maxHpOf(sp, level), types: typesOf(sp), moves };
  }

  async start(req) {
    const battleId = req.battleId;
    if (typeof battleId !== 'string' || !battleId) throw bad('battleId must be a non-empty string');
    if (this.battles.has(battleId)) throw bad(`battle ${battleId} already exists`);
    const seed = req.seed;
    if (!Array.isArray(seed) || seed.length !== 4) throw bad('seed must be an array of 4 integers');
    for (const n of seed) {
      if (!Number.isInteger(n) || n < 0 || n > MAX_SEED_WORD) throw bad('seed entries must be integers in 0..4294967295');
    }
    const self = resolveSide(req.self, 'self');
    const opponent = resolveSide(req.opponent, 'opponent');

    const battle = new Battle({
      battleId,
      seed: seed.slice(),
      self,
      opponent,
      selfSpecies: self.species,
      opponentSpecies: opponent.species,
    });
    this.battles.set(battleId, battle);
    try {
      const res = await battle.start();
      return { battleId, events: res.events, state: res.state, end: res.end };
    } catch (err) {
      this.battles.delete(battleId);
      battle.dispose();
      throw err instanceof SidecarError ? err : new SidecarError(CODES.INTERNAL, `battle start failed: ${err && err.message ? err.message : err}`);
    }
  }

  async action(req) {
    const battleId = req.battleId;
    if (typeof battleId !== 'string' || !battleId) throw bad('battleId must be a non-empty string');
    const battle = this.battles.get(battleId);
    if (!battle) throw new SidecarError(CODES.BATTLE_NOT_FOUND, `unknown battle: ${battleId}`);
    if (battle.endResult || battle.ended) {
      throw new SidecarError(CODES.BATTLE_ALREADY_ENDED, `battle ${battleId} has already ended`);
    }
    const action = req.action;
    if (typeof action !== 'string' || !action) throw bad('action must be a non-empty string');

    let payload;
    if (action === 'move') {
      if (typeof req.moveId !== 'string' || !req.moveId) throw bad('action "move" requires moveId');
      payload = { type: 'move', moveId: req.moveId };
    } else if (action === 'item') {
      if (typeof req.itemId !== 'string' || !req.itemId) throw bad('action "item" requires itemId');
      payload = { type: 'item', itemId: req.itemId };
    } else if (action === 'run') {
      payload = { type: 'run' };
    } else {
      throw new SidecarError(CODES.ACTION_INVALID, `unsupported action "${action}" (1v1 has no switch)`);
    }

    const out = await battle.act(payload);
    return { battleId, events: out.events, state: out.state, end: out.end };
  }

  stop(req) {
    const battleId = req.battleId;
    if (typeof battleId !== 'string' || !battleId) throw bad('battleId must be a non-empty string');
    const battle = this.battles.get(battleId);
    if (!battle) throw new SidecarError(CODES.BATTLE_NOT_FOUND, `unknown battle: ${battleId}`);
    battle.dispose();
    this.battles.delete(battleId);
    return { battleId, stopped: true };
  }
}
