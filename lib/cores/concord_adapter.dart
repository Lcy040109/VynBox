import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';

import 'config_adapter.dart';
import 'core_registry.dart';
import 'core_types.dart';
import 'yaml_serializer.dart';

/// Official verified release metadata for Concord (Rust proxy core).
class ConcordReleaseInfo {
  static const String repo = 'concord-net/concord';
  static const String pinnedTag = 'v0.1.1+3';
  static const String pinnedCommit = 'fcd534e14290150415c52bff02509ad330499105';
  static const String license = 'GPL-3.0-or-later';

  static const Map<String, String> pinnedAssets = {
    'windows-x64': 'concord-v0.1.1.3-x86_64-pc-windows-msvc.exe',
    'windows-arm64': 'concord-v0.1.1.3-aarch64-pc-windows-msvc.exe',
    'macos-arm64': 'concord-v0.1.1.3-aarch64-apple-darwin',
    'macos-x64': 'concord-v0.1.1.3-x86_64-apple-darwin',
    'linux-arm64-musl': 'concord-v0.1.1.3-aarch64-unknown-linux-musl',
    'linux-x64-musl': 'concord-v0.1.1.3-x86_64-unknown-linux-musl',
  };

  static const Map<String, String> pinnedSha256 = {
    'concord-v0.1.1.3-x86_64-pc-windows-msvc.exe':
        'f1f4bdc92fa0b06cf4cd639998fe8493a400c2288c431529c981d642d58d674b',
    'concord-v0.1.1.3-aarch64-pc-windows-msvc.exe':
        '2f728d214400885da74f040e6cc7a5c3ba019fb9d0cea5b4b2c5351d14a7951a',
    'concord-v0.1.1.3-aarch64-apple-darwin':
        '63ce5f73edd5478e2ff8ca7e78c97e0e240a9b616a718733059dbdf00830b794',
    'concord-v0.1.1.3-x86_64-apple-darwin':
        'c5d2b139020c708194d396a6fe09dbe576999c4ad122b89bb4a5cdf856fd9fb8',
    'concord-v0.1.1.3-aarch64-unknown-linux-musl':
        '05bb3193f2be25218bdc68857bb457c1333444fcf826c213e30964d8f2698a12',
    'concord-v0.1.1.3-x86_64-unknown-linux-musl':
        'fe3855ab200091af5bee9807839037959765fdaa38fd67553a9657b7375ccabc',
  };
}

/// Real VynBox adapter for the Concord Rust proxy core (`v0.1.1+3`).
///
/// Concord natively reads Clash YAML profiles (including `type: smart` without
/// ML models, `dialer-proxy`, `rule-providers`, `proxy-providers`, DNS/Fake-IP,
/// TUN, and NaiveProxy) and exposes both JSON-RPC 2.0 (host mode) and Clash
/// REST API (standalone `concord run -c <file> -d <dir>` mode).
class ConcordAdapter extends CoreAdapter {
  static const CoreCapability _capability = CoreCapability(
    kind: CoreKind.concord,
    status: CoreIntegrationStatus.activeBuiltIn,
    isVariantOfMihomo: false,
    upstreamRepo: ConcordReleaseInfo.repo,
    license: ConcordReleaseInfo.license,
    verifiedUpstreamVersion: ConcordReleaseInfo.pinnedTag,
    supportsSmartGroup: true,
    supportsRuleProviders: true,
    supportsDialerProxy: true,
    supportsLegacyRelayGroup: false,
    supportsTun: true,
    supportsNativeIpc: false,
    protocols: [
      'SOCKS4/SOCKS5',
      'HTTP/HTTPS',
      'Shadowsocks',
      'Shadowsocks-2022',
      'ShadowsocksR',
      'VMess',
      'VLESS',
      'Trojan',
      'Hysteria',
      'Hysteria2',
      'TUIC',
      'AnyTLS',
      'Snell',
      'WireGuard',
      'OpenVPN',
      'NaiveProxy',
      'MASQUE',
      'SSH',
    ],
  );

