"""Build unified single-package VynBox OpenWrt releases (24.10 IPK + 25.12 APK stage).

Packages the complete ClashOO-derived backend, full LuCI UI (overview/config/system),
CodeMirror editor, built-in rulesets, VynBox branding/logo, standalone local-node
management, five-core management hooks, and compiled Simplified Chinese (.lmo)
translations into a SINGLE installable package per target architecture.

Optionally bundles hash-pinned official Mihomo executables inside the isolated
`/usr/libexec/vynbox/mihomo-stable` path (never overwriting `/usr/bin/mihomo`).
"""

from __future__ import annotations

import argparse
import gzip
import hashlib
import io
import json
import re
import struct
import sys
import tarfile
from pathlib import Path

from po2lmo import compile_po_to_lmo_bytes

FIXED_MTIME = 1766000000
UCI = "/etc/config/vynbox"
ARCH_LABELS = ("aarch64_cortex-a53", "aarch64_generic", "x86_64")
ARCH_ELF_MACHINE = {
    "aarch64_cortex-a53": 183,
    "aarch64_generic": 183,
    "x86_64": 62,
}
DEPENDS_IPK = (
    "libc, luci-base, rpcd-mod-ucode, ucode, ucode-mod-fs, ucode-mod-uci, "
    "ucode-mod-ubus, firewall4, ca-bundle, curl, yq, ip-full, "
    "coreutils-nohup, coreutils-timeout, kmod-inet-diag, kmod-nft-socket, "
    "kmod-nft-tproxy, kmod-tun, kmod-dummy, unzip"
)
DEPENDS_APK = DEPENDS_IPK.replace(", ", " ")

HOOK = """#!/bin/sh
[ -z "$IPKG_INSTROOT" ] && [ "$IPKG_NO_SCRIPT" != 1 ] || exit 0
"""

POSTINST = HOOK + """rm -rf /tmp/luci-indexcache /tmp/luci-modulecache
mkdir -p /etc/vynbox /etc/vynbox/provider /etc/vynbox/proxyprovider /etc/vynbox/ruleprovider \
  /usr/share/vynbox/bin /usr/share/vynbox/config/sub /usr/share/vynbox/config/upload \
  /usr/share/vynbox/config/custom /usr/share/vynboxbackup /var/log/vynbox /var/run/vynbox \
  /usr/share/nftables.d/chain-pre/input /usr/share/nftables.d/chain-pre/forward
ln -sf /var/run/vynbox/fw4_tun_input.nft /usr/share/nftables.d/chain-pre/input/99-vynbox-tun.nft
ln -sf /var/run/vynbox/fw4_tun_forward.nft /usr/share/nftables.d/chain-pre/forward/99-vynbox-tun.nft
sh /usr/share/vynbox/setup/migrate_config.sh >/dev/null 2>&1 || true
sh /usr/share/vynbox/setup/detect_core_arch.sh >/dev/null 2>&1 || true
if [ "$(uci -q get vynbox.config.enable 2>/dev/null)" = "1" ]; then
  /etc/init.d/vynbox enable >/dev/null 2>&1 || true
else
  /etc/init.d/vynbox disable >/dev/null 2>&1 || true
fi
# reload (not restart) rpcd so existing LuCI sessions survive upgrade
/etc/init.d/rpcd reload >/dev/null 2>&1 || true
exit 0
"""

PRERM = HOOK + """/etc/init.d/vynbox stop >/dev/null 2>&1 || true
/etc/init.d/vynbox disable >/dev/null 2>&1 || true
exit 0
"""

KEEP_D = (
    "/etc/vynbox/\n"
    "/etc/config/vynbox\n"
    "/usr/share/vynbox/config/\n"
    "/usr/share/vynbox/bin/\n"
)


def _add_bytes(tf: tarfile.TarFile, arcname: str, data: bytes, mode: int = 0o644) -> None:
    info = tarfile.TarInfo(name=arcname)
    info.size = len(data)
    info.mode = mode
    info.uid = 0
    info.gid = 0
    info.uname = "root"
    info.gname = "root"
    info.mtime = FIXED_MTIME
    tf.addfile(info, io.BytesIO(data))


