export const DOC_GROUPS = [
  { id: 'start', titleZh: '快速上手', titleEn: 'Getting Started' },
  { id: 'core', titleZh: '多内核与界面', titleEn: 'Cores & Interface' },
  { id: 'network', titleZh: '节点、中转与分流', titleEn: 'Nodes, Chains & Routing' },
  { id: 'router', titleZh: '路由器与运维', titleEn: 'OpenWrt & Maintenance' }
]

export const DOC_PAGES = [
  {
    id: 'quickstart',
    group: 'start',
    navZh: '快速开始',
    navEn: 'Quick Start',
    titleZh: '快速开始使用 VynBox',
    titleEn: 'Getting Started with VynBox',
    leadZh: 'VynBox（灵枢）采用「一软五核」架构，安装后无需自行下载代理内核即可开箱即用。',
    leadEn: 'VynBox ships with a unified five-core architecture ready out of the box — no manual core setup required.',
    sections: [
      {
        id: 'install-steps',
        headingZh: '三步完成首次连接',
        headingEn: 'Connect in Three Steps',
        blocks: [
          {
            type: 'ol',
            itemsZh: [
              '<strong>下载并校验对应平台安装包</strong>：前往 <a href="../#download">官网下载中心</a> 获取最新版，使用 <code>SHA256SUMS.txt</code> 核对文件完整性。Android 手机请仅选择 <code>VynBox-Android-*-arm64-v8a.apk</code>。',
              '<strong>导入订阅或手动添加节点</strong>：打开配置页导入 Clash YAML / Base64 分享链接 / sing-box JSON / Xray JSON，或者直接在节点管理中手动录入 SOCKS5 / HTTP / VLESS / VMess / Trojan / SS / Hysteria2 / TUIC 节点。',
              '<strong>一键连接代理</strong>：回到首页点击连接主控按钮。Android、Windows 与 macOS 默认由内置 Rust 内核 <code>Concord</code> 驱动，也可随时前往「内核管理中心」切换其他内核。'
            ],
            itemsEn: [
              '<strong>Download & Verify</strong>: Grab the latest release from the <a href="../#download">Download Center</a> and verify against <code>SHA256SUMS.txt</code>. Install only <code>VynBox-Android-*-arm64-v8a.apk</code> on Android devices.',
              '<strong>Import Subscription or Manual Nodes</strong>: Load Clash YAML, Base64 share links, sing-box JSON, or Xray JSON — or add standalone nodes without any subscription.',
              '<strong>Connect</strong>: Tap Connect on the dashboard. Android, Windows, and macOS run bundled Rust core <code>Concord</code> by default; switch to any of the other four cores anytime.'
            ]
          },
          {
            type: 'note',
            zh: '<strong>首次启动提示</strong>：应用首次启动会展示免责声明，阅读后可点击「一键填写」或手动输入确认文本后进入主界面；操作不会覆盖系统剪贴板。',
            en: '<strong>First Launch</strong>: Read and confirm the disclaimer on first start. One-click fill helps enter the confirmation text without touching your system clipboard.'
          }
        ]
      },
      {
        id: 'package-distinction',
        headingZh: '务必区分三种常见安装包后缀',
        headingEn: 'Distinguishing Android APK, OpenWrt APK & OpenWrt IPK',
        blocks: [
          {
            type: 'table',
            headZh: ['文件名模式', '适用设备', '包管理器 / 说明'],
            headEn: ['Filename Pattern', 'Target Device', 'Manager / Notes'],
            rowsZh: [
              ['<code>VynBox-Android-v*-arm64-v8a.apk</code>', 'Android 手机 / 平板', 'Android 原生安装包（正式签名 + 16 KB 页对齐，内置五核）'],
              ['<code>VynBox-OpenWrt-25.12-v*-&lt;arch&gt;.apk</code>', 'OpenWrt / ImmortalWrt 25.12 路由器', '<strong>仅路由器 apk-tools 使用，不可安装到 Android 手机</strong>'],
              ['<code>VynBox-OpenWrt-24.10-v*-&lt;arch&gt;.ipk</code>', 'OpenWrt / ImmortalWrt 24.10 路由器', '路由器 opkg 安装包，单包内置完整 LuCI 界面与 Mihomo 兜底内核']
            ],
            rowsEn: [
              ['<code>VynBox-Android-v*-arm64-v8a.apk</code>', 'Android Phone / Tablet', 'Signed Android APK (16 KB aligned, all 5 cores bundled)'],
              ['<code>VynBox-OpenWrt-25.12-v*-&lt;arch&gt;.apk</code>', 'OpenWrt / ImmortalWrt 25.12 Router', '<strong>Router apk-tools package ONLY — never install on Android</strong>'],
              ['<code>VynBox-OpenWrt-24.10-v*-&lt;arch&gt;.ipk</code>', 'OpenWrt / ImmortalWrt 24.10 Router', 'Router opkg single package with full LuCI UI & built-in Mihomo']
            ]
          }
        ]
      }
    ]
  },
  {
    id: 'cores',
    group: 'core',
    navZh: '五大内核与能力矩阵',
    navEn: 'Five-Core Matrix',
    titleZh: '五大代理内核架构与自由切换',
    titleEn: 'Five-Core Architecture & Dynamic Switching',
    leadZh: 'VynBox 将 Concord、Mihomo、Mihomo Smart、sing-box 与 Xray-core 纳入统一适配器层，依据真实能力动态呈现功能，绝不提供虚假占位。',
    leadEn: 'VynBox unifies Concord, Mihomo, Mihomo Smart, sing-box, and Xray-core behind a strict capability adapter — exposing only verified features per core.',
    sections: [
      {
        id: 'core-matrix',
        headingZh: '五内核能力总览',
        headingEn: 'Capability Comparison Matrix',
        blocks: [
          {
            type: 'table',
            headZh: ['内核', '固定版本', '许可证', 'Smart 策略', '链式前置', '控制接口'],
            headEn: ['Core', 'Pinned Version', 'License', 'Smart Group', 'Chaining', 'Control API'],
            rowsZh: [
              ['<strong>Concord（默认）</strong>', '<code>v0.1.1+3</code>', 'GPL-3.0-or-later', '原生支持', '<code>dialer-proxy</code>', 'JSON-RPC 2.0 / Clash REST'],
              ['<strong>Mihomo</strong>', '<code>v1.19.35</code>', 'GPL-3.0', '不支持（自动拦截）', '<code>dialer-proxy</code>', 'Native IPC / Clash REST'],
              ['<strong>Mihomo Smart</strong>', '<code>alpha-smart-1348c4d</code>', 'GPL-3.0', '原生支持', '<code>dialer-proxy</code>', 'Clash API'],
              ['<strong>sing-box</strong>', '<code>v1.14.9</code>', 'GPL-3.0-or-later', '统一转换支持', '<code>detour</code>', 'Unified YAML / Native JSON'],
              ['<strong>Xray-core</strong>', '<code>v26.11.9</code>', 'MPL-2.0', '统一转换支持', '<code>sockopt.dialerProxy</code>', 'Unified YAML / Native JSON']
            ],
            rowsEn: [
              ['<strong>Concord (Default)</strong>', '<code>v0.1.1+3</code>', 'GPL-3.0-or-later', 'Native', '<code>dialer-proxy</code>', 'JSON-RPC 2.0 / Clash REST'],
              ['<strong>Mihomo</strong>', '<code>v1.19.35</code>', 'GPL-3.0', 'Blocked safely', '<code>dialer-proxy</code>', 'Native IPC / Clash REST'],
              ['<strong>Mihomo Smart</strong>', '<code>alpha-smart-1348c4d</code>', 'GPL-3.0', 'Native', '<code>dialer-proxy</code>', 'Clash API'],
              ['<strong>sing-box</strong>', '<code>v1.14.9</code>', 'GPL-3.0-or-later', 'Unified Mode', '<code>detour</code>', 'Unified YAML / Native JSON'],
              ['<strong>Xray-core</strong>', '<code>v26.11.9</code>', 'MPL-2.0', 'Unified Mode', '<code>sockopt.dialerProxy</code>', 'Unified YAML / Native JSON']
            ]
          },
          {
            type: 'shot-pair',
            desktop: {
              shot: 'cores',
              captionZh: '桌面端五内核管理中心：顶部实时能力条 + 五核切换与 SHA-256 校验',
              captionEn: 'Desktop 5-Core Manager with live capability strip and SHA-256 verification'
            },
            android: {
              shot: 'android-cores',
              captionZh: 'Android 五内核管理：内置 16 KB 对齐 libconcord.so，免 Root 随时切换',
              captionEn: 'Android 5-Core Manager with bundled in-process libconcord.so'
            }
          }
        ]
      },
      {
        id: 'safety-guards',
        headingZh: '安全门禁与切换回滚机制',
        headingEn: 'Safety Gates & Automatic Rollback',
        blocks: [
          {
            type: 'ul',
            itemsZh: [
              '<strong>SHA-256 完整性校验</strong>：所有内置与导入的内核文件均在启动与切换前校验散列，发现篡改自动拒绝加载并回退至内置安全内核。',
              '<strong>配置预检与失败回滚</strong>：切换 Concord 前执行 <code>concord -t -c</code> 预检，不兼容配置会展示真实原因并安全回滚，不会静默删规则或意外直连。',
              '<strong>Android 单 VPN 安全隔离</strong>：同一时间仅由唯一 VpnService 持有 TUN 文件描述符，不争抢端口、不要求 Root、不向应用可写目录释放动态可执行代码。'
            ],
            itemsEn: [
              '<strong>SHA-256 Integrity Check</strong>: Bundled and imported core binaries are verified before activation; tampered files are rejected automatically.',
              '<strong>Pre-flight & Safe Rollback</strong>: Concord validates configs via <code>concord -t -c</code> prior to switch; incompatible profiles fail cleanly and roll back without silent leaks.',
              '<strong>Single Android VpnService</strong>: Only one VPN service holds the TUN fd at any time — no root required and zero dynamic executable loading from writable storage.'
            ]
          }
        ]
      }
    ]
  },
  {
    id: 'home-styles',
    group: 'core',
    navZh: '四大主页风格与 OLED 主题',
    navEn: 'Home Styles & OLED Theme',
    titleZh: 'v2.0 融合视觉体系：四套主页风格与真 OLED 纯黑',
    titleEn: 'v2.0 Fused Visual System: Four Home Styles & True OLED Black',
    leadZh: '点击主页右上角「主页风格」图标或前往「外观设置」，即可在四种完整绑定的实时主页之间一键切换。',
    leadEn: 'Tap the Home Style icon in the top bar or visit Appearance Settings to switch seamlessly across four live dashboard layouts.',
    sections: [
      {
        id: 'four-styles',
        headingZh: '四种主页风格实拍对比',
        headingEn: 'Four Switchable Home Styles',
        blocks: [
          {
            type: 'shot-grid',
            items: [
              { shot: 'landmark', captionZh: '城市地标全景：24 国矢量天际线 + 五核能力条 + 双曲线网速波形', captionEn: 'Landmark Panorama: 24 city skylines + 5-core strip + traffic waveform' },
              { shot: 'classic', captionZh: '经典卡片：完整保留原有拖拽排序/缩放/增删模块化网格', captionEn: 'Classic Cards: Editable drag/resize modular widget grid' },
              { shot: 'spotlight', captionZh: '沉浸聚光：居中聚光光晕 + 立体电源棱镜 + 等宽计时器', captionEn: 'Spotlight Hero: Centered radial glow + 3D prism trigger + uptime clock' },
              { shot: 'minimal', captionZh: '极简列表：无卡片瑞士排版 + 超大实时速率 + 高密度单行仪表', captionEn: 'Minimal List: Cardless Swiss typography + bold speed + hairline rows' }
            ]
          }
        ]
      },
      {
        id: 'oled-accents',
        headingZh: '真 OLED 纯黑与 8 套精选强调色',
        headingEn: 'True OLED Pure Black & 8 Curated Accents',
        blocks: [
          {
            type: 'p',
            zh: '外观设置现提供四档模式：<strong>跟随系统</strong>、<strong>浅色</strong>、<strong>深色</strong>与<strong>OLED 纯黑</strong>（真实 <code>#000000</code> 背景搭配阶梯中性碳黑卡片），并内置 8 套精选强调色胶囊，同时完整兼容跨平台 <code>vynbox.theme.v1</code> JSON 预设导入导出。',
            en: 'Appearance Settings offers four modes: <strong>System</strong>, <strong>Light</strong>, <strong>Dark</strong>, and <strong>OLED Pure Black</strong> (true <code>#000000</code> backdrop with stepped carbon containers), paired with 8 curated accent pills and <code>vynbox.theme.v1</code> JSON import/export.'
          },
          {
            type: 'shot-pair',
            desktop: { shot: 'theme', captionZh: '桌面端外观设置：2×2 风格缩略图、四档外观与 8 套强调色', captionEn: 'Desktop Appearance: 2x2 style picker, 4 theme modes & 8 curated accents' },
            android: { shot: 'android-theme', captionZh: '移动端外观设置：夜间 OLED 纯黑舒适省电', captionEn: 'Android Appearance Settings in OLED Pure Black' }
          }
        ]
      }
    ]
  },
  {
    id: 'nodes-chain',
    group: 'network',
    navZh: '手动节点与链式代理',
    navEn: 'Manual Nodes & Chains',
    titleZh: '无订阅手动添加节点与链式前置 / 落地代理',
    titleEn: 'Subscription-Free Manual Nodes & Chained Relays',
    leadZh: '无需依赖任何订阅地址即可独立添加节点，并支持将常规节点作为前置中转，转发至静态 ISP 或海外落地节点。',
    leadEn: 'Add nodes independently without subscriptions and chain standard relays to static ISP landing exits safely across all five cores.',
    sections: [
      {
        id: 'manual-import',
        headingZh: '无订阅手动导入节点',
        headingEn: 'Adding Standalone Nodes',
        blocks: [
          {
            type: 'ol',
            itemsZh: [
              '进入「配置 → 节点管理」，支持通过<strong>剪贴板识别</strong>、<strong>手动表单填写</strong>、<strong>文件导入</strong>或 <strong>Android 扫码</strong>快速添加节点。',
              '自动识别 <code>socks5://</code>、<code>http://</code>、<code>https://</code>、<code>vless://</code>、<code>vmess://</code>、<code>trojan://</code>、<code>ss://</code>、<code>hysteria2://</code>、<code>tuic://</code> 链接。',
              '无订阅环境下保存首个启用节点后，VynBox 自动生成托管「本地节点」配置，回到代理页选择后即可启动。'
            ],
            itemsEn: [
              'Open <strong>Profiles → Node Management</strong> and import via clipboard, manual form, file, or Android QR scanner.',
              'Automatically recognizes <code>socks5://</code>, <code>http://</code>, <code>https://</code>, <code>vless://</code>, <code>vmess://</code>, <code>trojan://</code>, <code>ss://</code>, <code>hysteria2://</code>, and <code>tuic://</code> URIs.',
              'When no subscription exists, saving your first enabled node automatically creates a managed Local Profile ready to start.'
            ]
          }
        ]
      },
      {
        id: 'chain-relay',
        headingZh: '前置中转与静态 ISP 落地编排',
        headingEn: 'Relay & Static ISP Landing Chains',
        blocks: [
          {
            type: 'p',
            zh: '先把中转节点保存为常规节点，再编辑落地节点（例如住宅/静态 ISP 出口）并指定对应的前置节点或策略组。VynBox 会根据当前运行内核自动完成跨核映射：',
            en: 'Save your relay as a standard node, then edit your landing node (e.g., static ISP exit) and select the upstream relay or group. VynBox translates chaining natively per core:'
          },
          {
            type: 'ul',
            itemsZh: [
              '<strong>Concord / Mihomo / Mihomo Smart</strong>：自动生成节点级 <code>dialer-proxy</code>。',
              '<strong>sing-box</strong>：自动映射为 <code>detour</code> 出站链。',
              '<strong>Xray-core</strong>：自动映射为 <code>streamSettings.sockopt.dialerProxy</code>。',
              '<strong>环路与缺失保护</strong>：保存和启动前自动检测前置环路与缺失目标，明确报错阻断，绝不偷偷降级为直连。'
            ],
            itemsEn: [
              '<strong>Concord / Mihomo / Mihomo Smart</strong>: Emits node-level <code>dialer-proxy</code>.',
              '<strong>sing-box</strong>: Translates cleanly to outbound <code>detour</code>.',
              '<strong>Xray-core</strong>: Translates to <code>streamSettings.sockopt.dialerProxy</code>.',
              '<strong>Cycle & Missing-Target Guards</strong>: Validates loops and missing hops before start — never silently downgrading to direct.'
            ]
          }
        ]
      }
    ]
  },
  {
    id: 'routing-smart',
    group: 'network',
    navZh: '分流规则与 Smart 策略组',
    navEn: 'Routing & Smart Groups',
    titleZh: '自定义分流、Smart 策略组与离线订阅转换',
    titleEn: 'Custom Routing, Smart Groups & Offline Subscription Parser',
    leadZh: '所有订阅格式均在本地离线解析与转换，杜绝将私人订阅链接上传至第三方在线转换服务器。',
    leadEn: 'All subscription formats are parsed and converted 100% locally on your device — never sending private links to third-party web converters.',
    sections: [
      {
        id: 'subscription-formats',
        headingZh: '支持的订阅与配置格式',
        headingEn: 'Supported Subscription & Config Formats',
        blocks: [
          {
            type: 'ul',
            itemsZh: [
              '<strong>Clash / Mihomo YAML</strong>：原生支持 <code>select</code>、<code>url-test</code>、<code>fallback</code>、<code>load-balance</code> 与 <code>smart</code> 策略组、<code>rule-providers</code>、<code>proxy-providers</code> 与自定义 DNS。',
              '<strong>Base64 / V2Ray 分享链接订阅</strong>：自动解压 gzip/deflate 并解析主流协议链接，生成统一配置供五大内核共享。',
              '<strong>sing-box JSON &amp; Xray JSON</strong>：支持转为统一模型共享，也可在内核管理中心切换「原生 JSON 模式」直接加载高级原生配置。'
            ],
            itemsEn: [
              '<strong>Clash / Mihomo YAML</strong>: Full support for <code>select</code>, <code>url-test</code>, <code>fallback</code>, <code>load-balance</code>, <code>smart</code>, rule/proxy providers, and DNS.',
              '<strong>Base64 / V2Ray Share Links</strong>: Offline decoding & conversion shared across all five engines.',
              '<strong>sing-box JSON &amp; Xray JSON</strong>: Import into unified mode or load natively via Native JSON Mode.'
            ]
          }
        ]
      },
      {
        id: 'yaml-safety',
        headingZh: 'YAML 转义与防泄漏校验',
        headingEn: 'YAML Escaping & Leak Prevention',
        blocks: [
          {
            type: 'p',
            zh: 'VynBox 针对历史常见的 <code>yaml: found unknown escape character</code> 与十六进制 <code>short-id</code> 解析差异做了结构化安全序列化，并在统一转换阶段强制拦截策略组隐藏 <code>REJECT</code>、缺失 <code>no-resolve</code> 的 IP 拒绝规则与 TLS 明文降级。',
            en: 'Structured serialization prevents YAML escape errors (such as <code>\\/</code> and hex <code>short-id</code> mismatches) while unified translation enforces strict anti-leak checks against implicit direct fallbacks and TLS downgrades.'
          }
        ]
      }
    ]
  },
  {
    id: 'tailscale-mcp',
    group: 'network',
    navZh: 'Tailscale 组网与 AI / MCP',
    navEn: 'Tailscale Mesh & AI / MCP',
    titleZh: '内置 Tailscale / Headscale 组网与本机 AI / MCP 控制台',
    titleEn: 'Built-in Tailscale / Headscale Mesh & Local AI / MCP Server',
    leadZh: 'VynBox v2.1.0 起原生内置五内核 Tailscale 组网管理页面与仅本机回环的 Model Context Protocol (MCP) 服务端，兼顾异地私网互联与 AI 客户端安全协作。',
    leadEn: 'Starting with v2.1.0, VynBox embeds a 5-core Tailscale/Headscale console and a strictly loopback-only MCP server for AI clients.',
    sections: [
      {
        id: 'tailscale-five-cores',
        headingZh: 'Tailscale / Headscale 五内核适配矩阵',
        headingEn: 'Tailscale / Headscale 5-Core Support Matrix',
        blocks: [
          {
            type: 'table',
            headZh: ['内核', '适配模式', '说明'],
            headEn: ['Core', 'Integration Mode', 'Notes'],
            rowsZh: [
              ['<strong>Concord（默认）</strong>', '顶层 <code>mesh.tailscale</code>', '生成运行配置时自动将托管 Tailscale 节点提升为 <code>mesh.tailscale</code> 块'],
              ['<strong>Mihomo / Smart</strong>', '原生 <code>type: tailscale</code> 节点', '直接接入策略组并回传实时组网 IP、路由、在线对等节点与登录链接'],
              ['<strong>sing-box</strong>', '原生 <code>endpoints</code> + MagicDNS', '一键生成并复制 <code>endpoints[].type = "tailscale"</code> 与 <code>*.ts.net</code> DNS JSON'],
              ['<strong>Xray-core</strong>', '暂不支持原生 Tailscale', '诚实提示并提供一键切换内核入口，绝不静默降级直连']
            ],
            rowsEn: [
              ['<strong>Concord (Default)</strong>', 'Top-level <code>mesh.tailscale</code>', 'Automatically promotes managed Tailscale node into <code>mesh.tailscale</code> YAML'],
              ['<strong>Mihomo / Smart</strong>', 'Native <code>type: tailscale</code> node', 'Joins proxy groups and reports live IPs, routes, peers, and login URLs'],
              ['<strong>sing-box</strong>', 'Native <code>endpoints</code> + MagicDNS', 'Generates ready-to-copy <code>endpoints</code> and <code>*.ts.net</code> DNS JSON'],
              ['<strong>Xray-core</strong>', 'Not natively supported', 'Shows honest warning with 1-tap core switch; never silently falls back to direct']
            ]
          }
        ]
      },
      {
        id: 'mcp-server-guide',
        headingZh: '本机 AI / MCP 服务接入与安全机制',
        headingEn: 'Local AI / MCP Server Setup & Security',
        blocks: [
          {
            type: 'ul',
            itemsZh: [
              '<strong>仅监听本机回环</strong>：固定绑定 <code>127.0.0.1:19190/mcp</code>（端口可自定义，绝不监听 <code>0.0.0.0</code> 暴露局域网）。',
              '<strong>Bearer 令牌鉴权</strong>：默认生成 32 字节加密随机令牌，常时间校验，支持界面脱敏查看、复制与一键轮换；令牌与 Tailscale Auth Key 永不写入审计日志。',
              '<strong>默认只读安全模式</strong>：支持 10 项工具（状态、五核、策略组、实测延迟、连接与内存、日志、Tailscale 脱敏状态、切核、切节点、改模式）；写入类工具默认拦截并支持 <code>dryRun: true</code> 预演。'
            ],
            itemsEn: [
              '<strong>Loopback Only</strong>: Binds strictly to <code>127.0.0.1:19190/mcp</code> (customizable port, never exposed on LAN).',
              '<strong>Bearer Authentication</strong>: 32-byte crypto-random token with constant-time validation, reveal/copy/rotate controls, and zero secret logging.',
              '<strong>Read-Only Safe Mode by Default</strong>: 10 built-in tools; mutating calls are blocked unless <code>dryRun: true</code> or explicitly unlocked by the user.'
            ]
          },
          {
            type: 'code',
            label: 'Cursor / Streamable HTTP MCP Client Config',
            code: `{
  "mcpServers": {
    "vynbox": {
      "url": "http://127.0.0.1:19190/mcp",
      "headers": {
        "Authorization": "Bearer <在 VynBox AI / MCP 控制台一键复制>"
      }
    }
  }
}`
          }
        ]
      }
    ]
  },
  {
    id: 'openwrt',
    group: 'router',
    navZh: 'OpenWrt 路由器指南',
    navEn: 'OpenWrt Router Guide',
    titleZh: 'OpenWrt / ImmortalWrt 路由器部署与五内核一键下载',
    titleEn: 'OpenWrt / ImmortalWrt Deployment & 1-Click 5-Core Manager',
    leadZh: '单包整合完整 LuCI 管理界面与后台服务，默认与 ClashOO / OpenClash 完整隔离端口与防火墙规则，重点适配 Cudy TR3000（aarch64_cortex-a53）及 x86_64 软路由。',
    leadEn: 'Unified single-package deployment with full LuCI UI, isolated ports & nftables rules, and in-UI 1-click 5-core download/switching.',
    sections: [
      {
        id: 'openwrt-install',
        headingZh: '按固件系列安装单包',
        headingEn: 'Install by Firmware Series',
        blocks: [
          {
            type: 'code',
            label: 'OpenWrt / ImmortalWrt 24.10 (opkg · IPK)',
            code: `# 1. 确认架构 (常见 Cudy TR3000 为 aarch64_cortex-a53)
opkg print-architecture

# 2. 更新源并安装 VynBox 单包
opkg update
opkg install ./VynBox-OpenWrt-24.10-v2.0.0-aarch64_cortex-a53.ipk

# 3. （可选）离线安装独立 Concord 内核包并自动设为默认
opkg install ./vynbox-core-concord-OpenWrt-24.10-v0.1.1.3-aarch64_cortex-a53.ipk`
          },
          {
            type: 'code',
            label: 'OpenWrt / ImmortalWrt 25.12 (apk-tools · APK)',
            code: `# 1. 确认架构
apk --print-arch

# 2. 更新源并安装已校验的 VynBox 本地 APK（勿装到 Android）
apk update
apk add --allow-untrusted ./VynBox-OpenWrt-25.12-v2.0.0-aarch64_cortex-a53.apk

# 3. （可选）离线安装独立 Concord 内核包
apk add --allow-untrusted ./vynbox-core-concord-OpenWrt-25.12-v0.1.1.3-aarch64_cortex-a53.apk`
          }
        ]
      },
      {
        id: 'openwrt-five-cores',
        headingZh: 'LuCI 界面一键下载、切换与删除五内核',
        headingEn: '1-Click 5-Core Download & Switching in LuCI',
        blocks: [
          {
            type: 'ul',
            itemsZh: [
              '安装后刷新 LuCI，进入左侧 <strong>服务 → VynBox</strong> 即可直达完整管理面板（无需寻找外部端口）。',
              '主包内置官方 <code>mihomo</code> 稳定版开箱即用；进入 <strong>系统 → 五内核管理</strong> 或点击 <strong>概览页内核栏</strong>，可一键自动下载并切换 <code>Mihomo (稳定/Alpha)</code>、<code>Mihomo Smart</code>、<code>sing-box</code>、<code>Xray-core</code>、<code>Concord (Rust)</code>，也支持随时删除未使用的内核释放闪存。',
              '<strong>端口与防火墙完整隔离</strong>：默认端口 <code>17890/17891/17982/18080/11080/11053/19090</code>，独立 nftables 表 <code>inet vynbox</code>，不覆盖 ClashOO / OpenClash 文件。'
            ],
            itemsEn: [
              'Refresh LuCI and open <strong>Services → VynBox</strong> to enter the full dashboard directly.',
              'Ships with bundled <code>mihomo</code> ready to run; open <strong>System → 5-Core Manager</strong> or click the Overview core pill to download, switch, or delete Mihomo, Smart, sing-box, Xray-core, and Concord in one click.',
              '<strong>Full Isolation</strong>: Dedicated ports (<code>17890–19090</code>) and isolated nftables table <code>inet vynbox</code> prevent conflicts with ClashOO or OpenClash.'
            ]
          }
        ]
      }
    ]
  },
  {
    id: 'verify-license',
    group: 'router',
    navZh: '校验、边界与开源许可',
    navEn: 'Verify, Limits & License',
    titleZh: 'SHA-256 校验、诚实边界与开源许可声明',
    titleEn: 'SHA-256 Verification, Known Limits & Open-Source License',
    leadZh: 'VynBox 坚持透明披露每一项能力边界与构建签名状态，并严格遵守 GPL-3.0 与上游开源项目的版权署名义务。',
    leadEn: 'VynBox transparently documents verification status, signing state, and GPL-3.0 / third-party license compliance.',
    sections: [
      {
        id: 'sha256-verify',
        headingZh: '核对安装包 SHA-256',
        headingEn: 'Verify Package SHA-256 Checksums',
        blocks: [
          {
            type: 'code',
            label: 'Windows PowerShell / Linux / macOS',
            code: `# Windows PowerShell
Get-FileHash .\VynBox-Windows-v2.0.0-x64.exe -Algorithm SHA256

# Linux / macOS / OpenWrt
sha256sum -c SHA256SUMS.txt --ignore-missing`
          }
        ]
      },
      {
        id: 'known-limits',
        headingZh: '诚实边界与签名说明',
        headingEn: 'Verification Boundary & Signing Status',
        blocks: [
          {
            type: 'ul',
            itemsZh: [
              '<strong>Android ARM64</strong>：使用专属正式发布证书签名（SHA-256 指纹 <code>55adf334...76d6a3</code>）并通过 16 KB 页对齐校验；<code>sing-box</code> 外部二进制仅在 4 KB 内存页设备开放，16 KB 设备自动保护隐藏。',
              '<strong>Windows &amp; Apple</strong>：Windows 安装程序尚未配置商业代码签名（首次运行可能出现 SmartScreen 提示）；macOS DMG 为临时签名未经公证；iOS / iPadOS IPA 为未签名通用包，需自行重签安装。',
              '<strong>开源许可</strong>：VynBox 以 <strong>GNU GPL-3.0</strong> 开源，完整上游源码链接、固定版本哈希与第三方声明见仓库 <a href="https://github.com/Lcy040109/VynBox/blob/vynbox/develop/THIRD_PARTY_NOTICES.md" target="_blank" rel="noopener">THIRD_PARTY_NOTICES.md</a>。界面设计参考与 24 国城市地标矢量遵守 HacBox GPL-3.0-or-later 及第 7 条 NOTICE 署名，VynBox 保持完全独立品牌、名称与 Logo。'
            ],
            itemsEn: [
              '<strong>Android ARM64</strong>: Signed with dedicated release cert (<code>55adf334...76d6a3</code>) and 16 KB page-aligned; external <code>sing-box</code> is hidden automatically on 16 KB page devices.',
              '<strong>Windows &amp; Apple</strong>: Windows installer is unsigned; macOS DMG is ad-hoc signed without notarization; iOS/iPadOS universal IPA is unsigned and requires self-signing.',
              '<strong>Open Source License</strong>: Released under <strong>GNU GPL-3.0</strong>. Full upstream attribution and pinned commits are listed in <a href="https://github.com/Lcy040109/VynBox/blob/vynbox/develop/THIRD_PARTY_NOTICES.md" target="_blank" rel="noopener">THIRD_PARTY_NOTICES.md</a>. Visual reference & skyline vectors comply with HacBox GPL-3.0-or-later and Section 7 NOTICE while preserving VynBox’s independent brand and logo.'
            ]
          }
        ]
      }
    ]
  }
]
