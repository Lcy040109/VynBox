import 'dart:io';

import 'package:bett_box/apple/tunnel.dart';

import 'package:bett_box/cores/packaged_core.dart';
import 'package:bett_box/providers/state.dart';
import 'package:flutter/services.dart';

import 'package:bett_box/clash/clash.dart';
import 'package:bett_box/common/common.dart';
import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/features/network_diagnostics/network_diagnostics.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/providers/app.dart';
import 'package:bett_box/providers/config.dart';
import 'package:bett_box/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

/// Riverpod controller bridging VynBox's multi-core CoreManager to the Bettbox-native UI.
class CoreManagerNotifier extends Notifier<CoreManagerState> {
  CoreManager? _manager;

  @override
  CoreManagerState build() {
    if (system.isIOS) {
      return CoreManagerState(
        isDesktopDynamicSwitchSupported: false,
        activeCore: AppleTunnel.selected,
        platformRestrictionNote:
            '断开 VPN 后可切换出站，下次连接生效。sing-box 实验版支持 HTTP/HTTPS、SOCKS5、Shadowsocks/2022、Trojan、VMess、VLESS、Hysteria2、TUIC（含 WS/gRPC/HTTPUpgrade、uTLS/REALITY 与最多 8 跳前置链）；直连首跳需使用 IP 地址，SSR/XHTTP 或证书固定请切回 Mihomo。隧道与内置模块随应用更新。',
      );
    }
    final existing = CoreManager.maybeInstance;
    if (existing != null && existing.isInitialized) {
      _manager = existing;
      return existing.state;
    }
    return CoreManagerState(
      isDesktopDynamicSwitchSupported: !system.isAndroid,
      platformRestrictionNote: system.isAndroid
          ? 'Android 正在检查 APK 内核，仅支持随安装包更新。'
          : '',
    );
  }

  Future<CoreManager> _ensureManager() async {
    if (_manager != null && _manager!.isInitialized) {
      return _manager!;
    }
    final homeDir = await appPath.homeDirPath;
    final mgr = await CoreManager.ensureGlobalInitialized(
      storageRootDir: p.join(homeDir, 'cores'),
      bundledMihomoPath: appPath.corePath,
      isAndroid: system.isAndroid,
    );
    _manager = mgr;
    state = mgr.state;
    return mgr;
  }

  Future<void> refresh() async {
    if (system.isIOS) return;
    final mgr = await _ensureManager();
    if (state.isBusy) return;
    if (!system.isAndroid) await mgr.initialize();
    await _sync(mgr);
  }

  Future<void> _sync(CoreManager mgr) async {
    state = system.isAndroid ? await PackagedCore.sync(mgr.state) : mgr.state;
  }

  Future<CoreSwitchResult> _selectAndroid(
    CoreManager mgr,
    CoreKind target,
  ) async {
    try {
      if (mgr.state.versionLocked || !state.installed.containsKey(target)) {
        throw const FormatException('版本已锁定或 APK 未提供此内核。');
      }
      final isRunning =
          globalState.isStart || ref.read(runTimeProvider.notifier).isStart;
      final native =
          (target == CoreKind.singBox || target == CoreKind.xray) &&
          mgr.state.configMode == CoreConfigMode.native;
      final path = mgr.state.nativeConfigPaths[target];
      final hasNativeFile = path != null && await File(path).exists();
      if (native && !hasNativeFile) {
        if (!isRunning) {
          state = await PackagedCore.sync(mgr.state, target: target, source: '');
          return CoreSwitchResult(
            success: true,
            activeCore: state.activeCore,
            message: '已预设 ${target.displayName}；绑定原生 JSON 或切换为统一配置模式后启动 VPN 将自动生效。',
          );
        }
        throw const FormatException('请先绑定原生 JSON。');
      }
      final source = native
          ? await File(path!).readAsString()
          : await _readActiveProfileYaml();
      if (target != CoreKind.mihomo && (source == null || source.isEmpty)) {
        if (!isRunning) {
          state = await PackagedCore.sync(mgr.state, target: target, source: '');
          return CoreSwitchResult(
            success: true,
            activeCore: state.activeCore,
            message: '已预设 ${target.displayName}；导入并选中配置后启动 VPN 时将自动校验并应用。',
          );
        }
        throw const FormatException('请先选择有效配置。');
      }
      if (target == CoreKind.mihomoSmart || target == CoreKind.concord) {
        await ClashCore.initGeo();
      }
      final config = target == CoreKind.mihomo
          ? ''
          : PackagedCore.prepare(target, source!, mgr.state.configMode);
      state = await PackagedCore.sync(
        mgr.state,
        target: target,
        source: config,
      );
      return CoreSwitchResult(
        success: true,
        activeCore: state.activeCore,
        message: '已选择 ${target.displayName}，连接状态以 VPN 为准。',
      );
    } catch (e) {
      await _sync(mgr);
      if (state.lastError != null) {
        globalState.startTime = null;
        ref.read(runTimeProvider.notifier).value = null;
      }
      return CoreSwitchResult(
        success: false,
        activeCore: state.activeCore,
        message: e is FormatException
            ? e.message
            : (e is PlatformException && (e.message?.trim().isNotEmpty ?? false)
                ? e.message!.trim()
                : '切换未完成，请检查配置、内核及 VPN 状态。'),
      );
    }
  }

