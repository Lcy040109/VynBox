# VynBox Apple 开发预览

仅通过 [GitHub Releases](https://github.com/Lcy040109/VynBox/releases) 分发。请按发布页标明的实际文件、校验值和测试范围选择。无需 App Store 或 TestFlight。此分支以 pubspec.yaml 的 1.1.3 为基线，使用独立的 apple-v 开发预览标签，保留原 v1.1.3。桌面 Linux 暂缓。

## macOS 安装

工程最低目标为 macOS 12。请同时核对发布记录中的实际构建系统和最低版本。旧版系统兼容性未经设备验证。

1. 在“关于本机”查看芯片。Apple Silicon 选择 VynBox-macOS-v1.1.3-arm64.dmg，Intel 选择 VynBox-macOS-v1.1.3-x64.dmg。当前按架构验证，不提供 Universal 承诺。
2. 下载同一发布页的 SHA256SUMS.txt。用 `shasum -a 256 文件名` 与清单比对。升级前退出旧版并备份数据。
3. 打开 DMG，将 VynBox 拖到“应用程序”。本预览使用本机临时签名，无 Developer ID 和公证。Gatekeeper 可能拒绝打开。保留系统安全检查，遇阻可从对应标签自行构建或等待具备签名的发行版。[Apple 公证说明](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
4. 在配置页的节点管理中导入节点。没有配置时，首个启用并应用到托管配置的节点会建立本地配置。也可添加订阅。保存常规节点后，可为落地节点选择前置。在代理页选定节点。
5. 系统代理仅处理当前主 Wi-Fi 或以太网服务，需要系统授权与钥匙串。已有带认证的系统代理时拒绝接管。原设置按服务保存，停用或退出时只还原仍由本程序控制的字段。换网或唤醒会重新核对，异常退出后下次启动尝试恢复。权限失败时请检查系统网络设置。系统代理仅适用于遵循它的程序，不保证全部流量被接管。Mac TUN 待完成权限与路由验证。

## iPhone 和 iPad 签名及安装

工程目标为 iOS / iPadOS 15+，设备架构 arm64。通用文件 VynBox-iOS-iPadOS-v1.1.3-unsigned.ipa 没有分发签名，不能直接点按安装。它包含 Runner.app 和 PlugIns/PacketTunnel.appex。两者都要签名。

- 推荐开发验证路径为[通过 Xcode 安装到已登记的设备](https://developer.apple.com/documentation/xcode/distributing-apps-to-your-development-devices)。在 Mac 构建下方工程后打开 ios/Runner.xcworkspace，分别为 Runner 和 PacketTunnel 选择同一具备权限的开发团队及与设备、标识匹配的描述文件。主程序标识为 com.vynbox.client，扩展为 com.vynbox.client.PacketTunnel。更改标识时同步修改工程与 VynBoxChannels.swift 中匹配扩展的标识。
- 主程序和扩展均需 [Network Extensions 的 packet-tunnel-provider 权限](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.networking.networkextension)。核对重签后的 entitlements、证书有效期和各自 embedded.mobileprovision。当前通过系统启动参数传递单次选择，不在偏好中保存节点，不共享明文文件，不要求 App Groups。重签时不要删除扩展。变更团队或标识可能失去原钥匙串访问权限，升级前备份原始节点。
- [Apple 账户说明](https://developer.apple.com/help/account/basics/about-your-developer-account)列出的 Personal Team 描述文件有效期仅 7 天。不能假设免费账户具备 VPN 权限。以团队签发的两个描述文件实际包含的能力为准。无法取得时需使用有相应能力的 Apple Developer Program 团队。
- [AltStore](https://faq.altstore.io/)、[SideStore](https://docs.sidestore.io/) 和 [Sideloadly](https://sideloadly.io/) 仅是待测重签途径。选择本地 IPA 后，若工具要求移除扩展、无法保留所需权限或无法分别签名，请停止。未验证这些工具的重签或 VPN 成功率。不要把凭据或证书上传到项目。
- 首次连接需要明确确认实验性 VPN 并同意系统授权。系统状态不代表网络验证成功。每次重签、覆盖安装后都应重新测试。若失去签名或网络权限，请断开 VPN 后检查系统设置。

## 移动端使用和限制

支持宽屏双栏和窄屏布局、键盘导入、相机或图片二维码、剪贴板、批量链接、本地编辑及主题预设。常用手填为 SOCKS5、HTTP、HTTPS。其他格式由原生转换器识别，具体以节点校验为准。无订阅时选择节点即可生成本地路径，前置绑定按 ID 保存，最多八跳。节点与选择保存在本机加密库。已连接时先断开再调整路径。

移动端仅接入仓库随附的 Mihomo，主程序和扩展静态链接，更新需重新构建签名。配置预检拒绝未知前置、循环、跳过证书校验及直连出站。扩展通过 [NEPacketTunnelFlow](https://developer.apple.com/documentation/networkextension/nepackettunnelflow) 处理原始包。默认 IPv4、IPv6 路由进入所选代理。系统 DNS 设为 1.1.1.1，发往该地址的 UDP 53 查询通过同一路径转为 TCP。代理服务器自身域名解析仍可能依赖系统。普通 UDP 取决于整条链的能力。没有自动降级直连的配置，也未验证系统在 VPN 异常断开时的行为。避免用于有严格防泄漏要求的环境。

待实现或验证包括移动端订阅更新、完整策略组和规则分流、局域网例外、完整多语言及个性化、异常恢复、真机内存和后台耗电、其他静态内核。无真机公网出口、UDP、DNS、Wi-Fi 切换或长时间后台通过结论。详见[验证记录](APPLE_TESTS.md)和[兼容性矩阵](CORE_COMPATIBILITY_MATRIX.md)。

## 可重复构建

检出预览对应源码，在 Xcode 26、CocoaPods、.fvmrc 中指定的 Flutter、Go 1.25 和 Rust 环境中，按 [Apple 工作流](../.github/workflows/apple-check.yml) 的对应任务执行。iOS 先关闭 Flutter Swift Package Manager，再运行 flutter pub get、dart setup.dart assets、dart run build_runner build，执行 `bash tools/build_apple_core.sh` 生成 ios/VynCore.a。随后生成 Flutter iOS 配置、pod install 和 xcodebuild。只可在本机私有环境设置团队和签名。CI 只生成未签名 IPA。macOS 启用 Swift Package Manager，先编译并合并两个架构的 VynBoxCore，再构建桌面应用。

推送开发分支只生成临时测试产物。手动调度选择 preview 后，三个任务均成功才新建 GitHub 预发布，校验远端摘要再公开。没有覆盖旧版本或上传到商店的步骤。
