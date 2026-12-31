import 'dart:async';
import 'dart:io';

import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/models.dart';

import 'concord_controller.dart';
import 'core_manager.dart';
import 'core_types.dart';
import 'packaged_core.dart';
import 'smart_profile_validator.dart';

/// Independent per-core node reading, group synchronization, mode sync, and
/// delay testing bridge for all five VynBox cores:
/// 1. Concord (Desktop Clash REST / Android JSON-RPC `proxy.groups` / `delay.test`)
/// 2. Mihomo (Native IPC / JNI)
/// 3. Mihomo Smart (Desktop & Android authenticated loopback Clash REST)
/// 4. sing-box (Unified YAML parser / Native JSON + real proxy RTT probe)
/// 5. Xray-core (Unified YAML parser / Native JSON + real proxy RTT probe)
///
/// Guarantees:
/// - Never fabricates mock nodes or synthetic latency numbers.
/// - Never queries ordinary Mihomo IPC as a substitute for Concord / Smart /
///   sing-box / Xray when those cores are active.
/// - Always falls back to honest structural parsing of the user's unmodified
///   active profile YAML when an external core is idle (stopped), so the Proxies
///   page never shows "No Proxies" merely because a non-Mihomo core is selected.
class CoreProxyBridge {
  const CoreProxyBridge._();

  /// Resolves the authoritative proxy groups for [activeCore].
  ///
  /// - When [activeCore] is running with a live control plane (Concord Desktop
  ///   REST, Concord Android JSON-RPC, Mihomo Smart Desktop/Android REST, or
  ///   Mihomo IPC), queries the LIVE engine first so runtime `now` selections and
  ///   provider-populated nodes are accurately reflected.
  /// - When idle (stopped) or if live query fails while transitioning, parses
  ///   the unmodified active profile YAML cleanly without invoking ordinary
  ///   Mihomo's parser (preventing `type: smart` / Concord field rejections from
  ///   blanking out the UI).
  static Future<List<Group>> loadGroups({
    required CoreKind activeCore,
    required bool isAndroid,
    required bool isDesktop,
    required CoreManager? coreManager,
    required Future<String?> Function() readProfileYaml,
    required Map<String, String> selectedMap,
    required Future<List<Group>> Function() readMihomoGroups,
  }) async {
    switch (activeCore) {
      case CoreKind.concord:
        // 1. Desktop live Concord REST `/proxies`
        if (isDesktop &&
            coreManager != null &&
            coreManager.externalRunner.isRunning &&
            coreManager.externalRunner.runningCore == CoreKind.concord &&
            coreManager.concordController != null) {
          final live = await _retryLiveRestGroups(coreManager.concordController!);
          if (live.isNotEmpty) return live;
        }
        // 2. Android live Concord JSON-RPC `proxy.groups`
        if (isAndroid) {
          try {
            final live = await PackagedCore.fetchBackendProxyGroups();
            if (live.isNotEmpty) return live;
          } catch (_) {}
        }
        // 3. Idle (or initial load before VPN/process starts): parse the user's
        //    real unmodified Clash/Concord YAML directly.
        final concordYaml = await _safeReadYaml(readProfileYaml);
        if (concordYaml != null && concordYaml.trim().isNotEmpty) {
          final parsed = SmartProfileValidator.extractGroupsFromYaml(
            concordYaml,
            selectedMap: selectedMap,
          );
          if (parsed.isNotEmpty) return parsed;
        }
        return const [];

      case CoreKind.mihomoSmart:
        // 1. Desktop live Mihomo Smart Clash REST `/proxies`
        if (isDesktop &&
            coreManager != null &&
            coreManager.externalRunner.isRunning &&
            coreManager.externalRunner.runningCore == CoreKind.mihomoSmart &&
            coreManager.smartController != null) {
          final live = await _retryLiveRestGroups(coreManager.smartController!);
          if (live.isNotEmpty) return live;
        }
        // 2. Android live Mihomo Smart Clash REST `/proxies`
        if (isAndroid) {
          try {
            final live = await PackagedCore.fetchBackendProxyGroups();
            if (live.isNotEmpty) return live;
          } catch (_) {}
        }
        // 3. Idle or IPC-Smart: parse unmodified YAML cleanly (preserves GroupType.Smart)
        final smartYaml = await _safeReadYaml(readProfileYaml);
        if (smartYaml != null && smartYaml.trim().isNotEmpty) {
          final parsed = SmartProfileValidator.extractGroupsFromYaml(
            smartYaml,
            selectedMap: selectedMap,
          );
          if (parsed.isNotEmpty) return parsed;
        }
        if (isDesktop && coreManager != null && !coreManager.isStandaloneSmartKind(CoreKind.mihomoSmart)) {
          return readMihomoGroups();
        }
        return const [];

      case CoreKind.singBox:
      case CoreKind.xray:
        // Unified YAML mode: always derive real groups from the user's active
        // profile YAML (never blocked by ordinary Mihomo parser rejections).
        final unifiedYaml = await _safeReadYaml(readProfileYaml);
        if (unifiedYaml != null && unifiedYaml.trim().isNotEmpty) {
          final parsed = SmartProfileValidator.extractGroupsFromYaml(
            unifiedYaml,
            selectedMap: selectedMap,
          );
          if (parsed.isNotEmpty) return parsed;
        }
        return const [];

      case CoreKind.mihomo:
        final live = await readMihomoGroups();
        if (live.isNotEmpty) return live;
        // Honest fallback when Mihomo IPC hasn't loaded the profile yet
        // (e.g. cold boot before setupConfig completes): parse real profile YAML.
        final yaml = await _safeReadYaml(readProfileYaml);
        if (yaml != null && yaml.trim().isNotEmpty) {
          return SmartProfileValidator.extractGroupsFromYaml(
            yaml,
            selectedMap: selectedMap,
          );
        }
        return const [];
    }
  }

