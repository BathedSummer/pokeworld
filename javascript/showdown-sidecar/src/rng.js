// Deterministic PRNGs derived from the battle seed.
// Two independent streams: "choice" (wild opponent move selection) and "capture"
// (ball shakes). Neither touches Showdown's own battle PRNG.
// No Math.random(), no timers, no Date.

/** 32-bit avalanche mix (xorshift-multiply). */
function mix(h, v) {
  h = Math.imul(h ^ (v >>> 0), 0x85ebca6b) >>> 0;
  h ^= h >>> 13;
  h = (h + 0x7f4a7c15) >>> 0;
  return h;
}

/**
 * Hash the (validated) seed array together with a stream label into a 32-bit state.
 * @param {number[]} seed 4 integers
 * @param {string} label stream label ('choice' | 'capture')
 * @returns {number} uint32
 */
export function hashSeed(seed, label) {
  let h = 0x9e3779b9 >>> 0;
  for (const w of seed) h = mix(h, w | 0);
  const text = String(label);
  for (let i = 0; i < text.length; i++) h = mix(h, text.charCodeAt(i));
  // final avalanche
  h ^= h >>> 16;
  h = Math.imul(h, 0x7feb352d) >>> 0;
  h ^= h >>> 15;
  h = Math.imul(h, 0x846ca68b) >>> 0;
  h ^= h >>> 16;
  return h >>> 0;
}

/**
 * mulberry32 stream.
 * @param {number[]} seed
 * @param {string} label
 */
export function createPrng(seed, label) {
  let state = hashSeed(seed, label);
  const next = () => {
    state = (state + 0x6d2b79f5) >>> 0;
    let t = state;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
  /** Uniform float in [0,1). */
  const random = () => next();
  /** Uniform integer in [0, bound). */
  const int = (bound) => Math.floor(next() * bound);
  /** Uniform integer in [0, 65535] (capture formula). */
  const range16 = () => Math.floor(next() * 65536);
  const clone = () => {
    // Re-derive the same stream (state is a deterministic function of seed+label+draws).
    return createPrng(seed, label);
  };
  return { random, int, range16, clone, label };
}
