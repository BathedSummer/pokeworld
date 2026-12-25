'use strict';

// Battle behaviour tests: initial turn events, full battle to end, deterministic replay, HP bounds,
// paralysis / sleep status events, sunny / rain weather events, 30-species team creation.

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { SidecarClient } = require('./helpers');

const SPECIES = require('../../../data/usum/battle/species.json');

let client;
let randomPinned; // sidecar whose Math.random is pinned via --require (must not change any result)

before(() => {
  client = new SidecarClient();
  randomPinned = new SidecarClient({
    args: ['--require', path.join(__dirname, 'no-math-random.cjs')],
  });
});

after(async () => {
  if (client) await client.close();
  if (randomPinned) await randomPinned.close();
});

function side(name, species, level, moves, extra = {}) {
  return { name, team: [{ species, level, moves, ...extra }] };
}

async function createBattle(c, { battleId, seed, p1, p2 }) {
  const resp = await c.request({ op: 'battle.create', battleId, seed, p1, p2 });
  assert.equal(resp.ok, true, `create ${battleId} failed: ${JSON.stringify(resp)}`);
  await c.waitForEvent(battleId, (ev) => ev.type === 'turn' && ev.turn === 1, 'initial turn');
  return resp;
}

/** Wait until the battle advances past `turn` (turn+1 event) or ends. */
function waitAdvance(c, battleId, turn, timeoutMs = 20000) {
  return c.waitFor(
    (lines) =>
      lines.find((l) => l.op === 'battle.event' && l.battleId === battleId && l.event.type === 'turn' && l.event.turn > turn) ||
      lines.find((l) => l.op === 'battle.end' && l.battleId === battleId) ||
      null,
    `battle ${battleId} to advance past turn ${turn}`,
    timeoutMs
  );
}

/** Drive a battle with a fixed action list; returns the raw lines (events + end + final state). */
async function replayBattle(c, battleId, { seed, p1, p2, actions }) {
  await createBattle(c, { battleId, seed, p1, p2 });
  let turn = 1;
  for (const action of actions) {
    if (c.endLine(battleId)) break;
    const resp = await c.request({ op: 'battle.action', battleId, ...action });
    assert.equal(resp.ok, true, `action failed: ${JSON.stringify(resp)}`);
    const advanced = await waitAdvance(c, battleId, turn);
    if (advanced.op === 'battle.end') break;
    turn = advanced.event.turn;
  }
  if (!c.endLine(battleId)) {
    // Make sure every event produced by the last action has landed before snapshotting.
    await waitAdvance(c, battleId, turn - 1);
  }
  const st = await c.state(battleId);
  return {
    events: c.events(battleId).map((l) => l.event),
    end: c.endLine(battleId),
    state: st,
  };
}

test('initial events after battle.create: switch p1, switch p2, turn 1 with seq 1..3', async () => {
  const id = 'init-1';
  await createBattle(client, {
    battleId: id,
    seed: [3, 1, 4, 1],
    p1: side('Ash', 'pikachu', 20, ['thunderbolt']),
    p2: side('Wild Rattata', 'rattata', 20, ['tackle']),
  });
  const evs = client.events(id);
  assert.deepEqual(
    evs.slice(0, 3).map((l) => [l.seq, l.event.type]),
    [
      [1, 'switch'],
      [2, 'switch'],
      [3, 'turn'],
    ]
  );
  assert.deepEqual(evs[0].event, {
    type: 'switch',
    side: 'p1',
    speciesId: 'pikachu',
    level: 20,
    hp: 50,
    maxHp: 50,
    status: null,
  });
  assert.deepEqual(evs[1].event, {
    type: 'switch',
    side: 'p2',
    speciesId: 'rattata',
    level: 20,
    hp: 48,
    maxHp: 48,
    status: null,
  });
  assert.deepEqual(evs[2].event, { type: 'turn', turn: 1 });
  for (const line of evs) assert.equal(line.battleId, id);
  await client.request({ op: 'battle.destroy', battleId: id });
});

