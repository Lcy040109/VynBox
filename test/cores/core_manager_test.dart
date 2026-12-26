import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

List<int> _fakePeBytes(String tag) {
  final bytes = <int>[0x4D, 0x5A, 0x90, 0x00]; // 'MZ' PE magic
  bytes.addAll(tag.codeUnits);
  while (bytes.length < 128) {
    bytes.add(0x20);
  }
  return bytes;
}

void main() {
  group('CoreRegistry capability matrix & GroupType.Smart', () {
    test('registers all 5 cores with honest maturity levels', () {
      final caps = CoreRegistry.allCapabilities;
      expect(caps.length, 5);

      final mihomo = CoreRegistry.adapterFor(CoreKind.mihomo).capability;
      expect(mihomo.status, CoreIntegrationStatus.activeBuiltIn);
      expect(mihomo.isVariantOfMihomo, isFalse);
      expect(mihomo.supportsSmartGroup, isFalse);

      final smart = CoreRegistry.adapterFor(CoreKind.mihomoSmart).capability;
      expect(smart.status, CoreIntegrationStatus.optionalReady);
      expect(smart.isVariantOfMihomo, isTrue);
      expect(smart.supportsSmartGroup, isTrue);
      expect(smart.upstreamRepo, 'vernesong/mihomo');

      for (final phase4 in [CoreKind.singBox, CoreKind.xray]) {
        final adapter = CoreRegistry.adapterFor(phase4);
        expect(adapter.capability.status, CoreIntegrationStatus.optionalReady);
        expect(adapter.capability.isSelectable, isTrue);
        expect(adapter.activationBlocker(isAndroid: false), isNull);
        expect(adapter.activationBlocker(isAndroid: true), isNotNull);
      }

      final concord = CoreRegistry.adapterFor(CoreKind.concord);
      expect(concord.capability.status, CoreIntegrationStatus.optionalReady);
      expect(concord.capability.isSelectable, isTrue);
      expect(concord.capability.supportsSmartGroup, isTrue);
      expect(concord.capability.supportsDialerProxy, isTrue);
      expect(concord.activationBlocker(isAndroid: false), isNull);
      expect(concord.activationBlocker(isAndroid: true), isNotNull);
      expect(
        concord.checkConfigCompatibility('mixed-port: 7890').compatible,
        isTrue,
      );
    });

    test('GroupType recognizes smart proxy groups as computed selected', () {
      expect(GroupType.parseProfileType('smart'), GroupType.Smart);
      expect(GroupType.Smart.isComputedSelected, isTrue);
      expect(GroupTypeExtension.getGroupType('Smart'), GroupType.Smart);
    });
  });

  group('Mihomo vs Mihomo Smart YAML compatibility pre-check', () {
    const smartYaml = '''
mixed-port: 7890
mode: rule
proxies:
  - {name: node-a, type: http, server: 127.0.0.1, port: 8080}
proxy-groups:
  - name: AutoSmart
    type: smart
    uselightgbm: true
    proxies: [node-a]
rules:
  - MATCH,AutoSmart
''';

    const relayYaml = '''
mixed-port: 7890
proxies:
  - {name: node-a, type: http, server: 127.0.0.1, port: 8080}
proxy-groups:
  - name: LegacyChain
    type: relay
    dialer-proxy: node-a
    proxies: [node-a]
''';

    test('standard Mihomo rejects type: smart while Mihomo Smart accepts it', () {
      final stdReport = CoreRegistry.adapterFor(
        CoreKind.mihomo,
      ).checkConfigCompatibility(smartYaml);
      expect(stdReport.compatible, isFalse);
      expect(stdReport.detectedSmartGroups, ['AutoSmart']);
      expect(stdReport.errors.first, contains('type: smart'));

      final smartReport = CoreRegistry.adapterFor(
        CoreKind.mihomoSmart,
      ).checkConfigCompatibility(smartYaml);
      expect(smartReport.compatible, isTrue);
      expect(smartReport.detectedSmartGroups, ['AutoSmart']);
      expect(smartReport.errors, isEmpty);
    });

    test('both Mihomo variants reject removed type: relay and warn group dialer-proxy', () {
      for (final kind in [CoreKind.mihomo, CoreKind.mihomoSmart]) {
        final report = CoreRegistry.adapterFor(
          kind,
        ).checkConfigCompatibility(relayYaml);
        expect(report.compatible, isFalse);
        expect(report.detectedLegacyRelayGroups, ['LegacyChain']);
        expect(report.detectedGroupDialerProxy, ['LegacyChain']);
        expect(report.warnings, isNotEmpty);
      }
    });
  });

  group('CoreManager desktop lifecycle, lock, integrity & rollback', () {
    late Directory tmpDir;
    late File bundledCore;
    late CoreManager manager;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('vynbox_core_mgr_');
      bundledCore = File(p.join(tmpDir.path, 'VynBoxCore.exe'));
      await bundledCore.writeAsBytes(_fakePeBytes('bundled-mihomo-v1.19.35'));
      manager = CoreManager(
        storageRootDir: p.join(tmpDir.path, 'cores'),
        bundledMihomoPath: bundledCore.path,
        isAndroid: false,
        isWindowsOverride: true,
      );
      await manager.initialize();
    });

    tearDown(() async {
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    test('rejects invalid non-executable file during import', () async {
      final badFile = File(p.join(tmpDir.path, 'not_an_exe.txt'));
      await badFile.writeAsString('not a valid executable header at all ' * 4);
      expect(
        () => manager.importCoreBinary(
          kind: CoreKind.mihomoSmart,
          sourceFilePath: badFile.path,
          versionLabel: 'alpha-smart',
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('imports Smart core, rotates history, enforces version lock, detects tampering, and rolls back automatically on apply error', () async {
      final smartV1 = File(p.join(tmpDir.path, 'smart-v1.exe'));
      final smartV2 = File(p.join(tmpDir.path, 'smart-v2.exe'));
      await smartV1.writeAsBytes(_fakePeBytes('mihomo-smart-v1'));
      await smartV2.writeAsBytes(_fakePeBytes('mihomo-smart-v2'));

      final rec1 = await manager.importCoreBinary(
        kind: CoreKind.mihomoSmart,
        sourceFilePath: smartV1.path,
        versionLabel: 'alpha-smart-v1',
      );
      expect(rec1.sha256.length, 64);
      expect(manager.state.installed[CoreKind.mihomoSmart]?.version, 'alpha-smart-v1');

      // Importing v2 archives v1 into history
      final rec2 = await manager.importCoreBinary(
        kind: CoreKind.mihomoSmart,
        sourceFilePath: smartV2.path,
        versionLabel: 'alpha-smart-v2',
      );
      expect(rec2.version, 'alpha-smart-v2');
      expect(manager.state.history.length, 1);
      expect(manager.state.history.first.version, 'alpha-smart-v1');

      // Version lock blocks switch & rollback
      await manager.setVersionLocked(true);
      final lockedRes = await manager.switchCore(CoreKind.mihomoSmart);
      expect(lockedRes.success, isFalse);
      expect(manager.state.activeCore, CoreKind.mihomo);
      await manager.setVersionLocked(false);

      // Automatic rollback when target fails to start/connect
      final appliedCores = <CoreKind>[];
      var firstCall = true;
      final failedSwitch = await manager.switchCore(
        CoreKind.mihomoSmart,
        onApplyCore: (core, path) async {
          appliedCores.add(core);
          if (firstCall) {
            firstCall = false;
            throw StateError('simulated IPC startup timeout');
          }
        },
      );
      expect(failedSwitch.success, isFalse);
      expect(failedSwitch.rolledBack, isTrue);
      expect(manager.state.activeCore, CoreKind.mihomo);
      expect(appliedCores, [CoreKind.mihomoSmart, CoreKind.mihomo]);

      // Successful switch to Smart core
      final okSwitch = await manager.switchCore(
        CoreKind.mihomoSmart,
        onApplyCore: (_, _) async {},
      );
      expect(okSwitch.success, isTrue);
      expect(manager.state.activeCore, CoreKind.mihomoSmart);
      expect(manager.isUsingBundledDefaultCore, isFalse);

      // Switching back to ordinary Mihomo is blocked if active profile uses type: smart
      const smartProfile = '''
proxy-groups:
  - name: SmartAuto
    type: smart
    proxies: [DIRECT]
''';
      final blockedBack = await manager.switchCore(
        CoreKind.mihomo,
        activeProfileYaml: smartProfile,
      );
      expect(blockedBack.success, isFalse);
      expect(blockedBack.compatibility?.compatible, isFalse);
      expect(manager.state.activeCore, CoreKind.mihomoSmart);

      // Manual rollback to v1 history succeeds
      final histId = manager.state.history.first.id;
      final rbRes = await manager.rollbackToHistory(
        histId,
        onApplyCore: (_, _) async {},
      );
      expect(rbRes.success, isTrue);
      expect(manager.state.activeRecord?.version, 'alpha-smart-v1');

      // Tampering with binary on disk triggers SHA-256 rejection
      final activeSmartPath = manager.state.installed[CoreKind.mihomoSmart]!.filePath;
      await File(activeSmartPath).writeAsBytes(_fakePeBytes('tampered-binary'));
      await manager.resetToBundledDefault(onApplyCore: (_, _) async {});
      expect(manager.state.activeCore, CoreKind.mihomo);
      expect(manager.isUsingBundledDefaultCore, isTrue);

      final tamperSwitch = await manager.switchCore(CoreKind.mihomoSmart);
      expect(tamperSwitch.success, isFalse);
      expect(tamperSwitch.message, contains('SHA-256'));
    });

    test('cold-start honors persisted Smart core and falls back to bundled Mihomo if tampered before restart', () async {
      CoreManager.resetGlobalInstanceForTest();
      addTearDown(CoreManager.resetGlobalInstanceForTest);

      final smartBin = File(p.join(tmpDir.path, 'smart-cold.exe'));
      await smartBin.writeAsBytes(_fakePeBytes('smart-cold-v1'));
      await manager.importCoreBinary(
        kind: CoreKind.mihomoSmart,
        sourceFilePath: smartBin.path,
        versionLabel: 'alpha-smart-cold',
      );
      final switched = await manager.switchCore(
        CoreKind.mihomoSmart,
        onApplyCore: (_, _) async {},
      );
      expect(switched.success, isTrue);

      // Simulate cold app restart via ensureGlobalInitialized
      final coldMgr1 = await CoreManager.ensureGlobalInitialized(
        storageRootDir: p.join(tmpDir.path, 'cores'),
        bundledMihomoPath: bundledCore.path,
        isAndroid: false,
        isWindowsOverride: true,
      );
      expect(coldMgr1.state.activeCore, CoreKind.mihomoSmart);
      expect(coldMgr1.isUsingBundledDefaultCore, isFalse);
      expect(
        coldMgr1.resolveActiveExecutablePath(fallbackBundledPath: bundledCore.path),
        coldMgr1.state.installed[CoreKind.mihomoSmart]!.filePath,
      );

      // Now tamper with the persisted Smart binary on disk before another cold start
      final persistedPath = coldMgr1.state.installed[CoreKind.mihomoSmart]!.filePath;
      await File(persistedPath).writeAsBytes(_fakePeBytes('tampered-before-boot'));
      CoreManager.resetGlobalInstanceForTest();

      final coldMgr2 = await CoreManager.ensureGlobalInitialized(
        storageRootDir: p.join(tmpDir.path, 'cores'),
        bundledMihomoPath: bundledCore.path,
        isAndroid: false,
        isWindowsOverride: true,
      );
      expect(coldMgr2.state.activeCore, CoreKind.mihomo);
      expect(coldMgr2.isUsingBundledDefaultCore, isTrue);
      expect(coldMgr2.state.lastError, contains('SHA-256'));
    });

    test('rollbackToHistory restarts previous core and preserves history on failure, and enforces YAML compatibility', () async {
      final smartV1 = File(p.join(tmpDir.path, 'rb-smart-v1.exe'));
      final smartV2 = File(p.join(tmpDir.path, 'rb-smart-v2.exe'));
      await smartV1.writeAsBytes(_fakePeBytes('rb-smart-v1'));
      await smartV2.writeAsBytes(_fakePeBytes('rb-smart-v2'));

      await manager.importCoreBinary(
        kind: CoreKind.mihomoSmart,
        sourceFilePath: smartV1.path,
        versionLabel: 'rb-v1',
      );
      await manager.importCoreBinary(
        kind: CoreKind.mihomoSmart,
        sourceFilePath: smartV2.path,
        versionLabel: 'rb-v2',
      );
      await manager.switchCore(
        CoreKind.mihomoSmart,
        onApplyCore: (_, _) async {},
      );
      final histBefore = List<CoreBinaryRecord>.from(manager.state.history);
      expect(histBefore.length, 1);
      final histId = histBefore.first.id;

      // Failing rollback MUST re-launch previous core (v2) and leave history intact
      final applyLog = <String>[];
      var failFirst = true;
      final failedRb = await manager.rollbackToHistory(
        histId,
        onApplyCore: (core, path) async {
          applyLog.add('${core.id}:${p.basename(path)}');
          if (failFirst) {
            failFirst = false;
            throw StateError('rollback target IPC failed');
          }
        },
      );
      expect(failedRb.success, isFalse);
      expect(failedRb.rolledBack, isTrue);
      expect(manager.state.activeCore, CoreKind.mihomoSmart);
      expect(manager.state.activeRecord?.version, 'rb-v2');
      expect(manager.state.history.map((e) => e.id).toList(), [histId]);
      expect(applyLog.length, 2);
      expect(applyLog[1], contains(p.basename(manager.state.activeRecord!.filePath)));

      // Import a custom ordinary Mihomo binary so bundled Mihomo enters history
      final customStd = File(p.join(tmpDir.path, 'custom-std.exe'));
      await customStd.writeAsBytes(_fakePeBytes('custom-std-mihomo'));
      await manager.importCoreBinary(
        kind: CoreKind.mihomo,
        sourceFilePath: customStd.path,
        versionLabel: 'custom-std',
      );
      final mihomoHist = manager.state.history.firstWhere((r) => r.kind == CoreKind.mihomo);

      // Rolling back to ordinary Mihomo history while active profile has type: smart must be blocked
      const smartYaml = '''
proxy-groups:
  - name: SmartOnly
    type: smart
    proxies: [DIRECT]
''';
      final blockedRb = await manager.rollbackToHistory(
        mihomoHist.id,
        activeProfileYaml: smartYaml,
      );
      expect(blockedRb.success, isFalse);
      expect(blockedRb.compatibility?.compatible, isFalse);
      expect(manager.state.activeCore, CoreKind.mihomoSmart);
    });

    test('resetToBundledDefault respects version lock and rolls back on apply failure', () async {
      final smartBin = File(p.join(tmpDir.path, 'reset-smart.exe'));
      await smartBin.writeAsBytes(_fakePeBytes('reset-smart-v1'));
      await manager.importCoreBinary(
        kind: CoreKind.mihomoSmart,
        sourceFilePath: smartBin.path,
        versionLabel: 'reset-v1',
      );
      await manager.switchCore(
        CoreKind.mihomoSmart,
        onApplyCore: (_, _) async {},
      );
      expect(manager.state.activeCore, CoreKind.mihomoSmart);

      // Version lock blocks resetToBundledDefault
      await manager.setVersionLocked(true);
      final lockedReset = await manager.resetToBundledDefault();
      expect(lockedReset.success, isFalse);
      expect(manager.state.activeCore, CoreKind.mihomoSmart);
      await manager.setVersionLocked(false);

      // Failed apply during reset rolls back and restarts previous core
      final calls = <CoreKind>[];
      var failOnce = true;
      final failedReset = await manager.resetToBundledDefault(
        onApplyCore: (core, _) async {
          calls.add(core);
          if (failOnce) {
            failOnce = false;
            throw StateError('bundled restart failed');
          }
        },
      );
      expect(failedReset.success, isFalse);
      expect(failedReset.rolledBack, isTrue);
      expect(manager.state.activeCore, CoreKind.mihomoSmart);
      expect(calls, [CoreKind.mihomo, CoreKind.mihomoSmart]);
    });
  });

  group('CoreManager Android platform honesty', () {
    test('reports bundled Mihomo and refuses external binary import/switch', () async {
      final tmpDir = await Directory.systemTemp.createTemp('vynbox_android_');
      try {
        final mgr = CoreManager(
          storageRootDir: p.join(tmpDir.path, 'cores'),
          bundledMihomoPath: 'libmeta.so',
          isAndroid: true,
        );
        await mgr.initialize();
        expect(mgr.state.activeCore, CoreKind.mihomo);
        expect(mgr.state.isDesktopDynamicSwitchSupported, isFalse);
        expect(mgr.state.platformRestrictionNote, isNotEmpty);

        final res = await mgr.switchCore(CoreKind.mihomoSmart);
        expect(res.success, isFalse);
        expect(res.message, contains('Android'));

        expect(
          () => mgr.importCoreBinary(
            kind: CoreKind.mihomoSmart,
            sourceFilePath: p.join(tmpDir.path, 'any'),
            versionLabel: 'x',
          ),
          throwsStateError,
        );
      } finally {
        await tmpDir.delete(recursive: true);
      }
    });
  });
}
