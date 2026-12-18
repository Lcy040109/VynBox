import 'dart:convert';
import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/cores/packaged_core.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'chain_proxy_engine.dart';

enum IspNodeCategory {
  residential('家宽 ISP'),
  commercial('商宽 ISP'),
  native('原生 IP'),
  datacenter('机房静态 IP');

  final String label;
  const IspNodeCategory(this.label);

  static IspNodeCategory fromId(String? id) => IspNodeCategory.values.firstWhere(
        (e) => e.name == id,
        orElse: () => IspNodeCategory.residential,
      );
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
    this.category = IspNodeCategory.residential,
    this.notes = '',
    this.expiresAt,
    this.boundFrontNode,
    this.lastLatencyMs,
  });

  String get maskedSecret => secret.isEmpty ? '无认证' : '已配置（已脱敏）';

  bool get isExpired =>
      expiresAt != null && expiresAt!.isBefore(DateTime.now());

  StaticIspEntry copyWith({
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
      id: id,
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
      boundFrontNode:
          clearBoundFront ? null : (boundFrontNode ?? this.boundFrontNode),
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
        'category': category.name,
        'notes': notes,
        if (expiresAt != null) 'expiresAt': expiresAt!.toUtc().toIso8601String(),
        if (boundFrontNode != null) 'boundFrontNode': boundFrontNode,
        if (lastLatencyMs != null) 'lastLatencyMs': lastLatencyMs,
      };

  static StaticIspEntry fromJson(Map<String, dynamic> map) => StaticIspEntry(
        id: map['id']?.toString() ?? '',
        name: map['name']?.toString() ?? '',
        protocol: map['protocol']?.toString().toLowerCase() ?? 'socks5',
        server: map['server']?.toString() ?? '',
        port: (map['port'] as num?)?.toInt() ?? 1080,
        username: map['username']?.toString() ?? '',
        secret: map['secret']?.toString() ?? '',
        country: map['country']?.toString() ?? '',
        asn: map['asn']?.toString() ?? '',
        category: IspNodeCategory.fromId(map['category']?.toString()),
        notes: map['notes']?.toString() ?? '',
        expiresAt: map['expiresAt'] is String
            ? DateTime.tryParse(map['expiresAt'] as String)
            : null,
        boundFrontNode: map['boundFrontNode']?.toString(),
        lastLatencyMs: (map['lastLatencyMs'] as num?)?.toInt(),
      );

  /// Converts this static ISP resource into a standard Clash/Mihomo proxy map.
  Map<String, Object?> toClashProxyMap({String? dialerProxyOverride}) {
    final proto = protocol.trim().toLowerCase();
    final map = <String, Object?>{
      'name': name.trim(),
      'type': proto,
      'server': server.trim(),
      'port': port,
    };
    switch (proto) {
      case 'socks5':
      case 'http':
        if (username.isNotEmpty) map['username'] = username;
        if (secret.isNotEmpty) map['password'] = secret;
        if (proto == 'socks5') map['udp'] = true;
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
        throw FormatException('暂不支持将协议 "$proto" 自动导出为 Mihomo 静态 ISP 节点。');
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

  File get _file => File(p.join(storageDir, 'static_isp_resources.json'));

  List<StaticIspEntry> loadSync() {
    if (!_file.existsSync()) return const [];
    try {
      final raw = _file.readAsStringSync();
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<dynamic, dynamic>>()
          .map((m) => StaticIspEntry.fromJson(m.cast<String, dynamic>()))
          .where((e) => e.id.isNotEmpty && e.name.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<StaticIspEntry>> load() async => loadSync();

  Future<void> save(List<StaticIspEntry> entries) async {
    await Directory(storageDir).create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(
      const JsonEncoder.withIndent('  ')
          .convert(entries.map((e) => e.toJson()).toList()),
      flush: true,
    );
    await tmp.rename(_file.path);
  }

  Future<List<StaticIspEntry>> upsert(StaticIspEntry entry) async {
    if (entry.name.trim().isEmpty || entry.server.trim().isEmpty) {
      throw const FormatException('静态 ISP 节点名称与服务器地址不能为空。');
    }
    if (entry.port < 1 || entry.port > 65535) {
      throw const FormatException('端口必须在 1–65535 之间。');
    }
    final list = List<StaticIspEntry>.from(await load());
    final idx = list.indexWhere((e) => e.id == entry.id);
    if (idx >= 0) {
      list[idx] = entry;
    } else {
      list.add(entry);
    }
    await save(list);
    return list;
  }

  Future<List<StaticIspEntry>> remove(String id) async {
    final list = (await load()).where((e) => e.id != id).toList();
    await save(list);
    return list;
  }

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
