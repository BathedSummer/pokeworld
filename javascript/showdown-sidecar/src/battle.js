// One 1v1 wild battle on top of a pokemon-showdown BattleStream (gen7customgame).
//
// Responsibilities:
//  - feed the Showdown stream and collect `|...|` log lines -> Normalizer events;
//  - track the two `|request|` JSON payloads and wait until both sides are asked again;
//  - let the wild side pick its own moves with a seed-derived PRNG ("choice" stream);
//  - resolve ball throws with the Gen 7 catch formula on an independent "capture" stream;
//  - turn Showdown's end chunk / capture / run into the contract's `end` object.
import { BattleStream, toID } from './showdown.js';
import { Normalizer } from './normalize.js';
import { buildSet, chooseFiller, moveEntry } from './dex.js';
import { createPrng } from './rng.js';
import { ballsById, catchRateOf } from './data.js';
import { CODES, SidecarError } from './errors.js';

/** Deadlock guard only; never reached in normal operation (the stream answers synchronously). */
const WAIT_TIMEOUT_MS = 8000;

/** Gen 7 catch formula status bonuses (contract §2.5). */
const STATUS_BONUS = { slp: 2.0, frz: 2.0, par: 1.5, psn: 1.5, brn: 1.5 };

/** Let every already-buffered microtask of the stream pump run. Not time-based. */
function settle() {
  return new Promise((resolve) => setImmediate(resolve));
}

export class Battle {
  /**
   * @param {object} opts
   * @param {string} opts.battleId
   * @param {number[]} opts.seed 4 uint16-sized integers
   * @param {{speciesId:string, level:number, moves:string[]}} opts.self resolved team spec
   * @param {{speciesId:string, level:number, moves:string[]}} opts.opponent resolved team spec
   * @param {object} opts.selfSpecies Showdown species object (p1)
   * @param {object} opts.opponentSpecies Showdown species object (p2)
   */
  constructor({ battleId, seed, self, opponent, selfSpecies, opponentSpecies }) {
    this.battleId = battleId;
    this.seed = seed.slice();
    this.selfSpec = self;
    this.oppSpec = opponent;

    // Two independent PRNG streams derived from the seed — Showdown's battle PRNG is untouched.
    this.choiceRng = createPrng(seed, 'choice');
    this.captureRng = createPrng(seed, 'capture');

    // Hidden 5th move for the player side (failed ball turn + splash filtering).
    this.fillerId = chooseFiller(self.moves);
    this.selfRealMoves = self.moves.slice();
    this.selfMeta = new Map(this.selfRealMoves.map((id) => [id, moveEntry(id)]));
    /** @type {Map<string, number>} remaining pp of each real move, mirrored from requests/events */
    this.ppTrack = new Map();
    for (const id of this.selfRealMoves) this.ppTrack.set(id, this.selfMeta.get(id).pp);

    this.p1Set = buildSet(selfSpecies, self.level, [...self.moves, this.fillerId]);
    this.p2Set = buildSet(opponentSpecies, opponent.level, opponent.moves.slice());

    this.norm = new Normalizer({
      self: { speciesId: self.speciesId, level: self.level, maxHp: maxHpOfSpecies(selfSpecies, self.level) },
      opponent: { speciesId: opponent.speciesId, level: opponent.level, maxHp: maxHpOfSpecies(opponentSpecies, opponent.level) },
    });

    /** @type {object[]} normalized events of the current operation */
    this.events = [];
    /** @type {string[]} Showdown `|error|` / protocol complaints seen during the current operation */
    this.errors = [];

    // request bookkeeping
    this.teamPreviewReq = { self: null, opponent: null };
    this.teamPreviewSeq = { self: 0, opponent: 0 };
    this.turnReq = { self: null, opponent: null };
    this.turnReqSeq = { self: 0, opponent: 0 };

    this.endInfo = null; // Showdown `end` chunk payload
    this.endResult = null; // contract §2.1 `end` object once the battle is over
    this.ended = false;
    this._ignoreStream = false;
    this._streamEnded = false;

    this.pumpDone = false;
    this.pumpError = null;
    /** @type {{pred:() => boolean, resolve:(v:boolean)=>void, timer:any}[]} */
    this.waiters = [];

    this.stream = new BattleStream();
    this._pumpPromise = null;
  }

