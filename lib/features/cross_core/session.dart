import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:bett_box/cores/cores.dart';
import 'package:path/path.dart' as p;

import 'windows_guard.dart';
import 'mac_session_guard.dart';

part 'config.dart';

const _host = '127.0.0.1';

/// A separate CLI is required for Mihomo. The bundled IPC executable is
/// never re-used as a backend. These hashes scope the matrix to tested builds.
const crossBinaries = {
  CoreKind.mihomo: (
    'mihomo-windows-amd64-compatible.exe',
    'c9fd94ddd922bbf0151d046f3b3db4f4be02da9f8bfc32cf288acde0cd507f27',
  ),
  CoreKind.mihomoSmart: (
    'mihomo-smart-1348c4d.exe',
    '25a9078b1fb792c37885ecae1641f04eca6d77a5ea5beba1aabdfa7f97fdc29c',
  ),
  CoreKind.singBox: (
    'sing-box.exe',
    '3b05bed4dcbfcaf2cea3de786486d8bcc0354582b104a31db67c3a7c27ff9b2c',
  ),
  CoreKind.xray: (
    'xray.exe',
    '1ca7a2cf61ba2c5d20b21a80d405b57933939751081cb289f07bd8ddf7cc3185',
  ),
};

/// One interactive, non-persistent session. Stop the entire job on any loss.
class CrossSession {
  static CrossSession? _active;
  WindowsGuard? _guard;
  Directory? _dir;
  final _done = Completer<void>();
  final _children = <Process>[];
  final _endpoints = <LocalEndpoint>[];
  Timer? _monitor;
  bool _closing = false;
  bool _starting = false;
  String? failure;
  Future<void> get stopped => _done.future;
  List<LocalEndpoint> get endpoints => List.unmodifiable(_endpoints);
  List<int> get pids => [for (final proc in _children) proc.pid];

  static void validate(List<CoreKind> kinds, List<Map<String, dynamic>> nodes) {
    if (kinds.length != nodes.length ||
        kinds.length < 2 ||
        kinds.length > 3 ||
        kinds.toSet().length != kinds.length ||
        !kinds.every(crossBinaries.containsKey)) {
      throw const FormatException('请选择 2–3 个不同的受支持内核，每跳对应一个节点。');
    }
    final addresses = <(String, int)>{};
    for (final node in nodes) {
      _validateNode(node);
      if (!addresses.add((node['server'] as String, node['port'] as int))) {
        throw const FormatException('代理地址和端口重复，已阻止可能的环路。');
      }
    }
  }

  Future<LocalEndpoint> start(
    List<CoreKind> kinds,
    List<Map<String, dynamic>> nodes,
    Map<CoreKind, String> binaries,
  ) async {
    if (_active != null || _closing) {
      throw const FormatException('请先结束上一次跨内核会话。');
    }
    validate(kinds, nodes);
    _active = this;
    _starting = true;
    try {
      if (Platform.isMacOS) {
        if (await MacSessionGuard.availableMb() < 512) {
          throw const FormatException('Mac 可用内存不足或无法读取。');
        }
      } else {
        _guard = WindowsGuard();
      }
      _dir = await Directory.systemTemp.createTemp('vyn-session-');
      final verified = <CoreKind, String>{};
      for (final kind in kinds) {
        if (Platform.isMacOS) {
          final path = MacSessionGuard.binary(
            kind,
            Platform.resolvedExecutable,
          );
          final hash = await CoreManager.computeFileSha256(path);
          if (!MacSessionGuard.pins[kind]!.sha256.contains(hash)) {
            throw FormatException('${kind.displayName} 内置文件校验失败。');
          }
          verified[kind] = path;
          continue;
        }
        final file = binaries[kind];
        if (file == null || !await File(file).exists()) {
          throw FormatException('${kind.displayName} 未安装，请选择本版配套内核目录。');
        }
        final copy = await File(file)
            .copy(p.join(_dir!.path, '${kind.id}.exe'));
        if (await CoreManager.computeFileSha256(copy.path) !=
            crossBinaries[kind]!.$2) {
          throw FormatException('${kind.displayName} 未安装或版本不符，请选择本版配套内核目录。');
        }
        verified[kind] = copy.path;
      }
      final blocked = nodes.map((n) => n['port'] as int).toSet();
      for (var i = 0; i < kinds.length; i++) {
        _checkAlive();
        final endpoint = await _reserve(blocked);
        final kind = kinds[i];
        final contents = _config(
          kind,
          nodes[i],
          endpoint,
          _endpoints.lastOrNull,
        );
        _endpoints.add(endpoint);
        await _launch(kind, verified[kind]!, contents, endpoint);
      }
      _checkAlive();
      _monitor = Timer.periodic(const Duration(seconds: 2), (_) => _watch());
      return _endpoints.last;
    } catch (e) {
      _closing = true;
      if (e is FormatException && e.source == null) rethrow;
      throw const FormatException('无法创建隔离进程或临时配置，请检查内存和内核目录。');
    } finally {
      _starting = false;
      if (_closing) await _shutdown();
    }
  }

