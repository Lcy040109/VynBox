# VynBox 安装与升级

从 [GitHub Releases](https://github.com/Lcy040109/VynBox/releases) 选择同一版本的安装包和 `SHA256SUMS.txt`。先在可信设备核对所选文件的散列。Windows 用 `Get-FileHash 文件名 -Algorithm SHA256`，Linux 用 `sha256sum 文件名`。不一致请停止安装。

## Android 和 Windows

- Android ARM64 手机只安装 `VynBox-Android-v1.1.2-arm64-v8a.apk`。覆盖升级需保留原应用并使用同签名发行包。请先备份。sing-box 当前仅适用于 4 KB 内存页设备。
- Windows x64 安装 `VynBox-Windows-v1.1.2-x64.exe`。本版未签署 Windows 代码签名。便携用户解压对应 Portable ZIP 至新目录，保留原有数据备份。
- 可选内核压缩包为 `VynBox-Windows-v1.1.2-x64-Optional-Cores.zip`。仅在需要时下载并解压至独立目录，不覆盖应用随附的 VynBoxCore.exe。

### Windows 跨内核会话

1. 停止主代理和 TUN。在「可视化链式代理」创建或编辑一条链，添加 2 至 3 个不同的具体节点。按实际流向排序，最后一个是出口。仅使用有授权的代理。
2. 点「跨内核组合 · 专家模式」，为每一跳选不同的内核，例如 Mihomo → sing-box → Xray。每个内核负责对应节点的代理协议。选择解压后的配套内核目录。内核文件会按版本散列核对，内置 IPC 程序不能替代独立 Mihomo。
3. 启动后将支持 HTTP 代理认证的应用指向窗口显示的 127.0.0.1 端口，用户名为 `vyn`，点「复制会话密码」获取临时密码。请关闭使用方的直连回退选项。会话窗口须保持打开。只有主动选择出口检测时，才通过该链向 GeoJS 发送检测请求。
4. 停止并关闭窗口会结束各后端。普通的「保存并应用」仍走单内核配置。跨内核分配与临时密码不会写入订阅，重启需重新选择。

首版面向 HTTP CONNECT 和 TCP。仅接收 IPv4 地址的 SOCKS5、HTTP、HTTPS 节点，HTTPS 可指定 SNI，必须通过证书校验。拒绝重复端点、策略组、扩展传输及嵌套中转。启动时可用内存需至少 512 MiB。预检和启动期间存在临时明文配置，正常就绪后清理，意外断电可能残留。未接管系统 DNS、IPv6 或 UDP，请勿把单应用代理当作整机防泄漏保障。

## OpenWrt 与 ImmortalWrt

先在路由器执行 `cat /etc/openwrt_release`，确认固件版本、包管理器与架构。若厂商定制系统不同，请以设备实际输出为准。勿把路由器 APK 安装到手机上。

| 目标 | 架构检查 | 后端和 LuCI 组件 |
| --- | --- | --- |
| 24.10 系列，opkg | `opkg print-architecture` | 同版本 IPK 两个 |
| 25.12 系列，apk | `apk --print-arch` | 同版本 APK 两个 |

按设备架构选择 `aarch64_cortex-a53`、`aarch64_generic` 或 `x86_64`。Cudy TR3000 v1 的 [OpenWrt 25.12.0 filogic 构建信息](https://downloads.openwrt.org/releases/25.12.0/targets/mediatek/filogic/profiles.json) 对应 `aarch64_cortex-a53`。LuCI 插件统一选同系列的 `LuCI-all`。所需系统组件包括 luci-base、ucode 和 rpcd-mod-ucode。内核需自行安装，默认路径为 /usr/bin/mihomo。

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
opkg install ./VynBox-OpenWrt-24.10-v1.1.2-aarch64_cortex-a53.ipk ./VynBox-OpenWrt-24.10-v1.1.2-LuCI-all.ipk
```

**25.12**

先通过固件的受信任软件源安装依赖。仅对已校验的本地文件使用本次安装选项。

```sh
cd /tmp
apk update
apk add luci-base ucode rpcd-mod-ucode
apk add --allow-untrusted ./VynBox-OpenWrt-25.12-v1.1.2-aarch64_cortex-a53.apk ./VynBox-OpenWrt-25.12-v1.1.2-LuCI-all.apk
```

首次安装后，在 LuCI 配置管理令牌、有效的内核和配置路径，再启用服务。升级后核对设置，按需运行 `/etc/init.d/vynbox restart`。默认管理地址 127.0.0.1:9099，使用 SSH 端口转发访问。详见[路由组件说明](openwrt/README.md)。路由器继续使用单内核，未在实体 TR3000 或各衍生固件上验收。

### 回退

停止服务，使用原固件包管理器恢复此前同系统同架构的版本和配对的备份，核实密钥及文件权限后再启动。没有旧 APK 时使用升级前的固件与完整备份恢复，不将 IPK 改名安装。
