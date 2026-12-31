import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:yaml/yaml.dart';

import 'cores.dart';

/// APK choices come from native SHA checks, never from imported file paths.
class PackagedCore {
  static const _channel = MethodChannel('service');

  static Future<CoreManagerState> sync(
    CoreManagerState base, {
    CoreKind? target,
    String source = '',
  }) async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      target == null ? 'packagedCores' : 'selectPackagedCore',
      {'kind': target?.id, 'source': source},
    );
    if (result == null) throw StateError('Android 内核服务不可用');
    final active = CoreKind.fromId(result['selected'] as String)!;
    final installed = <CoreKind, CoreBinaryRecord>{
      CoreKind.mihomo: base.installed[CoreKind.mihomo]!,
    };
    for (final item in result['available'] as List) {
      final kind = CoreKind.fromId(item as String)!;
      installed[kind] = CoreBinaryRecord(
        id: 'apk-$item',
        kind: kind,
        version: CoreRegistry.adapterFor(kind)
            .capability
            .verifiedUpstreamVersion,
        channel: kind == CoreKind.mihomoSmart
            ? CoreChannel.beta
            : CoreChannel.stable,
        filePath: 'APK',
        sha256: (result['hashes'] as Map)[item] as String,
        sizeBytes: (result['sizes'] as Map)[item] as int,
        installedAt: DateTime.fromMillisecondsSinceEpoch(
          result['installedAt'] as int,
          isUtc: true,
        ),
        isBundled: true,
      );
    }
    final unavailable = result['running'] == true && result['healthy'] != true;
    if (target != null && unavailable) throw StateError('内核未就绪');
    return base.copyWith(
      activeCore: active,
      installed: installed,
      platformRestrictionNote: 'Android 内核随 APK 更新。代理页面切换节点后将自动预检并安全同步至当前运行内核。VPN 由内建网络层接管，其他内核使用本机认证端口，应用自身不经过该 VPN。外部后端暂时阻断无法保留域名策略的 UDP。未通过验证的内核不可选。',
      lastError: unavailable ? 'VPN 后端未就绪，转发已暂停。' : (installed.containsKey(active) ? null : '所选内核不可用，请重新选择。'),
      clearLastError: !unavailable && installed.containsKey(active),
    );
  }

  static final RegExp _shortIdUnquoted = RegExp(
    r'((?:^|[\s,{])short-id\s*:\s*)([0-9a-fA-F]+)([,\s}\r\n]|$)',
    multiLine: true,
  );

  /// Quotes unquoted numeric/hex `short-id` values before YAML parsing so
  /// leading zeros (e.g. `01234567`) are not truncated into odd-length ints.
  static String quoteShortIds(String yamlContent) {
    return yamlContent.replaceAllMapped(
      _shortIdUnquoted,
      (m) => '${m[1]}"${m[2]}"${m[3]}',
    );
  }

  /// Isolated Mihomo Smart configuration sanitizer. Never invokes sing-box or
  /// Xray translation logic and preserves all Smart-specific group fields
  /// (`type: smart`, `policy-priority`, `strategy`, `collectdata`, etc.) and
  /// all `REJECT` / routing rules intact.
  static Map<String, Object?> prepareSmartMap(
    String content, {
    bool hasLightGbmModel = false,
  }) {
    final normalizedContent = quoteShortIds(content);
    final report = CoreRegistry.adapterFor(CoreKind.mihomoSmart)
        .checkConfigCompatibility(
          normalizedContent,
          configMode: CoreConfigMode.unified,
        );
    if (!report.compatible) throw FormatException(report.errors.first);
    final Object? loaded;
    try {
      loaded = loadYaml(normalizedContent);
    } catch (e) {
      throw FormatException(
        YamlSafeSerializer.formatYamlError(
          e,
          sourceLabel: 'Mihomo Smart 订阅 YAML',
        ),
      );
    }
    if (loaded is! YamlMap) {
      throw const FormatException('Smart 配置必须是有效的 Clash/Mihomo YAML。');
    }
    final plain = (YamlSafeSerializer.toPlainObject(loaded) as Map)
        .cast<String, Object?>();
    final hasProxies =
        (plain['proxies'] is List && (plain['proxies'] as List).isNotEmpty) ||
        (plain['proxy-providers'] is Map &&
            (plain['proxy-providers'] as Map).isNotEmpty);
    if (!hasProxies) {
      throw const FormatException('Smart 配置缺少有效节点或节点订阅提供器。');
    }
    // Strip local listener, TUN, and external controller keys so Smart runs
    // cleanly as an isolated local authenticated SOCKS5/mixed backend.
    const strippedKeys = {
      'port',
      'mixed-port',
      'socks-port',
      'redir-port',
      'tproxy-port',
      'listeners',
      'tun',
      'external-controller',
      'external-controller-tls',
      'external-controller-unix',
      'external-controller-pipe',
      'external-ui',
      'external-ui-name',
      'external-ui-url',
      'secret',
      'authentication',
      'bind-address',
    };
    final sanitized = <String, Object?>{};
    for (final entry in plain.entries) {
      if (strippedKeys.contains(entry.key)) continue;
      if (entry.key == 'dns' && entry.value is Map) {
        final dns = Map<String, Object?>.from(entry.value as Map);
        dns.remove('listen');
        if (dns['enhanced-mode']?.toString().toLowerCase() == 'fake-ip') {
          dns.remove('enhanced-mode');
          dns.remove('fake-ip-range');
          dns.remove('fake-ip-filter');
          dns.remove('fake-ip-filter-mode');
        }
        if (dns['respect-rules'] == true) {
          final psns = dns['proxy-server-nameserver'];
          if (psns is! List || psns.isEmpty) {
            final defNs = dns['default-nameserver'];
            final ns = dns['nameserver'];
            dns['proxy-server-nameserver'] =
                (defNs is List && defNs.isNotEmpty)
                    ? defNs
                    : (ns is List && ns.isNotEmpty)
                        ? ns
                        : const ['223.5.5.5', '119.29.29.29'];
          }
        }
        sanitized['dns'] = dns;
        continue;
      }
      if (entry.key == 'ntp' && entry.value is Map) {
        final ntp = Map<String, Object?>.from(entry.value as Map);
        ntp['write-to-system'] = false;
        sanitized['ntp'] = ntp;
        continue;
      }
      if (entry.key == 'proxy-groups' && entry.value is List) {
        sanitized['proxy-groups'] = [
          for (final g in entry.value as List)
            if (!hasLightGbmModel &&
                g is Map &&
                g['type']?.toString().trim().toLowerCase() == 'smart' &&
                g['uselightgbm'] == true)
              (Map<String, Object?>.from(g.cast<String, Object?>())
                ..['uselightgbm'] = false)
            else
              g,
        ];
        continue;
      }
      if (entry.key == 'rules' && entry.value is List) {
        sanitized['rules'] = [
          for (final r in entry.value as List)
            r is String && RegExp(r'^FINAL\s*,', caseSensitive: false).hasMatch(r.trim())
                ? 'MATCH,${r.substring(r.indexOf(',') + 1).trim()}'
                : r,
        ];
        continue;
      }
      sanitized[entry.key] = entry.value;
    }
    sanitized['allow-lan'] = false;
    sanitized['geodata-mode'] = false;
    sanitized['geo-auto-update'] = false;
    sanitized['lgbm-auto-update'] = false;
    return sanitized;
  }

  /// Generates clean multi-line `yaml.v3`-safe YAML for Mihomo Smart (no `\/`
  /// escaping, preserving line numbers for `mihomo -t` diagnostics).
  static String prepareSmartYaml(
    String content, {
    int? mixedPort,
    bool hasLightGbmModel = false,
  }) {
    final sanitized = prepareSmartMap(
      content,
      hasLightGbmModel: hasLightGbmModel,
    );
    if (mixedPort != null) {
      sanitized['mixed-port'] = mixedPort;
    }
    return YamlSafeSerializer.encode(sanitized);
  }

  /// Isolated Concord configuration sanitizer for Android's in-process
  /// `libconcord.so` (C ABI/JNI) backend. Preserves all Clash routing rules,
  /// `REJECT`, `dialer-proxy`, `type: smart` groups, `rule-providers`, and
  /// `proxy-providers` while rejecting removed `type: relay` or broken
  /// `dialer-proxy` chains and stripping conflicting listener/TUN/controller keys.
  static Map<String, Object?> prepareConcordMap(String content) {
    final normalizedContent = ConcordAdapter.normalizeYamlForParse(content);
    final report = CoreRegistry.adapterFor(CoreKind.concord)
        .checkConfigCompatibility(
          normalizedContent,
          configMode: CoreConfigMode.unified,
        );
    if (!report.compatible) throw FormatException(report.errors.first);
    final Object? loaded;
    try {
      loaded = loadYaml(normalizedContent);
    } catch (e) {
      throw FormatException(
        YamlSafeSerializer.formatYamlError(
          e,
          sourceLabel: 'Concord 订阅 YAML',
        ),
      );
    }
    if (loaded is! YamlMap) {
      throw const FormatException('Concord 配置必须是有效的 Clash YAML。');
    }
    final plain = (YamlSafeSerializer.toPlainObject(loaded) as Map)
        .cast<String, Object?>();
    final hasProxies =
        (plain['proxies'] is List && (plain['proxies'] as List).isNotEmpty) ||
        (plain['proxy-providers'] is Map &&
            (plain['proxy-providers'] as Map).isNotEmpty);
    if (!hasProxies) {
      throw const FormatException('Concord 配置缺少有效节点或节点订阅提供器。');
    }
    const strippedKeys = {
      'port',
      'mixed-port',
      'socks-port',
      'redir-port',
      'tproxy-port',
      'listeners',
      'tun',
      'external-controller',
      'external-controller-tls',
      'external-controller-unix',
      'external-controller-pipe',
      'external-controller-cors',
      'external-ui',
      'external-ui-name',
      'external-ui-url',
      'external-doh-server',
      'iptables',
      'secret',
      'authentication',
      'bind-address',
    };
    final sanitized = <String, Object?>{};
    for (final entry in plain.entries) {
      if (strippedKeys.contains(entry.key)) continue;
      if (entry.key == 'dns' && entry.value is Map) {
        final dns = Map<String, Object?>.from(entry.value as Map);
        dns.remove('listen');
        if (dns['enhanced-mode']?.toString().toLowerCase() == 'fake-ip') {
          dns.remove('enhanced-mode');
          dns.remove('fake-ip-range');
          dns.remove('fake-ip-filter');
          dns.remove('fake-ip-filter-mode');
        }
        sanitized['dns'] = dns;
        continue;
      }
      if (entry.key == 'ntp' && entry.value is Map) {
        final ntp = Map<String, Object?>.from(entry.value as Map);
        ntp['write-to-system'] = false;
        sanitized['ntp'] = ntp;
        continue;
      }
      if (entry.key == 'proxy-groups' && entry.value is List) {
        sanitized['proxy-groups'] = [
          for (final g in entry.value as List)
            if (g is Map &&
                g['type']?.toString().trim().toLowerCase() == 'smart' &&
                g.containsKey('uselightgbm'))
              (Map<String, Object?>.from(g.cast<String, Object?>())
                ..remove('uselightgbm'))
            else
              g,
        ];
        continue;
      }
      if (entry.key == 'rules' && entry.value is List) {
        sanitized['rules'] = [
          for (final r in entry.value as List)
            r is String &&
                    RegExp(r'^FINAL\s*,', caseSensitive: false).hasMatch(r.trim())
                ? 'MATCH,${r.substring(r.indexOf(',') + 1).trim()}'
                : r,
        ];
        continue;
      }
      sanitized[entry.key] = entry.value;
    }
    ConcordAdapter.sanitizeProviderPaths(sanitized, <String>[]);
    sanitized['allow-lan'] = false;
    sanitized['geodata-mode'] = false;
    sanitized['geo-auto-update'] = false;
    return sanitized;
  }

  static String prepare(CoreKind kind, String content, CoreConfigMode mode) {
    if (kind == CoreKind.mihomoSmart) {
      return jsonEncode(prepareSmartMap(content));
    }
    if (kind == CoreKind.concord) {
      return jsonEncode(prepareConcordMap(content));
    }
    final normalizedContent = kind.isMihomoFamily
        ? quoteShortIds(content)
        : content;
    final report = CoreRegistry.adapterFor(kind)
        .checkConfigCompatibility(normalizedContent, configMode: mode);
    if (!report.compatible) throw FormatException(report.errors.first);
    if (kind == CoreKind.mihomo) return '';
    if (mode == CoreConfigMode.native) {
      final raw = jsonDecode(content) as Map;
      final inputs = raw['inbounds'] as List;
      final input = inputs.first as Map;
      final sb = kind == CoreKind.singBox;
      final tag = sb ? 'mixed-in' : 'socks-in';
      if (inputs.length != 1 ||
          (input['tag'] ?? tag) != tag ||
          (sb
              ? !['mixed', 'socks'].contains(input['type'])
              : input['protocol'] != 'socks') ||
          input.keys.any(
            (k) => !const [
              'type',
              'tag',
              'protocol',
              'listen',
              'listen_port',
              'port',
            ].contains(k),
          ) ||
          raw.containsKey('services') ||
          raw.containsKey('api') ||
          raw.containsKey('experimental')) {
        throw const FormatException(
          'Android VPN 仅支持单个标准 SOCKS 入站，不能替换自定义入站、服务或控制接口。',
        );
      }
      return content;
    }
    final translated = kind == CoreKind.singBox
        ? UnifiedConfigAdapter.translateToSingBox(content)
        : UnifiedConfigAdapter.translateToXray(content);
    return translated.outputContent!;
  }
}
