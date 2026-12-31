// SPDX-License-Identifier: GPL-3.0-or-later

/* coophost: minimal windowless host of libmgba 0.10.5 (test bench).
 * It loads a read-only ROM, enables mGBA's Lua scripting engine (the same API as Tools > Scripting:
 * emu, callbacks, console, socket) and is controlled over stdin, one command per line. Replies go out over stdout:
 *   =OK <data>  /  =ERR <reason>   (one per command)      LOG <text>  (console:log and game notices)
 * Commands: frames N [PORT:BYTES ...] | keys HEX | r8/r16/r32 HEXADDR | rr HEXADDR N | w8/w16/w32 HEXADDR HEXVAL | save PATH | load PATH
 *          shot PATH | luaf PATH | reset | nodelay | quit
 * Usage: coophost <rom> <savefile> [script.lua ...]   (the .sav goes to the given path, never next to the ROM)
 *        <rom> = "-": the ROM image comes over stdin before the first command, as one line "<size in bytes>\n" and then
 *        the bytes (a ROM hack, patched in memory by harness/lib/emu.mjs: the patched image is never written to disk)
 * No throttling or audio: it runs as fast as the CPU allows. */
#include <fcntl.h>
#ifdef _WIN32
#include <io.h>
#else
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <signal.h>
#include <sys/socket.h>
#include <time.h>
#endif
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <mgba/core/blip_buf.h>
#include <mgba/core/core.h>
#include <mgba/core/log.h>
#include <mgba/core/scripting.h>
#include <mgba/core/serialize.h>
#include <mgba/internal/arm/arm.h>
#include <mgba/script/context.h>
#include <mgba-util/socket.h>
#include <mgba-util/table.h>
#include <mgba-util/vfs.h>

static struct mCore* core;
static struct mScriptContext ctx;
static int debug_logs;
static const char* save_path;

/* The first jump to an invalid address, before the game runs any garbage: <savefile>.crash holds the registers and the stack as
 * text, <savefile>.crash.mem the 32 KiB of IWRAM and the 256 KiB of EWRAM. A state saved later is worth nothing: the processor
 * runs through garbage until the game starts again and clears its memory. */
static void crash_dump(void) {
	char path[4096];
	if (!core || !core->cpu || !save_path) return;
	struct ARMCore* c = core->cpu;
	snprintf(path, sizeof(path), "%s.crash", save_path);
	FILE* f = fopen(path, "w");
	if (f) {
		fprintf(f, "frame %u cpsr %08x spsr %08x\n", core->frameCounter(core), (uint32_t) c->cpsr.packed, (uint32_t) c->spsr.packed);
		for (int i = 0; i < 16; i++) fprintf(f, "r%d %08x\n", i, (uint32_t) c->gprs[i]);
		uint32_t sp = (uint32_t) c->gprs[13] & ~3u;
		fprintf(f, "stack");
		if (sp >> 24 == 3) for (int i = 0; i < 256 && (sp & 0x7FFF) + 4 * i < 0x8000; i++) fprintf(f, " %08x", core->busRead32(core, sp + 4 * i));
		fputc('\n', f);
		fclose(f);
	}
	snprintf(path, sizeof(path), "%s.crash.mem", save_path);
	if ((f = fopen(path, "wb"))) {
		for (uint32_t a = 0x03000000u; a < 0x03008000u; a++) fputc(core->busRead8(core, a), f);
		for (uint32_t a = 0x02000000u; a < 0x02040000u; a++) fputc(core->busRead8(core, a), f);
		fclose(f);
	}
}

static void host_log(struct mLogger* l, int category, enum mLogLevel level, const char* fmt, va_list args) {
	(void) l;
	int is_script = category == _mLOG_CAT_SCRIPT;
	if (!is_script && !debug_logs && !(level & (mLOG_FATAL | mLOG_ERROR))) {
		return;
	}
	/* once a game runs off the rails mGBA logs "Jumped to invalid address" on every instruction it tries (about 370,000 lines a
	 * second in a link-battle scenario, which kept Node at 100% and the run from ending): the first one is printed, which is
	 * what the bench reads (Emu.crashed), the repeats are not */
	static int jumped;
	if (!is_script && strncmp(fmt, "Jumped to invalid address", 25) == 0) {
		if (jumped++) return;
		crash_dump();
	}
	/* the whole line, however long: a fixed 4096-byte buffer cut a Lua result of about 4080 characters (Elite
	 * Redux's bag as hex) at a length that depended on the digits of the eval's number */
	char small[4096];
	char* line = small;
	va_list again;
	va_copy(again, args);
	int n = vsnprintf(small, sizeof(small), fmt, args);
	if (n >= (int) sizeof(small) && (line = malloc((size_t) n + 1)) != NULL) {
		vsnprintf(line, (size_t) n + 1, fmt, again);
	} else if (!line) {
		line = small;
	}
	va_end(again);
	for (char* p = line; *p; p++) {
		if (*p == '\n' || *p == '\r') *p = ' ';
	}
	printf("LOG %s%s\n", is_script ? "" : "[mgba] ", line);
	fflush(stdout);
	if (line != small) free(line);
}
static struct mLogger logger = { .log = host_log, .filter = NULL };

