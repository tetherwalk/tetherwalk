// SPDX-License-Identifier: GPL-3.0-or-later

// Windows only: Lua's file calls take the system's code page there, while every path the app and the scripts use is UTF-8, so a folder
// with an accent (a user name is enough) was never found. build.sh puts this header in front of every Lua source, which sends those
// calls to the wide ones in utf8_files.c.
#pragma once
#include <stdio.h>
#include <stdlib.h>

FILE *coopFopen(const char *path, const char *mode);
FILE *coopFreopen(const char *path, const char *mode, FILE *old);
int coopRemove(const char *path);
int coopRename(const char *from, const char *to);

#ifndef COOP_UTF8_FILES_IMPL
#define fopen(path, mode) coopFopen(path, mode)
#define freopen(path, mode, old) coopFreopen(path, mode, old)
#define remove(path) coopRemove(path)
#define rename(from, to) coopRename(from, to)
#endif
