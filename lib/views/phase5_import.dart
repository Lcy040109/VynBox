part of 'phase5_center.dart';

String _id() => DateTime.now().microsecondsSinceEpoch.toString();
String _description(StaticIspEntry e) => [
  e.protocol.toUpperCase(),
  '${e.server}:${e.port}',
  e.maskedSecret,
  if (e.nativeNode?['tls'] == true) 'TLS',
  if (e.protocol == 'https') 'TLS · ${e.sni.isEmpty ? e.server : e.sni}',
  e.protocol == 'socks5h' ? '远端 DNS' : 'DNS 随内核',
  if (['socks5h', 'socks4', 'socks4a'].contains(e.protocol)) '仅保存，暂不支持应用',
  e.country,
  e.asn,
  e.operatorName,
  ...e.tags,
  if (e.expiresAt != null)
    e.isExpired
        ? '已过期'
        : '到期 ${e.expiresAt!.toLocal().toString().split(' ').first}',
  if (!e.enabled) '已停用',
  if (e.lastLatencyMs != null)
    e.lastLatencyMs! < 0 ? 'TCP 不通' : 'TCP ${e.lastLatencyMs} ms',
].where((s) => s.isNotEmpty).join(' · ');

Future<T?> _choose<T extends Object>(
  BuildContext context,
  String title,
  Map<T, String> items,
) => showDialog<T>(
  context: context,
  builder: (c) => SimpleDialog(
    title: Text(title),
    children: [
      for (final pair in items.entries)
        SimpleDialogOption(
          onPressed: () => Navigator.pop(c, pair.key),
          child: Text(pair.value),
        ),
    ],
  ),
);

Future<List<StaticIspEntry>> _addResources(
  BuildContext context,
  WidgetRef ref,
) async {
  final mode = await _choose(context, '添加代理', {
    'paste': '粘贴链接',
    'manual': '手动添加',
    'batch': '批量导入',
    'file': '本地文件 · 文本 / YAML / JSON',
    'profile': '从现有节点选择',
  });
  if (mode == null || !context.mounted) return [];
  if (mode == 'manual') {
    final entry = await _editEntry(context);
    return [?entry];
  }
  String raw = '';
  if (mode == 'file') {
    final file = (await picker.pickerFiles(allowMultiple: false))?.firstOrNull;
    if (file?.path == null) return [];
    if (await File(file!.path!).length() > 2097152) {
      throw const FormatException('文件超过 2 MB。');
    }
    raw = await File(file.path!).readAsString();
  }
  if (mode == 'profile') {
    if (!context.mounted) return [];
    final profiles = ref.read(profilesProvider);
    final id = await _choose(context, '选择订阅', {
      for (final p in profiles) p.id: p.label ?? p.id,
    });
    if (id == null) return [];
    final config = readConfig(
      await File(await appPath.getProfilePath(id)).readAsString(),
    );
    final nodes = membersOf(config, 'proxies');
    if (!context.mounted) return [];
    final node = await _choose(context, '选择独立代理', {
      for (final n in nodes) n: '${n['name']} · ${n['type']}',
    });
    if (node == null) return [];
    raw = jsonEncode(node);
  }
  if (!context.mounted) return [];
  return await showDialog<List<StaticIspEntry>>(
        context: context,
        builder: (_) => _ImportPreview(raw),
      ) ??
      [];
}

class _ImportPreview extends StatefulWidget {
  final String raw;
  const _ImportPreview(this.raw);
  @override
  State<_ImportPreview> createState() => _ImportPreviewState();
}

class _ImportPreviewState extends State<_ImportPreview> {
  late final input = TextEditingController(text: widget.raw);
  String? protocol, error;
  bool show = false;
  List<StaticIspEntry> preview = [];
  @override
  void initState() {
    super.initState();
    if (widget.raw.isNotEmpty) parse();
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void parse() {
    try {
      preview = ProxyImport.parse(input.text, protocol: protocol);
      error = null;
    } on FormatException catch (e) {
      preview = [];
      error = e.message;
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('导入预览'),
    content: SizedBox(
      width: 440,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: input,
              obscureText: !show,
              maxLines: show ? 4 : 1,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) => setState(parse),
              decoration: InputDecoration(
                labelText: '代理链接或配置 · 每行一个',
                helperText: '批量请点下方「从剪贴板导入」保留换行',
                suffixIcon: IconButton(
                  tooltip: '显示或隐藏原文',
                  icon: Icon(show ? Icons.visibility_off : Icons.visibility),
                  onPressed: () => setState(() => show = !show),
                ),
              ),
            ),
            TextButton.icon(
              onPressed: () async {
                final value = await Clipboard.getData(Clipboard.kTextPlain);
                if (mounted && value?.text != null) {
                  setState(() {
                    input.text = value!.text!;
                    parse();
                  });
                }
              },
              icon: const Icon(Icons.content_paste),
              label: const Text('从剪贴板导入'),
            ),
            DropdownButtonFormField<String>(
              hint: const Text('无协议时请选择协议'),
              items: [
                for (final p in ProxyImport.protocols)
                  DropdownMenuItem(value: p, child: Text(p.toUpperCase())),
              ],
              onChanged: (v) => setState(() {
                protocol = v;
                parse();
              }),
            ),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            for (final e in preview)
              ListTile(title: Text(e.name), subtitle: Text(_description(e))),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: preview.isEmpty
            ? null
            : () => Navigator.pop(context, preview),
        child: Text('确认导入（${preview.length}）'),
      ),
    ],
  );
}