/* console:createBuffer: the game's texts already also come out through console:log, the buffer does nothing */
static void tb_init(struct mScriptTextBuffer* b, const char* n) { (void) b; (void) n; }
static void tb_deinit(struct mScriptTextBuffer* b) { free(b); }
static void tb_setName(struct mScriptTextBuffer* b, const char* t) { (void) b; (void) t; }
static uint32_t tb_get(const struct mScriptTextBuffer* b) { (void) b; return 0; }
static uint32_t tb_size(const struct mScriptTextBuffer* b) { (void) b; return 80; }
static void tb_print(struct mScriptTextBuffer* b, const char* t) { (void) b; (void) t; }
static void tb_clear(struct mScriptTextBuffer* b) { (void) b; }
static void tb_setSize(struct mScriptTextBuffer* b, uint32_t c, uint32_t r) { (void) b; (void) c; (void) r; }
static void tb_move(struct mScriptTextBuffer* b, uint32_t x, uint32_t y) { (void) b; (void) x; (void) y; }
static void tb_adv(struct mScriptTextBuffer* b, int32_t a) { (void) b; (void) a; }
static struct mScriptTextBuffer* tb_factory(void* c) {
	(void) c;
	struct mScriptTextBuffer* b = calloc(1, sizeof(*b));
	b->init = tb_init; b->deinit = tb_deinit; b->setName = tb_setName;
	b->getX = tb_get; b->getY = tb_get; b->cols = tb_size; b->rows = tb_size;
	b->print = tb_print; b->clear = tb_clear; b->setSize = tb_setSize; b->moveCursor = tb_move; b->advance = tb_adv;
	return b;
}

#define CB(NAME) static void cb_##NAME(void* c) { (void) c; mScriptContextTriggerCallback(&ctx, #NAME); }
CB(frame) CB(crashed) CB(sleep) CB(stop) CB(keysRead) CB(savedataUpdated) CB(alarm)

static void reply_ok(const char* fmt, ...) {
	va_list a;
	va_start(a, fmt);
	fputs("=OK", stdout);
	if (fmt && *fmt) { fputc(' ', stdout); vprintf(fmt, a); }
	fputc('\n', stdout);
	fflush(stdout);
	va_end(a);
}
static void reply_err(const char* msg) { printf("=ERR %s\n", msg); fflush(stdout); }

/* mScriptContextLoadFile only loads: as with Tools > Scripting, run must be called too.
 * The bench's eval files (eval-N.lua in the instance folder) are loaded under a "*" name, as the app's chunks are
 * (portal/src/mgba_core.cpp run_lua): mGBA 0.10.5 replaces the global require with one that resolves next to the last file
 * loaded from a folder, so an eval loaded as a file would leave the running client unable to require a module it had not
 * loaded yet (achievement-save-facts). */
static struct mScriptEngineContext* lua_engine;
static int load_script(const char* path) {
	struct VFile* vf = VFileOpen(path, O_RDONLY);
	if (!vf) { printf("LOG [host] cannot open %s\n", path); return 0; }
	const char* base = strrchr(path, '/');
	const char* name = strncmp(base ? base + 1 : path, "eval-", 5) == 0 ? "*eval" : path;
	int ok = lua_engine->load(lua_engine, name, vf) && lua_engine->run(lua_engine);
	vf->close(vf);
	if (!ok) {
		const char* e = lua_engine->getError ? lua_engine->getError(lua_engine) : NULL;
		printf("LOG [host] Lua error in %s: %s\n", path, e ? e : "?");
		fflush(stdout);
	}
	return ok;
}

