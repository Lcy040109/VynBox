# VynBox OpenWrt 轻量路由组件（vynbox-router）

本目录提供面向 OpenWrt 路由器的独立轻量 Go 守护进程与内嵌 Web 管理界面（不移植重型 Flutter 桌面界面）。

## 特性与安全边界

- Go 静态编译（`CGO_ENABLED=0`），采用 `go.yaml.in/yaml/v3` 解析配置，支持 `linux/arm64` 与 `linux/amd64`。
- 默认仅监听 `127.0.0.1:9099`；如需局域网访问（如 `0.0.0.0:9099`），强制要求配置 `-token` / `VYNBOX_TOKEN` Bearer 鉴权。
- 支持多内核命令适配（`mihomo` / `sing-box` / `xray`），启动前核对内核文件存在与 SHA-256 摘要，配置保存前校验并自动备份，支持一键回滚。
- 附带 OpenWrt `procd` 启动脚本（`/etc/init.d/vynbox`）与 UCI 配置模板（`/etc/config/vynbox`）。

## 本地节点

在配置管理中编辑所选内核的原生配置，无需订阅。旧版资源库和链编辑接口已移除。已加密保存的旧配置保持原状，已启用的路由仍在启动时加载，读取失败会阻止启动。需要修改旧版绑定时请先在旧版停用并备份，避免覆盖现有出口。

## 路由器安装示例（tar.gz）

```sh
tar -xzf VynBox-1.0.0-openwrt-arm64.tar.gz -C /
chmod +x /usr/bin/vynbox-router /etc/init.d/vynbox
uci set vynbox.main.enabled='1'
uci commit vynbox
/etc/init.d/vynbox enable
/etc/init.d/vynbox start
```

> 注意：路由器需自行安装对应架构的代理内核二进制（如 `/usr/bin/mihomo`）并放置配置文件后方可启动代理。本组件暂未在真实 OpenWrt 硬件上实测，已完成 Go 单元测试与 Linux 静态交叉编译验证。
