# VynBox 多内核能力与兼容矩阵（Core Compatibility Matrix）
## v1.1.2 平台状态

| 目标 | Mihomo | Smart | sing-box | Xray | Concord |
| --- | --- | --- | --- | --- | --- |
| Android ARM64 | 内置（可选切换） | 随包 | 随包，4 KB 页 | 随包 | **v1.3.0 默认首选**，随包内置 `libconcord.so`（进程内 C ABI/JNI，16 KB 页对齐，待真机验证） |
| Windows x64 | 内置 `VynBoxCore.exe` | 内置 `cores/mihomo-smart.exe` | 内置 `cores/sing-box.exe` | 内置 `cores/xray.exe` | **v1.3.0 默认首选**，内置 `cores/concord.exe`（`v0.1.1+3`，本地回环已实测） |
| OpenWrt、ImmortalWrt 24.10 / 25.12 | 随单包内置 | 按需下载 | 按需下载 | 按需下载 | 独立包 `vynbox-core-concord`（安装后自动切换默认内核为 Concord，需 `libc` / `libgcc1` / `libstdcpp6`） |
| macOS ARM64 / Intel | 内置 CLI，待验真实代理 | 内置 `cores/mihomo-smart` | 内置 `cores/sing-box` | 内置 `cores/xray` | **v1.3.0 默认首选**，内置 `cores/concord`（待真机验收） |
| iOS / iPadOS | 静态库 + Packet Tunnel，待真机验证 | 未集成 | 开发版实验性静态出站，支持 HTTP/HTTPS、SOCKS5、Shadowsocks/2022、Trojan、VMess、VLESS、Hysteria2、TUIC v5（含 WS/gRPC/HTTPUpgrade、uTLS/REALITY 与最多 8 跳前置链），均已通过本机回环测试；直连首跳需使用 IP 地址，断开 VPN 后切换，待真机验证 | 未集成 | 暂未打包 `libconcord_ios.a`（上游含 `bins/ios`，需独立构建与 50 MiB 内存验证） |

表中“随包”和“外部安装”表示配置与分发方式，不代表已在实体设备上验证。Windows 仅在专家会话支持跨内核串联，限制见 [安装说明](../INSTALL.md)。Apple 移动端仅实验性接入内置 Mihomo，节点转换、协议、DNS 和前置链路均需设备验证。详情见 [Apple 测试记录](APPLE_TESTS.md)。下方为原有各协议转换记录。


> **权威口径声明**：本矩阵基于 **VynBox v1.0.3+** 实际源码（`lib/cores/core_registry.dart`、`lib/cores/config_adapter.dart`、`lib/cores/node_translation.dart`、`lib/cores/subscription_converter.dart`）及各内核官方仓库核验结果编写。严格区分**「上游内核原生能力」**、**「VynBox 统一配置自动转换能力」**与**「待真机实测边界」**，不虚构任何未实现或未验证的兼容声明。

---

## 图例说明

| 标记 | 含义 |
| :--- | :--- |
| **支持** | 上游原生支持，且在 VynBox 对应模式中已完整打通 |
| **变体支持** | 继承 Mihomo 协议栈能力（属于 Mihomo 衍生变体，非独立协议体系） |
| **原生模式** | 目标内核原生支持，但统一 YAML 自动转换暂未映射；请切换至「内核原生配置模式」加载原生 JSON |
| **部分 / 受限** | 仅支持特定子集，或存在明确的平台/安全边界限制（见备注） |
| **不支持** | 上游不支持或被安全门禁显式阻断，VynBox 会明确告警/拒绝，绝不静默丢弃 |
| **实验 / 待测** | 尚未正式集成（阶段六），或受限于无实体真机/外网节点而尚未完成实机验收 |

---

## 1. 五大内核基础信息与集成定位

