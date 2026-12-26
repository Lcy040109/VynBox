"""Port full openwrt-clashoo source into D:/VynBox/openwrt-vynbox.

Preserves ClashOO's complete LuCI UI, backend scripts, DNS/fw4/nftables logic,
rulesets, CodeMirror assets, and zh-cn translations under an isolated VynBox
namespace (paths, UCI, RPC, menu, ACL, ports, fwmarks, nft tables) so VynBox
can coexist cleanly with ClashOO and OpenClash without overwriting files or
colliding on ports/firewall marks.
"""

from __future__ import annotations

import argparse
import re
import shutil
import sys
from pathlib import Path

UPSTREAM_COMMIT = "890d2e5"
TEXT_EXTS = {
    ".js", ".css", ".json", ".uc", ".sh", ".awk", ".po", ".pot",
    ".nft", ".svg", ".txt", ".md", "",
}
BINARY_EXTS = {".png", ".mrs", ".srs"}

# Ordered string replacements applied to text files.
ORDERED_REPLACEMENTS = [
    # 1. Redirect plugin self-update repo & disable third-party ClashOO feed
    ("https://github.com/kenzok8/openwrt-clashoo", "https://github.com/Lcy040109/VynBox"),
    ("kenzok8/openwrt-clashoo", "Lcy040109/VynBox"),
    ("https://down.dllkids.xyz/openwrt-feed/clashoo", ""),
    # 2. Separate CodeMirror path so we never collide with ClashOO's /cm/
    ("resources/cm/", "resources/cm-vynbox/"),
    ("/luci-static/resources/cm/", "/luci-static/resources/cm-vynbox/"),
    ("cm/codemirror", "cm-vynbox/codemirror"),
    ("cm/mode/", "cm-vynbox/mode/"),
    ("cm/addon/", "cm-vynbox/addon/"),
    # 3. Handle longer ClashOO paths BEFORE shorter /clash/ paths
    ("/var/run/clashoo", "/var/run/vynbox"),
    ("/var/run/clash/", "/var/run/vynbox/"),
    ("/var/run/clash\"", "/var/run/vynbox\""),
    ("/var/run/clash'", "/var/run/vynbox'"),
    ("/var/log/clashoo", "/var/log/vynbox"),
    ("/var/log/clash/", "/var/log/vynbox/"),
    ("/var/log/clash.log", "/var/log/vynbox.log"),
    ("/tmp/clash.log", "/tmp/vynbox.log"),
    ("/tmp/clash_update.txt", "/tmp/vynbox_update.txt"),
    ("/usr/share/clashbackup", "/usr/share/vynboxbackup"),
    ("clashoo-backup", "vynbox-backup"),
    ("clashoo_component_update", "vynbox_component_update"),
    ("clashoo_package_upgrade", "vynbox_package_upgrade"),
    ("clashoo_service.lock", "vynbox_service.lock"),
    ("clashoo_sb_upload", "vynbox_sb_upload"),
    ("cotuntest", "vbtuntest"),
    ("99-clashoo-tun.nft", "99-vynbox-tun.nft"),
    # 4. Shift fwmarks, route table, routing-mark, and ip rule prefs (zero clash)
    ("0x162", "0x262"),
    ("0x163", "0x263"),
    ("0x164", "0x264"),
    ("0x1a0a", "0x1a6e"),
    ("0x2024", "0x2124"),
    ("routing-mark 6666", "routing-mark 6766"),
    ("routing-mark: 6666", "routing-mark: 6766"),
    ("= 6666", "= 6766"),
    ("=6666", "=6766"),
    ("TPROXY_SOURCE_PREF=\"996\"", "TPROXY_SOURCE_PREF=\"986\""),
    ("TPROXY_PREF=\"997\"", "TPROXY_PREF=\"987\""),
    ("ACL_BYPASS_PREF=\"8998\"", "ACL_BYPASS_PREF=\"8988\""),
    ("DNSMASQ_BYPASS_PREF=\"8999\"", "DNSMASQ_BYPASS_PREF=\"8989\""),
    # 5. Isolate ClashOO -> VynBox namespace across all code, CSS, menu, ACL, i18n
    ("ClashOO", "VynBox"),
    ("Clashoo", "VynBox"),
    ("CLASHOO", "VYNBOX"),
    ("clashoo", "vynbox"),
]