  /// Starts Desktop Concord (`concord.exe` / `concord`) directly when the user
  /// presses the main Connect button while Concord is the active default core.
  Future<int?> startDesktopConcord({required int mixedPort}) async {
    if (!system.isDesktop) return null;
    final mgr = await _ensureManager();
    final rec = mgr.state.installed[CoreKind.concord];
    if (rec == null || !await File(rec.filePath).exists()) {
      globalState.showNotifier('未检测到内置 Concord 内核，请在内核管理中心检查或切回 Mihomo。');
      return null;
    }
    try {
      final yaml = await _readActiveProfileYaml();
      if (yaml == null || yaml.trim().isEmpty) {
        globalState.showNotifier('请先导入订阅或添加节点后再启动 Concord 代理。');
        return null;
      }
      final patchConfig = ref.read(patchClashConfigProvider);
      final canUseTun = patchConfig.tun.enable &&
          !system.isMacOS &&
          await system.checkIsAdmin();
      if (patchConfig.tun.enable && !canUseTun) {
        globalState.showNotifier(
          'Concord TUN 模式需要管理员权限；本次已使用本地代理端口（系统代理）启动。',
        );
      }
      final prepared = await mgr.prepareConcordRuntimeConfig(
        activeProfileYaml: yaml,
        overridePort: mixedPort,
        overrideMode: patchConfig.mode.name,
        enableTun: canUseTun,
      );
      if (!prepared.translation.success ||
          prepared.runtimeConfigPath == null ||
          prepared.workDir == null) {
        final err = prepared.translation.errors.isNotEmpty
            ? prepared.translation.errors.first
            : '无法为 Concord 生成有效运行配置。';
        globalState.showNotifier('Concord 启动前预检失败：$err');
        return null;
      }
      final ctl = (prepared.controllerAddress != null &&
              prepared.controllerSecret != null)
          ? ConcordControllerClient.fromAddress(
              prepared.controllerAddress!,
              secret: prepared.controllerSecret!,
            )
          : null;
      mgr.concordController = null;
      mgr.smartController = null;
      await mgr.externalRunner.start(
        kind: CoreKind.concord,
        binaryPath: rec.filePath,
        configPath: prepared.runtimeConfigPath!,
        workDir: prepared.workDir!,
        expectedListenPort: prepared.listenPort,
        concordController: ctl,
      );
      mgr.concordController = ctl;
      state = mgr.state.copyWith(clearLastError: true);
      return prepared.listenPort;
    } catch (e) {
      final msg = e is FormatException ? e.message : e.toString();
      globalState.showNotifier('Concord 启动失败：$msg');
      state = mgr.state.copyWith(lastError: msg);
      return null;
    }
  }

  /// Starts any desktop external core (`Concord`, `Mihomo Smart`, `sing-box`,
  /// or `Xray-core`) cleanly on [mixedPort] when the user clicks Connect.
  Future<int?> startDesktopActiveExternalCore({required int mixedPort}) async {
    if (!system.isDesktop) return null;
    final mgr = await _ensureManager();
    final target = mgr.state.activeCore;
    if (target == CoreKind.concord) {
      return startDesktopConcord(mixedPort: mixedPort);
    }
    final rec = mgr.state.installed[target];
    if (rec == null || !await File(rec.filePath).exists()) {
      globalState.showNotifier('未检测到 ${target.displayName} 可执行文件，请在内核管理中心检查。');
      return null;
    }
    try {
      if (target == CoreKind.mihomoSmart) {
        final yaml = await _readActiveProfileYaml();
        if (yaml == null || yaml.trim().isEmpty) {
          globalState.showNotifier('请先导入订阅或添加节点后再启动 Mihomo Smart。');
          return null;
        }
        final patchConfig = ref.read(patchClashConfigProvider);
        final prepared = await mgr.prepareSmartRuntimeConfig(
          activeProfileYaml: yaml,
          overridePort: mixedPort,
          overrideMode: patchConfig.mode.name,
          enableController: true,
        );
        final ctl = (prepared.controllerAddress != null &&
                prepared.controllerSecret != null)
            ? ConcordControllerClient.fromAddress(
                prepared.controllerAddress!,
                secret: prepared.controllerSecret!,
              )
            : null;
        mgr.concordController = null;
        mgr.smartController = null;
        await mgr.externalRunner.start(
          kind: CoreKind.mihomoSmart,
          binaryPath: rec.filePath,
          configPath: prepared.runtimeConfigPath,
          workDir: prepared.workDir,
          expectedListenPort: prepared.listenPort,
        );
        mgr.smartController = ctl;
        state = mgr.state.copyWith(clearLastError: true);
        return prepared.listenPort;
      }

      if (target == CoreKind.singBox || target == CoreKind.xray) {
        final cfg = await _readConfigForTarget(mgr, target);
        final prepared = await mgr.prepareExternalRuntimeConfig(
          targetCore: target,
          activeProfileYaml: cfg,
          overridePort: mgr.state.configMode == CoreConfigMode.unified
              ? mixedPort
              : null,
        );
        if (!prepared.translation.success ||
            prepared.runtimeConfigPath == null) {
          final err = prepared.translation.errors.isNotEmpty
              ? prepared.translation.errors.first
              : '无法为 ${target.displayName} 生成有效运行配置。';
          globalState.showNotifier('${target.displayName} 启动前预检失败：$err');
          state = mgr.state.copyWith(lastError: err);
          return null;
        }
        await mgr.externalRunner.start(
          kind: target,
          binaryPath: rec.filePath,
          configPath: prepared.runtimeConfigPath!,
          workDir: p.dirname(prepared.runtimeConfigPath!),
          expectedListenPort: prepared.listenPort,
        );
        state = mgr.state.copyWith(clearLastError: true);
        return prepared.listenPort;
      }
      return null;
    } catch (e) {
      final msg = e is FormatException ? e.message : e.toString();
      globalState.showNotifier('${target.displayName} 启动失败：$msg');
      state = mgr.state.copyWith(lastError: msg);
      return null;
    }
  }

  ({bool running, CoreKind? core, int? pid, int? port, List<String> logs})
  get externalRuntimeSnapshot {
    final mgr = _manager ?? CoreManager.maybeInstance;
    if (mgr == null) {
      return (running: false, core: null, pid: null, port: null, logs: const []);
    }
    return (
      running: mgr.externalRunner.isRunning,
      core: mgr.externalRunner.runningCore,
      pid: mgr.externalRunner.pid,
      port: mgr.externalRunner.listenPort,
      logs: mgr.externalRunner.logs,
    );
  }

