Apple 版本请先阅读 [Mac 安装和 iPhone、iPad 重签说明](docs/APPLE.md)。临时签名 Mac 应用未经公证，未签名 IPA 需团队权限和有效描述文件。

# VynBox 安装与升级

从 [GitHub Releases](https://github.com/Lcy040109/VynBox/releases) 选择同一版本的安装包和 `SHA256SUMS.txt`。先在可信设备核对所选文件的散列。Windows 用 `Get-FileHash 文件名 -Algorithm SHA256`，Linux 用 `sha256sum 文件名`。不一致请停止安装。

## Android 和 Windows

- Android ARM64 手机只安装 `VynBox-Android-v2.0.0-arm64-v8a.apk`。覆盖升级需保留原应用并使用同签名发行包。请先备份。v2.0.0 全新升级四套主页风格（地标全景/经典卡片/沉浸聚光/极简列表）与真 OLED 纯黑主题，已默认启用随 APK 内置的进程内 Concord（16 KB 对齐 `libconcord.so`，无需 Root 或手动导入），并可在内核管理中心随时切换至 Mihomo / Smart / sing-box（限 4 KB 内存页设备）/ Xray-core。
- Windows x64 安装 `VynBox-Windows-v2.0.0-x64.exe`。安装包与便携版均已直接内置全部五核且**默认启用 Concord**（`cores/concord.exe`，同时内置 `VynBoxCore.exe`、`mihomo-smart.exe`、`sing-box.exe`、`xray.exe`），搭载 v2.0.0 全新四套主页风格与 OLED 纯黑主题，无需另行下载内核。本版未签署 Windows 代码签名。便携用户解压对应 Portable ZIP 至新目录，保留原有数据备份。
- `VynBox-Windows-v2.0.0-x64-Optional-Cores.zip` 仅作为独立备用内核归档提供（已校验 SHA-256），普通安装用户无需手动解压。

### 1.1.3 升级注意事项

先备份整个数据目录。旧版独立资源、链草稿及多订阅设置不会自动删除或上传。已经注入私人路由的订阅仍受更新保护。需要修改时请先在旧版备份并停用该绑定。新版使用配置页的原生节点管理，不再提供独立编辑器。在 Windows 托管配置的落地节点中选中一个本地常规节点作为前置，可使用双跳专家会话。该会话仅支持 IPv4 地址形式的 SOCKS5、HTTP 和 HTTPS，需先停止主代理和 TUN。只为使用本机认证端口的应用提供服务。旧版三跳编辑入口已取消。旧版静态资源不会自动复制到本地节点。

## OpenWrt 与 ImmortalWrt

先在路由器执行 `cat /etc/openwrt_release`，确认固件版本、包管理器与架构。若厂商定制系统不同，请以设备实际输出为准。勿把路由器 APK 安装到手机上。

| 目标 | 架构检查 | 推荐安装包 |
| --- | --- | --- |
| 24.10 系列，opkg | `opkg print-architecture` | 单个 `VynBox-OpenWrt-24.10-v2.0.0-<架构>.ipk` |
| 25.12 系列，apk | `apk --print-arch` | 单个 `VynBox-OpenWrt-25.12-v2.0.0-<架构>.apk` |

v2.0.0 单一安装包内置 `mihomo` 稳定版开箱即用，进入 **服务 → VynBox → 系统（五内核管理）** 或 **概览页内核栏** 可直接**一键自动下载并切换** `Mihomo (稳定/Alpha)`、`Mihomo Smart`、`sing-box (稳定/Alpha)`、`Xray-core`、`Concord (Rust)`，并支持随时删除不用的可选内核释放路由器闪存空间（亦保留独立包 `vynbox-core-concord` 供离线安装）。默认端口（`17890/17891/17982/18080/11080/11053/19090`）与防火墙标记均与 ClashOO / OpenClash 隔离。

### 升级前

备份 `/etc/config/vynbox`、完整的 `/etc/vynbox/`（含隐藏的 .isp.key、.isp.bin、订阅、代理链及设置）和所有自定义工作目录。密钥和加密库必须成对保管。停止服务，使用同一个包管理器覆盖升级，不先卸载。保留已修改的配置，检查 .apk-new 或 -opkg 等差异文件。跨固件大版本迁移要先备份，刷机后按目标系统重新安装并恢复数据，不能直接混装 IPK 和 APK。

### LuCI 操作

在「系统 → 软件包」更新列表，先安装缺少的依赖，选择上传软件包。先装后端，再装同版本 LuCI 插件。刷新页面后在服务菜单打开 VynBox。第三方本地包没有固件仓库签名。若当前 LuCI 拒绝安装，请核对散列后按下方 SSH 方法逐包安装，不修改系统全局信任策略。

### SSH 操作

将对应的两个文件传到 /tmp。以下示例适用于 A53，其他架构替换后端文件名。仅执行与固件匹配的一组命令。

**24.10**
```sh
cd /tmp
opkg update
opkg install ./VynBox-OpenWrt-24.10-v1.1.5-aarch64_cortex-a53.ipk ./VynBox-OpenWrt-24.10-v1.1.5-LuCI-all.ipk
```

**25.12**

先通过固件的受信任软件源安装依赖。仅对已校验的本地文件使用本次安装选项。

```sh
cd /tmp
apk update
apk add luci-base ucode rpcd-mod-ucode
apk add --allow-untrusted ./VynBox-OpenWrt-25.12-v1.1.5-aarch64_cortex-a53.apk ./VynBox-OpenWrt-25.12-v1.1.5-LuCI-all.apk
```

首次安装后，在 LuCI 配置管理令牌、有效的内核和配置路径，再启用服务。升级后核对设置，按需运行 `/etc/init.d/vynbox restart`。默认管理地址 127.0.0.1:9099，使用 SSH 端口转发访问。详见[路由组件说明](openwrt/README.md)。路由器继续使用单内核，未在实体 TR3000 或各衍生固件上验收。

### 回退

停止服务，使用原固件包管理器恢复此前同系统同架构的版本和配对的备份，核实密钥及文件权限后再启动。没有旧 APK 时使用升级前的固件与完整备份恢复，不将 IPK 改名安装。