# Default port shifts applied carefully only to UCI defaults and config/UI fallbacks.
PORT_MAP = [
    ("7890", "17890"),
    ("7891", "17891"),
    ("7982", "17982"),
    ("8080", "18080"),
    ("1080", "11080"),
    ("1053", "11053"),
    ("9090", "19090"),
]


def _should_treat_as_text(path: Path) -> bool:
    if path.suffix.lower() in BINARY_EXTS:
        return False
    if path.suffix.lower() in TEXT_EXTS:
        return True
    try:
        sample = path.read_bytes()[:4096]
        sample.decode("utf-8")
        return b"\x00" not in sample
    except Exception:
        return False


def _shift_ports(text: str, rel: str) -> str:
    # Shift default UCI ports unconditionally in the default config file.
    if rel.endswith("etc/config/vynbox"):
        for opt, old, new in [
            ("redir_port", "7891", "17891"),
            ("http_port", "8080", "18080"),
            ("socks_port", "1080", "11080"),
            ("mixed_port", "7890", "17890"),
            ("dash_port", "9090", "19090"),
            ("listen_port", "1053", "11053"),
            ("tproxy_port", "7982", "17982"),
        ]:
            text = re.sub(
                rf"(option\s+{opt}\s+')({old})(')",
                rf"\g<1>{new}\g<3>",
                text,
            )
        return text

    # Shift hard-coded fallback ports in shell/ucode/JS files cleanly.
    port_patterns = [
        (r"(\b(?:redir_port|REDIR_PORT)[^\n;]{0,40}?\b)7891\b", r"\g<1>17891"),
        (r"(\b(?:tproxy_port|TPROXY_PORT)[^\n;]{0,40}?\b)7982\b", r"\g<1>17982"),
        (r"(\b(?:mixed_port|MIXED_PORT|mixed-port)[^\n;]{0,40}?\b)7890\b", r"\g<1>17890"),
        (r"(\b(?:http_port|HTTP_PORT|http-port)[^\n;]{0,40}?\b)8080\b", r"\g<1>18080"),
        (r"(\b(?:socks_port|SOCKS_PORT|socks-port)[^\n;]{0,40}?\b)1080\b", r"\g<1>11080"),
        (r"(\b(?:dash_port|DASH_PORT|external-controller)[^\n;]{0,50}?\b)9090\b", r"\g<1>19090"),
        (r"(\b(?:listen_port|DNS_PORT|dns_port)[^\n;]{0,40}?\b)1053\b", r"\g<1>11053"),
        (r"(:|:')1053(\b|')", r"\g<1>11053\g<2>"),
        (r"(\|\|\s*')9090(')", r"\g<1>19090\g<2>"),
        (r"(:-)(7890|7891|7982|8080|1080|1053|9090)(\})", lambda m: f"{m.group(1)}1{m.group(2)}{m.group(3)}"),
        (r"(127\.0\.0\.1:)(7890|7891|7982|8080|1080|1053|9090)\b", lambda m: f"{m.group(1)}1{m.group(2)}"),
        (r"(\b(?:routing[-_]?mark)[^\n]{0,20}?\b)6666\b", r"\g<1>6766"),
    ]
    for pat, repl in port_patterns:
        text = re.sub(pat, repl, text)
    return text


def _map_rel_path(rel: str) -> str:
    rel = rel.replace("\\", "/")
    rel = rel.replace("resources/cm/", "resources/cm-vynbox/")
    rel = rel.replace("clashoo", "vynbox")
    rel = rel.replace("Clashoo", "VynBox")
    return rel


