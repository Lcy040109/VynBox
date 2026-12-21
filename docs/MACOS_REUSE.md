# VynBox macOS 实现核对

上游来源见[第三方声明](../THIRD_PARTY_NOTICES.md)。比对原始提交 5ddc7f0f 与 edf0bef0 时，两者的 lib/main.dart 完全一致。Mac 继续使用 macos/Runner.xcodeproj、MainMenu.xib 和 MainFlutterWindow.swift，保留标题栏、外观监听、开机启动与窗口显示逻辑。菜单栏图标与网速展示使用 lib/common/tray.dart 的 Mac 分支。

## 可验证范围

- Xcode 使用 AppIcon 资源目录。7 个尺寸共 10 个显示槽位来自正式 V 形标志。在仓库根目录运行 python3 macos/Tests/check_app_icon.py 检查尺寸和品牌资源。
- 桌面端共享节点、配置、内核管理与主题页面。Mac 按架构读取应用包 Contents/Resources/cores，校验可选内核摘要。无订阅节点与同内核中转使用公共配置逻辑，路由计划由 lib/features/phase5/route_plan.dart 生成 dialer-proxy。WindowsGuard 依赖 Windows 的进程及监听端口检查，v1.1.5 未启用 Mac 跨内核链。开发版实验入口仅使用包内校验过的 Mihomo Smart、sing-box、Xray，可选两个或三个不同后端。普通 Mihomo 仍用于主服务。会话仅提供带认证的本机 HTTP 代理，限 TCP 和 IP 目标，不接管系统代理或 TUN。监听归属和退出保护待 Mac 实机验证。
- 系统代理由 macos/Runner/SystemProxy.swift 管理。上游旧授权方案修改内核所有者并开启 setuid，当前版本没有恢复这项提权。lib/controller.dart 明确阻止 Mac TUN，系统代理不能代替全设备 VPN。

## 双架构验收

分别检查 Apple Silicon 与 Intel DMG，安装后查看 Finder 和程序坞图标、窗口、菜单栏、主题与节点。用测试配置检查代理启停、网络切换和退出后原代理恢复。临时签名与安装限制见 [Apple 指南](APPLE.md)。源码比对及图标自检不能证明真机网络行为。
