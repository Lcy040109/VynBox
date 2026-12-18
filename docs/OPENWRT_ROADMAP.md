# VynBox for OpenWrt 开发路线图（Bettbox UI 跨平台复刻版）

> **路线修正声明（2026-12-18）**：取消原保留 ClashOO 原有 UI 界面的约束，正式确立 **ClashOO 底层架构 + Bettbox 风格跨技术栈 Web UI + VynBox（灵枢）品牌** 的 OpenWrt 技术路线，与 Android / Windows 主线同步并行开发。

---

## 1. 上游基线与许可证核验（已完成）

| 组件 | 官方仓库 | 核验版本 / 提交 | 许可证 | 角色定位 |
| :--- | :--- | :--- | :--- | :--- |
| **ClashOO（OpenWrt 底层底座）** | `kenzok8/openwrt-clashoo` | `v2026.12.14` / `f88bdea` | **GPL-3.0** | 底层服务、UCI、`rpcd` ucode、nftables `fw4` 透明代理、DNS 防漏、双核调度、`.ipk`/`.apk` 打包参考 |
| **Bettbox（UI 设计底座）** | `appshubcc/Bettbox` | `v1.20.4` (`5ddc7f0f`) | **GPL-3.0** | 唯一 UI 设计规范与组件体系来源（跨技术栈复刻至 HTML5/CSS3/原生 JS） |
| **VynBox 主仓** | `Lcy040109/VynBox` | `v1.0.3+` (`vynbox/develop`) | **GPL-3.0** | 统一品牌、Logo、统一多内核能力矩阵与配置标准 |

- **许可证兼容性**：三者均为 **GPL-3.0**（sing-box 为 GPL-3.0-or-later，Xray-core 为 MPL-2.0 进程级边界隔离），合法合规，保留全部上游版权与致谢。

---

## 2. 四层分离架构与双管理入口

```text
Layer 1: Bettbox 风格轻量化 Web UI（HTML5 + CSS3 + 原生 ES，零 Node.js / 零 Flutter / 零外部 CDN）
    ├── 入口一：LuCI 原生菜单（服务 → VynBox（灵枢）），基础启停、恢复与进入完整仪表盘
    └── 入口二：VynBox 独立全屏 Web 管理面板（复用身份认证、默认仅监听回环或授权 LAN）
Layer 2: VynBox 统一安全接口层（LuCI JS API / ubus / rpcd ACL 隔离 / CSRF & 路径校验 / 零任意 Shell 执行）
Layer 3: ClashOO 衍生后端（procd / UCI / nftables fw4 接管 / DNS Fake-IP & Redir-Host / 订阅与模板 / 备份回滚）
Layer 4: 多代理内核（Mihomo 默认 / Mihomo Smart / sing-box / Xray-core / Concord 阶段六实验只读）
```

---

## 3. ClashOO 原有功能与 `rpcd` 接口清查（保留清单）

已从 `kenzok8/openwrt-clashoo` (`luci-app-clashoo/root/usr/share/rpcd/ucode/luci.clashoo` 与 `clashoo/files/usr/share/clashoo/`) 完整盘点出 90+ 项真实 `ubus`/`rpcd` 后端方法，后续逐项接入 VynBox 新界面，绝不因更换 UI 丢失原有成熟功能：

