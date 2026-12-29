import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;

import 'concord_controller.dart';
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

/// Outcome of an atomic desktop external-core config reload or idle check.
enum ExternalReloadOutcome {
  validatedIdle,
  reloaded,
  rolledBack,
  failedStopped,
}

/// Structured result of [ExternalCoreRunner.reloadConfig].
class ExternalReloadResult {
  final ExternalReloadOutcome outcome;
  final String? error;

  bool get success =>
      outcome == ExternalReloadOutcome.validatedIdle ||
      outcome == ExternalReloadOutcome.reloaded;

  const ExternalReloadResult(this.outcome, {this.error});
}

/// Manages lifecycle of external desktop CLI proxy cores (`sing-box`, `Xray-core`,
/// and standalone `Mihomo Smart` CLI) with strict whitelisted CLI arguments,
/// pre-flight config check, loopback readiness probing, bounded logs, and clean shutdown.
class ExternalCoreRunner {
  static const int maxLogLines = 200;

  Process? _process;
  CoreKind? _runningCore;
  int? _listenPort;
  String? _binaryPath;
  String? _configPath;
  String? _workDir;
  final List<String> _logs = [];

  bool get isRunning => _process != null;
  CoreKind? get runningCore => _runningCore;
  int? get listenPort => _listenPort;
  String? get activeConfigPath => _configPath;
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
        return ['-t', '-c', configPath];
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
        return ['run', '-c', configPath, '-d', workDir];
    }
  }

  /// Strip entire URLs (including subscription paths) and credential fields
  /// before retaining native process diagnostics in memory.
  static String redactDiagnostic(String line) => line
      .replaceAll(RegExp(r'[a-z][a-z0-9+.-]*://\S+', caseSensitive: false), '（链接已隐藏）')
      .replaceAll(RegExp(r'\S+:\S+@\S+'), '（认证已隐藏）')
      .replaceAll(
        RegExp(r'\b(?:user(?:name)?|pass(?:word)?|secret|token|uuid|authorization)\b[^\r\n]*',
          caseSensitive: false),
        '（敏感字段已隐藏）',
      );

  void _appendLog(String line) {
    final trimmed = line.trimRight();
    if (trimmed.isEmpty) return;
    _logs.add(redactDiagnostic(trimmed));
    if (_logs.length > maxLogLines) {
      _logs.removeRange(0, _logs.length - maxLogLines);
    }
  }

  // Both Concord and Standalone Mihomo Smart run inside their own isolated
  // work directory. Pre-seed bundled offline geo databases (geoip.metadb,
  // GeoSite.dat, ASN.mmdb) before preflight/launch so Concord/Smart never
  // block startup attempting unproxied GitHub downloads after Mihomo stops.
  Future<void> _ensureGeoAssets(
    String file,
    String workDir, {
    required CoreKind kind,
  }) async {
    final yaml = await File(file).exists()
        ? (await File(file).readAsString()).toUpperCase()
        : '';
    final seedAll = kind == CoreKind.concord;
    final assets = <String>[
      if (seedAll || yaml.contains('GEOIP')) 'geoip.metadb',
      if (seedAll || yaml.contains('GEOSITE')) 'GeoSite.dat',
      if (seedAll || yaml.contains('IP-ASN')) 'ASN.mmdb',
    ];
    if (assets.isEmpty) return;

    await Directory(workDir).create(recursive: true);
    // Candidate directories where VynBox may already hold user-updated geo files.
    final parentHome = p.dirname(p.dirname(workDir));
    final fallbackDirs = <String>[
      parentHome,
      p.join(Directory.current.path, 'assets', 'data'),
    ];

    for (final name in assets) {
      final dest = File(p.join(workDir, name));
      if (await dest.exists() && await dest.length() > 0) continue;

      var copied = false;
      for (final dir in fallbackDirs) {
        final candidate = File(p.join(dir, name));
        if (await candidate.exists() && await candidate.length() > 0) {
          final temp = File('${dest.path}.partial');
          await candidate.copy(temp.path);
          await temp.rename(dest.path);
          copied = true;
          break;
        }
      }
      if (copied) continue;

      try {
        final bytes = await rootBundle.load('assets/data/$name');
        final temp = File('${dest.path}.partial');
        await temp.writeAsBytes(
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
          flush: true,
        );
        await temp.rename(dest.path);
      } catch (_) {
        if (kind == CoreKind.mihomoSmart) {
          rethrow;
        }
      }
    }
  }

  String _recentLogTail({int maxLines = 4}) {
    if (_logs.isEmpty) return '';
    final start = _logs.length > maxLines ? _logs.length - maxLines : 0;
    return _logs.sublist(start).join(' | ');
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
    if ((kind == CoreKind.mihomoSmart || kind == CoreKind.concord) &&
        await File(configPath).exists()) {
      try {
        await _ensureGeoAssets(configPath, workDir, kind: kind);
      } catch (_) {
        return CorePreflightResult(
          valid: false,
          exitCode: -1,
          output: '${kind.displayName} 内置地理规则读取失败，请检查资源文件和可用空间。',
        );
      }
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
      output: redactDiagnostic(combined),
    );
  }

  /// Extracts the real error/fatal line from core precheck output while ignoring
  /// trailing bare `configuration file ... test failed` summary lines.
  static String extractDiagnosticSummary(String output) {
    final concord = ConcordPreflightReport.tryParse(output);
    if (concord != null) {
      if (!concord.valid && concord.error != null) return concord.error!;
      if (concord.warnings.isNotEmpty) {
        return concord.warnings.take(3).map((e) => e.format()).join(' | ');
      }
      if (concord.infos.isNotEmpty) {
        return concord.infos.take(2).map((e) => e.format()).join(' | ');
      }
    }
    final lines = output
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.isEmpty) return '';
    final errors = <String>[];
    String? summary;
    for (final line in lines) {
      final lower = line.toLowerCase();
      if (lower.contains('configuration file') && lower.contains('test failed')) {
        summary = line;
        continue;
      }
      if (lower.contains('error') ||
          lower.contains('fatal') ||
          lower.contains('panic') ||
          lower.contains('invalid') ||
          lower.contains('failed')) {
        if (!errors.contains(line) && errors.length < 3) {
          errors.add(line);
        }
      }
    }
    if (errors.isNotEmpty) return errors.join(' | ');
    return summary ?? lines.last;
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
    ConcordControllerClient? concordController,
    Future<void> Function()? beforeStop,
    Duration readyTimeout = const Duration(seconds: 12),
  }) async {
    _logs.clear();

    if (kind == CoreKind.concord || kind == CoreKind.mihomoSmart) {
      await _ensureGeoAssets(configPath, workDir, kind: kind);
    }

    final check = await validateConfigWithBinary(
      kind: kind,
      binaryPath: binaryPath,
      configPath: configPath,
      workDir: workDir,
    );
    if (!check.valid) {
      final detail = extractDiagnosticSummary(check.output);
      if (check.output.isNotEmpty) {
        for (final line in check.output.split('\n')) {
          _appendLog(line);
        }
      }
      throw StateError(
        '${kind.displayName} config pre-flight check failed (exit ${check.exitCode}, source: ${File(configPath).uri.pathSegments.last})'
        '${detail.isNotEmpty ? ': $detail' : ''}',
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
      throw StateError('端口 $expectedListenPort 已被占用，请更换端口或先停止冲突进程。');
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
    _binaryPath = binaryPath;
    _configPath = configPath;
    _workDir = workDir;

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
          _binaryPath = null;
          _configPath = null;
          _workDir = null;
        }
      }),
    );

    final deadline = DateTime.now().add(readyTimeout);
    var tcpOpened = false;
    String? lastApiError;
    while (DateTime.now().isBefore(deadline)) {
      if (exitedEarly) {
        final tail = _recentLogTail();
        throw StateError(
          '${kind.displayName} exited early (code $earlyCode)'
          '${tail.isNotEmpty ? ': $tail' : ''}',
        );
      }
      try {
        final sock = await Socket.connect(
          InternetAddress.loopbackIPv4,
          expectedListenPort,
          timeout: const Duration(milliseconds: 300),
        );
        sock.destroy();
        tcpOpened = true;

        // Independent Concord readiness check: verify Concord's Clash REST
        // controller responds on /version with Bearer auth before declaring
        // Concord ready.
        if (kind == CoreKind.concord && concordController != null) {
          try {
            await concordController.getVersion();
          } catch (e) {
            lastApiError = e.toString();
            await Future<void>.delayed(const Duration(milliseconds: 200));
            continue;
          }
        }

        await Future<void>.delayed(const Duration(milliseconds: 150));
        if (exitedEarly || _process != proc) {
          final tail = _recentLogTail();
          throw StateError(
            '${kind.displayName} 未能保持运行（code $earlyCode）'
            '${tail.isNotEmpty ? '：$tail' : ''}',
          );
        }
        return;
      } catch (e) {
        if (e is StateError) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
    }

    await stop();
    final tail = _recentLogTail();
    final reason = tcpOpened && lastApiError != null
        ? '${kind.displayName} opened port $expectedListenPort but REST API failed readiness check: $lastApiError'
        : '${kind.displayName} did not open port $expectedListenPort within ${readyTimeout.inSeconds}s.';
    throw StateError(tail.isNotEmpty ? '$reason Logs: $tail' : reason);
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
      _binaryPath = null;
      _configPath = null;
      _workDir = null;
    }
  }

  /// Atomically validates [newContent] and reloads [kind] ONLY if it is
  /// currently running. When idle, validates via a temporary sibling file and
  /// commits [newContent] to [configPath] without launching a process.
  /// When running, if launching the new config fails after stopping the old
  /// process, restores [configPath] and restarts the previous process; if
  /// recovery also fails, stops fail-closed and reports [ExternalReloadOutcome.failedStopped].
  Future<ExternalReloadResult> reloadConfig({
    required CoreKind kind,
    required String binaryPath,
    required String configPath,
    required String workDir,
    required int expectedListenPort,
    required String newContent,
    Future<void> Function()? beforeStop,
    Duration readyTimeout = const Duration(seconds: 8),
  }) async {
    final wasRunning = isRunning && _runningCore == kind;
    final prevBinary = _binaryPath;
    final prevConfigPath = _configPath;
    final prevWorkDir = _workDir;
    final prevPort = _listenPort;

    final targetFile = File(configPath);
    final existedBefore = await targetFile.exists();
    final prevContent = existedBefore ? await targetFile.readAsString() : null;

    await Directory(workDir).create(recursive: true);
    final stagePath =
        '$configPath.vynbox.${DateTime.now().microsecondsSinceEpoch}.tmp';
    final stageFile = File(stagePath);
    try {
      await stageFile.writeAsString(newContent, flush: true);
      final check = await validateConfigWithBinary(
        kind: kind,
        binaryPath: binaryPath,
        configPath: stagePath,
        workDir: workDir,
      );
      if (!check.valid) {
        final detail = extractDiagnosticSummary(check.output);
        return ExternalReloadResult(
          ExternalReloadOutcome.rolledBack,
          error:
              '${kind.displayName} 配置预检失败（exit ${check.exitCode}，来源：${File(configPath).uri.pathSegments.last}）'
              '${detail.isNotEmpty ? '：$detail' : ''}',
        );
      }
    } finally {
      if (await stageFile.exists()) {
        try {
          await stageFile.delete();
        } catch (_) {}
      }
    }

    await targetFile.writeAsString(newContent, flush: true);
    if (!wasRunning) {
      return const ExternalReloadResult(ExternalReloadOutcome.validatedIdle);
    }

    try {
      await start(
        kind: kind,
        binaryPath: binaryPath,
        configPath: configPath,
        workDir: workDir,
        expectedListenPort: expectedListenPort,
        beforeStop: beforeStop,
        readyTimeout: readyTimeout,
      );
      return const ExternalReloadResult(ExternalReloadOutcome.reloaded);
    } catch (e) {
      if (existedBefore && prevContent != null) {
        await targetFile.writeAsString(prevContent, flush: true);
      } else if (!existedBefore && await targetFile.exists()) {
        await targetFile.delete();
      }
      if (isRunning && _runningCore == kind) {
        return ExternalReloadResult(
          ExternalReloadOutcome.rolledBack,
          error: '$e',
        );
      }
      try {
        await start(
          kind: kind,
          binaryPath: prevBinary ?? binaryPath,
          configPath: prevConfigPath ?? configPath,
          workDir: prevWorkDir ?? workDir,
          expectedListenPort: prevPort ?? expectedListenPort,
          readyTimeout: readyTimeout,
        );
        return ExternalReloadResult(
          ExternalReloadOutcome.rolledBack,
          error: '$e',
        );
      } catch (restoreErr) {
        await stop();
        return ExternalReloadResult(
          ExternalReloadOutcome.failedStopped,
          error: '重载失败（$e），原内核恢复失败（$restoreErr），代理已停止。',
        );
      }
    }
  }
}
