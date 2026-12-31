## VynBox 2.3.0

- **完整 Clash YAML 配置兼容与五内核提供者 / 动态策略组全平台专项修复**：
  - **全面支持复杂完整 YAML 字段（零改写、零删减用户原始配置）**：完整适配 `proxies`（含 WireGuard `peers:` 与 `dialer-proxy` 落地节点）、`proxy-providers`（含 `override.additional-prefix/suffix`、`filter`、`exclude-filter`、`health-check`、`proxy`）、`proxy-groups`（含 `type: smart`、`include-all`、`include-all-proxies`、`include-all-providers`、`use`、`filter`、`exclude-filter`、`exclude-type` 与 PCRE `(?i)` 正则标志）及 `rule-providers`。
  - **修复切核后策略组为空 & 提供者列表不显示**：
    - `CoreProxyBridge` 新增全五内核 `loadProviders()` 与 `updateProvider()`：桌面端对接 `Concord` / `Mihomo Smart` 实时 `/providers/proxies` 与 `/providers/rules` REST 接口，Android 端接入 Concord JSON-RPC（`provider.list` / `provider.update`）与 Smart REST 接口，`Mihomo` 走原生 IPC，空闲时基于原 YAML 完整展开静态提供者与动态策略组，`sing-box` / `Xray-core` 诚实提示能力边界且不再因 WireGuard `peers:` 或 `include-all` 崩溃。
    - 修复 `ConcordControllerClient` 对含中文、空格与方括号节点名的 URL 双重编码问题（`%` → `%25`），并新增 Mihomo / Mihomo Smart 提供者节点延迟测速 404 自动回落 `/providers/proxies/:provider/:proxy/healthcheck`（桌面端与 Android 同步修复）。
    - 修复 `CoreManager.switchCore()` 在提交新 `activeCore` 前刷新状态、Android 切回普通 Mihomo 时未重新加载真实用户 YAML、外部内核工作目录未同步已缓存 `rule_provider/` / `ruleset/` / `proxies/` 实文件等问题，并新增启动后 2s / 6s 提供者与策略组自动补刷新。
  - **OpenWrt 双 UI 融合升级（HacBox 全景首页 + BettBox 代理与提供者 WebUI，不修改其他平台 UI）**：
    - **LuCI 总览页升级**：新增 HacBox 风格城市地标全景 Hero（根据 VynIP 实测公网出口地区动态切换香港/东京/新加坡/纽约/伦敦/台北/柏林/上海/全球天际线 SVG），支持 **4 套主页风格**（全景地标 / 经典卡片 / 沉浸聚光 / 极简列表）、**浅色 / 深色 / OLED 纯黑** 主题与 **6 套强调色**，完整保留五内核一键下载与切换、实时流量波形、VynIP 出口检测、透明代理与防火墙4 控制。
    - **新增 LuCI「代理与提供者」独立视图 (`admin/services/vynbox/proxies`)**：融合 BettBox 布局与交互，原生支持 `Smart` 策略组、策略组筛选排序、单节点与整组测速（含提供者节点 healthcheck 回落）、代理提供者流量/到期进度条与规则提供者一键单个/批量刷新。
    - **新增轻量化独立路由器 WebUI (`/vynbox/`)**：纯原生 HTML/CSS/JS（压缩后仅 ~17 KB，零外部 CDN 依赖，针对 Cudy TR3000 512 MB RAM 优化），适配手机、平板与桌面浏览器，同时支持 LuCI 入口与独立网页直达，自动打入 OpenWrt 24.10 IPK 与 25.12 APK 单包。
  - **真实回归验证**：新增脱敏全量 YAML 回归测试 [full_yaml_providers_regression_test.dart](test/cores/full_yaml_providers_regression_test.dart)，实测普通版与 Smart 版复杂多提供者配置在 Concord 与 Mihomo Smart 下完整加载策略组、代理/规则提供者、动态 `include-all` 节点、在线更新、切换、真实测速与代理转发；OpenWrt 全部 JS/SH/JSON 语法及 IPK/APK 单包校验全部通过。

