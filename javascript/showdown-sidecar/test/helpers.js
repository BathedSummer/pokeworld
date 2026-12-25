'use strict';

// Test helper: a real JSON Lines client that spawns src/sidecar.js as a child process over
// stdin/stdout (no in-process shortcuts — every test exercises the real stdio protocol).

const { spawn } = require('node:child_process');
const path = require('node:path');

const SIDECAR_DIR = path.resolve(__dirname, '..');

class SidecarClient {
  /** @param {{args?: string[]}} [opts] extra node args placed before src/sidecar.js (e.g. --require) */
  constructor(opts = {}) {
    this.proc = spawn(process.execPath, [...(opts.args || []), 'src/sidecar.js'], {
      cwd: SIDECAR_DIR,
      stdio: ['pipe', 'pipe', 'pipe'],
    });
    this.buffer = '';
    this.lines = [];
    this.parseErrors = [];
    this.stderr = '';
    this.waiters = [];
    this.nextId = 0;
    this.exited = false;
    this.exitCode = null;

    this.proc.stdout.setEncoding('utf8');
    this.proc.stderr.setEncoding('utf8');
    this.proc.stdout.on('data', (chunk) => {
      this.buffer += chunk;
      let idx;
      while ((idx = this.buffer.indexOf('\n')) >= 0) {
        const raw = this.buffer.slice(0, idx);
        this.buffer = this.buffer.slice(idx + 1);
        if (!raw.trim()) continue;
        let msg;
        try {
          msg = JSON.parse(raw);
        } catch (_) {
          this.parseErrors.push(raw);
          continue;
        }
        this.lines.push(msg);
        this._notify();
      }
    });
    this.proc.stderr.on('data', (chunk) => {
      this.stderr += chunk;
    });
    this.proc.on('exit', (code) => {
      this.exited = true;
      this.exitCode = code;
      this._notify();
    });
  }

  _notify() {
    const remaining = [];
    for (const w of this.waiters) {
      if (w.check()) {
        clearTimeout(w.timer);
        w.resolve(w.value);
      } else if (this.exited && w.failOnExit) {
        clearTimeout(w.timer);
        w.reject(
          new Error(
            `sidecar exited (code=${this.exitCode}) while waiting for ${w.label}\nstderr:\n${this.stderr}`
          )
        );
      } else {
        remaining.push(w);
      }
    }
    this.waiters = remaining;
  }

  /**
   * Wait until predicate(lines) returns a truthy value; resolves with that value.
   */
  waitFor(predicate, label = 'condition', timeoutMs = 15000) {
    return new Promise((resolve, reject) => {
      const w = { predicate, label, resolve, reject, failOnExit: true, value: undefined };
      w.check = () => {
        const v = predicate(this.lines);
        if (v) {
          w.value = v;
          return true;
        }
        return false;
      };
      if (w.check()) {
        resolve(w.value);
        return;
      }
      w.timer = setTimeout(() => {
        this.waiters = this.waiters.filter((x) => x !== w);
        reject(new Error(`timeout waiting for ${label}\nlines: ${JSON.stringify(this.lines.slice(-6))}\nstderr:\n${this.stderr}`));
      }, timeoutMs);
      this.waiters.push(w);
    });
  }

  sendRaw(text) {
    this.proc.stdin.write(text);
  }

  writeLine(obj) {
    this.sendRaw(JSON.stringify(obj) + '\n');
  }

  send(obj) {
    this.writeLine(obj);
  }

  /** Send a request with an auto id and wait for the matching response. */
  async request(payload, timeoutMs = 20000) {
    const id = String(++this.nextId);
    const p = this.waitFor(
      (lines) => lines.find((l) => l.id === id && (l.op === 'error' || l.ok === true)),
      `response ${id} (${payload.op})`,
      timeoutMs
    );
    this.writeLine({ v: 1, ...payload, id });
    return p;
  }

  /** Send a request with a caller-chosen id (for malformed-request tests). */
  async requestWithId(id, payload, timeoutMs = 15000) {
    const p = this.waitFor(
      (lines) => lines.find((l) => l.id === id && (l.op === 'error' || l.ok === true)),
      `response ${id} (${payload && payload.op})`,
      timeoutMs
    );
    this.writeLine(payload);
    return p;
  }

  events(battleId) {
    return this.lines.filter((l) => l.op === 'battle.event' && l.battleId === battleId);
  }

  eventTypes(battleId) {
    return this.events(battleId).map((l) => l.event.type);
  }

  endLine(battleId) {
    return this.lines.find((l) => l.op === 'battle.end' && l.battleId === battleId);
  }

  waitEventCount(battleId, count, timeoutMs = 20000) {
    return this.waitFor(
      (lines) => {
        const evs = lines.filter((l) => l.op === 'battle.event' && l.battleId === battleId);
        return evs.length >= count ? evs : null;
      },
      `battle ${battleId} to reach ${count} events`,
      timeoutMs
    );
  }

  waitForEvent(battleId, predicate, label = 'event', timeoutMs = 20000) {
    return this.waitFor(
      (lines) => lines.find((l) => l.op === 'battle.event' && l.battleId === battleId && predicate(l.event, l)),
      `battle ${battleId} event: ${label}`,
      timeoutMs
    );
  }

  waitForEnd(battleId, timeoutMs = 30000) {
    return this.waitFor(
      (lines) => lines.find((l) => l.op === 'battle.end' && l.battleId === battleId),
      `battle ${battleId} end`,
      timeoutMs
    );
  }

  async state(battleId) {
    const resp = await this.request({ op: 'battle.state', battleId });
    if (resp.ok !== true) throw new Error(`battle.state failed: ${JSON.stringify(resp)}`);
    return resp;
  }

  async close() {
    if (this.exited) return;
    try {
      this.proc.stdin.end();
    } catch (_) {
      /* ignore */
    }
    await new Promise((resolve) => {
      const timer = setTimeout(() => {
        try {
          this.proc.kill();
        } catch (_) {
          /* ignore */
        }
        resolve();
      }, 3000);
      this.proc.once('exit', () => {
        clearTimeout(timer);
        resolve();
      });
    });
  }

  kill() {
    try {
      this.proc.kill();
    } catch (_) {
      /* ignore */
    }
  }
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

module.exports = { SidecarClient, sleep, SIDECAR_DIR };