| 维度 | Mihomo（普通版） | Mihomo Smart | sing-box | Xray-core | Concord |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **官方仓库** | `MetaCubeX/mihomo` | `vernesong/mihomo` | `SagerNet/sing-box` | `XTLS/Xray-core` | `concord-net/concord` |
| **核验版本** | `v1.19.35`（稳定版） | `alpha-smart-1348c4d`（Prerelease） | `v1.14.9`（稳定版） | `v26.11.9`（稳定版） | `v0.1.1+3`（提交 `fcd534e1`） |
| **开源许可证** | GPL-3.0 | GPL-3.0 | GPL-3.0-or-later | MPL-2.0（进程/文件级边界隔离） | GPL-3.0-or-later |
| **VynBox 定位** | **默认内置主内核**（开箱即用） | 可选 Mihomo 衍生变体 | 可选全协议高级路由内核 | 可选专业协议内核 | 第五独立 Rust 代理内核 |
| **可切换状态** | 可切换（iOS 默认） | 支持切换 | 支持切换 | 支持切换 | **v1.3.0 默认首选（Android / Windows / macOS / OpenWrt 装核后）**（iOS 暂未内置） |

---

## 2. 代理协议与隧道支持矩阵

| 分类 | 协议 / 隧道 | Mihomo v1.19.35 | Mihomo Smart | sing-box v1.14.9 | Xray-core v26.11.9 | Concord（实验） |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| 代理协议 | **SOCKS4 / SOCKS5** | 支持（SOCKS5） | 变体支持 | 支持（统一转换支持 SOCKS5，不含 TLS） | 支持（统一转换支持 SOCKS5，不含 TLS） | 支持（原生） |
| 代理协议 | **HTTP / HTTPS Proxy** | 支持 | 变体支持 | 支持（统一转换支持 HTTP 与 HTTPS） | 部分支持（统一转换仅明文 HTTP，拒绝 TLS 降级） | 支持（原生） |
| 代理协议 | **Shadowsocks** | 支持（含 SIP003） | 变体支持 | 支持（统一转换支持无 `plugin` 节点） | 支持（统一转换支持无 `plugin` 节点） | 支持（原生，含 SSR） |
| 代理协议 | **Shadowsocks 2022** | 支持 | 变体支持 | 支持 | 支持 | 支持（原生） |
| 代理协议 | **VMess** | 支持 | 变体支持 | 支持（统一转换含 TLS/WS/gRPC/HTTPUpgrade/H2） | 支持（统一转换含 TLS/WS/gRPC/HTTPUpgrade/XHTTP） | 支持（原生） |
| 代理协议 | **VLESS** | 支持（含 Vision/REALITY） | 变体支持 | 支持（统一转换含 flow/REALITY/uTLS） | 支持（核心优势：Vision/REALITY/XHTTP） | 支持（原生含 Vision/REALITY/XHTTP） |
| 代理协议 | **Trojan** | 支持 | 变体支持 | 支持（强制 TLS，含 WS/gRPC/H2） | 支持（强制 TLS，含 WS/gRPC/XHTTP） | 支持（原生） |
| QUIC 协议 | **Hysteria2** | 支持（含 salamander） | 变体支持 | 支持（统一转换支持 password/obfs/TLS） | **不支持**（原生不支持，统一转换显式跳过并告警） | 支持（原生） |
| QUIC 协议 | **TUIC** | 支持（TUIC v5） | 变体支持 | 支持（统一转换支持 uuid/congestion/udp_relay） | **不支持**（原生不支持，统一转换显式跳过并告警） | 支持（原生） |
| 隧道协议 | **WireGuard** | 支持 | 变体支持 | 原生模式（内核支持，统一转换暂未自动映射） | 原生模式（内核支持，统一转换暂未自动映射） | 支持（原生） |
| 扩展协议 | **AnyTLS** | 支持（以版本实测为准） | 变体支持 | 原生模式 | **不支持** | 支持（原生） |
| 扩展协议 | **Mieru** | 支持（`go.mod` 含 `mieru/v3`） | 变体支持 | **不支持**（原生） | **不支持** | **不支持** |
| 扩展协议 | **SSH Proxy** | 支持（`go.mod` 含 `ssh`） | 变体支持 | 原生模式 | **不支持** | 支持（原生） |
| 扩展协议 | **NaiveProxy** | **不支持**（原生） | **不支持** | 受限（需上游特殊编译标签，默认官方包不含） | **不支持** | 支持（原生） |