test('a complete 1v1 battle runs to faint -> end -> battle.end', async () => {
  const id = 'full-1';
  await createBattle(client, {
    battleId: id,
    seed: [1, 18, 34, 50],
    p1: side('Ash', 'pikachu', 50, ['thunderbolt']),
    p2: side('Wild Charmander', 'charmander', 5, ['scratch']),
  });
  const resp = await client.request({
    op: 'battle.action',
    battleId: id,
    side: 'p1',
    choice: 'move thunderbolt',
    autoOpponent: true,
  });
  assert.equal(resp.ok, true);
  const endLine = await client.waitForEnd(id);
  const evs = client.events(id);
  const types = evs.map((l) => l.event.type);

  assert.deepEqual(types, ['switch', 'switch', 'turn', 'move', 'damage', 'faint', 'end']);
  for (let i = 0; i < evs.length; i++) assert.equal(evs[i].seq, i + 1, 'seq is contiguous from 1');

  // p1 moves first (Pikachu is faster) and one-shots the level-5 Charmander.
  const move = evs[3].event;
  assert.equal(move.side, 'p1');
  assert.equal(move.move, 'thunderbolt');
  const dmg = evs[4].event;
  const p2Switch = evs[1].event;
  assert.equal(dmg.target, 'p2');
  assert.equal(dmg.hp, 0);
  assert.equal(dmg.maxHp, p2Switch.maxHp);
  assert.equal(dmg.amount, p2Switch.maxHp);
  assert.ok(dmg.amount > 0);
  assert.deepEqual(evs[5].event, { type: 'faint', target: 'p2' });
  assert.deepEqual(evs[6].event, { type: 'end', winner: 'p1', reason: 'faint' });

  assert.equal(endLine.battleId, id);
  assert.equal(endLine.result, 'p1');
  assert.equal(endLine.winner, 'p1');
  assert.equal(endLine.reason, 'faint');

  const st = await client.state(id);
  assert.equal(st.finished, true);
  assert.equal(st.winner, 'p1');
  assert.deepEqual(st.waitingFor, []);
  assert.equal(st.p2.hp, 0);
  assert.equal(st.p2.maxHp, p2Switch.maxHp);
  assert.ok(st.p1.hp > 0 && st.p1.hp <= st.p1.maxHp);

  // After the natural end, actions are refused.
  const late = await client.request({
    op: 'battle.action',
    battleId: id,
    side: 'p1',
    choice: 'move thunderbolt',
    autoOpponent: true,
  });
  assert.equal(late.ok, false);
  assert.equal(late.error.code, 'BAD_REQUEST');
  await client.request({ op: 'battle.destroy', battleId: id });
});

test('deterministic replay: same seed + teams + actions give identical events, end and state', async () => {
  const battle = {
    seed: [42, 4242, 424242, 7],
    p1: side('Ash', 'magikarp', 20, ['tackle', 'splash']),
    p2: side('Wild Squirtle', 'squirtle', 20, ['tackle', 'tailwhip']),
    actions: Array.from({ length: 8 }, () => ({ side: 'p1', choice: 'move tackle', autoOpponent: true })),
  };
  const runA = await replayBattle(client, 'det-a', battle);
  const runB = await replayBattle(client, 'det-b', battle);
  const runPinned = await replayBattle(randomPinned, 'det-rand', battle);

  assert.ok(runA.events.length > 4, 'battle should have produced more than the initial events');
  assert.ok(
    runA.events.some((e) => e.type === 'damage' || e.type === 'move'),
    'battle should contain moves/damage'
  );
  assert.deepEqual(runB.events, runA.events);
  assert.deepEqual(runPinned.events, runA.events, 'Math.random must not influence the battle');
  assert.deepEqual(runB.end, runA.end);
  assert.deepEqual(runPinned.end, runA.end);
  assert.deepEqual(
    { turn: runB.state.turn, finished: runB.state.finished, winner: runB.state.winner, p1: runB.state.p1, p2: runB.state.p2 },
    { turn: runA.state.turn, finished: runA.state.finished, winner: runA.state.winner, p1: runA.state.p1, p2: runA.state.p2 }
  );
  await client.request({ op: 'battle.destroy', battleId: 'det-a' });
  await client.request({ op: 'battle.destroy', battleId: 'det-b' });
  await randomPinned.request({ op: 'battle.destroy', battleId: 'det-rand' });
});

test('seed-derived RNG is independent of Math.random and deterministic', () => {
  const { makeRng } = require('../src/rng');
  const original = Math.random;
  Math.random = () => {
    throw new Error('Math.random must not be used by the sidecar RNG');
  };
  try {
    const a1 = makeRng([1, 2, 3, 4]);
    const a2 = makeRng([1, 2, 3, 4]);
    const b = makeRng([9, 2, 3, 4]);
    const seqA1 = Array.from({ length: 8 }, () => a1());
    const seqA2 = Array.from({ length: 8 }, () => a2());
    const seqB = Array.from({ length: 8 }, () => b());
    assert.deepEqual(seqA1, seqA2);
    assert.notDeepEqual(seqA1, seqB);
    for (const v of seqA1) assert.ok(v >= 0 && v < 1);
  } finally {
    Math.random = original;
  }
});

