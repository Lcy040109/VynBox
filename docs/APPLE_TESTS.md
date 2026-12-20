# Apple 开发预览验证记录

核对日期 2026-12-20。每次构建和验证结果见 [Actions 实际运行记录](https://github.com/Lcy040109/VynBox/actions/workflows/apple-check.yml)，请按提交和平台核对，以对应发布页为准。

## 上游版本与复用

| 来源 | 检查结果和范围 |
| --- | --- |
| [Bettbox](https://github.com/appshubcc/Bettbox/releases/tag/v1.20.5) | GPL v3。当前发行 v1.20.5，本项目沿用 v1.20.4 基线，有 macOS 无 iOS 工程 |
| [Mihomo](https://github.com/MetaCubeX/mihomo/tree/v1.19.35) | v1.19.35，标签 af0c8cd6，GPL v3。Mac 双架构 CLI，移动端从随附源码静态编译 |
| [Smart](https://github.com/vernesong/mihomo/tree/1348c4d) | GPL v3。上游为滚动预发布，本仓记录 1348c4d。未在 Apple 端验证 |
| [sing-box](https://github.com/SagerNet/sing-box/tree/v1.14.10) 和 [Apple 客户端](https://github.com/SagerNet/sing-box-for-apple/tree/a752f237718632071c61a2d9b9789b52e72e28d7) | 查到 v1.14.10 和 dev a752f237，GPL v3 系列，分别以各自 LICENSE 为准。参考 detour、libbox 和 Extension 目录。其他平台已锁 v1.14.9 不变 |
| [Xray](https://github.com/XTLS/Xray-core/tree/v26.11.9) 与 [v2rayNG](https://github.com/2dust/v2rayNG/tree/2.3.15) | v26.11.9，MPL 2.0，有 Mac 双架构。v2rayNG 2.3.15 为 Android GPL v3 参考，查看 CoreOutboundBuilder。均未作为移动库引入 |
| [Concord](https://github.com/concord-net/concord/releases/tag/v0.1.0%2B3) | v0.1.0+3，GPL v3。有 Darwin 下载不表明具备代理适配能力，仍禁用 |

未从上游拉入提交历史。版本查询只用于确定真实参考和许可，不代表第三方 Apple 二进制已通过本项目测试。

## 实测范围

- [旧构建](https://github.com/Lcy040109/VynBox/actions/runs/50580255175) 的 Apple Silicon 应用和磁盘镜像检查已通过。移动端在 rquickjs-sys 0.15.0 缺少 aarch64-apple-ios 绑定处失败。因此改为 iOS 构建时通过 bindgen 生成。旧结果不代表新版本。
- 本机 Flutter 测试覆盖手机和平板尺寸、手动新增与编辑、批量导入、选择、旧库、损坏保护、模拟方法通道和授权失败。Go 测试使用真实本机 HTTP 侦听端接收从虚拟 IPv4 数据包转发的 DNS 请求并回送，检查请求目的及返回包，拒绝不存在的前置、环路、跳过证书验证与直连。未使用个人订阅、外网目标或系统 VPN。
- 桌面原生自动检查通过模拟设置测试代理恢复。工作流对每个 Mac 目标检查架构、签名、DMG 校验和安装副本短时存活。移动目标检查两种设备类别、架构、嵌入扩展及未签名状态。实际执行结果按每项 Actions 日志确认。

## 用户验收清单与缺口

| 需求序号 | 范围及状态 |
| --- | --- |
| 1–3、8、20、23 | CI 使用两个 Mac Runner。人工安装授权、代理设置恢复及真实睡眠唤醒尚需两种 Mac 实测 |
| 4–7、9、25 | 缺 Apple 签名、描述文件和设备。未验 iPhone、iPad 安装、VPN 授权、隧道、重签。Mac TUN 未开放 |
| 10–16 | 本机假节点解析及回环覆盖部分路径，不证明 Apple 公网出口、订阅、其他内核和多跳可用 |
| 17–19、22 | 部分 DNS 转发和配置拒绝已测。真实 TCP、UDP、IPv6、切网、后台、故障恢复及回滚待验 |
| 21、24 | Flutter 窗口尺寸与本地库读取已测。真实旋转、分屏、重新签名及覆盖升级数据保留待验 |
| 26 | 构建按任务分别记录。仅在下载文件及 SHA-256 通过校验后才可发布预览 |

先用测试节点并记录连接前后出口及 DNS，逐个断开前置和落地，确认不会自动切到直连。再分别测试换网、后台、休眠、断开和退出后的路由与代理设置。真机验收前不应用于敏感通信。
