part of 'config_adapter.dart';

String? _firstNonEmpty(Map<String, Object?> r, List<String> keys) {
  for (final k in keys) {
    final v = r[k]?.toString().trim();
    if (v != null && v.isNotEmpty) return v;
  }
  return null;
}

List<String>? _stringList(Object? value) {
  if (value is List) {
    final items = value
        .map((e) => e?.toString().trim() ?? '')
        .where((e) => e.isNotEmpty)
        .toList();
    return items.isEmpty ? null : items;
  }
  return null;
}

Map<String, String>? _stringMap(Object? value) {
  if (value is Map) {
    final out = <String, String>{};
    for (final entry in value.entries) {
      final k = entry.key.toString().trim();
      final v = entry.value?.toString().trim() ?? '';
      if (k.isNotEmpty && v.isNotEmpty) out[k] = v;
    }
    return out.isEmpty ? null : out;
  }
  return null;
}

Map<String, Object?>? _buildSingBoxTls(
  Map<String, Object?> r, {
  required bool forceEnabled,
}) {
  // Clash `fingerprint` is a server TLS cert SHA-256 pin (NOT uTLS).
  // Refuse conversion rather than stripping cert pinning or emitting invalid uTLS.
  if (r['fingerprint'] != null && r['fingerprint'].toString().trim().isNotEmpty) {
    return null;
  }
  final realityOpts = r['reality-opts'] is Map
      ? (r['reality-opts'] as Map).cast<String, Object?>()
      : null;
  final enabled = forceEnabled || r['tls'] == true || realityOpts != null;
  if (!enabled) return null;

  final sni = _firstNonEmpty(r, const ['sni', 'servername']);
  final alpn = _stringList(r['alpn']);
  final fp = _firstNonEmpty(r, const ['client-fingerprint']);

  final tls = <String, Object?>{
    'enabled': true,
    'server_name': ?sni,
    if (r['skip-cert-verify'] == true) 'insecure': true,
    'alpn': ?alpn,
  };

  if (realityOpts != null) {
    final pubKey = _firstNonEmpty(realityOpts, const ['public-key', 'publicKey']);
    if (pubKey == null) return null;
    final shortId = _firstNonEmpty(realityOpts, const ['short-id', 'shortId']) ?? '';
    tls['utls'] = {'enabled': true, 'fingerprint': fp ?? 'chrome'};
    tls['reality'] = {
      'enabled': true,
      'public_key': pubKey,
      if (shortId.isNotEmpty) 'short_id': shortId,
    };
  } else if (fp != null) {
    tls['utls'] = {'enabled': true, 'fingerprint': fp};
  }
  return tls;
}

/// Returns (valid: false, transport: null) if an unsupported transport is requested.
({bool valid, Map<String, Object?>? transport}) _buildSingBoxTransport(
  Map<String, Object?> r,
) {
  final net = r['network']?.toString().trim().toLowerCase() ?? 'tcp';
  if (net.isEmpty || net == 'tcp' || net == 'raw') {
    return (valid: true, transport: null);
  }
  if (net == 'ws') {
    final opts = r['ws-opts'] is Map
        ? (r['ws-opts'] as Map).cast<String, Object?>()
        : const <String, Object?>{};
    final path = opts['path']?.toString().trim() ?? '/';
    final headers = _stringMap(opts['headers']);
    return (
      valid: true,
      transport: {
        'type': 'ws',
        'path': path.isEmpty ? '/' : path,
        'headers': ?headers,
      },
    );
  }
  if (net == 'grpc') {
    final opts = r['grpc-opts'] is Map
        ? (r['grpc-opts'] as Map).cast<String, Object?>()
        : const <String, Object?>{};
    final svc = _firstNonEmpty(opts, const ['grpc-service-name', 'service-name']);
    return (
      valid: true,
      transport: {
        'type': 'grpc',
        'service_name': ?svc,
      },
    );
  }
  if (net == 'httpupgrade') {
    final opts = r['ws-opts'] is Map
        ? (r['ws-opts'] as Map).cast<String, Object?>()
        : const <String, Object?>{};
    final path = opts['path']?.toString().trim() ?? '/';
    final headers = _stringMap(opts['headers']);
    final host = headers?['Host'] ?? headers?['host'];
    return (
      valid: true,
      transport: {
        'type': 'httpupgrade',
        'path': path.isEmpty ? '/' : path,
        if (host != null && host.isNotEmpty) 'host': host,
      },
    );
  }
  if (net == 'h2' || net == 'http') {
    final opts = (r['h2-opts'] ?? r['http-opts']) is Map
        ? ((r['h2-opts'] ?? r['http-opts']) as Map).cast<String, Object?>()
        : const <String, Object?>{};
    final path = opts['path'] is List
        ? ((opts['path'] as List).isNotEmpty ? (opts['path'] as List).first.toString() : '/')
        : (opts['path']?.toString().trim() ?? '/');
    final host = _stringList(opts['host']);
    return (
      valid: true,
      transport: {
        'type': 'http',
        'path': path.isEmpty ? '/' : path,
        'host': ?host,
      },
    );
  }
  return (valid: false, transport: null);
}

