// SPDX-License-Identifier: GPL-3.0-or-later

// MgbaCore: libmgba 0.10.5 inside Godot 4 (GDExtension). One emulated GBA with mGBA's own Lua scripting context
// (emu, callbacks, console, socket), so the existing client (lua/coop_main.lua) and its Thumb stub run unchanged.
// The same embedding as the test bench's host (harness/host/coophost.c), driven from GDScript instead of stdin.
// The ROM is opened read-only and never written; the battery save goes to the path the caller gives.
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

#include <csignal>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

#include <mgba/core/blip_buf.h>
#include <mgba/core/core.h>
#include <mgba/core/log.h>
#include <mgba/core/scripting.h>
#include <mgba/internal/gba/gba.h>
#include <mgba/internal/gba/savedata.h>
#include <mgba/script/context.h>
#include <mgba-util/socket.h>
#include <mgba-util/table.h>
#include <mgba-util/vfs.h>

#include "game_clip.h"

extern "C" bool coopSyncFile(const char *path);
extern "C" const struct mScriptValue coopSyncFile_Binding;
void register_voice_classes(); // voice_codec.cpp
void register_voice_crypto_classes(); // voice_crypto.cpp 
void register_voice_echo_classes(); // voice_echo.cpp

using namespace godot;

static const int AUDIO_RATE = 44100;
static const int AUDIO_CHUNK = 2048;

// "Save a clip": the frames MgbaCore::clip_take() hands over. encode() may be called from a worker thread.
class ClipShot : public RefCounted {
	GDCLASS(ClipShot, RefCounted)

protected:
	static void _bind_methods() {
		ClassDB::bind_method(D_METHOD("encode", "scale"), &ClipShot::encode);
		ClassDB::bind_method(D_METHOD("get_frame_count"), &ClipShot::get_frame_count);
	}

public:
	coop_clip::Clip clip;

	int get_frame_count() const { return (int)clip.frames.size(); }

	PackedByteArray encode(int scale) const {
		std::vector<uint8_t> gif = clip.encode(scale);
		PackedByteArray out;
		out.resize((int64_t)gif.size());
		if (!gif.empty()) {
			memcpy(out.ptrw(), gif.data(), gif.size());
		}
		return out;
	}
};

class MgbaCore : public RefCounted {
	GDCLASS(MgbaCore, RefCounted)

	mCore *core = nullptr;
	mScriptContext ctx{};
	bool ctx_ready = false;
	mScriptEngineContext *lua = nullptr;
	bool runner_loaded = false; // run_lua's runner is the engine's current chunk
	std::vector<color_t> video;
	coop_clip::Ring ring; // the last seconds of the picture, empty while clips are off
	unsigned width = 0, height = 0;
	PackedStringArray logs;
	mCoreCallbacks cbs{};
	std::vector<uint8_t> rom_mem; // load_rom_bytes: the ROM image lives only here, in memory, for as long as the core runs

	bool fatal_seen = false; // once per run: mGBA's FATAL lines repeat (see on_log); per instance, so one core's FATAL never hides the other's

	// mGBA's engine log (not the scripts') goes to one process-wide logger, so it is routed to the core that is running right now:
	// `live` is set around every call that can run mGBA code (the Scope below); all of it happens on the main thread.
	// Each core's scripting context has its own mLogger instead (CoreLogger), which carries a back-pointer to its core.
	struct CoreLogger {
		mLogger base;
		MgbaCore *owner;
	};
	CoreLogger own_logger{};

public:
	static MgbaCore *live;
	static mLogger logger; // the process default (engine logs)

	// Marks `c` as the running core for the length of one call and restores the previous one (calls can nest: open_rom -> unload).
	struct Scope {
		MgbaCore *prev;
		explicit Scope(MgbaCore *c) : prev(live) { live = c; }
		~Scope() { live = prev; }
	};

private:
	static void on_log_default(mLogger *, int category, mLogLevel level, const char *fmt, va_list args) {
		if (live) {
			live->on_line(category, level, fmt, args);
		}
	}

	static void on_log_own(mLogger *l, int category, mLogLevel level, const char *fmt, va_list args) {
		((CoreLogger *)l)->owner->on_line(category, level, fmt, args);
	}

