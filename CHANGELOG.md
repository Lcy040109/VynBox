## VynBox 2.0.0

- **重大大版本升级：全新视觉融合体系与四大主页风格自由切换（完整保留五大代理内核与原有功能）**：
  - **四种统一视觉体系的主页风格（主页右上角图标与外观设置页一键切换，平滑过渡动画）**：
    - **城市地标全景（Landmark Panorama，默认）**：根据真实出口地区与当前节点自动呈现 24 国/地区城市天际线矢量画卷（支持暗色星空氛围与全球都会回退），融合动态连接状态、可点击实时延迟测试徽章、出站模式分段切换、双曲线实时速率波形、出口 IP 隐私保护/详情及连接/内存遥测。
    - **经典卡片（Classic Cards）**：完整保留原有可自由拖拽排序、缩放与增删的模块化卡片网格，顶部新增实时五内核能力状态条。
    - **沉浸聚光（Spotlight Hero）**：居中聚光光晕 + 立体电源棱镜主控按钮 + 等宽运行计时器 + 下方圆角遥测主舱。
    - **极简列表（Minimal List）**：无卡片瑞士排版风格，超大实时下行速率、通栏速率波形与高密度单行仪表清单。
  - **真 OLED 纯黑深色模式与 8 套精选个性化强调色**：
    - 外观设置升级为四档模式：**跟随系统 / 浅色 / 深色 / OLED 纯黑**（真实 `#000000` 纯黑底面 + 阶梯中性碳黑容器，支持现有 `vynbox.theme.v1` JSON 主题预设导入导出）。
    - 新增 8 套精选强调色胶囊（海蓝、灵枢青、紫罗兰、玫红、珊瑚红、暖橙、翠绿、石墨），保留完整自定义调色盘、壁纸与字体设置。
  - **设置页与五大内核能力动态呈现**：
    - 设置页顶部新增 VynBox 状态与外观快捷头卡（一键直达主页风格、外观主题与内核管理中心）。
    - 新增 `VynBoxCoreCapabilityStrip` 动态能力条，严格依据当前运行内核的真实能力（`CoreCapability`）展示 Smart 策略、TUN、链式前置与控制协议（JSON-RPC / REST / Clash API / 统一 YAML / 原生 JSON），不展示虚假或空壳能力；完整保留 **Concord（默认）**、**Mihomo**、**Mihomo Smart**、**sing-box**、**Xray-core** 五大内核架构与切换回滚机制，100% 向后兼容旧版用户配置与订阅数据。
  - **跨平台同步构建发布**：Android ARM64（原发布证书签名 + 16 KB 对齐）、Windows x64（内置五核安装版/便携版）、macOS（ARM64 / Intel 内置五核）、iOS / iPadOS（通用未签名 IPA）、OpenWrt / ImmortalWrt 24.10 IPK & 25.12 APK（含五内核一键下载切换与独立 `vynbox-core-concord` 包）。
  - **许可与诚实边界**：城市地标全景视觉参考与矢量轮廓遵守 GPL-3.0-or-later 及第 7 条 NOTICE 署名（详见 `THIRD_PARTY_NOTICES.md`），保持 VynBox 独立品牌与 Logo。本地 `flutter analyze` 与 155 项单元测试/回归测试（含 UI 融合、OLED 纯黑、五内核与 Concord 真实回环）已通过；各端真机外网实测验收仍待实机确认。

## VynBox 1.3.1