  /// Resolves the authoritative proxy & rule providers for [activeCore].
  /// Queries live REST / JSON-RPC when running, and falls back to parsing the
  /// unmodified profile YAML when idle so configured providers are never lost.
  static Future<List<ExternalProvider>> loadProviders({
    required CoreKind activeCore,
    required bool isAndroid,
    required bool isDesktop,
    required CoreManager? coreManager,
    required Future<String?> Function() readProfileYaml,
    required Future<List<ExternalProvider>> Function() readMihomoProviders,
  }) async {
    switch (activeCore) {
      case CoreKind.concord:
        if (isDesktop &&
            coreManager != null &&
            coreManager.externalRunner.isRunning &&
            coreManager.externalRunner.runningCore == CoreKind.concord &&
            coreManager.concordController != null) {
          try {
            final live = await coreManager.concordController!.getExternalProviders();
            if (live.isNotEmpty) return live;
          } catch (_) {}
        }
        if (isAndroid) {
          try {
            final live = await PackagedCore.fetchBackendProviders();
            if (live.isNotEmpty) return live;
          } catch (_) {}
        }
        final yaml = await _safeReadYaml(readProfileYaml);
        return yaml != null && yaml.trim().isNotEmpty
            ? SmartProfileValidator.extractProvidersFromYaml(yaml)
            : const [];

      case CoreKind.mihomoSmart:
        if (isDesktop &&
            coreManager != null &&
            coreManager.externalRunner.isRunning &&
            coreManager.externalRunner.runningCore == CoreKind.mihomoSmart &&
            coreManager.smartController != null) {
          try {
            final live = await coreManager.smartController!.getExternalProviders();
            if (live.isNotEmpty) return live;
          } catch (_) {}
        }
        if (isAndroid) {
          try {
            final live = await PackagedCore.fetchBackendProviders();
            if (live.isNotEmpty) return live;
          } catch (_) {}
        }
        if (isDesktop && coreManager != null && !coreManager.isStandaloneSmartKind(CoreKind.mihomoSmart)) {
          final live = await readMihomoProviders();
          if (live.isNotEmpty) return live;
        }
        final yaml = await _safeReadYaml(readProfileYaml);
        return yaml != null && yaml.trim().isNotEmpty
            ? SmartProfileValidator.extractProvidersFromYaml(yaml)
            : const [];

      case CoreKind.singBox:
      case CoreKind.xray:
        final yaml = await _safeReadYaml(readProfileYaml);
        return yaml != null && yaml.trim().isNotEmpty
            ? SmartProfileValidator.extractProvidersFromYaml(yaml)
            : const [];

      case CoreKind.mihomo:
        final live = await readMihomoProviders();
        if (live.isNotEmpty) return live;
        final yaml = await _safeReadYaml(readProfileYaml);
        return yaml != null && yaml.trim().isNotEmpty
            ? SmartProfileValidator.extractProvidersFromYaml(yaml)
            : const [];
    }
  }

