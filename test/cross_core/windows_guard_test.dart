import 'dart:convert';
import 'dart:io';

import 'package:bett_box/features/cross_core/windows_guard.dart';
import 'package:flutter_test/flutter_test.dart';

/// Uses only loopback. Each process remains alive until the job closes.
Future<(Process, List<int>)> _start(String addresses) async {
  final script =
      '''
    \$ErrorActionPreference='Stop'
    \$listeners = foreach (\$address in '$addresses'.Split(',')) {
      \$listener=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Parse(\$address),0)
      \$listener.Start()
      \$listener
    }
    [Console]::WriteLine((\$listeners.LocalEndpoint.Port -join ','))
    Start-Sleep -Seconds 25
  ''';
  final child = await Process.start('powershell.exe', [
    '-NoProfile',
    '-NonInteractive',
    '-Command',
    script,
  ]);
  addTearDown(() {
    child.kill();
  });
  final line = await child.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .first
      .timeout(const Duration(seconds: 8));
  return (child, line.split(',').map(int.parse).toList());
}

void main() {
  group('WindowsGuard', () {
    test('validates memory and refuses self, invalid PID, and closed job', () {
      expect(WindowsGuard.availableMb(), greaterThan(0));
      final guard = WindowsGuard();
      addTearDown(guard.close);
      expect(() => guard.attach(0), throwsFormatException);
      expect(() => guard.attach(pid), throwsFormatException);
      guard.close();
      expect(() => guard.attach(pid), throwsFormatException);
    });

    test('checks TCP owner and closes every attached worker', () async {
      final guard = WindowsGuard();
      addTearDown(guard.close);
      final (a, first) = await _start('127.0.0.1');
      final (b, second) = await _start('127.0.0.1');
      guard.attach(a.pid);
      guard.attach(b.pid);
      expect(WindowsGuard.ownsListener(a.pid, first.single), isTrue);
      expect(WindowsGuard.ownsListener(b.pid, first.single), isFalse);
      expect(WindowsGuard.ownsListener(a.pid, second.single), isFalse);
      expect(WindowsGuard.ownsListener(b.pid, second.single), isTrue);
      guard.close();
      guard.close();
      await Future.wait([a.exitCode, b.exitCode])
          .timeout(const Duration(seconds: 4));
      expect(WindowsGuard.ownsListener(a.pid, first.single), isFalse);
      expect(WindowsGuard.ownsListener(b.pid, second.single), isFalse);
    });

    test('rejects IPv6 and extra listeners', () async {
      final guard = WindowsGuard();
      addTearDown(guard.close);
      final (child, ports) = await _start('127.0.0.1,::1');
      guard.attach(child.pid);
      expect(ports, hasLength(2));
      for (final port in ports) {
        expect(WindowsGuard.ownsListener(child.pid, port), isFalse);
      }
    });
  }, skip: !Platform.isWindows);
}