- **OpenWrt / ImmortalWrt 五内核一键下载、切换与管理全面修复升级**：
  - **系统页顶部常驻「五内核管理（一键下载 / 切换）」卡片**：不再将代理内核藏在默认折叠的高级抽屉里；直接并列展示 **Mihomo（稳定版 / Alpha）**、**Mihomo Smart**、**sing-box（稳定版 / Alpha）**、**Xray-core**、**Concord (Rust)** 五大内核的安装状态、体积、当前使用标识，并提供行内 **「一键下载 / 更新」**、**「切换使用」** 与 **「删除」**（释放路由器存储空间）按钮。
  - **概览页五内核快捷栏支持直接一键下载**：点击未下载的内核胶囊（带 `↓` 标识）时，页内直接弹出「立即下载」与「五内核管理」入口，并实时反馈下载进度。
  - **修复多项 OpenWrt 后端缺陷**：
    - `luci.vynbox` 补全 `xray`、`concord` 组件定义、版本识别（`xray version` / `concord --version`）、远端更新探测、文件体积查询及安全删除接口 `delete_core`（禁止删除当前运行中内核或内置兜底 `mihomo-stable`）。
    - 移除 `core_download.sh` 中误嵌在 `finalize()` 退出钩子内的重复 `Xray`/`Concord` 下载代码，接入 `VYNBOX_EXTRA_LOG_FILE` 实时透传下载进度与失败原因至 LuCI 日志区；下载 `Concord` 若缺少 `libstdc++.so.6` 时自动尝试通过 `apk`/`opkg` 安装 `libstdcpp6` / `libgcc1`，下载 `Xray-core` 时自动检测并尝试安装 `unzip`。
    - 修复 `/etc/init.d/vynbox` 启动 Smart 内核时未查找 `/usr/share/vynbox/bin/mihomo-smart`、以及 `selected_core_family` / `sync_legacy_core_field` / `reload_service` / `stop_extra_cores` 对 `xray` 与 `concord` 处理不完整的问题。
    - 修复概览页 `_coreLabel` 将 `xray` / `concord` 误显示为 `mihomo Stable` 的界面问题。
  - Android、Windows、macOS、iOS / iPadOS 保持五内核架构（Android / Windows / macOS 默认 Concord）同步构建与校验发布。
  - **诚实边界**：OpenWrt 脚本、JS 语法与单包结构已通过本地及 CI 自动校验；路由器真机一键下载、实际代理连通及各端真机外网代理验收待实机测试确认。

## VynBox 1.3.0

- **重大变更：默认首选代理内核正式切换为 Concord（Rust，`v0.1.1+3`）**：
  - **Android ARM64**：新安装与从默认 Mihomo 升级至 `v1.3.0` 时自动默认启用内置进程内 `libconcord.so`（16 KB 对齐，C ABI / JNI / JSON-RPC 2.0 + `VpnService.protect`），无需手动切换；保留原包名（`com.vynbox.client`）、原发布签名证书及用户数据，升级后仍可随时在内核管理中心切回 Mihomo / Smart / sing-box / Xray-core。
  - **Windows x64 & macOS（ARM64 / Intel）**：内置 `cores/concord` 就绪时默认启用 Concord，点击首页主开关即可直接启动 Concord 并自动接管系统代理与节点热切换，重启应用保持 Concord 默认状态（用户手动切回 Mihomo 后亦完整持久化）。
  - **OpenWrt / ImmortalWrt（24.10 & 25.12）**：安装配套独立内核包 `vynbox-core-concord` 后自动将默认内核切换为 Concord（未安装该包时主包仍默认以内置 `mihomo` 开箱即用，避免空内核报错）。
  - 修复原生 JSON 模式设置下代理页面错误拦截 Concord Clash 策略组视图的问题。
  - **诚实边界**：iOS / iPadOS 仍默认 Mihomo（及实验性 sing-box），暂未内置 `libconcord_ios.a`；各端真机外网代理验收待实机测试确认。

## VynBox 1.2.2

