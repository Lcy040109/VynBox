part of 'workspace.dart';

class _EditNode extends StatefulWidget {
  final AppleLibrary library;
  final StaticIspEntry? entry;
  const _EditNode(this.library, {this.entry});

  @override
  State<_EditNode> createState() => _EditNodeState();
}

class _EditNodeState extends State<_EditNode> {
  late final original = widget.entry;
  late final name = TextEditingController(text: original?.name);
  late final address = TextEditingController(text: original?.server);
  late final port = TextEditingController(text: original?.port.toString());
  late final user = TextEditingController(text: original?.username);
  late final password = TextEditingController(text: original?.secret);
  late final sni = TextEditingController(text: original?.sni);
  late String protocol = original?.protocol ?? 'socks5';
  late String? front = original?.boundFrontNode;
  late bool udp = original?.udp ?? false;
  String? error;

  @override
  void dispose() {
    for (final c in [name, address, port, user, password, sni]) {
      c.dispose();
    }
    super.dispose();
  }

  void save() {
    try {
      final current = original;
      final basic = current?.nativeNode == null;
      final endpoint = address.text.trim();
      final label = name.text.trim();
      final item = basic
          ? ProxyImport.fromMap({
              'type': protocol,
              'name': label,
              'server': endpoint,
              'port': port.text.trim(),
              'username': user.text,
              'password': password.text,
              if (protocol == 'https') 'sni': sni.text.trim(),
              if (protocol == 'socks5') 'udp': udp,
            })
          : current!.copyWith(
              name: label,
              server: endpoint,
              port: int.tryParse(port.text.trim()) ?? -1,
            );
      final result = (current ?? item).copyWith(
        name: item.name,
        protocol: item.protocol,
        server: item.server,
        port: item.port,
        username: item.username,
        secret: item.secret,
        udp: item.udp,
        sni: item.sni,
        boundFrontNode: front,
        clearBoundFront: front == null,
      );
      result.validate();
      final data = widget.library;
      final next = current == null
          ? data.add([result]).replace(result)
          : data.replace(result);
      Navigator.pop(context, next);
    } on FormatException catch (e) {
      setState(() => error = e.source == null ? e.message : '节点格式无效。');
    }
  }

  Widget field(
    String label,
    TextEditingController controller, {
    bool hidden = false,
    bool digits = false,
  }) => TextField(
    controller: controller,
    enableSuggestions: false,
    autocorrect: false,
    obscureText: hidden,
    keyboardType: digits ? TextInputType.number : TextInputType.text,
    decoration: InputDecoration(labelText: label),
  );

  Widget dialer() {
    final options = widget.library.entries.where((e) => e.id != original?.id);
    final missing = front != null && !options.any((e) => e.id == front);
    return DropdownButtonFormField<String>(
      initialValue: front ?? '',
      isExpanded: true,
      decoration: const InputDecoration(labelText: '前置代理'),
      items: [
        const DropdownMenuItem(value: '', child: Text('常规节点 · 无前置代理')),
        if (missing)
          DropdownMenuItem(value: front, child: const Text('前置已失效，请重新选择')),
        for (final (i, node) in options.indexed)
          DropdownMenuItem(
            value: node.id,
            child: Text(
              '落地节点 · ${i + 1}. ${node.name} (${node.server}:${node.port})',
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: (value) => setState(() => front = value == '' ? null : value),
    );
  }

  Widget protocolSelector() => DropdownButtonFormField<String>(
    initialValue: protocol,
    decoration: const InputDecoration(labelText: '协议'),
    items: [
      for (final p in ProxyImport.protocols)
        if (AppleLibrary.supported.contains(p) || p == protocol)
          DropdownMenuItem(value: p, child: Text(p.toUpperCase())),
    ],
    onChanged: (value) => setState(() => protocol = value!),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(original == null ? '手动添加' : '编辑节点'),
    scrollable: true,
    content: SizedBox(
      width: 440,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (original?.nativeNode == null)
            protocolSelector()
          else
            Text('${protocol.toUpperCase()} · 保留导入的原始协议参数'),
          field('名称', name),
          field('服务器地址', address),
          field('端口', port, digits: true),
          if (original?.nativeNode == null) ...[
            field('用户名', user),
            field('密码', password, hidden: true),
            if (protocol == 'https') field('SNI', sni),
            if (protocol == 'socks5')
              SwitchListTile(
                title: const Text('UDP'),
                contentPadding: EdgeInsets.zero,
                value: udp,
                onChanged: (value) => setState(() => udp = value),
              ),
          ],
          dialer(),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: save, child: const Text('保存')),
    ],
  );
}