test('damage / heal / status events never report HP outside [0, maxHp]', async () => {
  // Longer battle with both damage and status: nuzzle paralysis + tackles.
  const battle = {
    seed: [15, 32, 48, 64],
    p1: side('Ash', 'pikachu', 20, ['nuzzle', 'thunderbolt', 'splash']),
    p2: side('Wild Rattata', 'rattata', 20, ['tackle', 'tailwhip']),
    actions: Array.from({ length: 10 }, () => ({ side: 'p1', choice: 'move nuzzle', autoOpponent: true })),
  };
  const run = await replayBattle(client, 'bounds-1', battle);

  const lastHp = { p1: null, p2: null };
  let sawDamage = false;
  let sawStatus = false;
  for (const ev of run.events) {
    if (ev.type === 'switch') {
      assert.ok(ev.maxHp > 0);
      assert.ok(ev.hp >= 0 && ev.hp <= ev.maxHp);
      lastHp[ev.side] = { hp: ev.hp, maxHp: ev.maxHp };
    } else if (ev.type === 'damage' || ev.type === 'heal' || ev.type === 'status') {
      if (ev.type === 'damage') sawDamage = true;
      if (ev.type === 'status') sawStatus = true;
      assert.ok(Number.isInteger(ev.hp) && Number.isInteger(ev.maxHp));
      assert.ok(ev.maxHp > 0, `${ev.type} maxHp > 0`);
      assert.ok(ev.hp >= 0, `${ev.type} hp >= 0`);
      assert.ok(ev.hp <= ev.maxHp, `${ev.type} hp <= maxHp`);
      if (ev.type === 'damage' || ev.type === 'heal') {
        assert.ok(Number.isInteger(ev.amount), `${ev.type} amount integer`);
        assert.ok(ev.amount >= 0, `${ev.type} amount >= 0`);
        assert.ok(ev.amount <= ev.maxHp, `${ev.type} amount <= maxHp`);
      }
      if (ev.type === 'damage') assert.ok(ev.hp < ev.maxHp, 'damage leaves target below max HP');
      lastHp[ev.target] = { hp: ev.hp, maxHp: ev.maxHp };
    } else if (ev.type === 'faint') {
      assert.equal(lastHp[ev.target].hp, 0, 'faint follows a 0 HP');
    }
  }
  assert.ok(sawDamage, 'battle should include damage events');
  assert.ok(sawStatus, 'battle should include a status event');
  for (const s of ['p1', 'p2']) {
    assert.ok(run.state[s].hp >= 0 && run.state[s].hp <= run.state[s].maxHp);
    assert.equal(run.state[s].hp, lastHp[s].hp, `state ${s}.hp matches the last event`);
  }
  await client.request({ op: 'battle.destroy', battleId: 'bounds-1' });
});

test('paralysis: nuzzle emits status(par) with HP and state.status becomes par', async () => {
  const id = 'par-1';
  await createBattle(client, {
    battleId: id,
    seed: [501, 502, 503, 504],
    p1: side('Ash', 'pikachu', 20, ['nuzzle', 'splash']),
    p2: side('Wild Rattata', 'rattata', 20, ['tackle']),
  });
  const resp = await client.request({
    op: 'battle.action',
    battleId: id,
    side: 'p1',
    choice: 'move nuzzle',
    autoOpponent: true,
  });
  assert.equal(resp.ok, true);
  const statusLine = await client.waitForEvent(id, (ev) => ev.type === 'status', 'par status');
  const ev = statusLine.event;
  assert.deepEqual(ev, { type: 'status', target: 'p2', status: 'par', hp: 39, maxHp: 48 });
  await waitAdvance(client, id, 1);
  const st = await client.state(id);
  assert.equal(st.p2.status, 'par');
  assert.equal(st.p2.hp, 39);
  assert.equal(st.turn, 2);
  await client.request({ op: 'battle.destroy', battleId: id });
});

test('sleep: spore emits status(slp) with full HP and state.status becomes slp', async () => {
  const id = 'slp-1';
  await createBattle(client, {
    battleId: id,
    seed: [701, 702, 703, 704],
    p1: side('Ash', 'bulbasaur', 20, ['spore', 'splash']),
    p2: side('Wild Charmander', 'charmander', 20, ['scratch']),
  });
  const resp = await client.request({
    op: 'battle.action',
    battleId: id,
    side: 'p1',
    choice: 'move spore',
    autoOpponent: true,
  });
  assert.equal(resp.ok, true);
  const statusLine = await client.waitForEvent(id, (ev) => ev.type === 'status', 'slp status');
  assert.deepEqual(statusLine.event, { type: 'status', target: 'p2', status: 'slp', hp: 51, maxHp: 51 });
  await waitAdvance(client, id, 1);
  const st = await client.state(id);
  assert.equal(st.p2.status, 'slp');
  assert.equal(st.turn, 2);
  await client.request({ op: 'battle.destroy', battleId: id });
});