  /// Refreshes a single remote proxy or rule provider on the active core.
  /// Returns an empty string on success, or an honest error message on failure.
  static Future<String> updateProvider({
    required CoreKind activeCore,
    required ExternalProvider provider,
    required bool isAndroid,
    required bool isDesktop,
    required CoreManager? coreManager,
    required Future<String> Function(String providerName) updateMihomoProvider,
  }) async {
    switch (activeCore) {
      case CoreKind.concord:
        if (isDesktop) {
          final ctl = coreManager?.concordController;
          if (coreManager == null ||
              !coreManager.externalRunner.isRunning ||
              coreManager.externalRunner.runningCore != CoreKind.concord ||
              ctl == null) {
            return '请先启动 Concord 代理后再更新远程提供者。';
          }
          try {
            if (provider.type == 'Rule') {
              await ctl.updateRuleProvider(provider.name);
            } else {
              await ctl.updateProxyProvider(provider.name);
            }
            return '';
          } catch (e) {
            return e.toString();
          }
        }
        if (isAndroid) {
          try {
            return await PackagedCore.updateBackendProvider(
              name: provider.name,
              type: provider.type,
            );
          } catch (e) {
            return e.toString();
          }
        }
        return '当前平台暂不支持直接更新 Concord 远程提供者。';

      case CoreKind.mihomoSmart:
        if (isDesktop) {
          if (coreManager != null && !coreManager.isStandaloneSmartKind(CoreKind.mihomoSmart)) {
            return updateMihomoProvider(provider.name);
          }
          final ctl = coreManager?.smartController;
          if (coreManager == null ||
              !coreManager.externalRunner.isRunning ||
              coreManager.externalRunner.runningCore != CoreKind.mihomoSmart ||
              ctl == null) {
            return '请先启动 Mihomo Smart 代理后再更新远程提供者。';
          }
          try {
            if (provider.type == 'Rule') {
              await ctl.updateRuleProvider(provider.name);
            } else {
              await ctl.updateProxyProvider(provider.name);
            }
            return '';
          } catch (e) {
            return e.toString();
          }
        }
        if (isAndroid) {
          try {
            return await PackagedCore.updateBackendProvider(
              name: provider.name,
              type: provider.type,
            );
          } catch (e) {
            return e.toString();
          }
        }
        return '当前平台暂不支持直接更新 Mihomo Smart 远程提供者。';

      case CoreKind.singBox:
      case CoreKind.xray:
        return '${activeCore.displayName} 统一模式不支持直接拉取 Clash 远程代理/规则提供者，请切换至 Mihomo、Mihomo Smart 或 Concord 内核。';

      case CoreKind.mihomo:
        return updateMihomoProvider(provider.name);
    }
  }

  /// Queries the live operating mode (`rule` / `global` / `direct`) for
  /// [activeCore], returning null when the active core is idle or doesn't expose
  /// a live mode API.
  static Future<Mode?> queryLiveMode({
    required CoreKind activeCore,
    required bool isAndroid,
    required bool isDesktop,
    required CoreManager? coreManager,
    required Future<Mode> Function() readMihomoMode,
  }) async {
    switch (activeCore) {
      case CoreKind.concord:
        if (isDesktop &&
            coreManager != null &&
            coreManager.externalRunner.isRunning &&
            coreManager.externalRunner.runningCore == CoreKind.concord &&
            coreManager.concordController != null) {
          try {
            final cfg = await coreManager.concordController!.getConfigs();
            return _parseMode(cfg['mode']?.toString());
          } catch (_) {
            return null;
          }
        }
        if (isAndroid) {
          try {
            return _parseMode(await PackagedCore.getBackendMode());
          } catch (_) {
            return null;
          }
        }
        return null;

      case CoreKind.mihomoSmart:
        if (isDesktop &&
            coreManager != null &&
            coreManager.externalRunner.isRunning &&
            coreManager.externalRunner.runningCore == CoreKind.mihomoSmart &&
            coreManager.smartController != null) {
          try {
            final cfg = await coreManager.smartController!.getConfigs();
            return _parseMode(cfg['mode']?.toString());
          } catch (_) {
            return null;
          }
        }
        if (isAndroid) {
          try {
            return _parseMode(await PackagedCore.getBackendMode());
          } catch (_) {
            return null;
          }
        }
        if (isDesktop && coreManager != null && !coreManager.isStandaloneSmartKind(CoreKind.mihomoSmart)) {
          return readMihomoMode();
        }
        return null;

      case CoreKind.singBox:
      case CoreKind.xray:
        return null;

      case CoreKind.mihomo:
        return readMihomoMode();
    }
  }