  static final RegExp _escapedSlashInDoubleQuote = RegExp(r'"(?:\\.|[^"\\])*\\/(?:\\.|[^"\\])*"');

  static const Set<String> _droppedDesktopKeys = {
    'external-controller-tls',
    'external-controller-unix',
    'external-controller-pipe',
    'external-controller-cors',
    'external-ui',
    'external-ui-name',
    'external-ui-url',
    'external-doh-server',
    'iptables',
  };

  @override
  CoreKind get kind => CoreKind.concord;

  @override
  CoreCapability get capability => _capability;

  @override
  bool isBinarySwapSupportedOn({required bool isAndroid}) => !isAndroid;

  @override
  String? activationBlocker({required bool isAndroid}) => isAndroid
      ? 'Android 平台受系统 W^X 安全策略限制，Concord 通过随 APK 内置的 libconcord.so（进程内 C ABI/JNI）运行，不支持外部动态导入二进制。'
      : null;

  /// Normalizes unquoted hexadecimal `short-id` scalars and UTF-8 BOM before YAML parsing so
  /// values like `01234567` are preserved as strings instead of octal/int numbers.
  static String normalizeYamlForParse(String rawYaml) =>
      YamlSafeSerializer.normalizeYamlSource(rawYaml);

  /// Returns true when a provider `path` would be rejected by Concord's strict
  /// home-directory confinement (`docs/compatibility.md`: absolute path, `..`
  /// traversal, drive prefix, or `etag-cache/`).
  static bool isUnsafeConcordProviderPath(String rawPath) {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty) return false;
    final norm = trimmed.replaceAll('\\', '/');
    if (norm.startsWith('/') || RegExp(r'^[A-Za-z]:').hasMatch(norm)) {
      return true;
    }
    final segments = norm.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.any((s) => s == '..')) return true;
    if (segments.isNotEmpty && segments.first.toLowerCase() == 'etag-cache') {
      return true;
    }
    return false;
  }

  /// Rewrites escaping/absolute `rule-providers.*.path` and `proxy-providers.*.path`
  /// entries in the runtime copy ONLY (never mutating the user's original YAML)
  /// so Concord never silently falls back to its built-in empty default config.
  static void sanitizeProviderPaths(
    Map<String, Object?> doc,
    List<String> warnings,
  ) {
    for (final section in const [
      ('rule-providers', 'providers/rule'),
      ('proxy-providers', 'providers/proxy'),
    ]) {
      final rawProviders = doc[section.$1];
      if (rawProviders is! Map) continue;
      final updated = <String, Object?>{};
      for (final entry in rawProviders.entries) {
        final name = entry.key.toString();
        final value = entry.value;
        if (value is! Map) {
          updated[name] = value;
          continue;
        }
        final map = Map<String, Object?>.from(value.cast<String, Object?>());
        final rawPath = map['path']?.toString().trim() ?? '';
        if (rawPath.isNotEmpty && isUnsafeConcordProviderPath(rawPath)) {
          final safeBase = name
              .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_')
              .replaceAll(RegExp(r'^_+|_+$'), '');
          final ext = rawPath.toLowerCase().endsWith('.mrs')
              ? '.mrs'
              : (rawPath.toLowerCase().endsWith('.txt') ||
                      rawPath.toLowerCase().endsWith('.list'))
                  ? '.txt'
                  : '.yaml';
          final safeName = safeBase.isEmpty ? 'provider_${updated.length}' : safeBase;
          final remapped = '${section.$2}/$safeName$ext';
          map['path'] = remapped;
          warnings.add(
            '${section.$1}["$name"] 的路径 "$rawPath" 超出 Concord home 目录安全边界，运行副本已重定向至 "$remapped"（原始 YAML 文件未修改）。',
          );
        }
        updated[name] = map;
      }
      doc[section.$1] = updated;
    }
  }

  /// Checks whether [rawYaml] contains double-quoted `\/` escapes that trigger
  /// `yaml: found unknown escape character` in strict Go YAML parsers.
  static bool containsEscapedSlash(String rawYaml) =>
      _escapedSlashInDoubleQuote.hasMatch(rawYaml);

  @override
  CoreCompatibilityReport checkConfigCompatibility(
    String configContent, {
    CoreConfigMode configMode = CoreConfigMode.unified,
  }) {
    final trimmed = configContent.trim();
    if (trimmed.isEmpty) {
      return const CoreCompatibilityReport(
        targetCore: CoreKind.concord,
        compatible: false,
        errors: ['配置内容为空，无法使用 Concord。'],
      );
    }

    final normalized = normalizeYamlForParse(trimmed);
    Object? parsed;
    try {
      parsed = loadYaml(normalized);
    } catch (e) {
      return CoreCompatibilityReport(
        targetCore: CoreKind.concord,
        compatible: false,
        errors: [
          YamlSafeSerializer.formatYamlError(e, sourceLabel: 'Concord Clash YAML'),
        ],
      );
    }

    if (parsed is! YamlMap) {
      return const CoreCompatibilityReport(
        targetCore: CoreKind.concord,
        compatible: false,
        errors: ['Concord 顶层配置必须为 YAML 映射对象。'],
      );
    }

    // Expand YAML 1.1 `<<` merge keys cleanly so nodes/groups/providers using
    // anchors are inspected accurately rather than seeing unexpanded `<<`.
    final plainDoc = (YamlSafeSerializer.toPlainObject(parsed) as Map)
        .cast<String, Object?>();

    final errors = <String>[];
    final warnings = <String>[];
    final smartGroups = <String>[];
    final relayGroups = <String>[];
    final groupDialerProxies = <String>[];

    if (containsEscapedSlash(trimmed)) {
      warnings.add(
        '检测到双引号中包含 \\/ 转义字符；Concord 适配层将通过 YamlSafeSerializer 重序列化为标准 YAML 1.2 以避免 yaml: found unknown escape character。',
      );
    }

    for (final key in _droppedDesktopKeys) {
      if (plainDoc.containsKey(key)) {
        warnings.add('Concord 独立模式不启用 $key，生成运行配置时将明确移除并记录告警。');
      }
    }

    final knownNames = <String>{'DIRECT', 'REJECT', 'REJECT-DROP', 'PASS', 'COMPATIBLE'};
    final dialerRefs = <(String nodeName, String dialerTarget)>[];

    final rawProxies = plainDoc['proxies'];
    if (rawProxies is List) {
      for (final entry in rawProxies) {
        if (entry is! Map) continue;
        final name = entry['name']?.toString().trim() ?? '';
        final type = entry['type']?.toString().trim().toLowerCase() ?? '';
        if (name.isNotEmpty) knownNames.add(name);
        if (type == 'tailscale') {
          warnings.add(
            '节点 "$name" 使用 type: tailscale；Concord 要求通过顶层 mesh.tailscale 配置（原节点会被置旁路告警）。',
          );
        }
        final dp = entry['dialer-proxy']?.toString().trim();
        if (dp != null && dp.isNotEmpty) {
          dialerRefs.add((name, dp));
        }
      }
    }

    final rawGroups = plainDoc['proxy-groups'];
    final groupMembers = <String, List<String>>{};
    if (rawGroups is List) {
      for (final entry in rawGroups) {
        if (entry is! Map) continue;
        final name = entry['name']?.toString().trim() ?? '(unnamed)';
        final type = entry['type']?.toString().trim().toLowerCase() ?? '';
        knownNames.add(name);
        final members = <String>[];
        if (entry['proxies'] is List) {
          for (final m in entry['proxies'] as List) {
            final ms = m?.toString().trim() ?? '';
            if (ms.isNotEmpty) members.add(ms);
          }
        }
        groupMembers[name] = members;
        if (type == 'smart') {
          smartGroups.add(name);
          if (entry['uselightgbm'] == true) {
            warnings.add(
              '策略组 "$name" 启用了 uselightgbm；Concord 原生支持 smart 评分逻辑，不使用 LightGBM 模型文件。',
            );
          }
        } else if (type == 'relay') {
          relayGroups.add(name);
          errors.add(
            '策略组 "$name" 使用已移除的 type: relay；请在单个节点上配置 dialer-proxy 实现链式代理。',
          );
        }
        if (entry.containsKey('dialer-proxy')) {
          groupDialerProxies.add(name);
          warnings.add(
            '策略组 "$name" 在组级别设置了 dialer-proxy；请在具体落地节点上设置 dialer-proxy。',
          );
        }
      }
    }

    // Validate dialer-proxy references against inline nodes/groups (skipping
    // provider-backed configs where targets may come from proxy-providers).
    final hasProviders = plainDoc['proxy-providers'] is Map &&
        (plainDoc['proxy-providers'] as Map).isNotEmpty;
    if (!hasProviders) {
      final directEdge = <String, String>{};
      for (final (nodeName, target) in dialerRefs) {
        if (!knownNames.contains(target)) {
          errors.add(
            '节点 "$nodeName" 的 dialer-proxy "$target" 不存在，已阻止静默降级为直连。',
          );
        } else if (nodeName == target) {
          errors.add('节点 "$nodeName" 的 dialer-proxy 指向自身，存在环路。');
        } else {
          directEdge[nodeName] = target;
        }
      }
      // Simple cycle detection for node-to-node dialer-proxy chains.
      for (final start in directEdge.keys) {
        final seen = <String>{start};
        var cur = directEdge[start];
        while (cur != null && directEdge.containsKey(cur)) {
          if (!seen.add(cur)) {
            errors.add('检测到 dialer-proxy 链式代理环路：$start -> $cur。');
            break;
          }
          cur = directEdge[cur];
        }
      }
    }

    // Reject rules & FINAL check: never allow silently dropping REJECT rules.
    if (plainDoc['rules'] is List && (plainDoc['rules'] as List).isNotEmpty) {
      var warnedFinal = false;
      var warnedAsn = false;
      for (final r in plainDoc['rules'] as List) {
        final line = r?.toString().trim() ?? '';
        if (line.isEmpty) continue;
        final upper = line.toUpperCase();
        if (!warnedFinal && RegExp(r'^FINAL\s*,').hasMatch(upper)) {
          warnedFinal = true;
          warnings.add('规则包含旧版 FINAL 兜底写法，Concord 运行副本将自动等价转换为 MATCH（原始 YAML 不变）。');
        }
        if (upper.startsWith('GEOSITE,')) {
          continue;
        }
        if (!warnedAsn && (upper.startsWith('IP-ASN,') || upper.startsWith('SRC-IP-ASN,'))) {
          warnedAsn = true;
          warnings.add('规则包含 $line；Concord 需要 home 目录中存在 ASN.mmdb 才能匹配。');
        }
      }
    }

    // Check provider paths that escape Concord's home directory confinement.
    for (final section in const ['rule-providers', 'proxy-providers']) {
      final map = plainDoc[section];
      if (map is! Map) continue;
      for (final entry in map.entries) {
        if (entry.value is! Map) continue;
        final rawPath = (entry.value as Map)['path']?.toString().trim() ?? '';
        if (rawPath.isNotEmpty && isUnsafeConcordProviderPath(rawPath)) {
          warnings.add(
            '$section["${entry.key}"] 的路径 "$rawPath" 超出 Concord home 目录，运行时将安全重定向至隔离缓存目录（原始文件不变）。',
          );
        }
      }
    }

    return CoreCompatibilityReport(
      targetCore: CoreKind.concord,
      compatible: errors.isEmpty,
      errors: List.unmodifiable(errors),
      warnings: List.unmodifiable(warnings),
      detectedSmartGroups: List.unmodifiable(smartGroups),
      detectedLegacyRelayGroups: List.unmodifiable(relayGroups),
      detectedGroupDialerProxy: List.unmodifiable(groupDialerProxies),
    );
  }

  /// Structurally parses [rawYaml] and serializes a Concord-safe Clash YAML
  /// document using [YamlSafeSerializer] (preserving all rules, `REJECT`,
  /// `dialer-proxy`, `type: smart`, DNS, and providers while eliminating `\/`
  /// escape bugs and stripping unsupported standalone controller/iptables keys).
  static ConfigTranslationResult prepareRuntimeYaml(
    String rawYaml, {
    int? overrideMixedPort,
    String? overrideMode,
    String? controllerAddress,
    String? controllerSecret,
    bool allowLan = false,
    bool disableTun = true,
  }) {
    final adapter = ConcordAdapter();
    final compat = adapter.checkConfigCompatibility(rawYaml);
    if (!compat.compatible) {
      return ConfigTranslationResult(
        targetCore: CoreKind.concord,
        configMode: CoreConfigMode.unified,
        success: false,
        errors: compat.errors,
        warnings: compat.warnings,
      );
    }

    final normalized = normalizeYamlForParse(rawYaml.trim());
    final parsed = loadYaml(normalized);
    if (parsed is! YamlMap) {
      return const ConfigTranslationResult(
        targetCore: CoreKind.concord,
        configMode: CoreConfigMode.unified,
        success: false,
        errors: ['Concord 顶层配置必须为 YAML 映射对象。'],
      );
    }

    final plain = (YamlSafeSerializer.toPlainObject(parsed) as Map)
        .cast<String, Object?>();
    final doc = Map<String, Object?>.from(plain);
    final warnings = List<String>.from(compat.warnings);

    // Strip keys that Concord standalone refuses or ignores with divergent behavior.
    for (final key in _droppedDesktopKeys) {
      doc.remove(key);
    }

    // Rewrite out-of-home rule-providers / proxy-providers paths safely in the
    // runtime copy ONLY so Concord never falls back to its built-in empty config.
    sanitizeProviderPaths(doc, warnings);

    if (overrideMixedPort != null && overrideMixedPort > 0) {
      doc['mixed-port'] = overrideMixedPort;
      doc.remove('port');
      doc.remove('socks-port');
    } else if (doc['mixed-port'] == null &&
        doc['port'] == null &&
        doc['socks-port'] == null) {
      doc['mixed-port'] = UnifiedConfigAdapter.defaultMixedPort;
    }

    if (overrideMode != null &&
        const ['rule', 'global', 'direct'].contains(overrideMode.toLowerCase())) {
      doc['mode'] = overrideMode.toLowerCase();
    }

    doc['allow-lan'] = allowLan;

    // Prevent Concord from blocking startup trying to download GeoIP.dat or
    // auto-update geo databases over an unproxied network before opening the
    // proxy port (VynBox seeds offline geoip.metadb / GeoSite.dat / ASN.mmdb).
    doc['geo-auto-update'] = false;
    if (doc['geodata-mode'] == true) {
      doc['geodata-mode'] = false;
      warnings.add(
        'Concord 运行配置已禁用 geodata-mode（改用内置离线 geoip.metadb），避免启动期联网拉取 GeoIP.dat 超时。',
      );
    }

    // Never allow subscription NTP settings to mutate host system clock.
    if (doc['ntp'] is Map) {
      final ntp = Map<String, Object?>.from((doc['ntp'] as Map).cast<String, Object?>());
      ntp['write-to-system'] = false;
      doc['ntp'] = ntp;
    }

    if (disableTun) {
      doc.remove('tun');
      if (doc['dns'] is Map) {
        final dns = Map<String, Object?>.from((doc['dns'] as Map).cast<String, Object?>());
        final listen = dns['listen']?.toString().trim() ?? '';
        // Strip privileged DNS port bindings (e.g. :53) in non-TUN desktop mode
        // so non-admin runs never fail or clash with Windows ICS / local DNS.
        if (listen.isNotEmpty) {
          final colon = listen.lastIndexOf(':');
          final port = colon > 0 ? int.tryParse(listen.substring(colon + 1)) : null;
          if (port != null && port <= 1023) {
            dns.remove('listen');
          }
        }
        doc['dns'] = dns;
      }
    } else {
      final existingTun = doc['tun'] is Map
          ? Map<String, Object?>.from((doc['tun'] as Map).cast<String, Object?>())
          : <String, Object?>{};
      existingTun['enable'] = true;
      existingTun.putIfAbsent('auto-route', () => true);
      existingTun.putIfAbsent('auto-detect-interface', () => true);
      existingTun.putIfAbsent('dns-hijack', () => const ['any:53']);
      doc['tun'] = existingTun;
    }

    if (controllerAddress != null && controllerAddress.trim().isNotEmpty) {
      doc['external-controller'] = controllerAddress.trim();
      doc['secret'] = controllerSecret ?? '';
    }

    // Normalize legacy Clash `FINAL,<target>` rule into Concord-native `MATCH,<target>`.
    if (doc['rules'] is List) {
      doc['rules'] = [
        for (final r in doc['rules'] as List)
          r is String && RegExp(r'^FINAL\s*,', caseSensitive: false).hasMatch(r.trim())
              ? 'MATCH,${r.substring(r.indexOf(',') + 1).trim()}'
              : r,
      ];
    }

    // Never allow `uselightgbm: true` to mislead users on Concord; Concord runs
    // its native Smart scoring algorithm without LightGBM model files.
    final rawGroups = doc['proxy-groups'];
    if (rawGroups is List) {
      doc['proxy-groups'] = [
        for (final g in rawGroups)
          if (g is Map &&
              g['type']?.toString().trim().toLowerCase() == 'smart' &&
              g.containsKey('uselightgbm'))
            (Map<String, Object?>.from(g.cast<String, Object?>())
              ..remove('uselightgbm'))
          else
            g,
      ];
    }

    final translatedNodes = <String>[];
    Map<String, Object?>? promotedTailscale;
    if (doc['proxies'] is List) {
      final keptProxies = <Object?>[];
      for (final item in doc['proxies'] as List) {
        if (item is Map) {
          final n = item['name']?.toString().trim() ?? '';
          final t = item['type']?.toString().trim().toLowerCase() ?? '';
          if (t == 'tailscale') {
            promotedTailscale ??= _buildConcordTailscaleBlock(
              item.cast<String, Object?>(),
            );
            continue;
          }
          if (n.isNotEmpty) translatedNodes.add(n);
        }
        keptProxies.add(item);
      }
      doc['proxies'] = keptProxies;
    }

    if (promotedTailscale != null) {
      final existingMesh = doc['mesh'] is Map
          ? Map<String, Object?>.from((doc['mesh'] as Map).cast<String, Object?>())
          : <String, Object?>{};
      if (!existingMesh.containsKey('tailscale')) {
        existingMesh['tailscale'] = promotedTailscale;
        doc['mesh'] = existingMesh;
      }
    }

    final encoded = YamlSafeSerializer.encode(doc);
    return ConfigTranslationResult(
      targetCore: CoreKind.concord,
      configMode: CoreConfigMode.unified,
      success: true,
      outputContent: encoded,
      warnings: List.unmodifiable(warnings),
      translatedNodes: List.unmodifiable(translatedNodes),
    );
  }

  static Map<String, Object?> _buildConcordTailscaleBlock(
    Map<String, Object?> node,
  ) {
    final block = <String, Object?>{
      'enable': true,
      'hostname': (node['hostname']?.toString().trim().isNotEmpty == true)
          ? node['hostname'].toString().trim()
          : 'vynbox',
      'accept-routes': node['accept-routes'] != false,
      'ephemeral': node['ephemeral'] == true,
    };
    final authKey = node['auth-key']?.toString().trim() ?? '';
    if (authKey.isNotEmpty) block['auth-key'] = authKey;
    final controlUrl = node['control-url']?.toString().trim() ?? '';
    if (controlUrl.isNotEmpty) block['control-url'] = controlUrl;
    final exitNode = node['exit-node']?.toString().trim() ?? '';
    if (exitNode.isNotEmpty) {
      block['exit-node'] = exitNode;
      if (node['exit-node-allow-lan-access'] == true) {
        block['exit-node-allow-lan-access'] = true;
      }
    }
    return block;
  }
}

