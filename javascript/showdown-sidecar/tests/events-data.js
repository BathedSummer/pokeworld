// Event-normalization data vectors (trace strings are asserted in tests/events.test.js and listed
// in docs/usum/battle/test-vectors.md). fixed seed + teams + action sequence; `trace` is the
// compact rendering of the complete normalized event stream (see tests/events.test.js fmt()).
export const EVENT_VECTORS = [
  {
    id: 'boost-growl', seed: [11, 12, 13, 14],
    self: { speciesId: 'pikachu', level: 20, moves: ['growl', 'tackle'] },
    opponent: { speciesId: 'rattata', level: 20, moves: ['tackle'] },
    actions: [{ action: 'move', moveId: 'growl' }],
    trace: ['switch:self:pikachu', 'switch:opponent:rattata', 'turn→1', 'move:self:growl>opponent', 'boost:opponent:atk-1',
      'move:opponent:tackle>self', 'dmg:self:10→40/50', 'turn→2'],
  },
  {
    id: 'heal-recover', seed: [21, 22, 23, 24],
    self: { speciesId: 'mewtwo', level: 40, moves: ['recover', 'psychic'] },
    opponent: { speciesId: 'rattata', level: 20, moves: ['tackle'] },
    actions: [{ action: 'move', moveId: 'recover' }, { action: 'move', moveId: 'recover' }],
    trace: ['switch:self:mewtwo', 'switch:opponent:rattata', 'ability:self:pressure', 'turn→1', 'move:self:recover', 'fail:self',
      'move:opponent:tackle>self', 'dmg:self:4→143/147', 'turn→2', 'move:self:recover>self', 'heal:self:4→147/147',
      'move:opponent:tackle>self', 'dmg:self:4→143/147', 'turn→3'],
  },
  {
    id: 'cure-refresh', seed: [31, 32, 33, 34],
    self: { speciesId: 'rattata', level: 20, moves: ['refresh', 'tackle'] },
    opponent: { speciesId: 'pikachu', level: 20, moves: ['nuzzle'] },
    actions: [{ action: 'move', moveId: 'tackle' }, { action: 'move', moveId: 'refresh' }],
    trace: ['switch:self:rattata', 'switch:opponent:pikachu', 'turn→1', 'move:opponent:nuzzle>self', 'dmg:self:9→39/48',
      'st:self=par', 'move:self:tackle>opponent', 'dmg:opponent:15→35/50', 'turn→2', 'move:opponent:nuzzle>self',
      'dmg:self:9→30/48', 'move:self:refresh>self', 'cure:self', 'turn→3'],
  },
  {
    id: 'ability-intimidate', seed: [41, 42, 43, 44],
    self: { speciesId: 'rattata', level: 10, moves: ['tackle'] },
    opponent: { speciesId: 'gyarados', level: 20, moves: ['tackle'] },
    actions: [],
    trace: ['switch:self:rattata', 'switch:opponent:gyarados', 'ability:opponent:intimidate', 'boost:self:atk-1', 'turn→1'],
  },
  {
    id: 'resisted-ember', seed: [51, 52, 53, 54],
    self: { speciesId: 'charmander', level: 10, moves: ['ember'] },
    opponent: { speciesId: 'squirtle', level: 10, moves: ['tackle'] },
    actions: [{ action: 'move', moveId: 'ember' }, { action: 'move', moveId: 'ember' }],
    trace: ['switch:self:charmander', 'switch:opponent:squirtle', 'turn→1', 'move:self:ember>opponent', 'eff:opponent=0.5',
      'dmg:opponent:3→28/31', 'move:opponent:tackle>self', 'dmg:self:6→24/30', 'turn→2', 'move:self:ember>opponent',
      'eff:opponent=0.5', 'dmg:opponent:3→25/31', 'move:opponent:tackle>self', 'dmg:self:6→18/30', 'turn→3'],
  },
  {
    id: 'immune-tackle', seed: [61, 62, 63, 64],
    self: { speciesId: 'gastly', level: 20, moves: ['lick'] },
    opponent: { speciesId: 'rattata', level: 20, moves: ['tackle'] },
    actions: [{ action: 'move', moveId: 'lick' }],
    trace: ['switch:self:gastly', 'switch:opponent:rattata', 'turn→1', 'move:self:lick>opponent', 'eff:opponent=0',
      'move:opponent:tackle>self', 'eff:self=0', 'turn→2'],
  },
  {
    id: 'weather-expire', seed: [71, 72, 73, 74],
    self: { speciesId: 'vulpix', level: 20, moves: ['sunnyday', 'splash'] },
    opponent: { speciesId: 'rattata', level: 10, moves: ['splash'] },
    actions: [
      { action: 'move', moveId: 'sunnyday' }, { action: 'move', moveId: 'splash' },
      { action: 'move', moveId: 'splash' }, { action: 'move', moveId: 'splash' }, { action: 'move', moveId: 'splash' },
    ],
    trace: ['switch:self:vulpix', 'switch:opponent:rattata', 'turn→1', 'move:self:sunnyday>self', 'weather:sunnyday',
      'move:opponent:splash>opponent', 'turn→2', 'move:self:splash>self', 'move:opponent:splash>opponent', 'turn→3',
      'move:self:splash>self', 'move:opponent:splash>opponent', 'turn→4', 'move:self:splash>self', 'move:opponent:splash>opponent',
      'turn→5', 'move:self:splash>self', 'move:opponent:splash>opponent', 'weather:none', 'turn→6'],
  },
  {
    id: 'boost-unboost2', seed: [81, 82, 83, 84],
    self: { speciesId: 'rattata', level: 20, moves: ['tailwhip', 'tackle'] },
    opponent: { speciesId: 'magikarp', level: 20, moves: ['splash'] },
    actions: [{ action: 'move', moveId: 'tailwhip' }],
    trace: ['switch:self:rattata', 'switch:opponent:magikarp', 'turn→1', 'move:opponent:splash>opponent', 'move:self:tailwhip>opponent',
      'boost:opponent:def-1', 'turn→2'],
  },
];

/** Compact rendering of one normalized event (same shape as tests/events.test.js fmt()). */
export function fmtEvent(ev) {
  switch (ev.type) {
    case 'move': return `move:${ev.side}:${ev.moveId}${ev.target ? '>' + ev.target : ''}`;
    case 'damage': return `dmg:${ev.target}:${ev.amount}→${ev.hp}/${ev.maxHp}`;
    case 'heal': return `heal:${ev.target}:${ev.amount}→${ev.hp}/${ev.maxHp}`;
    case 'effectiveness': return `eff:${ev.target}=${ev.value}`;
    case 'status': return `st:${ev.target}=${ev.status}`;
    case 'curestatus': return `cure:${ev.target}`;
    case 'boost': return `boost:${ev.target}:${ev.stat}${ev.amount >= 0 ? '+' : ''}${ev.amount}`;
    case 'weather': return `weather:${ev.weather}`;
    case 'turn': return `turn→${ev.turn}`;
    case 'switch': return `switch:${ev.side}:${ev.speciesId}`;
    case 'end': return `end:${ev.winner}`;
    case 'ability': return `ability:${ev.target}:${ev.abilityId}`;
    default: return `${ev.type}${ev.target ? ':' + ev.target : ''}`;
  }
}