  // ---------------------------------------------------------------- plumbing

  _startPump() {
    if (this._pumpPromise) return;
    this._pumpPromise = (async () => {
      try {
        for await (const chunk of this.stream) {
          if (this._ignoreStream) break;
          this._onChunk(String(chunk));
        }
      } catch (err) {
        this.pumpError = err && err.message ? err.message : String(err);
      } finally {
        this.pumpDone = true;
        this._checkWaiters();
      }
    })();
  }

  /** Push the stream's read side closed once no further Showdown output is wanted. */
  _closeStream() {
    if (this._streamEnded) return;
    this._streamEnded = true;
    this._ignoreStream = true;
    try {
      this.stream.pushEnd();
    } catch {
      // already closed
    }
    this._checkWaiters();
  }

  /** Called when a battle is dropped with `stop` (the stream has no more reason to live). */
  dispose() {
    this.ended = true;
    this._closeStream();
  }

  _onChunk(chunk) {
    const nl = chunk.indexOf('\n');
    const type = nl < 0 ? chunk : chunk.slice(0, nl);
    const data = nl < 0 ? '' : chunk.slice(nl + 1);

    if (type === 'update') {
      for (const line of data.split('\n')) {
        if (!line) continue;
        const evs = this.norm.feed(line);
        for (const ev of evs) this._absorb(ev);
      }
    } else if (type === 'sideupdate') {
      const lines = data.split('\n');
      const who = lines[0] === 'p1' ? 'self' : lines[0] === 'p2' ? 'opponent' : null;
      if (who) {
        for (let i = 1; i < lines.length; i++) {
          const l = lines[i];
          if (l.startsWith('|request|')) {
            let req;
            try {
              req = JSON.parse(l.slice('|request|'.length));
            } catch {
              this.errors.push('unparseable |request| payload');
              continue;
            }
            this._onRequest(who, req);
          } else if (l.startsWith('|error|')) {
            this.errors.push(l.slice('|error|'.length));
          }
        }
      }
    } else if (type === 'end') {
      try {
        this.endInfo = JSON.parse(data);
      } catch {
        this.endInfo = { winner: '' };
      }
    }
    // unknown stream message types are ignored

    this._checkWaiters();
  }

  /** Per-event bookkeeping: pp mirror of the player's real moves. */
  _absorb(ev) {
    this.events.push(ev);
    if (ev.type === 'move' && ev.side === 'self' && this.selfMeta.has(ev.moveId)) {
      const left = this.ppTrack.get(ev.moveId);
      if (Number.isFinite(left) && left > 0) this.ppTrack.set(ev.moveId, left - 1);
    }
  }

  _onRequest(who, req) {
    const mon = req && req.side && Array.isArray(req.side.pokemon) ? req.side.pokemon[0] : null;
    if (mon && typeof mon.condition === 'string') this.norm.setCondition(who, mon.condition);
    if (req && req.teamPreview) {
      this.teamPreviewReq[who] = req;
      this.teamPreviewSeq[who]++;
      return;
    }
    if (req && req.wait) return; // waiting side: keep the previous request data
    if (req && req.active) {
      this.turnReq[who] = req;
      this.turnReqSeq[who]++;
      if (who === 'self') this._refreshPpFromRequest(req);
      return;
    }
    if (req && req.forceSwitch) {
      // Cannot happen in 1v1 (no bench); surface it instead of hanging.
      this.errors.push('unexpected forceSwitch request');
      this.turnReqSeq[who]++;
    }
  }

