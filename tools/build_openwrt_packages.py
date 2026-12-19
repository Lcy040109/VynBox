"""Build 24.10 IPKs, portable bundles and optional 25.12 APKs from one payload."""

from __future__ import annotations

import argparse
import gzip
import hashlib
import io
import os
import re
import struct
import subprocess
import sys
import tarfile
import tempfile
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


def _verify_ipk(ipk_path: Path, expected_pkg: str, expected_arch: str,
                expected_elf_mach: int | None, version: str, files: Payload) -> None:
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
            assert f"Version: {version}-1\n" in ctrl_text
            if expected_elf_mach:
                assert ctrl.extractfile("./conffiles").read() == (UCI + "\n").encode()

        data_bytes = outer.extractfile("./data.tar.gz").read()
        with tarfile.open(fileobj=io.BytesIO(data_bytes), mode="r:gz") as dt:
            data_members = {m.name.rstrip("/"): m for m in dt.getmembers()}
            names = set(dt.getnames())
            assert {m.name for m in dt if not m.isdir()} == {path for path, _, _ in files}
            for path, content, mode in files:
                assert dt.getmember(path).mode == mode and dt.extractfile(path).read() == content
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


Payload = list[tuple[str, bytes, int]]
ROUTER_ARCHES = {
    "arm64": (183, ("aarch64_cortex-a53", "aarch64_generic")),
    "amd64": (62, ("x86_64",)),
}
UCI = "/etc/config/vynbox"
HOOK = """#!/bin/sh
[ -z "$IPKG_INSTROOT" ] && [ "$IPKG_NO_SCRIPT" != 1 ] || exit 0
"""
ENABLE = HOOK + "/etc/init.d/vynbox enable\n"
STOP = HOOK + "/etc/init.d/vynbox stop || exit 1\n"
LUCI_RELOAD = HOOK + "/etc/init.d/rpcd reload || exit 1\n"
LUCI_FILES = (
    "root/usr/share/luci/menu.d/luci-app-vynbox.json",
    "root/usr/share/rpcd/acl.d/luci-app-vynbox.json",
    "root/usr/share/rpcd/ucode/luci.vynbox",
    "htdocs/luci-static/resources/view/vynbox/overview.js",
)


def _version(repo: Path) -> str:
    text = (repo / "pubspec.yaml").read_text(encoding="utf-8")
    found = re.findall(r"^version:\s*(\d+\.\d+\.\d+)(?:\+\d+)?\s*$", text, re.M)
    if len(found) != 1:
        raise ValueError("Expected one numeric release version in pubspec.yaml")
    return found[0]


def _read(source: Path) -> bytes:
    if source.is_symlink() or not source.is_file():
        raise ValueError(f"Missing or unsafe package input: {source}")
    return source.read_bytes().replace(b"\r\n", b"\n")


def _router(ow: Path, binary: bytes, machine: int) -> Payload:
    if binary[:6] != b"\x7fELF\x02\x01" or struct.unpack_from("<H", binary, 18)[0] != machine:
        raise ValueError("Expected a matching little endian 64-bit Linux executable")
    conf = _read(ow / "files/etc/config/vynbox")
    for key, value in [(b"token", b"''"), (b"enabled", b"'0'"), (b"listen", b"'127.0.0.1:9099'")]:
        settings = re.findall(rb"^[ \t]*option[ \t]+" + key + rb"[ \t]+([^\n]*)$", conf, re.M)
        if settings != [value]:
            raise ValueError("Refusing to ship unsafe router defaults")
    return [
        ("./usr/bin/vynbox-router", binary, 0o755),
        ("./etc/init.d/vynbox", _read(ow / "files/etc/init.d/vynbox"), 0o755),
        ("." + UCI, conf, 0o600),
        ("./lib/upgrade/keep.d/vynbox", b"/etc/vynbox/\n", 0o644),
    ]


def _luci(ow: Path) -> Payload:
    result = []
    version = _version(ow.parent)
    for source in LUCI_FILES:
        kind, rel = source.split("/", 1)
        prefix = "./www" if kind == "htdocs" else "."
        mode = 0o755 if rel.endswith("/luci.vynbox") else 0o644
        content = _read(ow / "luci-app-vynbox" / source)
        if rel.endswith("/luci.vynbox"):
            content, count = re.subn(
                rb"(?m)^const RELEASE_VERSION = '\d+\.\d+\.\d+';$",
                f"const RELEASE_VERSION = '{version}';".encode(), content,
            )
            if count != 1:
                raise ValueError("Expected a single LuCI release version")
        result.append((f"{prefix}/{rel}", content, mode))
    return result


