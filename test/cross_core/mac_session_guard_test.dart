import 'dart:io';

import 'package:bett_box/cores/core_types.dart';
import 'package:bett_box/features/cross_core/mac_session_guard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('Mac exposes the four pinned standalone backends (Smart, sing-box, Xray, Concord)', () {
    expect(
      MacSessionGuard.pins.keys,
      unorderedEquals([
        CoreKind.mihomoSmart,
        CoreKind.singBox,
        CoreKind.xray,
        CoreKind.concord,
      ]),
    );
    final exe = p.join('VynBox.app', 'Contents', 'MacOS', 'VynBox');
    for (final entry in MacSessionGuard.pins.entries) {
      expect(
        MacSessionGuard.binary(entry.key, exe),
        p.join(
          'VynBox.app',
          'Contents',
          'Resources',
          'cores',
          entry.value.fileName,
        ),
      );
      expect(entry.value.sha256.length, 2);
    }
    expect(
      () => MacSessionGuard.binary(CoreKind.mihomo, exe),
      throwsFormatException,
    );
  });
  test('only exact IPv4 loopback ownership is accepted', () {
    expect(
      MacSessionGuard.matches('p123\nn127.0.0.1:8030\n', 123, 8030),
      isTrue,
    );
    for (final record in [
      '',
      'p123\nn*:8030',
      'p123\nn127.0.0.1:8031',
      'p124\nn127.0.0.1:8030',
      'p123\nn127.0.0.1:8030\nn*:8030',
    ]) {
      expect(MacSessionGuard.matches(record, 123, 8030), isFalse);
    }
  });
  test('vm_stat uses host page size and rejects unknown output', () {
    for (final size in [4096, 16384]) {
      expect(
        MacSessionGuard.available(
          'Mach Virtual Memory Statistics: (page size of $size bytes)\nPages free: 65536.\nPages inactive: 65536.\nPages wired down: 1234.',
        ),
        size ~/ 8,
      );
    }
    expect(MacSessionGuard.available('unknown'), 0);
  });
  test('Mac host verifies a live IPv4 listener and memory', () async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(socket.close);
    expect(await MacSessionGuard.ownsListener(pid, socket.port), isTrue);
    expect(await MacSessionGuard.availableMb(), greaterThan(0));
  }, skip: !Platform.isMacOS);
  test('optional file descriptor must be unique and numeric', () {
    for (final fd in ['f7', 'f7\nf8', 'f?', 'f']) {
      expect(
        MacSessionGuard.matches('p123\n$fd\nn127.0.0.1:8030', 123, 8030),
        fd == 'f7',
      );
    }
  });
  test('Mac child stops when its private control pipe closes', () async {
    final child = await MacSessionGuard.launch('/bin/sleep', [
      '60',
    ], Directory.systemTemp.path);
    addTearDown(() {
      child.kill();
    });
    await child.stdin.close();
    expect(await child.exitCode.timeout(const Duration(seconds: 5)), isNot(0));
  }, skip: !Platform.isMacOS);
}
