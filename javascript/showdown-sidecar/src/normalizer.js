'use strict';

// Showdown raw protocol line -> normalized battle events (see docs/usum/battle/sidecar-protocol.md
// and docs/usum/battle/event-normalization.md).
//
// The normalizer keeps just enough per-slot state (HP / status / boosts / weather) to compute
// authoritative deltas for -damage / -heal / -boost lines whose protocol form only carries the
// resulting value.
//
// Non-deterministic lines (|t:| timestamps), presentation-only lines (|c:|, |:|, |-anim|,
// |-hitcount|, |-crit|, |-supereffective|, ...) and |error| are intentionally NOT mapped.

const { toID } = require('pokemon-showdown');

const STATS = ['atk', 'def', 'spa', 'spd', 'spe', 'accuracy', 'evasion'];
const WEATHER_MAP = {
  sunnyday: 'sunnyday',
  raindance: 'raindance',
  sandstorm: 'sandstorm',
  hail: 'hail',
  none: 'none',
};

function makeSlot() {
  return {
    hp: null,
    maxHp: null,
    status: null,
    speciesId: null,
    level: null,
    boosts: Object.create(null),
  };
}

/** ident is "p1a: Pikachu" / "p2a: Rattata"; returns "p1a" / "p2a" (or null). */
function slotKeyOf(ident) {
  if (typeof ident !== 'string') return null;
  const idx = ident.indexOf(':');
  const prefix = (idx >= 0 ? ident.slice(0, idx) : ident).trim();
  const m = /^(p[1-4])[a-z]?$/i.exec(prefix);
  return m ? m[1].toLowerCase() + 'a' : null;
}

/** Side ("p1"/"p2") from an ident; null for p3/p4/unknown. */
function sideOf(ident) {
  if (typeof ident !== 'string') return null;
  const m = /^\s*(p[1-4])[a-z]?:/i.exec(ident);
  if (!m) return null;
  const side = m[1].toLowerCase();
  return side === 'p1' || side === 'p2' ? side : null;
}

/**
 * Parse a condition string: "19/19", "8/13 par", "0 fnt", "0 fnt par".
 * Returns {hp, maxHp, status} or null.
 */
function parseCondition(cond, prevMaxHp) {
  if (typeof cond !== 'string') return null;
  const c = cond.trim();
  let m = /^(\d+)\s+fnt\b/i.exec(c);
  if (m) {
    return { hp: 0, maxHp: prevMaxHp || 0, status: null };
  }
  m = /^(\d+)\/(\d+)(?:\s+([a-z]+))?/i.exec(c);
  if (!m) return null;
  return {
    hp: parseInt(m[1], 10),
    maxHp: parseInt(m[2], 10),
    status: m[3] ? m[3].toLowerCase() : null,
  };
}

const HTML_ENTITIES = {
  amp: '&',
  lt: '<',
  gt: '>',
  quot: '"',
  '#39': "'",
  nbsp: ' ',
};

function cleanMessage(text) {
  if (typeof text !== 'string') return '';
  let out = text.replace(/<[^>]*>/g, '');
  out = out.replace(/&(#?\w+);/g, (whole, name) => {
    const key = name.toLowerCase();
    return Object.prototype.hasOwnProperty.call(HTML_ENTITIES, key) ? HTML_ENTITIES[key] : whole;
  });
  out = out.replace(/[\u0000-\u0008\u000b-\u001f]+/g, ' ').trim();
  if (out.length > 300) out = out.slice(0, 300) + '…';
  return out;
}

class Normalizer {
  constructor() {
    /** @type {Map<string, object>} slot key ("p1a"/"p2a") -> slot state */
    this.slots = new Map();
    this.weather = 'none';
  }

  _slot(key) {
    let s = this.slots.get(key);
    if (!s) {
      s = makeSlot();
      this.slots.set(key, s);
    }
    return s;
  }

