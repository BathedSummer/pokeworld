'use strict';

// Replays every vector in data/usum/battle/test-vectors.json over the real stdio JSON Lines
// protocol and checks the declared expectations (ordered events, absent events, exact counts,
// bounded intervals, final state subset). Vectors cover type effectiveness, paralysis, sleep and
// weather (sunny / rain). See docs/usum/battle/test-vectors.md.

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { SidecarClient } = require('./helpers');

const VECTORS = require('../../../data/usum/battle/test-vectors.json');

let client;

before(() => {
  client = new SidecarClient();
});

after(async () => {
  if (client) await client.close();
});

function sideOf(spec) {
  return spec;
}

/** Pattern matching: every key in pattern must be strictly equal on the event. */
function matches(ev, pattern) {
  for (const key of Object.keys(pattern)) {
    if (ev[key] !== pattern[key]) return false;
  }
  return true;
}

function describe(ev) {
  return JSON.stringify(ev);
}

/** Recursive subset match: every key in expected must match; objects recurse, arrays are deep-equal. */
function subsetMatch(actual, expected, path = '') {
  if (expected === null || typeof expected !== 'object') {
    assert.deepEqual(actual, expected, `final${path}`);
    return;
  }
  if (Array.isArray(expected)) {
    assert.deepEqual(actual, expected, `final${path}`);
    return;
  }
  assert.ok(actual !== null && typeof actual === 'object', `final${path} expected object, got ${JSON.stringify(actual)}`);
  for (const key of Object.keys(expected)) {
    subsetMatch(actual[key], expected[key], `${path}.${key}`);
  }
}

function checkAbsent(events, absent, where) {
  for (const pattern of absent || []) {
    const hit = events.find((ev) => matches(ev, pattern));
    assert.equal(hit, undefined, `${where}: unexpected event matching ${JSON.stringify(pattern)}: ${hit ? describe(hit) : ''}`);
  }
}

function checkEvents(events, patterns) {
  let cursor = -1;
  for (const pattern of patterns || []) {
    let found = -1;
    for (let i = cursor + 1; i < events.length; i++) {
      if (matches(events[i], pattern)) {
        found = i;
        break;
      }
    }
    assert.notEqual(found, -1, `missing event ${JSON.stringify(pattern)} after index ${cursor}\nevents: ${events.map(describe).join('\n')}`);
    cursor = found;
  }
}

function checkOccurrences(events, occurrences) {
  for (const { pattern, count } of occurrences || []) {
    const n = events.filter((ev) => matches(ev, pattern)).length;
    assert.equal(n, count, `expected ${count} occurrence(s) of ${JSON.stringify(pattern)}, got ${n}`);
  }
}

function checkBetween(events, between) {
  for (const rule of between || []) {
    const afterIdx = events.findIndex((ev) => matches(ev, rule.after));
    assert.notEqual(afterIdx, -1, `between: missing 'after' marker ${JSON.stringify(rule.after)}`);
    let beforeIdx = -1;
    for (let i = afterIdx + 1; i < events.length; i++) {
      if (matches(events[i], rule.before)) {
        beforeIdx = i;
        break;
      }
    }
    assert.notEqual(beforeIdx, -1, `between: missing 'before' marker ${JSON.stringify(rule.before)}`);
    const slice = events.slice(afterIdx + 1, beforeIdx);
    for (const pattern of rule.present || []) {
      assert.ok(
        slice.some((ev) => matches(ev, pattern)),
        `between: missing ${JSON.stringify(pattern)} between ${JSON.stringify(rule.after)} and ${JSON.stringify(rule.before)}\nslice: ${slice.map(describe).join('\n')}`
      );
    }
    checkAbsent(slice, rule.absent, `between ${JSON.stringify(rule.after)}..${JSON.stringify(rule.before)}`);
  }
}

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

async function runVector(v) {
  const battleId = `vec-${v.id}`;
  const created = await client.request({
    op: 'battle.create',
    battleId,
    seed: v.seed,
    p1: sideOf(v.p1),
    p2: sideOf(v.p2),
  });
  assert.equal(created.ok, true, `create failed: ${JSON.stringify(created)}`);
  await client.waitForEvent(battleId, (ev) => ev.type === 'turn' && ev.turn === 1, 'initial turn');

  let turn = 1;
  for (const step of v.steps) {
    if (client.endLine(battleId)) break;
    const resp = await client.request({ op: 'battle.action', battleId, ...step });
    assert.equal(resp.ok, true, `action ${JSON.stringify(step)} failed: ${JSON.stringify(resp)}`);
    const advanced = await waitAdvance(client, battleId, turn);
    if (advanced.op === 'battle.end') break;
    turn = advanced.event.turn;
  }
  await waitAdvance(client, battleId, turn - 1);

  const events = client.events(battleId).map((l) => l.event);
  const endLine = client.endLine(battleId);
  const state = await client.state(battleId);

  if (v.expect.events) checkEvents(events, v.expect.events);
  checkAbsent(events, v.expect.absent, 'whole battle');
  checkOccurrences(events, v.expect.occurrences);
  checkBetween(events, v.expect.between);
  if (v.expect.final) subsetMatch(state, v.expect.final, '');
  if (v.expect.end) {
    assert.ok(endLine, 'expected battle.end');
    for (const key of Object.keys(v.expect.end)) assert.equal(endLine[key], v.expect.end[key], `battle.end.${key}`);
  }

  const destroyed = await client.request({ op: 'battle.destroy', battleId });
  assert.equal(destroyed.ok, true);
  return { events, endLine, state };
}

for (const v of VECTORS.vectors) {
  test(`[${v.category}] ${v.id}: ${v.title}`, async () => {
    await runVector(v);
  });
}

test('every vector declares seed, non-empty teams and at least one expectation', () => {
  assert.ok(VECTORS.vectors.length >= 12);
  const categories = new Set();
  for (const v of VECTORS.vectors) {
    categories.add(v.category);
    assert.ok(Array.isArray(v.seed) && v.seed.length === 4, `${v.id}: seed`);
    for (const s of [v.p1, v.p2]) {
      assert.equal(s.team.length, 1, `${v.id}: 1v1 team`);
      assert.ok(s.team[0].species && s.team[0].moves.length >= 1, `${v.id}: mon`);
    }
    assert.ok(v.steps.length >= 1, `${v.id}: steps`);
    assert.ok(v.expect && (v.expect.events || v.expect.absent || v.expect.final), `${v.id}: expect`);
  }
  for (const cat of ['type-effectiveness', 'paralysis', 'sleep', 'weather']) {
    assert.ok(categories.has(cat), `missing category ${cat}`);
  }
  assert.ok(
    VECTORS.vectors.filter((v) => v.category === 'type-effectiveness').length >= 3,
    'at least 3 type-effectiveness vectors'
  );
  assert.ok(VECTORS.vectors.filter((v) => v.category === 'paralysis').length >= 3, 'at least 3 paralysis vectors');
  assert.ok(VECTORS.vectors.filter((v) => v.category === 'sleep').length >= 3, 'at least 3 sleep vectors');
  assert.ok(VECTORS.vectors.filter((v) => v.category === 'weather').length >= 3, 'at least 3 weather vectors');
});
