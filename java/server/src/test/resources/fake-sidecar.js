'use strict';
// Deterministic in-process fake of the battle sidecar (docs/usum/battle/sidecar-protocol.md).
// Used by java/server ServerTest so the Java battle loop is tested without the real
// showdown-sidecar. Logic is fixed on purpose:
//   maxHp = 4 * level + 10; p1 hits p2 for 7, p2 hits p1 for 2 (tackle);
//   one "move N" action emits 5 events (or fewer plus end + battle.end on a faint).
// Test hooks (environment variables, file presence):
//   FAKE_SIDECAR_CRASH_FILE      process exits (code 3) within ~40 ms of the file appearing
//   FAKE_SIDECAR_FAIL_CREATE_FILE battle.create fails with an internal message ("SECRET_INTERNAL_DETAIL")
//   FAKE_SIDECAR_STALL_FILE      battle.action is accepted but leaves waitingFor ["p2"] with no events
const fs = require('fs');
const readline = require('readline');

const CRASH_FILE = process.env.FAKE_SIDECAR_CRASH_FILE || '';
const FAIL_CREATE_FILE = process.env.FAKE_SIDECAR_FAIL_CREATE_FILE || '';
const STALL_FILE = process.env.FAKE_SIDECAR_STALL_FILE || '';

const battles = new Map();

function send(obj) {
  process.stdout.write(JSON.stringify(obj) + '\n');
}
function ok(id, op, extra) {
  send(Object.assign({ v: 1, id, ok: true, op }, extra || {}));
}
function fail(id, op, code, message) {
  send({ v: 1, id, ok: false, op: 'error', error: { code, message } });
}
function sideState(st, side) {
  const s = st[side];
  return { speciesId: s.species, level: s.level, hp: s.hp, maxHp: s.maxHp, status: s.status || null };
}
function statePayload(st) {
  return {
    battleId: st.battleId,
    turn: st.turn,
    finished: st.finished,
    winner: st.winner || null,
    waitingFor: st.waitingFor.slice(),
    p1: sideState(st, 'p1'),
    p2: sideState(st, 'p2'),
  };
}
function pushEvent(st, ev) {
  st.seq += 1;
  send({ v: 1, op: 'battle.event', battleId: st.battleId, seq: st.seq, event: ev });
}
function pushEnd(st, result, winner, reason) {
  send({ v: 1, op: 'battle.end', battleId: st.battleId, result, winner, reason });
}
function sideFromCreate(side) {
  const mon = (side && Array.isArray(side.team) && side.team[0]) || {};
  const level = typeof mon.level === 'number' ? mon.level : 5;
  const maxHp = 4 * level + 10;
  return {
    species: String(mon.species || 'unknown'),
    level,
    moves: Array.isArray(mon.moves) ? mon.moves.map(String) : [],
    hp: maxHp,
    maxHp,
    status: null,
  };
}

function handleCreate(req) {
  const id = req.id;
  if (FAIL_CREATE_FILE && fs.existsSync(FAIL_CREATE_FILE)) {
    fail(id, 'battle.create', 'INTERNAL', 'SECRET_INTERNAL_DETAIL: simulated engine failure');
    return;
  }
  const battleId = req.battleId;
  if (typeof battleId !== 'string' || !battleId || !req.p1 || !req.p2) {
    fail(id, 'battle.create', 'BAD_REQUEST', 'battleId, p1 and p2 are required');
    return;
  }
  if (battles.has(battleId)) {
    fail(id, 'battle.create', 'BAD_REQUEST', 'battle already exists');
    return;
  }
  const p1 = sideFromCreate(req.p1);
  const p2 = sideFromCreate(req.p2);
  if (p1.moves.length === 0 || p2.moves.length === 0) {
    fail(id, 'battle.create', 'BAD_REQUEST', 'team members need moves');
    return;
  }
  const st = {
    battleId, seq: 0, turn: 1, finished: false, winner: null, reason: null,
    waitingFor: ['p1'], p1, p2,
  };
  battles.set(battleId, st);
  ok(id, 'battle.create.ok', { battleId });
  pushEvent(st, { type: 'turn', turn: 1 });
  pushEvent(st, { type: 'switch', side: 'p1', speciesId: p1.species, level: p1.level, hp: p1.hp, maxHp: p1.maxHp, status: null });
  pushEvent(st, { type: 'switch', side: 'p2', speciesId: p2.species, level: p2.level, hp: p2.hp, maxHp: p2.maxHp, status: null });
}

function handleState(req) {
  const st = battles.get(req.battleId);
  if (!st) {
    fail(req.id, 'battle.state', 'NOT_FOUND', 'no such battle');
    return;
  }
  ok(req.id, 'battle.state.ok', statePayload(st));
}

function finishBattle(st, result, winner, reason) {
  st.finished = true;
  st.winner = winner;
  st.reason = reason;
  st.waitingFor = [];
}

