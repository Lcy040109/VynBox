import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:yaml/yaml.dart';

/// Detected subscription/profile input format.
enum SubscriptionFormat {
  clashYaml,
  v2rayBase64,
  uriList,
  singBoxJson,
  xrayJson,
  encryptedAge,
  unknown,
}

/// Result of normalizing an arbitrary subscription payload into Clash/Mihomo YAML.
@immutable
class SubscriptionConversionResult {
  final SubscriptionFormat format;
  final bool converted;
  final String outputContent;
  final int nodeCount;
  final List<String> skippedItems;

  const SubscriptionConversionResult({
    required this.format,
    required this.converted,
    required this.outputContent,
    this.nodeCount = 0,
    this.skippedItems = const [],
  });
}

/// Universal multi-format subscription detector and converter.
///
/// Converts V2Ray/Base64 share-link subscriptions, plain URI lists, sing-box JSON,
/// and Xray/V2Ray JSON into clean Clash/Mihomo YAML so Bettbox's native profile
/// system and all four VynBox cores (Mihomo, Smart, sing-box, Xray-core) can
/// import and run them seamlessly.
class SubscriptionConverter {
  static const _proxySchemes = [
    'vmess://',
    'vless://',
    'trojan://',
    'ss://',
    'hysteria2://',
    'hy2://',
    'tuic://',
    'socks5://',
    'socks://',
  ];

  static const _reservedNames = {'DIRECT', 'REJECT', 'REJECT-DROP', 'BLOCK'};