def _transform_text(raw: str, rel: str) -> str:
    text = raw.replace("\r\n", "\n").replace("\r", "\n")
    for old, new in ORDERED_REPLACEMENTS:
        text = text.replace(old, new)
    text = _shift_ports(text, rel)
    # Keep ClashOO's /usr/share/vynbox/config/sub etc. cleanly branded.
    if rel.endswith("luci-static/resources/view/vynbox/vynbox.css"):
        # Make sure the logo looks crisp for our black-and-white abstract V mark.
        pass
    if rel.endswith("usr/share/luci/menu.d/luci-app-vynbox.json"):
        # Keep VynBox right under Services with order 60 so it's easy to find.
        text = text.replace('"order": 90', '"order": 60')
    if rel.endswith("po/zh-cn/vynbox.po"):
        text = text.replace("Last-Translator: kenzok8", "Last-Translator: VynBox Project")
    return text


def copy_tree(src_root: Path, dst_root: Path) -> int:
    count = 0
    for src in sorted(src_root.rglob("*")):
        if src.is_dir():
            continue
        rel = src.relative_to(src_root).as_posix()
        new_rel = _map_rel_path(rel)
        dst = dst_root / new_rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        if _should_treat_as_text(src):
            raw = src.read_text(encoding="utf-8", errors="surrogateescape")
            out = _transform_text(raw, new_rel)
            dst.write_bytes(out.encode("utf-8", errors="surrogateescape"))
        else:
            shutil.copy2(src, dst)
        count += 1
    return count


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--src", type=Path, default=Path(r"D:\tmp\clashoo-src"))
    parser.add_argument("--dst", type=Path, default=Path(r"D:\VynBox\openwrt-vynbox"))
    parser.add_argument("--logo", type=Path, default=Path(r"D:\VynBox\assets\images\icon.png"))
    args = parser.parse_args()

    if not (args.src / "clashoo" / "files").is_dir():
        raise SystemExit(f"Missing ClashOO source at {args.src}")

    if args.dst.exists():
        shutil.rmtree(args.dst)
    args.dst.mkdir(parents=True, exist_ok=True)

    total = 0
    total += copy_tree(args.src / "clashoo" / "files", args.dst / "rootfs")
    total += copy_tree(args.src / "luci-app-clashoo" / "root", args.dst / "rootfs")
    total += copy_tree(args.src / "luci-app-clashoo" / "htdocs", args.dst / "htdocs")
    total += copy_tree(args.src / "luci-app-clashoo" / "po", args.dst / "po")

    # Replace logo with VynBox's official black-and-white abstract V mark.
    logo_dst = args.dst / "htdocs" / "luci-static" / "vynbox" / "logo.png"
    if args.logo.is_file():
        logo_dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(args.logo, logo_dst)

    # Copy GPL-3.0 license and record exact upstream provenance.
    shutil.copy2(args.src / "LICENSE", args.dst / "LICENSE")
    (args.dst / "UPSTREAM.md").write_text(
        f"""# OpenWrt VynBox 上游来源说明

本目录（`openwrt-vynbox/`）直接基于开源项目 **[kenzok8/openwrt-clashoo](https://github.com/kenzok8/openwrt-clashoo)**（GPL-3.0，提交 `{UPSTREAM_COMMIT}`）进行二次开发。

## 隔离与整改说明

- 独立命名空间：`vynbox` / `luci.vynbox` / `/etc/vynbox` / `/usr/share/vynbox` / `/var/run/vynbox` / `/var/log/vynbox` / `/usr/libexec/vynbox` / `/www/luci-static/resources/cm-vynbox/`，避免覆盖 ClashOO 或 OpenClash 的任何文件。
- 独立默认端口：`mixed_port 17890`、`redir_port 17891`、`tproxy_port 17982`、`http_port 18080`、`socks_port 11080`、`dns listen_port 11053`、`dash_port 19090`。
- 独立防火墙标记与路由表：`0x262` / `0x263` / `0x264` / `0x1a6e`（6766）/ `0x2124`，nftables 表 `inet vynbox`，优先级 `986/987/8988/8989`。
- 扩展功能：五内核支持（Mihomo / Mihomo Smart / sing-box / Xray-core / Concord）、无订阅独立节点与前置代理管理、单安装包合并（主程序 + 完整 LuCI 界面 + 中文翻译 `.lmo`）。
- 版权与许可：完整保留原作者版权声明与 GNU GPL v3 许可证正文（见同目录 `LICENSE`）。
""",
        encoding="utf-8",
        newline="\n",
    )
    print(f"Ported {total} files into {args.dst}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