## VynBox 2.2.5

- **彻底修复启动 Concord 后代理页面显示「暂无代理」的问题，并建立五内核独立节点读取、切换、测速与状态同步适配层**：
  - **根因定位与修复**：
    - 修复 Android VPN 启动后 `_backgroundLoad()` 直接调用普通 Mihomo（`libmeta.so`）的 `clashCore.getProxiesGroups()` 覆盖 `groupsProvider`，将 Concord / Smart 的真实策略组冲刷成空壳 `[GLOBAL]`、导致规则模式下立刻显示「暂无代理」的竞态 Bug。
    - 修复 Concord REST `/proxies` 返回 `"GLOBAL": { "hidden": true }` 导致全局模式与裸节点配置下被可见性过滤隐藏全部策略组的问题；按 `GLOBAL.all` 保留显示顺序，并为无 `proxy-groups` 的裸节点 YAML 自动映射真实可见节点选择器（绝不构造模拟节点）。
    - 修复非 Smart 订阅或普通 Mihomo 拒绝的 Concord 专属配置在空闲/启动期间错误回落普通 Mihomo 接口导致节点为空的问题，以及 Android 端普通 `libmeta.so` 拒绝 Concord 配置时未同步加载中立 TUN 壳导致启动受阻的问题。
    - 修复切换内核、启动 VPN、切换模式后未触发五内核节点列表刷新，以及代理页错误调用 Mihomo 专属 `getMode()`、`changeProxy()` 与 `getDelay()` 的问题。
  - **五内核独立节点与测速适配层（`CoreProxyBridge`）**：
    - **Concord**：桌面端对接实时认证 Clash REST（`/proxies`、`PUT /proxies/:group`、`/proxies/:name/delay`、`PATCH /configs`）；Android 端新增原生 JSON-RPC 2.0 通道（`proxy.groups`、`proxy.select`、`delay.test`、`config.general`、`config.patch`），切节点与测速无需重启 VPN。
    - **Mihomo Smart**：桌面端与 Android 端均新增独立本机认证 Clash REST 控制器，支持实时节点列表读取、热切换节点（免重启进程）、真实延迟测速与模式同步。
    - **Mihomo**：继续通过原生 IPC / JNI 管理节点、切换与延迟测速，冷启动未完成加载前提供原 YAML 安全回退。
    - **sing-box / Xray-core**：统一模式直接从有效 YAML 同步真实节点与策略组（原生 JSON 模式保持 `NativeCoreProxiesView`），运行期间测试当前激活出站节点时通过本机代理端口发起真实 HTTP RTT 探测，未选中节点诚实返回 `-1`（绝不伪造延迟）。
  - **全平台同步修复**：
    - **OpenWrt / ImmortalWrt**：`init.d/vynbox` 启动 Concord 时在隔离运行副本中自动注入 UCI `dash_port`（默认 `19090`）与 `dash_pass` 为 `external-controller` / `secret`，确保路由器控制台与面板可实时读取 Concord 节点与测速。
    - **iOS / iPadOS**：`AppleClashHandler._decode()` 同步接入 YAML 1.1 合并键展开与安全引号化，避免合法 Clash YAML 节点丢失。
  - **真实五内核验证**：新增 [five_core_proxy_sync_test.dart](test/cores/five_core_proxy_sync_test.dart)，在真实 Windows 环境下对 `Concord`、`Mihomo Smart`、`sing-box`、`Xray-core`、`Mihomo` 实测节点列表展示、实时节点切换（流量从上游 A 切至上游 B）、真实延迟测速（>0 ms 实测 RTT）及模式切换，162 项回归测试与 `flutter analyze` 全部通过。

## VynBox 2.2.4