bool _invalidProxyOptions(UnifiedProxyNode node) {
  if (!const {'http', 'socks5'}.contains(node.type)) return false;
  final r = node.raw;
  return (r['username'] == null) != (r['password'] == null) ||
      r['skip-cert-verify'] == true ||
      r.containsKey('headers') ||
      r.containsKey('reality-opts') ||
      (r.containsKey('tls') && r['tls'] is! bool);
}

Map<String, Object?>? _translateNodeToSingBox(UnifiedProxyNode node) {
  final r = node.raw;
  if (_invalidProxyOptions(node)) return null;

  switch (node.type) {
    case 'http':
      final tls = _buildSingBoxTls(r, forceEnabled: false);
      if (r['tls'] == true && tls == null) return null;
      return {
        'type': 'http',
        'tag': node.name,
        'server': node.server,
        'server_port': node.port,
        if (r['username'] != null) 'username': r['username'].toString(),
        if (r['password'] != null) 'password': r['password'].toString(),
        'tls': ?tls,
      };
    case 'socks5':
      if (r['tls'] == true) return null;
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
      if (r['plugin'] != null && r['plugin'].toString().trim().isNotEmpty) {
        return null;
      }
      final cipher = r['cipher']?.toString().trim() ?? '';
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
      final uuid = r['uuid']?.toString().trim() ?? '';
      if (uuid.isEmpty) return null;
      final tx = _buildSingBoxTransport(r);
      if (!tx.valid) return null;
      final tls = _buildSingBoxTls(r, forceEnabled: false);
      if ((r['tls'] == true || r['reality-opts'] != null) && tls == null) {
        return null;
      }
      final alterRaw = r['alterId'];
      final alterId = alterRaw is int ? alterRaw : int.tryParse('$alterRaw') ?? 0;
      return {
        'type': 'vmess',
        'tag': node.name,
        'server': node.server,
        'server_port': node.port,
        'uuid': uuid,
        'security': r['cipher']?.toString().trim() ?? 'auto',
        'alter_id': alterId,
        'tls': ?tls,
        'transport': ?tx.transport,
      };
    case 'vless':
      final uuid = r['uuid']?.toString().trim() ?? '';
      if (uuid.isEmpty) return null;
      final tx = _buildSingBoxTransport(r);
      if (!tx.valid) return null;
      final tls = _buildSingBoxTls(r, forceEnabled: false);
      if ((r['tls'] == true || r['reality-opts'] != null) && tls == null) {
        return null;
      }
      final flow = r['flow']?.toString().trim();
      return {
        'type': 'vless',
        'tag': node.name,
        'server': node.server,
        'server_port': node.port,
        'uuid': uuid,
        if (flow != null && flow.isNotEmpty) 'flow': flow,
        'tls': ?tls,
        'transport': ?tx.transport,
      };
    case 'trojan':
      final password = r['password']?.toString() ?? '';
      if (password.isEmpty) return null;
      final tx = _buildSingBoxTransport(r);
      if (!tx.valid) return null;
      final tls = _buildSingBoxTls(r, forceEnabled: true);
      if (tls == null) return null;
      return {
        'type': 'trojan',
        'tag': node.name,
        'server': node.server,
        'server_port': node.port,
        'password': password,
        'tls': tls,
        'transport': ?tx.transport,
      };
    case 'hysteria2':
      final password = r['password']?.toString() ?? '';
      if (password.isEmpty) return null;
      final tls = _buildSingBoxTls(r, forceEnabled: true);
      if (tls == null) return null;
      final obfsType = r['obfs']?.toString().trim();
      final obfsPw = r['obfs-password']?.toString();
      return {
        'type': 'hysteria2',
        'tag': node.name,
        'server': node.server,
        'server_port': node.port,
        'password': password,
        if (obfsType != null && obfsType.isNotEmpty && obfsPw != null && obfsPw.isNotEmpty)
          'obfs': {'type': obfsType, 'password': obfsPw},
        'tls': tls,
      };
    case 'tuic':
      final uuid = r['uuid']?.toString().trim() ?? '';
      final password = r['password']?.toString() ?? '';
      if (uuid.isEmpty) return null;
      final tls = _buildSingBoxTls(r, forceEnabled: true);
      if (tls == null) return null;
      final cc = _firstNonEmpty(r, const ['congestion-controller', 'congestion_control']);
      final relay = _firstNonEmpty(r, const ['udp-relay-mode', 'udp_relay_mode']);
      return {
        'type': 'tuic',
        'tag': node.name,
        'server': node.server,
        'server_port': node.port,
        'uuid': uuid,
        if (password.isNotEmpty) 'password': password,
        'congestion_control': ?cc,
        'udp_relay_mode': ?relay,
        'tls': tls,
      };
    default:
      return null;
  }
}

