part of 'phase5_center.dart';

Future<String> _exit(String name) async {
  try {
    final port = await clashCore.startToolProxy();
    if (port <= 0) throw const FormatException('检测代理未就绪。');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..findProxy = (_) => clashCore.toolProxyRoute(name, port);
    try {
      return await _fetchExitIp(client);
    } finally {
      client.close(force: true);
    }
  } finally {
    await clashCore.stopToolProxy();
  }
}

Future<bool> _confirm(
  BuildContext context,
  String title,
  String message,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('继续'),
          ),
        ],
      ),
    ) ??
    false;

Future<void> _publish(
  BuildContext context,
  WidgetRef ref,
  List<StaticIspEntry> entries,
  List<RoutePlan> remove,
  List<RoutePlan> add,
  Future<void> Function() commit, {
  StaticIspEntry? replacement,
}) async {
  final state = ref.read(coreManagerProvider);
  final core = state.activeCore;
  if (core == CoreKind.concord ||
      (!core.isMihomoFamily && state.configMode == CoreConfigMode.native)) {
    throw const FormatException('当前内核或原生 JSON 模式不支持写入统一配置。');
  }
  final id = ref.read(currentProfileIdProvider);
  if (id == null || [...remove, ...add].any((r) => r.profile != id)) {
    throw const FormatException('请先切回链路所属订阅。');
  }
  final (path, yaml) = await _readCurrentProfileFile(ref);
  if (path == null || yaml == null) throw const FormatException('请先选择可用的订阅。');
  var candidate = yaml;
  for (final r in remove) {
    candidate = r.detach(candidate, entries);
  }
  for (final r in add) {
    candidate = r.render(candidate, [
      for (final e in entries)
        if (e.id == replacement?.id) replacement! else e,
    ]);
  }
  if (!context.mounted) return;
  final embedded = core == CoreKind.mihomo;
  if (!await _confirm(
    context,
    '更新当前订阅？',
    '配置文件将含认证信息，导出前请脱敏。有私人链时暂停此订阅刷新与 WebDAV 备份。${embedded && add.isNotEmpty ? '将经指定出口向 GeoJS 查询公网 IP，失败时回滚。' : '本次仅更新配置，未验证实际出口。'}',
  )) {
    return;
  }
  if (!context.mounted) return;
  final container = ProviderScope.containerOf(context, listen: false);
  final manager = container.read(coreManagerProvider.notifier);
  void checkSelection() {
    final selected = {
      ...?container.read(currentProfileProvider)?.selectedMap.values,
      for (final group in container.read(groupsProvider)) ?group.now,
    };
    for (final old in remove) {
      for (final (i, key) in old.hops.indexed) {
        if (key.startsWith('group:')) continue;
        final alias = old.alias(i);
        if (!selected.contains(alias)) continue;
        final retained = add.any(
          (r) =>
              r.group == old.group &&
              r.id == old.id &&
              r.hops.indexed.any(
                (pair) =>
                    !pair.$2.startsWith('group:') && r.alias(pair.$1) == alias,
              ),
        );
        if (!retained) {
          throw const FormatException('请先在代理页切换到其他出口，再移除、改名或移动正在使用的节点。');
        }
      }
    }
  }

  checkSelection();
  final controller = globalState.appController;
  final target = add.isNotEmpty ? add.first : remove.first;
  String? ip;
  await RouteTransaction.apply(
    file: File(path),
    original: yaml,
    candidate: candidate,
    current: () =>
        container.read(currentProfileIdProvider) == id &&
        container.read(coreManagerProvider).activeCore == core,
    validate: (source) async {
      final error = await clashCore.validateConfig(source);
      checkSelection();
      if (error.isNotEmpty) {
        final line = RegExp(r'line [0-9]+').firstMatch(error)?.group(0) ?? '';
        final reason = [
          'proxy group',
          'proxy',
          'rule',
          'yaml',
          'port',
          'cipher',
          'unsupported',
          'duplicate',
          'cycle',
        ].where((word) => error.toLowerCase().contains(word)).join(' / ');
        throw FormatException('Mihomo 原生预检失败 $line $reason，请检查协议、组引用和端口。');
      }
    },
    reload: () async {
      await controller.applyPrivateProfile();
      if (!embedded &&
          !await manager.syncActiveCoreAfterProxyChange(
            groupName: target.group,
            proxyName: target.name,
          )) {
        throw const FormatException('外部内核拒绝配置。');
      }
    },
    verify: () async {
      if (embedded) {
        for (final r in add) {
          ip = await _exit(r.name);
        }
      }
    },
    commit: commit,
  );
  globalState.showNotifier(
    ip == null ? '配置已更新，未验证出口' : '出口 IP ${ip!} · 可在代理页选择 ${target.name}',
  );
}

Future<SubAggregateResult?> _downloadSources(
  BuildContext context,
  WidgetRef ref,
  List<AggregatedSubSource> sources,
  List<RoutePlan> active,
) async {
  if (active.isEmpty) return SubAggregatorEngine.aggregateAndFailover(sources);
  final choice = await _choose(context, '本次订阅下载出口', {
    'default': '沿用原下载方式',
    if (ref.read(coreManagerProvider).activeCore == CoreKind.mihomo)
      for (final plan in active) plan.id: '${plan.name} · 仅 HTTPS，不跟随重定向',
  });
  if (choice == null || !context.mounted) return null;
  if (choice == 'default') {
    return SubAggregatorEngine.aggregateAndFailover(sources);
  }
  final route = active.singleWhere((r) => r.id == choice);
  final (_, yaml) = await _readCurrentProfileFile(ref);
  if (yaml == null) throw const FormatException('指定出口不可用。');
  route.detach(yaml, await StaticIspStore(await _phase5StorageDir()).load());
  try {
    final port = await clashCore.startToolProxy();
    if (port <= 0) throw const FormatException('指定出口不可用。');
    final proxy = clashCore.toolProxyRoute(route.name, port);
    return await SubAggregatorEngine.aggregateAndFailover(
      sources,
      httpFetcher: (url) =>
          SubAggregatorEngine.fetchSubscription(url, proxy: proxy),
    );
  } finally {
    await clashCore.stopToolProxy();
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
