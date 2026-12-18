import 'dart:convert';
import 'dart:io';
import 'package:bett_box/cores/cores.dart';
import 'package:flutter_test/flutter_test.dart';

const nodes = '''
proxies:
  - {name: A, type: http, server: 127.0.0.1, port: 8080}
  - {name: B, type: http, server: 127.0.0.1, port: 8081}
''';

void main() {
  for (final kind in [CoreKind.singBox, CoreKind.xray]) {
    final adapter = CoreRegistry.adapterFor(kind);
    final invalid = {
      'providers only': 'proxy-providers: {remote: {type: http}}\nrules: ["MATCH,Proxy"]',
      'unknown group': '${nodes}rules: ["MATCH,Unknown"]',
      'cycle': '${nodes}proxy-groups: [{name: G, type: select, proxies: [G]}]\nrules: ["MATCH,G"]',
      'unsupported rejection': '${nodes}rules: ["RULE-SET,private,REJECT", "MATCH,DIRECT"]',
      'open LAN': '${nodes}allow-lan: true\nauthentication: ["user:dummy"]',
      'quoted bad port': '${nodes}mixed-port: "oops"',
      'transport downgrade': 'proxies: [{name: V, type: vless, server: localhost, port: 443, uuid: dummy, network: ws, tls: true}]',
    };
    for (final entry in invalid.entries) {
      test('$kind blocks ${entry.key}', () {
        expect(adapter.checkConfigCompatibility(entry.value).compatible, isFalse);
      });
    }
    test('$kind resolves each nested group independently', () {
      const config = '''
${nodes}proxy-groups:
  - {name: one, type: select, proxies: [A]}
  - {name: two, type: select, proxies: [nested]}
  - {name: nested, type: select, proxies: [B]}
rules: ["DOMAIN,example.invalid,two","MATCH,one"]
''';
      final sb = kind == CoreKind.singBox;
      final result = sb ? UnifiedConfigAdapter.translateToSingBox(config) : UnifiedConfigAdapter.translateToXray(config);
      final output = jsonDecode(result.outputContent!);
      expect(output[sb ? 'route' : 'routing']['rules'][0][sb ? 'outbound' : 'outboundTag'], 'B');
    });
  }

  test('Xray refuses plaintext downgrade of TLS HTTP', () {
    expect(UnifiedConfigAdapter.translateToXray(nodes.replaceFirst('type: http','type: http, tls: true')).success,isFalse);
  });

  test('failed restoration never claims rollback', () async {
    final dir = await Directory.systemTemp.createTemp('phase4_restore');
    addTearDown(() => dir.delete(recursive:true));
    final file = File('${dir.path}/core.exe');
    await file.writeAsBytes([77,90,...List.filled(128,32)]);
    final mgr = CoreManager(storageRootDir:dir.path, bundledMihomoPath:file.path,isAndroid:false,isWindowsOverride:true);
    await mgr.initialize();
    await mgr.importCoreBinary(kind:CoreKind.singBox,sourceFilePath:file.path,versionLabel:'fixture');
    final missing = await mgr.switchCore(CoreKind.singBox,onApplyCore:(_,_)async{});
    expect(missing.success,isFalse);
    final result = await mgr.switchCore(CoreKind.singBox,activeProfileYaml:nodes,onApplyCore:(_,_)async=>throw StateError('failed'));
    expect(result.success,isFalse);
    expect(result.rolledBack,isFalse);
  });

  final exe=File(r'D:\tmp\islet-build-1218\phase4-probes\sing-box\sing-box-1.14.9-windows-amd64\sing-box.exe');
  test('occupied port cannot impersonate ready core', ()async{
    final dir=await Directory.systemTemp.createTemp('phase4_port');
    final runner=ExternalCoreRunner();
    final busy=await ServerSocket.bind(InternetAddress.loopbackIPv4,0);
    busy.listen((s)=>s.destroy());
    try{
      final cfg=File('${dir.path}/fixture.json');
      await cfg.writeAsString(UnifiedConfigAdapter.translateToSingBox(nodes,overrideMixedPort:busy.port).outputContent!);
      await expectLater(runner.start(kind:CoreKind.singBox,binaryPath:exe.path,configPath:cfg.path,workDir:dir.path,expectedListenPort:busy.port),throwsStateError);
    }finally{
      await runner.stop();
      await busy.close();
      await dir.delete(recursive:true);
    }
  },skip:!exe.existsSync());
}
