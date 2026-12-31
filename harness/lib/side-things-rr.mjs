// SPDX-License-Identifier: GPL-3.0-or-later

// What only Radical Red has, for the side-content walk (harness/walk-people.mjs --group rr): its own people with a service or a battle of
// their own. The scripts were read from the running ROM's image; the flags named here are Radical Red's.
import { choose, setMoney, takeItem } from './side-act.mjs';
import { asks, service, partyScreen, unchanged } from './side-things-services.mjs';
import { buy, fifth, shop } from './side-things-money.mjs';
import { step, talked, beaten } from './side-things-sevii.mjs';

const EGG_MONEY = 5000, STAT_MONEY = 2000, EXP_MONEY = 10000;
// the wild double battles' own switch
const DOUBLES = 0x910;
// the person of the switch hides behind a flag most of the story has set (0x200): taken down for the test
const HIDDEN = 0x200;
// the talk with a script menu in it: always its row `want`
const picking = (want) => async function* act(c) {
  c.multi = () => choose(c.e, want);
  let keys = null; // the other player's own copy of the menu, in a shared scene: the same row, or the scene asks both again
  c.d.idle ??= async (k, s) => {
    if (!s.multi) { keys = null; return null; }
    keys ??= choose(c.d.all[k], want);
    const next = await keys.next();
    if (next.done) keys = null;
    return next.value ?? 0;
  };
  yield* talked(c);
};

export const THINGS = [
  // Route 16's upper floor: a Mega Stone for each fully grown first Pokemon of Kanto that is shown (Venusaur is the party's second)
  asks({ id: 'mega-stone', map: 'Route16_NorthEntrance_2F', lid: 3, ways: ['turns', 'same', 'town', 'reopen'], act: service(() => partyScreen(false)),
    clear: [0x966, 0x967, 0x968], flags: { 0x966: 1 }, gain: { bag: { 0x215: 1 } }, expect: unchanged }),
  // the third counter of the Prize Room sells machines for money
  shop({ id: 'prize-machines', map: 'CeladonCity_GameCorner_PrizeRoom', lid: 3, spots: undefined, ways: ['turns', 'late10'], act: buy, gain: { bag: { 301: 1 } }, ignore: ['money'],
    async setup({ e }) { await takeItem(e, 301); await setMoney(e, 90000); } }),
  // Fuchsia: wild double battles on and off. The talk is shared in Together, so one answer sets the switch of both
  { id: 'wild-doubles', leg: 'home', map: 'FuchsiaCity_House3', lid: 3, ways: ['same'], clear: [DOUBLES, HIDDEN], flags: { [DOUBLES]: 1 }, gain: {}, answers: [true], act: talked },
  // Lavender: paid training against Audinos, for a stat and then for experience
  step({ id: 'audino-stat', leg: 'home', map: 'LavenderTown_House2', lid: 1, ways: ['turns', 'same', 'late10@lostA'], act: picking(0), answers: [true], ignore: ['money'],
    clear: [0x1032], reached: ['flag', 0x1032], flags: { 0x90E: 0 }, invent: (e) => setMoney(e, STAT_MONEY * 4) }),
  step({ id: 'audino-exp', leg: 'home', map: 'LavenderTown_House2', lid: 1, ways: ['turns', 'noYes'], act: beaten, answers: [true], no: [false], ignore: ['money'],
    set: [0x1032], reached: ['flag', 0x90E], flags: { 0x90E: 0 }, invent: (e) => setMoney(e, EXP_MONEY * 4) }),
  // the breeder's old rival battle: a lost one is asked for again, a won one gives an Eevee
  step({ id: 'breeder', leg: 'home', map: 'Route5_PokemonDayCare', lid: 2, ways: ['turns', 'same', 'noYes', 'late10@lostA', 'same@lostBoth', 'reopen'], act: beaten, answers: [true, false], no: [false],
    invented: 'the other side at 1 HP', ignore: ['money'], clear: [0x104B, 0x104C], reached: ['flag', 0x104C], flags: { 0x104C: 1 }, gain: { boxed: 1 } }),
  // Two Island: the inverse battle against a Miltank, then the Miltank
  step({ id: 'miltank', leg: 'home', map: 'TwoIsland_House', lid: 1, ways: ['turns', 'same', 'noYes', 'turns@lostA'], act: beaten, answers: [true], no: [false],
    ignore: ['money'], clear: [0x101E, 0x1020, 0x900], reached: ['flag', 0x1020], flags: { 0x101E: 1, 0x1020: 1, 0x900: 0 }, gain: { bag: { 0x244: 1 }, boxed: 1 } }),
  // Vermilion: one egg, of one of two kinds
  ...[['egg-wonder', 0, ['turns', 'late10', 'noYes']], ['egg-paldean', 1, ['same', 'cut']]].map(([id, row, ways]) => ({
    id, leg: 'home', map: 'VermilionCity', lid: 9, ways, act: picking(row), answers: [true], no: [false], invented: 'money and a free place in the party',
    clear: [0x97F, 0x94F, 0x104A], flags: { 0x97F: 1, 0x94F: 0, 0x104A: 0 }, gain: { party: 1, money: -EGG_MONEY },
    async setup({ e }) { await setMoney(e, 50000); await fifth(e); } })),
];
