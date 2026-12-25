// Dex/default-move/maxHp reference checks and mapping-data consistency.
// The reference implementation below is written independently from the sidecar code,
// straight from contract §2.2 and the Showdown Dex data.
import test, { describe, before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import showdownPkg from 'pokemon-showdown';
const { Dex } = showdownPkg;
const Dex7 = Dex.mod('gen7');
import { SidecarProc, makeIds, startBattle, SIDECAR_DIR } from './helpers.js';
import { VECTORS } from './vectors-data.js';

const MAPPING_DIR = path.resolve(SIDECAR_DIR, '..', '..', 'data', 'usum', 'mapping');
const readMapping = (name) => JSON.parse(fs.readFileSync(path.join(MAPPING_DIR, name), 'utf8'));

/** Contract §2.2: highest 7L<n> per move with n <= level; sort level desc, then moveId asc; take 4; none → tackle. */
function refDefaultMoves(speciesId, level) {
  const sp = Dex7.species.get(speciesId);
  const learnset = Dex7.data.Learnsets[sp.id]?.learnset || {};
  const best = new Map();
  for (const [moveId, sources] of Object.entries(learnset)) {
    for (const src of sources) {
      const m = /^7L(\d+)$/.exec(src);
      if (!m) continue;
      const lv = Number(m[1]);
      if (lv <= level && (!best.has(moveId) || lv > best.get(moveId))) best.set(moveId, lv);
    }
  }
  const picked = [...best.entries()]
    .sort((a, b) => b[1] - a[1] || (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0))
    .slice(0, 4)
    .map((e) => e[0]);
  return picked.length ? picked : ['tackle'];
}

/** Contract §2.3 move row, straight from the Showdown Dex. */
function refMoveRow(moveId) {
  const mv = Dex7.moves.get(moveId);
  const maxpp = mv.noPPBoosts ? mv.pp : Math.floor((mv.pp * 8) / 5);
  return {
    id: mv.id,
    name: mv.name,
    type: String(mv.type).toLowerCase(),
    category: String(mv.category).toLowerCase(),
    power: mv.basePower > 0 ? mv.basePower : null,
    accuracy: typeof mv.accuracy === 'number' ? mv.accuracy : null,
    pp: maxpp,
    maxpp,
  };
}

function refMaxHp(speciesId, level) {
  const sp = Dex7.species.get(speciesId);
  if (sp.id === 'shedinja') return 1;
  return Math.floor(((2 * sp.baseStats.hp + 31) * level) / 100) + level + 10;
}

describe('dex: contract §2.2/2.3 semantics vs independent reference', () => {
  let proc;
  let ids;
  before(() => {
    proc = new SidecarProc();
    ids = makeIds('dx');
  });
  after(() => proc.kill());

  test('default moves and move rows match the reference for many species and levels', async () => {
    const species = [
      'pikachu', 'bulbasaur', 'ivysaur', 'venusaur', 'charmander', 'charmeleon', 'charizard',
      'squirtle', 'wartortle', 'blastoise', 'rattata', 'caterpie', 'metapod', 'butterfree',
      'magikarp', 'gyarados', 'dragonite', 'mewtwo', 'gastly', 'shedinja', 'castform', 'paras',
      'dunsparce', 'wingull', 'poliwag', 'machop', 'pidgey', 'groudon', 'kyogre', 'mew',
      'houndour', 'larvitar', 'aron', 'sableye', 'aerodactyl', 'snorlax',
    ];
    const levels = [1, 5, 10, 25, 40, 60, 100];
    for (const sid of species) {
      for (const level of levels) {
        const refMoves = refDefaultMoves(sid, level);
        const resp = await proc.request({ id: ids(), op: 'dex', speciesId: sid, level });
        assert.equal(resp.ok, true, `${sid} L${level}: ${JSON.stringify(resp)}`);
        assert.deepEqual(resp.moves.map((m) => m.id), refMoves, `default moves ${sid} L${level}`);
        assert.deepEqual(resp.moves, refMoves.map(refMoveRow), `move rows ${sid} L${level}`);
        const sp = Dex7.species.get(sid);
        assert.deepEqual(resp.types, sp.types.map((t) => t.toLowerCase()), `types ${sid}`);
        assert.equal(resp.maxHp, refMaxHp(sid, level), `maxHp ${sid} L${level}`);
      }
    }
  });

  test('known default-move vectors (documented examples)', async () => {
    const p5 = await proc.request({ id: ids(), op: 'dex', speciesId: 'pikachu', level: 5 });
    assert.deepEqual(p5.moves.map((m) => m.id), ['growl', 'tailwhip', 'thundershock']);
    const p40 = await proc.request({ id: ids(), op: 'dex', speciesId: 'pikachu', level: 40 });
    assert.deepEqual(p40.moves.map((m) => m.id), ['slam', 'discharge', 'nuzzle', 'spark']);
    const g1 = await proc.request({ id: ids(), op: 'dex', speciesId: 'gastly', level: 20 });
    assert.deepEqual(g1.moves.map((m) => m.id), ['confuseray', 'nightshade', 'curse', 'meanlook']);
  });

  test('dex and the live engine agree on maxHp (battle start state)', async () => {
    const cases = [
      ['pikachu', 5],
      ['bulbasaur', 15],
      ['magikarp', 30],
      ['shedinja', 20],
      ['groudon', 50],
    ];
    for (const [speciesId, level] of cases) {
      const dex = await proc.request({ id: ids(), op: 'dex', speciesId, level });
      const b = await startBattle(proc, ids, {
        battleId: `hp-${speciesId}`,
        seed: [1, 2, 3, 4],
        self: { speciesId, level },
        opponent: { speciesId: 'rattata', level: 5 },
      });
      assert.equal(b.ok, true, `${speciesId}: ${JSON.stringify(b)}`);
      assert.equal(b.state.self.maxHp, dex.maxHp, `${speciesId} L${level} engine vs dex`);
      assert.equal(b.state.self.maxHp, refMaxHp(speciesId, level));
      // initial switch event carries the same hp/maxHp
      const sw = b.events.find((e) => e.type === 'switch' && e.side === 'self');
      assert.equal(sw.maxHp, dex.maxHp);
      assert.equal(sw.hp, dex.maxHp);
      await proc.request({ id: ids(), op: 'stop', battleId: `hp-${speciesId}` });
    }
  });
});

describe('mapping data: consistency with Showdown dex and coverage', () => {
  const speciesJson = readMapping('species.json');
  const movesJson = readMapping('moves.json');
  const abilitiesJson = readMapping('abilities.json');
  const itemsJson = readMapping('items.json');

  test('all four files are schema 1 with non-empty arrays', () => {
    assert.equal(speciesJson.schema, 1);
    assert.equal(movesJson.schema, 1);
    assert.equal(abilitiesJson.schema, 1);
    assert.equal(itemsJson.schema, 1);
    assert.ok(Array.isArray(speciesJson.species) && speciesJson.species.length >= 30);
    assert.ok(Array.isArray(movesJson.moves) && movesJson.moves.length > 0);
    assert.ok(Array.isArray(abilitiesJson.abilities) && abilitiesJson.abilities.length > 0);
    assert.ok(Array.isArray(itemsJson.items) && itemsJson.items.length === 4);
  });

  test('species entries match the Showdown gen7 dex (types/baseStats) and carry USUM fields', () => {
    const REQUIRED = ['speciesId', 'nationalDex', 'alolaDex', 'nameZh', 'types', 'catchRate', 'baseStats'];
    const seen = new Set();
    const alola = new Set();
    for (const e of speciesJson.species) {
      for (const k of REQUIRED) assert.ok(k in e, `${e.speciesId || '?'} missing field ${k}`);
      assert.equal(seen.has(e.speciesId), false, `duplicate species ${e.speciesId}`);
      seen.add(e.speciesId);
      const sp = Dex7.species.get(e.speciesId);
      assert.equal(sp.exists, true, `unknown Showdown species ${e.speciesId}`);
      assert.equal(sp.id, e.speciesId);
      assert.equal(sp.num, e.nationalDex, `nationalDex ${e.speciesId}`);
      assert.deepEqual(e.types, sp.types.map((t) => t.toLowerCase()), `types ${e.speciesId}`);
      for (const stat of ['hp', 'atk', 'def', 'spa', 'spd', 'spe']) {
        assert.equal(e.baseStats[stat], sp.baseStats[stat], `baseStats.${stat} ${e.speciesId}`);
      }
      assert.equal(Object.keys(e.baseStats).length, 6);
      assert.equal(typeof e.nameZh, 'string');
      assert.ok(e.nameZh.length > 0);
      assert.ok(Number.isInteger(e.catchRate) && e.catchRate >= 1 && e.catchRate <= 255, `catchRate ${e.speciesId}`);
      assert.ok(e.alolaDex === null || (Number.isInteger(e.alolaDex) && e.alolaDex >= 0), `alolaDex ${e.speciesId}`);
      if (e.alolaDex != null) alola.add(e.alolaDex);
    }
    // USUM Alola dex (PokeAPI `updated-alola`): the opening entries 1..14 are the three
    // starter lines + Pikipek/Yungoos lines, and the validation set keeps >= 30 Alola-dex species.
    for (let n = 1; n <= 14; n++) assert.ok(alola.has(n), `alolaDex #${n} missing from species.json`);
    assert.ok(alola.size >= 30, `only ${alola.size} species carry an Alola dex number`);
    // Complete Alola starter lines.
    for (const id of [
      'rowlet', 'dartrix', 'decidueye', 'litten', 'torracat', 'incineroar', 'popplio', 'brionne', 'primarina',
    ]) {
      assert.ok(seen.has(id), `starter line member missing: ${id}`);
    }
    // classic bird/bug/rat lines, Pikachu line, Magikarp line, Gastly line and Alolan forms
    for (const id of [
      'caterpie', 'metapod', 'butterfree', 'weedle', 'pidgey', 'pidgeotto', 'pidgeot',
      'rattata', 'raticate', 'pichu', 'pikachu', 'raichu', 'magikarp', 'gyarados', 'gastly', 'vulpix', 'zubat',
      'rattataalola', 'raticatealola', 'vulpixalola', 'diglettalola', 'meowthalola',
    ]) {
      assert.ok(seen.has(id), `classic/Alolan line member missing: ${id}`);
    }
  });

  test('moves.json covers every default move (all levels 1..100) of every mapped species plus all test-vector moves', () => {
    const byId = new Map(movesJson.moves.map((m) => [m.moveId, m]));
    const needed = new Set();
    for (const e of speciesJson.species) {
      for (let lv = 1; lv <= 100; lv++) for (const id of refDefaultMoves(e.speciesId, lv)) needed.add(id);
    }
    for (const v of VECTORS) {
      for (const side of ['self', 'opponent']) for (const m of v[side].moves || []) needed.add(m);
    }
    for (const id of ['tackle', 'splash']) needed.add(id);
    const missing = [...needed].filter((id) => !byId.has(id));
    assert.deepEqual(missing, [], `default/vector moves missing from moves.json: ${missing.join(', ')}`);
  });

  test('moves.json rows agree with the Showdown dex (type/category/power/accuracy/pp) and have Chinese names', () => {
    for (const m of movesJson.moves) {
      const mv = Dex7.moves.get(m.moveId);
      assert.equal(mv.exists, true, `unknown Showdown move ${m.moveId}`);
      assert.equal(mv.id, m.moveId);
      assert.equal(m.type, String(mv.type).toLowerCase(), `type ${m.moveId}`);
      assert.equal(m.category, String(mv.category).toLowerCase(), `category ${m.moveId}`);
      assert.equal(m.power, mv.basePower > 0 ? mv.basePower : null, `power ${m.moveId}`);
      assert.equal(m.accuracy, typeof mv.accuracy === 'number' ? mv.accuracy : null, `accuracy ${m.moveId}`);
      assert.equal(m.pp, mv.pp, `pp (base) ${m.moveId}`);
      assert.equal(typeof m.nameZh, 'string');
      assert.ok(m.nameZh.length > 0, `nameZh ${m.moveId}`);
    }
  });

  test('abilities.json covers every mapped species ability (regular + hidden) and agrees with Showdown', () => {
    const byId = new Map(abilitiesJson.abilities.map((a) => [a.abilityId, a]));
    const needed = new Set();
    for (const e of speciesJson.species) {
      const sp = Dex7.species.get(e.speciesId);
      for (const k of ['0', '1', 'H']) if (sp.abilities[k]) needed.add(sp.abilities[k]);
    }
    for (const a of abilitiesJson.abilities) {
      assert.ok(a.abilityId && typeof a.abilityId === 'string');
      assert.equal(typeof a.nameZh, 'string');
      assert.ok(a.nameZh.length > 0, `nameZh ${a.abilityId}`);
      const ab = Dex7.abilities.get(a.abilityId);
      assert.equal(ab.exists, true, `unknown Showdown ability ${a.abilityId}`);
    }
    const missing = [...needed].map((n) => Dex7.abilities.get(n).id).filter((id) => !byId.has(id));
    assert.deepEqual(missing, [], `abilities missing from abilities.json: ${missing.join(', ')}`);
  });

  test('items.json is the four Gen 7 balls with contract catch multipliers', () => {
    assert.deepEqual(
      itemsJson.items.map((i) => [i.itemId, i.kind, i.catchMultiplier]),
      [
        ['pokeball', 'ball', 1],
        ['greatball', 'ball', 1.5],
        ['ultraball', 'ball', 2],
        ['masterball', 'ball', null],
      ],
    );
    for (const i of itemsJson.items) {
      assert.equal(typeof i.nameZh, 'string');
      assert.ok(i.nameZh.length > 0);
    }
  });
});