  /// Pushes a live mode change (`rule` / `global` / `direct`) to running
  /// Concord or Mihomo Smart controllers without requiring a full core restart.
  static Future<bool> patchLiveMode({
    required CoreKind activeCore,
    required Mode mode,
    required bool isAndroid,
    required bool isDesktop,
    required CoreManager? coreManager,
  }) async {
    if (activeCore == CoreKind.concord) {
      if (isDesktop &&
          coreManager != null &&
          coreManager.externalRunner.isRunning &&
          coreManager.externalRunner.runningCore == CoreKind.concord &&
          coreManager.concordController != null) {
        try {
          await coreManager.concordController!.patchConfigs({'mode': mode.name});
          return true;
        } catch (_) {
          return false;
        }
      }
      if (isAndroid) {
        try {
          return await PackagedCore.patchBackendMode(mode.name);
        } catch (_) {
          return false;
        }
      }
      return false;
    }
    if (activeCore == CoreKind.mihomoSmart) {
      if (isDesktop &&
          coreManager != null &&
          coreManager.externalRunner.isRunning &&
          coreManager.externalRunner.runningCore == CoreKind.mihomoSmart &&
          coreManager.smartController != null) {
        try {
          await coreManager.smartController!.patchConfigs({'mode': mode.name});
          return true;
        } catch (_) {
          return false;
        }
      }
      if (isAndroid) {
        try {
          return await PackagedCore.patchBackendMode(mode.name);
        } catch (_) {
          return false;
        }
      }
      return false;
    }
    return false;
  }

