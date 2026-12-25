#!/usr/bin/env node
// G3 Showdown sidecar entry point.
//
// stdio protocol (contract §2.1): one JSON request per stdin line, one JSON response per stdout
// line. stdout is reserved for protocol lines; diagnostics go to stderr only. Requests are
// processed strictly one at a time (a queued promise chain, so responses keep request order).
import readline from 'node:readline';
import { Service } from './service.js';
import { SidecarError } from './errors.js';

// Keep stdout clean even if a dependency (or debug code) calls console.log.
console.log = (...args) => {
  console.error(...args);
};

const service = new Service();
let shuttingDown = false;

/** Write one response line and resolve once it has been handed to the OS. */
function writeLine(obj) {
  return new Promise((resolve) => {
    process.stdout.write(`${JSON.stringify(obj)}\n`, resolve);
  });
}

function errorResponse(id, code, message) {
  return { id, ok: false, error: { code, message } };
}

async function processLine(rawLine) {
  const text = rawLine.trim();
  if (!text) return;
  let req;
  try {
    req = JSON.parse(text);
  } catch (err) {
    await writeLine(errorResponse(null, 'BAD_REQUEST', `invalid JSON: ${err && err.message ? err.message : err}`));
    return;
  }
  if (!req || typeof req !== 'object' || Array.isArray(req)) {
    await writeLine(errorResponse(null, 'BAD_REQUEST', 'request must be a JSON object'));
    return;
  }
  const id = Object.prototype.hasOwnProperty.call(req, 'id') ? req.id : null;

  try {
    const body = await service.handle(req);
    await writeLine({ id, ok: true, ...body });
    if (req.op === 'shutdown') {
      shuttingDown = true;
      // The response has been flushed (writeLine resolved); leave now.
      process.exit(0);
    }
  } catch (err) {
    const code = err instanceof SidecarError ? err.code : 'INTERNAL';
    const message = err && err.message ? err.message : String(err);
    if (code === 'INTERNAL') console.error(`[sidecar] internal error (op=${String(req.op)}): ${message}`);
    await writeLine(errorResponse(id, code, message));
  }
}

let queue = Promise.resolve();

const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity, terminal: false });
rl.on('line', (line) => {
  if (shuttingDown) return;
  queue = queue.then(() => processLine(line)).catch((err) => {
    console.error('[sidecar] queue failure:', err && err.stack ? err.stack : err);
  });
});
rl.on('close', () => {
  // stdin closed: finish queued requests, then exit normally.
  queue = queue.then(() => {
    if (!shuttingDown) process.exit(0);
  });
});

process.stdout.on('error', (err) => {
  console.error(`[sidecar] stdout error: ${err && err.message ? err.message : err}`);
  process.exit(0);
});
process.on('uncaughtException', (err) => {
  console.error('[sidecar] uncaught exception:', err && err.stack ? err.stack : err);
  process.exit(1);
});
process.on('unhandledRejection', (err) => {
  console.error('[sidecar] unhandled rejection:', err && err.stack ? err.stack : err);
  process.exit(1);
});

console.error('[sidecar] ready');
