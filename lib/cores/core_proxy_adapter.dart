import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'core_types.dart';
import 'config_adapter.dart';

part 'unified_proxy_snapshot.dart';

/// Real outbound node parsed from a native sing-box or Xray-core JSON profile.
@immutable
class NativeCoreOutbound {
  final String tag;
  final String protocol;
  final String server;
  final int port;
  final bool isBuiltInAction;

  const NativeCoreOutbound({
    required this.tag,
    required this.protocol,
    this.server = '',
    this.port = 0,
    this.isBuiltInAction = false,
  });

  bool get canProbeTcp =>
      !isBuiltInAction && server.trim().isNotEmpty && port > 0 && port <= 65535;
}

/// Real strategy/balancer group parsed from a native sing-box or Xray-core JSON profile.
@immutable
class NativeCoreGroup {
  final String name;
  final String type;
  final String selected;
  final List<String> members;
  final bool editable;

  const NativeCoreGroup({
    required this.name,
    required this.type,
    required this.selected,
    required this.members,
    this.editable = true,
  });
}

/// Parsed real snapshot of native JSON groups & outbounds for unified Proxy UI display.
@immutable
class NativeCoreProxySnapshot {
  final CoreKind core;
  final List<NativeCoreGroup> groups;
  final Map<String, NativeCoreOutbound> outbounds;
  final String? error;

  const NativeCoreProxySnapshot({
    required this.core,
    this.groups = const [],
    this.outbounds = const {},
    this.error,
  });

  bool get hasProxies => groups.isNotEmpty || outbounds.isNotEmpty;
}

/// Honest per-core protocol compatibility helper for Unified Proxy UI.
class CoreProxyCompatibility {
  static const Set<String> _xrayUnifiedSupported = {
    'ss',
    'shadowsocks',
    'vmess',
    'vless',
    'trojan',
    'socks5',
    'socks',
    'http',
    'https',
    'direct',
    'reject',
    'rejectdrop',
    'selector',
    'urltest',
    'fallback',
    'loadbalance',
    'smart',
  };

  static const Set<String> _singBoxUnifiedSupported = {
    ..._xrayUnifiedSupported,
    'hysteria2',
    'tuic',
  };

  /// Returns null if supported, or a concise Chinese reason if the active core
  /// cannot run [protocolType] in Unified Auto-Translation mode.
  static String? unifiedUnsupportedReason(CoreKind core, String? protocolType) {
    if (protocolType == null || protocolType.trim().isEmpty) return null;
    if (core.isMihomoFamily || core == CoreKind.concord) return null;
    final norm = protocolType
        .trim()
        .toLowerCase()
        .replaceAll('-', '')
        .replaceAll('_', '');
    if (core == CoreKind.xray && !_xrayUnifiedSupported.contains(norm)) {
      return 'Xray-core 统一模式暂不支持 $protocolType 协议节点，请切换至 Mihomo / sing-box 或使用原生配置模式。';
    }
    if (core == CoreKind.singBox && !_singBoxUnifiedSupported.contains(norm)) {
      return 'sing-box 统一模式暂未自动映射 $protocolType 协议，请使用原生 JSON 模式或切回 Mihomo。';
    }
    return null;
  }
}

/// Parses and safely updates real native JSON outbounds & groups for sing-box and Xray-core.
class NativeCoreProxyAdapter {
  static const _singBoxGroupTypes = {'selector', 'urltest'};
  static const _singBoxBuiltinTypes = {'direct', 'block', 'dns'};
  static const _xrayBuiltinProtocols = {'freedom', 'blackhole', 'dns'};

  /// Read the actual unified subscription when the IPC backend has no groups.
  static NativeCoreProxySnapshot parseUnified(
    CoreKind core,
    String yaml,
    Map<String,String> selections,
  ) => _parseUnifiedSnapshot(core, yaml, selections);

