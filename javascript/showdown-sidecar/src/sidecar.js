#!/usr/bin/env node
'use strict';

// PokemonWorld G3 — local Pokémon Showdown Gen7 1v1 wild-battle sidecar.
//
// Transport: stdin/stdout JSON Lines (one UTF-8 JSON object per line). stdout carries ONLY
// protocol lines; logs go to stderr. Contract: docs/usum/battle/sidecar-protocol.md.

const readline = require('node:readline');
const { BattleStream, getPlayerStreams } = require('pokemon-showdown');
const { makeRng } = require('./rng');
const { Normalizer } = require('./normalizer');
const { buildSide, badRequest } = require('./team');

const PROTOCOL_VERSION = 1;
const FORMAT_ID = 'gen7customgame';
const PS_VERSION = require('pokemon-showdown/package.json').version;
const ENGINE = `pokemon-showdown@${PS_VERSION}`;

// ---------------------------------------------------------------------------------------------
// stdout writer (protocol lines only)
// ---------------------------------------------------------------------------------------------

function sendLine(obj) {
  process.stdout.write(JSON.stringify(obj) + '\n');
}

function sendError(id, code, message) {
  sendLine({ id: id === undefined ? null : id, ok: false, op: 'error', error: { code, message } });
}

function logStderr(text) {
  try {
    process.stderr.write(`[showdown-sidecar] ${text}\n`);
  } catch (_) {
    /* ignore */
  }
}

// ---------------------------------------------------------------------------------------------
// Auto-opponent (deterministic, seed-derived)
// ---------------------------------------------------------------------------------------------

/**
 * Pick a legal choice for an AI-controlled side.
 * @param {object} side Showdown Side object (has requestState / activeRequest / pokemon)
 * @param {() => number} rng deterministic float RNG in [0,1)
 * @returns {string|null} Showdown choice string
 */
function pickAutoChoice(side, rng) {
  const rs = side.requestState;
  if (rs === 'teampreview') return 'team 1';
  if (rs === 'switch') {
    for (let i = 0; i < side.pokemon.length; i++) {
      const p = side.pokemon[i];
      if (p && !p.fainted && !side.active.includes(p)) return `switch ${i + 1}`;
    }
    return null;
  }
  if (rs === 'move') {
    const req = side.activeRequest;
    const moves = (req && req.active && req.active[0] && req.active[0].moves) || [];
    const legal = moves.filter((m) => m && !m.disabled && (m.pp === undefined || m.pp > 0));
    if (legal.length > 0) {
      const k = Math.min(legal.length - 1, Math.floor(rng() * legal.length));
      return `move ${legal[k].id}`;
    }
    // No usable move: Showdown lists Struggle as the only move in that case.
    const struggle = moves.find((m) => m && m.id === 'struggle');
    return struggle ? 'move struggle' : 'move 1';
  }
  return null;
}

// ---------------------------------------------------------------------------------------------
// One battle session
// ---------------------------------------------------------------------------------------------

class BattleSession {
  /**
   * @param {string} battleId
   * @param {number[]} seed normalized 4x uint32
   * @param {{name:string,packed:string,set:object}} p1
   * @param {{name:string,packed:string,set:object}} p2
   */
  constructor(battleId, seed, p1, p2) {
    this.battleId = battleId;
    this.seed = seed;
    this.finished = false;
    this.destroyed = false;
    this.winner = null; // 'p1' | 'p2' | 'tie' | null
    this.endReason = null;
    this.endResult = null;
    this.seq = 0;
    this.rng = makeRng(seed);
    this.normalizer = new Normalizer();
    this.names = { p1: p1.name, p2: p2.name };

    this.stream = new BattleStream({ noCatch: true });
    this.streams = getPlayerStreams(this.stream);

    this._start(p1, p2, seed); // may throw (invalid team / format) -> caller turns it into BAD_REQUEST
    this._pump();
  }

