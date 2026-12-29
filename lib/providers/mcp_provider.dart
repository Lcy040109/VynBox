import 'dart:async';
import 'dart:convert';

import 'package:bett_box/clash/core.dart';
import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/features/mcp/mcp_models.dart';
import 'package:bett_box/features/mcp/mcp_server.dart';
import 'package:bett_box/features/tailscale/tailscale_config.dart';
import 'package:bett_box/providers/app.dart';
import 'package:bett_box/providers/config.dart';
import 'package:bett_box/providers/core_manager.dart';
import 'package:bett_box/providers/state.dart';
import 'package:bett_box/providers/tailscale_provider.dart';
import 'package:bett_box/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _LiveVynBoxMcpBridge implements McpHostBridge {
  final Ref _ref;

  _LiveVynBoxMcpBridge(this._ref);

  @override
  Future<Map<String, Object?>> getStatus() async {
    final coreState = _ref.read(coreManagerProvider);
    final patch = _ref.read(patchClashConfigProvider);
    final profile = _ref.read(currentProfileProvider);
    final runtimeMs = _ref.read(runTimeProvider);
    final running =
        globalState.isStart || _ref.read(runTimeProvider.notifier).isStart;
    return {
      'running': running,
      'uptimeMs': runtimeMs ?? 0,
      'activeCore': coreState.activeCore.name,
      'activeCoreDisplayName': coreState.activeCore.displayName,
      'configMode': coreState.configMode.name,
      'outboundMode': patch.mode.name,
      'mixedPort': patch.mixedPort,
      'tunEnabled': patch.tun.enable,
      'profileName': profile?.label ?? '',
      'hasActiveProfile': profile != null,
    };
  }

  @override
  Future<Map<String, Object?>> listCores() async {
    final coreState = _ref.read(coreManagerProvider);
    final cores = <Map<String, Object?>>[];
    for (final kind in CoreKind.values) {
      final installed = coreState.installed[kind];
      final caps = CoreRegistry.adapterFor(kind).capability;
      cores.add({
        'id': kind.name,
        'displayName': kind.displayName,
        'active': coreState.activeCore == kind,
        'installed': installed != null,
        'version': installed?.version ?? '',
        'sha256Prefix': installed != null && installed.sha256.length >= 12
            ? installed.sha256.substring(0, 12)
            : '',
        'license': caps.license,
        'tailscaleSupport':
            VynBoxTailscaleConfig.compatibilityFor(kind).mode.name,
      });
    }
    return {
      'activeCore': coreState.activeCore.name,
      'versionLocked': coreState.versionLocked,
      'cores': cores,
    };
  }

  @override
  Future<Map<String, Object?>> switchCore(
    String coreId, {
    bool dryRun = false,
  }) async {
    CoreKind? target;
    for (final kind in CoreKind.values) {
      if (kind.name.toLowerCase() == coreId.toLowerCase()) {
        target = kind;
        break;
      }
    }
    if (target == null) {
      throw FormatException(
        'Unknown core "$coreId". Expected one of: ${CoreKind.values.map((e) => e.name).join(', ')}',
      );
    }
    final current = _ref.read(coreManagerProvider).activeCore;
    if (dryRun) {
      return {
        'dryRun': true,
        'currentCore': current.name,
        'targetCore': target.name,
        'wouldChange': current != target,
      };
    }
    final result = await _ref
        .read(coreManagerProvider.notifier)
        .switchCore(target);
    return {
      'success': result.success,
      'activeCore': result.activeCore.name,
      'message': result.message,
    };
  }

  @override
  Future<Map<String, Object?>> listGroups() async {
    final groups = _ref.read(groupsProvider);
    final selectedMap = _ref.read(selectedMapProvider);
    return {
      'count': groups.length,
      'groups': [
        for (final g in groups)
          {
            'name': g.name,
            'type': g.type.name,
            'now': selectedMap[g.name] ?? g.now ?? '',
            'nodeCount': g.all.length,
            'nodes': [
              for (final p in g.all.take(60))
                {'name': p.name, 'type': p.type},
            ],
          },
      ],
    };
  }

  @override
  Future<Map<String, Object?>> selectProxy(
    String groupName,
    String proxyName, {
    bool dryRun = false,
  }) async {
    final groups = _ref.read(groupsProvider);
    final match = groups.where((g) => g.name == groupName).firstOrNull;
    if (match == null) {
      throw FormatException('Proxy group "$groupName" not found.');
    }
    final nodeExists = match.all.any((p) => p.name == proxyName);
    if (!nodeExists) {
      throw FormatException(
        'Proxy "$proxyName" not found in group "$groupName".',
      );
    }
    if (dryRun) {
      return {
        'dryRun': true,
        'group': groupName,
        'current': match.now ?? '',
        'target': proxyName,
      };
    }
    final ok = await globalState.appController.changeProxy(
      groupName: groupName,
      proxyName: proxyName,
    );
    return {
      'success': ok,
      'group': groupName,
      'proxy': proxyName,
    };
  }

  @override
  Future<Map<String, Object?>> testDelay(
    String proxyName, {
    String? testUrl,
  }) async {
    final effectiveUrl =
        testUrl ?? _ref.read(appSettingProvider).testUrl;
    final delay = await clashCore.getDelay(effectiveUrl, proxyName);
    return {
      'proxy': proxyName,
      'url': effectiveUrl,
      'delayMs': delay.value,
      'reachable': (delay.value ?? 0) > 0,
    };
  }

  @override
  Future<Map<String, Object?>> setOutboundMode(
    String mode, {
    bool dryRun = false,
  }) async {
    final parsed = switch (mode) {
      'rule' => Mode.rule,
      'global' => Mode.global,
      'direct' => Mode.direct,
      _ => throw FormatException('Invalid mode "$mode"'),
    };
    final current = _ref.read(patchClashConfigProvider).mode;
    if (dryRun) {
      return {
        'dryRun': true,
        'currentMode': current.name,
        'targetMode': parsed.name,
        'wouldChange': current != parsed,
      };
    }
    globalState.appController.changeMode(parsed);
    return {
      'success': true,
      'previousMode': current.name,
      'mode': parsed.name,
    };
  }

  @override
  Future<Map<String, Object?>> getConnections() async {
    try {
      final summary = await clashCore.getConnectionsSummary();
      final memoryBytes = await clashCore.getMemory();
      return {
        'activeConnections': summary.total,
        'tcpConnections': summary.tcp,
        'udpConnections': summary.udp,
        'memoryBytes': memoryBytes,
      };
    } catch (e) {
      return {
        'activeConnections': 0,
        'memoryBytes': 0,
        'note': 'Core telemetry unavailable while disconnected ($e)',
      };
    }
  }

  @override
  Future<Map<String, Object?>> getLogs({int limit = 50, String? level}) async {
    final logs = _ref.read(logsProvider).list;
    final filtered = <Map<String, Object?>>[];
    for (final entry in logs.reversed) {
      final entryLevel = entry.logLevel.name.toLowerCase();
      if (level != null && entryLevel != level) continue;
      filtered.add({
        'level': entryLevel,
        'time': entry.time.toIso8601String(),
        'payload': entry.payload,
      });
      if (filtered.length >= limit) break;
    }
    return {
      'count': filtered.length,
      'logs': filtered.reversed.toList(),
    };
  }

  @override
  Future<Map<String, Object?>> getTailscaleStatus() async {
    final tsState = _ref.read(tailscaleProvider);
    final activeCore = _ref.read(coreManagerProvider).activeCore;
    final compat = VynBoxTailscaleConfig.compatibilityFor(activeCore);
    return {
      'activeCore': activeCore.name,
      'coreSupported': compat.supported,
      'coreSupportMode': compat.mode.name,
      'syncedToNodes': tsState.syncedToNodes,
      'config': tsState.config.toSafePublicMap(),
      'live': tsState.live.toSafePublicMap(),
    };
  }
}

