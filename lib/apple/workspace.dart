import 'dart:async';
import 'dart:convert';

import 'package:bett_box/common/vynbox_theme_preset.dart';
import 'package:bett_box/features/phase5/proxy_import.dart';
import 'package:bett_box/features/phase5/static_isp_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'library.dart';

part 'import.dart';
part 'node_editor.dart';
part 'node_panel.dart';

const _network = MethodChannel('vynbox/network-extension');

class AppleWorkspace extends StatefulWidget {
  final AppleVault vault;
  const AppleWorkspace({super.key, this.vault = const AppleVault()});

  @override
  State<AppleWorkspace> createState() => _AppleWorkspaceState();
}

class _AppleWorkspaceState extends State<AppleWorkspace> {
  VynBoxThemeConfig theme = VynBoxThemePresets.official.first;

  ThemeData palette(Brightness brightness) {
    final colors = ColorScheme.fromSeed(
      seedColor: Color(theme.primaryColorValue),
      brightness: brightness,
    );
    return ThemeData(
      colorScheme: colors,
      scaffoldBackgroundColor:
          theme.appearance == VynBoxThemeAppearance.pureBlack
          ? Colors.black
          : colors.surface,
      cardTheme: CardThemeData(
        color: colors.surfaceContainer.withValues(alpha: theme.cardOpacity),
        margin: EdgeInsets.symmetric(
          horizontal: 12,
          vertical: theme.cardGap / 3,
        ),
        elevation: theme.cardShadow ? 1 : 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(theme.cardRadius),
        ),
      ),
    );
  }

  void applyTheme(String id) {
    if (mounted && theme.id != id) {
      setState(() => theme = VynBoxThemePresets.byId(id));
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'VynBox',
    debugShowCheckedModeBanner: false,
    theme: palette(Brightness.light),
    darkTheme: palette(Brightness.dark),
    themeMode: switch (theme.appearance) {
      VynBoxThemeAppearance.light => ThemeMode.light,
      VynBoxThemeAppearance.system => ThemeMode.system,
      _ => ThemeMode.dark,
    },
    home: _Workspace(widget.vault, applyTheme),
  );
}

class _Workspace extends StatefulWidget {
  final AppleVault vault;
  final ValueChanged<String> onTheme;
  const _Workspace(this.vault, this.onTheme);
  @override
  State<_Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<_Workspace> with WidgetsBindingObserver {
  AppleLibrary? library;
  bool busy = false, failed = false, checking = false, foreground = true;
  String status = 'unknown';
  Timer? timer, watchdog;
  int generation = 0;
  bool get editable =>
      !busy &&
      const {'unavailable', 'disconnected', 'unknown'}.contains(status);
  bool get canStop => status == 'connected' || status == 'connecting';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(load());
    unawaited(checkStatus());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    timer?.cancel();
    if (foreground) unawaited(checkStatus());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    watchdog?.cancel();
    timer?.cancel();
    super.dispose();
  }

  Future<void> checkStatus() async {
    if (checking || !foreground) return;
    timer?.cancel();
    final version = ++generation;
    checking = true;
    watchdog = Timer(const Duration(seconds: 6), () {
      if (!mounted || version != generation) return;
      generation++;
      checking = false;
      setState(() => status = 'unknown');
    });
    String next = 'unknown';
    try {
      final response = await _network.invokeMapMethod<String, dynamic>(
        'status',
      );
      final code = response?['status'];
      if (code == 'unavailable' || response?['available'] == false) {
        next = 'unavailable';
      } else if (code is String && response?['available'] == true) {
        next = code;
      }
    } on MissingPluginException {
      next = 'unavailable';
    } catch (_) {
      next = 'unknown';
    }
    if (!mounted || version != generation) return;
    watchdog?.cancel();
    checking = false;
    if (status != next) setState(() => status = next);
    if (foreground && next != 'unavailable' && next != 'unknown') {
      final seconds = next == 'connected' || next == 'disconnected' ? 10 : 1;
      timer = Timer(Duration(seconds: seconds), () => unawaited(checkStatus()));
    }
  }

