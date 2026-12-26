"""Stage the optional CLI cores into a macOS app bundle (Contents/Resources/cores).

Downloads only pinned upstream release assets, checks the archive SHA-256, the
extracted binary SHA-256 (must also be pinned in lib/cores/bundled_cores.dart)
and the Mach-O CPU type. Binaries are copied byte-for-byte and never re-signed,
so the runtime allowlist keeps matching the published upstream hashes.

Usage: python3 tools/stage_macos_cores.py <VynBox.app> <arm64|x86_64>
"""

import gzip
import hashlib
import io
import struct
import subprocess
import sys
import tarfile
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CPU = {"arm64": 0x0100000C, "x86_64": 0x01000007}
MAX_ARCHIVE = 40 * 1024 * 1024
MAX_DMG = 250 * 1024 * 1024
# name in bundle -> (repo, tag, {arch: (asset, archive sha256, binary sha256)})
CORES = {
    "mihomo-smart": ("Lcy040109/VynBox", "v1.1.5", {
        "arm64": ("VynBox-macOS-v1.1.5-arm64.dmg",
                  "213b3dad62a4f8f8528c26abb7f8464f0f79a3076221e6ea7a8b55ee798b4a67",
                  "09c79cfbe6e1d77b4da0b203391f179e4219b747588207bbdb0df692724550b4"),
        "x86_64": ("VynBox-macOS-v1.1.5-x64.dmg",
                   "6f81fe480727cc7299ec6326d9bb2fe3575e3d1b70238537cffa2b34cecb1005",
                   "d38898b60713487bdf8c27f142332f494d90209aaa8633fade9b3e6405229b28"),
    }),
    "sing-box": ("SagerNet/sing-box", "v1.14.10", {
        "arm64": ("sing-box-1.14.10-darwin-arm64.tar.gz",
                  "6a50c4b429911288d4a204d26d17030f113bd2158d0aa4493960baba52740675",
                  "133114ae2b87a7a6b71f62b098c4b5f6d91c3e12bf57d65b5e8e7db4f898eaed"),
        "x86_64": ("sing-box-1.14.10-darwin-amd64.tar.gz",
                   "f76d7c2a27e2034f142d94b59f3fdd986822dc5ed7b970925e2098704731a993",
                   "bc15eddc1b26b4da89474d2e4001472778673d33d8f96936513d9fc0d47f4529"),
    }),
    "xray": ("XTLS/Xray-core", "v26.11.9", {
        "arm64": ("Xray-macos-arm64-v8a.zip",
                  "233f0c66681cd0726f81a6b2b6ed6a5710869e312047b522e46ed53035bebd26",
                  "1b2d5ebe3a4c332203db24b81a052c6d6688a7f80705090f031b7416013ee1b2"),
        "x86_64": ("Xray-macos-64.zip",
                   "488963e676e06f5e48547f9dd38116aaca8de4234959b4272ae8f284e658dfd0",
                   "e0421c5877c4819f672b5bc56e553502a4e14efcc17ec88691240a5d7f52cc31"),
    }),
    "concord": ("concord-net/concord", "v0.1.1+3", {
        "arm64": ("concord-v0.1.1.3-aarch64-apple-darwin",
                  "63ce5f73edd5478e2ff8ca7e78c97e0e240a9b616a718733059dbdf00830b794",
                  "63ce5f73edd5478e2ff8ca7e78c97e0e240a9b616a718733059dbdf00830b794"),
        "x86_64": ("concord-v0.1.1.3-x86_64-apple-darwin",
                   "c5d2b139020c708194d396a6fe09dbe576999c4ad122b89bb4a5cdf856fd9fb8",
                   "c5d2b139020c708194d396a6fe09dbe576999c4ad122b89bb4a5cdf856fd9fb8"),
    }),
}


