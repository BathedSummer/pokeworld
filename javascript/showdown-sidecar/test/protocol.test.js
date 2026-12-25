'use strict';

// Contract tests: envelope, request/response shapes, error codes, forceEnd / destroy lifecycle.
// Every request goes through the real stdio JSON Lines transport (child process).

const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { SidecarClient } = require('./helpers');
const { version: PS_VERSION } = require('pokemon-showdown/package.json');

const PROTOCOL_OPS = new Set([
  'hello.ok',
  'battle.create.ok',
  'battle.action.ok',
  'battle.state.ok',
  'battle.forceEnd.ok',
  'battle.destroy.ok',
  'battle.event',
  'battle.end',
  'error',
]);

let client;

before(() => {
  client = new SidecarClient();
});

after(async () => {
  if (client) await client.close();
});

function side(name, mon) {
  return { name, team: [mon] };
}

const PIKACHU = { species: 'pikachu', level: 20, moves: ['thunderbolt'] };
const RATTATA = { species: 'rattata', level: 20, moves: ['tackle'] };

function assertError(resp, expectedId, code, messageRe) {
  assert.equal(resp.id, expectedId, 'error must echo the request id');
  assert.equal(resp.ok, false);
  assert.equal(resp.op, 'error');
  assert.equal(resp.error.code, code);
  assert.equal(typeof resp.error.message, 'string');
  if (messageRe) assert.match(resp.error.message, messageRe);
}

function initialTurn(battleId) {
  return client.waitForEvent(battleId, (ev) => ev.type === 'turn' && ev.turn === 1, 'initial turn');
}

test('hello returns protocol version and engine name', async () => {
  const resp = await client.request({ op: 'hello' });
  assert.equal(resp.ok, true);
  assert.equal(resp.op, 'hello.ok');
  assert.equal(resp.v, 1);
  assert.equal(resp.engine, `pokemon-showdown@${PS_VERSION}`);
  assert.match(resp.engine, /^pokemon-showdown@\d+\.\d+\.\d+/);
});

test('hello accepts a caller-chosen id and echoes it verbatim', async () => {
  const resp = await client.requestWithId('hello-custom-id', { v: 1, op: 'hello', id: 'hello-custom-id' });
  assert.equal(resp.id, 'hello-custom-id');
  assert.equal(resp.op, 'hello.ok');
});

test('battle.create -> battle.state -> battle.destroy lifecycle', async () => {
  const id = 'life-1';
  const created = await client.request({
    op: 'battle.create',
    battleId: id,
    seed: [1, 2, 3, 4],
    p1: side('Ash', PIKACHU),
    p2: side('Wild Rattata', RATTATA),
  });
  assert.deepEqual(created, { id: created.id, ok: true, op: 'battle.create.ok', battleId: id });

  await initialTurn(id);
  const st = await client.state(id);
  assert.equal(st.op, 'battle.state.ok');
  assert.equal(st.battleId, id);
  assert.equal(st.turn, 1);
  assert.equal(st.finished, false);
  assert.equal(st.winner, null);
  assert.deepEqual(st.waitingFor, ['p1', 'p2']);
  assert.deepEqual(st.p1, { speciesId: 'pikachu', level: 20, hp: 50, maxHp: 50, status: null });
  assert.deepEqual(st.p2, { speciesId: 'rattata', level: 20, hp: 48, maxHp: 48, status: null });

  const destroyed = await client.request({ op: 'battle.destroy', battleId: id });
  assert.deepEqual(destroyed, { id: destroyed.id, ok: true, op: 'battle.destroy.ok' });

  // After destroy the battle id is gone and free to reuse.
  const st2 = await client.request({ op: 'battle.state', battleId: id });
  assertError(st2, st2.id, 'NOT_FOUND', /unknown battle/);

  const again = await client.request({
    op: 'battle.create',
    battleId: id,
    seed: [1, 2, 3, 4],
    p1: side('Ash', PIKACHU),
    p2: side('Wild Rattata', RATTATA),
  });
  assert.equal(again.ok, true);
  await initialTurn(id);
  const d2 = await client.request({ op: 'battle.destroy', battleId: id });
  assert.equal(d2.ok, true);
});