def _add_dir(tf: tarfile.TarFile, arcname: str, mode: int = 0o755) -> None:
    info = tarfile.TarInfo(name=arcname)
    info.type = tarfile.DIRTYPE
    info.size = 0
    info.mode = mode
    info.uid = 0
    info.gid = 0
    info.uname = "root"
    info.gname = "root"
    info.mtime = FIXED_MTIME
    tf.addfile(info)


def _collect_parent_dirs(arcnames: list[str]) -> list[str]:
    dirs: set[str] = set()
    for name in arcnames:
        parts = name.split("/")
        if parts and parts[0] == ".":
            dirs.add("./")
            for idx in range(2, len(parts)):
                dirs.add("/".join(parts[:idx]) + "/")
        else:
            for idx in range(1, len(parts)):
                dirs.add("/".join(parts[:idx]) + "/")
    return sorted(dirs)


def _make_tar_gz(
    files: list[tuple[str, bytes, int]],
    *,
    preserve_order: bool = False,
    include_dirs: bool = True,
) -> bytes:
    buf = io.BytesIO()
    with gzip.GzipFile(filename="", mode="wb", fileobj=buf, mtime=FIXED_MTIME) as gz:
        with tarfile.open(fileobj=gz, mode="w", format=tarfile.GNU_FORMAT) as tf:
            ordered = files if preserve_order else sorted(files, key=lambda x: x[0])
            if include_dirs:
                for d in _collect_parent_dirs([n for n, _, _ in ordered]):
                    _add_dir(tf, d)
            for arcname, data, mode in ordered:
                _add_bytes(tf, arcname, data, mode)
    return buf.getvalue()


def _version(repo: Path) -> str:
    text = (repo / "pubspec.yaml").read_text(encoding="utf-8")
    found = re.findall(r"^version:\s*(\d+\.\d+\.\d+)(?:\+\d+)?\s*$", text, re.M)
    if len(found) != 1:
        raise ValueError("Expected one numeric release version in pubspec.yaml")
    return found[0]


def _mode_for(rel: str) -> int:
    if rel == "etc/config/vynbox":
        return 0o600
    if (
        rel.startswith("etc/init.d/")
        or rel.startswith("usr/bin/")
        or rel.startswith("usr/libexec/")
        or rel.startswith("usr/share/rpcd/ucode/")
        or rel.endswith(".sh")
    ):
        return 0o755
    return 0o644


def collect_payload(repo: Path, mihomo_bin: Path | None = None, elf_machine: int | None = None) -> list[tuple[str, bytes, int]]:
    src = repo / "openwrt-vynbox"
    files: dict[str, tuple[bytes, int]] = {}

    def add_file(rel: str, data: bytes, mode: int | None = None) -> None:
        rel = rel.replace("\\", "/").lstrip("/")
        if rel.startswith("usr/bin/mihomo") or rel.startswith("usr/share/clashoo") or rel.startswith("etc/clashoo"):
            raise ValueError(f"Refusing colliding path: {rel}")
        # Validate JSON manifests up front so broken ACL/menu can never ship.
        if rel.endswith(".json") and ("menu.d/" in rel or "acl.d/" in rel):
            json.loads(data.decode("utf-8"))
        # Enforce LF endings for all shell/ucode/conf files.
        if rel.endswith((".sh", ".uc", ".awk")) or rel.startswith(("etc/init.d/", "etc/config/", "usr/share/rpcd/ucode/")):
            data = data.replace(b"\r\n", b"\n").replace(b"\r", b"\n")
            if b"\r" in data:
                raise ValueError(f"CR byte left in {rel}")
        files[f"./{rel}"] = (data, _mode_for(rel) if mode is None else mode)

    for p in sorted((src / "rootfs").rglob("*")):
        if p.is_file():
            rel = p.relative_to(src / "rootfs").as_posix()
            add_file(rel, p.read_bytes())

    for p in sorted((src / "htdocs").rglob("*")):
        if p.is_file():
            rel = "www/" + p.relative_to(src / "htdocs").as_posix()
            add_file(rel, p.read_bytes())

    # Ship factory default copy outside conffiles for backup_reset.
    default_conf = (src / "rootfs" / "etc" / "config" / "vynbox").read_bytes().replace(b"\r\n", b"\n")
    add_file("usr/share/vynbox/vynbox.default", default_conf, 0o644)
    add_file("lib/upgrade/keep.d/vynbox", KEEP_D.encode("utf-8"), 0o644)

    # Compile Simplified Chinese LuCI dictionary directly into the single package.
    po_path = src / "po" / "zh-cn" / "vynbox.po"
    if po_path.is_file():
        lmo = compile_po_to_lmo_bytes(po_path.read_text(encoding="utf-8"))
        add_file("usr/lib/lua/luci/i18n/vynbox.zh-cn.lmo", lmo, 0o644)

    # Optional bundled Mihomo core in VynBox's private libexec path (never overwrites /usr/bin/mihomo).
    if mihomo_bin is not None:
        raw = mihomo_bin.read_bytes()
        if raw[:6] != b"\x7fELF\x02\x01":
            raise ValueError(f"Invalid ELF64 binary: {mihomo_bin}")
        got_mach = struct.unpack_from("<H", raw, 18)[0]
        if elf_machine is not None and got_mach != elf_machine:
            raise ValueError(f"ELF machine mismatch for {mihomo_bin}: got {got_mach}, want {elf_machine}")
        add_file("usr/libexec/vynbox/mihomo-stable", raw, 0o755)

    return [(k, v[0], v[1]) for k, v in sorted(files.items())]