  _refreshPpFromRequest(req) {
    const moves = req.active && req.active[0] && Array.isArray(req.active[0].moves) ? req.active[0].moves : [];
    for (const m of moves) {
      if (!m || typeof m.id !== 'string') continue;
      if (m.id === this.fillerId) continue;
      if (!this.selfMeta.has(m.id)) continue;
      if (Number.isFinite(m.pp)) this.ppTrack.set(m.id, m.pp);
    }
  }

  _checkWaiters() {
    if (this.waiters.length) {
      for (const w of this.waiters.slice()) {
        let ready = false;
        try {
          ready = !!w.pred();
        } catch {
          ready = false;
        }
        if (ready) {
          clearTimeout(w.timer);
          this.waiters = this.waiters.filter((x) => x !== w);
          w.resolve(true);
        }
      }
    }
    if (this.pumpDone && this.waiters.length) {
      for (const w of this.waiters.slice()) {
        clearTimeout(w.timer);
        this.waiters = this.waiters.filter((x) => x !== w);
        w.resolve(false);
      }
    }
  }

  _waitFor(pred) {
    let ok = false;
    try {
      ok = !!pred();
    } catch {
      ok = false;
    }
    if (ok) return Promise.resolve(true);
    if (this.pumpDone) return Promise.resolve(false);
    return new Promise((resolve) => {
      const waiter = { pred, resolve, timer: null };
      waiter.timer = setTimeout(() => {
        this.waiters = this.waiters.filter((w) => w !== waiter);
        resolve(false);
      }, WAIT_TIMEOUT_MS);
      if (waiter.timer && typeof waiter.timer.unref === 'function') waiter.timer.unref();
      this.waiters.push(waiter);
    });
  }

  _raiseIfStreamFailed() {
    if (this.pumpError) throw new SidecarError(CODES.INTERNAL, `Showdown stream error: ${this.pumpError}`);
  }

  /** Throw INTERNAL when Showdown complained about a choice during the last step. */
  _raiseIfShowdownRejected() {
    if (this.errors.length) {
      const text = this.errors.splice(0).join('; ');
      throw new SidecarError(CODES.INTERNAL, `Showdown rejected a choice: ${text}`);
    }
  }

  // ------------------------------------------------------------------- start

  async start() {
    this._startPump();
    this.events = [];
    this.errors = [];

    const tpBase = { self: this.teamPreviewSeq.self, opponent: this.teamPreviewSeq.opponent };
    const turnBase = { self: this.turnReqSeq.self, opponent: this.turnReqSeq.opponent };

    this.stream.write(`>start ${JSON.stringify({ formatid: 'gen7customgame', seed: this.seed })}`);
    this.stream.write(`>player p1 ${JSON.stringify({ name: 'P1', team: [this.p1Set] })}`);
    this.stream.write(`>player p2 ${JSON.stringify({ name: 'Wild', team: [this.p2Set] })}`);

    const turnReady = () => this.turnReqSeq.self > turnBase.self && this.turnReqSeq.opponent > turnBase.opponent;
    const previewReady = () => this.teamPreviewSeq.self > tpBase.self && this.teamPreviewSeq.opponent > tpBase.opponent;

    const ok = await this._waitFor(() => this.endInfo !== null || turnReady() || previewReady());
    await settle();
    if (ok) this._raiseIfShowdownRejected();

    if (!this.endInfo && !turnReady() && previewReady()) {
      const b2 = { self: this.turnReqSeq.self, opponent: this.turnReqSeq.opponent };
      this.stream.write('>p1 team 1');
      this.stream.write('>p2 team 1');
      const ok2 = await this._waitFor(
        () => this.endInfo !== null || (this.turnReqSeq.self > b2.self && this.turnReqSeq.opponent > b2.opponent),
      );
      await settle();
      this._raiseIfShowdownRejected();
      if (!ok2 && !this.endInfo) {
        this._raiseIfStreamFailed();
        throw new SidecarError(CODES.INTERNAL, 'Showdown did not send turn requests after team preview');
      }
    } else if (!ok && !this.endInfo) {
      this._raiseIfStreamFailed();
      throw new SidecarError(CODES.INTERNAL, 'Showdown did not answer the start messages');
    }

    if (this.endInfo) this._finalizeFromShowdown();
    if (this.norm.turn === 0) this.norm.turn = 1;

    return {
      battleId: this.battleId,
      events: this._takeEvents(),
      state: this._stateForResponse(),
      end: this.endResult,
    };
  }

