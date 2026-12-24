#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Cuts the Cyrillic fallback of the app's UI font out of Noto Sans (SIL OFL 1.1), so the app carries only what Atkinson
# Hyperlegible Next lacks. No dependency: glyphs outside the kept characters lose their outline (glyph numbers stay), the
# character map is rewritten and the layout and signature tables are dropped.
# Usage: python3 -I tools/subset-font.py /usr/share/fonts/truetype/noto/NotoSans-Regular.ttf portal/project/fonts/NotoSansCyrillic-Regular.ttf
import struct
import sys

KEEP = [(0x20, 0x7E), (0xA0, 0xA0), (0xAB, 0xAB), (0xBB, 0xBB), (0x0400, 0x052F), (0x2000, 0x206F), (0x2116, 0x2116)]
# Atkinson Hyperlegible Next's own line (hhea and OS/2 typo, at 1000 units per em). Godot gives a line the tallest of the font and its
# fallbacks, so Noto's 1069 made every line of the app one unit taller in every language.
ASCENT, DESCENT = 984, -316
DROP = {b"DSIG", b"GDEF", b"GPOS", b"GSUB"}


def tables(data):
    count = struct.unpack(">H", data[4:6])[0]
    out = {}
    for i in range(count):
        tag, _, off, length = struct.unpack(">4sIII", data[12 + 16 * i:28 + 16 * i])
        out[tag] = data[off:off + length]
    return out


def read_cmap(cmap):
    """{code point: glyph} of the Unicode BMP subtable (format 4)."""
    for i in range(struct.unpack(">H", cmap[2:4])[0]):
        plat, enc, off = struct.unpack(">HHI", cmap[4 + 8 * i:12 + 8 * i])
        if (plat, enc) == (3, 1) and struct.unpack(">H", cmap[off:off + 2])[0] == 4:
            seg = struct.unpack(">H", cmap[off + 6:off + 8])[0] // 2
            ends = struct.unpack(">%dH" % seg, cmap[off + 14:off + 14 + 2 * seg])
            base = off + 16 + 2 * seg
            starts = struct.unpack(">%dH" % seg, cmap[base:base + 2 * seg])
            deltas = struct.unpack(">%dH" % seg, cmap[base + 2 * seg:base + 4 * seg])
            ro_at = base + 4 * seg
            ranges = struct.unpack(">%dH" % seg, cmap[ro_at:ro_at + 2 * seg])
            out = {}
            for s in range(seg):
                for c in range(starts[s], min(ends[s], 0xFFFE) + 1):
                    if ranges[s] == 0:
                        g = (c + deltas[s]) & 0xFFFF
                    else:
                        at = ro_at + 2 * s + ranges[s] + 2 * (c - starts[s])
                        g = struct.unpack(">H", cmap[at:at + 2])[0]
                        g = (g + deltas[s]) & 0xFFFF if g else 0
                    if g:
                        out[c] = g
            return out
    raise SystemExit("no format 4 Unicode cmap")


def write_cmap(chars):
    segs = []
    for c in sorted(chars):
        delta = (chars[c] - c) & 0xFFFF
        if segs and segs[-1][1] == c - 1 and segs[-1][2] == delta:
            segs[-1][1] = c
        else:
            segs.append([c, c, delta])
    segs.append([0xFFFF, 0xFFFF, 1])
    n = len(segs)
    log = n.bit_length() - 1
    search = 2 << log
    body = struct.pack(">4H", 2 * n, search, log, 2 * n - search)
    body += struct.pack(">%dH" % n, *[s[1] for s in segs]) + b"\0\0"
    body += struct.pack(">%dH" % n, *[s[0] for s in segs])
    body += struct.pack(">%dH" % n, *[s[2] for s in segs]) + b"\0\0" * n
    sub = struct.pack(">3H", 4, 6 + len(body), 0) + body
    return struct.pack(">HHHHI", 0, 1, 3, 1, 12) + sub


def checksum(data):
    data += b"\0" * (-len(data) % 4)
    return sum(struct.unpack(">%dI" % (len(data) // 4), data)) & 0xFFFFFFFF


def main(src, dst):
    t = tables(open(src, "rb").read())
    glyphs = struct.unpack(">H", t[b"maxp"][4:6])[0]
    long_loca = struct.unpack(">h", t[b"head"][50:52])[0] == 1
    loca = struct.unpack(">%d%s" % (glyphs + 1, "I" if long_loca else "H"), t[b"loca"])
    if not long_loca:
        loca = [2 * x for x in loca]
    chars = {c: g for c, g in read_cmap(t[b"cmap"]).items() if any(a <= c <= b for a, b in KEEP)}
    keep, todo = set(), [0] + list(chars.values())
    while todo:  # a composite glyph keeps its parts
        g = todo.pop()
        if g in keep:
            continue
        keep.add(g)
        gl = t[b"glyf"][loca[g]:loca[g + 1]]
        if len(gl) < 10 or struct.unpack(">h", gl[:2])[0] >= 0:
            continue
        at = 10
        while True:
            flags, part = struct.unpack(">HH", gl[at:at + 4])
            todo.append(part)
            at += 4 + (4 if flags & 1 else 2)
            at += 2 if flags & 8 else 4 if flags & 64 else 8 if flags & 128 else 0
            if not flags & 32:
                break
    glyf, offsets = bytearray(), [0]
    for g in range(glyphs):
        if g in keep:
            glyf += t[b"glyf"][loca[g]:loca[g + 1]]
            glyf += b"\0" * (-len(glyf) % 4)
        offsets.append(len(glyf))
    t[b"glyf"] = bytes(glyf)
    t[b"loca"] = struct.pack(">%dI" % len(offsets), *offsets)
    t[b"cmap"] = write_cmap(chars)
    t[b"post"] = struct.pack(">I", 0x00030000) + t[b"post"][4:32]  # no glyph names
    head = bytearray(t[b"head"])
    head[8:12] = b"\0\0\0\0"
    head[50:52] = struct.pack(">h", 1)
    t[b"head"] = bytes(head)
    if struct.unpack(">H", head[18:20])[0] != 1000:
        raise SystemExit("ASCENT and DESCENT are for 1000 units per em")
    t[b"hhea"] = t[b"hhea"][:4] + struct.pack(">3h", ASCENT, DESCENT, 0) + t[b"hhea"][10:]
    t[b"OS/2"] = t[b"OS/2"][:68] + struct.pack(">3h2H", ASCENT, DESCENT, 0, ASCENT, -DESCENT) + t[b"OS/2"][78:]
    tags = sorted(tag for tag in t if tag not in DROP)
    n = len(tags)
    log = n.bit_length() - 1
    out = bytearray(struct.pack(">IHHHH", 0x00010000, n, 16 << log, log, 16 * n - (16 << log)))
    off = 12 + 16 * n
    body = bytearray()
    for tag in tags:
        out += struct.pack(">4sIII", tag, checksum(t[tag]), off + len(body), len(t[tag]))
        if tag == b"head":
            head_at = off + len(body)
        body += t[tag] + b"\0" * (-len(t[tag]) % 4)
    out += body
    out[head_at + 8:head_at + 12] = struct.pack(">I", (0xB1B0AFBA - checksum(bytes(out))) & 0xFFFFFFFF)
    open(dst, "wb").write(out)
    print("%s: %d characters, %d glyphs, %d bytes" % (dst, len(chars), len(keep), len(out)))


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