Map<String, Object?>? _buildXrayStreamSettings(
  Map<String, Object?> r, {
  required bool forceTls,
}) {
  // Clash `fingerprint` is a server TLS cert SHA-256 pin (NOT uTLS).
  if (r['fingerprint'] != null && r['fingerprint'].toString().trim().isNotEmpty) {
    return null;
  }
  final net = r['network']?.toString().trim().toLowerCase() ?? 'tcp';
  final realityOpts = r['reality-opts'] is Map
      ? (r['reality-opts'] as Map).cast<String, Object?>()
      : null;
  final useTls = forceTls || r['tls'] == true;

  final stream = <String, Object?>{};
  if (net.isEmpty || net == 'tcp' || net == 'raw') {
    stream['network'] = 'tcp';
  } else if (net == 'ws') {
    final opts = r['ws-opts'] is Map
        ? (r['ws-opts'] as Map).cast<String, Object?>()
        : const <String, Object?>{};
    final path = opts['path']?.toString().trim() ?? '/';
    final headers = _stringMap(opts['headers']);
    stream['network'] = 'ws';
    stream['wsSettings'] = {
      'path': path.isEmpty ? '/' : path,
      'headers': ?headers,
    };
  } else if (net == 'grpc') {
    final opts = r['grpc-opts'] is Map
        ? (r['grpc-opts'] as Map).cast<String, Object?>()
        : const <String, Object?>{};
    final svc = _firstNonEmpty(opts, const ['grpc-service-name', 'service-name']) ?? '';
    stream['network'] = 'grpc';
    stream['grpcSettings'] = {'serviceName': svc};
  } else if (net == 'httpupgrade') {
    final opts = r['ws-opts'] is Map
        ? (r['ws-opts'] as Map).cast<String, Object?>()
        : const <String, Object?>{};
    final path = opts['path']?.toString().trim() ?? '/';
    final headers = _stringMap(opts['headers']);
    final host = headers?['Host'] ?? headers?['host'];
    stream['network'] = 'httpupgrade';
    stream['httpupgradeSettings'] = {
      'path': path.isEmpty ? '/' : path,
      if (host != null && host.isNotEmpty) 'host': host,
    };
  } else if (net == 'xhttp' || net == 'splithttp') {
    final opts = (r['xhttp-opts'] ?? r['splithttp-opts'] ?? r['ws-opts']) is Map
        ? ((r['xhttp-opts'] ?? r['splithttp-opts'] ?? r['ws-opts']) as Map)
            .cast<String, Object?>()
        : const <String, Object?>{};
    final path = opts['path']?.toString().trim() ?? '/';
    final host = opts['host']?.toString().trim();
    stream['network'] = 'xhttp';
    stream['xhttpSettings'] = {
      'path': path.isEmpty ? '/' : path,
      if (host != null && host.isNotEmpty) 'host': host,
    };
  } else {
    return null;
  }

  final sni = _firstNonEmpty(r, const ['sni', 'servername']);
  final alpn = _stringList(r['alpn']);
  final fp = _firstNonEmpty(r, const ['client-fingerprint']);

  if (realityOpts != null) {
    final pubKey = _firstNonEmpty(realityOpts, const ['public-key', 'publicKey']);
    if (pubKey == null) return null;
    final shortId = _firstNonEmpty(realityOpts, const ['short-id', 'shortId']) ?? '';
    stream['security'] = 'reality';
    stream['realitySettings'] = {
      'serverName': ?sni,
      'fingerprint': fp ?? 'chrome',
      'publicKey': pubKey,
      'shortId': shortId,
    };
  } else if (useTls) {
    stream['security'] = 'tls';
    stream['tlsSettings'] = {
      'serverName': ?sni,
      if (r['skip-cert-verify'] == true) 'allowInsecure': true,
      'alpn': ?alpn,
      'fingerprint': ?fp,
    };
  } else {
    stream['security'] = 'none';
  }
  return stream;
}