  Future<LocalEndpoint> _reserve(Set<int> blocked) async {
    for (var i = 0; i < 8; i++) {
      final s = await ServerSocket.bind(_host, 0);
      final port = s.port;
      await s.close();
      if (blocked.add(port)) return LocalEndpoint(port);
    }
    throw const FormatException('无法分配不冲突的本地端口。');
  }

  void _checkAlive() {
    if (_closing) throw FormatException(failure ?? '会话已结束。');
  }

  Future<void> _launch(
    CoreKind kind,
    String binary,
    String contents,
    LocalEndpoint endpoint,
  ) async {
    final work = await Directory(p.join(_dir!.path, kind.id)).create();
    final config = File(
      p.join(work.path, kind.isMihomoFamily ? 'config.yaml' : 'config.json'),
    );
    try {
      await config.writeAsString(contents, flush: true);
      final check = await ExternalCoreRunner().validateConfigWithBinary(
        kind: kind,
        binaryPath: binary,
        configPath: config.path,
        workDir: work.path,
      );
      if (!check.valid) {
        throw FormatException(
          '${kind.displayName} 原生预检未通过（退出码 ${check.exitCode}），请检查节点类型及认证。',
        );
      }
      _checkAlive();
      final args = ExternalCoreRunner.buildRunArgs(
        kind: kind,
        configPath: config.path,
        workDir: work.path,
      );
      final proc = Platform.isMacOS
          ? await MacSessionGuard.launch(binary, args, work.path)
          : await Process.start(binary, args, workingDirectory: work.path);
      _children.add(proc);
      unawaited(proc.stdout.drain<void>());
      unawaited(proc.stderr.drain<void>());
      _guard?.attach(proc.pid);
      unawaited(
        proc.exitCode.then((_) => _fail('${kind.displayName} 意外退出，已停止整条链。')),
      );
      final deadline = DateTime.now().add(const Duration(seconds: 8));
      while (DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        _checkAlive();
        if (await _owns(proc.pid, endpoint.port)) {
          _checkAlive();
          return;
        }
      }
      throw FormatException('${kind.displayName} 本机端口冲突或监听异常。');
    } finally {
      if (await config.exists()) await config.delete();
    }
  }

  Future<bool> _owns(int pid, int port) async => Platform.isMacOS
      ? MacSessionGuard.ownsListener(pid, port)
      : WindowsGuard.ownsListener(pid, port);

  bool _checking = false;
  Future<void> _watch() async {
    if (_checking || _closing) return;
    _checking = true;
    try {
      final mb = Platform.isMacOS
          ? await MacSessionGuard.availableMb()
          : WindowsGuard.availableMb();
      if (mb < 192) {
        _fail('内存不足，已停止跨内核会话。');
        return;
      }
      for (var i = 0; i < _children.length; i++) {
        if (!await _owns(_children[i].pid, _endpoints[i].port)) {
          _fail('内核监听异常，已停止跨内核会话。');
          return;
        }
      }
    } catch (_) {
      _fail('无法核对本机运行状态，已停止跨内核会话。');
    } finally {
      _checking = false;
    }
  }

  void _fail(String message) {
    if (_closing) return;
    failure = message;
    unawaited(stop());
  }

  Future<void> stop() {
    if (!_closing) {
      _closing = true;
      if (!_starting) unawaited(_shutdown());
    }
    return stopped;
  }

  Future<void> _shutdown() async {
    _monitor?.cancel();
    try {
      try {
        _guard?.close();
      } catch (_) {
        failure = '退出保护组关闭异常，已尝试逐个停止内核。';
      }
      for (final proc in _children) {
        if (Platform.isMacOS) unawaited(proc.stdin.close());
        proc.kill();
      }
      await Future.wait(_children.map((p) => p.exitCode))
          .timeout(const Duration(seconds: 4));
    } catch (_) {
      failure = '后端退出未确认，请检查任务管理器。';
    } finally {
      try {
        if (_dir != null) await _dir!.delete(recursive: true);
      } catch (_) {
        failure = '临时目录清理失败，请检查本机临时文件。';
      }
      if (_active == this) _active = null;
      _done.complete();
    }
  }
}