  /// Returns true if [text] is direct profile/node content (URI share links,
  /// Base64 subscription text, sing-box/Xray JSON, or Clash YAML) rather than
  /// a single remote HTTP(S) subscription URL.
  static bool isDirectImportableContent(String text) {
    final trimmed = _stripBom(text).trim();
    if (trimmed.isEmpty) return false;
    final lower = trimmed.toLowerCase();
    // Single-line http(s) URL should continue using remote URL download.
    if (!trimmed.contains('\n') &&
        (lower.startsWith('http://') || lower.startsWith('https://'))) {
      return false;
    }
    if (_proxySchemes.any(lower.startsWith)) return true;
    if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
      final res = normalizeToClashYaml(trimmed);
      return res.converted || res.format == SubscriptionFormat.clashYaml;
    }
    final res = normalizeToClashYaml(trimmed);
    return res.converted || res.format == SubscriptionFormat.clashYaml;
  }

  /// Decompresses optional gzip/deflate bytes and normalizes non-Clash formats
  /// into clean Clash/Mihomo YAML. Clash YAML and age-encrypted files pass
  /// through untouched (`converted == false`).
  static SubscriptionConversionResult normalizeBytes(
    Uint8List rawBytes, {
    List<String>? encodings,
  }) {
    final bytes = _maybeDecompress(rawBytes, encodings);
    String text;
    try {
      text = utf8.decode(bytes, allowMalformed: false);
    } catch (_) {
      return SubscriptionConversionResult(
        format: SubscriptionFormat.unknown,
        converted: false,
        outputContent: '',
      );
    }
    return normalizeToClashYaml(text);
  }

  /// Auto-detects format and converts supported non-Clash formats into clean
  /// Clash/Mihomo YAML.
  static SubscriptionConversionResult normalizeToClashYaml(String raw) {
    final text = _stripBom(raw).trim();
    if (text.isEmpty) {
      return SubscriptionConversionResult(
        format: SubscriptionFormat.unknown,
        converted: false,
        outputContent: raw,
      );
    }

    // Age-encrypted Clash profile: leave untouched for Go core decryption.
    if (text.startsWith('age-encryption.org/')) {
      return SubscriptionConversionResult(
        format: SubscriptionFormat.encryptedAge,
        converted: false,
        outputContent: raw,
      );
    }

    // 1) JSON object: distinguish sing-box JSON, Xray/V2Ray JSON, or Clash JSON.
    if (text.startsWith('{')) {
      final jsonResult = _tryConvertJson(text);
      if (jsonResult != null) return jsonResult;
    }

    // 2) Existing Clash/Mihomo YAML passthrough.
    if (_looksLikeClashYaml(text)) {
      return SubscriptionConversionResult(
        format: SubscriptionFormat.clashYaml,
        converted: false,
        outputContent: raw,
      );
    }

    // 3) Plain-text URI list (one or more share links).
    final directLines = _extractUriLines(text);
    if (directLines.isNotEmpty) {
      final converted = _buildClashFromUris(
        directLines,
        SubscriptionFormat.uriList,
      );
      if (converted != null) return converted;
    }

    // 4) Base64-encoded V2Ray / multi-protocol URI list.
    final decoded = _tryDecodeBase64Text(text);
    if (decoded != null) {
      if (_looksLikeClashYaml(decoded)) {
        return SubscriptionConversionResult(
          format: SubscriptionFormat.clashYaml,
          converted: true,
          outputContent: decoded,
        );
      }
      if (decoded.trimLeft().startsWith('{')) {
        final jsonRes = _tryConvertJson(decoded.trim());
        if (jsonRes != null) return jsonRes;
      }
      final b64Lines = _extractUriLines(decoded);
      if (b64Lines.isNotEmpty) {
        final converted = _buildClashFromUris(
          b64Lines,
          SubscriptionFormat.v2rayBase64,
        );
        if (converted != null) return converted;
      }
    }

    return SubscriptionConversionResult(
      format: SubscriptionFormat.unknown,
      converted: false,
      outputContent: raw,
    );
  }

  static String _stripBom(String s) =>
      s.startsWith('\uFEFF') ? s.substring(1) : s;

  static Uint8List _maybeDecompress(
    Uint8List raw,
    List<String>? encodings,
  ) {
    if (raw.length < 2) return raw;
    final joined = (encodings ?? const []).join(',').toLowerCase();
    final isGzipMagic = raw[0] == 0x1f && raw[1] == 0x8b;
    if (isGzipMagic || joined.contains('gzip')) {
      try {
        return Uint8List.fromList(gzip.decode(raw));
      } catch (_) {}
    }
    if (joined.contains('deflate')) {
      try {
        return Uint8List.fromList(zlib.decode(raw));
      } catch (_) {}
    }
    return raw;
  }

  static bool _looksLikeClashYaml(String text) {
    // Quick guard against raw URI lines or pure Base64 blobs.
    final firstLine = text.split('\n').first.trim().toLowerCase();
    if (_proxySchemes.any(firstLine.startsWith)) return false;
    if (!text.contains(':')) return false;
    try {
      final doc = loadYaml(text);
      if (doc is! YamlMap) return false;
      return doc.containsKey('proxies') ||
          doc.containsKey('proxy-providers') ||
          doc.containsKey('proxy-groups') ||
          doc.containsKey('rules');
    } catch (_) {
      return false;
    }
  }

  static SubscriptionConversionResult? _tryConvertJson(String text) {
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;
    final map = decoded.cast<String, Object?>();

    // Clash JSON config (valid YAML already).
    if (map.containsKey('proxies') ||
        map.containsKey('proxy-groups') ||
        map.containsKey('proxy-providers')) {
      return SubscriptionConversionResult(
        format: SubscriptionFormat.clashYaml,
        converted: false,
        outputContent: text,
      );
    }

    final outbounds = map['outbounds'];
    if (outbounds is! List || outbounds.isEmpty) return null;

    final isXray = outbounds.any(
      (o) => o is Map && o.containsKey('protocol') && !o.containsKey('type'),
    );
    final isSingBox = outbounds.any(
      (o) => o is Map && o.containsKey('type') && !o.containsKey('protocol'),
    );

    if (isSingBox) {
      return _convertSingBoxJson(map, outbounds);
    }
    if (isXray) {
      return _convertXrayJson(map, outbounds);
    }
    return null;
  }

  static SubscriptionConversionResult? _convertSingBoxJson(
    Map<String, Object?> root,
    List<Object?> outbounds,
  ) {
    final proxies = <Map<String, Object?>>[];
    final skipped = <String>[];
    final usedNames = <String>{};

    for (final raw in outbounds) {
      if (raw is! Map) continue;
      final ob = raw.cast<String, Object?>();
      final type = ob['type']?.toString().trim().toLowerCase() ?? '';
      if (const {
        'direct',
        'block',
        'dns',
        'selector',
        'urltest',
      }.contains(type)) {
        continue;
      }
      final tag = _uniqueName(
        ob['tag']?.toString().trim() ?? '$type-node',
        usedNames,
      );
      final converted = _singBoxOutboundToClash(ob, tag, type);
      if (converted != null) {
        proxies.add(converted);
      } else {
        skipped.add('$tag ($type)');
      }
    }

    if (proxies.isEmpty) return null;
    final yaml = _renderClashYaml(proxies);
    return SubscriptionConversionResult(
      format: SubscriptionFormat.singBoxJson,
      converted: true,
      outputContent: yaml,
      nodeCount: proxies.length,
      skippedItems: List.unmodifiable(skipped),
    );
  }

  static Map<String, Object?>? _singBoxOutboundToClash(
    Map<String, Object?> ob,
    String name,
    String type,
  ) {
    final server = ob['server']?.toString().trim() ?? '';
    final port = _asInt(ob['server_port']);
    if (server.isEmpty || port == null || port <= 0 || port > 65535) {
      return null;
    }

    final tlsMap = ob['tls'] is Map
        ? (ob['tls'] as Map).cast<String, Object?>()
        : null;
    final tlsEnabled = tlsMap?['enabled'] == true;
    final sni = tlsMap?['server_name']?.toString().trim();
    final insecure = tlsMap?['insecure'] == true;
    final alpn = tlsMap?['alpn'] is List ? tlsMap!['alpn'] : null;
    final utlsMap = tlsMap?['utls'] is Map
        ? (tlsMap!['utls'] as Map).cast<String, Object?>()
        : null;
    final fp = utlsMap?['enabled'] == true
        ? utlsMap!['fingerprint']?.toString().trim()
        : null;
    final realityMap = tlsMap?['reality'] is Map
        ? (tlsMap!['reality'] as Map).cast<String, Object?>()
        : null;
    final realityOpts = realityMap?['enabled'] == true
        ? <String, Object?>{
            'public-key': realityMap!['public_key']?.toString() ?? '',
            if ((realityMap['short_id']?.toString() ?? '').isNotEmpty)
              'short-id': realityMap['short_id'].toString(),
          }
        : null;

    final tx = ob['transport'] is Map
        ? (ob['transport'] as Map).cast<String, Object?>()
        : null;
    final txType = tx?['type']?.toString().trim().toLowerCase();

    Map<String, Object?> transportFields() {
      if (txType == 'ws') {
        final path = tx?['path']?.toString() ?? '/';
        final headers = tx?['headers'] is Map ? tx!['headers'] : null;
        return {
          'network': 'ws',
          'ws-opts': {'path': path, 'headers': ?headers},
        };
      }
      if (txType == 'grpc') {
        final svc = tx?['service_name']?.toString() ?? '';
        return {
          'network': 'grpc',
          'grpc-opts': {'grpc-service-name': svc},
        };
      }
      if (txType == 'httpupgrade') {
        final path = tx?['path']?.toString() ?? '/';
        final host = tx?['host']?.toString().trim();
        return {
          'network': 'httpupgrade',
          'ws-opts': {
            'path': path,
            if (host != null && host.isNotEmpty) 'headers': {'Host': host},
          },
        };
      }
      if (txType == 'http') {
        final path = tx?['path']?.toString() ?? '/';
        final host = tx?['host'];
        return {
          'network': 'h2',
          'h2-opts': {'path': path, 'host': ?host},
        };
      }
      return const {};
    }

    switch (type) {
      case 'shadowsocks':
        final method = ob['method']?.toString().trim() ?? '';
        final password = ob['password']?.toString() ?? '';
        if (method.isEmpty || password.isEmpty) return null;
        return {
          'name': name,
          'type': 'ss',
          'server': server,
          'port': port,
          'cipher': method,
          'password': password,
          'udp': true,
        };
      case 'vmess':
        final uuid = ob['uuid']?.toString().trim() ?? '';
        if (uuid.isEmpty) return null;
        return {
          'name': name,
          'type': 'vmess',
          'server': server,
          'port': port,
          'uuid': uuid,
          'alterId': _asInt(ob['alter_id']) ?? 0,
          'cipher': ob['security']?.toString().trim() ?? 'auto',
          'udp': true,
          if (tlsEnabled) 'tls': true,
          if (sni != null && sni.isNotEmpty) 'servername': sni,
          if (insecure) 'skip-cert-verify': true,
          'alpn': ?alpn,
          if (fp != null && fp.isNotEmpty) 'client-fingerprint': fp,
          ...transportFields(),
        };
      case 'vless':
        final uuid = ob['uuid']?.toString().trim() ?? '';
        if (uuid.isEmpty) return null;
        final flow = ob['flow']?.toString().trim();
        return {
          'name': name,
          'type': 'vless',
          'server': server,
          'port': port,
          'uuid': uuid,
          'udp': true,
          if (flow != null && flow.isNotEmpty) 'flow': flow,
          if (tlsEnabled) 'tls': true,
          if (sni != null && sni.isNotEmpty) 'servername': sni,
          if (insecure) 'skip-cert-verify': true,
          'alpn': ?alpn,
          if (fp != null && fp.isNotEmpty) 'client-fingerprint': fp,
          'reality-opts': ?realityOpts,
          ...transportFields(),
        };
      case 'trojan':
        final password = ob['password']?.toString() ?? '';
        if (password.isEmpty) return null;
        return {
          'name': name,
          'type': 'trojan',
          'server': server,
          'port': port,
          'password': password,
          'udp': true,
          if (sni != null && sni.isNotEmpty) 'sni': sni,
          if (insecure) 'skip-cert-verify': true,
          'alpn': ?alpn,
          if (fp != null && fp.isNotEmpty) 'client-fingerprint': fp,
          ...transportFields(),
        };
      case 'hysteria2':
        final password = ob['password']?.toString() ?? '';
        if (password.isEmpty) return null;
        final obfs = ob['obfs'] is Map
            ? (ob['obfs'] as Map).cast<String, Object?>()
            : null;
        return {
          'name': name,
          'type': 'hysteria2',
          'server': server,
          'port': port,
          'password': password,
          if (sni != null && sni.isNotEmpty) 'sni': sni,
          if (insecure) 'skip-cert-verify': true,
          'alpn': ?alpn,
          if (obfs?['type'] != null) 'obfs': obfs!['type'].toString(),
          if (obfs?['password'] != null)
            'obfs-password': obfs!['password'].toString(),
        };
      case 'tuic':
        final uuid = ob['uuid']?.toString().trim() ?? '';
        if (uuid.isEmpty) return null;
        final password = ob['password']?.toString() ?? '';
        return {
          'name': name,
          'type': 'tuic',
          'server': server,
          'port': port,
          'uuid': uuid,
          if (password.isNotEmpty) 'password': password,
          if (sni != null && sni.isNotEmpty) 'sni': sni,
          if (insecure) 'skip-cert-verify': true,
          'alpn': ?alpn,
          if (ob['congestion_control'] != null)
            'congestion-controller': ob['congestion_control'].toString(),
          if (ob['udp_relay_mode'] != null)
            'udp-relay-mode': ob['udp_relay_mode'].toString(),
        };
      case 'socks':
        return {
          'name': name,
          'type': 'socks5',
          'server': server,
          'port': port,
          'udp': true,
          if (ob['username'] != null) 'username': ob['username'].toString(),
          if (ob['password'] != null) 'password': ob['password'].toString(),
        };
      case 'http':
        return {
          'name': name,
          'type': 'http',
          'server': server,
          'port': port,
          if (ob['username'] != null) 'username': ob['username'].toString(),
          if (ob['password'] != null) 'password': ob['password'].toString(),
          if (tlsEnabled) 'tls': true,
          if (sni != null && sni.isNotEmpty) 'sni': sni,
          if (insecure) 'skip-cert-verify': true,
        };
      default:
        return null;
    }
  }

  static SubscriptionConversionResult? _convertXrayJson(
    Map<String, Object?> root,
    List<Object?> outbounds,
  ) {
    final proxies = <Map<String, Object?>>[];
    final skipped = <String>[];
    final usedNames = <String>{};

    for (final raw in outbounds) {
      if (raw is! Map) continue;
      final ob = raw.cast<String, Object?>();
      final proto = ob['protocol']?.toString().trim().toLowerCase() ?? '';
      if (const {'freedom', 'blackhole', 'dns', 'loopback'}.contains(proto)) {
        continue;
      }
      final tag = _uniqueName(
        ob['tag']?.toString().trim() ?? '$proto-node',
        usedNames,
      );
      final converted = _xrayOutboundToClash(ob, tag, proto);
      if (converted != null) {
        proxies.add(converted);
      } else {
        skipped.add('$tag ($proto)');
      }
    }

    if (proxies.isEmpty) return null;
    final yaml = _renderClashYaml(proxies);
    return SubscriptionConversionResult(
      format: SubscriptionFormat.xrayJson,
      converted: true,
      outputContent: yaml,
      nodeCount: proxies.length,
      skippedItems: List.unmodifiable(skipped),
    );
  }

  static Map<String, Object?>? _xrayOutboundToClash(
    Map<String, Object?> ob,
    String name,
    String proto,
  ) {
    final settings = ob['settings'] is Map
        ? (ob['settings'] as Map).cast<String, Object?>()
        : const <String, Object?>{};
    final stream = ob['streamSettings'] is Map
        ? (ob['streamSettings'] as Map).cast<String, Object?>()
        : const <String, Object?>{};
    final security = stream['security']?.toString().trim().toLowerCase() ?? '';
    final tlsSet = stream['tlsSettings'] is Map
        ? (stream['tlsSettings'] as Map).cast<String, Object?>()
        : null;
    final realitySet = stream['realitySettings'] is Map
        ? (stream['realitySettings'] as Map).cast<String, Object?>()
        : null;

    final sni =
        (realitySet?['serverName'] ?? tlsSet?['serverName'])?.toString().trim();
    final insecure = tlsSet?['allowInsecure'] == true;
    final alpn = tlsSet?['alpn'] is List ? tlsSet!['alpn'] : null;
    final fp = (realitySet?['fingerprint'] ?? tlsSet?['fingerprint'])
        ?.toString()
        .trim();
    final realityOpts = security == 'reality' && realitySet != null
        ? <String, Object?>{
            'public-key': realitySet['publicKey']?.toString() ?? '',
            if ((realitySet['shortId']?.toString() ?? '').isNotEmpty)
              'short-id': realitySet['shortId'].toString(),
          }
        : null;

    Map<String, Object?> transportFields() {
      final net = stream['network']?.toString().trim().toLowerCase() ?? 'tcp';
      if (net == 'ws') {
        final ws = stream['wsSettings'] is Map
            ? (stream['wsSettings'] as Map).cast<String, Object?>()
            : const <String, Object?>{};
        final path = ws['path']?.toString() ?? '/';
        final headers = ws['headers'] is Map ? ws['headers'] : null;
        return {
          'network': 'ws',
          'ws-opts': {'path': path, 'headers': ?headers},
        };
      }
      if (net == 'grpc') {
        final g = stream['grpcSettings'] is Map
            ? (stream['grpcSettings'] as Map).cast<String, Object?>()
            : const <String, Object?>{};
        return {
          'network': 'grpc',
          'grpc-opts': {'grpc-service-name': g['serviceName']?.toString() ?? ''},
        };
      }
      if (net == 'httpupgrade') {
        final h = stream['httpupgradeSettings'] is Map
            ? (stream['httpupgradeSettings'] as Map).cast<String, Object?>()
            : const <String, Object?>{};
        final host = h['host']?.toString().trim();
        return {
          'network': 'httpupgrade',
          'ws-opts': {
            'path': h['path']?.toString() ?? '/',
            if (host != null && host.isNotEmpty) 'headers': {'Host': host},
          },
        };
      }
      if (net == 'xhttp' || net == 'splithttp') {
        final x = (stream['xhttpSettings'] ?? stream['splithttpSettings']) is Map
            ? ((stream['xhttpSettings'] ?? stream['splithttpSettings']) as Map)
                .cast<String, Object?>()
            : const <String, Object?>{};
        return {
          'network': 'xhttp',
          'xhttp-opts': {
            'path': x['path']?.toString() ?? '/',
            if (x['host'] != null) 'host': x['host'].toString(),
          },
        };
      }
      return const {};
    }

    switch (proto) {
      case 'vless':
      case 'vmess':
        final vnext = settings['vnext'];
        if (vnext is! List || vnext.isEmpty || vnext.first is! Map) return null;
        final srv = (vnext.first as Map).cast<String, Object?>();
        final server = srv['address']?.toString().trim() ?? '';
        final port = _asInt(srv['port']);
        final users = srv['users'];
        if (server.isEmpty ||
            port == null ||
            port <= 0 ||
            port > 65535 ||
            users is! List ||
            users.isEmpty ||
            users.first is! Map) {
          return null;
        }
        final user = (users.first as Map).cast<String, Object?>();
        final uuid = user['id']?.toString().trim() ?? '';
        if (uuid.isEmpty) return null;
        final isTls = security == 'tls' || security == 'reality';
        final flow = user['flow']?.toString().trim();
        return {
          'name': name,
          'type': proto,
          'server': server,
          'port': port,
          'uuid': uuid,
          if (proto == 'vmess') 'alterId': _asInt(user['alterId']) ?? 0,
          if (proto == 'vmess')
            'cipher': user['security']?.toString().trim() ?? 'auto',
          if (proto == 'vless' && flow != null && flow.isNotEmpty) 'flow': flow,
          'udp': true,
          if (isTls) 'tls': true,
          if (sni != null && sni.isNotEmpty) 'servername': sni,
          if (insecure) 'skip-cert-verify': true,
          'alpn': ?alpn,
          if (fp != null && fp.isNotEmpty) 'client-fingerprint': fp,
          'reality-opts': ?realityOpts,
          ...transportFields(),
        };
      case 'trojan':
        final servers = settings['servers'];
        if (servers is! List || servers.isEmpty || servers.first is! Map) {
          return null;
        }
        final srv = (servers.first as Map).cast<String, Object?>();
        final server = srv['address']?.toString().trim() ?? '';
        final port = _asInt(srv['port']);
        final password = srv['password']?.toString() ?? '';
        if (server.isEmpty ||
            port == null ||
            port <= 0 ||
            port > 65535 ||
            password.isEmpty) {
          return null;
        }
        return {
          'name': name,
          'type': 'trojan',
          'server': server,
          'port': port,
          'password': password,
          'udp': true,
          if (sni != null && sni.isNotEmpty) 'sni': sni,
          if (insecure) 'skip-cert-verify': true,
          'alpn': ?alpn,
          if (fp != null && fp.isNotEmpty) 'client-fingerprint': fp,
          ...transportFields(),
        };
      case 'shadowsocks':
        final servers = settings['servers'];
        if (servers is! List || servers.isEmpty || servers.first is! Map) {
          return null;
        }
        final srv = (servers.first as Map).cast<String, Object?>();
        final server = srv['address']?.toString().trim() ?? '';
        final port = _asInt(srv['port']);
        final method = srv['method']?.toString().trim() ?? '';
        final password = srv['password']?.toString() ?? '';
        if (server.isEmpty ||
            port == null ||
            port <= 0 ||
            port > 65535 ||
            method.isEmpty ||
            password.isEmpty) {
          return null;
        }
        return {
          'name': name,
          'type': 'ss',
          'server': server,
          'port': port,
          'cipher': method,
          'password': password,
          'udp': true,
        };
      case 'socks':
      case 'http':
        final servers = settings['servers'];
        if (servers is! List || servers.isEmpty || servers.first is! Map) {
          return null;
        }
        final srv = (servers.first as Map).cast<String, Object?>();
        final server = srv['address']?.toString().trim() ?? '';
        final port = _asInt(srv['port']);
        if (server.isEmpty || port == null || port <= 0 || port > 65535) {
          return null;
        }
        final users = srv['users'];
        final firstUser = users is List && users.isNotEmpty && users.first is Map
            ? (users.first as Map).cast<String, Object?>()
            : null;
        return {
          'name': name,
          'type': proto == 'socks' ? 'socks5' : 'http',
          'server': server,
          'port': port,
          if (proto == 'socks') 'udp': true,
          if (firstUser?['user'] != null)
            'username': firstUser!['user'].toString(),
          if (firstUser?['pass'] != null)
            'password': firstUser!['pass'].toString(),
        };
      default:
        return null;
    }
  }

  static List<String> _extractUriLines(String text) {
    final result = <String>[];
    for (final rawLine in text.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final lower = line.toLowerCase();
      if (_proxySchemes.any(lower.startsWith)) {
        result.add(line);
      }
    }
    return result;
  }

  static String? _tryDecodeBase64Text(String text, {int minLength = 16}) {
    final compact = text.replaceAll(RegExp(r'\s+'), '');
    if (compact.length < minLength) return null;
    if (!RegExp(r'^[A-Za-z0-9+/=_-]+$').hasMatch(compact)) return null;
    final normalized = compact.replaceAll('-', '+').replaceAll('_', '/');
    final rem = normalized.length % 4;
    if (rem == 1) return null;
    final padded = rem == 0 ? normalized : '$normalized${'=' * (4 - rem)}';
    try {
      final bytes = base64Decode(padded);
      return _stripBom(utf8.decode(bytes, allowMalformed: false)).trim();
    } catch (_) {
      return null;
    }
  }

  static SubscriptionConversionResult? _buildClashFromUris(
    List<String> lines,
    SubscriptionFormat format,
  ) {
    final proxies = <Map<String, Object?>>[];
    final skipped = <String>[];
    final usedNames = <String>{};

    for (final line in lines) {
      final parsed = _parseProxyUri(line, usedNames);
      if (parsed != null) {
        proxies.add(parsed);
      } else {
        skipped.add(line.split('://').first);
      }
    }
    if (proxies.isEmpty) return null;
    return SubscriptionConversionResult(
      format: format,
      converted: true,
      outputContent: _renderClashYaml(proxies),
      nodeCount: proxies.length,
      skippedItems: List.unmodifiable(skipped),
    );
  }

  static Map<String, Object?>? _parseProxyUri(
    String rawLine,
    Set<String> usedNames,
  ) {
    final lower = rawLine.toLowerCase();
    if (lower.startsWith('vmess://')) return _parseVmessUri(rawLine, usedNames);
    if (lower.startsWith('vless://')) return _parseVlessUri(rawLine, usedNames);
    if (lower.startsWith('trojan://')) return _parseTrojanUri(rawLine, usedNames);
    if (lower.startsWith('ss://')) return _parseSsUri(rawLine, usedNames);
    if (lower.startsWith('hysteria2://') || lower.startsWith('hy2://')) {
      return _parseHysteria2Uri(rawLine, usedNames);
    }
    if (lower.startsWith('tuic://')) return _parseTuicUri(rawLine, usedNames);
    if (lower.startsWith('socks5://') || lower.startsWith('socks://')) {
      return _parseSocksUri(rawLine, usedNames);
    }
    return null;
  }

  static Map<String, Object?>? _parseVmessUri(
    String rawLine,
    Set<String> usedNames,
  ) {
    final payload = rawLine.substring('vmess://'.length).trim();
    final jsonStr = _tryDecodeBase64Text(payload);
    if (jsonStr != null && jsonStr.startsWith('{')) {
      try {
        final m = (jsonDecode(jsonStr) as Map).cast<String, Object?>();
        final server = m['add']?.toString().trim() ?? '';
        final port = _asInt(m['port']);
        final uuid = m['id']?.toString().trim() ?? '';
        if (server.isEmpty ||
            port == null ||
            port <= 0 ||
            port > 65535 ||
            uuid.isEmpty) {
          return null;
        }
        final name = _uniqueName(
          m['ps']?.toString().trim() ?? '$server:$port',
          usedNames,
        );
        final net = m['net']?.toString().trim().toLowerCase() ?? 'tcp';
        final tls = (m['tls']?.toString().trim().toLowerCase() ?? '') == 'tls';
        final sni = (m['sni']?.toString().trim().isNotEmpty == true
                ? m['sni']
                : m['host'])
            ?.toString()
            .trim();
        final host = m['host']?.toString().trim();
        final path = m['path']?.toString().trim();
        final alpnRaw = m['alpn']?.toString().trim();
        final alpn = alpnRaw != null && alpnRaw.isNotEmpty
            ? alpnRaw.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList()
            : null;
        final fp = m['fp']?.toString().trim();
        final out = <String, Object?>{
          'name': name,
          'type': 'vmess',
          'server': server,
          'port': port,
          'uuid': uuid,
          'alterId': _asInt(m['aid']) ?? 0,
          'cipher': (m['scy'] ?? m['cipher'])?.toString().trim() ?? 'auto',
          'udp': true,
          if (tls) 'tls': true,
          if (tls && sni != null && sni.isNotEmpty) 'servername': sni,
          if (m['skip-cert-verify'] == true) 'skip-cert-verify': true,
          'alpn': ?alpn,
          if (fp != null && fp.isNotEmpty) 'client-fingerprint': fp,
        };
        if (net == 'ws') {
          out['network'] = 'ws';
          out['ws-opts'] = {
            'path': (path == null || path.isEmpty) ? '/' : path,
            if (host != null && host.isNotEmpty) 'headers': {'Host': host},
          };
        } else if (net == 'grpc') {
          out['network'] = 'grpc';
          out['grpc-opts'] = {'grpc-service-name': path ?? ''};
        } else if (net == 'h2') {
          out['network'] = 'h2';
          out['h2-opts'] = {
            'path': (path == null || path.isEmpty) ? '/' : path,
            if (host != null && host.isNotEmpty) 'host': [host],
          };
        }
        return out;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  static Map<String, Object?>? _parseVlessUri(
    String rawLine,
    Set<String> usedNames,
  ) {
    final uri = Uri.tryParse(rawLine);
    if (uri == null || uri.host.isEmpty || uri.port <= 0 || uri.port > 65535) {
      return null;
    }
    final uuid = _safeDecode(uri.userInfo).trim();
    if (uuid.isEmpty) return null;
    final q = uri.queryParameters;
    final name = _uniqueName(
      uri.fragment.isNotEmpty
          ? _safeDecode(uri.fragment).trim()
          : '${uri.host}:${uri.port}',
      usedNames,
    );
    final sec = (q['security'] ?? '').trim().toLowerCase();
    final isReality = sec == 'reality' || (q['pbk'] ?? '').isNotEmpty;
    final isTls = sec == 'tls' || isReality;
    final sni = (q['sni'] ?? q['servername'] ?? '').trim();
    final fp = (q['fp'] ?? q['client-fingerprint'] ?? '').trim();
    final flow = (q['flow'] ?? '').trim();
    final alpnRaw = (q['alpn'] ?? '').trim();
    final alpn = alpnRaw.isNotEmpty
        ? alpnRaw.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList()
        : null;
    final insecure =
        q['allowInsecure'] == '1' ||
        q['allowInsecure'] == 'true' ||
        q['insecure'] == '1';

    final out = <String, Object?>{
      'name': name,
      'type': 'vless',
      'server': uri.host,
      'port': uri.port,
      'uuid': uuid,
      'udp': true,
      if (flow.isNotEmpty) 'flow': flow,
      if (isTls) 'tls': true,
      if (sni.isNotEmpty) 'servername': sni,
      if (insecure) 'skip-cert-verify': true,
      'alpn': ?alpn,
      if (fp.isNotEmpty) 'client-fingerprint': fp,
      if (isReality && (q['pbk'] ?? '').trim().isNotEmpty)
        'reality-opts': {
          'public-key': q['pbk']!.trim(),
          if ((q['sid'] ?? '').trim().isNotEmpty) 'short-id': q['sid']!.trim(),
        },
    };
    _applyQueryTransport(out, q);
    return out;
  }

  static Map<String, Object?>? _parseTrojanUri(
    String rawLine,
    Set<String> usedNames,
  ) {
    final uri = Uri.tryParse(rawLine);
    if (uri == null || uri.host.isEmpty || uri.port <= 0 || uri.port > 65535) {
      return null;
    }
    final password = _safeDecode(uri.userInfo);
    if (password.isEmpty) return null;
    final q = uri.queryParameters;
    final name = _uniqueName(
      uri.fragment.isNotEmpty
          ? _safeDecode(uri.fragment).trim()
          : '${uri.host}:${uri.port}',
      usedNames,
    );
    final sni = (q['sni'] ?? q['peer'] ?? '').trim();
    final fp = (q['fp'] ?? q['client-fingerprint'] ?? '').trim();
    final alpnRaw = (q['alpn'] ?? '').trim();
    final alpn = alpnRaw.isNotEmpty
        ? alpnRaw.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList()
        : null;
    final insecure =
        q['allowInsecure'] == '1' ||
        q['allowInsecure'] == 'true' ||
        q['insecure'] == '1';

    final out = <String, Object?>{
      'name': name,
      'type': 'trojan',
      'server': uri.host,
      'port': uri.port,
      'password': password,
      'udp': true,
      if (sni.isNotEmpty) 'sni': sni,
      if (insecure) 'skip-cert-verify': true,
      'alpn': ?alpn,
      if (fp.isNotEmpty) 'client-fingerprint': fp,
    };
    _applyQueryTransport(out, q);
    return out;
  }

  static Map<String, Object?>? _parseSsUri(
    String rawLine,
    Set<String> usedNames,
  ) {
    var rest = rawLine.substring('ss://'.length).trim();
    String fragment = '';
    final hashIdx = rest.indexOf('#');
    if (hashIdx >= 0) {
      fragment = _safeDecode(rest.substring(hashIdx + 1)).trim();
      rest = rest.substring(0, hashIdx);
    }
    // Strip optional SIP002 plugin query (skip plugin nodes safely if plugin present).
    final qIdx = rest.indexOf('?');
    var hasPlugin = false;
    if (qIdx >= 0) {
      final queryStr = rest.substring(qIdx + 1);
      final q = Uri.splitQueryString(queryStr);
      hasPlugin = (q['plugin'] ?? '').trim().isNotEmpty;
      rest = rest.substring(0, qIdx);
    }

    String method;
    String password;
    String host;
    int? port;

    if (rest.contains('@')) {
      final atIdx = rest.lastIndexOf('@');
      final userPart = rest.substring(0, atIdx);
      final hostPart = rest.substring(atIdx + 1);
      final creds = userPart.contains(':')
          ? _safeDecode(userPart)
          : (_tryDecodeBase64Text(userPart, minLength: 4) ?? _safeDecode(userPart));
      final colonIdx = creds.indexOf(':');
      if (colonIdx <= 0) return null;
      method = creds.substring(0, colonIdx).trim();
      password = creds.substring(colonIdx + 1);
      final parsedHostPort = _splitHostPort(hostPart);
      if (parsedHostPort == null) return null;
      host = parsedHostPort.$1;
      port = parsedHostPort.$2;
    } else {
      final decoded = _tryDecodeBase64Text(rest);
      if (decoded == null || !decoded.contains('@')) return null;
      final atIdx = decoded.lastIndexOf('@');
      final creds = decoded.substring(0, atIdx);
      final hostPart = decoded.substring(atIdx + 1);
      final colonIdx = creds.indexOf(':');
      if (colonIdx <= 0) return null;
      method = creds.substring(0, colonIdx).trim();
      password = creds.substring(colonIdx + 1);
      final parsedHostPort = _splitHostPort(hostPart);
      if (parsedHostPort == null) return null;
      host = parsedHostPort.$1;
      port = parsedHostPort.$2;
    }

    if (method.isEmpty ||
        password.isEmpty ||
        host.isEmpty ||
        port <= 0 ||
        port > 65535 ||
        hasPlugin) {
      return null;
    }
    final name = _uniqueName(
      fragment.isNotEmpty ? fragment : '$host:$port',
      usedNames,
    );
    return {
      'name': name,
      'type': 'ss',
      'server': host,
      'port': port,
      'cipher': method,
      'password': password,
      'udp': true,
    };
  }

  static Map<String, Object?>? _parseHysteria2Uri(
    String rawLine,
    Set<String> usedNames,
  ) {
    final normalized = rawLine.toLowerCase().startsWith('hy2://')
        ? 'hysteria2://${rawLine.substring(6)}'
        : rawLine;
    final uri = Uri.tryParse(normalized);
    if (uri == null || uri.host.isEmpty || uri.port <= 0 || uri.port > 65535) {
      return null;
    }
    final password = _safeDecode(uri.userInfo);
    if (password.isEmpty) return null;
    final q = uri.queryParameters;
    final name = _uniqueName(
      uri.fragment.isNotEmpty
          ? _safeDecode(uri.fragment).trim()
          : '${uri.host}:${uri.port}',
      usedNames,
    );
    final sni = (q['sni'] ?? '').trim();
    final insecure =
        q['insecure'] == '1' ||
        q['insecure'] == 'true' ||
        q['allowInsecure'] == '1';
    final obfs = (q['obfs'] ?? '').trim();
    final obfsPw = (q['obfs-password'] ?? '').trim();
    final alpnRaw = (q['alpn'] ?? '').trim();
    final alpn = alpnRaw.isNotEmpty
        ? alpnRaw.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList()
        : null;
    return {
      'name': name,
      'type': 'hysteria2',
      'server': uri.host,
      'port': uri.port,
      'password': password,
      if (sni.isNotEmpty) 'sni': sni,
      if (insecure) 'skip-cert-verify': true,
      'alpn': ?alpn,
      if (obfs.isNotEmpty) 'obfs': obfs,
      if (obfsPw.isNotEmpty) 'obfs-password': obfsPw,
    };
  }

  static Map<String, Object?>? _parseTuicUri(
    String rawLine,
    Set<String> usedNames,
  ) {
    final uri = Uri.tryParse(rawLine);
    if (uri == null || uri.host.isEmpty || uri.port <= 0 || uri.port > 65535) {
      return null;
    }
    final userInfo = _safeDecode(uri.userInfo);
    final colon = userInfo.indexOf(':');
    final uuid = (colon >= 0 ? userInfo.substring(0, colon) : userInfo).trim();
    final password = colon >= 0 ? userInfo.substring(colon + 1) : '';
    if (uuid.isEmpty) return null;
    final q = uri.queryParameters;
    final name = _uniqueName(
      uri.fragment.isNotEmpty
          ? _safeDecode(uri.fragment).trim()
          : '${uri.host}:${uri.port}',
      usedNames,
    );
    final sni = (q['sni'] ?? '').trim();
    final cc = (q['congestion_control'] ?? q['congestion-controller'] ?? '').trim();
    final relay = (q['udp_relay_mode'] ?? q['udp-relay-mode'] ?? '').trim();
    final insecure =
        q['allow_insecure'] == '1' ||
        q['insecure'] == '1' ||
        q['allowInsecure'] == '1';
    final alpnRaw = (q['alpn'] ?? '').trim();
    final alpn = alpnRaw.isNotEmpty
        ? alpnRaw.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList()
        : null;
    return {
      'name': name,
      'type': 'tuic',
      'server': uri.host,
      'port': uri.port,
      'uuid': uuid,
      if (password.isNotEmpty) 'password': password,
      if (sni.isNotEmpty) 'sni': sni,
      if (insecure) 'skip-cert-verify': true,
      'alpn': ?alpn,
      if (cc.isNotEmpty) 'congestion-controller': cc,
      if (relay.isNotEmpty) 'udp-relay-mode': relay,
    };
  }

  static Map<String, Object?>? _parseSocksUri(
    String rawLine,
    Set<String> usedNames,
  ) {
    final uri = Uri.tryParse(rawLine);
    if (uri == null || uri.host.isEmpty || uri.port <= 0 || uri.port > 65535) {
      return null;
    }
    final name = _uniqueName(
      uri.fragment.isNotEmpty
          ? _safeDecode(uri.fragment).trim()
          : '${uri.host}:${uri.port}',
      usedNames,
    );
    String? username;
    String? password;
    if (uri.userInfo.isNotEmpty) {
      final rawInfo = uri.userInfo.contains(':')
          ? _safeDecode(uri.userInfo)
          : (_tryDecodeBase64Text(uri.userInfo, minLength: 4) ?? _safeDecode(uri.userInfo));
      final idx = rawInfo.indexOf(':');
      if (idx > 0) {
        username = rawInfo.substring(0, idx);
        password = rawInfo.substring(idx + 1);
      }
    }
    return {
      'name': name,
      'type': 'socks5',
      'server': uri.host,
      'port': uri.port,
      'udp': true,
      'username': ?username,
      'password': ?password,
    };
  }

  static void _applyQueryTransport(
    Map<String, Object?> out,
    Map<String, String> q,
  ) {
    final type = (q['type'] ?? q['net'] ?? 'tcp').trim().toLowerCase();
    final path = (q['path'] ?? '').trim();
    final host = (q['host'] ?? '').trim();
    if (type == 'ws') {
      out['network'] = 'ws';
      out['ws-opts'] = {
        'path': path.isEmpty ? '/' : path,
        if (host.isNotEmpty) 'headers': {'Host': host},
      };
    } else if (type == 'grpc') {
      out['network'] = 'grpc';
      out['grpc-opts'] = {
        'grpc-service-name': (q['serviceName'] ?? q['service-name'] ?? path).trim(),
      };
    } else if (type == 'httpupgrade') {
      out['network'] = 'httpupgrade';
      out['ws-opts'] = {
        'path': path.isEmpty ? '/' : path,
        if (host.isNotEmpty) 'headers': {'Host': host},
      };
    } else if (type == 'xhttp' || type == 'splithttp') {
      out['network'] = 'xhttp';
      out['xhttp-opts'] = {
        'path': path.isEmpty ? '/' : path,
        if (host.isNotEmpty) 'host': host,
      };
    } else if (type == 'h2' || type == 'http') {
      out['network'] = 'h2';
      out['h2-opts'] = {
        'path': path.isEmpty ? '/' : path,
        if (host.isNotEmpty) 'host': [host],
      };
    }
  }

  static (String, int)? _splitHostPort(String hostPort) {
    final trimmed = hostPort.trim();
    if (trimmed.startsWith('[')) {
      final close = trimmed.indexOf(']');
      if (close < 0 || close + 2 >= trimmed.length || trimmed[close + 1] != ':') {
        return null;
      }
      final host = trimmed.substring(1, close);
      final port = int.tryParse(trimmed.substring(close + 2));
      return (host.isEmpty || port == null) ? null : (host, port);
    }
    final colon = trimmed.lastIndexOf(':');
    if (colon <= 0) return null;
    final host = trimmed.substring(0, colon);
    final port = int.tryParse(trimmed.substring(colon + 1));
    return (host.isEmpty || port == null) ? null : (host, port);
  }

  static int? _asInt(Object? v) => v is int ? v : int.tryParse('$v');

  static String _safeDecode(String s) {
    try {
      return Uri.decodeComponent(s);
    } catch (_) {
      return s;
    }
  }

  static String _uniqueName(String base, Set<String> used) {
    var clean = base.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    if (clean.isEmpty || _reservedNames.contains(clean.toUpperCase())) {
      clean = 'Node';
    }
    var candidate = clean;
    var index = 2;
    while (!used.add(candidate)) {
      candidate = '$clean ($index)';
      index++;
    }
    return candidate;
  }

  static String _renderClashYaml(List<Map<String, Object?>> proxies) {
    final names = proxies.map((p) => p['name'] as String).toList();
    final doc = <String, Object?>{
      'mixed-port': 7890,
      'allow-lan': false,
      'mode': 'rule',
      'log-level': 'info',
      'proxies': proxies,
      'proxy-groups': [
        {
          'name': '🚀 节点选择',
          'type': 'select',
          'proxies': ['♻️ 自动选择', ...names, 'DIRECT'],
        },
        {
          'name': '♻️ 自动选择',
          'type': 'url-test',
          'url': 'https://www.gstatic.com/generate_204',
          'interval': 300,
          'proxies': names,
        },
      ],
      'rules': [
        'GEOIP,LAN,DIRECT',
        'MATCH,🚀 节点选择',
      ],
    };
    return const JsonEncoder.withIndent('  ').convert(doc);
  }
}
