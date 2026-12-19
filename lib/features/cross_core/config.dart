part of 'session.dart';

/// Each backend exposes one authenticated HTTP inlet. Only the final inlet
/// is shown to the user. Every intermediate inlet is the next hop's dialer.
class LocalEndpoint {
  final int port;
  final String _password;
  String get credentials => 'vyn:$_password';
  LocalEndpoint(this.port) : _password = _random();
  static String _random() {
    final random = Random.secure();
    return base64Url.encode(List.generate(24, (_) => random.nextInt(256)));
  }

  Map<String, dynamic> get _bridge => {
    'type': 'http',
    'name': 'previous',
    'server': _host,
    'port': port,
    'username': 'vyn',
    'password': _password,
  };
}

String _config(
  CoreKind kind,
  Map<String, dynamic> node,
  LocalEndpoint current,
  LocalEndpoint? previous,
) {
  final profile = {
    'port': current.port,
    'allow-lan': false,
    'bind-address': _host,
    'authentication': [current.credentials],
    'mode': 'rule',
    'ipv6': false,
    'log-level': 'silent',
    'profile': {'store-selected': false},
    'proxies': [
      {
        ...node,
        'name': 'hop',
        if (previous != null) 'dialer-proxy': 'previous',
      },
      if (previous != null) previous._bridge,
    ],
    'rules': ['MATCH,hop'],
  };
  if (kind.isMihomoFamily) return jsonEncode(profile);
  final yaml = YamlSafeSerializer.encode(profile);
  final sing = kind == CoreKind.singBox;
  final converted = sing
      ? UnifiedConfigAdapter.translateToSingBox(yaml)
      : UnifiedConfigAdapter.translateToXray(yaml);
  if (!converted.success || converted.unsupportedNodes.isNotEmpty) {
    throw FormatException('${kind.displayName} 无法完整转换当前节点。');
  }
  final json = jsonDecode(converted.outputContent!) as Map<String, dynamic>;
  final byTag = {
    for (final ob in (json['outbounds'] as List).cast<Map<String, dynamic>>())
      ob['tag']: ob,
  };
  final hop = byTag['hop'];
  final stream = hop?['streamSettings'] as Map<String, dynamic>?;
  final sockopt = stream?['sockopt'] as Map<String, dynamic>?;
  if (hop == null ||
      (previous != null &&
          (byTag['previous'] == null ||
              (sing ? hop['detour'] : sockopt?['dialerProxy']) !=
                  'previous'))) {
    throw const FormatException('缺少上一跳引用，已阻止启动。');
  }
  // Do not carry over any built-in direct fallback, system DNS or secondary inlet.
  return jsonEncode({
    'log': sing ? {'disabled': true} : {'loglevel': 'none'},
    'inbounds': [_inbound(sing, current)],
    'outbounds': [hop, if (previous != null) byTag['previous']],
    if (sing) 'route': {'final': 'hop'},
  });
}

Map<String, dynamic> _inbound(bool sing, LocalEndpoint endpoint) {
  if (sing) {
    return {
      'type': 'http',
      'listen': _host,
      'listen_port': endpoint.port,
      'users': [
        {'username': 'vyn', 'password': endpoint._password},
      ],
    };
  }
  return {
    'protocol': 'http',
    'listen': _host,
    'port': endpoint.port,
    'settings': {
      'accounts': [
        {'user': 'vyn', 'pass': endpoint._password},
      ],
    },
  };
}

void _validateNode(Map<String, dynamic> node) {
  const fields = {
    'name',
    'server',
    'port',
    'type',
    'username',
    'password',
    'tls',
    'sni',
    'udp',
    'skip-cert-verify',
  };
  final server = node['server'];
  final ip = server is String ? InternetAddress.tryParse(server) : null;
  final port = node['port'];
  if (ip == null ||
      ip.type != InternetAddressType.IPv4 ||
      ip.address != server ||
      ip.rawAddress.first == 0 ||
      ip.rawAddress.first >= 224 ||
      port is! int ||
      port < 1 ||
      port > 65535) {
    throw const FormatException('跨内核节点需填写有效 IPv4 地址和端口，避免本机解析域名。');
  }
  if (!{'socks5', 'http'}.contains(node['type']) ||
      node.keys.any((key) => !fields.contains(key)) ||
      (node['skip-cert-verify'] ?? false) != false ||
      (node['tls'] ?? false) is! bool ||
      (node['tls'] == true && node['type'] != 'http') ||
      (node.containsKey('sni') &&
          (node['tls'] != true || node['sni'] is! String))) {
    throw const FormatException('仅支持无额外中转和扩展参数的 SOCKS5、HTTP、HTTPS，必须校验证书。');
  }
  final user = node['username'], password = node['password'];
  if (user == null && password == null) return;
  if (user is! String ||
      password is! String ||
      user.isEmpty ||
      password.isEmpty ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(user + password) ||
      (node['type'] == 'http' && user.contains(':')) ||
      utf8.encode(user).length > 255 ||
      utf8.encode(password).length > 255) {
    throw const FormatException('节点认证信息不完整或不符合协议要求。');
  }
}
