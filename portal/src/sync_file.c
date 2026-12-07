// SPDX-License-Identifier: GPL-3.0-or-later

// fsync of a finished file, for the writes that are renamed over a good file (checkpoint states and their
// index, portal.cfg). Lua has no fsync and Godot's FileAccess.flush only empties the buffer, so without this a power cut between
// the write and the rename could leave a renamed file that is not whole on the disk. It lives in C because mGBA's script
// binding macros use designated initialisers in an order C++ rejects.
#include <mgba/script/context.h>
#include <mgba/script/macros.h>
#include <mgba/script/types.h>

#include <stdbool.h>
#include <stdio.h>

#ifdef _WIN32
#include <windows.h>
#else
#include <fcntl.h>
#include <unistd.h>
#endif

// true when the file was opened and its data reached the disk (or the OS says it cannot tell, which counts as a failure)
bool coopSyncFile(const char *path) {
	if (!path || !*path) {
		return false;
	}
#ifdef _WIN32
	HANDLE h = CreateFileA(path, GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
	if (h == INVALID_HANDLE_VALUE) {
		return false;
	}
	BOOL ok = FlushFileBuffers(h);
	CloseHandle(h);
	return ok != 0;
#else
	int fd = open(path, O_RDONLY);
	if (fd < 0) {
		return false;
	}
	int r = fsync(fd);
	close(fd);
	return r == 0;
#endif
}

// Lua: coop_sync_file(path) -> bool
mSCRIPT_BIND_FUNCTION(coopSyncFile_Binding, BOOL, coopSyncFile, 1, CHARP, path);