def make_ipk(out_path: Path, *, version: str, arch: str, payload: list[tuple[str, bytes, int]]) -> None:
    data_tar = _make_tar_gz(payload)
    installed_size = sum(len(d) for _, d, _ in payload)
    control_text = (
        f"Package: vynbox\n"
        f"Version: {version}-1\n"
        f"Depends: {DEPENDS_IPK}\n"
        f"Section: net\n"
        f"Architecture: {arch}\n"
        f"Installed-Size: {installed_size}\n"
        f"License: GPL-3.0-only\n"
        f"Maintainer: VynBox Project <https://github.com/Lcy040109/VynBox>\n"
        f"Description: VynBox multi-core OpenWrt proxy platform (ClashOO-based LuCI UI, GPL-3.0)\n"
    ).encode("utf-8")
    control_tar = _make_tar_gz(
        [
            ("./control", control_text, 0o644),
            ("./conffiles", (UCI + "\n").encode("utf-8"), 0o644),
            ("./postinst", POSTINST.encode("utf-8"), 0o755),
            ("./prerm", PRERM.encode("utf-8"), 0o755),
        ]
    )
    outer = _make_tar_gz(
        [
            ("./debian-binary", b"2.0\n", 0o644),
            ("./control.tar.gz", control_tar, 0o644),
            ("./data.tar.gz", data_tar, 0o644),
        ],
        preserve_order=True,
        include_dirs=False,
    )
    out_path.write_bytes(outer)


def stage_apk(stage_dir: Path, label: str, version: str, payload: list[tuple[str, bytes, int]]) -> Path:
    stage_dir.mkdir(parents=True, exist_ok=True)
    name = "vynbox"
    prefix = f"lib/apk/packages/{name}"
    data = [(p.removeprefix("./"), content, mode) for p, content, mode in payload]
    listing = "".join(f"/{p}\n" for p, _, _ in sorted(data))
    data.append((f"{prefix}.list", listing.encode("utf-8"), 0o644))
    conf = next(content for p, content, _ in payload if p == f".{UCI}")
    data.append((f"{prefix}.conffiles", (UCI + "\n").encode("utf-8"), 0o644))
    data.append((f"{prefix}.conffiles_static", f"{UCI} {hashlib.sha256(conf).hexdigest()}\n".encode("utf-8"), 0o644))
    hashes = "".join(f"{hashlib.sha256(c).hexdigest()}  {p}\n" for p, c, _ in data)
    entries = [("files/" + p, c, m) for p, c, m in data]
    entries += [
        ("NAME", f"{name}\n".encode("utf-8"), 0o644),
        ("VERSION", f"{version}\n".encode("utf-8"), 0o644),
        ("DEPENDS", f"{DEPENDS_APK}\n".encode("utf-8"), 0o644),
        ("SHA256SUMS", hashes.encode("utf-8"), 0o644),
        ("post-install", POSTINST.encode("utf-8"), 0o755),
        ("pre-deinstall", PRERM.encode("utf-8"), 0o755),
    ]
    out = stage_dir / f"vynbox-unified-{label}.tar.gz"
    out.write_bytes(_make_tar_gz(entries))
    return out


