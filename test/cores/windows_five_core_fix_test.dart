import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('Windows 5-Core Specialist Fixes (Smart Import + Concord Startup)', () {
    const smartYaml = '''
mixed-port: 7890
allow-lan: false
mode: rule
proxies:
  - name: HK-Smart-01
    type: socks5
    server: 127.0.0.1
    port: 1080
  - name: JP-Smart-02
    type: http
    server: 127.0.0.1
    port: 1081
proxy-groups:
  - name: AutoSmart
    type: smart
    uselightgbm: true
    policy-priority: "1.2:HK;1.0:JP"
    strategy: sticky-sessions
    proxies:
      - HK-Smart-01
      - JP-Smart-02
rules:
  - GEOSITE,cn,DIRECT
  - GEOIP,CN,DIRECT,no-resolve
  - MATCH,AutoSmart
''';

    test('SmartProfileValidator detects ordinary Mihomo smart rejection and validates without mutating YAML', () async {
      expect(
        SmartProfileValidator.isSmartGroupRejection(
          'proxy group[0]: unsupported type: smart',
        ),
        isTrue,
      );
      expect(
        SmartProfileValidator.isSmartGroupRejection('yaml: line 3: mapping error'),
        isFalse,
      );

      final result = await SmartProfileValidator.validateSmartYaml(smartYaml);
      expect(result.valid, isTrue);
      expect(result.detectedSmartGroups, contains('AutoSmart'));
      expect(
        result.compatibleCores,
        containsAll([CoreKind.mihomoSmart, CoreKind.concord]),
      );
      expect(result.notice, contains('AutoSmart'));
      expect(result.notice, contains('Mihomo Smart'));
      expect(result.notice, contains('Concord'));
    });

    test('SmartProfileValidator rejects broken Smart YAML with legacy relay group', () async {
      const brokenSmart = '''
proxies:
  - name: A
    type: socks5
    server: 127.0.0.1
    port: 1080
proxy-groups:
  - name: AutoSmart
    type: smart
    proxies: [A]
  - name: BadRelay
    type: relay
    proxies: [A]
rules:
  - MATCH,AutoSmart
''';
      final result = await SmartProfileValidator.validateSmartYaml(brokenSmart);
      expect(result.valid, isFalse);
      expect(result.error, isNotNull);
    });

    test('CoreRegistry exposes all 5 selectable cores dynamically with Concord as default', () {
      final selectable = CoreRegistry.selectableCapabilities;
      expect(selectable.length, 5);
      expect(selectable.first.kind, CoreKind.concord);
      expect(selectable.first.status, CoreIntegrationStatus.activeBuiltIn);
      expect(
        CoreRegistry.adapterFor(CoreKind.mihomo).capability.status,
        CoreIntegrationStatus.optionalReady,
      );
      expect(const CoreManagerState().activeCore, CoreKind.concord);
      expect(
        selectable.map((c) => c.kind),
        containsAll([
          CoreKind.concord,
          CoreKind.mihomo,
          CoreKind.mihomoSmart,
          CoreKind.singBox,
          CoreKind.xray,
        ]),
      );
    });

    test('LIVE Windows concord.exe starts with GEOIP/GEOSITE/Smart in empty workdir and passes REST /version readiness', () async {
      final concordExe = File(
        r'D:\tmp\islet-build-1218\concord-probe\concord.exe',
      );
      if (!Platform.isWindows || !await concordExe.exists()) {
        return;
      }

      final tmpDir = await Directory.systemTemp.createTemp(
        'vynbox_concord_live_',
      );
      final runner = ExternalCoreRunner();
      try {
        final proxySock = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final proxyPort = proxySock.port;
        await proxySock.close();

        final ctlSock = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final ctlPort = ctlSock.port;
        await ctlSock.close();

        final prepared = ConcordAdapter.prepareRuntimeYaml(
          smartYaml,
          overrideMixedPort: proxyPort,
          controllerAddress: '127.0.0.1:$ctlPort',
          controllerSecret: 'vynbox-live-secret',
        );
        expect(prepared.success, isTrue);

        final workDir = p.join(tmpDir.path, 'cores', 'concord');
        await Directory(workDir).create(recursive: true);
        final cfgFile = File(p.join(workDir, 'profile.yaml'));
        await cfgFile.writeAsString(prepared.outputContent!, flush: true);

        final ctl = ConcordControllerClient.fromAddress(
          '127.0.0.1:$ctlPort',
          secret: 'vynbox-live-secret',
        );

        await runner.start(
          kind: CoreKind.concord,
          binaryPath: concordExe.path,
          configPath: cfgFile.path,
          workDir: workDir,
          expectedListenPort: proxyPort,
          concordController: ctl,
        );

        expect(runner.isRunning, isTrue);
        expect(runner.runningCore, CoreKind.concord);
        expect(runner.listenPort, proxyPort);
        expect(runner.pid, isNotNull);

        // Verify geo assets were automatically seeded into Concord's workDir.
        expect(await File(p.join(workDir, 'GeoSite.dat')).exists(), isTrue);
        expect(await File(p.join(workDir, 'geoip.metadb')).exists(), isTrue);

        // Verify Concord's REST API responds with real version & smart group.
        final version = await ctl.getVersion();
        expect(version['version']?.toString(), isNotEmpty);
        final proxies = await ctl.getProxies();
        expect(proxies.containsKey('AutoSmart'), isTrue);
      } finally {
        await runner.stop();
        await tmpDir.delete(recursive: true);
      }
    });
  });
}
