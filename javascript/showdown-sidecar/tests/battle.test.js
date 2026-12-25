// Full-battle tests through a real sidecar process: win, lose, capture (success + failures), run,
// and "action after the battle ended" (BATTLE_ALREADY_ENDED).
import test, { describe, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { SidecarProc, makeIds, startBattle, act, ofType } from './helpers.js';

const PIKACHU_L20 = {
  speciesId: 'pikachu',
  level: 20,
  moves: ['thundershock', 'quickattack', 'tailwhip', 'growl'],
};

describe('full battles: win / lose / capture / run', () => {
  let proc;
  let ids;
  before(() => {
    proc = new SidecarProc();
    ids = makeIds('b');
  });
  after(() => proc.kill());

  test('win: move advances turns until the wild pokemon faints', async () => {
    const battleId = 'win-1';
    const start = await startBattle(proc, ids, {
      battleId,
      seed: [11, 22, 33, 44],
      self: { speciesId: 'pikachu', level: 40, moves: ['discharge', 'thundershock', 'quickattack', 'tailwhip'] },
      opponent: { speciesId: 'magikarp', level: 5 },
    });
    assert.equal(start.ok, true);
    assert.equal(start.end, null);
    assert.equal(start.state.turn, 1);
    const discharge = start.state.self.moves.find((m) => m.id === 'discharge');
    assert.ok(discharge, 'discharge is offered');
    const ppBefore = discharge.pp;

    const resp = await act(proc, ids, battleId, 'move', { moveId: 'discharge' });
    assert.equal(resp.ok, true);
    assert.ok(resp.end, 'battle ends after the faint');
    assert.equal(resp.end.result, 'win');
    assert.deepEqual(resp.events[resp.events.length - 1], { type: 'end', winner: 'self' });
    assert.equal(resp.state.opponent.hp, 0);
    assert.equal(resp.state.self.hp, resp.state.self.maxHp, 'wild magikarp never acts');
    assert.equal(resp.state.turn, 1);
    assert.equal(resp.end.state.opponent.hp, 0);
    assert.equal(resp.end.state.turns, 1);
    assert.equal(resp.events[resp.events.length - 1].type, 'end');
    assert.equal(ofType(resp.events, 'faint').length, 1);
    assert.equal(ofType(resp.events, 'faint')[0].target, 'opponent');
    const use = ofType(resp.events, 'move')[0];
    assert.equal(use.side, 'self');
    assert.equal(use.moveId, 'discharge');
    const after = resp.state.self.moves.find((m) => m.id === 'discharge');
    assert.equal(after.pp, ppBefore - 1, 'discharge PP drops by exactly 1');

    const again = await act(proc, ids, battleId, 'move', { moveId: 'discharge' });
    assert.equal(again.ok, false);
    assert.equal(again.error.code, 'BATTLE_ALREADY_ENDED');
  });

  test('lose: the wild pokemon wins by repeated attacks (player hp reaches 0)', async () => {
    const battleId = 'lose-1';
    const start = await startBattle(proc, ids, {
      battleId,
      seed: [31, 32, 33, 34],
      self: { speciesId: 'magikarp', level: 2, moves: ['extremespeed'] },
      opponent: { speciesId: 'rayquaza', level: 70, moves: ['extremespeed'] },
    });
    assert.equal(start.ok, true);
    assert.equal(start.state.opponent.speciesId, 'rayquaza');

    const resp = await act(proc, ids, battleId, 'move', { moveId: 'extremespeed' });
    assert.equal(resp.ok, true);
    assert.ok(resp.end, 'battle ends after the player faints');
    assert.equal(resp.end.result, 'lose');
    assert.deepEqual(resp.events[resp.events.length - 1], { type: 'end', winner: 'opponent' });
    assert.equal(resp.state.self.hp, 0);
    assert.equal(resp.events[resp.events.length - 1].type, 'end');
    assert.equal(ofType(resp.events, 'faint')[0].target, 'self');

    const again = await act(proc, ids, battleId, 'move', { moveId: 'extremespeed' });
    assert.equal(again.ok, false);
    assert.equal(again.error.code, 'BATTLE_ALREADY_ENDED');
  });

  test('capture success: master ball always catches with shakes 3 and reports the caught pokemon', async () => {
    const battleId = 'cap-master';
    const start = await startBattle(proc, ids, {
      battleId,
      seed: [5, 6, 7, 8],
      self: PIKACHU_L20,
      opponent: { speciesId: 'rattata', level: 5 },
    });
    assert.equal(start.ok, true);
    assert.equal(start.state.opponent.hp, 19);

    const resp = await act(proc, ids, battleId, 'item', { itemId: 'masterball' });
    assert.equal(resp.ok, true);
    assert.ok(resp.end);
    assert.equal(resp.end.result, 'capture');
    assert.equal(resp.state.turn, 1);
    const ball = ofType(resp.events, 'ball');
    assert.equal(ball.length, 1);
    assert.equal(ball[0].itemId, 'masterball');
    assert.equal(ball[0].shakes, 3);
    assert.equal(ball[0].caught, true);
    const capture = ofType(resp.events, 'capture');
    assert.equal(capture.length, 1);
    assert.equal(capture[0].speciesId, 'rattata');
    assert.equal(capture[0].level, 5);
    assert.deepEqual(resp.end.state.caught, { speciesId: 'rattata', level: 5, hp: 19, maxHp: 19 });
    assert.equal(resp.state.caught.speciesId, 'rattata');
    assert.equal(resp.events[resp.events.length - 1].type, 'capture');
    const aiMove = ofType(resp.events, 'move').filter((e) => e.side === 'opponent');
    assert.equal(aiMove.length, 0, 'a successful capture gives the wild pokemon no move');

    const again = await act(proc, ids, battleId, 'move', { moveId: 'thundershock' });
    assert.equal(again.ok, false);
    assert.equal(again.error.code, 'BATTLE_ALREADY_ENDED');
  });

  test('capture failures then success: ball events report shakes/caught, the wild pokemon still acts', async () => {
    const battleId = 'cap-balls';
    const start = await startBattle(proc, ids, {
      battleId,
      seed: [101, 102, 103, 104],
      self: {
        speciesId: 'pikachu',
        level: 30,
        moves: ['nuzzle', 'spark', 'doubleteam', 'feint'],
      },
      opponent: { speciesId: 'magikarp', level: 5 },
    });
    assert.equal(start.ok, true);
    assert.equal(start.state.opponent.speciesId, 'magikarp');

    const ppAtStart = JSON.stringify(start.state.self.moves);

    const r1 = await act(proc, ids, battleId, 'item', { itemId: 'pokeball' });
    assert.equal(r1.ok, true);
    assert.equal(r1.end, null, 'first ball fails: battle continues');
    assert.equal(r1.state.turn, 2);
    assert.equal(r1.state.opponent.speciesId, 'magikarp');
    const b1 = ofType(r1.events, 'ball');
    assert.equal(b1.length, 1);
    assert.equal(b1[0].itemId, 'pokeball');
    assert.equal(b1[0].shakes, 0);
    assert.equal(b1[0].caught, false);
    assert.equal(ofType(r1.events, 'capture').length, 0);
    // Turn advanced: the wild pokemon's own move is shown, the hidden filler move is filtered out.
    const moves1 = ofType(r1.events, 'move');
    assert.equal(moves1.filter((e) => e.side === 'self').length, 0, 'no hidden filler move leaks');
    assert.equal(moves1.filter((e) => e.side === 'opponent').length, 1);
    assert.equal(moves1[0].moveId, 'splash');
    assert.equal(ofType(r1.events, 'turn')[0].turn, 2);
    // Filler does not consume the player's real PP.
    assert.equal(JSON.stringify(r1.state.self.moves), ppAtStart);

    const r2 = await act(proc, ids, battleId, 'item', { itemId: 'pokeball' });
    assert.equal(r2.ok, true);
    assert.equal(r2.end, null, 'second ball fails: battle continues');
    assert.equal(r2.state.turn, 3);
    const b2 = ofType(r2.events, 'ball');
    assert.equal(b2.length, 1);
    assert.equal(b2[0].itemId, 'pokeball');
    assert.equal(b2[0].shakes, 2);
    assert.equal(b2[0].caught, false);
    assert.equal(ofType(r2.events, 'capture').length, 0);

    const r3 = await act(proc, ids, battleId, 'item', { itemId: 'pokeball' });
    assert.equal(r3.ok, true);
    assert.ok(r3.end, 'third ball succeeds');
    assert.equal(r3.end.result, 'capture');
    assert.equal(r3.state.turn, 3);
    const b3 = ofType(r3.events, 'ball');
    assert.equal(b3.length, 1);
    assert.equal(b3[0].itemId, 'pokeball');
    assert.equal(b3[0].shakes, 3);
    assert.equal(b3[0].caught, true);
    const c3 = ofType(r3.events, 'capture');
    assert.equal(c3.length, 1);
    assert.equal(c3[0].speciesId, 'magikarp');
    assert.equal(c3[0].level, 5);
    assert.equal(r3.end.state.caught.speciesId, 'magikarp');
    assert.equal(r3.end.state.caught.level, 5);
    assert.equal(r3.end.state.caught.hp, 18);
    assert.equal(r3.end.state.caught.maxHp, 18);
    assert.equal(r3.end.state.turn, 3);
    assert.equal(r3.end.state.turns, 3);
    assert.equal(r3.events[r3.events.length - 1].type, 'capture');
    // A capture turn does not show the filler move either.
    assert.equal(ofType(r3.events, 'move').filter((e) => e.side === 'self').length, 0);
    assert.equal(JSON.stringify(r3.state.self.moves), ppAtStart);

    const again = await act(proc, ids, battleId, 'item', { itemId: 'pokeball' });
    assert.equal(again.ok, false);
    assert.equal(again.error.code, 'BATTLE_ALREADY_ENDED');
  });

  test('run: ends immediately with no ball randomness and no opponent action', async () => {
    const battleId = 'run-1';
    const start = await startBattle(proc, ids, {
      battleId,
      seed: [4, 4, 4, 4],
      self: { speciesId: 'pikachu', level: 5 },
      opponent: { speciesId: 'rattata', level: 5 },
    });
    assert.equal(start.ok, true);
    const resp = await act(proc, ids, battleId, 'run');
    assert.equal(resp.ok, true);
    assert.ok(resp.end);
    assert.equal(resp.end.result, 'run');
    assert.deepEqual(resp.events[0], { type: 'run', ok: true });
    assert.equal(resp.events.length, 1, 'run emits exactly one event');
    assert.equal(resp.state.turn, 1);
    assert.equal(resp.end.state.caught, null);
    assert.equal(ofType(resp.events, 'move').length, 0);

    const again = await act(proc, ids, battleId, 'run');
    assert.equal(again.ok, false);
    assert.equal(again.error.code, 'BATTLE_ALREADY_ENDED');
  });
});
