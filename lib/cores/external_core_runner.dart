import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'core_types.dart';

/// Result of running a core binary's built-in config pre-flight test command.
class CorePreflightResult {
  final bool valid;
  final int exitCode;
  final String output;

  const CorePreflightResult({
    required this.valid,
    required this.exitCode,
    required this.output,
  });
}

/// Manages lifecycle of external desktop CLI proxy cores (`sing-box`, `Xray-core`,
/// and standalone `Mihomo Smart` CLI) with strict whitelisted CLI arguments,
/// pre-flight config check, loopback readiness probing, bounded logs, and clean shutdown.
class ExternalCoreRunner {
  static const int maxLogLines = 200;

  Process? _process;
  CoreKind? _runningCore;
  int? _listenPort;
  final List<String> _logs = [];

  bool get isRunning => _process != null;
  CoreKind? get runningCore => _runningCore;
  int? get listenPort => _listenPort;
  int? get pid => _process?.pid;
  List<String> get logs => List.unmodifiable(_logs);

  /// Whitelisted pre-flight validation arguments per core (zero shell interpolation).
  static List<String> buildCheckArgs({
    required CoreKind kind,
    required String configPath,
    required String workDir,
  }) {
    switch (kind) {
      case CoreKind.singBox:
        return ['check', '-c', configPath];
      case CoreKind.xray:
        return ['run', '-test', '-c', configPath];
      case CoreKind.mihomo:
      case CoreKind.mihomoSmart:
        return ['-d', workDir, '-t', '-f', configPath];
      case CoreKind.concord:
        throw UnsupportedError(
          'Concord is experimental and not integrated in Phase 4.',
        );
    }
  }

  /// Whitelisted run arguments per core (zero shell interpolation).
  static List<String> buildRunArgs({
    required CoreKind kind,
    required String configPath,
    required String workDir,
  }) {
    switch (kind) {
      case CoreKind.singBox:
        return ['run', '-c', configPath];
      case CoreKind.xray:
        return ['run', '-c', configPath];
      case CoreKind.mihomo:
      case CoreKind.mihomoSmart:
        return ['-d', workDir, '-f', configPath];
      case CoreKind.concord:
        throw UnsupportedError(
          'Concord is experimental and not integrated in Phase 4.',
        );
    }
  }

  void _appendLog(String line) {
    final trimmed = line.trimRight();
    if (trimmed.isEmpty) return;
    _logs.add(trimmed);
    if (_logs.length > maxLogLines) {
      _logs.removeRange(0, _logs.length - maxLogLines);
    }
  }

  /// Runs the target core binary's native config verification command before launch.
  Future<CorePreflightResult> validateConfigWithBinary({
    required CoreKind kind,
    required String binaryPath,
    required String configPath,
    required String workDir,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (!await File(binaryPath).exists()) {
      return CorePreflightResult(
        valid: false,
        exitCode: -1,
        output: 'Core binary not found: $binaryPath',
      );
    }
    final args = buildCheckArgs(
      kind: kind,
      configPath: configPath,
      workDir: workDir,
    );
    final proc = await Process.start(
      binaryPath,
      args,
      workingDirectory: workDir,
    );
    final outBuf = StringBuffer();
    final errBuf = StringBuffer();
    final outSub = proc.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(outBuf.write, onError: (_) {});
    final errSub = proc.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(errBuf.write, onError: (_) {});

    int exitCode;
    try {
      exitCode = await proc.exitCode.timeout(timeout);
    } on TimeoutException {
      proc.kill(ProcessSignal.sigkill);
      await outSub.cancel();
      await errSub.cancel();
      return CorePreflightResult(
        valid: false,
        exitCode: -1,
        output:
            '${kind.displayName} config check timed out after ${timeout.inSeconds}s',
      );
    }
    await outSub.cancel();
    await errSub.cancel();
    final combined = '$outBuf\n$errBuf'.trim();
    return CorePreflightResult(
      valid: exitCode == 0,
      exitCode: exitCode,
      output: combined,
    );
  }

  /// Validates config, stops any prior external core, starts the target core,
  /// and waits for [expectedListenPort] to accept TCP connections on loopback.
  /// If startup fails, cleans up the process before throwing (zero orphan processes).
  Future<void> start({
    required CoreKind kind,
    required String binaryPath,
    required String configPath,
    required String workDir,
    required int expectedListenPort,
    Future<void> Function()? beforeStop,
    Duration readyTimeout = const Duration(seconds: 8),
  }) async {
    _logs.clear();

    final check = await validateConfigWithBinary(
      kind: kind,
      binaryPath: binaryPath,
      configPath: configPath,
      workDir: workDir,
    );
    if (!check.valid) {
      throw StateError(
        '${kind.displayName} config pre-flight check failed (exit ${check.exitCode})',
      );
    }

    await beforeStop?.call();
    await stop();
    try {
      final test = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        expectedListenPort,
      );
      await test.close();
    } on SocketException {
      throw StateError('端口 $expectedListenPort 已被占用，请更换端口。');
    }
    final args = buildRunArgs(
      kind: kind,
      configPath: configPath,
      workDir: workDir,
    );
    final proc = await Process.start(
      binaryPath,
      args,
      workingDirectory: workDir,
    );
    _process = proc;
    _runningCore = kind;
    _listenPort = expectedListenPort;

    proc.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(_appendLog, onError: (_) {});
    proc.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(_appendLog, onError: (_) {});

    var exitedEarly = false;
    int? earlyCode;
    unawaited(
      proc.exitCode.then((code) {
        if (_process == proc) {
          exitedEarly = true;
          earlyCode = code;
          _process = null;
          _runningCore = null;
          _listenPort = null;
        }
      }),
    );

    final deadline = DateTime.now().add(readyTimeout);
    while (DateTime.now().isBefore(deadline)) {
      if (exitedEarly) {
        throw StateError('${kind.displayName} exited early (code $earlyCode)');
      }
      try {
        final sock = await Socket.connect(
          InternetAddress.loopbackIPv4,
          expectedListenPort,
          timeout: const Duration(milliseconds: 300),
        );
        sock.destroy();
        await Future<void>.delayed(const Duration(milliseconds: 150));
        if (exitedEarly || _process != proc) throw StateError('内核未能保持运行。');
        return;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
    }

    await stop();
    throw StateError(
      '${kind.displayName} did not open port $expectedListenPort within ${readyTimeout.inSeconds}s.',
    );
  }

  /// Gracefully kills any running external CLI core process and waits for exit.
  Future<void> stop() async {
    final proc = _process;
    if (proc == null) return;
    proc.kill();
    try {
      await proc.exitCode.timeout(const Duration(seconds: 3));
    } on TimeoutException {
      proc.kill(ProcessSignal.sigkill);
      await proc.exitCode.timeout(const Duration(seconds: 3));
    }
    if (_process == proc) {
      _process = null;
      _runningCore = null;
      _listenPort = null;
    }
  }
}
