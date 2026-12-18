import 'dart:io';

import 'package:bett_box/clash/clash.dart';
import 'package:bett_box/common/common.dart';
import 'package:bett_box/cores/cores.dart';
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
    final existing = CoreManager.maybeInstance;
    if (existing != null && existing.isInitialized) {
      _manager = existing;
      return existing.state;
    }
    return CoreManagerState(
      isDesktopDynamicSwitchSupported: !system.isAndroid,
      platformRestrictionNote: system.isAndroid
          ? 'Android 平台受系统安全策略限制，当前使用随安装包内建的 Mihomo (libmeta.so)；桌面端支持四内核切换、导入与原生配置模式。'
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
    final mgr = await _ensureManager();
    await mgr.initialize();
    state = mgr.state;
  }

  Future<void> setVersionLocked(bool locked) async {
    final mgr = await _ensureManager();
    await mgr.setVersionLocked(locked);
    state = mgr.state;
  }

  Future<void> setChannel(CoreChannel channel) async {
    final mgr = await _ensureManager();
    await mgr.setChannel(channel);
    state = mgr.state;
  }

  Future<void> setConfigMode(CoreConfigMode mode) async {
    final mgr = await _ensureManager();
    await mgr.setConfigMode(mode);
    state = mgr.state;
  }

  Future<void> setNativeConfigPath(CoreKind kind, String path) async {
    final mgr = await _ensureManager();
    await mgr.setNativeConfigPath(kind, path);
    state = mgr.state;
  }

  Future<String?> _readActiveProfileYaml() async {
    final profileId = ref.read(currentProfileIdProvider);
    if (profileId == null || profileId.isEmpty) return null;
    try {
      final path = await appPath.getProfilePath(profileId);
      final file = File(path);
      if (await file.exists()) {
        return await file.readAsString();
      }
    } catch (_) {}
    return null;
  }

  Future<CoreCompatibilityReport?> checkCurrentProfileCompatibility({
    CoreKind? targetCore,
  }) async {
    final mgr = await _ensureManager();
    final target = targetCore ?? mgr.state.activeCore;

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
        state = mgr.state.copyWith(lastCompatibilityReport: report);
        return report;
      }
      final raw = await File(nativePath).readAsString();
      final report = mgr.checkProfileCompatibility(
        raw,
        targetCore: target,
        configMode: CoreConfigMode.native,
      );
      state = mgr.state;
      return report;
    }

    final yaml = await _readActiveProfileYaml();
    if (yaml == null || yaml.trim().isEmpty) {
      final report = CoreCompatibilityReport(
        targetCore: target,
        compatible: true,
        warnings: const ['当前未选择配置文件，无法读取节点与策略组；导入订阅后可再次执行预检。'],
      );
      state = mgr.state.copyWith(lastCompatibilityReport: report);
      return report;
    }
    final report = mgr.checkProfileCompatibility(yaml, targetCore: target);
    state = mgr.state;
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

  Future<void> _applyCoreLive(CoreKind target, String executablePath) async {
    if (system.isAndroid) return;
    final mgr = await _ensureManager();
    if (target == CoreKind.singBox || target == CoreKind.xray) {
      // Stop Mihomo cleanly via updateStatus(false) so runTimeProvider & ports reset.
      if (globalState.isStart || ref.read(runTimeProvider.notifier).isStart) {
        await globalState.appController.updateStatus(false);
      }
      final yaml = await _readActiveProfileYaml();
      final prepared = await mgr.prepareExternalRuntimeConfig(
        targetCore: target,
        activeProfileYaml: yaml,
      );
      if (!prepared.translation.success || prepared.runtimeConfigPath == null) {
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
      );
      return;
    }

    // Switching back to Mihomo-family core: stop any external CLI core first.
    await mgr.externalRunner.stop();
    if (clashService == null) return;
    await globalState.appController.restartCoreForSwitch();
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
    final mgr = await _ensureManager();
    state = state.copyWith(isBusy: true, clearLastError: true);
    try {
      final cfg = await _readConfigForTarget(mgr, targetCore);
      return await mgr.switchCore(
        targetCore,
        activeProfileYaml: cfg,
        forceIgnoreCompatibilityWarnings: forceIgnoreCompatibilityWarnings,
        onApplyCore: _applyCoreLive,
      );
    } finally {
      state = mgr.state.copyWith(isBusy: false);
    }
  }

  Future<CoreSwitchResult> rollbackToHistory(String historyId) async {
    final mgr = await _ensureManager();
    state = state.copyWith(isBusy: true, clearLastError: true);
    try {
      final hist = mgr.state.history.where((h) => h.id == historyId).firstOrNull;
      final cfg = hist != null
          ? await _readConfigForTarget(mgr, hist.kind)
          : await _readActiveProfileYaml();
      return await mgr.rollbackToHistory(
        historyId,
        activeProfileYaml: cfg,
        onApplyCore: _applyCoreLive,
      );
    } finally {
      state = mgr.state.copyWith(isBusy: false);
    }
  }

  Future<CoreSwitchResult> resetToBundledDefault() async {
    final mgr = await _ensureManager();
    state = state.copyWith(isBusy: true, clearLastError: true);
    try {
      return await mgr.resetToBundledDefault(onApplyCore: _applyCoreLive);
    } finally {
      state = mgr.state.copyWith(isBusy: false);
    }
  }
}

final coreManagerProvider =
    NotifierProvider<CoreManagerNotifier, CoreManagerState>(
      CoreManagerNotifier.new,
    );
