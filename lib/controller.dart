import 'dart:async';
import 'apple/tunnel.dart';
import 'clash/apple_handler.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:bett_box/clash/clash.dart';
import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/features/network_diagnostics/network_diagnostics.dart';
import 'package:bett_box/features/phase5/profile_guard.dart';
import 'package:bett_box/helper/helper.dart';
import 'package:bett_box/models/local_nodes.dart';

import 'package:bett_box/plugins/app.dart';
import 'package:bett_box/plugins/service.dart' as vpn_service;
import 'package:bett_box/providers/providers.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/widgets/app_update_dialog.dart';
import 'package:bett_box/widgets/input.dart';
import 'package:collection/collection.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:bett_box/widgets/disclaimer_dialog.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' hide windows;
import 'package:restart_app/restart_app.dart';
import 'package:synchronized/synchronized.dart';
import 'package:tray_manager/tray_manager.dart';

import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:yaml/yaml.dart';

import 'common/archive.dart'
    show
        BackupPasswordException,
        createRestoreStaging,
        decodeBackupArchive,
        restoreBackupFiles;
import 'common/common.dart';
import 'common/dav_client.dart';
import 'common/network_matcher.dart';
import 'common/profile_recovery.dart';
import 'models/models.dart';
import 'views/config/network.dart' show showVpnRestartTip;
import 'views/profiles/add_rule_dialog.dart';
import 'views/profiles/override_profile.dart' show OverrideProfileView;
import 'views/proxies/common.dart' show cancelDelayTests;

part 'controller/runtime.dart';
part 'controller/profiles.dart';
part 'controller/bundles.dart';
part 'controller/proxies.dart';
part 'controller/app_update.dart';
part 'controller/startup.dart';
part 'controller/navigation.dart';
part 'controller/settings.dart';
part 'controller/rules.dart';
part 'controller/backup.dart';
part 'controller/recovery.dart';

const _autoBackupFingerprintKey = 'auto_backup_fingerprint';
const List<Duration> _kGroupRetryDelays = [
  Duration.zero,
  Duration(milliseconds: 50),
  Duration(milliseconds: 150),
  Duration(milliseconds: 400),
];
const _managedScriptBackupKey = 'managedScript';
const _backupDesktopKey = 'backupDesktop';
const _configBackupName = 'config.json';
const _profilesBackupName = 'profiles.json';
const _profileBackupKeys = {
  'profiles',
  'currentProfileId',
  'scriptProps',
  'managedProps',
  'nodes',
  _managedScriptBackupKey,
};

class AppController {
  int? lastProfileModified;

  final BuildContext context;
  final WidgetRef _ref;
  WidgetRef get ref => _ref;

  Timer? _wakelockSyncTimer;
  final List<Log> _pendingLogs = [];
  Completer<void>? _exitLock;
  final Lock _coreLifecycleLock = Lock(reentrant: true);
  int _backgroundLoadVersion = 0;

  int _updateGroupsRetryCount = 0;
  bool _isUpdatingGroups = false;
  Timer? _updateGroupsRetryTimer;
  int _coreGeneration = 0;
  int _setupGeneration = 0;
  String? _loadedProfileId;
  String? _prunedOverlay;
  final Set<String> _updatingProfileIds = {};
  final Lock _bundleLock = Lock();
  final Lock _localProfileLock = Lock();
  final Set<String> _pendingBundleIds = {};
  final Set<String> _refreshingBundleIds = {};
  int _localNetworkId = 0;
  Timer? _idleGcTimer;
  Timer? _expandedUpdateTimer;
  bool _isAutoBackupPending = false;
  bool _isAutoBackupRunning = false;
  bool _isAutoBackupSuppressed = false;
  bool _autoStartPending = false;
  String? _rolledBackFrom;
  DateTime _lastModeChangeTime = DateTime.fromMillisecondsSinceEpoch(0);
  Mode? _appliedMode;
  bool _downloadWatched = false;
  bool _isUpdateDialogOpen = false;
  bool _isUpdateChecked = false;
  String? _promptedUpdateTag;
  Map<String, dynamic>? _latestUpdateData;
  Timer? _updateCheckTimer;
  bool _resumeAfterInstall = false;
  Future<void>? _initCoreFuture;

  AppController(this.context, WidgetRef ref) : _ref = ref;