test('battle.action accepts a valid choice and acks before events', async () => {
  const id = 'action-1';
  const created = await client.request({
    op: 'battle.create',
    battleId: id,
    seed: [11, 22, 33, 44],
    p1: side('Ash', PIKACHU),
    p2: side('Wild Rattata', RATTATA),
  });
  assert.equal(created.ok, true);
  await initialTurn(id);

  const resp = await client.request({
    op: 'battle.action',
    battleId: id,
    side: 'p1',
    choice: 'move thunderbolt',
    autoOpponent: true,
  });
  assert.deepEqual(resp, { id: resp.id, ok: true, op: 'battle.action.ok' });
  // The acknowledgement precedes the events it caused.
  const ackIdx = client.lines.findIndex((l) => l.id === resp.id);
  const turn2 = await client.waitForEvent(id, (ev) => ev.type === 'turn' && ev.turn === 2, 'turn 2');
  assert.ok(client.lines.indexOf(turn2) > ackIdx);
  await client.request({ op: 'battle.destroy', battleId: id });
});

test('malformed lines: invalid JSON and non-object JSON return id-less BAD_REQUEST errors', async () => {
  client.sendRaw('{not json\n');
  const err1 = await client.waitFor(
    (lines) => lines.find((l) => l.op === 'error' && l.id === null && /invalid JSON/.test(l.error.message)),
    'invalid JSON error'
  );
  assertError(err1, null, 'BAD_REQUEST', /invalid JSON line/);

  client.sendRaw('[1,2,3]\n');
  const err2 = await client.waitFor(
    (lines) => lines.find((l) => l.op === 'error' && l.id === null && /must be a JSON object/.test(l.error.message)),
    'non-object error'
  );
  assertError(err2, null, 'BAD_REQUEST', /request must be a JSON object/);
});

test('missing id, wrong protocol version, unknown op', async () => {
  client.sendRaw(JSON.stringify({ v: 1, op: 'hello' }) + '\n');
  const noId = await client.waitFor(
    (lines) => lines.find((l) => l.op === 'error' && l.id === null && /id must be a string/.test(l.error.message)),
    'missing id error'
  );
  assertError(noId, null, 'BAD_REQUEST', /id must be a string/);

  const wrongV = await client.requestWithId('v-bad', { v: 2, op: 'hello', id: 'v-bad' });
  assertError(wrongV, 'v-bad', 'BAD_REQUEST', /unsupported protocol version/);

  const unknown = await client.request({ op: 'battle.teleport' });
  assertError(unknown, unknown.id, 'BAD_REQUEST', /unknown op/);
});