def fetch(repo, tag, asset, folder):
    dest = folder / asset
    url = f"https://github.com/{repo}/releases/download/{tag}/{asset}"
    limit = MAX_DMG if asset.endswith(".dmg") else MAX_ARCHIVE
    print(f"Downloading {asset} from {repo}@{tag}...", flush=True)
    subprocess.run([
        "curl", "-q", "--proto", "=https", "--proto-redir", "=https",
        "--silent", "--show-error", "--fail", "--location", "--max-redirs", "4",
        "--connect-timeout", "10", "--max-time", "240", "--retry", "2",
        "--max-filesize", str(limit), "--output", str(dest), url,
    ], stdin=subprocess.DEVNULL, check=True, timeout=300)
    print(f"Downloaded {asset} ({dest.stat().st_size} bytes)", flush=True)
    return dest


def extract(asset, archive_path, name):
    if asset.endswith(".dmg"):
        with tempfile.TemporaryDirectory() as mp:
            print(f"Attaching {asset} to {mp}...", flush=True)
            subprocess.run([
                "hdiutil", "attach", "-nobrowse", "-readonly", "-noautoopen",
                "-noverify", "-mountpoint", mp, str(archive_path),
            ], stdin=subprocess.DEVNULL, check=True, timeout=120)
            try:
                src = Path(mp) / "VynBox.app/Contents/Resources/cores" / name
                print(f"Reading {src}...", flush=True)
                return src.read_bytes()
            finally:
                print(f"Detaching {mp}...", flush=True)
                try:
                    res = subprocess.run(
                        ["hdiutil", "detach", mp, "-quiet"],
                        stdin=subprocess.DEVNULL, timeout=60,
                    )
                    if res.returncode != 0:
                        subprocess.run(
                            ["hdiutil", "detach", mp, "-force", "-quiet"],
                            stdin=subprocess.DEVNULL, timeout=60,
                        )
                except subprocess.TimeoutExpired:
                    subprocess.run(
                        ["hdiutil", "detach", mp, "-force", "-quiet"],
                        stdin=subprocess.DEVNULL, timeout=60,
                    )
    raw = archive_path.read_bytes()
    if asset.endswith(".tar.gz"):
        with tarfile.open(fileobj=io.BytesIO(raw)) as t:
            member, = [m for m in t if m.isfile() and m.name.endswith("/sing-box")]
            return t.extractfile(member).read()
    if asset.endswith(".zip"):
        with zipfile.ZipFile(io.BytesIO(raw)) as z:
            return z.read("xray")
    if asset.endswith(".gz"):
        return gzip.decompress(raw)
    return raw


def sha256_file(path):
    digest = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def main(app, arch):
    app = Path(app)
    if arch not in CPU or not (app / "Contents/Info.plist").is_file():
        raise SystemExit("usage: stage_macos_cores.py <VynBox.app> <arm64|x86_64>")
    pins = (ROOT / "lib/cores/bundled_cores.dart").read_text(encoding="utf8")
    dest = app / "Contents/Resources/cores"
    dest.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        for name, (repo, tag, assets) in CORES.items():
            asset, archive_sha, binary_sha = assets[arch]
            archive_path = fetch(repo, tag, asset, Path(tmp))
            if sha256_file(archive_path) != archive_sha:
                raise SystemExit(f"archive SHA-256 mismatch: {asset}")
            print(f"Verified archive SHA-256 for {asset}", flush=True)
            data = extract(asset, archive_path, name)
            digest = hashlib.sha256(data).hexdigest()
            if digest != binary_sha or digest not in pins:
                raise SystemExit(f"binary SHA-256 not pinned: {name}")
            magic, cputype = struct.unpack_from("<II", data, 0)
            if magic != 0xFEEDFACF or cputype != CPU[arch]:
                raise SystemExit(f"unexpected Mach-O slice: {name}")
            target = dest / name
            target.write_bytes(data)
            target.chmod(0o755)
            print(name, arch, digest, flush=True)


if __name__ == "__main__":
    main(*sys.argv[1:])