- **Android ARM64 正式内置第五内核 Concord（进程内 `libconcord.so`，16 KB 页对齐，C ABI / JNI）**：
  - 完整研究并复用 `chen08209/FlClash`（`v0.9.7`）与 `concord-net/concord`（`v0.1.1+3`，提交 `fcd534e14290150415c52bff02509ad330499105`，GPL-3.0-or-later）的官方 Android 嵌入式集成方案。
  - 在 Android CI 中直接以 NDK `28.2.13676358` + Rust `1.100.0` 编译 `concord-android` 动态库 `libconcord.so`（强制 `-Wl,-z,max-page-size=16384` 并校验 16 KB 对齐与导出的 C ABI 符号），随签名 APK 直接打包进 `lib/arm64-v8a/libconcord.so`。
  - 在 `libcore.so` 新增 `concord_bridge.cpp`（POSIX 互斥锁 + `dlopen` 进程内加载 + `AttachCurrentThreadAsDaemon` 线程附着 + `VpnService.protect` / `resolveUid` / `resolvePackage` 宿主回调桥接）与 `ConcordNativeBackend.kt`（对齐 FlClash `CoreClient`/`Engine` 的 JSON-RPC 2.0 协议：`core.hello` → `core.init` → `config.validate` → `config.apply` → `engine.start`/`engine.stop` → `network.update`）。
  - 无需 Root、无需 Termux、无需手动下载或导入内核文件，安装 APK 后可直接在「内核管理中心」切换至 Concord；配置校验或启动失败时透传脱敏错误原因并安全回滚。
  - 修复 Android 端处于原生 JSON 模式时切至 Concord 误判需要绑定 JSON 的问题，并补齐 `PackagedCore.prepareConcordMap` 单元测试。
  - 保留原应用包名（`com.vynbox.client`）、原发布签名证书（`55adf334...76d6a3`）及用户数据，其余四大内核（Mihomo、Mihomo Smart、sing-box、Xray-core）与 Windows / macOS / iOS / OpenWrt 平台保持完整同步发布。
  - 诚实边界：Android 实机外网代理连通与 iOS `libconcord_ios.a` 移植仍待真机与后续验证。

## VynBox 1.2.1

- 完整聚合全平台发布包：包含 Android ARM64（正式签名 16 KB 对齐）、Windows x64（内置五核）、macOS ARM64 & Intel（内置五核）、iOS / iPadOS 通用未签名 IPA，以及 OpenWrt 24.10/25.12 ClashOO 单包统一版与 `vynbox-core-concord` 独立内核包。
- 补齐 `mac_session_guard_test.dart` 与 `bundled_cores_test.dart` 的五核校验覆盖。

## VynBox 1.2.0

- **OpenWrt 路由器版彻底整改（基于完整 `kenzok8/openwrt-clashoo` 源码二次开发，提交 `890d2e5`，GPL-3.0）**：
  - 将完整 ClashOO LuCI 界面（概览、配置、系统、CodeMirror 在线编辑器、DNS/防火墙/规则集/日志/备份还原）、后端服务、订阅与内核下载器完整移植至独立命名空间 `openwrt-vynbox/`，替换品牌与 Logo 为 VynBox（灵枢）。
  - 完整隔离冲突：独立目录 `/etc/vynbox`、`/usr/share/vynbox`、`/usr/libexec/vynbox`、`/var/run/vynbox`、`/var/log/vynbox`、`/www/luci-static/resources/cm-vynbox/`；独立默认端口（`17890/17891/17982/18080/11080/11053/19090`）；独立 nftables 表 `inet vynbox` 与标记 `0x262/0x263/0x264/0x1a6e/0x2124`，并在共存检测中跳过 ClashOO 自身标记，不覆盖 ClashOO / OpenClash 文件。
  - **单包合并发布**：`VynBox-OpenWrt-{24.10,25.12}-v1.2.0-<arch>.{ipk,apk}` 单一安装包内含完整后端 + 完整 LuCI 界面 + 编译后的简体中文 `.lmo` 词典 + 隔离内置官方 `mihomo` `v1.19.35`，并完整声明 `firewall4`/`rpcd-mod-ucode`/`yq`/`unzip`/`kmod-nft-*` 等依赖；`postinst` 自动清理 `/tmp/luci-indexcache /tmp/luci-modulecache` 并重载 `rpcd`。
  - 扩展五内核支持（`Mihomo` / `Smart` / `sing-box` / `Xray-core` / `Concord`）与**无订阅独立节点管理**（自动识别 `socks5://` / `http://` / `https://` 链接、常规/落地节点、前置代理 `dialer-proxy` 环路与缺失阻断、保存后执行真实内核预检）。
  - 同步提供配套独立内核包 `vynbox-core-concord`（依赖 `libc`、`libgcc1`、`libstdcpp6`）。
