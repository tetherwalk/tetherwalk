import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const SRC = readFileSync(new URL('../patches/coop_pair_battle.h', import.meta.url), 'utf8');
function cut(from, to) {
  const a = SRC.indexOf(from), b = SRC.indexOf(to, a);
  assert.ok(a >= 0 && b > a, `${from} is no longer in coop_pair_battle.h`);
  return SRC.slice(a, b);
}

const program = (cfru) => `
#include <stdint.h>
#include <stdio.h>
#include <string.h>
typedef uint8_t u8; typedef uint16_t u16; typedef uint32_t u32;
#define POKEMON_SIZE 100
#define PARTY_SIZE 6
${cfru ? '#define GAME_CFRU' : ''}
static u8 party[600], order_[3], menu_, count_, trio, reserve_for;
static u16 field[4];
#define ADDR_gPlayerParty ((uintptr_t)party)
#define ADDR_gBattlerPartyIndexes ((uintptr_t)field)
#define ADDR_gBattlePartyCurrentOrder ((uintptr_t)order_)
#define ADDR_gBattlerInMenuId ((uintptr_t)&menu_)
#define ADDR_gPlayerPartyCount ((uintptr_t)&count_)
#define PAIR_ON 1
#define TRIO_ON trio
#define MB_OFF_RESERVE_FOR 0
#define MB8(off) reserve_for
static u8 standing;
static u8 pool_alive(u8 i) { return (standing >> i) & 1; }
static void orig_party_order(void) {}
${cut('static u8 trio_pool(u8 b, u8 i)', "/* Battler b's standing")}
${cut('#define SLOT_EMPTY(n)', '#endif /* GAME_NO_SHARED_PARTY */')}

static int bad, screens;
static void fail(const char *why, int have, int b, const u8 *ids)
{
    if (bad++ < 12)
        printf("%s: b=%d have=%02x standing=%02x field=%d,%d trio=%d claimed=%d displays=%d%d%d%d%d%d\\n", why, b, have, standing,
               field[0], field[2], trio, reserve_for, ids[0], ids[1], ids[2], ids[3], ids[4], ids[5]);
}
static void one(int have, int b)
{
    static const u8 none[6];
    u8 ids[6], i, seen = 0, hole = 0, may = 0, shown = 0, fell = !pool_alive(field[b]);
    for (i = 0; i < 6; i++)
        may += pool_alive(i) && i != field[0] && i != field[2] && pool_mine(b, i);
    if (fell && !trio) { /* who is asked for a replacement: whoever still has one standing, even on the partner's battler */
        int half = b ? 0x38 : 0x07, off = standing & ~(1 << field[0]) & ~(1 << field[2]);
        if ((standing & half) && off && !may) fail("locked out with a Pokemon standing", have, b, none);
        if (!(standing & half) && may) fail("nothing standing, yet asked", have, b, none);
        for (i = 0; i < 6; i++)
            if (((off & half) || !pool_alive(field[b ^ 2])) && pool_mine(b, i) != ((half >> i) & 1)) fail("the partner's for no reason", have, b, none);
    }
    if (fell && !may)
        return; /* nobody to send out: no screen */
    screens++;
    menu_ = b;
    memset(order_, 0xff, 3);
    pool_party_order();
    for (i = 0; i < 6; i++) {
        ids[i] = (order_[i / 2] >> (i & 1 ? 0 : 4)) & 15;
        if (ids[i] < 6)
            seen |= 1 << ids[i];
    }
    if (seen != 0x3f) { fail("a slot twice or lost", have, b, ids); return; }
    if (ids[0] != field[b]) fail("display 0 is not its own on the field", have, b, ids);
    if (!((have >> ids[1]) & 1)) fail("display 1 is empty", have, b, ids);
    if (fell || trio${cfru ? ' || 1' : ''})
        for (i = 0; i < 6; i++) {
            if (!((have >> ids[i]) & 1)) hole = 1;
            else if (hole) fail("an empty slot before a Pokemon", have, b, ids);
        }
    if (!fell && !trio)
        return;
    for (i = 2; i < 4; i++) /* what the multi's screen lets out */
        if (pool_alive(ids[i]) && ids[i] != field[0] && ids[i] != field[2]) {
            if (!pool_mine(b, ids[i])) fail("not its own in displays 2-3", have, b, ids);
            shown++;
        }
    if (shown < (may > 2 ? 2 : may)) fail("its own reserve is out of reach", have, b, ids);
}
static void all(int have)
{
    int i, s, f, g;
    for (i = 0; i < 6; i++)
        *(u16 *)(party + i * 100 + 32) = (have >> i) & 1;
    for (s = 0; s < 64; s++) {
        if (s & ~have) continue;
        standing = s;
        for (f = 0; f < 6; f++)
            for (g = 0; g < 6; g++) {
                if (f == g || !((have >> f) & 1) || !((have >> g) & 1)) continue;
                if (trio && (!pool_ok(0, f) || !pool_ok(2, g))) continue;
                field[0] = f; field[2] = g;
                one(have, 0); one(have, 2);
            }
    }
}
int main(void)
{
    int h, g;
    for (h = 1; h <= 3; h++)
        for (g = 1; g <= 3; g++)
            all(((1 << h) - 1) | (((1 << g) - 1) << 3));
    trio = 1;
    for (h = 0; h < 3; h++) {
        reserve_for = h == 2 ? 3 : h; /* nobody, battler 0, battler 2 */
        all(0x3f);
    }
    printf("%d screens, %d wrong\\n", screens, bad);
    return bad != 0;
}
`.replace('static void all(int have)', `/* the trio's fighters stand on their own two, or on the reserve's once claimed */
static int pool_ok(int b, int i) { return ((b ? 0x18 : 0x03) >> i) & 1 || (reserve_for == b + 1 && ((0x24 >> i) & 1)); }
static void all(int have)`);

for (const [name, cfru] of [['FireRed, LeafGreen, Emerald', false], ['Radical Red', true]])
  test(`every party screen of a pair battle lists its slots right (${name})`, () => {
    const dir = mkdtempSync(join(tmpdir(), 'pair-order-'));
    try {
      writeFileSync(join(dir, 'o.c'), program(cfru));
      execFileSync('cc', ['-O1', '-o', join(dir, 'o'), join(dir, 'o.c')], { stdio: 'pipe' });
      let out;
      try { out = execFileSync(join(dir, 'o'), { encoding: 'utf8' }); } catch (e) { assert.fail(e.stdout || String(e)); }
      assert.match(out, /^[1-9]\d+ screens, 0 wrong$/m);
    } finally { rmSync(dir, { recursive: true, force: true }); }
  });