  bool get shouldCorePushForeground =>
      !globalState.backgroundMode.value ||
      (system.isDesktop && _ref.read(vpnSettingProvider).trayEnhancement);

  bool get _closeConnectionsOnSwitch => system.isAndroid
      ? _ref.read(vpnSettingProvider).quickResponse
      : _ref.read(appSettingProvider).closeConnections;

  void scheduleIdleGc({Duration delay = const Duration(seconds: 2)}) {
    _idleGcTimer?.cancel();
    _idleGcTimer = Timer(delay, () {
      _idleGcTimer = null;
      unawaited(
        clashCore.requestGc(forceFreeOSMemory: true, purge: system.isAndroid),
      );
    });
  }

  void setupClashConfigDebounce() {
    debouncer.call(FunctionTag.setupClashConfig, () async {
      await safeRun(() async {
        await setupClashConfig();
      }, needLoading: true);
    });
  }

  void updateClashConfigDebounce() {
    debouncer.call(FunctionTag.updateClashConfig, () async {
      await updateClashConfig();
    });
  }

  void updateGroupsDebounce() {
    debouncer.call(FunctionTag.updateGroups, updateGroups);
  }

  void addCheckIpNumDebounce() {
    debouncer.call(FunctionTag.addCheckIpNum, () {
      _ref.read(checkIpNumProvider.notifier).add();
    });
  }

  void addCheckIp() {
    _ref.read(checkIpNumProvider.notifier).add();
  }

  void applyProfileDebounce({bool silence = false}) {
    debouncer.call(FunctionTag.applyProfile, (bool silence) {
      applyProfile(silence: silence);
    }, args: [silence]);
  }

  void savePreferencesDebounce() {
    debouncer.call(FunctionTag.savePreferences, () async {
      await routeIdleObserver.whenIdle();
      await savePreferences();
    });
  }

  final Map<
      String,
      ({String profileId, bool hadKey, String? mapValue, String effectiveNow})>
      _pendingProxyRollback = {};

  void changeProxyDebounce(String groupName, String proxyName) {
    debouncer.call(FunctionTag.changeProxy, (
      String groupName,
      String proxyName,
    ) async {
      final ok = await changeProxy(groupName: groupName, proxyName: proxyName);
      await updateGroups();
      if (ok) {
        addCheckIp();
      }
    }, args: [groupName, proxyName]);
  }

  void _invalidateCoreReads() {
    _coreGeneration++;
    _backgroundLoadVersion++;
    _updateGroupsRetryTimer?.cancel();
    _updateGroupsRetryTimer = null;
    _updateGroupsRetryCount = 0;
  }

  void _cancelDelayTests() {
    cancelDelayTests();
    _ref.read(delayDataSourceProvider.notifier).dropTesting();
  }

  Future<void> flushDns() async {
    await clashCore.flushFakeIP();
    await clashCore.flushDnsCache();
  }

  Future<void> restartCore() {
    return _coreLifecycleLock.synchronized(() async {
      _ref.read(isRestartingCoreProvider.notifier).value = true;
      try {
        await _restartCore();
      } catch (err) {
        _reportCoreRestartFailure(err);
        rethrow;
      } finally {
        _ref.read(isRestartingCoreProvider.notifier).value = false;
      }
    });
  }

  /// Restarts the core for a CoreManager switch/rollback, throwing immediately
  /// if IPC fails to connect or configuration fails to load so CoreManager can
  /// automatically roll back to the previous working core.
  Future<void> restartCoreForSwitch() {
    return _coreLifecycleLock.synchronized(() async {
      _ref.read(isRestartingCoreProvider.notifier).value = true;
      try {
        await _restartCore(throwIfDisconnected: true);
      } finally {
        _ref.read(isRestartingCoreProvider.notifier).value = false;
      }
    });
  }

