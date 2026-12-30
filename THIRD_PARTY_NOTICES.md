# 第三方项目与版权

VynBox 保留仓库中的 [GNU GPL v3 许可证正文](LICENSE) 和上游源码版权声明。以下链接用于定位上游源码、许可证与构建版本。第三方组件保留各自许可，不因随附分发改变授权条件。

| 项目 | 用途与来源 |
| --- | --- |
| [Bettbox](https://github.com/appshubcc/Bettbox) 与 [FlClash](https://github.com/chen08209/FlClash) | Flutter 客户端、桌面集成、界面基础与 Android Concord C ABI/JSON-RPC 集成参考（FlClash `v0.9.7`），GPL v3 |
| [HacBox](https://github.com/hacrubin/HacBox/tree/76a2112) | 界面风格融合设计参考、24 国城市地标全景矢量轮廓与官方网站（`site/`）Prism 视觉样式及文档门户组件参考（Copyright (C) 2026 hacrubin，GPL-3.0-or-later）；遵守其 GPL v3 第 7 条 NOTICE 声明，VynBox 客户端与官网均保持完全独立品牌、名称、Logo 与真实自研截图，未复用 HacBox 名称或商标标识 |
| [Mihomo](https://github.com/MetaCubeX/mihomo/tree/v1.19.35) | 主内核及 Windows 试用组合的独立 CLI，GPL v3。嵌入版依赖及本地调整另见 [core/go.mod](core/go.mod) 和 core 源码 |
| [Mihomo Smart](https://github.com/vernesong/mihomo/tree/1348c4d) | 可选 Smart CLI，GPL v3 |
| [sing-box](https://github.com/SagerNet/sing-box/tree/v1.14.9) | 可选协议内核，参见 [上游许可](https://github.com/SagerNet/sing-box/blob/v1.14.9/LICENSE) |
| [Xray-core](https://github.com/XTLS/Xray-core/tree/v26.11.9) | 可选协议内核，MPL 2.0 |
| [Concord](https://github.com/concord-net/concord/tree/fcd534e14290150415c52bff02509ad330499105) | 第五独立 Rust 代理内核（固定版本 `v0.1.1+3`，提交 `fcd534e14290150415c52bff02509ad330499105`），GPL-3.0-or-later；随 Android APK 分发由该固定提交构建的 `libconcord.so`，随 Windows/macOS 安装包及 OpenWrt 独立包 `vynbox-core-concord` 分发未修改官方二进制，保留原作者版权与对应源码获取链接 |
| [openwrt-clashoo](https://github.com/kenzok8/openwrt-clashoo/tree/890d2e5) | VynBox OpenWrt 路由器版完整二次开发基础（`openwrt-vynbox/`，包含完整 LuCI 界面、后端服务、DNS/fw4/nftables 脚本、规则集与简体中文翻译），GPL-3.0；保留原作者版权与完整许可证 |
| [one-ip](https://github.com/zhihui-hu/one-ip) 与 [ip.040130.xyz](https://ip.040130.xyz/) | 网络检测中心默认对接的在线 IP 质量与诊断 API 服务参考（`zhihui-hu/one-ip`，AGPL-3.0）。VynBox 仅通过洁净室编写的独立 HTTP 客户端调用公开 API 接口（未复制任何 AGPL-3.0 源码），完整遵守上游许可与第三方数据服务使用规范 |
| [OpenWrt](https://github.com/openwrt/openwrt)、[LuCI](https://github.com/openwrt/luci)、[apk-tools](https://gitlab.alpinelinux.org/alpine/apk-tools) | 平台、管理界面与软件包格式和工具 |
| ClashOO | 路由器桥接与设备策略兼容目标。包内不含 ClashOO 固件或私有配置，已有上游版权标识继续保留 |
| [Flutter](https://github.com/flutter/flutter) 与 [Dart](https://github.com/dart-lang/sdk) | 跨平台框架与运行时，依赖版本见 [pubspec](pubspec.yaml)，随应用附带的许可清单见 Flutter 的 NOTICES 文件 |

Windows 可选包中的命令行程序来自对应上游发行构建，未修改其二进制。文件名与 SHA-256 白名单见 [session.dart](lib/features/cross_core/session.dart)。Android 的打包与校验逻辑见 [android_cores.py](tools/android_cores.py)。LuCI 和路由器包不捆绑外部代理内核。用户导入的第三方内核和配置不随本仓库分发。

## Apple 预览

静态内核来自仓库内 [Mihomo 源码](core/Clash.Meta)，版本依据为 [v1.19.35 的 GPL v3 正文](https://github.com/MetaCubeX/mihomo/blob/v1.19.35/LICENSE)，不使用默认分支的许可摘要。网络栈包含 [MetaCubeX/sing-tun v0.4.29](https://github.com/MetaCubeX/sing-tun/blob/v0.4.29/LICENSE) 和 [gVisor 分支 e2cbcd6e7400](https://github.com/MetaCubeX/gvisor/blob/e2cbcd6e7400/LICENSE)。完整依赖与散列见 core/go.mod、core/go.sum。Apple 桥接、配置校验及配置恢复修改均随对应标签开源。
[sing-box-for-apple](https://github.com/SagerNet/sing-box-for-apple) 与 [v2rayNG](https://github.com/2dust/v2rayNG) 为实现调研参考，不随 IPA 分发。另见[版本记录](docs/APPLE_TESTS.md)。

iOS 开发版保留 Mihomo 与 gVisor 数据包处理层，新增可选的 [sing-box v1.14.9 出站模块](https://github.com/SagerNet/sing-box/tree/v1.14.9/protocol)（[GPLv3 或更高版本](https://github.com/SagerNet/sing-box/blob/v1.14.9/LICENSE)）。Apple 静态库的独立依赖和校验值见 [apple.mod](core/apple.mod) 与 [apple.sum](core/apple.sum)。未包含完整 sing-box 配置运行时。