  Future<void> toggle() async {
    if (busy) return;
    final stop = canStop;
    if (!stop && status != 'disconnected') return;
    if (!stop && !await confirm('实验性 VPN 尚未完成真机验证。连接后系统会通过所选节点处理网络请求。是否继续？')) {
      return;
    }
    if (!mounted || (stop ? !canStop : status != 'disconnected')) return;
    setState(() => busy = true);
    try {
      final config = stop ? null : library!.connectionConfig();
      timer?.cancel();
      watchdog?.cancel();
      checking = false;
      generation++;
      setState(() => status = stop ? 'disconnecting' : 'connecting');
      await _network
          .invokeMethod<void>(
            stop ? 'stop' : 'start',
            config == null ? null : {'config': config},
          )
          .timeout(const Duration(seconds: 45));
    } on FormatException catch (e) {
      if (mounted) notify(e.source == null ? e.message : '节点配置无效。');
    } catch (_) {
      if (mounted) notify('VPN 操作未确认，请检查签名、授权和系统连接状态。');
    } finally {
      if (mounted) {
        setState(() => busy = false);
        unawaited(checkStatus());
      }
    }
  }

  void update(AppleLibrary data) {
    setState(() => library = data);
    widget.onTheme(data.themeId);
  }

  Future<void> load() async {
    setState(() => failed = false);
    try {
      final data = await widget.vault.load();
      if (mounted) update(data);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> save(AppleLibrary next) async {
    if (!editable) {
      notify('请先断开 VPN，再保存更改。');
      return;
    }
    setState(() => busy = true);
    try {
      await widget.vault.save(next);
      if (!mounted) return;
      update(next);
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
          content: Text(message),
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
    if (!editable) return;
    try {
      final data = library!.remove(id);
      if (await confirm('从本机删除此节点？') && mounted) await save(data);
    } on FormatException catch (e) {
      if (mounted) notify(e.message);
    }
  }

  Future<void> edit([StaticIspEntry? entry]) async {
    if (!editable || library == null) return;
    final data = await showDialog<AppleLibrary>(
      context: context,
      builder: (_) =>
          entry == null ? _Import(library!) : _EditNode(library!, entry: entry),
    );
    if (data == null || !mounted) return;
    await save(data);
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
    return _NodePanel(
      data: data,
      editable: editable,
      onEdit: edit,
      onSelect: (e) => save(data.select(e.id)),
      onRemove: (e) => remove(e.id),
    );
  }

  Widget vpnBar() {
    final message = switch (status) {
      'connected' => '系统报告 VPN 已连接',
      'connecting' => '正在连接 VPN',
      'disconnecting' => '正在断开 VPN',
      'disconnected' => 'VPN 未连接',
      'unavailable' => 'VPN 不可用 · 请检查签名和权限',
      _ => '连接状态未知',
    };
    final canStart = library?.selected != null && status == 'disconnected';
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(message),
                  Text(
                    '实验性 · 尚未完成真机联网验证',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: '刷新状态',
              onPressed: busy ? null : checkStatus,
              icon: const Icon(Icons.refresh),
            ),
            FilledButton(
              onPressed: !busy && (canStart || canStop) ? toggle : null,
              child: Text(canStop ? '断开' : '连接'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.keyI, meta: true): () =>
          unawaited(edit()),
    },
    child: Focus(
      autofocus: true,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('VynBox · 节点管理'),
          actions: [
            PopupMenuButton<String>(
              tooltip: '个性化',
              enabled: library != null && editable,
              initialValue: library?.themeId,
              onSelected: (id) => save(library!.applyTheme(id)),
              icon: const Icon(Icons.palette_outlined),
              itemBuilder: (_) => [
                for (final theme in VynBoxThemePresets.official)
                  PopupMenuItem(value: theme.id, child: Text(theme.nameZh)),
              ],
            ),
          ],
          bottom: busy
              ? const PreferredSize(
                  preferredSize: Size.fromHeight(4),
                  child: LinearProgressIndicator(),
                )
              : null,
        ),
        body: SafeArea(child: nodes()),
        bottomNavigationBar: vpnBar(),
      ),
    ),
  );
}

String _description(StaticIspEntry entry) =>
    '${entry.protocol.toUpperCase()} · ${entry.server}:${entry.port}\n${entry.maskedSecret}';