- **Concord YAML 配置兼容性与全平台五内核切换机制专项修复**：
  - **Concord 专属 YAML 适配层全面升级（参考官方 `concord-net/concord` 源码核查，零改写用户原始 YAML）**：
    - 彻底修复 YAML 1.1 锚点合并语法（`<<: *anchor` 与 `<<: [*a, *b]`）在安全序列化时被错误输出为字面键 `"<<"` 导致 Concord 报 `proxy 0: missing type` 的问题；按 YAML 1.1 优先级完整递归展开合并键，同时保留 BOM 清理与 `short-id` 安全引号化。
    - 针对 Concord 严格工作目录路径限制（拒绝越界路径、`..` 逃逸与跨目录符号链接）：运行副本中安全剥离越界 `external-ui*` / `external-controller-cors`，将越界 `rule-providers.*.path` 与 `proxy-providers.*.path` 重映射到 Concord 隔离缓存目录，并将 `FINAL,<target>` 规范化为 `MATCH,<target>`；不删减任何节点、策略组或分流规则，不修改磁盘上用户的原始配置文件。
    - 修复桌面端运行副本中非管理员权限下低位 `dns.listen`（如 `:53`）与 `ntp.write-to-system: true` 触发的启动失败；并自动按实际可执行文件目录补齐真实地理库文件副本（含 `Country.mmdb`），避免因符号链接或离线拉取导致启动失败。
    - 导入、编辑与配置覆写校验链路新增 Concord 独立校验路径（含桌面端原生 `concord -t -c` 预检），不再因普通 Mihomo 拒绝 Concord/Smart 专属配置而阻塞保存与启动。
    - 启动监控识别 Concord 运行时 `config apply failed` / `running the built-in default` 立即判定失败并展示真实报错，不再空等超时或以失败配置假装就绪。
  - **Windows 五内核切换、端口释放与进程生命周期彻底修复**：
    - 修复冷启动未初始化 `CoreManager`、外部内核（`Concord` / `Mihomo Smart` / `sing-box` / `Xray-core`）运行期间被桌面状态同步误清空运行状态并关闭 Windows 系统代理的问题，以及 `proxyStateProvider` 端口未追踪外部内核实际监听端口的问题。
    - 清晰区分「空闲切核（未开代理时仅做目标二进制实测与原生预检，不强行启动代理，无配置时也允许切换）」与「运行中热切换（先预检、干净释放旧内核与端口、等待 Windows 异步端口回收、启动目标内核并实测就绪、失败自动回滚）」。
    - 修复 `Mihomo Smart` 无本地 `Model.bin` 时 `uselightgbm: true` 导致原生 `-t` 预检阻塞超时 15 秒的问题（运行副本自动安全降级 `uselightgbm: false` 且禁用 `lgbm-auto-update`，存在 `Model.bin` 时自动保留）。
    - 修复 Windows 端 `sing-box` / `Xray-core` 统一配置转换对含 `GEOIP` / `Smart` 告警的常见 Clash 订阅一刀切拒绝切换的问题（保留全部防泄漏与环路安全门禁），与 Android 端保持一致。
    - 修复外部子进程退出时 `stdin` 占用与 Windows 进程树清理（补充 `taskkill /F /T /PID` 兜底）及跨内核热切换端口释放等待。
  - **全平台同步对齐与回归验证**：
    - **Android**：`PackagedCore.prepare(CoreKind.concord)` 同步接入 YAML 1.1 合并键展开、`FINAL` 规范化、越界 provider 路径隔离与 `ntp.write-to-system: false`。
    - **OpenWrt / ImmortalWrt**：`init.d/vynbox` 修复 Concord 工作目录使用跨目录符号链接被拒绝的问题，改为真实复制地理库并补齐 `Country.mmdb`，同时生成安全运行副本 `runtime.yaml` 不改写用户原配置。
    - **实测验证**：在真实 Windows 环境下以打包内置二进制完成 `Concord`、`Mihomo Smart`、`sing-box`、`Xray-core`、`Mihomo` 五内核可执行自检、复杂 Clash YAML 真实代理转发、同端口五内核连续热切换及故障自动回滚实测，157 项回归测试与 `flutter analyze` 全部通过。

