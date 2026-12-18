<div align="center">

<img src="assets/images/icon.png" alt="VynBox Logo" width="128" height="128" />

# VynBox

### **One Box. Multiple Cores.** · 一软多核，自由连接

**现代化跨平台统一多内核网络代理平台**  
一套极简一致的原生界面，统一驾驭 **Mihomo · Mihomo Smart · sing-box · Xray-core** 四大开源代理内核。

[![Release](https://img.shields.io/github/v/release/Lcy040109/VynBox?include_prereleases&style=flat-square&color=111111&label=Release)](https://github.com/Lcy040109/VynBox/releases)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-222222?style=flat-square)](./LICENSE)
[![Platforms](https://img.shields.io/badge/Platforms-Android%20%7C%20Windows%20%7C%20OpenWrt-333333?style=flat-square)](https://github.com/Lcy040109/VynBox/releases)
[![Cores](https://img.shields.io/badge/Cores-Mihomo%20%7C%20Smart%20%7C%20sing--box%20%7C%20Xray-000000?style=flat-square)](#核心架构与内核矩阵)

[立即下载 Releases](https://github.com/Lcy040109/VynBox/releases) · [完整能力矩阵](./docs/CORE_COMPATIBILITY_MATRIX.md) · [全格式通用订阅](#全格式通用订阅导入) · [OpenWrt 路由组件](#openwrt-轻量路由组件) · [安全边界与合规](#安全设计与诚实边界)

</div>

---

## 为什么选择 VynBox？

传统代理客户端往往与单一内核深度绑定：换协议要换软件、换路由引擎要重写配置、换设备要重新适应界面。**VynBox** 基于成熟的开源底座 [Bettbox v1.20.4](https://github.com/appshubcc/Bettbox) 深度重构与演进，在保留流畅原生体验的同时，构建面向未来的统一多内核平台：

- **一软四核，自由切换**：默认内置稳定版 **Mihomo** 开箱即用；一键切换 **Mihomo Smart**、**sing-box**、**Xray-core**，Android 端单 VPN 统一接管无端口/TUN 争抢，桌面端支持独立内核校验、版本锁定、历史回滚与异常自动恢复。
- **全格式通用订阅，来者不拒**：自动识别 **Clash / Mihomo YAML**、**Base64 / V2Ray 分享链接订阅**（`vless://` `vmess://` `trojan://` `ss://` `hysteria2://` `hy2://` `tuic://` `socks5://`）、**sing-box JSON** 与 **Xray JSON**，支持 URL 订阅、本地文件、剪贴板与扫码直导；同时保留「统一配置自动转换」与「内核原生 JSON」双模式。
- **工程级安全门禁，拒绝静默泄漏**：内核二进制 SHA-256 完整性校验、切换失败自动回滚、切换期门控暂停转发与 DNS 中继、策略组隐藏 `REJECT` 防直连泄漏拦截、无 `no-resolve` IP 拒绝规则保护、禁止 TLS 明文降级与服务端证书固定校验误译、强制本机回环监听。
- **真正跨端延伸至路由器**：除 **Android ARM64**（专属 RSA-4096 正式发布签名）与 **Windows AMD64**（安装版 + 免安装便携版）外，独立构建零外部依赖的 **OpenWrt 轻量路由守护进程**（`linux/arm64` & `linux/amd64`）与内嵌 Web 管理面板。
- **纯净开源，零商业遥测**：移除全部上游第三方崩溃遥测与外部签名凭据，应用数据目录、包名（`com.vynbox.client`）与更新通道完全独立隔离。

---

## 核心架构与内核矩阵

| 内核 | 上游仓库 | 当前集成版本 | 开源许可证 | Android ARM64 | Windows AMD64 | 定位与特点 |
| :--- | :--- | :---: | :---: | :---: | :---: | :--- |
| **Mihomo（默认内置）** | `MetaCubeX/mihomo` | `v1.19.35` | GPL-3.0 | 内置原生 FFI/JNI + TUN | 内置独立进程 + IPC | 默认主力稳定内核，开箱即用 |
| **Mihomo Smart** | `vernesong/mihomo` | `alpha-smart-1348c4d` | GPL-3.0 | 随 APK 原生集成 | 独立按需导入/管理 | Mihomo 衍生变体，原生支持 Smart 策略组与完整 Clash 规则 |
| **sing-box** | `SagerNet/sing-box` | `v1.14.9` | GPL-3.0-or-later | 随 APK 集成（限 4 KB 页设备） | 独立按需导入/管理 | 现代化多协议与高级路由内核，支持 Hysteria2 / TUIC / REALITY |
| **Xray-core** | `XTLS/Xray-core` | `v26.11.9` | MPL-2.0 | 随 APK 原生集成 | 独立按需导入/管理 | 专业协议引擎，支持 VLESS / REALITY / XHTTP / gRPC / WS / Trojan |
| **Concord** | `concord-net/concord` | `v0.1.0+3` | GPL-3.0-or-later | 阶段六实验规划 | 阶段六实验规划 | Rust 架构实验内核，当前在管理页以只读方式诚实标注，不干扰主程序 |

> **完整分层对比**：查看协议、安全层、传输层、策略组、防泄漏门禁与跨平台实测边界的逐项明细，请阅读 [**多内核能力与兼容矩阵（CORE_COMPATIBILITY_MATRIX.md）**](./docs/CORE_COMPATIBILITY_MATRIX.md)（App 内「更多 → 内核管理中心 → 多内核能力矩阵」亦可随时离线查阅）。
>
> **Android 单 VPN 安全架构**：同一时间仅由内置网络层唯一持有系统 `VpnService` 与 TUN 文件描述符；切至 Smart / sing-box / Xray 时，后端仅运行经 PackageManager 安装且通过 SHA-256 校验的原生库，通过随机本机回环认证端口安全协同，**不要求 Root、不关闭 SELinux、不执行应用可写目录动态代码**。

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

前往 [**GitHub Releases**](https://github.com/Lcy040109/VynBox/releases) 下载对应平台安装包并核对 `SHA256SUMS.txt`：

| 平台 | 文件名 | 说明 |
| :--- | :--- | :--- |
| **Android (ARM64)** | `VynBox-*-android-arm64.apk` | 已内置四内核与 VynBox RSA-4096 正式发布签名（v2）；建议在 4 KB 内存页 ARM64 设备体验四核切换 |
| **Windows (AMD64 安装版)** | `VynBox-*-windows-amd64-setup.exe` | 标准安装向导，数据目录独立隔离 |
| **Windows (AMD64 便携版)** | `VynBox-*-windows-amd64-portable.zip` | 解压即用，免安装 |
| **Windows 可选三内核包** | `VynBox-*-windows-amd64-optional-cores.zip` | 含 Mihomo Smart / sing-box / Xray 官方校验版，解压后在「更多 → 内核管理」按需导入 |
| **OpenWrt (ARM64 / AMD64)** | `VynBox-*-openwrt-{arm64,amd64}.tar.gz` | 静态编译 Go 轻量路由守护进程 + 内嵌 Web 管理面板 + `procd` 服务脚本 |

---

## OpenWrt 轻量路由组件

源码位于 [`openwrt/`](./openwrt)，采用零外部依赖的静态 Go 二进制（`vynbox-router`）与内嵌 Web 管理界面，专为路由器低内存环境打造（支持 `linux/arm64` 与 `linux/amd64`）：

```sh
# 1. 上传对应架构压缩包至路由器后解压安装
tar -xzf VynBox-*-openwrt-arm64.tar.gz -C /
chmod +x /usr/bin/vynbox-router /etc/init.d/vynbox

# 2. 启用并启动服务（默认监听本机回环，需局域网访问请在 UCI 配置与 Token 认证中开启）
/etc/init.d/vynbox enable
/etc/init.d/vynbox start
```

---

## 安全设计与诚实边界

VynBox 坚持**透明披露能力边界，绝不虚假宣传未验证项**：

- **安全防护机制**：
  - 核心管理内置 **SHA-256 校验**、**版本锁定**、**历史版本回滚**与**冷启动防篡改自动回退**；
  - 统一转换阶段对策略组隐藏 `REJECT` 与兜底/后续 `DIRECT` 泄漏、无 `no-resolve` 的 IP 拒绝规则、TLS 明文降级、服务端证书固定 `fingerprint` 均执行严格阻断；
  - 首次启动强制展示**免责声明**，须完整阅读并逐字输入确认后方可进入应用。
- **当前版本（Phase 4 预发布试用版）已知限制**：
  - 自动化静态分析、单元/安全回归测试与 `mihomo-smart` / `sing-box v1.14.9` / `Xray-core v26.11.9` 真实二进制本地预检/回环零泄漏测试均已通过；**真机实网多内核连续切换、IPv4/IPv6/DNS 外网防漏与复杂网络切换仍在持续实测完善中**，请勿直接用于高敏感生产环境；
  - Android 端外部后端（Smart / sing-box / Xray）当前会安全阻断无法保留域名策略的 UDP 流量（普通 IP 型 UDP 正常转发），可能影响部分 QUIC / 语音 / 游戏连接；`sing-box` 上游 ELF 仅支持 4 KB 内存页设备（16 KB 页设备会自动隐藏该内核以防崩溃）；
  - Windows 安装程序尚未配置商业代码签名证书（首次运行可能出现 SmartScreen 提示）；桌面端独立外部内核当前提供本机回环代理，系统 VPN 接管默认由内置 Mihomo 负责。

---

## 演进路线（Roadmap）

- [x] **阶段一 ~ 二**：Bettbox `v1.20.4` 基线验证、VynBox 独立品牌化、全平台图标与数据隔离
- [x] **阶段三**：双内核架构、Mihomo Smart 集成、核心管理中心（版本锁 / 完整性校验 / 历史回滚）与 OpenWrt 轻量组件
- [x] **阶段四（当前）**：Android & Windows 四内核集成（Mihomo / Smart / sing-box / Xray-core）、全格式通用订阅导入转换、正式发布签名与安全边界加固
- [ ] **阶段五**：可视化链式代理（`dialer-proxy` + 环路检测）、静态 ISP / IP 资源中心、多订阅聚合与故障切换、高级网络诊断
- [ ] **阶段六**：Concord 实验性 Rust 内核兼容性调研与验证
- [ ] **阶段七**：多内核协同、全平台性能优化、安全审计与正式版交付

---

## 开源许可与致谢

本项目遵循 **GNU General Public License v3.0 (GPL-3.0)** 开源发布，完整尊重并保留上游开源项目的许可证与版权声明：

- 客户端底座：[Bettbox](https://github.com/appshubcc/Bettbox)（GPL-3.0）· [FlClash](https://github.com/chen08209/FlClash)（GPL-3.0）
- 代理内核：[Mihomo (Clash.Meta)](https://github.com/MetaCubeX/mihomo)（GPL-3.0）· [Mihomo Smart](https://github.com/vernesong/mihomo)（GPL-3.0）· [sing-box](https://github.com/SagerNet/sing-box)（GPL-3.0-or-later）· [Xray-core](https://github.com/XTLS/Xray-core)（MPL-2.0）
- 技术参考：[sing-box-for-android](https://github.com/SagerNet/sing-box-for-android) · [v2rayNG](https://github.com/2dust/v2rayNG) · [AndroidLibXrayLite](https://github.com/2dust/AndroidLibXrayLite)

---

> **免责声明**：本项目为免费开源软件，仅供学习交流、网络协议研究及合法合规的个人测试使用。请严格遵守所在国家与地区的法律法规，代理服务及节点内容均与本软件无关。
