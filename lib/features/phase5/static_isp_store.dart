import 'dart:convert';
import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/cores/packaged_core.dart';
import 'package:path/path.dart' as p;
import 'package:synchronized/synchronized.dart';
import 'package:yaml/yaml.dart';

import 'chain_proxy_engine.dart';
import 'resource_vault.dart';

enum IspNodeCategory {
  unknown('未知类型'),
  mobile('移动网络'),
  staticIsp('静态 ISP'),
  dynamicResidential('动态住宅代理'),
  residential('住宅宽带'),
  commercial('商业宽带'),
  native('原生 IP'),
  datacenter('数据中心');

  final String label;
  const IspNodeCategory(this.label);

  static IspNodeCategory fromId(String? id) => IspNodeCategory.values
      .firstWhere((e) => e.name == id, orElse: () => IspNodeCategory.unknown);
}

class StaticIspEntry {
  final String id;
  final String name;
  final String protocol; // socks5, http, vmess, vless, trojan, ss
  final String server;
  final int port;
  final String username;
  final String secret; // password or uuid (never printed raw in logs/UI)
  final String country;
  final String asn;
  final String operatorName;
  final String sni;
  final List<String> tags;
  static const nativeProtocols = {
    'ss',
    'ssr',
    'vmess',
    'vless',
    'trojan',
    'hysteria',
    'hysteria2',
    'tuic',
    'wireguard',
    'ssh',
    'anytls',
  };
  final Map<String, dynamic>? nativeNode;
  final bool libraryVisible;
  final bool enabled;
  final bool udp;
  final IspNodeCategory category;
  final String notes;
  final DateTime? expiresAt;
  final String? boundFrontNode;
  final int? lastLatencyMs;

  const StaticIspEntry({
    required this.id,
    required this.name,
    required this.protocol,
    required this.server,
    required this.port,
    this.username = '',
    this.secret = '',
    this.country = '',
    this.asn = '',
    this.operatorName = '',
    this.sni = '',
    this.tags = const [],
    this.nativeNode,
    this.libraryVisible = true,
    this.enabled = true,
    this.udp = false,
    this.category = IspNodeCategory.unknown,
    this.notes = '',
    this.expiresAt,
    this.boundFrontNode,
    this.lastLatencyMs,
  });

  String get maskedSecret =>
      secret.isEmpty && nativeNode == null ? '无认证' : '已配置（已脱敏）';

  bool get isExpired =>
      expiresAt != null && expiresAt!.isBefore(DateTime.now());