  // ----------------------------------------------------------------- actions

  async act(action) {
    if (this.endResult || this.ended) {
      throw new SidecarError(CODES.BATTLE_ALREADY_ENDED, `battle ${this.battleId} has already ended`);
    }
    this._raiseIfStreamFailed();
    if (action.type === 'move') return this._doMove(action.moveId);
    if (action.type === 'item') return this._doItem(action.itemId);
    if (action.type === 'run') return this._doRun();
    throw new SidecarError(CODES.ACTION_INVALID, `unsupported action "${action.type}"`);
  }

  _consumeTurn() {
    this.turnReq.self = null;
    this.turnReq.opponent = null;
    this.errors = [];
    this.events = [];
  }

  /** Move ids the player may submit right now (hidden filler removed). */
  _selfOptions(req) {
    const moves = req && req.active && req.active[0] && Array.isArray(req.active[0].moves) ? req.active[0].moves : [];
    const out = [];
    for (const m of moves) {
      if (!m || typeof m.id !== 'string') continue;
      if (m.id === this.fillerId) continue;
      if (m.disabled) continue;
      if (Number.isFinite(m.pp) && m.pp <= 0) continue;
      out.push(m.id);
    }
    return out;
  }

  /**
   * Wild opponent choice: uniform over its usable moves (not disabled, pp > 0 when pp is
   * reported; locked/recharge entries carry no pp and stay eligible). Falls back to the
   * first non-disabled move, then to `1` (move index 1, contract §2.1).
   */
  _pickOpponentMove() {
    const req = this.turnReq.opponent;
    const moves = req && req.active && req.active[0] && Array.isArray(req.active[0].moves) ? req.active[0].moves : [];
    const entries = moves.filter((m) => m && typeof m.id === 'string');
    if (!entries.length) return '1';
    let pool = entries.filter((m) => !m.disabled && (!Number.isFinite(m.pp) || m.pp > 0));
    if (!pool.length) pool = entries.filter((m) => !m.disabled);
    if (!pool.length) return '1';
    const idx = this.choiceRng.int(pool.length);
    return pool[idx].id;
  }

  async _doMove(rawMoveId) {
    const moveId = toID(rawMoveId);
    const req = this.turnReq.self;
    if (!req || !req.active || !req.active[0]) {
      throw new SidecarError(CODES.ACTION_INVALID, 'the player has no active turn to act in');
    }
    const options = this._selfOptions(req);
    if (!options.includes(moveId)) {
      throw new SidecarError(
        CODES.ACTION_INVALID,
        `move "${moveId}" is not available to the player (available: ${options.join(', ') || 'none'})`,
      );
    }
    const p2Move = this._pickOpponentMove();
    this._consumeTurn();

    const base = { self: this.turnReqSeq.self, opponent: this.turnReqSeq.opponent };
    this.stream.write(`>p1 move ${moveId}`);
    this.stream.write(`>p2 move ${p2Move}`);
    const progressed = () =>
      this.endInfo !== null || (this.turnReqSeq.self > base.self && this.turnReqSeq.opponent > base.opponent);
    const ok = await this._waitFor(progressed);
    await settle();
    if (!ok && !progressed()) {
      this._raiseIfStreamFailed();
      throw new SidecarError(CODES.INTERNAL, 'Showdown did not respond to the move request');
    }
    this._raiseIfShowdownRejected();
    this._raiseIfStreamFailed();
    this._afterShowdownProgress();
    return this._result();
  }

