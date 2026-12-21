import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/features/cross_core/session.dart';
import 'package:bett_box/features/cross_core/mac_session_guard.dart';
import 'package:bett_box/models/models.dart';
import 'package:bett_box/providers/providers.dart';
import 'package:file_picker/file_picker.dart' show FilePicker;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

/// Reuse the Windows session for the concrete front selected in Bettbox.
/// A group or an unavailable front must never turn into a direct session.
Future<void> openNodeSession(
  BuildContext context,
  ProxyNode front,
  ProxyNode exit,
) async {
  final nodes = [
    for (final node in [front, exit])
      {...node.proxy, 'port': int.tryParse(node.proxy['port'].toString())},
  ];
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ExpertSession(nodes: nodes),
  );
}

List<CoreKind> _defaults(int length) => [
  CoreKind.mihomoSmart,
  CoreKind.singBox,
  if (length == 3) CoreKind.xray,
];

class _ExpertSession extends ConsumerStatefulWidget {
  final List<Map<String, dynamic>> nodes;
  const _ExpertSession({required this.nodes});
  @override
  ConsumerState<_ExpertSession> createState() => _ExpertSessionState();
}

class _ExpertSessionState extends ConsumerState<_ExpertSession> {
  late final kinds = _defaults(widget.nodes.length);
  String? folder, message;
  CrossSession? session;
  LocalEndpoint? endpoint;
  bool busy = false;
  static String? lastFolder;

  @override
  void initState() {
    super.initState();
    folder = lastFolder;
  }

  @override
  void dispose() {
    unawaited(session?.stop());
    super.dispose();
  }

  Future<void> chooseFolder() async {
    final selected = await FilePicker.pickDirectory(
      dialogTitle: '选择已解压的 Windows 配套内核文件夹',
    );
    if (mounted && selected != null && selected.isScheme('file')) {
      setState(() => lastFolder = folder = selected.toFilePath());
    }
  }