  StaticIspEntry copyWith({
    String? id,
    String? operatorName,
    String? sni,
    List<String>? tags,
    bool? libraryVisible,
    bool? enabled,
    bool? udp,
    String? name,
    String? protocol,
    String? server,
    int? port,
    String? username,
    String? secret,
    String? country,
    String? asn,
    IspNodeCategory? category,
    String? notes,
    DateTime? expiresAt,
    bool clearExpiresAt = false,
    String? boundFrontNode,
    bool clearBoundFront = false,
    int? lastLatencyMs,
  }) {
    return StaticIspEntry(
      id: id ?? this.id,
      operatorName: operatorName ?? this.operatorName,
      sni: sni ?? this.sni,
      tags: tags ?? this.tags,
      nativeNode: nativeNode,
      libraryVisible: libraryVisible ?? this.libraryVisible,
      enabled: enabled ?? this.enabled,
      udp: udp ?? this.udp,
      name: name ?? this.name,
      protocol: protocol ?? this.protocol,
      server: server ?? this.server,
      port: port ?? this.port,
      username: username ?? this.username,
      secret: secret ?? this.secret,
      country: country ?? this.country,
      asn: asn ?? this.asn,
      category: category ?? this.category,
      notes: notes ?? this.notes,
      expiresAt: clearExpiresAt ? null : (expiresAt ?? this.expiresAt),
      boundFrontNode: clearBoundFront
          ? null
          : (boundFrontNode ?? this.boundFrontNode),
      lastLatencyMs: lastLatencyMs ?? this.lastLatencyMs,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'protocol': protocol,
    'server': server,
    'port': port,
    'username': username,
    'secret': secret,
    'country': country,
    'asn': asn,
    'operatorName': operatorName,
    'sni': sni,
    'tags': tags,
    if (nativeNode != null) 'nativeNode': nativeNode,
    'libraryVisible': libraryVisible,
    'enabled': enabled,
    'udp': udp,
    'category': category.name,
    'notes': notes,
    if (expiresAt != null) 'expiresAt': expiresAt!.toUtc().toIso8601String(),
    if (boundFrontNode != null) 'boundFrontNode': boundFrontNode,
    if (lastLatencyMs != null) 'lastLatencyMs': lastLatencyMs,
  };

  static StaticIspEntry fromJson(Map<String, dynamic> map) => StaticIspEntry(
    id: map['id']?.toString() ?? '',
    name: map['name']?.toString() ?? '',
    protocol: map['protocol']?.toString().toLowerCase() ?? '',
    server: map['server']?.toString() ?? '',
    port: (map['port'] as num?)?.toInt() ?? 0,
    username: map['username']?.toString() ?? '',
    secret: map['secret']?.toString() ?? '',
    country: map['country']?.toString() ?? '',
    asn: map['asn']?.toString() ?? '',
    operatorName: map['operatorName'] as String? ?? '',
    sni: map['sni'] as String? ?? '',
    tags: (map['tags'] as List?)?.cast<String>().toList() ?? const [],
    nativeNode: map['nativeNode'] as Map<String, dynamic>?,
    libraryVisible: map['libraryVisible'] as bool? ?? true,
    enabled: map['enabled'] as bool? ?? true,
    udp: map['udp'] as bool? ?? map['protocol'] == 'socks5',
    category: IspNodeCategory.fromId(map['category']?.toString()),
    notes: map['notes']?.toString() ?? '',
    expiresAt: map['expiresAt'] is String
        ? DateTime.tryParse(map['expiresAt'] as String)
        : null,
    boundFrontNode: map['boundFrontNode']?.toString(),
    lastLatencyMs: (map['lastLatencyMs'] as num?)?.toInt(),
  );

  static bool _validHost(String host) {
    if (InternetAddress.tryParse(host) != null && !host.contains('%')) {
      return true;
    }
    if (host.length > 253 || RegExp(r'^[\d.]+$').hasMatch(host)) return false;
    final label = RegExp(r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$');
    return host.split('.').every(label.hasMatch);
  }

  /// Validates editable fields without echoing any credential.
  void validate() {
    if (id.isEmpty || name.trim().isEmpty || protocol.isEmpty) {
      throw const FormatException('资源编号、名称和协议不能为空。');
    }
    if ([
      name,
      username,
      secret,
      server,
      sni,
      protocol,
    ].any(RegExp(r'[\x00-\x1f\x7f]').hasMatch)) {
      throw const FormatException('字段中含有非法控制字符。');
    }
    if (!_validHost(server)) throw const FormatException('服务器地址无效。');
    if (port < 1 || port > 65535) throw const FormatException('端口应为 1–65535。');
    if (sni.isNotEmpty && (protocol != 'https' || !_validHost(sni))) {
      throw const FormatException('请为 HTTPS 指定有效的 SNI。');
    }
    if (const ['http', 'https', 'socks5', 'socks5h'].contains(protocol) &&
        username.isEmpty != secret.isEmpty) {
      throw const FormatException('请同时填写用户名与密码或同时留空。');
    }
    if ((protocol == 'http' || protocol == 'https') && username.contains(':')) {
      throw const FormatException('HTTP 用户名不能包含冒号。');
    }
    if (protocol.startsWith('socks5') &&
        (utf8.encode(username).length > 255 ||
            utf8.encode(secret).length > 255)) {
      throw const FormatException('SOCKS5 用户名或密码过长。');
    }
  }

  /// Converts this static ISP resource into a standard Clash/Mihomo proxy map.
  Map<String, Object?> toClashProxyMap({String? dialerProxyOverride}) {
    validate();
    if (!enabled || isExpired) throw const FormatException('代理已禁用或过期。');
    final proto = protocol.trim().toLowerCase();
    if (nativeNode case final node?) {
      if (!nativeProtocols.contains(proto) ||
          node['type'] != proto ||
          node.containsKey('dialer-proxy') ||
          (node['skip-cert-verify'] ?? false) != false) {
        throw const FormatException('原生节点类型或安全参数无效。');
      }
      final via = dialerProxyOverride ?? boundFrontNode ?? '';
      return {
        ...node,
        'name': name.trim(),
        'server': server.trim(),
        'port': port,
        if (via.isNotEmpty) 'dialer-proxy': via,
      };
    }
    final map = <String, Object?>{
      'name': name.trim(),
      'type': proto,
      'server': server.trim(),
      'port': port,
    };
    switch (proto) {
      case 'socks5':
      case 'http':
      case 'https':
        if (proto == 'https') {
          map['type'] = 'http';
          map['tls'] = true;
          if (sni.isNotEmpty) map['sni'] = sni;
        }
        if (username.isNotEmpty) map['username'] = username;
        if (secret.isNotEmpty) map['password'] = secret;
        if (proto == 'socks5') map['udp'] = udp;
      case 'trojan':
        map['password'] = secret;
        map['udp'] = true;
      case 'vmess':
        map['uuid'] = secret;
        map['alterId'] = 0;
        map['cipher'] = 'auto';
        map['udp'] = true;
      case 'vless':
        map['uuid'] = secret;
        map['udp'] = true;
      case 'ss':
        map['cipher'] = username.isNotEmpty ? username : 'aes-256-gcm';
        map['password'] = secret;
        map['udp'] = true;
      default:
        throw const FormatException('当前 Mihomo 静态 ISP 导出不支持此协议，不能替换协议或解析方式。');
    }
    final dp = (dialerProxyOverride ?? boundFrontNode)?.trim() ?? '';
    if (dp.isNotEmpty) {
      map['dialer-proxy'] = dp;
    }
    return map;
  }
}

/// Persistent local store and YAML injector for Static ISP landing resources.
class StaticIspStore {
  final String storageDir;

  const StaticIspStore(this.storageDir);

  // Several screens may open separate store instances in the same isolate.
  static final _lock = Lock();
  Future<List<StaticIspEntry>> load() => _lock.synchronized(_load);
  Future<List<StaticIspEntry>> append(List<StaticIspEntry> batch) =>
      _lock.synchronized(() async {
        final list = [...await _load(), ...batch];
        await _save(list);
        return list;
      });
  Future<void> save(List<StaticIspEntry> entries) =>
      _lock.synchronized(() => _save(entries));

  File get _file => File(p.join(storageDir, 'static_isp_resources.json'));

  List<StaticIspEntry> _decode(String raw) {
    try {
      final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
      final entries = list.map(StaticIspEntry.fromJson).toList();
      _checkIds(entries);
      return entries;
    } catch (_) {
      throw const FormatException('资源库受损，已停止读取，请从备份恢复。');
    }
  }

  void _checkIds(List<StaticIspEntry> entries) {
    final ids = <String>{};
    for (final entry in entries) {
      if (entry.id.isEmpty || !ids.add(entry.id)) {
        throw const FormatException('资源编号缺失或重复。');
      }
    }
  }

  /// Synchronous reader for Windows widget fixtures.
  List<StaticIspEntry> loadSync() {
    if (!_file.existsSync()) return const [];
    final raw = _file.readAsStringSync();
    return _decode(ResourceVault.openWindows(raw));
  }

  /// Migrate legacy plaintext lists only after the complete document decoded.
  Future<List<StaticIspEntry>> _load() async {
    if (!await _file.exists()) return const [];
    final raw = await _file.readAsString();
    if (!raw.trimLeft().startsWith('[')) {
      return _decode(await ResourceVault.open(raw));
    }
    final entries = _decode(raw);
    await _save(entries);
    return entries;
  }

  Future<void> _save(List<StaticIspEntry> entries) async {
    _checkIds(entries);
    final sealed = await ResourceVault.seal(jsonEncode(entries));
    await Directory(storageDir).create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(sealed, flush: true);
    await tmp.rename(_file.path);
  }

  Future<List<StaticIspEntry>> upsert(StaticIspEntry entry) =>
      _lock.synchronized(() async {
        entry.validate();
        final list = List<StaticIspEntry>.from(await _load());
        final idx = list.indexWhere((e) => e.id == entry.id);
        if (idx >= 0) {
          list[idx] = entry;
        } else {
          list.add(entry);
        }
        await _save(list);
        return list;
      });

  Future<List<StaticIspEntry>> remove(String id) =>
      _lock.synchronized(() async {
        final list = (await _load()).where((e) => e.id != id).toList();
        await _save(list);
        return list;
      });

  /// Real bounded TCP connect probe to the static ISP server:port.
  Future<int> probeTcp(StaticIspEntry entry) {
    return NativeCoreProxyAdapter.probeTcpLatency(entry.server, entry.port);
  }

  /// Injects or updates [entry] in [yamlContent] as a real Clash/Mihomo node,
  /// optionally wiring `dialer-proxy` with cycle verification, and appends it
  /// to the first `select` proxy group so it can be chosen immediately.
  static String injectIntoYaml({
    required String yamlContent,
    required StaticIspEntry entry,
    String? dialerProxy,
  }) {
    final normalized = PackagedCore.quoteShortIds(yamlContent);
    final loaded = loadYaml(normalized);
    if (loaded is! YamlMap) {
      throw const FormatException('当前配置不是有效的 YAML 对象。');
    }
    final plain = (YamlSafeSerializer.toPlainObject(loaded) as Map)
        .cast<String, Object?>();
    final dp = (dialerProxy ?? entry.boundFrontNode)?.trim() ?? '';
    if (dp.isNotEmpty && dp == entry.name.trim()) {
      throw const FormatException('静态 ISP 落地节点不能将自身设为前置代理（自环）。');
    }

    final existingNodes = ChainProxyEngine.parseProxies(normalized);
    if (dp.isNotEmpty) {
      final edges = <String, String>{
        for (final n in existingNodes)
          if (n.dialerProxy != null) n.name: n.dialerProxy!,
        entry.name.trim(): dp,
      };
      final cycle = ChainProxyEngine.detectCycle(edges);
      if (cycle != null) {
        throw FormatException('挂载前置代理会形成环路：${cycle.join(' -> ')}');
      }
    }

    final proxyMap = entry.toClashProxyMap(dialerProxyOverride: dp);
    final proxies = plain['proxies'] is List
        ? List<Object?>.from(plain['proxies'] as List)
        : <Object?>[];
    final idx = proxies.indexWhere(
      (e) => e is Map && e['name']?.toString().trim() == entry.name.trim(),
    );
    if (idx >= 0) {
      proxies[idx] = proxyMap;
    } else {
      proxies.add(proxyMap);
    }
    plain['proxies'] = proxies;

    if (plain['proxy-groups'] is List) {
      final groups = <Object?>[];
      var attached = false;
      for (final g in plain['proxy-groups'] as List) {
        if (!attached &&
            g is Map &&
            g['type']?.toString().trim().toLowerCase() == 'select' &&
            g['proxies'] is List) {
          final gm = Map<String, Object?>.from(g.cast<String, Object?>());
          final members = List<Object?>.from(gm['proxies'] as List);
          if (!members.contains(entry.name.trim())) {
            members.add(entry.name.trim());
          }
          gm['proxies'] = members;
          groups.add(gm);
          attached = true;
        } else {
          groups.add(g);
        }
      }
      plain['proxy-groups'] = groups;
    }
    return YamlSafeSerializer.encode(plain);
  }
}