  Future<void> _restartCore({
    bool setupConfig = true,
    bool refreshData = true,
    bool throwIfDisconnected = false,
  }) async {
    commonPrint.log('Restarting core');
    _invalidateCoreReads();
    _cancelDelayTests();

    final wasRunning = _ref.read(runTimeProvider.notifier).isStart;
    if (wasRunning) {
      await globalState.handleStop();
      _ref.read(runTimeProvider.notifier).value = null;
    }
    if (system.isAndroid) {
      await clashCore.closeConnections();
      await clashCore.flushFakeIP();
      await clashCore.flushDnsCache();
      await clashCore.requestGc(forceFreeOSMemory: true);
      if (wasRunning) {
        await Future.delayed(const Duration(milliseconds: 500));
      }
    }
    if (system.isDesktop) {
      lastProfileModified = null;
      if (throwIfDisconnected) {
        await clashService!.reStartAndVerify();
      } else {
        await clashService!.reStart();
      }
    }
    await _initCore();

    final configured = setupConfig ? await _setupCoreConfig() : false;
    if (refreshData && configured) {
      await updateGroups();
      await updateProviders();
      scheduleIdleGc();
    }

    if (wasRunning) {
      await globalState.handleStart([updateRunTime, updateTraffic]);
      _scheduleCheckIpRefresh();
      _backgroundLoad();
    }
  }

  Future<void> updateStatus(bool isStart) {
    _autoStartPending = false;
    return _coreLifecycleLock.synchronized(() => _updateStatus(isStart));
  }

  late final appleTunnel = AppleTunnel((status) {
    if (!context.mounted) return;
    final handler = clashCore.clashInterface as AppleClashHandler;
    handler.tunnelActive = status != AppleTunnelState.disconnected &&
        status != AppleTunnelState.unavailable;
    if (status == AppleTunnelState.connected) {
      globalState.startTime ??= DateTime.now();
      unawaited(updateRunTime());
    } else {
      globalState.startTime = null;
      _ref.read(runTimeProvider.notifier).value = null;
    }
  });

  Future<void> _changeAppleVpn(bool start) async {
    try {
      if (!start) {
        await appleTunnel.change(null);
        _ref.read(homeExitCardProvider.notifier).onProxyStopped();
        return;
      }
      final state = await appleTunnel.refresh();
      if (state != AppleTunnelState.disconnected) {
        globalState.showNotifier('VPN 未就绪，请检查系统连接状态、签名与权限。');
        _ref
            .read(homeExitCardProvider.notifier)
            .onRuntimeFailure('VPN 未就绪，已重新核验当前实际出口');
        return;
      }
      final approved = await globalState.showMessage(
        title: '启动 VPN',
        message: const TextSpan(text: '通过所选节点全局代理。订阅分流规则、自定义 DNS 和脚本不生效。尚未完成真机验证，是否继续？'),
      );
      if (approved != true || !context.mounted) return;
      if (!await _setupCoreConfig(enableTun: false)) {
        globalState.showNotifier('请先添加节点或导入配置。');
        _ref
            .read(homeExitCardProvider.notifier)
            .onRuntimeFailure('配置未就绪，保持本地实际出口');
        return;
      }
      final handler = clashCore.clashInterface as AppleClashHandler;
      await appleTunnel.change(handler.connectionConfig());
      globalState.showNotifier('已请求启动，请以系统 VPN 状态为准。');
      _ref
          .read(homeExitCardProvider.notifier)
          .scheduleActualExitCheck(delay: const Duration(seconds: 2));
      _scheduleUpdateCheck();
    } on FormatException catch (e) {
      globalState.showNotifier(
        e.message.isNotEmpty
            ? e.message
            : '当前内核不支持此配置，请检查节点参数或切回 Mihomo。',
      );
      _ref
          .read(homeExitCardProvider.notifier)
          .onRuntimeFailure('当前内核配置不兼容，已重新核验本地出口');
    } catch (_) {
      globalState.showNotifier('VPN 操作未确认，请检查节点、签名和系统授权。');
      _ref
          .read(homeExitCardProvider.notifier)
          .onRuntimeFailure('VPN 启动未确认，已重新核验本地出口');
    }
  }

  Future<void> _updateStatus(bool isStart) async {
    if (system.isIOS) return _changeAppleVpn(isStart);
    if (isStart) {
      await _fastStart();
      if (globalState.isStart) {
        final mode = _ref.read(patchClashConfigProvider).mode;
        commonPrint.log('Proxy started in ${mode.name} mode');
      }
      if (globalState.isStart && !_ref.read(runTimeProvider.notifier).isStart) {
        _ref.read(runTimeProvider.notifier).value = 0;
      }
      if (globalState.isStart) {
        _scheduleUpdateCheck();
      } else {
        _ref
            .read(homeExitCardProvider.notifier)
            .onRuntimeFailure('代理启动未成功，已重新核验当前实际出口');
      }
    } else {
      final coreMgr = CoreManager.maybeInstance;
      if (system.isDesktop &&
          coreMgr != null &&
          coreMgr.externalRunner.isRunning) {
        await coreMgr.externalRunner.stop();
        coreMgr.concordController = null;
        coreMgr.smartController = null;
      }
      await globalState.handleStop();
      commonPrint.log('Proxy stopped');
      clashCore.resetTraffic();
      _ref.read(trafficsProvider.notifier).clear();
      _ref.read(totalTrafficProvider.notifier).value = Traffic();
      _ref.read(runTimeProvider.notifier).value = null;
      _ref.read(homeExitCardProvider.notifier).onProxyStopped();
      addCheckIpNumDebounce();
    }
  }