  /// Ensures Android's packaged non-default backend has an up-to-date, validated
  /// config snapshot right before starting VPN (supports pre-selecting a core
  /// before importing a profile, as well as switching/updating profiles later).
  Future<bool> ensureAndroidBackendReady() async {
    if (!system.isAndroid) return true;
    final mgr = await _ensureManager();
    await _sync(mgr);
    final target = state.activeCore;
    if (target == CoreKind.mihomo) return true;
    try {
      if (!state.installed.containsKey(target)) {
        throw const FormatException('当前所选内核不可用，请在内核管理中心重新选择。');
      }
      final native =
          (target == CoreKind.singBox || target == CoreKind.xray) &&
          mgr.state.configMode == CoreConfigMode.native;
      final path = mgr.state.nativeConfigPaths[target];
      if (native && (path == null || !await File(path).exists())) {
        throw FormatException('原生配置模式下尚未绑定 ${target.displayName} 的本地 JSON 文件。');
      }
      final source = native
          ? await File(path!).readAsString()
          : await _readActiveProfileYaml();
      if (source == null || source.isEmpty) {
        throw const FormatException('请先导入并选中有效配置后再启动代理。');
      }
      if (target == CoreKind.mihomoSmart || target == CoreKind.concord) {
        await ClashCore.initGeo();
      }
      final config = PackagedCore.prepare(target, source, mgr.state.configMode);
      state = await PackagedCore.sync(
        mgr.state,
        target: target,
        source: config,
      );
      return true;
    } catch (e) {
      final msg = e is FormatException
          ? e.message
          : (e is PlatformException && (e.message?.trim().isNotEmpty ?? false)
              ? e.message!.trim()
              : '${target.displayName} 配置校验失败，请检查订阅或在内核管理中心切换内核。');
      globalState.showNotifier(msg);
      await _sync(mgr);
      return false;
    }
  }

  /// Automatically validates and safely reloads the active non-default core
  /// (Mihomo Smart / sing-box / Xray-core) whenever the user picks a node on
  /// the unified Proxies page. Never silently falls back to DIRECT, never
  /// auto-launches an idle desktop external core, and restores or fails closed
  /// if a running reload fails.
  Future<bool> syncActiveCoreAfterProxyChange({
    required String groupName,
    required String proxyName,
    String? proxyType,
  }) async {
    final active = state.activeCore;
    if (active == CoreKind.mihomo) return true;
    final unsupportedReason = CoreProxyCompatibility.unifiedUnsupportedReason(
      active,
      proxyType,
    );
    if (unsupportedReason != null) {
      globalState.showNotifier(unsupportedReason);
      return false;
    }
    final mgr = await _ensureManager();
    if ((active == CoreKind.singBox || active == CoreKind.xray) &&
        mgr.state.configMode == CoreConfigMode.native) {
      return true;
    }
    // Desktop IPC Mihomo Smart runs inside clashCore; changeProxy already
    // hot-switched the active group without needing a full core restart.
    if (!system.isAndroid &&
        active == CoreKind.mihomoSmart &&
        !mgr.usesStandaloneSmart) {
      return true;
    }
    if (state.isBusy) return false;
    state = state.copyWith(isBusy: true, clearLastError: true);
    String? fatalError;
    try {
      if (system.isAndroid) {
        final vpnRunning =
            globalState.isStart || ref.read(runTimeProvider.notifier).isStart;
        if (vpnRunning &&
            (active == CoreKind.concord || active == CoreKind.mihomoSmart)) {
          try {
            final switched = await PackagedCore.selectBackendProxy(
              group: groupName,
              proxy: proxyName,
            );
            if (switched) {
              globalState.showNotifier(
                '已实时切换节点：$proxyName（${active.displayName}）',
              );
              return true;
            }
          } catch (_) {
            // Fall through to full backend sync if live RPC/REST wasn't ready.
          }
        }
        if (!vpnRunning) {
          // Persisted in profile.selectedMap; will be applied cleanly on next start.
          return true;
        }
        final res = await _selectAndroid(mgr, active);
        if (res.success) {
          globalState.showNotifier(
            '已自动同步节点：$proxyName（${active.displayName}）',
          );
          return true;
        }
        final rollbackNote = state.lastError != null
            ? '节点同步失败（请检查内核运行状态）：${res.message}'
            : '节点同步失败并已保留原配置：${res.message}';
        globalState.showNotifier(rollbackNote);
        return false;
      }

      final rec = mgr.state.installed[active];
      if (rec == null) {
        globalState.showNotifier('未安装 ${active.displayName} 二进制，无法同步配置。');
        return false;
      }

      late final String configPath;
      late final String workDir;
      late final int listenPort;
      late final String newContent;

      if (active == CoreKind.concord) {
        final yaml = await _readActiveProfileYaml();
        if (yaml == null || yaml.trim().isEmpty) {
          globalState.showNotifier('当前无有效订阅配置，无法同步节点。');
          return false;
        }
        final ctl = mgr.concordController;
        if (mgr.externalRunner.isRunning &&
            mgr.externalRunner.runningCore == CoreKind.concord &&
            ctl != null) {
          await ctl.selectProxy(groupName, proxyName);
          globalState.showNotifier(
            '已通过 Concord 控制器切换节点：$proxyName',
          );
          return true;
        }
        final prepared = await mgr.prepareConcordRuntimeConfig(
          activeProfileYaml: yaml,
          writeToDisk: false,
        );
        if (!prepared.translation.success ||
            prepared.runtimeConfigPath == null ||
            prepared.workDir == null ||
            prepared.translation.outputContent == null) {
          final reason = prepared.translation.errors.isNotEmpty
              ? prepared.translation.errors.first
              : '无法为 Concord 生成有效运行配置。';
          globalState.showNotifier('节点同步失败并已保留原配置：$reason');
          return false;
        }
        configPath = prepared.runtimeConfigPath!;
        workDir = prepared.workDir!;
        listenPort = prepared.listenPort;
        newContent = prepared.translation.outputContent!;
      } else if (active == CoreKind.mihomoSmart) {
        final yaml = await _readActiveProfileYaml();
        if (yaml == null || yaml.trim().isEmpty) {
          globalState.showNotifier('当前无有效订阅配置，无法同步节点。');
          return false;
        }
        final ctl = mgr.smartController;
        if (mgr.externalRunner.isRunning &&
            mgr.externalRunner.runningCore == CoreKind.mihomoSmart &&
            ctl != null) {
          await ctl.selectProxy(groupName, proxyName);
          globalState.showNotifier(
            '已通过 Mihomo Smart 控制器切换节点：$proxyName',
          );
          return true;
        }
        workDir = p.join(mgr.storageRootDir, 'smart');
        configPath = p.join(workDir, 'profile.yaml');
        listenPort =
            UnifiedConfigAdapter.parseClashYaml(yaml).config?.mixedPort ?? 7890;
        newContent = PackagedCore.prepareSmartYaml(
          yaml,
          mixedPort: listenPort,
          hasLightGbmModel: File(p.join(workDir, 'Model.bin')).existsSync(),
        );
      } else {
        final yaml = await _readConfigForTarget(mgr, active);
        final prepared = await mgr.prepareExternalRuntimeConfig(
          targetCore: active,
          activeProfileYaml: yaml,
          writeToDisk: false,
        );
        if (!prepared.translation.success ||
            prepared.runtimeConfigPath == null ||
            prepared.translation.outputContent == null) {
          final reason = prepared.translation.errors.isNotEmpty
              ? prepared.translation.errors.first
              : '无法为 ${active.displayName} 生成有效运行配置。';
          globalState.showNotifier('节点同步失败并已保留原配置：$reason');
          return false;
        }
        configPath = prepared.runtimeConfigPath!;
        workDir = p.dirname(configPath);
        listenPort = prepared.listenPort;
        newContent = prepared.translation.outputContent!;
      }

      final reload = await mgr.externalRunner.reloadConfig(
        kind: active,
        binaryPath: rec.filePath,
        configPath: configPath,
        workDir: workDir,
        expectedListenPort: listenPort,
        newContent: newContent,
      );
      switch (reload.outcome) {
        case ExternalReloadOutcome.reloaded:
          globalState.showNotifier(
            '已自动同步节点：$proxyName（${active.displayName}）',
          );
          return true;
        case ExternalReloadOutcome.validatedIdle:
          globalState.showNotifier(
            '已保存节点选择：$proxyName（${active.displayName} 启动时生效）',
          );
          return true;
        case ExternalReloadOutcome.rolledBack:
          globalState.showNotifier(
            '节点同步失败并已恢复原配置：${reload.error ?? '未知错误'}',
          );
          return false;
        case ExternalReloadOutcome.failedStopped:
          fatalError = reload.error ?? '重载与原内核恢复均失败，代理已停止。';
          globalState.showNotifier(fatalError);
          return false;
      }
    } catch (e) {
      globalState.showNotifier('节点同步失败并已保留原配置：$e');
      return false;
    } finally {
      final base = system.isAndroid ? state : mgr.state;
      state = fatalError != null
          ? base.copyWith(isBusy: false, lastError: fatalError)
          : base.copyWith(isBusy: false);
    }
  }

