"""Check the Xcode application icon catalog without building a macOS binary."""
import hashlib
import json
import struct
from pathlib import Path

root = Path(__file__).resolve().parents[2]
icons = root / "macos/Runner/Assets.xcassets/AppIcon.appiconset"
entries = json.loads((icons / "Contents.json").read_text())["images"]
if not __debug__:
    raise RuntimeError("Assertions required")
slots = set()
for entry in entries:
    size = int(entry["size"].split("x")[0])
    scale = int(entry["scale"].removesuffix("x"))
    pixels = size * scale
    assert entry["idiom"] == "mac"
    assert entry["filename"] == f"app_icon_{pixels}.png"
    data = (icons / entry["filename"]).read_bytes()
    assert data.startswith(b"\x89PNG\r\n\x1a\n")
    assert struct.unpack_from(">II", data, 16) == (pixels, pixels)
    slots.add((size, scale))

assert len(entries) == len(slots) == 10
assert slots == {(size, scale) for size in (16, 32, 128, 256, 512) for scale in (1, 2)}
assert (icons / "app_icon_1024.png").read_bytes() == (root / "assets/images/icon_black_macOS.png").read_bytes()
assert hashlib.sha256((icons / "app_icon_512.png").read_bytes()).hexdigest() == "fdb6996f516987041336f796497a8e362877b2e034bf82e6f2222bf992b56834"
matched = set()
ico = (root / "assets/images/icon.ico").read_bytes()
for i in range(6, 6 + 16 * struct.unpack_from("<H", ico, 4)[0], 16):
    size = ico[i] or 256
    if size in (16, 32, 64, 128, 256):
        matched.add(size)
        length, start = struct.unpack_from("<II", ico, i + 8)
        assert ico[start:start+length] == (icons / f"app_icon_{size}.png").read_bytes()
assert matched == {16, 32, 64, 128, 256}
print("Verified 10 macOS icon slots and VynBox brand assets.")