	void on_line(int category, mLogLevel level, const char *fmt, va_list args) {
		bool script = category == _mLOG_CAT_SCRIPT;
		if (!script && !(level & (mLOG_FATAL | mLOG_ERROR))) {
			return;
		}
		// once a game runs off the rails mGBA logs a FATAL ("Jumped to invalid address") on every instruction it tries (hundreds of thousands of
		// lines a second), and each one became a String in logs: only the first FATAL of a
		// running core is kept, the repeats are dropped (as harness/host/coophost.c does)
		if (!script && (level & mLOG_FATAL)) {
			if (fatal_seen) {
				return;
			}
			fatal_seen = true;
		}
		char line[4096];
		vsnprintf(line, sizeof(line), fmt, args);
		logs.push_back(String(script ? "" : "[mgba] ") + String::utf8(line));
	}

	// console:createBuffer: the client also sends every notice through console:log, so the buffer does nothing
	static void tb_noop(mScriptTextBuffer *) {}
	static void tb_init(mScriptTextBuffer *, const char *) {}
	static void tb_deinit(mScriptTextBuffer *b) { ::free(b); }
	static uint32_t tb_get(const mScriptTextBuffer *) { return 0; }
	static uint32_t tb_size(const mScriptTextBuffer *) { return 80; }
	static void tb_text(mScriptTextBuffer *, const char *) {}
	static void tb_set_size(mScriptTextBuffer *, uint32_t, uint32_t) {}
	static void tb_advance(mScriptTextBuffer *, int32_t) {}
	static mScriptTextBuffer *tb_factory(void *) {
		mScriptTextBuffer *b = (mScriptTextBuffer *)::calloc(1, sizeof(*b));
		b->init = tb_init;
		b->deinit = tb_deinit;
		b->setName = tb_text;
		b->getX = tb_get;
		b->getY = tb_get;
		b->cols = tb_size;
		b->rows = tb_size;
		b->print = tb_text;
		b->clear = tb_noop;
		b->setSize = tb_set_size;
		b->moveCursor = tb_set_size;
		b->advance = tb_advance;
		return b;
	}

	// core events -> Lua callbacks:add(...)
	void trigger(const char *name) { mScriptContextTriggerCallback(&ctx, name); }
#define MGBA_CB(NAME) \
	static void cb_##NAME(void *self) { ((MgbaCore *)self)->trigger(#NAME); }
	MGBA_CB(frame)
	MGBA_CB(crashed)
	MGBA_CB(sleep)
	MGBA_CB(stop)
	MGBA_CB(keysRead)
	MGBA_CB(alarm)
#undef MGBA_CB

	// The game finished writing its save (mGBA calls this a few frames after the last write): the Lua callbacks run, and the
	// save is pushed to the disk right away instead of waiting for the next time mGBA syncs it or for the core to be unloaded.
	static void cb_savedataUpdated(void *self) {
		((MgbaCore *)self)->trigger("savedataUpdated");
		((MgbaCore *)self)->flush();
	}

	void fail(const String &msg) { logs.push_back("[portal] " + msg); }

protected:
	static void _bind_methods() {
		ClassDB::bind_method(D_METHOD("load_rom", "rom_path", "save_path"), &MgbaCore::load_rom);
		ClassDB::bind_method(D_METHOD("load_rom_bytes", "rom", "save_path"), &MgbaCore::load_rom_bytes);
		ClassDB::bind_method(D_METHOD("load_script", "path"), &MgbaCore::load_script);
		ClassDB::bind_method(D_METHOD("run_lua", "code"), &MgbaCore::run_lua);
		ClassDB::bind_method(D_METHOD("set_keys", "mask"), &MgbaCore::set_keys);
		ClassDB::bind_method(D_METHOD("run_frame"), &MgbaCore::run_frame);
		ClassDB::bind_method(D_METHOD("get_image"), &MgbaCore::get_image);
		ClassDB::bind_method(D_METHOD("take_audio"), &MgbaCore::take_audio);
		ClassDB::bind_method(D_METHOD("set_clip_seconds", "seconds"), &MgbaCore::set_clip_seconds);
		ClassDB::bind_method(D_METHOD("clip_take"), &MgbaCore::clip_take);
		ClassDB::bind_method(D_METHOD("clip_push", "image"), &MgbaCore::clip_push);
		ClassDB::bind_method(D_METHOD("get_clip_bytes"), &MgbaCore::get_clip_bytes);
		ClassDB::bind_method(D_METHOD("take_logs"), &MgbaCore::take_logs);
		ClassDB::bind_method(D_METHOD("flush"), &MgbaCore::flush);
		ClassDB::bind_static_method("MgbaCore", D_METHOD("sync_file", "path"), &MgbaCore::sync_file);
		ClassDB::bind_method(D_METHOD("unload"), &MgbaCore::unload);
		ClassDB::bind_static_method("MgbaCore", D_METHOD("get_audio_rate"), &MgbaCore::get_audio_rate);
	}

public:
	~MgbaCore() { unload(); }

