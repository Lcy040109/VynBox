import 'package:flutter/material.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'apple/workspace.dart';
import 'l10n/l10n.dart';

/// Mobile-only entry point. Does not initialize any desktop core runners.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AppleEntry());
}

class AppleEntry extends StatefulWidget {
  const AppleEntry({super.key});

  @override
  State<AppleEntry> createState() => _AppleEntryState();
}

class _AppleEntryState extends State<AppleEntry> {
  static const _key = 'apple.disclaimerAccepted';
  final _input = TextEditingController();
  String? _statement;
  bool _accepted = false;
  bool _saving = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final strings = await AppLocalizations.load(const Locale('zh', 'CN'));
    var accepted = false;
    try {
      accepted = (await SharedPreferences.getInstance()).getBool(_key) ?? false;
    } catch (_) {
      // Keep the gate closed when preferences are unavailable.
    }
    if (!mounted) return;
    setState(() {
      _statement = strings.disclaimerDesc;
      _accepted = accepted;
    });
  }

  Future<void> _accept() async {
    if (_saving || _input.text != _statement) return;
    setState(() => _saving = true);
    var saved = false;
    try {
      saved = await (await SharedPreferences.getInstance()).setBool(_key, true);
    } catch (_) {
      saved = false;
    }
    if (!mounted) return;
    setState(() {
      _accepted = saved;
      _failed = !saved;
      _saving = false;
    });
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_accepted) return const AppleWorkspace();
    final text = _statement;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        appBar: AppBar(title: const Text('免责声明')),
        body: SafeArea(
          child: text == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    Text(text),
                    TextButton.icon(
                      onPressed: _saving ? null : () => _input.text = text,
                      icon: const Icon(Icons.copy),
                      label: const Text('一键复制并填写'),
                    ),
                    TextField(
                      controller: _input,
                      enabled: !_saving,
                      minLines: 3,
                      maxLines: 6,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        hintText: '请填写上方免责声明',
                      ),
                    ),
                    if (_failed) const Text('无法保存确认状态，请重试'),
                    ValueListenableBuilder(
                      valueListenable: _input,
                      builder: (_, value, child) => FilledButton(
                        onPressed:
                            !_saving && text.isNotEmpty && value.text == text
                            ? _accept
                            : null,
                        child: const Text('同意'),
                      ),
                    ),
                    const Text('如不同意，请关闭应用。'),
                  ],
                ),
        ),
      ),
    );
  }
}
