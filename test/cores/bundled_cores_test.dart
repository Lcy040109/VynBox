import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

List<int> _pe(String tag) {
  final bytes = <int>[0x4D, 0x5A, 0x90, 0x00, ...tag.codeUnits];
  while (bytes.length < 128) {
    bytes.add(0x20);
  }
  return bytes;
}

String _sha(List<int> data) => sha256.convert(data).toString();

void main() {
  late Directory tmp;
  late File mihomo;
  late Directory cores;
  late Directory storage;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('vynbox_bundled_');
    mihomo = File(p.join(tmp.path, 'VynBoxCore.exe'))
      ..writeAsBytesSync(_pe('mihomo'));
    cores = Directory(p.join(tmp.path, 'cores'))..createSync();
    storage = Directory(p.join(tmp.path, 'state'));
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  CoreManager manager(List<BundledCorePin> pins) => CoreManager(
    storageRootDir: storage.path,
    bundledMihomoPath: mihomo.path,
    isAndroid: false,
    isWindowsOverride: true,
    bundledCorePins: pins,
  );

  BundledCorePin pin(CoreKind kind, String file, List<int> data) =>
      BundledCorePin(
        kind: kind,
        fileName: file,
        version: 'v-test',
        sha256: {_sha(data)},
      );

  test('pinned cores next to the app are installed without importing', () async {
    final sb = _pe('sing-box');
    final xr = _pe('xray');
    File(p.join(cores.path, 'sing-box.exe')).writeAsBytesSync(sb);
    File(p.join(cores.path, 'xray.exe')).writeAsBytesSync(xr);
    final mgr = manager([
      pin(CoreKind.singBox, 'sing-box.exe', sb),
      pin(CoreKind.xray, 'xray.exe', xr),
      pin(CoreKind.mihomoSmart, 'mihomo-smart.exe', _pe('absent')),
    ]);
    await mgr.initialize();

    final record = mgr.state.installed[CoreKind.singBox]!;
    expect(record.isBundled, isTrue);
    expect(record.sha256, _sha(sb));
    expect(p.equals(record.filePath, p.join(cores.path, 'sing-box.exe')), isTrue);
    expect(mgr.state.installed[CoreKind.xray]!.isBundled, isTrue);
    expect(mgr.state.installed.containsKey(CoreKind.mihomoSmart), isFalse);
    expect(mgr.state.activeCore, CoreKind.mihomo);
  });

  test('a replaced file in the install directory is never registered', () async {
    final sb = _pe('sing-box');
    File(p.join(cores.path, 'sing-box.exe')).writeAsBytesSync(_pe('tampered'));
    final mgr = manager([pin(CoreKind.singBox, 'sing-box.exe', sb)]);
    await mgr.initialize();
    expect(mgr.state.installed.containsKey(CoreKind.singBox), isFalse);
  });

  test('tampering after first start removes the bundled record', () async {
    final sb = _pe('sing-box');
    final file = File(p.join(cores.path, 'sing-box.exe'))..writeAsBytesSync(sb);
    final pins = [pin(CoreKind.singBox, 'sing-box.exe', sb)];
    await manager(pins).initialize();

    file.writeAsBytesSync([..._pe('sing-box-evil-build'), 0x90, 0x90]);
    final restarted = manager(pins);
    await restarted.initialize();
    expect(restarted.state.installed.containsKey(CoreKind.singBox), isFalse);
  });

  test('a user imported build of the same kind is kept', () async {
    final sb = _pe('sing-box');
    File(p.join(cores.path, 'sing-box.exe')).writeAsBytesSync(sb);
    final pins = [pin(CoreKind.singBox, 'sing-box.exe', sb)];
    final first = manager(pins);
    await first.initialize();

    final custom = File(p.join(tmp.path, 'custom-sing-box.exe'))
      ..writeAsBytesSync(_pe('custom-sing-box'));
    await first.importCoreBinary(
      kind: CoreKind.singBox,
      sourceFilePath: custom.path,
      versionLabel: 'custom',
    );

    final restarted = manager(pins);
    await restarted.initialize();
    final record = restarted.state.installed[CoreKind.singBox]!;
    expect(record.isBundled, isFalse);
    expect(record.version, 'custom');
  });

  test('shipped pins cover the official standalone Smart builds', () {
    expect(BundledCores.windows.map((e) => e.kind).toSet(), {
      CoreKind.mihomoSmart,
      CoreKind.singBox,
      CoreKind.xray,
      CoreKind.concord,
    });
    expect(BundledCores.macos.map((e) => e.kind).toSet(), {
      CoreKind.mihomoSmart,
      CoreKind.singBox,
      CoreKind.xray,
      CoreKind.concord,
    });
    expect(
      BundledCores.standaloneSmartDigests,
      contains('25a9078b1fb792c37885ecae1641f04eca6d77a5ea5beba1aabdfa7f97fdc29c'),
    );
    expect(
      BundledCores.defaultDir('/Applications/VynBox.app/Contents/MacOS/VynBoxCore', isMacOS: true),
      p.normalize('/Applications/VynBox.app/Contents/Resources/cores'),
    );
  });

  test('defaults activeCore to bundled Concord in v1.3.0, preserves it on cold restart, and honors explicit switch back to Mihomo', () async {
    final concord = _pe('concord-v0.1.1+3');
    File(p.join(cores.path, 'concord.exe')).writeAsBytesSync(concord);
    final pins = [pin(CoreKind.concord, 'concord.exe', concord)];

    // Fresh install defaults directly to Concord.
    final first = manager(pins);
    await first.initialize();
    expect(first.state.activeCore, CoreKind.concord);
    expect(first.state.lastError, isNull);

    // Cold restart keeps Concord active without falling back to Mihomo.
    final restarted = manager(pins);
    await restarted.initialize();
    expect(restarted.state.activeCore, CoreKind.concord);
    expect(restarted.state.lastError, isNull);

    // Explicit switch back to Mihomo persists across restart (does not re-migrate).
    final switched = await restarted.switchCore(CoreKind.mihomo);
    expect(switched.success, isTrue);
    expect(restarted.state.activeCore, CoreKind.mihomo);

    final afterExplicit = manager(pins);
    await afterExplicit.initialize();
    expect(afterExplicit.state.activeCore, CoreKind.mihomo);
  });
}
