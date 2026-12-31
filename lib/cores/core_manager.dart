import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'bundled_cores.dart';
import 'concord_adapter.dart';
import 'concord_controller.dart';
import 'config_adapter.dart';
import 'core_registry.dart';
import 'core_types.dart';
import 'external_core_runner.dart';
import 'packaged_core.dart';

typedef CoreApplyCallback =
    Future<void> Function(CoreKind targetCore, String executablePath);

/// Manages VynBox multi-core binaries, SHA-256 verification, version locking,
/// history snapshots, safe switching, and automatic rollback on failure.
class CoreManager {
  static CoreManager? _instance;
  static Future<CoreManager>? _initFuture;

  static bool _isStandaloneSmart(CoreBinaryRecord? rec) =>
      rec != null && BundledCores.standaloneSmartDigests.contains(rec.sha256);
  static const int maxHistoryPerCore = 5;
  static const String stateFileName = 'core_state.json';
  static const int _v130ConcordDefaultVersion = 211;

  int _defaultMigrationVersion = _v130ConcordDefaultVersion;

  final String storageRootDir;
  final String bundledMihomoPath;
  final String bundledMihomoVersion;
  final bool isAndroid;
  final bool? isWindowsOverride;
  final bool? isLinuxOverride;
  final bool? isMacOSOverride;

  /// Directory holding the optional CLI cores shipped with the installer.
  final String bundledCoresDir;

  /// SHA-256 allowlist for [bundledCoresDir]; files not matching are ignored.
  final List<BundledCorePin> bundledCorePins;

  CoreManagerState _state;
  bool _initialized = false;
  final ExternalCoreRunner externalRunner = ExternalCoreRunner();
  ConcordControllerClient? concordController;
  ConcordControllerClient? smartController;

  CoreManager({
    required this.storageRootDir,
    required this.bundledMihomoPath,
    this.bundledMihomoVersion = 'v1.19.35',
    required this.isAndroid,
    this.isWindowsOverride,
    this.isLinuxOverride,
    this.isMacOSOverride,
    String? bundledCoresDir,
    List<BundledCorePin>? bundledCorePins,
  }) : bundledCoresDir = bundledCoresDir ??
           BundledCores.defaultDir(
             bundledMihomoPath,
             isMacOS: isMacOSOverride ?? Platform.isMacOS,
           ),
       bundledCorePins = isAndroid
           ? const []
           : bundledCorePins ??
               BundledCores.pinsFor(
                 isWindows: isWindowsOverride ?? Platform.isWindows,
                 isMacOS: isMacOSOverride ?? Platform.isMacOS,
               ),
       _state = CoreManagerState(
         isDesktopDynamicSwitchSupported: !isAndroid,
         platformRestrictionNote: isAndroid
             ? 'Android 正在检查 APK 内核，仅支持随安装包更新。'
             : '',
       );

  static CoreManager? get maybeInstance => _instance;

  static void attachGlobalInstance(CoreManager manager) {
    _instance = manager;
  }

  /// Resets the global singleton (for isolated unit tests).
  static void resetGlobalInstanceForTest() {
    _instance = null;
    _initFuture = null;
  }

  /// Concurrency-safe global cold-start initializer used by both ClashService
  /// and CoreManagerNotifier so desktop startup always honors persisted core state.
  static Future<CoreManager> ensureGlobalInitialized({
    required String storageRootDir,
    required String bundledMihomoPath,
    required bool isAndroid,
    String bundledMihomoVersion = 'v1.19.35',
    bool? isWindowsOverride,
    bool? isLinuxOverride,
    bool? isMacOSOverride,
  }) {
    final existing = _instance;
    if (existing != null &&
        existing.isInitialized &&
        p.equals(p.normalize(existing.storageRootDir), p.normalize(storageRootDir))) {
      return Future.value(existing);
    }
    return _initFuture ??= () async {
      try {
        final mgr = CoreManager(
          storageRootDir: storageRootDir,
          bundledMihomoPath: bundledMihomoPath,
          bundledMihomoVersion: bundledMihomoVersion,
          isAndroid: isAndroid,
          isWindowsOverride: isWindowsOverride,
          isLinuxOverride: isLinuxOverride,
          isMacOSOverride: isMacOSOverride,
        );
        await mgr.initialize();
        _instance = mgr;
        return mgr;
      } finally {
        _initFuture = null;
      }
    }();
  }

  CoreManagerState get state => _state;

  // The official Smart CLI does not speak Bettbox IPC. Custom IPC builds
  // retain the pre-existing path; identify this verified upstream build by hash.
  bool isStandaloneSmartKind(CoreKind kind) =>
      kind == CoreKind.mihomoSmart &&
      _isStandaloneSmart(_state.installed[CoreKind.mihomoSmart]);

  bool get usesStandaloneSmart => _state.activeCore == CoreKind.mihomoSmart &&
      _isStandaloneSmart(_state.activeRecord);

  bool get isInitialized => _initialized;

  String get _stateFilePath => p.join(storageRootDir, stateFileName);
  String get _binDirPath => p.join(storageRootDir, 'bin');
  String get _historyDirPath => p.join(storageRootDir, 'history');
  String get _runtimeDirPath => p.join(storageRootDir, 'runtime');

