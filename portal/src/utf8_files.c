// SPDX-License-Identifier: GPL-3.0-or-later

// See utf8_files.h. A path that is not UTF-8 goes to the plain call, as before.
#define COOP_UTF8_FILES_IMPL
#include "utf8_files.h"

#include <wchar.h>
#include <windows.h>

static wchar_t *widen(const char *s) {
	int len = s ? MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s, -1, NULL, 0) : 0;
	wchar_t *w = len > 0 ? malloc(len * sizeof(*w)) : NULL;
	if (w) {
		MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s, -1, w, len);
	}
	return w;
}

FILE *coopFopen(const char *path, const char *mode) {
	wchar_t *p = widen(path), *m = widen(mode);
	FILE *f = p && m ? _wfopen(p, m) : fopen(path, mode);
	free(p);
	free(m);
	return f;
}

FILE *coopFreopen(const char *path, const char *mode, FILE *old) {
	wchar_t *p = widen(path), *m = widen(mode);
	FILE *f = p && m ? _wfreopen(p, m, old) : freopen(path, mode, old);
	free(p);
	free(m);
	return f;
}

int coopRemove(const char *path) {
	wchar_t *p = widen(path);
	int r = p ? _wremove(p) : remove(path);
	free(p);
	return r;
}

int coopRename(const char *from, const char *to) {
	wchar_t *a = widen(from), *b = widen(to);
	int r = a && b ? _wrename(a, b) : rename(from, to);
	free(a);
	free(b);
	return r;
}
