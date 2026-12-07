// SPDX-License-Identifier: GPL-3.0-or-later

// Probe: does own_text_speed / own_text_auto change what a real game does? A field
// message (an in-memory script, the same kind of text box an NPC or sign opens: message, waitmessage, waitbuttonpress) is printed
// with each rule value; the probe counts frames until the printer waits for a press, and for the auto advance the frames until the
// box closes with no press. Records: whichever COOP_ROM / COOP_PATCH names. Shots: AUD_SHOTS=<dir> (outside the repo).
import { join } from 'node:path';
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { sym, REC } from '../lib/addr.mjs';
import { A } from '../lib/game.mjs';
import { ensureStates } from '../lib/boot.mjs';

const states = await ensureStates();
const SHOTS = process.env.AUD_SHOTS;
const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });

// field message: `n` letters, a space every 5th (two lines); ends with waitbuttonpress then closes
async function say(e, n) {
  const text = []; for (let i = 0; i < n; i++) text.push(i % 5 === 4 ? 0 : 0xD5 + (i % 20)); text.push(0xFF);
  await e.lua(`local mb = require("lib.mailbox"); local base = mb.ADDR + mb.OFF.FOLLOW
    local txt = base + 16
    local b = string.pack("<BI4BBBB", 0x67, txt, 0x66, 0x6D, 0x68, 0x02)
    local t = {${text.join(',')}}
    for k = 1, #b do coop.client.env.mem.write8(base + k - 1, b:byte(k)) end
    for k = 1, #t do coop.client.env.mem.write8(txt + k - 1, t[k]) end
    coop.client.box:send({ cmd = mb.CMD.SCENE, go = base }); return "ok"`);
}
const rule = (e, k, v) => e.lua(`return tostring((coop.client:set_rule("${k}", ${typeof v === 'string' ? `"${v}"` : v})))`);
const P = sym('sTextPrinters');
const out = {};
try {
  await d.connect(); await d.step(60);
  const e = d.A;
  const sb2 = async () => e.r32(A.gSaveBlock2Ptr);
  const idle = async () => { for (let k = 0; k < 400; k++) { if ((await e.r8(P + 0x1b)) === 0 && (await e.r8(sym('sGlobalScriptContextStatus'))) !== 1) return k; await d.step(4); } return -1; };
  // 1) print time per text speed
  for (const v of ['slow', 'mid', 'fast', 'option']) {
    await rule(e, 'own_text_speed', v); await d.step(20);
    const byte = (await e.r8((await sb2()) + 0x14)) & 7;
    await say(e, 60);
    let first = -1, done = -1;
    for (let f = 0; f < 900; f++) {
      await d.step(1);
      const act = await e.r8(P + 0x1b), st = await e.r8(P + 0x1c);
      if (first < 0 && act) first = f;
      if (SHOTS && f === 40) await e.shot(join(SHOTS, `own_text_speed-${REC.id}-${v}-at40.png`)); // 40 frames into the print
      if (first >= 0 && !act) { done = f; if (SHOTS && f < 40) await d.step(8), await e.shot(join(SHOTS, `own_text_speed-${REC.id}-${v}-at40.png`)); break; } // the printer is idle again: the whole text is printed
    }
    out[`speed:${v}`] = { byte, frames: done - first };
    // close the box
    for (let k = 0; k < 6; k++) { await e.keys(KEY.A); await d.step(4); await e.keys(0); await d.step(24); }
    await d.step(60);
  }
  // 2) auto advance: rule seconds; box waits; count frames until it is gone without a press
  await rule(e, 'own_text_speed', 'fast');
  for (const secs of [0, 2]) {
    await rule(e, 'own_text_auto', secs); await d.step(20);
    await say(e, 20);
    let waiting = -1, closed = -1, started = false;
    for (let f = 0; f < 700; f++) {
      await d.step(1);
      const act = await e.r8(P + 0x1b);
      if (act) started = true;
      if (waiting < 0 && started && !act) { waiting = f; if (SHOTS) await d.step(8), await e.shot(join(SHOTS, `own_text_auto-${REC.id}-${secs ? 'on' : 'off'}.png`)); }
      if (waiting >= 0 && (await e.r8(sym('sGlobalScriptContextStatus'))) === 2) { closed = f; if (SHOTS) { await d.step(10); await e.shot(join(SHOTS, `own_text_auto-${REC.id}-${secs ? 'on' : 'off'}-after.png`)); } break; }
    }
    out[`auto:${secs}`] = { waiting, closed, frames: closed < 0 ? 'never (700)' : closed - waiting };
    for (let k = 0; k < 6; k++) { await e.keys(KEY.A); await d.step(4); await e.keys(0); await d.step(24); }
    await d.step(60);
  }
} finally { await d.close(); }
console.log(REC.id, JSON.stringify(out));