Future<StaticIspEntry?> _editEntry(
  BuildContext context, [
  StaticIspEntry? old,
]) async {
  final fields = <String, String>{
    '节点名称': old?.name ?? '',
    '服务器': old?.server ?? '',
    '端口': old?.port.toString() ?? '',
    '用户名': old?.username ?? '',
    '密码': old?.secret ?? '',
    'SNI': old?.sni ?? '',
    '国家与地区': old?.country ?? '',
    'ASN': old?.asn ?? '',
    '运营商': old?.operatorName ?? '',
    '到期日期 YYYY-MM-DD':
        old?.expiresAt?.toLocal().toString().split(' ').first ?? '',
    '标签（逗号分隔）': old?.tags.join(',') ?? '',
    '备注': old?.notes ?? '',
  };
  String? protocol = old?.protocol, error;
  var category = old?.category ?? IspNodeCategory.unknown;
  bool show = false;
  return showDialog<StaticIspEntry>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, refresh) {
        void save() {
          try {
            if (protocol == null) throw const FormatException('请选择协议。');
            final date = fields['到期日期 YYYY-MM-DD']!.trim();
            final expiry = DateTime.tryParse(date);
            if (date.isNotEmpty &&
                (expiry == null ||
                    expiry.toString().split(' ').first != date)) {
              throw const FormatException('日期格式错误。');
            }
            final e =
                (old ??
                        StaticIspEntry(
                          id: _id(),
                          name: '',
                          protocol: protocol!,
                          server: '',
                          port: 0,
                        ))
                    .copyWith(
                      name: fields['节点名称']!.trim().isEmpty
                          ? fields['服务器']!.trim()
                          : fields['节点名称']!.trim(),
                      server: fields['服务器']!.trim(),
                      port: int.tryParse(fields['端口']!) ?? 0,
                      protocol: protocol,
                      username: fields['用户名'],
                      secret: fields['密码'],
                      country: fields['国家与地区'],
                      asn: fields['ASN'],
                      operatorName: fields['运营商'],
                      sni: fields['SNI'],
                      category: category,
                      notes: fields['备注'],
                      tags: fields['标签（逗号分隔）']!
                          .split(RegExp('[,，]'))
                          .map((s) => s.trim())
                          .where((s) => s.isNotEmpty)
                          .toList(),
                      expiresAt: expiry,
                      clearExpiresAt: expiry == null,
                    );
            e.validate();
            Navigator.pop(c, e);
          } on FormatException catch (e) {
            refresh(() => error = e.message);
          }
        }

        return AlertDialog(
          title: Text(old == null ? '手动添加' : '编辑代理'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: protocol,
                    hint: const Text('选择协议'),
                    items: [
                      for (final p in {...ProxyImport.protocols, ?protocol})
                        DropdownMenuItem(
                          value: p,
                          child: Text(p.toUpperCase()),
                        ),
                    ],
                    onChanged: old?.nativeNode != null
                        ? null
                        : (v) => refresh(() => protocol = v),
                  ),
                  DropdownButtonFormField<IspNodeCategory>(
                    initialValue: category,
                    items: [
                      for (final v in IspNodeCategory.values)
                        DropdownMenuItem(value: v, child: Text(v.label)),
                    ],
                    onChanged: (v) => refresh(() => category = v!),
                  ),
                  if (old?.nativeNode != null)
                    const Text('保留原订阅协议与认证参数，更换协议请重新选择节点。'),
                  for (final key in fields.keys)
                    if (old?.nativeNode == null ||
                        !['用户名', '密码', 'SNI'].contains(key))
                      TextFormField(
                        key: ValueKey(key),
                        initialValue: fields[key],
                        onChanged: (v) => fields[key] = v,
                        obscureText: !show && ['密码', '用户名'].contains(key),
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText: key,
                          suffixIcon: key != '密码'
                              ? null
                              : IconButton(
                                  icon: Icon(
                                    show
                                        ? Icons.visibility_off
                                        : Icons.visibility,
                                  ),
                                  onPressed: () => refresh(() => show = !show),
                                ),
                        ),
                      ),
                  if (error != null) Text(error!),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('取消'),
            ),
            FilledButton(onPressed: save, child: const Text('保存')),
          ],
        );
      },
    ),
  );
}