test('weather: sunnyday and raindance emit weather events', async () => {
  const sunnyId = 'wx-sun';
  await createBattle(client, {
    battleId: sunnyId,
    seed: [901, 902, 903, 904],
    p1: side('Ash', 'vulpix', 20, ['sunnyday', 'splash']),
    p2: side('Wild Charmander', 'charmander', 20, ['growl']),
  });
  let resp = await client.request({
    op: 'battle.action',
    battleId: sunnyId,
    side: 'p1',
    choice: 'move sunnyday',
    autoOpponent: true,
  });
  assert.equal(resp.ok, true);
  let wx = await client.waitForEvent(sunnyId, (ev) => ev.type === 'weather', 'sunnyday weather');
  assert.deepEqual(wx.event, { type: 'weather', weather: 'sunnyday' });
  await client.request({ op: 'battle.destroy', battleId: sunnyId });

  const rainId = 'wx-rain';
  await createBattle(client, {
    battleId: rainId,
    seed: [1001, 1002, 1003, 1004],
    p1: side('Ash', 'squirtle', 20, ['raindance', 'splash']),
    p2: side('Wild Charmander', 'charmander', 20, ['growl']),
  });
  resp = await client.request({
    op: 'battle.action',
    battleId: rainId,
    side: 'p1',
    choice: 'move 1',
    autoOpponent: true,
  });
  assert.equal(resp.ok, true);
  wx = await client.waitForEvent(rainId, (ev) => ev.type === 'weather', 'raindance weather');
  assert.deepEqual(wx.event, { type: 'weather', weather: 'raindance' });
  await client.request({ op: 'battle.destroy', battleId: rainId });
});

test('30 species from species.json can each be created as a battle (with HP/ability defaults)', async () => {
  assert.ok(SPECIES.species.length >= 30);
  const ids = SPECIES.species.slice(0, 30).map((s) => s.id);
  const battleIds = [];
  for (let i = 0; i < ids.length; i++) {
    const a = ids[i];
    const b = ids[(i + 7) % ids.length];
    const battleId = `species-${i}`;
    battleIds.push(battleId);
    const resp = await client.request({
      op: 'battle.create',
      battleId,
      seed: [i + 1, 10, 100, 1000],
      p1: side('A', a, 50, ['tackle']),
      p2: side('B', b, 50, ['tackle']),
    });
    assert.equal(resp.ok, true, `create failed for ${a} vs ${b}: ${JSON.stringify(resp)}`);
  }
  for (let i = 0; i < ids.length; i++) {
    const battleId = `species-${i}`;
    await client.waitForEvent(battleId, (ev) => ev.type === 'turn' && ev.turn === 1, 'initial turn');
    const evs = client.events(battleId);
    assert.deepEqual(evs.map((e) => e.seq), evs.map((_, n) => n + 1), `seq contiguous for ${battleId}`);
    const s1 = evs.find((l) => l.event.type === 'switch' && l.event.side === 'p1');
    const s2 = evs.find((l) => l.event.type === 'switch' && l.event.side === 'p2');
    assert.ok(s1 && s2, `switch events for ${battleId}`);
    assert.equal(s1.event.speciesId, ids[i]);
    assert.equal(s2.event.speciesId, ids[(i + 7) % ids.length]);
    for (const s of [s1.event, s2.event]) {
      assert.equal(s.level, 50);
      assert.ok(s.hp > 0 && s.hp === s.maxHp, 'starts at full HP');
      assert.equal(s.status, null);
    }
    // Defaults must be IV 31 / EV 0 at level 50: HP = floor((2*B+31)*50/100)+50+10 = B + 75.
    const baseHp1 = SPECIES.species.find((x) => x.id === ids[i]).baseStats.hp;
    const baseHp2 = SPECIES.species.find((x) => x.id === ids[(i + 7) % ids.length]).baseStats.hp;
    assert.equal(s1.event.maxHp, baseHp1 + 75, `default HP for ${ids[i]}`);
    assert.equal(s2.event.maxHp, baseHp2 + 75, `default HP for ${ids[(i + 7) % ids.length]}`);
  }
  for (const battleId of battleIds) {
    const d = await client.request({ op: 'battle.destroy', battleId });
    assert.equal(d.ok, true);
  }
});