/* "nodelay": from then on, after a command that may run Lua (frames, luaf, load, reset) and before its
 * reply, every TCP socket of this process gets TCP_NODELAY, which also sends at once what Nagle still held. The game's sockets
 * (mGBA's Lua socket API) keep Nagle on: a small write made while an earlier one is not acknowledged waits for the ACK, and the
 * bench's relay acknowledges late (Linux's delayed ACK, 40 ms or more) because it also writes on that connection. 40 ms are 2-3
 * frames at the real 60 fps, but dozens at the bench's speed, so without this a message reaches the partner a number of frames
 * later that depends on the wall clock (intro-lockstep's fast text, dialogue-modes's waiting boxes). With it, what a game wrote in a command is on its
 * way before the reply, and the harness's Duo.settle drains it before the next chunk. */
static int nodelay;
static void push_sockets(void) {
#ifndef _WIN32
	if (!nodelay) return;
	int one = 1;
	for (int fd = 3; fd < 256; fd++) setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one)); /* fails for anything else */
#endif
}

/* Byte counts: "frames N PORT:BYTES ..." first waits until the game's socket on local port PORT has
 * received BYTES in all (what the bench's proxy wrote to it; up to 2 s, then " late=K" in the reply), and the reply lists
 * " PORT:BYTES" for every TCP socket of the game that wrote anything: every byte it ever wrote, sent or still queued. A loaded
 * kernel can hand loopback bytes over milliseconds late; with both counts the harness waits for the bytes themselves, so what a
 * game reads on a frame and what reaches the proxy after a chunk never depends on the wall clock. */
#ifndef _WIN32
static int sock_port(int fd) {
	struct sockaddr_in a;
	socklen_t l = sizeof(a);
	if (getsockname(fd, (struct sockaddr*) &a, &l) || a.sin_family != AF_INET) return 0;
	return ntohs(a.sin_port);
}
static int sock_bytes(int fd, unsigned long long* wrote, unsigned long long* got) {
	struct tcp_info ti;
	socklen_t l = sizeof(ti);
	memset(&ti, 0, sizeof(ti));
	if (getsockopt(fd, IPPROTO_TCP, TCP_INFO, &ti, &l) || ti.tcpi_state == TCP_LISTEN) return 0;
	*wrote = ti.tcpi_bytes_sent - ti.tcpi_bytes_retrans + ti.tcpi_notsent_bytes; /* data bytes only: no SYN or FIN */
	*got = ti.tcpi_bytes_received;
	return 1;
}
static int wait_received(const char* spec) {
	unsigned port;
	unsigned long long need, w, g;
	int used, late = 0;
	while (sscanf(spec, " %u:%llu%n", &port, &need, &used) == 2) {
		spec += used;
		for (int fd = 3; fd < 256; fd++) {
			if (sock_port(fd) != (int) port || !sock_bytes(fd, &w, &g)) continue;
			for (int i = 0; i < 100000 && g < need && sock_bytes(fd, &w, &g); i++) {
				struct timespec t = { 0, 20000 };
				nanosleep(&t, NULL);
			}
			if (g < need) late++;
			break;
		}
	}
	return late;
}
static void put_written(void) {
	unsigned long long w, g;
	for (int fd = 3; fd < 256; fd++) {
		int port = sock_port(fd);
		if (port && sock_bytes(fd, &w, &g) && w > 0) printf(" %d:%llu", port, w);
	}
}
#endif

static void run_frames(long n) {
	for (long i = 0; i < n; i++) {
		core->runFrame(core);
		blip_clear(core->getAudioChannel(core, 0)); /* nobody listens to the audio: do not let it accumulate */
		blip_clear(core->getAudioChannel(core, 1));
	}
	push_sockets();
}

