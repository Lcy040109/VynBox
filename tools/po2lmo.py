"""Compile a GNU gettext .po file into an OpenWrt LuCI .lmo binary dictionary.

Matches OpenWrt luci-base `src/po2lmo.c` / `src/lib/lmo.c` exactly:
- SuperFastHash (Paul Hsieh) uint32 key_id & val_id
- UTF-8 strings padded to 4-byte alignment
- Sorted index table of big-endian (key_id, val_id, offset, length) tuples
- Trailing big-endian uint32 index_offset
"""

from __future__ import annotations

import re
import struct
import sys
from pathlib import Path


def _u32(x: int) -> int:
    return x & 0xFFFFFFFF


def sfh_hash(data: bytes) -> int:
    """Paul Hsieh SuperFastHash matching OpenWrt's sfh_hash() in lmo.c."""
    length = len(data)
    if length == 0:
        return 0
    h = length
    rem = length & 3
    n = length >> 2
    pos = 0

    for _ in range(n):
        h = _u32(h + (data[pos] | (data[pos + 1] << 8)))
        tmp = _u32(((data[pos + 2] | (data[pos + 3] << 8)) << 11) ^ h)
        h = _u32((h << 16) ^ tmp)
        h = _u32(h + (h >> 11))
        pos += 4

    if rem == 3:
        h = _u32(h + (data[pos] | (data[pos + 1] << 8)))
        h = _u32(h ^ (h << 16))
        # signed char cast in C
        b = data[pos + 2]
        if b >= 128:
            b -= 256
        h = _u32(h ^ _u32(b << 18))
        h = _u32(h + (h >> 11))
    elif rem == 2:
        h = _u32(h + (data[pos] | (data[pos + 1] << 8)))
        h = _u32(h ^ (h << 11))
        h = _u32(h + (h >> 17))
    elif rem == 1:
        b = data[pos]
        if b >= 128:
            b -= 256
        h = _u32(h + b)
        h = _u32(h ^ (h << 10))
        h = _u32(h + (h >> 1))

    h = _u32(h ^ (h << 3))
    h = _u32(h + (h >> 5))
    h = _u32(h ^ (h << 4))
    h = _u32(h + (h >> 17))
    h = _u32(h ^ (h << 25))
    h = _u32(h + (h >> 6))
    return h


def _unescape_po(s: str) -> str:
    out: list[str] = []
    i = 0
    while i < len(s):
        ch = s[i]
        if ch == "\\" and i + 1 < len(s):
            nxt = s[i + 1]
            if nxt == "n":
                out.append("\n")
            elif nxt == "r":
                out.append("\r")
            elif nxt == "t":
                out.append("\t")
            elif nxt == '"':
                out.append('"')
            elif nxt == "\\":
                out.append("\\")
            else:
                out.append(nxt)
            i += 2
        else:
            out.append(ch)
            i += 1
    return "".join(out)


def parse_po(text: str) -> list[tuple[str, str]]:
    """Return list of (msgid, msgstr) pairs skipping empty header/untranslated entries."""
    entries: list[tuple[str, str]] = []
    mode: str | None = None
    msgid: list[str] = []
    msgstr: list[str] = []
    fuzzy = False

    def flush() -> None:
        nonlocal msgid, msgstr, mode, fuzzy
        k = "".join(msgid)
        v = "".join(msgstr)
        if k and v and not fuzzy:
            entries.append((k, v))
        msgid = []
        msgstr = []
        mode = None
        fuzzy = False

    str_re = re.compile(r'^"(.*)"$')
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line:
            flush()
            continue
        if line.startswith("#"):
            if line.startswith("#,") and "fuzzy" in line:
                fuzzy = True
            continue
        if line.startswith("msgid "):
            if mode == "msgstr":
                flush()
            mode = "msgid"
            m = str_re.match(line[6:].strip())
            if m:
                msgid.append(_unescape_po(m.group(1)))
        elif line.startswith("msgstr "):
            mode = "msgstr"
            m = str_re.match(line[7:].strip())
            if m:
                msgstr.append(_unescape_po(m.group(1)))
        elif line.startswith("msgid_plural ") or line.startswith("msgstr["):
            mode = "skip"
        elif line.startswith('"') and mode in ("msgid", "msgstr"):
            m = str_re.match(line)
            if m:
                val = _unescape_po(m.group(1))
                if mode == "msgid":
                    msgid.append(val)
                else:
                    msgstr.append(val)
    flush()
    return entries


def compile_po_to_lmo_bytes(po_text: str) -> bytes:
    entries = parse_po(po_text)
    payload = bytearray()
    index: list[tuple[int, int, int, int]] = []
    seen: set[int] = set()

    for msgid, msgstr in entries:
        kb = msgid.encode("utf-8")
        vb = msgstr.encode("utf-8")
        key_id = sfh_hash(kb)
        if key_id in seen:
            continue
        seen.add(key_id)
        val_id = sfh_hash(vb)
        offset = len(payload)
        length = len(vb)
        payload.extend(vb)
        pad = (4 - (length % 4)) % 4
        if pad:
            payload.extend(b"\x00" * pad)
        index.append((key_id, val_id, offset, length))

    if not index:
        raise ValueError("No valid translation entries found in PO file")

    # Sort ascending by key_id for binary search in LuCI's lmo_lookup()
    index.sort(key=lambda t: t[0])
    index_offset = len(payload)
    out = bytearray(payload)
    for key_id, val_id, offset, length in index:
        out.extend(struct.pack(">IIII", key_id, val_id, offset, length))
    out.extend(struct.pack(">I", index_offset))
    return bytes(out)


def main() -> int:
    if len(sys.argv) != 3:
        print(f"Usage: {sys.argv[0]} input.po output.lmo", file=sys.stderr)
        return 2
    src = Path(sys.argv[1])
    dst = Path(sys.argv[2])
    data = compile_po_to_lmo_bytes(src.read_text(encoding="utf-8"))
    dst.parent.mkdir(parents=True, exist_ok=True)
    dst.write_bytes(data)
    print(f"Wrote {dst} ({len(data)} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