  static NativeCoreProxySnapshot parse(CoreKind core, String rawJson) {
    if (rawJson.trim().isEmpty) {
      return NativeCoreProxySnapshot(
        core: core,
        error: '原生配置内容为空，请在内核管理中绑定有效 JSON。',
      );
    }
    Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } catch (_) {
      return NativeCoreProxySnapshot(core: core, error: '原生 JSON 语法无效，无法读取节点列表。');
    }
    if (decoded is! Map) {
      return NativeCoreProxySnapshot(core: core, error: '原生配置根节点必须为 JSON 对象。');
    }
    final map = decoded.cast<String, Object?>();
    return core == CoreKind.singBox
        ? _parseSingBox(map)
        : _parseXray(map);
  }

  static NativeCoreProxySnapshot _parseSingBox(Map<String, Object?> map) {
    final rawOutbounds = map['outbounds'];
    if (rawOutbounds is! List || rawOutbounds.isEmpty) {
      return const NativeCoreProxySnapshot(
        core: CoreKind.singBox,
        error: 'sing-box 原生配置中未找到 outbounds。',
      );
    }
    final outbounds = <String, NativeCoreOutbound>{};
    final groups = <NativeCoreGroup>[];
    final proxyTags = <String>[];

    for (final entry in rawOutbounds) {
      if (entry is! Map) continue;
      final ob = entry.cast<String, Object?>();
      final tag = ob['tag']?.toString().trim() ?? '';
      final type = ob['type']?.toString().trim().toLowerCase() ?? '';
      if (tag.isEmpty || type.isEmpty) continue;

      if (_singBoxGroupTypes.contains(type)) {
        final members = <String>[
          for (final m in (ob['outbounds'] is List ? ob['outbounds'] as List : const []))
            if (m != null && m.toString().trim().isNotEmpty) m.toString().trim(),
        ];
        final def = ob['default']?.toString().trim();
        final selected = (def != null && members.contains(def))
            ? def
            : (members.isNotEmpty ? members.first : '');
        groups.add(
          NativeCoreGroup(
            name: tag,
            type: type,
            selected: selected,
            members: members,
            editable: type == 'selector',
          ),
        );
        continue;
      }

      final isBuiltin = _singBoxBuiltinTypes.contains(type);
      final portVal = ob['server_port'];
      final port = portVal is int
          ? portVal
          : int.tryParse(portVal?.toString() ?? '') ?? 0;
      outbounds[tag] = NativeCoreOutbound(
        tag: tag,
        protocol: type,
        server: ob['server']?.toString().trim() ?? '',
        port: port,
        isBuiltInAction: isBuiltin,
      );
      if (!isBuiltin) proxyTags.add(tag);
    }

    if (groups.isEmpty && proxyTags.isNotEmpty) {
      final route = map['route'] is Map
          ? (map['route'] as Map).cast<String, Object?>()
          : const <String, Object?>{};
      final finalTag = route['final']?.toString().trim() ?? '';
      final selected = proxyTags.contains(finalTag) ? finalTag : proxyTags.first;
      groups.add(
        NativeCoreGroup(
          name: 'Default Outbound',
          type: 'selector',
          selected: selected,
          members: proxyTags,
          editable: true,
        ),
      );
    }

    return NativeCoreProxySnapshot(
      core: CoreKind.singBox,
      groups: List.unmodifiable(groups),
      outbounds: Map.unmodifiable(outbounds),
    );
  }

  static NativeCoreProxySnapshot _parseXray(Map<String, Object?> map) {
    final rawOutbounds = map['outbounds'];
    if (rawOutbounds is! List || rawOutbounds.isEmpty) {
      return const NativeCoreProxySnapshot(
        core: CoreKind.xray,
        error: 'Xray-core 原生配置中未找到 outbounds。',
      );
    }
    final outbounds = <String, NativeCoreOutbound>{};
    final proxyTags = <String>[];

    String firstOutboundTag = '';
    for (final entry in rawOutbounds) {
      if (entry is! Map) continue;
      final ob = entry.cast<String, Object?>();
      final tag = ob['tag']?.toString().trim() ?? '';
      final proto = ob['protocol']?.toString().trim().toLowerCase() ?? '';
      if (tag.isEmpty || proto.isEmpty) continue;
      if (firstOutboundTag.isEmpty) firstOutboundTag = tag;

      final isBuiltin = _xrayBuiltinProtocols.contains(proto);
      final ep = _extractXrayEndpoint(ob);
      outbounds[tag] = NativeCoreOutbound(
        tag: tag,
        protocol: proto,
        server: ep.$1,
        port: ep.$2,
        isBuiltInAction: isBuiltin,
      );
      if (!isBuiltin) proxyTags.add(tag);
    }

    final groups = <NativeCoreGroup>[];
    if (proxyTags.isNotEmpty) {
      // Xray's default outbound is always outbounds[0]; report it truthfully
      // even when outbounds[0] is a built-in freedom/blackhole outbound.
      groups.add(
        NativeCoreGroup(
          name: 'Xray Primary Outbound',
          type: 'outbound',
          selected: firstOutboundTag.isNotEmpty ? firstOutboundTag : proxyTags.first,
          members: proxyTags,
          editable: true,
        ),
      );
    }

    final routing = map['routing'] is Map
        ? (map['routing'] as Map).cast<String, Object?>()
        : null;
    final balancers = routing?['balancers'];
    if (balancers is List) {
      for (final b in balancers) {
        if (b is! Map) continue;
        final bm = b.cast<String, Object?>();
        final bTag = bm['tag']?.toString().trim() ?? '';
        final selectors = bm['selector'] is List
            ? (bm['selector'] as List).map((e) => e.toString()).toList()
            : const <String>[];
        if (bTag.isEmpty || selectors.isEmpty) continue;
        final matched = proxyTags
            .where((t) => selectors.any((prefix) => t.startsWith(prefix)))
            .toList();
        if (matched.isNotEmpty) {
          groups.add(
            NativeCoreGroup(
              name: bTag,
              type: 'balancer',
              selected: matched.first,
              members: matched,
              editable: false,
            ),
          );
        }
      }
    }

    return NativeCoreProxySnapshot(
      core: CoreKind.xray,
      groups: List.unmodifiable(groups),
      outbounds: Map.unmodifiable(outbounds),
    );
  }

  static (String, int) _extractXrayEndpoint(Map<String, Object?> ob) {
    final settings = ob['settings'];
    if (settings is! Map) return ('', 0);
    final s = settings.cast<String, Object?>();
    for (final key in const ['vnext', 'servers']) {
      final list = s[key];
      if (list is List && list.isNotEmpty && list.first is Map) {
        final first = (list.first as Map).cast<String, Object?>();
        final addr = first['address']?.toString().trim() ?? '';
        final p = first['port'];
        final port = p is int ? p : int.tryParse(p?.toString() ?? '') ?? 0;
        return (addr, port);
      }
    }
    return ('', 0);
  }

  /// Safely updates the active selection inside a native sing-box or Xray JSON
  /// config without deleting any routing rules, DNS settings, or REJECT/block rules.
  static String applySelection({
    required CoreKind core,
    required String rawJson,
    required String groupName,
    required String proxyName,
  }) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map) {
      throw const FormatException('原生配置根节点必须为 JSON 对象。');
    }
    final map = Map<String, Object?>.from(decoded.cast<String, Object?>());
    final rawOutbounds = map['outbounds'];
    if (rawOutbounds is! List || rawOutbounds.isEmpty) {
      throw const FormatException('原生配置缺少 outbounds。');
    }

    if (core == CoreKind.singBox) {
      var updated = false;
      final outbounds = <Object?>[];
      for (final entry in rawOutbounds) {
        if (entry is Map &&
            entry['tag']?.toString().trim() == groupName &&
            entry['type']?.toString().trim().toLowerCase() == 'selector') {
          final ob = Map<String, Object?>.from(entry.cast<String, Object?>());
          final members = (ob['outbounds'] is List)
              ? (ob['outbounds'] as List).map((e) => e.toString()).toList()
              : const <String>[];
          if (!members.contains(proxyName)) {
            throw FormatException('策略组 $groupName 中不存在节点 $proxyName。');
          }
          ob['default'] = proxyName;
          outbounds.add(ob);
          updated = true;
        } else {
          outbounds.add(entry);
        }
      }
      if (!updated) {
        if (groupName != 'Default Outbound') {
          throw FormatException('策略组 $groupName 为只读组或不存在，禁止改写全局默认出口。');
        }
        final hasTarget = rawOutbounds.any(
          (e) => e is Map && e['tag']?.toString().trim() == proxyName,
        );
        if (!hasTarget) {
          throw FormatException('sing-box 配置中未找到节点 $proxyName。');
        }
        final route = map['route'] is Map
            ? Map<String, Object?>.from((map['route'] as Map).cast<String, Object?>())
            : <String, Object?>{};
        route['final'] = proxyName;
        map['route'] = route;
      } else {
        map['outbounds'] = outbounds;
      }
      return const JsonEncoder.withIndent('  ').convert(map);
    }

    // Xray-core: promote chosen proxy outbound to index 0 (Xray's default outbound)
    // while keeping every routing rule and blackhole/freedom outbound untouched.
    final idx = rawOutbounds.indexWhere(
      (e) => e is Map && e['tag']?.toString().trim() == proxyName,
    );
    if (idx < 0) {
      throw FormatException('Xray-core 配置中未找到节点 $proxyName。');
    }
    final reordered = List<Object?>.from(rawOutbounds);
    final chosen = reordered.removeAt(idx);
    reordered.insert(0, chosen);
    map['outbounds'] = reordered;
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  /// Real bounded TCP connect latency probe for native JSON outbounds.
  /// Returns elapsed milliseconds (> 0) on success, or -1 on timeout/failure.
  static Future<int> probeTcpLatency(
    String host,
    int port, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    if (host.trim().isEmpty || port <= 0 || port > 65535) return -1;
    final sw = Stopwatch()..start();
    Socket? socket;
    try {
      socket = await Socket.connect(host.trim(), port, timeout: timeout);
      sw.stop();
      return sw.elapsedMilliseconds.clamp(1, 99999);
    } catch (_) {
      return -1;
    } finally {
      socket?.destroy();
    }
  }
}
