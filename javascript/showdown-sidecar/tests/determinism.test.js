// Determinism: same seed + same teams + same action sequence => byte-identical output.
// Spawns two fresh real sidecar processes, feeds them the exact same request script, and
// compares stdout byte for byte. Every stdout line must be a pure JSON object.
import test, { describe } from 'node:test';
import assert from 'node:assert/strict';
import { SidecarProc } from './helpers.js';

function script() {
  return [
    { id: 'd1', op: 'ping' },
    { id: 'd2', op: 'dex', speciesId: 'pikachu', level: 25 },
    {
      id: 'd3', op: 'start', battleId: 'det-win', seed: [11, 22, 33, 44],
      self: { speciesId: 'pikachu', level: 40, moves: ['discharge', 'thundershock', 'quickattack', 'tailwhip'] },
      opponent: { speciesId: 'magikarp', level: 5 },
    },
    { id: 'd4', op: 'action', battleId: 'det-win', action: 'move', moveId: 'discharge' },
    {
      id: 'd5', op: 'start', battleId: 'det-cap', seed: [101, 102, 103, 104],
      self: { speciesId: 'pikachu', level: 30, moves: ['nuzzle', 'spark', 'doubleteam', 'feint'] },
      opponent: { speciesId: 'magikarp', level: 5 },
    },
    { id: 'd6', op: 'action', battleId: 'det-cap', action: 'item', itemId: 'pokeball' },
    { id: 'd7', op: 'action', battleId: 'det-cap', action: 'item', itemId: 'pokeball' },
    { id: 'd8', op: 'action', battleId: 'det-cap', action: 'item', itemId: 'pokeball' },
    {
      id: 'd9', op: 'start', battleId: 'det-run', seed: [4, 4, 4, 4],
      self: { speciesId: 'pikachu', level: 5 }, opponent: { speciesId: 'rattata', level: 5 },
    },
    { id: 'd10', op: 'action', battleId: 'det-run', action: 'run' },
    { id: 'd11', op: 'action', battleId: 'det-run', action: 'move', moveId: 'thundershock' },
    { id: 'd12', op: 'action', battleId: 'det-win', action: 'item', itemId: 'pokeball' },
    {
      id: 'd13', op: 'start', battleId: 'det-move', seed: [7, 8, 9, 10],
      self: { speciesId: 'rattata', level: 20, moves: ['tackle', 'tailwhip'] },
      opponent: { speciesId: 'pikachu', level: 20, moves: ['thundershock'] },
    },
    { id: 'd14', op: 'action', battleId: 'det-move', action: 'move', moveId: 'tackle' },
    { id: 'd15', op: 'action', battleId: 'det-move', action: 'move', moveId: 'tailwhip' },
    { id: 'd16', op: 'stop', battleId: 'det-move' },
    { id: 'd17', op: 'shutdown' },
  ];
}

async function runScriptOnce() {
  const proc = new SidecarProc();
  for (const req of script()) {
    const resp = await proc.request(req);
    assert.equal(resp.id, req.id, 'response id must echo the request id');
  }
  proc.closeStdin();
  const exit = await proc.waitExit();
  return { proc, exit };
}

describe('determinism', () => {
  test('two fresh processes produce byte-identical stdout for the same request script', async () => {
    const a = await runScriptOnce();
    const b = await runScriptOnce();
    try {
      assert.equal(a.exit.code, 0);
      assert.equal(b.exit.code, 0);
      assert.equal(a.proc.lines.length, script().length, 'one stdout line per request');
      assert.equal(b.proc.lines.length, script().length, 'one stdout line per request');
      assert.equal(a.proc.stdout, b.proc.stdout, 'stdout must be byte-identical across runs');
    } finally {
      a.proc.kill();
      b.proc.kill();
    }
  });

  test('stdout lines are pure JSON (no Showdown debug or console noise)', async () => {
    const { proc } = await runScriptOnce();
    try {
      assert.ok(proc.stdout.length > 0);
      assert.ok(proc.stdout.endsWith('\n'), 'every response is newline-terminated');
      for (const [i, line] of proc.lines.entries()) {
        assert.notEqual(line.trim(), '', `line ${i + 1} is empty`);
        let obj;
        assert.doesNotThrow(() => {
          obj = JSON.parse(line);
        }, `line ${i + 1} is not JSON: ${line.slice(0, 200)}`);
        assert.equal(typeof obj, 'object');
        assert.equal(typeof obj.ok, 'boolean', `line ${i + 1} lacks ok`);
        assert.ok(obj.id != null, `line ${i + 1} lacks id`);
      }
      assert.equal(proc._buf, '', 'no partial trailing line');
    } finally {
      proc.kill();
    }
  });

  test('no duplicate consecutive events in the deterministic trace (split de-dup)', async () => {
    const { proc } = await runScriptOnce();
    try {
      for (const resp of proc.responses) {
        if (!resp || !Array.isArray(resp.events)) continue;
        for (let i = 1; i < resp.events.length; i++) {
          assert.notEqual(
            JSON.stringify(resp.events[i]),
            JSON.stringify(resp.events[i - 1]),
            `duplicate consecutive event in response ${resp.id}`,
          );
        }
      }
    } finally {
      proc.kill();
    }
  });
});
