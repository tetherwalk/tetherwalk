#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Cuts the Korean fallback of the app's UI font out of Noto Sans CJK KR (SIL OFL 1.1): the 2,350 Hangul syllables of KS X 1001
# (the ones in everyday use, so a name a player types draws too), every other character lang/ko.json and the language's own name
# use, and the compatibility jamo. No download and no Python package: HarfBuzz's own subsetting library (libharfbuzz-subset, part
# of the system) does the cut through ctypes. The line metrics are set to what both the reading face and the pixel face allow,
# so no line of the app gets taller.
# Usage: python3 -I tools/subset-hangul.py /usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc portal/project/fonts/NotoSansHangul-Regular.otf
import ctypes as C
import json
import os
import struct
import sys

# The pixel face's line is 7 above and 2 below on an 8 px cell (875 and 250 at 1000 units per em), inside Atkinson's 984 and 316:
# Godot gives a line the tallest of the font and its fallbacks, so staying within the smaller one keeps every line as it was.
ASCENT, DESCENT = 875, -250
DROP = (b"GSUB", b"GPOS", b"GDEF", b"BASE", b"vhea", b"vmtx", b"VORG", b"DSIG")
FACE = "Noto Sans CJK KR"


def wanted(table_path):
    chars = set()
    for c in range(0xAC00, 0xD7A4):
        if len(chr(c).encode("euc_kr")) == 2:  # KS X 1001 (the others take CPython's 8-byte make-up sequence)
            chars.add(c)
    chars.update(range(0x3131, 0x318F))
    text = "한국어"
    if os.path.exists(table_path):
        with open(table_path, encoding="utf-8") as f:
            text += "".join(json.load(f).values())
    # ASCII and Latin stay with Atkinson
    chars.update(ord(ch) for ch in text if ord(ch) >= 0x2E80 or 0x1100 <= ord(ch) <= 0x11FF)
    return chars


def library(name):
    return C.CDLL("lib%s.so.0" % name)


def cut(src, chars):
    hb, sub = library("harfbuzz"), library("harfbuzz-subset")
    p = C.c_void_p
    for lib, fn, res, args in (
        (hb, "hb_blob_create_from_file_or_fail", p, [C.c_char_p]),
        (hb, "hb_face_create", p, [p, C.c_uint]),
        (hb, "hb_face_reference_blob", p, [p]),
        (hb, "hb_blob_get_data", p, [p, C.POINTER(C.c_uint)]),
        (hb, "hb_set_add", None, [p, C.c_uint32]),
        (sub, "hb_subset_input_create_or_fail", p, []),
        (sub, "hb_subset_input_unicode_set", p, [p]),
        (sub, "hb_subset_input_set", p, [p, C.c_int]),
        (sub, "hb_subset_input_set_flags", None, [p, C.c_uint]),
        (sub, "hb_subset_or_fail", p, [p, p]),
    ):
        getattr(lib, fn).restype = res
        getattr(lib, fn).argtypes = args
    blob = hb.hb_blob_create_from_file_or_fail(src.encode())
    if not blob:
        raise SystemExit("cannot read %s" % src)
    face = None
    for i in range(16):  # the collection holds one face per region
        f = hb.hb_face_create(blob, i)
        if family(face_tables(hb, f)) == FACE:
            face = f
            break
    if face is None:
        raise SystemExit("%s has no face named %s" % (src, FACE))
    inp = sub.hb_subset_input_create_or_fail()
    uni = sub.hb_subset_input_unicode_set(inp)
    for c in sorted(chars):
        hb.hb_set_add(uni, c)
    drop = sub.hb_subset_input_set(inp, 3)  # HB_SUBSET_SETS_DROP_TABLE_TAG
    for tag in DROP:
        hb.hb_set_add(drop, struct.unpack(">I", tag)[0])
    sub.hb_subset_input_set_flags(inp, 0x1)  # HB_SUBSET_FLAGS_NO_HINTING
    out = sub.hb_subset_or_fail(face, inp)
    if not out:
        raise SystemExit("subsetting failed")
    return data_of(hb, out)


