"""Build standalone OpenWrt vynbox-core-concord packages (24.10 IPK + 25.12 APK stage).

Bundles the official hash-pinned Concord Linux musl executable from
concord-net/concord v0.1.1+3 (commit fcd534e14290150415c52bff02509ad330499105)
with explicit runtime dependencies matching its ELF DT_NEEDED entries:
libc, libgcc1, libstdcpp6.
"""

from __future__ import annotations

import argparse
import hashlib
import struct
import subprocess
import tarfile
import tempfile
from pathlib import Path

from build_openwrt_packages import _make_ipk, _make_tar_gz

CONCORD_REPO = "concord-net/concord"
CONCORD_TAG = "v0.1.1+3"
CONCORD_VERSION = "0.1.1.3"
CONCORD_COMMIT = "fcd534e14290150415c52bff02509ad330499105"
CONCORD_DEPENDS_IPK = "libc, libgcc1, libstdcpp6"
CONCORD_DEPENDS_APK = "libc libgcc1 libstdcpp6"

CONCORD_POSTINST = """#!/bin/sh
if [ -z "${IPKG_INSTROOT:-}" ] && [ -x /usr/bin/concord ] && command -v uci >/dev/null 2>&1; then
    if [ -f /etc/config/vynbox ]; then
        cur="$(uci -q get vynbox.config.core_type 2>/dev/null || true)"
        if [ -z "$cur" ] || [ "$cur" = "mihomo" ]; then
            uci set vynbox.config.core_type='concord' >/dev/null 2>&1 || true
            uci set vynbox.config.dcore='7' >/dev/null 2>&1 || true
            uci commit vynbox >/dev/null 2>&1 || true
        fi
    fi
fi
exit 0
"""

ASSETS = {
    "arm64": (
        183,
        "concord-v0.1.1.3-aarch64-unknown-linux-musl",
        "05bb3193f2be25218bdc68857bb457c1333444fcf826c213e30964d8f2698a12",
        ("aarch64_cortex-a53", "aarch64_generic"),
    ),
    "amd64": (
        62,
        "concord-v0.1.1.3-x86_64-unknown-linux-musl",
        "fe3855ab200091af5bee9807839037959765fdaa38fd67553a9657b7375ccabc",
        ("x86_64",),
    ),
}


def _fetch(asset: str, expected_sha: str, dest: Path) -> bytes:
    tag_url = CONCORD_TAG.replace("+", "%2B")
    url = f"https://github.com/{CONCORD_REPO}/releases/download/{tag_url}/{asset}"
    out = dest / asset
    subprocess.run(
        [
            "curl", "-fsSL", "--retry", "3", "--connect-timeout", "20",
            "--max-time", "300", "-o", str(out), url,
        ],
        check=True,
    )
    data = out.read_bytes()
    actual = hashlib.sha256(data).hexdigest()
    if actual != expected_sha:
        raise RuntimeError(f"SHA-256 mismatch for {asset}: {actual} != {expected_sha}")
    return data


def _verify_elf(data: bytes, expected_machine: int) -> None:
    if data[:6] != b"\x7fELF\x02\x01":
        raise RuntimeError("Concord binary is not little-endian ELF64")
    machine = struct.unpack_from("<H", data, 18)[0]
    if machine != expected_machine:
        raise RuntimeError(f"Unexpected ELF e_machine={machine} != {expected_machine}")


def _stage_apk(stage: Path, label: str, binary: bytes) -> None:
    stage.mkdir(parents=True, exist_ok=True)
    files = [("usr/bin/concord", binary, 0o755)]
    listing = "/usr/bin/concord\n"
    files.append(("lib/apk/packages/vynbox-core-concord.list", listing.encode(), 0o644))
    hashes = "".join(
        f"{hashlib.sha256(v).hexdigest()}  {path}\n" for path, v, _ in files
    )
    entries = [("files/" + path, v, m) for path, v, m in files]
    entries += [
        ("VERSION", f"{CONCORD_VERSION}\n".encode(), 0o644),
        ("SHA256SUMS", hashes.encode(), 0o644),
        ("NAME", b"vynbox-core-concord\n", 0o644),
        ("DEPENDS", (CONCORD_DEPENDS_APK + "\n").encode(), 0o644),
        ("LICENSE", b"GPL-3.0-or-later\n", 0o644),
        ("post-install", CONCORD_POSTINST.encode(), 0o755),
    ]
    archive = _make_tar_gz(entries, include_dirs=True)
    (stage / f"concord-{label}.tar.gz").write_bytes(archive)


def build_concord_packages(out_dir: Path, stage_apk: Path | None = None) -> list[Path]:
    out_dir.mkdir(parents=True, exist_ok=True)
    results: list[Path] = []
    with tempfile.TemporaryDirectory() as tmp:
        for arch_key, (machine, asset, sha, labels) in ASSETS.items():
            binary = _fetch(asset, sha, Path(tmp))
            _verify_elf(binary, machine)
            payload = [("./usr/bin/concord", binary, 0o755)]
            for label in labels:
                ipk = out_dir / f"vynbox-core-concord-OpenWrt-24.10-v{CONCORD_VERSION}-{label}.ipk"
                _make_ipk(
                    ipk,
                    package="vynbox-core-concord",
                    version=CONCORD_VERSION,
                    arch=label,
                    depends=CONCORD_DEPENDS_IPK,
                    description=(
                        "Concord Rust proxy core for VynBox "
                        f"({CONCORD_TAG}, commit {CONCORD_COMMIT[:12]}, GPL-3.0-or-later)"
                    ),
                    data_files=payload,
                    postinst=CONCORD_POSTINST,
                )
                with tarfile.open(ipk, "r:gz") as tf:
                    assert tf.getmembers()[0].name == "./debian-binary"
                if stage_apk:
                    _stage_apk(stage_apk, label, binary)
                digest = hashlib.sha256(ipk.read_bytes()).hexdigest()
                print(f"CONCORD_OPENWRT_ARTIFACT {digest}  {ipk.name} ({ipk.stat().st_size} bytes)")
                results.append(ipk)
    return results


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--stage-apk", type=Path)
    args = parser.parse_args()
    build_concord_packages(args.out, args.stage_apk)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
