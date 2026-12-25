// Normalizes raw Showdown `|...|` log lines into the contract §3 event vocabulary.
// One Normalizer instance per battle. It tracks hp / status / boosts / weather so that
// `damage` and `heal` carry amount/hp/maxHp even though Showdown lines only name the new hp.
import { toID } from './showdown.js';

const STATUSES = new Set(['brn', 'par', 'slp', 'frz', 'psn', 'tox']);
const WEATHERS = new Set(['sunnyday', 'raindance', 'sandstorm', 'hail', 'none']);

/** "20/20", "16/20 par", "0 fnt" → { hp, maxHp, status? } (status undefined when not stated). */
export function parseCondition(cond) {
  const text = String(cond == null ? '' : cond).trim();
  const m = /^(\d+)\s*\/\s*(\d+)(?:\s+([a-z]+))?/.exec(text);
  if (m) {
    const status = m[3] && STATUSES.has(m[3]) ? m[3] : undefined;
    return { hp: parseInt(m[1], 10), maxHp: parseInt(m[2], 10), status };
  }
  const f = /^(\d+)\s+fnt/.exec(text);
  if (f) return { hp: 0, maxHp: undefined, status: undefined };
  return null;
}

/** "p1a: Pikachu" / "p2a: Rattata" / "p1" → 'self' (p1) | 'opponent' (p2) | null. */
export function sideOf(ident) {
  const s = toID(ident);
  if (!s) return null;
  if (s.startsWith('p1')) return 'self';
  if (s.startsWith('p2')) return 'opponent';
  return null;
}

export class Normalizer {
  /**
   * @param {{self:{speciesId:string,level:number,maxHp:number}, opponent:{speciesId:string,level:number,maxHp:number}}} init
   */
  constructor({ self, opponent }) {
    this.field = {
      self: { speciesId: self.speciesId, level: self.level, hp: self.maxHp, maxHp: self.maxHp, status: null },
      opponent: { speciesId: opponent.speciesId, level: opponent.level, hp: opponent.maxHp, maxHp: opponent.maxHp, status: null },
    };
    this.boosts = { self: {}, opponent: {} };
    this.weather = 'none';
    this.turn = 0;
    this.winner = null;
    this.lastEventKey = null;
    // |split|pN / secret line / shared line — only the shared (public) line is processed.
    this.splitStage = 0;
  }

  /** Seed hp/status from a request condition (authoritative after a turn). */
  setCondition(side, condition) {
    const pc = parseCondition(condition);
    if (!pc) return;
    const f = this.field[side];
    f.hp = pc.hp;
    if (pc.maxHp != null) f.maxHp = pc.maxHp;
    if (pc.status !== undefined) f.status = pc.status;
  }

  /**
   * Feed one raw log line.
   * @returns {object[]} normalized events (may be empty)
   */
  feed(line) {
    if (typeof line !== 'string') return [];
    if (line === '') return [];

    // --- split framing -------------------------------------------------------
    if (line.startsWith('|split|')) {
      this.splitStage = 1;
      return [];
    }
    if (this.splitStage === 1) {
      this.splitStage = 2;
      return []; // side-specific (secret) line: skipped
    }
    if (this.splitStage === 2) {
      this.splitStage = 0;
      // fall through: `line` is the shared (public) line
    }

    const events = this._parse(line);
    const out = [];
    for (const ev of events) {
      if (!ev) continue;
      const key = JSON.stringify(ev);
      if (key === this.lastEventKey) continue; // consecutive duplicate event → drop
      this.lastEventKey = key;
      out.push(ev);
    }
    return out;
  }

