import 'dart:convert';
import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/cores/packaged_core.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('Cross-Platform 5-Core Architecture & Smart/Concord Regression Suite', () {
    const complexSmartYaml = '''
mixed-port: 7890
allow-lan: false
mode: rule
geodata-mode: true
geo-auto-update: true
proxies:
  - name: Relay-HK
    type: socks5
    server: 127.0.0.1
    port: 1080
  - name: Landing-JP
    type: http
    server: 127.0.0.1
    port: 1081
    dialer-proxy: Relay-HK
proxy-groups:
  - name: SmartSelect
    type: smart
    uselightgbm: true
    policy-priority: "1.2:JP;1.0:HK"
    strategy: sticky-sessions
    proxies:
      - Landing-JP
      - Relay-HK
      - DIRECT
  - name: ManualGroup
    type: select
    proxies:
      - SmartSelect
      - Relay-HK
      - DIRECT
rules:
  - DOMAIN-SUFFIX,ads.example.com,REJECT
  - GEOSITE,cn,DIRECT
  - GEOIP,CN,DIRECT,no-resolve
  - MATCH,SmartSelect
''';

    test('Common layer preserves Smart groups, nodes, chains, and REJECT rules without mutation', () async {
      final result = await SmartProfileValidator.validateSmartYaml(
        complexSmartYaml,
      );
      expect(result.valid, isTrue);
      expect(result.detectedSmartGroups, ['SmartSelect']);
      expect(
        result.compatibleCores,
        containsAll([CoreKind.concord, CoreKind.mihomoSmart]),
      );

      final groups = SmartProfileValidator.extractGroupsFromYaml(
        complexSmartYaml,
        selectedMap: const {'ManualGroup': 'Relay-HK'},
      );
      expect(groups.length, 3);
      expect(groups[0].name, 'SmartSelect');
      expect(groups[0].type, GroupType.Smart);
      expect(groups[0].all.map((p) => p.name), ['Landing-JP', 'Relay-HK', 'DIRECT']);
      expect(groups[1].name, 'ManualGroup');
      expect(groups[1].type, GroupType.Selector);
      expect(groups[1].now, 'Relay-HK');
      expect(groups[2].name, 'GLOBAL');
      expect(groups[2].hidden, isFalse);
    });

    test('Android PackagedCore.prepare preserves type: smart for both Concord and Mihomo Smart', () {
      final concordJson = PackagedCore.prepare(
        CoreKind.concord,
        complexSmartYaml,
        CoreConfigMode.unified,
      );
      final concordMap = jsonDecode(concordJson) as Map<String, dynamic>;
      final concordGroups =
          (concordMap['proxy-groups'] as List).cast<Map<String, dynamic>>();
      expect(concordGroups.first['type'], 'smart');
      expect(concordGroups.first['name'], 'SmartSelect');
      expect(concordMap['rules'], contains('DOMAIN-SUFFIX,ads.example.com,REJECT'));

      final smartJson = PackagedCore.prepare(
        CoreKind.mihomoSmart,
        complexSmartYaml,
        CoreConfigMode.unified,
      );
      final smartMap = jsonDecode(smartJson) as Map<String, dynamic>;
      final smartGroups =
          (smartMap['proxy-groups'] as List).cast<Map<String, dynamic>>();
      expect(smartGroups.first['type'], 'smart');
      expect(smartGroups.first['policy-priority'], '1.2:JP;1.0:HK');
      expect(smartMap['rules'], contains('DOMAIN-SUFFIX,ads.example.com,REJECT'));
    });

    test('ConcordAdapter.prepareRuntimeYaml disables unproxied geodata download and keeps Smart + dialer-proxy + REJECT', () {
      final prepared = ConcordAdapter.prepareRuntimeYaml(
        complexSmartYaml,
        overrideMixedPort: 17899,
        controllerAddress: '127.0.0.1:19099',
        controllerSecret: 'unit-secret',
      );
      expect(prepared.success, isTrue);
      final out = prepared.outputContent!;
      expect(out, contains('geo-auto-update: false'));
      expect(out, contains('geodata-mode: false'));
      expect(out, contains('type: "smart"'));
      expect(out, contains('dialer-proxy: "Relay-HK"'));
      expect(out, contains('DOMAIN-SUFFIX,ads.example.com,REJECT'));
      expect(prepared.warnings.any((w) => w.contains('geodata-mode')), isTrue);
    });

    test('Android neutral TUN shell YAML is minimal and valid for ordinary Mihomo', () {
      final report = CoreRegistry.adapterFor(CoreKind.mihomo)
          .checkConfigCompatibility(SmartProfileValidator.androidTunShellYaml);
      expect(report.compatible, isTrue);
      expect(report.detectedSmartGroups, isEmpty);
    });

    test('LIVE Windows concord.exe handles geodata-mode:true + Smart YAML in empty workDir and parses live groups via REST', () async {
      final concordExe = File(
        r'D:\tmp\islet-build-1218\concord-probe\concord.exe',
      );
      if (!Platform.isWindows || !await concordExe.exists()) {
        return;
      }

      final tmpDir = await Directory.systemTemp.createTemp(
        'vynbox_concord_geodata_',
      );
      final runner = ExternalCoreRunner();
      try {
        final pSock = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final proxyPort = pSock.port;
        await pSock.close();

        final cSock = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final ctlPort = cSock.port;
        await cSock.close();

        final prepared = ConcordAdapter.prepareRuntimeYaml(
          complexSmartYaml,
          overrideMixedPort: proxyPort,
          controllerAddress: '127.0.0.1:$ctlPort',
          controllerSecret: 'vynbox-cross-secret',
        );
        expect(prepared.success, isTrue);

        final workDir = p.join(tmpDir.path, 'cores', 'concord');
        await Directory(workDir).create(recursive: true);
        final cfgFile = File(p.join(workDir, 'profile.yaml'));
        await cfgFile.writeAsString(prepared.outputContent!, flush: true);

        final ctl = ConcordControllerClient.fromAddress(
          '127.0.0.1:$ctlPort',
          secret: 'vynbox-cross-secret',
        );

        await runner.start(
          kind: CoreKind.concord,
          binaryPath: concordExe.path,
          configPath: cfgFile.path,
          workDir: workDir,
          expectedListenPort: proxyPort,
          concordController: ctl,
        );

        final rawProxies = await ctl.getProxies();
        final groups = SmartProfileValidator.groupsFromConcordRest(rawProxies);
        expect(groups.any((g) => g.name == 'SmartSelect'), isTrue);
        expect(groups.any((g) => g.name == 'ManualGroup'), isTrue);
      } finally {
        await runner.stop();
        await tmpDir.delete(recursive: true);
      }
    });
  });
}
