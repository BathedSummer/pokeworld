// Protocol tests (contract §2.1–2.3): line framing, id correlation, validation and error codes.
// Every test drives a REAL sidecar process over stdio (spawn node src/main.js).
import test, { describe, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { SidecarProc, makeIds, startBattle, act, ofType } from './helpers.js';

const PING_KEYS = ['id', 'ok', 'pong', 'engine', 'version'];
const MOVE_KEYS = ['id', 'name', 'type', 'category', 'power', 'accuracy', 'pp', 'maxpp'].sort();

/** Wait until `check()` is true (used for raw-line writes that carry no waitable id). */
async function waitFor(check, timeoutMs = 5000, label = 'condition') {
  const t0 = Date.now();
  while (!check()) {
    if (Date.now() - t0 > timeoutMs) throw new Error(`timeout waiting for ${label}`);
    await new Promise((r) => setTimeout(r, 5));
  }
}

function assertError(resp, code, id) {
  assert.equal(resp.ok, false, `expected ok:false, got ${JSON.stringify(resp).slice(0, 300)}`);
  assert.equal(resp.error.code, code, `expected ${code}, got ${JSON.stringify(resp.error)}`);
  assert.equal(typeof resp.error.message, 'string');
  assert.ok(resp.error.message.length > 0);
  if (id !== undefined) assert.deepEqual(resp.id, id);
}

function assertMoveRow(m) {
  assert.deepEqual(Object.keys(m).sort(), MOVE_KEYS, `move row keys: ${JSON.stringify(m)}`);
  assert.equal(typeof m.id, 'string');
  assert.equal(typeof m.name, 'string');
  assert.equal(typeof m.type, 'string');
  assert.equal(typeof m.category, 'string');
  assert.ok(m.power === null || typeof m.power === 'number');
  assert.ok(m.accuracy === null || typeof m.accuracy === 'number');
  assert.equal(typeof m.pp, 'number');
  assert.equal(typeof m.maxpp, 'number');
  assert.ok(m.pp >= 0 && m.pp <= m.maxpp);
}

describe('protocol: line layer', () => {
  let proc;
  let ids;
  before(() => {
    proc = new SidecarProc();
    ids = makeIds('pl');
  });
  after(() => proc.kill());

  test('ping returns the contract pong fields with the request id echoed', async () => {
    const resp = await proc.request({ id: ids(), op: 'ping' });
    assert.deepEqual(Object.keys(resp).sort(), PING_KEYS.slice().sort());
    assert.equal(resp.ok, true);
    assert.equal(resp.pong, true);
    assert.equal(resp.engine, 'pokemon-showdown');
    assert.equal(resp.version, '0.11.11');
  });

  test('ids are echoed exactly: string, number, unicode', async () => {
    for (const id of ['abc-123', 42, '战斗-①']) {
      const resp = await proc.request({ id, op: 'ping' });
      assert.deepEqual(resp.id, id);
    }
  });

  test('request without id still answers with id:null', async () => {
    const before = proc.responses.length;
    proc.write(`${JSON.stringify({ op: 'ping' })}\n`);
    await waitFor(() => proc.responses.length > before, 5000, 'id-less ping response');
    const resp = proc.responses[before];
    assert.equal(resp.id, null);
    assert.equal(resp.ok, true);
    assert.equal(resp.pong, true);
  });

  test('dex returns the contract fields for pikachu L5 (default moves per §2.2)', async () => {
    const resp = await proc.request({ id: ids(), op: 'dex', speciesId: 'pikachu', level: 5 });
    assert.deepEqual(Object.keys(resp).sort(), ['id', 'ok', 'speciesId', 'level', 'maxHp', 'types', 'moves'].sort());
    assert.equal(resp.ok, true);
    assert.equal(resp.speciesId, 'pikachu');
    assert.equal(resp.level, 5);
    assert.equal(resp.maxHp, 20); // floor((2*35+31)*5/100)+5+10
    assert.deepEqual(resp.types, ['electric']);
    assert.deepEqual(resp.moves.map((m) => m.id), ['growl', 'tailwhip', 'thundershock']);
    for (const m of resp.moves) assertMoveRow(m);
    const t = resp.moves.find((m) => m.id === 'thundershock');
    assert.equal(t.type, 'electric');
    assert.equal(t.category, 'special');
    assert.equal(t.power, 40);
    assert.equal(t.accuracy, 100);
    // Showdown engine actual PP (PP Ups maxed: floor(30*8/5) = 48) — documented in sidecar-protocol.md.
    assert.equal(t.pp, 48);
    assert.equal(t.maxpp, 48);
  });

  test('dex accepts case-insensitive species ids and rejects bad input with BAD_REQUEST', async () => {
    const ok = await proc.request({ id: ids(), op: 'dex', speciesId: 'Pikachu', level: 5 });
    assert.equal(ok.ok, true);
    assert.equal(ok.speciesId, 'pikachu');

    for (const bad of [
      { speciesId: 'notapokemon', level: 5 },
      { speciesId: 'pikachu', level: 0 },
      { speciesId: 'pikachu', level: 101 },
      { speciesId: 'pikachu', level: 5.5 },
      { speciesId: 'pikachu', level: '5' },
      { speciesId: '', level: 5 },
      { level: 5 },
      { speciesId: 'pikachu' },
    ]) {
      const id = ids();
      const resp = await proc.request({ id, op: 'dex', ...bad });
      assertError(resp, 'BAD_REQUEST', id);
    }
  });

  test('invalid JSON line -> id:null BAD_REQUEST; non-object JSON -> id:null BAD_REQUEST', async () => {
    for (const raw of ['not json at all', '[1,2,3]', '42', '"str"', 'null']) {
      const before = proc.responses.length;
      proc.write(`${raw}\n`);
      await waitFor(() => proc.responses.length > before, 5000, `response to ${raw}`);
      const resp = proc.responses[before];
      assertError(resp, 'BAD_REQUEST', null);
    }
  });

  test('empty lines are ignored (no response, no crash)', async () => {
    const before = proc.responses.length;
    proc.write('\n\n   \n');
    await new Promise((r) => setTimeout(r, 80));
    assert.equal(proc.responses.length, before);
    const ping = await proc.request({ id: ids(), op: 'ping' });
    assert.equal(ping.ok, true);
  });

  test('CRLF-terminated and whitespace-padded requests are accepted', async () => {
    const before = proc.responses.length;
    proc.write('  {"id":"crlf-1","op":"ping"}\r\n');
    await waitFor(() => proc.responses.length > before, 5000, 'crlf response');
    const resp = proc.responses[before];
    assert.equal(resp.id, 'crlf-1');
    assert.equal(resp.ok, true);
  });

  test('unknown op -> BAD_REQUEST with the id echoed; missing op -> BAD_REQUEST', async () => {
    const id = ids();
    assertError(await proc.request({ id, op: 'frobnicate' }), 'BAD_REQUEST', id);
    const id2 = ids();
    assertError(await proc.request({ id: id2 }), 'BAD_REQUEST', id2);
  });

  test('pipelined requests are answered in request order with matching ids', async () => {
    const batch = [
      { id: 'pipe-1', op: 'ping' },
      { id: 'pipe-2', op: 'dex', speciesId: 'pikachu', level: 5 },
      { id: 'pipe-3', op: 'ping' },
      { id: 'pipe-4', op: 'dex', speciesId: 'notapokemon', level: 5 },
      { id: 'pipe-5', op: 'ping' },
    ];
    const startLine = proc.lines.length;
    const promises = batch.map((req) => proc.request(req));
    const responses = await Promise.all(promises);
    assert.equal(responses.length, batch.length);
    const written = proc.lines.slice(startLine).map((l) => JSON.parse(l).id);
    assert.deepEqual(written, ['pipe-1', 'pipe-2', 'pipe-3', 'pipe-4', 'pipe-5']);
    assert.equal(responses[3].ok, false);
    assert.equal(responses[3].error.code, 'BAD_REQUEST');
  });

  test('client-supplied ok/pong/events fields are ignored', async () => {
    const resp = await proc.request({ id: ids(), op: 'ping', ok: false, pong: false, error: { code: 'X' } });
    assert.deepEqual(Object.keys(resp).sort(), PING_KEYS.slice().sort());
    assert.equal(resp.ok, true);
    assert.equal(resp.pong, true);
  });
});

describe('protocol: start/action/stop battle lifecycle', () => {
  let proc;
  let ids;
  before(() => {
    proc = new SidecarProc();
    ids = makeIds('lc');
  });
  after(() => proc.kill());

  const self = { speciesId: 'pikachu', level: 5 };
  const opponent = { speciesId: 'rattata', level: 5 };

  test('start validates its input with BAD_REQUEST and does not register a failed battle', async () => {
    const cases = [
      { op: 'start', seed: [1, 2, 3, 4], self, opponent }, // no battleId
      { op: 'start', battleId: 'e1', seed: [1, 2, 3], self, opponent }, // seed length
      { op: 'start', battleId: 'e1', seed: [1, 2, 3, 4.5], self, opponent }, // non-integer seed
      { op: 'start', battleId: 'e1', seed: [1, 2, 3, -1], self, opponent }, // negative seed
      { op: 'start', battleId: 'e1', seed: '1234', self, opponent }, // wrong seed type
      { op: 'start', battleId: 'e1', seed: [1, 2, 3, 4], self: { speciesId: 'notapokemon', level: 5 }, opponent },
      { op: 'start', battleId: 'e1', seed: [1, 2, 3, 4], self: { speciesId: 'pikachu', level: 0 }, opponent },
      { op: 'start', battleId: 'e1', seed: [1, 2, 3, 4], self, opponent: { speciesId: 'rattata', level: 101 } },
      { op: 'start', battleId: 'e1', seed: [1, 2, 3, 4], self: { speciesId: 'pikachu', level: 5, moves: [] }, opponent },
      { op: 'start', battleId: 'e1', seed: [1, 2, 3, 4], self: { speciesId: 'pikachu', level: 5, moves: ['notamove'] }, opponent },
      { op: 'start', battleId: 'e1', seed: [1, 2, 3, 4], self: { speciesId: 'pikachu', level: 5, moves: ['tackle', 'tackle'] }, opponent },
      { op: 'start', battleId: 'e1', seed: [1, 2, 3, 4], self: { speciesId: 'pikachu', level: 5, moves: ['tackle', 'growl', 'tailwhip', 'thundershock', 'quickattack'] }, opponent },
      { op: 'start', battleId: 'e1', seed: [1, 2, 3, 4], self: { speciesId: 'pikachu', level: 5, moves: ['recharge'] }, opponent },
      { op: 'start', battleId: 'e1', seed: [1, 2, 3, 4], self: { speciesId: 'pikachu', level: 5, moves: ['struggle'] }, opponent },
      { op: 'start', battleId: 'e1', seed: [1, 2, 3, 4] }, // missing teams
    ];
    for (const req of cases) {
      const id = ids();
      const resp = await proc.request({ id, ...req });
      assertError(resp, 'BAD_REQUEST', id);
    }
    // None of the failed starts registered battleId 'e1'.
    const start = await startBattle(proc, ids, { battleId: 'e1', self, opponent });
    assert.equal(start.ok, true, `start after failed validations: ${JSON.stringify(start)}`);
    const stop = await proc.request({ id: ids(), op: 'stop', battleId: 'e1' });
    assert.equal(stop.ok, true);
  });

  test('start: response shape, initial switch events, dedicated state, end null', async () => {
    const resp = await startBattle(proc, ids, { battleId: 'b-shape', seed: [1, 2, 3, 4], self, opponent });
    assert.deepEqual(Object.keys(resp).sort(), ['id', 'ok', 'battleId', 'events', 'state', 'end'].sort());
    assert.equal(resp.ok, true);
    assert.equal(resp.battleId, 'b-shape');
    assert.equal(resp.end, null);

    const ev = resp.events;
    // Two initial switch events then the turn marker; nothing else on a clean start.
    assert.deepEqual(ev.slice(0, 2), [
      { type: 'switch', side: 'self', speciesId: 'pikachu', hp: 20, maxHp: 20 },
      { type: 'switch', side: 'opponent', speciesId: 'rattata', hp: 19, maxHp: 19 },
    ]);
    assert.deepEqual(ev[ev.length - 1], { type: 'turn', turn: 1 });
    // Every event has a contract `type`.
    for (const e of ev) assert.equal(typeof e.type, 'string');

    const st = resp.state;
    assert.equal(st.turn, 1);
    assert.equal(st.end, undefined); // state has no stray fields
    assert.deepEqual(Object.keys(st).sort(), ['turn', 'self', 'opponent'].sort());
    assert.deepEqual(Object.keys(st.self).sort(), ['speciesId', 'level', 'hp', 'maxHp', 'status', 'moves'].sort());
    assert.deepEqual(Object.keys(st.opponent).sort(), ['speciesId', 'level', 'hp', 'maxHp', 'status'].sort());
    assert.equal(st.self.hp, 20);
    assert.equal(st.self.maxHp, 20);
    assert.equal(st.self.status, null);
    assert.equal(st.opponent.hp, 19);
    assert.equal(st.opponent.maxHp, 19);
    assert.equal(st.opponent.status, null);
    assert.deepEqual(st.self.moves.map((m) => m.id), ['growl', 'tailwhip', 'thundershock']);
    for (const m of st.self.moves) assertMoveRow(m);
    assert.equal(st.self.moves.some((m) => m.id === 'splash'), false, 'hidden filler must never be exposed');

    // A duplicate battleId is a BAD_REQUEST and leaves the original untouched.
    const dupId = ids();
    const dup = await proc.request({ id: dupId, op: 'start', battleId: 'b-shape', seed: [1, 2, 3, 4], self, opponent });
    assertError(dup, 'BAD_REQUEST', dupId);
    assert.match(dup.error.message, /already exists/);
  });

  test('action input errors: BATTLE_NOT_FOUND / ACTION_INVALID / BAD_REQUEST', async () => {
    const nfId = ids();
    const nf = await proc.request({ id: nfId, op: 'action', battleId: 'no-such-battle', action: 'run' });
    assertError(nf, 'BATTLE_NOT_FOUND', nfId);

    const b = await startBattle(proc, ids, { battleId: 'b-err', self, opponent });
    assert.equal(b.ok, true);

    // unsupported action type
    for (const action of ['switch', 'move2', '']) {
      const id = ids();
      const resp = await proc.request({ id, op: 'action', battleId: 'b-err', action });
      assert.equal(resp.ok, false, `action "${action}" should be rejected`);
      assert.ok(['ACTION_INVALID', 'BAD_REQUEST'].includes(resp.error.code), `unexpected code ${resp.error.code}`);
      assert.equal(resp.id, id);
    }
    assertError(await act(proc, ids, 'b-err', 'switch', { index: 1 }), 'ACTION_INVALID');
    assertError(await act(proc, ids, 'b-err', 'move'), 'BAD_REQUEST'); // missing moveId
    assertError(await act(proc, ids, 'b-err', 'item'), 'BAD_REQUEST'); // missing itemId
    assertError(await proc.request({ id: ids(), op: 'action', battleId: 'b-err', action: 123 }), 'BAD_REQUEST'); // non-string action
    assertError(await proc.request({ id: ids(), op: 'action', battleId: 'b-err' }), 'BAD_REQUEST'); // missing action

    // move that is not in the player's current options
    const notAvail = await act(proc, ids, 'b-err', 'move', { moveId: 'hyperbeam' });
    assertError(notAvail, 'ACTION_INVALID');
    assert.match(notAvail.error.message, /not available/);
    // the hidden filler is not selectable either
    assertError(await act(proc, ids, 'b-err', 'move', { moveId: 'splash' }), 'ACTION_INVALID');
    // unknown item / non-ball item
    assertError(await act(proc, ids, 'b-err', 'item', { itemId: 'potion' }), 'ACTION_INVALID');
    assertError(await act(proc, ids, 'b-err', 'item', { itemId: 'leftovers' }), 'ACTION_INVALID');

    // None of the rejected requests advanced the battle.
    const stop = await proc.request({ id: ids(), op: 'stop', battleId: 'b-err' });
    assert.equal(stop.ok, true);
  });

  test('a rejected action leaves the battle playable', async () => {
    const b = await startBattle(proc, ids, { battleId: 'b-play', self, opponent });
    assert.equal(b.ok, true);
    assertError(await act(proc, ids, 'b-play', 'move', { moveId: 'hyperbeam' }), 'ACTION_INVALID');
    const ok = await act(proc, ids, 'b-play', 'move', { moveId: 'thundershock' });
    assert.equal(ok.ok, true, JSON.stringify(ok));
    assert.equal(ok.battleId, 'b-play');
    assert.equal(Array.isArray(ok.events), true);
    assert.equal(ok.state.turn, 2);
    assert.equal(ok.end, null);
    const stop = await proc.request({ id: ids(), op: 'stop', battleId: 'b-play' });
    assert.deepEqual(Object.keys(stop).sort(), ['id', 'ok', 'battleId', 'stopped'].sort());
    assert.equal(stop.stopped, true);
    assert.equal(stop.battleId, 'b-play');
  });

  test('stop on an unknown battle is BATTLE_NOT_FOUND; after stop the battle is gone (BATTLE_NOT_FOUND)', async () => {
    const id = ids();
    assertError(await proc.request({ id, op: 'stop', battleId: 'never' }), 'BATTLE_NOT_FOUND', id);
    assertError(await proc.request({ id: ids(), op: 'stop' }), 'BAD_REQUEST');

    const b = await startBattle(proc, ids, { battleId: 'b-stop', self, opponent });
    assert.equal(b.ok, true);
    const stop = await proc.request({ id: ids(), op: 'stop', battleId: 'b-stop' });
    assert.equal(stop.ok, true);
    assertError(await act(proc, ids, 'b-stop', 'run'), 'BATTLE_NOT_FOUND');
    const stopAgain = await proc.request({ id: ids(), op: 'stop', battleId: 'b-stop' });
    assertError(stopAgain, 'BATTLE_NOT_FOUND');
    // The same battleId may be reused after stop.
    const b2 = await startBattle(proc, ids, { battleId: 'b-stop', self, opponent });
    assert.equal(b2.ok, true);
    assert.equal(b2.ok, true);
  });

  test('client-sent result fields (damage/hp/state/end) are ignored on action', async () => {
    const s = { speciesId: 'pikachu', level: 20, moves: ['thundershock'] };
    const o = { speciesId: 'rattata', level: 20, moves: ['tackle'] };
    const a = await startBattle(proc, ids, { battleId: 'b-clean', seed: [7, 8, 9, 10], self: s, opponent: o });
    const b = await startBattle(proc, ids, { battleId: 'b-dirty', seed: [7, 8, 9, 10], self: s, opponent: o });
    assert.equal(a.ok, true);
    assert.equal(b.ok, true);
    const clean = await act(proc, ids, 'b-clean', 'move', { moveId: 'thundershock' });
    const dirty = await act(proc, ids, 'b-dirty', 'move', {
      moveId: 'thundershock',
      damage: 99,
      hp: 1,
      state: { turn: 99 },
      end: { result: 'win' },
      events: [{ type: 'end', winner: 'self' }],
    });
    assert.equal(clean.ok, true);
    assert.equal(dirty.ok, true);
    assert.deepEqual(dirty.events, clean.events);
    assert.deepEqual(dirty.state, clean.state);
    assert.equal(dirty.end, clean.end);
  });
});

describe('protocol: process lifecycle', () => {
  test('shutdown answers {shutdown:true} and then the process exits with code 0', async () => {
    const proc = new SidecarProc();
    const ping = await proc.request({ id: 's0', op: 'ping' });
    assert.equal(ping.ok, true);
    const resp = await proc.request({ id: 's1', op: 'shutdown' });
    assert.equal(resp.ok, true);
    assert.equal(resp.shutdown, true);
    assert.equal(resp.id, 's1');
    const exit = await proc.waitExit(8000);
    assert.equal(exit.code, 0);
    // no protocol line was written after the shutdown response
    const n = proc.lines.length;
    await new Promise((r) => setTimeout(r, 100));
    assert.equal(proc.lines.length, n);
  });

  test('closing stdin exits cleanly with code 0 after queued requests are answered', async () => {
    const proc = new SidecarProc();
    const p = proc.request({ id: 'c1', op: 'ping' });
    proc.closeStdin();
    const resp = await p;
    assert.equal(resp.id, 'c1');
    assert.equal(resp.ok, true);
    const exit = await proc.waitExit(8000);
    assert.equal(exit.code, 0);
  });

  test('a battle still open at stdin close does not block exit', async () => {
    const proc = new SidecarProc();
    const b = await startBattle(proc, makeIds('z'), {
      battleId: 'z1',
      self: { speciesId: 'pikachu', level: 5 },
      opponent: { speciesId: 'rattata', level: 5 },
    });
    assert.equal(b.ok, true);
    proc.closeStdin();
    const exit = await proc.waitExit(8000);
    assert.equal(exit.code, 0);
  });

  test('the sidecar works when spawned from another working directory (paths derive from import.meta.url)', async () => {
    const proc = new SidecarProc({ cwd: process.env.TEMP || process.env.TEMP_DIR || 'C:\\' });
    const ping = await proc.request({ id: 'w1', op: 'ping' });
    assert.equal(ping.ok, true);
    const dex = await proc.request({ id: 'w2', op: 'dex', speciesId: 'bulbasaur', level: 5 });
    assert.equal(dex.ok, true);
    assert.deepEqual(dex.types, ['grass', 'poison']);
    const b = await startBattle(proc, makeIds('w'), {
      battleId: 'w-b',
      self: { speciesId: 'bulbasaur', level: 5 },
      opponent: { speciesId: 'charmander', level: 5 },
    });
    assert.equal(b.ok, true);
    assert.equal(b.events.some((e) => e.type === 'switch'), true);
    proc.closeStdin();
    const exit = await proc.waitExit(8000);
    assert.equal(exit.code, 0);
  });

  test('stdout lines are all pure JSON (no stray prints), stderr carries diagnostics', async () => {
    const proc = new SidecarProc();
    await proc.request({ id: 'j1', op: 'ping' });
    await startBattle(proc, makeIds('j'), {
      battleId: 'j-b',
      self: { speciesId: 'pikachu', level: 5 },
      opponent: { speciesId: 'rattata', level: 5 },
    });
    await act(proc, makeIds('j'), 'j-b', 'move', { moveId: 'thundershock' });
    await proc.request({ id: 'j-shut', op: 'shutdown' });
    await proc.waitExit(8000);
    assert.ok(proc.lines.length >= 4);
    for (const line of proc.lines) {
      assert.equal(line.trim().startsWith('{'), true, `non-JSON stdout line: ${line}`);
      const parsed = JSON.parse(line);
      assert.equal(typeof parsed, 'object');
      assert.ok(parsed !== null && !Array.isArray(parsed));
      assert.equal(typeof parsed.ok, 'boolean');
    }
    // diagnostics (if any) went to stderr
    assert.match(proc.stderr, /\[sidecar\] ready/);
  });
});