  async _doItem(rawItemId) {
    const itemId = toID(rawItemId);
    const ball = ballsById.get(itemId);
    if (!ball) {
      throw new SidecarError(CODES.ACTION_INVALID, `unknown item "${itemId}" (only ball items are accepted)`);
    }
    const req = this.turnReq.self;
    if (!req || !req.active || !req.active[0]) {
      throw new SidecarError(CODES.ACTION_INVALID, 'the player has no active turn to act in');
    }
    const opp = this.norm.field.opponent;
    const { shakes, caught } = this._rollCapture(ball, catchRateOf(opp.speciesId), opp.hp, opp.maxHp, opp.status);
    const ballEvent = { type: 'ball', itemId: ball.itemId, shakes, caught };

    const p2Move = caught ? null : this._pickOpponentMove();
    this._consumeTurn();
    this.events.push(ballEvent);

    if (caught) {
      this.events.push({ type: 'capture', speciesId: opp.speciesId, level: opp.level });
      this._finishOwn('capture', {
        caught: { speciesId: opp.speciesId, level: opp.level, hp: opp.hp, maxHp: opp.maxHp },
      });
      return this._result();
    }

    // Ball broke free: the player spends the turn on the hidden filler; the wild Pokémon acts.
    const base = { self: this.turnReqSeq.self, opponent: this.turnReqSeq.opponent };
    this.stream.write(`>p1 move ${this.fillerId}`);
    this.stream.write(`>p2 move ${p2Move}`);
    const progressed = () =>
      this.endInfo !== null || (this.turnReqSeq.self > base.self && this.turnReqSeq.opponent > base.opponent);
    const ok = await this._waitFor(progressed);
    await settle();
    if (!ok && !progressed()) {
      this._raiseIfStreamFailed();
      throw new SidecarError(CODES.INTERNAL, 'Showdown did not respond to the ball-turn request');
    }
    this._raiseIfShowdownRejected();
    this._raiseIfStreamFailed();

    // Drop the hidden filler's own `move` event; its other log lines (-nothing / -activate / -start)
    // never become events in the first place.
    this.events = this.events.filter(
      (ev) => !(ev.type === 'move' && ev.side === 'self' && ev.moveId === this.fillerId),
    );
    this._afterShowdownProgress();
    return this._result();
  }

  async _doRun() {
    const req = this.turnReq.self;
    if (!req || !req.active || !req.active[0]) {
      throw new SidecarError(CODES.ACTION_INVALID, 'the player has no active turn to act in');
    }
    this._consumeTurn();
    this.events.push({ type: 'run', ok: true });
    this._finishOwn('run', { caught: null });
    return this._result();
  }

  // ------------------------------------------------------------- capture math

  /**
   * Gen 7 capture roll (contract §2.5). `masterball` always succeeds with shakes 3.
   * @returns {{shakes:number, caught:boolean}}
   */
  _rollCapture(ball, catchRate, hp, maxHp, status) {
    if (ball.catchMultiplier === null) return { shakes: 3, caught: true };
    const ballBonus = Number.isFinite(ball.catchMultiplier) ? ball.catchMultiplier : 1.0;
    const statusBonus = STATUS_BONUS[status] || 1.0;
    const a = (((3 * maxHp - 2 * hp) * catchRate * ballBonus) / (3 * maxHp)) * statusBonus;
    if (a >= 255) return { shakes: 3, caught: true };
    const b = 65536 / Math.pow(255 / a, 0.25);
    let shakes = 0;
    for (let i = 0; i < 4; i++) {
      const r = this.captureRng.range16();
      if (r < b) shakes++;
      else break;
    }
    return { shakes: Math.min(shakes, 3), caught: shakes === 4 };
  }

  // ------------------------------------------------------------- end handling

  _afterShowdownProgress() {
    if (this.endInfo && !this.endResult) this._finalizeFromShowdown();
  }