  /// Safely updates a native sing-box / Xray JSON selection, runs precheck,
  /// reloads the active core only if running (never launching an idle desktop
  /// core), and restores/fails closed on error.
  Future<bool> selectNativeOutbound({
    required String groupName,
    required String proxyName,
  }) async {
    final active = state.activeCore;
    if (active != CoreKind.singBox && active != CoreKind.xray) return false;
    final mgr = await _ensureManager();
    final path = mgr.state.nativeConfigPaths[active];
    if (path == null || !await File(path).exists()) {
      globalState.showNotifier('未找到 ${active.displayName} 原生 JSON 配置文件。');
      return false;
    }
    if (state.isBusy) return false;
    state = state.copyWith(isBusy: true, clearLastError: true);
    final file = File(path);
    final previousContent = await file.readAsString();
    String? fatalError;
    try {
      final updated = NativeCoreProxyAdapter.applySelection(
        core: active,
        rawJson: previousContent,
        groupName: groupName,
        proxyName: proxyName,
      );
      if (system.isAndroid) {
        await file.writeAsString(updated, flush: true);
        final res = await _selectAndroid(mgr, active);
        if (!res.success) {
          await file.writeAsString(previousContent, flush: true);
          final note = state.lastError != null
              ? '切换失败（请检查内核运行状态）：${res.message}'
              : '切换失败并已恢复原配置：${res.message}';
          globalState.showNotifier(note);
          return false;
        }
        globalState.showNotifier('已切换并重载：$proxyName（${active.displayName}）');
        ref.read(homeExitCardProvider.notifier).onProxyRouteSwitched();
        return true;
      }

      final rec = mgr.state.installed[active];
      if (rec == null) {
        globalState.showNotifier('未安装 ${active.displayName} 二进制。');
        return false;
      }
      final prepared = await mgr.prepareExternalRuntimeConfig(
        targetCore: active,
        nativeJsonContent: updated,
        writeToDisk: false,
      );
      if (!prepared.translation.success ||
          prepared.runtimeConfigPath == null ||
          prepared.translation.outputContent == null) {
        final reason = prepared.translation.errors.isNotEmpty
            ? prepared.translation.errors.first
            : '原生 JSON 校验失败。';
        globalState.showNotifier('切换失败并已保留原配置：$reason');
        return false;
      }
      final runtimePath = prepared.runtimeConfigPath!;
      final reload = await mgr.externalRunner.reloadConfig(
        kind: active,
        binaryPath: rec.filePath,
        configPath: runtimePath,
        workDir: p.dirname(runtimePath),
        expectedListenPort: prepared.listenPort,
        newContent: updated,
      );
      switch (reload.outcome) {
        case ExternalReloadOutcome.reloaded:
          if (!p.equals(file.path, runtimePath)) {
            await file.writeAsString(updated, flush: true);
          }
          globalState.showNotifier('已切换并重载：$proxyName（${active.displayName}）');
          ref.read(homeExitCardProvider.notifier).onProxyRouteSwitched();
          return true;
        case ExternalReloadOutcome.validatedIdle:
          if (!p.equals(file.path, runtimePath)) {
            await file.writeAsString(updated, flush: true);
          }
          globalState.showNotifier(
            '已切换节点：$proxyName（${active.displayName} 启动时生效）',
          );
          return true;
        case ExternalReloadOutcome.rolledBack:
          globalState.showNotifier(
            '切换失败并已恢复原配置：${reload.error ?? '未知错误'}',
          );
          return false;
        case ExternalReloadOutcome.failedStopped:
          fatalError = reload.error ?? '切换与原内核恢复均失败，代理已停止。';
          globalState.showNotifier(fatalError);
          return false;
      }
    } catch (e) {
      if (system.isAndroid) {
        await file.writeAsString(previousContent, flush: true);
      }
      globalState.showNotifier('切换失败已恢复原配置：$e');
      return false;
    } finally {
      final base = system.isAndroid ? state : mgr.state;
      state = fatalError != null
          ? base.copyWith(isBusy: false, lastError: fatalError)
          : base.copyWith(isBusy: false);
    }
  }

