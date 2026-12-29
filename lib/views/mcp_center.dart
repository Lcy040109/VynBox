import 'package:bett_box/features/mcp/mcp_models.dart';
import 'package:bett_box/features/mcp/mcp_server.dart';
import 'package:bett_box/providers/mcp_provider.dart';
import 'package:bett_box/state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

enum _McpClientTab { cursor, claudeDesktop, codex }

class McpCenterView extends ConsumerStatefulWidget {
  const McpCenterView({super.key});

  @override
  ConsumerState<McpCenterView> createState() => _McpCenterViewState();
}

class _McpCenterViewState extends ConsumerState<McpCenterView> {
  final TextEditingController _portController = TextEditingController();
  bool _portSynced = false;
  bool _revealToken = false;
  _McpClientTab _clientTab = _McpClientTab.cursor;

  @override
  void dispose() {
    _portController.dispose();
    super.dispose();
  }

  void _copy(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    globalState.showNotifier(label);
  }

  String _snippetFor(McpSettings settings, {required bool includeToken}) {
    return switch (_clientTab) {
      _McpClientTab.cursor =>
        settings.buildStreamableHttpConfigJson(includeToken: includeToken),
      _McpClientTab.claudeDesktop =>
        settings.buildClaudeDesktopConfigJson(includeToken: includeToken),
      _McpClientTab.codex =>
        settings.buildCodexTomlSnippet(includeToken: includeToken),
    };
  }

