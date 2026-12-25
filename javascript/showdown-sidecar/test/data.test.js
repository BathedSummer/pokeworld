'use strict';

// Data-mapping tests: data/usum/battle/{species,moves}.json must agree with the Gen7 Showdown Dex
// (same IDs, English names, types, base stats) and carry a Chinese name. Also checks that the
// mapping covers every species and move used by test-vectors.json.

const { test } = require('node:test');
const assert = require('node:assert/strict');
const { Dex, toID } = require('pokemon-showdown');
const SPECIES = require('../../../data/usum/battle/species.json');
const MOVES = require('../../../data/usum/battle/moves.json');
const VECTORS = require('../../../data/usum/battle/test-vectors.json');

const GEN7 = Dex.mod('gen7');
const CJK = /[\u4e00-\u9fff]/;

test('species.json: >= 30 Gen7 species with English/Chinese names and Dex-consistent data', () => {
  assert.ok(SPECIES.species.length >= 30, 'need at least 30 species');
  assert.equal(SPECIES.count, SPECIES.species.length);
  const seen = new Set();
  for (const sp of SPECIES.species) {
    assert.match(sp.id, /^[a-z0-9-]+$/, `id ${sp.id}`);
    assert.ok(!seen.has(sp.id), `duplicate id ${sp.id}`);
    seen.add(sp.id);

    const dex = GEN7.species.get(sp.id);
    assert.ok(dex && dex.exists, `unknown Gen7 species ${sp.id}`);
    assert.equal(sp.num, dex.num, `${sp.id} num`);
    assert.equal(sp.name, dex.name, `${sp.id} English name`);
    assert.equal(typeof sp.nameZh, 'string');
    assert.ok(sp.nameZh.trim().length >= 2 && CJK.test(sp.nameZh), `${sp.id} needs a Chinese name, got '${sp.nameZh}'`);
    assert.ok(!/[A-Za-z]/.test(sp.nameZh), `${sp.id} Chinese name should not contain Latin letters: '${sp.nameZh}'`);
    assert.deepEqual(sp.types, dex.types, `${sp.id} types`);
    assert.deepEqual(sp.baseStats, dex.baseStats, `${sp.id} base stats`);
    assert.ok(!dex.isNonstandard, `${sp.id} must be a standard Gen7 species, got ${dex.isNonstandard}`);

    assert.ok(Array.isArray(sp.abilities) && sp.abilities.length >= 1);
    const dexAbilities = new Set(Object.values(dex.abilities || {}).map((name) => toID(name)));
    assert.ok(dexAbilities.has(toID(sp.abilities[0])), `${sp.id}: first ability should be the Dex default`);
    for (const ab of sp.abilities) assert.ok(dexAbilities.has(toID(ab)), `${sp.id}: ability ${ab} not on species`);
    assert.equal(new Set(sp.abilities.map(toID)).size, sp.abilities.length, `${sp.id}: duplicate abilities`);
  }
});

test('moves.json: Gen7 moves with Chinese names and Dex-consistent data', () => {
  assert.ok(MOVES.moves.length >= 30, 'need at least 30 moves');
  assert.equal(MOVES.count, MOVES.moves.length);
  const seen = new Set();
  for (const mv of MOVES.moves) {
    assert.match(mv.id, /^[a-z0-9]+$/, `move id ${mv.id}`);
    assert.ok(!seen.has(mv.id), `duplicate move id ${mv.id}`);
    seen.add(mv.id);

    const dex = GEN7.moves.get(mv.id);
    assert.ok(dex && dex.exists, `unknown Gen7 move ${mv.id}`);
    assert.ok(!dex.isNonstandard, `${mv.id} must be a standard Gen7 move, got ${dex.isNonstandard}`);
    assert.equal(mv.num, dex.num, `${mv.id} num`);
    assert.equal(mv.name, dex.name, `${mv.id} English name`);
    assert.equal(typeof mv.nameZh, 'string');
    assert.ok(mv.nameZh.trim().length >= 1 && CJK.test(mv.nameZh), `${mv.id} needs a Chinese name, got '${mv.nameZh}'`);
    assert.equal(mv.type, dex.type, `${mv.id} type`);
    assert.equal(mv.category, dex.category, `${mv.id} category`);
    assert.equal(mv.power, dex.basePower, `${mv.id} power`);
    assert.equal(mv.accuracy, dex.accuracy, `${mv.id} accuracy`);
    assert.equal(mv.pp, dex.pp, `${mv.id} pp`);
    assert.equal(mv.priority, dex.priority, `${mv.id} priority`);
    assert.equal(mv.target, dex.target, `${mv.id} target`);
  }
});

test('mapping data covers every species and move referenced by test-vectors.json', () => {
  const speciesIds = new Set(SPECIES.species.map((s) => s.id));
  const moveIds = new Set(MOVES.moves.map((m) => m.id));
  for (const v of VECTORS.vectors) {
    for (const side of [v.p1, v.p2]) {
      for (const mon of side.team) {
        assert.ok(speciesIds.has(mon.species), `vector ${v.id}: species '${mon.species}' missing from species.json`);
        for (const mv of mon.moves) {
          assert.ok(moveIds.has(mv), `vector ${v.id}: move '${mv}' missing from moves.json`);
        }
      }
    }
  }
});
