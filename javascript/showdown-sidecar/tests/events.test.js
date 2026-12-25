// Event-normalization coverage: full deterministic traces for the normalized event kinds
// (boost, heal, fail, curestatus, ability, effectiveness 0.5/0, weather expiry) plus field-shape
// checks against the contract table (docs/usum/battle/g3-contract.md §3).
import test, { describe, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { SidecarProc, makeIds } from './helpers.js';
import { EVENT_VECTORS as VECTORS, fmtEvent as fmt } from './events-data.js';

const REQUIRED_FIELDS = {
  turn: ['turn'],
  switch: ['side', 'speciesId', 'hp', 'maxHp'],
  move: ['side', 'moveId', 'moveName'],
  damage: ['target', 'amount', 'hp', 'maxHp'],
  heal: ['target', 'amount', 'hp', 'maxHp'],
  effectiveness: ['target', 'value'],
  status: ['target', 'status'],
  curestatus: ['target'],
  boost: ['target', 'stat', 'amount'],
  faint: ['target'],
  weather: ['weather'],
  crit: ['target'],
  miss: ['target'],
  fail: ['target'],
  cant: ['target', 'reason'],
  ability: ['target', 'abilityId'],
  ball: ['itemId', 'shakes', 'caught'],
  capture: ['speciesId', 'level'],
  run: ['ok'],
  end: ['winner'],
};

describe('event normalization traces + field shapes', () => {
  let proc;
  let ids;
  before(() => {
    proc = new SidecarProc();
    ids = makeIds('ev');
  });
  after(() => proc.kill());

  for (const v of VECTORS) {
    test(`${v.id}: full normalized trace`, async () => {
      const st = await proc.request({ id: ids(), op: 'start', battleId: v.id, seed: v.seed, self: v.self, opponent: v.opponent });
      assert.equal(st.ok, true, JSON.stringify(st.error));
      const events = [...st.events];
      let end = st.end;
      for (const a of v.actions) {
        const r = await proc.request({ id: ids(), op: 'action', battleId: v.id, ...a });
        assert.equal(r.ok, true, JSON.stringify(r.error));
        events.push(...r.events);
        end = r.end;
      }
      assert.equal(end, null, 'trace stays open');
      assert.deepEqual(events.map(fmt), v.trace);
      // Field shape checks over every event.
      for (const e of events) {
        assert.ok(REQUIRED_FIELDS[e.type], `no contract row for ${e.type}`);
        for (const f of REQUIRED_FIELDS[e.type]) {
          assert.ok(f in e, `${v.id}: ${e.type} event missing field ${f}: ${JSON.stringify(e)}`);
        }
        if (e.type === 'effectiveness') assert.ok([2, 0.5, 0].includes(e.value), `effectiveness value ${e.value}`);
        if (e.side !== undefined) assert.ok(['self', 'opponent'].includes(e.side), `bad side ${e.side}`);
        if (e.target !== undefined) assert.ok(['self', 'opponent'].includes(e.target), `bad target ${e.target}`);
        if (e.type === 'move') assert.equal(e.moveId, e.moveName.toLowerCase().replace(/[^a-z0-9]/g, ''), 'moveId = toID(moveName)');
        if (e.type === 'damage' || e.type === 'heal') {
          assert.ok(Number.isInteger(e.amount) && e.amount >= 0, `amount ${e.amount}`);
          assert.ok(Number.isInteger(e.hp) && Number.isInteger(e.maxHp));
        }
        if (e.type === 'boost') assert.ok(Number.isInteger(e.amount) && e.amount !== 0);
      }
      await proc.request({ id: ids(), op: 'stop', battleId: v.id });
    });
  }
});
