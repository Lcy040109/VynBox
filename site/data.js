export const PALETTES = [
  { name: 'Ocean Blue', labelZh: '海蓝', primaryLight: '#007AFF', primaryDark: '#2B90FF' },
  { name: 'VynBox Teal', labelZh: '灵枢青', primaryLight: '#00897B', primaryDark: '#2DD4BF' },
  { name: 'Violet', labelZh: '紫罗兰', primaryLight: '#9333EA', primaryDark: '#C084FC' },
  { name: 'Rose Pink', labelZh: '玫红', primaryLight: '#E11D48', primaryDark: '#FB7185' },
  { name: 'Coral Red', labelZh: '珊瑚红', primaryLight: '#EF4444', primaryDark: '#F87171' },
  { name: 'Warm Orange', labelZh: '暖橙', primaryLight: '#EA580C', primaryDark: '#FB923C' },
  { name: 'Emerald', labelZh: '翠绿', primaryLight: '#16A34A', primaryDark: '#4ADE80' },
  { name: 'Graphite', labelZh: '石墨', primaryLight: '#52525B', primaryDark: '#A1A1AA' }
]

export const CORES = [
  {
    id: 'concord',
    name: 'Concord',
    badgeZh: '默认首选',
    badgeEn: 'Default',
    version: 'v0.1.1+3',
    lang: 'Rust',
    license: 'GPL-3.0-or-later',
    repo: 'https://github.com/concord-net/concord',
    descZh: '高性能 Rust 第五独立代理内核。原生支持 Clash YAML、Smart 策略组、节点级 dialer-proxy 中转落地、XHTTP 与 JSON-RPC / REST API。Android 随包内置 16 KB 对齐进程内 libconcord.so（免 Root），Windows / macOS 随包内置并默认启用，OpenWrt 支持一键下载或离线安装 vynbox-core-concord。',
    descEn: 'High-performance Rust proxy engine. Native Clash YAML, Smart policy groups, dialer-proxy chaining, XHTTP, and JSON-RPC / Clash REST control. Bundled in-process on Android (16 KB aligned libconcord.so, no root), default on Windows & macOS, and 1-click installable on OpenWrt.',
    capsZh: ['Smart 策略组', 'TUN / VPN', 'dialer-proxy 链式前置', 'JSON-RPC / REST', '原生 Clash YAML', '启动前 -t -c 预检'],
    capsEn: ['Smart Groups', 'TUN / VPN', 'dialer-proxy Chaining', 'JSON-RPC / REST', 'Native Clash YAML', 'Pre-flight -t -c Check'],
    specs: [
      { kZh: '上游版本', kEn: 'Pinned Version', v: 'v0.1.1+3 (fcd534e1)' },
      { kZh: '控制协议', kEn: 'Control API', v: 'JSON-RPC 2.0 + Clash REST' },
      { kZh: '默认启用平台', kEn: 'Default On', v: 'Android / Windows / macOS' },
      { kZh: 'OpenWrt 支持', kEn: 'OpenWrt', v: '一键下载 / vynbox-core-concord' }
    ]
  },
  {
    id: 'mihomo',
    name: 'Mihomo',
    badgeZh: '经典主力',
    badgeEn: 'Classic',
    version: 'v1.19.35',
    lang: 'Go',
    license: 'GPL-3.0',
    repo: 'https://github.com/MetaCubeX/mihomo',
    descZh: '成熟稳定的 Clash.Meta 主线内核。完整兼容经典 Clash YAML 规则集、Proxy Provider、Rule Provider、Fake-IP、TUN 与全套主流协议；也是 iOS / iPadOS 隧道扩展与 OpenWrt 单包的开箱默认内核。',
    descEn: 'Battle-tested Clash.Meta mainline core. Complete compatibility with Clash YAML rule providers, proxy providers, Fake-IP, TUN, and mainstream protocols. Also the built-in default on iOS/iPadOS and OpenWrt single packages.',
    capsZh: ['TUN / VPN', 'dialer-proxy 链式前置', 'Clash IPC API', 'Rule / Proxy Provider', '全平台原生内置'],
    capsEn: ['TUN / VPN', 'dialer-proxy Chaining', 'Clash IPC API', 'Rule / Proxy Providers', 'Built-in Everywhere'],
    specs: [
      { kZh: '上游版本', kEn: 'Pinned Version', v: 'v1.19.35' },
      { kZh: '控制协议', kEn: 'Control API', v: 'Native IPC + Clash REST' },
      { kZh: '默认启用平台', kEn: 'Default On', v: 'iOS / iPadOS / OpenWrt' },
      { kZh: '桌面 / 安卓', kEn: 'Desktop / Android', v: '随包内置，随时一键切换' }
    ]
  },
  {
    id: 'mihomo-smart',
    name: 'Mihomo Smart',
    badgeZh: '智能策略',
    badgeEn: 'Smart Group',
    version: 'alpha-smart-1348c4d',
    lang: 'Go',
    license: 'GPL-3.0',
    repo: 'https://github.com/vernesong/mihomo',
    descZh: '专为 Smart 智能权重策略组打造的 Mihomo 衍生变体。在完整保留 Clash 生态与规则语法的前提下，根据实时延迟、连接成功率与历史权重动态挑选最优出站节点。',
    descEn: 'Mihomo variant featuring native Smart policy groups that dynamically score and select optimal outbound nodes based on live latency, success rate, and weight telemetry while keeping full Clash rule compatibility.',
    capsZh: ['原生 Smart 策略组', 'TUN / VPN', 'dialer-proxy 链式前置', 'Clash API', 'Android / 桌面 / OpenWrt'],
    capsEn: ['Native Smart Group', 'TUN / VPN', 'dialer-proxy Chaining', 'Clash API', 'Android / Desktop / OpenWrt'],
    specs: [
      { kZh: '上游版本', kEn: 'Pinned Version', v: 'alpha-smart-1348c4d' },
      { kZh: '核心特色', kEn: 'Highlight', v: 'type: smart 智能评分分流' },
      { kZh: '兼容校验', kEn: 'Compatibility', v: '自动识别 smart 组避免旧核报错' },
      { kZh: '分发方式', kEn: 'Packaging', v: 'Android/Win/macOS 内置 · OpenWrt 一键下载' }
    ]
  },
  {
    id: 'sing-box',
    name: 'sing-box',
    badgeZh: '多协议引擎',
    badgeEn: 'Multi-Protocol',
    version: 'v1.14.9',
    lang: 'Go',
    license: 'GPL-3.0-or-later',
    repo: 'https://github.com/SagerNet/sing-box',
    descZh: '现代通用代理平台内核。支持 VynBox 统一 Clash YAML 自动转换（detour 链式前置、防泄漏规则校验）以及原生 sing-box JSON 直载双模式，支持 Hysteria2、TUIC、REALITY 等前沿协议；iOS / iPadOS 亦已集成实验性 sing-box 出站模块。',
    descEn: 'Modern universal proxy engine. Supports both VynBox Unified YAML auto-translation (with detour chaining & leak guards) and native sing-box JSON loading. Supports Hysteria2, TUIC, REALITY, plus experimental iOS/iPadOS outbound integration.',
    capsZh: ['统一 YAML 转换', '原生 JSON 模式', 'detour 链式前置', 'Hysteria2 / TUIC / REALITY', 'iOS 实验性出站'],
    capsEn: ['Unified YAML Mode', 'Native JSON Mode', 'detour Chaining', 'Hysteria2 / TUIC / REALITY', 'iOS Experimental Outbound'],
    specs: [
      { kZh: '上游版本', kEn: 'Pinned Version', v: 'v1.14.9' },
      { kZh: '配置模式', kEn: 'Config Modes', v: 'Unified YAML / Native JSON' },
      { kZh: 'Android 注意', kEn: 'Android Note', v: '4 KB 页设备支持（16 KB 页自动保护隐藏）' },
      { kZh: '防泄漏门禁', kEn: 'Safety Gates', v: '严格阻断隐式直连与无效前置环路' }
    ]
  },
  {
    id: 'xray',
    name: 'Xray-core',
    badgeZh: '专业传输',
    badgeEn: 'XHTTP / REALITY',
    version: 'v26.11.9',
    lang: 'Go',
    license: 'MPL-2.0',
    repo: 'https://github.com/XTLS/Xray-core',
    descZh: '专注现代加密传输与抗干扰的专业内核，原生驾驭 VLESS + XTLS-Vision + REALITY、XHTTP、gRPC、WebSocket 与 sockopt.dialerProxy 多跳中转。支持统一 YAML 转换与原生 Xray JSON 双模式。',
    descEn: 'Specialized transport engine excelling at VLESS + XTLS-Vision + REALITY, XHTTP, gRPC, WebSocket, and sockopt.dialerProxy chaining. Supports both Unified YAML translation and Native Xray JSON.',
    capsZh: ['VLESS / REALITY / XHTTP', '统一 YAML 转换', '原生 JSON 模式', 'sockopt.dialerProxy 链式前置', 'SHA-256 完整校验'],
    capsEn: ['VLESS / REALITY / XHTTP', 'Unified YAML Mode', 'Native JSON Mode', 'sockopt.dialerProxy Chain', 'SHA-256 Verified'],
    specs: [
      { kZh: '上游版本', kEn: 'Pinned Version', v: 'v26.11.9' },
      { kZh: '开源许可', kEn: 'License', v: 'MPL-2.0' },
      { kZh: '配置模式', kEn: 'Config Modes', v: 'Unified YAML / Native JSON' },
      { kZh: '平台支持', kEn: 'Platforms', v: 'Android / Windows / macOS / OpenWrt' }
    ]
  }
]

