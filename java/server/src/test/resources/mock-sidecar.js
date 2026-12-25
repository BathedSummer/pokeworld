#!/usr/bin/env node
'use strict';
/*
 * mock-sidecar.js — G3 测试用假 sidecar（仅测试，不属于产品代码）。
 *
 * 实现 docs/usum/battle/g3-contract.md 第 2 节的最小 stdio JSON 行协议：
 *   {"id":..,"op":"ping"|"dex"|"start"|"action"|"stop"|"shutdown", ...}
 *   -> {"id":..,"ok":true,...}  或  {"id":..,"ok":false,"error":{"code":..,"message":..}}
 *
 * 数值规则（固定常量，供服务端测试断言）：
 *   maxHp: pikachu = 4*level; rattata = 4*level+1; 其它 = 4*level
 *   pikachu 招式: growl / tailwhip / thundershock(damage 5, pp 30)
 *   其它种类招式: tackle(damage 3, pp 35)
 *   对手每回合用 tackle 打 self 2 点；self 用 thundershock 打 opponent 5 点
 *   捕获: masterball 必中；pokeball 需 hp*3 <= maxHp；greatball 需 hp*2 <= maxHp；
 *         ultraball 需 hp*4 <= maxHp*3；失败则对手反击一次
 *   run 必定成功
 */
const readline = require('readline');

const BALLS = new Set(['pokeball', 'greatball', 'ultraball', 'masterball']);

function moveDef(id) {
  switch (id) {
    case 'growl':
      return { id, name: 'Growl', type: 'normal', category: 'status', power: null, accuracy: 100, pp: 40, maxpp: 40, damage: 0 };
    case 'tailwhip':
      return { id, name: 'Tail Whip', type: 'normal', category: 'status', power: null, accuracy: 100, pp: 30, maxpp: 30, damage: 0 };
    case 'thundershock':
      return { id, name: 'Thunder Shock', type: 'electric', category: 'special', power: 40, accuracy: 100, pp: 30, maxpp: 30, damage: 5 };
    default:
      return { id: 'tackle', name: 'Tackle', type: 'normal', category: 'physical', power: 40, accuracy: 100, pp: 35, maxpp: 35, damage: 3 };
  }
}

function movesFor(speciesId) {
  const ids = speciesId === 'pikachu' ? ['growl', 'tailwhip', 'thundershock'] : ['tackle'];
  return ids.map(moveDef);
}

function maxHpFor(speciesId, level) {
  if (speciesId === 'pikachu') return 4 * level;
  if (speciesId === 'rattata') return 4 * level + 1;
  return 4 * level;
}

function makeMon(speciesId, level) {
  const maxHp = maxHpFor(speciesId, level);
  return { speciesId, level, hp: maxHp, maxHp, status: null, moves: movesFor(speciesId) };
}

function selfState(b) {
  return {
    speciesId: b.self.speciesId, level: b.self.level, hp: b.self.hp, maxHp: b.self.maxHp,
    status: b.self.status, moves: b.self.moves.map((m) => ({ ...m }))
  };
}

function oppState(b) {
  return { speciesId: b.opponent.speciesId, level: b.opponent.level, hp: b.opponent.hp, maxHp: b.opponent.maxHp, status: b.opponent.status };
}

function stateOf(b, caught) {
  return { turn: b.turn, turns: b.turns, self: selfState(b), opponent: oppState(b), caught: caught || null };
}

function err(id, code, message) {
  return { id, ok: false, error: { code, message } };
}

const battles = new Map();

/** 对手回合：tackle 打 self 2 点；可能击倒 self。返回 end（含 state）或 null。 */
function opponentTurn(b, events) {
  events.push({ type: 'move', side: 'opponent', moveId: 'tackle', moveName: 'Tackle' });
  const dmg = Math.min(2, b.self.hp);
  b.self.hp = Math.max(0, b.self.hp - dmg);
  events.push({ type: 'damage', target: 'self', amount: dmg, hp: b.self.hp, maxHp: b.self.maxHp });
  if (b.self.hp <= 0) {
    events.push({ type: 'faint', target: 'self' });
    events.push({ type: 'end', winner: 'opponent' });
    return { result: 'lose', state: stateOf(b, null) };
  }
  b.turn += 1;
  b.turns += 1;
  events.push({ type: 'turn', turn: b.turn });
  return null;
}

function handleStart(req) {
  const id = req.id;
  const { battleId, seed, self, opponent } = req;
  if (typeof battleId !== 'string' || !Array.isArray(seed) || seed.length !== 4 || !self || !opponent
      || typeof self.speciesId !== 'string' || typeof opponent.speciesId !== 'string') {
    return err(id, 'BAD_REQUEST', 'start 缺少 battleId/seed/self/opponent');
  }
  if (battles.has(battleId)) {
    return err(id, 'BAD_REQUEST', 'battleId 已存在: ' + battleId);
  }
  const b = {
    self: makeMon(self.speciesId, Number(self.level) || 5),
    opponent: makeMon(opponent.speciesId, Number(opponent.level) || 3),
    turn: 1,
    turns: 1,
    ended: false
  };
  battles.set(battleId, b);
  const events = [
    { type: 'switch', side: 'self', speciesId: b.self.speciesId, hp: b.self.hp, maxHp: b.self.maxHp },
    { type: 'switch', side: 'opponent', speciesId: b.opponent.speciesId, hp: b.opponent.hp, maxHp: b.opponent.maxHp },
    { type: 'turn', turn: 1 }
  ];
  return { id, ok: true, battleId, events, state: stateOf(b, null), end: null };
}

