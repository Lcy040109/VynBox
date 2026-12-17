# VynBox（灵枢）

> **One Box. Multiple Cores.** / **多核驱动，自由连接。**

VynBox 是一款基于 [Bettbox](https://github.com/appshubcc/Bettbox)（`v1.20.4`）开源底座进行深度二次开发的跨平台网络代理客户端。在完整继承 Bettbox 原版 UI 体验、托管模式与稳定功能的基础上，面向统一多内核架构演进。

## 当前进度（V1.0.0）

- **Android（ARM64）**：独立品牌（包名 `com.vynbox.client`）、全套透明 V 形品牌图标、普通 Mihomo 内核、`code_forge` 编辑器与规则资源集成。
- **Windows（AMD64）**：独立品牌、独立数据目录与卸载隔离（`com.vynbox`）、`VynBoxCore.exe` + `VynBoxHelperService.exe`，通过 GitHub Actions 自动构建安装版与便携版。
- **OpenWrt 轻量路由组件**：独立静态 Go 守护进程与内嵌 Web 管理界面（`openwrt/`），支持 `linux/arm64` 与 `linux/amd64`。
- **多内核演进路线**：默认普通 Mihomo 已集成；Mihomo Smart、sing-box、Xray-core、Concord（实验性）及链式代理/ISP 资源中心将按分阶段计划逐步接入并逐项实测。

## 开源许可与致谢

本项目采用 **GNU General Public License v3.0 (GPL-3.0)** 开源，完整保留原作者版权、贡献者信息及第三方组件许可证：

- 底座项目：[Bettbox](https://github.com/appshubcc/Bettbox)（GPL-3.0）
- 历史分支来源：[FlClash](https://github.com/chen08209/FlClash)（GPL-3.0）
- 默认代理内核：[Mihomo (Clash.Meta)](https://github.com/MetaCubeX/mihomo)（GPL-3.0）