	static int get_audio_rate() { return AUDIO_RATE; }

	// Loads the ROM read-only and attaches the battery save to save_path (created if missing). Starts the scripting context.
	bool load_rom(const String &rom_path, const String &save_path) { return open_rom(rom_path, nullptr, save_path); }

	// Same, from a ROM image in memory (a patched hack). The bytes are copied into this object; nothing derived
	// from the ROM is written anywhere, only the battery save goes to save_path.
	bool load_rom_bytes(const PackedByteArray &rom, const String &save_path) { return open_rom("(memory)", &rom, save_path); }

	bool open_rom(const String &rom_path, const PackedByteArray *bytes, const String &save_path) {
		unload();
		Scope scope(this);
		fatal_seen = false;
		CharString rom = rom_path.utf8(), sav = save_path.utf8();
		VFile *rom_vf = nullptr;
		if (bytes) {
			if (bytes->size() == 0) {
				fail("empty ROM image");
				return false;
			}
			rom_mem.assign(bytes->ptr(), bytes->ptr() + bytes->size());
			rom_vf = VFileFromMemory(rom_mem.data(), rom_mem.size());
			core = rom_vf ? mCoreFindVF(rom_vf) : nullptr;
		} else {
			core = mCoreFind(rom.get_data());
		}
		if (!core) {
			fail("ROM not recognised: " + rom_path);
			if (rom_vf) {
				rom_vf->close(rom_vf);
			}
			rom_mem.clear();
			return false;
		}
		core->init(core);
		mCoreInitConfig(core, nullptr);
		core->desiredVideoDimensions(core, &width, &height);
		video.assign((size_t)width * height, 0);
		core->setVideoBuffer(core, video.data(), width);
		core->setAudioBufferSize(core, AUDIO_CHUNK);
		bool loaded = false;
		if (rom_vf) {
			loaded = core->loadROM(core, rom_vf); // takes the VFile on success
			if (!loaded) {
				rom_vf->close(rom_vf);
			}
		} else {
			loaded = mCoreLoadFile(core, rom.get_data());
		}
		if (!loaded) { // VFileOpen(path, O_RDONLY): the ROM file is never written
			fail("could not load the ROM: " + rom_path);
			unload();
			return false;
		}
		VFile *vf = VFileOpen(sav.get_data(), O_CREAT | O_RDWR);
		if (!vf || !core->loadSave(core, vf)) {
			fail("could not open the save file: " + save_path);
			unload();
			return false;
		}
		blip_set_rates(core->getAudioChannel(core, 0), core->frequency(core), AUDIO_RATE);
		blip_set_rates(core->getAudioChannel(core, 1), core->frequency(core), AUDIO_RATE);

		mScriptContextInit(&ctx);
		ctx_ready = true;
		mScriptContextAttachStdlib(&ctx);
		mScriptContextAttachSocket(&ctx);
		mScriptContextSetGlobal(&ctx, "coop_sync_file", (struct mScriptValue *)&coopSyncFile_Binding); // fsync for lua/lib/checkpoint.lua
		mScriptContextRegisterEngines(&ctx);
		lua = (mScriptEngineContext *)HashTableLookup(&ctx.engines, "lua");
		if (!lua) {
			fail("Lua engine not available in this libmgba");
			unload();
			return false;
		}
		own_logger.base.log = on_log_own;
		own_logger.base.filter = nullptr;
		own_logger.owner = this;
		mScriptContextAttachLogger(&ctx, &own_logger.base);
		mScriptContextSetTextBufferFactory(&ctx, tb_factory, nullptr);

		core->reset(core);
		mScriptContextAttachCore(&ctx, core);
		cbs = {};
		cbs.videoFrameEnded = cb_frame;
		cbs.coreCrashed = cb_crashed;
		cbs.sleep = cb_sleep;
		cbs.shutdown = cb_stop;
		cbs.keysRead = cb_keysRead;
		cbs.savedataUpdated = cb_savedataUpdated;
		cbs.alarm = cb_alarm;
		cbs.context = this;
		core->addCoreCallbacks(core, &cbs);
		trigger("start");
		trigger("reset");
		return true;
	}