  Future<void> _fastStart() async {
    // Stop any running external CLI core (sing-box / Xray-core) before starting
    // Mihomo so ports/TUN never contend between engines.
    final coreMgr = CoreManager.maybeInstance;
    final useExternalDesktopCore =
        system.isDesktop &&
        coreMgr != null &&
        (coreMgr.state.activeCore == CoreKind.concord ||
            !coreMgr.state.activeCore.isMihomoFamily ||
            coreMgr.usesStandaloneSmart);
    if (useExternalDesktopCore) {
      final currentProfile = _ref.read(currentProfileProvider);
      if (currentProfile == null) {
        globalState.showNotifier(
          '请先导入订阅或添加节点后再启动 ${coreMgr.state.activeCore.displayName} 代理。',
        );
        return;
      }
      final patchConfig = _ref.read(patchClashConfigProvider);
      await clashCore.stopListener();
      final port = await _ref
          .read(coreManagerProvider.notifier)
          .startDesktopActiveExternalCore(mixedPort: patchConfig.mixedPort);
      if (port == null) return;
      globalState.startTime ??= DateTime.now();
      _ref.read(runTimeProvider.notifier).value = 0;
      await globalState.startUpdateTasks([updateRunTime]);
      try {
        await updateProviders();
        await updateGroups();
        schedulePostProviderRefresh();
      } catch (_) {}
      _scheduleCheckIpRefresh();
      return;
    }
    if (coreMgr != null && coreMgr.externalRunner.isRunning) {
      await coreMgr.externalRunner.stop();
      coreMgr.concordController = null;
      coreMgr.smartController = null;
    }
    final currentProfile = _ref.read(currentProfileProvider);
    if (currentProfile == null) {
      commonPrint.warn('Start skipped, no profile selected');
      return;
    }

    final patchConfig = _ref.read(patchClashConfigProvider);
    final isDesktop = system.isDesktop;

    if (isDesktop && patchConfig.tun.enable) {
      await _quickSetupConfig(enableTun: false);

      if (system.isMacOS || system.isLinux) {
        try {
          final res = await _requestAdmin(true);
          if (res.needRestart) {
            await restartCore();
            return;
          }
          await globalState.handleStart([updateRunTime, updateTraffic]);
          if (res.data == true) {
            _runAfterFastStart(_updateClashConfig);
          } else {
            _backgroundLoad();
          }
        } catch (e) {
          commonPrint.warn('TUN authorization failed: $e');
          await globalState.handleStart([updateRunTime, updateTraffic]);
          _backgroundLoad();
        }
        _scheduleCheckIpRefresh();
        return;
      }

      await globalState.handleStart([updateRunTime, updateTraffic]);

      _runAfterFastStart(() async {
        final res = await _requestAdmin(true);
        if (res.needRestart) {
          await restartCore();
          return;
        }
        if (res.data == true) {
          await _updateClashConfig();
        }
      });

      _scheduleCheckIpRefresh();
      return;
    }

    final needReapply = await _needsSetupConfig();
    if (needReapply) {
      final setupResult = await _quickSetupConfig();
      if (setupResult != true) return;
    }

    if (system.isAndroid) {
      final ready = await _ref
          .read(coreManagerProvider.notifier)
          .ensureAndroidBackendReady();
      if (!ready) return;
    }

    await globalState.handleStart([updateRunTime, updateTraffic]);

    try {
      await updateProviders();
      await updateGroups();
      schedulePostProviderRefresh();
    } catch (_) {}

    _scheduleCheckIpRefresh();

    _backgroundLoad();
  }

