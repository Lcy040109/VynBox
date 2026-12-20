import Cocoa
import FlutterMacOS
import window_manager
import LaunchAtLogin

class MainFlutterWindow: NSWindow {
    private var proxyChannel: FlutterMethodChannel?
    private var systemProxy: SystemProxy?
    private var appearanceObservation: NSKeyValueObservation?

    override func awakeFromNib() {
        let flutterViewController = FlutterViewController()
        let windowFrame = self.frame
        self.contentViewController = flutterViewController
        self.setFrame(windowFrame, display: true)

        setupTitlebar()

        FlutterMethodChannel(
            name: "launch_at_startup", binaryMessenger: flutterViewController.engine.binaryMessenger
        )
        .setMethodCallHandler { (_ call: FlutterMethodCall, result: @escaping FlutterResult) in
            switch call.method {
            case "launchAtStartupIsEnabled":
                result(LaunchAtLogin.isEnabled)
            case "launchAtStartupSetEnabled":
                guard let arguments = call.arguments as? [String: Any],
                      let enabled = arguments["setEnabledValue"] as? Bool else {
                    result(FlutterError(code: "INVALID_ARGUMENT", message: nil, details: nil))
                    return
                }
                LaunchAtLogin.isEnabled = enabled
                result(nil)
            default:
                result(FlutterMethodNotImplemented)
            }
        }

        let vault = ResourceVault()
        FlutterMethodChannel(
            name: "vynbox/resource-vault",
            binaryMessenger: flutterViewController.engine.binaryMessenger
        ).setMethodCallHandler { call, result in
            guard call.method == "seal" || call.method == "open" else {
                result(FlutterMethodNotImplemented)
                return
            }
            guard let bytes = call.arguments as? FlutterStandardTypedData else {
                result(FlutterError(code: "INVALID_ARGUMENT", message: nil, details: nil))
                return
            }
            vault.transform(bytes.data, seal: call.method == "seal") { output in
                if let output = output {
                    result(FlutterStandardTypedData(bytes: output))
                } else {
                    result(FlutterError(code: "VAULT_UNAVAILABLE", message: nil, details: nil))
                }
            }
        }

        connectSystemProxy(flutterViewController.engine)
        observeAppearance(flutterViewController.engine)

        RegisterGeneratedPlugins(registry: flutterViewController)

        super.awakeFromNib()
    }

    private func connectSystemProxy(_ engine: FlutterEngine) {
        let channel = FlutterMethodChannel(
            name: "vynbox/system-proxy", binaryMessenger: engine.binaryMessenger
        )
        proxyChannel = channel
        let proxy = SystemProxy { [weak channel] in
            channel?.invokeMethod("refreshFailed", arguments: nil)
        }
        systemProxy = proxy
        channel.setMethodCallHandler { [weak proxy] call, result in
            guard let proxy = proxy else { return result(false) }
            switch call.method {
            case "start":
                guard let args = call.arguments as? [String: Any],
                      let port = args["port"] as? Int,
                      let bypass = args["bypass"] as? [String] else {
                    result(false)
                    return
                }
                proxy.set(port: port, bypass: bypass) { result($0) }
            case "stop":
                proxy.set(port: nil, bypass: []) { result($0) }
            default:
                result(FlutterMethodNotImplemented)
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(networkDidWake(_:)),
            name: NSWorkspace.didWakeNotification, object: nil
        )
    }

    @objc private func networkDidWake(_ notification: Notification) {
        systemProxy?.refresh()
    }

    private func observeAppearance(_ engine: FlutterEngine) {
        let channel = FlutterBasicMessageChannel(
            name: "flutter/settings", binaryMessenger: engine.binaryMessenger,
            codec: FlutterJSONMessageCodec.sharedInstance()
        )
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak engine] app, _ in
            if let engine {
                DistributedNotificationCenter.default().removeObserver(
                    engine,
                    name: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
                    object: nil
                )
            }
            let isDark = app.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let hourFormat =
                DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? ""
            DispatchQueue.main.async {
                channel.sendMessage([
                    "platformBrightness": isDark ? "dark" : "light",
                    "textScaleFactor": 1.0,
                    "alwaysUse24HourFormat": !hourFormat.contains("a"),
                ])
            }
        }
    }

    private func setupTitlebar() {
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.styleMask.insert(.fullSizeContentView)

        let toolbar = NSToolbar(identifier: "MainAppToolbar")
        self.toolbar = toolbar
        if #available(macOS 11.0, *) {
            self.toolbarStyle = .unifiedCompact
            self.titlebarSeparatorStyle = .none
        }
    }

    override public func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        super.order(place, relativeTo: otherWin)
        hiddenWindowAtLaunch()
    }
}
