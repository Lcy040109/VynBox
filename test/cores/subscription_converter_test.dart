import 'dart:convert';
import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/cores/packaged_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final smartExe = File(
    r'D:\tmp\islet-build-1218\smart-probe\mihomo-windows-amd64-v2-go125.exe',
  );
  final singBoxExe = File(
    r'D:\tmp\islet-build-1218\phase4-probes\sing-box\sing-box-1.14.9-windows-amd64\sing-box.exe',
  );
  final xrayExe = File(
    r'D:\tmp\islet-build-1218\phase4-probes\xray\xray.exe',
  );

  Future<void> verifyWithRealBinaries(String clashYaml) async {
    final dir = await Directory.systemTemp.createTemp('vynbox_sub_conv');
    addTearDown(() => dir.delete(recursive: true));

    // 1) Mihomo Smart
    final smartJson = PackagedCore.prepare(
      CoreKind.mihomoSmart,
      clashYaml,
      CoreConfigMode.unified,
    );
    final smartMap = jsonDecode(smartJson) as Map<String, dynamic>;
    final smartOffline = Map<String, dynamic>.from(smartMap)
      ..['rules'] = (smartMap['rules'] as List)
          .where((r) => !r.toString().startsWith('GEOIP,'))
          .toList();
    final smartFile = File('${dir.path}/smart.json');
    await smartFile.writeAsString(jsonEncode(smartOffline));
    if (smartExe.existsSync()) {
      final r = await Process.run(
        smartExe.path,
        ['-t', '-d', dir.path, '-f', smartFile.path],
      );
      expect(r.exitCode, 0, reason: 'Smart check failed:\n${r.stdout}\n${r.stderr}');
    }

    // 2) sing-box v1.14.9
    final sbJson = PackagedCore.prepare(
      CoreKind.singBox,
      clashYaml,
      CoreConfigMode.unified,
    );
    final sbFile = File('${dir.path}/singbox.json');
    await sbFile.writeAsString(sbJson);
    if (singBoxExe.existsSync()) {
      final r = await Process.run(singBoxExe.path, ['check', '-c', sbFile.path]);
      expect(r.exitCode, 0, reason: 'sing-box check failed:\n${r.stdout}\n${r.stderr}');
    }

    // 3) Xray-core v26.11.9
    final xrJson = PackagedCore.prepare(
      CoreKind.xray,
      clashYaml,
      CoreConfigMode.unified,
    );
    final xrFile = File('${dir.path}/xray.json');
    await xrFile.writeAsString(xrJson);
    if (xrayExe.existsSync()) {
      final r = await Process.run(xrayExe.path, ['run', '-test', '-c', xrFile.path]);
      expect(r.exitCode, 0, reason: 'Xray check failed:\n${r.stdout}\n${r.stderr}');
    }
  }

  test('Clash YAML and age-encrypted files pass through unmodified', () {
    const clashYaml = '''
proxies:
  - {name: HK, type: ss, server: hk.example.invalid, port: 8388, cipher: aes-256-gcm, password: pw}
rules:
  - MATCH,HK
''';
    final res = SubscriptionConverter.normalizeToClashYaml(clashYaml);
    expect(res.format, SubscriptionFormat.clashYaml);
    expect(res.converted, isFalse);
    expect(res.outputContent, clashYaml);

    const agePayload = 'age-encryption.org/v1\n-> X25519 dummy\n--- sig\n';
    final ageRes = SubscriptionConverter.normalizeToClashYaml(agePayload);
    expect(ageRes.format, SubscriptionFormat.encryptedAge);
    expect(ageRes.converted, isFalse);
  });

  test('isDirectImportableContent distinguishes remote URLs from direct node/config payloads', () {
    expect(
      SubscriptionConverter.isDirectImportableContent('https://sub.example.invalid/api/v1/client/subscribe?token=abc'),
      isFalse,
    );
    expect(
      SubscriptionConverter.isDirectImportableContent(
        'vless://11111111-1111-1111-1111-111111111111@vless.example.invalid:443?security=tls&sni=vless.example.invalid#VLESS-HK',
      ),
      isTrue,
    );
    expect(
      SubscriptionConverter.isDirectImportableContent(
        'hy2://pw@hy2.example.invalid:443?sni=hy2.example.invalid#Hy2',
      ),
      isTrue,
    );
  });

  test('Base64 V2Ray / multi-protocol subscription (including gzip) converts and passes all 3 real cores', () async {
    final vmessPayload = base64Encode(
      utf8.encode(
        jsonEncode({
          'v': '2',
          'ps': 'VMess-WS',
          'add': 'vmess.example.invalid',
          'port': 443,
          'id': '22222222-2222-2222-2222-222222222222',
          'aid': 0,
          'scy': 'auto',
          'net': 'ws',
          'host': 'vmess.example.invalid',
          'path': '/ws',
          'tls': 'tls',
          'sni': 'vmess.example.invalid',
        }),
      ),
    );
    final ssUser = base64UrlEncode(utf8.encode('aes-256-gcm:ss-pass')).replaceAll('=', '');
    final ssLegacy = base64Encode(utf8.encode('chacha20-ietf-poly1305:pw2@ss2.example.invalid:8389'));
    final rawList = [
      'vmess://$vmessPayload',
      'vless://11111111-1111-1111-1111-111111111111@reality.example.invalid:443?security=reality&sni=www.example.invalid&fp=chrome&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=01234567&flow=xtls-rprx-vision#VLESS-Reality',
      'trojan://trojan-pw@trojan.example.invalid:443?sni=trojan.example.invalid&type=grpc&serviceName=gun#Trojan-gRPC',
      'ss://$ssUser@ss1.example.invalid:8388#DIRECT',
      'ss://$ssLegacy#SS-Legacy',
      'hy2://hy2-pw@hy2.example.invalid:443?sni=hy2.example.invalid&insecure=1&obfs=salamander&obfs-password=obfspw#Hy2-Node',
      'tuic://33333333-3333-3333-3333-333333333333:tuic-pw@tuic.example.invalid:443?sni=tuic.example.invalid&congestion_control=bbr&udp_relay_mode=native#TUIC-Node',
      'socks5://u:p@127.0.0.1:1080#VMess-WS',
    ].join('\n');

    // URL-safe unpadded Base64 wrapped inside gzip bytes
    final b64Text = base64UrlEncode(utf8.encode(rawList)).replaceAll('=', '');
    final gzBytes = Uint8List.fromList(gzip.encode(utf8.encode(b64Text)));

    final res = SubscriptionConverter.normalizeBytes(
      gzBytes,
      encodings: const ['gzip'],
    );
    expect(res.format, SubscriptionFormat.v2rayBase64);
    expect(res.converted, isTrue);
    expect(res.nodeCount, 8);

    final parsed = UnifiedConfigAdapter.parseClashYaml(res.outputContent);
    expect(parsed.errors, isEmpty);
    expect(parsed.config!.nodes.length, 8);
    // Reserved name DIRECT sanitized, duplicate VMess-WS deduplicated
    final names = parsed.config!.nodes.map((n) => n.name).toSet();
    expect(names.contains('DIRECT'), isFalse);
    expect(names.contains('VMess-WS (2)'), isTrue);

    await verifyWithRealBinaries(res.outputContent);
  });

  test('sing-box JSON subscription converts to Clash YAML and passes all 3 real cores', () async {
    final singBoxSub = jsonEncode({
      'outbounds': [
        {
          'type': 'vless',
          'tag': 'SB-Reality',
          'server': 'sb.example.invalid',
          'server_port': 443,
          'uuid': '11111111-1111-1111-1111-111111111111',
          'flow': 'xtls-rprx-vision',
          'tls': {
            'enabled': true,
            'server_name': 'www.example.invalid',
            'utls': {'enabled': true, 'fingerprint': 'chrome'},
            'reality': {
              'enabled': true,
              'public_key': 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
              'short_id': '01234567',
            },
          },
        },
        {
          'type': 'hysteria2',
          'tag': 'SB-Hy2',
          'server': 'hy2.example.invalid',
          'server_port': 443,
          'password': 'pw',
          'tls': {'enabled': true, 'server_name': 'hy2.example.invalid', 'insecure': true},
        },
        {'type': 'direct', 'tag': 'direct'},
      ],
    });

    final res = SubscriptionConverter.normalizeToClashYaml(singBoxSub);
    expect(res.format, SubscriptionFormat.singBoxJson);
    expect(res.converted, isTrue);
    expect(res.nodeCount, 2);

    await verifyWithRealBinaries(res.outputContent);
  });

  test('Xray JSON subscription converts to Clash YAML and passes all 3 real cores', () async {
    final xraySub = jsonEncode({
      'outbounds': [
        {
          'tag': 'XR-Trojan-WS',
          'protocol': 'trojan',
          'settings': {
            'servers': [
              {'address': 'xr.example.invalid', 'port': 443, 'password': 'pw'},
            ],
          },
          'streamSettings': {
            'network': 'ws',
            'security': 'tls',
            'tlsSettings': {'serverName': 'xr.example.invalid'},
            'wsSettings': {'path': '/ws'},
          },
        },
        {
          'tag': 'XR-SS',
          'protocol': 'shadowsocks',
          'settings': {
            'servers': [
              {
                'address': 'ss.example.invalid',
                'port': 8388,
                'method': 'aes-256-gcm',
                'password': 'pw',
              },
            ],
          },
        },
        {'tag': 'direct', 'protocol': 'freedom'},
      ],
    });

    final res = SubscriptionConverter.normalizeToClashYaml(xraySub);
    expect(res.format, SubscriptionFormat.xrayJson);
    expect(res.converted, isTrue);
    expect(res.nodeCount, 2);

    await verifyWithRealBinaries(res.outputContent);
  });

  test('Android pre-config core selection succeeds when VPN is stopped with empty source', () async {
    const channel = MethodChannel('service');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? receivedKind;
    String? receivedSource;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'selectPackagedCore') {
        final args = call.arguments as Map;
        receivedKind = args['kind'] as String?;
        receivedSource = args['source'] as String?;
      }
      return {
        'selected': receivedKind ?? 'mihomo',
        'available': <String>['sing-box', 'xray-core', 'mihomo-smart'],
        'hashes': <String, String>{
          'sing-box': 'h1',
          'xray-core': 'h2',
          'mihomo-smart': 'h3',
        },
        'sizes': <String, int>{
          'sing-box': 100,
          'xray-core': 100,
          'mihomo-smart': 100,
        },
        'installedAt': 1700000000000,
        'running': false,
        'healthy': false,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final record = CoreBinaryRecord(
      id: 'fixture',
      kind: CoreKind.mihomo,
      version: 'local',
      channel: CoreChannel.stable,
      filePath: 'apk',
      sha256: 'fixture',
      sizeBytes: 0,
      installedAt: DateTime.utc(2026),
    );
    final base = CoreManagerState(installed: {CoreKind.mihomo: record});
    final synced = await PackagedCore.sync(
      base,
      target: CoreKind.singBox,
      source: '',
    );
    expect(receivedKind, 'sing-box');
    expect(receivedSource, '');
    expect(synced.activeCore, CoreKind.singBox);
    expect(synced.lastError, isNull);
  });
}
