part of 'config_adapter.dart';

Map<String, Object?>? _translateNodeToSingBox(UnifiedProxyNode node) {
    final r = node.raw;
    switch (node.type) {
      case 'http':
        return {
          'type': 'http',
          'tag': node.name,
          'server': node.server,
          'server_port': node.port,
          if (r['username'] != null) 'username': r['username'].toString(),
          if (r['password'] != null) 'password': r['password'].toString(),
          if (r['tls'] == true)
            'tls': {
              'enabled': true,
              if (r['sni'] != null) 'server_name': r['sni'].toString(),
              if (r['skip-cert-verify'] == true) 'insecure': true,
            },
        };
      case 'socks5':
        return {
          'type': 'socks',
          'tag': node.name,
          'server': node.server,
          'server_port': node.port,
          'version': '5',
          if (r['username'] != null) 'username': r['username'].toString(),
          if (r['password'] != null) 'password': r['password'].toString(),
        };
      case 'ss':
        final cipher = r['cipher']?.toString() ?? '';
        final password = r['password']?.toString() ?? '';
        if (cipher.isEmpty || password.isEmpty) return null;
        return {
          'type': 'shadowsocks',
          'tag': node.name,
          'server': node.server,
          'server_port': node.port,
          'method': cipher,
          'password': password,
        };
      case 'vmess':
        final uuid = r['uuid']?.toString() ?? '';
        if (uuid.isEmpty) return null;
        return {
          'type': 'vmess',
          'tag': node.name,
          'server': node.server,
          'server_port': node.port,
          'uuid': uuid,
          'security': r['cipher']?.toString() ?? 'auto',
          'alter_id': (r['alterId'] as num?)?.toInt() ?? 0,
          if (r['tls'] == true)
            'tls': {
              'enabled': true,
              if (r['servername'] != null || r['sni'] != null)
                'server_name': (r['servername'] ?? r['sni']).toString(),
              if (r['skip-cert-verify'] == true) 'insecure': true,
            },
        };
      case 'vless':
        final uuid = r['uuid']?.toString() ?? '';
        if (uuid.isEmpty) return null;
        return {
          'type': 'vless',
          'tag': node.name,
          'server': node.server,
          'server_port': node.port,
          'uuid': uuid,
          if (r['flow'] != null && r['flow'].toString().isNotEmpty)
            'flow': r['flow'].toString(),
          if (r['tls'] == true)
            'tls': {
              'enabled': true,
              if (r['servername'] != null || r['sni'] != null)
                'server_name': (r['servername'] ?? r['sni']).toString(),
              if (r['skip-cert-verify'] == true) 'insecure': true,
            },
        };
      case 'trojan':
        final password = r['password']?.toString() ?? '';
        if (password.isEmpty) return null;
        return {
          'type': 'trojan',
          'tag': node.name,
          'server': node.server,
          'server_port': node.port,
          'password': password,
          'tls': {
            'enabled': true,
            if (r['sni'] != null) 'server_name': r['sni'].toString(),
            if (r['skip-cert-verify'] == true) 'insecure': true,
          },
        };
      case 'hysteria2':
        final password = r['password']?.toString() ?? '';
        if (password.isEmpty) return null;
        return {
          'type': 'hysteria2',
          'tag': node.name,
          'server': node.server,
          'server_port': node.port,
          'password': password,
          'tls': {
            'enabled': true,
            if (r['sni'] != null) 'server_name': r['sni'].toString(),
            if (r['skip-cert-verify'] == true) 'insecure': true,
          },
        };
      default:
        return null;
    }
  }

Map<String, Object?>? _translateNodeToXray(UnifiedProxyNode node) {
    final r = node.raw;
    switch (node.type) {
      case 'http':
        return {
          'tag': node.name,
          'protocol': 'http',
          'settings': {
            'servers': [
              {
                'address': node.server,
                'port': node.port,
                if (r['username'] != null && r['password'] != null)
                  'users': [
                    {
                      'user': r['username'].toString(),
                      'pass': r['password'].toString(),
                    },
                  ],
              },
            ],
          },
        };
      case 'socks5':
        return {
          'tag': node.name,
          'protocol': 'socks',
          'settings': {
            'servers': [
              {
                'address': node.server,
                'port': node.port,
                if (r['username'] != null && r['password'] != null)
                  'users': [
                    {
                      'user': r['username'].toString(),
                      'pass': r['password'].toString(),
                    },
                  ],
              },
            ],
          },
        };
      case 'ss':
        final cipher = r['cipher']?.toString() ?? '';
        final password = r['password']?.toString() ?? '';
        if (cipher.isEmpty || password.isEmpty) return null;
        return {
          'tag': node.name,
          'protocol': 'shadowsocks',
          'settings': {
            'servers': [
              {
                'address': node.server,
                'port': node.port,
                'method': cipher,
                'password': password,
              },
            ],
          },
        };
      case 'vmess':
        final uuid = r['uuid']?.toString() ?? '';
        if (uuid.isEmpty) return null;
        return {
          'tag': node.name,
          'protocol': 'vmess',
          'settings': {
            'vnext': [
              {
                'address': node.server,
                'port': node.port,
                'users': [
                  {
                    'id': uuid,
                    'security': r['cipher']?.toString() ?? 'auto',
                  },
                ],
              },
            ],
          },
        };
      case 'vless':
        final uuid = r['uuid']?.toString() ?? '';
        if (uuid.isEmpty) return null;
        return {
          'tag': node.name,
          'protocol': 'vless',
          'settings': {
            'vnext': [
              {
                'address': node.server,
                'port': node.port,
                'users': [
                  {
                    'id': uuid,
                    'encryption': 'none',
                    if (r['flow'] != null && r['flow'].toString().isNotEmpty)
                      'flow': r['flow'].toString(),
                  },
                ],
              },
            ],
          },
        };
      case 'trojan':
        final password = r['password']?.toString() ?? '';
        if (password.isEmpty) return null;
        return {
          'tag': node.name,
          'protocol': 'trojan',
          'settings': {
            'servers': [
              {
                'address': node.server,
                'port': node.port,
                'password': password,
              },
            ],
          },
        };
      default:
        // Hysteria2 / TUIC etc. are honestly reported as unsupported by Xray-core.
        return null;
    }
  }

Map<String, Object?> _yamlMapToPlainMap(YamlMap map) {
    final out = <String, Object?>{};
    for (final entry in map.entries) {
      final k = entry.key.toString();
      final v = entry.value;
      if (v is YamlMap) {
        out[k] = _yamlMapToPlainMap(v);
      } else if (v is YamlList) {
        out[k] = v.toList();
      } else {
        out[k] = v;
      }
    }
    return out;
  }