  void _runAfterFastStart(Future<void> Function() action) {
    Zone.root.run(() {
      unawaited(
        _coreLifecycleLock.synchronized(() async {
          if (!globalState.isStart) return;
          try {
            await action();
          } catch (e) {
            commonPrint.warn('TUN update failed: $e');
          }
          _backgroundLoad();
        }),
      );
    });
  }

  void _scheduleCheckIpRefresh() {
    Future.delayed(const Duration(seconds: 1), () {
      addCheckIpNumDebounce();
    });
  }

  void _backgroundLoad() {
    final version = ++_backgroundLoadVersion;
    final generation = _coreGeneration;

    Future.microtask(() async {
      try {
        await updateProviders();
        if (version != _backgroundLoadVersion) return;
        if (generation != _coreGeneration) return;

        // Always route post-start group refresh through the five-core aware
        // updateGroups() pipeline so non-Mihomo cores (Concord / Mihomo Smart /
        // sing-box / Xray) are NEVER overwritten by ordinary Mihomo's empty
        // TUN relay shell.
        await updateGroups();
        if (version != _backgroundLoadVersion) return;
        if (generation != _coreGeneration) return;

        scheduleIdleGc();
      } catch (e) {
        commonPrint.warn('Background load failed: $e');
      }
    });
  }

  Future<bool> _checkIfNeedReapply() async {
    final currentLastModified = await _ref
        .read(currentProfileProvider)
        ?.profileLastModified;
    if (currentLastModified != null &&
        lastProfileModified != null &&
        currentLastModified <= lastProfileModified!) {
      return false;
    }
    return true;
  }

  Future<bool> _needsSetupConfig() async {
    if (_setupGeneration != _coreGeneration) {
      return true;
    }
    return _checkIfNeedReapply();
  }

