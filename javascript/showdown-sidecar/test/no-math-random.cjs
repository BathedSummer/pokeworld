'use strict';

// Preloaded with `node --require test/no-math-random.cjs src/sidecar.js` by battle.test.js.
// Replaces the global Math.random with a constant so any accidental dependence on global
// randomness (instead of the seed-derived RNG) would change the event stream and fail the
// determinism comparison.
Math.random = () => 0.5;