  _start(p1, p2, seed) {
    this.streams.omniscient.write('>start ' + JSON.stringify({ formatid: FORMAT_ID, seed }));
    this.streams.omniscient.write('>player p1 ' + JSON.stringify({ name: p1.name, team: p1.packed }));
    this.streams.omniscient.write('>player p2 ' + JSON.stringify({ name: p2.name, team: p2.packed }));
    if (!this.stream.battle) throw new Error('Showdown did not create a battle');

    // gen7customgame includes Team Preview; both sides have exactly one Pokémon, so auto-confirm
    // ("team 1") for both — the server only ever sends battle actions (move / switch).
    if (this.stream.battle.requestState === 'teampreview') {
      this.streams.p1.write('team 1');
      this.streams.p2.write('team 1');
    }
  }

  _pump() {
    (async () => {
      try {
        for await (const out of this.streams.omniscient) {
          if (this.destroyed) break;
          this._handleOutput(out);
        }
      } catch (err) {
        if (!this.destroyed) {
          this.errored = true;
          logStderr(`battle ${this.battleId} output error: ${(err && err.stack) || err}`);
        }
      } finally {
        this.outputDone = true;
      }
    })();
  }

  _emit(ev) {
    this.seq += 1;
    sendLine({ op: 'battle.event', battleId: this.battleId, seq: this.seq, event: ev });
  }

  _handleOutput(out) {
    if (typeof out !== 'string') return;
    for (const line of out.split('\n')) {
      if (this.finished || this.destroyed) return;
      if (!line || !line.startsWith('|')) continue;
      if (line.startsWith('|error|')) {
        logStderr(`battle ${this.battleId} engine: ${line.slice(7)}`);
        continue;
      }
      const events = this.normalizer.feed(line, this.names);
      for (const ev of events) {
        if (this.finished || this.destroyed) return;
        if (ev.type === 'end') {
          this.finished = true;
          this.winner = ev.winner;
          this.endReason = ev.reason;
          this.endResult = ev.winner; // p1 | p2 | tie
          this._emit(ev);
          sendLine({
            op: 'battle.end',
            battleId: this.battleId,
            result: this.endResult,
            winner: ev.winner,
            reason: ev.reason,
          });
        } else {
          this._emit(ev);
        }
      }
    }
  }

  _writeChoice(side, choice) {
    this.streams[side].write(choice);
  }

  /**
   * Feed one player/opponent choice to Showdown.
   * @returns {{ok: true} | {ok: false, code: string, message: string}}
   */
  choose(side, choice) {
    if (this.destroyed) return { ok: false, code: 'NOT_FOUND', message: `unknown battle '${this.battleId}'` };
    const battle = this.stream.battle;
    if (this.finished || !battle || battle.ended) {
      return { ok: false, code: 'BAD_REQUEST', message: 'battle is already finished' };
    }
    if (!battle.requestState) {
      return { ok: false, code: 'BAD_REQUEST', message: 'battle is not accepting choices' };
    }
    const ownIndex = side === 'p1' ? 0 : 1;
    const own = battle.sides[ownIndex];
    if (!own.requestState) {
      return { ok: false, code: 'BAD_REQUEST', message: `side ${side} is not waiting for a choice` };
    }
    if (own.isChoiceDone()) {
      return { ok: false, code: 'BAD_REQUEST', message: `side ${side} has already chosen this turn` };
    }

    try {
      this._writeChoice(side, choice);
    } catch (err) {
      return { ok: false, code: 'INTERNAL', message: `engine error: ${(err && err.message) || err}` };
    }

    // Side.choose() clears the previous choice first and sets side.choice.error on any rejection;
    // an accepted choice either stays marked done (opponent still pending) or — when it completes
    // the turn — is cleared by the engine while the next turn is built. So the error slot, not
    // isChoiceDone(), is the reliable rejection signal after write().
    if (own.choice && own.choice.error) {
      const raw = String(own.choice.error);
      return { ok: false, code: 'BAD_REQUEST', message: raw.replace(/^\|error\|\s*/, '') };
    }
    return { ok: true };
  }