export const HIGHLIGHTS = [
  {
    id: 'five-cores',
    icon: 'M4 6h16M4 12h16M4 18h10',
    titleZh: '五大内核自由切换',
    titleEn: 'Five Cores, One App',
    descZh: '内置 Concord（默认）、Mihomo、Mihomo Smart、sing-box 与 Xray-core。内置 SHA-256 完整性校验、版本锁定、切换失败自动回滚，按当前内核真实能力动态呈现功能，拒绝虚假占位。',
    descEn: 'Built-in Concord (default), Mihomo, Mihomo Smart, sing-box, and Xray-core with SHA-256 verification, version locking, automatic rollback, and honest capability-driven controls.',
    doc: './docs/#cores'
  },
  {
    id: 'fused-ui',
    icon: 'M3 5a2 2 0 0 1 2-2h6v8H3V5Zm10-2h6a2 2 0 0 1 2 2v4h-8V3ZM3 15h8v6H5a2 2 0 0 1-2-2v-4Zm10-2h8v6a2 2 0 0 1-2 2h-6v-8Z',
    titleZh: '四大主页风格与 OLED 纯黑',
    titleEn: 'Four Home Styles & True OLED Black',
    descZh: '融合现代 Prism 视觉体系：城市地标全景（24 国矢量天际线）、经典可编辑卡片、沉浸聚光与极简列表一键切换；支持浅色、深色、真 #000000 OLED 纯黑与 8 套精选强调色。',
    descEn: 'Switch anytime between Panoramic Landmarks (24 city skylines), Editable Classic Cards, Spotlight Prism, and Swiss Minimal List — paired with Light, Dark, #000000 OLED Black, and 8 curated accents.',
    doc: './docs/#home-styles'
  },
  {
    id: 'chain-proxy',
    icon: 'M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71',
    titleZh: '链式代理 · 前置中转与落地',
    titleEn: 'Chained Proxy & Landing Nodes',
    descZh: '原生支持常规节点、前置中转节点与静态 ISP 落地节点编排，跨内核自动映射为 dialer-proxy / detour / sockopt.dialerProxy，并执行环路检测与缺失目标阻断，杜绝静默直连泄漏。',
    descEn: 'Compose relay and static ISP landing nodes natively across cores (dialer-proxy, detour, sockopt.dialerProxy) with strict cycle detection and missing-hop blocking to prevent silent direct leaks.',
    doc: './docs/#nodes-chain'
  },
  {
    id: 'manual-nodes',
    icon: 'M12 5v14M5 12h14',
    titleZh: '无订阅手动添加节点',
    titleEn: 'Manual Nodes Without Subscriptions',
    descZh: '无需外部订阅链接，直接从剪贴板、手动表单、本地文件或手机扫码导入 SOCKS5 / HTTP / HTTPS / VLESS / VMess / Trojan / SS / Hysteria2 / TUIC 节点，自动生成本地托管配置。',
    descEn: 'Import SOCKS5, HTTP/HTTPS, VLESS, VMess, Trojan, Shadowsocks, Hysteria2, and TUIC nodes via clipboard, manual form, file, or QR scan — automatically generating a clean local profile.',
    doc: './docs/#nodes-chain'
  },
  {
    id: 'routing-smart',
    icon: 'M16 3h5v5M4 20 21 3M21 16v5h-5M15 15l6 6M4 4l5 5',
    titleZh: '自定义分流与 Smart 策略组',
    titleEn: 'Custom Routing & Smart Groups',
    descZh: '支持全格式订阅离线转换（Clash YAML / Base64 分享链接 / sing-box & Xray JSON）、规则集覆写、Smart 智能评分选路与高级网络诊断，拒绝依赖第三方在线转换站。',
    descEn: 'Offline subscription conversion (Clash YAML, Base64 share links, sing-box & Xray JSON), custom routing rules, Smart weighted groups, and built-in network diagnostics with zero third-party converters.',
    doc: './docs/#routing-smart'
  },
  {
    id: 'tailscale-mcp',
    icon: 'M12 2a7 7 0 0 1 7 7c0 3.53-2.61 6.43-6 6.92V19h3v2H8v-2h3v-3.08A7.002 7.002 0 0 1 12 2Z',
    titleZh: '内置 Tailscale 组网与 AI / MCP 控制台',
    titleEn: 'Built-in Tailscale Mesh & AI / MCP Server',
    descZh: 'v2.1.0 新增：支持官方 Tailscale 与自建 Headscale、MagicDNS 与五内核自动适配（Concord mesh.tailscale / Mihomo 原生节点 / sing-box endpoints）；同时内置仅监听 127.0.0.1 的 MCP 服务端，支持 Bearer 认证、只读安全模式与 Claude / Cursor / Codex 一键接入。',
    descEn: 'New in v2.1.0: Manage Tailscale & Headscale with MagicDNS and 5-core config adaptation, plus a loopback-only 127.0.0.1 MCP server with Bearer auth, Read-Only Safe Mode, and 1-click Cursor / Claude / Codex configs.',
    doc: './docs/#tailscale-mcp'
  },
  {
    id: 'cross-platform',
    icon: 'M3 5h14v10H3V5Zm16 3h2v10h-8v-2M7 19h6',
    titleZh: '全平台覆盖至路由器',
    titleEn: 'Phones, Desktops & Routers',
    descZh: '覆盖 Android ARM64、Windows x64、macOS（Apple Silicon & Intel）、iOS / iPadOS 与 OpenWrt / ImmortalWrt（24.10 IPK & 25.12 APK，内置 LuCI 完整控制台与五内核一键下载切换）。',
    descEn: 'Unified experience across Android ARM64, Windows x64, macOS (ARM64 & Intel), iOS / iPadOS, and OpenWrt / ImmortalWrt (24.10 IPK & 25.12 APK with full LuCI UI and 1-click 5-core downloader).',
    doc: './docs/#openwrt'
  }
]

