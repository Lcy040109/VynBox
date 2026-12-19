import 'dart:async';
import 'dart:math';

import 'package:bett_box/features/phase5/proxy_import.dart';
import 'package:bett_box/features/phase5/route_plan.dart';
import 'package:bett_box/features/phase5/static_isp_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'library.dart';

part 'editor.dart';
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
  bool busy = false, failed = false, chains = false, dirty = false;
  final title = TextEditingController();
  String? planId;
  List<String> hops = [];
  String notice = '本地编辑模式 · VPN 未开放';

  @override
  void initState() {
    super.initState();
    unawaited(load());
    unawaited(checkStatus());
  }

  @override
  void dispose() {
    title.dispose();
    super.dispose();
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

  Future<void> save(AppleLibrary next, {bool closeEditor = false}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await widget.vault.save(next);
      if (!mounted) return;
      setState(() {
        library = next;
        if (closeEditor) {
          dirty = false;
          planId = null;
          chains = true;
        }
      });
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

  Future<void> edit(RoutePlan? plan, {bool close = false}) async {
    if (busy || (dirty && !await confirm('放弃未保存的更改？')) || !mounted) return;
    setState(() {
      title.text = plan?.name ?? '';
      planId = close
          ? null
          : plan?.id ?? 'draft-${Random.secure().nextInt(1 << 32)}';
      hops = [...?plan?.hops];
      dirty = false;
      chains = true;
    });
  }

  Future<void> remove(String id) async {
    if (hops.contains(id) && planId != null) {
      notify('此资源正在编辑器中使用。');
      return;
    }
    final links = library!.plans.where((plan) => plan.hops.contains(id));
    if (links.isNotEmpty) {
      notify('请先移除关联链中的引用：${links.map((r) => r.name).join('、')}');
      return;
    }
    if (await confirm('从本机删除此项？') && mounted) {
      await save(library!.remove(id), closeEditor: planId == id);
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

  void saveDraft() {
    if (planId == null || busy) return;
    final plan = RoutePlan(
      id: planId!,
      name: title.text.trim(),
      hops: [...hops],
      group: '',
    );
    unawaited(save(library!.savePlan(plan), closeEditor: true));
  }

  Widget sidebar() {
    final rows = chains ? library!.plans.length : library!.entries.length;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: SegmentedButton<bool>(
            showSelectedIcon: false,
            expandedInsets: EdgeInsets.zero,
            segments: const [
              ButtonSegment(value: false, label: Text('静态 ISP')),
              ButtonSegment(value: true, label: Text('代理链')),
            ],
            selected: {chains},
            onSelectionChanged: (s) => setState(() => chains = s.first),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              icon: const Icon(Icons.add),
              label: Text(chains ? '创建代理链' : '添加代理'),
              onPressed: chains ? () => edit(null) : add,
            ),
          ),
        ),
        Expanded(
          child: rows == 0
              ? Center(child: Text(chains ? '暂无已保存的代理链' : '粘贴链接，预览后保存'))
              : ListView.builder(
                  itemCount: rows,
                  itemBuilder: (_, i) => item(i),
                ),
        ),
      ],
    );
  }

  Widget item(int index) {
    final plan = chains ? library!.plans[index] : null;
    final entry = chains ? null : library!.entries[index];
    return Card(
      child: ListTile(
        selected: plan != null && planId == plan.id,
        onTap: plan == null ? null : () => edit(plan),
        title: Text(
          plan?.name ?? entry!.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          plan == null ? _description(entry!) : '${plan.hops.length} 跳 · 草稿',
        ),
        trailing: IconButton(
          tooltip: '删除',
          icon: const Icon(Icons.delete_outline),
          onPressed: () => remove(plan?.id ?? entry!.id),
        ),
      ),
    );
  }

  Widget editor() => _Editor(
    title: title,
    hops: hops,
    entries: library!.entries,
    save: saveDraft,
    changed: () => setState(() => dirty = true),
    add: add,
  );

  Widget panes(bool wide) {
    if (library == null) {
      return Center(
        child: failed
            ? TextButton(onPressed: load, child: const Text('无法读取加密资源库，点此重试'))
            : const CircularProgressIndicator(),
      );
    }
    if (!wide) return planId == null ? sidebar() : editor();
    return Row(
      children: [
        SizedBox(width: 300, child: sidebar()),
        const VerticalDivider(width: 1),
        Expanded(
          child: planId == null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.account_tree_outlined, size: 42),
                      const SizedBox(height: 16),
                      Text(
                        '代理链编辑器',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      const Text('⌘I 添加代理   ·   ⌘N 新建   ·   ⌘S 保存'),
                      TextButton(
                        onPressed: () => edit(null),
                        child: const Text('新建草稿'),
                      ),
                    ],
                  ),
                )
              : editor(),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 720;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyI, meta: true): () {
          if (library != null) unawaited(add());
        },
        const SingleActivator(LogicalKeyboardKey.keyN, meta: true): () {
          if (library != null) unawaited(edit(null));
        },
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): saveDraft,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(
            leading: planId == null
                ? null
                : BackButton(onPressed: () => edit(null, close: true)),
            title: Text(planId == null ? 'VynBox' : '代理链编辑器'),
            bottom: busy
                ? const PreferredSize(
                    preferredSize: Size.fromHeight(4),
                    child: LinearProgressIndicator(),
                  )
                : null,
          ),
          body: SafeArea(
            child: AbsorbPointer(absorbing: busy, child: panes(wide)),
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
