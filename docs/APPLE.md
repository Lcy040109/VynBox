# Apple 开发验证

本阶段只发布源代码和构建验证记录。未提供可安装 DMG 或 IPA。Linux 桌面暂缓，现有上游接口保留。

| 系统 | 入口与已实现范围 | 未验证或未开放 |
| --- | --- | --- |
| macOS ARM64、Intel | Flutter 桌面入口 lib/main.dart，沿用订阅、原生节点管理、菜单栏与系统代理代码。品牌为 VynBox，凭据保护走 Keychain。Go 内核已交叉编译为两个 Mach-O 可执行文件 | 完整应用启动、开机启动、系统代理与内核切换需要 macOS 运行验证。TUN 在权限方案验证前关闭 |
| iOS 15+ | lib/main_apple.dart。手机布局、链接识别、手动触发剪贴板导入、本地节点管理与旧草稿保留。Keychain 保护本机密钥 | 真机 Keychain、订阅刷新、代理接管与公网验收未完成 |
| iPadOS 15+ | 与 iPhone 共用工程，使用自适应宽度的节点卡片，支持 ⌘I 导入 | 分屏、外接键鼠及旋转仍需真机验证 |

## 内核与网络权限

详见[兼容性矩阵](CORE_COMPATIBILITY_MATRIX.md)。移动端不启动外部命令行进程。独立 [Packet Tunnel Provider](https://developer.apple.com/documentation/networkextension/nepackettunnelprovider) 目标当前明确拒绝启动，避免在没有数据转发能力时接管设备。后续必须先把对应该架构的内核作为静态库或 XCFramework 链入扩展，验证数据包、DNS、IPv6、断线恢复与内存预算。随应用更新内核。不得绕过系统限制。

需要有效 Apple 开发者团队、匹配 App 与扩展标识的签名身份、[Network Extensions 权限](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.networking.networkextension) 和对应 Provisioning Profiles。macOS 对外分发还需 Developer ID 签名及[公证](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)。本次没有可用的分发凭据。私钥、描述文件与认证信息不得加入源码或构建日志。

## 验证和预留文件名

[Apple 构建检查](../.github/workflows/apple-check.yml) 选用 Xcode 26，在 macOS 上执行两种桌面架构及一个通用移动目标的构建检查。通过桌面架构检查后会创建测试 DMG 并验证磁盘映像，作为 Actions 临时工件保留三天。此工作流不向 Release 上传安装包。通过构建也不代表已通过签名、安装及联网测试。Flutter 窗口回归使用 `flutter test test/apple`。

仅在满足分发条件后使用以下名称，版本取自 pubspec.yaml。

- `VynBox-macOS-v{版本号}-arm64.dmg`、`VynBox-macOS-v{版本号}-x64.dmg`
- 合并全部原生依赖并验证两种架构后可用 `VynBox-macOS-v{版本号}-universal.dmg`
- `VynBox-iOS-iPadOS-v{版本号}.ipa`，仅在拆分时使用 `VynBox-iOS-v{版本号}.ipa` 与 `VynBox-iPadOS-v{版本号}.ipa`