  _finalizeFromShowdown() {
    if (this.endResult) return;
    const info = this.endInfo || {};
    const winner = info.winner === 'P1' ? 'self' : 'opponent';
    const result = winner === 'self' ? 'win' : 'lose';
    this._finishOwn(result, { caught: null, turns: Number.isFinite(info.turns) ? info.turns : undefined });
  }

  /** Close the battle locally (capture / run / Showdown end). */
  _finishOwn(result, { caught = null, turns } = {}) {
    if (this.endResult) return;
    const turn = this.norm.turn;
    const f = this.norm.field;
    this.ended = true;
    this.endResult = {
      result,
      state: {
        turn,
        turns: turns != null ? turns : turn,
        self: this._selfState(),
        opponent: {
          speciesId: f.opponent.speciesId,
          level: f.opponent.level,
          hp: Math.max(0, f.opponent.hp),
          maxHp: f.opponent.maxHp,
          status: f.opponent.status || null,
        },
        caught,
      },
    };
    this._closeStream();
  }

  // ------------------------------------------------------------ state output

  _selfState() {
    const f = this.norm.field.self;
    return {
      speciesId: f.speciesId,
      level: f.level,
      hp: Math.max(0, f.hp),
      maxHp: f.maxHp,
      status: f.status || null,
      moves: this._currentMoves(),
    };
  }

  /** Moves the player can submit now; after the battle ended, the team's four moves with mirrored pp. */
  _currentMoves() {
    const req = !this.endResult && this.turnReq.self ? this.turnReq.self : null;
    const offered = req && req.active && req.active[0] && Array.isArray(req.active[0].moves) ? req.active[0].moves : null;
    if (offered) {
      const rows = [];
      for (const m of offered) {
        if (!m || typeof m.id !== 'string' || m.id === this.fillerId) continue;
        rows.push(this._rowFromRequest(m));
      }
      if (rows.length) return rows;
    }
    return this._finalMoves();
  }

  _rowFromRequest(m) {
    const base = moveEntry(m.id) || {
      id: m.id,
      name: typeof m.move === 'string' ? m.move : m.id,
      type: null,
      category: null,
      power: null,
      accuracy: null,
      pp: 0,
      maxpp: 0,
    };
    const pp = Number.isFinite(m.pp)
      ? m.pp
      : this.ppTrack.has(m.id) && this.selfMeta.has(m.id)
        ? this.ppTrack.get(m.id)
        : base.pp;
    const maxpp = Number.isFinite(m.maxpp) ? m.maxpp : base.maxpp;
    return { id: base.id, name: base.name, type: base.type, category: base.category, power: base.power, accuracy: base.accuracy, pp, maxpp };
  }

  _finalMoves() {
    return this.selfRealMoves.map((id) => {
      const row = this.selfMeta.get(id) || moveEntry(id);
      const pp = this.ppTrack.has(id) ? this.ppTrack.get(id) : row.pp;
      return { id: row.id, name: row.name, type: row.type, category: row.category, power: row.power, accuracy: row.accuracy, pp, maxpp: row.maxpp };
    });
  }

  _stateForResponse() {
    if (this.endResult) return this.endResult.state;
    return {
      turn: this.norm.turn,
      self: this._selfState(),
      opponent: {
        speciesId: this.norm.field.opponent.speciesId,
        level: this.norm.field.opponent.level,
        hp: Math.max(0, this.norm.field.opponent.hp),
        maxHp: this.norm.field.opponent.maxHp,
        status: this.norm.field.opponent.status || null,
      },
    };
  }

  _takeEvents() {
    const out = this.events;
    this.events = [];
    return out;
  }

  _result() {
    const out = { battleId: this.battleId, events: this._takeEvents(), state: this._stateForResponse(), end: this.endResult };
    return out;
  }
}

/** Local copy of dex.maxHpOf to avoid a circular import surprise (same formula). */
function maxHpOfSpecies(sp, level) {
  if (sp.id === 'shedinja') return 1;
  return Math.floor(((2 * sp.baseStats.hp + 31) * level) / 100) + level + 10;
}
