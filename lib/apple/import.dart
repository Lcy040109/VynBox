part of 'workspace.dart';

class _Import extends StatefulWidget {
  const _Import();
  @override
  State<_Import> createState() => _ImportState();
}

class _ImportState extends State<_Import> {
  final input = TextEditingController();
  String? protocol, error;
  List<StaticIspEntry> batch = [];
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void preview() {
    setState(() {
      batch = [];
      error = null;
      try {
        batch = ProxyImport.parse(input.text, protocol: protocol);
      } on FormatException catch (e) {
        error = e.source == null ? e.message : '代理格式无效。';
      }
    });
  }

  Future<void> fromClipboard() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted) return;
      input.text = data?.text ?? '';
      preview();
    } on PlatformException {
      if (mounted) {
        setState(() {
          batch = [];
          error = '剪贴板暂不可用。';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('添加代理'),
    scrollable: true,
    content: SizedBox(
      width: 430,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: input,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: const InputDecoration(labelText: '粘贴代理链接'),
            onChanged: (_) => preview(),
          ),
          TextButton.icon(
            onPressed: fromClipboard,
            icon: const Icon(Icons.content_paste),
            label: const Text('从剪贴板批量导入'),
          ),
          DropdownButton<String>(
            isExpanded: true,
            value: protocol,
            hint: const Text('无协议时请手动选择'),
            items: [
              for (final p in ProxyImport.protocols)
                DropdownMenuItem(value: p, child: Text(p.toUpperCase())),
            ],
            onChanged: (p) {
              protocol = p;
              preview();
            },
          ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          for (final e in batch.take(4))
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(e.name),
              subtitle: Text(_description(e)),
            ),
          if (batch.length > 4) Text('另有 ${batch.length - 4} 条代理'),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: batch.isEmpty ? null : () => Navigator.pop(context, batch),
        child: Text('确认导入（${batch.length}）'),
      ),
    ],
  );
}