  @override
  Widget build(BuildContext context) {
    final mcpState = ref.watch(mcpCenterProvider);
    final notifier = ref.read(mcpCenterProvider.notifier);
    final settings = mcpState.settings;
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';

    if (!_portSynced && mcpState.initialized) {
      _portController.text = settings.port.toString();
      _portSynced = true;
    } else if (_portController.text.isEmpty) {
      _portController.text = settings.port.toString();
    }

    final statusColor = mcpState.running
        ? const Color(0xFF10B981)
        : scheme.outline;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        // 1. Live Status & Security Hero Card
        _McpCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      Icons.hub_rounded,
                      color: statusColor,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              isZh ? '本地 MCP 服务' : 'Local MCP Server',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w800),
                            ),
                            const SizedBox(width: 8),
                            _StatusPill(
                              label: mcpState.running
                                  ? (isZh ? '运行中' : 'Running')
                                  : (isZh ? '已停止' : 'Stopped'),
                              color: statusColor,
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          mcpState.activeEndpointUrl,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            fontFamily: 'JetBrainsMono',
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: mcpState.running,
                    onChanged: mcpState.isBusy
                        ? null
                        : (v) => notifier.toggleServer(v),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _MetaChip(
                    icon: Icons.lock_outline_rounded,
                    label: isZh ? '仅本机 127.0.0.1' : 'Loopback 127.0.0.1 Only',
                  ),
                  _MetaChip(
                    icon: settings.readOnly
                        ? Icons.verified_user_outlined
                        : Icons.edit_note_rounded,
                    label: settings.readOnly
                        ? (isZh ? '只读安全模式' : 'Read-Only Safe Mode')
                        : (isZh ? '允许写入调用' : 'Read-Write Enabled'),
                  ),
                  _MetaChip(
                    icon: Icons.analytics_outlined,
                    label: isZh
                        ? '已处理 ${mcpState.requestCount} 次请求'
                        : '${mcpState.requestCount} requests',
                  ),
                ],
              ),
              if (mcpState.lastError != null &&
                  mcpState.lastError!.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.errorContainer.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    mcpState.lastError!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onErrorContainer,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2. Security & Port Controls Card
        _McpCard(
          title: isZh ? '安全策略与监听端口' : 'Security & Listener',
          child: Column(
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(isZh ? '只读安全模式（推荐开启）' : 'Read-Only Safe Mode'),
                subtitle: Text(
                  isZh
                      ? '开启后仅允许 AI 查询状态、测延迟与读取日志；切换内核、切换节点、改模式会被拦截（仍支持 dryRun 预演）。'
                      : 'Allows status, latency, and logs only. Mutating tools are blocked unless dryRun=true.',
                ),
                value: settings.readOnly,
                onChanged: (v) => notifier.setReadOnly(v),
              ),
              const Divider(height: 16),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(isZh ? '应用启动时自动开启 MCP 服务' : 'Auto-start on launch'),
                subtitle: Text(
                  isZh
                      ? '仅在已开启 MCP 服务时随 VynBox 启动自动监听本地回环端口。'
                      : 'Automatically bind loopback port when VynBox starts.',
                ),
                value: settings.autoStart,
                onChanged: (v) => notifier.setAutoStart(v),
              ),
              const Divider(height: 16),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _portController,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: isZh ? '本机监听端口 (1024-65535)' : 'Loopback Port',
                        prefixText: '127.0.0.1:',
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.tonal(
                    onPressed: mcpState.isBusy
                        ? null
                        : () async {
                            final parsed =
                                int.tryParse(_portController.text.trim());
                            if (parsed == null) {
                              globalState.showNotifier(
                                isZh ? '请输入有效端口号' : 'Invalid port number',
                              );
                              return;
                            }
                            final ok = await notifier.updatePort(parsed);
                            if (ok) {
                              globalState.showNotifier(
                                isZh ? '监听端口已更新为 $parsed' : 'Port updated to $parsed',
                              );
                            }
                          },
                    child: Text(isZh ? '应用端口' : 'Apply'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 3. Bearer Token Management Card
        _McpCard(
          title: isZh ? 'Bearer 访问令牌' : 'Bearer Access Token',
          subtitle: isZh
              ? '所有 /mcp 请求必须携带 Authorization: Bearer 令牌，默认脱敏展示且不写入审计日志。'
              : 'Required via Authorization: Bearer header on every /mcp call.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(
                    alpha: isDark ? 0.45 : 0.65,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SelectableText(
                  _revealToken
                      ? settings.bearerToken
                      : maskMcpSecret(settings.bearerToken),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontFamily: 'JetBrainsMono',
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () =>
                        setState(() => _revealToken = !_revealToken),
                    icon: Icon(
                      _revealToken
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 16,
                    ),
                    label: Text(
                      _revealToken
                          ? (isZh ? '隐藏令牌' : 'Hide')
                          : (isZh ? '显示令牌' : 'Reveal'),
                    ),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => _copy(
                      settings.bearerToken,
                      isZh ? '已复制 Bearer 令牌' : 'Bearer token copied',
                    ),
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: Text(isZh ? '复制令牌' : 'Copy Token'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      await notifier.rotateToken();
                      globalState.showNotifier(
                        isZh
                            ? '已轮换新令牌，旧客户端需更新配置'
                            : 'Token rotated; update existing MCP clients',
                      );
                    },
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: Text(isZh ? '轮换令牌' : 'Rotate Token'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 4. AI Client Config Snippets Card
        _McpCard(
          title: isZh ? '一键接入 AI 客户端' : 'AI Client Configuration',
          subtitle: isZh
              ? '支持 Claude Desktop、Cursor、Codex CLI 及任意兼容 Streamable HTTP (2025-03-26) 的 MCP 客户端。'
              : 'Compatible with Claude Desktop, Cursor, Codex CLI, and standard Streamable HTTP MCP clients.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Cursor / HTTP'),
                    selected: _clientTab == _McpClientTab.cursor,
                    onSelected: (_) =>
                        setState(() => _clientTab = _McpClientTab.cursor),
                  ),
                  ChoiceChip(
                    label: const Text('Claude Desktop'),
                    selected: _clientTab == _McpClientTab.claudeDesktop,
                    onSelected: (_) =>
                        setState(() => _clientTab = _McpClientTab.claudeDesktop),
                  ),
                  ChoiceChip(
                    label: const Text('Codex CLI'),
                    selected: _clientTab == _McpClientTab.codex,
                    onSelected: (_) =>
                        setState(() => _clientTab = _McpClientTab.codex),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(
                    alpha: isDark ? 0.45 : 0.65,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SelectableText(
                  _snippetFor(settings, includeToken: _revealToken),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontFamily: 'JetBrainsMono',
                    height: 1.45,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: () => _copy(
                      _snippetFor(settings, includeToken: true),
                      isZh
                          ? '已复制含真实令牌的客户端配置'
                          : 'Copied MCP client config (with token)',
                    ),
                    icon: const Icon(Icons.content_copy_rounded, size: 16),
                    label: Text(isZh ? '复制完整配置' : 'Copy Full Config'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _copy(
                      mcpState.activeEndpointUrl,
                      isZh ? '已复制 MCP 端点地址' : 'MCP endpoint URL copied',
                    ),
                    icon: const Icon(Icons.link_rounded, size: 16),
                    label: Text(isZh ? '复制端点 URL' : 'Copy Endpoint'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 5. Built-in 10 MCP Tools Catalog
        _McpCard(
          title: isZh
              ? '内置 MCP 工具目录（${kVynBoxMcpTools.length} 项）'
              : 'Exposed MCP Tools (${kVynBoxMcpTools.length})',
          child: Column(
            children: [
              for (var i = 0; i < kVynBoxMcpTools.length; i++) ...[
                if (i > 0) const Divider(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            kVynBoxMcpTools[i].name,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(
                                  fontFamily: 'JetBrainsMono',
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            kVynBoxMcpTools[i].description,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    _StatusPill(
                      label: kVynBoxMcpTools[i].mutating ? 'WRITE' : 'READ',
                      color: kVynBoxMcpTools[i].mutating
                          ? const Color(0xFFF59E0B)
                          : const Color(0xFF0EA5E9),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 6. Live Audit Log Card
        _McpCard(
          title: isZh ? '实时调用审计日志' : 'Live Audit Log',
          trailing: mcpState.auditLog.isEmpty
              ? null
              : TextButton(
                  onPressed: notifier.clearAuditLog,
                  child: Text(isZh ? '清空' : 'Clear'),
                ),
          child: mcpState.auditLog.isEmpty
              ? Text(
                  isZh
                      ? '暂无 MCP 调用记录。开启服务并接入 AI 客户端后，每次工具调用都会实时记录在此。'
                      : 'No MCP requests recorded yet.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                )
              : Column(
                  children: [
                    for (var i = 0;
                        i < mcpState.auditLog.length && i < 20;
                        i++) ...[
                      if (i > 0) const Divider(height: 10),
                      _AuditRow(entry: mcpState.auditLog[i]),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

class _AuditRow extends StatelessWidget {
  final McpAuditEntry entry;

  const _AuditRow({required this.entry});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final badgeColor = entry.readOnlyBlocked
        ? const Color(0xFFF59E0B)
        : entry.allowed
            ? const Color(0xFF10B981)
            : scheme.error;
    final badgeLabel = entry.readOnlyBlocked
        ? 'SAFE-BLOCK'
        : entry.dryRun
            ? 'DRY-RUN'
            : entry.allowed
                ? 'OK'
                : 'DENY';
    final hh = entry.timestamp.hour.toString().padLeft(2, '0');
    final mm = entry.timestamp.minute.toString().padLeft(2, '0');
    final ss = entry.timestamp.second.toString().padLeft(2, '0');
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _StatusPill(label: badgeLabel, color: badgeColor),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${entry.toolName ?? entry.method} · $hh:$mm:$ss (${entry.durationMs}ms)',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontFamily: 'JetBrainsMono',
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                entry.summary,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _McpCard extends StatelessWidget {
  final String? title;
  final String? subtitle;
  final Widget? trailing;
  final Widget child;

  const _McpCard({
    this.title,
    this.subtitle,
    this.trailing,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    return Material(
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: isDark ? 0.36 : 0.55),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title != null) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title!,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  ?trailing,
                ],
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                Text(
                  subtitle!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 12),
            ],
            child,
          ],
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final String label;
  final Color color;

  const _StatusPill({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  final IconData icon;
  final String label;

  const _MetaChip({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: scheme.onSurfaceVariant),
          const SizedBox(width: 5),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