export const PROTOCOLS = [
  { cat: 'proxy', name: 'VLESS', zh: '支持 XTLS-Vision、REALITY、uTLS 与 XHTTP / WS / gRPC 传输（Concord / Mihomo / sing-box / Xray）', en: 'XTLS-Vision, REALITY, uTLS, XHTTP / WS / gRPC across Concord, Mihomo, sing-box & Xray' },
  { cat: 'proxy', name: 'Hysteria2', zh: 'QUIC 拥塞控制高速协议，支持端口跳跃与 obfs 混淆', en: 'QUIC-based high-throughput protocol with port hopping & obfuscation' },
  { cat: 'proxy', name: 'TUIC v5', zh: '基于 QUIC 的低延迟多路复用代理协议', en: 'Low-latency multiplexed QUIC proxy protocol' },
  { cat: 'proxy', name: 'Trojan', zh: 'TLS 伪装协议，支持 WS / gRPC / 多路复用', en: 'TLS-camouflaged protocol with WS / gRPC / mux' },
  { cat: 'proxy', name: 'VMess', zh: 'AEAD 加密，支持 WS / HTTPUpgrade / gRPC / TLS', en: 'AEAD encryption with WS / HTTPUpgrade / gRPC / TLS' },
  { cat: 'proxy', name: 'Shadowsocks / 2022', zh: 'AEAD 与 Shadowsocks 2022 现代加密套件', en: 'AEAD and modern Shadowsocks 2022 ciphers' },
  { cat: 'proxy', name: 'AnyTLS / Snell', zh: '由 Mihomo / Concord 内核原生支持的轻量安全协议', en: 'Lightweight secure protocols supported via Mihomo / Concord' },
  { cat: 'vpn', name: 'TUN / VpnService', zh: '系统级虚拟网卡与 Android 单 VPN 统一接管（无端口/TUN 争抢）', en: 'System TUN and Android single-VPN unified capture without port conflicts' },
  { cat: 'vpn', name: 'Tailscale / Headscale Mesh', zh: 'v2.1.0 内置组网控制台，自动适配 Concord mesh.tailscale、Mihomo 原生节点与 sing-box endpoints', en: 'Built-in mesh console (v2.1.0) adapting Concord mesh.tailscale, Mihomo native nodes & sing-box endpoints' },
  { cat: 'vpn', name: 'WireGuard', zh: '高速内核级/用户态加密隧道出站支持', en: 'High-speed encrypted tunnel outbound support' },
  { cat: 'vpn', name: 'OpenWrt TProxy / Redirect', zh: '路由器端原生对接 firewall4 / nftables 独立表 inet vynbox，不与现有代理冲突', en: 'Router-native firewall4 / nftables isolated table (inet vynbox) with zero conflicts' },
  { cat: 'transport', name: 'REALITY & uTLS', zh: '无证书指纹伪装与浏览器 TLS 指纹模拟', en: 'Certificate-less TLS camouflage and browser fingerprint emulation' },
  { cat: 'transport', name: 'XHTTP / WS / gRPC / HTTPUpgrade', zh: '覆盖 Xray XHTTP 与全内核主流传输层', en: 'Covers Xray XHTTP alongside WebSocket, gRPC, and HTTPUpgrade' },
  { cat: 'transport', name: 'Fake-IP & DoH / DoT / DoQ', zh: '内置安全 DNS 分流与防泄漏校验', en: 'Built-in encrypted DNS routing with leak-prevention checks' },
  { cat: 'legacy', name: 'SOCKS5 / HTTP / HTTPS', zh: '支持手动录入、中转落地链式前置与静态 ISP 出口', en: 'Manual node entry, relay/landing chaining, and static ISP exits' },
  { cat: 'legacy', name: '全格式订阅转换', nameEn: 'Universal Subscription Parser', zh: '离线解析 Clash YAML、Base64 分享链接、sing-box JSON 与 Xray JSON', en: 'Offline parsing for Clash YAML, Base64 share links, sing-box JSON, and Xray JSON' }
]

