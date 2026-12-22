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
    try {
      final raw = (await SharedPreferences.getInstance()).get(_key);
      if (raw is String) {
        for (final engine in engines) {
          if (engine.id == raw) {
            _selected = engine;
            return;
          }
        }
      }
    } catch (_) {
      // Fall back to default Mihomo if stored preferences cannot be read.
    }
    _selected = CoreKind.mihomo;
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

  static const _singTypes = {
    'http',
    'socks5',
    'ss',
    'trojan',
    'vmess',
    'vless',
    'hysteria2',
    'tuic',
  };

  static const _singCommonKeys = {
    'name',
    'server',
    'port',
    'type',
    'dialer-proxy',
    'skip-cert-verify',
    'udp',
  };

  static const _singAllowedKeys = {
    'socks5': {'username', 'password', 'tls'},
    'http': {
      'username',
      'password',
      'tls',
      'sni',
      'servername',
      'alpn',
      'client-fingerprint',
    },
    'ss': {'cipher', 'password'},
    'trojan': {
      'password',
      'tls',
      'sni',
      'servername',
      'alpn',
      'client-fingerprint',
      'reality-opts',
      'network',
      'ws-opts',
      'grpc-opts',
    },
    'vmess': {
      'uuid',
      'alterId',
      'cipher',
      'tls',
      'sni',
      'servername',
      'alpn',
      'client-fingerprint',
      'reality-opts',
      'network',
      'ws-opts',
      'grpc-opts',
      'packet-encoding',
    },
    'vless': {
      'uuid',
      'flow',
      'tls',
      'sni',
      'servername',
      'alpn',
      'client-fingerprint',
      'reality-opts',
      'network',
      'ws-opts',
      'grpc-opts',
      'packet-encoding',
    },
    'hysteria2': {
      'password',
      'tls',
      'sni',
      'servername',
      'alpn',
      'client-fingerprint',
      'obfs',
      'obfs-password',
    },
    'tuic': {
      'uuid',
      'password',
      'tls',
      'sni',
      'servername',
      'alpn',
      'client-fingerprint',
      'congestion-controller',
      'udp-relay-mode',
      'reduce-rtt',
    },
  };

  static const _singFingerprints = {
    'chrome',
    'firefox',
    'edge',
    'safari',
    '360',
    'qq',
    'ios',
    'android',
    'random',
    'randomized',
  };

  static bool _validSingServer(String server, {required bool chained}) {
    final trimmed = server.trim();
    if (trimmed.isEmpty || trimmed != server || trimmed.length > 253) {
      return false;
    }
    final ip = InternetAddress.tryParse(server);
    if (ip != null) {
      return !server.contains('%') &&
          ip.address != '0.0.0.0' &&
          ip.address != '::';
    }
    if (!chained) return false;
    if (RegExp(r'[\s\x00/:@?#\\\[\]]').hasMatch(server)) return false;
    return !server.startsWith('.') && !server.endsWith('.');
  }

  static bool _validSingStringList(Object? value) =>
      value is List &&
      value.every((item) => item is String && item.trim().isNotEmpty);

  static bool _validSingTransport(Map<String, dynamic> node) {
    final rawNet = node['network'];
    if (rawNet != null && rawNet is! String) return false;
    final net = (rawNet as String?)?.trim().toLowerCase() ?? 'tcp';
    if (net.isEmpty || net == 'tcp' || net == 'raw') {
      return !node.containsKey('ws-opts') && !node.containsKey('grpc-opts');
    }
    if (net == 'ws' || net == 'httpupgrade') {
      if (node.containsKey('grpc-opts')) return false;
      final opts = node['ws-opts'];
      if (opts == null) return true;
      if (opts is! Map) return false;
      for (final entry in opts.entries) {
        if (entry.key == 'path') {
          if (entry.value is! String) return false;
        } else if (entry.key == 'headers') {
          if (entry.value is! Map) return false;
          final hdrs = entry.value as Map;
          if (!hdrs.entries.every(
            (e) =>
                e.key is String &&
                (e.key as String).trim().isNotEmpty &&
                e.value is String,
          )) {
            return false;
          }
        } else {
          return false;
        }
      }
      return true;
    }
    if (net == 'grpc') {
      if (node.containsKey('ws-opts')) return false;
      final opts = node['grpc-opts'];
      if (opts == null) return true;
      if (opts is! Map) return false;
      for (final entry in opts.entries) {
        if (entry.key != 'grpc-service-name' && entry.key != 'service-name') {
          return false;
        }
        if (entry.value is! String) return false;
      }
      return true;
    }
    return false;
  }

  static void _validateSingNode(Map<String, dynamic> node) {
    final type = node['type'];
    if (type is! String || !_singTypes.contains(type)) {
      throw FormatException(
        'sing-box 暂不支持 ${type ?? '未知'} 协议（当前支持 HTTP/HTTPS、SOCKS5、SS、Trojan、VMess、VLESS、Hysteria2、TUIC），请更换节点或切回 Mihomo。',
      );
    }
    final allowed = _singAllowedKeys[type]!;
    for (final entry in node.entries) {
      final k = entry.key;
      final v = entry.value;
      if (k == 'skip-cert-verify') {
        if (v != false) {
          throw const FormatException('sing-box 拒绝跳过证书校验，请关闭 skip-cert-verify。');
        }
        continue;
      }
      if (k == 'udp') {
        if (v is! bool) {
          throw const FormatException('节点 udp 参数无效。');
        }
        continue;
      }
      if (!_singCommonKeys.contains(k) && !allowed.contains(k)) {
        throw FormatException('sing-box 暂不支持节点参数 "$k"，请切回 Mihomo。');
      }
    }
    final detour = node['dialer-proxy'];
    if (detour != null && (detour is! String || detour.isEmpty)) {
      throw const FormatException('前置代理参数无效。');
    }
    final server = node['server'];
    if (server is! String ||
        !_validSingServer(server, chained: detour is String && detour.isNotEmpty)) {
      throw const FormatException(
        'sing-box 直连首跳需使用 IP 地址；如需域名节点请通过前置代理或切回 Mihomo。',
      );
    }
    if (node.containsKey('tls') && node['tls'] is! bool) {
      throw const FormatException('节点 tls 参数无效。');
    }
    if (node.containsKey('alpn') && !_validSingStringList(node['alpn'])) {
      throw const FormatException('节点 alpn 参数无效。');
    }
    if (type == 'socks5' && node['tls'] == true) {
      throw const FormatException('sing-box 暂不支持 SOCKS5 TLS，请切回 Mihomo。');
    }
    if ((type == 'trojan' || type == 'hysteria2' || type == 'tuic') &&
        node.containsKey('tls') &&
        node['tls'] != true) {
      throw FormatException('$type 必须启用 TLS。');
    }
    if (type == 'vless') {
      final flow = node['flow'];
      if (flow != null && flow != '' && flow != 'xtls-rprx-vision') {
        throw const FormatException('sing-box 仅支持 xtls-rprx-vision 或空 flow。');
      }
      if (flow is String &&
          flow.isNotEmpty &&
          node['tls'] != true &&
          !node.containsKey('reality-opts')) {
        throw const FormatException('VLESS flow 需要启用 TLS 或 REALITY。');
      }
    }
    final pe = node['packet-encoding'];
    if (pe != null && pe != '' && pe != 'xudp' && pe != 'packetaddr') {
      throw const FormatException('不支持的 packet-encoding 参数。');
    }
    if (type == 'http' || type == 'socks5') {
      final user = node['username'];
      final pass = node['password'];
      if ((user != null && user is! String) || (pass != null && pass is! String)) {
        throw const FormatException('节点认证参数无效。');
      }
      if ((user == null || (user as String).isEmpty) &&
          pass is String &&
          pass.isNotEmpty) {
        throw const FormatException('密码非空时必须提供用户名。');
      }
    }
    if (type == 'ss') {
      final cipher = node['cipher'];
      final pass = node['password'];
      if (cipher is! String ||
          cipher.trim().isEmpty ||
          pass is! String ||
          pass.isEmpty) {
        throw const FormatException('Shadowsocks 节点缺少 cipher 或 password。');
      }
    }
    if (type == 'trojan') {
      final pass = node['password'];
      if (pass is! String || pass.isEmpty) {
        throw const FormatException('Trojan 节点缺少 password。');
      }
    }
    if (type == 'vmess' || type == 'vless') {
      final uuid = node['uuid'];
      if (uuid is! String || uuid.trim().isEmpty) {
        throw const FormatException('节点缺少有效 UUID。');
      }
    }
    if (type == 'vmess') {
      final cipher = node['cipher'];
      if (cipher != null &&
          !const {
            '',
            'auto',
            'none',
            'zero',
            'aes-128-gcm',
            'chacha20-poly1305',
            'aes-128-cfb',
          }.contains(cipher)) {
        throw const FormatException('sing-box 暂不支持此 VMess 加密方式。');
      }
      final alterId = node['alterId'];
      if (alterId != null &&
          (alterId is! num ||
              alterId < 0 ||
              alterId > 65535 ||
              alterId != alterId.toInt())) {
        throw const FormatException('VMess alterId 参数无效。');
      }
    }
    if (type == 'hysteria2') {
      final pass = node['password'];
      if (pass is! String || pass.isEmpty) {
        throw const FormatException('Hysteria2 节点缺少 password。');
      }
      final obfs = node['obfs'];
      final obfsPass = node['obfs-password'];
      if (obfs != null && obfs is! String) {
        throw const FormatException('Hysteria2 obfs 参数无效。');
      }
      if (obfsPass != null && obfsPass is! String) {
        throw const FormatException('Hysteria2 obfs-password 参数无效。');
      }
      final obfsType = (obfs as String?)?.trim().toLowerCase() ?? '';
      if (obfsType.isNotEmpty) {
        if (obfsType != 'salamander' ||
            obfsPass == null ||
            (obfsPass as String).isEmpty) {
          throw const FormatException(
            'sing-box 仅支持 salamander 混淆且需提供 obfs-password。',
          );
        }
      } else if (node.containsKey('obfs-password')) {
        throw const FormatException('未指定 obfs 类型时不能设置 obfs-password。');
      }
    }
    if (type == 'tuic') {
      final uuid = node['uuid'];
      if (uuid is! String || uuid.trim().isEmpty) {
        throw const FormatException('TUIC 节点缺少有效 UUID。');
      }
      if (node.containsKey('password') && node['password'] is! String) {
        throw const FormatException('TUIC password 参数无效。');
      }
      final cc = node['congestion-controller'];
      if (cc != null &&
          (cc is! String ||
              !const {'', 'cubic', 'new_reno', 'bbr'}
                  .contains(cc.trim().toLowerCase()))) {
        throw const FormatException('不支持的 TUIC 拥塞控制参数。');
      }
      final relay = node['udp-relay-mode'];
      if (relay != null &&
          (relay is! String ||
              !const {'', 'native', 'quic'}
                  .contains(relay.trim().toLowerCase()))) {
        throw const FormatException('不支持的 TUIC udp-relay-mode 参数。');
      }
      if (node.containsKey('reduce-rtt') && node['reduce-rtt'] is! bool) {
        throw const FormatException('TUIC reduce-rtt 参数无效。');
      }
    }
    final hasReality = node.containsKey('reality-opts');
    if (hasReality) {
      final rm = node['reality-opts'];
      if (rm is! Map) {
        throw const FormatException('reality-opts 参数无效。');
      }
      for (final entry in rm.entries) {
        if (entry.key != 'public-key' && entry.key != 'short-id') {
          throw const FormatException('reality-opts 包含不支持的参数。');
        }
        if (entry.value is! String) {
          throw const FormatException('reality-opts 参数值必须为字符串。');
        }
      }
      final pub = (rm['public-key'] as String?)?.trim() ?? '';
      if (pub.isEmpty) {
        throw const FormatException('REALITY 缺少 public-key。');
      }
    }
    final fp = node['client-fingerprint'];
    if (fp != null) {
      if (fp is! String) {
        throw const FormatException('client-fingerprint 参数无效。');
      }
      final normalized = fp.trim().toLowerCase();
      if (normalized.isNotEmpty && !_singFingerprints.contains(normalized)) {
        throw FormatException('sing-box 暂不支持 uTLS 指纹 "$fp"。');
      }
    }
    final tlsOn = type == 'trojan' ||
        type == 'hysteria2' ||
        type == 'tuic' ||
        node['tls'] == true ||
        hasReality;
    if (!tlsOn &&
        (node.containsKey('sni') ||
            node.containsKey('servername') ||
            node.containsKey('alpn') ||
            node.containsKey('client-fingerprint') ||
            hasReality)) {
      throw const FormatException('未启用 TLS 时不能设置 SNI、ALPN、uTLS 或 REALITY。');
    }
    if ((type == 'trojan' || type == 'vmess' || type == 'vless') &&
        !_validSingTransport(node)) {
      throw const FormatException(
        'sing-box 暂不支持此传输方式（当前支持 tcp、ws、grpc、httpupgrade），请切回 Mihomo。',
      );
    }
  }

  static String _route(String source) {
    if (_selected == CoreKind.mihomo) return source;
    final data = jsonDecode(source) as Map<String, dynamic>;
    final rawProxies = data['proxies'];
    final selected = data['selected'];
    if (rawProxies is! List ||
        rawProxies.isEmpty ||
        rawProxies.length > 256 ||
        selected is! String ||
        selected.isEmpty) {
      throw const FormatException('sing-box 节点配置无效，请检查节点列表与选中项。');
    }
    final byName = <String, Map<String, dynamic>>{};
    final next = <String, String>{};
    for (final item in rawProxies) {
      if (item is! Map) {
        throw const FormatException('sing-box 节点格式无效。');
      }
      final node = item.cast<String, dynamic>();
      final name = node['name'];
      if (name is! String || name.trim().isEmpty || byName.containsKey(name)) {
        throw const FormatException('sing-box 节点名称无效或重复。');
      }
      _validateSingNode(node);
      byName[name] = node;
      final detour = node['dialer-proxy'];
      if (detour is String && detour.isNotEmpty) {
        next[name] = detour;
      }
    }
    for (final start in byName.keys) {
      String? cur = start;
      var depth = 0;
      while (cur != null && cur.isNotEmpty) {
        if (depth >= 8 || !byName.containsKey(cur)) {
          throw const FormatException('sing-box 前置代理不存在、存在循环或超过 8 跳。');
        }
        cur = next[cur];
        depth++;
      }
    }
    if (!byName.containsKey(selected)) {
      throw const FormatException('sing-box 选中的节点不存在。');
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
