import 'package:bett_box/common/common.dart';
import 'package:bett_box/cores/cores.dart';
import 'package:bett_box/enum/enum.dart';
import 'package:bett_box/features/tailscale/tailscale_config.dart';
import 'package:bett_box/features/tailscale/tailscale_service.dart';
import 'package:bett_box/providers/core_manager.dart';
import 'package:bett_box/providers/tailscale_provider.dart';
import 'package:bett_box/state.dart';
import 'package:bett_box/views/core_manager.dart';
import 'package:bett_box/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

class TailscaleView extends ConsumerStatefulWidget {
  const TailscaleView({super.key});

  @override
  ConsumerState<TailscaleView> createState() => _TailscaleViewState();
}

class _TailscaleViewState extends ConsumerState<TailscaleView> {
  final _nodeNameCtrl = TextEditingController();
  final _hostnameCtrl = TextEditingController();
  final _authKeyCtrl = TextEditingController();
  final _controlUrlCtrl = TextEditingController();
  final _exitNodeCtrl = TextEditingController();

  bool _hydrated = false;
  bool _obscureAuthKey = true;
  bool _enabled = false;
  bool _acceptRoutes = true;
  bool _ephemeral = false;
  bool _magicDns = true;
  bool _udp = true;
  bool _autoConnect = true;
  bool _exitNodeAllowLan = false;
  CoreKind? _previewCoreOverride;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(tailscaleProvider.notifier).refreshLiveStatus();
      }
    });
  }

  @override
  void dispose() {
    _nodeNameCtrl.dispose();
    _hostnameCtrl.dispose();
    _authKeyCtrl.dispose();
    _controlUrlCtrl.dispose();
    _exitNodeCtrl.dispose();
    super.dispose();
  }

  void _hydrateFrom(VynBoxTailscaleConfig cfg) {
    _nodeNameCtrl.text = cfg.nodeName;
    _hostnameCtrl.text = cfg.hostname;
    _authKeyCtrl.text = cfg.authKey;
    _controlUrlCtrl.text = cfg.controlUrl;
    _exitNodeCtrl.text = cfg.exitNode;
    _enabled = cfg.enabled;
    _acceptRoutes = cfg.acceptRoutes;
    _ephemeral = cfg.ephemeral;
    _magicDns = cfg.magicDns;
    _udp = cfg.udp;
    _autoConnect = cfg.autoConnect;
    _exitNodeAllowLan = cfg.exitNodeAllowLanAccess;
  }

  VynBoxTailscaleConfig _draftConfig() {
    return VynBoxTailscaleConfig(
      enabled: _enabled,
      nodeName: _nodeNameCtrl.text.trim(),
      hostname: _hostnameCtrl.text.trim(),
      authKey: _authKeyCtrl.text.trim(),
      controlUrl: _controlUrlCtrl.text.trim(),
      exitNode: _exitNodeCtrl.text.trim(),
      exitNodeAllowLanAccess: _exitNodeAllowLan,
      acceptRoutes: _acceptRoutes,
      ephemeral: _ephemeral,
      magicDns: _magicDns,
      udp: _udp,
      autoConnect: _autoConnect,
    );
  }

  void _openCoreManager() {
    showExtend(
      context,
      props: const ExtendProps(forceFull: true),
      builder: (_, type) => AdaptiveSheetScaffold(
        type: type,
        title: appLocalizations.coreManagement,
        body: const CoreManagerView(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tsState = ref.watch(tailscaleProvider);
    final notifier = ref.read(tailscaleProvider.notifier);
    final activeCore = ref.watch(
      coreManagerProvider.select((s) => s.activeCore),
    );
    final compat = VynBoxTailscaleConfig.compatibilityFor(activeCore);
    final previewCore = _previewCoreOverride ?? activeCore;
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';

    if (!_hydrated && tsState.initialized) {
      _hydrateFrom(tsState.config);
      _hydrated = true;
    } else if (!_hydrated && _nodeNameCtrl.text.isEmpty) {
      _hydrateFrom(tsState.config);
    }

    final draft = _draftConfig();
    final compatColor = compat.supported
        ? const Color(0xFF10B981)
        : const Color(0xFFF59E0B);

    final live = tsState.live;
    final phaseColor = switch (live.phase) {
      OverlayPhase.connected => const Color(0xFF10B981),
      OverlayPhase.needsLogin ||
      OverlayPhase.needsApproval ||
      OverlayPhase.starting => const Color(0xFFF59E0B),
      OverlayPhase.error => scheme.error,
      OverlayPhase.idle || OverlayPhase.unloaded => scheme.outline,
    };

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        // 1. Five-Core Compatibility Banner
        _TsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: compatColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      compat.supported
                          ? Icons.vpn_lock_rounded
                          : Icons.warning_amber_rounded,
                      color: compatColor,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          compat.title(isZh: isZh),
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isZh
                              ? '当前内核：${activeCore.displayName}'
                              : 'Active Core: ${activeCore.displayName}',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  FilledButton.tonal(
                    onPressed: _openCoreManager,
                    child: Text(isZh ? '切换内核' : 'Switch Core'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                compat.detail(isZh: isZh),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
              if (tsState.lastError != null &&
                  tsState.lastError!.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.errorContainer.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    tsState.lastError!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onErrorContainer,
                    ),
                  ),
                ),
              ] else if (tsState.lastMessage != null &&
                  tsState.lastMessage!.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    tsState.lastMessage!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2. Live Status & Peers Telemetry Card
        _TsCard(
          title: isZh ? '组网实时状态与对等节点' : 'Live Tailnet Status & Peers',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (tsState.syncedToNodes &&
                  (activeCore == CoreKind.mihomo ||
                      activeCore == CoreKind.mihomoSmart))
                TextButton(
                  onPressed: tsState.isBusy
                      ? null
                      : () => notifier.refreshLiveStatus(activate: true),
                  child: Text(isZh ? '唤醒组网' : 'Activate'),
                ),
              IconButton(
                tooltip: isZh ? '刷新状态' : 'Refresh',
                onPressed: tsState.isBusy
                    ? null
                    : () => notifier.refreshLiveStatus(),
                icon: const Icon(Icons.refresh_rounded, size: 20),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _Badge(
                    label: '${isZh ? '状态' : 'State'}: ${live.phase.name}',
                    color: phaseColor,
                  ),
                  _Badge(
                    label: switch (live.source) {
                      TailscaleLiveSource.coreOverlay =>
                        isZh ? '来源：内置内核组网' : 'Source: Embedded Core',
                      TailscaleLiveSource.localDaemonCli =>
                        isZh ? '来源：本机 Tailscale CLI' : 'Source: Local CLI',
                      TailscaleLiveSource.none =>
                        isZh ? '来源：未检测到运行中组网' : 'Source: Idle',
                    },
                    color: scheme.primary,
                  ),
                  if (tsState.syncedToNodes)
                    _Badge(
                      label: isZh ? '已同步到节点库' : 'Synced to Nodes',
                      color: const Color(0xFF10B981),
                    ),
                ],
              ),
              if (live.networkName.isNotEmpty ||
                  live.selfNodeName.isNotEmpty ||
                  live.ips.isNotEmpty) ...[
                const SizedBox(height: 10),
                if (live.networkName.isNotEmpty)
                  Text(
                    'Tailnet: ${live.networkName}  (${live.selfNodeName})',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontFamily: 'JetBrainsMono',
                    ),
                  ),
                if (live.ips.isNotEmpty)
                  Text(
                    'IPs: ${live.ips.join(', ')}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontFamily: 'JetBrainsMono',
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                if (live.routes.isNotEmpty)
                  Text(
                    'Routes: ${live.routes.join(', ')}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontFamily: 'JetBrainsMono',
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
              if (live.authUrl.isNotEmpty) ...[
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: () {
                    final uri = Uri.tryParse(live.authUrl);
                    if (uri != null) {
                      launchUrl(uri, mode: LaunchMode.externalApplication);
                    }
                  },
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: Text(isZh ? '打开浏览器完成 Tailscale 登录授权' : 'Open Login URL'),
                ),
              ],
              if (live.peers.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  isZh
                      ? '对等节点 (${live.peers.where((p) => p.online).length}/${live.peers.length} 在线)'
                      : 'Peers (${live.peers.where((p) => p.online).length}/${live.peers.length} online)',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                for (final peer in live.peers.take(12))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: peer.online
                                ? const Color(0xFF10B981)
                                : scheme.outline,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${peer.name}  ${peer.ip}',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(fontFamily: 'JetBrainsMono'),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (peer.direct)
                          _Badge(
                            label: 'Direct',
                            color: const Color(0xFF0EA5E9),
                          )
                        else if (peer.relay)
                          _Badge(
                            label: 'DERP',
                            color: const Color(0xFFF59E0B),
                          ),
                      ],
                    ),
                  ),
              ] else if (live.error.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  live.error,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 3. Tailscale / Headscale Mesh Form Card
        _TsCard(
          title: isZh ? 'Tailscale / Headscale 组网配置' : 'Mesh Configuration',
          subtitle: isZh
              ? '保存后自动将托管节点同步至节点库，支持官方 Tailscale 及自建 Headscale 控制服务器。'
              : 'Syncs a managed Tailscale node into your node library; supports official Tailscale and self-hosted Headscale.',
          child: Column(
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(isZh ? '启用 Tailscale 组网并同步节点' : 'Enable & Sync Tailscale'),
                subtitle: Text(
                  isZh
                      ? '关闭后会安全移除 VynBox 托管的 Tailscale 节点，不影响其他订阅。'
                      : 'Disabling cleanly removes only the VynBox-managed Tailscale node.',
                ),
                value: _enabled,
                onChanged: (v) => setState(() => _enabled = v),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _nodeNameCtrl,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: isZh ? '代理节点名称' : 'Node Name',
                  hintText: 'Tailscale',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _hostnameCtrl,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: isZh ? '设备主机名 (Hostname)' : 'Hostname',
                  hintText: 'vynbox',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _authKeyCtrl,
                obscureText: _obscureAuthKey,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: isZh ? 'Auth Key（可选，留空走交互式登录）' : 'Auth Key (Optional)',
                  hintText: 'tskey-auth-...',
                  border: const OutlineInputBorder(),
                  isDense: true,
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureAuthKey
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                    onPressed: () =>
                        setState(() => _obscureAuthKey = !_obscureAuthKey),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _controlUrlCtrl,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: isZh
                      ? '自定义控制服务器 / Headscale URL（可选）'
                      : 'Custom Control URL / Headscale (Optional)',
                  hintText: 'https://headscale.example.com',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _exitNodeCtrl,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: isZh ? 'Exit Node 出口节点 IP 或主机名（可选）' : 'Exit Node (Optional)',
                  hintText: '100.64.x.x',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(isZh ? '接受子网路由 (accept-routes)' : 'Accept Subnet Routes'),
                value: _acceptRoutes,
                onChanged: (v) => setState(() => _acceptRoutes = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(isZh ? '启用 MagicDNS (*.ts.net)' : 'Enable MagicDNS (*.ts.net)'),
                value: _magicDns,
                onChanged: (v) => setState(() => _magicDns = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(isZh ? '启动代理时自动连接组网' : 'Auto-connect on start'),
                value: _autoConnect,
                onChanged: (v) => setState(() => _autoConnect = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(isZh ? '允许 Exit Node 访问局域网' : 'Exit Node Allow LAN'),
                value: _exitNodeAllowLan,
                onChanged: (v) => setState(() => _exitNodeAllowLan = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(isZh ? '临时节点 (Ephemeral)' : 'Ephemeral Node'),
                value: _ephemeral,
                onChanged: (v) => setState(() => _ephemeral = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(isZh ? '启用 UDP 转发' : 'Enable UDP'),
                value: _udp,
                onChanged: (v) => setState(() => _udp = v),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: tsState.isBusy
                      ? null
                      : () async {
                          final ok = await notifier.saveAndApply(_draftConfig());
                          if (ok) {
                            globalState.showNotifier(
                              isZh ? 'Tailscale 组网配置已保存并应用' : 'Tailscale config applied',
                            );
                          }
                        },
                  icon: const Icon(Icons.save_rounded, size: 18),
                  label: Text(isZh ? '保存并应用配置' : 'Save & Apply'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 4. Multi-Core Generated Config Snippet Card
        _TsCard(
          title: isZh ? '多内核配置映射预览（Auth Key 自动脱敏）' : 'Multi-Core Config Preview',
          trailing: IconButton(
            tooltip: isZh ? '复制脱敏配置' : 'Copy snippet',
            icon: const Icon(Icons.copy_rounded, size: 18),
            onPressed: () {
              Clipboard.setData(
                ClipboardData(
                  text: draft.previewSnippetFor(previewCore, redactAuthKey: true),
                ),
              );
              globalState.showNotifier(
                isZh ? '已复制脱敏后的内核配置片段' : 'Copied redacted core snippet',
              );
            },
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final kind in CoreKind.values)
                    ChoiceChip(
                      label: Text(kind.displayName),
                      selected: previewCore == kind,
                      onSelected: (_) =>
                          setState(() => _previewCoreOverride = kind),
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
                  draft.previewSnippetFor(previewCore, redactAuthKey: true),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontFamily: 'JetBrainsMono',
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TsCard extends StatelessWidget {
  final String? title;
  final String? subtitle;
  final Widget? trailing;
  final Widget child;

  const _TsCard({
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

class _Badge extends StatelessWidget {
  final String label;
  final Color color;

  const _Badge({required this.label, required this.color});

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
