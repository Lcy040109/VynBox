import 'dart:convert';
import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/cores/packaged_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

File? _findProbeBinary(String dirPath, String exeName) {
  final root = Directory(dirPath);
  if (!root.existsSync()) return null;
  return root
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => p.basename(f.path).toLowerCase() == exeName.toLowerCase())
      .firstOrNull;
}

void main() {
  group('5-Core regression: Smart yaml unknown escape fix & multi-line YAML serializer', () {
    const realisticSmartYaml = r'''
mixed-port: 7890
allow-lan: true
mode: rule
dns:
  enable: true
  enhanced-mode: fake-ip
  fake-ip-filter-mode: blacklist
  respect-rules: true
  nameserver:
    - https://dns.alidns.com/dns-query
    - https://1.1.1.1/dns-query
proxies:
  - name: "🇭🇰 香港-01 | Reality"
    type: vless
    server: hk.example.invalid
    port: 443
    uuid: 11111111-1111-1111-1111-111111111111
    tls: true
    network: tcp
    reality-opts:
      public-key: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
      short-id: 01234567
  - name: "🇯🇵 日本-02 | WS"
    type: vmess
    server: jp.example.invalid
    port: 443
    uuid: 22222222-2222-2222-2222-222222222222
    alterId: 0
    cipher: auto
    network: ws
    ws-opts:
      path: /ws/v2?ed=2048
proxy-groups:
  - name: Smart-Auto
    type: smart
    uselightgbm: false
    collectdata: false
    strategy: sticky-sessions
    policy-priority: "(?i)HK|香港:0.9;(?i)JP|日本:1.0"
    url: https://www.gstatic.com/generate_204
    interval: 300
    proxies:
      - "🇭🇰 香港-01 | Reality"
      - "🇯🇵 日本-02 | WS"
  - name: Proxy
    type: select
    proxies:
      - Smart-Auto
      - "🇭🇰 香港-01 | Reality"
      - "🇯🇵 日本-02 | WS"
rules:
  - IP-CIDR,192.168.0.0/16,DIRECT
  - DOMAIN,ads.example.invalid,REJECT
  - FINAL,Proxy
''';

    test('1) Mihomo Smart: reproduces org.json \\/ failure and verifies multi-line YAML passes real mihomo-smart -t', () async {
      // withSelections keeps clean multi-line YAML (not single-line JSON) and never escapes '/'.
      final selectedYaml = UnifiedConfigAdapter.withSelections(
        realisticSmartYaml,
        const {'Proxy': '🇯🇵 日本-02 | WS'},
      );
      expect(selectedYaml, isNot(contains(r'\/')));
      expect(selectedYaml.split('\n').length, greaterThan(20));

      // prepareSmartYaml preserves Smart-exclusive fields, URLs, CIDRs, WS paths, short-id, and REJECT rules.
      final finalSmartYaml = PackagedCore.prepareSmartYaml(
        selectedYaml,
        mixedPort: 7890,
      );
      expect(finalSmartYaml, isNot(contains(r'\/')));
      expect(finalSmartYaml, contains('type: "smart"'));
      expect(finalSmartYaml, contains('policy-priority: "(?i)HK|香港:0.9;(?i)JP|日本:1.0"'));
      expect(finalSmartYaml, contains('strategy: "sticky-sessions"'));
      expect(finalSmartYaml, contains('short-id: "01234567"'));
      expect(finalSmartYaml, contains('https://www.gstatic.com/generate_204'));
      expect(finalSmartYaml, contains('/ws/v2?ed=2048'));
      expect(finalSmartYaml, contains('IP-CIDR,192.168.0.0/16,DIRECT'));
      expect(finalSmartYaml, contains('DOMAIN,ads.example.invalid,REJECT'));
      expect(finalSmartYaml, contains('MATCH,Proxy'));

      // Android Kotlin PackagedBackend must NEVER use org.json.JSONObject.toString() to write config files.
      final ktFile = File(
        r'D:\VynBox\android\app\src\main\kotlin\com\appshub\bettbox\plugins\PackagedBackend.kt',
      );
      if (ktFile.existsSync()) {
        final kt = ktFile.readAsStringSync();
        expect(kt, isNot(contains('file.writeText(config.toString())')));
        expect(kt, contains('renderYamlDocument(config)'));
        expect(kt, contains('renderJsonDocument(config)'));
      }

      final smartExe = File(
        r'D:\tmp\islet-build-1218\smart-probe\mihomo-windows-amd64-v2-go125.exe',
      );
      if (smartExe.existsSync()) {
        final tmp = Directory.systemTemp.createTempSync('vyn_smart_escape_');
        addTearDown(() {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });

        // A) Prove the old org.json-style `\/` fails with the exact reported error.
        final brokenJson = jsonEncode(PackagedCore.prepareSmartMap(selectedYaml))
            .replaceAll('/', r'\/');
        final brokenFile = File(p.join(tmp.path, 'broken_org_json.json'))
          ..writeAsStringSync(brokenJson);
        final brokenRes = await Process.run(
          smartExe.path,
          ['-d', tmp.path, '-t', '-f', brokenFile.path],
        );
        expect(brokenRes.exitCode, isNonZero);
        expect(
          '${brokenRes.stdout}\n${brokenRes.stderr}',
          contains('yaml: found unknown escape character'),
        );

        // B) Prove our fixed multi-line YAML passes real `mihomo-smart -t` with exit code 0!
        final cleanFile = File(p.join(tmp.path, 'a.yaml'))
          ..writeAsStringSync(finalSmartYaml);
        final cleanRes = await Process.run(
          smartExe.path,
          ['-d', tmp.path, '-t', '-f', cleanFile.path],
        );
        expect(
          cleanRes.exitCode,
          0,
          reason: '${cleanRes.stdout}\n${cleanRes.stderr}',
        );
      }
    });

    test('2) Diagnostics: malformed YAML reports exact 1-based line, column, and config source', () {
      const badYaml = 'proxies:\n  - name: "bad\\qescape"\n    type: socks5\n';
      final smartReport = CoreRegistry.adapterFor(CoreKind.mihomoSmart)
          .checkConfigCompatibility(badYaml);
      expect(smartReport.compatible, isFalse);
      expect(smartReport.errors.first, contains('Mihomo Smart 订阅 YAML'));
      expect(smartReport.errors.first, contains('第 2 行'));
      expect(smartReport.errors.first, contains('列'));

      final metaReport = CoreRegistry.adapterFor(CoreKind.mihomo)
          .checkConfigCompatibility(badYaml);
      expect(metaReport.compatible, isFalse);
      expect(metaReport.errors.first, contains('Mihomo 订阅 YAML'));
      expect(metaReport.errors.first, contains('第 2 行'));
    });

    test('3) Mihomo (Meta) regression: rejects type: smart and accepts standard Meta YAML cleanly', () {
      final metaAdapter = CoreRegistry.adapterFor(CoreKind.mihomo);
      final withSmart = metaAdapter.checkConfigCompatibility(realisticSmartYaml);
      expect(withSmart.compatible, isFalse);
      expect(withSmart.detectedSmartGroups, contains('Smart-Auto'));

      const standardMeta = '''
mixed-port: 7890
mode: rule
proxies:
  - {name: "HK-1", type: socks5, server: 127.0.0.1, port: 1080}
proxy-groups:
  - {name: Proxy, type: select, proxies: ["HK-1"]}
rules:
  - IP-CIDR,10.0.0.0/8,DIRECT
  - MATCH,Proxy
''';
      final ok = metaAdapter.checkConfigCompatibility(standardMeta);
      expect(ok.compatible, isTrue);
      expect(ok.errors, isEmpty);
    });

    test('4) Concord regression: supports Smart YAML safely without \\/ escapes while staying blocked on Android', () {
      final concord = CoreRegistry.adapterFor(CoreKind.concord);
      expect(concord.capability.status, CoreIntegrationStatus.optionalReady);
      expect(concord.activationBlocker(isAndroid: true), isNotNull);
      expect(concord.activationBlocker(isAndroid: false), isNull);
      final rep = concord.checkConfigCompatibility(realisticSmartYaml);
      expect(rep.compatible, isTrue);
      expect(rep.detectedSmartGroups, isNotEmpty);
      final prepared = ConcordAdapter.prepareRuntimeYaml(realisticSmartYaml);
      expect(prepared.success, isTrue);
      expect(prepared.outputContent, isNot(contains(r'\/')));
    });

    test('5) sing-box & Xray-core regression: unified translation + real binary prechecks pass without \\/ corruption', () async {
      const compatibleYaml = '''
mixed-port: 7890
mode: rule
proxies:
  - {name: "Node-A", type: socks5, server: 127.0.0.1, port: 10801}
  - {name: "Node-B", type: socks5, server: 127.0.0.1, port: 10802}
proxy-groups:
  - {name: Proxy, type: select, proxies: ["Node-A", "Node-B"]}
rules:
  - DOMAIN,blocked.invalid,REJECT
  - IP-CIDR,192.168.0.0/16,DIRECT
  - MATCH,Proxy
''';
      final selected = UnifiedConfigAdapter.withSelections(
        compatibleYaml,
        const {'Proxy': 'Node-B'},
      );

      final sbTrans = UnifiedConfigAdapter.translateToSingBox(selected);
      expect(sbTrans.success, isTrue);
      expect(sbTrans.outputContent, isNot(contains(r'\/')));

      final xrayTrans = UnifiedConfigAdapter.translateToXray(selected);
      expect(xrayTrans.success, isTrue);
      expect(xrayTrans.outputContent, isNot(contains(r'\/')));

      final tmp = Directory.systemTemp.createTempSync('vyn_5core_reg_');
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });

      final sbExe = _findProbeBinary(
        r'D:\tmp\islet-build-1218\phase4-probes\sing-box',
        'sing-box.exe',
      );
      if (sbExe != null) {
        final f = File(p.join(tmp.path, 'sb.json'))
          ..writeAsStringSync(sbTrans.outputContent!);
        final res = await Process.run(sbExe.path, ['check', '-c', f.path]);
        expect(res.exitCode, 0, reason: '${res.stdout}\n${res.stderr}');
      }

      final xrayExe = _findProbeBinary(
        r'D:\tmp\islet-build-1218\phase4-probes\xray',
        'xray.exe',
      );
      if (xrayExe != null) {
        final f = File(p.join(tmp.path, 'xray.json'))
          ..writeAsStringSync(xrayTrans.outputContent!);
        final res = await Process.run(xrayExe.path, ['run', '-test', '-c', f.path]);
        expect(res.exitCode, 0, reason: '${res.stdout}\n${res.stderr}');
      }
    });
  });
}