  /// Performs a genuine per-core proxy latency test and returns a [Delay].
  /// Returns `value: -1` if unreachable/timeout or if the core cannot test an
  /// inactive/unselected node (never fabricates fake latency).
  static Future<Delay> testDelay({
    required CoreKind activeCore,
    required String proxyName,
    required String testUrl,
    required bool isAndroid,
    required bool isDesktop,
    required CoreManager? coreManager,
    required Future<Delay> Function(String url, String name) mihomoTestDelay,
    bool isSelectedActiveRoute = false,
    int timeoutMs = 5000,
  }) async {
    final effectiveUrl =
        testUrl.trim().isNotEmpty ? testUrl.trim() : 'https://www.gstatic.com/generate_204';

    switch (activeCore) {
      case CoreKind.concord:
        if (isDesktop &&
            coreManager != null &&
            coreManager.externalRunner.isRunning &&
            coreManager.externalRunner.runningCore == CoreKind.concord &&
            coreManager.concordController != null) {
          try {
            final ms = await coreManager.concordController!.testDelay(
              proxyName,
              url: effectiveUrl,
              timeoutMs: timeoutMs,
            );
            return Delay(name: proxyName, url: effectiveUrl, value: ms > 0 ? ms : -1);
          } catch (_) {
            return Delay(name: proxyName, url: effectiveUrl, value: -1);
          }
        }
        if (isAndroid) {
          try {
            final ms = await PackagedCore.testBackendDelay(
              proxy: proxyName,
              url: effectiveUrl,
              timeoutMs: timeoutMs,
            );
            return Delay(name: proxyName, url: effectiveUrl, value: ms > 0 ? ms : -1);
          } catch (_) {
            return Delay(name: proxyName, url: effectiveUrl, value: -1);
          }
        }
        return Delay(name: proxyName, url: effectiveUrl, value: -1);

      case CoreKind.mihomoSmart:
        if (isDesktop &&
            coreManager != null &&
            coreManager.externalRunner.isRunning &&
            coreManager.externalRunner.runningCore == CoreKind.mihomoSmart &&
            coreManager.smartController != null) {
          try {
            final ms = await coreManager.smartController!.testDelay(
              proxyName,
              url: effectiveUrl,
              timeoutMs: timeoutMs,
            );
            return Delay(name: proxyName, url: effectiveUrl, value: ms > 0 ? ms : -1);
          } catch (_) {
            return Delay(name: proxyName, url: effectiveUrl, value: -1);
          }
        }
        if (isAndroid) {
          try {
            final ms = await PackagedCore.testBackendDelay(
              proxy: proxyName,
              url: effectiveUrl,
              timeoutMs: timeoutMs,
            );
            return Delay(name: proxyName, url: effectiveUrl, value: ms > 0 ? ms : -1);
          } catch (_) {
            return Delay(name: proxyName, url: effectiveUrl, value: -1);
          }
        }
        if (isDesktop && coreManager != null && !coreManager.isStandaloneSmartKind(CoreKind.mihomoSmart)) {
          return mihomoTestDelay(effectiveUrl, proxyName);
        }
        return Delay(name: proxyName, url: effectiveUrl, value: -1);

      case CoreKind.singBox:
      case CoreKind.xray:
        // External sing-box / Xray in unified single-route mode do not expose
        // Clash's per-node delay REST API; when running on desktop and testing
        // the currently selected active node, measure real HTTP RTT through the
        // core's active local proxy port. Never fabricate latency for unselected
        // nodes or stopped cores.
        if (isDesktop &&
            isSelectedActiveRoute &&
            coreManager != null &&
            coreManager.externalRunner.isRunning &&
            coreManager.externalRunner.runningCore == activeCore &&
            coreManager.externalRunner.listenPort != null) {
          final ms = await probeHttpDelayViaLocalProxy(
            proxyPort: coreManager.externalRunner.listenPort!,
            targetUrl: effectiveUrl,
            timeout: Duration(milliseconds: timeoutMs),
          );
          return Delay(name: proxyName, url: effectiveUrl, value: ms);
        }
        return Delay(name: proxyName, url: effectiveUrl, value: -1);

      case CoreKind.mihomo:
        return mihomoTestDelay(effectiveUrl, proxyName);
    }
  }

  /// Measures genuine HTTP response RTT through a local HTTP/mixed proxy port.
  /// Returns milliseconds (> 0) on HTTP 1xx..4xx response, or `-1` on failure.
  static Future<int> probeHttpDelayViaLocalProxy({
    required int proxyPort,
    required String targetUrl,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final uri = Uri.tryParse(targetUrl);
    if (uri == null || !uri.hasScheme) return -1;
    final client = HttpClient()..connectionTimeout = timeout;
    client.findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort';
    final sw = Stopwatch()..start();
    try {
      final req = await client.getUrl(uri).timeout(timeout);
      req.followRedirects = false;
      final res = await req.close().timeout(timeout);
      await res.drain<void>().timeout(timeout);
      sw.stop();
      if (res.statusCode >= 100 && res.statusCode < 500) {
        return sw.elapsedMilliseconds.clamp(1, 60000);
      }
      return -1;
    } catch (_) {
      return -1;
    } finally {
      client.close(force: true);
    }
  }

  static Future<List<Group>> _retryLiveRestGroups(
    ConcordControllerClient ctl,
  ) async {
    const delays = [
      Duration.zero,
      Duration(milliseconds: 120),
      Duration(milliseconds: 300),
    ];
    for (var i = 0; i < delays.length; i++) {
      if (delays[i] > Duration.zero) {
        await Future.delayed(delays[i]);
      }
      try {
        final rawProxies = await ctl.getProxies();
        final groups = SmartProfileValidator.groupsFromConcordRest(rawProxies);
        if (groups.isNotEmpty) return groups;
      } catch (_) {}
    }
    return const [];
  }

  static Future<String?> _safeReadYaml(Future<String?> Function() fn) async {
    try {
      return await fn();
    } catch (_) {
      return null;
    }
  }

  static Mode? _parseMode(String? raw) {
    final clean = (raw ?? '').trim().toLowerCase();
    for (final m in Mode.values) {
      if (m.name == clean) return m;
    }
    return null;
  }
}