test('battle.create validation errors are BAD_REQUEST and leak no session', async () => {
  const base = {
    op: 'battle.create',
    battleId: 'bad-1',
    seed: [1, 2, 3, 4],
    p1: side('Ash', PIKACHU),
    p2: side('Wild Rattata', RATTATA),
  };

  let resp = await client.request({ ...base, battleId: '' });
  assertError(resp, resp.id, 'BAD_REQUEST', /battleId must be/);

  resp = await client.request({ ...base, seed: [1, 2, 3] });
  assertError(resp, resp.id, 'BAD_REQUEST', /seed must be an array of 4/);

  resp = await client.request({ ...base, seed: [1, 2, 3, 'x'] });
  assertError(resp, resp.id, 'BAD_REQUEST', /seed must be an array of 4/);

  resp = await client.request({ ...base, p1: side('Ash', { ...PIKACHU, species: 'notapokemon' }) });
  assertError(resp, resp.id, 'BAD_REQUEST', /unknown Gen7 species/);

  resp = await client.request({ ...base, p1: side('Ash', { ...PIKACHU, species: 'Pikachu' }) });
  assertError(resp, resp.id, 'BAD_REQUEST', /lowercase Showdown id/);

  resp = await client.request({ ...base, p1: side('Ash', { ...PIKACHU, moves: [] }) });
  assertError(resp, resp.id, 'BAD_REQUEST', /moves must be an array of 1\.\.4/);

  resp = await client.request({ ...base, p1: side('Ash', { ...PIKACHU, moves: ['hyperbeam9000'] }) });
  assertError(resp, resp.id, 'BAD_REQUEST', /unknown Gen7 move/);

  resp = await client.request({ ...base, p1: side('Ash', { ...PIKACHU, moves: ['tackle', 'tackle'] }) });
  assertError(resp, resp.id, 'BAD_REQUEST', /duplicate move/);

  resp = await client.request({ ...base, p1: side('Ash', { ...PIKACHU, ability: 'notanability' }) });
  assertError(resp, resp.id, 'BAD_REQUEST', /unknown Gen7 ability/);

  resp = await client.request({ ...base, p1: side('Ash', { ...PIKACHU, level: 0 }) });
  assertError(resp, resp.id, 'BAD_REQUEST', /level must be an integer/);

  resp = await client.request({ ...base, p1: side('Ash', { ...PIKACHU, level: 101 }) });
  assertError(resp, resp.id, 'BAD_REQUEST', /level must be an integer/);

  resp = await client.request({ ...base, p1: side('Ash', { ...PIKACHU, ivs: { hp: 32 } }) });
  assertError(resp, resp.id, 'BAD_REQUEST', /ivs\.hp must be an integer/);

  resp = await client.request({ ...base, p2: { name: 'Wild', team: [RATTATA, PIKACHU] } });
  assertError(resp, resp.id, 'BAD_REQUEST', /exactly 1 pokemon/);

  resp = await client.request({ ...base, p2: { name: '', team: [RATTATA] } });
  assertError(resp, resp.id, 'BAD_REQUEST', /name must be a non-empty string/);

  resp = await client.request({ ...base, p2: undefined });
  assertError(resp, resp.id, 'BAD_REQUEST', /p2 must be an object/);

  // None of the rejected creates left a session behind.
  resp = await client.request({ op: 'battle.state', battleId: 'bad-1' });
  assertError(resp, resp.id, 'NOT_FOUND', /unknown battle/);

  // Duplicate battleId.
  const ok = await client.request(base);
  assert.equal(ok.ok, true);
  resp = await client.request(base);
  assertError(resp, resp.id, 'BAD_REQUEST', /already exists/);
  await initialTurn('bad-1');
  await client.request({ op: 'battle.destroy', battleId: 'bad-1' });
});

test('battle.action validation errors: unknown battle, bad side, bad choice, bad autoOpponent', async () => {
  let resp = await client.request({
    op: 'battle.action',
    battleId: 'no-such-battle',
    side: 'p1',
    choice: 'move 1',
    autoOpponent: true,
  });
  assertError(resp, resp.id, 'NOT_FOUND', /unknown battle/);

  const id = 'action-bad';
  await client.request({
    op: 'battle.create',
    battleId: id,
    seed: [5, 6, 7, 8],
    p1: side('Ash', PIKACHU),
    p2: side('Wild Rattata', RATTATA),
  });
  await initialTurn(id);

  resp = await client.request({ op: 'battle.action', battleId: id, side: 'p3', choice: 'move 1' });
  assertError(resp, resp.id, 'BAD_REQUEST', /side must be 'p1' or 'p2'/);

  resp = await client.request({ op: 'battle.action', battleId: id, side: 'p1', choice: 'dance' });
  assertError(resp, resp.id, 'BAD_REQUEST', /choice must look like/);

  resp = await client.request({
    op: 'battle.action',
    battleId: id,
    side: 'p1',
    choice: 'move thunderbolt',
    autoOpponent: 'yes',
  });
  assertError(resp, resp.id, 'BAD_REQUEST', /autoOpponent must be a boolean/);

  // An out-of-range move number passes the syntax check but Showdown rejects it; the battle must
  // remain usable afterwards.
  resp = await client.request({
    op: 'battle.action',
    battleId: id,
    side: 'p1',
    choice: 'move 9',
    autoOpponent: true,
  });
  assertError(resp, resp.id, 'BAD_REQUEST');

  resp = await client.request({
    op: 'battle.action',
    battleId: id,
    side: 'p1',
    choice: 'move thunderbolt',
    autoOpponent: true,
  });
  assert.equal(resp.ok, true);
  await client.waitForEvent(id, (ev) => ev.type === 'turn' && ev.turn === 2, 'turn 2 after retry');
  await client.request({ op: 'battle.destroy', battleId: id });
});

