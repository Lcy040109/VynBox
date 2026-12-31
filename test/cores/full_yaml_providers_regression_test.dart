import 'dart:convert';
import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Zero-secret regression suite mirroring complex real-world Clash YAML
/// profiles containing:
/// - 12 local proxies (including wireguard `peers:` syntax and `dialer-proxy`
///   SOCKS5 landing nodes),
/// - 5 remote `proxy-providers` with `override.additional-suffix`,
///   `exclude-filter`, `health-check`, and `proxy`,
/// - 37 `rule-providers`,
/// - 20+ dynamic `include-all` / `include-all-proxies` / `include-all-providers`
///   groups with `(?i)` regex `filter` & `exclude-filter`,
/// - both standard (`url-test`) and Mihomo Smart (`type: smart`) variants.
String _buildSyntheticFullYaml({
  required String providerBaseUrl,
  required int upstreamProxyPort,
  required bool smartVariant,
}) {
  final autoType = smartVariant ? 'smart' : 'url-test';
  final autoExtra =
      smartVariant ? '\n    uselightgbm: true\n    collectdata: false' : '';
  final buf = StringBuffer();
  buf.writeln('''
mixed-port: 7890
allow-lan: false
mode: rule
log-level: info
ipv6: true
dns:
  enable: true
  enhanced-mode: fake-ip
  nameserver:
    - 223.5.5.5
proxies:
  - name: "本地直连中转"
    type: http
    server: 127.0.0.1
    port: $upstreamProxyPort
  - name: "本地SOCKS节点"
    type: socks5
    server: 127.0.0.1
    port: 18082
  - name: "WireGuard本地节点"
    type: wireguard
    ip: 10.0.0.2
    private-key: "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
    peers:
      - server: 198.51.100.10
        port: 51820
        public-key: "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB="
        allowed-ips:
          - 0.0.0.0/0
  - name: "香港落地-01"
    type: socks5
    server: 198.51.100.11
    port: 1080
    dialer-proxy: "香港节点"
  - name: "日本落地-02"
    type: socks5
    server: 198.51.100.12
    port: 1080
    dialer-proxy: "日本节点"
  - name: "新加坡落地-03"
    type: socks5
    server: 198.51.100.13
    port: 1080
    dialer-proxy: "狮城节点"
  - name: "美国落地-04"
    type: socks5
    server: 198.51.100.14
    port: 1080
    dialer-proxy: "美国节点"
  - name: "美国备用-01"
    type: http
    server: 127.0.0.1
    port: $upstreamProxyPort
  - name: "备用节点-02"
    type: http
    server: 127.0.0.1
    port: $upstreamProxyPort
  - name: "备用节点-03"
    type: http
    server: 127.0.0.1
    port: $upstreamProxyPort
  - name: "备用节点-04"
    type: http
    server: 127.0.0.1
    port: $upstreamProxyPort
  - name: "备用节点-05"
    type: http
    server: 127.0.0.1
    port: $upstreamProxyPort
proxy-providers:''');

  final providerDefs = [
    ('ProviderAlpha', 'provider_alpha.yaml', ' [甲]', '过期|流量'),
    ('ProviderBeta', 'provider_beta.yaml', ' [乙]', '剩余|官网'),
    ('ProviderGamma', 'provider_gamma.yaml', ' [丙]', '通知'),
    ('ProviderDelta', 'provider_delta.yaml', ' [丁]', '到期'),
    ('ProviderEpsilon', 'provider_epsilon.yaml', ' [戊]', '重置'),
  ];
  for (final (name, file, suffix, excl) in providerDefs) {
    buf.writeln('''
  "$name":
    type: http
    url: "$providerBaseUrl/proxies/$file"
    path: "./proxies/$file"
    proxy: DIRECT
    interval: 3600
    health-check:
      enable: true
      url: "https://www.gstatic.com/generate_204"
      interval: 300
    override:
      additional-suffix: "$suffix"
    exclude-filter: "$excl"''');
  }

  buf.writeln('''
proxy-groups:
  - name: "主选择组"
    type: select
    proxies:
      - "自动选择"
      - "香港节点"
      - "日本节点"
      - "狮城节点"
      - "美国节点"
      - "香港落地-01"
      - "DIRECT"
  - name: "自动选择"
    type: $autoType$autoExtra
    include-all: true
    exclude-filter: "(?i)落地|备用"
    url: "https://www.gstatic.com/generate_204"
    interval: 300
  - name: "香港节点"
    type: select
    include-all-providers: true
    filter: "(?i)香港|HK"
    exclude-filter: "落地"
  - name: "日本节点"
    type: $autoType$autoExtra
    include-all: true
    filter: "(?i)日本|JP"
    exclude-filter: "落地"
    url: "https://www.gstatic.com/generate_204"
    interval: 300
  - name: "狮城节点"
    type: $autoType$autoExtra
    include-all: true
    filter: "(?i)新加坡|狮城|SG"
    exclude-filter: "落地"
    url: "https://www.gstatic.com/generate_204"
    interval: 300
  - name: "美国节点"
    type: select
    include-all: true
    filter: "(?i)美国|US"
    exclude-filter: "落地"
  - name: "全部本地节点"
    type: select
    include-all-proxies: true
  - name: "全部远程提供者"
    type: select
    use:
      - ProviderAlpha
      - ProviderBeta
      - ProviderGamma
      - ProviderDelta
      - ProviderEpsilon
''');

  for (var i = 1; i <= 15; i++) {
    buf.writeln('''
  - name: "动态分组-$i"
    type: select
    include-all: true
    filter: "(?i)香港|日本|新加坡|美国|本地"''');
  }

  buf.writeln('rule-providers:');
  for (var i = 1; i <= 37; i++) {
    buf.writeln('''
  rule_set_$i:
    type: http
    behavior: domain
    format: yaml
    url: "$providerBaseUrl/rules/rule_$i.yaml"
    path: "./rule_provider/rule_$i.yaml"
    interval: 86400''');
  }

  buf.writeln('''
rules:
  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve
  - RULE-SET,rule_set_1,主选择组
  - MATCH,主选择组
''');
  return buf.toString();
}