---

## 3. 安全层与传输层矩阵

| 分类 | 能力项 | Mihomo v1.19.35 | Mihomo Smart | sing-box v1.14.9 | Xray-core v26.11.9 | Concord（实验） |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| 安全层 | **TLS & uTLS (`client-fingerprint`)** | 支持 | 变体支持 | 支持（自动映射 `utls` / `alpn` / `server_name`） | 支持（自动映射 `tlsSettings.fingerprint`） | 支持（原生） |
| 安全层 | **REALITY** | 支持 | 变体支持 | 支持（自动启用 `utls` + `reality`） | 支持（原厂协议，统一/原生全支持） | 支持（自动引号化 `short-id`） |
| 安全防降级 | **服务端证书固定 (`fingerprint`)** | 支持（SHA-256 证书固定） | 变体支持 | 受限（防误转拦截：拒绝误译为 uTLS 指纹） | 受限（防误转拦截：拒绝误译为 uTLS 指纹） | 支持（原生保留） |
| 传输层 | **WebSocket / gRPC / HTTPUpgrade** | 支持 | 变体支持 | 支持（统一转换全支持，另支持 H2） | 支持（统一转换支持 WS/gRPC/HTTPUpgrade） | 支持（原生） |
| 传输层 | **XHTTP (SplitHTTP)** | 待实测 | 待实测 | **不支持**（统一转换显式跳过） | **支持**（统一转换与原生模式全支持） | 支持（HTTP/3 无 0-RTT 早数据） |
| 传输层 | **UDP / QUIC 转发** | 支持（桌面与 Android TUN） | 受限（桌面支持；Android 外部后端阻断无域名策略 UDP） | 受限（桌面支持；Android 外部后端阻断无域名策略 UDP） | 受限（桌面支持；Android 外部后端阻断无域名策略 UDP） | 支持（桌面按目标独立路由） |

---

## 4. 路由、策略组、订阅与配置模式矩阵

| 维度 | Mihomo v1.19.35 | Mihomo Smart | sing-box v1.14.9 | Xray-core v26.11.9 | Concord（实验） |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **统一配置模式（YAML 自动适配）** | 原生执行 Clash YAML | 原生执行 Clash YAML（强制离线 `geodata-mode: false`） | 自动转 v1.14+ JSON（含 `MATCH,REJECT` 显式阻断） | 自动转 v26.x JSON（含 `blackhole` 拦截） | 原生 Clash YAML + `YamlSafeSerializer` + `-t -c` 预检 |
| **内核原生配置模式** | Clash YAML | Clash YAML（含 Smart 参数） | 直接绑定原生 JSON + `sing-box check -c` 预检 | 直接绑定原生 JSON + `xray run -test -c` 预检 | 原生 Clash YAML（移除独立模式不支持的 `iptables`/TLS 控制器键） |
| **多格式通用订阅导入** | 支持（Clash / Base64 / URI / sing-box & Xray JSON） | 支持（共用统一导入转换器） | 支持（自动转统一或直接原生绑定） | 支持（自动转统一或直接原生绑定） | 支持（共用统一导入转换器） |
| **Smart 策略组（LightGBM）** | **不支持**（预检拦截并提示切 Smart） | **独有支持** | **不支持** | **不支持** | 原生支持 `type: smart` 评分策略（不使用 LightGBM 模型） |
| **基础策略组（Select / URLTest / Fallback / LB）** | 完整支持 | 变体支持 + Smart | 兼容映射（支持多组穿透与主选节点保序） | 基础映射（复杂策略组建议使用原生配置） | 原生支持 |
| **Rule Providers / 外部规则集** | 完整支持 | 支持（自动同步内置 Mihomo 缓存的 `ruleset/`/`providers/`） | 安全降级检查（内联规则转换；丢弃 `REJECT` 若会漏入 `DIRECT` 直接拦截） | 安全降级检查（同左；完整规则集请用原生 JSON） | 原生支持（缺 `ASN.mmdb` 时显式告警） |
| **无 `no-resolve` 的 IP 拒绝规则** | 原生支持 | 变体支持 | **防绕过硬拦截**（防止域名解析后绕过 IP 拒绝） | **防绕过硬拦截**（防止域名解析后绕过 IP 拒绝） | 原生支持 |
| **链式代理** | 支持节点级 `dialer-proxy`（拒绝旧 `relay` 组） | 通过节点前置设置支持 | 统一模式使用 `detour` 和固定手选组 | 统一模式使用 `streamSettings.sockopt.dialerProxy` | 原生支持节点级 `dialer-proxy`（拦截缺失与环路） |