  Future<void> setVersionLocked(bool locked) async {
    final mgr = await _ensureManager();
    await mgr.setVersionLocked(locked);
    await _sync(mgr);
  }

  Future<void> setChannel(CoreChannel channel) async {
    final mgr = await _ensureManager();
    await mgr.setChannel(channel);
    await _sync(mgr);
  }

  Future<void> setConfigMode(CoreConfigMode mode) async {
    final mgr = await _ensureManager();
    await mgr.setConfigMode(mode);
    await _sync(mgr);
  }

  Future<void> setNativeConfigPath(CoreKind kind, String path) async {
    final mgr = await _ensureManager();
    await mgr.setNativeConfigPath(kind, path);
    await _sync(mgr);
  }

  /// Use Bettbox's own group insertion and front resolution for both preview
  /// and launch. Do not export the host VPN, DNS or controller settings.
  /// When ordinary Mihomo rejects a Smart/Concord profile during node patching,
  /// safely fall back to the unmodified profile YAML on disk so Concord and
  /// Mihomo Smart are never blocked by ordinary Mihomo's parser limits.
  Future<String> effectiveProfile(Profile profile) async {
    final nodes = ref.read(nodesProvider);
    final patches = nodes.patchOf(profile.id, managed: profile.isManaged);
    final path = await appPath.getProfilePath(profile.id);
    if (patches.isEmpty) return File(path).readAsString();
    try {
      final setup = await globalState.buildSetupParams(
        patchConfig: ref.read(patchClashConfigProvider),
        profile: profile,
      );
      final yaml = await clashCore.getRuntimeConfig(setup.copyWith(patch: {
        'nodes': patches,
        'providers-path': setup.patch?['providers-path'],
      }));
      if (ref.read(currentProfileProvider) != profile ||
          ref.read(nodesProvider) != nodes ||
          yaml.trim().isEmpty) {
        throw const FormatException('节点或配置已变更，请重试。');
      }
      return yaml;
    } catch (_) {
      final rawFile = File(path);
      if (await rawFile.exists()) {
        final raw = await rawFile.readAsString();
        if (raw.trim().isNotEmpty) return raw;
      }
      rethrow;
    }
  }

  Future<String?> _readActiveProfileYaml() async {
    final profile = ref.read(currentProfileProvider);
    if (profile == null) return null;
    try {
      final yaml = await effectiveProfile(profile);
      return UnifiedConfigAdapter.withSelections(yaml, profile.selectedMap);
    } on FormatException {
      rethrow;
    } catch (e) {
      throw FormatException('无法生成当前配置（$e），请检查节点、前置代理及代理组选择。');
    }
  }

  Future<CoreCompatibilityReport?> checkCurrentProfileCompatibility({
    CoreKind? targetCore,
  }) async {
    final mgr = await _ensureManager();
    final target = targetCore ?? state.activeCore;

    // In native config mode for sing-box / Xray-core, validate the bound native JSON.
    if (mgr.state.configMode == CoreConfigMode.native &&
        (target == CoreKind.singBox || target == CoreKind.xray)) {
      final nativePath = mgr.state.nativeConfigPaths[target];
      if (nativePath == null || !await File(nativePath).exists()) {
        final report = CoreCompatibilityReport(
          targetCore: target,
          compatible: false,
          errors: ['原生配置模式下尚未绑定 ${target.displayName} 的本地 JSON 文件。'],
        );
        state = state.copyWith(lastCompatibilityReport: report);
        return report;
      }
      final raw = await File(nativePath).readAsString();
      final report = mgr.checkProfileCompatibility(
        raw,
        targetCore: target,
        configMode: CoreConfigMode.native,
      );
      state = state.copyWith(lastCompatibilityReport: report);
      return report;
    }

    String? yaml;
    try {
      yaml = await _readActiveProfileYaml();
    } on FormatException catch (error) {
      final report = CoreCompatibilityReport(
        targetCore: target, compatible: false, errors: [error.message],
      );
      state = state.copyWith(lastCompatibilityReport: report);
      return report;
    }
    if (yaml == null || yaml.trim().isEmpty) {
      final report = CoreCompatibilityReport(
        targetCore: target,
        compatible: target.isMihomoFamily,
        errors: target.isMihomoFamily ? const [] : const ['缺少有效配置。'],
        warnings: const ['当前未选择配置文件，无法读取节点与策略组；添加节点或导入订阅后可再次执行预检。'],
      );
      state = state.copyWith(lastCompatibilityReport: report);
      return report;
    }
    final report = mgr.checkProfileCompatibility(yaml, targetCore: target);
    state = state.copyWith(lastCompatibilityReport: report);
    return report;
  }