  /**
   * @param {string} line one raw Showdown protocol line (may be "|" or "")
   * @param {{p1: string, p2: string}} names mutable map of current player display names
   * @returns {Array<object>} normalized events (0..n)
   */
  feed(line, names) {
    const events = [];
    if (typeof line !== 'string') return events;
    const trimmed = line.replace(/\r$/, '');
    if (!trimmed.startsWith('|')) return events;
    const parts = trimmed.split('|');
    const cmd = parts[1];
    if (!cmd) return events; // bare "|"

    switch (cmd) {
      case 'player': {
        // Remember the name Showdown actually uses (it sanitizes player names).
        const side = parts[2];
        if ((side === 'p1' || side === 'p2') && names) {
          names[side] = parts[3] || names[side];
        }
        return events;
      }

      case 'turn': {
        const turn = parseInt(parts[2], 10);
        if (Number.isFinite(turn)) events.push({ type: 'turn', turn });
        return events;
      }

      case 'move': {
        const side = sideOf(parts[2]);
        const moveName = parts[3];
        if (!side || !moveName) return events;
        const ev = { type: 'move', side, move: toID(moveName) };
        if (moveName.trim()) ev.name = moveName.trim();
        events.push(ev);
        return events;
      }

      case 'switch':
      case 'drag':
      case 'replace': {
        const side = sideOf(parts[2]);
        if (!side) return events;
        const key = slotKeyOf(parts[2]);
        if (!key) return events;
        const prev = this.slots.get(key) || makeSlot();
        const details = parts[3] || '';
        const speciesName = details.split(',')[0].trim();
        const speciesId = toID(speciesName);
        const lm = /,\s*L(\d+)/.exec(details);
        const level = lm ? parseInt(lm[1], 10) : 100;
        const parsed = parseCondition(parts[4], prev.maxHp || 0);
        const hp = parsed ? parsed.hp : (prev.hp == null ? 0 : prev.hp);
        const maxHp = parsed && parsed.maxHp ? parsed.maxHp : (prev.maxHp || 0);
        const status = parsed && parsed.status ? parsed.status : null;
        const next = {
          hp,
          maxHp,
          status,
          speciesId,
          level,
          // Switching out resets boosts; |replace| (Illusion reveal) does not.
          boosts: cmd === 'replace' ? prev.boosts : Object.create(null),
        };
        this.slots.set(key, next);
        events.push({
          type: 'switch',
          side,
          speciesId,
          level,
          hp,
          maxHp,
          status,
        });
        return events;
      }

      case '-damage':
      case '-heal':
      case '-sethp': {
        const side = sideOf(parts[2]);
        const key = slotKeyOf(parts[2]);
        if (!side || !key) return events;
        const s = this._slot(key);
        const parsed = parseCondition(parts[3], s.maxHp || 0);
        if (!parsed) return events;
        const prevHp = s.hp == null ? parsed.hp : s.hp;
        const prevStatus = s.status;
        const prevMaxHp = s.maxHp || 0;
        const nextMaxHp = parsed.maxHp || prevMaxHp;
        s.hp = parsed.hp;
        s.maxHp = nextMaxHp;

        const isDamage = cmd === '-damage' || (cmd === '-sethp' && parsed.hp < prevHp);
        const isHeal = cmd === '-heal' || (cmd === '-sethp' && parsed.hp > prevHp);
        if (isDamage) {
          events.push({
            type: 'damage',
            target: side,
            amount: Math.max(0, prevHp - parsed.hp),
            hp: parsed.hp,
            maxHp: nextMaxHp,
          });
        } else if (isHeal) {
          events.push({
            type: 'heal',
            target: side,
            amount: Math.max(0, parsed.hp - prevHp),
            hp: parsed.hp,
            maxHp: nextMaxHp,
          });
        }
        // A status suffix on the HP line is a fresh status when it differs from what we tracked.
        // "0 fnt" carries no status; keep whatever status the slot had.
        if (parsed.hp !== 0 && parsed.status && parsed.status !== prevStatus) {
          s.status = parsed.status;
          events.push({ type: 'status', target: side, status: parsed.status, hp: s.hp, maxHp: nextMaxHp });
        }
        return events;
      }

      case '-status': {
        const side = sideOf(parts[2]);
        const key = slotKeyOf(parts[2]);
        const status = toID(parts[3]);
        if (!side || !key || !status) return events;
        const s = this._slot(key);
        s.status = status;
        events.push({
          type: 'status',
          target: side,
          status,
          hp: s.hp == null ? 0 : s.hp,
          maxHp: s.maxHp == null ? 0 : s.maxHp,
        });
        return events;
      }

      case '-curestatus': {
        const side = sideOf(parts[2]);
        const key = slotKeyOf(parts[2]);
        if (!side || !key) return events;
        const s = this._slot(key);
        const status = toID(parts[3]) || s.status;
        if (!status) return events;
        s.status = null;
        events.push({ type: 'curestatus', target: side, status });
        return events;
      }

      case '-cureteam': {
        for (const [key, s] of this.slots) {
          const side = key.slice(0, 2);
          if (s.status) {
            events.push({ type: 'curestatus', target: side, status: s.status });
            s.status = null;
          }
        }
        return events;
      }

      case '-boost':
      case '-unboost': {
        const side = sideOf(parts[2]);
        const key = slotKeyOf(parts[2]);
        const stat = parts[3];
        let amount = parseInt(parts[4], 10);
        if (!side || !key || !stat || !Number.isFinite(amount)) return events;
        amount = cmd === '-unboost' ? -Math.abs(amount) : Math.abs(amount);
        const s = this._slot(key);
        const next = Math.max(-6, Math.min(6, (s.boosts[stat] || 0) + amount));
        s.boosts[stat] = next;
        events.push({ type: 'boost', target: side, stat, amount });
        return events;
      }

      case '-setboost': {
        const side = sideOf(parts[2]);
        const key = slotKeyOf(parts[2]);
        const stat = parts[3];
        const value = parseInt(parts[4], 10);
        if (!side || !key || !stat || !Number.isFinite(value)) return events;
        const s = this._slot(key);
        const cur = s.boosts[stat] || 0;
        const delta = Math.max(-6, Math.min(6, value)) - cur;
        s.boosts[stat] = Math.max(-6, Math.min(6, value));
        if (delta !== 0) events.push({ type: 'boost', target: side, stat, amount: delta });
        return events;
      }

      case '-clearboost':
      case '-invertboost': {
        const side = sideOf(parts[2]);
        const key = slotKeyOf(parts[2]);
        if (!side || !key) return events;
        const s = this._slot(key);
        for (const stat of STATS) {
          const cur = s.boosts[stat] || 0;
          if (!cur) continue;
          const delta = cmd === '-clearboost' ? -cur : -2 * cur;
          s.boosts[stat] = cmd === '-clearboost' ? 0 : -cur;
          events.push({ type: 'boost', target: side, stat, amount: delta });
        }
        return events;
      }

      case '-clearallboost': {
        for (const side of ['p1', 'p2']) {
          const key = side + 'a';
          const s = this.slots.get(key);
          if (!s) continue;
          for (const stat of STATS) {
            const cur = s.boosts[stat] || 0;
            if (!cur) continue;
            s.boosts[stat] = 0;
            events.push({ type: 'boost', target: side, stat, amount: -cur });
          }
        }
        return events;
      }

      case '-weather': {
        const raw = toID(parts[2]);
        if (!raw) return events;
        const mapped = Object.prototype.hasOwnProperty.call(WEATHER_MAP, raw) ? WEATHER_MAP[raw] : raw;
        if (mapped !== this.weather) {
          this.weather = mapped;
          events.push({ type: 'weather', weather: mapped });
        }
        return events;
      }

      case 'faint': {
        const side = sideOf(parts[2]);
        const key = slotKeyOf(parts[2]);
        if (!side || !key) return events;
        const s = this._slot(key);
        s.hp = 0;
        events.push({ type: 'faint', target: side });
        return events;
      }

      case 'win': {
        const rawName = parts[2] || '';
        let winner = 'tie';
        if (rawName && names) {
          if (rawName === names.p1) winner = 'p1';
          else if (rawName === names.p2) winner = 'p2';
          else if (toID(rawName) === toID(names.p1)) winner = 'p1';
          else if (toID(rawName) === toID(names.p2)) winner = 'p2';
        }
        events.push({ type: 'end', winner, reason: 'faint' });
        return events;
      }

      case 'tie': {
        events.push({ type: 'end', winner: 'tie', reason: 'tie' });
        return events;
      }

      case 'message':
      case '-message': {
        const text = cleanMessage(parts.slice(2).join('|'));
        if (text) events.push({ type: 'message', text });
        return events;
      }

      default:
        // Everything else (|-anim|, |c:|, |:|, |t:|, |upkeep|, |-crit|, |-supereffective|,
        // |-activate|, |-ability|, |-item|, |-enditem|, |-start|, |-end|, |error|, ...) is not
        // part of the normalized contract. See docs/usum/battle/event-normalization.md.
        return events;
    }
  }
}

module.exports = {
  Normalizer,
  parseCondition,
  slotKeyOf,
  sideOf,
  cleanMessage,
  WEATHER_MAP,
  STATS,
};