function handleAction(req) {
  const id = req.id;
  const st = battles.get(req.battleId);
  if (!st) {
    fail(id, 'battle.action', 'NOT_FOUND', 'no such battle');
    return;
  }
  if (st.finished) {
    fail(id, 'battle.action', 'BAD_REQUEST', 'battle is already finished');
    return;
  }
  if (req.side !== 'p1' || !st.waitingFor.includes('p1')) {
    fail(id, 'battle.action', 'BAD_REQUEST', 'not waiting for p1');
    return;
  }
  const m = /^move (\d+)$/.exec(String(req.choice || ''));
  if (!m) {
    fail(id, 'battle.action', 'BAD_REQUEST', 'unsupported choice');
    return;
  }
  const idx = parseInt(m[1], 10) - 1;
  if (idx < 0 || idx >= st.p1.moves.length) {
    fail(id, 'battle.action', 'BAD_REQUEST', 'move index out of range');
    return;
  }
  if (STALL_FILE && fs.existsSync(STALL_FILE)) {
    st.waitingFor = ['p2'];
    ok(id, 'battle.action.ok', { battleId: st.battleId });
    return;
  }
  ok(id, 'battle.action.ok', { battleId: st.battleId });
  const evs = [];
  const move1 = st.p1.moves[idx];
  evs.push({ type: 'move', side: 'p1', move: move1, name: move1 });
  const dmg2 = Math.min(7, st.p2.hp);
  st.p2.hp -= dmg2;
  evs.push({ type: 'damage', target: 'p2', amount: dmg2, hp: st.p2.hp, maxHp: st.p2.maxHp });
  if (st.p2.hp <= 0) {
    evs.push({ type: 'faint', target: 'p2' });
    evs.push({ type: 'end', winner: 'p1', reason: 'faint' });
    finishBattle(st, 'p1', 'p1', 'faint');
    evs.forEach((e) => pushEvent(st, e));
    pushEnd(st, 'p1', 'p1', 'faint');
    return;
  }
  const move2 = st.p2.moves[0] || 'tackle';
  evs.push({ type: 'move', side: 'p2', move: move2, name: move2 });
  const dmg1 = Math.min(2, st.p1.hp);
  st.p1.hp -= dmg1;
  evs.push({ type: 'damage', target: 'p1', amount: dmg1, hp: st.p1.hp, maxHp: st.p1.maxHp });
  if (st.p1.hp <= 0) {
    evs.push({ type: 'faint', target: 'p1' });
    evs.push({ type: 'end', winner: 'p2', reason: 'faint' });
    finishBattle(st, 'p2', 'p2', 'faint');
    evs.forEach((e) => pushEvent(st, e));
    pushEnd(st, 'p2', 'p2', 'faint');
    return;
  }
  st.turn += 1;
  evs.push({ type: 'turn', turn: st.turn });
  st.waitingFor = ['p1'];
  evs.forEach((e) => pushEvent(st, e));
}

function handleForceEnd(req) {
  const id = req.id;
  const st = battles.get(req.battleId);
  if (!st) {
    fail(id, 'battle.forceEnd', 'NOT_FOUND', 'no such battle');
    return;
  }
  const result = String(req.result || '');
  if (result !== 'run' && result !== 'capture') {
    fail(id, 'battle.forceEnd', 'BAD_REQUEST', 'result must be run or capture');
    return;
  }
  ok(id, 'battle.forceEnd.ok', { battleId: st.battleId });
  if (st.finished) {
    return;
  }
  finishBattle(st, result, 'p1', result);
  pushEvent(st, { type: 'end', winner: 'p1', reason: result });
  pushEnd(st, result, 'p1', result);
}

function handle(req) {
  const id = req && req.id;
  try {
    switch (req && req.op) {
      case 'hello':
        ok(id, 'hello.ok', { engine: 'fake-sidecar@test', engineVersion: '0.0.0-fake', node: process.version });
        break;
      case 'battle.create':
        handleCreate(req);
        break;
      case 'battle.state':
        handleState(req);
        break;
      case 'battle.action':
        handleAction(req);
        break;
      case 'battle.forceEnd':
        handleForceEnd(req);
        break;
      case 'battle.destroy':
        if (battles.delete(req.battleId)) {
          ok(id, 'battle.destroy.ok', { battleId: req.battleId });
        } else {
          fail(id, 'battle.destroy', 'NOT_FOUND', 'no such battle');
        }
        break;
      default:
        fail(id, String((req && req.op) || '?'), 'BAD_REQUEST', 'unknown op');
    }
  } catch (e) {
    fail(id, String((req && req.op) || '?'), 'INTERNAL', 'fake sidecar crashed: ' + e.message);
  }
}

if (CRASH_FILE) {
  setInterval(() => {
    if (fs.existsSync(CRASH_FILE)) {
      process.stderr.write('fake-sidecar: crash file present, exiting with code 3\n', () => process.exit(3));
    }
  }, 40);
}

const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
rl.on('line', (line) => {
  const trimmed = line.trim();
  if (!trimmed) {
    return;
  }
  let req;
  try {
    req = JSON.parse(trimmed);
  } catch (e) {
    process.stderr.write('fake-sidecar: ignoring malformed line\n');
    return;
  }
  handle(req);
});
rl.on('close', () => process.exit(0));
process.stderr.write('fake-sidecar: ready\n');
