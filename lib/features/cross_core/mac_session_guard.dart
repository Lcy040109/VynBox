import 'dart:async';
import 'dart:io';

import 'package:bett_box/cores/bundled_cores.dart';
import 'package:bett_box/cores/core_types.dart';
import 'package:path/path.dart' as p;

/// Only the three standalone, pinned binaries in the Mac application bundle.
class MacSessionGuard {
  static final pins = {for (final pin in BundledCores.macos) pin.kind: pin};

  static String binary(CoreKind kind, String executable) {
    final pin = pins[kind];
    if (pin == null) throw const FormatException('此内核不支持 Mac 独立会话。');
    return p.join(
      BundledCores.defaultDir(executable, isMacOS: true),
      pin.fileName,
    );
  }

  static Future<String> _read(String tool, List<String> args) async {
    final proc = await Process.start(tool, args, environment: {'LC_ALL': 'C'});
    unawaited(proc.stderr.drain<void>());
    final output = proc.stdout.transform(const SystemEncoding().decoder).join();
    final timer = Timer(
      const Duration(seconds: 2),
      () => proc.kill(ProcessSignal.sigkill),
    );
    try {
      final text = await output;
      return await proc.exitCode == 0 ? text : '';
    } finally {
      timer.cancel();
    }
  }

  static int available(String stats) {
    final size = RegExp(r'page size of (\d+) bytes').firstMatch(stats);
    if (size == null) return 0;
    var pages = 0;
    for (final match in RegExp(
      r'^Pages (?:free|inactive|speculative):\s+(\d+)\.',
      multiLine: true,
    ).allMatches(stats)) {
      pages += int.parse(match[1]!);
    }
    return pages * int.parse(size[1]!) ~/ (1024 * 1024);
  }

  static Future<int> availableMb() async =>
      available(await _read('/usr/bin/vm_stat', []));

  static bool matches(String records, int pid, int port) {
    final lines = records.trim().split('\n');
    return (lines.length == 2 ||
            (lines.length == 3 && RegExp(r'^f[0-9]+$').hasMatch(lines[1]))) &&
        lines.first == 'p$pid' &&
        lines.last == 'n127.0.0.1:$port';
  }

  static Future<bool> ownsListener(int pid, int port) async {
    final records = await _read('/usr/sbin/lsof', [
      '-nP',
      '-a',
      '-p',
      '$pid',
      '-iTCP:$port',
      '-sTCP:LISTEN',
      '-Fpn',
    ]);
    return matches(records, pid, port);
  }

  // Use a private pipe from Dart. The observer retains its original parent
  // across exec and exits on EOF, including when the application crashes.
  static const _supervise = r'''
exec 3<&0
/bin/sh -c '
  while IFS= read -r line <&3; do :; done
  for signal in TERM KILL; do
    parent=$(/bin/ps -o ppid= -p "$$") || exit
    [ "$parent" -eq "$1" ] || exit
    kill -"$signal" "$1" || exit
    /bin/sleep 1
  done
' vynbox-watch "$$" 3<&3 >/dev/null 2>&1 &
exec 3<&-
exec "$@" </dev/null
''';

  static Future<Process> launch(String binary, List<String> args, String cwd) =>
      Process.start('/bin/sh', [
        '-c',
        _supervise,
        'vynbox',
        binary,
        ...args,
      ], workingDirectory: cwd);
}