  /** @returns {object[]} */
  _parse(line) {
    const parts = line.split('|');
    const tag = parts[1];
    if (!tag) return [];
    const fieldOf = (side) => this.field[side];

    switch (tag) {
      case 't':
      case '':
      case 'upkeep':
      case 'start':
      case 'teamsize':
      case 'player':
      case 'gen':
      case 'tier':
      case 'gametype':
      case 'clearpoke':
      case 'poke':
      case 'teampreview':
      case 'rule':
      case 'rated':
      case 'raw':
      case 'html':
      case 'message':
      case '-message':
      case '-hint':
      case '-nothing':
      case '-anim':
      case '-block':
      case '-waiting':
      case '-item':
      case '-enditem':
      case '-activate':
      case '-prepare':
      case '-start':
      case '-end':
      case '-singlemove':
      case '-singleturn':
      case '-fieldstart':
      case '-fieldend':
      case '-sidestart':
      case '-sideend':
      case '-mustrecharge':
      case '-hitcount':
      case '-ohko':
      case '-notarget':
      case '-zpower':
      case '-primal':
      case '-mega':
      case '-transform':
      case '-formechange':
      case '-copyvolatile':
      case '-cureteam':
      case '-clearfuturemove':
      case '-residual':
      case '-attract':
      case '-damage-heal':
        return [];

      case 'turn': {
        const n = parseInt(parts[2], 10);
        if (!Number.isFinite(n)) return [];
        this.turn = n;
        return [{ type: 'turn', turn: n }];
      }

      case 'switch': {
        const side = sideOf(parts[2]);
        if (!side) return [];
        const f = fieldOf(side);
        const speciesId = toID((parts[3] || '').split(',')[0]);
        if (speciesId) f.speciesId = speciesId;
        this.setCondition(side, parts[4]);
        this.boosts[side] = {};
        return [{ type: 'switch', side, speciesId: f.speciesId, hp: f.hp, maxHp: f.maxHp }];
      }

      case 'move': {
        const side = sideOf(parts[2]);
        if (!side) return [];
        const moveName = parts[3] || '';
        const moveId = toID(moveName);
        if (!moveId) return [];
        const ev = { type: 'move', side, moveId, moveName };
        const target = sideOf(parts[4]);
        if (target) ev.target = target;
        return [ev];
      }

      case '-damage': {
        const target = sideOf(parts[2]);
        if (!target) return [];
        const f = fieldOf(target);
        const pc = parseCondition(parts[3]);
        if (!pc) return [];
        if (pc.maxHp != null) f.maxHp = pc.maxHp;
        if (pc.status !== undefined) f.status = pc.status;
        const prev = f.hp;
        f.hp = pc.hp;
        if (f.hp <= 0) f.status = null;
        return [{ type: 'damage', target, amount: Math.max(0, prev - f.hp), hp: f.hp, maxHp: f.maxHp }];
      }

      case '-heal': {
        const target = sideOf(parts[2]);
        if (!target) return [];
        const f = fieldOf(target);
        const pc = parseCondition(parts[3]);
        if (!pc) return [];
        if (pc.maxHp != null) f.maxHp = pc.maxHp;
        if (pc.status !== undefined) f.status = pc.status;
        const prev = f.hp;
        f.hp = pc.hp;
        return [{ type: 'heal', target, amount: Math.max(0, f.hp - prev), hp: f.hp, maxHp: f.maxHp }];
      }

      case '-sethp': {
        // Showdown has no `sethp` event in the contract; it becomes damage/heal by delta.
        const target = sideOf(parts[2]);
        if (!target) return [];
        const f = fieldOf(target);
        const pc = parseCondition(parts[3]);
        if (!pc) return [];
        if (pc.maxHp != null) f.maxHp = pc.maxHp;
        const prev = f.hp;
        f.hp = pc.hp;
        const delta = f.hp - prev;
        if (delta < 0) return [{ type: 'damage', target, amount: -delta, hp: f.hp, maxHp: f.maxHp }];
        if (delta > 0) return [{ type: 'heal', target, amount: delta, hp: f.hp, maxHp: f.maxHp }];
        return [];
      }

      case '-status': {
        const target = sideOf(parts[2]);
        const status = (parts[3] || '').toLowerCase();
        if (!target || !STATUSES.has(status)) return [];
        fieldOf(target).status = status;
        return [{ type: 'status', target, status }];
      }

      case '-curestatus': {
        const target = sideOf(parts[2]);
        if (!target) return [];
        fieldOf(target).status = null;
        return [{ type: 'curestatus', target }];
      }

      case '-boost':
      case '-unboost': {
        const target = sideOf(parts[2]);
        if (!target) return [];
        const stat = parts[3] || '';
        const raw = parseInt(parts[4], 10);
        if (!stat || !Number.isFinite(raw)) return [];
        const amount = tag === '-unboost' ? -raw : raw;
        this.boosts[target][stat] = (this.boosts[target][stat] || 0) + amount;
        return [{ type: 'boost', target, stat, amount }];
      }

      case '-setboost': {
        const target = sideOf(parts[2]);
        if (!target) return [];
        const stat = parts[3] || '';
        const value = parseInt(parts[4], 10);
        if (!stat || !Number.isFinite(value)) return [];
        const old = this.boosts[target][stat] || 0;
        this.boosts[target][stat] = value;
        const delta = value - old;
        if (delta === 0) return [];
        return [{ type: 'boost', target, stat, amount: delta }];
      }

      case '-clearboost':
      case '-clearpositiveboost':
      case '-clearnegativeboost': {
        const target = sideOf(parts[2]);
        if (!target) return [];
        return this._clearBoosts(target, tag === '-clearboost' ? 'all' : tag === '-clearpositiveboost' ? 'positive' : 'negative');
      }

      case '-clearallboost': {
        return [...this._clearBoosts('self', 'all'), ...this._clearBoosts('opponent', 'all')];
      }

      case '-weather': {
        const raw = toID(parts[2]);
        if (!raw) return [];
        const weather = WEATHERS.has(raw) ? raw : raw;
        if (weather === this.weather) return []; // same weather again (e.g. `[upkeep]`) → no change
        this.weather = weather;
        return [{ type: 'weather', weather }];
      }

      case '-supereffective':
      case '-resisted':
      case '-immune': {
        const target = sideOf(parts[2]);
        if (!target) return [];
        const value = tag === '-supereffective' ? 2 : tag === '-resisted' ? 0.5 : 0;
        return [{ type: 'effectiveness', target, value }];
      }

      case '-crit': {
        const target = sideOf(parts[2]);
        return target ? [{ type: 'crit', target }] : [];
      }
      case '-miss': {
        const target = sideOf(parts[2]);
        return target ? [{ type: 'miss', target }] : [];
      }
      case '-fail': {
        const target = sideOf(parts[2]);
        return target ? [{ type: 'fail', target }] : [];
      }

      case 'cant': {
        const target = sideOf(parts[2]);
        if (!target) return [];
        return [{ type: 'cant', target, reason: parts[3] || '' }];
      }

      case '-faint':
      case 'faint': {
        const target = sideOf(parts[2]);
        if (!target) return [];
        const f = fieldOf(target);
        f.hp = 0;
        f.status = null;
        return [{ type: 'faint', target }];
      }

      case '-ability': {
        const target = sideOf(parts[2]);
        const abilityId = toID(parts[3]);
        if (!target || !abilityId) return [];
        return [{ type: 'ability', target, abilityId }];
      }

      case 'win': {
        const winner = parts[2] === 'P1' ? 'self' : 'opponent';
        this.winner = winner;
        return [{ type: 'end', winner }];
      }
      case 'tie': {
        // 1v1 never ties in scope; represented as an opponent win (documented).
        this.winner = 'opponent';
        return [{ type: 'end', winner: 'opponent' }];
      }

      default:
        // Unknown Showdown line → dropped (contract §3).
        return [];
    }
  }

  _clearBoosts(target, which) {
    const out = [];
    const b = this.boosts[target];
    for (const stat of Object.keys(b)) {
      const v = b[stat] || 0;
      if (v === 0) continue;
      if (which === 'positive' && v < 0) continue;
      if (which === 'negative' && v > 0) continue;
      out.push({ type: 'boost', target, stat, amount: -v });
      b[stat] = 0;
    }
    return out;
  }
}