---

## 5. 跨平台运行架构与内核治理矩阵

| 维度 | Mihomo v1.19.35 | Mihomo Smart | sing-box v1.14.9 | Xray-core v26.11.9 | Concord（实验） |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Android ARM64 集成** | 内建 FFI/JNI + 唯一 `VpnService` TUN 持有者 | 随正式签名 APK 内置 `libsmart.so`（16 KB 对齐） | 随 APK 内置 `libsingbox.so`（**上游 4 KB 页对齐，16 KB 页设备自动隐藏**） | 随正式签名 APK 内置 `libxray.so`（16 KB 对齐） | 随正式签名 APK 内置 `libconcord.so`（进程内 C ABI/JNI，16 KB 对齐，绑定 `VpnService.protect`；待真机验证） |
| **Windows AMD64 集成** | 内置 `VynBoxCore.exe` + IPC + Helper 服务 | 内置 `cores/mihomo-smart.exe` + SHA-256 校验 | 内置 `cores/sing-box.exe` + 回环端口探测 | 内置 `cores/xray.exe` + 回环端口探测 | 内置 `cores/concord.exe` + Bearer REST API 控制器 |
| **OpenWrt（ARM64 / AMD64）** | 已构建交付轻量守护进程与内嵌 Web 面板 | 按需替换 | 后续规划 | 后续规划 | 独立包 `vynbox-core-concord`（依赖 `libc` / `libgcc1` / `libstdcpp6`） |
| **版本锁定 / SHA-256 / 历史回滚** | 支持（桌面独立回滚；Android 随签名 APK 更新） | 支持（桌面独立管理；Android 遵循 W^X 随 APK 更新） | 支持（桌面独立管理；Android 随 APK 更新并校验哈希） | 支持（同左） | 支持（桌面独立管理与回滚） |
| **切换防争抢与失败恢复** | 单主核接管，绝不虚报已连接 | 切换期阻断新连接与 DNS，失败回滚并透传脱敏预检错误 | 切换前强制 `check` 预检 + 端口握手认证 + 退出清子进程 | 切换前强制 `-test` 预检 + 端口握手认证 + 退出清子进程 | 切换前强制 `-t -c` 预检 + 回环 Bearer 鉴权 + 退出清子进程 |

---

## 6. 当前真实测试边界（诚实声明）

- **已在本机实测通过**：
  - 全工程 `dart analyze` 零问题；
  - 单元、组件、协议转换与安全回归测试通过（涵盖多策略组解析、防 `REJECT -> DIRECT` 泄漏、无 `no-resolve` IP 拒绝拦截、TLS 防降级、证书固定防误转、免责声明输入确认、多格式订阅转换与 Smart 离线 `geoip.metadb` 预检）；
  - 真实官方二进制本地预检、本机回环代理转发与 `REJECT` 零泄漏验证（`Mihomo`、`Mihomo Smart`、`sing-box v1.14.9`、`Xray-core v26.11.9`）；
  - Android ARM64 APK 正式发布签名（`CN=VynBox` RSA-4096 v2）、16 KB `zipalign` 与内置四核 ELF 校验，以及 OpenWrt ARM64/AMD64 静态 ELF 校验。
- **明确尚未完成验证（不得以回环测试替代）**：
  - Android 实体机四内核真实外网代理连通、Wi-Fi / 4G / 5G 网络切换、锁屏/后台长期运行、VPN 权限撤销与真机 DNS/IPv6 防泄漏观测；
  - Windows 实体桌面图形化安装、系统代理接管与外网实测（本地无 VS C++ 工具链，原生宿主外壳暂复用已验 CI 基线）。
