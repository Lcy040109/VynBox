part of 'workspace.dart';

class _Import extends StatefulWidget {
  final AppleLibrary library;
  const _Import(this.library);
  @override
  State<_Import> createState() => _ImportState();
}

class _ImportState extends State<_Import> {
  final input = TextEditingController();
  String? protocol, error;
  List<StaticIspEntry> batch = [];
  int revision = 0;

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<List<StaticIspEntry>> parse(String raw) async {
    if (raw.length > 2 * 1024 * 1024) {
      throw const FormatException('内容过大，请分批导入。');
    }
    final native = RegExp(
      r'^\s*(socks|ss|ssr|vmess|vless|trojan|tuic|hysteria2?|hy2)://',
      multiLine: true,
      caseSensitive: false,
    );
    if (!native.hasMatch(raw)) {
      return ProxyImport.parse(raw, protocol: protocol);
    }
    final lines = const LineSplitter()
        .convert(raw)
        .where((s) => s.trim().isNotEmpty);
    if (lines.length > 1000) throw const FormatException('每次最多导入 1000 行。');
    final json = await _network.invokeMethod<String>('parse', {'text': raw});
    if (json == null) throw const FormatException('当前内核未能识别这些链接。');
    final nodes = jsonDecode(json) as List<dynamic>;
    if (nodes.isEmpty || nodes.length != lines.length) {
      throw const FormatException('部分链接无法识别，请每行填写一个有效节点。');
    }
    return [
      for (final n in nodes) ProxyImport.fromMap(n as Map<String, dynamic>),
    ];
  }

  Future<void> preview() async {
    final current = ++revision;
    setState(() {
      batch = [];
      error = null;
    });
    try {
      final parsed = await parse(input.text);
      if (!mounted || revision != current) return;
      setState(() => batch = parsed);
    } on FormatException catch (e) {
      if (!mounted || revision != current) return;
      setState(() => error = e.source == null ? e.message : '代理格式无效。');
    } catch (_) {
      if (!mounted || revision != current) return;
      setState(() => error = '无法解析此协议，请检查本机内核和链接格式。');
    }
  }

  Future<void> read(Future<String?> Function() loader) async {
    final current = ++revision;
    setState(() {
      error = null;
      batch = [];
    });
    try {
      final text = await loader();
      if (!mounted || current != revision) return;
      if (text != null) input.text = text;
      if (input.text.isNotEmpty || text != null) await preview();
    } catch (_) {
      if (mounted && current == revision) {
        setState(() => error = '无法读取内容，请检查权限或改用粘贴导入。');
      }
    }
  }

  Future<String?> photo() async {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      requestFullMetadata: false,
    );
    if (file == null) return null;
    final scanner = MobileScannerController(autoStart: false);
    try {
      final capture = await scanner.analyzeImage(
        file.path,
        formats: const [BarcodeFormat.qrCode],
      );
      return capture?.barcodes.single.rawValue ?? '';
    } finally {
      await scanner.dispose();
    }
  }

  Future<String?> scan() async {
    var handled = false;
    return Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('扫描节点二维码')),
          body: SafeArea(
            child: MobileScanner(
              onDetect: (capture) {
                if (handled ||
                    capture.barcodes.length != 1 ||
                    !context.mounted) {
                  return;
                }
                final code = capture.barcodes.single;
                if (code.format != BarcodeFormat.qrCode ||
                    code.rawValue == null) {
                  return;
                }
                if (ModalRoute.of(context)?.isCurrent != true) return;
                handled = true;
                Navigator.pop(context, code.rawValue);
              },
              errorBuilder: (_, _) =>
                  const Center(child: Text('无法使用相机，请检查相机权限。')),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> manual() async {
    final updated = await showDialog<AppleLibrary>(
      context: context,
      builder: (_) => _EditNode(widget.library),
    );
    if (mounted && updated != null) Navigator.pop(context, updated);
  }

  Widget sources() => Wrap(
    alignment: WrapAlignment.center,
    children: [
      TextButton.icon(
        onPressed: () => read(
          () async =>
              (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '',
        ),
        icon: const Icon(Icons.content_paste),
        label: const Text('从剪贴板批量导入'),
      ),
      IconButton(
        onPressed: () => read(scan),
        tooltip: '扫码导入',
        icon: const Icon(Icons.qr_code_scanner),
      ),
      IconButton(
        onPressed: () => read(photo),
        tooltip: '从图片识别二维码',
        icon: const Icon(Icons.image_outlined),
      ),
      TextButton(onPressed: manual, child: const Text('手动添加')),
    ],
  );

  Widget content() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        controller: input,
        obscureText: true,
        enableSuggestions: false,
        autocorrect: false,
        decoration: const InputDecoration(labelText: '粘贴代理链接'),
        onChanged: (_) => unawaited(preview()),
      ),
      sources(),
      DropdownButton<String>(
        isExpanded: true,
        value: protocol,
        hint: const Text('无协议时请手动选择'),
        items: [
          for (final p in ProxyImport.protocols)
            if (AppleLibrary.supported.contains(p))
              DropdownMenuItem(value: p, child: Text(p.toUpperCase())),
        ],
        onChanged: (p) {
          protocol = p;
          unawaited(preview());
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
      if (batch.any((e) => !AppleLibrary.supported.contains(e.protocol)))
        const Text('部分协议仅可本地保存，当前 Apple 内核无法连接。'),
    ],
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('添加代理'),
    scrollable: true,
    content: SizedBox(width: 430, child: content()),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: batch.isEmpty
            ? null
            : () => Navigator.pop(context, widget.library.add(batch)),
        child: Text('确认导入（${batch.length}）'),
      ),
    ],
  );
}