def data_of(hb, face):
    n = C.c_uint(0)
    ptr = hb.hb_blob_get_data(hb.hb_face_reference_blob(face), C.byref(n))
    return C.string_at(ptr, n.value)


def face_tables(hb, face):
    p = C.c_void_p
    hb.hb_face_get_table_tags.restype = C.c_uint
    hb.hb_face_get_table_tags.argtypes = [p, C.c_uint, C.POINTER(C.c_uint), C.POINTER(C.c_uint32)]
    hb.hb_face_reference_table.restype = p
    hb.hb_face_reference_table.argtypes = [p, C.c_uint32]
    count = C.c_uint(64)
    tags = (C.c_uint32 * 64)()
    hb.hb_face_get_table_tags(face, 0, C.byref(count), tags)
    out = {}
    for tag in tags[:count.value]:
        n = C.c_uint(0)
        ptr = hb.hb_blob_get_data(hb.hb_face_reference_table(face, tag), C.byref(n))
        out[struct.pack(">I", tag)] = C.string_at(ptr, n.value)
    return out


def tables(data):
    count = struct.unpack(">H", data[4:6])[0]
    out = {}
    for i in range(count):
        tag, _, off, length = struct.unpack(">4sIII", data[12 + 16 * i:28 + 16 * i])
        out[tag] = data[off:off + length]
    return out


def family(t):
    name = t[b"name"]
    count, strings = struct.unpack(">HH", name[2:6])
    for i in range(count):
        plat, _, lang, ident, length, off = struct.unpack(">6H", name[6 + 12 * i:18 + 12 * i])
        if plat == 3 and lang == 0x409 and ident == 1:
            return name[strings + off:strings + off + length].decode("utf-16-be")
    return ""


def checksum(data):
    data += b"\0" * (-len(data) % 4)
    return sum(struct.unpack(">%dI" % (len(data) // 4), data)) & 0xFFFFFFFF


def build(t):
    tags = sorted(t)
    n = len(tags)
    log = n.bit_length() - 1
    out = bytearray(struct.pack(">4sHHHH", b"OTTO", n, 16 << log, log, 16 * n - (16 << log)))
    off = 12 + 16 * n
    body = bytearray()
    head_at = 0
    for tag in tags:
        out += struct.pack(">4sIII", tag, checksum(t[tag]), off + len(body), len(t[tag]))
        if tag == b"head":
            head_at = off + len(body)
        body += t[tag] + b"\0" * (-len(t[tag]) % 4)
    out += body
    out[head_at + 8:head_at + 12] = struct.pack(">I", (0xB1B0AFBA - checksum(bytes(out))) & 0xFFFFFFFF)
    return bytes(out)


def main(src, dst):
    here = os.path.dirname(os.path.abspath(__file__))
    chars = wanted(os.path.join(here, "..", "portal", "project", "lang", "ko.json"))
    t = tables(cut(src, chars))
    head = bytearray(t[b"head"])
    if struct.unpack(">H", head[18:20])[0] != 1000:
        raise SystemExit("ASCENT and DESCENT are for 1000 units per em")
    head[8:12] = b"\0\0\0\0"
    t[b"head"] = bytes(head)
    t[b"hhea"] = t[b"hhea"][:4] + struct.pack(">3h", ASCENT, DESCENT, 0) + t[b"hhea"][10:]
    t[b"OS/2"] = t[b"OS/2"][:68] + struct.pack(">3h2H", ASCENT, DESCENT, 0, ASCENT, -DESCENT) + t[b"OS/2"][78:]
    out = build(t)
    with open(dst, "wb") as f:
        f.write(out)
    print("%s: %d characters asked, %d bytes" % (dst, len(chars), len(out)))


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