  /** True when the given side still owes a choice for the current turn. */
  sideNeedsChoice(side) {
    const battle = this.stream.battle;
    if (!battle || this.finished || battle.ended) return false;
    if (!battle.requestState) return false;
    const s = battle.sides[side === 'p1' ? 0 : 1];
    return !!s.requestState && !s.isChoiceDone();
  }

  /** Deterministically choose for `side` and feed the choice to Showdown. */
  autoChoose(side) {
    if (this.finished || this.destroyed) return false;
    const battle = this.stream.battle;
    if (!battle || !battle.requestState) return false;
    const s = battle.sides[side === 'p1' ? 0 : 1];
    if (!s.requestState || s.isChoiceDone()) return false;
    const choice = pickAutoChoice(s, this.rng);
    if (!choice) {
      logStderr(`battle ${this.battleId}: no auto choice available for ${side}`);
      return false;
    }
    try {
      this._writeChoice(side, choice);
    } catch (err) {
      logStderr(`battle ${this.battleId}: auto choice for ${side} failed: ${(err && err.message) || err}`);
      return false;
    }
    if (s.choice && s.choice.error) {
      logStderr(`battle ${this.battleId}: auto choice '${choice}' for ${side} was rejected: ${s.choice.error}`);
      return false;
    }
    return true;
  }

  /** Server-driven battle end (run / capture). Does not touch Showdown. */
  forceEnd(kind) {
    if (this.finished) return false;
    this.finished = true;
    this.winner = 'p1';
    this.endReason = kind;
    this.endResult = kind; // 'run' | 'capture' (request value, forwarded in battle.end.result)
    this._emit({ type: 'end', winner: 'p1', reason: kind });
    sendLine({
      op: 'battle.end',
      battleId: this.battleId,
      result: this.endResult,
      winner: 'p1',
      reason: kind,
    });
    return true;
  }

  snapshot() {
    const battle = this.stream.battle;
    const snap = (i) => {
      const side = battle.sides[i];
      const p = side.active && side.active[0];
      if (!p) return { speciesId: null, level: null, hp: 0, maxHp: 0, status: null };
      return {
        speciesId: p.species.id,
        level: p.level,
        hp: p.hp,
        maxHp: p.maxhp,
        status: p.status || null,
      };
    };
    const waitingFor = [];
    if (!this.finished && battle.requestState) {
      for (const side of battle.sides) {
        if ((side.id === 'p1' || side.id === 'p2') && side.requestState && !side.isChoiceDone()) {
          waitingFor.push(side.id);
        }
      }
    }
    return {
      turn: battle.turn,
      finished: this.finished || !!battle.ended,
      winner: this.winner,
      waitingFor,
      p1: snap(0),
      p2: snap(1),
    };
  }

  destroy() {
    this.destroyed = true;
    try {
      if (this.streams && this.streams.p1 && typeof this.streams.p1.writeEnd === 'function') {
        // Best-effort teardown; an unfinished battle has no pending input to resolve.
        this.streams.p1.writeEnd();
      }
    } catch (_) {
      /* ignore */
    }
  }
}

// ---------------------------------------------------------------------------------------------
// Request handling
// ---------------------------------------------------------------------------------------------

const sessions = new Map();

function asString(v) {
  return typeof v === 'string' ? v : null;
}

function handleHello(msg, id) {
  sendLine({ id, ok: true, op: 'hello.ok', v: PROTOCOL_VERSION, engine: ENGINE });
}

