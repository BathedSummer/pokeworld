// Regenerates docs/usum/battle/test-vectors.md from REAL sidecar runs (fixed seeds):
//   - the 21 rule vectors in tests/vectors-data.js
//   - the 8 event-normalization vectors in tests/events-data.js
//   - the 5 complete-battle scenarios used by tests/battle.test.js
// Usage:  node tools/dump-test-vectors-doc.mjs
//
// The doc lists the COMPLETE event sequence of every vector (start events + every action's
// events, in order); the tests assert a subset of it.

import { writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { SidecarProc, makeIds } from '../tests/helpers.js';
import { VECTORS, REQUIRED_CATEGORIES } from '../tests/vectors-data.js';
import { EVENT_VECTORS, fmtEvent } from '../tests/events-data.js';

const here = path.dirname(fileURLToPath(import.meta.url));
const OUT = path.resolve(here, '..', '..', '..', 'docs', 'usum', 'battle', 'test-vectors.md');

const CATEGORY_TITLE = {
  effectiveness: '属性克制（effectiveness 2）',
  par: '麻痹（par）',
  slp: '睡眠（slp）',
  sunnyday: '晴天（sunnyday）',
  raindance: '雨天（raindance）',
};

/** Human-readable one-line rendering of an event, including every contract field. */
function render(ev) {
  switch (ev.type) {
    case 'turn': return `turn ${ev.turn}`;
    case 'switch': return `switch ${ev.side} ${ev.speciesId} hp=${ev.hp}/${ev.maxHp}`;
    case 'move': return `move ${ev.side} ${ev.moveId}${ev.target ? ` target=${ev.target}` : ''}`;
    case 'damage': return `damage ${ev.target} amount=${ev.amount} hp=${ev.hp}/${ev.maxHp}`;
    case 'heal': return `heal ${ev.target} amount=${ev.amount} hp=${ev.hp}/${ev.maxHp}`;
    case 'effectiveness': return `effectiveness ${ev.target} value=${ev.value}`;
    case 'status': return `status ${ev.target} ${ev.status}`;
    case 'curestatus': return `curestatus ${ev.target}`;
    case 'boost': return `boost ${ev.target} ${ev.stat} ${ev.amount >= 0 ? '+' : ''}${ev.amount}`;
    case 'faint': return `faint ${ev.target}`;
    case 'weather': return `weather ${ev.weather}`;
    case 'crit': return `crit ${ev.target}`;
    case 'miss': return `miss ${ev.target}`;
    case 'fail': return `fail ${ev.target}`;
    case 'cant': return `cant ${ev.target} reason=${ev.reason}`;
    case 'ability': return `ability ${ev.target} ${ev.abilityId}`;
    case 'ball': return `ball ${ev.itemId} shakes=${ev.shakes} caught=${ev.caught}`;
    case 'capture': return `capture ${ev.speciesId} level=${ev.level}`;
    case 'run': return `run ok=${ev.ok}`;
    case 'end': return `end winner=${ev.winner}`;
    default: return JSON.stringify(ev);
  }
}

const teamStr = (t) => JSON.stringify(t);
const actionStr = (a) => (a.action === 'move' ? `move ${a.moveId}` : a.action === 'item' ? `item ${a.itemId}` : a.action);

const COMPLETE = [
  {
    id: 'full-win', note: 'complete battle → win（discharge 一击击倒野生 magikarp）',
    seed: [11, 22, 33, 44],
    self: { speciesId: 'pikachu', level: 40, moves: ['discharge', 'thundershock', 'quickattack', 'tailwhip'] },
    opponent: { speciesId: 'magikarp', level: 5 },
    actions: [{ action: 'move', moveId: 'discharge' }],
  },
  {
    id: 'full-lose', note: 'complete battle → lose（野生 rayquaza 的 extremespeed 先手击倒 magikarp）',
    seed: [31, 32, 33, 34],
    self: { speciesId: 'magikarp', level: 2, moves: ['extremespeed'] },
    opponent: { speciesId: 'rayquaza', level: 70, moves: ['extremespeed'] },
    actions: [{ action: 'move', moveId: 'extremespeed' }],
  },
  {
    id: 'full-capture-master', note: 'capture（masterball 必中 shakes=3 caught=true）',
    seed: [5, 6, 7, 8],
    self: { speciesId: 'pikachu', level: 20, moves: ['thundershock', 'quickattack', 'tailwhip', 'growl'] },
    opponent: { speciesId: 'rattata', level: 5 },
    actions: [{ action: 'item', itemId: 'masterball' }],
  },
  {
    id: 'full-capture-balls', note: 'capture 失败 ×2（shakes 0 / 2，野生宝可梦行动）后第 3 球成功（shakes 3）',
    seed: [101, 102, 103, 104],
    self: { speciesId: 'pikachu', level: 30, moves: ['nuzzle', 'spark', 'doubleteam', 'feint'] },
    opponent: { speciesId: 'magikarp', level: 5 },
    actions: [{ action: 'item', itemId: 'pokeball' }, { action: 'item', itemId: 'pokeball' }, { action: 'item', itemId: 'pokeball' }],
  },
  {
    id: 'full-run', note: 'run（Gen7 野生逃跑必成功，不与 Showdown 交互）',
    seed: [4, 4, 4, 4],
    self: { speciesId: 'pikachu', level: 5 },
    opponent: { speciesId: 'rattata', level: 5 },
    actions: [{ action: 'run' }],
  },
];

async function runVector(proc, ids, v) {
  const battleId = `doc-${v.id}`;
  const st = await proc.request({ id: ids(), op: 'start', battleId, seed: v.seed, self: v.self, opponent: v.opponent });
  if (!st.ok) throw new Error(`${v.id}: start failed ${JSON.stringify(st.error)}`);
  const steps = [{ label: 'start', events: st.events }];
  let last = st;
  for (const a of v.actions) {
    const r = await proc.request({ id: ids(), op: 'action', battleId, ...a });
    if (!r.ok) throw new Error(`${v.id}: action ${JSON.stringify(a)} failed ${JSON.stringify(r.error)}`);
    steps.push({ label: actionStr(a), events: r.events });
    last = r;
  }
  await proc.request({ id: ids(), op: 'stop', battleId });
  const events = steps.flatMap((s) => s.events);
  return { steps, events, last };
}

function vectorSection(v, run, opts = {}) {
  const lines = [];
  lines.push(`### \`${v.id}\` — ${v.note || ''}`.trim());
  lines.push('');
  if (opts.expect) {
    lines.push(`- **关键断言**：\`${opts.expect}\`${opts.also ? `；次级：${opts.also}` : ''}`);
  }
  if (opts.trace) lines.push(`- **紧凑轨迹（测试断言）**：\`${opts.trace.join(' | ')}\``);
  lines.push(`- **seed**：\`${JSON.stringify(v.seed)}\``);
  lines.push(`- **我方 self (p1)**：\`${teamStr(v.self)}\``);
  lines.push(`- **对手 opponent (p2)**：\`${teamStr(v.opponent)}\``);
  lines.push(`- **动作序列**：${v.actions.length ? v.actions.map((a) => `\`${actionStr(a)}\``).join(' → ') : '（无动作，仅 start）'}`);
  const end = run.last.end;
  lines.push(`- **结果**：\`end=${end ? JSON.stringify(end.result) : 'null'}\`，\`state.turn=${run.last.state.turn}\`${end ? `，\`turns=${end.state.turns}\`，\`caught=${JSON.stringify(end.state.caught)}\`` : ''}`);
  lines.push(`- **完整事件序列**（共 ${run.events.length} 条；start 的 ${run.steps[0].events.length} 条 + 各动作 ${run.steps.slice(1).map((s) => s.events.length).join(' + ') || '0'}）：`);
  lines.push('');
  lines.push('```text');
  run.events.forEach((ev, i) => lines.push(`${String(i + 1).padStart(2, ' ')}. ${render(ev)}`));
  lines.push('```');
  lines.push('');
  return lines.join('\n');
}

