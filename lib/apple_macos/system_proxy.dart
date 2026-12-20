import 'package:bett_box/common/print.dart';
import 'package:bett_box/state.dart';
import 'package:flutter/services.dart';
import 'package:proxy/proxy.dart';

/// Share the native ownership journal across the desktop manager and exit path.
class MacSystemProxy extends Proxy {
  static const _channel = MethodChannel('vynbox/system-proxy');

  MacSystemProxy() {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'refreshFailed') throw MissingPluginException();
      _warn('网络已变化，未能恢复系统代理。请检查系统网络设置后重新启用。');
    });
  }

  void _warn(String message) {
    commonPrint.warn(message, module: 'System');
    globalState.showNotifier(message);
  }

  @override
  Future<bool> startProxy(int port, [List<String> bypassDomain = const []]) {
    if (globalState.isExiting) return Future.value(false);
    return _apply('start', {'port': port, 'bypass': bypassDomain});
  }

  @override
  Future<bool> stopProxy() => _apply('stop', null);

  Future<bool> _apply(String action, Map<String, Object>? arguments) async {
    try {
      if (await _channel.invokeMethod<bool>(action, arguments) == true) {
        return true;
      }
    } on PlatformException {
      // Never fall back to the old all-services networksetup commands.
    } on MissingPluginException {
      _warn('本版本缺少 Mac 系统代理组件，请重新安装完整应用。');
      return false;
    }
    _warn(
      action == 'start'
          ? '未能启用系统代理。请检查网络、系统授权与钥匙串后重试。'
          : '未能恢复系统代理。请检查系统网络设置与钥匙串后重试。',
    );
    return false;
  }
}