def verify_ipk(ipk_path: Path, expected_arch: str, version: str, expected_mihomo: bool) -> None:
    with tarfile.open(ipk_path, "r:gz") as outer:
        members = outer.getmembers()
        assert members and members[0].name == "./debian-binary"
        ctrl_bytes = outer.extractfile("./control.tar.gz").read()
        with tarfile.open(fileobj=io.BytesIO(ctrl_bytes), mode="r:gz") as ctrl:
            txt = ctrl.extractfile("./control").read().decode("utf-8")
            assert f"Package: vynbox\n" in txt
            assert f"Architecture: {expected_arch}\n" in txt
            assert f"Version: {version}-1\n" in txt
            assert "firewall4" in txt and "rpcd-mod-ucode" in txt and "unzip" in txt
            post = ctrl.extractfile("./postinst").read().decode("utf-8")
            assert "luci-indexcache" in post and "/etc/init.d/rpcd reload" in post
        data_bytes = outer.extractfile("./data.tar.gz").read()
        with tarfile.open(fileobj=io.BytesIO(data_bytes), mode="r:gz") as dt:
            names = set(dt.getnames())
            required = {
                "./etc/config/vynbox",
                "./etc/init.d/vynbox",
                "./usr/share/luci/menu.d/luci-app-vynbox.json",
                "./usr/share/rpcd/acl.d/luci-app-vynbox.json",
                "./usr/share/rpcd/ucode/luci.vynbox",
                "./www/luci-static/resources/view/vynbox/overview.js",
                "./www/luci-static/resources/view/vynbox/proxies.js",
                "./www/luci-static/resources/view/vynbox/config.js",
                "./www/luci-static/resources/view/vynbox/system.js",
                "./www/luci-static/resources/view/vynbox/vynbox.css",
                "./www/luci-static/resources/tools/vynbox.js",
                "./www/luci-static/vynbox/logo.png",
                "./www/vynbox/index.html",
                "./www/vynbox/style.css",
                "./www/vynbox/app.js",
                "./usr/lib/lua/luci/i18n/vynbox.zh-cn.lmo",
                "./usr/share/vynbox/net/fw4.sh",
                "./usr/share/vynbox/update/core_download.sh",
            }
            missing = required - names
            assert not missing, f"Missing required files in {ipk_path.name}: {missing}"
            for forbidden in ("./usr/bin/mihomo", "./etc/config/clashoo", "./etc/init.d/clashoo"):
                assert forbidden not in names, f"Forbidden colliding path {forbidden}"
            assert dt.getmember("./usr/share/rpcd/ucode/luci.vynbox").mode == 0o755
            assert dt.getmember("./etc/init.d/vynbox").mode == 0o755
            assert dt.getmember("./etc/config/vynbox").mode == 0o600
            if expected_mihomo:
                assert "./usr/libexec/vynbox/mihomo-stable" in names
                assert dt.getmember("./usr/libexec/vynbox/mihomo-stable").mode == 0o755


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--stage-apk", type=Path, default=None)
    parser.add_argument("--mihomo-arm64", type=Path, default=None)
    parser.add_argument("--mihomo-amd64", type=Path, default=None)
    args = parser.parse_args()

    repo = Path(__file__).resolve().parents[1]
    version = _version(repo)
    args.out.mkdir(parents=True, exist_ok=True)

    for label in ARCH_LABELS:
        mach = ARCH_ELF_MACHINE[label]
        bin_path = args.mihomo_arm64 if mach == 183 else args.mihomo_amd64
        payload = collect_payload(repo, mihomo_bin=bin_path, elf_machine=mach)
        ipk = args.out / f"VynBox-OpenWrt-24.10-v{version}-{label}.ipk"
        make_ipk(ipk, version=version, arch=label, payload=payload)
        verify_ipk(ipk, label, version, expected_mihomo=bin_path is not None)
        if args.stage_apk:
            stage_apk(args.stage_apk, label, version, payload)
        sha = hashlib.sha256(ipk.read_bytes()).hexdigest()
        print(f"VYNBOX_OPENWRT_IPK {sha}  {ipk.name} ({ipk.stat().st_size} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