	// Loads and runs a Lua file, as mGBA's Tools > Scripting > Load script does (require() resolves next to the file).
	bool load_script(const String &path) {
		if (!lua) {
			return false;
		}
		Scope scope(this);
		CharString p = path.utf8();
		VFile *vf = VFileOpen(p.get_data(), O_RDONLY);
		if (!vf) {
			fail("cannot open " + path);
			return false;
		}
		runner_loaded = false; // the engine holds one chunk: this file takes the runner's place
		bool ok = lua->load(lua, p.get_data(), vf) && lua->run(lua);
		vf->close(vf);
		if (!ok) {
			const char *e = lua->getError ? lua->getError(lua) : nullptr;
			fail("Lua error in " + path + ": " + String::utf8(e ? e : "?"));
		}
		return ok;
	}

	// Runs a chunk of Lua in the same interpreter (e.g. coop.host("relay.example", 7777)). Errors go to the logs.
	// mGBA 0.10.5 never lets go of a chunk given to load() (its registry reference is overwritten, not released), and leaves what a
	// chunk returns on the stack. The app sends one a second for hours, so one small runner is loaded once and run again each time: it
	// takes the code from a global.
	bool run_lua(const String &code) {
		if (!lua) {
			return false;
		}
		Scope scope(this);
		bool ok = true;
		if (!runner_loaded) {
			static const char RUNNER[] = "local code = coop_chunk; coop_chunk = nil\n"
					"local run, why = load(code, '=portal', 't')\n"
					"if not run then error(why, 0) end\n"
					"run()";
			VFile *vf = VFileFromConstMemory(RUNNER, sizeof(RUNNER) - 1);
			ok = lua->load(lua, "*portal", vf);
			vf->close(vf);
			runner_loaded = ok;
		}
		if (ok) {
			CharString c = code.utf8();
			mScriptValue *text = mScriptStringCreateFromBytes(c.get_data(), c.length());
			ok = lua->setGlobal(lua, "coop_chunk", text) && lua->run(lua);
			mScriptValueDeref(text);
		}
		if (!ok) {
			const char *e = lua->getError ? lua->getError(lua) : nullptr;
			fail("Lua error: " + String::utf8(e ? e : "?"));
		}
		return ok;
	}

	// GBA buttons as mGBA's key mask: A 1, B 2, Select 4, Start 8, Right 16, Left 32, Up 64, Down 128, R 256, L 512
	void set_keys(int mask) {
		if (core) {
			core->setKeys(core, (uint32_t)mask);
		}
	}

	void run_frame() {
		if (core) {
			Scope scope(this);
			core->runFrame(core);
			ring.tick((const uint32_t *)video.data(), width, height);
		}
	}

	// The length of the clips to keep; 0 (the start) keeps nothing and frees the memory
	void set_clip_seconds(int seconds) { ring.set_seconds(seconds < 0 ? 0 : (seconds > 60 ? 60 : seconds)); }

	// The frames kept so far, oldest first; the ring goes on
	Ref<ClipShot> clip_take() {
		Ref<ClipShot> shot;
		shot.instantiate();
		shot->clip = ring.snapshot();
		return shot;
	}

	// The checks' synthetic picture: one RGBA8 image straight into the ring, as if it were a kept frame
	bool clip_push(const Ref<Image> &image) {
		if (image.is_null() || image->get_format() != Image::FORMAT_RGBA8) {
			return false;
		}
		PackedByteArray px = image->get_data();
		std::vector<uint32_t> words((size_t)px.size() / 4);
		memcpy(words.data(), px.ptr(), words.size() * 4);
		ring.push(words.data(), image->get_width(), image->get_height());
		return true;
	}

	int64_t get_clip_bytes() const { return (int64_t)ring.bytes(); }

	// The last frame as an RGBA8 image (240x160). mGBA's 32-bit color_t is XBGR8 in memory: R, G, B, unused.
	Ref<Image> get_image() {
		if (!core) {
			return Ref<Image>();
		}
		PackedByteArray px;
		px.resize((int64_t)width * height * 4);
		uint8_t *dst = px.ptrw();
		memcpy(dst, video.data(), px.size());
		for (int64_t i = 3; i < px.size(); i += 4) {
			dst[i] = 0xFF;
		}
		return Image::create_from_data(width, height, false, Image::FORMAT_RGBA8, px);
	}

