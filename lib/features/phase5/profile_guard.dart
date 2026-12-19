import 'dart:io';
import 'dart:convert';

/// Profile key for private routes, independent of the UI.
const privateRoutesKey = 'x-vynbox-private-routes';

Future<bool> hasPrivateRoutes(String path) async {
  final file = File(path);
  if (!await file.exists()) return false;
  final lines = file
      .openRead()
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter());
  return lines.any((s) => s.contains(privateRoutesKey));
}

Future<void> guardProfileRefresh(String path) async {
  if (await hasPrivateRoutes(path)) {
    throw const FormatException('订阅包含私人代理，请备份后在旧版停用关联链再更新，以免当前出口丢失。');
  }
}

/// Check the exact content being transferred or used in another subscription.
void guardPrivateSource(String source) {
  if (source.contains(privateRoutesKey)) {
    throw const FormatException('来源包含私人代理，已阻止合并或远程备份。');
  }
}