function handleCreate(msg, id) {
  const battleId = asString(msg.battleId);
  if (!battleId || battleId.length > 128) {
    return sendError(id, 'BAD_REQUEST', 'battleId must be a non-empty string (max 128 chars)');
  }
  if (sessions.has(battleId)) {
    return sendError(id, 'BAD_REQUEST', `battle '${battleId}' already exists`);
  }
  let seed = msg.seed;
  if (
    !Array.isArray(seed) ||
    seed.length !== 4 ||
    !seed.every((n) => Number.isInteger(n) && n >= -2147483648 && n <= 4294967295)
  ) {
    return sendError(id, 'BAD_REQUEST', 'seed must be an array of 4 integers (32-bit)');
  }
  seed = seed.map((n) => n >>> 0);

  let p1;
  let p2;
  try {
    p1 = buildSide('p1', msg.p1);
    p2 = buildSide('p2', msg.p2);
  } catch (err) {
    return sendError(id, err.code === 'BAD_REQUEST' ? 'BAD_REQUEST' : 'INTERNAL', err.message);
  }

  let session;
  try {
    session = new BattleSession(battleId, seed, p1, p2);
  } catch (err) {
    // Showdown's team validator / Battle constructor rejects illegal teams here.
    return sendError(id, 'BAD_REQUEST', `engine rejected battle: ${(err && err.message) || err}`);
  }
  sessions.set(battleId, session);
  sendLine({ id, ok: true, op: 'battle.create.ok', battleId });
  // Initial events (switch / switch / turn 1) flow asynchronously after this response.
}

function handleAction(msg, id) {
  const battleId = asString(msg.battleId);
  if (!battleId) return sendError(id, 'BAD_REQUEST', 'battleId must be a non-empty string');
  const session = sessions.get(battleId);
  if (!session) return sendError(id, 'NOT_FOUND', `unknown battle '${battleId}'`);

  const side = msg.side;
  if (side !== 'p1' && side !== 'p2') {
    return sendError(id, 'BAD_REQUEST', "side must be 'p1' or 'p2'");
  }
  const choiceRaw = asString(msg.choice);
  const choice = choiceRaw === null ? '' : choiceRaw.trim();
  if (!/^(move|switch)\s+[a-z0-9]+$/i.test(choice)) {
    return sendError(id, 'BAD_REQUEST', 'choice must look like "move 1", "move <id>" or "switch <n>"');
  }
  if (msg.autoOpponent !== undefined && typeof msg.autoOpponent !== 'boolean') {
    return sendError(id, 'BAD_REQUEST', 'autoOpponent must be a boolean when given');
  }
  const autoOpponent = msg.autoOpponent === true;
  const opponent = side === 'p1' ? 'p2' : 'p1';

  // Capture whether the opponent still owes a choice for THIS turn before we feed our own.
  const opponentPendingBefore = autoOpponent && session.sideNeedsChoice(opponent);

  const result = session.choose(side, choice);
  if (!result.ok) {
    return sendError(id, result.code, result.message);
  }

  if (opponentPendingBefore && session.sideNeedsChoice(opponent)) {
    session.autoChoose(opponent);
  }

  sendLine({ id, ok: true, op: 'battle.action.ok' });
  // Resulting events flow asynchronously after this acknowledgement.
}

function handleState(msg, id) {
  const battleId = asString(msg.battleId);
  if (!battleId) return sendError(id, 'BAD_REQUEST', 'battleId must be a non-empty string');
  const session = sessions.get(battleId);
  if (!session) return sendError(id, 'NOT_FOUND', `unknown battle '${battleId}'`);
  let snap;
  try {
    snap = session.snapshot();
  } catch (err) {
    return sendError(id, 'INTERNAL', `cannot read state: ${(err && err.message) || err}`);
  }
  sendLine({ id, ok: true, op: 'battle.state.ok', battleId, ...snap });
}

