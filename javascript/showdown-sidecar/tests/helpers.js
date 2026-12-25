// Test helper: drive the real sidecar process over stdio (spawn `node src/main.js`).
import { spawn } from 'node:child_process';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

export const SIDECAR_DIR = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
export const MAIN_JS = path.join(SIDECAR_DIR, 'src', 'main.js');

export class SidecarProc {
  /**
   * @param {{cwd?: string, env?: Record<string,string>}} [opts]
   */
  constructor(opts = {}) {
    this.proc = spawn(process.execPath, [MAIN_JS], {
      cwd: opts.cwd ?? SIDECAR_DIR,
      env: { ...process.env, ...(opts.env ?? {}) },
      stdio: ['pipe', 'pipe', 'pipe'],
    });
    this.stdout = '';
    this.stderr = '';
    /** @type {string[]} raw stdout lines in arrival order */
    this.lines = [];
    /** @type {(object|null)[]} parsed stdout lines (null = non-JSON line) */
    this.responses = [];
    this.waiters = new Map();
    this.exitInfo = null;
    this._buf = '';

    this.proc.stdout.setEncoding('utf8');
    this.proc.stdout.on('data', (chunk) => {
      this.stdout += chunk;
      this._buf += chunk;
      let idx;
      while ((idx = this._buf.indexOf('\n')) >= 0) {
        const line = this._buf.slice(0, idx).replace(/\r$/, '');
        this._buf = this._buf.slice(idx + 1);
        this._onLine(line);
      }
    });
    this.proc.stderr.setEncoding('utf8');
    this.proc.stderr.on('data', (chunk) => {
      this.stderr += chunk;
    });
    this.proc.on('exit', (code, signal) => {
      this.exitInfo = { code, signal };
      for (const w of this.waiters.values()) w.reject(new Error(`sidecar exited (code=${code}, signal=${signal}); stderr=${this.stderr.slice(-500)}`));
      this.waiters.clear();
    });
  }

  _onLine(line) {
    this.lines.push(line);
    let obj = null;
    try {
      obj = JSON.parse(line);
    } catch {
      obj = null;
    }
    this.responses.push(obj);
    if (obj && typeof obj === 'object' && this.waiters.has(obj.id)) {
      const w = this.waiters.get(obj.id);
      this.waiters.delete(obj.id);
      w.resolve(obj);
    }
  }

  /** Send a request object and wait for the response carrying the same `id`. */
  request(obj, timeoutMs = 15000) {
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.waiters.delete(obj.id);
        reject(new Error(`timeout waiting for response id=${obj.id} (stderr tail: ${this.stderr.slice(-500)})`));
      }, timeoutMs);
      this.waiters.set(obj.id, {
        resolve: (v) => {
          clearTimeout(timer);
          resolve(v);
        },
        reject: (e) => {
          clearTimeout(timer);
          reject(e);
        },
      });
      this.write(`${JSON.stringify(obj)}\n`);
    });
  }

  /** Write raw text to stdin (must end with \n). */
  write(text) {
    this.proc.stdin.write(text);
  }

  closeStdin() {
    this.proc.stdin.end();
  }

  waitExit(timeoutMs = 8000) {
    if (this.exitInfo) return Promise.resolve(this.exitInfo);
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('timeout waiting for sidecar exit')), timeoutMs);
      this.proc.once('exit', (code, signal) => {
        clearTimeout(timer);
        resolve({ code, signal });
      });
    });
  }

  kill() {
    try {
      this.proc.kill();
    } catch {
      // already gone
    }
  }
}

/** Unique-ish request ids for one process. */
export function makeIds(prefix = 't') {
  let n = 0;
  return () => `${prefix}-${++n}`;
}

/** Small helper: start a battle through the protocol and return the response. */
export async function startBattle(proc, ids, spec) {
  return proc.request({
    id: ids(),
    op: 'start',
    battleId: spec.battleId ?? 'b1',
    seed: spec.seed ?? [1, 2, 3, 4],
    self: spec.self,
    opponent: spec.opponent,
  });
}

/** Send an action and return the response. */
export async function act(proc, ids, battleId, action, extra = {}) {
  return proc.request({ id: ids(), op: 'action', battleId, action, ...extra });
}

/** Flatten events for quick assertions. */
export function types(events) {
  return (events || []).map((e) => e.type);
}

/** Find events of a type. */
export function ofType(events, type) {
  return (events || []).filter((e) => e && e.type === type);
}

/** Wait a few event-loop turns (used to assert "no extra output"). */
export function tick(ms = 40) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}