async function main() {
  const proc = new SidecarProc();
  const ids = makeIds('doc');
  try {
    const md = [];
    md.push('# G3 规则测试向量与完整事件轨迹');
    md.push('');
    md.push('> 本文档由 `node tools/dump-test-vectors-doc.mjs` 从**真实 sidecar 进程**（`node src/main.js`，固定 seed）生成，每次运行结果逐字节一致。');
    md.push('> 对应的自动断言：`javascript/showdown-sidecar/tests/vectors.test.js`（21 条规则向量）、`tests/events.test.js`（8 条事件归一化向量）、`tests/battle.test.js`（5 条完整战斗）。测试断言的是关键事件/结果子集；本文档列出**每一步的完整事件序列**。');
    md.push('');
    md.push('## 运行方式');
    md.push('');
    md.push('```powershell');
    md.push('cd javascript/showdown-sidecar');
    md.push('npm test                        # 全部测试（6 个测试文件，69 个用例）');
    md.push('node --test tests/vectors.test.js');
    md.push('node --test tests/events.test.js');
    md.push('node --test tests/battle.test.js');
    md.push('node tools/dump-test-vectors-doc.mjs   # 重新生成本文档');
    md.push('```');
    md.push('');
    md.push('## 约定');
    md.push('');
    md.push('- 字段定义见 `docs/usum/battle/g3-contract.md` §3 与 `docs/usum/battle/sidecar-protocol.md`；`p1 = self`（玩家）、`p2 = opponent`（野生宝可梦）。');
    md.push('- 一条「完整事件序列」= `start` 响应的 `events`，后跟每个动作响应的 `events`，按顺序拼接。`start` 的末尾总是 `turn 1`。');
    md.push('- 事件按契约规定去重（连续重复事件只保留一条；`|split|` 造成的重复 switch/damage 已处理）。');
    md.push('- 状态里的 hp/pp 取 Showdown Gen7 引擎实际值：等级 5 起 IV 31/EV 0、满 PP 强化（`pp = floor(基础pp × 8 / 5)`），所以 `maxpp` 比招式表 `pp` 大（如 thundershock 48、tackle 56、growl 64）。');
    md.push('- 野生对手的招式由 sidecar 用 seed 派生的 PRNG 决定（不使用 `Math.random()`，不消耗 Showdown 战斗随机数）；捕获判定用另一条独立的 seed 派生 PRNG 流。');
    md.push('- 结果：`end=null` 表示仍在进行；`end.state.turns` 为回合数；`end.state.caught` 只在 `capture` 时非空。');
    md.push('');
    md.push('## 覆盖矩阵（契约 §8 要求的 5 类，每类 ≥ 3 例）');
    md.push('');
    md.push('| 类别 | 数量 | 向量 id |');
    md.push('|---|---|---|');
    for (const cat of REQUIRED_CATEGORIES) {
      const list = VECTORS.filter((v) => v.category === cat);
      md.push(`| ${cat}（${CATEGORY_TITLE[cat]}） | ${list.length} | ${list.map((v) => '`' + v.id + '`').join('、')} |`);
    }
    md.push(`| 事件归一化（boost/heal/fail/curestatus/ability/effectiveness 0.5·0/weather 到期） | ${EVENT_VECTORS.length} | ${EVENT_VECTORS.map((v) => '`' + v.id + '`').join('、')} |`);
    md.push(`| 完整战斗（win/lose/capture/run） | ${COMPLETE.length} | ${COMPLETE.map((v) => '`' + v.id + '`').join('、')} |`);
    md.push('');
    md.push('断言函数 `hasEvent(events, {type, match})`：事件 `type` 相同且 `match` 的每个键值都相等。`expect` 为主断言，`also` 为次级断言；`expectEnd` 为期望的 `end.result`（`null` 表示应保持未结束）。');
    md.push('');

    md.push('## 1. 规则向量（21 条，`tests/vectors.test.js`）');
    md.push('');
    for (const cat of REQUIRED_CATEGORIES) {
      md.push(`### ${cat} — ${CATEGORY_TITLE[cat]}（${VECTORS.filter((v) => v.category === cat).length} 条）`);
      md.push('');
      for (const v of VECTORS.filter((x) => x.category === cat)) {
        const run = await runVector(proc, ids, v);
        const spec = (s) => `${s.type} ${JSON.stringify(s.match)}`;
        md.push(vectorSection(v, run, {
          expect: `${spec(v.expect)}；expectEnd=${v.expectEnd === null ? 'null' : v.expectEnd}`,
          also: v.also && v.also.length ? v.also.map(spec).join('；') : '',
        }));
      }
    }

    md.push('## 2. 事件归一化向量（8 条，`tests/events.test.js`）');
    md.push('');
    for (const v of EVENT_VECTORS) {
      const run = await runVector(proc, ids, v);
      md.push(vectorSection(v, run, { trace: run.events.map(fmtEvent) }));
    }

    md.push('## 3. 完整战斗向量（5 条，`tests/battle.test.js`）');
    md.push('');
    for (const v of COMPLETE) {
      const run = await runVector(proc, ids, v);
      md.push(vectorSection(v, run, {}));
    }

    writeFileSync(OUT, md.join('\n') + '\n', 'utf8');
    console.log('wrote ' + OUT + ' (' + md.join('\n').length + ' chars)');
  } finally {
    proc.kill();
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