test('battle.state / battle.forceEnd / battle.destroy on unknown battles return NOT_FOUND', async () => {
  let resp = await client.request({ op: 'battle.state', battleId: 'ghost' });
  assertError(resp, resp.id, 'NOT_FOUND');
  resp = await client.request({ op: 'battle.forceEnd', battleId: 'ghost', result: 'run' });
  assertError(resp, resp.id, 'NOT_FOUND');
  resp = await client.request({ op: 'battle.destroy', battleId: 'ghost' });
  assertError(resp, resp.id, 'NOT_FOUND');
});

test('battle.forceEnd(result=run): ack first, then end event + battle.end, battle is closed', async () => {
  const id = 'run-1';
  await client.request({
    op: 'battle.create',
    battleId: id,
    seed: [1, 2, 3, 4],
    p1: side('Ash', PIKACHU),
    p2: side('Wild Rattata', RATTATA),
  });
  await initialTurn(id);

  const bad = await client.request({ op: 'battle.forceEnd', battleId: id, result: 'win' });
  assertError(bad, bad.id, 'BAD_REQUEST', /result must be 'run' or 'capture'/);

  const resp = await client.request({ op: 'battle.forceEnd', battleId: id, result: 'run' });
  assert.deepEqual(resp, { id: resp.id, ok: true, op: 'battle.forceEnd.ok' });
  const ackIdx = client.lines.findIndex((l) => l.id === resp.id);

  const endLine = await client.waitForEnd(id);
  assert.equal(endLine.result, 'run');
  assert.equal(endLine.winner, 'p1');
  assert.equal(endLine.reason, 'run');

  const endEvent = await client.waitForEvent(id, (ev) => ev.type === 'end', 'end event');
  assert.deepEqual(endEvent.event, { type: 'end', winner: 'p1', reason: 'run' });
  assert.ok(client.lines.indexOf(endEvent) > ackIdx, 'end event must follow the forceEnd ack');
  assert.ok(client.lines.indexOf(endLine) > client.lines.indexOf(endEvent), 'battle.end follows end event');

  const events = client.events(id);
  assert.deepEqual(events.map((e) => e.seq), events.map((_, i) => i + 1), 'seq contiguous from 1');

  const st = await client.state(id);
  assert.equal(st.finished, true);
  assert.equal(st.winner, 'p1');
  assert.deepEqual(st.waitingFor, []);

  // No further actions are accepted and a second forceEnd is rejected.
  const act = await client.request({
    op: 'battle.action',
    battleId: id,
    side: 'p1',
    choice: 'move 1',
    autoOpponent: true,
  });
  assertError(act, act.id, 'BAD_REQUEST', /already finished/);
  const again = await client.request({ op: 'battle.forceEnd', battleId: id, result: 'capture' });
  assertError(again, again.id, 'BAD_REQUEST', /already finished/);
  await client.request({ op: 'battle.destroy', battleId: id });
});

test('battle.forceEnd(result=capture): battle.end carries capture result and reason', async () => {
  const id = 'capture-1';
  await client.request({
    op: 'battle.create',
    battleId: id,
    seed: [9, 9, 9, 9],
    p1: side('Ash', PIKACHU),
    p2: side('Wild Rattata', RATTATA),
  });
  await initialTurn(id);
  const resp = await client.request({ op: 'battle.forceEnd', battleId: id, result: 'capture' });
  assert.equal(resp.ok, true);
  const endLine = await client.waitForEnd(id);
  assert.equal(endLine.result, 'capture');
  assert.equal(endLine.reason, 'capture');
  const endEvent = await client.waitForEvent(id, (ev) => ev.type === 'end', 'end event');
  assert.equal(endEvent.event.reason, 'capture');
  await client.request({ op: 'battle.destroy', battleId: id });
});

test('all stdout lines are single-line JSON protocol messages', () => {
  assert.deepEqual(client.parseErrors, [], 'stdout must contain only JSON lines');
  assert.ok(client.lines.length > 0);
  for (const line of client.lines) {
    assert.equal(typeof line, 'object');
    assert.equal(typeof line.op, 'string');
    assert.ok(PROTOCOL_OPS.has(line.op), `unexpected op on stdout: ${line.op}`);
  }
});