Map<String, Object?>? _translateNodeToXray(UnifiedProxyNode node) {
  final r = node.raw;
  if (_invalidProxyOptions(node)) return null;

  switch (node.type) {
    case 'http':
      final stream = _buildXrayStreamSettings(r, forceTls: false);
      if (stream == null || stream['network'] != 'tcp') return null;
      return {
        'tag': node.name,
        'protocol': 'http',
        if (r['tls'] == true) 'streamSettings': stream,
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
      if (r['tls'] == true) return null;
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
      if (r['plugin'] != null && r['plugin'].toString().trim().isNotEmpty) {
        return null;
      }
      final cipher = r['cipher']?.toString().trim() ?? '';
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
      final uuid = r['uuid']?.toString().trim() ?? '';
      if (uuid.isEmpty) return null;
      final stream = _buildXrayStreamSettings(r, forceTls: false);
      if (stream == null) return null;
      return {
        'tag': node.name,
        'protocol': 'vmess',
        'settings': {
          'vnext': [
            {
              'address': node.server,
              'port': node.port,
              'users': [
                {'id': uuid, 'security': r['cipher']?.toString().trim() ?? 'auto'},
              ],
            },
          ],
        },
        'streamSettings': stream,
      };
    case 'vless':
      final uuid = r['uuid']?.toString().trim() ?? '';
      if (uuid.isEmpty) return null;
      final stream = _buildXrayStreamSettings(r, forceTls: false);
      if (stream == null) return null;
      final flow = r['flow']?.toString().trim();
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
                  if (flow != null && flow.isNotEmpty) 'flow': flow,
                },
              ],
            },
          ],
        },
        'streamSettings': stream,
      };
    case 'trojan':
      final password = r['password']?.toString() ?? '';
      if (password.isEmpty) return null;
      final stream = _buildXrayStreamSettings(r, forceTls: true);
      if (stream == null) return null;
      return {
        'tag': node.name,
        'protocol': 'trojan',
        'settings': {
          'servers': [
            {'address': node.server, 'port': node.port, 'password': password},
          ],
        },
        'streamSettings': stream,
      };
    default:
      // Hysteria2 / TUIC etc. are honestly skipped and reported for Xray-core.
      return null;
  }
}
