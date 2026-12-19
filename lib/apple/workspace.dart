import 'dart:async';

import 'package:bett_box/features/phase5/proxy_import.dart';

import 'package:bett_box/features/phase5/static_isp_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'library.dart';

part 'import.dart';

class AppleWorkspace extends StatelessWidget {
  final AppleVault vault;
  const AppleWorkspace({super.key, this.vault = const AppleVault()});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'VynBox',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: const Color(0xff146360)),
    darkTheme: ThemeData(
      colorSchemeSeed: const Color(0xff56c8ba),
      brightness: Brightness.dark,
    ),
    home: _Workspace(vault),
  );
}

class _Workspace extends StatefulWidget {
  final AppleVault vault;
  const _Workspace(this.vault);
  @override
  State<_Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<_Workspace> {
  AppleLibrary? library;
  bool busy = false, failed = false;
  String notice = '本地编辑模式 · VPN 未开放';

  @override
  void initState() {
    super.initState();
    unawaited(load());
    unawaited(checkStatus());
  }

  Future<void> checkStatus() async {
    try {
      final status = await const MethodChannel('vynbox/network-extension')
          .invokeMapMethod<String, dynamic>('status');
      if (mounted && status?['status'] == 'unavailable') {
        setState(() => notice = '仅本地编辑 · 尚无已验证的 VPN 内核');
      }
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  Future<void> load() async {
    setState(() => failed = false);
    try {
      final data = await widget.vault.load();
      if (mounted) setState(() => library = data);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> save(AppleLibrary next) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await widget.vault.save(next);
      if (!mounted) return;
      setState(() => library = next);
      notify('已保存到本机');
    } on FormatException catch (e) {
      if (mounted) notify(e.source == null ? e.message : '请检查输入。');
    } catch (_) {
      if (mounted) notify('无法加密或写入，原资源库未更改。');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void notify(String message) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<bool> confirm(String message) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确认'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> remove(String id) async {
    final links = library!.plans.where((plan) => plan.hops.contains(id));
    if (links.isNotEmpty) {
      notify('旧版草稿仍引用此节点，已保留：${links.map((r) => r.name).join('、')}');
      return;
    }
    if (await confirm('从本机删除此项？') && mounted) {
      await save(library!.remove(id));
    }
  }

  Future<void> add() async {
    if (busy) return;
    final batch = await showDialog<List<StaticIspEntry>>(
      context: context,
      builder: (_) => const _Import(),
    );
    if (batch == null || !mounted) return;
    await save(library!.add(batch));
  }

  Widget nodes() {
    final data = library;
    if (data == null) {
      return Center(
        child: failed
            ? TextButton(onPressed: load, child: const Text('无法读取本地节点，点此重试'))
            : const CircularProgressIndicator(),
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: FilledButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('添加节点'),
                onPressed: add,
              ),
            ),
            if (data.entries.isEmpty) const Text('粘贴链接，预览后保存'),
            Expanded(
              child: ListView.builder(
                itemCount: data.entries.length,
                itemBuilder: (_, i) {
                  final entry = data.entries[i];
                  return Card(
                    child: ListTile(
                      title: Text(
                        entry.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(_description(entry)),
                      trailing: IconButton(
                        tooltip: '删除',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => remove(entry.id),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyI, meta: true): () {
          if (library != null) unawaited(add());
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('VynBox · 节点管理'),
            bottom: busy
                ? const PreferredSize(
                    preferredSize: Size.fromHeight(4),
                    child: LinearProgressIndicator(),
                  )
                : null,
          ),
          body: SafeArea(
            child: AbsorbPointer(absorbing: busy, child: nodes()),
          ),
          bottomNavigationBar: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                notice,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _description(StaticIspEntry entry) =>
    '${entry.protocol.toUpperCase()} · ${entry.server}:${entry.port}\n${entry.maskedSecret}';
