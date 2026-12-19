import 'dart:convert';
import 'dart:math';

import 'package:yaml/yaml.dart';

import 'static_isp_store.dart';

/// Parses only self-contained resources. No network or clipboard access.
abstract final class ProxyImport {
  static const protocols = [
    'socks5',
    'http',
    'https',
    'socks5h',
    'socks4',
    'socks4a',
  ];
  static const _maxEntries = 1000;
  static final _random = Random.secure();
  static final _label = RegExp(r'^客户端(地址|端口|用户名|密码)\s*[:：]\s*(.*)$');
  static final _address = RegExp(r'^(?:\[([^\]]+)\]|([^:]+)):(\d+)$');
  static final _provider = RegExp(r'^(\[[^\]]+\]|[^:@]+):(\d+):([^:]+):(.+)$');
  static final _scheme = RegExp(r'^([A-Za-z0-9]+)://');
  static final _yaml = RegExp(r'^(?:[\[{#-]|[\w-]+\s*:(?:\s|$))');

  /// Import atomically. Discard parser diagnostics which may include source text.
  static List<StaticIspEntry> parse(String text, {String? protocol}) {
    if (text.length > 2 * 1024 * 1024) {
      throw const FormatException('文件过大，请分批导入。');
    }
    final raw = text.trim();
    if (raw.isEmpty) throw const FormatException('请粘贴代理信息。');
    try {
      if (_yaml.hasMatch(raw) &&
          !RegExp(r'^\[[a-fA-F\d:.]+\]:\d').hasMatch(raw)) {
        return _config(raw, protocol);
      }
      final lines = const LineSplitter()
          .convert(raw)
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      if (lines.length > _maxEntries) {
        throw const _Invalid('请分批导入，每批最多 1000 行。');
      }
      if (_label.hasMatch(lines.first)) return _fields(lines, protocol);
      return [
        for (final (i, line) in lines.indexed)
          _parseLine(line, protocol, i + 1),
      ];
    } on _Invalid catch (e) {
      throw FormatException(e.reason);
    } catch (_) {
      throw const FormatException('代理格式或字符编码无效，请检查后重试。');
    }
  }

  static List<StaticIspEntry> _config(String raw, String? fallback) {
    final data = loadYaml(raw);
    final items = data is Map && data.containsKey('proxies')
        ? data['proxies']
        : data;
    final list = items is List ? items : [items];
    if (list.isEmpty || list.length > _maxEntries) {
      throw const _Invalid('请选择 1–1000 个代理资源。');
    }
    final result = <StaticIspEntry>[];
    for (final (i, item) in list.indexed) {
      if (item is! Map) throw const _Invalid('配置必须包含代理对象。');
      try {
        result.add(_map(item, fallback));
      } on _Invalid catch (e) {
        throw _Invalid('第 ${i + 1} 个节点：${e.reason}');
      }
    }
    return result;
  }

  /// Extract a standalone proxy without dropping any existing dialer.
  static StaticIspEntry fromMap(
    Map<Object?, Object?> node, {
    String? protocol,
  }) {
    try {
      return _map(node, protocol);
    } on _Invalid catch (e) {
      throw FormatException(e.reason);
    } catch (_) {
      throw const FormatException('代理配置格式错误。');
    }
  }

  static StaticIspEntry _map(Map<Object?, Object?> map, String? fallback) {
    if (StaticIspEntry.nativeProtocols.contains(map['type'])) {
      if (map.containsKey('dialer-proxy') ||
          (map['skip-cert-verify'] ?? false) != false ||
          map.containsKey('private-key-path') ||
          map.containsKey('certificate-path')) {
        throw const _Invalid('节点存在中转依赖、外部密钥路径或不安全证书选项。');
      }
      final node = jsonDecode(jsonEncode(map)) as Map<String, dynamic>;
      final entry = StaticIspEntry(
        id: base64Url.encode(List.generate(18, (_) => _random.nextInt(256))),
        name: (node['name'] ?? node['server']) as String,
        protocol: node['type'] as String,
        server: node['server'] as String,
        port: int.parse(node['port'].toString()),
        nativeNode: node,
      );
      entry.validate();
      return entry;
    }
    const allowed = {
      'name',
      'type',
      'server',
      'port',
      'username',
      'password',
      'tls',
      'sni',
      'udp',
      'skip-cert-verify',
    };
    if (map.keys.any((k) => !allowed.contains(k))) {
      throw const _Invalid('节点包含依赖或暂不支持的参数，无法单独导入。');
    }
    if (map.containsKey('skip-cert-verify') &&
        map['skip-cert-verify'] != false) {
      throw const _Invalid('不允许跳过证书校验。');
    }
    for (final key in ['tls', 'udp']) {
      if (map.containsKey(key) && map[key] is! bool) {
        throw const _Invalid('TLS 和 UDP 需要布尔值。');
      }
    }
    final proto = _protocol(map['type'] as String? ?? fallback);
    if (map['udp'] == true && proto != 'socks5') {
      throw const _Invalid('此协议暂不支持 UDP 设置。');
    }
    final port = map['port'];
    return _node(
      proto: _tls(proto, map['tls'] as bool?),
      host: map['server'] as String,
      port: port is int ? port.toString() : port as String,
      user: map['username'] as String? ?? '',
      password: map['password'] as String? ?? '',
      name: map['name'] as String? ?? '',
      sni: map['sni'] as String? ?? '',
      udp: map['udp'] == true,
    );
  }