  Future<CoreBinaryRecord> importCoreBinary({
    required CoreKind kind,
    required String sourceFilePath,
    required String versionLabel,
  }) async {
    final mgr = await _ensureManager();
    state = state.copyWith(isBusy: true, clearLastError: true);
    String? importError;
    try {
      final record = await mgr.importCoreBinary(
        kind: kind,
        sourceFilePath: sourceFilePath,
        versionLabel: versionLabel,
      );
      return record;
    } catch (e) {
      importError = e.toString();
      rethrow;
    } finally {
      state = importError != null
          ? mgr.state.copyWith(isBusy: false, lastError: importError)
          : mgr.state.copyWith(isBusy: false);
    }
  }

  /// Reloads an actively running desktop external core (`Concord`, `Mihomo Smart`,
  /// `sing-box`, or `Xray-core`) after the user switches to another profile.
  Future<bool> reloadActiveExternalCoreForProfileChange() async {
    if (!system.isDesktop) return false;
    final mgr = _manager ?? CoreManager.maybeInstance;
    if (mgr == null || !mgr.externalRunner.isRunning) return false;
    final active = mgr.state.activeCore;
    if (active == CoreKind.mihomo && !mgr.isStandaloneSmartKind(active)) {
      return false;
    }
    final patchConfig = ref.read(patchClashConfigProvider);
    final port = await startDesktopActiveExternalCore(
      mixedPort: patchConfig.mixedPort,
    );
    if (port == null) {
      await mgr.externalRunner.stop();
      mgr.concordController = null;
      globalState.startTime = null;
      ref.read(runTimeProvider.notifier).value = null;
      return false;
    }
    globalState.startTime ??= DateTime.now();
    ref.read(runTimeProvider.notifier).value = 0;
    await globalState.appController.updateProviders();
    await globalState.appController.updateGroups();
    globalState.appController.schedulePostProviderRefresh();
    return true;
  }

