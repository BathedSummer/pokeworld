// Thin adapter around the pokemon-showdown package (CJS) for ESM code.
// Everything is resolved relative to this file, so cwd does not matter.
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import path from 'node:path';

const require = createRequire(import.meta.url);

let showdown;
try {
  showdown = require('pokemon-showdown');
} catch (err) {
  const msg = err && err.message ? err.message : String(err);
  throw new Error(
    "pokemon-showdown is not installed in javascript/showdown-sidecar/node_modules; " +
      "run `npm install --registry=https://registry.npmjs.org pokemon-showdown@0.11.11` " +
      "inside javascript/showdown-sidecar. Original error: " + msg,
  );
}

export const BattleStream = showdown.BattleStream;
export const Dex = showdown.Dex;

/** Gen 7 view of the Dex (the sidecar only ever plays gen7customgame). */
export const d7 = Dex.mod('gen7');

/** Read the installed pokemon-showdown version without relying on package exports. */
function readShowdownVersion() {
  try {
    const entry = require.resolve('pokemon-showdown');
    let dir = path.dirname(entry);
    for (let i = 0; i < 6; i++) {
      const pkgPath = path.join(dir, 'package.json');
      try {
        const pkg = JSON.parse(readFileSync(pkgPath, 'utf8'));
        if (pkg && pkg.name === 'pokemon-showdown' && typeof pkg.version === 'string') return pkg.version;
      } catch {
        // keep walking up
      }
      const parent = path.dirname(dir);
      if (parent === dir) break;
      dir = parent;
    }
  } catch {
    // fall through
  }
  return '0.11.11';
}

export const SHOWDOWN_VERSION = readShowdownVersion();

/** Showdown's toID: lowercase alphanumerics only. */
export function toID(text) {
  return String(text == null ? '' : text)
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '');
}