  Future<bool> _setupCoreConfig({bool? enableTun}) async {
    final currentProfile = _ref.read(currentProfileProvider);
    if (currentProfile == null) {
      return false;
    }
    await _initCore();
    final isFileExists = await currentProfile.check();
    if (!isFileExists) {
      await currentProfile.checkAndUpdate();
    }
    final patchConfig = _ref.read(patchClashConfigProvider);
    final targetTun = enableTun ?? patchConfig.tun.enable;

    final realTunEnable = system.isIOS ? false : await _prepareTun(targetTun);
    if (realTunEnable == null) return false;

    final realPatchConfig = patchConfig.copyWith.tun(enable: realTunEnable);
    final params = await globalState.buildSetupParams(
      patchConfig: realPatchConfig,
    );
    await globalState.stageColdStartScript(params.scriptedConfig);
    _cancelDelayTests();
    var result = await clashCore.setupConfig(params);
    var message = result.message;
    if (message.isNotEmpty && params.scriptedConfig.isNotEmpty) {
      commonPrint.warn('Script config rejected: $message', module: 'Script');
      globalState.showNotifier(
        '${appLocalizations.profileParseErrorDesc}: $message',
      );
      final managed = currentProfile.runsManagedScript;
      final fallbackScripted =
          managed &&
              ManagedScript.syncedVersion(globalState.config.managedProps) !=
                  null
          ? await globalState.writeBundledManagedConfig(currentProfile)
          : '';
      if (!managed || fallbackScripted.isNotEmpty) {
        await globalState.stageColdStartScript(fallbackScripted);
        result = await clashCore.setupConfig(
          params.copyWith(scriptedConfig: fallbackScripted),
        );
        message = result.message;
      }
    }
    if (message.isNotEmpty) {
      final activeCore = _ref.read(coreManagerProvider).activeCore;
      final profilePath = await appPath.getProfilePath(currentProfile.id);
      final file = File(profilePath);
      if (SmartProfileValidator.isSmartGroupRejection(message) &&
          await file.exists()) {
        final rawYaml = await file.readAsString();
        final smartCheck = await SmartProfileValidator.validateSmartYaml(
          rawYaml,
        );
        if (smartCheck.valid) {
          // On Android, libmeta.so still owns the VpnService TUN relay shell
          // while PackagedBackend (Concord / Mihomo Smart) runs the user's
          // unmodified Smart YAML. Stage a clean neutral shell config ONLY
          // for libmeta.so (never modifying the user's profile file).
          if (system.isAndroid && activeCore != CoreKind.mihomo) {
            final shellFile = File(
              join(await appPath.relayPath, 'vynbox-android-smart-shell.yaml'),
            );
            await shellFile.parent.create(recursive: true);
            await shellFile.writeAsString(
              SmartProfileValidator.androidTunShellYaml,
              flush: true,
            );
            await clashCore.setupConfig(
              params.copyWith(
                profilePath: shellFile.path,
                scriptedConfig: '',
              ),
            );
          }
          final parsedGroups = SmartProfileValidator.extractGroupsFromYaml(
            rawYaml,
            selectedMap: currentProfile.selectedMap,
          );
          if (parsedGroups.isNotEmpty) {
            _ref.read(groupsProvider.notifier).value = parsedGroups;
          }
          _loadedProfileId = currentProfile.id;
          lastProfileModified = await _ref.read(
            currentProfileProvider.select(
              (state) => state?.profileLastModified,
            ),
          );
          _setupGeneration = _coreGeneration;
          if (activeCore == CoreKind.mihomo) {
            globalState.showNotifier(smartCheck.notice);
          }
          return true;
        }
        throw smartCheck.error ?? message;
      }
      if (activeCore != CoreKind.mihomo && await file.exists()) {
        final rawYaml = await file.readAsString();
        final coreReport = activeCore == CoreKind.concord
            ? ConcordAdapter().checkConfigCompatibility(rawYaml)
            : CoreRegistry.adapterFor(activeCore).checkConfigCompatibility(
                rawYaml,
                configMode: _ref.read(coreManagerProvider).configMode,
              );
        if (coreReport.compatible) {
          // On Android, libmeta.so still owns the VpnService TUN relay shell
          // while PackagedBackend (Concord / Mihomo Smart / sing-box / Xray)
          // runs the user's unmodified profile. Stage a neutral shell config
          // ONLY for libmeta.so so VPN starts cleanly without touching the
          // user's YAML file on disk.
          if (system.isAndroid) {
            final shellFile = File(
              join(await appPath.relayPath, 'vynbox-android-smart-shell.yaml'),
            );
            await shellFile.parent.create(recursive: true);
            await shellFile.writeAsString(
              SmartProfileValidator.androidTunShellYaml,
              flush: true,
            );
            await clashCore.setupConfig(
              params.copyWith(
                profilePath: shellFile.path,
                scriptedConfig: '',
              ),
            );
          }
          final parsedGroups = SmartProfileValidator.extractGroupsFromYaml(
            rawYaml,
            selectedMap: currentProfile.selectedMap,
          );
          if (parsedGroups.isNotEmpty) {
            _ref.read(groupsProvider.notifier).value = parsedGroups;
          }
          _loadedProfileId = currentProfile.id;
          lastProfileModified = await _ref.read(
            currentProfileProvider.select(
              (state) => state?.profileLastModified,
            ),
          );
          _setupGeneration = _coreGeneration;
          return true;
        }
      }
      throw message;
    }
    _appliedMode = realPatchConfig.mode;
    _applyGlobalSelection(result.global);
    _loadedProfileId = currentProfile.id;
    if (system.isDesktop) {
      final prefs = await preferences.sharedPreferencesCompleter.future;
      await prefs?.setBool('is_tun_running', realTunEnable);
    }
    lastProfileModified = await _ref.read(
      currentProfileProvider.select((state) => state?.profileLastModified),
    );
    _setupGeneration = _coreGeneration;
    await globalState.commitColdStartScript(currentProfile.id);
    _pruneOverlay();
    return true;
  }

  void _pruneOverlay() {
    final ids = [
      for (final node in _ref.read(nodesProvider))
        if (node.isOverlay) node.id,
    ];
    final key = ids.join(',');
    if (key == _prunedOverlay) return;
    unawaited(
      clashCore
          .pruneOverlay(ids)
          .then<void>((_) => _prunedOverlay = key, onError: (_) {}),
    );
  }

  void _applyGlobalSelection(String global) {
    final profile = _ref.read(currentProfileProvider);
    if (global.isEmpty ||
        profile == null ||
        profile.selectedMap['GLOBAL'] != null) {
      return;
    }
    setProfile(
      profile.copyWith(selectedMap: {...profile.selectedMap, 'GLOBAL': global}),
    );
  }

  Future<bool?> _quickSetupConfig({bool? enableTun}) async {
    return await safeRun(() async {
      return await _setupCoreConfig(enableTun: enableTun);
    }, needLoading: false);
  }