  CoreApplyCallback _applyTransaction(CoreManager mgr) {
    final wasRunning =
        globalState.isStart ||
        ref.read(runTimeProvider.notifier).isStart ||
        mgr.externalRunner.isRunning;
    var changed = false;
    var restoring = false;
    return (target, executablePath) async {
      if (restoring && !changed) return;
      final restore = restoring;
      restoring = true;

      Future<void> releaseOldRunningCore() async {
        changed = true;
        if (mgr.externalRunner.isRunning) {
          await mgr.externalRunner.stop();
          mgr.concordController = null;
          mgr.smartController = null;
        }
        if (globalState.isStart || ref.read(runTimeProvider.notifier).isStart) {
          await globalState.appController.updateStatus(false);
        } else {
          // Ensure Mihomo IPC listener is closed even if globalState.isStart
          // was already false so port 7890 never collides on Windows.
          try {
            await clashCore.stopListener();
          } catch (_) {}
        }
      }

      Future<void> syncExternalRunningState() async {
        globalState.startTime = DateTime.now();
        ref.read(runTimeProvider.notifier).value = 0;
        await globalState.startUpdateTasks([
          globalState.appController.updateRunTime,
        ]);
        try {
          await globalState.appController.updateProviders();
          await globalState.appController.updateGroups();
          globalState.appController.schedulePostProviderRefresh();
        } catch (_) {}
      }

      final patchConfig = ref.read(patchClashConfigProvider);
      final configuredMixedPort = patchConfig.mixedPort > 0
          ? patchConfig.mixedPort
          : UnifiedConfigAdapter.defaultMixedPort;
      final targetIsStandaloneSmart = mgr.isStandaloneSmartKind(target);
      final targetIsExternalCli =
          target == CoreKind.concord ||
          targetIsStandaloneSmart ||
          !target.isMihomoFamily;

      // ── IDLE SWITCH PATH (proxy is currently STOPPED) ──────────────────────
      // Never force-start the proxy when switching cores while stopped!
      // Instead: verify the target binary is genuinely executable, run native
      // pre-flight config check when a profile exists, stop any stray external
      // process, and cleanly switch the persisted activeCore.
      if (!wasRunning && !restore) {
        if (targetIsExternalCli) {
          final probe = await mgr.externalRunner.probeBinaryExecutable(
            kind: target,
            binaryPath: executablePath,
          );
          if (!probe.valid) {
            throw StateError(
              '${target.displayName} 可执行文件自检失败（退出码 ${probe.exitCode}）：${probe.output}',
            );
          }
          // Run native preflight check when a profile is already selected.
          final hasProfile = ref.read(currentProfileProvider) != null;
          if (target == CoreKind.concord && hasProfile) {
            final yaml = await _readActiveProfileYaml();
            if (yaml != null && yaml.trim().isNotEmpty) {
              final prepared = await mgr.prepareConcordRuntimeConfig(
                activeProfileYaml: yaml,
                overridePort: configuredMixedPort,
                overrideMode: patchConfig.mode.name,
                enableTun: false,
              );
              if (!prepared.translation.success ||
                  prepared.runtimeConfigPath == null ||
                  prepared.workDir == null) {
                throw StateError(
                  prepared.translation.errors.isNotEmpty
                      ? prepared.translation.errors.first
                      : '无法为 Concord 生成有效运行配置。',
                );
              }
              final check = await mgr.externalRunner.validateConfigWithBinary(
                kind: CoreKind.concord,
                binaryPath: executablePath,
                configPath: prepared.runtimeConfigPath!,
                workDir: prepared.workDir!,
              );
              if (!check.valid) {
                final detail =
                    ExternalCoreRunner.extractDiagnosticSummary(check.output);
                throw StateError(
                  'Concord 原生预检失败（exit ${check.exitCode}）${detail.isNotEmpty ? '：$detail' : ''}',
                );
              }
            }
          } else if (targetIsStandaloneSmart && hasProfile) {
            final yaml = await _readActiveProfileYaml();
            if (yaml != null && yaml.trim().isNotEmpty) {
              final dir = await Directory(p.join(mgr.storageRootDir, 'smart'))
                  .create(recursive: true);
              final file = File(p.join(dir.path, 'profile.yaml'));
              await file.writeAsString(
                PackagedCore.prepareSmartYaml(
                  yaml,
                  mixedPort: configuredMixedPort,
                  hasLightGbmModel:
                      File(p.join(dir.path, 'Model.bin')).existsSync(),
                ),
                flush: true,
              );
              final check = await mgr.externalRunner.validateConfigWithBinary(
                kind: CoreKind.mihomoSmart,
                binaryPath: executablePath,
                configPath: file.path,
                workDir: dir.path,
              );
              if (!check.valid) {
                final detail =
                    ExternalCoreRunner.extractDiagnosticSummary(check.output);
                throw StateError(
                  'Mihomo Smart 原生预检失败（exit ${check.exitCode}）${detail.isNotEmpty ? '：$detail' : ''}',
                );
              }
            }
          } else if (!target.isMihomoFamily &&
              (hasProfile || mgr.state.configMode == CoreConfigMode.native)) {
            final cfg = await _readConfigForTarget(mgr, target);
            final hasNative = mgr.state.configMode == CoreConfigMode.native &&
                (mgr.state.nativeConfigPaths[target]?.isNotEmpty ?? false);
            if ((cfg != null && cfg.trim().isNotEmpty) || hasNative) {
              final prepared = await mgr.prepareExternalRuntimeConfig(
                targetCore: target,
                activeProfileYaml: cfg,
                overridePort: mgr.state.configMode == CoreConfigMode.unified
                    ? configuredMixedPort
                    : null,
              );
              if (!prepared.translation.success ||
                  prepared.runtimeConfigPath == null) {
                throw StateError(
                  prepared.translation.errors.isNotEmpty
                      ? prepared.translation.errors.first
                      : '无法为 ${target.displayName} 生成有效运行配置。',
                );
              }
              final check = await mgr.externalRunner.validateConfigWithBinary(
                kind: target,
                binaryPath: executablePath,
                configPath: prepared.runtimeConfigPath!,
                workDir: p.dirname(prepared.runtimeConfigPath!),
              );
              if (!check.valid) {
                final detail =
                    ExternalCoreRunner.extractDiagnosticSummary(check.output);
                throw StateError(
                  '${target.displayName} 原生预检失败（exit ${check.exitCode}）${detail.isNotEmpty ? '：$detail' : ''}',
                );
              }
            }
          }
          if (mgr.externalRunner.isRunning) {
            await mgr.externalRunner.stop();
          }
          mgr.concordController = null;
          mgr.smartController = null;
          return;
        }

        // Idle switch back to bundled Mihomo IPC core: ensure IPC is healthy
        // without unexpectedly starting proxy traffic.
        changed = true;
        await mgr.externalRunner.stop();
        mgr.concordController = null;
        mgr.smartController = null;
        if (clashService == null) throw StateError('内核服务不可用');
        await globalState.appController.restartCoreForSwitch();
        return;
      }

      // ── LIVE HOT-SWITCH PATH (proxy IS running, or rolling back) ───────────
      if (target == CoreKind.concord) {
        final yaml = await _readActiveProfileYaml();
        if (yaml == null || yaml.trim().isEmpty) {
          throw const FormatException('当前无有效订阅配置，无法启动 Concord。');
        }
        final canUseTun = patchConfig.tun.enable &&
            !system.isMacOS &&
            await system.checkIsAdmin();
        final prepared = await mgr.prepareConcordRuntimeConfig(
          activeProfileYaml: yaml,
          overridePort: configuredMixedPort,
          overrideMode: patchConfig.mode.name,
          enableTun: canUseTun,
        );
        if (!prepared.translation.success ||
            prepared.runtimeConfigPath == null ||
            prepared.workDir == null) {
          throw StateError(
            prepared.translation.errors.isNotEmpty
                ? prepared.translation.errors.first
                : '无法为 Concord 生成有效运行配置。',
          );
        }
        final ctl = (prepared.controllerAddress != null &&
                prepared.controllerSecret != null)
            ? ConcordControllerClient.fromAddress(
                prepared.controllerAddress!,
                secret: prepared.controllerSecret!,
              )
            : null;
        mgr.concordController = null;
        await mgr.externalRunner.start(
          kind: CoreKind.concord,
          binaryPath: executablePath,
          configPath: prepared.runtimeConfigPath!,
          workDir: prepared.workDir!,
          expectedListenPort: prepared.listenPort,
          concordController: ctl,
          beforeStop: releaseOldRunningCore,
        );
        mgr.concordController = ctl;
        await syncExternalRunningState();
        return;
      }

      mgr.concordController = null;
      mgr.smartController = null;
      if (targetIsStandaloneSmart) {
        final yaml = await _readActiveProfileYaml();
        if (yaml == null || yaml.trim().isEmpty) {
          throw const FormatException('当前无有效订阅配置，无法启动 Mihomo Smart。');
        }
        final prepared = await mgr.prepareSmartRuntimeConfig(
          activeProfileYaml: yaml,
          overridePort: configuredMixedPort,
          overrideMode: patchConfig.mode.name,
          enableController: true,
        );
        final ctl = (prepared.controllerAddress != null &&
                prepared.controllerSecret != null)
            ? ConcordControllerClient.fromAddress(
                prepared.controllerAddress!,
                secret: prepared.controllerSecret!,
              )
            : null;
        await mgr.externalRunner.start(
          kind: target,
          binaryPath: executablePath,
          configPath: prepared.runtimeConfigPath,
          workDir: prepared.workDir,
          expectedListenPort: prepared.listenPort,
          beforeStop: releaseOldRunningCore,
        );
        mgr.smartController = ctl;
        await syncExternalRunningState();
        return;
      }

      if (!target.isMihomoFamily) {
        final yaml = await _readConfigForTarget(mgr, target);
        final prepared = await mgr.prepareExternalRuntimeConfig(
          targetCore: target,
          activeProfileYaml: yaml,
          overridePort: mgr.state.configMode == CoreConfigMode.unified
              ? configuredMixedPort
              : null,
        );
        if (!prepared.translation.success ||
            prepared.runtimeConfigPath == null) {
          throw StateError(
            prepared.translation.errors.isNotEmpty
                ? prepared.translation.errors.first
                : '无法为 ${target.displayName} 生成有效运行配置。',
          );
        }
        await mgr.externalRunner.start(
          kind: target,
          binaryPath: executablePath,
          configPath: prepared.runtimeConfigPath!,
          workDir: p.dirname(prepared.runtimeConfigPath!),
          expectedListenPort: prepared.listenPort,
          beforeStop: releaseOldRunningCore,
        );
        await syncExternalRunningState();
        return;
      }

      // Switching back to Mihomo-family IPC core while running:
      // Stop any external CLI core first, restart Mihomo IPC, and explicitly
      // verify the proxy listener starts so rollback triggers if startup fails.
      changed = true;
      await mgr.externalRunner.stop();
      if (clashService == null) throw StateError('内核服务不可用');
      await globalState.appController.restartCoreForSwitch();
      if (wasRunning && !globalState.isStart) {
        await globalState.appController.updateStatus(true);
        if (!globalState.isStart) {
          throw StateError(restore ? '原代理未恢复' : 'Mihomo 代理监听未成功启动');
        }
      }
    };
  }

