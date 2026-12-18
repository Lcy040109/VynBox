"""Deterministic OpenWrt opkg (.ipk) & tarball builder + verifier for VynBox.

Builds:
  1. Go lightweight router daemon (`vynbox-router`) for Linux arm64 (aarch64_generic)
     and amd64 (x86_64) with CGO_ENABLED=0 after running `go test -v ./...`.
  2. Real OpenWrt opkg `.ipk` packages (tar-based IPK format accepted by opkg on
     OpenWrt 23.05 / 24.10 and ImmortalWrt):
       - vynbox_<version>-1_aarch64_generic.ipk
       - vynbox_<version>-1_x86_64.ipk
       - luci-app-vynbox_<version>-1_all.ipk
  3. Portable OpenWrt rootfs tarballs:
       - VynBox-<version>-openwrt-arm64.tar.gz
       - VynBox-<version>-openwrt-amd64.tar.gz
  4. Full structural, ELF architecture, control metadata, and SHA-256 verification.
"""

from __future__ import annotations

import gzip
import hashlib
import io
import os
import struct
import subprocess
import sys
import tarfile
from pathlib import Path

FIXED_MTIME = 1766000000


def _add_bytes(
    tf: tarfile.TarFile,
    arcname: str,
    data: bytes,
    mode: int = 0o644,
) -> None:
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
    include_dirs: bool = False,
) -> bytes:
    buf = io.BytesIO()
    with gzip.GzipFile(filename="", mode="wb", fileobj=buf, mtime=FIXED_MTIME) as gz:
        with tarfile.open(fileobj=gz, mode="w", format=tarfile.GNU_FORMAT) as tf:
            ordered = files if preserve_order else sorted(files, key=lambda x: x[0])
            if include_dirs:
                for d in _collect_parent_dirs([name for name, _, _ in ordered]):
                    _add_dir(tf, d)
            for arcname, data, mode in ordered:
                _add_bytes(tf, arcname, data, mode)
    return buf.getvalue()


def _make_ipk(
    out_path: Path,
    *,
    package: str,
    version: str,
    arch: str,
    depends: str,
    description: str,
    data_files: list[tuple[str, bytes, int]],
    conffiles: list[str] | None = None,
    postinst: str | None = None,
    prerm: str | None = None,
) -> None:
    data_tar = _make_tar_gz(data_files, include_dirs=True)
    installed_size = sum(len(d) for _, d, _ in data_files)
    control_text = (
        f"Package: {package}\n"
        f"Version: {version}-1\n"
        f"Depends: {depends}\n"
        f"Section: net\n"
        f"Architecture: {arch}\n"
        f"Installed-Size: {installed_size}\n"
        f"License: GPL-3.0-only\n"
        f"Maintainer: VynBox Project <https://github.com/Lcy040109/VynBox>\n"
        f"Description: {description}\n"
    ).encode("utf-8")

    control_entries: list[tuple[str, bytes, int]] = [("./control", control_text, 0o644)]
    if conffiles:
        control_entries.append(("./conffiles", ("\n".join(conffiles) + "\n").encode("utf-8"), 0o644))
    if postinst:
        control_entries.append(("./postinst", postinst.encode("utf-8"), 0o755))
    if prerm:
        control_entries.append(("./prerm", prerm.encode("utf-8"), 0o755))
    control_tar = _make_tar_gz(control_entries, include_dirs=True)

    # OpenWrt opkg requires ./debian-binary to be the very first member.
    outer = _make_tar_gz(
        [
            ("./debian-binary", b"2.0\n", 0o644),
            ("./control.tar.gz", control_tar, 0o644),
            ("./data.tar.gz", data_tar, 0o644),
        ],
        preserve_order=True,
    )
    out_path.write_bytes(outer)


def _verify_ipk(ipk_path: Path, expected_pkg: str, expected_arch: str, expected_elf_mach: int | None) -> None:
    with tarfile.open(ipk_path, "r:gz") as outer:
        member_list = outer.getmembers()
        assert member_list and member_list[0].name == "./debian-binary", (
            f"{ipk_path.name} first member must be ./debian-binary, got {member_list[0].name if member_list else None}"
        )
        members = {m.name: m for m in member_list}
        assert "./control.tar.gz" in members, f"{ipk_path.name} missing ./control.tar.gz"
        assert "./data.tar.gz" in members, f"{ipk_path.name} missing ./data.tar.gz"
        assert outer.extractfile("./debian-binary").read() == b"2.0\n"

        ctrl_bytes = outer.extractfile("./control.tar.gz").read()
        with tarfile.open(fileobj=io.BytesIO(ctrl_bytes), mode="r:gz") as ctrl:
            ctrl_text = ctrl.extractfile("./control").read().decode("utf-8")
            assert f"Package: {expected_pkg}\n" in ctrl_text, f"bad Package in {ipk_path.name}"
            assert f"Architecture: {expected_arch}\n" in ctrl_text, f"bad Arch in {ipk_path.name}"

        data_bytes = outer.extractfile("./data.tar.gz").read()
        with tarfile.open(fileobj=io.BytesIO(data_bytes), mode="r:gz") as dt:
            data_members = {m.name.rstrip("/"): m for m in dt.getmembers()}
            names = set(dt.getnames())
            assert "." in data_members and data_members["."].isdir(), f"{ipk_path.name} missing root dir entry"
            if expected_elf_mach is not None:
                assert "./usr/bin" in data_members and data_members["./usr/bin"].isdir()
                assert "./usr/bin/vynbox-router" in names
                hdr = dt.extractfile("./usr/bin/vynbox-router").read(20)
                assert hdr[:4] == b"\x7fELF", f"{ipk_path.name} router binary is not ELF"
                mach = struct.unpack("<H", hdr[18:20])[0]
                assert mach == expected_elf_mach, f"{ipk_path.name} e_machine={mach} != {expected_elf_mach}"
            else:
                assert "./www/luci-static/resources/view/vynbox" in data_members
                assert data_members["./www/luci-static/resources/view/vynbox"].isdir()
                assert "./usr/share/rpcd/ucode/luci.vynbox" in names
                assert "./usr/share/rpcd/acl.d/luci-app-vynbox.json" in names