  Future<void> start() async {
    if (busy || session != null) return;
    final runner = CrossSession();
    setState(() {
      busy = true;
      session = runner;
      message = null;
    });
    try {
      if (ref.read(realTunEnableProvider) ||
          ref.read(runTimeProvider) != null) {
        throw const FormatException('请先停止主代理并关闭 TUN，避免重复接管。');
      }
      final installed = ref.read(coreManagerProvider).installed;
      final paths = <CoreKind, String>{};
      for (final kind in kinds) {
        if (Platform.isMacOS) continue;
        final file = crossBinaries[kind]!.$1;
        final existing = installed[kind];
        if (folder == null && existing?.sha256 == crossBinaries[kind]!.$2) {
          paths[kind] = existing!.filePath;
        } else {
          paths[kind] = p.join(
            folder ?? p.dirname(Platform.resolvedExecutable),
            file,
          );
        }
      }
      final local = await runner.start(kinds, widget.nodes, paths);
      if (!mounted || session != runner) {
        await runner.stop();
        return;
      }
      endpoint = local;
      message = '本机端口已就绪，尚未验证公网出口。';
      unawaited(
        runner.stopped.then((_) {
          if (mounted && session == runner) {
            setState(() {
              session = null;
              endpoint = null;
              message = runner.failure ?? '会话已停止。';
            });
          }
        }),
      );
    } catch (e) {
      await runner.stop();
      session = null;
      message = e is FormatException && e.source == null
          ? e.message
          : '无法启动跨内核会话。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> checkExit() async {
    final local = endpoint;
    if (local == null || busy) return;
    setState(() {
      busy = true;
      message = '正在通过当前链查询 GeoJS…';
    });
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..findProxy = (_) => 'PROXY ${local.credentials}@127.0.0.1:${local.port}';
    try {
      final ip = await _fetchExitIp(client)
          .timeout(const Duration(seconds: 15));
      if (endpoint == local) message = '本次查询出口 IP · $ip';
    } catch (_) {
      if (endpoint == local) message = '出口未验证，请检查各跳地址、认证和网络。未尝试直连。';
    } finally {
      client.close(force: true);
      if (mounted) setState(() => busy = false);
    }
  }

  Widget choice(int index) {
    final node = widget.nodes[index];
    final role = index == 0
        ? '前置'
        : index == kinds.length - 1
        ? '出口'
        : '中转';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$role · ${node['name']}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            DropdownButton<CoreKind>(
              value: kinds[index],
              isExpanded: true,
              items: [
                for (final kind
                    in (Platform.isMacOS
                        ? MacSessionGuard.pins.keys
                        : crossBinaries.keys))
                  DropdownMenuItem(value: kind, child: Text(kind.displayName)),
              ],
              onChanged: session != null || busy
                  ? null
                  : (k) => setState(() {
                      final other = kinds.indexOf(k!);
                      if (other != -1) kinds[other] = kinds[index];
                      kinds[index] = k;
                    }),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(runTimeProvider, (_, value) {
      if (value != null) unawaited(session?.stop());
    });
    ref.listen(realTunEnableProvider, (_, value) {
      if (value) unawaited(session?.stop());
    });
    final local = endpoint;
    return AlertDialog(
      title: Text(Platform.isMacOS ? '跨内核组合 · macOS 试用' : '跨内核组合 · Windows 试用'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '每跳使用一个独立内核。仅供应用手动连接本机 HTTP 代理，不接管系统流量。仅 TCP、IPv4 节点，不支持 UDP。关闭此窗口会停止整条链。',
              ),
              for (var i = 0; i < kinds.length; i++) choice(i),
              if (local == null) ...[
                if (!Platform.isMacOS)
                  OutlinedButton.icon(
                    onPressed: busy ? null : chooseFolder,
                    icon: const Icon(Icons.folder_open),
                    label: Text(folder == null ? '选择已解压的配套内核目录' : '更换内核目录'),
                  ),
                Text(
                  Platform.isMacOS
                      ? '仅使用应用内已校验的独立内核。'
                      : folder ?? '默认查找已安装内核和程序目录。普通 Mihomo 需独立命令行版。',
                ),
                const Text('本次组合不会写入订阅。启动时会在本机临时创建含认证的配置，进程就绪后清理。'),
              ] else ...[
                SelectableText('HTTP · 127.0.0.1:${local.port}  用户名 vyn'),
                TextButton.icon(
                  icon: const Icon(Icons.copy),
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: local.credentials.split(':').last),
                    );
                    if (mounted && endpoint == local) {
                      setState(() => message = '临时密码已复制，请勿分享剪贴板内容。');
                    }
                  },
                  label: const Text('复制会话密码'),
                ),
                OutlinedButton(
                  onPressed: busy ? null : checkExit,
                  child: const Text('通过当前链查询出口 IP · GeoJS'),
                ),
              ],
              if (busy) const LinearProgressIndicator(),
              if (message != null)
                Text(
                  message!,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            await session?.stop();
            if (context.mounted) Navigator.pop(context);
          },
          child: Text(session == null ? '关闭' : '停止并关闭'),
        ),
        if (local == null)
          FilledButton(
            onPressed: busy ? null : start,
            child: const Text('启动跨内核会话'),
          ),
      ],
    );
  }
}

Future<String> _fetchExitIp(HttpClient client) async {
  final req = await client.getUrl(Uri.https('get.geojs.io', '/v1/ip'));
  req.followRedirects = false;
  final res = await req.close().timeout(const Duration(seconds: 8));
  if (res.statusCode != 200) throw const FormatException('出口检测请求失败。');
  final bytes = await res
      .expand((chunk) => chunk)
      .take(65)
      .toList()
      .timeout(const Duration(seconds: 8));
  final ip = ascii.decode(bytes).trim();
  if (bytes.length >= 65 || InternetAddress.tryParse(ip) == null) {
    throw const FormatException('出口检测未返回有效 IP。');
  }
  return ip;
}