  Future<String?> _readConfigForTarget(CoreManager mgr, CoreKind target) async {
    if (mgr.state.configMode == CoreConfigMode.native &&
        (target == CoreKind.singBox || target == CoreKind.xray)) {
      // Let CoreManager._runPreFlightCompatibilityCheck strictly load & validate
      // nativeConfigPaths[target] (catching missing path, missing file, empty, or non-JSON).
      return null;
    }
    return _readActiveProfileYaml();
  }

  Future<CoreSwitchResult> switchCore(
    CoreKind targetCore, {
    bool forceIgnoreCompatibilityWarnings = false,
  }) async {
    if (system.isIOS) {
      if (state.isBusy) return CoreSwitchResult(success:false,activeCore:state.activeCore,message:'正在切换，请稍候。');
      state = state.copyWith(isBusy:true);
      try {
        await globalState.appController.appleTunnel.selectEngine(targetCore);
        state = state.copyWith(activeCore:targetCore);
        return CoreSwitchResult(success:true,activeCore:targetCore,message:'已选择 ${targetCore.displayName}，下次连接生效。');
      } catch (_) {
        return CoreSwitchResult(success:false,activeCore:state.activeCore,message:'无法切换，请断开 VPN 并检查隧道权限和存储状态。');
      } finally {
        state = state.copyWith(isBusy:false);
      }
    }
    final mgr = await _ensureManager();
    if (state.isBusy) {
      return CoreSwitchResult(
        success: false,
        activeCore: state.activeCore,
        message: '操作进行中，请稍候。',
      );
    }
    state = state.copyWith(isBusy: true, clearLastError: true);
    CoreSwitchResult? result;
    try {
      if (system.isAndroid) {
        result = await _selectAndroid(mgr, targetCore);
        if (result.success) {
          // Commit the newly selected core state BEFORE refreshing providers &
          // groups so CoreProxyBridge queries the new active core.
          state = state.copyWith(isBusy: false);
          if (targetCore == CoreKind.mihomo) {
            // Reload user's full YAML into libmeta.so (replacing the neutral
            // TUN shell that was loaded while Concord/Smart owned the profile).
            try {
              await globalState.appController.setupClashConfig();
            } catch (_) {}
          }
          try {
            await globalState.appController.updateProviders();
            await globalState.appController.updateGroups();
            if (globalState.isStart || ref.read(runTimeProvider.notifier).isStart) {
              globalState.appController.schedulePostProviderRefresh();
            }
          } catch (_) {}
        }
        return result;
      }
      final isRunning =
          globalState.isStart ||
          ref.read(runTimeProvider.notifier).isStart ||
          mgr.externalRunner.isRunning;
      final cfg = await _readConfigForTarget(mgr, targetCore);
      result = await mgr.switchCore(
        targetCore,
        activeProfileYaml: cfg,
        forceIgnoreCompatibilityWarnings: forceIgnoreCompatibilityWarnings,
        allowMissingProfileWhenIdle: !isRunning,
        onApplyCore: _applyTransaction(mgr),
      );
      if (result.success) {
        // Commit mgr.state (new activeCore) BEFORE updateProviders/updateGroups!
        state = mgr.state.copyWith(isBusy: false);
        try {
          await globalState.appController.updateProviders();
          await globalState.appController.updateGroups();
          if (isRunning) {
            globalState.appController.schedulePostProviderRefresh();
          }
        } catch (_) {}
        if (isRunning) {
          ref.read(homeExitCardProvider.notifier).onProxyRouteSwitched();
        }
      }
      return result;
    } finally {
      state = (system.isAndroid ? state : mgr.state).copyWith(isBusy: false);
      if (result != null && !result.success) {
        ref
            .read(homeExitCardProvider.notifier)
            .onRuntimeFailure('内核切换未完成或已回滚，已重新核验实际出口');
      }
    }
  }

  Future<CoreSwitchResult> rollbackToHistory(String historyId) async {
    final mgr = await _ensureManager();
    state = state.copyWith(isBusy: true, clearLastError: true);
    try {
      final hist = mgr.state.history
          .where((h) => h.id == historyId)
          .firstOrNull;
      final cfg = hist != null
          ? await _readConfigForTarget(mgr, hist.kind)
          : await _readActiveProfileYaml();
      return await mgr.rollbackToHistory(
        historyId,
        activeProfileYaml: cfg,
        onApplyCore: _applyTransaction(mgr),
      );
    } finally {
      state = mgr.state.copyWith(isBusy: false);
    }
  }

  Future<CoreSwitchResult> resetToBundledDefault() async {
    final mgr = await _ensureManager();
    state = state.copyWith(isBusy: true, clearLastError: true);
    try {
      return await mgr.resetToBundledDefault(
        onApplyCore: _applyTransaction(mgr),
      );
    } finally {
      state = mgr.state.copyWith(isBusy: false);
    }
  }
}

final coreManagerProvider =
    NotifierProvider<CoreManagerNotifier, CoreManagerState>(
      CoreManagerNotifier.new,
    );