  Future<void> updateClashConfig() {
    return _coreLifecycleLock.synchronized(() async {
      await safeRun(() async {
        await _updateClashConfig();
      }, needLoading: true);
    });
  }

  Future<bool?> _prepareTun(bool targetTun) async {
    final res = await _requestAdmin(targetTun);
    if (res.needRestart) {
      await _restartCore(setupConfig: false, refreshData: false);
    } else if (res.isError) {
      return null;
    }
    return res.data ?? _ref.read(realTunEnableProvider);
  }

  Future<void> _updateClashConfig() async {
    await _initCore();
    final updateParams = _ref.read(updateParamsProvider);
    final tunResult = await _requestAdmin(updateParams.tun.enable);
    if (tunResult.isError) return;

    final bool realTunEnable =
        tunResult.data ?? _ref.read(realTunEnableProvider);
    if (tunResult.needRestart) {
      await _restartCore();
      return;
    }

    final message = await clashCore.updateConfig(
      updateParams.copyWith.tun(enable: realTunEnable),
    );
    if (message.isNotEmpty) {
      if (SmartProfileValidator.isSmartGroupRejection(message)) {
        final profile = _ref.read(currentProfileProvider);
        if (profile != null) {
          final file = File(await appPath.getProfilePath(profile.id));
          if (await file.exists()) {
            final smartCheck = await SmartProfileValidator.validateSmartYaml(
              await file.readAsString(),
            );
            if (smartCheck.valid) {
              _loadedProfileId = profile.id;
              return;
            }
          }
        }
      }
      throw message;
    }
    final previousMode = _appliedMode;
    _appliedMode = updateParams.mode;
    if (previousMode != null &&
        previousMode != updateParams.mode &&
        globalState.isStart &&
        _closeConnectionsOnSwitch) {
      await clashCore.closeConnections();
    }

    if (system.isDesktop) {
      final prefs = await preferences.sharedPreferencesCompleter.future;
      await prefs?.setBool('is_tun_running', realTunEnable);
    }
    scheduleIdleGc();
  }

  Future<Result<bool>> _requestAdmin(bool enableTun) async {
    if (enableTun && system.isMacOS) {
      _ref.read(realTunEnableProvider.notifier).value = false;
      globalState.showNotifier('macOS 网络扩展尚未签名验证，TUN 不可用。');
      return Result.success(false);
    }
    final realTunEnable = _ref.read(realTunEnableProvider);
    final hasAdmin = await system.checkIsAdmin();
    if (enableTun && (!realTunEnable || !hasAdmin)) {
      final code = await system.authorizeCore();
      switch (code) {
        case AuthorizeCode.success:
          _ref.read(realTunEnableProvider.notifier).value = enableTun;
          return Result.success(enableTun, needRestart: true);
        case AuthorizeCode.none:
          break;
        case AuthorizeCode.error:
          commonPrint.warn('TUN disabled, authorization failed');
          globalState.showNotifier(
            appLocalizations.tunEnableRequireAdmin,
            actionLabel: appPath.isPortable ? appLocalizations.restart : null,
            onAction: appPath.isPortable ? system.restartAsAdmin : null,
          );
          enableTun = false;
          break;
      }
    }
    _ref.read(realTunEnableProvider.notifier).value = enableTun;
    return Result.success(enableTun);
  }

  Future<void> setupClashConfig() {
    return _coreLifecycleLock.synchronized(() async {
      await safeRun(() async {
        final configured = await _setupCoreConfig();
        if (configured) {
          scheduleIdleGc();
        }
      }, needLoading: false);
    });
  }

  Future<void> applyPrivateProfile() {
    return _coreLifecycleLock.synchronized(() async {
      await _applyProfile(requireReload: true);
    });
  }

  Future<void> _applyProfile({bool requireReload = false}) async {
    _invalidateCoreReads();
    final configured = await _setupCoreConfig();
    if (!configured && requireReload) {
      throw const FormatException('未完成内核重载，请检查当前订阅与网络接管状态。');
    }
    if (!configured) return;
    _ref.read(delayDataSourceProvider.notifier).clear();
    _setProviders(await _loadProviders());
    await updateGroups();
    scheduleIdleGc();
  }

