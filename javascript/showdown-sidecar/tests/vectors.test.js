// Rule test vectors (contract §8): fixed seed + teams + action sequence.
// Runs every vector in tests/vectors-data.js through a REAL sidecar process and asserts the
// expected key events / outcome. docs/usum/battle/test-vectors.md lists the full traces.
import test, { describe, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { SidecarProc, makeIds, startBattle, act } from './helpers.js';
import { VECTORS, REQUIRED_CATEGORIES, hasEvent } from './vectors-data.js';

const EVENT_TYPES = new Set([
  'turn', 'switch', 'move', 'damage', 'heal', 'effectiveness', 'status', 'curestatus', 'boost',
  'faint', 'weather', 'crit', 'miss', 'fail', 'cant', 'ability', 'ball', 'capture', 'run', 'end',
]);

describe('rule vectors: fixed seed + teams + action sequence', () => {
  let proc;
  let ids;
  before(() => {
    proc = new SidecarProc();
    ids = makeIds('v');
  });
  after(() => proc.kill());

  test('every required category has at least 3 vectors', () => {
    for (const cat of REQUIRED_CATEGORIES) {
      const n = VECTORS.filter((v) => v.category === cat).length;
      assert.ok(n >= 3, `category ${cat} has ${n} vectors (need >= 3)`);
    }
  });

  for (const v of VECTORS) {
    test(`${v.id} [${v.category}]: ${v.note}`, async () => {
      const battleId = `vec-${v.id}`;
      const start = await startBattle(proc, ids, {
        battleId,
        seed: v.seed,
        self: v.self,
        opponent: v.opponent,
      });
      assert.equal(start.ok, true, `start ${v.id}: ${JSON.stringify(start)}`);
      assert.equal(start.battleId, battleId);

      let events = start.events.slice();
      let last = start;
      assert.ok(events.length >= 3, `${v.id}: start events (switch/switch/turn)`);
      assert.ok(events[0].type === 'switch' && events[0].side === 'self', `${v.id}: first event is self switch`);
      assert.ok(
        events.some((e) => e.type === 'switch' && e.side === 'opponent'),
        `${v.id}: start has opponent switch`,
      );

      for (const a of v.actions) {
        const resp = await act(proc, ids, battleId, a.action, a.action === 'move' ? { moveId: a.moveId } : { itemId: a.itemId });
        assert.equal(resp.ok, true, `${v.id}: action ${JSON.stringify(a)} -> ${JSON.stringify(resp)}`);
        assert.equal(resp.battleId, battleId);
        for (const e of resp.events) {
          assert.ok(EVENT_TYPES.has(e.type), `${v.id}: unknown event type ${e.type}`);
        }
        events = events.concat(resp.events);
        last = resp;
        // No consecutive duplicate events (contract §3 dedupe) anywhere in the trace.
        for (let i = 1; i < events.length; i++) {
          assert.notEqual(JSON.stringify(events[i]), JSON.stringify(events[i - 1]), `${v.id}: duplicate consecutive event at ${i}`);
        }
      }

      // Primary expectation.
      assert.ok(hasEvent(events, v.expect), `${v.id}: missing expected ${JSON.stringify(v.expect)} in ${JSON.stringify(events)}`);
      // Secondary expectations.
      for (const spec of v.also || []) {
        assert.ok(hasEvent(events, spec), `${v.id}: missing secondary ${JSON.stringify(spec)} in ${JSON.stringify(events)}`);
      }

      // Outcome.
      if (v.expectEnd == null) {
        assert.equal(start.end, null, `${v.id}: start.end must be null`);
        assert.equal(last.end, null, `${v.id}: battle must still be open, end=${JSON.stringify(last.end)}`);
        const turns = events.filter((e) => e.type === 'turn').map((e) => e.turn);
        assert.deepEqual(turns, turns.map((_, i) => i + 1), `${v.id}: turn markers 1..n, got ${turns}`);
        assert.equal(last.state.turn, turns.length, `${v.id}: state.turn ${last.state.turn} vs turn markers ${turns.length}`);
        for (const e of events) {
          if (e.type === 'end') assert.fail(`${v.id}: end event while battle is open`);
        }
      } else {
        assert.equal(last.end && last.end.result, v.expectEnd, `${v.id}: end.result`);
        assert.ok(last.end.state, `${v.id}: end.state missing`);
        assert.equal(events[events.length - 1].type, 'end', `${v.id}: last event must be end`);
        assert.equal(last.end.state.turn, last.state.turn);
      }

      const stopped = await proc.request({ id: ids(), op: 'stop', battleId });
      assert.equal(stopped.ok, true, `${v.id}: stop`);
    });
  }
});
