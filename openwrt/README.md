# VynBox OpenWrt 轻量路由组件（vynbox-router）

本目录提供面向 OpenWrt 路由器的独立轻量 Go 守护进程与内嵌 Web 管理界面（不移植重型 Flutter 桌面界面）。

## 特性与安全边界

- Go 静态编译（`CGO_ENABLED=0`），采用 `go.yaml.in/yaml/v3` 解析配置，支持 `linux/arm64` 与 `linux/amd64`。
- 默认仅监听 `127.0.0.1:9099`；如需局域网访问（如 `0.0.0.0:9099`），强制要求配置 `-token` / `VYNBOX_TOKEN` Bearer 鉴权。
- 支持多内核命令适配（`mihomo` / `sing-box` / `xray`），启动前核对内核文件存在与 SHA-256 摘要，配置保存前校验并自动备份，支持一键回滚。
- 附带 OpenWrt `procd` 启动脚本（`/etc/init.d/vynbox`）与 UCI 配置模板（`/etc/config/vynbox`）。

## 静态 ISP 与代理链

在内嵌 Web 页打开「配置管理 → 打开资源库」。需要设置管理令牌，通过本机端口转发或受信任的 HTTPS 反向代理访问。反向代理须以回环地址连接管理进程。旧的 `/api/chains` 不受影响。

1. 选择「添加代理」，粘贴 SOCKS5、HTTP 或 HTTPS 链接，可批量粘贴或选择本地文本文件。支持独立节点的 YAML 和 JSON 配置，经认证的 `POST /api/library` 只在内存解析预览。裸地址先选协议。IPv6 链接地址用方括号。SOCKS4、4a 与 5h 可登记，当前不可启用。
2. 选择「单跳出口」或「创建代理链」。依次加入资源或兼容配置节点。可以把成员明确且无直连的手动策略组放在多跳链开头。该组不能同时作为出口组。
3. 选择非空的手动出口组并启用。普通保存在下次启动时生效。热更新仅适用于由本服务启动且基础配置未变的 Mihomo 系列，要求已有带密钥的回环控制器。选择「保存并热更新」后确认，连接可能受到影响。程序预检后更新、核对组成员并检查原有选项，失败尝试恢复。请在对应策略组选择出口。未验证实际公网出口 IP。

新增 `GET/PUT /api/library` 需要 Bearer 认证。写入时提交 `revision`、`library.resources` 和 `library.chains`，可选 `apply` 请求热更新。链 `hops` 按本机到出口排序，成员为资源 ID、`node:名称` 或首跳 `group:名称`。资源库上限 512 KiB，最多 512 个资源、64 条链、每链 16 跳。鉴权后可以读取完整凭据，请保护令牌。

资源库与密钥分别保存在工作目录的 `.isp.bin` 和 `.isp.key`，使用 AES-GCM 与 0600 文件权限。具有管理权限的用户仍可读取凭据。预检与运行需要同目录下的 0600 明文临时配置，正常结束自动清理，断电或进程被强制终止可能残留。运行含私人链的内核时不转发其原始输出。请勿公开备份目录。此功能没有接管其他进程或直接修改 ClashOO 订阅文件。

运行 `go test -count=1 -v ./...`。如需在回环网络实测，请设置 `VYNBOX_TEST_MIHOMO` 为可执行内核路径，`VYNBOX_TEST_BROWSER` 为支持无头模式的 Chromium 浏览器路径。缺少对应变量时，测试会标记为跳过。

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