  /// Computes lowercase 64-hex SHA-256 digest of [filePath].
  static Future<String> computeFileSha256(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw FileSystemException('Core binary does not exist', filePath);
    }
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase();
  }

  Future<void> initialize() async {
    await Directory(storageRootDir).create(recursive: true);
    if (!isAndroid) {
      await Directory(_binDirPath).create(recursive: true);
      await Directory(_historyDirPath).create(recursive: true);
    }

    var activeCore = CoreKind.mihomo;
    var channel = CoreChannel.stable;
    var configMode = CoreConfigMode.unified;
    var versionLocked = false;
    var savedMigrationVersion = 0;
    final installed = <CoreKind, CoreBinaryRecord>{};
    final nativeConfigPaths = <CoreKind, String>{};
    final history = <CoreBinaryRecord>[];

    final stateFile = File(_stateFilePath);
    final stateExisted = await stateFile.exists();
    if (stateExisted) {
      try {
        final raw = json.decode(await stateFile.readAsString());
        if (raw is Map<String, dynamic>) {
          activeCore =
              CoreKind.fromId(raw['activeCore'] as String?) ?? CoreKind.mihomo;
          channel = CoreChannel.fromId(raw['channel'] as String?);
          configMode = CoreConfigMode.fromId(raw['configMode'] as String?);
          versionLocked = raw['versionLocked'] == true;
          savedMigrationVersion =
              (raw['defaultMigrationVersion'] as num?)?.toInt() ?? 0;
          final rawNative = raw['nativeConfigPaths'];
          if (rawNative is Map) {
            for (final entry in rawNative.entries) {
              final k = CoreKind.fromId(entry.key.toString());
              final v = entry.value?.toString() ?? '';
              if (k != null && v.isNotEmpty) {
                nativeConfigPaths[k] = v;
              }
            }
          }
          final rawInstalled = raw['installed'];
          if (rawInstalled is Map) {
            for (final entry in rawInstalled.entries) {
              if (entry.value is Map) {
                final rec = CoreBinaryRecord.fromJson(
                  Map<String, dynamic>.from(entry.value as Map),
                );
                if (await File(rec.filePath).exists()) {
                  installed[rec.kind] = rec;
                }
              }
            }
          }
          final rawHistory = raw['history'];
          if (rawHistory is List) {
            for (final item in rawHistory) {
              if (item is Map) {
                final rec = CoreBinaryRecord.fromJson(
                  Map<String, dynamic>.from(item),
                );
                if (await File(rec.filePath).exists()) {
                  history.add(rec);
                }
              }
            }
          }
        }
      } catch (_) {
        // Corrupted state file falls back cleanly to bundled default Mihomo.
      }
    }

    // Always ensure bundled Mihomo record is registered and verified when present.
    if (isAndroid) {
      activeCore = CoreKind.mihomo;
      installed[CoreKind.mihomo] = CoreBinaryRecord(
        id: 'bundled-android-mihomo',
        kind: CoreKind.mihomo,
        version: bundledMihomoVersion,
        channel: CoreChannel.stable,
        filePath: 'libmeta.so (APK JNI/FFI)',
        sha256: 'bundled-apk-verified',
        sizeBytes: 0,
        installedAt: DateTime.now().toUtc(),
        isBundled: true,
        sourceNote: 'Built-in Android native library',
      );
    } else if (await File(bundledMihomoPath).exists()) {
      final bundledSha = await computeFileSha256(bundledMihomoPath);
      final stat = await File(bundledMihomoPath).stat();
      final existingDefault = installed[CoreKind.mihomo];
      if (existingDefault == null || existingDefault.isBundled) {
        installed[CoreKind.mihomo] = CoreBinaryRecord(
          id: 'bundled-mihomo-$bundledMihomoVersion',
          kind: CoreKind.mihomo,
          version: bundledMihomoVersion,
          channel: CoreChannel.stable,
          filePath: bundledMihomoPath,
          sha256: bundledSha,
          sizeBytes: stat.size,
          installedAt: stat.modified.toUtc(),
          isBundled: true,
          sourceNote: 'Bundled default Mihomo core',
        );
      }
    }

    if (!isAndroid) {
      await _registerBundledOptionalCores(installed);
      if (installed.containsKey(CoreKind.concord) &&
          (!stateExisted ||
              (savedMigrationVersion < _v130ConcordDefaultVersion &&
                  activeCore == CoreKind.mihomo))) {
        activeCore = CoreKind.concord;
      }
      _defaultMigrationVersion = _v130ConcordDefaultVersion;
    }

    // Never leave activeCore pointing at a missing/uninstalled core.
    if (!installed.containsKey(activeCore)) {
      activeCore = CoreKind.mihomo;
    }

    // Cold-start consistency: verify persisted activeCore binary exists and is
    // untampered (all 5 cores persist across restart and launch cleanly from
    // the Connect button or Core Manager without silently reverting to Mihomo).
    final preservedStartupError = _initialized ? _state.lastError : null;
    _state = _state.copyWith(
      activeCore: activeCore,
      channel: channel,
      configMode: configMode,
      versionLocked: versionLocked,
      installed: Map.unmodifiable(installed),
      nativeConfigPaths: Map.unmodifiable(nativeConfigPaths),
      history: List.unmodifiable(history),
      lastError: preservedStartupError,
      clearLastError: preservedStartupError == null,
    );
    _initialized = true;
    await verifyActiveBinaryOrFallback();
    await _persist();
  }

  /// Registers the optional cores shipped next to the app (Windows installer /
  /// macOS bundle) so they work without a manual import. A user-imported custom
  /// build of the same kind is kept; stale bundled records are replaced.
  Future<void> _registerBundledOptionalCores(
    Map<CoreKind, CoreBinaryRecord> installed,
  ) async {
    for (final pin in bundledCorePins) {
      final existing = installed[pin.kind];
      final ownedByUser = existing != null &&
          !existing.isBundled &&
          await File(existing.filePath).exists();
      if (ownedByUser) continue;

      final path = p.join(bundledCoresDir, pin.fileName);
      final stat = await BundledCores.statIfFile(path);
      if (stat == null) {
        if (existing != null &&
            existing.isBundled &&
            BundledCores.isInside(bundledCoresDir, existing.filePath)) {
          installed.remove(pin.kind);
        }
        continue;
      }
      final modified = stat.modified.toUtc();
      final unchanged = existing != null &&
          existing.isBundled &&
          p.equals(p.normalize(existing.filePath), p.normalize(path)) &&
          existing.sizeBytes == stat.size &&
          existing.installedAt.millisecondsSinceEpoch ==
              modified.millisecondsSinceEpoch &&
          pin.sha256.contains(existing.sha256);
      if (unchanged) continue;

      final digest = await computeFileSha256(path);
      if (!pin.sha256.contains(digest)) {
        installed.remove(pin.kind);
        continue;
      }
      installed[pin.kind] = CoreBinaryRecord(
        id: 'bundled-${pin.kind.id}-${pin.version}',
        kind: pin.kind,
        version: pin.version,
        channel: pin.kind == CoreKind.mihomoSmart
            ? CoreChannel.beta
            : CoreChannel.stable,
        filePath: path,
        sha256: digest,
        sizeBytes: stat.size,
        installedAt: modified,
        isBundled: true,
        sourceNote: 'Bundled verified upstream core',
      );
    }
  }

  /// Verifies the currently active desktop binary on disk (existence + SHA-256).
  /// If a non-bundled binary is missing or tampered, safely falls back to the
  /// bundled default Mihomo binary and records an explicit error so UI & process
  /// state never diverge.
  Future<bool> verifyActiveBinaryOrFallback() async {
    if (isAndroid) return true;
    final rec = _state.activeRecord;
    if (rec == null || rec.isBundled) return true;

    String? failureReason;
    final file = File(rec.filePath);
    if (!await file.exists()) {
      failureReason = '已选内核 ${rec.kind.displayName} 文件缺失，启动时已自动回退至内置默认 Mihomo。';
    } else {
      final liveSha = await computeFileSha256(rec.filePath);
      if (liveSha != rec.sha256) {
        failureReason =
            '已选内核 ${rec.kind.displayName} SHA-256 完整性校验失败，启动时已自动回退至内置默认 Mihomo。';
      }
    }
    if (failureReason == null) return true;

    final updatedInstalled = Map<CoreKind, CoreBinaryRecord>.from(
      _state.installed,
    );
    if (await File(bundledMihomoPath).exists()) {
      final bundledSha = await computeFileSha256(bundledMihomoPath);
      final stat = await File(bundledMihomoPath).stat();
      updatedInstalled[CoreKind.mihomo] = CoreBinaryRecord(
        id: 'bundled-mihomo-$bundledMihomoVersion',
        kind: CoreKind.mihomo,
        version: bundledMihomoVersion,
        channel: CoreChannel.stable,
        filePath: bundledMihomoPath,
        sha256: bundledSha,
        sizeBytes: stat.size,
        installedAt: stat.modified.toUtc(),
        isBundled: true,
        sourceNote: 'Bundled default Mihomo core',
      );
    }
    _state = _state.copyWith(
      activeCore: CoreKind.mihomo,
      installed: Map.unmodifiable(updatedInstalled),
      lastError: failureReason,
    );
    await _persist();
    return false;
  }

  /// Resolves the actual IPC-compatible executable path ClashService should
  /// spawn on desktop. Non-IPC external CLI cores (`sing-box` / `Xray-core`)
  /// are managed via [externalRunner] and must never be spawned with ClashService's
  /// IPC port argument.
  String resolveActiveExecutablePath({required String fallbackBundledPath}) {
    if (isAndroid) return fallbackBundledPath;
    if (!_state.activeCore.isMihomoFamily || usesStandaloneSmart) return fallbackBundledPath;
    final rec = _state.activeRecord;
    if (rec != null &&
        rec.filePath.isNotEmpty &&
        File(rec.filePath).existsSync()) {
      return rec.filePath;
    }
    return fallbackBundledPath;
  }

  /// Whether the currently active core is the exact default bundled executable.
  bool get isUsingBundledDefaultCore {
    if (isAndroid) return true;
    final rec = _state.activeRecord;
    if (rec == null) return true;
    return rec.isBundled &&
        p.equals(p.normalize(rec.filePath), p.normalize(bundledMihomoPath));
  }

  Future<void> setVersionLocked(bool locked) async {
    _state = _state.copyWith(versionLocked: locked, clearLastError: true);
    await _persist();
  }

  Future<void> setChannel(CoreChannel channel) async {
    _state = _state.copyWith(channel: channel, clearLastError: true);
    await _persist();
  }

  Future<void> setConfigMode(CoreConfigMode mode) async {
    _state = _state.copyWith(configMode: mode, clearLastError: true);
    await _persist();
  }

  Future<void> setNativeConfigPath(CoreKind kind, String configPath) async {
    final updated = Map<CoreKind, String>.from(_state.nativeConfigPaths);
    if (configPath.trim().isEmpty) {
      updated.remove(kind);
    } else {
      updated[kind] = configPath.trim();
    }
    _state = _state.copyWith(
      nativeConfigPaths: Map.unmodifiable(updated),
      clearLastError: true,
    );
    await _persist();
  }

  /// Prepares a Concord-safe Clash YAML runtime configuration with an optional
  /// loopback-only authenticated Clash REST controller.
  Future<({ConfigTranslationResult translation, String? runtimeConfigPath, String? workDir, int listenPort, String? controllerAddress, String? controllerSecret})>
  prepareConcordRuntimeConfig({
    required String activeProfileYaml,
    int? overridePort,
    String? overrideMode,
    bool enableTun = false,
    bool enableController = true,
    bool writeToDisk = true,
  }) async {
    final parsed = UnifiedConfigAdapter.parseClashYaml(activeProfileYaml);
    final listenPort = overridePort ?? parsed.config?.mixedPort ?? UnifiedConfigAdapter.defaultMixedPort;
    String? ctlAddr;
    String? ctlSecret;
    if (enableController) {
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final ctlPort = probe.port;
      await probe.close();
      ctlAddr = '127.0.0.1:$ctlPort';
      final rng = Random.secure();
      final bytes = List<int>.generate(24, (_) => rng.nextInt(256));
      ctlSecret = sha256.convert(bytes).toString().substring(0, 32);
    }
    final translation = ConcordAdapter.prepareRuntimeYaml(
      activeProfileYaml,
      overrideMixedPort: listenPort,
      overrideMode: overrideMode,
      controllerAddress: ctlAddr,
      controllerSecret: ctlSecret,
      disableTun: !enableTun,
    );
    if (!translation.success || translation.outputContent == null) {
      return (
        translation: translation,
        runtimeConfigPath: null,
        workDir: null,
        listenPort: listenPort,
        controllerAddress: null,
        controllerSecret: null,
      );
    }
    final workDir = p.join(storageRootDir, 'concord');
    final outPath = p.join(workDir, 'profile.yaml');
    if (writeToDisk) {
      await Directory(workDir).create(recursive: true);
      final tmp = File('$outPath.tmp');
      await tmp.writeAsString(translation.outputContent!, flush: true);
      await tmp.rename(outPath);
    }
    return (
      translation: translation,
      runtimeConfigPath: outPath,
      workDir: workDir,
      listenPort: listenPort,
      controllerAddress: ctlAddr,
      controllerSecret: ctlSecret,
    );
  }

  /// Prepares a Mihomo Smart runtime YAML configuration with an optional
  /// loopback-only authenticated Clash REST controller so Desktop Mihomo Smart
  /// supports live `/proxies` reads, instant `PUT /proxies/:group` switching,
  /// live `/proxies/:name/delay` testing, and `PATCH /configs` mode sync.
  Future<({String runtimeConfigPath, String workDir, int listenPort, String? controllerAddress, String? controllerSecret, String yamlContent})>
  prepareSmartRuntimeConfig({
    required String activeProfileYaml,
    int? overridePort,
    String? overrideMode,
    bool enableController = true,
    bool writeToDisk = true,
  }) async {
    final parsed = UnifiedConfigAdapter.parseClashYaml(activeProfileYaml);
    final listenPort = overridePort ?? parsed.config?.mixedPort ?? UnifiedConfigAdapter.defaultMixedPort;
    String? ctlAddr;
    String? ctlSecret;
    if (enableController) {
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final ctlPort = probe.port;
      await probe.close();
      ctlAddr = '127.0.0.1:$ctlPort';
      final rng = Random.secure();
      final bytes = List<int>.generate(24, (_) => rng.nextInt(256));
      ctlSecret = sha256.convert(bytes).toString().substring(0, 32);
    }
    final workDir = p.join(storageRootDir, 'smart');
    await Directory(workDir).create(recursive: true);
    final hasModel = File(p.join(workDir, 'Model.bin')).existsSync();
    final yamlContent = PackagedCore.prepareSmartYaml(
      activeProfileYaml,
      mixedPort: listenPort,
      overrideMode: overrideMode,
      controllerAddress: ctlAddr,
      controllerSecret: ctlSecret,
      hasLightGbmModel: hasModel,
    );
    final outPath = p.join(workDir, 'profile.yaml');
    if (writeToDisk) {
      final tmp = File('$outPath.tmp');
      await tmp.writeAsString(yamlContent, flush: true);
      await tmp.rename(outPath);
    }
    return (
      runtimeConfigPath: outPath,
      workDir: workDir,
      listenPort: listenPort,
      controllerAddress: ctlAddr,
      controllerSecret: ctlSecret,
      yamlContent: yamlContent,
    );
  }

  /// Prepares and writes an executable runtime JSON config for external CLI
  /// cores (`sing-box` / `Xray-core`) using either unified translation or
  /// native config mode.
  Future<({ConfigTranslationResult translation, String? runtimeConfigPath, int listenPort})>
  prepareExternalRuntimeConfig({
    required CoreKind targetCore,
    String? activeProfileYaml,
    String? nativeJsonContent,
    int? overridePort,
    bool writeToDisk = true,
  }) async {
    if (targetCore != CoreKind.singBox && targetCore != CoreKind.xray) {
      throw UnsupportedError(
        'prepareExternalRuntimeConfig only supports sing-box and Xray-core.',
      );
    }

    late final ConfigTranslationResult translation;
    var listenPort = overridePort ?? UnifiedConfigAdapter.defaultMixedPort;

    if (_state.configMode == CoreConfigMode.native) {
      String? rawNative = nativeJsonContent;
      if (rawNative == null) {
        final configuredPath = _state.nativeConfigPaths[targetCore];
        if (configuredPath != null && await File(configuredPath).exists()) {
          rawNative = await File(configuredPath).readAsString();
        }
      }
      if (rawNative == null || rawNative.trim().isEmpty) {
        return (
          translation: ConfigTranslationResult(
            targetCore: targetCore,
            configMode: CoreConfigMode.native,
            success: false,
            errors: ['原生配置模式下尚未指定 ${targetCore.displayName} 的本地 JSON 配置文件。'],
          ),
          runtimeConfigPath: null,
          listenPort: listenPort,
        );
      }
      translation = UnifiedConfigAdapter.validateNativeJson(
        targetCore: targetCore,
        rawJson: rawNative,
      );
      if (translation.success && translation.outputContent != null) {
        try {
          final decoded = json.decode(translation.outputContent!) as Map<String, dynamic>;
          final inbounds = decoded['inbounds'] as List?;
          if (inbounds != null && inbounds.isNotEmpty && inbounds.first is Map) {
            final first = inbounds.first as Map;
            listenPort =
                (first['listen_port'] as num?)?.toInt() ??
                (first['port'] as num?)?.toInt() ??
                listenPort;
          }
        } catch (_) {}
      }
    } else {
      final yaml = activeProfileYaml ?? '';
      if (targetCore == CoreKind.singBox) {
        translation = UnifiedConfigAdapter.translateToSingBox(
          yaml,
          overrideMixedPort: overridePort,
        );
      } else {
        translation = UnifiedConfigAdapter.translateToXray(
          yaml,
          overrideHttpPort: overridePort,
        );
      }
      if (overridePort == null) {
        final parsed = UnifiedConfigAdapter.parseClashYaml(yaml);
        listenPort = parsed.config?.mixedPort ?? listenPort;
      }
    }

    // Real leak/security gates (no usable nodes, broken chains, skipped REJECT
    // -> DIRECT leaks, resolving IP REJECT rules, server cert pinning) are
    // strictly enforced inside translateToSingBox / translateToXray and already
    // set translation.success = false. When translation.success is true, preserve
    // warnings transparently instead of blocking valid real-world Clash profiles.
    if (!translation.success || translation.outputContent == null) {
      return (
        translation: translation,
        runtimeConfigPath: null,
        listenPort: listenPort,
      );
    }

    await Directory(_runtimeDirPath).create(recursive: true);
    final outPath = p.join(_runtimeDirPath, '${targetCore.id}.json');
    if (writeToDisk) {
      final tmp = File('$outPath.tmp');
      await tmp.writeAsString(translation.outputContent!, flush: true);
      await tmp.rename(outPath);
    }
    return (
      translation: translation,
      runtimeConfigPath: outPath,
      listenPort: listenPort,
    );
  }

  /// Runs real YAML/JSON compatibility check against [targetCore].
  CoreCompatibilityReport checkProfileCompatibility(
    String configContent, {
    CoreKind? targetCore,
    CoreConfigMode? configMode,
  }) {
    final target = targetCore ?? _state.activeCore;
    final mode = configMode ?? _state.configMode;
    final report = CoreRegistry.adapterFor(
      target,
    ).checkConfigCompatibility(configContent, configMode: mode);
    _state = _state.copyWith(lastCompatibilityReport: report);
    return report;
  }

  /// Strict pre-flight compatibility check executed BEFORE mutating activeCore
  /// or stopping the running core. In native mode for sing-box/Xray-core, missing
  /// path, missing file, empty file, or non-JSON content are rejected immediately.
  Future<CoreCompatibilityReport?> _runPreFlightCompatibilityCheck({
    required CoreKind targetCore,
    String? providedContent,
    bool allowMissingProfileWhenIdle = false,
  }) async {
    final adapter = CoreRegistry.adapterFor(targetCore);
    final isExternalJsonCore =
        targetCore == CoreKind.singBox || targetCore == CoreKind.xray;

    if (_state.configMode == CoreConfigMode.native && isExternalJsonCore) {
      String? rawNative = providedContent;
      if (rawNative == null) {
        final nativePath = _state.nativeConfigPaths[targetCore];
        if (nativePath == null || nativePath.trim().isEmpty) {
          if (allowMissingProfileWhenIdle) return null;
          final report = CoreCompatibilityReport(
            targetCore: targetCore,
            compatible: false,
            errors: ['原生配置模式下尚未绑定 ${targetCore.displayName} 的本地 JSON 配置文件。'],
          );
          _state = _state.copyWith(lastCompatibilityReport: report);
          return report;
        }
        final file = File(nativePath);
        if (!await file.exists()) {
          final report = CoreCompatibilityReport(
            targetCore: targetCore,
            compatible: false,
            errors: ['原生配置文件不存在：$nativePath'],
          );
          _state = _state.copyWith(lastCompatibilityReport: report);
          return report;
        }
        rawNative = await file.readAsString();
      }
      final report = adapter.checkConfigCompatibility(
        rawNative,
        configMode: CoreConfigMode.native,
      );
      _state = _state.copyWith(lastCompatibilityReport: report);
      return report;
    }

    final hasContent =
        providedContent != null && providedContent.trim().isNotEmpty;
    if (!hasContent && allowMissingProfileWhenIdle) {
      return null;
    }
    if (isExternalJsonCore || hasContent) {
      final report = adapter.checkConfigCompatibility(
        providedContent ?? '',
        configMode: CoreConfigMode.unified,
      );
      _state = _state.copyWith(lastCompatibilityReport: report);
      return report;
    }
    return null;
  }

  /// Imports and verifies a local desktop core binary (Mihomo or Mihomo Smart),
  /// archiving the previous binary into history for one-click rollback.
  Future<CoreBinaryRecord> importCoreBinary({
    required CoreKind kind,
    required String sourceFilePath,
    required String versionLabel,
    CoreChannel? channel,
    String sourceNote = 'User imported binary',
  }) async {
    if (isAndroid) {
      throw StateError(
        'Android 平台受系统 W^X 策略限制，不支持导入外部二进制内核。',
      );
    }
    if (_state.versionLocked) {
      throw StateError('当前已开启内核版本锁定，请先解除锁定再导入或更换内核。');
    }
    final adapter = CoreRegistry.adapterFor(kind);
    if (!adapter.capability.isSelectableInPhase3) {
      throw UnsupportedError(
        adapter.activationBlocker(isAndroid: isAndroid) ??
            'Core ${kind.displayName} is not yet supported.',
      );
    }

    final src = File(sourceFilePath);
    if (!await src.exists()) {
      throw FileSystemException('Source binary not found', sourceFilePath);
    }
    final stat = await src.stat();
    if (stat.size < 64) {
      throw const FormatException(
        'Selected file is too small to be a valid core binary.',
      );
    }

    final header = await src.openRead(0, 16).fold<List<int>>(
      <int>[],
      (acc, chunk) => acc..addAll(chunk),
    );
    if (!CoreRegistry.hasValidExecutableMagic(
      header,
      isWindows: isWindowsOverride,
      isLinux: isLinuxOverride,
      isMacOS: isMacOSOverride,
    )) {
      throw const FormatException(
        'Selected file is not a valid native executable for this operating system.',
      );
    }

    final digest = await computeFileSha256(sourceFilePath);
    final ext = (isWindowsOverride ?? Platform.isWindows) ? '.exe' : '';
    final stamp = DateTime.now().toUtc().millisecondsSinceEpoch;
    final destName = 'vynbox-${kind.id}-$stamp$ext';
    final destPath = p.join(_binDirPath, destName);
    final tmpPath = '$destPath.tmp';

    await Directory(_binDirPath).create(recursive: true);
    await src.copy(tmpPath);
    if (!(isWindowsOverride ?? Platform.isWindows)) {
      await Process.run('chmod', ['0755', tmpPath]);
    }
    await File(tmpPath).rename(destPath);

    // Verify copied file matches computed SHA-256.
    final verifiedSha = await computeFileSha256(destPath);
    if (verifiedSha != digest) {
      await File(destPath).delete().catchError((_) => File(destPath));
      throw StateError('SHA-256 verification failed after copying binary.');
    }

    final newRecord = CoreBinaryRecord(
      id: '${kind.id}-$stamp',
      kind: kind,
      version: versionLabel.trim().isEmpty ? 'custom-$stamp' : versionLabel.trim(),
      channel: channel ?? _state.channel,
      filePath: destPath,
      sha256: verifiedSha,
      sizeBytes: stat.size,
      installedAt: DateTime.now().toUtc(),
      isBundled: false,
      sourceNote: sourceNote,
    );

    final updatedHistory = List<CoreBinaryRecord>.from(_state.history);
    final previous = _state.installed[kind];
    if (previous != null && previous.sha256 != verifiedSha) {
      final archived = await _archiveToHistory(previous);
      if (archived != null) {
        updatedHistory.insert(0, archived);
      }
    }

    final prunedHistory = await _pruneHistory(updatedHistory);
    final updatedInstalled = Map<CoreKind, CoreBinaryRecord>.from(
      _state.installed,
    );
    updatedInstalled[kind] = newRecord;

    _state = _state.copyWith(
      installed: Map.unmodifiable(updatedInstalled),
      history: List.unmodifiable(prunedHistory),
      clearLastError: true,
    );
    await _persist();
    return newRecord;
  }

  Future<bool> _restore(CoreBinaryRecord? record,CoreApplyCallback apply,Object failure) async {
    var restored=false;
    if (record != null) {
      try {
        if (await computeFileSha256(record.filePath) != record.sha256) throw StateError('SHA-256');
        await apply(record.kind,record.filePath);
        restored=true;
      } catch (_) {
        restored=false;
      }
    }
    final reason = failure is StateError ? failure.message : '目标内核启动失败';
    _state = _state.copyWith(lastError:restored
      ? '$reason，已恢复原内核。'
      : '$reason，原内核恢复失败，请检查运行状态。');
    await _persist();
    return restored;
  }

  /// Switches the active core to [targetCore] with pre-switch compatibility check,
  /// SHA-256 integrity verification, and automatic rollback if [onApplyCore] fails.
  Future<CoreSwitchResult> switchCore(
    CoreKind targetCore, {
    String? activeProfileYaml,
    bool forceIgnoreCompatibilityWarnings = false,
    bool allowMissingProfileWhenIdle = false,
    CoreApplyCallback? onApplyCore,
  }) async {
    if (_state.versionLocked) {
      const msg = '当前已锁定内核版本，无法切换内核。请先关闭“版本锁定”。';
      _state = _state.copyWith(lastError: msg);
      return CoreSwitchResult(
        success: false,
        activeCore: _state.activeCore,
        message: msg,
      );
    }

    final adapter = CoreRegistry.adapterFor(targetCore);
    final blocker = adapter.activationBlocker(isAndroid: isAndroid);
    if (blocker != null) {
      _state = _state.copyWith(lastError: blocker);
      return CoreSwitchResult(
        success: false,
        activeCore: _state.activeCore,
        message: blocker,
      );
    }

    final targetRecord = _state.installed[targetCore];
    if (targetRecord == null) {
      final msg = '${targetCore.displayName} 尚未安装本地二进制文件，请先导入对应内核文件。';
      _state = _state.copyWith(lastError: msg);
      return CoreSwitchResult(
        success: false,
        activeCore: _state.activeCore,
        message: msg,
      );
    }

    final compat = await _runPreFlightCompatibilityCheck(
      targetCore: targetCore,
      providedContent: activeProfileYaml,
      allowMissingProfileWhenIdle: allowMissingProfileWhenIdle,
    );
    if (compat != null && !compat.compatible && (!compat.targetCore.isMihomoFamily || !forceIgnoreCompatibilityWarnings)) {
      final msg = '配置兼容性预检未通过：${compat.errors.first}';
      _state = _state.copyWith(lastError: msg);
      return CoreSwitchResult(
        success: false,
        activeCore: _state.activeCore,
        message: msg,
        compatibility: compat,
      );
    }

    // Integrity check before switching on desktop.
    if (!isAndroid) {
      if (!await File(targetRecord.filePath).exists()) {
        final msg = '目标内核文件已缺失：${targetRecord.filePath}';
        _state = _state.copyWith(lastError: msg);
        return CoreSwitchResult(
          success: false,
          activeCore: _state.activeCore,
          message: msg,
        );
      }
      final liveSha = await computeFileSha256(targetRecord.filePath);
      if (liveSha != targetRecord.sha256) {
        const msg =
            '内核完整性校验失败（SHA-256 不匹配），已阻止切换以防损坏或篡改。';
        _state = _state.copyWith(lastError: msg);
        return CoreSwitchResult(
          success: false,
          activeCore: _state.activeCore,
          message: msg,
        );
      }
    }

    final previousCore = _state.activeCore;
    final previousRecord = _state.activeRecord;

    _state = _state.copyWith(
      activeCore: targetCore,
      isBusy: true,
      clearLastError: true,
    );
    await _persist();

    if (onApplyCore != null) {
      try {
        await onApplyCore(targetCore, targetRecord.filePath);
      } catch (e) {
        // Automatic rollback to previous working core.
        _state = _state.copyWith(
          activeCore: previousCore,
          isBusy: false,
          lastError: '正在恢复原内核。',
        );
        await _persist();
        final restored = await _restore(previousRecord,onApplyCore,e);
        return CoreSwitchResult(
          success: false,
          rolledBack: restored,
          activeCore: previousCore,
          message: _state.lastError!,
          compatibility: compat,
        );
      }
    }

    _state = _state.copyWith(isBusy: false, clearLastError: true);
    await _persist();
    return CoreSwitchResult(
      success: true,
      activeCore: targetCore,
      message: '已成功切换至 ${targetCore.displayName}（${targetRecord.version}）',
      compatibility: compat,
    );
  }

  /// Manually rolls back to a historical binary record after compatibility and
  /// SHA-256 verification. History is mutated only after [onApplyCore] succeeds;
  /// on failure, the previous working core is re-launched and original state is restored.
  Future<CoreSwitchResult> rollbackToHistory(
    String historyId, {
    String? activeProfileYaml,
    bool forceIgnoreCompatibilityWarnings = false,
    CoreApplyCallback? onApplyCore,
  }) async {
    if (isAndroid) {
      return CoreSwitchResult(
        success: false,
        activeCore: _state.activeCore,
        message: 'Android 平台使用随安装包内建内核，不支持本地二进制回滚。',
      );
    }
    if (_state.versionLocked) {
      const msg = '当前已锁定内核版本，请先解除锁定再执行历史回滚。';
      _state = _state.copyWith(lastError: msg);
      return CoreSwitchResult(
        success: false,
        activeCore: _state.activeCore,
        message: msg,
      );
    }

    final idx = _state.history.indexWhere((r) => r.id == historyId);
    if (idx == -1) {
      return CoreSwitchResult(
        success: false,
        activeCore: _state.activeCore,
        message: '未找到指定的历史版本记录。',
      );
    }

    final target = _state.history[idx];
    if (!await File(target.filePath).exists()) {
      return CoreSwitchResult(
        success: false,
        activeCore: _state.activeCore,
        message: '历史内核文件已不存在，无法回滚。',
      );
    }

    final actualSha = await computeFileSha256(target.filePath);
    if (actualSha != target.sha256) {
      return CoreSwitchResult(
        success: false,
        activeCore: _state.activeCore,
        message: '历史内核文件 SHA-256 校验失败，已取消回滚。',
      );
    }

    final compat = await _runPreFlightCompatibilityCheck(
      targetCore: target.kind,
      providedContent: activeProfileYaml,
    );
    if (compat != null && !compat.compatible && (!compat.targetCore.isMihomoFamily || !forceIgnoreCompatibilityWarnings)) {
      final msg = '回滚目标配置兼容性预检未通过：${compat.errors.first}';
      _state = _state.copyWith(lastError: msg);
      return CoreSwitchResult(
        success: false,
        activeCore: _state.activeCore,
        message: msg,
        compatibility: compat,
      );
    }

    // Snapshot full prior state before tentative switch (do NOT mutate history yet).
    final previousActive = _state.activeCore;
    final previousActiveRecord = _state.activeRecord;
    final previousInstalledMap = Map<CoreKind, CoreBinaryRecord>.from(
      _state.installed,
    );
    final previousHistoryList = List<CoreBinaryRecord>.from(_state.history);
    final previousInstalledForKind = _state.installed[target.kind];

    final tentativeInstalled = Map<CoreKind, CoreBinaryRecord>.from(
      _state.installed,
    );
    tentativeInstalled[target.kind] = target;

    _state = _state.copyWith(
      activeCore: target.kind,
      installed: Map.unmodifiable(tentativeInstalled),
      isBusy: true,
      clearLastError: true,
    );
    await _persist();

    if (onApplyCore != null) {
      try {
        await onApplyCore(target.kind, target.filePath);
      } catch (e) {
        // Restore exact previous installed map & history and restart previous core.
        _state = _state.copyWith(
          activeCore: previousActive,
          installed: Map.unmodifiable(previousInstalledMap),
          history: List.unmodifiable(previousHistoryList),
          isBusy: false,
          lastError: '正在恢复原内核。',
        );
        await _persist();
        final restored = await _restore(previousActiveRecord,onApplyCore,e);
        return CoreSwitchResult(
          success: false,
          rolledBack: restored,
          activeCore: previousActive,
          message: _state.lastError!,
          compatibility: compat,
        );
      }
    }

    // Only commit history rotation after target core started cleanly.
    final updatedHistory = List<CoreBinaryRecord>.from(previousHistoryList)
      ..removeAt(idx);
    if (previousInstalledForKind != null &&
        previousInstalledForKind.sha256 != target.sha256) {
      final archived = await _archiveToHistory(previousInstalledForKind);
      if (archived != null) {
        updatedHistory.insert(0, archived);
      }
    }

    _state = _state.copyWith(
      history: List.unmodifiable(await _pruneHistory(updatedHistory)),
      isBusy: false,
      clearLastError: true,
    );
    await _persist();
    return CoreSwitchResult(
      success: true,
      activeCore: target.kind,
      message: '已回滚至 ${target.kind.displayName}（${target.version}）',
      compatibility: compat,
    );
  }

  /// Restores the built-in default Concord core (falling back to bundled
  /// Mihomo only if bundled Concord is absent), respecting version lock and
  /// rolling back safely if restarting fails.
  Future<CoreSwitchResult> resetToBundledDefault({
    CoreApplyCallback? onApplyCore,
  }) async {
    if (isAndroid) {
      return CoreSwitchResult(
        success: true,
        activeCore: CoreKind.concord,
        message: '当前默认使用随安装包内建的 Concord 内核。',
      );
    }
    if (_state.versionLocked) {
      const msg = '当前已锁定内核版本，请先解除锁定再恢复默认内置内核。';
      _state = _state.copyWith(lastError: msg);
      return CoreSwitchResult(
        success: false,
        activeCore: _state.activeCore,
        message: msg,
      );
    }

    // Prefer bundled Concord as the default core when shipped alongside the app.
    final bundledConcord = _state.installed[CoreKind.concord];
    final hasBundledConcord =
        bundledConcord != null &&
        bundledConcord.isBundled &&
        await File(bundledConcord.filePath).exists();

    final CoreKind targetKind;
    final CoreBinaryRecord targetRecord;
    if (hasBundledConcord) {
      final sha = await computeFileSha256(bundledConcord.filePath);
      final stat = await File(bundledConcord.filePath).stat();
      targetKind = CoreKind.concord;
      targetRecord = CoreBinaryRecord(
        id: bundledConcord.id,
        kind: CoreKind.concord,
        version: bundledConcord.version,
        channel: bundledConcord.channel,
        filePath: bundledConcord.filePath,
        sha256: sha,
        sizeBytes: stat.size,
        installedAt: stat.modified.toUtc(),
        isBundled: true,
        sourceNote: bundledConcord.sourceNote,
      );
    } else {
      if (!await File(bundledMihomoPath).exists()) {
        final msg = '内置默认内核文件缺失：$bundledMihomoPath';
        _state = _state.copyWith(lastError: msg);
        return CoreSwitchResult(
          success: false,
          activeCore: _state.activeCore,
          message: msg,
        );
      }
      final sha = await computeFileSha256(bundledMihomoPath);
      final stat = await File(bundledMihomoPath).stat();
      targetKind = CoreKind.mihomo;
      targetRecord = CoreBinaryRecord(
        id: 'bundled-mihomo-$bundledMihomoVersion',
        kind: CoreKind.mihomo,
        version: bundledMihomoVersion,
        channel: CoreChannel.stable,
        filePath: bundledMihomoPath,
        sha256: sha,
        sizeBytes: stat.size,
        installedAt: stat.modified.toUtc(),
        isBundled: true,
        sourceNote: 'Bundled classic Mihomo core',
      );
    }

    final previousActive = _state.activeCore;
    final previousActiveRecord = _state.activeRecord;
    final previousInstalledMap = Map<CoreKind, CoreBinaryRecord>.from(
      _state.installed,
    );

    final updatedInstalled = Map<CoreKind, CoreBinaryRecord>.from(
      _state.installed,
    );
    updatedInstalled[targetKind] = targetRecord;
    _state = _state.copyWith(
      activeCore: targetKind,
      installed: Map.unmodifiable(updatedInstalled),
      isBusy: true,
      clearLastError: true,
    );
    await _persist();

    if (onApplyCore != null) {
      try {
        await onApplyCore(targetKind, targetRecord.filePath);
      } catch (e) {
        _state = _state.copyWith(
          activeCore: previousActive,
          installed: Map.unmodifiable(previousInstalledMap),
          isBusy: false,
          lastError: '正在恢复原内核。',
        );
        await _persist();
        final restored = await _restore(previousActiveRecord, onApplyCore, e);
        return CoreSwitchResult(
          success: false,
          rolledBack: restored,
          activeCore: previousActive,
          message: _state.lastError!,
        );
      }
    }

    _state = _state.copyWith(isBusy: false, clearLastError: true);
    await _persist();
    return CoreSwitchResult(
      success: true,
      activeCore: targetKind,
      message: '已恢复至默认内置 ${targetKind.displayName} 内核（${targetRecord.version}）。',
    );
  }

  Future<CoreBinaryRecord?> _archiveToHistory(CoreBinaryRecord record) async {
    if (record.isBundled) {
      // Keep bundled reference directly in history without duplicating 40MB file.
      return CoreBinaryRecord(
        id: 'hist-${record.kind.id}-${DateTime.now().toUtc().millisecondsSinceEpoch}',
        kind: record.kind,
        version: record.version,
        channel: record.channel,
        filePath: record.filePath,
        sha256: record.sha256,
        sizeBytes: record.sizeBytes,
        installedAt: record.installedAt,
        isBundled: true,
        sourceNote: record.sourceNote,
      );
    }
    final src = File(record.filePath);
    if (!await src.exists()) return null;
    await Directory(_historyDirPath).create(recursive: true);
    final ext = p.extension(record.filePath);
    final histId =
        'hist-${record.kind.id}-${DateTime.now().toUtc().millisecondsSinceEpoch}';
    final histPath = p.join(_historyDirPath, '$histId$ext');
    await src.copy(histPath);
    return CoreBinaryRecord(
      id: histId,
      kind: record.kind,
      version: record.version,
      channel: record.channel,
      filePath: histPath,
      sha256: record.sha256,
      sizeBytes: record.sizeBytes,
      installedAt: record.installedAt,
      isBundled: false,
      sourceNote: record.sourceNote,
    );
  }

  Future<List<CoreBinaryRecord>> _pruneHistory(
    List<CoreBinaryRecord> items,
  ) async {
    final counts = <CoreKind, int>{};
    final kept = <CoreBinaryRecord>[];
    for (final rec in items) {
      final n = (counts[rec.kind] ?? 0) + 1;
      counts[rec.kind] = n;
      if (n <= maxHistoryPerCore) {
        kept.add(rec);
      } else if (!rec.isBundled &&
          p.isWithin(_historyDirPath, rec.filePath)) {
        try {
          final f = File(rec.filePath);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
    return kept;
  }

  Future<void> _persist() async {
    await Directory(storageRootDir).create(recursive: true);
    final payload = {
      'activeCore': _state.activeCore.id,
      'channel': _state.channel.id,
      'configMode': _state.configMode.id,
      'versionLocked': _state.versionLocked,
      'defaultMigrationVersion': _defaultMigrationVersion,
      'installed': {
        for (final entry in _state.installed.entries)
          entry.key.id: entry.value.toJson(),
      },
      'nativeConfigPaths': {
        for (final entry in _state.nativeConfigPaths.entries)
          entry.key.id: entry.value,
      },
      'history': [for (final rec in _state.history) rec.toJson()],
    };
    final tmp = File('$_stateFilePath.tmp');
    await tmp.writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
      flush: true,
    );
    await tmp.rename(_stateFilePath);
  }
}