static void handle(char* line) {
	unsigned long x, y;
	long n;
	struct VFile* vf;
	int used = 0;
	if (sscanf(line, "frames %ld%n", &n, &used) == 1) {
#ifndef _WIN32
		if (nodelay) {
			int late = wait_received(line + used);
			run_frames(n);
			printf("=OK %ld", n);
			put_written();
			if (late) printf(" late=%d", late);
			fputc('\n', stdout);
			fflush(stdout);
			return;
		}
#endif
		run_frames(n);
		reply_ok("%ld", n);
	}
	else if (sscanf(line, "keys %lx", &x) == 1) { core->setKeys(core, (uint32_t) x); reply_ok(""); }
	else if (sscanf(line, "r8 %lx", &x) == 1) reply_ok("%u", core->busRead8(core, (uint32_t) x));
	else if (sscanf(line, "r16 %lx", &x) == 1) reply_ok("%u", core->busRead16(core, (uint32_t) x));
	else if (sscanf(line, "r32 %lx", &x) == 1) reply_ok("%u", core->busRead32(core, (uint32_t) x));
	else if (sscanf(line, "rr %lx %ld", &x, &n) == 2) {
		fputs("=OK ", stdout);
		for (long i = 0; i < n; i++) printf("%02x", core->busRead8(core, (uint32_t) (x + i)));
		fputc('\n', stdout);
		fflush(stdout);
	}
	else if (sscanf(line, "w8 %lx %lx", &x, &y) == 2) { core->busWrite8(core, (uint32_t) x, (uint8_t) y); reply_ok(""); }
	else if (sscanf(line, "w16 %lx %lx", &x, &y) == 2) { core->busWrite16(core, (uint32_t) x, (uint16_t) y); reply_ok(""); }
	else if (sscanf(line, "w32 %lx %lx", &x, &y) == 2) { core->busWrite32(core, (uint32_t) x, (uint32_t) y); reply_ok(""); }
	else if (!strncmp(line, "save ", 5)) {
		vf = VFileOpen(line + 5, O_CREAT | O_TRUNC | O_RDWR);
		if (!vf) reply_err("could not open the state");
		else { int ok = mCoreSaveStateNamed(core, vf, SAVESTATE_ALL); vf->close(vf); ok ? reply_ok("") : reply_err("save fallo"); }
	}
	else if (!strncmp(line, "load ", 5)) {
		vf = VFileOpen(line + 5, O_RDONLY);
		if (!vf) reply_err("could not open the state");
		else {
			int ok = mCoreLoadStateNamed(core, vf, SAVESTATE_SCREENSHOT | SAVESTATE_SAVEDATA | SAVESTATE_CHEATS | SAVESTATE_RTC);
			vf->close(vf);
			push_sockets();
			ok ? reply_ok("") : reply_err("load fallo");
		}
	}
	else if (!strncmp(line, "shot ", 5)) {
		vf = VFileOpen(line + 5, O_CREAT | O_TRUNC | O_WRONLY);
		if (!vf) reply_err("could not open the screenshot");
		else { int ok = mCoreTakeScreenshotVF(core, vf); vf->close(vf); ok ? reply_ok("") : reply_err("shot fallo"); }
	}
	else if (!strncmp(line, "luaf ", 5)) {
		int ok = load_script(line + 5);
		push_sockets();
		ok ? reply_ok("") : reply_err("lua: error loading or running (see LOG)");
	}
	else if (!strcmp(line, "reset")) { core->reset(core); mScriptContextTriggerCallback(&ctx, "reset"); push_sockets(); reply_ok(""); }
#ifndef _WIN32
	else if (!strcmp(line, "nodelay")) { nodelay = 1; push_sockets(); reply_ok("netbytes"); }
#endif
	else reply_err("orden desconocida");
}

/* "-" as the ROM: "<size>\n" then <size> bytes over stdin, kept in memory (VFileMemChunk copies them). NULL on a short read. */
static struct VFile* rom_from_stdin(void) {
#ifdef _WIN32
	_setmode(_fileno(stdin), _O_BINARY); /* the bytes must arrive untouched; the command lines strip a \r anyway */
#endif
	char head[32];
	if (!fgets(head, sizeof(head), stdin)) return NULL;
	long size = strtol(head, NULL, 10);
	if (size <= 0 || size > 0x2000000) return NULL; /* 32 MiB, the largest GBA cartridge */
	unsigned char* buf = malloc((size_t) size);
	if (!buf) return NULL;
	size_t got = 0;
	while (got < (size_t) size) {
		size_t n = fread(buf + got, 1, (size_t) size - got, stdin);
		if (!n) break;
		got += n;
	}
	struct VFile* vf = got == (size_t) size ? VFileMemChunk(buf, (size_t) size) : NULL;
	free(buf);
	return vf;
}

