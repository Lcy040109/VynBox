import 'package:bett_box/common/common.dart';
import 'package:bett_box/widgets/dialog.dart';
import 'package:material_ui/material_ui.dart';

/// Normalizes whitespace and Chinese/English punctuation so users who genuinely
/// type the full disclaimer text are not rejected due to full/half-width marks.
String normalizeDisclaimerText(String input) {
  return input
      .replaceAll(RegExp(r'\s+'), '')
      .replaceAll('，', ',')
      .replaceAll('。', '.')
      .replaceAll('！', '!')
      .replaceAll('？', '?')
      .replaceAll('；', ';')
      .replaceAll('：', ':')
      .replaceAll('、', ',')
      .trim()
      .toLowerCase();
}

/// Returns true iff [typed] matches the full [expected] disclaimer text.
bool disclaimerInputMatches(String typed, String expected) {
  final a = normalizeDisclaimerText(typed);
  final b = normalizeDisclaimerText(expected);
  return b.isNotEmpty && a == b;
}

/// Bettbox-native disclaimer dialog that requires typing the full disclaimer
/// text when [mustAccept] is true. Refusing or clicking agree without matching
/// input pops `false` so the caller immediately exits the application.
class DisclaimerConfirmDialog extends StatefulWidget {
  final String title;
  final String disclaimerText;
  final bool mustAccept;
  final String exitLabel;
  final String agreeLabel;
  final String closeLabel;
  final VoidCallback? onRevoke;
  final VoidCallback? onAccept;

  const DisclaimerConfirmDialog({
    super.key,
    required this.title,
    required this.disclaimerText,
    required this.mustAccept,
    required this.exitLabel,
    required this.agreeLabel,
    required this.closeLabel,
    this.onRevoke,
    this.onAccept,
  });

  @override
  State<DisclaimerConfirmDialog> createState() =>
      _DisclaimerConfirmDialogState();
}

class _DisclaimerConfirmDialogState extends State<DisclaimerConfirmDialog> {
  final _textController = TextEditingController();
  bool _matched = false;

  @override
  void initState() {
    super.initState();
    _textController.addListener(_onTextChanged);
  }

  void _onTextChanged() {
    final nowMatched = disclaimerInputMatches(
      _textController.text,
      widget.disclaimerText,
    );
    if (nowMatched != _matched) {
      setState(() => _matched = nowMatched);
    }
  }

  @override
  void dispose() {
    _textController.removeListener(_onTextChanged);
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final mustAccept = widget.mustAccept;
    return CommonDialog(
      title: widget.title,
      canPop: !mustAccept,
      actions: [
        TextButton(
          style: mustAccept
              ? null
              : TextButton.styleFrom(foregroundColor: colorScheme.error),
          onPressed: () {
            if (!mustAccept) {
              widget.onRevoke?.call();
            }
            Navigator.of(context).pop<bool>(false);
          },
          child: Text(widget.exitLabel),
        ),
        TextButton(
          onPressed: () {
            if (mustAccept) {
              final ok = disclaimerInputMatches(
                _textController.text,
                widget.disclaimerText,
              );
              if (!ok) {
                Navigator.of(context).pop<bool>(false);
                return;
              }
              widget.onAccept?.call();
            }
            Navigator.of(context).pop<bool>(true);
          },
          child: Text(mustAccept ? widget.agreeLabel : widget.closeLabel),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (mustAccept)
            Text(widget.disclaimerText)
          else
            SelectableText(widget.disclaimerText),
          if (mustAccept) ...[
            const SizedBox(height: 16),
            Text(
              '请在下方完整输入上方免责声明以确认同意；未输入或输入不一致点击同意将直接关闭应用：',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: _matched ? colorScheme.primary : colorScheme.error,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _textController,
              maxLines: 4,
              minLines: 2,
              enableInteractiveSelection: false,
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                hintText: '请逐字输入上方免责声明内容',
                helperText: _matched ? '已完整匹配，点击同意即可进入应用' : '未完整匹配前点击同意将直接退出应用',
              ),
            ),
          ],
        ],
      ),
    );
  }
}