- 正式集成第五独立代理内核 **Concord**（Rust，`concord-net/concord` `v0.1.1+3`，提交 `fcd534e14290150415c52bff02509ad330499105`，GPL-3.0-or-later），新增 `ConcordAdapter` 与回环 Bearer 鉴权 Clash REST 控制器 `ConcordControllerClient`。
- 修复并强化 YAML 双引号 `\/` 转义处理与十六进制 `short-id` 安全引号化，集成 `concord -t -c` 预检、`type: smart` 原生评分策略与节点级 `dialer-proxy` 缺失/环路阻断。
- Windows 安装包与便携版内置全部五核（默认 `VynBoxCore.exe` 以及 `cores/` 下的 `mihomo-smart.exe`、`sing-box.exe`、`xray.exe`、`concord.exe`）；macOS 同步打包 `concord`。
- 诚实边界：Android APK 暂未内置 `libconcord.so`（上游含 `bins/android` C ABI），iOS/iPadOS 暂未打包 `libconcord_ios.a`（上游含 `bins/ios`，需独立构建与 50 MiB 内存验证）；OpenWrt 与各端均尚未在 Cudy TR3000 实体机与公网环境完成真机验收。

## VynBox 1.1.5

- iPhone、iPad 与 Android 共用 Flutter 应用入口和页面。iOS 使用系统网络扩展、静态 Mihomo 和选中节点全局代理，暂不支持订阅分流、自定义 DNS、脚本和运行中切换。
- macOS 保留原生窗口、系统代理和菜单栏，统一应用图标。未完成真机 VPN 验收。
- 首次确认声明时可一键填写，仍需手动同意。

## VynBox 1.1.4

- 免责声明支持一键填写，仍需主动同意。iPhone 和 iPad 增加首次启动确认。
- 同一版本提供 Android、Windows、macOS、iOS / iPadOS 和 OpenWrt 安装包。Mac 未公证，IPA 需自行签名。

## Apple 1.1.3 开发预览

- macOS 主网络服务代理保留原设置，换网及唤醒后重查，加入 DMG 挂载与启动检查。
- iPhone 和 iPad 共用本地节点、主题和窄屏或双栏布局。接入静态 Mihomo、Packet Tunnel 和真实系统 VPN 状态。尚未真机验收。
- Apple 独立构建临时签名 DMG 和未签名通用 IPA，审批范围内只发布预览，保留原版。

## VynBox 1.1.3 试用版

- 回到原生节点管理。无配置时添加节点会创建本地配置，保留原生前置、分组和连通性检测。
- 统一配置模式读取包含本地节点的配置，缺失或循环的前置代理会使配置应用失败。
- 移除独立链编辑器、静态资源中心及聚合主备入口。保留旧数据及保护逻辑，升级前请先查看 INSTALL.md。
- OpenWrt 停用旧资源编辑 API。Apple 移动端仅支持本地节点操作，VPN 尚未开放。

# VynBox 更新日志

## v1.1.2 预发布

- Windows 可在可视化代理链编辑器启动临时跨内核会话。每跳独立选择经校验的命令行内核。以随机密码保护本机 HTTP 端口，完成配置预检后监控进程、端口归属及内存。关闭会话或后端退出时停止整条链。
- 继续提供 OpenWrt 24.10 IPK，新增 25.12 APK。后端覆盖 aarch64_cortex-a53、aarch64_generic、x86_64，另有 LuCI 插件。两种格式共用同一 Go 服务、静态资源、启动脚本及 LuCI 源码。
- 使用平台优先的安装包名称并同步调整更新器。增加独立构建、测试、打包与预发布工作流。Android 沿用单主内核和既有链式代理。
- 详见[安装和升级说明](INSTALL.md)及[依赖和版权](THIRD_PARTY_NOTICES.md)。

## v1.1.1 预发布

- 静态 ISP 导入、加密资源库、链编辑器、订阅策略组联动、OpenWrt 管理和热更新。
- [安装包及校验](https://github.com/Lcy040109/VynBox/releases/tag/v1.1.1)

## v1.1.0 预发布

- 增加静态 ISP、链式代理、聚合与诊断入口，提供 OpenWrt 服务、ClashOO 桥接及 LuCI IPK。
- [安装包及校验](https://github.com/Lcy040109/VynBox/releases/tag/v1.1.0)