Future<int> _freePort() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = s.port;
  await s.close();
  return port;
}

void main() {
  test(
    'Full YAML parser + validator handle wireguard peers, include-all, filters, providers & dialer-proxy',
    () {
      for (final smart in [false, true]) {
        final yaml = _buildSyntheticFullYaml(
          providerBaseUrl: 'http://127.0.0.1:19999',
          upstreamProxyPort: 18081,
          smartVariant: smart,
        );

        // 1. UnifiedConfigAdapter.parseClashYaml must not crash on wireguard `peers:`
        //    or dynamic `include-all` groups.
        final parsed = UnifiedConfigAdapter.parseClashYaml(yaml);
        expect(parsed.errors, isEmpty, reason: 'smart=$smart: ${parsed.errors}');
        expect(parsed.config, isNotNull);
        expect(parsed.config!.nodes.length, 12);
        expect(
          parsed.config!.nodes.any(
            (n) =>
                n.name == 'WireGuard本地节点' &&
                n.server == '198.51.100.10' &&
                n.port == 51820,
          ),
          isTrue,
        );
        expect(parsed.config!.providerBackedGroups.length, greaterThanOrEqualTo(20));

        // 2. Dynamic selection in UnifiedConfigAdapter must accept nodes from
        //    `include-all` / `include-all-providers` / `use` groups.
        final withSel = UnifiedConfigAdapter.withSelections(
          yaml,
          const {'香港节点': '香港-01 [甲]', '全部远程提供者': '日本-01 [乙]'},
        );
        expect(withSel, contains('香港节点'));

        // 3. Idle YAML extraction discovers all 5 proxy + 37 rule providers
        //    and evaluates dynamic `include-all` / `filter` on local nodes.
        final providers = SmartProfileValidator.extractProvidersFromYaml(yaml);
        expect(providers.where((e) => e.type == 'Proxy').length, 5);
        expect(providers.where((e) => e.type == 'Rule').length, 37);

        final groups = SmartProfileValidator.extractGroupsFromYaml(yaml);
        expect(groups.length, greaterThanOrEqualTo(23));
        expect(groups.firstWhere((g) => g.name == '全部本地节点').all.length, 12);
        expect(
          groups.firstWhere((g) => g.name == '美国节点').all.map((n) => n.name),
          contains('美国备用-01'),
        );

        // 4. Smart validator detects `type: smart` accurately.
        expect(SmartProfileValidator.hasSmartGroups(yaml), smart);

        // 5. sing-box and Xray adapters produce honest diagnostics without
        //    crashing on wireguard `peers:` or dynamic groups.
        for (final adapted in [
          UnifiedConfigAdapter.translateToSingBox(yaml),
          UnifiedConfigAdapter.translateToXray(yaml),
        ]) {
          if (!adapted.success) {
            expect(adapted.errors.join(' '), isNot(contains('节点字段不完整')));
          }
        }
      }
    },
  );

  test(
    'Live Concord & Mihomo Smart execute full provider + dynamic include-all + delay + HTTP forwarding',
    () async {
      if (!Platform.isWindows) return;

      final repoRoot = Directory.current.path;
      final candidateDirs = [
        Directory(p.join(repoRoot, 'windows', 'vynbox_cores')),
        Directory(r'D:\tmp\v223-win-test\VynBox\cores'),
      ];
      Directory? coresDir;
      for (final d in candidateDirs) {
        if (File(p.join(d.path, 'concord.exe')).existsSync() &&
            File(p.join(d.path, 'mihomo-smart.exe')).existsSync()) {
          coresDir = d;
          break;
        }
      }
      if (coresDir == null) return;

      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      origin.listen((req) async {
        if (req.uri.path == '/generate_204') {
          req.response.statusCode = HttpStatus.noContent;
          await req.response.close();
          return;
        }
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.text
          ..write('VYNBOX_REG_OK');
        await req.response.close();
      });

      final upstreamProxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      upstreamProxy.listen((client) {
        final buf = <int>[];
        var done = false;
        Socket? remote;
        client.listen(
          (chunk) async {
            if (done) {
              remote?.add(chunk);
              return;
            }
            buf.addAll(chunk);
            final text = latin1.decode(buf);
            final sep = text.indexOf('\r\n\r\n');
            if (sep < 0) return;
            done = true;
            final firstLine = text.substring(0, sep).split('\r\n').first;
            final parts = firstLine.split(' ');
            if (parts.length < 3) {
              await client.close();
              return;
            }
            final method = parts[0].toUpperCase();
            final target = parts[1];
            try {
              if (method == 'CONNECT') {
                final hp = target.split(':');
                remote = await Socket.connect(hp[0], int.parse(hp[1]));
                client.add(latin1.encode('HTTP/1.1 200 Connection Established\r\n\r\n'));
                final extra = buf.sublist(sep + 4);
                if (extra.isNotEmpty) remote!.add(extra);
                remote!.listen(
                  client.add,
                  onDone: () => client.close(),
                  onError: (_) => client.close(),
                );
              } else {
                final uri = Uri.parse(target);
                remote = await Socket.connect(uri.host, uri.hasPort ? uri.port : 80);
                final path = uri.path.isEmpty ? '/' : '${uri.path}${uri.hasQuery ? '?${uri.query}' : ''}';
                final rebuilt = '$method $path ${parts[2]}\r\n${text.substring(firstLine.length + 2)}';
                remote!.add(latin1.encode(rebuilt));
                remote!.listen(
                  client.add,
                  onDone: () => client.close(),
                  onError: (_) => client.close(),
                );
              }
            } catch (_) {
              await client.close();
            }
          },
          onDone: () => remote?.close(),
          onError: (_) => remote?.close(),
        );
      });

      var providerFetchCount = 0;
      final providerServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      providerServer.listen((req) async {
        providerFetchCount++;
        req.response.statusCode = HttpStatus.ok;
        if (req.uri.path.startsWith('/proxies/')) {
          req.response.headers.set(
            'subscription-userinfo',
            'upload=1024; download=2048; total=1048576; expire=1900000000',
          );
          req.response.write('''
proxies:
  - name: "香港-01"
    type: http
    server: 127.0.0.1
    port: ${upstreamProxy.port}
  - name: "日本-01"
    type: http
    server: 127.0.0.1
    port: ${upstreamProxy.port}
  - name: "新加坡-01"
    type: http
    server: 127.0.0.1
    port: ${upstreamProxy.port}
  - name: "美国-01"
    type: http
    server: 127.0.0.1
    port: ${upstreamProxy.port}
  - name: "过期提醒流量剩余"
    type: http
    server: 127.0.0.1
    port: ${upstreamProxy.port}
''');
        } else {
          req.response.write('payload:\n  - DOMAIN,rule-test.invalid\n');
        }
        await req.response.close();
      });

      final tmpDir = await Directory.systemTemp.createTemp('vynbox_full_yaml_reg_');
      final mgr = CoreManager(
        storageRootDir: p.join(tmpDir.path, 'cores'),
        bundledMihomoPath: p.join(coresDir.path, 'mihomo-smart.exe'),
        isAndroid: false,
        bundledCoresDir: coresDir.path,
      );

      try {
        await mgr.initialize();
        final baseUrl = 'http://127.0.0.1:${providerServer.port}';
        final delayUrl = 'http://127.0.0.1:${origin.port}/generate_204';
        final cases = <(String, CoreKind, bool)>[
          ('Normal-Concord', CoreKind.concord, false),
          ('Smart-Concord', CoreKind.concord, true),
          ('Normal-Smart', CoreKind.mihomoSmart, false),
          ('Smart-Smart', CoreKind.mihomoSmart, true),
        ];

        for (final (label, engine, isSmart) in cases) {
          final liveYaml = _buildSyntheticFullYaml(
            providerBaseUrl: baseUrl,
            upstreamProxyPort: upstreamProxy.port,
            smartVariant: isSmart,
          );
          final sharedPort = await _freePort();
          late ConcordControllerClient ctl;
          if (engine == CoreKind.concord) {
            final prep = await mgr.prepareConcordRuntimeConfig(
              activeProfileYaml: liveYaml,
              overridePort: sharedPort,
              overrideMode: 'rule',
              enableTun: false,
            );
            expect(prep.translation.success, isTrue, reason: '$label: ${prep.translation.errors}');
            ctl = ConcordControllerClient.fromAddress(
              prep.controllerAddress!,
              secret: prep.controllerSecret!,
            );
            await mgr.externalRunner.start(
              kind: CoreKind.concord,
              binaryPath: mgr.state.installed[CoreKind.concord]!.filePath,
              configPath: prep.runtimeConfigPath!,
              workDir: prep.workDir!,
              expectedListenPort: sharedPort,
              concordController: ctl,
            );
            mgr.concordController = ctl;
            mgr.smartController = null;
          } else {
            final prep = await mgr.prepareSmartRuntimeConfig(
              activeProfileYaml: liveYaml,
              overridePort: sharedPort,
              overrideMode: 'rule',
              enableController: true,
            );
            ctl = ConcordControllerClient.fromAddress(
              prep.controllerAddress!,
              secret: prep.controllerSecret!,
            );
            await mgr.externalRunner.start(
              kind: CoreKind.mihomoSmart,
              binaryPath: mgr.state.installed[CoreKind.mihomoSmart]!.filePath,
              configPath: prep.runtimeConfigPath,
              workDir: prep.workDir,
              expectedListenPort: sharedPort,
            );
            mgr.smartController = ctl;
            mgr.concordController = null;
          }

          List<Group> groups = const [];
          List<ExternalProvider> providers = const [];
          for (var i = 0; i < 16; i++) {
            providers = await CoreProxyBridge.loadProviders(
              activeCore: engine,
              isAndroid: false,
              isDesktop: true,
              coreManager: mgr,
              readProfileYaml: () async => liveYaml,
              readMihomoProviders: () async => const [],
            );
            groups = await CoreProxyBridge.loadGroups(
              activeCore: engine,
              isAndroid: false,
              isDesktop: true,
              coreManager: mgr,
              readProfileYaml: () async => liveYaml,
              selectedMap: const {},
              readMihomoGroups: () async => const [],
            );
            final hk = groups.where((g) => g.name == '香港节点').toList();
            if (hk.isNotEmpty && hk.first.all.length >= 5) break;
            await Future.delayed(const Duration(milliseconds: 500));
          }

          expect(groups.length, greaterThanOrEqualTo(23), reason: '$label groups missing');
          final proxyProvs = providers.where((e) => e.type == 'Proxy').toList();
          final ruleProvs = providers.where((e) => e.type == 'Rule').toList();
          expect(proxyProvs.length, 5, reason: '$label proxy-providers missing');
          expect(ruleProvs.length, 37, reason: '$label rule-providers missing');

          final hkGroup = groups.firstWhere((g) => g.name == '香港节点');
          expect(
            hkGroup.all.length,
            5,
            reason:
                '$label dynamic include-all HK nodes wrong: ${hkGroup.all.map((e) => e.name).toList()} | jp=${groups.firstWhere((g) => g.name == '日本节点').all.map((e) => e.name).toList()} | provs=${proxyProvs.map((e) => '${e.name}:${e.count}').toList()}',
          );
          expect(hkGroup.all.any((n) => n.name == '香港-01 [甲]'), isTrue);
          expect(hkGroup.all.any((n) => n.name.contains('过期')), isFalse);

          final beforeFetches = providerFetchCount;
          final updErr = await CoreProxyBridge.updateProvider(
            activeCore: engine,
            provider: proxyProvs.first,
            isAndroid: false,
            isDesktop: true,
            coreManager: mgr,
            updateMihomoProvider: (_) async => 'unused',
          );
          expect(updErr, isEmpty, reason: '$label updateProvider failed: $updErr');
          expect(providerFetchCount, greaterThan(beforeFetches));

          await ctl.selectProxy('主选择组', '香港节点');
          await ctl.selectProxy('香港节点', '香港-01 [甲]');
          await ctl.selectProxy('GLOBAL', '主选择组');
          await CoreProxyBridge.patchLiveMode(
            activeCore: engine,
            mode: Mode.global,
            isAndroid: false,
            isDesktop: true,
            coreManager: mgr,
          );

          final delay = await CoreProxyBridge.testDelay(
            activeCore: engine,
            proxyName: '香港-01 [甲]',
            testUrl: delayUrl,
            timeoutMs: 3000,
            isAndroid: false,
            isDesktop: true,
            coreManager: mgr,
            mihomoTestDelay: (_, _) async => const Delay(name: '', url: '', value: -1),
          );
          expect(delay.value, greaterThanOrEqualTo(0), reason: '$label delay=${delay.value}');

          final httpClient = HttpClient()
            ..findProxy = (_) => 'PROXY 127.0.0.1:$sharedPort';
          try {
            final req = await httpClient.getUrl(
              Uri.parse('http://127.0.0.1:${origin.port}/check'),
            );
            final resp = await req.close();
            final body = await resp.transform(utf8.decoder).join();
            expect(resp.statusCode, 200, reason: '$label proxy HTTP status');
            expect(body, 'VYNBOX_REG_OK', reason: '$label proxy HTTP body');
          } finally {
            httpClient.close(force: true);
          }

          await mgr.externalRunner.stop();
        }
      } finally {
        await mgr.externalRunner.stop();
        await providerServer.close(force: true);
        await upstreamProxy.close();
        await origin.close(force: true);
        if (tmpDir.existsSync()) {
          await tmpDir.delete(recursive: true);
        }
      }
    },
  );
}
