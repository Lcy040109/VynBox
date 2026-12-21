import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bett_box/cores/core_types.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter/services.dart';
import 'package:synchronized/synchronized.dart';

enum AppleTunnelState {
  disconnected,
  connecting,
  connected,
  disconnecting,
  unavailable,
  unknown,
}

/// Only a native status response can mark the tunnel connected.
class AppleTunnel {
  AppleTunnel(this.onState);

  static const channel = MethodChannel('vynbox/network-extension');
  final void Function(AppleTunnelState) onState;
  final _lock = Lock();
  Timer? _timer;
  bool _active = true;
  bool _disposed = false;

  Future<AppleTunnelState> refresh() => _lock.synchronized(_read);

  Future<AppleTunnelState> _read() async {
    _timer?.cancel();
    var next = AppleTunnelState.unknown;
    try {
      final data = await channel
          .invokeMapMethod<String, dynamic>('status')
          .timeout(const Duration(seconds: 6));
      if (data?['available'] == true) {
        next = AppleTunnelState.values.firstWhere(
          (item) => item.name == data?['status'],
          orElse: () => AppleTunnelState.unknown,
        );
      } else if (data?['available'] == false) {
        next = AppleTunnelState.unavailable;
      }
    } on MissingPluginException {
      next = AppleTunnelState.unavailable;
    } catch (_) {
      next = AppleTunnelState.unknown;
    }
    if (!_disposed) {
      onState(next);
      if (_active) {
        final fast =
            next == AppleTunnelState.connecting ||
            next == AppleTunnelState.disconnecting;
        _timer = Timer(Duration(seconds: fast ? 1 : 5), refresh);
      }
    }
    return next;
  }

  static const _key = 'apple.outbound.v1';
  static const engines = {CoreKind.mihomo, CoreKind.singBox};
  static CoreKind _selected = CoreKind.mihomo;
  static CoreKind get selected => _selected;

  static Future<void> restoreEngine() async {
    final saved = (await SharedPreferences.getInstance()).getString(_key);
    _selected = saved == null
        ? CoreKind.mihomo
        : engines.firstWhere((e) => e.id == saved);
  }

  Future<void> selectEngine(CoreKind target) => _lock.synchronized(() async {
    if (!engines.contains(target) ||
        await _read() != AppleTunnelState.disconnected ||
        _disposed ||
        !_active) {
      throw StateError('请先断开 VPN，并确认隧道权限可用。');
    }
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_key, target.id)) {
      throw StateError('未能保存内核设置。');
    }
    _selected = target;
  });

  static String _route(String source) {
    if (_selected == CoreKind.mihomo) return source;
    final data = jsonDecode(source) as Map<String, dynamic>;
    final nodes = (data['proxies'] as List).cast<Map<String, dynamic>>();
    if (nodes.length != 1 ||
        !const {'http', 'socks5'}.contains(nodes.single['type']) ||
        nodes.single['tls'] == true ||
        nodes.single['dialer-proxy'] != null ||
        InternetAddress.tryParse(nodes.single['server'] as String) == null) {
      throw const FormatException(
        'sing-box 仅支持单个 IP 地址的 HTTP 或 SOCKS5 节点，请更换节点或切回 Mihomo。',
      );
    }
    data['engine'] = _selected.id;
    return jsonEncode(data);
  }

  Future<void> change(String? config) => _lock.synchronized(() async {
    final current = await _read();
    if (_disposed || !_active) return;
    final start = config != null;
    if (start && current != AppleTunnelState.disconnected) {
      throw StateError('VPN 未就绪，请检查系统状态和签名权限。');
    }
    if (!start && current == AppleTunnelState.disconnected) return;
    final route = start ? _route(config) : null;
    _timer?.cancel();
    onState(
      start ? AppleTunnelState.connecting : AppleTunnelState.disconnecting,
    );
    try {
      await channel
          .invokeMethod<void>(
            start ? 'start' : 'stop',
            start ? {'config': route} : null,
          )
          .timeout(const Duration(seconds: 45));
    } finally {
      await _read();
    }
  });

  void foreground(bool active) {
    _active = active;
    _timer?.cancel();
    if (active && !_disposed) unawaited(refresh());
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
  }
}
