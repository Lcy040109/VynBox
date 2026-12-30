<div align="center">

<img src="assets/images/icon.png" alt="VynBox Logo" width="128" height="128" />

# VynBox

### **One Box. Multiple Cores.** · 一软多核，自由连接

**现代化跨平台统一多内核网络代理平台**  
一套极简一致的原生界面，统一驾驭 **Mihomo · Mihomo Smart · sing-box · Xray-core · Concord** 五大开源代理内核。

[![Website](https://img.shields.io/badge/Website-VynBox%20%E5%AE%98%E7%BD%91-00897B?style=flat-square)](https://lcy040109.github.io/VynBox/)
[![Release](https://img.shields.io/github/v/release/Lcy040109/VynBox?style=flat-square&color=111111&label=Release)](https://github.com/Lcy040109/VynBox/releases)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-222222?style=flat-square)](./LICENSE)
[![Platforms](https://img.shields.io/badge/Platforms-Android%20%7C%20Windows%20%7C%20macOS%20%7C%20iOS%20%7C%20OpenWrt-333333?style=flat-square)](https://github.com/Lcy040109/VynBox/releases)
[![Cores](https://img.shields.io/badge/Cores-Mihomo%20%7C%20Smart%20%7C%20sing--box%20%7C%20Xray%20%7C%20Concord-000000?style=flat-square)](#核心架构与内核矩阵)

🌐 **官方网站**：<https://lcy040109.github.io/VynBox/> · 📖 **在线文档**：<https://lcy040109.github.io/VynBox/docs/>

[官方网站](https://lcy040109.github.io/VynBox/) · [在线文档](https://lcy040109.github.io/VynBox/docs/) · [立即下载 Releases](https://github.com/Lcy040109/VynBox/releases) · [网络检测矩阵](./docs/NETWORK_DIAGNOSTICS_MATRIX.md) · [完整能力矩阵](./docs/CORE_COMPATIBILITY_MATRIX.md) · [全格式通用订阅](#全格式通用订阅导入) · [OpenWrt 路由组件](#openwrt-轻量路由组件) · [安全边界与合规](#安全设计与诚实边界)

</div>

---

## 为什么选择 VynBox？

VynBox 将内核选择、节点管理和规则配置放在同一个客户端里。用户可以按设备和协议选择适合的内核。

- **全平台网络检测中心与严格真实公网出口核验（v2.2.0 – v2.2.1 新增）**：内置 18 项诊断工具的网络检测中心（默认对接 `https://ip.040130.xyz/`，支持切换自有 **VynIP** 或自定义检测服务）、节点列表单节点/批量 IP 质量检测与链式落地可视化；首页四套风格统一严格以设备当前实测公网出口为准（未连代理或仅选节点时展示本地真实公网 IP 与纯净度/风险分，代理连接并核验出口后才切换代理出口与城市地标），OpenWrt 概览页同步对齐。
- **内置 Tailscale / Headscale 五内核组网与本机 AI / MCP 控制台（v2.1.0 新增）**：内置 **Tailscale 组网控制台**，支持官方 Tailscale 与自建 Headscale、Auth Key 自动脱敏、MagicDNS 与实时对等节点状态，并按五内核能力自动适配（Concord 自动提升 `mesh.tailscale`、Mihomo/Smart 原生节点与 `getOverlayStatus`、sing-box `endpoints`、Xray-core 诚实提示并一键切换）；同时内置仅监听 `127.0.0.1` 的 **Streamable HTTP MCP 服务端**（Bearer 常时间鉴权 + 默认只读安全模式 + `dryRun` 预演 + 审计日志 + 一键生成 Cursor / Claude Desktop / Codex CLI 配置）。
- **四套现代主页风格与真 OLED 纯黑视觉体系（v2.0.0 全新升级）**：内置 **城市地标全景（24 国/地区矢量天际线）**、**经典卡片（可拖拽编辑布局）**、**沉浸聚光** 与 **极简列表** 四种主页风格随时一键切换；支持 **浅色 / 深色 / 真 OLED 纯黑（`#000000`）** 主题、8 套精选个性化强调色、双曲线实时流量波形与动态五内核能力条，完整兼容旧版配置与订阅数据。
- **一软五核，默认 Concord 驱动**：`v1.3.0` 起在 Android、Windows、macOS（及安装 `vynbox-core-concord` 后的 OpenWrt）默认首选 **Concord**（Rust）作为开箱内核；并可一键自由切换 **Mihomo**、**Mihomo Smart**、**sing-box** 与 **Xray-core**，Android 端单 VPN 统一接管无端口/TUN 争抢，桌面端支持独立内核校验、版本锁定、历史回滚与异常自动恢复。
- **全格式通用订阅，来者不拒**：自动识别 **Clash / Mihomo YAML**、**Base64 / V2Ray 分享链接订阅**（`vless://` `vmess://` `trojan://` `ss://` `hysteria2://` `hy2://` `tuic://` `socks5://`）、**sing-box JSON** 与 **Xray JSON**，支持 URL 订阅、本地文件、剪贴板与扫码直导；同时保留「统一配置自动转换」与「内核原生 JSON」双模式。
- **工程级安全门禁，拒绝静默泄漏**：内核二进制 SHA-256 完整性校验、切换失败自动回滚、切换期门控暂停转发与 DNS 中继、策略组隐藏 `REJECT` 防直连泄漏拦截、无 `no-resolve` IP 拒绝规则保护、禁止 TLS 明文降级与服务端证书固定校验误译、强制本机回环监听。
- **真正跨端延伸至路由器**：除 **Android ARM64**（专属 RSA-4096 正式发布签名）与 **Windows AMD64**（安装版 + 免安装便携版）外，独立构建零外部依赖的 **OpenWrt 轻量路由守护进程**（`linux/arm64` & `linux/amd64`）与内嵌 Web 管理面板。
- **纯净开源，零商业遥测**：移除全部上游第三方崩溃遥测与外部签名凭据，应用数据目录、包名（`com.vynbox.client`）与更新通道完全独立隔离。

---

## 核心架构与内核矩阵

| 内核 | 上游仓库 | 当前集成版本 | 开源许可证 | Android ARM64 | Windows AMD64 | 定位与特点 |
| :--- | :--- | :---: | :---: | :---: | :---: | :--- |
| **Concord（默认内置）** | `concord-net/concord` | `v0.1.1+3` | GPL-3.0-or-later | 默认内置，随 APK 内置 `libconcord.so`（进程内 C ABI/JNI，16 KB 对齐） | 默认内置，内置 `cores/concord.exe`（macOS 含 `concord`） | Rust 默认独立内核，原生 Clash YAML / `type: smart` / `dialer-proxy` / XHTTP / JSON-RPC & REST API；OpenWrt 安装 `vynbox-core-concord` 后自动设为默认 |
| **Mihomo（经典内置）** | `MetaCubeX/mihomo` | `v1.19.35` | GPL-3.0 | 内置原生 FFI/JNI + TUN | 内置独立进程 + IPC | 经典稳定内核，随时可一键切换 |
| **Mihomo Smart** | `vernesong/mihomo` | `alpha-smart-1348c4d` | GPL-3.0 | 随 APK 原生集成 | 随包内置独立进程 | Mihomo 衍生变体，原生支持 Smart 策略组与完整 Clash 规则 |
| **sing-box** | `SagerNet/sing-box` | `v1.14.9` | GPL-3.0-or-later | 随 APK 集成（限 4 KB 页设备） | 随包内置独立进程 | 现代化多协议与高级路由内核，支持 Hysteria2 / TUIC / REALITY |
| **Xray-core** | `XTLS/Xray-core` | `v26.11.9` | MPL-2.0 | 随 APK 原生集成 | 随包内置独立进程 | 专业协议引擎，支持 VLESS / REALITY / XHTTP / gRPC / WS / Trojan |

> **完整分层对比**：查看协议、安全层、传输层、策略组、防泄漏门禁与跨平台实测边界的逐项明细，请阅读 [**多内核能力与兼容矩阵（CORE_COMPATIBILITY_MATRIX.md）**](./docs/CORE_COMPATIBILITY_MATRIX.md)（App 内「更多 → 内核管理中心 → 多内核能力矩阵」亦可随时离线查阅）。
>
> **Android 单 VPN 安全架构**：同一时间仅由内置网络层唯一持有系统 `VpnService` 与 TUN 文件描述符；切至 Smart / sing-box / Xray / Concord 时，后端仅加载经 PackageManager 安装且通过完整性校验的原生库（其中 Concord 通过 `libconcord.so` 官方 C ABI/JNI 进程内运行并绑定 `VpnService.protect`），通过随机本机回环认证端口安全协同，**不要求 Root、不关闭 SELinux、不执行应用可写目录动态代码**。

---

## 全格式通用订阅导入

无需借助第三方在线订阅转换网站，本地离线完成格式识别与转换：

| 输入格式 | 支持来源 | 协议与传输覆盖 |
| :--- | :--- | :--- |
| **Clash / Mihomo YAML** | 订阅 URL / 本地文件 / 剪贴板 / 扫码 | 原样保留，支持 `select` / `url-test` / `fallback` / `load-balance` / `smart`、常规 `dns`/`hosts`/`sniffer` 区块自动兼容处理 |
| **V2Ray / Base64 分享链接** | 订阅 URL（含 gzip/deflate）/ 文本文件 / 剪贴板 / 扫码 | `vless://`（含 REALITY + uTLS + Flow）、`vmess://`、`trojan://`、`ss://`（SIP002 & Legacy）、`hysteria2://` / `hy2://`、`tuic://`、`socks5://` |
| **sing-box JSON / Xray JSON** | 订阅 URL / 本地 JSON / 剪贴板 / 原生配置模式 | 自动转为统一配置供四内核共享；也可在内核管理中心切换「原生配置模式」直接驱动目标内核全部高级特性 |

---

## 下载与快速开始

前往 [VynBox 官方网站](https://lcy040109.github.io/VynBox/) 或 [GitHub Releases](https://github.com/Lcy040109/VynBox/releases) 选择正式版，先核对 SHA256SUMS.txt。详见 [按平台安装、升级与回退](INSTALL.md)、[更新日志](CHANGELOG.md)、[网络检测矩阵](./docs/NETWORK_DIAGNOSTICS_MATRIX.md) 和 [第三方声明](THIRD_PARTY_NOTICES.md)。

| 平台 | v2.2.2 安装包 | 使用范围 |
| --- | --- | --- |
| Android ARM64 | `VynBox-Android-v2.2.2-arm64-v8a.apk` | 仅手机或平板，原签名 + 16 KB 对齐，内置全部五核（**默认 Concord `libconcord.so`**）、物理网络 / `VpnService.protect()` 真直连绕过、四套主页风格、OLED 纯黑、网络检测中心与应用内新版本推送 |
| Windows x64 | `VynBox-Windows-v2.2.2-x64.exe` | 安装版与 Portable.zip 均内置全部五核（**默认 Concord**）、Tailscale / 本机回环 MCP 控制台与多源交叉验证网络检测中心，另提供独立 Optional-Cores.zip |
| OpenWrt / ImmortalWrt 24.10 | `VynBox-OpenWrt-24.10-v2.2.2-架构.ipk` | 单包合并（内置 `mihomo` 稳定版，进入 **系统 → 五内核管理** 或 **概览页内核栏** 可按需一键下载切换五内核，亦提供独立 `vynbox-core-concord` 包） |
| OpenWrt / ImmortalWrt 25.12 | `VynBox-OpenWrt-25.12-v2.2.2-架构.apk` | 单包合并（apk-tools）；内置五内核一键下载切换与物理 WAN 绕过出口检测，亦可单独安装 `vynbox-core-concord`。不可用于 Android |
| macOS、iOS、iPadOS | 两种 DMG 和通用 IPA | [Apple 支持范围与签名条件](docs/APPLE.md)；Mac（ARM64 / Intel）内置五核默认 Concord，通用 IPA 需自行签名 |

### 本地节点

在配置页的节点管理里，从剪贴板、手动输入、文件或 Android 手机扫码添加节点。未配置订阅时，保存首个启用并应用到托管配置的普通代理节点后，会自动生成「本地节点」。在代理页展开「手动选择」，选中节点后启动。节点独立保存，配置模板不包含密码。

要经前置代理连接，请先把前置节点设为常规节点，再编辑落地节点，选择前置和代理组。统一模式下，Mihomo、Smart 与 Concord 使用 `dialer-proxy`，sing-box 使用 `detour`，Xray 使用 `streamSettings.sockopt.dialerProxy`。外部内核只支持能转换的节点与策略组，原生 JSON 模式独立管理。Concord 会校验缺失目标与环路，禁止静默降级为直连。

## OpenWrt 轻量路由组件

`openwrt-vynbox/` 直接基于 [kenzok8/openwrt-clashoo](https://github.com/kenzok8/openwrt-clashoo)（GPL-3.0）完整开源源码二次开发，已整合为**单一安装包**（无需再分别安装 `LuCI-all`），内置完整概览/配置/系统界面、简体中文 `.lmo` 词典、规则集、独立节点管理与官方 `mihomo`（安装于隔离路径 `/usr/libexec/vynbox/mihomo-stable`，不覆盖 `/usr/bin/mihomo`）。默认端口与防火墙标记与 ClashOO / OpenClash 完整隔离（`17890/17891/17982/18080/11080/11053/19090`，表 `inet vynbox`，标记 `0x262/0x263/0x264/0x1a6e/0x2124`）。选择 `aarch64_cortex-a53`（含 Cudy TR3000 对应固件）、`aarch64_generic` 或 `x86_64`。

### 构建和发布

版本由 pubspec.yaml 确定。保留已有工作流，新增 [平台验证与预发布](.github/workflows/vynbox-release.yml)。手动运行仅验证构建。自 v1.1.3 起，匹配版本的标签触发独立任务。v1.1.5 由维护者离线签名并生成草稿，补齐 Apple 文件并核对所有摘要后再正式发布。发布任务要求所有目标通过且 Android 证书指纹匹配。需要通过仓库 Actions Secrets 配置 VYNBOX_KEYSTORE_B64、VYNBOX_STORE_PASSWORD、VYNBOX_KEY_ALIAS、VYNBOX_KEY_PASSWORD。不要将签名材料写入源码或日志。[Apple 独立构建](.github/workflows/apple-check.yml)提供 DMG 和未签名 IPA 验证与预发布，Linux 桌面暂不参与新版发布。

在可运行 Go 和 Python 3 的构建机执行下列命令。APK 阶段在 Linux 的 apk-tools 3.x 环境中执行，示例使用独立容器。

```sh
python3 tools/build_openwrt_packages.py --out dist/openwrt --stage-apk dist/openwrt-stage
docker run --rm -v "$PWD:/work" -w /work alpine:3.23 sh tools/openwrt_apk.sh dist/openwrt-stage dist/openwrt
python3 tools/verify_openwrt_packages.py dist/openwrt-stage dist/openwrt
```

## 安全设计与诚实边界

VynBox 坚持**透明披露能力边界，绝不虚假宣传未验证项**：

- **安全防护机制**：
  - 核心管理内置 **SHA-256 校验**、**版本锁定**、**历史版本回滚**与**冷启动防篡改自动回退**；
  - 统一转换阶段对策略组隐藏 `REJECT` 与兜底/后续 `DIRECT` 泄漏、无 `no-resolve` 的 IP 拒绝规则、TLS 明文降级、服务端证书固定 `fingerprint` 均执行严格阻断；
  - 首次启动强制展示**免责声明**，阅读后可点击“一键复制并填写”或手动输入，再点击“同意”进入应用。填写不会自动确认，也不会覆盖系统剪贴板。
- **已知限制**：
  - 自动化静态分析、单元/安全回归测试与 `mihomo-smart` / `sing-box v1.14.9` / `Xray-core v26.11.9` 真实二进制本地预检/回环零泄漏测试均已通过；**真机实网多内核连续切换、IPv4/IPv6/DNS 外网防漏与复杂网络切换仍在持续实测完善中**，请勿直接用于高敏感生产环境；
  - Android 端外部后端（Smart / sing-box / Xray）当前会安全阻断无法保留域名策略的 UDP 流量（普通 IP 型 UDP 正常转发），可能影响部分 QUIC / 语音 / 游戏连接；`sing-box` 上游 ELF 仅支持 4 KB 内存页设备（16 KB 页设备会自动隐藏该内核以防崩溃）；
  - Windows 安装程序尚未配置商业代码签名证书（首次运行可能出现 SmartScreen 提示）；桌面端独立外部内核当前提供本机回环代理，系统 VPN 接管默认由内置 Mihomo 负责。

---

## 演进路线（Roadmap）

- [x] **阶段一 ~ 二**：客户端基线验证、全平台图标与数据隔离
- [x] **阶段三**：双内核架构、Mihomo Smart 集成、核心管理中心（版本锁 / 完整性校验 / 历史回滚）与 OpenWrt 轻量组件
- [x] **阶段四**：Android & Windows 四内核集成（Mihomo / Smart / sing-box / Xray-core）、全格式通用订阅导入转换、正式发布签名与安全边界加固
- [x] **原生节点管理**：常规节点、落地节点、前置选择、代理组及高级网络诊断
- [ ] **阶段六**：Concord 实验性 Rust 内核兼容性调研与验证
- [ ] **阶段七**：多内核协同、全平台性能优化、安全审计与正式版交付

---

## 开源许可与致谢

主项目继续适用 [GPLv3](LICENSE)，第三方材料遵循[各自许可](THIRD_PARTY_NOTICES.md)。

另提供独立原创材料许可模板 `LicenseRef-MIT-No-Claude`（[英文](licenses/LicenseRef-MIT-No-Claude/LICENSE) · [中文](licenses/LicenseRef-MIT-No-Claude/LICENSE.zh-CN.md) · [适用清单](licenses/LicenseRef-MIT-No-Claude/scope.json)）。它不是标准 MIT 许可证，也未经 OSI 认可。**目前没有文件采用此模板。** 仅有权独立授权的权利人可填写年份及著作权人，在具体材料旁明确标注许可标识和适用文件，并同步更新清单。本模板不适用于主程序、GPL 衍生代码或第三方材料。

本项目遵循 **GNU General Public License v3.0 (GPL-3.0)** 开源发布，完整尊重并保留上游开源项目的许可证与版权声明：

- 客户端基于 [Bettbox](https://github.com/appshubcc/Bettbox) 开发，项目源自 [FlClash](https://github.com/chen08209/FlClash)。详见[第三方声明](THIRD_PARTY_NOTICES.md)。
- 代理内核：[Mihomo (Clash.Meta)](https://github.com/MetaCubeX/mihomo)（GPL-3.0）· [Mihomo Smart](https://github.com/vernesong/mihomo)（GPL-3.0）· [sing-box](https://github.com/SagerNet/sing-box)（GPL-3.0-or-later）· [Xray-core](https://github.com/XTLS/Xray-core)（MPL-2.0）
- 技术参考：[sing-box-for-android](https://github.com/SagerNet/sing-box-for-android) · [v2rayNG](https://github.com/2dust/v2rayNG) · [AndroidLibXrayLite](https://github.com/2dust/AndroidLibXrayLite)

---

> **免责声明**：本项目为免费开源软件，仅供学习交流、网络协议研究及合法合规的个人测试使用。请严格遵守所在国家与地区的法律法规，代理服务及节点内容均与本软件无关。