## VynBox 2.2.3

- **全平台网络检测中心官网入口统一调整**：
  - 将 Android、Windows、macOS、Linux、iOS/iPadOS 与 OpenWrt 网络检测中心中的「VynBox 官网」按钮统一修改为 **「VynIP 官网」**，使用统一地球图标，点击直接打开 `https://ip.040130.xyz/`。
  - VynBox 官方网站入口（`https://lcy040109.github.io/VynBox/`）保持在「关于」页面中，不再置于网络检测中心；不影响其他功能及界面布局。

## VynBox 2.2.2

- **全平台网络检测中心真实公网 IP 回显与路径隔离专项修复（五内核 + 全平台 + VynIP 服务端联动）**：
  - **彻底根治将 Cloudflare 边缘反代地址误识别为用户公网 IP**：
    - 定位根因：当检测服务位于 Cloudflare 代理 → Nginx 之后且未信任 `CF-Connecting-IP` 时，`/api/me` 会误返回 Cloudflare 边缘节点 IP（如 `172.64.x.x` / `172.70.x.x` / `104.22.x.x`）。
    - 客户端与 OpenWrt 全面重构为**多独立 IP 回显源并发交叉验证**（`/cdn-cgi/trace` + `api4.ipbot.net/api/me` + `api.ip.sb/geoip` + `ipwho.is`，无硬编码、无 Cloudflare IP 过滤黑名单），取得多数源一致的真实请求来源公网 IP 后，再严格按该真实 IP 查询 `https://ip.040130.xyz/api/ip/profile/{ip}` 获取纯净度、风险评分、ASN、运营商与网络类型。
    - 同步修复 **VynIP 服务端**（[Lcy040109/VynIP `91ddefa`](https://github.com/Lcy040109/VynIP/commit/91ddefa)）：支持校验可信代理上游是否为 Cloudflare 官方代理段后自动安全信任 `CF-Connecting-IP`，并兼容 `X-Real-IP` 且防止伪造。
  - **全平台真「本地直连」隔离（绕过代理 / VPN / TUN，无需关闭代理）**：
    - **Android（全部五内核）**：新增原生 `VpnPlugin.directHttpGet` 通道，优先通过 `ConnectivityManager` 绑定底层非 VPN 物理网络（`network.openConnection(url, Proxy.NO_PROXY)`），次选显式 `VpnService.protect(socket)`；VPN 运行期间若物理旁路不可用则明确失败，绝不静默走 VPN 隧道。
    - **桌面端（Windows / macOS / Linux）**：系统代理模式默认 `DIRECT` 绕过；开启 TUN 模式时，Mihomo / Smart 通过独立 `DIRECT` 物理网卡通道绕过 TUN，macOS / Linux 独立内核通过物理网卡 `--interface` 绕过 TUN；Windows 独立内核开启 TUN 或 iOS VPN 运行期间无法旁路时明确提示失败，绝不误报代理出口为本地直连。
    - **OpenWrt / ImmortalWrt**：`luci.vynbox.diag_exit_ip` 自动定位物理 WAN 接口并通过 `curl --noproxy "*" --interface <wan_dev>` 绕过路由器透明代理，同步多源交叉验证真实公网 IP。
  - **切换检测模式即时清缓存 & 诚实对比结论**：
    - 切换「本地直连 / 当前代理 / 指定节点 / 指定策略组 / 链式代理」或变更目标节点/策略组时，立即取消旧任务、清除旧结果与缓存并按新路径重新发起真实探测。
    - 修复「国内外出口对比」在仅有本地直连结果时误显示「出口相同或仅单路可用」的问题，明确显示 **「代理未启用」**。

## VynBox 2.2.1

- **首页实际公网出口 IP 与纯净度检测逻辑专项优化（全平台 · 五内核统一）**：
  - **严格以真实网络请求与实测公网出口为准**：
    - 软件启动但代理未启动时，自动探测当前设备本地网络的真实公网出口 IP，展示归属地、运营商、ASN、网络类型、风险评分与纯净度。
    - 用户仅选择代理节点但尚未启动代理时，首页（地标全景 / 经典卡片 / 沉浸聚光 / 极简列表全部四套风格）严格保持展示本地公网实际出口，绝不提前展示选中节点名称、IP 或地标天际线。
    - 仅在代理内核真实启动、本地代理监听建立且实际代理出口探测通过后，才将首页出口与城市地标切换为已验证的代理实际出口；切换节点、策略组或内核时等待切换完成并丢弃过期并发结果后再重新核验。
    - 停止代理、代理启动失败、网络异常或内核切换失败/回滚时，立即清空过期代理出口信息并重新核验真实网络状态（回退本地实际公网出口或诚实标注网络不可达）。
  - **链式代理最终落地与 1:1 严格绑定**：
    - 链式代理下校验最终落地公网出口 IP，若实测出口与前置中转服务器地址一致则主动给出黄色告警提示，绝不误将前置中转当作最终落地。
    - 纯净度、风险评分、网络类型与归属地严格与实测公网 IP 一一对应（`profile.ip == me.ip`），缺失字段诚实显示「未知」，绝不编造。
  - **完全隔离 & 服务源切换就绪**：
    - 节点列表手动单节点/批量 IP 质量检测与首页实际出口完全解耦，检测未连接节点绝不改写首页出口状态。
    - 默认使用 `https://ip.040130.xyz/`，新增检测服务源预设切换（默认 `ip.040130.xyz` / 后续自有 `VynIP` 自定义地址）。
  - **OpenWrt / ImmortalWrt 同步对齐**：`luci.vynbox.diag_exit_ip` 增加 1:1 IP 匹配校验与权威 `actual_mode` 状态判定，LuCI 概览页在加载、启停与切核后自动核验路由器当前实际公网出口并展示纯净度与风险分。

## VynBox 2.2.0

- **重大大版本升级：全平台网络检测中心与 IP 质量检测体系（深度集成 `https://ip.040130.xyz/` / `one-ip` 公开 API）**：
  - **入口一 · 首页实时出口 IP 卡片与地标全景联动**：
    - 首页全新 `VynBoxExitIpCard` 实时展示公网 IP、国家/地区/城市与旗帜、ISP 运营商、ASN、网络类型（家庭宽带 / 商业 / 移动 / 数据中心 / CDN / 未知）、原生/广播属性、IPv4/IPv6 双栈状态、当前内核、当前节点、最终落地 IP、风险评分与延迟；支持一键隐藏 IP、复制出口摘要、手动刷新及直达网络检测中心。
    - 与地标全景主页深度联动：优先依据实测公网出口地区匹配城市天际线，不再仅靠节点名称猜测。
  - **入口二 · 节点列表单节点与批量 IP 质量检测**：
    - 每个节点操作菜单新增 **「IP 质量检测」**，代理页顶栏新增 **「批量 IP 质量检测与对比」**（并发上限 3、结果缓存与对比）。
    - 实测归属地、ASN/ISP、原生/广播 IP（仅在具备可靠注册国依据时判定，否则诚实显示未知）、网络类型与静态 ISP 属性、风险/纯净评分、Proxy/VPN/Tor 属性、AI 与流媒体可访问性、延迟/丢包及实际最终出口 IP。
    - Mihomo / Mihomo Smart 通过独立临时代理（`toolProxy`）隔离探测，零干扰当前代理连接；Concord / sing-box / Xray-core 对未选中节点诚实标注隔离探测边界，绝不静默误测其他节点。
  - **入口三 · 完整「网络检测中心」（首页 / 工具箱 / 设置直达）**：
    - 集成 18 项真实网络诊断工具：网络出口概览、任意 IP 查询、IP 质量评估、国内外直连/代理出口对比、DNS 泄漏检测、WebRTC 浏览器检测入口、IPv6 双栈检测、快捷下载测速与专业测速跳转、全球 Ping（`one-ip` / Globalping）、WHOIS & ASN/BGP 上游拓扑查询、AI 服务可访问性、流媒体解锁、网站连通性与出口路由实测、TLS/浏览器指纹与环境一致性、第三方服务运行状态，以及本机端口/配置安全环路自检。
    - 支持一键综合检测、单项检测、随时取消任务、自定义检测服务地址、默认上游异常时的公开 API 容灾兜底（透明标注来源）、首次检测隐私告知、默认关闭后台轮询、敏感 IP 打码与历史脱敏导出/清空。
  - **链式代理可视化与落地中转验证**：
    - 新增 `ChainProxyPathCard` 可视化 `本地网络 → 前置中转节点 → [中间节点] → 最终落地节点 → 目标网站`，清晰标注中间配置路径与经真实网络请求验证的最终落地 IP，重点适配 SOCKS5 / HTTP / HTTPS 静态 ISP 节点与 `dialer-proxy` 中转链。
  - **OpenWrt / ImmortalWrt 轻量化出口检测卡**：
    - `luci.vynbox` 新增 `diag_exit_ip` RPC，概览页内置直连与代理双出口质量检测卡（不后台轮询、支持隐藏 IP、故障绝不影响路由器正常代理）。
  - **许可合规与完整保留**：洁净室独立 HTTP 客户端集成 `ip.040130.xyz` API（零复制 AGPL-3.0 源码，详见 `THIRD_PARTY_NOTICES.md` 与 `docs/NETWORK_DIAGNOSTICS_MATRIX.md`）；完整保留五大代理内核（默认 Concord）、全平台应用内更新推送弹窗、Tailscale / Headscale 组网、本机回环 AI / MCP 服务端与 v2.0 四大主页风格。

## VynBox 2.1.2

- **全平台应用内新版本推送弹窗与自主选择更新机制（Android / Windows / macOS / iOS & iPadOS / Linux / OpenWrt）**：
  - **全平台启动自动推送，由用户明确选择「更新」或「不更新」**：
    - 移除 iOS / iPadOS 的更新检查屏蔽，Android、Windows、macOS、iOS / iPadOS 与 Linux 在启动后约 3–5 秒自动检测新版本（若未连代理前检测失败，在代理连接成功后自动补测）。
    - 检测到新版本后自动弹出 **「发现新版本」选择弹窗**（展示当前版本 → 新版本、发布日期、版本摘要与完整更新说明入口），提供 **「立即更新 / 立即安装 / 前往下载」**、**「暂不更新」** 与 **「跳过此版本」** 三个明确选项；默认关闭后台静默自动下载（`autoDownloadUpdate = false`），用户未同意前绝不偷偷下载。
    - 选择「跳过此版本」仅跳过当前版本，当后续发布更高版本时自动重新推送提醒。
  - **双源高可用版本检测（连代理前 / 后均可及时收到推送）**：
    - 优先读取官方 GitHub Pages CDN 清单 `https://lcy040109.github.io/VynBox/updates/latest.json`（含版本号、发布标题与更新摘要），并自动回退校验 GitHub Releases `latest` 重定向，确保新版本发布后第一时间触达所有端。
  - **补齐 macOS ARM64 / Intel 应用内直连下载与 SHA-256 校验安装**：
    - `AppUpdater.releaseFile` 新增 `macos-arm64.dmg` 与 `macos-x64.dmg` 映射，macOS 构建工作流同步注入 `APP_ASSET_SUFFIX`，与 Android APK、Windows 安装版一致支持应用内 SHA-256 校验后更新。
  - **OpenWrt / ImmortalWrt 控制台自动更新提示横幅与检测修复**：
    - 修复 `luci.vynbox` 远端版本解析未识别 `latest.json` 及 `VynBox-OpenWrt-*-vX.Y.Z-*` 资产名的问题；概览页顶部新增可自主选择 **「立即更新」**、**「下载安装包」**、**「暂不更新」**、**「跳过此版本」** 的新版本提示横幅。
  - 完整保留五大代理内核（默认 Concord）、Tailscale / Headscale 组网控制台、本机回环 AI / MCP 服务端与 v2.0 四大主页风格。

## VynBox 2.1.1

- **全平台五内核架构与兼容性专项修复，并全面统一默认内置内核为 Concord**：
  - **全面统一所有界面与默认逻辑为 Concord 默认内置内核**：将 `ConcordAdapter` 设为 `activeBuiltIn`（默认内置内核）并置顶于五内核列表首位，彻底消除「Mihomo · 默认内置内核」及「恢复默认内置 Mihomo」旧标识；初始状态与一键恢复默认均指向内置 Concord，老版本升级用户自动平滑切换至 Concord（后续手动切换至其他内核仍完整持久化）。
  - **公共层彻底根治 Windows / Android / macOS 全平台 `proxy group[0]: unsupported type: smart` 问题**：
    - 移除原仅限桌面端的条件限制，在公共业务层统一打通 `Profile._import`（URL / 文件 / 剪贴板 / 订阅更新）、`EditProfileView`、`validatePatchedConfig`、`validateScript`、`_setupCoreConfig`、`_updateClashConfig` 与 `updateGroups`，100% 保留原始 `type: smart` 策略组、节点与规则（绝不转换、降级或删改用户原 YAML）。
    - **Android 专项桥接修复**：当 Android 端运行 `Concord`（`libconcord.so`）或 `Mihomo Smart`（`libsmart.so`）加载含 `type: smart` 订阅时，为 `libmeta.so` TUN 中继层加载独立的无害中继壳配置（绝不修改用户原始配置），使 `PackagedBackend` 完整加载原始 Smart YAML 且代理页真实展示 `GroupType.Smart` 策略组与节点。
    - **桌面端 Concord 实时策略组联动**：桌面端运行 Concord 时直接通过认证 Clash REST `/proxies` 读取策略组并路由节点切换。
  - **全平台 Concord 启动与离线地理库加固（Windows / macOS / Android / OpenWrt）**：
    - Windows / macOS `ConcordAdapter.prepareRuntimeYaml` 与 Android `PackagedBackend.kt` 均显式关闭 `geo-auto-update` 与 `geodata-mode`（配合预置离线 `geoip.metadb` / `GeoSite.dat` / `ASN.mmdb`），杜绝含 `geodata-mode: true` 的订阅在启动期联网拉取 `GeoIP.dat` 阻塞超时。
    - OpenWrt `start_concord_service` 启动前自动将 `/etc/vynbox/` 离线地理库软链至 `$CONCORD_RUNTIME_DIR`，同步避免路由器端 Concord 启动阻塞。
  - 完整保留 `v2.1.0` 全部特性（五内核 Tailscale / Headscale 组网控制台、本机回环 AI / MCP 控制台、v2.0 四大融合主页风格与全部五内核）。

## VynBox 2.1.0

- **新增内置 Tailscale / Headscale 组网控制台与本机回环 AI / MCP 服务端（完整保留五大代理内核与 v2.0 四大主页风格）**：
  - **五内核 Tailscale / Headscale 组网控制台（设置 → Tailscale 组网）**：
    - 支持官方 Tailscale 与自建 Headscale 控制服务器（`control_url` 强校验 `http://` / `https://`）、`Auth Key`（默认脱敏显示且不写入日志/MCP 输出）、`Hostname`、`Exit Node`、`accept-routes`、`MagicDNS (*.ts.net)`、`Ephemeral` 与自动连接配置，一键同步托管节点至 VynBox 节点库。
    - 严格按五大内核真实能力动态适配：**Concord（默认）**在生成运行配置时自动将 `type: tailscale` 提升为顶层 `mesh.tailscale`；**Mihomo / Mihomo Smart** 使用原生 `type: tailscale` 节点并直连 `clashCore.getOverlayStatus` 读取实时组网 IP、路由、在线对等节点及交互式登录链接；**sing-box** 提供原生 `endpoints` + MagicDNS JSON 配置生成；**Xray-core** 明确提示暂不支持原生 Tailscale 并提供一键切换内核入口，绝不静默降级直连。桌面端同时支持在已安装官方 CLI 时探测本机 `tailscale status --json` 实时对等节点状态。
  - **内置本机 AI / MCP 控制台（设置 → AI / MCP 控制台）**：
    - 基于标准 Streamable HTTP JSON-RPC 2.0（`protocolVersion: 2025-03-26`，`POST /mcp` + `GET /health`），强制仅监听回环地址 `127.0.0.1`（默认端口 `19190`，可自定义），绝不暴露局域网。
    - 强制 `Authorization: Bearer <token>` 常时间校验（32 字节加密随机令牌，支持隐藏/复制/一键轮换），默认开启 **只读安全模式（Read-Only Safe Mode）**：只读查询（运行状态、五核列表、策略组、实测延迟、连接与内存统计、日志、Tailscale 脱敏状态）始终可用；写入类工具（切换内核、切换节点、修改出站模式）在只读模式下拦截并支持 `dryRun: true` 预演，需用户手动解锁读写后方可执行。
    - 内置 10 项 MCP 工具目录、实时调用审计日志（不含任何敏感令牌/密钥），并支持一键生成 **Cursor / HTTP**、**Claude Desktop** 与 **Codex CLI** 接入配置。
  - **Windows 端五内核兼容性专项修复**：
    - **修复含 `type: smart` 策略组 YAML 导入/编辑/更新失败（`proxy group[0]: unsupported type: smart`）**：新增 `SmartProfileValidator`，当普通 Mihomo 校验仅因 `unsupported type: smart` 拒绝时改由 Mihomo Smart / Concord 结构校验与真实内核预检接管，**100% 保留原始 `type: smart` 策略组、节点与规则**（绝不降级转换为 `select`/`url-test`，绝不删除规则），并给出明确内核兼容提示；同时修复选择 Smart 配置时普通 Mihomo `setupConfig` 误回退配置的问题。
    - **修复 Windows 切换 Concord 内核超时失败（`Concord did not open port 7890 within 8s`）**：定位根因为 Concord 独立工作目录缺少离线 `GeoSite.dat` / `geoip.metadb` / `ASN.mmdb` 导致启动前阻塞下载超时；现已为 Concord 与 Mihomo Smart 统一预置离线地理库、接入 Concord 独立 Clash REST `/version` 就绪探测（与代理端口双检），并在异常退出或超时时保留退出码与真实脱敏日志，完整保留失败自动回滚。
    - **完善 Windows 五内核管理中心与全核启动**：修复界面硬编码「已支持内核（四内核）」为动态内核数（5 个内核）；桌面端首页连接与内核切换全面打通全部五内核（Concord / Mihomo / Mihomo Smart / sing-box / Xray-core）端口与 Windows 系统代理同步，支持重启后持久保留所选内核、查看外部进程 PID/监听端口与真实运行日志。
  - **诚实边界与验证**：本地 `flutter analyze` 0 告警、真实回环 HTTP MCP 安全测试 + 五内核 Tailscale 适配测试 + 界面渲染测试 + 本机真实 Windows 五核实测（`VynBoxCore.exe` / `mihomo-smart.exe` / `concord.exe` / `sing-box.exe` / `xray.exe` 全部通过预检、REST `/version` 就绪与回环代理转发）均已通过；各端真机外网代理及真实 Tailnet 组网实测仍待实机确认。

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