class McpCenterNotifier extends Notifier<McpServerState> {
  static const String _prefsKey = 'vynbox_mcp_settings_v1';

  VynBoxMcpServer? _server;

  @override
  McpServerState build() {
    ref.onDispose(() {
      final srv = _server;
      _server = null;
      if (srv != null) {
        unawaited(srv.stop());
      }
    });
    final initial = McpSettings.initial();
    unawaited(_loadPersisted());
    return McpServerState(settings: initial);
  }

  VynBoxMcpServer _ensureServer() {
    return _server ??= VynBoxMcpServer(
      bridge: _LiveVynBoxMcpBridge(ref),
      onAudit: _recordAudit,
    );
  }

  void _recordAudit(McpAuditEntry entry) {
    final updated = [entry, ...state.auditLog];
    if (updated.length > McpServerState.maxAuditEntries) {
      updated.removeRange(McpServerState.maxAuditEntries, updated.length);
    }
    state = state.copyWith(
      requestCount: state.requestCount + 1,
      auditLog: List.unmodifiable(updated),
    );
  }

  Future<void> _loadPersisted() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      McpSettings settings = state.settings;
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          settings = McpSettings.fromJson(Map<String, Object?>.from(decoded));
        }
      } else {
        await prefs.setString(_prefsKey, jsonEncode(settings.toJson()));
      }
      state = state.copyWith(settings: settings, initialized: true);
      if (settings.enabled && settings.autoStart) {
        await startServer();
      }
    } catch (e) {
      state = state.copyWith(initialized: true, lastError: '读取 MCP 配置失败：$e');
    }
  }

  Future<void> _persist(McpSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(settings.toJson()));
  }

  Future<bool> startServer() async {
    if (state.isBusy) return false;
    final settings = state.settings;
    if (!settings.isPortValid) {
      state = state.copyWith(
        lastError: '端口必须在 ${McpSettings.minPort}-${McpSettings.maxPort} 之间。',
      );
      return false;
    }
    state = state.copyWith(isBusy: true, clearLastError: true);
    try {
      final server = _ensureServer();
      final bound = await server.start(
        port: settings.port,
        bearerToken: settings.bearerToken,
        readOnly: settings.readOnly,
      );
      final nextSettings = settings.copyWith(enabled: true, port: bound);
      await _persist(nextSettings);
      state = state.copyWith(
        settings: nextSettings,
        running: true,
        isBusy: false,
        boundPort: bound,
        clearLastError: true,
      );
      return true;
    } catch (e) {
      state = state.copyWith(
        running: false,
        isBusy: false,
        clearBoundPort: true,
        lastError: '启动本地 MCP 服务失败（请检查端口 ${settings.port} 是否被占用）：$e',
      );
      return false;
    }
  }

  Future<void> stopServer() async {
    if (state.isBusy) return;
    state = state.copyWith(isBusy: true, clearLastError: true);
    try {
      await _server?.stop();
      final nextSettings = state.settings.copyWith(enabled: false);
      await _persist(nextSettings);
      state = state.copyWith(
        settings: nextSettings,
        running: false,
        isBusy: false,
        clearBoundPort: true,
      );
    } catch (e) {
      state = state.copyWith(isBusy: false, lastError: '停止 MCP 服务失败：$e');
    }
  }

  Future<void> toggleServer(bool enable) async {
    if (enable) {
      await startServer();
    } else {
      await stopServer();
    }
  }

  Future<void> setReadOnly(bool readOnly) async {
    final nextSettings = state.settings.copyWith(readOnly: readOnly);
    await _persist(nextSettings);
    _server?.updateSecurity(readOnly: readOnly);
    state = state.copyWith(settings: nextSettings, clearLastError: true);
  }

  Future<void> setAutoStart(bool autoStart) async {
    final nextSettings = state.settings.copyWith(autoStart: autoStart);
    await _persist(nextSettings);
    state = state.copyWith(settings: nextSettings, clearLastError: true);
  }

  Future<void> rotateToken() async {
    final nextSettings = state.settings.copyWith(
      bearerToken: generateSecureMcpToken(),
    );
    await _persist(nextSettings);
    _server?.updateSecurity(bearerToken: nextSettings.bearerToken);
    state = state.copyWith(settings: nextSettings, clearLastError: true);
  }

  Future<bool> updatePort(int newPort) async {
    if (newPort < McpSettings.minPort || newPort > McpSettings.maxPort) {
      state = state.copyWith(
        lastError: '端口必须在 ${McpSettings.minPort}-${McpSettings.maxPort} 之间。',
      );
      return false;
    }
    final wasRunning = state.running;
    final nextSettings = state.settings.copyWith(port: newPort);
    await _persist(nextSettings);
    state = state.copyWith(settings: nextSettings, clearLastError: true);
    if (wasRunning) {
      return startServer();
    }
    return true;
  }

  void clearAuditLog() {
    state = state.copyWith(auditLog: const []);
  }
}

final mcpCenterProvider =
    NotifierProvider<McpCenterNotifier, McpServerState>(McpCenterNotifier.new);