  Future<void> applyProfile({bool silence = false}) {
    return _coreLifecycleLock.synchronized(() async {
      if (silence) {
        try {
          await _applyProfile();
        } catch (err) {
          commonPrint.error('Apply profile failed: ${err.formatErrorLog}');
          globalState.showNotifier(err.toString());
          rethrow;
        }
      } else {
        await safeRun(() async {
          await _applyProfile();
        }, needLoading: true);
      }
    });
  }

  Future<void> handleChangeProfile({
    bool hardRestart = false,
    String? previousProfileId,
  }) {
    return _coreLifecycleLock.synchronized(() async {
      final rolledBackFrom = _rolledBackFrom;
      _rolledBackFrom = null;
      if (hardRestart) {
        _ref.read(isRestartingCoreProvider.notifier).value = true;
        try {
          await _restartCore();
          _ref.read(delayDataSourceProvider.notifier).clear();
        } catch (err) {
          _reportCoreRestartFailure(err);
          rethrow;
        } finally {
          _ref.read(isRestartingCoreProvider.notifier).value = false;
        }
      } else {
        try {
          await _applyProfile();
        } catch (err) {
          commonPrint.error('Switch profile failed: ${err.formatErrorLog}');
          globalState.showNotifier(err.toString());
          if (previousProfileId != null &&
              previousProfileId != rolledBackFrom &&
              _ref.read(profilesProvider).getProfile(previousProfileId) !=
                  null) {
            _rolledBackFrom = _ref.read(currentProfileIdProvider);
            Zone.root.run(() {
              _ref.read(currentProfileIdProvider.notifier).value =
                  previousProfileId;
            });
          }
        }
        await clashCore.closeConnections();
        await clashCore.flushFakeIP();
        await clashCore.flushDnsCache();
        if (system.isDesktop &&
            CoreManager.maybeInstance?.externalRunner.isRunning == true) {
          await _ref
              .read(coreManagerProvider.notifier)
              .reloadActiveExternalCoreForProfileChange();
        }
      }
      _ref.read(logsProvider.notifier).clearCoreLogs();
      _ref.read(requestsProvider.notifier).value = FixedList(maxLength);
      globalState.computeHeightMapCache = {};
      addCheckIpNumDebounce();
    });
  }

  void _reportCoreRestartFailure(Object error) {
    final message = error.formatError;
    commonPrint.error('Restart core failed: ${error.formatErrorLog}');
    globalState.showNotifier('${appLocalizations.restartCoreTitle}: $message');
  }

  Future<void> savePreferences() async {
    debouncer.cancel(FunctionTag.savePreferences);
    await preferences.saveConfig(globalState.config);
    await globalState.syncColdStart();
  }

  Future<void> _initCore() {
    return _initCoreFuture ??= () async {
      try {
        if (!await _waitForCoreConnection()) {
          commonPrint.debug('Core not connected, init skipped');
          return;
        }
        final isInit = await clashCore.isInit;
        if (!isInit) {
          await clashCore.init();
          await clashCore.setState(globalState.getCoreState());
          clashCore.setForeground(shouldCorePushForeground);
        }
      } finally {
        _initCoreFuture = null;
      }
    }();
  }

  Future<bool> _waitForCoreConnection() async {
    final completer = clashService?.socketCompleter;
    if (completer == null || completer.isCompleted) return true;
    try {
      await completer.future.timeout(const Duration(seconds: 15));
      return true;
    } on TimeoutException {
      return false;
    }
  }

  Future<T?> safeRun<T>(
    FutureOr<T> Function() futureFunction, {
    String? title,
    bool needLoading = false,
    bool silence = true,
  }) async {
    try {
      if (needLoading) {
        _ref.read(loadingProvider.notifier).value = true;
      }
      final res = await futureFunction();
      return res;
    } on Object catch (e) {
      commonPrint.error(e.formatErrorLog);
      final errorMessage = e.formatError;
      if (needLoading) {
        _ref.read(loadingProvider.notifier).value = false;
      }
      if (silence) {
        globalState.showNotifier(errorMessage);
      } else {
        try {
          await globalState.showMessage(
            title: title ?? appLocalizations.tip,
            message: TextSpan(text: errorMessage),
            cancelable: false,
          );
        } catch (_) {
          globalState.showNotifier(errorMessage);
        }
      }
      return null;
    } finally {
      if (needLoading) {
        _ref.read(loadingProvider.notifier).value = false;
      }
    }
  }
}
