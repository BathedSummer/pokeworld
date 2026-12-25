'use strict';

// Deterministic RNG for the auto-opponent, derived ONLY from the 4x uint32 battle seed.
// It never touches Math.random or Showdown's own PRNG, so replaying the same seed and the
// same action sequence always yields the same opponent choices.

function mulberry32(a) {
  let state = a | 0;
  return function next() {
    state = (state + 0x6d2b79f5) | 0;
    let t = Math.imul(state ^ (state >>> 15), 1 | state);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

/**
 * @param {number[]} seed four 32-bit integers (already normalized with >>> 0)
 * @returns {() => number} float in [0, 1)
 */
function makeRng(seed) {
  const s = seed.map((x) => x >>> 0);
  const mixed = (
    Math.imul(s[0] ^ 0x9e3779b9, 0x85ebca6b) ^
    Math.imul(s[1] ^ 0x7f4a7c15, 0xc2b2ae35) ^
    Math.imul(s[2] ^ 0x165667b1, 0x27d4eb2f) ^
    Math.imul(s[3] ^ 0x6a09e667, 0x9e3779b1)
  ) >>> 0;
  return mulberry32(mixed);
}

module.exports = { makeRng, mulberry32 };