| 功能域 | ClashOO 真实后端脚本 / RPC 方法 | 接入策略 |
| :--- | :--- | :--- |
| **服务与状态** | `version`, `status`, `start`, `stop`, `restart`, `reload`, `commit_config`, `overview`, `overview_stats`, `capabilities` | 接入 VynBox 首页仪表盘卡片（启动开关、运行时长、系统资源） |
| **多内核与组件更新** | `set_core`, `get_cpu_arch`, `download_core`, `component_status`, `component_update`, `component_check_updates`, `smart_flush_cache` (`lgbm_update.sh`) | 接入 VynBox 内核管理中心（扩展 Xray-core 与 Concord 实验区） |
| **节点与策略组** | `proxies_list`, `detect_primary_group`, `proxy_select`, `proxy_delay`, `set_mode`, `set_proxy_mode` | 接入 Bettbox 风格代理页面（分组卡片、测速、切换、链式标识） |
| **配置、订阅与模板** | `list_configs`, `set_config`, `list_profiles`, `list_subscriptions`, `update_sub`, `subscription_update_all`, `upload_config*`, `apply_template_*`, `apply_rewrite`, `list_singbox_profiles`, `save_singbox_profile*`, `migrate_singbox_profile` | 接入 Bettbox 风格配置页面（统一配置 + 原生 JSON + 多格式导入） |
| **网络接管与 DNS** | `fw4.sh`, `iprules.sh`, `dns_auto_setup`, `update_geoip`, `update_china_ip`, `access_check`, `access_check_refresh` | 接入「更多 → 网络接管 / DNS / 防火墙 / 网络诊断」 |
| **日志与备份回滚** | `read_log`, `read_core_log`, `clear_log`, `backup_export*`, `backup_import*`, `backup_reset` | 接入「更多 → 日志管理 / 备份恢复」 |
| **OpenWrt 新增专属** | 局域网设备分流（DHCP/ARP + nftables MAC/IP 规则）、可视化链式代理、静态 ISP 落地标识 | 在受控 `rpcd` + ACL 下新增，强制保留 LAN 后台直连防锁死 |

---

## 4. 低资源路由器优化基线（以 Cudy TR3000 ARM64 / 512MB RAM 为目标）

- 全部静态 UI 资源（HTML + CSS + JS + SVG 图标）零外部框架、零 CDN，压缩后控制在 **< 100 KB**；
- 页面隐藏（`document.visibilityState === 'hidden'`）自动暂停或降低状态轮询频率；
- 日志与连接列表采用客户端分页/截断渲染，不一次性拉取超大日志或配置全文；
- 静态资源启用 `Cache-Control` 与 `ETag`，避免频繁写路由器闪存；支持低资源模式关闭非必要动画与模糊。

---

## 5. 十二步并行开发与验收计划

1. [x] 核实 Bettbox、VynBox 与 ClashOO 源码及 GPL-3.0 许可证
2. [x] 完成现有 VynBox OpenWrt 轻量 Go 守护进程（ARM64/AMD64）基线构建与测试，并建立 ClashOO 后端接口清单
3. [x] 从 Bettbox/VynBox 真实 Flutter 源码提取 UI 设计规范与令牌（`docs/DESIGN_SYSTEM.md` + `openwrt/web/tokens.css`）
4. [x] 建立 VynBox Web UI 组件库与高保真首页/导航/配置/内核管理/能力矩阵/日志界面（接入现有真实 Go 守护进程接口，无模拟数据）
5. [ ] 经接口契约确认后，构建 `luci-app-vynbox`（LuCI 原生入口 + `ubus`/`rpcd` `luci.vynbox` ACL + ClashOO `fw4`/DNS/订阅后端集成）
6. [ ] 接入真实代理节点/测速/策略组、多订阅聚合与四内核管理接口
7. [ ] 实现 OpenWrt 专属「设备分流」「可视化链式代理」「防火墙/DNS/资源监控」页面
8. [ ] 完成手机/桌面浏览器响应式与 Bettbox 实机截图对照验收
9. [ ] 开展低资源压测、CSRF/XSS/路径穿越/命令注入安全审计
10. [ ] 生成真实 OpenWrt 24.10 `.ipk` 与 25.12 `.apk`（重点覆盖 `aarch64_cortex-a53` / `aarch64_generic` / `x86_64`）
11. [ ] 虚拟机与实体路由器（如 Cudy TR3000）实网验收
12. [ ] 经用户授权后正式发布与文档交付