function handleAction(req) {
  const id = req.id;
  const { battleId, action } = req;
  const b = battles.get(battleId);
  if (!b) return err(id, 'BATTLE_NOT_FOUND', '找不到战斗: ' + battleId);
  if (b.ended) return err(id, 'BATTLE_ALREADY_ENDED', '战斗已结束: ' + battleId);

  const events = [];
  if (action === 'move') {
    const mv = b.self.moves.find((m) => m.id === req.moveId);
    if (!mv) return err(id, 'ACTION_INVALID', '没有招式: ' + req.moveId);
    if (mv.pp <= 0) return err(id, 'ACTION_INVALID', 'PP 不足: ' + req.moveId);
    mv.pp -= 1;
    events.push({ type: 'move', side: 'self', moveId: mv.id, moveName: mv.name });
    const dmg = Math.min(mv.damage, b.opponent.hp);
    if (dmg > 0) {
      b.opponent.hp = Math.max(0, b.opponent.hp - dmg);
      events.push({ type: 'damage', target: 'opponent', amount: dmg, hp: b.opponent.hp, maxHp: b.opponent.maxHp });
    }
    if (b.opponent.hp <= 0) {
      events.push({ type: 'faint', target: 'opponent' });
      events.push({ type: 'end', winner: 'self' });
      b.ended = true;
      return { id, ok: true, battleId, events, state: stateOf(b, null), end: { result: 'win', state: stateOf(b, null) } };
    }
    const end = opponentTurn(b, events);
    if (end) b.ended = true;
    return { id, ok: true, battleId, events, state: stateOf(b, null), end };
  }

  if (action === 'item') {
    const itemId = req.itemId;
    if (!BALLS.has(itemId)) return err(id, 'ACTION_INVALID', '不是球: ' + itemId);
    const hp = b.opponent.hp;
    const maxHp = b.opponent.maxHp;
    let caught = false;
    if (itemId === 'masterball') caught = true;
    else if (itemId === 'pokeball') caught = hp * 3 <= maxHp;
    else if (itemId === 'greatball') caught = hp * 2 <= maxHp;
    else if (itemId === 'ultraball') caught = hp * 4 <= maxHp * 3;
    events.push({ type: 'ball', itemId, shakes: caught ? 3 : 1, caught });
    if (caught) {
      events.push({ type: 'capture', speciesId: b.opponent.speciesId, level: b.opponent.level });
      const caughtObj = { speciesId: b.opponent.speciesId, level: b.opponent.level, hp: b.opponent.hp, maxHp: b.opponent.maxHp };
      b.ended = true;
      return { id, ok: true, battleId, events, state: stateOf(b, caughtObj), end: { result: 'capture', state: stateOf(b, caughtObj) } };
    }
    const end = opponentTurn(b, events);
    if (end) b.ended = true;
    return { id, ok: true, battleId, events, state: stateOf(b, null), end };
  }

  if (action === 'run') {
    events.push({ type: 'run', ok: true });
    b.ended = true;
    return { id, ok: true, battleId, events, state: stateOf(b, null), end: { result: 'run', state: stateOf(b, null) } };
  }

  return err(id, 'ACTION_INVALID', '未知动作: ' + action);
}

function handleRequest(req) {
  if (!req || typeof req !== 'object') return err(null, 'BAD_REQUEST', '请求不是对象');
  const id = req.id;
  switch (req.op) {
    case 'ping':
      return { id, ok: true, pong: true, engine: 'mock-sidecar', version: '0.0.1' };
    case 'dex': {
      if (typeof req.speciesId !== 'string' || req.speciesId.length === 0) return err(id, 'BAD_REQUEST', '缺少 speciesId');
      const level = Number(req.level) || 1;
      const types = req.speciesId === 'pikachu' ? ['electric'] : ['normal'];
      return { id, ok: true, speciesId: req.speciesId, level, maxHp: maxHpFor(req.speciesId, level), types, moves: movesFor(req.speciesId).map((m) => m.id) };
    }
    case 'start':
      return handleStart(req);
    case 'action':
      return handleAction(req);
    case 'stop': {
      const b = battles.get(req.battleId);
      if (!b) return err(id, 'BATTLE_NOT_FOUND', '找不到战斗: ' + req.battleId);
      battles.delete(req.battleId);
      return { id, ok: true, battleId: req.battleId, stopped: true };
    }
    case 'shutdown':
      return { id, ok: true, bye: true };
    default:
      return err(id, 'BAD_REQUEST', '未知 op: ' + req.op);
  }
}

const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
rl.on('line', (line) => {
  const text = line.trim();
  if (text.length === 0) return;
  let req;
  try {
    req = JSON.parse(text);
  } catch (e) {
    process.stdout.write(JSON.stringify(err(null, 'BAD_REQUEST', 'JSON 解析失败')) + '\n');
    return;
  }
  let res;
  try {
    res = handleRequest(req);
  } catch (e) {
    res = err(req && req.id, 'INTERNAL', String(e && e.message ? e.message : e));
  }
  process.stdout.write(JSON.stringify(res) + '\n');
  if (req && req.op === 'shutdown') {
    rl.close();
    process.exit(0);
  }
});
rl.on('close', () => process.exit(0));
process.stderr.write('[mock-sidecar] started\n');
