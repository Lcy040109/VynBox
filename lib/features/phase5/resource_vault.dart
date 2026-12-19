import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:win32/win32.dart';

/// User-scoped encryption, deliberately unavailable without OS protection.
abstract final class ResourceVault {
  static const _channel = MethodChannel('vynbox/resource-vault');
  static const _prefix = 'vynbox-vault-1:';

  static Uint8List _payload(String raw) {
    if (!raw.startsWith(_prefix)) throw const FormatException('资源库格式无效。');
    try {
      return base64Decode(raw.substring(_prefix.length));
    } on FormatException {
      throw const FormatException('资源库密文损坏。');
    }
  }

  static Future<String> seal(String text) async {
    final bytes = await _transform(utf8.encode(text), seal: true);
    return _prefix + base64Encode(bytes);
  }

  static Future<String> open(String text) async {
    return utf8.decode(await _transform(_payload(text), seal: false));
  }

  static String openWindows(String text) {
    if (!Platform.isWindows) throw UnsupportedError('此平台请使用异步读取。');
    return utf8.decode(_dpapi(_payload(text), seal: false));
  }

  static Future<Uint8List> _transform(
    Uint8List data, {
    required bool seal,
  }) async {
    if (Platform.isWindows) return _dpapi(data, seal: seal);
    if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
      final result = await _channel.invokeMethod<Uint8List>(
        seal ? 'seal' : 'open',
        data,
      );
      if (result != null) return result;
    }
    throw UnsupportedError('当前平台无法使用凭据保护，已停止读写。');
  }

  static Uint8List _dpapi(Uint8List data, {required bool seal}) {
    const noUi = 0x1;
    final input = calloc<CRYPT_INTEGER_BLOB>();
    final output = calloc<CRYPT_INTEGER_BLOB>();
    final bytes = calloc<Uint8>(data.length);
    try {
      bytes.asTypedList(data.length).setAll(0, data);
      input.ref.cbData = data.length;
      input.ref.pbData = bytes;
      final result = seal
          ? CryptProtectData(input, null, null, null, noUi, output)
          : CryptUnprotectData(input, null, null, null, noUi, output);
      if (!result.value) throw const FormatException('凭据保护失败，请检查系统账户及资源库完整性。');
      return Uint8List.fromList(
        output.ref.pbData.asTypedList(output.ref.cbData),
      );
    } finally {
      if (output.ref.pbData != nullptr) {
        final size = output.ref.cbData;
        output.ref.pbData.asTypedList(size).fillRange(0, size, 0);
        LocalFree(HLOCAL(output.ref.pbData));
      }
      bytes.asTypedList(data.length).fillRange(0, data.length, 0);
      calloc.free(bytes);
      calloc.free(input);
      calloc.free(output);
    }
  }
}
