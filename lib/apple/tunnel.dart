import 'dart:async';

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

  Future<void> change(String? config) => _lock.synchronized(() async {
    final current = await _read();
    if (_disposed || !_active) return;
    final start = config != null;
    if (start && current != AppleTunnelState.disconnected) {
      throw StateError('VPN 未就绪，请检查系统状态和签名权限。');
    }
    if (!start && current == AppleTunnelState.disconnected) return;
    _timer?.cancel();
    onState(
      start ? AppleTunnelState.connecting : AppleTunnelState.disconnecting,
    );
    try {
      await channel
          .invokeMethod<void>(
            start ? 'start' : 'stop',
            start ? {'config': config} : null,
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
