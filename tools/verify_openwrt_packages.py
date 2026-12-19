"""Compare local VynBox release archives after openwrt_apk.sh runs native apk checks."""

from __future__ import annotations

import argparse
import hashlib
import struct
import tarfile
import zlib
from collections import Counter
from pathlib import Path

import build_openwrt_packages as builder


def _payload(path: Path) -> builder.Payload:
    with tarfile.open(path, "r:gz") as archive:
        result = []
        for entry in archive:
            if entry.isdir():
                continue
            if not entry.isfile() or entry.uid or entry.gid:
                raise ValueError(f"Unexpected package entry in {path}: {entry.name}")
            result.append((entry.name, archive.extractfile(entry).read(), entry.mode))
        return result


def _apk_data(path: Path, name: str, version: str, arch: str) -> Counter:
    """Read only small data blocks in our unsigned, deflate-compressed ADB packages.

    apk-tools checks the metadata, paths and actual extracted contents on Linux.
    This additional byte comparison runs on the host after transferring artifacts.
    Block layout: https://github.com/alpinelinux/apk-tools/blob/master/src/adb.h
    """
    raw = path.read_bytes()
    if raw[:4] != b"ADBd":
        raise ValueError(f"Unexpected APK compression in {path}")
    inflater = zlib.decompressobj(-15)
    data = inflater.decompress(raw[4:], 64 * 1024 * 1024)
    if data[:8] != b"ADB.pckg" or not inflater.eof or inflater.unused_data:
        raise ValueError(f"Invalid or oversized ADB package {path}")
    blocks = Counter()
    offset = 8
    while offset < len(data):
        header = struct.unpack_from("<I", data, offset)[0]
        kind, size = header >> 30, header & 0x3FFF_FFFF
        if size < 12 or offset + size > len(data) or kind != (0 if offset == 8 else 2):
            raise ValueError(f"Unexpected ADB block at offset {offset} in {path}")
        if kind == 0:
            # Confirm the short strings emitted by mkpkg survive host transfer.
            # Both ARM targets use the same executable, but must not be swapped.
            metadata = data[offset + 4:offset + size]
            for value in (name, version + "-r1", arch):
                if bytes([len(value)]) + value.encode("ascii") not in metadata:
                    raise ValueError(f"Missing APK metadata {value} in {path}")
        else:
            # Skip the block header and directory/file indices.
            blocks[hashlib.sha256(data[offset + 12:offset + size]).digest()] += 1
        offset += (size + 7) & ~7
    if offset != len(data):
        raise ValueError(f"Missing ADB alignment bytes in {path}")
    return blocks


def verify_pair(stage: Path, output: Path, version: str, label: str,
                payload: builder.Payload, machine: int | None) -> None:
    name = "vynbox" if machine else "luci-app-vynbox"
    ipk = output / f"VynBox-OpenWrt-24.10-v{version}-{label}.ipk"
    apk = output / f"VynBox-OpenWrt-25.12-v{version}-{label}.apk"
    builder._verify_ipk(ipk, name, label if machine else "all", machine, version, payload)
    staged = _payload(stage / f"{label}.tar.gz")
    files = [(p[6:], data, mode) for p, data, mode in staged if p.startswith("files/")]
    common = [("./" + p, data, mode) for p, data, mode in files if not p.startswith("lib/apk/")]
    if sorted(common) != sorted(payload):
        raise ValueError(f"APK and IPK payloads differ for {label}")
    actual = _apk_data(apk, name, version, label if machine else "noarch")
    if actual != Counter(hashlib.sha256(data).digest() for _, data, _ in files):
        raise ValueError(f"Transferred APK differs from staged payload for {label}")
    if machine:
        data = {p: content for p, content, _ in files}
        digest = hashlib.sha256(data["etc/config/vynbox"]).hexdigest()
        if data["lib/apk/packages/vynbox.conffiles"] != b"/etc/config/vynbox\n":
            raise ValueError("UCI configuration not marked for preservation")
        if data["lib/apk/packages/vynbox.conffiles_static"] != f"/etc/config/vynbox {digest}\n".encode():
            raise ValueError("Incorrect default UCI checksum")
    print(f"OK {label}: IPK metadata, staged files, APK data blocks")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    if not __debug__:
        raise RuntimeError("Package verification requires Python assertions")
    repo = Path(__file__).resolve().parents[1]
    version = builder._version(repo)
    ow = repo / "openwrt"
    for arch, (machine, labels) in builder.ROUTER_ARCHES.items():
        tar = _payload(args.output / f"VynBox-{version}-openwrt-{arch}.tar.gz")
        binary = next(raw for path, raw, _ in tar if path == "usr/bin/vynbox-router")
        files = builder._router(ow, binary, machine)
        if sorted(files) != sorted(("./" + p, data, mode) for p, data, mode in tar):
            raise ValueError(f"Bad portable archive for {arch}")
        for label in labels:
            verify_pair(args.stage, args.output, version, label, files, machine)
    verify_pair(args.stage, args.output, version, "LuCI-all", builder._luci(ow), None)


if __name__ == "__main__":
    main()