int main(int argc, char** argv) {
	if (argc < 3) { fprintf(stderr, "uso: coophost <rom> <savefile> [script.lua ...]\n"); return 2; }
#ifdef _WIN32
	_setmode(_fileno(stdout), _O_BINARY);
#else
	signal(SIGPIPE, SIG_IGN); /* POSIX: a write to a socket the peer closed must fail with EPIPE, as on Windows, not kill the host */
#endif
	debug_logs = getenv("COOP_HOST_DEBUG") != NULL;
	SocketSubsystemInit(); /* Windows: WSAStartup, without it Lua's sockets fail (error 10093) */
	mLogSetDefaultLogger(&logger);

	struct VFile* rom_vf = NULL;
	if (!strcmp(argv[1], "-")) {
		rom_vf = rom_from_stdin();
		if (!rom_vf) { reply_err("could not read the ROM image from stdin"); return 1; }
		core = mCoreFindVF(rom_vf);
	} else {
		core = mCoreFind(argv[1]);
	}
	if (!core) { reply_err("ROM not recognised"); return 1; }
	core->init(core);
	mCoreInitConfig(core, NULL);
	unsigned w, h;
	core->desiredVideoDimensions(core, &w, &h);
	color_t* video = calloc((size_t) w * h, sizeof(color_t));
	core->setVideoBuffer(core, video, w);
	core->setAudioBufferSize(core, 1024);
	if (rom_vf ? !core->loadROM(core, rom_vf) : !mCoreLoadFile(core, argv[1])) { reply_err("could not load the ROM"); return 1; }
	save_path = argv[2];
	struct VFile* sav = VFileOpen(argv[2], O_CREAT | O_RDWR);
	if (!sav || !core->loadSave(core, sav)) { reply_err("could not open the .sav"); return 1; }

	mScriptContextInit(&ctx);
	mScriptContextAttachStdlib(&ctx);
	mScriptContextAttachSocket(&ctx);
	mScriptContextRegisterEngines(&ctx);
	lua_engine = HashTableLookup(&ctx.engines, "lua");
	if (!lua_engine) { reply_err("Lua engine not available"); return 1; }
	mScriptContextAttachLogger(&ctx, &logger);
	mScriptContextSetTextBufferFactory(&ctx, tb_factory, NULL);

	core->reset(core);
	mScriptContextAttachCore(&ctx, core);
	struct mCoreCallbacks cbs = {
		.videoFrameEnded = cb_frame, .coreCrashed = cb_crashed, .sleep = cb_sleep, .shutdown = cb_stop,
		.keysRead = cb_keysRead, .savedataUpdated = cb_savedataUpdated, .alarm = cb_alarm, .context = NULL,
	};
	core->addCoreCallbacks(core, &cbs);
	mScriptContextTriggerCallback(&ctx, "start");
	mScriptContextTriggerCallback(&ctx, "reset");

	for (int i = 3; i < argc; i++) {
		if (!load_script(argv[i])) { reply_err("could not load the script"); return 1; }
	}
	reply_ok("ready %ux%u", w, h);

	char line[8192];
	while (fgets(line, sizeof(line), stdin)) {
		size_t len = strlen(line);
		while (len && (line[len - 1] == '\n' || line[len - 1] == '\r')) line[--len] = 0;
		if (!len) continue;
		if (!strcmp(line, "quit")) break;
		handle(line);
	}
	mScriptContextTriggerCallback(&ctx, "shutdown");
	mScriptContextDeinit(&ctx);
	core->unloadROM(core);
	mCoreConfigDeinit(&core->config);
	core->deinit(core);
	reply_ok("adios");
	return 0;
}

#ifdef _WIN32
/* No shell32/ole32/shlwapi: libmgba's config code (src/core/config.c) calls SHGetKnownFolderPath, CoTaskMemFree and PathRemoveFileSpecW,
 * and loading shell32 pulls user32 and gdi32 into every emulator process. A process that loads user32 takes a slice of the session's
 * desktop heap; with several networks at once (two emulators each) on a non-interactive desktop the heap can run out and the loader
 * kills new processes with 0xC0000142. The host never asks for a config folder (mCoreInitConfig(core, NULL)),
 * so these are never called; defining them here (and leaving -lole32 -lshell32 -lshlwapi off the link line, harness/build.sh) keeps the linker from importing them, and the program ends up importing only kernel32,
 * msvcrt and ws2_32. */
long SHGetKnownFolderPath(const void* id, unsigned long flags, void* token, wchar_t** out) {
	(void) id; (void) flags; (void) token;
	*out = L".";
	return 0;
}
void CoTaskMemFree(void* p) { (void) p; }
int PathRemoveFileSpecW(wchar_t* path) {
	wchar_t* cut = NULL;
	for (wchar_t* p = path; *p; p++) if (*p == (wchar_t) 92 || *p == L'/') cut = p;
	if (!cut) return 0;
	*cut = 0;
	return 1;
}
/* the headers declare some of them dllimport: those calls go through the __imp_ pointers */
void* __imp_SHGetKnownFolderPath = (void*) SHGetKnownFolderPath;
void* __imp_CoTaskMemFree = (void*) CoTaskMemFree;
void* __imp_PathRemoveFileSpecW = (void*) PathRemoveFileSpecW;
#endif
