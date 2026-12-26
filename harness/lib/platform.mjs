// SPDX-License-Identifier: GPL-3.0-or-later

// Per-platform lookups shared by the bench, the portal check and the tools (one place, no copies).
import { join, delimiter, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { existsSync, mkdirSync, mkdtempSync, rmSync, statSync, statfsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { spawnSync } from 'node:child_process';
import { defaultRom } from '../../tools/local-paths.mjs';

// The windowless host binary: coophost.exe on Windows (MSYS2 build), coophost elsewhere (native build, harness/build.sh).
export const HOST_NAME = process.platform === 'win32' ? 'coophost.exe' : 'coophost';

// Default ROM when COOP_ROM is not set: this machine's paths.conf (tools/local-paths.mjs), else a neutral folder in the home.
export const DEFAULT_ROM = defaultRom();

// A fresh worktree has no portal extension (.so), no bench host (coophost) and no import cache, so a portal test run on its own
// (node --test on one portal test file) used to fail on setup. tools/gate-prep.sh builds what is missing (it prints nothing and takes
// well under a second when everything is there). Parallel test files take turns on one lock so only the first one builds.
// Skipped on Windows, with GATE_PREP=0, and when check.sh already prepared this worktree (GATE_PREPPED=1). Throws when it cannot.
let prepared = false;
export function ensureWorktreePrepared() {
  if (prepared) return;
  prepared = true;
  if (process.platform !== 'linux' || process.env.GATE_PREP === '0' || process.env.GATE_PREPPED === '1') return;
  const root = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
  if (!existsSync(join(root, 'tools', 'gate-prep.sh'))) return;
  mkdirSync(join(root, '.local'), { recursive: true });
  const lock = join(root, '.local', 'test-prep.lock');
  const r = spawnSync('flock', [lock, 'sh', join(root, 'tools', 'gate-prep.sh')], { encoding: 'utf8', windowsHide: true, maxBuffer: 1 << 24 });
  if (r.error && r.error.code === 'ENOENT') { // no flock: run it unserialised
    const r2 = spawnSync('sh', [join(root, 'tools', 'gate-prep.sh')], { encoding: 'utf8', windowsHide: true, maxBuffer: 1 << 24 });
    if (r2.status !== 0) throw new Error(`worktree preparation failed (sh tools/gate-prep.sh):\n${r2.stdout}${r2.stderr}`);
    return;
  }
  if (r.status !== 0) throw new Error(`worktree preparation failed (sh tools/gate-prep.sh):\n${r.stdout}${r.stderr}`);
}

// Godot (console build): $GODOT, else `godot` on the PATH, else the Windows WinGet install.
// Under `node --test` the worktree is prepared first (every Godot-driving test asks for the binary at load time).
export function findGodot() {
  if (process.env.NODE_TEST_CONTEXT) ensureWorktreePrepared();
  if (process.env.GODOT) return process.env.GODOT;
  const exts = process.platform === 'win32' ? ['.exe', '.cmd', ''] : [''];
  for (const dir of (process.env.PATH ?? '').split(delimiter)) {
    for (const ext of exts) { const p = join(dir, `godot${ext}`); if (dir && existsSync(p)) return p; }
  }
  return join(process.env.LOCALAPPDATA ?? '', 'Microsoft', 'WinGet', 'Packages',
    'GodotEngine.GodotEngine_Microsoft.Winget.Source_8wekyb3d8bbwe', 'Godot_v4.7.2-stable_win64_console.exe');
}

// Only the desktop library for this process can run the checks (portal/project/mgba.gdextension).
// Return a test skip reason, or false if the host library is present.
export function portalExtensionProblem(project, platform = process.platform, arch = process.arch) {
  const name = {
    'linux-x64': 'libmgba_godot.linux.template_release.x86_64.so',
    'win32-x64': 'libmgba_godot.windows.template_release.x86_64.dll',
    'darwin-arm64': 'libmgba_godot.macos.template_release.arm64.dylib',
  }[`${platform}-${arch}`];
  if (!name) return `unsupported portal extension host: ${platform}/${arch}`;
  const file = join(project, 'bin', name);
  return statSync(file, { throwIfNoEntry: false })?.isFile() ? false : `missing extension: ${file} (run sh portal/build.sh)`;
}

// On macOS Godot uses Application Support via Foundation, not XDG_DATA_HOME.
// Override the home only in the child so the harness still resolves the user's configured paths.
export function godotHome(data, platform = process.platform) {
  if (platform !== 'darwin') return {};
  mkdirSync(join(data, 'Library', 'Application Support'), { recursive: true });
  return { HOME: data, CFFIXED_USER_HOME: data };
}

// A private Godot user:// for one headless check. Godot resolves user:// from XDG_DATA_HOME (Linux), APPDATA (Windows) or the home (macOS)
// and the portal config from COOP_PORTAL_CFG; without them every check writes to the real shared folder, so two test files (or two
// runs, or two worktrees) running at once overwrite each other's saves, settings and slot files. Call cleanup() in test.after.
export function scratchEnv(prefix, platform = process.platform) {
  const tmp = mkdtempSync(join(tmpdir(), `${prefix}-`));
  const data = join(tmp, 'data');
  mkdirSync(data, { recursive: true });
  return {
    env: { ...process.env, ...godotHome(data, platform), XDG_DATA_HOME: data, APPDATA: data, COOP_PORTAL_CFG: join(tmp, 'portal.cfg') },
    cleanup: () => rmSync(tmp, { recursive: true, force: true }),
  };
}

// A free TCP port, found by binding port 0 and closing it (synchronous: the tests spawn Godot with spawnSync). Two test files running at once
// each ask for their own, so the Local game's relay (COOP_LOCAL_PORT) and the phone servers (COOP_PHONE_PORT_BASE, seat n = base + n) never
// meet. The window between closing and the check binding is tiny; the base also leaves room for the seats above it.
export function freePort() {
  const r = spawnSync(process.execPath, ['-e', "const s=require('net').createServer();s.listen(0,'0.0.0.0',()=>{console.log(s.address().port);s.close()})"], { encoding: 'utf8', windowsHide: true });
  const port = Number.parseInt(r.stdout, 10);
  if (!(port > 0)) throw new Error(`no free port: ${r.stderr}`);
  return port;
}

// The env that gives one Godot check its own relay port and phone port base.
// The phone server of seat n listens on base + n, so the base is a block of 48 ports (check_phone uses seat 40) that all bound free a moment ago.
export function freeBlock(size = 48) {
  const script = `const net=require('net');const size=${size};
    const free=(p)=>new Promise((ok)=>{const s=net.createServer();s.once('error',()=>ok(false));s.listen(p,'0.0.0.0',()=>s.close(()=>ok(true)))});
    (async()=>{for(let i=0;i<200;i++){const b=10000+Math.floor(Math.random()*(32000-10000-size));let all=true;for(let k=0;k<size;k++)if(!await free(b+k)){all=false;break}if(all){console.log(b);return}}process.exit(1)})()`;
  const r = spawnSync(process.execPath, ['-e', script], { encoding: 'utf8', windowsHide: true });
  const base = Number.parseInt(r.stdout, 10);
  if (!(base > 0)) throw new Error(`no free port block: ${r.stderr}`);
  return base;
}

// One block below the ephemeral ranges (Linux 32768+, Windows 49152+). A port bound 0 is ephemeral, and on a loaded machine an
// outgoing connection took it before Godot listened ("port_busy"). Seats use base..base+47, the relay base+48.
export function ownPorts() {
  const base = freeBlock(49);
  return { COOP_LOCAL_PORT: String(base + 48), COOP_PHONE_PORT_BASE: String(base) };
}

// For Playwright's `ignoreDefaultArgs`. It starts Chromium with --disable-dev-shm-usage, which puts the memory its processes share in the
// temporary folder; when that folder is full, or its quota is spent, a page dies half way ("Page crashed", or a navigation that never
// arrives). /dev/shm is made for it: drop the option when there is room there.
export function sharedMemoryArgs() {
  try {
    const { bavail, bsize } = statfsSync('/dev/shm');
    if (bavail * bsize > 512 * 1024 * 1024) return ['--disable-dev-shm-usage'];
  } catch { /* no /dev/shm on this system */ }
  return [];
}