export const RELEASES = [
  {
    version: 'v2.3.0',
    date: '2026-12-31',
    titleZh: '完整 YAML 多提供者/动态策略组五内核全平台修复 & OpenWrt 双 UI 融合独立 WebUI 升级',
    titleEn: 'Full Clash YAML Providers & Dynamic Groups Five-Core Fix & OpenWrt Dual-UI Lightweight WebUI',
    notesZh: [
      '<strong>完整 YAML 配置与远程提供者/动态策略组全平台修复</strong>：全面兼容含 <code>proxy-providers</code>、<code>rule-providers</code>、<code>include-all</code> / <code>include-all-proxies</code> / <code>include-all-providers</code>、<code>use</code>、<code>filter</code> / <code>exclude-filter</code>（含 <code>(?i)</code>）、<code>override</code>、<code>dialer-proxy</code>、WireGuard <code>peers:</code> 及 <code>type: smart</code> 的完整配置，绝不删减或改写原始 YAML。',
      '<strong>五内核提供者加载、热更新与中文节点测速闭环</strong>：桌面端与 Android 同步打通 Concord / Mihomo Smart / Mihomo 的提供者列表读取、一键更新与节点刷新；修复含中文/空格/方括号节点名的 URL 双重编码与 Mihomo Smart 提供者节点延迟测速 <code>/providers/proxies/:provider/:proxy/healthcheck</code> 自动回落。',
      '<strong>OpenWrt 双 UI 融合与超轻量独立 WebUI (<code>/vynbox/</code>)</strong>：仅针对路由器端融合 HacBox 城市地标全景首页（4 套主页风格、浅色/深色/OLED 纯黑、6 套强调色）与 BettBox 代理与提供者管理视图，新增 17 KB gzip 零依赖独立 WebUI 与 LuCI「代理与提供者」专页，针对 Cudy TR3000 ARM64 / 512 MB 内存深度优化并同步打入 24.10 IPK 与 25.12 APK。'
    ],
    notesEn: [
      '<strong>Full Clash YAML, Providers &amp; Dynamic Groups Across All 5 Cores</strong>: Preserves complex original YAMLs with <code>proxy-providers</code>, <code>rule-providers</code>, <code>include-all*</code>, <code>use</code>, <code>(?i)</code> regex <code>filter</code>/<code>exclude-filter</code>, <code>override</code>, <code>dialer-proxy</code>, WireGuard <code>peers:</code>, and <code>type: smart</code> across Desktop, Android, iOS, and OpenWrt.',
      '<strong>Live Provider Sync, Updates &amp; Provider-Node Delay Probing</strong>: Wired <code>CoreProxyBridge.loadProviders</code> / <code>updateProvider</code> for Concord, Mihomo Smart, and Mihomo, fixed URL double-encoding for CJK/bracketed node names, and added automatic <code>/providers/proxies/:provider/:proxy/healthcheck</code> fallback.',
      '<strong>OpenWrt Dual-UI Fusion &amp; Lightweight Standalone WebUI (<code>/vynbox/</code>)</strong>: Refactored OpenWrt UI only, combining HacBox Panoramic Landmarks (4 home styles, Light/Dark/OLED, 6 accents) with a BettBox-style Proxies &amp; Providers view plus a zero-dependency ~17 KB gzipped standalone WebUI packed into both 24.10 IPK and 25.12 APK.'
    ]
  },
  {
    version: 'v2.2.5',
    date: '2026-12-31',
    titleZh: '修复启动 Concord 后「暂无代理」并建立五内核独立节点读取、热切与测速体系',
    titleEn: 'Fixed Empty Proxies Under Concord & Unified Independent 5-Core Proxy Sync / Delay Layer',
    notesZh: [
      '<strong>彻底根治启动 Concord 后代理页「暂无代理」</strong>：消除 Android VPN 启动后后台任务误用普通 Mihomo 空壳覆盖策略组的竞态，修复 Concord <code>GLOBAL.hidden: true</code> 在全局/裸节点模式下隐藏节点的问题，并确保切核、启停 VPN 与模式切换后自动刷新真实节点列表。',
      '<strong>五内核独立节点读取、热切换与真实测速（CoreProxyBridge）</strong>：Android Concord 新增原生 JSON-RPC 2.0（<code>proxy.groups</code> / <code>proxy.select</code> / <code>delay.test</code> / <code>config.patch</code>），桌面与 Android <code>Mihomo Smart</code> 均接入本机认证 Clash REST 控制器实现免重启热切与测速，<code>sing-box</code> / <code>Xray-core</code> 支持统一 YAML 真实展示与当前出站真实 HTTP RTT 探测（绝不伪造节点或延迟）。',
      '<strong>全平台同步修复与实测验证</strong>：OpenWrt <code>init.d/vynbox</code> 为 Concord 自动注入 <code>dash_port</code> / <code>dash_pass</code> 控制器；iOS / iPadOS 同步支持 YAML 1.1 合并键解析；真实 Windows 五内核节点显示、实时切换（流量真实切换出口）、延迟测速与 162 项回归测试全部通过。'
    ],
    notesEn: [
      '<strong>Fixed “No Proxies” After Starting Concord</strong>: Eliminated the post-VPN race where ordinary Mihomo’s TUN shell overwrote Concord/Smart groups, unhid Concord’s <code>GLOBAL</code> group, added bare-node visibility without mock nodes, and wired automatic group refreshes across VPN start, mode switch, and core switching.',
      '<strong>Independent 5-Core Proxy &amp; Delay Bridge (CoreProxyBridge)</strong>: Added native Android Concord JSON-RPC 2.0 (<code>proxy.groups</code>, <code>proxy.select</code>, <code>delay.test</code>, <code>config.patch</code>), enabled authenticated loopback Clash REST controllers for Desktop &amp; Android <code>Mihomo Smart</code> hot-switching and delay tests, and real HTTP RTT probing for active <code>sing-box</code> / <code>Xray-core</code> routes.',
      '<strong>Cross-Platform Parity &amp; Live Verification</strong>: OpenWrt <code>init.d/vynbox</code> binds Concord’s runtime <code>external-controller</code> to UCI <code>dash_port</code>/<code>dash_pass</code>; iOS/iPadOS now expands YAML 1.1 merge keys; live Windows 5-core node display, hot-switching, delay testing, and 162 regression tests passed.'
    ]
  },
  {
    version: 'v2.2.4',
    date: '2026-12-31',
    titleZh: 'Concord YAML 专属适配层与 Windows / 全平台五内核切换机制专项修复',
    titleEn: 'Dedicated Concord YAML Adaptation Layer & Cross-Platform Five-Core Switching Fixes',
    notesZh: [
      '<strong>Concord YAML 专属配置适配层（零改写用户原文件）</strong>：完整支持 YAML 1.1 锚点合并键（<code>&lt;&lt;: *anchor</code> / <code>&lt;&lt;: [*a, *b]</code>）递归展开、<code>FINAL</code> 规则规范化为 <code>MATCH</code>、越界 <code>rule-providers</code>/<code>proxy-providers</code> 路径运行副本安全重映射，以及非特权 <code>dns.listen</code>/<code>ntp.write-to-system</code> 与真实地理库副本（含 <code>Country.mmdb</code>）自动准备；导入与校验链路独立接入 Concord 校验，不再误走普通 Mihomo 报错。',
      '<strong>Windows 五内核热切换与生命周期彻底修复</strong>：修复空闲切核与运行中热切换端口释放、桌面状态同步误关外部内核系统代理、<code>Mihomo Smart</code> 缺少 <code>Model.bin</code> 时预检阻塞、<code>sing-box</code>/<code>Xray</code> 常见订阅告警误拦、Concord 运行时配置拒绝立即暴露真实错误与自动回滚。',
      '<strong>全平台同步与真实五内核实测</strong>：Android 进程内配置准备与 OpenWrt <code>init.d/vynbox</code>（消除跨目录符号链接并生成安全运行副本）同步修复；真实 Windows 五内核同端口热切换、实测代理转发与故障自动回滚回归测试全部通过。'
    ],
    notesEn: [
      '<strong>Dedicated Concord YAML Adaptation Layer (Original YAML Untouched)</strong>: Expands YAML 1.1 merge keys (<code>&lt;&lt;: *anchor</code> &amp; lists), normalizes <code>FINAL</code> rules to <code>MATCH</code>, remaps out-of-home provider paths in runtime copies only, strips privileged desktop DNS/NTP system writes, seeds real geo-asset copies (including <code>Country.mmdb</code>), and routes validation independently from ordinary Mihomo.',
      '<strong>Windows 5-Core Switching &amp; Lifecycle Fixes</strong>: Fixes idle vs. live hot-switching, port-release waiting, desktop runtime sync clearing external cores/System Proxy, <code>Mihomo Smart</code> LightGBM preflight hangs without <code>Model.bin</code>, overly strict unified-mode blocks on <code>sing-box</code>/<code>Xray</code>, immediate Concord apply-error reporting, and verified automatic rollback.',
      '<strong>Cross-Platform Parity &amp; Live 5-Core Verification</strong>: Synced fixes across Android packaged configs and OpenWrt <code>init.d/vynbox</code> (real geo copies + safe runtime YAML), verified end-to-end on real Windows 5-core binaries.'
    ]
  },
  {
    version: 'v2.2.3',
    date: '2026-12-31',
    titleZh: '全平台网络检测中心入口统一升级为「VynIP 官网」',
    titleEn: 'Unified “VynIP Official Site” Entry in Network Diagnostics Center Across All Platforms',
    notesZh: [
      '<strong>全平台网络检测中心按钮统一</strong>：将 Android、Windows、macOS、Linux、iOS/iPadOS 与 OpenWrt 网络检测中心的「VynBox 官网」按钮统一调整为 <strong>「VynIP 官网」</strong>，统一地球图标并直达 <code>https://ip.040130.xyz/</code>。',
      '<strong>入口职责清晰分离</strong>：VynBox 官网入口完整保留在「关于」页面中，不再重复出现在网络检测中心，其余功能与界面布局保持不变。'
    ],
    notesEn: [
      '<strong>Unified VynIP Official Entry</strong>: Replaced the “VynBox Website” button in Network Diagnostics Center across Android, Windows, macOS, Linux, iOS/iPadOS, and OpenWrt with <strong>“VynIP Official”</strong> (globe icon) opening <code>https://ip.040130.xyz/</code>.',
      '<strong>Clean Entry Separation</strong>: Keeps the VynBox official website inside the About page without changing any other functionality or layout.'
    ]
  },
  {
    version: 'v2.2.2',
    date: '2026-12-31',
    titleZh: '网络检测中心真实公网 IP 多源交叉验证与全平台 VPN/TUN 直连路径隔离修复',
    titleEn: 'Multi-Echo Public IP Cross-Verification & Cross-Platform VPN/TUN Direct Path Isolation',
    notesZh: [
      '<strong>彻底根治误识别 Cloudflare 边缘 IP 问题</strong>：采用多独立 IP 回显源并发交叉验证（边缘 <code>/cdn-cgi/trace</code> + <code>api4.ipbot.net</code> + <code>api.ip.sb</code> + <code>ipwho.is</code>，零写死零黑名单），按真实请求来源公网 IP 查询 <code>ip.040130.xyz</code> 纯净度、ASN、运营商与风险评分；同步修复 VynIP 服务端 <code>CF-Connecting-IP</code> / <code>X-Real-IP</code> 识别逻辑。',
      '<strong>全平台真「本地直连」隔离（无需关闭正在运行的代理）</strong>：Android 全五内核通过原生 <code>ConnectivityManager</code> 物理网络绑定与 <code>VpnService.protect()</code> 绕过 VPN；桌面端按系统代理 / TUN 机制隔离（Mihomo/Smart 物理网卡 <code>DIRECT</code>、macOS/Linux 物理网卡 <code>--interface</code>），OpenWrt 绑定物理 WAN 接口；无法实现指定路径时明确报错，绝不静默替代。',
      '<strong>切模式即时清缓存 & 诚实分流结论</strong>：切换检测路径立即取消旧请求、清空旧结果与路径缓存并重新探测；仅本地直连时明确展示 <strong>「代理未启用」</strong>，不再误显示「出口相同」。'
    ],
    notesEn: [
      '<strong>Fixed Cloudflare Edge IP Misattribution</strong>: Cross-verifies the real source IP across multiple independent echo endpoints (<code>/cdn-cgi/trace</code>, <code>api4.ipbot.net</code>, <code>api.ip.sb</code>, <code>ipwho.is</code>) with zero IP blocklisting before querying <code>ip.040130.xyz</code> profiles, plus server-side VynIP <code>CF-Connecting-IP</code> / <code>X-Real-IP</code> fixes.',
      '<strong>True Local-Direct VPN/TUN Bypass Across Platforms</strong>: Android binds physical non-VPN networks / <code>VpnService.protect()</code> across all 5 cores without stopping VPN; Desktop isolates System Proxy & TUN (Mihomo/Smart <code>DIRECT</code>, macOS/Linux <code>--interface</code>), OpenWrt binds physical WAN interface, and unsupported TUN/sandbox modes fail explicitly.',
      '<strong>Instant Cache Reset on Mode Switch & Honest Dual-Exit Status</strong>: Switching route modes immediately cancels in-flight probes, clears prior results/caches, and re-probes; direct-only comparisons honestly report <strong>Proxy Not Enabled</strong> instead of “Same Exit”.'
    ]
  },
  {
    version: 'v2.2.1',
    date: '2026-12-30',
    titleZh: '首页实际公网出口 IP、纯净度严格核验与全平台状态机优化',
    titleEn: 'Strict Actual Public Egress IP & Purity Verification Across All Platforms',
    notesZh: [
      '<strong>严格以真实实测出口为准</strong>：启动未连代理、或仅选中节点尚未启动时，四套主页风格统一自动展示<strong>本地网络实际公网 IP</strong> 与纯净度/风险分，绝不提前展示未连接节点；仅在代理启动并核验真实出口后才切为已验证代理出口与对应城市地标。',
      '<strong>切节点/切核/停止/故障闭环与 1:1 IP 绑定</strong>：停止代理或启动/切核失败立即清空旧代理出口并恢复核验本地公网出口；链式代理核验最终落地并预警中转泄漏；纯净度、风险评分、网络类型与归属地严格 1:1 绑定实测 IP（无可靠数据时诚实显未知），且与节点列表手动检测完全隔离。',
      '<strong>默认 ip.040130.xyz 并预留 VynIP 切换 + OpenWrt 同步</strong>：设置内新增检测源预设（默认 <code>https://ip.040130.xyz/</code> / 后续 <code>VynIP</code> 自定义服务）；OpenWrt LuCI 概览页同步在启停与切核后自动核验实际公网出口与纯净度。'
    ],
    notesEn: [
      '<strong>Strict Real-Probe Actual Egress</strong>: On launch or when selecting a node while disconnected, all 4 home styles strictly show the verified <strong>local network public IP</strong>, purity, and risk score — switching to proxy exit and matching city skyline only after real proxy egress is verified.',
      '<strong>Lifecycle Recovery, 1:1 IP Binding & Strict Isolation</strong>: Stopping proxy or encountering start/core-switch failures immediately clears stale proxy exits and re-verifies local egress; chain mode warns if exit matches relay IP; purity/risk bind strictly 1:1 to the detected IP and stay isolated from manual per-node checks.',
      '<strong>VynIP-Ready Service Preset & OpenWrt Parity</strong>: Defaults to <code>https://ip.040130.xyz/</code> with a ready preset for custom <code>VynIP</code> endpoints; OpenWrt LuCI overview now auto-verifies actual egress and purity on load, start/stop, and core switch.'
    ]
  },
  {
    version: 'v2.2.0',
    date: '2026-12-30',
    titleZh: '全平台网络检测中心、IP 质量检测与链式落地可视化（对接 ip.040130.xyz）',
    titleEn: 'All-Platform Network Diagnostics Center, IP Quality & Chain Landing Verification',
    notesZh: [
      '<strong>三大检测入口全面上线</strong>：首页实时出口 IP 卡片（联动真实出口城市地标）、节点列表单节点/批量 IP 质量检测与对比、以及内置 18 项诊断工具的独立<strong>网络检测中心</strong>（默认对接 <code>https://ip.040130.xyz/</code>，支持自定义服务地址与容灾兜底）。',
      '<strong>五内核深度联动与链式落地验证</strong>：支持本地直连、当前代理、指定节点、策略组与链式代理五种路径；Mihomo / Smart 使用独立临时代理隔离探测零干扰当前连接，可视化展示 <code>本地 → 前置中转 → 最终落地 → 目标</code> 并区分配置路径与实测落地 IP。',
      '<strong>OpenWrt 后台轻量化检测与隐私保护</strong>：LuCI 概览页新增直连/代理双出口质量卡片；首次检测明确隐私告知、默认不后台轮询、不上传任何密码/订阅/私钥，支持 IP 打码与脱敏历史导出。'
    ],
    notesEn: [
      '<strong>Three Integrated Diagnostics Entry Points</strong>: Home Real-Time Exit IP Card (syncing Panoramic Landmarks to real detected egress region), Per-Node & Batch IP Quality Inspection, and the 18-tool <strong>Network Diagnostics Center</strong> powered by <code>https://ip.040130.xyz/</code> with custom URL support.',
      '<strong>Honest 5-Core Routing & Chain Verification</strong>: Supports Local Direct, Current Proxy, Specific Node, Policy Group, and Chain Proxy paths with isolated zero-disruption probing on Mihomo/Smart and visual relay-to-landing verification.',
      '<strong>OpenWrt Exit Card & Privacy First</strong>: Lightweight LuCI dual-exit diagnostics card, explicit privacy notice before first probe, zero background polling by default, zero credential uploads, and masked IP export.'
    ]
  },
  {
    version: 'v2.1.2',
    date: '2026-12-30',
    titleZh: '全平台应用内新版本推送弹窗与自主选择更新',
    titleEn: 'All-Platform In-App Update Push Prompt & Explicit User Choice',
    notesZh: [
      '<strong>全平台自动弹窗提醒，由用户自主决定更新或不更新</strong>：Android、Windows、macOS、iOS / iPadOS、Linux 启动后自动检测新版本并弹出明确选择弹窗（<strong>立即更新 / 前往下载</strong>、<strong>暂不更新</strong>、<strong>跳过此版本</strong>），默认关闭后台静默下载；未连代理失败时在连接代理后自动补测。',
      '<strong>双源版本检测与 macOS 直连校验更新</strong>：优先读取官方 CDN <code>updates/latest.json</code>（附带版本摘要）并回退 GitHub Releases，补齐 macOS ARM64 / Intel DMG 应用内 SHA-256 校验下载安装。',
      '<strong>OpenWrt 控制台自动推送更新横幅</strong>：修复 <code>luci.vynbox</code> 远端版本识别并接入 <code>latest.json</code>，概览页顶部展示新版本提示与 <code>立即更新 / 下载安装包 / 暂不更新 / 跳过此版本</code> 操作。'
    ],
    notesEn: [
      '<strong>All-Platform In-App Update Push Prompt</strong>: Android, Windows, macOS, iOS/iPadOS, and Linux automatically detect new releases and prompt with explicit choices (<strong>Update / Download Now</strong>, <strong>Not Now</strong>, <strong>Skip This Version</strong>), with silent background auto-download disabled by default.',
      '<strong>Dual-Source Update Check & macOS SHA-256 Auto-Updater</strong>: Checks official CDN <code>updates/latest.json</code> first with GitHub Releases fallback, and wires macOS ARM64/Intel DMG builds into SHA-256 verified in-app downloads.',
      '<strong>OpenWrt LuCI Update Banner</strong>: Fixed <code>luci.vynbox</code> release tag parsing and added a dismissible overview banner offering Update, Download, Not Now, or Skip.'
    ]
  },
  {
    version: 'v2.1.1',
    date: '2026-12-30',
    titleZh: '全平台五内核 Smart / Concord 架构专项修复与 Concord 默认统一',
    titleEn: 'Cross-Platform 5-Core Smart & Concord Architectural Fix + Concord Default',
    notesZh: [
      '<strong>默认内置内核全面统一为 Concord</strong>：内核管理中心首位默认展示 <code>Concord · 默认内置内核</code>，初始化状态与「恢复默认内置 Concord」全部对齐 Concord。',
      '<strong>全平台公共层根治 <code>unsupported type: smart</code></strong>：Windows、Android 与 macOS 统一打通 Smart 策略组导入、更新、编辑、加载与代理页展示，Android TUN 中继壳与 Concord/Smart 后端彻底解耦，100% 保留原始 YAML 零降级。',
      '<strong>全平台 Concord 启动与离线地理库加固</strong>：桌面端、Android 与 OpenWrt 统一禁用启动期 <code>geodata-mode</code> / <code>geo-auto-update</code> 联网拉取并预置离线地理库，配合独立 REST <code>/version</code> 就绪检测，彻底消除启动超时。'
    ],
    notesEn: [
      '<strong>Concord First & Default Everywhere</strong>: Promoted <code>Concord</code> to the primary <code>Default Built-in</code> badge, top slot, initial state, and “Restore Built-in Concord”.',
      '<strong>Cross-Platform Common-Layer Fix for <code>unsupported type: smart</code></strong>: Unified Smart profile import, editing, validation, Android TUN relay shell, and Proxies group display across Windows, Android, and macOS with zero YAML downgrade.',
      '<strong>Cross-Platform Concord Startup Hardening</strong>: Disabled unproxied startup geodata fetches and seeded offline geo assets across Desktop, Android, and OpenWrt with independent REST <code>/version</code> readiness verification.'
    ]
  },
  {
    version: 'v2.1.0',
    date: '2026-12-30',
    titleZh: '内置五内核 Tailscale / Headscale 组网与本机回环 AI / MCP 控制台',
    titleEn: 'Built-in 5-Core Tailscale / Headscale Mesh & Loopback AI / MCP Control Center',
    notesZh: [
      '<strong>五内核 Tailscale / Headscale 组网控制台</strong>：支持 Auth Key 脱敏管理、Headscale 自定义控制服务器、Exit Node、accept-routes 与 MagicDNS，一键同步至节点库；Concord 自动提升 <code>mesh.tailscale</code>，Mihomo / Smart 直读实时组网与对等节点状态，sing-box 输出原生 <code>endpoints</code> JSON，Xray-core 诚实提示并一键切换内核。',
      '<strong>本机回环 AI / MCP 服务端（<code>127.0.0.1:19190/mcp</code>）</strong>：实现标准 Streamable HTTP JSON-RPC 2.0（<code>2025-03-26</code>），强制常时间 Bearer 鉴权与默认<strong>只读安全模式</strong>（支持 <code>dryRun</code> 预演），内置 10 项代理与组网工具、脱敏实时审计日志及 Cursor / Claude Desktop / Codex CLI 一键配置生成。',
      '<strong>Windows 端五内核专项修复</strong>：修复含 <code>type: smart</code> YAML 导入被普通 Mihomo 误拦问题（完整保留原始 Smart 配置）；修复 Concord 工作目录缺离线地理库导致 <code>did not open port 7890</code> 超时并接入独立 REST <code>/version</code> 就绪探测；修复「四内核」标签为动态五内核并支持全部五核一键启动与日志查看。',
      '<strong>全平台同步构建与校验</strong>：完整保留五大内核与 v2.0 四大主页风格，新增真实回环 HTTP MCP 安全测试、Tailscale 五内核适配测试与本机 Windows 五核实测。'
    ],
    notesEn: [
      '<strong>5-Core Tailscale / Headscale Mesh Console</strong>: Masked Auth Keys, Headscale control URL validation, Exit Node, subnet routes, MagicDNS, automatic Concord <code>mesh.tailscale</code> promotion, live Mihomo overlay telemetry, sing-box endpoint generation, and honest Xray-core guidance.',
      '<strong>Loopback-Only AI / MCP Server (<code>127.0.0.1:19190/mcp</code>)</strong>: Standard Streamable HTTP JSON-RPC 2.0 (<code>2025-03-26</code>) with constant-time Bearer auth, default Read-Only Safe Mode + <code>dryRun</code> preview, 10 tools, live audit log, and 1-click Cursor / Claude / Codex snippets.',
      '<strong>Windows 5-Core Compatibility Fixes</strong>: Unblocked importing/editing unmodified <code>type: smart</code> YAML profiles, fixed Concord startup timeout by seeding offline geo databases + verifying Clash REST <code>/version</code> readiness, fixed dynamic 5-core count, and enabled all 5 cores from Connect.',
      '<strong>Full Cross-Platform Build & Verification</strong>: Preserves all 5 cores and v2.0 fused UI styles with live 5-core Windows verification and loopback HTTP MCP tests.'
    ]
  },
  {
    version: 'v2.0.0',
    date: '2026-12-29',
    titleZh: '全新融合视觉体系、四套主页风格与真 OLED 纯黑主题',
    titleEn: 'Fused Visual System, 4 Switchable Home Styles & True OLED Pure Black',
    notesZh: [
      '<strong>四大统一主页风格一键切换</strong>：新增 <code>城市地标全景（24 国矢量天际线）</code>、<code>经典卡片（可拖拽编辑）</code>、<code>沉浸聚光</code> 与 <code>极简列表</code>，平滑过渡动画且完整保留原有全部功能。',
      '<strong>真 OLED 纯黑与 8 套精选强调色</strong>：外观设置升级为 跟随系统 / 浅色 / 深色 / OLED 纯黑（真实 <code>#000000</code> 底面），新增 8 套精选强调色胶囊并打通 <code>vynbox.theme.v1</code> JSON 主题导入导出。',
      '<strong>五内核真实能力动态呈现</strong>：新增 <code>VynBoxCoreCapabilityStrip</code> 动态能力条，严格按当前内核（Concord / Mihomo / Smart / sing-box / Xray）真实能力展示支持项，保留原有配置与全部五核。',
      '<strong>全平台 20 个校验资产同步发布</strong>：Android ARM64（原签名 + 16 KB 对齐）、Windows x64（安装版/便携版内置五核）、macOS（ARM64/Intel）、iOS/iPadOS 与 OpenWrt 24.10/25.12 同步构建校验。'
    ],
    notesEn: [
      '<strong>Four Unified Home Styles</strong>: Switch anytime between <code>Panoramic Landmarks (24 city skylines)</code>, <code>Editable Classic Cards</code>, <code>Spotlight Prism</code>, and <code>Minimal Swiss List</code>.',
      '<strong>True OLED Pure Black & 8 Curated Accents</strong>: 4-way appearance selector (System / Light / Dark / <code>#000000</code> OLED Black) plus 8 curated accent pills and <code>vynbox.theme.v1</code> JSON import/export.',
      '<strong>Honest 5-Core Capability Strip</strong>: Dynamically surfaces real capabilities of the active core (Concord, Mihomo, Smart, sing-box, Xray) with zero placeholder controls.',
      '<strong>20 Verified Cross-Platform Assets</strong>: Android ARM64 (16 KB aligned), Windows x64, macOS ARM64/Intel, iOS/iPadOS, and OpenWrt 24.10 IPK / 25.12 APK.'
    ]
  },
  {
    version: 'v1.3.1',
    date: '2026-12-28',
    titleZh: 'OpenWrt / ImmortalWrt 五内核一键下载、切换与管理升级',
    titleEn: 'OpenWrt / ImmortalWrt 1-Click 5-Core Download, Switch & Management',
    notesZh: [
      '<strong>系统页常驻五内核管理卡片</strong>：并列展示 Mihomo、Mihomo Smart、sing-box、Xray-core、Concord (Rust) 状态与体积，行内支持一键下载/更新、切换使用与安全删除。',
      '<strong>概览页五内核快捷栏直达下载</strong>：点击未下载内核直接弹出下载入口并实时透传安装日志，自动补齐 <code>libstdcpp6</code> / <code>unzip</code> 依赖。'
    ],
    notesEn: [
      '<strong>Dedicated OpenWrt 5-Core Manager Card</strong>: One-click download, switch, and removal for Mihomo, Smart, sing-box, Xray-core, and Concord directly from LuCI.',
      '<strong>Live Download Logging & Dependency Auto-Fix</strong>: Streams real progress logs and attempts automatic installation of <code>libstdcpp6</code> / <code>unzip</code> when missing.'
    ]
  },
  {
    version: 'v1.3.0',
    date: '2026-12-27',
    titleZh: '默认首选代理内核正式切换为 Concord（Rust）',
    titleEn: 'Concord (Rust) Becomes the Default Proxy Engine',
    notesZh: [
      '<strong>开箱默认 Concord v0.1.1+3</strong>：Android（进程内 16 KB 对齐 <code>libconcord.so</code>）、Windows x64 与 macOS 默认启用 Concord，仍可随时一键切回 Mihomo 等其余四核。',
      '<strong>OpenWrt 配套独立内核包</strong>：安装 <code>vynbox-core-concord</code> 后自动将默认内核切换为 Concord，主包仍内置 Mihomo 兜底开箱即用。'
    ],
    notesEn: [
      '<strong>Concord v0.1.1+3 by Default</strong>: Enabled out-of-the-box on Android (in-process 16 KB aligned <code>libconcord.so</code>), Windows x64, and macOS while keeping all 5 cores switchable.',
      '<strong>Standalone OpenWrt Core Package</strong>: Installing <code>vynbox-core-concord</code> switches OpenWrt default to Concord while keeping bundled Mihomo as fallback.'
    ]
  },
  {
    version: 'v1.2.2',
    date: '2026-12-26',
    titleZh: 'Android ARM64 正式内置进程内 libconcord.so',
    titleEn: 'Android ARM64 In-Process libconcord.so Integration',
    notesZh: [
      '在 Android CI 直接以 NDK 28 + Rust 编译 16 KB 页对齐 <code>libconcord.so</code> 并通过 JNI/JSON-RPC 2.0 对接 <code>VpnService.protect</code>，免 Root、免 Termux、免手动导入。'
    ],
    notesEn: [
      'Compiled 16 KB aligned <code>libconcord.so</code> in Android CI with JNI/JSON-RPC 2.0 and <code>VpnService.protect</code> bridge — zero root, zero Termux, zero manual binary imports.'
    ]
  },
  {
    version: 'v1.2.0',
    date: '2026-12-25',
    titleZh: 'OpenWrt 完整单包控制台与五内核 Concord 正式接入',
    titleEn: 'Unified OpenWrt Single Package & Fifth Core Concord Integration',
    notesZh: [
      'OpenWrt 24.10 IPK / 25.12 APK 整合为单一安装包，端口与 <code>inet vynbox</code> 防火墙表完整隔离，内置无订阅独立节点与中转前置校验。',
      '正式接入第五独立内核 Concord、YAML 转义修复与 Windows / macOS 五核内置打包。'
    ],
    notesEn: [
      'Consolidated OpenWrt 24.10 IPK and 25.12 APK into unified single packages with isolated ports and <code>inet vynbox</code> nftables table.',
      'Integrated fifth core Concord across desktop builds with YAML preflight validation and dialer-proxy cycle guards.'
    ]
  }
]

export const ACKNOWLEDGEMENTS = [
  { name: 'Concord (GPL-3.0)', url: 'https://github.com/concord-net/concord' },
  { name: 'Mihomo (GPL-3.0)', url: 'https://github.com/MetaCubeX/mihomo' },
  { name: 'Mihomo Smart (GPL-3.0)', url: 'https://github.com/vernesong/mihomo' },
  { name: 'sing-box', url: 'https://github.com/SagerNet/sing-box' },
  { name: 'Xray-core (MPL-2.0)', url: 'https://github.com/XTLS/Xray-core' },
  { name: 'HacBox Design Ref (GPL-3.0)', url: 'https://github.com/hacrubin/HacBox' },
  { name: 'FlClash (GPL-3.0)', url: 'https://github.com/chen08209/FlClash' },
  { name: 'openwrt-clashoo (GPL-3.0)', url: 'https://github.com/kenzok8/openwrt-clashoo' },
  { name: 'OpenWrt & LuCI', url: 'https://github.com/openwrt/openwrt' },
  { name: 'Flutter', url: 'https://github.com/flutter/flutter' }
]