/// Checks Concord official GitHub Releases and verifies downloaded updates
/// against the release's `SHA256SUMS` file.
class ConcordUpdateChecker {
  static Future<({String tag, String assetName, String downloadUrl, String? sha256})?>
  checkLatestRelease({
    required String assetKey,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final assetTemplate = ConcordReleaseInfo.pinnedAssets[assetKey];
    if (assetTemplate == null) return null;

    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final uri = Uri.https(
        'api.github.com',
        '/repos/${ConcordReleaseInfo.repo}/releases/latest',
      );
      final req = await client.getUrl(uri).timeout(timeout);
      req.headers.set(HttpHeaders.userAgentHeader, 'VynBox-CoreManager');
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      final res = await req.close().timeout(timeout);
      if (res.statusCode != 200) return null;
      final body = await res
          .transform(const Utf8Decoder(allowMalformed: true))
          .join()
          .timeout(timeout);
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      final tag = decoded['tag_name']?.toString().trim() ?? '';
      if (tag.isEmpty) return null;
      // Concord release asset filenames replace `+` with `.`.
      final fileTag = tag.replaceAll('+', '.');
      final expectedSuffix = assetTemplate.replaceFirst(
        RegExp(r'^concord-v[^-]+-'),
        'concord-$fileTag-',
      );
      String? downloadUrl;
      String? sumsUrl;
      String? assetDigest;
      final assets = decoded['assets'];
      if (assets is List) {
        for (final a in assets) {
          if (a is! Map) continue;
          final name = a['name']?.toString() ?? '';
          if (name == expectedSuffix) {
            downloadUrl = a['browser_download_url']?.toString();
            final d = a['digest']?.toString() ?? '';
            if (d.startsWith('sha256:')) assetDigest = d.substring(7).toLowerCase();
          } else if (name == 'SHA256SUMS') {
            sumsUrl = a['browser_download_url']?.toString();
          }
        }
      }
      if (downloadUrl == null) return null;

      if (assetDigest == null && sumsUrl != null) {
        final sReq = await client.getUrl(Uri.parse(sumsUrl)).timeout(timeout);
        sReq.headers.set(HttpHeaders.userAgentHeader, 'VynBox-CoreManager');
        final sRes = await sReq.close().timeout(timeout);
        if (sRes.statusCode == 200) {
          final sumsText = await sRes
              .transform(const Utf8Decoder(allowMalformed: true))
              .join()
              .timeout(timeout);
          for (final line in sumsText.split('\n')) {
            final parts = line.trim().split(RegExp(r'\s+'));
            if (parts.length >= 2 &&
                parts[1].replaceFirst('*', '') == expectedSuffix &&
                RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(parts[0])) {
              assetDigest = parts[0].toLowerCase();
              break;
            }
          }
        }
      }

      return (
        tag: tag,
        assetName: expectedSuffix,
        downloadUrl: downloadUrl,
        sha256: assetDigest,
      );
    } finally {
      client.close(force: true);
    }
  }
}