def _stage_apk(stage: Path, label: str, files: Payload, version: str) -> None:
    """Prepare portable input tarballs. Only apk-tools writes the .apk file."""
    stage.mkdir(parents=True, exist_ok=True)
    luci = label == "LuCI-all"
    name = "luci-app-vynbox" if luci else "vynbox"
    prefix = "lib/apk/packages/" + name
    data = [(path.removeprefix("./"), content, mode) for path, content, mode in files]
    listing = "".join(f"/{path}\n" for path, _, _ in sorted(data))
    data.append((prefix + ".list", listing.encode(), 0o644))
    if not luci:
        conf = next(value for path, value, _ in files if path == "." + UCI)
        record = f"{UCI} {hashlib.sha256(conf).hexdigest()}\n"
        data.append((prefix + ".conffiles", (UCI + "\n").encode(), 0o644))
        data.append((prefix + ".conffiles_static", record.encode(), 0o644))
    hashes = "".join(f"{hashlib.sha256(value).hexdigest()}  {path}\n" for path, value, _ in data)
    entries = [("files/" + path, value, mode) for path, value, mode in data]
    entries += [
        ("VERSION", f"{version}\n".encode(), 0o644),
        ("SHA256SUMS", hashes.encode(), 0o644),
        ("post-install", (LUCI_RELOAD if luci else ENABLE).encode(), 0o755),
    ]
    if not luci:
        entries.append(("pre-deinstall", STOP.encode(), 0o755))
    archive = _make_tar_gz(entries, include_dirs=True)
    (stage / f"{label}.tar.gz").write_bytes(archive)


def _package(out: Path, stage: Path | None, version: str, label: str,
             files: Payload, machine: int | None) -> Path:
    luci = machine is None
    name = "luci-app-vynbox" if luci else "vynbox"
    arch = "all" if luci else label
    path = out / f"VynBox-OpenWrt-24.10-v{version}-{label}.ipk"
    _make_ipk(
        path,
        package=name,
        version=version,
        arch=arch,
        depends="luci-base, ucode, rpcd-mod-ucode" if luci else "libc",
        description="LuCI integration for VynBox" if luci else "VynBox router daemon and Web UI",
        data_files=files,
        conffiles=None if luci else [UCI],
        postinst=LUCI_RELOAD if luci else ENABLE,
        prerm=None if luci else STOP,
    )
    _verify_ipk(path, name, arch, machine, version, files)
    if stage:
        _stage_apk(stage, label, files, version)
    return path


def _compile(ow: Path, go_bin: str, env: dict[str, str], goarch: str) -> bytes:
    version = _version(ow.parent)
    with tempfile.TemporaryDirectory() as temp:
        exe = Path(temp) / "vynbox-router"
        subprocess.run(
            [go_bin, "build", "-buildvcs=false", "-trimpath",
             f"-ldflags=-w -s -X main.releaseVersion={version}", "-o", str(exe), "."],
            cwd=ow, env={**env, "GOOS": "linux", "GOARCH": goarch}, check=True,
        )
        return exe.read_bytes()


def build_all(repo_dir: Path, out_dir: Path, version: str, go_bin: str,
              stage: Path | None = None) -> list[Path]:
    if version != _version(repo_dir):
        raise ValueError("Requested version differs from pubspec.yaml")
    if not __debug__:
        raise RuntimeError("Package verification requires Python assertions")
    ow = repo_dir / "openwrt"
    out_dir.mkdir(parents=True, exist_ok=True)
    env = {**os.environ, "CGO_ENABLED": "0"}
    subprocess.run([go_bin, "test", "-count=1", "-v", "./..."], cwd=ow, env=env, check=True)
    artifacts: list[Path] = []
    for goarch, (machine, labels) in ROUTER_ARCHES.items():
        files = _router(ow, _compile(ow, go_bin, env, goarch), machine)
        tgz = out_dir / f"VynBox-{version}-openwrt-{goarch}.tar.gz"
        tgz.write_bytes(_make_tar_gz([(p[2:], d, m) for p, d, m in files]))
        artifacts.append(tgz)
        for label in labels:
            artifacts.append(_package(out_dir, stage, version, label, files, machine))
    artifacts.append(_package(out_dir, stage, version, "LuCI-all", _luci(ow), None))
    for art in artifacts:
        sha = hashlib.sha256(art.read_bytes()).hexdigest()
        print(f"OPENWRT_ARTIFACT {sha}  {art.name} ({art.stat().st_size} bytes)")
    return artifacts


def main() -> int:
    repo = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("version", nargs="?", help="Optional version assertion for older callers")
    parser.add_argument("output", nargs="?", type=Path)
    parser.add_argument("go", nargs="?")
    parser.add_argument("--out", type=Path)
    parser.add_argument("--go-bin")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--stage-apk", type=Path, help="Prepare inputs for tools/openwrt_apk.sh")
    mode.add_argument("--apk", action="store_true", help="Also build APKs using local Linux apk-tools 3")
    args = parser.parse_args()
    out = args.out or args.output or repo / "dist/openwrt"
    version = args.version or _version(repo)
    go = args.go_bin or args.go or "go"
    if args.apk:
        with tempfile.TemporaryDirectory() as stage:
            build_all(repo, out, version, go, Path(stage))
            subprocess.run(["sh", str(repo / "tools/openwrt_apk.sh"), stage, str(out)], check=True)
    else:
        build_all(repo, out, version, go, args.stage_apk)
    return 0


if __name__ == "__main__":
    sys.exit(main())