  static List<StaticIspEntry> _fields(List<String> lines, String? fallback) {
    final proto = _protocol(fallback);
    final result = <StaticIspEntry>[];
    final values = <String, String>{};
    void add() {
      result.add(
        _node(
          proto: proto,
          host: values['地址'] ?? '',
          port: values['端口'] ?? '',
          user: values['用户名'] ?? '',
          password: values['密码'] ?? '',
        ),
      );
      values.clear();
    }

    for (final line in lines) {
      final match = _label.firstMatch(line);
      if (match == null) throw const _Invalid('请检查客户端字段格式。');
      final key = match[1]!;
      if (key == '地址' && values.containsKey(key)) add();
      if (values.containsKey(key)) throw const _Invalid('客户端字段重复。');
      values[key] = match[2]!;
    }
    add();
    return result;
  }

  static StaticIspEntry _parseLine(String raw, String? fallback, int index) {
    try {
      final scheme = _scheme.firstMatch(raw);
      final proto = _protocol(scheme?[1] ?? fallback);
      final provider = scheme == null ? _provider.firstMatch(raw) : null;
      if (provider != null) {
        return _node(
          proto: proto,
          host: provider[1]!,
          port: provider[2]!,
          user: provider[3]!,
          password: provider[4]!,
        );
      }
      return _link(raw.substring(scheme?.end ?? 0), proto);
    } on _Invalid catch (e) {
      throw _Invalid('第 $index 行：${e.reason}');
    }
  }

  static StaticIspEntry _link(String raw, String proto) {
    final hash = raw.indexOf('#');
    final fragment = hash < 0
        ? ''
        : Uri.decodeComponent(raw.substring(hash + 1));
    final base = hash < 0 ? raw : raw.substring(0, hash);
    final query = base.indexOf('?');
    final options = _options(query < 0 ? '' : base.substring(query + 1));
    var authority = query < 0 ? base : base.substring(0, query);
    if (authority.endsWith('/')) {
      authority = authority.substring(0, authority.length - 1);
    }
    if (authority.contains('/')) throw const _Invalid('不支持代理路径，请将凭据中的斜杠编码。');
    final at = authority.lastIndexOf('@');
    final login = at < 0 ? '' : authority.substring(0, at);
    final colon = login.indexOf(':');
    if (at == 0 || login.contains('@')) throw const _Invalid('请检查认证信息并编码特殊字符。');
    final endpoint = _address.firstMatch(authority.substring(at + 1));
    if (endpoint == null) throw const _Invalid('请填写地址和端口，IPv6 地址须用方括号括起。');
    if (fragment.isNotEmpty && options.containsKey('name')) {
      throw const _Invalid('名称重复。');
    }
    return _node(
      proto: _tls(proto, _flag(options['tls'])),
      host: endpoint[1] ?? endpoint[2]!,
      port: endpoint[3]!,
      user: Uri.decodeComponent(colon < 0 ? login : login.substring(0, colon)),
      password: colon < 0
          ? ''
          : Uri.decodeComponent(login.substring(colon + 1)),
      name: options['name'] ?? fragment,
      sni: options['sni'] ?? '',
    );
  }

  static Map<String, String> _options(String query) {
    final options = <String, String>{};
    if (query.isEmpty) return options;
    for (final pair in query.split('&')) {
      final i = pair.indexOf('=');
      if (i <= 0) throw const _Invalid('链接参数格式错误。');
      final key = pair.substring(0, i);
      if (!['tls', 'sni', 'name'].contains(key) || options.containsKey(key)) {
        throw const _Invalid('存在重复或不支持的参数，仅支持 tls、sni 和 name。');
      }
      options[key] = Uri.decodeComponent(pair.substring(i + 1));
    }
    return options;
  }

  static bool? _flag(String? value) => switch (value) {
    null => null,
    '1' || 'true' => true,
    '0' || 'false' => false,
    _ => throw const _Invalid('TLS 参数无效。'),
  };

  static String _tls(String proto, bool? tls) {
    if (tls == true && proto == 'http') return 'https';
    if (tls != null && tls != (proto == 'https')) {
      throw const _Invalid('协议与 TLS 设置不兼容。');
    }
    return proto;
  }

  static String _protocol(String? value) {
    final proto = value?.toLowerCase();
    if (proto == null || proto.isEmpty) throw const _Invalid('未声明代理协议，请选择协议。');
    if (!protocols.contains(proto)) throw const _Invalid('资源库暂不支持该协议。');
    return proto;
  }

  static StaticIspEntry _node({
    required String proto,
    required String host,
    required String port,
    String user = '',
    String password = '',
    String name = '',
    String sni = '',
    bool udp = false,
  }) {
    if (!RegExp(r'^\d{1,5}$').hasMatch(port)) throw const _Invalid('端口无效。');
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    final endpoint = host.contains(':') ? '[$host]:$port' : '$host:$port';
    final entry = StaticIspEntry(
      id: base64Url.encode(List.generate(18, (_) => _random.nextInt(256))),
      name: name.isEmpty ? '$proto · $endpoint' : name,
      protocol: proto,
      server: host,
      port: int.parse(port),
      username: user,
      secret: password,
      sni: sni,
      udp: udp,
    );
    try {
      entry.validate();
    } on FormatException catch (e) {
      throw _Invalid(e.message);
    }
    return entry;
  }
}

class _Invalid implements Exception {
  final String reason;
  const _Invalid(this.reason);
}