def build_all(repo_dir: Path, out_dir: Path, version: str, go_bin: str) -> list[Path]:
    ow_dir = repo_dir / "openwrt"
    out_dir.mkdir(parents=True, exist_ok=True)

    env = os.environ.copy()
    env["CGO_ENABLED"] = "0"
    subprocess.run([go_bin, "test", "-v", "./..."], cwd=ow_dir, env=env, check=True)

    init_bytes = (ow_dir / "files/etc/init.d/vynbox").read_bytes().replace(b"\r\n", b"\n")
    conf_bytes = (ow_dir / "files/etc/config/vynbox").read_bytes().replace(b"\r\n", b"\n")

    artifacts: list[Path] = []
    for goarch, ipk_arch, elf_mach in (
        ("arm64", "aarch64_generic", 183),
        ("amd64", "x86_64", 62),
    ):
        bin_out = out_dir / f"vynbox-router-{goarch}"
        b_env = env.copy()
        b_env["GOOS"] = "linux"
        b_env["GOARCH"] = goarch
        subprocess.run(
            [go_bin, "build", "-trimpath", "-ldflags=-w -s", "-o", str(bin_out), "."],
            cwd=ow_dir,
            env=b_env,
            check=True,
        )
        bin_bytes = bin_out.read_bytes()
        bin_out.unlink()

        # 1) Tarball (VynBox-<ver>-openwrt-<arch>.tar.gz)
        tgz_path = out_dir / f"VynBox-{version}-openwrt-{goarch}.tar.gz"
        tgz_path.write_bytes(
            _make_tar_gz(
                [
                    ("usr/bin/vynbox-router", bin_bytes, 0o755),
                    ("etc/init.d/vynbox", init_bytes, 0o755),
                    ("etc/config/vynbox", conf_bytes, 0o644),
                ]
            )
        )
        artifacts.append(tgz_path)

        # 2) Real opkg .ipk (vynbox_<ver>-1_<ipk_arch>.ipk)
        ipk_path = out_dir / f"vynbox_{version}-1_{ipk_arch}.ipk"
        _make_ipk(
            ipk_path,
            package="vynbox",
            version=version,
            arch=ipk_arch,
            depends="libc",
            description="VynBox lightweight multi-core proxy router daemon with Bettbox-style Web UI",
            data_files=[
                ("./usr/bin/vynbox-router", bin_bytes, 0o755),
                ("./etc/init.d/vynbox", init_bytes, 0o755),
                ("./etc/config/vynbox", conf_bytes, 0o644),
            ],
            conffiles=["/etc/config/vynbox"],
            postinst="#!/bin/sh\n[ -n \"${IPKG_INSTROOT}\" ] || /etc/init.d/vynbox enable >/dev/null 2>&1 || true\nexit 0\n",
            prerm="#!/bin/sh\n[ -n \"${IPKG_INSTROOT}\" ] || /etc/init.d/vynbox stop >/dev/null 2>&1 || true\nexit 0\n",
        )
        _verify_ipk(ipk_path, "vynbox", ipk_arch, elf_mach)
        artifacts.append(ipk_path)

    # 3) luci-app-vynbox_<ver>-1_all.ipk
    luci_dir = ow_dir / "luci-app-vynbox"
    luci_files: list[tuple[str, bytes, int]] = []
    for sub, prefix in (("root", "."), ("htdocs", "./www")):
        base = luci_dir / sub
        for f in sorted(base.rglob("*")):
            if f.is_file():
                rel = f.relative_to(base).as_posix()
                arc = f"{prefix}/{rel}"
                raw = f.read_bytes().replace(b"\r\n", b"\n")
                mode = 0o755 if rel.endswith("luci.vynbox") else 0o644
                luci_files.append((arc, raw, mode))

    luci_ipk = out_dir / f"luci-app-vynbox_{version}-1_all.ipk"
    _make_ipk(
        luci_ipk,
        package="luci-app-vynbox",
        version=version,
        arch="all",
        depends="luci-base, ucode, rpcd-mod-ucode",
        description="LuCI web management & ClashOO bridge for VynBox Multi-Core Proxy Platform",
        data_files=luci_files,
        postinst="#!/bin/sh\n[ -n \"${IPKG_INSTROOT}\" ] || { /etc/init.d/rpcd reload >/dev/null 2>&1 || true; rm -rf /tmp/luci-indexcache /tmp/luci-modulecache/; }\nexit 0\n",
    )
    _verify_ipk(luci_ipk, "luci-app-vynbox", "all", None)
    artifacts.append(luci_ipk)

    for art in artifacts:
        sha = hashlib.sha256(art.read_bytes()).hexdigest()
        print(f"OPENWRT_ARTIFACT {sha}  {art.name} ({art.stat().st_size} bytes)")
    return artifacts


def main() -> int:
    repo = Path(__file__).resolve().parents[1]
    version = sys.argv[1] if len(sys.argv) > 1 else "1.1.0"
    out_dir = Path(sys.argv[2]) if len(sys.argv) > 2 else repo / "dist" / "openwrt"
    go_bin = sys.argv[3] if len(sys.argv) > 3 else r"D:\tmp\islet-build-1218\go\bin\go.exe"
    build_all(repo, out_dir, version, go_bin)
    return 0


if __name__ == "__main__":
    sys.exit(main())