function handleForceEnd(msg, id) {
  const battleId = asString(msg.battleId);
  if (!battleId) return sendError(id, 'BAD_REQUEST', 'battleId must be a non-empty string');
  const session = sessions.get(battleId);
  if (!session) return sendError(id, 'NOT_FOUND', `unknown battle '${battleId}'`);
  const result = msg.result;
  if (result !== 'run' && result !== 'capture') {
    return sendError(id, 'BAD_REQUEST', "result must be 'run' or 'capture'");
  }
  if (session.finished || session.destroyed) {
    return sendError(id, 'BAD_REQUEST', 'battle is already finished');
  }
  // Contract order: acknowledge first, then emit the terminal event and battle.end (the server
  // settles run/capture itself when it reads the ack; a battle.end that arrived first would be
  // mapped by the server as an engine-determined loss).
  sendLine({ id, ok: true, op: 'battle.forceEnd.ok' });
  session.forceEnd(result);
}

function handleDestroy(msg, id) {
  const battleId = asString(msg.battleId);
  if (!battleId) return sendError(id, 'BAD_REQUEST', 'battleId must be a non-empty string');
  const session = sessions.get(battleId);
  if (!session) return sendError(id, 'NOT_FOUND', `unknown battle '${battleId}'`);
  sessions.delete(battleId);
  session.destroy();
  sendLine({ id, ok: true, op: 'battle.destroy.ok' });
}

function handleRequest(msg) {
  const id = typeof msg.id === 'string' ? msg.id : null;
  if (id === null) return sendError(null, 'BAD_REQUEST', 'id must be a string');
  if (msg.v !== PROTOCOL_VERSION) {
    return sendError(id, 'BAD_REQUEST', `unsupported protocol version (expected v:${PROTOCOL_VERSION})`);
  }
  switch (msg.op) {
    case 'hello':
      return handleHello(msg, id);
    case 'battle.create':
      return handleCreate(msg, id);
    case 'battle.action':
      return handleAction(msg, id);
    case 'battle.state':
      return handleState(msg, id);
    case 'battle.forceEnd':
      return handleForceEnd(msg, id);
    case 'battle.destroy':
      return handleDestroy(msg, id);
    default:
      return sendError(id, 'BAD_REQUEST', `unknown op '${msg.op}'`);
  }
}

function handleLine(line) {
  const text = line.trim();
  if (!text) return;
  let msg;
  try {
    msg = JSON.parse(text);
  } catch (_) {
    return sendError(null, 'BAD_REQUEST', 'invalid JSON line');
  }
  if (!msg || typeof msg !== 'object' || Array.isArray(msg)) {
    return sendError(null, 'BAD_REQUEST', 'request must be a JSON object');
  }
  try {
    handleRequest(msg);
  } catch (err) {
    const id = typeof msg.id === 'string' ? msg.id : null;
    logStderr(`internal error handling ${String(msg.op)}: ${(err && err.stack) || err}`);
    sendError(id, 'INTERNAL', `internal error: ${(err && err.message) || err}`);
  }
}

// ---------------------------------------------------------------------------------------------
// stdin loop
// ---------------------------------------------------------------------------------------------

function main() {
  const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
  rl.on('line', handleLine);
  rl.on('close', () => {
    // Drop any remaining sessions; stdout events may still be in flight, so give the event loop a
    // chance to flush before exiting naturally.
    for (const [battleId, session] of sessions) {
      sessions.delete(battleId);
      session.destroy();
    }
  });
  process.stdout.on('error', (err) => {
    if (err && err.code === 'EPIPE') process.exit(0);
    logStderr(`stdout error: ${(err && err.message) || err}`);
  });
  process.on('uncaughtException', (err) => {
    logStderr(`uncaught exception: ${(err && err.stack) || err}`);
  });
  process.on('unhandledRejection', (err) => {
    logStderr(`unhandled rejection: ${(err && err.stack) || err}`);
  });
}

if (require.main === module) {
  main();
}

module.exports = {
  BattleSession,
  pickAutoChoice,
  handleLine,
  ENGINE,
  PROTOCOL_VERSION,
  FORMAT_ID,
};
