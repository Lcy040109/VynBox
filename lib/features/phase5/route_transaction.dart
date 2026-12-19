import 'dart:io';

import 'resource_vault.dart';

/// Compare before replacing so a concurrent subscription refresh cannot be lost.
class RouteTransaction {
  static bool _busy = false;
  static Future<void> apply({
    required File file,
    required String original,
    required String candidate,
    required Future<void> Function(String) validate,
    required Future<void> Function() reload,
    required Future<void> Function() verify,
    required Future<void> Function() commit,
    required bool Function() current,
  }) async {
    if (_busy) throw const FormatException('另一个配置正在应用。');
    _busy = true;
    try {
      await validate(candidate);
      final backup = File('${file.path}.vynbox.rollback');
      await backup.writeAsString(
        await ResourceVault.seal(original),
        flush: true,
      );
      if (!current()) throw const FormatException('订阅或内核已经切换。');
      _replace(file, original, candidate);
      try {
        await reload();
        if (!current()) throw const FormatException('应用期间切换了订阅或内核。');
        await verify();
        if (!current() || file.readAsStringSync() != candidate) {
          throw const FormatException('验证期间配置已变化。');
        }
        await commit();
      } catch (_) {
        try {
          _replace(
            file,
            candidate,
            await ResourceVault.open(await backup.readAsString()),
          );
          if (!current()) {
            throw const FormatException('订阅或内核切换，运行状态未确认。');
          }
          await reload();
        } catch (_) {
          throw const FormatException('恢复失败，请停止代理并核对订阅与加密快照。');
        }
        throw const FormatException('重载或出口验证失败，已恢复原配置。');
      }
    } finally {
      _busy = false;
    }
  }

  static void _replace(File file, String expected, String value) {
    if (file.readAsStringSync() != expected) {
      throw const FormatException('订阅已更新，请刷新后重试。');
    }
    final tmp = File('${file.path}.route.tmp');
    tmp.writeAsStringSync(value, flush: true);
    tmp.renameSync(file.path);
  }
}