	// All the audio produced since the last call, as stereo frames in [-1, 1] at get_audio_rate() Hz
	// (for AudioStreamGeneratorPlayback.push_buffer). Call it every frame or the samples pile up in blip.
	PackedVector2Array take_audio() {
		PackedVector2Array out;
		if (!core) {
			return out;
		}
		blip_t *l = core->getAudioChannel(core, 0), *r = core->getAudioChannel(core, 1);
		int16_t buf[AUDIO_CHUNK * 2];
		int n;
		while ((n = blip_samples_avail(l)) > 0) {
			if (n > AUDIO_CHUNK) {
				n = AUDIO_CHUNK;
			}
			blip_read_samples(l, buf, n, 1);
			blip_read_samples(r, buf + 1, n, 1);
			int64_t base = out.size();
			out.resize(base + n);
			Vector2 *w = out.ptrw() + base;
			for (int i = 0; i < n; i++) {
				w[i] = Vector2(buf[2 * i] / 32768.0f, buf[2 * i + 1] / 32768.0f);
			}
		}
		return out;
	}

	// Lua console output and mGBA errors since the last call
	PackedStringArray take_logs() {
		PackedStringArray out = logs;
		logs.clear();
		return out;
	}

	// Pushes the battery save to the disk now (fsync: the data is not only in the OS cache). The app can be killed without
	// notice on Android (swiped away, or reclaimed in the background), so this runs after every game save and when the app
	// is paused. A no-op when no game is loaded.
	void flush() {
		if (!core || core->platform(core) != mPLATFORM_GBA) {
			return;
		}
		struct GBASavedata *sd = &((struct GBA *)core->board)->memory.savedata;
		if (sd->vf) {
#ifdef _WIN32
			sd->vf->sync(sd->vf, sd->data, GBASavedataSize(sd)); // FlushViewOfFile on the mapped save
#else
			sd->vf->sync(sd->vf, nullptr, 0); // no buffer: fsync of the file (the mapped pages are in it)
#endif
		}
	}

	// fsync of a finished file: Portal.write_atomic calls it before the rename. `path` is a real path (globalized).
	static bool sync_file(const String &path) {
		return coopSyncFile(path.utf8().get_data());
	}

	// Stops the scripts (their "shutdown" callbacks run) and the core; the battery save is flushed on unload.
	void unload() {
		Scope scope(this);
		if (ctx_ready) {
			trigger("shutdown");
			mScriptContextDeinit(&ctx);
			ctx_ready = false;
			lua = nullptr;
			runner_loaded = false;
		}
		if (core) {
			core->unloadROM(core);
			mCoreConfigDeinit(&core->config);
			core->deinit(core);
			core = nullptr;
		}
		rom_mem.clear();
		rom_mem.shrink_to_fit();
		ring.clear();
	}
};

MgbaCore *MgbaCore::live = nullptr;
mLogger MgbaCore::logger = { MgbaCore::on_log_default, nullptr };

static void initialize(ModuleInitializationLevel level) {
	if (level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	SocketSubsystemInit(); // Windows: WSAStartup, without it Lua's sockets fail (error 10093)
#ifndef _WIN32
	// mGBA sends with write(): on a connection the other side has closed that raises SIGPIPE, which ends the whole app. Ignored, the
	// write fails (EPIPE), as on Windows, and the script reconnects. A handler somebody else set stays.
	void (*before)(int) = signal(SIGPIPE, SIG_IGN);
	if (before != SIG_DFL && before != SIG_ERR) {
		signal(SIGPIPE, before);
	}
#endif
	mLogSetDefaultLogger(&MgbaCore::logger);
	GDREGISTER_CLASS(MgbaCore);
	GDREGISTER_CLASS(ClipShot);
	register_voice_classes();
	register_voice_crypto_classes();
	register_voice_echo_classes();
}

static void terminate(ModuleInitializationLevel level) {
	if (level == MODULE_INITIALIZATION_LEVEL_SCENE) {
		SocketSubsystemDeinit();
	}
}

extern "C" GDExtensionBool GDE_EXPORT mgba_godot_init(GDExtensionInterfaceGetProcAddress get_proc_address,
		GDExtensionClassLibraryPtr library, GDExtensionInitialization *init) {
	GDExtensionBinding::InitObject obj(get_proc_address, library, init);
	obj.register_initializer(initialize);
	obj.register_terminator(terminate);
	obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
	return obj.init();
}
